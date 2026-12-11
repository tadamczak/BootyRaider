local Raider=BootyRaider
local J=Raider.Services.RaidJournal
local A={days=7,schema=1}
Raider.Services.RaidArchive=A
local locations=setmetatable({}, {__mode="k"})
local decoded=setmetatable({}, {__mode="k"})
function A.New(now)
    return {schema=1,createdAt=now,origins={},authors={},kinds={},keys={},entries={}}
end
function A.Invalidate(state) locations[state]=nil end
local function IndexOrigin(state,raidId,origin)
    local own=locations[state]
    if own then own.origins[origin]=own.origins[origin] or {};own.origins[origin][raidId]=true end
end
local function Find(state,id)
    local own=locations[state]
    if not own then
        own={origins={},ids={}};locations[state]=own
        for raidId,raid in pairs(state.raids) do
            for _,origin in ipairs(raid.archive and raid.archive.origins or {}) do
                own.origins[origin]=own.origins[origin] or {};own.origins[origin][raidId]=true
            end
        end
    end
    local known=own.ids[id];local raid=known and state.raids[known]
    if raid and raid.archive and raid.archive.entries[id] then return raid.archive,raid end
    local _,_,origin=string.find(tostring(id),"^(.*):op:%d+$")
    for raidId in pairs(origin and own.origins[origin] or {}) do
        raid=state.raids[raidId]
        if raid and raid.archive and raid.archive.entries[id] then own.ids[id]=raidId;return raid.archive,raid end
    end
end
local function Parent(archive,ref)
    if ref then return archive.origins[ref[1]]..":op:"..ref[2] end
end
function A.HasChange(archive,id,key)
    local row=archive.entries[id]
    if not row then return false end
    for _,change in ipairs(row[7]) do
        if archive.keys[change[1]]==key then return true end
    end
    return false
end
function A.Decode(archive,raidId,id)
    local row=archive.entries[id];if not row then return nil end
    local cache=decoded[archive];if not cache then cache=setmetatable({}, {__mode="v"});decoded[archive]=cache end
    if cache[id] then return cache[id] end
    local op={schema=1,id=id,raidId=raidId,origin=archive.origins[row[1]],sequence=row[2],author=archive.authors[row[3]],
        timestamp=row[4],kind=archive.kinds[row[5]],fingerprint=row[6],compacted=true,audit=false,changes={}}
    for _,packed in ipairs(row[7]) do
        local change={key=archive.keys[packed[1]],valueFingerprint=packed[2],deleted=packed[3] and true or nil}
        if packed[4] then change.base=Parent(archive,packed[4]) end
        if packed[5] then change.bases={};for _,ref in ipairs(packed[5]) do table.insert(change.bases,Parent(archive,ref)) end end
        table.insert(op.changes,change)
    end
    cache[id]=op;return op
end
function A.Lookup(state,id)
    if not id then return nil end
    local archive,raid=Find(state,id)
    return archive and A.Decode(archive,raid.id or archive.raidId,id) or nil
end
function A.Forget(state,id)
    local archive=Find(state,id)
    if archive then archive.entries[id]=nil;archive.sourceVersion=nil;if decoded[archive] then decoded[archive][id]=nil end end
end
local function Intern(archive,maps,kind,value)
    local index=maps[kind][value]
    if not index then index=table.getn(archive[kind])+1;table.insert(archive[kind],value);maps[kind][value]=index end
    return index
end
function A.Maps(archive)
    local maps={origins={},authors={},kinds={},keys={}}
    if archive then for key,map in pairs(maps) do for index,value in ipairs(archive[key]) do map[value]=index end end end
    return maps
end
local function Ref(archive,maps,id)
    if not id then return false end
    local _,_,origin,sequence=string.find(id,"^(.*):op:(%d+)$")
    assert(origin and sequence,"Invalid archive parent")
    return {Intern(archive,maps,"origins",origin),tonumber(sequence)}
end
function A.Encode(archive,maps,operation,marker)
    local changes={}
    for _,change in ipairs(marker.changes) do
        local bases=false
        if change.bases then bases={};for _,id in ipairs(change.bases) do table.insert(bases,Ref(archive,maps,id)) end end
        table.insert(changes,{Intern(archive,maps,"keys",change.key),change.valueFingerprint,change.deleted and true or false,Ref(archive,maps,change.base),bases})
    end
    archive.entries[operation.id]={Intern(archive,maps,"origins",operation.origin),operation.sequence,
        Intern(archive,maps,"authors",operation.author),operation.timestamp,Intern(archive,maps,"kinds",operation.kind),marker.fingerprint,changes}
end
function A.Remember(state,raid,operation)
    if not raid or not raid.archive then return end
    for _,change in ipairs(operation.changes) do
        local base=change.base and (state.operations[change.base] or A.Lookup(state,change.base))
        if base and base.compacted then
            raid.archiveValues=raid.archiveValues or {};raid.archiveValues[change.base]=raid.archiveValues[change.base] or {}
            raid.archiveValues[change.base][change.key]={revision=change.base,value=change.before,deleted=change.beforeDeleted}
        end
    end
end
-- Terminal unsaved sessions have no history consumers; saved copies are never purged.
local function Version(raid)
    return tostring(raid.stateRevision or 0)..":"..table.getn(raid.operationIds or {})..":"..tostring(raid.logRevision or 0)..":"..tostring(raid.logStatusRevision or 0)
end
function A.Begin(db,id,now)
    local state,reason=J.Ensure(db);if not state then return nil,reason end
    local raid=state.raids[id];if not raid then return nil,"archive-not-eligible" end
    local lifecycle=raid.records["raid:lifecycle"]
    if type(now)~="number" or now-now~=0 or now<0 then return nil,"invalid-clock" end
    if raid.tombstone then return nil,"archive-unchanged" end
    if raid.archive and raid.archive.sourceVersion==Version(raid) then return nil,"archive-unchanged" end
    local deleted,hasSaved=false,raid.records["saved:flags"]~=nil
    local tombstoneRecords,tombstoneIds={},{}
    for key,record in pairs(raid.records) do
        if string.find(key,"^raid:session%-deleted:") then
            deleted=true;tombstoneRecords[key]=record;tombstoneIds[record.revision]=true
            local value=record.value
            if type(value)~="table" or value.snapshot or value.statistic then hasSaved=true end
        elseif string.find(key,"^saved:") and not record.deleted then hasSaved=true end
    end
    for _,kind in ipairs({"raidStatistics","softReserveHistory"}) do
        for _,saved in pairs(db[kind] and db[kind].raids or {}) do if saved.syncRaidId==id then hasSaved=true;break end end
    end
    local purge=deleted and not hasSaved
    if not purge and (not hasSaved or not deleted and (not lifecycle or lifecycle.value~="ended") or next(raid.conflicts or {})) then return nil,"archive-not-eligible" end
    if raid.stateBootstrap and (raid.bootstrapMissingOperations or 0)>0 then return nil,"archive-source-incomplete" end
    local protected;protected,reason=J.BeginCompaction(db,id)
    if not protected then return nil,reason end
    local oldOperations,oldAnchors=state.operations,state.bootstrapAnchors
    local epoch=J.GetOperationEpoch(state);local version=Version(raid)
    local archive=raid.archive or A.New(now);archive.raidId=id
    local maps=A.Maps(archive);local operations,anchors,tombstoneOrder={}, {},{}
    local job={raidId=id,retention=true,phase="age",position=1,latest=0,report={archived=0}}
    local function Current()
        return db.raidJournal==state and state.raids[id]==raid and Version(raid)==version
            and state.operations==oldOperations and state.bootstrapAnchors==oldAnchors and J.GetOperationEpoch(state)==epoch
    end
    local function Operation(key) return state.operations[key] or state.bootstrapAnchors and state.bootstrapAnchors[key] or A.Lookup(state,key) end
    local function Step(self,budget)
        if not Current() then return true,nil,"archive-source-changed" end
        for unit=1,math.max(1,math.min(32,budget or 8)) do
            if self.phase=="age" then
                local key=(raid.operationIds or {})[self.position];self.position=self.position+1
                if key then
                    local op=state.operations[key] or state.bootstrapAnchors and state.bootstrapAnchors[key]
                    local row=archive.entries[key];local timestamp=op and op.timestamp or row and row[4]
                    if not timestamp then return true,nil,"archive-source-incomplete" end;self.latest=math.max(self.latest,timestamp)
                elseif now<self.latest+A.days*86400 then return true,nil,"archive-too-recent"
                else self.phase=purge and "copy" or "protect" end
            elseif self.phase=="protect" then
                if protected.phase=="scan" then self.phase="pack";self.position=1
                else local _,_,failure=J.StepCompaction(protected,1);if failure then return true,nil,failure end end
            elseif self.phase=="copy" then
                local key,op=next(oldOperations,self.key);self.key=key
                if not key then self.phase="anchors";self.key=nil elseif op.raidId~=id then operations[key]=op end
            elseif self.phase=="anchors" then
                local key,op=next(oldAnchors or {},self.key);self.key=key
                if not key then self.phase="pack";self.position=1 elseif op.raidId~=id then anchors[key]=op end
            elseif self.phase=="pack" then
                local key=raid.operationIds[self.position];self.position=self.position+1
                if not key then self.phase="commit"
                else
                    local op=purge and Operation(key) or state.operations[key] or state.bootstrapAnchors and state.bootstrapAnchors[key]
                    if purge then
                        if tombstoneIds[key] then operations[key]=op;table.insert(tombstoneOrder,key) end
                    elseif op and not op.audit and not op.resolution and not protected.protected[key] then
                        local marker=op.compacted and op or J.CheckpointMarker(op)
                        -- Publish one equivalent causal marker before releasing its
                        -- body. A cancelled job leaves every already retired entry
                        -- usable; no copy/scan of other raids' operation maps.
                        A.Encode(archive,maps,op,marker);raid.archive=archive;IndexOrigin(state,id,op.origin)
                        state.operations[key]=nil
                        if state.bootstrapAnchors and state.bootstrapAnchors[key] then state.bootstrapAnchors[key]=nil;state.bootstrapAnchorRevision=(state.bootstrapAnchorRevision or 0)+1 end
                        self.report.archived=self.report.archived+1
                        if not op.compacted then return false end -- at most one payload fingerprint per idle slice
                    end
                end
            else
                archive.sourceVersion=version
                if purge then
                    state.operations=operations;state.bootstrapAnchors=anchors;state.bootstrapAnchorRevision=(state.bootstrapAnchorRevision or 0)+1
                    local small={records=tombstoneRecords,heads={},conflicts={},operationIds=tombstoneOrder,log={},logRevision=0,stateRevision=(raid.stateRevision or 0)+1,tombstone=true,retiredAt=now}
                    for key,record in pairs(tombstoneRecords) do small.heads[key]={[record.revision]=true} end
                    for _,key in ipairs(tombstoneOrder) do
                        if operations[key].audit then table.insert(small.log,key);small.logRevision=small.logRevision+1 end
                    end
                    state.raids[id]=small;Raider.Services.RaidConflict.InstallState(state,small,{deleted=true,multi=0});self.report.deleted=true
                    A.Invalidate(state);J.IndexRetiredRaid(state,id,tombstoneOrder)
                elseif next(archive.entries) then raid.archive=archive;archive.createdAt=now end
                return true,self.report
            end
        end
        return false
    end
    function job:Step(budget)
        if self.done then return true,self.result,self.failure end
        local done,result,failure=Step(self,budget)
        if done then self.done=true;self.result=result;self.failure=failure end
        return done,result,failure
    end
    return job
end
