local Raider=BootyRaider
-- Shared upper bound for ordinary receipt aggregation and officer clock skew.
local Operations={receiptWindow=10}
Raider.Services.RaidOperations=Operations

local function Lower(value) return string.lower(tostring(value or "")) end
local function Text(value,limit)
    return type(value)=="string" and string.len(value)>0 and string.len(value)<=(limit or 120) and not string.find(value,"%c")
end
local function Number(value,maximum)
    return type(value)=="number" and value==value and value>=0 and value<=maximum and value==math.floor(value)
end
local function Item(value) return Number(value,2147483647) and value>0 or Text(value,120) end
local function Optional(value,kind,limit)
    if value==nil then return true end
    if kind=="number" then return Number(value,limit or 2147483647) end
    if kind=="string" then return type(value)=="string" and string.len(value)<=(limit or 120) and not string.find(value,"%c") end
    return type(value)==kind
end
local function Fields(value,spec)
    if type(value)~="table" then return false end
    for key,field in pairs(value) do if not spec[key] or not Optional(field,spec[key]) then return false end end
    return true
end
local pickupFields={origin=true,recipient=true,count=true,timestamp=true}
function Operations.ValidPickup(value)
    if type(value)~="table" or not Text(value.origin,256) or not Text(value.recipient,96)
        or not Number(value.count,1000000) or value.count<1 or not Number(value.timestamp,2147483647) then return false end
    for key in pairs(value) do if not pickupFields[key] then return false end end
    return true
end
local function List(value,limit,validate)
    if type(value)~="table" or table.getn(value)>limit then return false end
    local count=0
    for index,item in pairs(value) do
        if not Number(index,limit) or index<1 or not validate(item) then return false end
        count=count+1
    end
    return count==table.getn(value)
end
local memberFields={name="string",class="string",classFile="string",guildRank="string",guildMember="boolean",level="number",subgroup="number",raidRank="number",online="boolean",zone="string",joinedAt="number",leftAt="number"}
Operations.MemberFields=memberFields
local function MemberTimes(member)
    return Optional(member.joinedAt,"number") and Optional(member.leftAt,"number")
        and (not member.joinedAt or not member.leftAt or member.leftAt>=member.joinedAt)
end
local function CustomReserve(value)
    if value==nil then return true end
    if type(value)~="table" then return false end
    for kind,change in pairs(value) do
        if kind=="items" then
            if type(change)~="table" or not List(change.itemIds,40,Item) or not Optional(change.sourceName,"string",128)
                or not (change.optOut==nil or change.optOut==true) or change.optOut and (table.getn(change.itemIds)>0 or change.sourceName~=nil) then return false end
            for field in pairs(change) do if field~="itemIds" and field~="sourceName" and field~="optOut" then return false end end
        elseif kind=="exception" then
            if not Fields(change,{allowed="boolean"}) or type(change.allowed)~="boolean" then return false end
        else return false end
    end
    return true
end
local function CustomReview(values)
    return List(values or {},400,function(change)
        if type(change)~="table" or not Text(change.name,96) or not Optional(change.sourceName,"string",128) then return false end
        for key in pairs(change) do if key~="name" and key~="kind" and key~="sourceName" and key~="allowed" and key~="itemIds" and key~="optOut" then return false end end
        if change.kind=="items" then return change.allowed==nil and List(change.itemIds,40,Item) and (change.optOut==nil or change.optOut==true)
            and (not change.optOut or table.getn(change.itemIds)==0 and change.sourceName==nil) end
        return change.kind=="exception" and change.itemIds==nil and change.optOut==nil and type(change.allowed)=="boolean"
    end)
end
local function ImportExport(chunks)
    local bytes=0
    return List(chunks or {},4,function(chunk)
        if type(chunk)~="string" or string.len(chunk)>4096 then return false end
        bytes=bytes+string.len(chunk)
        return bytes<=16000
    end)
end
local function Heads(value)
    if type(value)~="table" then return false end
    for key,ids in pairs(value) do
        if not Text(key,340) or not List(ids,256,function(id)return Text(id,300) end) then return false end
    end
    return true
end
local function ArchivedItem(item)
    return type(item)=="table" and Item(item.itemId or item.name) and Optional(item.count,"number",1000000)
        and Optional(item.timestamp,"number") and Optional(item.link,"string",1024)
end
local function ArchivedHistory(value,statistic)
    if value==false then return true end
    if type(value)~="table" or not Text(value.id) or not Text(value.syncRaidId,300) or not Text(value.raidName)
        or not Optional(value.savedAt,"number") or not Optional(value.startedAt,"number") or not Optional(value.endedAt,"number") then return false end
    if value.csrPolicy~=nil and not Raider.Services.CSR.ValidatePolicy(value.csrPolicy) then return false end
    local function Member(member)
        if type(member)~="table" or not Text(member.name,96) or not MemberTimes(member) then return false end
        if statistic then
            return List(member.srItems or {},40,function(item)return type(item)=="table" and Item(item.itemId or item.name) end)
                and List(member.lootItems or {},512,ArchivedItem)
        end
        return List(member.srItemIds or {},40,Item) and List(member.loot or {},512,ArchivedItem)
            and Optional(member.sr,"string",4096) and Optional(member.guildRank,"string") and Optional(member.class,"string")
    end
    return List(value.members,128,Member) and List(value.departedMembers or {},128,Member)
        and (statistic or ImportExport(value.exportChunks))
end
local function KnownKey(key)
    if type(key)=="string" and string.sub(key,1,8)=="archive:" then
        local field=string.sub(key,9)
        return field=="raid:metadata" or field=="raid:loot-rules" or field=="raid:csr-policy" or field=="saved:flags" or field=="saved:snapshot" or field=="saved:statistic"
            or string.find(field,"^saved:member:") or string.find(field,"^sr:") or string.find(field,"^loot:") or string.find(field,"^entitlement:") or string.find(field,"^csr:")
    end
    return type(key)=="string" and (key=="raid:metadata" or key=="raid:seed" or key=="raid:lifecycle" or key=="raid:alias-decision" or key=="raid:save" or key=="raid:loot-rules" or key=="raid:csr-policy"
        or string.find(key,"^raid:session%-deleted:")
        or key=="saved:snapshot" or key=="saved:statistic" or key=="saved:flags" or key=="import:sr"
        or string.find(key,"^member:") or string.find(key,"^sr:") or string.find(key,"^loot:") or string.find(key,"^entitlement:")
        or string.find(key,"^saved:member:") or string.find(key,"^csr:") or string.find(key,"^recorder:")
        or string.find(key,"^merge:") or string.find(key,"^allocation:"))
end

-- Semantic validation is separate from the journal's structural bounds. A
-- trusted officer relay still cannot publish frames, executable code or an
-- invalid SR/loot value into the application's durable domain tables.
function Operations.ValidateOperation(operation)
    if type(operation)~="table" or not List(operation.changes,512,function(change)
        return type(change)=="table" and type(change.key)=="string"
    end) then return false,"invalid-domain-operation" end
    local seed,metadata
    local rulesId=Raider.Services.CSR and Raider.Services.CSR.RULES_RAID_ID
    for _,change in ipairs(operation.changes) do
        local key,value=change.key,change.value
        if type(key)~="string" then return false,"invalid-domain-key" end
        if not KnownKey(key) then return false,"unknown-domain-record" end
        local archiveKey=string.sub(key,1,8)=="archive:"
        if archiveKey then key=string.sub(key,9) end
        local archiveDeleted=archiveKey and value==false and (key=="saved:snapshot" or key=="saved:statistic" or string.find(key,"^saved:member:"))
        if string.find(key,"^csr:rules:") or rulesId and operation.raidId==rulesId then
            if not rulesId or archiveKey or change.deleted or operation.raidId~=rulesId
                or operation.kind and operation.kind~="csr.rules" or table.getn(operation.changes)~=1
                or not Text(string.sub(key,11),96) or not string.find(key,"^csr:rules:")
                or operation.author and string.sub(key,11)~=Lower(operation.author)
                or not Raider.Services.CSR.ValidateRules(value) then return false,"invalid-csr-rules" end
        end
        local sessionDeletion=string.find(key,"^raid:session%-deleted:")
        if sessionDeletion and (change.deleted or change.base or change.bases) then return false,"invalid-session-tombstone" end
        if key=="raid:seed" then
            if change.deleted or not Fields(value,{part="number",complete="boolean"}) or not Number(value.part,9007199254740991)
                or value.part<1 or value.part~=math.floor(value.part) or type(value.complete)~="boolean" then return false,"invalid-raid-seed" end
            if value.complete then
                if operation.kind~="raid.save" and operation.kind~="raid.start" then return false,"invalid-raid-seed-final" end
            elseif operation.kind~="raid.seed" or operation.audit==true then return false,"invalid-raid-seed-part" end
            if operation.schema then
                if value.part==1 then
                    if change.base or change.bases or change.before then return false,"invalid-raid-seed-base" end
                elseif not change.base or change.bases or type(change.before)~="table" or change.before.complete~=false
                    or change.before.part~=value.part-1 then return false,"invalid-raid-seed-base" end
            end
            seed=value
        end
        if key=="raid:metadata" and not archiveKey then metadata=not change.deleted end
        if not change.deleted and not archiveDeleted then
            if sessionDeletion then
                if type(value)~="table" or not ArchivedHistory(value.snapshot,false) or not ArchivedHistory(value.statistic,true) then return false,"invalid-session-archive" end
                for field in pairs(value) do if field~="snapshot" and field~="statistic" then return false,"invalid-session-archive" end end
                for _,entry in pairs(value) do if entry and operation.raidId and entry.syncRaidId~=operation.raidId then return false,"invalid-session-archive-identity" end end
            elseif key=="raid:seed" then -- validated with its causal context above
            elseif key=="raid:metadata" then
                if not Fields(value,{id="string",raidName="string",displayName="string",startedAt="number",endedAt="number",savedAt="number",modifiedAt="number"})
                    or not Text(value.id) or not Text(value.raidName) then return false,"invalid-raid-metadata" end
            elseif string.find(key,"^sr:") then
                if type(value)~="table" or not Text(value.name,96) or type(value.items)~="table" or table.getn(value.items)>40
                    or type(value.exception)~="boolean" then return false,"invalid-reserve" end
                for _,item in ipairs(value.items) do if not Item(item) then return false,"invalid-reserve-item" end end
                if not List(value.items,40,Item) or string.sub(key,4)~=Lower(value.name) then return false,"invalid-reserve-identity" end
                if not Optional(value.sourceName,"string",128) or not CustomReserve(value.custom) then return false,"invalid-reserve-custom-intent" end
                if not (value.optOut==nil or value.optOut==true) or value.optOut and (table.getn(value.items)>0 or value.exception or value.sourceName~=nil) then return false,"invalid-reserve-opt-out" end
            elseif string.find(key,"^entitlement:") then
                if type(value)~="table" or not Text(value.name,96) or string.sub(key,13)~=Lower(value.name)
                    or type(value.srConsumedAt)~="table" or not Optional(value.reyCoinUsedAt,"number")
                    or not Optional(value.reyCoinItemLink,"string",1024) then return false,"invalid-entitlement" end
                local count=0
                for item,stamp in pairs(value.srConsumedAt) do
                    count=count+1
                    if count>512 or not (Number(item,2147483647) and item>0 or Text(item,160) and string.find(item,"^name:"))
                        or not Number(stamp,2147483647) then return false,"invalid-entitlement-consumption" end
                end
                for field in pairs(value) do if field~="name" and field~="srConsumedAt" and field~="reyCoinUsedAt" and field~="reyCoinItemLink" then return false,"invalid-entitlement-field" end end
            elseif string.find(key,"^loot:") then
                if type(value)~="table" or not Text(value.recipient,96) or not Item(value.item) or not Number(value.count,1000000) or value.count<1 then return false,"invalid-allocation" end
                if not Optional(value.name,"string") or not Optional(value.link,"string",1024) or not Optional(value.ordinary,"boolean")
                    or not Optional(value.historyKey,"string",300) or not Optional(value.timestamp,"number") then return false,"invalid-allocation-context" end
                if value.pickup~=nil and (not Operations.ValidPickup(value.pickup) or value.pickup.count<value.count
                    or value.ordinary and (value.pickup.recipient~=value.recipient or value.pickup.count==value.count)) then
                    return false,"invalid-trade-pickup"
                end
            elseif string.find(key,"^member:") then
                if not Fields(value,memberFields) or not Text(value.name,96) or not MemberTimes(value) or string.sub(key,8)~=Lower(value.name) then return false,"invalid-member" end
            elseif string.find(key,"^saved:member:") then
                if type(value)~="table" or not Text(value.name,96) or string.sub(key,14)~=Lower(value.name)
                    or not Optional(value.class,"string") or not Optional(value.guildRank,"string") or not Optional(value.lootRank,"string")
                    or not Optional(value.attendance,"number",1000000) or not MemberTimes(value) then return false,"invalid-saved-member" end
                if value.contentVersion~=nil and (not Raider.Services.RaidAudit or not Raider.Services.RaidAudit.ValidateSavedMember(value)) then return false,"invalid-saved-member-references" end
                if archiveKey and value.contentVersion==nil and (not List(value.srItems or {},40,ArchivedItem) or not List(value.lootItems or {},512,ArchivedItem)) then return false,"invalid-archived-member-items" end
            elseif key=="raid:alias-decision" then
                if type(value)~="table" or not List(value.members,128,function(id)return Text(id,300) end) or table.getn(value.members)<2
                    or type(value.claims)~="table" or type(value.observed)~="table" or not Text(value.selectionFingerprint,100) then return false,"invalid-alias-decision" end
                local members,previous={},nil
                for _,id in ipairs(value.members) do if previous and previous>=id then return false,"invalid-alias-members" end;members[id]=true;previous=id end
                for id,claims in pairs(value.claims) do
                    if not members[id] or not Heads(claims) then return false,"invalid-alias-claims" end
                    for claim in pairs(claims) do if not string.find(claim,"^merge:") then return false,"invalid-alias-claims" end end
                end
                for id,fingerprint in pairs(value.observed) do if not members[id] or id==value.members[1] or not Text(fingerprint,100) then return false,"invalid-alias-observations" end end
            elseif key=="raid:lifecycle" then
                if value~="active" and value~="saved" and value~="ended" then return false,"invalid-lifecycle" end
            elseif key=="saved:snapshot" or key=="saved:statistic" then
                if type(value)~="boolean" then return false,"invalid-save-flag" end
            elseif key=="saved:flags" then
                if not Fields(value,{attendanceEnabled="boolean",csrEnabled="boolean",statisticsEnabled="boolean",contentVersion="number"})
                    or value.contentVersion~=nil and value.contentVersion~=2 then return false,"invalid-save-options" end
            elseif key=="raid:save" then
                if not Fields(value,{saveRaidStatistics="boolean",saveAttendance="boolean",saveCSR="boolean"}) then return false,"invalid-save-options" end
            elseif key=="raid:csr-policy" then
                if not Raider.Services.CSR.ValidatePolicy(value) then return false,"invalid-csr-policy" end
            elseif key=="raid:loot-rules" then
                if type(value)~="table" then return false,"invalid-loot-rules" end
                for rank,rule in pairs(value) do
                    if not Text(rank,96) or not Fields(rule,{sr="boolean",csr="boolean",reyCoin="boolean",highlyContested="boolean"}) then return false,"invalid-loot-rules" end
                end
            elseif key=="import:sr" then
                if type(value)~="table" or not Optional(value.url,"string",2048) or not List(value.unmatched or {},200,function(entry)
                    return type(entry)=="table" and Text(entry.name,96) and (entry.itemIds==nil or List(entry.itemIds,40,Item))
                end) then return false,"invalid-import" end
                if not Optional(value.id,"string",128) or not Optional(value.origin,"string",128)
                    or not CustomReview(value.review) or not ImportExport(value.exportChunks) then return false,"invalid-import-review" end
            elseif string.find(key,"^csr:rules:") then -- validated for the shared rules journal above
            elseif string.find(key,"^csr:") then
                if type(value)~="table" or not Text(value.player,96) or not Item(value.item) or type(value.archived)~="boolean" then return false,"invalid-csr-source" end
            elseif string.find(key,"^recorder:") then
                if type(value)~="table" or not Text(value.name,96) or string.sub(key,10)~=Lower(value.name)
                    or (value.state~="active" and value.state~="saved" and value.state~="ended") then return false,"invalid-recorder" end
            elseif string.find(key,"^merge:") then
                if type(value)~="table" or not Text(value.source,300) or string.sub(key,7)~=value.source
                    or type(value.token)~="table" or value.token.id~=value.source or not Heads(value.token.heads) or type(value.mapping)~="table" then return false,"invalid-merge" end
                for from,to in pairs(value.mapping) do if not Text(from,340) or not Text(to,340) then return false,"invalid-merge-mapping" end end
            elseif string.find(key,"^allocation:") then
                if type(value)~="table" or not List(value.observed,2,function(id)return Text(id,300) end) or table.getn(value.observed)~=2
                    or (not Text(value.duplicateOf,300) and value.separate~=true) then return false,"invalid-allocation-decision" end
            else return false,"invalid-domain-value" end
        end
    end
    if seed and seed.complete~=(metadata==true) then return false,"invalid-raid-seed-publication" end
    if operation.kind=="raid.seed" and not seed then return false,"invalid-raid-seed-part" end
    return true
end
function Operations.ValidateCheckpoint(entry)
    if type(entry)~="table" then return false,"invalid-checkpoint" end
    if not entry.compacted then return Operations.ValidateOperation(entry) end
    if not List(entry.changes,512,function(change) return type(change)=="table" and type(change.key)=="string" end) then return false,"invalid-checkpoint-records" end
    for _,change in ipairs(entry.changes) do if not KnownKey(change.key) then return false,"unknown-domain-record" end end
    return true
end

local function PublishLocal(replica,ok,operation)
    if ok and operation and replica then replica.OnOperation(operation,"applied",true) end
    return ok,operation
end

function Operations.CommitPreparedLocal(db,replica,id,kind,changes,detail,audit,resolving)
    return PublishLocal(replica,Raider.Services.RaidJournal.Commit(db,id,kind,changes,detail,audit,resolving))
end

function Operations.CommitRaidChanges(db,replica,id,kind,changes,detail,audit)
    local journal=Raider.Services.RaidJournal
    local validate=Operations.ValidateOperation
    local newCopy=not db.raidJournal.raids[id] and (kind=="raid.save" or kind=="raid.start")
    if newCopy and table.getn(changes)>journal.limits.changes then
        return PublishLocal(replica,journal.CommitNewRaid(db,id,kind,changes,detail,audit,validate))
    end
    local valid,reason=validate({raidId=id,kind=kind,changes=changes})
    if not valid then return false,reason end
    local ok,operation=journal.Commit(db,id,kind,changes,detail,audit)
    if not ok and newCopy and (operation=="operation-node-limit" or operation=="operation-byte-limit") then
        ok,operation=journal.CommitNewRaid(db,id,kind,changes,detail,audit,validate)
    end
    return PublishLocal(replica,ok,operation)
end

function Operations.ResolveLocal(db,replica,id,conflictId,changes,detail,expectedHeads)
    return PublishLocal(replica,Raider.Services.RaidJournal.Resolve(db,id,conflictId,changes,detail,expectedHeads))
end

-- The receiver accepts operations after the transport has checked the peer,
-- current author, request and raid policy. A deferred application holds the
-- prepared operation and only has to repeat the journal write.
function Operations.CreateReceiver(journal,db,options)
    local receiver={}

    function receiver.Prepare(operation,checkpoint,scope,source)
        if not checkpoint and journal.ExpandTransferOperation then
            local expanded,reason=journal.ExpandTransferOperation(db,operation)
            if not expanded then
                return nil,reason,reason=="missing-dependency" or reason=="checkpoint-required"
            end
            operation=expanded
        end
        local validate=checkpoint and options.validateCheckpoint or options.validateOperation
        if validate then
            local valid,reason=validate(operation,scope,source)
            if not valid then return nil,reason or "invalid-domain-operation" end
        end
        return operation
    end

    function receiver.Apply(operation,checkpoint)
        if operation.compacted and checkpoint~=true then return false,"checkpoint-envelope-required" end
        if checkpoint then
            if type(journal.ApplyCheckpointEntry)~="function" then return false,"checkpoint-unsupported" end
            return journal.ApplyCheckpointEntry(db,operation)
        end
        return journal.Apply(db,operation)
    end

    function receiver.BeginStateImport(manifest,authority,scope,source)
        return journal.BeginStateImport(db,manifest,{
            validateOperation=function(operation)
                if not authority(operation.author) then return false,"unauthorized-original-author" end
                return not options.validateOperation or options.validateOperation(operation,scope,source)
            end,
            validateCheckpoint=function(operation)
                if not authority(operation.author) then return false,"unauthorized-original-author" end
                return not options.validateCheckpoint or options.validateCheckpoint(operation,scope,source)
            end,
            dependencies=options.stateDependencies
        })
    end

    function receiver.PushStateEntry(job,entry,owned)
        if owned and job.PushDecoded then return job:PushDecoded(entry) end
        return job:Push(entry)
    end

    function receiver.Publish(operation,status,source,scope)
        if options.onApply and status~="checkpoint-marker" and status~="history-hydrated" and status~="session-retired" then
            options.onApply(operation,status,source,scope)
        end
    end

    return receiver
end
