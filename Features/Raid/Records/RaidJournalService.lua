local Raider = BootyRaider
Raider.Services = Raider.Services or {}
local Journal = {schema = 1}
Raider.Services.RaidJournal = Journal

-- Engineering bounds for one atomic operation, not measured network budgets.
-- No frame, transport, timer, presentation text or game action belongs here.
Journal.limits = {changes = 512, nodes = 32768, depth = 12, bytes = 262144, string = 4096, page = 50}
local contexts = setmetatable({}, {__mode = "k"})
local referenceResolvers=setmetatable({}, {__mode="k"})
local nextIdentity = 0
local maxCounter = 9007199254740991
local operationKeys = {schema=true,id=true,origin=true,sequence=true,raidId=true,author=true,timestamp=true,kind=true,changes=true,detail=true,audit=true,resolution=true}
function Journal.RetainsOperationBody(operation)
    local csr=Raider.Services.CSR
    return operation.audit or operation.resolution or csr and csr.IsTrackedOperation and csr.IsTrackedOperation(operation)
end
local changeKeys = {key=true,base=true,bases=true,before=true,beforeDeleted=true,value=true,deleted=true}
local MakeMarker
local StateMarker
local operationEpochs=setmetatable({}, {__mode="k"})
function Journal.GetOperationEpoch(state) return operationEpochs[state] or 0 end
local coverageIndexes=setmetatable({}, {__mode="k"})
local function StoredOperation(state,id)
    local actual=state.operations[id]
    return actual and not actual.compacted and actual or state.bootstrapAnchors and state.bootstrapAnchors[id] or actual
end
local function Operation(state,id)
    return StoredOperation(state,id) or Raider.Services.RaidArchive and Raider.Services.RaidArchive.Lookup(state,id)
end
local function Covered(raid,operation)
    local bootstrap=raid and raid.stateBootstrap;if not bootstrap then return false end
    local index=coverageIndexes[bootstrap]
    if not index then
        index={};coverageIndexes[bootstrap]=index
        for _,entry in ipairs(bootstrap.frontiers or {}) do index[entry.origin]=index[entry.origin] or {};table.insert(index[entry.origin],entry) end
    end
    local ranges=index[operation.origin] or {};local low,high=1,table.getn(ranges)
    while low<=high do
        local middle=math.floor((low+high)/2);local range=ranges[middle]
        if operation.sequence<range.first then high=middle-1 elseif operation.sequence>range.last then low=middle+1 else return true end
    end
    return false
end

local function Finite(value)
    return type(value) == "number" and value == value and value - value == 0
end

local function Integer(value)
    return Finite(value) and value >= 0 and value <= maxCounter and value == math.floor(value)
end
local function PageNumber(value,default,minimum,maximum)
    value=tonumber(value)
    if not Finite(value) then value=default end
    value=math.max(minimum,math.floor(value))
    return maximum and math.min(maximum,value) or value
end

local function Text(value, maximum)
    return type(value) == "string" and string.len(value) > 0 and string.len(value) <= maximum and not string.find(value, "%c")
end

local function Equal(left, right)
    if type(left) ~= type(right) then return false end
    if type(left) ~= "table" then return left == right end
    for key, value in pairs(left) do if not Equal(value, right[key]) then return false end end
    for key in pairs(right) do if left[key] == nil then return false end end
    return true
end
Journal.Equal = Equal

local function Clone(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for key, entry in pairs(value) do copy[key] = Clone(entry) end
    return copy
end

local function CopyBounded(value, budget, seen, depth, owned)
    budget.nodes = budget.nodes + 1
    if budget.nodes > (budget.maxNodes or Journal.limits.nodes) then return nil, "operation-node-limit" end
    local kind = type(value)
    if kind == "nil" or kind == "boolean" then return value end
    if kind == "number" then
        if not Finite(value) then return nil, "invalid-number" end
        return value
    end
    if kind == "string" then
        local length = string.len(value)
        budget.bytes = budget.bytes + length
        if length > Journal.limits.string or budget.bytes > (budget.maxBytes or Journal.limits.bytes) then return nil, "operation-byte-limit" end
        return value
    end
    if kind ~= "table" or getmetatable(value) then return nil, "non-plain-data" end
    if depth >= (budget.maxDepth or Journal.limits.depth) then return nil, "operation-depth-limit" end
    if seen[value] then return nil, "cyclic-data" end
    seen[value] = true
    local copy = owned and value or {}
    for key, entry in pairs(value) do
        if type(key) ~= "string" and not Integer(key) then return nil, "invalid-data-key" end
        local copiedKey, failure = CopyBounded(key, budget, seen, depth + 1, owned)
        if failure then return nil, failure end
        local copiedValue
        copiedValue, failure = CopyBounded(entry, budget, seen, depth + 1, owned)
        if failure then return nil, failure end
        if not owned then copy[copiedKey] = copiedValue end
    end
    seen[value] = nil
    return copy
end

local function Bounded(value,extra,owned)
    return CopyBounded(value, {nodes=0,bytes=0,maxNodes=extra and Journal.limits.nodes+extra.nodes,maxBytes=extra and Journal.limits.bytes+extra.bytes,maxDepth=extra and Journal.limits.depth+extra.depth}, {}, 0, owned)
end

-- Deterministic integrity fingerprint, not authentication or a signature.
function Journal.Fingerprint(value)
    local hash,second,length=1,7,0
    local function Feed(text)
        length=length+string.len(text)
        for index=1,string.len(text) do
            local byte=string.byte(text,index)
            local firstValue,secondValue=hash*31+byte,second*131+byte
            hash=firstValue-math.floor(firstValue/2147483647)*2147483647
            second=secondValue-math.floor(secondValue/2147483629)*2147483629
        end
    end
    local function Visit(entry)
        local kind=type(entry)
        if kind=="table" then
            Feed("{");local keys={};for key in pairs(entry) do table.insert(keys,key) end
            table.sort(keys,function(a,b) if type(a)~=type(b) then return type(a)<type(b) end;return a<b end)
            for _,key in ipairs(keys) do Visit(key);Visit(entry[key]) end;Feed("}")
        elseif kind=="string" then Feed("s"..string.len(entry)..":");Feed(entry)
        elseif kind=="number" then Feed("n"..string.format("%.17g",entry)..";")
        elseif kind=="boolean" then Feed(entry and "t" or "f") else Feed("z") end
    end
    Visit(value);return tostring(hash)..":"..tostring(second)..":"..length
end

local function DefaultActor()
    return type(UnitName) == "function" and UnitName("player") or "Unknown"
end

local function Now(context)
    local value = context and context.now
    if type(value) == "function" then value = value() end
    if value == nil then value = type(time) == "function" and time() or 0 end
    if not Finite(value) or value < 0 then return nil, "invalid-clock" end
    return math.floor(value)
end

function Journal.Ensure(db, context)
    if type(db) ~= "table" then return nil, "invalid-database" end
    if context ~= nil then
        if type(context) ~= "table" then return nil, "invalid-context" end
        contexts[db]={actor=context.actor,realm=context.realm,now=context.now,entropy=context.entropy,
            auditPolicy=contexts[db] and contexts[db].auditPolicy or nil}
    end
    context = contexts[db] or {}
    local state = db.raidJournal
    if state ~= nil then
        if type(state) ~= "table" or state.schema ~= Journal.schema or not Text(state.replicaId, 256)
            or not Integer(state.sequence) or not Integer(state.identitySequence)
            or type(state.raids) ~= "table" or type(state.operations) ~= "table" then
            return nil, "unsupported-journal-state"
        end
        return state
    end
    local actor = context.actor or DefaultActor()
    local realm = context.realm or (type(GetRealmName) == "function" and GetRealmName()) or "Unknown"
    if not Text(actor, 96) or not Text(realm, 96) then return nil, "invalid-local-identity" end
    local timestamp, failure = Now(context)
    if not timestamp then return nil, failure end
    nextIdentity = nextIdentity + 1
    local entropy = context.entropy
    if entropy == nil then
        -- Persistent identity + monotonic sequence supplies local uniqueness.
        -- Epoch/random/session salt reduces fresh-install collisions; this is
        -- an identifier, never authentication of a relayed officer.
        entropy = tostring(math.random(1, 100000000)) .. "-" .. tostring(nextIdentity)
    end
    entropy = tostring(entropy)
    if not Text(entropy, 48) then return nil, "invalid-identity-entropy" end
    local identity = "r:" .. string.len(realm) .. ":" .. realm .. ":" .. string.len(actor) .. ":" .. actor .. ":" .. timestamp .. ":" .. entropy
    if not Text(identity, 256) then return nil, "invalid-local-identity" end
    state = {schema=Journal.schema,replicaId=identity,sequence=0,identitySequence=0,raids={},operations={}}
    db.raidJournal = state
    return state
end

function Journal.SetAuditPolicy(db, policy)
    if type(db)~="table" or policy~=nil and type(policy)~="function" then return false,"invalid-audit-policy" end
    contexts[db]=contexts[db] or {};contexts[db].auditPolicy=policy
    return true
end

local function NewId(db, kind)
    local state, failure = Journal.Ensure(db)
    if not state then return nil, failure end
    if state.identitySequence >= maxCounter then return nil, "identity-sequence-exhausted" end
    state.identitySequence = state.identitySequence + 1
    return state.replicaId .. ":" .. kind .. ":" .. state.identitySequence
end

function Journal.NewRaidId(db) return NewId(db, "raid") end
function Journal.NewRecordId(db) return NewId(db, "record") end

local function Validate(operation, owned)
    local copy, failure = Bounded(operation, nil, owned)
    if failure then return nil, failure end
    if type(copy) ~= "table" then return nil, "invalid-operation" end
    for key in pairs(copy) do if not operationKeys[key] then return nil, "unknown-operation-field" end end
    if copy.schema ~= Journal.schema or not Text(copy.origin, 256) or not Integer(copy.sequence) or copy.sequence < 1
        or copy.id ~= copy.origin .. ":op:" .. copy.sequence or not Text(copy.raidId, 300)
        or not Text(copy.author, 96) or not Integer(copy.timestamp) or not Text(copy.kind, 64)
        or type(copy.audit) ~= "boolean" or type(copy.changes) ~= "table" then return nil, "invalid-operation" end
    local count = table.getn(copy.changes)
    if count < 1 or count > Journal.limits.changes then return nil, "operation-change-limit" end
    for key in pairs(copy.changes) do
        if not Integer(key) or key < 1 or key > count then return nil, "invalid-change-array" end
    end
    local keys = {}
    for index = 1, count do
        local change = copy.changes[index]
        if type(change) ~= "table" then return nil, "invalid-change" end
        for key in pairs(change) do if not changeKeys[key] then return nil, "unknown-change-field" end end
        if not Text(change.key, 256) or keys[change.key] or (change.base ~= nil and not Text(change.base, 300))
            or (change.deleted ~= nil and change.deleted ~= true) or (change.beforeDeleted ~= nil and change.beforeDeleted ~= true)
            or (change.deleted and change.value ~= nil) or (not change.deleted and change.value == nil)
            or (change.beforeDeleted and change.before ~= nil)
            or (change.base == nil and change.bases == nil and (change.before ~= nil or change.beforeDeleted)) then return nil, "invalid-change" end
        if change.bases ~= nil then
            if change.base ~= nil or type(change.bases) ~= "table" or table.getn(change.bases)<1 or table.getn(change.bases)>64 then return nil,"invalid-bases" end
            local previous
            for position=1,table.getn(change.bases) do
                local base=change.bases[position]
                if not Text(base,300) or previous and base<=previous then return nil,"invalid-bases" end
                previous=base
            end
            for position in pairs(change.bases) do if not Integer(position) or position<1 or position>table.getn(change.bases) then return nil,"invalid-bases" end end
        end
        keys[change.key] = true
    end
    if copy.resolution~=nil and copy.resolution~=true then return nil,"invalid-resolution" end
    return copy
end

local function BaseChange(state, id, raidId, key, checkpoint)
    local operation = Operation(state,id)
    if not operation then return nil, "missing-dependency" end
    if operation.raidId ~= raidId then return nil, "invalid-dependency" end
    if operation.compacted and not checkpoint then return nil,"checkpoint-required" end
    for _, change in ipairs(operation.changes) do if change.key == key then return change end end
    return nil, "invalid-dependency"
end

function Journal.Apply(db, operation, checkpoint)
    local incoming, failure = Validate(operation)
    if not incoming then return false, failure end
    local state
    state, failure = Journal.Ensure(db)
    if not state then return false, failure end
    local conflicts=Raider.Services.RaidConflict
    local retired=state.raids[incoming.raidId]
    if retired and retired.tombstone then
        local terminal=true
        for _,change in ipairs(incoming.changes) do if not string.find(change.key,"^raid:session%-deleted:") then terminal=false;break end end
        if not terminal then return true,"session-retired" end
    end
    if conflicts then conflicts.Ensure(state) end
    local existing = state.operations[incoming.id] or Raider.Services.RaidArchive and Raider.Services.RaidArchive.Lookup(state,incoming.id)
    if existing then
        if existing.compacted then
            if incoming.audit or not Equal(existing,MakeMarker(incoming)) then return false,"operation-id-collision" end
            state.operations[incoming.id]=incoming
            if Raider.Services.RaidArchive then Raider.Services.RaidArchive.Forget(state,incoming.id) end
            operationEpochs[state]=(operationEpochs[state] or 0)+1
            if state.bootstrapAnchors and state.bootstrapAnchors[incoming.id] then state.bootstrapAnchors[incoming.id]=nil;state.bootstrapAnchorRevision=(state.bootstrapAnchorRevision or 0)+1 end
            if Covered(state.raids[incoming.raidId],incoming) then return true,"history-hydrated" end
            if conflicts then conflicts.Refresh(state,state.raids[incoming.raidId]) end
            return true,"restored"
        end
        if Equal(existing, incoming) then return true, "duplicate" end
        return false, "operation-id-collision"
    end
    local raid = state.raids[incoming.raidId]
    if raid and (type(raid.records) ~= "table" or type(raid.log) ~= "table" or not Integer(raid.logRevision)) then return false, "invalid-raid-state" end
    local anchor=state.bootstrapAnchors and state.bootstrapAnchors[incoming.id]
    if anchor and not Equal(anchor.compacted and MakeMarker(incoming) or incoming,anchor) then return false,"operation-id-collision" end
    local historical=Covered(raid,incoming)
    if conflicts and not historical then
        local missing=conflicts.MissingContext(state,raid,incoming)
        if missing.pendingReconcile then return false,"reconciliation-pending" end
        if missing[1] then return false,"missing-dependency" end
    end
    local remembered={}
    for _, change in ipairs(incoming.changes) do
        local current = raid and raid.records[change.key]
        if change.base and not anchor then
            local base
            base, failure = BaseChange(state, change.base, incoming.raidId, change.key, checkpoint)
            if not base then return false, failure end
            if base.valueFingerprint then
                if base.valueFingerprint~=Journal.Fingerprint(change.before) or base.deleted~=change.beforeDeleted then return false,"invalid-before-value" end
                if conflicts then table.insert(remembered,{id=change.base,key=change.key,value=change.before,deleted=change.beforeDeleted}) end
            elseif not Equal(base.value, change.before) or base.deleted ~= change.beforeDeleted then return false, "invalid-before-value" end
        end
        if change.bases and not anchor then
            if not conflicts then return false,"unsupported-causal-bases" end
            for _,id in ipairs(change.bases) do
                local base; base,failure=BaseChange(state,id,incoming.raidId,change.key,checkpoint)
                if not base then return false,failure end
            end
            local base=conflicts.Common(state,change.key,change.bases)
            if base and base.pendingReconcile then return false,"reconciliation-pending" end
            if base and base.pendingCheckpoint then return false,"checkpoint-required" end
            if not Equal(base and base.value,change.before) or (base and base.deleted)~=change.beforeDeleted then return false,"invalid-before-value" end
        end
        if not conflicts then
            if (current and current.revision or nil) ~= change.base then return false, "conflict" end
            if current and (not Equal(current.value, change.before) or current.deleted ~= change.beforeDeleted) then return false, "invalid-record-state" end
        end
    end
    -- Only publish after every record in the batch has passed validation.
    if Raider.Services.RaidArchive then Raider.Services.RaidArchive.Remember(state,raid,incoming) end
    for _,base in ipairs(remembered) do conflicts.RememberBase(state,base.id,base.key,base.value,base.deleted) end
    if not raid then raid = {records={},log={},logRevision=0}; state.raids[incoming.raidId] = raid end
    state.operations[incoming.id] = incoming
    if anchor then state.bootstrapAnchors[incoming.id]=nil;state.bootstrapAnchorRevision=(state.bootstrapAnchorRevision or 0)+1 end
    if historical and raid.bootstrapMissingOperations then raid.bootstrapMissingOperations=math.max(0,raid.bootstrapMissingOperations-1) end
    if conflicts and historical then conflicts.PublishHistorical(state,incoming)
    elseif conflicts then conflicts.Publish(state,incoming)
    else for _, change in ipairs(incoming.changes) do raid.records[change.key] = {revision=incoming.id,value=change.value,deleted=change.deleted} end end
    if incoming.audit and raid.stateBootstrap and not historical then raid.bootstrapExtraAudit=(raid.bootstrapExtraAudit or 0)+1 end
    if incoming.audit then
        raid.logRevision = raid.logRevision + 1
        raid.log[raid.logRevision] = incoming.id
    end
    if incoming.origin == state.replicaId and incoming.sequence > state.sequence then state.sequence = incoming.sequence end
    if Journal.IndexOperation then Journal.IndexOperation(state,incoming) end
    return true, historical and "history-hydrated" or raid.conflicts and next(raid.conflicts) and "conflict" or "applied"
end

-- The index is transient. Operations are the only durable payload owners;
-- incremental inserts avoid scanning history for every network request.
local syncIndexes=setmetatable({}, {__mode="k"})
local emptyInventory={}
local function GroupKey(raidId,origin) return raidId.."\031"..origin end
local function NewSyncIndex()
    return {groups={},order={},raids={},raidSummaries={}}
end
local function InsertIndex(index,operation)
    local key=GroupKey(operation.raidId,operation.origin)
    local group=index.groups[key]
    if not group then
        group={raidId=operation.raidId,origin=operation.origin,sequences={},ids={},ranges={},high=0}
        index.groups[key]=group;table.insert(index.order,key);table.sort(index.order)
        index.raids[operation.raidId]=index.raids[operation.raidId] or {}
        table.insert(index.raids[operation.raidId],key);table.sort(index.raids[operation.raidId])
    end
    local sequence=operation.sequence
    if group.ids[sequence] then return end
    index.summary=nil
    index.raidSummaries[operation.raidId]=nil
    group.ids[sequence]=operation.id;group.high=math.max(group.high,sequence)
    local position=table.getn(group.sequences)+1
    while position>1 and group.sequences[position-1]>sequence do position=position-1 end
    table.insert(group.sequences,position,sequence)
    local rangePosition=1
    while group.ranges[rangePosition] and group.ranges[rangePosition][2]<sequence-1 do rangePosition=rangePosition+1 end
    local range=group.ranges[rangePosition]
    if range and range[1]<=sequence+1 then range[1]=math.min(range[1],sequence);range[2]=math.max(range[2],sequence)
    else range={sequence,sequence};table.insert(group.ranges,rangePosition,range) end
    local following=group.ranges[rangePosition+1]
    if following and following[1]<=range[2]+1 then range[2]=following[2];table.remove(group.ranges,rangePosition+1) end
end
local function SyncIndex(state)
    local index=syncIndexes[state]
    if not index then
        index=NewSyncIndex();syncIndexes[state]=index
        for _,operation in pairs(state.operations) do InsertIndex(index,operation) end
        for raidId,raid in pairs(state.raids) do
            local archive=raid.archive
            if archive then for id,row in pairs(archive.entries) do InsertIndex(index,{id=id,raidId=raidId,origin=archive.origins[row[1]],sequence=row[2]}) end end
        end
    end
    return index
end
local function ReplaceRaidSyncIndex(state,raidId,replacement)
    operationEpochs[state]=(operationEpochs[state] or 0)+1
    local index=syncIndexes[state]
    if not index then return end
    local oldGroups=index.raids[raidId]
    if oldGroups then
        for _,key in ipairs(oldGroups) do index.groups[key]=nil end
        local write=1
        local count=table.getn(index.order)
        for read=1,count do
            local key=index.order[read]
            if index.groups[key] then index.order[write]=key;write=write+1 end
        end
        for position=count,write,-1 do table.remove(index.order,position) end
    end
    local newGroups=replacement.raids[raidId]
    index.raids[raidId]=newGroups
    for _,key in ipairs(newGroups or emptyInventory) do
        index.groups[key]=replacement.groups[key]
        table.insert(index.order,key)
    end
    if newGroups then table.sort(index.order) end
    -- A whole-inventory page needs the new coverage. Other raids' immutable
    -- per-raid coverage remains valid and ready for a live request.
    index.summary=nil;index.logicalInventory=nil;index.raidSummaries[raidId]=nil
    if index.logicalSummaries then index.logicalSummaries[raidId]=nil end
end
function Journal.IndexRetiredRaid(state,raidId,operationIds)
    local replacement=NewSyncIndex()
    if syncIndexes[state] then
        for _,id in ipairs(operationIds) do InsertIndex(replacement,state.operations[id]) end
    end
    ReplaceRaidSyncIndex(state,raidId,replacement)
end
function Journal.IndexOperation(state,operation)
    operationEpochs[state]=(operationEpochs[state] or 0)+1
    local index=syncIndexes[state];if index then InsertIndex(index,operation) end
end
function Journal.GetSyncSummary(db,offset,limit,priorityRaidId,includeRaid,policyRevision)
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    local index=SyncIndex(state)
    offset=PageNumber(offset,0,0);limit=PageNumber(limit,8,1,32)
    if not index.summary or index.summary.priorityRaidId~=priorityRaidId or index.summary.includeRaid~=includeRaid or index.summary.policyRevision~=policyRevision then
        local summary={priorityRaidId=priorityRaidId,includeRaid=includeRaid,policyRevision=policyRevision,entries={}}
        for pass=1,2 do
            for _,key in ipairs(index.order) do
                local group=index.groups[key]
                if (not includeRaid or includeRaid(group.raidId)) and ((pass==1 and group.raidId==priorityRaidId) or (pass==2 and group.raidId~=priorityRaidId)) then
                    for _,range in ipairs(group.ranges) do
                        table.insert(summary.entries,{raidId=group.raidId,origin=group.origin,first=range[1],last=range[2],high=group.high})
                    end
                end
            end
        end
        index.summary=summary
    end
    local result={schema=1,entries={},total=table.getn(index.summary.entries)}
    for position=offset+1,math.min(result.total,offset+limit) do table.insert(result.entries,Clone(index.summary.entries[position])) end
    if offset+table.getn(result.entries)<result.total then result.nextOffset=offset+table.getn(result.entries) end
    return result
end
-- Live invalidations concern one raid. Do not rebuild or replace the global
-- inventory cache merely to advertise its changed causal frontier.
function Journal.GetRaidSyncInventory(db,raidId)
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    if not Text(raidId,300) then return nil,"invalid-raid-identity" end
    local index=SyncIndex(state)
    if not index.raids[raidId] then return emptyInventory end
    if index.raidSummaries[raidId] then return index.raidSummaries[raidId] end
    local entries={}
    for _,key in ipairs(index.raids[raidId] or {}) do
        local group=index.groups[key]
        for _,range in ipairs(group.ranges) do
            table.insert(entries,{raidId=raidId,origin=group.origin,first=range[1],last=range[2],high=group.high})
        end
    end
    -- Immutable borrowed entries: a later insert replaces only this raid's
    -- cache pointer; in-flight pagination keeps its original frontier.
    index.raidSummaries[raidId]=entries
    return entries
end
function Journal.GetRaidSyncSummary(db,raidId,offset,limit)
    local entries,reason=Journal.GetRaidSyncInventory(db,raidId)
    if not entries then return nil,reason end
    offset=PageNumber(offset,0,0);limit=PageNumber(limit,8,1,32)
    local result={schema=1,entries={},total=table.getn(entries)}
    for position=offset+1,math.min(result.total,offset+limit) do table.insert(result.entries,Clone(entries[position])) end
    if offset+table.getn(result.entries)<result.total then result.nextOffset=offset+table.getn(result.entries) end
    return result
end
-- A transport pagination session borrows this immutable array. New commits
-- invalidate the index pointer, never mutate an already advertised inventory.
function Journal.GetSyncInventory(db,priorityRaidId,includeRaid,policyRevision)
    local page,reason=Journal.GetSyncSummary(db,0,1,priorityRaidId,includeRaid,policyRevision)
    if not page then return nil,reason end
    return SyncIndex(db.raidJournal).summary.entries
end
function Journal.GetMissingRanges(db,summary,limit)
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    if type(summary)~="table" or summary.schema~=1 or type(summary.entries)~="table" or table.getn(summary.entries)>32 then return nil,"invalid-summary" end
    for position in pairs(summary.entries) do if not Integer(position) or position<1 or position>table.getn(summary.entries) then return nil,"invalid-summary" end end
    local index=SyncIndex(state);local result={};limit=PageNumber(limit,16,1,64)
    for position=1,table.getn(summary.entries) do
        local remote=summary.entries[position]
        if type(remote)~="table" or not Text(remote.raidId,300) or not Text(remote.origin,256) or not Integer(remote.first) or remote.first<1 or not Integer(remote.last) or remote.last<remote.first then return nil,"invalid-summary" end
        local group=index.groups[GroupKey(remote.raidId,remote.origin)]
        local cursor=remote.first
        for _,range in ipairs(group and group.ranges or {}) do
            if range[1]>cursor then
                table.insert(result,{raidId=remote.raidId,origin=remote.origin,first=cursor,last=math.min(remote.last,range[1]-1)})
                if table.getn(result)>=limit then return result end
            end
            if range[2]>=cursor then cursor=range[2]+1 end
            if cursor>remote.last then break end
        end
        if cursor<=remote.last then
            table.insert(result,{raidId=remote.raidId,origin=remote.origin,first=cursor,last=remote.last})
            if table.getn(result)>=limit then return result end
        end
    end
    return result
end
function Journal.GetOperationRange(db,raidId,origin,first,limit,last)
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    if not Text(raidId,300) or not Text(origin,256) or not Integer(first) or first<1 then return nil,"invalid-range" end
    local group=SyncIndex(state).groups[GroupKey(raidId,origin)]
    if not group then return {},nil,0 end
    limit=PageNumber(limit,1,1,32);last=tonumber(last) or group.high
    if not Integer(last) or last<first then return nil,"invalid-range" end
    local lo,hi=1,table.getn(group.sequences)+1
    while lo<hi do local middle=math.floor((lo+hi)/2);if group.sequences[middle] and group.sequences[middle]<first then lo=middle+1 else hi=middle end end
    local result={};local nextSequence
    while group.sequences[lo] and group.sequences[lo]<=last and table.getn(result)<limit do
        local sequence=group.sequences[lo]
        table.insert(result,Clone(Operation(state,group.ids[sequence])));nextSequence=sequence+1;lo=lo+1
    end
    return result,nextSequence,group.high
end

function Journal.IsCheckpointOperation(db,operation)
    if operation.compacted then return true end
    local state=Journal.Ensure(db);if not state then return false end
    for _,change in ipairs(operation.changes or {}) do
        for _,id in ipairs(change.bases or (change.base and {change.base} or {})) do
            local parent=Operation(state,id)
            if parent and parent.compacted then return true end
        end
    end
    return false
end

MakeMarker=function(operation)
    local marker={schema=operation.schema,id=operation.id,origin=operation.origin,sequence=operation.sequence,raidId=operation.raidId,
        author=operation.author,timestamp=operation.timestamp,kind=operation.kind,audit=false,compacted=true,
        fingerprint=Journal.Fingerprint(operation),changes={}}
    for _,change in ipairs(operation.changes) do
        table.insert(marker.changes,{key=change.key,base=change.base,bases=Clone(change.bases),deleted=change.deleted,valueFingerprint=Journal.Fingerprint(change.value)})
    end
    return marker
end
Journal.CheckpointMarker=function(operation) return MakeMarker(operation) end
local function RetainedSize(value)
    local kind=type(value)
    if kind=="string" then return string.len(value)+16 end
    if kind~="table" then return 8 end
    local size=40
    for key,entry in pairs(value) do size=size+16+RetainedSize(key)+RetainedSize(entry) end
    return size
end

local transferProtection=setmetatable({}, {__mode="k"})
local transferValues=setmetatable({}, {__mode="k"})
local function SmallerMarker(operation)
    local cached=transferValues[operation] or {};transferValues[operation]=cached
    if cached.marker==nil then
        local marker=MakeMarker(operation)
        cached.marker=RetainedSize(marker)<RetainedSize(operation) and marker or false
    end
    return cached.marker
end
local function ProtectedTransfers(state,raid)
    local ids=raid.operationIds or {};local count=table.getn(ids)
    local resolver=referenceResolvers[state]
    local cached=transferProtection[raid]
    if cached and cached.resolver==resolver and cached.count==count and cached.last==ids[count] and cached.logRevision==raid.logRevision
        and cached.statusRevision==raid.logStatusRevision then return cached.ids end
    local protected={}
    for _,heads in pairs(raid.heads or {}) do for id in pairs(heads) do protected[id]=true end end
    for _,record in pairs(raid.records or {}) do if record.revision then protected[record.revision]=true end end
    for _,id in ipairs(raid.log or {}) do protected[id]=true end
    for _,conflict in pairs(raid.conflicts or {}) do for _,id in ipairs(conflict.operationIds or conflict.heads) do protected[id]=true end end
    local direct={};for id in pairs(protected) do direct[id]=true end
    for id in pairs(direct) do
        local operation=Operation(state,id)
        for _,change in ipairs(operation and operation.changes or {}) do
            for _,base in ipairs(change.bases or (change.base and {change.base} or {})) do protected[base]=true end
        end
    end
    if resolver then
        local pending={};for id in pairs(protected) do table.insert(pending,id) end
        local visited={}
        while table.getn(pending)>0 do
            local id=table.remove(pending)
            if not visited[id] then
                visited[id]=true;local operation=Operation(state,id)
                if operation and not operation.compacted then
                    for _,dependency in ipairs(resolver(operation) or {}) do if not protected[dependency] then protected[dependency]=true;table.insert(pending,dependency) end end
                end
            end
        end
    end
    transferProtection[raid]={resolver=resolver,ids=protected,count=count,last=ids[count],logRevision=raid.logRevision,statusRevision=raid.logStatusRevision}
    return protected
end
local function WireValue(state,operation)
    local cached=transferValues[operation]
    if cached and cached.wire~=nil then return cached.wire or operation end
    local wire
    for position,change in ipairs(operation.changes) do
        if type(change.before)=="table" and change.base then
            local base=Operation(state,change.base)
            if base and not base.compacted then
                if not wire then
                    wire={};for field,value in pairs(operation) do if field~="changes" then wire[field]=value end end
                    wire.changes={};for index,item in ipairs(operation.changes) do wire.changes[index]=item end
                end
                local compact={}
                for field,value in pairs(change) do if field~="before" then compact[field]=value end end
                compact.beforeReference=true;wire.changes[position]=compact
            end
        end
    end
    cached=cached or {};cached.wire=wire or false;transferValues[operation]=cached
    return wire or operation
end
-- Internal transport borrows immutable operation data; it must never mutate
-- the returned value. Durable/public GetOperation and GetOperationRange keep
-- their defensive-copy contract. Restore requests always receive full values.
function Journal.GetTransferOperation(db,id,restore)
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    local operation=Operation(state,id);if not operation then return nil end
    if operation.compacted then return operation,true end
    if restore then return operation,Journal.IsCheckpointOperation(db,operation) end
    local conflicts=Raider.Services.RaidConflict
    if conflicts then conflicts.Ensure(state) end
    local raid=state.raids[operation.raidId]
    if conflicts and raid and not Journal.RetainsOperationBody(operation) and not ProtectedTransfers(state,raid)[id] then
        local marker=SmallerMarker(operation)
        if marker then return marker,true end
    end
    -- A parent sent as a marker no longer owns the value needed to expand a
    -- reference. Keep full before values in its first retained descendant.
    local protected=conflicts and raid and ProtectedTransfers(state,raid)
    for _,change in ipairs(operation.changes) do
        for _,baseId in ipairs(change.bases or (change.base and {change.base} or {})) do
            local base=Operation(state,baseId)
            if base and (base.compacted or protected and not base.audit and not base.resolution and not protected[baseId]) then return operation,true end
        end
    end
    return WireValue(state,operation),Journal.IsCheckpointOperation(db,operation)
end
function Journal.ExpandTransferOperation(db,wire)
    if type(wire)~="table" or type(wire.changes)~="table" then return nil,"invalid-operation" end
    -- A marker has its own strict checkpoint validator and contains no before.
    if wire.compacted then return wire end
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    local expanded
    for index,change in pairs(wire.changes) do
        if type(change)~="table" then return nil,"invalid-change" end
        if change.beforeReference~=nil then
            if change.beforeReference~=true or type(change.base)~="string" or change.bases~=nil or change.before~=nil then return nil,"invalid-before-reference" end
            local previous=Operation(state,change.base)
            if previous and previous.raidId~=wire.raidId then return nil,"invalid-dependency" end
            local value
            if previous and previous.raidId==wire.raidId and not previous.compacted then
                for _,baseChange in ipairs(previous.changes) do if baseChange.key==change.key then value=baseChange;break end end
            else
                -- A duplicate may arrive after its obsolete parent was compacted.
                -- The already validated immutable operation owns the exact before.
                local known=Operation(state,wire.id)
                if known and not known.compacted and known.raidId==wire.raidId then
                    for _,knownChange in ipairs(known.changes) do if knownChange.key==change.key and knownChange.base==change.base then value={value=knownChange.before,deleted=knownChange.beforeDeleted};break end end
                end
                if not value then return nil,previous and "checkpoint-required" or "missing-dependency" end
            end
            if not value or value.deleted~=change.beforeDeleted then return nil,"invalid-before-reference" end
            if not expanded then expanded={};for key,entry in pairs(wire) do if key~="changes" then expanded[key]=entry end end;expanded.changes={};for key,entry in pairs(wire.changes) do expanded.changes[key]=entry end end
            local entry={};for field,item in pairs(change) do if field~="beforeReference" then entry[field]=item end end
            entry.before=value.value;expanded.changes[index]=entry
        end
    end
    return expanded or wire
end
function Journal.GetTransferRange(db,raidId,origin,first,limit,last)
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    if not Text(raidId,300) or not Text(origin,256) or not Integer(first) or first<1 then return nil,"invalid-range" end
    local group=SyncIndex(state).groups[GroupKey(raidId,origin)]
    if not group then return {},nil,0 end
    limit=PageNumber(limit,16,1,16);last=tonumber(last) or group.high
    if not Integer(last) or last<first then return nil,"invalid-range" end
    local lo,hi=1,table.getn(group.sequences)+1
    while lo<hi do local middle=math.floor((lo+hi)/2);if group.sequences[middle] and group.sequences[middle]<first then lo=middle+1 else hi=middle end end
    local result={};local nextSequence
    while group.sequences[lo] and group.sequences[lo]<=last and table.getn(result)<limit do
        local sequence=group.sequences[lo];local operation,checkpoint=Journal.GetTransferOperation(db,group.ids[sequence])
        table.insert(result,{operation=operation,checkpoint=checkpoint and true or nil});nextSequence=sequence+1;lo=lo+1
    end
    return result,nextSequence,group.high
end

function Journal.ApplyCheckpointEntry(db,entry)
    if type(entry)~="table" then return false,"invalid-checkpoint-entry" end
    if not entry.compacted then return Journal.Apply(db,entry,true) end
    local marker,reason=Bounded(entry)
    if not marker then return false,reason end
    local retired=db.raidJournal and db.raidJournal.raids[marker.raidId]
    if retired and retired.tombstone then
        if not StateMarker(marker) then return false,"invalid-checkpoint-marker" end
        return true,"session-retired"
    end
    local fields={schema=true,id=true,origin=true,sequence=true,raidId=true,author=true,timestamp=true,kind=true,audit=true,compacted=true,fingerprint=true,changes=true}
    for key in pairs(marker) do if not fields[key] then return false,"invalid-checkpoint-marker" end end
    if marker.schema~=1 or marker.compacted~=true or marker.audit~=false or not Text(marker.fingerprint,100)
        or not Text(marker.origin,256) or not Integer(marker.sequence) or marker.sequence<1
        or marker.id~=marker.origin..":op:"..marker.sequence or not Text(marker.raidId,300)
        or not Text(marker.author,96) or not Integer(marker.timestamp) or not Text(marker.kind,64)
        or type(marker.changes)~="table" or table.getn(marker.changes)<1 or table.getn(marker.changes)>Journal.limits.changes then return false,"invalid-checkpoint-marker" end
    local changeCount=table.getn(marker.changes)
    for key in pairs(marker.changes) do if not Integer(key) or key<1 or key>changeCount then return false,"invalid-checkpoint-marker" end end
    local state;state,reason=Journal.Ensure(db);if not state then return false,reason end
    local anchor=state.bootstrapAnchors and state.bootstrapAnchors[marker.id]
    if anchor and not anchor.compacted then
        if anchor.audit or not Equal(MakeMarker(anchor),marker) then return false,"operation-id-collision" end
        return Journal.Apply(db,anchor,true)
    elseif anchor and not Equal(anchor,marker) then return false,"operation-id-collision"
    end
    local existing=state.operations[marker.id] or Raider.Services.RaidArchive and Raider.Services.RaidArchive.Lookup(state,marker.id)
    if existing then
        local expected=existing.compacted and existing or (not existing.audit and MakeMarker(existing))
        if not expected or not Equal(expected,marker) then return false,"operation-id-collision" end
        return true,"duplicate"
    end
    local keys={}
    for position=1,changeCount do
        local change=marker.changes[position]
        if type(change)~="table" then return false,"invalid-checkpoint-marker" end
        for key in pairs(change) do if key~="key" and key~="base" and key~="bases" and key~="deleted" and key~="valueFingerprint" then return false,"invalid-checkpoint-marker" end end
        if not Text(change.key,256) or keys[change.key] or not Text(change.valueFingerprint,100)
            or change.value~=nil or change.before~=nil or (change.deleted~=nil and change.deleted~=true)
            or change.base and change.bases then return false,"invalid-checkpoint-marker" end
        keys[change.key]=true
        local parents=change.bases or (change.base and {change.base} or {})
        if type(parents)~="table" or table.getn(parents)>64 or change.bases and table.getn(parents)<1 then return false,"invalid-checkpoint-marker" end
        for key in pairs(parents) do if not Integer(key) or key<1 or key>table.getn(parents) then return false,"invalid-checkpoint-marker" end end
        local previous
        for _,id in ipairs(parents) do
            if not Text(id,300) or previous and previous>=id then return false,"invalid-checkpoint-marker" end
            local parent=Operation(state,id)
            if not parent then return false,"missing-dependency" end
            if parent.raidId~=marker.raidId then return false,"invalid-dependency" end
            local touchesKey=false
            for _,parentChange in ipairs(parent.changes) do if parentChange.key==change.key then touchesKey=true;break end end
            if not touchesKey then return false,"invalid-dependency" end
            previous=id
        end
    end
    local conflicts=Raider.Services.RaidConflict
    if not conflicts then return false,"checkpoint-engine-unavailable" end
    conflicts.Ensure(state)
    if not state.raids[marker.raidId] then state.raids[marker.raidId]={records={},log={},logRevision=0} end
    state.operations[marker.id]=marker
    local raid=state.raids[marker.raidId]
    local historical=Covered(raid,marker)
    if historical then
        conflicts.PublishHistorical(state,marker)
        if raid.bootstrapMissingOperations then raid.bootstrapMissingOperations=math.max(0,raid.bootstrapMissingOperations-1) end
    else conflicts.PublishMarker(state,marker) end
    if marker.origin==state.replicaId and marker.sequence>state.sequence then state.sequence=marker.sequence end
    Journal.IndexOperation(state,marker)
    return true,historical and "history-hydrated" or "checkpoint-marker"
end

-- Silent superseded loot observations can travel as causal markers even when no
-- second recorder was online. Current values, audit and reference dependencies
-- remain full; checkpoint replay retains identity and late-fork validation.
local function CompactionPending(db,id)
    return db.raidSyncProjectionPending and db.raidSyncProjectionPending[id]
        or db.raidSyncPendingFrontiers and next(db.raidSyncPendingFrontiers[id] or {})~=nil
end
local function ProtectCompaction(job,id)
    if id and not job.protected[id] then
        job.protected[id]=true;table.insert(job.pending,id)
    end
end
function Journal.BeginCompaction(db,raidId,confirmed)
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    local conflicts=Raider.Services.RaidConflict
    if not conflicts then return nil,"checkpoint-engine-unavailable" end
    conflicts.Ensure(state)
    local raid=state.raids[raidId]
    if CompactionPending(db,raidId) then return nil,"compaction-catchup-pending" end
    if conflicts.IsReconciling(state,raidId) then return nil,"compaction-reconciliation-pending" end
    return {db=db,state=state,raidId=raidId,raid=raid,count=raid and table.getn(raid.operationIds or {}) or 0,
        revision=raid and raid.stateRevision,logRevision=raid and raid.logRevision,statusRevision=raid and raid.logStatusRevision,
        resolver=referenceResolvers[state],confirmed=confirmed,phase="roots",root=1,key=nil,
        protected={},pending={},parent=1,resolve=1,cursor=1,
        report={compacted=0,retained=0,pendingConfirmation=0,scanned=0}}
end
function Journal.StepCompaction(job,budget)
    if job.done then return true,job.report,job.failure end
    local raid=job.raid
    if CompactionPending(job.db,job.raidId) or job.db.raidJournal~=job.state or job.state.raids[job.raidId]~=raid
        or raid and (table.getn(raid.operationIds or {})~=job.count or raid.stateRevision~=job.revision
        or raid.logRevision~=job.logRevision or raid.logStatusRevision~=job.statusRevision)
        or referenceResolvers[job.state]~=job.resolver then
        job.done=true;job.failure="compaction-source-changed";return true,job.report,job.failure
    end
    if not raid then job.done=true;return true,job.report end
    budget=PageNumber(budget,8,1,32)
    for unit=1,budget do
        if job.phase=="roots" then
            if job.inner then
                local key,value=next(job.inner,job.innerKey);job.innerKey=key
                if key then ProtectCompaction(job,job.innerMap and key or value) else job.inner=nil;job.innerKey=nil end
            else
                local source=job.root==1 and raid.heads or job.root==2 and raid.records or job.root==3 and raid.log or raid.conflicts
                local key,value=next(source or {},job.key);job.key=key
                if not key then
                    job.root=job.root+1;job.key=nil
                    if job.root>4 then job.phase="parents";job.directCount=table.getn(job.pending) end
                elseif job.root==1 then job.inner=value;job.innerMap=true
                elseif job.root==2 then ProtectCompaction(job,value.revision)
                elseif job.root==3 then ProtectCompaction(job,value)
                else job.inner=value.operationIds or value.heads;job.innerMap=false end
            end
        elseif job.phase=="parents" then
            local id=job.parent<=job.directCount and job.pending[job.parent]
            if id then
                local operation=Operation(job.state,id)
                for _,change in ipairs(operation and operation.changes or {}) do
                    for _,base in ipairs(change.bases or (change.base and {change.base} or {})) do ProtectCompaction(job,base) end
                end
                job.parent=job.parent+1
            else job.phase="references" end
        elseif job.phase=="references" then
            local id=job.pending[job.resolve]
            if id and job.resolver then
                local operation=Operation(job.state,id)
                if operation and not operation.compacted then for _,dependency in ipairs(job.resolver(operation) or {}) do ProtectCompaction(job,dependency) end end
                job.resolve=job.resolve+1
            else
                transferProtection[raid]={resolver=job.resolver,ids=job.protected,count=job.count,last=raid.operationIds[job.count],logRevision=raid.logRevision,statusRevision=raid.logStatusRevision}
                job.phase="scan";job.pending=nil
            end
        else
            local id=raid.operationIds[job.cursor]
            if not id then job.done=true;return true,job.report end
            local operation=job.state.operations[id];job.cursor=job.cursor+1;job.report.scanned=job.report.scanned+1
            if not operation and raid.archive and raid.archive.entries[id] then
                job.report.retained=job.report.retained+1
            elseif not operation then
                job.done=true;job.failure="compaction-source-incomplete";return true,job.report,job.failure
            else
            local acknowledged=operation.origin~=job.state.replicaId or operation.kind=="loot.observe"
                or type(job.confirmed)=="table" and (tonumber(job.confirmed[operation.origin]) or 0)>=operation.sequence
            if not job.protected[id] and not operation.compacted and not Journal.RetainsOperationBody(operation) and acknowledged then
                local marker=SmallerMarker(operation)
                if marker then
                    job.state.operations[id]=marker;job.report.compacted=job.report.compacted+1
                else job.report.retained=job.report.retained+1 end
                -- Hash/copy at most one payload per slice, even with a larger unit budget.
                return false,job.report
            else
                job.report.retained=job.report.retained+1
                if not job.protected[id] and not operation.compacted and not Journal.RetainsOperationBody(operation) and not acknowledged then
                    job.report.pendingConfirmation=job.report.pendingConfirmation+1
                end
            end
            end
        end
    end
    return false,job.report
end
function Journal.Compact(db,raidId,confirmed)
    local job,reason=Journal.BeginCompaction(db,raidId,confirmed);if not job then return nil,reason end
    while true do
        local done,report,failure=Journal.StepCompaction(job,32)
        if done then if failure then return nil,failure end;return report end
    end
end
function Journal.GetCheckpointPage(db,raidId,offset,limit)
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    local conflicts=Raider.Services.RaidConflict;if not conflicts then return nil,"checkpoint-engine-unavailable" end;conflicts.Ensure(state)
    local raid=state.raids[raidId];local ids=raid and raid.operationIds or {}
    offset=PageNumber(offset,0,0);limit=PageNumber(limit,4,1,8)
    local page={schema=1,raidId=raidId,entries={},total=table.getn(ids)}
    for index=offset+1,math.min(page.total,offset+limit) do table.insert(page.entries,Clone(Operation(state,ids[index]))) end
    if offset+table.getn(page.entries)<page.total then page.nextOffset=offset+table.getn(page.entries) end
    return page
end

function Journal.Commit(db, raidId, kind, changes, detail, audit, resolving)
    if not Text(raidId, 300) or not Text(kind, 64) or type(changes) ~= "table" then return false, "invalid-commit" end
    local supplied, failure = Bounded(changes)
    if not supplied then return false, failure end
    local count = table.getn(supplied)
    if count > Journal.limits.changes then return false, "operation-change-limit" end
    for key in pairs(supplied) do
        if not Integer(key) or key < 1 or key > count then return false, "invalid-change-array" end
    end
    local state
    state, failure = Journal.Ensure(db)
    if not state then return false, failure end
    local conflicts=Raider.Services.RaidConflict
    if conflicts then conflicts.Ensure(state) end
    local raid, keys, batch = state.raids[raidId], {}, {}
    if raid and raid.tombstone then return false,"session-retired" end
    local reconciling=conflicts and conflicts.IsReconciling(state,raid)
    for index = 1, count do
        local change = supplied[index]
        if type(change) ~= "table" or not Text(change.key, 256) or keys[change.key]
            or (change.deleted ~= nil and change.deleted ~= true)
            or (change.deleted and change.value ~= nil) or (not change.deleted and change.value == nil) then return false, "invalid-change" end
        for key in pairs(change) do if key ~= "key" and key ~= "value" and key ~= "deleted" then return false, "unknown-commit-field" end end
        keys[change.key] = true
        local current = raid and raid.records[change.key]
        if reconciling then
            local heads=raid.heads and raid.heads[change.key];local id=heads and next(heads)
            if id and not next(heads,id) then current=conflicts.HeadRecord(state,change.key,id)
            elseif id then
                if not resolving then return false,"reconciliation-pending" end
                local ids={};for revision in pairs(heads) do table.insert(ids,revision) end;table.sort(ids)
                current=conflicts.Common(state,change.key,ids)
                if current and current.pendingReconcile then return false,"reconciliation-pending" end
            else current=nil end
        end
        if current and current.conflicted and not resolving then return false,"conflict-requires-resolution" end
        local unchanged = current and current.deleted == change.deleted and Equal(current.value, change.value)
        if not current and change.deleted then unchanged = true end
        if not unchanged or resolving then
            local heads=raid and raid.heads and raid.heads[change.key]
            local bases={};for id in pairs(heads or {}) do table.insert(bases,id) end;table.sort(bases)
            local baseValue=current
            if table.getn(bases)>0 then baseValue=conflicts.Common(state,change.key,bases) end
            if baseValue and baseValue.pendingReconcile then return false,"reconciliation-pending" end
            local entry={key=change.key,base=table.getn(bases)==1 and bases[1] or (not heads and current and current.revision or nil),
                before=baseValue and baseValue.value,beforeDeleted=baseValue and baseValue.deleted,
                value=change.value,deleted=change.deleted}
            if table.getn(bases)>1 then entry.bases=bases;entry.base=nil end
            table.insert(batch,entry)
        end
    end
    if table.getn(batch) == 0 then return true, nil end
    local context = contexts[db] or {}
    local author = context.actor or DefaultActor()
    if not Text(author, 96) then return false, "invalid-author" end
    local timestamp
    timestamp, failure = Now(context)
    if not timestamp then return false, failure end
    if state.sequence >= maxCounter then return false, "sequence-exhausted" end
    if audit~=false and context.auditPolicy then
        local called,enabled=pcall(context.auditPolicy,raidId,kind,db)
        if not called or type(enabled)~="boolean" then return false,"invalid-audit-policy" end
        audit=enabled
    end
    local sequence = state.sequence + 1
    local operation = {schema=Journal.schema,id=state.replicaId .. ":op:" .. sequence,origin=state.replicaId,
        sequence=sequence,raidId=raidId,author=author,timestamp=timestamp,kind=kind,changes=batch,detail=detail,audit=audit ~= false,resolution=resolving and true or nil}
    local applied
    applied, failure = Journal.Apply(db, operation)
    if not applied then return false, failure end
    return true, Clone(state.operations[operation.id])
end

function Journal.GetRecord(db, raidId, key)
    local state, failure = Journal.Ensure(db)
    if not state then return nil, failure end
    local raid = state.raids[raidId]
    return raid and Clone(raid.records[key]) or nil
end

-- A fresh copy may exceed one operation's bounds. Stage only its new identity,
-- then publish locally once. The seed chain makes the final metadata depend on
-- every preceding part, so receivers cannot expose a half-imported session.
function Journal.CommitNewRaid(db, raidId, kind, changes, detail, audit, validate)
    if (kind~="raid.save" and kind~="raid.start") or not Text(raidId,300)
        or type(changes)~="table" or getmetatable(changes) or type(validate)~="function" then return false,"invalid-raid-seed" end
    local state,failure=Journal.Ensure(db)
    if not state then return false,failure end
    if state.raids[raidId] then return false,"raid-seed-already-exists" end
    local records,keys,metadata={},{},nil
    local count=table.getn(changes)
    for index in pairs(changes) do
        if not Integer(index) or index<1 or index>count then return false,"invalid-change-array" end
    end
    for _,change in ipairs(changes) do
        if type(change)~="table" or not Text(change.key,256) or keys[change.key] or change.key=="raid:seed" then return false,"invalid-change" end
        keys[change.key]=true
        if change.key=="raid:metadata" then metadata=change else table.insert(records,change) end
    end
    if not metadata or metadata.deleted then return false,"raid-seed-metadata-required" end
    local context=contexts[db] or {}
    if audit~=false and context.auditPolicy then
        local called,enabled=pcall(context.auditPolicy,raidId,kind,db)
        if not called or type(enabled)~="boolean" then return false,"invalid-audit-policy" end
        audit=enabled
    end
    local staged={raidJournal={schema=state.schema,replicaId=state.replicaId,sequence=state.sequence,
        identitySequence=state.identitySequence,raids={},operations={}}}
    Journal.Ensure(staged,context)
    local operations,offset,part={},1,0
    local function CommitPart(batch,final)
        table.insert(batch,{key="raid:seed",value={part=part+1,complete=final}})
        local operationKind=final and kind or "raid.seed"
        local valid,reason=validate({kind=operationKind,changes=batch})
        if not valid then return false,reason end
        local ok,operation=Journal.Commit(staged,raidId,operationKind,batch,final and detail or nil,final and audit~=false or false)
        if not ok then return false,operation end
        valid,reason=validate(operation)
        if not valid then return false,reason end
        part=part+1;table.insert(operations,operation)
        return true,operation
    end
    while offset<=table.getn(records) do
        local size=math.min(64,table.getn(records)-offset+1)
        while true do
            local batch={};for index=offset,offset+size-1 do table.insert(batch,records[index]) end
            local ok,reason=CommitPart(batch,false)
            if ok then offset=offset+size;break end
            if size==1 or (reason~="operation-node-limit" and reason~="operation-byte-limit") then return false,reason end
            size=math.floor(size/2)
        end
    end
    local ok,operation=CommitPart({metadata},true)
    if not ok then return false,operation end
    state.raids[raidId]=staged.raidJournal.raids[raidId]
    state.sequence=staged.raidJournal.sequence
    for _,entry in ipairs(operations) do
        state.operations[entry.id]=staged.raidJournal.operations[entry.id]
        Journal.IndexOperation(state,entry)
    end
    return true,operation
end

function Journal.GetOperation(db, id)
    local state, failure = Journal.Ensure(db)
    if not state then return nil, failure end
    return Clone(Operation(state,id))
end

-- Allocation duplicate detection only needs provenance, not a copy of every
-- change (and its before/after values) in the originating operation.
function Journal.GetOperationOrigin(db, id)
    local state, failure = Journal.Ensure(db)
    if not state then return nil, failure end
    local operation=Operation(state,id)
    return operation and operation.origin
end

function Journal.GetRevision(db, raidId)
    local state, failure = Journal.Ensure(db)
    if not state then return nil, failure end
    local raid = state.raids[raidId]
    return raid and (raid.logRevision+(raid.logStatusRevision or 0)) or 0
end

local function VisibleChange(operation,index)
    local count,selected=0,nil
    for _,change in ipairs(operation.changes) do
        if change.key~="raid:seed" then
            count=count+1
            if count==index then selected=change end
        end
    end
    return selected,count
end

function Journal.GetChange(db, operationId, index)
    local state, failure = Journal.Ensure(db)
    if not state then return nil, failure end
    local operation = Operation(state,operationId)
    if not operation then return nil, 0 end
    local selected,count = VisibleChange(operation,index)
    if not Integer(index) or index < 1 or index > count then return nil, count end
    local change=Clone(selected)
    local conflicts=Raider.Services.RaidConflict
    change.status=conflicts and conflicts.AuditStatus(state,state.raids[operation.raidId],operationId,change.key) or "accepted"
    change.operationStatus=conflicts and conflicts.AuditStatus(state,state.raids[operation.raidId],operationId) or "accepted"
    return change, count
end

local function PageBounds(total, offset, limit)
    offset, limit = tonumber(offset), tonumber(limit)
    if not Finite(offset) then offset = 0 end
    if not Finite(limit) then limit = 25 end
    offset = math.max(0, math.floor(offset))
    limit = math.max(1, math.min(Journal.limits.page, math.floor(limit)))
    local first = math.max(0, total - offset)
    return first, math.max(1, first - limit + 1)
end

function Journal.GetLogSummary(db, raidId, offset, limit)
    local state, failure = Journal.Ensure(db)
    if not state then return nil, failure end
    local raid = state.raids[raidId]
    if not raid then return {}, 0 end
    local total, page = raid.logRevision, {}
    local first, last = PageBounds(total, offset, limit)
    for index = first, last, -1 do
        local operation = Operation(state,raid.log[index])
        local conflicts=Raider.Services.RaidConflict
        local _,changeCount=VisibleChange(operation)
        table.insert(page, {id=operation.id,raidId=operation.raidId,author=operation.author,
            timestamp=operation.timestamp,kind=operation.kind,detail=Clone(operation.detail),
            changeCount=changeCount,status=conflicts and conflicts.AuditStatus(state,raid,operation.id) or "accepted"})
    end
    return page, total
end

function Journal.GetLog(db, raidId, offset, limit)
    local state, failure = Journal.Ensure(db)
    if not state then return nil, failure end
    local raid = state.raids[raidId]
    if not raid then return {}, 0 end
    local total, page = raid.logRevision, {}
    local first, last = PageBounds(total, offset, limit)
    for index = first, last, -1 do
        table.insert(page, Clone(Operation(state,raid.log[index])))
    end
    return page, total
end

function Journal.GetLatestOperation(db,raidId)
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    local raid=state.raids[raidId];local ids=raid and raid.operationIds or {}
    return Operation(state,ids[table.getn(ids)]) or raid and raid.bootstrapLatest and Operation(state,raid.bootstrapLatest)
end
function Journal.GetMissingDependencies(db,operation)
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    local ids={}
    for _,change in ipairs(operation.changes or {}) do
        for _,id in ipairs(change.bases or (change.base and {change.base} or {})) do if not Operation(state,id) then ids[id]=true end end
    end
    local conflicts=Raider.Services.RaidConflict
    if conflicts then for _,id in ipairs(conflicts.MissingContext(state,state.raids[operation.raidId],operation)) do ids[id]=true end end
    local result={};for id in pairs(ids) do table.insert(result,id) end;table.sort(result);return result
end

-- Physical history and current-state coverage are distinct. A state-only relay
-- can recover another officer without claiming it owns the audit payloads.
local HistoryRaidInventory=Journal.GetRaidSyncInventory
local HistorySummary=Journal.GetSyncSummary
local HistoryMissing=Journal.GetMissingRanges
local SkipDeletedPrefix
function Journal.GetHistorySyncInventory(db,priorityRaidId,includeRaid,policyRevision)
    local page,reason=HistorySummary(db,0,1,priorityRaidId,includeRaid,policyRevision)
    if not page then return nil,reason end
    return SyncIndex(db.raidJournal).summary.entries
end
function Journal.GetHistoryMissingRanges(db,summary,limit)
    local state=type(db)=="table" and db.raidJournal
    if type(state)~="table" or type(state.raids)~="table" or type(summary)~="table" or type(summary.entries)~="table" then return HistoryMissing(db,summary,limit) end
    local filtered
    if table.getn(summary.entries)>32 then return nil,"invalid-summary" end
    for position in pairs(summary.entries) do if not Integer(position) or position<1 or position>table.getn(summary.entries) then return nil,"invalid-summary" end end
    for position,entry in ipairs(summary.entries) do
        if type(entry)~="table" or not Text(entry.raidId,300) or not Text(entry.origin,256) or not Integer(entry.first) or entry.first<1 or not Integer(entry.last) or entry.last<entry.first then return nil,"invalid-summary" end
        local first=state.raids[entry.raidId] and state.raids[entry.raidId].tombstone and entry.last+1 or SkipDeletedPrefix(db,entry)
        if first~=entry.first then
            if not filtered then
                filtered={schema=summary.schema,entries={}}
                for index=1,position-1 do table.insert(filtered.entries,summary.entries[index]) end
            end
            if first<=entry.last then table.insert(filtered.entries,{raidId=entry.raidId,origin=entry.origin,first=first,last=entry.last}) end
        elseif filtered then table.insert(filtered.entries,entry) end
    end
    return HistoryMissing(db,filtered or summary,limit)
end
local function MergeCoverage(raidId,left,right,ready,complete)
    local groups,order={},{}
    for pass=1,2 do for _,entry in ipairs(pass==1 and left or right) do
        local group=groups[entry.origin]
        if not group then group={ranges={},high=0};groups[entry.origin]=group;table.insert(order,entry.origin) end
        group.high=math.max(group.high,entry.high or entry.last)
        table.insert(group.ranges,{entry.first,entry.last})
    end end
    table.sort(order);local result={}
    for _,origin in ipairs(order) do
        local group=groups[origin];table.sort(group.ranges,function(a,b)return a[1]<b[1]end)
        local merged={}
        for _,range in ipairs(group.ranges) do
            local previous=merged[table.getn(merged)]
            if previous and range[1]<=previous[2]+1 then previous[2]=math.max(previous[2],range[2]) else table.insert(merged,{range[1],range[2]}) end
        end
        for _,range in ipairs(merged) do table.insert(result,{raidId=raidId,origin=origin,first=range[1],last=range[2],high=group.high,state=ready or nil,historyComplete=complete}) end
    end
    return result
end
function Journal.GetStateStatus(db,raidId)
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    local raid=state.raids[raidId];local bootstrap=raid and raid.stateBootstrap
    return {ready=bootstrap~=nil,historyComplete=not bootstrap or (raid.bootstrapMissingOperations or 0)==0,
        frontiers=bootstrap and bootstrap.frontiers or nil,token=bootstrap and bootstrap.token or nil,
        auditCount=bootstrap and (bootstrap.auditCount+(raid.bootstrapExtraAudit or 0)) or raid and raid.logRevision or 0,
        revision=raid and (raid.stateRevision or tostring(table.getn(raid.operationIds or {}))..":"..tostring(raid.logRevision or 0)..":"..tostring(raid.logStatusRevision or 0)) or 0}
end
function Journal.ShouldRequestState(db,raidId,remoteRange)
    local state=Journal.Ensure(db);if not state or not Text(raidId,300) then return false end
    local raid=state.raids[raidId]
    if remoteRange and remoteRange.state==false then return false end
    if not raid or not raid.records or not raid.records["raid:metadata"] then return true end
    if not remoteRange or not remoteRange.first then return raid.stateBootstrap~=nil end
    local missing=Journal.GetMissingRanges(db,{schema=Journal.schema,entries={remoteRange}},64)
    local count=0
    for _,entry in ipairs(missing or {}) do count=count+entry.last-entry.first+1;if count>=32 then return true end end
    return false
end
function Journal.GetRaidSyncInventory(db,raidId)
    local actual,reason=HistoryRaidInventory(db,raidId);if not actual then return nil,reason end
    local state=Journal.Ensure(db);local raid=state.raids[raidId];local bootstrap=raid and raid.stateBootstrap
    if not bootstrap then return actual end
    local index=SyncIndex(state);index.logicalSummaries=index.logicalSummaries or {}
    local cached=index.logicalSummaries[raidId]
    if cached and cached.actual==actual and cached.bootstrap==bootstrap then return cached.entries end
    local entries=MergeCoverage(raidId,actual,bootstrap.frontiers,true,(raid.bootstrapMissingOperations or 0)==0)
    index.logicalSummaries[raidId]={actual=actual,bootstrap=bootstrap,entries=entries}
    return entries
end
function Journal.GetSyncInventory(db,priorityRaidId,includeRaid,policyRevision)
    local actual,reason=Journal.GetHistorySyncInventory(db,priorityRaidId,includeRaid,policyRevision);if not actual then return nil,reason end
    local state=Journal.Ensure(db);local hasBootstrap=false
    for _,raid in pairs(state.raids) do if raid.stateBootstrap then hasBootstrap=true;break end end
    if not hasBootstrap then return actual end
    local index=SyncIndex(state);local cached=index.logicalInventory
    if cached and cached.actual==actual and cached.priority==priorityRaidId and cached.filter==includeRaid and cached.policy==policyRevision then return cached.entries end
    local ids={};for id in pairs(state.raids) do table.insert(ids,id) end;table.sort(ids)
    local entries={}
    for pass=1,2 do for _,id in ipairs(ids) do
        if (not includeRaid or includeRaid(id)) and ((pass==1 and id==priorityRaidId) or (pass==2 and id~=priorityRaidId)) then
            for _,entry in ipairs(Journal.GetRaidSyncInventory(db,id)) do table.insert(entries,entry) end
        end
    end end
    index.logicalInventory={actual=actual,priority=priorityRaidId,filter=includeRaid,policy=policyRevision,entries=entries}
    return entries
end

local deletionInventories=setmetatable({}, {__mode="k"})
local function HasLocalSavedCopy(db,id)
    for _,field in ipairs({"softReserveHistory","raidStatistics"}) do
        for _,saved in pairs(db[field] and db[field].raids or emptyInventory) do
            if saved.syncRaidId==id then return true end
        end
    end
    return false
end
local function CollectEndedRemovals(state,id,raid)
    local lifecycle=raid.records["raid:lifecycle"]
    if not lifecycle or lifecycle.deleted or lifecycle.value~="ended" or lifecycle.conflicted then return nil end
    local removals={}
    for _,key in ipairs({"saved:snapshot","saved:statistic"}) do
        local record=raid.records[key]
        if record then
            if record.conflicted or record.pendingCheckpoint or not record.deleted and record.value~=false then return nil end
            local operation=record.revision and Operation(state,record.revision)
            if not operation or operation.compacted then return nil end
            for _,change in ipairs(operation.changes) do
                -- A false flag created with the raid has nothing to remove.
                if change.key==key and (change.deleted or change.base or change.bases) then
                    table.insert(removals,{raidId=id,origin=operation.origin,first=operation.sequence,last=operation.sequence,
                        high=operation.sequence,state=false,historyComplete=false})
                end
            end
        end
    end
    if not removals[1] then return nil end
    for key,record in pairs(raid.records) do
        if not record.deleted and (string.find(key,"^archive:saved:") or string.find(key,"^raid:session%-deleted:")
            or string.find(key,"^merge:") or key=="raid:alias-decision") then return nil end
    end
    if removals[2] and removals[1].origin==removals[2].origin and removals[1].first==removals[2].first then removals[2]=nil end
    table.sort(removals,function(a,b) if a.origin==b.origin then return a.first<b.first end return a.origin<b.origin end)
    return removals
end
local function CollectDeletionRanges(db,state,id,raid)
    local deletions
    for key,record in pairs(raid.records) do
        if not record.deleted then
            if string.find(key,"^saved:") or string.find(key,"^archive:saved:")
                or string.find(key,"^merge:") or key=="raid:alias-decision" then return nil end
            if string.find(key,"^raid:session%-deleted:") then
                local value=record.value
                local operation=record.revision and Operation(state,record.revision)
                local change=operation and operation.changes[1]
                if type(value)~="table" or value.snapshot or value.statistic or not operation or operation.compacted
                    or operation.kind~="raid.session.delete" or table.getn(operation.changes)~=1
                    or change.key~=key or change.base or change.bases then return nil end
                deletions=deletions or {}
                table.insert(deletions,{raidId=id,origin=operation.origin,first=operation.sequence,last=operation.sequence,
                    high=operation.sequence,state=false,historyComplete=false})
            end
        end
    end
    if not deletions or HasLocalSavedCopy(db,id) then return nil end
    table.sort(deletions,function(a,b) if a.origin==b.origin then return a.first<b.first end return a.origin<b.origin end)
    return deletions
end
local function CachedDeletionInventory(db,id)
    local state=db.raidJournal
    local raid=state.raids[id]
    local conflicts=Raider.Services.RaidConflict
    if not raid or raid.tombstone or next(raid.conflicts or emptyInventory)
        or conflicts and conflicts.IsReconciling(state,raid) then return nil end
    local cached=deletionInventories[raid]
    if not cached or cached.records~=raid.records or cached.revision~=raid.stateRevision
        or cached.snapshots~=db.softReserveHistory or cached.statistics~=db.raidStatistics then
        cached={records=raid.records,revision=raid.stateRevision,snapshots=db.softReserveHistory,statistics=db.raidStatistics}
        if not conflicts or conflicts.GetSessionDeleted(state,raid)~=false then cached.entries=CollectDeletionRanges(db,state,id,raid) end
        if not cached.entries then
            local ended=CollectEndedRemovals(state,id,raid)
            if ended and not HasLocalSavedCopy(db,id) then cached.ended=ended end
        end
        deletionInventories[raid]=cached
    end
    return cached
end
function Journal.GetEndedRemovalInventory(db,id)
    local cached=CachedDeletionInventory(db,id)
    return cached and cached.ended
end

SkipDeletedPrefix=function(db,entry)
    local first=entry.first
    -- Same-origin ranges before a known removal cannot recover that copy.
    -- Other officers can still deliver independent saved data.
    local cached=CachedDeletionInventory(db,entry.raidId)
    for _,deletion in ipairs(cached and (cached.entries or cached.ended) or emptyInventory) do
        if deletion.origin==entry.origin then first=math.max(first,deletion.first) end
    end
    return first
end

-- Advertise removal operations without offering an obsolete roster or
-- changing local history, coverage, or the retirement deadline.
function Journal.GetAdvertisedInventory(db,entries)
    local result,checked=nil,{}
    for index,entry in ipairs(entries) do
        local id=entry.raidId
        if checked[id]==nil then
            local cached=CachedDeletionInventory(db,id)
            local deletions=cached and (cached.entries or cached.ended)
            checked[id]=deletions~=nil
            if deletions then
                if not result then
                    result={}
                    for prior=1,index-1 do table.insert(result,entries[prior]) end
                end
                for _,deletion in ipairs(deletions) do table.insert(result,deletion) end
            end
        end
        if result and not checked[id] then table.insert(result,entry) end
    end
    return result or entries
end

function Journal.GetSyncSummary(db,offset,limit,priorityRaidId,includeRaid,policyRevision)
    local entries,reason=Journal.GetSyncInventory(db,priorityRaidId,includeRaid,policyRevision);if not entries then return nil,reason end
    offset=PageNumber(offset,0,0);limit=PageNumber(limit,8,1,32)
    local result={schema=Journal.schema,entries={},total=table.getn(entries)}
    for index=offset+1,math.min(result.total,offset+limit) do table.insert(result.entries,Clone(entries[index])) end
    if offset+table.getn(result.entries)<result.total then result.nextOffset=offset+table.getn(result.entries) end
    return result
end

-- Operation changes and state imports can both change the logical coverage.
-- Include the journal identity so replacement databases cannot reuse a result.
function Journal.GetSyncCoverageRevision(db)
    local state=Journal.Ensure(db)
    if state then return state, Journal.GetOperationEpoch(state), state.bootstrapAnchorRevision or 0 end
end

function Journal.GetMissingRanges(db,summary,limit)
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    if type(summary)~="table" or summary.schema~=Journal.schema or type(summary.entries)~="table" or table.getn(summary.entries)>32 then return nil,"invalid-summary" end
    for position in pairs(summary.entries) do if not Integer(position) or position<1 or position>table.getn(summary.entries) then return nil,"invalid-summary" end end
    local result={};limit=PageNumber(limit,16,1,64)
    for _,entry in ipairs(summary.entries) do
        if type(entry)~="table" or not Text(entry.raidId,300) or not Text(entry.origin,256) or not Integer(entry.first) or entry.first<1 or not Integer(entry.last) or entry.last<entry.first then return nil,"invalid-summary" end
        local cursor=state.raids[entry.raidId] and state.raids[entry.raidId].tombstone and entry.last+1 or SkipDeletedPrefix(db,entry)
        if cursor<=entry.last then
            for _,range in ipairs(Journal.GetRaidSyncInventory(db,entry.raidId)) do if range.origin==entry.origin then
                if range.first>cursor then
                    local missing={raidId=entry.raidId,origin=entry.origin,first=cursor,last=math.min(entry.last,range.first-1)}
                    if entry.state==false then missing.state=false end
                    table.insert(result,missing)
                    if table.getn(result)>=limit then return result end
                end
                cursor=math.max(cursor,range.last+1);if cursor>entry.last then break end
            end end
            if cursor<=entry.last then
                local missing={raidId=entry.raidId,origin=entry.origin,first=cursor,last=entry.last}
                if entry.state==false then missing.state=false end
                table.insert(result,missing)
                if table.getn(result)>=limit then return result end
            end
        end
    end
    return result
end

function Journal.GetReferenceOperation(db,id)
    local state=Journal.Ensure(db);return state and Operation(state,id)
end
Journal.stateLimits={entries=131072,frontiers=2048,bytes=16777216,heads=64}
local nextStateToken=0
local function StateVersion(raid)
    if raid and raid.stateRevision then return tostring(raid.stateRevision) end
    return tostring(raid and table.getn(raid.operationIds or {}) or 0)..":"..tostring(raid and raid.logRevision or 0)..":"..tostring(raid and raid.logStatusRevision or 0)
end
local function MutationVersion(raid)
    return StateVersion(raid)..":"..tostring(raid and table.getn(raid.operationIds or {}) or 0)..":"..tostring(raid and raid.logRevision or 0)
end

function Journal.HasRaidMetadata(db,raidId)
    if not Text(raidId,300) then return false end
    local state=Journal.Ensure(db)
    local raid=state and state.raids[raidId]
    return (raid and raid.records and raid.records["raid:metadata"]~=nil)==true
end

local function ReplayOperation(state,group,sequence)
    local id=group and group.ids[sequence]
    local operation=id and state.operations[id]
    if operation and not operation.compacted then return operation end
end

-- Only borrow actual indexed operations. A relay can advertise logical state
-- coverage while holding neither the payload nor an applicable checkpoint.
function Journal.GetReplayOperation(db,raidId,origin,sequence)
    if not Text(raidId,300) or not Text(origin,256) or not Integer(sequence) then return nil end
    local state=Journal.Ensure(db);if not state then return nil end
    return ReplayOperation(state,SyncIndex(state).groups[GroupKey(raidId,origin)],sequence)
end

local rangePlanSamples,rangePlanNodes=128,8192
local function EstimatedNodeBytes(value)
    local kind=type(value)
    if kind=="string" then return string.len(value)+4 end
    if kind=="number" then return 12 end
    if kind=="table" then return 6 end
    return 2
end
local function EstimateValue(value)
    local frames={}
    if type(value)=="table" then frames[1]={value=value} end
    return {frames=frames,bytes=EstimatedNodeBytes(value)}
end
local function EstimateUnit(measure)
    local frames=measure.frames;local depth=table.getn(frames);local frame=frames[depth]
    if not frame then return true end
    local key,value=next(frame.value,frame.key)
    frame.key=key
    if not key then frames[depth]=nil
    else
        measure.bytes=measure.bytes+EstimatedNodeBytes(key)+EstimatedNodeBytes(value)
        if type(value)=="table" then frames[depth+1]={value=value} end
    end
    return depth==1 and not key
end

function Journal.BeginRangeTransferPlan(db,raidId,origin,first,last,pricing,requiredLast)
    requiredLast=requiredLast or first
    if not Text(raidId,300) or not Text(origin,256) or not Integer(first) or first<1 or not Integer(last) or last<first then
        return nil,"invalid-range"
    end
    if not Integer(requiredLast) or requiredLast<first or requiredLast>last or requiredLast-first>=rangePlanSamples
        or type(pricing)~="function" then return nil,"invalid-range-plan" end
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    local raid=state.raids[raidId];if not raid then return nil,"state-source-incomplete" end
    local version=MutationVersion(raid);local records=raid.records or emptyInventory
    local group=SyncIndex(state).groups[GroupKey(raidId,origin)]
    local count=last-first+1
    local sampleCount=math.min(rangePlanSamples,count)
    local prefix=requiredLast-first+1
    local retained=raid.archive~=nil or raid.tombstone
    local hasConflict=next(raid.conflicts or emptyInventory)~=nil
    local samples,headBytes={},{}
    local scale=count/sampleCount
    local job={verified=0,sample=0,nodes=0,updates=0,projection=256,history=0,headCredit=0,headCount=0}
    local function Complete(decision,reason)
        job.decision=decision;job.reason=reason
        return true,decision,reason
    end

    function job:Step(budget)
        if self.decision then return true,self.decision,self.reason end
        if db.raidJournal~=state or state.raids[raidId]~=raid or (raid.records or emptyInventory)~=records or MutationVersion(raid)~=version then
            return Complete("updates","range-plan-stale")
        end
        for unit=1,PageNumber(budget,32,1,128) do
            if self.verified<prefix then
                if not ReplayOperation(state,group,first+self.verified) then return Complete("state") end
                self.verified=self.verified+1
            elseif hasConflict then
                return Complete("updates")
            elseif self.measure then
                self.nodes=self.nodes+1
                if self.nodes>=rangePlanNodes then return Complete("updates") end
                if EstimateUnit(self.measure) then
                    local bytes=self.measure.bytes
                    if self.operation then
                        local operation=self.operation
                        -- Old silent operations can be represented by markers
                        -- after state arrives. Audit payloads remain full.
                        local historyCost=Journal.RetainsOperationBody(operation) and bytes
                            or math.min(bytes,180+table.getn(operation.changes)*128)
                        samples[operation.id]={bytes=bytes,history=historyCost}
                        self.history=self.history+historyCost
                        self.updates=self.updates+bytes
                    else self.projection=self.projection+bytes end
                    self.measure=nil;self.operation=nil
                end
            elseif self.sample<sampleCount then
                -- The first slice was verified separately. Spread the size
                -- samples evenly over longer ranges.
                local offset=self.sample
                if sampleCount<count then
                    offset=math.floor(offset/(sampleCount-1)*(count-1))
                end
                local operation=ReplayOperation(state,group,first+math.min(count-1,offset))
                if not operation then return Complete("state") end
                self.sample=self.sample+1;self.operation=operation;self.measure=EstimateValue(operation)
            else
                if not self.totalUpdates then
                    self.totalUpdates=self.updates*scale
                    if retained then
                        local operations=table.getn(raid.operationIds or emptyInventory)
                        -- A retained export includes every indexed operation.
                        -- Estimate older checkpoint entries and allow for
                        -- shared strings across entries in a snapshot page.
                        self.projection=self.projection+math.max(0,operations-count)*150+self.totalUpdates*0.8
                    end
                end
                if not pricing(self.totalUpdates,count,self.projection,0,0) then return Complete("updates") end
                local key,record=next(records,self.key)
                self.key=key
                if key then
                    self.projection=self.projection+112+string.len(key)+2*string.len(record.revision or "")
                    if not retained and record.revision and not headBytes[record.revision] then
                        headBytes[record.revision]=true
                        local sample=samples[record.revision]
                        local operation=Operation(state,record.revision)
                        if sample then
                            self.projection=self.projection+sample.bytes
                            self.headCredit=self.headCredit+sample.history
                            self.headCount=self.headCount+1
                        elseif operation and not operation.compacted then self.measure=EstimateValue(operation)
                        else self.measure=EstimateValue(record.value) end
                    elseif not record.revision then self.measure=EstimateValue(record.value) end
                    self.nodes=self.nodes+1
                    if self.nodes>=rangePlanNodes then return Complete("updates") end
                else
                    local historyBytes,historyCount=0,0
                    if not retained then
                        historyBytes=math.max(0,self.history*scale-self.headCredit)
                        historyCount=count-self.headCount
                    end
                    return Complete(pricing(self.totalUpdates,count,self.projection,historyBytes,historyCount) and "state" or "updates")
                end
            end
        end
        return false
    end
    return job
end
local function StateRecord(operation,key)
    local changes=operation and operation.changes
    if not changes then return nil end
    for _,change in ipairs(changes) do if change.key==key then return change end end
end
local function StateSorted(set)
    local result={};for key in pairs(set or {}) do table.insert(result,key) end;table.sort(result);return result
end
local markerKeys={schema=true,id=true,origin=true,sequence=true,raidId=true,author=true,timestamp=true,kind=true,audit=true,compacted=true,fingerprint=true,changes=true}
StateMarker=function(marker)
    if type(marker)~="table" then return false end
    for key in pairs(marker) do if not markerKeys[key] then return false end end
    if marker.schema~=1 or marker.compacted~=true or marker.audit~=false or not Text(marker.fingerprint,100)
        or not Text(marker.origin,256) or not Integer(marker.sequence) or marker.sequence<1 or marker.id~=marker.origin..":op:"..marker.sequence
        or not Text(marker.raidId,300) or not Text(marker.author,96) or not Integer(marker.timestamp) or not Text(marker.kind,64)
        or type(marker.changes)~="table" or table.getn(marker.changes)<1 or table.getn(marker.changes)>Journal.limits.changes then return false end
    local keys={}
    for key in pairs(marker.changes) do if not Integer(key) or key<1 or key>table.getn(marker.changes) then return false end end
    for _,change in ipairs(marker.changes) do
        if type(change)~="table" or not Text(change.key,256) or keys[change.key] or not Text(change.valueFingerprint,100)
            or change.deleted~=nil and change.deleted~=true or change.base and change.bases then return false end
        keys[change.key]=true
        for key in pairs(change) do if key~="key" and key~="base" and key~="bases" and key~="deleted" and key~="valueFingerprint" then return false end end
        local parents=change.bases
        if parents then
            if type(parents)~="table" or table.getn(parents)<1 or table.getn(parents)>64 then return false end
            for key in pairs(parents) do if not Integer(key) or key<1 or key>table.getn(parents) then return false end end
            local previous
            for _,id in ipairs(parents) do if not Text(id,300) or previous and id<=previous then return false end;previous=id end
        elseif change.base and not Text(change.base,300) then return false end
    end
    return true
end
local function SourceReady(db,raidId,raid)
    local conflicts=Raider.Services.RaidConflict
    return raid and not (conflicts and conflicts.IsReconciling(db.raidJournal,raid)) and (raid.stateBootstrap or not (db.raidSyncPendingFrontiers and next(db.raidSyncPendingFrontiers[raidId] or {})))
end
local ValidateStateManifest
function Journal.BeginStateExport(db,raidId,options)
    options=options or {};local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    options.dependencies=options.dependencies or referenceResolvers[state]
    local conflicts=Raider.Services.RaidConflict;if conflicts then conflicts.Ensure(state) end
    local raid=state.raids[raidId]
    if not SourceReady(db,raidId,raid) then return nil,"state-source-incomplete" end
    local archiveService=Raider.Services.RaidArchive
    nextStateToken=nextStateToken+1
    local entries,required,selected,historyIndexes={}, {},{},{}
    local token=state.replicaId..":state:"..nextStateToken
    local version=StateVersion(raid)
    local job={phase="records",key=nil,operationIndex=1,conflictKey=nil}
    local frontierSource=Journal.GetRaidSyncInventory(db,raidId)
    local manifest={schema=1,raidId=raidId,token=token,frontiers={},auditCount=math.max(raid.logRevision or 0,raid.stateBootstrap and (raid.stateBootstrap.auditCount+(raid.bootstrapExtraAudit or 0)) or 0),entries=0}
    if raid.archive or raid.tombstone then manifest.retained=true;manifest.operationCount=table.getn(raid.operationIds);manifest.retainedAt=raid.archive and raid.archive.createdAt or raid.retiredAt;manifest.retired=raid.tombstone end
    local function Require(id)
        if id and not required[id] then required[id]=true;table.insert(selected,id) end
    end
    function job:Step(limit)
        if self.result then return true,self.result end
        if state.raids[raidId]~=raid or StateVersion(raid)~=version then return true,nil,"state-source-changed" end
        local archive=archiveService and raid.archive
        limit=PageNumber(limit,32,1,128)
        while limit>0 do
            limit=limit-1
            if self.phase=="records" then
                local key,record=next(raid.records,self.key);self.key=key
                if not key then self.phase="conflicts"
                else
                    if record.pendingCheckpoint then return true,nil,"state-source-incomplete" end
                    local heads=StateSorted(raid.heads[key]);local payload={kind="record",key=key,heads=heads,record={revision=record.revision,deleted=record.deleted,conflicted=record.conflicted}}
                    for _,id in ipairs(heads) do Require(id) end
                    if record.revision then
                        local owner=StoredOperation(state,record.revision)
                        -- Check archived ownership in the packed row. Decode
                        -- the full marker once, when writing its own entry.
                        if owner then
                            if not StateRecord(owner,key) then return true,nil,"state-reference-unavailable" end
                        elseif not archive or not archiveService.HasChange(archive,record.revision,key) then
                            return true,nil,"state-reference-unavailable"
                        end
                        Require(record.revision)
                        if owner and not owner.compacted then payload.valueRef=record.revision
                        else payload.record.value=record.value end
                    else payload.record.value=record.value end
                    table.insert(entries,payload)
                end
            elseif self.phase=="conflicts" then
                if self.conflict then
                    local id=(self.conflict.operationIds or {})[self.conflictOperation];self.conflictOperation=self.conflictOperation+1
                    if id then Require(id) else self.conflict=nil end
                else
                    local id,conflict=next(raid.conflicts or {},self.conflictKey);self.conflictKey=id
                    if not id then self.phase=manifest.retained and "history" or "operations";self.historyIndex=1
                    else self.conflict=conflict;self.conflictOperation=1;table.insert(entries,{kind="conflict",id=id,conflict=conflict}) end
                end
            elseif self.phase=="history" then
                local id=raid.operationIds[self.historyIndex];self.historyIndex=self.historyIndex+1
                if id then Require(id);historyIndexes[id]=self.historyIndex-1
                else self.phase="archive-values";self.valueId=nil;self.valueKey=nil end
            elseif self.phase=="archive-values" then
                if self.valueId then
                    local key,record=next(raid.archiveValues[self.valueId],self.valueKey);self.valueKey=key
                    if key then Require(self.valueId);table.insert(entries,{kind="archive-value",id=self.valueId,key=key,record=record}) else self.valueId=nil end
                else
                    local id=next(raid.archiveValues or {},self.lastValueId);self.lastValueId=id
                    if id then self.valueId=id;self.valueKey=nil else self.phase="operations" end
                end
            elseif self.phase=="frontiers" then
                local entry=frontierSource[self.frontierIndex];self.frontierIndex=self.frontierIndex+1
                if entry then table.insert(manifest.frontiers,{raidId=raidId,origin=entry.origin,first=entry.first,last=entry.last,high=entry.high})
                else
                    manifest.entries=table.getn(entries)
                    local valid,failure=ValidateStateManifest(manifest);if not valid then return true,nil,failure end
                    self.result={manifest=manifest,entries=entries};return true,self.result
                end
            else
                local id=selected[self.operationIndex]
                if not id then
                    self.phase="frontiers";self.frontierIndex=1
                else
                    self.operationIndex=self.operationIndex+1
                    local operation=StoredOperation(state,id)
                    if not operation and archive then operation=archiveService.Decode(archive,raid.id or archive.raidId,id) end
                    if not operation or operation.raidId~=raidId then return true,nil,"state-reference-unavailable" end
                    table.insert(entries,{kind=operation.compacted and "checkpoint" or "operation",operation=operation,historyIndex=historyIndexes[id]})
                    if options.dependencies and not operation.compacted then for _,dependency in ipairs(options.dependencies(operation) or {}) do Require(dependency) end end
                end
            end
            if table.getn(entries)+table.getn(selected)>Journal.stateLimits.entries then return true,nil,"state-entry-limit" end
        end
        return false
    end
    return job
end
ValidateStateManifest=function(manifest)
    local copy,reason=Bounded(manifest);if not copy then return nil,reason end
    if type(copy)~="table" or copy.schema~=1 or not Text(copy.raidId,300) or not Text(copy.token,300)
        or not Integer(copy.entries) or copy.entries<1 or copy.entries>Journal.stateLimits.entries
        or not Integer(copy.auditCount) or type(copy.frontiers)~="table" or table.getn(copy.frontiers)>Journal.stateLimits.frontiers then return nil,"invalid-state-manifest" end
    local allowed={schema=true,raidId=true,token=true,entries=true,auditCount=true}
    allowed.retired=true
    if copy.retired~=nil and (copy.retired~=true or not copy.retained) then return nil,"invalid-state-manifest" end
    allowed.frontiers=true;allowed.retained=true;allowed.operationCount=true;allowed.retainedAt=true
    if copy.retained~=nil and copy.retained~=true or copy.retained and (not Integer(copy.operationCount) or copy.operationCount<1 or copy.operationCount>Journal.stateLimits.entries or not Integer(copy.retainedAt)) or not copy.retained and (copy.operationCount~=nil or copy.retainedAt~=nil) then return nil,"invalid-state-manifest" end
    for key in pairs(copy) do if not allowed[key] then return nil,"invalid-state-manifest" end end
    for key in pairs(copy.frontiers) do if not Integer(key) or key<1 or key>table.getn(copy.frontiers) then return nil,"invalid-state-frontier" end end
    local previous={}
    for _,entry in ipairs(copy.frontiers) do
        if type(entry)~="table" or entry.raidId~=copy.raidId or not Text(entry.origin,256) or not Integer(entry.first) or entry.first<1
            or not Integer(entry.last) or entry.last<entry.first or not Integer(entry.high) or entry.high<entry.last then return nil,"invalid-state-frontier" end
        if previous[entry.origin] and entry.first<=previous[entry.origin] then return nil,"invalid-state-frontier" end
        for key in pairs(entry) do if key~="raidId" and key~="origin" and key~="first" and key~="last" and key~="high" and key~="state" and key~="historyComplete" then return nil,"invalid-state-frontier" end end
        if entry.state~=nil and type(entry.state)~="boolean" or entry.historyComplete~=nil and type(entry.historyComplete)~="boolean" then return nil,"invalid-state-frontier" end
        previous[entry.origin]=entry.last
    end
    return copy
end
local function InFrontier(frontiers,operation)
    for _,entry in ipairs(frontiers) do if entry.origin==operation.origin and operation.sequence>=entry.first and operation.sequence<=entry.last then return true end end
    return false
end
local function StateFrontiersCover(required,available)
    -- Both metadata sets are bounded independently of the operation history.
    -- Highly fragmented local frontiers retain the ordinary delta path.
    if table.getn(required)>Journal.stateLimits.frontiers then return false end
    local origins={}
    for _,entry in ipairs(available) do
        local group=origins[entry.origin]
        if not group then group={ranges={},position=1};origins[entry.origin]=group end
        table.insert(group.ranges,entry)
    end
    for _,entry in ipairs(required) do
        local group=origins[entry.origin];if not group then return false end
        local cursor=entry.first;local range=group.ranges[group.position]
        while range and range.last<cursor do group.position=group.position+1;range=group.ranges[group.position] end
        while cursor<=entry.last do
            if not range or range.first>cursor then return false end
            cursor=range.last+1
            if cursor<=entry.last then group.position=group.position+1;range=group.ranges[group.position] end
        end
    end
    return true
end
local function RetainedParentFailure(anchors,operation,change,parentId)
    local parent=anchors[parentId];local prior=StateRecord(parent,change.key)
    if parentId==operation.id or not parent or parent.raidId~=operation.raidId or not prior then return "invalid-state-parent" end
    if change.base and not operation.compacted then
        local same=prior.valueFingerprint and prior.valueFingerprint==Journal.Fingerprint(change.before) or not prior.valueFingerprint and Equal(prior.value,change.before)
        if not same or prior.deleted~=change.beforeDeleted then return "invalid-before-value" end
    end
end
function Journal.BeginStateImport(db,manifest,options)
    options=options or {};local header,reason=ValidateStateManifest(manifest);if not header then return nil,reason end
    local state;state,reason=Journal.Ensure(db);if not state then return nil,reason end
    local conflicts=Raider.Services.RaidConflict;if conflicts then conflicts.Ensure(state) end
    local previous=state.raids[header.raidId];local version=MutationVersion(previous)
    local anchorRevision=state.bootstrapAnchorRevision or 0
    local oldFrontiers=Journal.GetRaidSyncInventory(db,header.raidId)
    if not StateFrontiersCover(oldFrontiers,header.frontiers) then return nil,"state-frontier-stale" end
    local staged={records={},heads={},conflicts={},log=previous and previous.log or {},logRevision=previous and previous.logRevision or 0,
        logStatusRevision=previous and previous.logStatusRevision or 0,operationIds=previous and previous.operationIds or {},stateRevision=(previous and previous.stateRevision or 0)+1,
        stateBootstrap={token=header.token,frontiers=header.frontiers,auditCount=header.auditCount},bootstrapBases={}}
    local anchors,recordEntries,allAnchors,headIds={},{},{},{}
    local historyIds,archiveValues,allOperations={},{},{}
    local archive=header.retained and Raider.Services.RaidArchive.New(header.retainedAt)
    local archiveMaps=archive and Raider.Services.RaidArchive.Maps()
    local retainedIndex=header.retained and NewSyncIndex()
    if archive then archive.raidId=header.raidId;staged.archive=archive;staged.archiveValues=archiveValues end
    if header.retired then staged.tombstone=true;staged.retiredAt=header.retainedAt;staged.archive=nil;staged.archiveValues=nil end
    local epoch=Journal.GetOperationEpoch(state)
    local latest,missingCount=nil,0
    local policy={deleted=false,multi=0}
    local job={received=0,expected=header.entries,bytes=0,phase="coverage",position=1}
    function job:IsCurrent()
        return state.raids[header.raidId]==previous and MutationVersion(previous)==version and (state.bootstrapAnchorRevision or 0)==anchorRevision
            and (not header.retained or Journal.GetOperationEpoch(state)==epoch)
    end
    local function Push(self,entry,owned)
        if self.phase~="coverage" or self.received>=header.entries then return false,"state-entry-limit" end
        if type(entry)~="table" or getmetatable(entry) then return false,"invalid-state-entry" end
        local copied,failure
        if entry.kind=="operation" or entry.kind=="checkpoint" then
            for key in pairs(entry) do if key~="kind" and key~="operation" and key~="historyIndex" then return false,"invalid-state-entry" end end
            local operation
            if entry.kind=="operation" then operation,failure=Validate(entry.operation,owned) else operation,failure=Bounded(entry.operation,nil,owned) end
            if not operation then return false,failure end
            copied=owned and entry or {kind=entry.kind,operation=operation,historyIndex=entry.historyIndex}
        else copied,failure=Bounded(entry,{nodes=2048,bytes=32768,depth=1},owned);if not copied then return false,failure end end
        self.bytes=self.bytes+RetainedSize(copied);if self.bytes>Journal.stateLimits.bytes then return false,"state-byte-limit" end
        if type(copied)~="table" then return false,"invalid-state-entry" end
        if copied.kind=="operation" or copied.kind=="checkpoint" then
            local operation=copied.operation
            if copied.kind=="checkpoint" and not StateMarker(operation) then return false,"invalid-checkpoint-marker" end
            if not operation or operation.raidId~=header.raidId or not InFrontier(header.frontiers,operation) then return false,failure or "invalid-state-operation" end
            if anchors[operation.id] then return false,"duplicate-state-operation" end
            local existing=Operation(state,operation.id)
            if existing then
                local expected=existing.compacted and existing or operation.compacted and MakeMarker(existing) or existing
                local supplied=operation.compacted and operation or existing.compacted and MakeMarker(operation) or operation
                if not Equal(expected,supplied) then return false,"operation-id-collision" end
            end
            local validator
            if operation.compacted then validator=options.validateCheckpoint else validator=options.validateOperation end
            if validator then local ok,why=validator(operation);if not ok then return false,why or "invalid-domain-operation" end end
            if header.retired then
                if operation.compacted or operation.kind~="raid.session.delete" then return false,"invalid-retired-session" end
                for _,change in ipairs(operation.changes) do if not string.find(change.key,"^raid:session%-deleted:") or type(change.value)~="table" or change.value.snapshot or change.value.statistic then return false,"invalid-retired-session" end end
            end
            if header.retained then
                if not Integer(copied.historyIndex) or copied.historyIndex<1 or copied.historyIndex>header.operationCount or historyIds[copied.historyIndex] then return false,"invalid-state-history" end
                historyIds[copied.historyIndex]=operation.id
            elseif copied.historyIndex~=nil then return false,"invalid-state-history" end
            anchors[operation.id]=operation
        elseif copied.kind=="record" then
            if not Text(copied.key,256) or recordEntries[copied.key] or type(copied.heads)~="table" or table.getn(copied.heads)<1
                or table.getn(copied.heads)>Journal.stateLimits.heads or type(copied.record)~="table" then return false,"invalid-state-record" end
            local previousId
            for key in pairs(copied) do if key~="kind" and key~="key" and key~="heads" and key~="record" and key~="valueRef" then return false,"invalid-state-record" end end
            for key in pairs(copied.heads) do if not Integer(key) or key<1 or key>table.getn(copied.heads) then return false,"invalid-state-heads" end end
            for _,id in ipairs(copied.heads) do if not Text(id,300) or previousId and id<=previousId then return false,"invalid-state-heads" end;previousId=id end
            for key in pairs(copied.record) do if key~="revision" and key~="value" and key~="deleted" and key~="conflicted" then return false,"invalid-state-record" end end
            if copied.record.revision~=nil and not Text(copied.record.revision,300) or copied.record.deleted~=nil and copied.record.deleted~=true
                or copied.record.conflicted~=nil and copied.record.conflicted~=true or copied.valueRef~=nil and not Text(copied.valueRef,300) then return false,"invalid-state-record" end
            if header.retired and (not string.find(copied.key,"^raid:session%-deleted:") or copied.record.deleted or type(copied.record.value)=="table" and (copied.record.value.snapshot or copied.record.value.statistic)) then return false,"invalid-retired-session" end
            recordEntries[copied.key]=copied
        elseif copied.kind=="archive-value" then
            for key in pairs(copied) do if key~="kind" and key~="id" and key~="key" and key~="record" then return false,"invalid-state-value" end end
            local record=copied.record
            if not header.retained or not Text(copied.id,300) or not Text(copied.key,256) or type(record)~="table" or record.revision~=copied.id or record.deleted~=nil and record.deleted~=true or record.deleted and record.value~=nil or not record.deleted and record.value==nil then return false,"invalid-state-value" end
            for key in pairs(record) do if key~="revision" and key~="deleted" and key~="value" then return false,"invalid-state-value" end end
            archiveValues[copied.id]=archiveValues[copied.id] or {}
            if archiveValues[copied.id][copied.key] then return false,"invalid-state-value" end
            archiveValues[copied.id][copied.key]=record
        elseif copied.kind=="conflict" then
            local conflict=copied.conflict
            if not Text(copied.id,300) or staged.conflicts[copied.id] or type(conflict)~="table" or conflict.id~=copied.id
                or type(conflict.keys)~="table" or type(conflict.heads)~="table" or type(conflict.operationIds)~="table" then return false,"invalid-state-conflict" end
            for key in pairs(copied) do if key~="kind" and key~="id" and key~="conflict" then return false,"invalid-state-conflict" end end
            for key in pairs(conflict) do if key~="id" and key~="keys" and key~="heads" and key~="operationIds" then return false,"invalid-state-conflict" end end
            for _,list in ipairs({conflict.keys,conflict.heads,conflict.operationIds}) do
                if table.getn(list)<1 or table.getn(list)>Journal.stateLimits.entries then return false,"invalid-state-conflict" end
                for key in pairs(list) do if not Integer(key) or key<1 or key>table.getn(list) then return false,"invalid-state-conflict" end end
                local prior;for _,id in ipairs(list) do if not Text(id,300) or prior and id<=prior then return false,"invalid-state-conflict" end;prior=id end
            end
            staged.conflicts[copied.id]=conflict
        else return false,"invalid-state-entry" end
        self.received=self.received+1;return true
    end
    function job:Push(entry) return Push(self,entry,false) end
    -- The wire decoder creates an unshared tree. The transport relinquishes
    -- each entry after staging it, so the journal can keep the validated tables.
    function job:PushDecoded(entry) return Push(self,entry,true) end
    function job:Step(limit)
        if self.result then return true,self.result end
        if self.received~=header.entries then return false end
        if not self:IsCurrent() then return true,nil,"state-local-changed" end
        limit=PageNumber(limit,32,1,128)
        while limit>0 do
            limit=limit-1
            if self.phase=="coverage" then
                if header.retained then staged.operationIds=historyIds;staged.log={};staged.logRevision=0 end
                self.phase="records";self.key=nil
            elseif self.phase=="records" then
                local key,entry=next(recordEntries,self.key);self.key=key
                if not key then self.phase="anchors";self.key=nil
                else
                    local heads={}
                    for _,id in ipairs(entry.heads) do
                        local owner=anchors[id] or Operation(state,id)
                        if not owner or owner.raidId~=header.raidId or not StateRecord(owner,key) then return true,nil,"invalid-state-head" end;heads[id]=true;headIds[id]=true
                    end
                    local record=entry.record
                    if entry.valueRef then
                        local change=StateRecord(anchors[entry.valueRef] or Operation(state,entry.valueRef),key)
                        if entry.valueRef~=record.revision or not change or change.valueFingerprint or change.deleted~=record.deleted or record.value~=nil then return true,nil,"invalid-state-reference" end
                        record.value=change.value
                    end
                    if record.deleted and record.value~=nil or not record.deleted and record.value==nil then return true,nil,"invalid-state-record" end
                    local owner=record.revision and (anchors[record.revision] or Operation(state,record.revision))
                    local change=StateRecord(owner,key)
                    if record.revision then
                        if not owner or owner.raidId~=header.raidId or not change or change.deleted~=record.deleted then return true,nil,"invalid-state-reference" end
                        if change.valueFingerprint then
                            if change.valueFingerprint~=Journal.Fingerprint(record.value) then return true,nil,"invalid-state-reference" end
                            staged.bootstrapBases[record.revision]=staged.bootstrapBases[record.revision] or {};staged.bootstrapBases[record.revision][key]=record
                        elseif not Equal(change.value,record.value) then return true,nil,"invalid-state-reference" end
                        if not record.conflicted and not heads[record.revision] then return true,nil,"invalid-state-record" end
                    elseif not record.conflicted or not record.deleted then return true,nil,"invalid-state-record" end
                    record.heads=entry.heads;staged.records[key]=record;staged.heads[key]=heads
                    if table.getn(entry.heads)>1 then policy.multi=policy.multi+1 end
                    if string.find(key,"^raid:session%-deleted:") then policy.deleted=true end
                end
            elseif self.phase=="anchors" then
                local id,operation=next(anchors,self.key);self.key=id
                if not id then self.phase=header.retained and "retained-history" or "conflicts";self.key=nil;self.position=1
                else
                    if header.retained then for _,change in ipairs(operation.changes) do
                        if change.base then
                            local failure=RetainedParentFailure(anchors,operation,change,change.base)
                            if failure then return true,nil,failure end
                        elseif change.bases then
                            for _,parentId in ipairs(change.bases) do
                                local failure=RetainedParentFailure(anchors,operation,change,parentId)
                                if failure then return true,nil,failure end
                            end
                        end
                    end end
                    if not latest or operation.timestamp>latest.timestamp or operation.timestamp==latest.timestamp and id>latest.id then latest=operation end
                    if options.dependencies then
                        for _,dependency in ipairs(options.dependencies(operation) or {}) do if not anchors[dependency] and not Operation(state,dependency) then return true,nil,"state-reference-unavailable" end end
                    end
                end
            elseif self.phase=="retained-history" then
                local id=historyIds[self.position]
                if self.position>header.operationCount then
                    if staged.logRevision~=header.auditCount then return true,nil,"invalid-state-history" end
                    self.phase="retained-coverage";self.key=nil;self.position=1;self.coverageCount=0
                elseif not id or not anchors[id] then return true,nil,"invalid-state-history"
                else
                    local operation=anchors[id]
                    if operation.audit then table.insert(staged.log,id);staged.logRevision=staged.logRevision+1 end
                    self.position=self.position+1
                end
            elseif self.phase=="retained-coverage" then
                local range=header.frontiers[self.position];self.position=self.position+1
                if range then self.coverageCount=self.coverageCount+range.last-range.first+1
                elseif self.coverageCount~=header.operationCount then return true,nil,"invalid-state-history"
                else self.phase="retained-values";self.key=nil end
            elseif self.phase=="retained-values" then
                local id,values=next(archiveValues,self.key);self.key=id
                if not id then self.phase="conflicts";self.key=nil
                else
                    local operation=anchors[id]
                    if not operation or not operation.compacted then return true,nil,"invalid-state-value" end
                    for key,record in pairs(values) do
                        local change=StateRecord(operation,key)
                        if not change or change.deleted~=record.deleted or change.valueFingerprint~=Journal.Fingerprint(record.value) then return true,nil,"invalid-state-value" end
                    end
                end
            elseif self.phase=="conflicts" then
                local id,conflict=next(staged.conflicts,self.key);self.key=id
                if not id then self.phase=header.retained and "copy-operations" or "missing";self.position=1;self.key=nil
                else self.conflict=conflict;self.conflictPosition=1;self.phase="conflict-keys" end
            elseif self.phase=="conflict-keys" then
                local key=self.conflict.keys[self.conflictPosition];self.conflictPosition=self.conflictPosition+1
                if not key then self.phase="conflict-operations";self.conflictPosition=1
                elseif not staged.records[key] then return true,nil,"invalid-state-conflict" end
            elseif self.phase=="conflict-operations" then
                local id=self.conflict.operationIds[self.conflictPosition];self.conflictPosition=self.conflictPosition+1
                if not id then self.phase="conflict-heads";self.conflictPosition=1
                else local operation=anchors[id] or Operation(state,id);if not operation or operation.raidId~=header.raidId then return true,nil,"invalid-state-conflict" end end
            elseif self.phase=="conflict-heads" then
                local id=self.conflict.heads[self.conflictPosition];self.conflictPosition=self.conflictPosition+1
                if not id then self.phase="conflicts"
                elseif not headIds[id] then return true,nil,"invalid-state-conflict" end
            elseif self.phase=="missing" then
                local counting=self.counting
                if counting then
                    local range=counting.ranges[counting.position];counting.position=counting.position+1
                    if range then
                        if range[1]>counting.cursor then missingCount=missingCount+math.max(0,math.min(counting.entry.last+1,range[1])-counting.cursor) end
                        counting.cursor=math.max(counting.cursor,range[2]+1)
                        if counting.cursor>counting.entry.last then self.counting=nil end
                    else
                        if counting.cursor<=counting.entry.last then missingCount=missingCount+counting.entry.last-counting.cursor+1 end
                        self.counting=nil
                    end
                else
                    local entry=header.frontiers[self.position];self.position=self.position+1
                    if not entry then self.phase="copy-anchors";self.key=nil
                    else
                        local group=SyncIndex(state).groups[GroupKey(entry.raidId,entry.origin)];local ranges=group and group.ranges or {}
                        local low,high=1,table.getn(ranges)+1
                        while low<high do local middle=math.floor((low+high)/2);if ranges[middle] and ranges[middle][2]<entry.first then low=middle+1 else high=middle end end
                        self.counting={entry=entry,cursor=entry.first,ranges=ranges,position=low}
                    end
                end
                if not Integer(missingCount) then return true,nil,"invalid-state-frontier" end
            elseif self.phase=="copy-operations" then
                local id,operation=next(state.operations,self.key);self.key=id
                if not id then self.phase="copy-anchors";self.key=nil
                elseif operation.raidId~=header.raidId then allOperations[id]=operation end
            elseif self.phase=="copy-anchors" then
                local id,operation=next(state.bootstrapAnchors or {},self.key);self.key=id
                if not id then self.phase="install-anchors";self.key=nil
                elseif operation.raidId~=header.raidId then allAnchors[id]=operation end
            elseif self.phase=="install-anchors" then
                local id,operation=next(anchors,self.key);self.key=id
                if not id then self.phase="commit"
                elseif header.retained then
                    if operation.compacted then Raider.Services.RaidArchive.Encode(archive,archiveMaps,operation,operation)
                    else allOperations[id]=operation end
                    InsertIndex(retainedIndex,operation)
                elseif not state.operations[id] or state.operations[id].compacted then allAnchors[id]=operation end
            else
                if header.retired and not policy.deleted then return true,nil,"invalid-retired-session" end
                if header.retained then
                    state.operations=allOperations;Raider.Services.RaidArchive.Invalidate(state)
                    archive.sourceVersion=nil
                end
                staged.bootstrapMissingOperations=missingCount;staged.bootstrapLatest=latest and latest.id
                state.bootstrapAnchors=allAnchors;state.bootstrapAnchorRevision=anchorRevision+1
                state.raids[header.raidId]=staged
                if header.retained then ReplaceRaidSyncIndex(state,header.raidId,retainedIndex)
                else syncIndexes[state]=nil end
                if conflicts then conflicts.InstallState(state,staged,policy) end
                self.result={raidId=header.raidId,token=header.token,historyComplete=missingCount==0}
                return true,self.result
            end
        end
        return false
    end
    function job:Finish() return self:Step(128) end
    return job
end

function Journal.SetReferenceDependencies(db,resolver)
    if resolver~=nil and type(resolver)~="function" then return false,"invalid-reference-resolver" end
    local state,reason=Journal.Ensure(db);if not state then return false,reason end
    referenceResolvers[state]=resolver;return true
end
function Journal.SetDeferredReconciliation(db,enabled)
    local state,reason=Journal.Ensure(db);if not state then return false,reason end
    local conflicts=Raider.Services.RaidConflict
    if conflicts and conflicts.SetDeferred then return conflicts.SetDeferred(state,enabled) end
    return false,"conflict-engine-unavailable"
end
function Journal.HasReconcileWork(db,raidId)
    local state=Journal.Ensure(db);local conflicts=Raider.Services.RaidConflict
    return state and conflicts and conflicts.HasPending(state,raidId) or false
end
function Journal.IsReconciling(db,raidId)
    local state=Journal.Ensure(db);local conflicts=Raider.Services.RaidConflict
    return state and conflicts and conflicts.IsReconciling(state,raidId) or false
end
function Journal.StepReconcile(db,budget,preferredRaidId)
    local state,reason=Journal.Ensure(db);if not state then return nil,reason end
    local conflicts=Raider.Services.RaidConflict
    if conflicts then return conflicts.StepPending(state,budget,preferredRaidId) end
    return 0,{}
end
