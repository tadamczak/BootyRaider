local Raider = BootyRaider
local Audit = {}
Raider.Services.RaidAudit = Audit

local function Store()
    local db = Raider.Database.Ensure()
    local journal, reason = Raider.Services.RaidJournal.Ensure(db)
    if not journal then error(reason) end
    if Raider.Services.RaidJournal.SetReferenceDependencies then
        Raider.Services.RaidJournal.SetReferenceDependencies(db,Audit.GetSavedReferenceDependencies)
    end
    return db
end
local function IsTest()
    return Raider.Services.TestRaid and Raider.Services.TestRaid.IsActive()
end
function Audit.IsLogRecording(id,db)
    if type(id)~="string" or id=="" then return false end
    db=db or Raider.Database.Ensure()
    local preferences=db.raidLogRecording
    return type(preferences)~="table" or preferences[id]~=false
end
local function SetLogRecording(id, enabled)
    if type(id)~="string" or id=="" or string.len(id)>300 then return false,"Select a raid session first." end
    local db=Store()
    if type(db.raidLogRecording)~="table" then db.raidLogRecording={} end
    db.raidLogRecording[id]=enabled
    return true
end
function Audit.StartLogRecording(id)
    return SetLogRecording(id, true)
end
function Audit.StopLogRecording(id)
    return SetLogRecording(id, false)
end
function Audit.EnsureIdentity(record)
    if not record then return nil end
    if not record.syncRaidId then record.syncRaidId = Raider.Services.RaidJournal.NewRaidId(Store()) end
    return record.syncRaidId
end
function Audit.GetLocalRecordPrefix()
    return Store().raidJournal.replicaId..":record:"
end
function Audit.OwnsRecordId(id)
    local prefix=Audit.GetLocalRecordPrefix()
    return type(id)=="string" and string.sub(id,1,string.len(prefix))==prefix
end
function Audit.Commit(record, kind, changes, detail, visible)
    if not record or IsTest() then return true end
    local replica=Raider.Runtime and Raider.Runtime.replica
    if record.syncRaidId and replica and replica.IsSessionDeleted and replica.IsSessionDeleted(record.syncRaidId) then
        local historyKinds={['raid.edit']=true,['raid.metadata']=true,['raid.flags']=true,['raid.snapshot.delete']=true,['raid.statistic.delete']=true,['csr.archive']=true,['csr.activate']=true}
        if not historyKinds[kind] then return false,"This active session was deleted. Load its saved snapshot to start a new session." end
        local archived={}
        for _,change in ipairs(changes) do
            local key=change.key
            if key=="raid:metadata" or key=="raid:loot-rules" or key=="raid:csr-policy" or string.find(key,"^saved:") or string.find(key,"^csr:") or string.find(key,"^sr:") or string.find(key,"^loot:") then
                local entry={key="archive:"..key,value=change.value}
                if change.deleted then
                    if string.find(key,"^sr:") or string.find(key,"^loot:") then entry.deleted=true;entry.value=nil
                    else entry.value=false end
                end
                table.insert(archived,entry)
            end
        end
        changes=archived
    end
    local id = Audit.EnsureIdentity(record)
    local db=Store()
    local normalized,failure=Audit.NormalizeSavedChanges(record,changes,db,kind)
    if not normalized then return false,failure end
    return Raider.Services.RaidOperations.CommitRaidChanges(db,replica,id,kind,normalized,detail,visible)
end
function Audit.Metadata(record)
    return {id=record.snapshotId or record.id or "", raidName=record.raidName or "Other",
        displayName=record.displayName or "", endedAt=record.endedAt,
        startedAt=record.sessionStartedAt or record.startedAt or record.createdAt,
        savedAt=record.lastSavedAt or record.savedAt,modifiedAt=record.modifiedAt}
end
local function ReserveItems(values)
    local items={};for index,item in ipairs(values or {}) do items[index]=item end;return items
end
function Audit.SRValue(member,attendance)
    local items = {}
    for index, item in ipairs(member.srItemIds or {}) do items[index] = item end
    local value={name=member.name, items=items, exception=member.srException==true,sourceName=member.srSourceName,optOut=member.srOptOut==true and true or nil}
    local custom=attendance and attendance.srCustomChanges
    local key=string.lower(member.name or "")
    local itemChange=custom and custom["items:"..key]
    local exceptionChange=custom and custom["exception:"..key]
    if itemChange or exceptionChange then
        value.custom={}
        if itemChange then value.custom.items={itemIds=ReserveItems(itemChange.itemIds),sourceName=itemChange.sourceName,optOut=itemChange.optOut} end
        if exceptionChange then value.custom.exception={allowed=exceptionChange.allowed==true} end
    end
    return value
end
function Audit.MemberChanges(members,attendance,departedMembers)
    local changes, included = {}, {}
    for collectionIndex=1,2 do
      local collection=collectionIndex==1 and members or departedMembers
      for _, member in ipairs(collection or {}) do
        local key = string.lower(member.name or "")
        if key ~= "" and not included[key] then
            table.insert(changes,{key="sr:"..key,value=Audit.SRValue(member,attendance)})
            table.insert(changes,{key="member:"..key,value=Audit.MemberValue(member)})
            included[key]=true
        end
      end
    end
    return changes
end
function Audit.MemberValue(member)
    return {name=member.name,class=member.class or "",classFile=member.classFile or "",guildRank=member.guildRank or "",
        guildMember=member.guildMember,level=member.level,subgroup=member.subgroup,raidRank=member.raidRank,online=member.online,zone=member.zone,
        joinedAt=member.joinedAt,leftAt=member.leftAt}
end
local memberFields={name=true,class=true,classFile=true,guildRank=true,guildMember=true,level=true,
    subgroup=true,raidRank=true,online=true,zone=true,joinedAt=true,leftAt=true}
local function SameObservedMember(member,current)
    if not current or current.deleted~=nil or current.conflicted or current.pendingReconcile or current.pendingCheckpoint
        or type(current.value)~="table" then return false end
    local value=current.value
    for key in pairs(memberFields) do
        local observed=member[key]
        if key=="class" or key=="classFile" or key=="guildRank" then observed=observed or "" end
        if value[key]~=observed then return false end
    end
    for key in pairs(value) do if not memberFields[key] then return false end end
    return true
end
function Audit.ObserveRoster(attendance,lateReserves,importChanged,previousAttendance)
    if not attendance or not attendance.syncRaidId or IsTest() then return true end
    local db=Store()
    local raid=db.raidJournal.raids[attendance.syncRaidId]
    local conflicts=Raider.Services.RaidConflict
    -- Compare with committed causal state, not the previous local snapshot:
    -- remote changes, conflicts and unfinished reconciliation must still commit
    -- through the normal validation path. Only proven no-op payloads are omitted.
    local settled=raid and not raid.tombstone and not (conflicts and conflicts.IsReconciling(db.raidJournal,raid))
    local changes,included={},{}
    for collectionIndex=1,2 do
        local collection=collectionIndex==1 and attendance.members or attendance.departedMembers
        for _,member in ipairs(collection or {}) do
            local key=string.lower(member.name)
            if not included[key] then
                local recordKey="member:"..key
                if not settled or not SameObservedMember(member,raid.records[recordKey]) then
                    table.insert(changes,{key=recordKey,value=Audit.MemberValue(member)})
                end
                included[key]=true
            end
        end
    end
    if lateReserves or importChanged then
        local records=raid and raid.records
        local source=records and records["import:sr"]
        -- A peer can commit a newer import before the local attendance is
        -- projected. Assign only against the source we actually matched.
        if source and (source.conflicted or source.pendingReconcile or source.pendingCheckpoint or source.deleted
            or not Raider.Services.RaidJournal.Equal(source.value,Audit.ImportValue(previousAttendance.softReserveImport))) then
            return false,"raid-sr-projection-pending"
        end
        if lateReserves then
            for _,member in ipairs(lateReserves) do
                local key="sr:"..string.lower(member.name)
                local current=records and records[key]
                local value=current and current.value
                local assigned=Audit.SRValue(member,attendance)
                if current and (current.conflicted or current.pendingReconcile or current.pendingCheckpoint
                    or value and (value.optOut or value.custom and value.custom.items or table.getn(value.items or {})>0
                        or (value.exception==true)~=assigned.exception
                        or not Raider.Services.RaidJournal.Equal(value.custom and value.custom.exception,
                            assigned.custom and assigned.custom.exception))) then
                    return false,"raid-sr-projection-pending"
                end
                table.insert(changes,{key=key,value=assigned})
            end
        end
        if importChanged then
            table.insert(changes,{key="import:sr",value=Audit.ImportValue(attendance.softReserveImport)})
        end
    end
    local actor=type(UnitName)=="function" and UnitName("player") or "Unknown"
    table.insert(changes,{key="recorder:"..string.lower(actor),value={name=actor,state="active"}})
    return Audit.Commit(attendance,"raid.observe",changes,nil,false)
end
-- A failed physical delivery write still restricts the recipient. Keep newer
-- journal facts as well when projecting or retrying that local receipt.
function Audit.MergePendingEntitlements(target,previous)
    -- Older failed receipts have only the local restriction and its error.
    previous=previous.pendingConsumption or previous
    if previous.srConsumedAt then
        target.srConsumedAt=target.srConsumedAt or {}
        for key,stamp in pairs(previous.srConsumedAt) do
            target.srConsumedAt[key]=target.srConsumedAt[key] or stamp
        end
    end
    if previous.reyCoinUsedAt and not target.reyCoinUsedAt then
        target.reyCoinUsedAt=previous.reyCoinUsedAt
        target.reyCoinItemLink=previous.reyCoinItemLink
    end
end
local function CurrentEntitlement(member,attendance,db)
    -- Incoming operations commit before the corresponding roster refresh.
    -- Base edits on the same revision the journal will use for their parent.
    if not attendance or not attendance.syncRaidId or IsTest() then return end
    local state=(db or Store()).raidJournal
    local raid=state.raids[attendance.syncRaidId]
    if not raid then return end
    local key="entitlement:"..string.lower(member.name)
    local record=raid.records[key]
    local conflicts=Raider.Services.RaidConflict
    if conflicts and conflicts.IsReconciling(state,raid) then
        local heads=raid.heads and raid.heads[key]
        local id=heads and next(heads)
        if id and (next(heads,id) or not record or record.revision~=id) then
            -- A physical receipt can use a unique new head immediately. A save
            -- must wait until that revision can be pinned by its saved members.
            if not next(heads,id) then record=conflicts.HeadRecord(state,key,id) end
            return record and record.value,"reconciliation-pending"
        end
    end
    if record then
        -- Save As creates a fresh destination, so its journal cannot detect a
        -- disputed right on the source by checking destination records alone.
        return record.deleted and {} or record.value,record.conflicted and "conflict-requires-resolution" or nil
    end
end
function Audit.MarkEntitlementFailure(attendance,member,reason)
    -- Retain only the failed consumption. Replaying a full old member would
    -- also undo later resets of unrelated rights by another officer.
    local current=CurrentEntitlement(member,attendance) or {}
    local pending={srConsumedAt={}}
    for key,stamp in pairs(member.srConsumedAt or {}) do
        if not current.srConsumedAt or not current.srConsumedAt[key] then pending.srConsumedAt[key]=stamp end
    end
    if member.reyCoinUsedAt and not current.reyCoinUsedAt then
        pending.reyCoinUsedAt=member.reyCoinUsedAt
        pending.reyCoinItemLink=member.reyCoinItemLink
    end
    member.pendingConsumption=pending
    member.entitlementAuditFailure=tostring(reason)
end
function Audit.EntitlementValue(member,attendance,db)
    local source,failure=CurrentEntitlement(member,attendance,db)
    source=source or member
    local consumed={}
    for key,value in pairs(source.srConsumedAt or {}) do consumed[key]=value end
    local value={name=member.name,srConsumedAt=consumed,reyCoinUsedAt=source.reyCoinUsedAt,reyCoinItemLink=source.reyCoinItemLink}
    if member.entitlementAuditFailure then Audit.MergePendingEntitlements(value,member) end
    return value,failure
end
function Audit.Entitlement(attendance,member,value,kind,visible)
    return Audit.Commit(attendance,kind or "entitlement.observe",{{key="entitlement:"..string.lower(member.name),value=value}},
        {subject=member.name},visible)
end
local function AppendEntitlements(changes,attendance,reset,source,db)
    local included={}
    for _,group in ipairs({attendance.members or {},attendance.departedMembers or {}}) do
        for _,member in ipairs(group) do
            local key=string.lower(member.name)
            if not included[key] then
                if reset then included[key]={name=member.name,srConsumedAt={}}
                else
                    local value,failure=Audit.EntitlementValue(member,source,db)
                    if failure then return nil,failure end
                    included[key]=value
                end
                table.insert(changes,{key="entitlement:"..key,value=included[key]})
            end
        end
    end
    return included
end
local function Recorder(state)
    local actor=type(UnitName)=="function" and UnitName("player") or "Unknown"
    return {key="recorder:"..string.lower(actor),value={name=actor,state=state}}
end
-- Edit dialogs retain only causal identities, never copied raid payloads. A
-- received edit invalidates the draft even before its visible projection runs.
function Audit.CaptureEditBase(record,keys)
    local id=type(record)=="table" and record.syncRaidId or record
    if not id or IsTest() then return nil end
    local db=Store();local raid=db.raidJournal.raids[id]
    local baseline={raidId=id,heads={},keys=keys}
    local selected={}
    if keys then for _,key in ipairs(keys) do selected[key]=true end
    else for key in pairs(raid and raid.records or {}) do if not string.find(key,"^recorder:") then selected[key]=true end end end
    for key in pairs(selected) do
        local heads={}
        for head in pairs(raid and raid.heads and raid.heads[key] or {}) do table.insert(heads,head) end
        if table.getn(heads)==0 and raid and raid.records[key] and raid.records[key].revision then heads[1]=raid.records[key].revision end
        table.sort(heads);baseline.heads[key]=heads
    end
    return baseline
end
function Audit.CheckEditBase(baseline)
    if not baseline then return true end
    local current=Audit.CaptureEditBase(baseline.raidId,baseline.keys)
    if not current or not Raider.Services.RaidJournal.Equal(baseline.heads,current.heads) then
        return false,"Raid data changed. Draft kept.\nReopen the editor to review new values."
    end
    return true
end
function Audit.ImportValue(importInfo)
    importInfo=importInfo or {}
    local value={id=importInfo.id,origin=importInfo.origin,url=importInfo.url or "",unmatched=importInfo.unmatchedReservations or {}}
    if importInfo.customReview and table.getn(importInfo.customReview)>0 then
        value.review={}
        for _,change in ipairs(importInfo.customReview) do
            table.insert(value.review,{name=change.name,kind=change.kind,sourceName=change.sourceName,allowed=change.allowed,
                itemIds=change.itemIds and ReserveItems(change.itemIds),optOut=change.optOut})
        end
    end
    if type(importInfo.rollForExport)=="string" and importInfo.rollForExport~="" then
        value.exportChunks={}
        for offset=1,string.len(importInfo.rollForExport),4096 do table.insert(value.exportChunks,string.sub(importInfo.rollForExport,offset,offset+4095)) end
    end
    return value
end
function Audit.Reserves(attendance,kind,members,detail,importInfo)
    local changes = {}
    for _, member in ipairs(members or attendance.members or {}) do
        table.insert(changes,{key="sr:"..string.lower(member.name),value=Audit.SRValue(member,attendance)})
    end
    if importInfo then
        table.insert(changes,{key="import:sr",value=Audit.ImportValue(importInfo)})
    end
    return Audit.Commit(attendance,kind,changes,detail)
end
function Audit.Start(attendance)
    local changes = Audit.MemberChanges(attendance.members,attendance,attendance.departedMembers)
    if attendance.softReserveImport then table.insert(changes,{key="import:sr",value=Audit.ImportValue(attendance.softReserveImport)}) end
    table.insert(changes,{key="raid:metadata",value=Audit.Metadata(attendance)})
    table.insert(changes,{key="raid:lifecycle",value="active"})
    table.insert(changes,{key="raid:loot-rules",value=Raider.Database.CopyLootRules(Raider.Database.EnsureRaidLootRules(attendance))})
    table.insert(changes,{key="raid:csr-policy",value=assert(Raider.Services.CSR.CopyPolicy(attendance.csrPolicy))})
    table.insert(changes,Recorder("active"))
    AppendEntitlements(changes,attendance)
    return Audit.Commit(attendance,"raid.start",changes,{subject=attendance.snapshotId or "",raidName=attendance.raidName})
end
function Audit.LootValue(member,loot)
    return {recipient=member.name,item=tonumber(loot.itemId) or loot.itemId or loot.name,name=loot.name,link=loot.link,count=loot.count or 1,
        ordinary=loot.ordinaryReceipt==true,historyKey=loot.awardHistoryKey,timestamp=tonumber(loot.timestamp or loot.time)}
end
local function Copy(value)
    if type(value)~="table" then return value end
    local result={};for key,item in pairs(value) do result[key]=Copy(item) end;return result
end
local function Item(value)
    if type(value)~="table" then return value end
    return tonumber(value.itemId or value.id) or value.name or value.itemName
end
local function SameItem(left,right)
    if tonumber(left) and tonumber(right) then return tonumber(left)==tonumber(right) end
    return string.lower(tostring(left or ""))==string.lower(tostring(right or ""))
end
local function Records(record)
    local db=Store();local journal=Raider.Services.RaidJournal
    local raid=record.syncRaidId and db.raidJournal.raids[record.syncRaidId]
    local result={}
    for key in pairs(raid and raid.records or {}) do
        local value=journal.GetRecord(db,record.syncRaidId,key)
        if value and not value.deleted then result[key]=value.value end
    end
    return result,db
end
local function FindAllocation(candidates,used,recipient,item,anyRecipient)
    for _,candidate in ipairs(candidates) do
        if not used[candidate.id] and SameItem(candidate.item,item)
            and (anyRecipient or string.lower(candidate.recipient)==string.lower(recipient)) then return candidate.id end
    end
end
local function CanonicalAllocations(records)
    local result={}
    for key,value in pairs(records) do
        if string.sub(key,1,5)=="loot:" then table.insert(result,{id=string.sub(key,6),recipient=value.recipient,item=value.item}) end
    end
    table.sort(result,function(a,b)return a.id<b.id end);return result
end

-- Stage historical edits against the same SR/member/allocation identities used
-- by live edits. Saved-only fields remain in saved:member; their parallel copy
-- is never allowed to overwrite a newer canonical SR simply because Save ran.
function Audit.PrepareSavedMemberChanges(record,members,changes)
    local prepared=Copy(members)
    local canonical,db=Records(record)
    local journal=Raider.Services.RaidJournal
    local current,candidates,matchedOld={},{},{}
    local available=CanonicalAllocations(canonical)
    for _,member in ipairs(record.members or {}) do
        local name=string.lower(member.name or "");current[name]=member
        for _,loot in ipairs(member.lootItems or {}) do
            local id=loot.syncRecordId or FindAllocation(available,matchedOld,member.name,Item(loot))
            if id then
                matchedOld[id]=true
                table.insert(candidates,{id=id,recipient=member.name,item=Item(loot)})
            end
        end
    end
    local used,changedLoot={},{}
    -- Reserve explicit identities before matching rows whose editor omitted IDs.
    for _,member in ipairs(prepared) do
        for _,loot in ipairs(member.lootItems or {}) do
            if loot.syncRecordId then
                if used[loot.syncRecordId] then return nil,"One loot allocation cannot occur twice in the saved raid." end
                used[loot.syncRecordId]=true
            end
        end
    end
    for _,member in ipairs(prepared) do
        local name=string.lower(member.name or "")
        local previous=current[name]
        local sr=canonical["sr:"..name]
        if not previous or not sr or not journal.Equal(previous.srItems or {},member.srItems or {}) then
            local items={}
            for _,item in ipairs(member.srItems or {}) do
                local reference=Item(item)
                if reference==nil then return nil,"Every saved SR needs an item name or ID." end
                table.insert(items,reference)
            end
            local value=Copy(sr or {})
            value.name=member.name;value.items=items;value.exception=sr and sr.exception==true or false
            value.optOut=nil
            value.sourceName=table.getn(items)>0 and (value.sourceName or member.name) or nil;value.custom=value.custom or {}
            value.custom.items={itemIds=Copy(items),sourceName=value.sourceName}
            table.insert(changes,{key="sr:"..name,value=value})
        end
        if not previous or not canonical["member:"..name] or previous.class~=member.class or previous.guildRank~=member.guildRank then
            local value=Copy(canonical["member:"..name] or {})
            value.name=member.name;value.class=member.class or "";value.guildRank=member.guildRank or ""
            if member.classFile then value.classFile=member.classFile
            elseif previous and previous.class~=member.class then value.classFile=string.upper(tostring(member.class or "")) end
            table.insert(changes,{key="member:"..name,value=value})
        end
        local edited=not previous or not journal.Equal(previous.lootItems or {},member.lootItems or {})
        changedLoot[name]=edited
        for _,loot in ipairs(member.lootItems or {}) do
            if not loot.syncRecordId then
                loot.syncRecordId=FindAllocation(candidates,used,member.name,Item(loot))
                    or FindAllocation(candidates,used,member.name,Item(loot),true)
                    or journal.NewRecordId(db)
                used[loot.syncRecordId]=true
            end
            local existing=canonical["loot:"..loot.syncRecordId]
            if edited or not existing then
                local value=Copy(existing or {})
                local item=Item(loot)
                value.recipient=member.name;value.item=item
                value.name=loot.name or (existing and SameItem(existing.item,item) and existing.name or nil)
                if existing and not SameItem(existing.item,item) then value.link=nil end
                value.count=tonumber(loot.count) or 1;value.ordinary=existing and existing.ordinary==true or false
                if existing and (existing.item~=item or existing.count~=value.count) then value.pickup=nil end
                if not existing then value.timestamp=loot.timestamp end
                table.insert(changes,{key="loot:"..loot.syncRecordId,value=value})
            end
        end
    end
    for _,candidate in ipairs(candidates) do
        if not used[candidate.id] and changedLoot[string.lower(candidate.recipient)] then
            table.insert(changes,{key="loot:"..candidate.id,deleted=true})
        end
    end
    return prepared
end

local function PrepareLiveLoot(attendance,changes)
    local canonical,db=Records(attendance)
    local candidates=CanonicalAllocations(canonical)
    local used,names,pending,ids,explicit={},{},{},{},{}
    for _,group in ipairs({attendance.members or {},attendance.departedMembers or {}}) do
        for _,member in ipairs(group) do
            for _,loot in ipairs(member.loot or {}) do if loot.syncRecordId then explicit[loot.syncRecordId]=true end end
        end
    end
    local unavailable=Copy(explicit)
    for _,group in ipairs({attendance.members or {},attendance.departedMembers or {}}) do
        for _,member in ipairs(group) do
            local name=string.lower(member.name or "")
            if not names[name] then
                names[name]=true;ids[name]={}
                for index,loot in ipairs(member.loot or {}) do
                    local id=loot.syncRecordId or FindAllocation(candidates,unavailable,member.name,loot.itemId or loot.name)
                        or Raider.Services.RaidJournal.NewRecordId(db)
                    if used[id] then return nil,"One loot allocation cannot occur twice in a raid." end
                    used[id]=true;unavailable[id]=true;ids[name][index]=id
                    local value=Audit.LootValue(member,loot)
                    local original=canonical["loot:"..id]
                    -- Older awards may omit false. Don't supersede an officer's
                    -- allocation just to serialize the default during a save.
                    if original and original.ordinary==nil and not value.ordinary then value.ordinary=nil end
                    if original and original.pickup and original.item==value.item and original.count==value.count and original.link==value.link then
                        value.pickup=original.pickup
                    end
                    table.insert(changes,{key="loot:"..id,value=value})
                    table.insert(pending,{loot=loot,id=id})
                end
            end
        end
    end
    return {pending=pending,ids=ids}
end
local function PublishLootIds(prepared,entry,snapshot)
    for _,value in ipairs(prepared.pending) do value.loot.syncRecordId=value.id;value.loot.auditFailure=nil end
    for _,member in ipairs(entry and entry.members or {}) do
        local ids=prepared.ids[string.lower(member.name or "")] or {}
        for index,loot in ipairs(member.lootItems or {}) do if ids[index] then loot.syncRecordId=ids[index] end end
    end
    for _,group in ipairs({snapshot and snapshot.members or {},snapshot and snapshot.departedMembers or {}}) do
        for _,member in ipairs(group) do
            local ids=prepared.ids[string.lower(member.name or "")] or {}
            for index,loot in ipairs(member.loot or {}) do if ids[index] then loot.syncRecordId=ids[index];loot.auditFailure=nil end end
        end
    end
end
function Audit.Loot(attendance,member,loot,kind,visible,consumed)
    if IsTest() then return true end
    if not loot.syncRecordId then loot.syncRecordId=Raider.Services.RaidJournal.NewRecordId(Store()) end
    local changes={{key="loot:"..loot.syncRecordId,value=Audit.LootValue(member,loot)}}
    if kind=="loot.award" and consumed then
        table.insert(changes,{key="entitlement:"..string.lower(member.name),value=Audit.EntitlementValue(member)})
    end
    return Audit.Commit(attendance,kind,changes,{subject=member.name,item=loot.name or loot.itemId},visible)
end
function Audit.ResetLoot(attendance)
    local changes={}
    -- Matching receipts are still independent journal records. Leaving a
    -- hidden observation alive would bring the item back on the next sync.
    local raid=attendance.syncRaidId and Store().raidJournal.raids[attendance.syncRaidId]
    for key,record in pairs(raid and raid.records or {}) do
        if string.find(key,"^loot:") and not record.deleted then table.insert(changes,{key=key,deleted=true}) end
    end
    AppendEntitlements(changes,attendance,true)
    return Audit.Commit(attendance,"loot.reset",changes,{subject=attendance.snapshotId or ""})
end
function Audit.Trade(attendance,sender,remainder,recipient,loot,consumed)
    if IsTest() then return true end
    local changes={}
    if remainder then
        if not remainder.syncRecordId then remainder.syncRecordId=Raider.Services.RaidJournal.NewRecordId(Store()) end
        table.insert(changes,{key="loot:"..remainder.syncRecordId,value=Audit.LootValue(sender,remainder)})
    end
    if not loot.syncRecordId then loot.syncRecordId=Raider.Services.RaidJournal.NewRecordId(Store()) end
    table.insert(changes,{key="loot:"..loot.syncRecordId,value=Audit.LootValue(recipient,loot)})
    -- Only the allocation which kept the original ID represents the pickup.
    -- A split-off portion must not claim a second receipt on the carrier.
    local db=Store()
    local raid=attendance.syncRaidId and db.raidJournal.raids[attendance.syncRaidId]
    local original=raid and raid.records[changes[1].key]
    local source=original and not original.deleted and original.value
    local result=changes[1].value
    if source and source.link and source.link==result.link and source.item==result.item and source.count>=result.count then
        local op=Raider.Services.RaidJournal.GetReferenceOperation(db,original.revision)
        if source.pickup then result.pickup=source.pickup
        elseif op and (op.kind=="loot.observe" or op.kind=="loot.award") and source.timestamp then
            result.pickup={origin=op.origin,recipient=source.recipient,count=source.count,timestamp=source.timestamp}
        end
    end
    if consumed then
        table.insert(changes,{key="entitlement:"..string.lower(recipient.name),value=Audit.EntitlementValue(recipient)})
    end
    return Audit.Commit(attendance,"loot.correct",changes,{subject=recipient.name,item=loot.name or loot.itemId})
end
local function ReplaceSavedContent(attendance,changes)
    local included={}
    for _,change in ipairs(changes) do included[change.key]=true end
    local db=Store()
    local raid=attendance.syncRaidId and db.raidJournal.raids[attendance.syncRaidId]
    for key,record in pairs(raid and raid.records or {}) do
        -- An explicit replacement must not resurrect the destination's former
        -- roster/loot on projection. Archive choices keep their saved identity.
        local content=key=="import:sr" or string.find(key,"^member:") or string.find(key,"^sr:")
            or string.find(key,"^loot:") or string.find(key,"^entitlement:")
            or string.find(key,"^saved:member:") or string.find(key,"^allocation:")
        if content and not included[key] and not record.deleted then table.insert(changes,{key=key,deleted=true}) end
    end
end
function Audit.Save(attendance,entry,snapshot,endSession,copySource)
    local db=Store()
    local changes=Audit.MemberChanges(attendance.members,attendance,attendance.departedMembers)
    if attendance.softReserveImport then table.insert(changes,{key="import:sr",value=Audit.ImportValue(attendance.softReserveImport)}) end
    local prepared,reason=PrepareLiveLoot(attendance,changes)
    if not prepared then return false,reason end
    local source=copySource or attendance
    local rights,failure=AppendEntitlements(changes,attendance,false,source,db)
    if not rights then return false,failure,source.syncRaidId end
    table.insert(changes,{key="raid:metadata",value=Audit.Metadata(attendance)})
    table.insert(changes,Recorder(endSession and "ended" or "active"))
    local raid=attendance.syncRaidId and db.raidJournal.raids[attendance.syncRaidId]
    if copySource or not raid then
        table.insert(changes,{key="raid:loot-rules",value=Copy(attendance.lootRules or {})})
    end
    -- Settings affect new sessions; later saves/copies retain their captured policy.
    if copySource or not raid or not raid.records["raid:csr-policy"] then
        table.insert(changes,{key="raid:csr-policy",value=assert(Raider.Services.CSR.CopyPolicy(attendance.csrPolicy))})
    end
    if endSession or copySource or not raid or not raid.records["raid:lifecycle"] then
        table.insert(changes,{key="raid:lifecycle",value=(endSession or attendance.syncEnded) and "ended" or "active"})
    end
    table.insert(changes,{key="raid:save",value=attendance.saveOptions or {}})
    table.insert(changes,{key="saved:snapshot",value=true})
    table.insert(changes,{key="saved:statistic",value=attendance.saveOptions and (attendance.saveOptions.saveRaidStatistics or attendance.saveOptions.saveCSR) or false})
    if entry then
        table.insert(changes,{key="saved:flags",value={attendanceEnabled=entry.attendanceEnabled,csrEnabled=entry.csrEnabled}})
        for _,member in ipairs(entry.members or {}) do
            local lootItems=Copy(member.lootItems)
            local ids=prepared.ids[string.lower(member.name or "")] or {}
            for index,loot in ipairs(lootItems or {}) do if ids[index] then loot.syncRecordId=ids[index] end end
            table.insert(changes,{key="saved:member:"..string.lower(member.name),value={name=member.name,class=member.class,guildRank=member.guildRank,
                lootRank=member.lootRank,attendance=member.attendance,joinedAt=member.joinedAt,leftAt=member.leftAt,srItems=member.srItems,lootItems=lootItems}})
        end
    end
    if copySource then ReplaceSavedContent(attendance,changes) end
    -- Save reconciles the complete live view, but the wire operation contains
    -- only differences. Filter after replacement deletions have been derived.
    -- Keep disputed records so the journal still enforces conflict resolution.
    if raid then
        local delta={}
        for _,change in ipairs(changes) do
            local current=raid.records[change.key]
            if not current or current.conflicted or current.deleted~=change.deleted
                or not Raider.Services.RaidJournal.Equal(current.value,change.value) then
                table.insert(delta,change)
            end
        end
        changes=delta
    end
    local disabledCopy=copySource and not attendance.syncRaidId and db.raidSyncDisabled and db.raidSyncDisabled[copySource.syncRaidId]
    if disabledCopy then db.raidSyncDisabled[Audit.EnsureIdentity(attendance)]=true end
    local ok,operation=Audit.Commit(attendance,"raid.save",changes,{subject=attendance.snapshotId or "",
        endSession=endSession and true or nil,finalLoot=endSession and not copySource and entry and true or nil,
        saveAs=copySource and true or nil,csrEnabled=entry and entry.csrEnabled or nil,
        csrSavedAndEnded=entry and attendance.syncEnded and true or nil})
    if disabledCopy then
        if ok then db.raidSyncPolicyRevision=(db.raidSyncPolicyRevision or 0)+1
        else db.raidSyncDisabled[attendance.syncRaidId]=nil end
    end
    if ok then
        PublishLootIds(prepared,entry,snapshot)
        attendance.syncLocalAuditFailure=nil
        for _,group in ipairs({attendance.members or {},attendance.departedMembers or {},
                snapshot and snapshot.members or {},snapshot and snapshot.departedMembers or {}}) do
            for _,member in ipairs(group) do
                local value=rights[string.lower(member.name)]
                if value then
                    member.srConsumedAt=next(value.srConsumedAt) and Copy(value.srConsumedAt) or nil
                    member.reyCoinUsedAt=value.reyCoinUsedAt
                    member.reyCoinItemLink=value.reyCoinItemLink
                    member.entitlementAuditFailure=nil
                    member.pendingConsumption=nil
                end
            end
        end
    end
    return ok,operation
end
function Audit.StartFromSnapshot(attendance)
    local changes=Audit.MemberChanges(attendance.members,attendance,attendance.departedMembers)
    if attendance.softReserveImport then table.insert(changes,{key="import:sr",value=Audit.ImportValue(attendance.softReserveImport)}) end
    local prepared,reason=PrepareLiveLoot(attendance,changes)
    if not prepared then return false,reason end
    AppendEntitlements(changes,attendance)
    table.insert(changes,{key="raid:metadata",value=Audit.Metadata(attendance)})
    table.insert(changes,{key="raid:lifecycle",value="active"})
    table.insert(changes,{key="raid:loot-rules",value=Copy(attendance.lootRules or {})})
    table.insert(changes,{key="raid:csr-policy",value=assert(Raider.Services.CSR.CopyPolicy(attendance.csrPolicy))})
    table.insert(changes,Recorder("active"))
    local ok,operation=Audit.Commit(attendance,"raid.start",changes,{subject=attendance.snapshotId})
    if ok then PublishLootIds(prepared) end
    return ok,operation
end
function Audit.Leave(attendance)
    return Audit.Commit(attendance,"raid.leave",{Recorder("ended")},{subject=attendance.snapshotId or ""})
end
function Audit.End(attendance)
    if not attendance or IsTest() then return true end
    -- Ending explicitly chooses lifecycle only; disputed SR/loot remains unresolved.
    local db=Store()
    local id=Audit.EnsureIdentity(attendance)
    local replica=Raider.Runtime and Raider.Runtime.replica
    local flags=Raider.Services.RaidJournal.GetRecord(db,id,"saved:flags")
    local snapshot=Raider.Services.RaidJournal.GetRecord(db,id,"saved:snapshot")
    local csrEnabled=flags and not flags.deleted and flags.value and flags.value.csrEnabled==true
        and snapshot and not snapshot.deleted and snapshot.value==true
    return Raider.Services.RaidOperations.CommitPreparedLocal(db,replica,id,"raid.end",
        {{key="raid:lifecycle",value="ended"},Recorder("ended")},{subject=attendance.snapshotId or "",csrEnabled=csrEnabled or nil},true,true)
end
function Audit.GetLog(record,offset,limit)
    local id=type(record)=="table" and record.syncRaidId or record
    if not id then return {},0 end
    return Raider.Services.RaidJournal.GetLog(Store(),id,offset,limit)
end
function Audit.GetRevision(record)
    local id=type(record)=="table" and record.syncRaidId or record
    if not id then return 0 end
    return Raider.Services.RaidJournal.GetRevision(Store(),id)
end
function Audit.GetLogSummary(record,offset,limit)
    local id=type(record)=="table" and record.syncRaidId or record
    if not id then return {},0 end
    return Raider.Services.RaidJournal.GetLogSummary(Store(),id,offset,limit)
end
function Audit.GetChange(operationId,index)
    local db=Store();local journal=Raider.Services.RaidJournal
    local change,total=journal.GetChange(db,operationId,index)
    if not change or not string.find(change.key,"saved:member:") then return change,total end
    local operation=journal.GetReferenceOperation and journal.GetReferenceOperation(db,operationId) or journal.GetOperation(db,operationId)
    if not operation then return change,total end
    if type(change.before)=="table" and change.before.contentVersion==2 then
        local owner=change.base
        if not owner and change.bases and Raider.Services.RaidConflict then
            local common=Raider.Services.RaidConflict.Common(db.raidJournal,change.key,change.bases);owner=common and common.revision
        end
        local value,reason=Audit.ResolveSavedMember(db,operation.raidId,change.before,owner)
        if value then change.before=value else change.beforeReadError=reason end
    end
    if not change.deleted and type(change.value)=="table" and change.value.contentVersion==2 then
        local value,reason=Audit.ResolveSavedMember(db,operation.raidId,change.value,operationId)
        if value then change.value=value else change.valueReadError=reason end
    end
    return change,total
end
function Audit.FindRaidId(displayId)
    local db=Store()
    local wanted=string.lower(tostring(displayId or ""))
    for id,raid in pairs(db.raidJournal.raids) do
        local metadata=raid.records["raid:metadata"]
        if metadata and metadata.value and string.lower(tostring(metadata.value.id or ""))==wanted then return id end
    end
end
function Audit.LootFailure(loot,reason)
    -- A confirmed physical receipt cannot be rolled back. Retain the fact and
    -- its explicit audit failure instead of losing awarded loot on validation.
    loot.auditFailure=tostring(reason)
    local attendance=Raider.Database.GetRaidAttendance()
    if attendance then attendance.syncLocalAuditFailure=tostring(reason) end
    local runtime=Raider.Runtime
    if runtime and runtime.Print then runtime.Print("Loot recorded, but Raid Log needs attention: "..tostring(reason)) end
end

-- Saved members pin immutable facts, rather than copying the complete SR/loot
-- payload into every save. Old member values remain readable without migration.
local savedMetadata={"name","class","classFile","guildRank","lootRank","attendance","joinedAt","leftAt"}
local maxSavedLoot=4096
local savedOperationCache=setmetatable({}, {__mode="k"})
local function SavedText(value,maximum)
    return type(value)=="string" and string.len(value)>0 and string.len(value)<=maximum and not string.find(value,"%c")
end
local function RelativeId(value)
    return type(value)=="string" and string.find(value,"^#[1-9]%d*$") and tonumber(string.sub(value,2))>0
        and tonumber(string.sub(value,2))<=9007199254740991
end
local function ExpandReference(ref,owner)
    local key,revision=ref.key,ref.revision
    if RelativeId(revision) then
        if not owner then return nil,nil,"missing-saved-reference" end
        revision=owner.origin..":op:"..string.sub(revision,2)
    end
    local _,_,prefix,number=string.find(key,"^(.*loot:)#(%d+)$")
    if prefix then
        if not owner then return nil,nil,"missing-saved-reference" end
        key=prefix..owner.origin..":record:"..number
    end
    return key,revision
end
local function CompactReference(state,ref)
    if not ref then return end
    local prefix=state.replicaId..":op:"
    if string.sub(ref.revision,1,string.len(prefix))==prefix then
        local short="#"..string.sub(ref.revision,string.len(prefix)+1);if RelativeId(short) then ref.revision=short end
    end
    prefix="loot:"..state.replicaId..":record:"
    local archive=string.sub(ref.key,1,8)=="archive:" and "archive:" or ""
    local key=string.sub(ref.key,string.len(archive)+1)
    if string.sub(key,1,string.len(prefix))==prefix then
        local short="#"..string.sub(key,string.len(prefix)+1);if RelativeId(short) then ref.key=archive.."loot:"..short end
    end
end
local function Dense(values,maximum,check)
    if type(values)~="table" or getmetatable(values) or table.getn(values)>maximum then return false end
    local count=0
    for index,value in pairs(values) do
        if type(index)~="number" or index~=math.floor(index) or index<1 or index>table.getn(values) or not check(value) then return false end
        count=count+1
    end
    return count==table.getn(values)
end
local function SavedItem(value)
    return type(value)=="table" and (tonumber(value.itemId) and tonumber(value.itemId)>0 or SavedText(value.name,120))
        and (value.count==nil or type(value.count)=="number" and value.count>=0 and value.count<=1000000 and value.count==math.floor(value.count))
end
local function Reference(value,name,kind)
    if type(value)~="table" or getmetatable(value) or not SavedText(value.key,256)
        or not (value.revision=="@save" or SavedText(value.revision,300)) then return false end
    if string.sub(value.revision,1,1)=="#" and not RelativeId(value.revision) then return false end
    for key in pairs(value) do if key~="key" and key~="revision" and key~="kind" then return false end end
    if value.kind~=nil and value.kind~="saved" then return false end
    local key=string.gsub(value.key,"^archive:","")
    if string.sub(key,1,6)=="loot:#" and not RelativeId(string.sub(key,6)) then return false end
    if value.kind=="saved" then return key=="saved:member:"..name and value.revision~="@save" end
    return kind=="sr" and key=="sr:"..name or kind=="loot" and string.find(key,"^loot:")~=nil
        or kind=="entitlement" and key=="entitlement:"..name
end
local function SavedMetadataValid(value)
    for _,field in ipairs({"class","classFile","guildRank","lootRank"}) do
        local item=value[field]
        if item~=nil and (type(item)~="string" or string.len(item)>160 or string.find(item,"%c")) then return false end
    end
    for _,field in ipairs({"attendance","joinedAt","leftAt"}) do
        local item=value[field]
        if item~=nil and (type(item)~="number" or item~=item or item-item~=0 or item<0) then return false end
    end
    return true
end
function Audit.ValidateSavedMember(value)
    if type(value)~="table" or not SavedText(value.name,96) then return false end
    if value.contentVersion==nil then return true end
    if value.contentVersion~=2 or value.srItems~=nil or value.lootItems~=nil or not SavedMetadataValid(value) then return false end
    local allowed={contentVersion=true,srRef=true,lootRef=true,lootRefs=true,entitlementRef=true}
    for _,key in ipairs(savedMetadata) do allowed[key]=true end
    for key in pairs(value) do if not allowed[key] then return false end end
    local name=string.lower(value.name)
    if value.srRef~=nil and not Reference(value.srRef,name,"sr") then return false end
    if value.entitlementRef~=nil and (not Reference(value.entitlementRef,name,"entitlement") or value.entitlementRef.kind~=nil) then return false end
    if value.lootRef~=nil and (not Reference(value.lootRef,name,"loot") or value.lootRef.kind~="saved" or value.lootRefs~=nil) then return false end
    local used={}
    return value.lootRefs==nil or Dense(value.lootRefs,maxSavedLoot,function(ref)
        if not Reference(ref,name,"loot") or ref.kind~=nil or used[ref.key] then return false end
        used[ref.key]=true;return true
    end)
end
local function Metadata(value)
    local result={}
    for _,field in ipairs(savedMetadata) do result[field]=value[field] end
    return result
end
function Audit.SavedLootValue(value,key)
    return {itemId=tonumber(value.item),name=value.name or (type(value.item)=="string" and value.item or nil),
        count=value.count or 1,timestamp=value.timestamp,link=value.link,ordinaryReceipt=value.ordinary or nil,awardHistoryKey=value.historyKey,
        splitReceipt=value.pickup and value.ordinary or nil,syncRecordId=string.sub(string.gsub(key,"^archive:",""),6)}
end
local function ArchivedCopy(value)
    return {itemId=value.itemId,name=value.name,count=value.count or 1,timestamp=value.timestamp,link=value.link,syncRecordId=value.syncRecordId}
end
function Audit.BeginResolveSavedMember(db,raidId,value,ownerId)
    local state=db and db.raidJournal
    if not state or type(value)~="table" or not SavedText(value.name,96) then return nil,"invalid-saved-member" end
    if value.contentVersion~=nil then
        if value.contentVersion~=2 or value.srItems~=nil or value.lootItems~=nil or not SavedMetadataValid(value) then return nil,"invalid-saved-member" end
        local name=string.lower(value.name)
        if value.srRef and not Reference(value.srRef,name,"sr") or value.lootRef and (not Reference(value.lootRef,name,"loot")
            or value.lootRef.kind~="saved" or value.lootRefs~=nil) then return nil,"invalid-saved-member" end
        if value.entitlementRef and (not Reference(value.entitlementRef,name,"entitlement") or value.entitlementRef.kind~=nil) then return nil,"invalid-saved-member" end
        if value.lootRefs~=nil and (type(value.lootRefs)~="table" or getmetatable(value.lootRefs) or table.getn(value.lootRefs)>maxSavedLoot) then return nil,"invalid-saved-member" end
    end
    local function Operation(id)
        local journal=Raider.Services.RaidJournal
        return journal.GetReferenceOperation and journal.GetReferenceOperation(db,id) or state.operations[id]
    end
    local owner=ownerId and Operation(ownerId)
    local result=Metadata(value);result.srItems={};result.lootItems={}
    local job={phase=value.contentVersion==2 and "validate-refs" or "sr",index=1,result=result,usedRefs={},refCount=0}
    local function Array(values,maximum,after,canonical)
        if type(values)~="table" or getmetatable(values) or table.getn(values)>maximum then return false end
        job.validationArray=values;job.validationAfter=after;job.validationCanonical=canonical
        job.validationKey=nil;job.validationCount=0;job.phase="validate-array";return true
    end
    local function Find(ref)
        if not job.lookup then
            local key,revision,reason=ExpandReference(ref,owner)
            if not key then return nil,reason end
            local id=revision=="@save" and ownerId or revision
            job.lookup={id=id,key=key,seed=revision=="@save",seen={}}
        end
        local lookup=job.lookup
        local operation=lookup.id and Operation(lookup.id)
        if not operation then return nil,"missing-saved-reference" end
        if operation.compacted then return nil,"checkpoint-required" end
        if operation.raidId~=(owner and owner.raidId or raidId) then return nil,"invalid-saved-reference" end
        local cache=savedOperationCache[operation]
        if not cache then cache={changes={},position=1};savedOperationCache[operation]=cache end
        local change=cache.changes[lookup.key]
        if change then job.lookup=nil;return change.deleted and false or change.value end
        if not cache.complete then
            local entry=operation.changes[cache.position]
            if entry then
                cache.changes[entry.key]=entry
                if entry.key=="raid:seed" then cache.seed=entry.base end
                cache.position=cache.position+1
                if entry.key==lookup.key then job.lookup=nil;return entry.deleted and false or entry.value end
                return nil,"pending"
            end
            cache.complete=true
        end
        if lookup.seed and cache.seed and not lookup.seen[cache.seed] then
            lookup.seen[lookup.id]=true;lookup.id=cache.seed;return nil,"pending"
        end
        return nil,"invalid-saved-reference"
    end
    function job:Step(budget)
        if self.done then return true,self.result,self.failure,0 end
        budget=math.max(1,math.min(512,math.floor(tonumber(budget) or 64)))
        local used=0
        while used<budget and not self.done do
            used=used+1
            if self.phase=="validate-refs" then
                local key,ref=next(value.lootRefs or {},self.refKey)
                if key==nil then
                    if self.refCount~=table.getn(value.lootRefs or {}) then self.failure="invalid-saved-member";self.done=true
                    else self.phase="sr";self.usedRefs=nil end
                elseif type(key)~="number" or key<1 or key~=math.floor(key) or key>table.getn(value.lootRefs)
                    or not Reference(ref,string.lower(value.name),"loot") or ref.kind~=nil or self.usedRefs[ref.key] then
                    self.failure="invalid-saved-member";self.done=true
                else self.usedRefs[ref.key]=true;self.refCount=self.refCount+1;self.refKey=key end
            elseif self.phase=="validate-array" then
                local key,item=next(self.validationArray,self.validationKey)
                if key==nil then
                    if self.validationCount~=table.getn(self.validationArray) then self.failure="invalid-saved-reference";self.done=true
                    else self.phase=self.validationAfter;self.validationArray=nil end
                elseif type(key)~="number" or key<1 or key~=math.floor(key) or key>table.getn(self.validationArray)
                    or (self.validationCanonical and not (type(item)=="number" and item>0 or SavedText(item,120)))
                    or (not self.validationCanonical and not SavedItem(item)) then self.failure="invalid-saved-reference";self.done=true
                else self.validationCount=self.validationCount+1;self.validationKey=key end
            elseif self.phase=="sr" then
                local items
                if value.contentVersion==2 and value.srRef then
                    local source,reason=Find(value.srRef)
                    if reason and reason~="pending" then self.failure=reason;self.done=true
                    elseif not reason then
                        if type(source)~="table" then self.failure="invalid-saved-reference";self.done=true
                        elseif value.srRef.kind=="saved" then
                            if source.contentVersion~=nil then self.failure="invalid-saved-reference";self.done=true
                            else items=source.srItems or {} end
                        elseif string.lower(source.name or "")~=string.lower(value.name) then self.failure="invalid-saved-reference";self.done=true
                        else
                            result.srException=source.exception==true and true or nil
                            result.srOptOut=source.optOut==true and true or nil
                            result.srSourceName=source.sourceName
                            self.srSource=source.items or {};self.srCanonical=true
                            if not Array(self.srSource,40,"sr-items",true) then self.failure="invalid-saved-reference";self.done=true end
                        end
                    end
                else items=value.contentVersion==2 and {} or value.srItems or {} end
                if items then
                    self.srSource=items
                    if not Array(items,40,"sr-items") then self.failure="invalid-saved-reference";self.done=true end
                end
            elseif self.phase=="sr-items" then
                local item=self.srSource[self.index]
                if item~=nil then
                    if self.srCanonical then
                        if not (type(item)=="number" and item>0 or SavedText(item,120)) then self.failure="invalid-saved-reference";self.done=true
                        else table.insert(result.srItems,{itemId=type(item)=="number" and item or nil,name=type(item)=="string" and item or nil,count=1}) end
                    else table.insert(result.srItems,ArchivedCopy(item)) end
                    self.index=self.index+1
                else self.phase="entitlement";self.index=1 end
            elseif self.phase=="entitlement" then
                if not value.entitlementRef then self.phase="loot"
                else
                    local source,reason=Find(value.entitlementRef)
                    if reason and reason~="pending" then self.failure=reason;self.done=true
                    elseif not reason then
                        if type(source)~="table" or string.lower(source.name or "")~=string.lower(value.name)
                            or source.srConsumedAt~=nil and type(source.srConsumedAt)~="table" then self.failure="invalid-saved-reference";self.done=true
                        else
                            result.reyCoinUsedAt=source.reyCoinUsedAt;result.reyCoinItemLink=source.reyCoinItemLink
                            self.entitlementSource=source.srConsumedAt;self.entitlementKey=nil;self.entitlementCount=0
                            if source.srConsumedAt then result.srConsumedAt={};self.phase="consumed" else self.phase="loot" end
                        end
                    end
                end
            elseif self.phase=="consumed" then
                local key,stamp=next(self.entitlementSource,self.entitlementKey)
                if key==nil then self.entitlementSource=nil;self.phase="loot"
                elseif self.entitlementCount>=512 or not (type(key)=="number" and key>0 or SavedText(key,160))
                    or type(stamp)~="number" or stamp<0 or stamp~=stamp then self.failure="invalid-saved-reference";self.done=true
                else result.srConsumedAt[key]=stamp;self.entitlementKey=key;self.entitlementCount=self.entitlementCount+1 end
            elseif self.phase=="loot" then
                if value.contentVersion==2 and not value.lootRef then self.phase="loot-refs"
                else
                    local items
                    if value.contentVersion==2 then
                        local source,reason=Find(value.lootRef)
                        if reason and reason~="pending" then self.failure=reason;self.done=true
                        elseif not reason then
                            if type(source)~="table" or source.contentVersion~=nil then self.failure="invalid-saved-reference";self.done=true
                            else items=source.lootItems or {} end
                        end
                    else items=value.lootItems or {} end
                    if items then
                        self.lootSource=items
                        if not Array(items,maxSavedLoot,"loot-items") then self.failure="invalid-saved-reference";self.done=true end
                    end
                end
            elseif self.phase=="loot-items" then
                local item=self.lootSource[self.index]
                if item then table.insert(result.lootItems,ArchivedCopy(item));self.index=self.index+1 else self.done=true end
            else
                local ref=(value.lootRefs or {})[self.index]
                if not ref then self.done=true
                else
                    local source,reason=Find(ref)
                    if reason and reason~="pending" then self.failure=reason;self.done=true
                    elseif not reason then
                        if type(source)~="table" or string.lower(source.recipient or "")~=string.lower(value.name) then self.failure="invalid-saved-reference";self.done=true
                        else local key=ExpandReference(ref,owner);table.insert(result.lootItems,Audit.SavedLootValue(source,key));self.index=self.index+1 end
                    end
                end
            end
        end
        return self.done,self.done and not self.failure and result or nil,self.failure,used
    end
    return job
end
function Audit.ResolveSavedMember(db,raidId,value,ownerId)
    local job,reason=Audit.BeginResolveSavedMember(db,raidId,value,ownerId)
    if not job then return nil,reason end
    while true do local done,result,failure=job:Step(512);if done then return result,failure end end
end
function Audit.GetSavedReferenceDependencies(operation)
    local ids,used={},{}
    for _,change in ipairs(operation.changes or {}) do
        if change.key=="raid:seed" and change.base and not used[change.base] then used[change.base]=true;table.insert(ids,change.base) end
        local value=not change.deleted and change.value
        if type(value)=="table" and value.contentVersion==2 and string.find(change.key,"saved:member:") then
            local function Add(ref)
                if ref and ref.revision~="@save" then
                    local _,revision=ExpandReference(ref,operation)
                    if revision and not used[revision] then used[revision]=true;table.insert(ids,revision) end
                end
            end
            Add(value.srRef);Add(value.lootRef);Add(value.entitlementRef);for _,ref in ipairs(value.lootRefs or {}) do Add(ref) end
        end
    end
    return ids
end

local function SavedSource(db,state,ownerId,key)
    local seen={}
    while ownerId and not seen[ownerId] do
        seen[ownerId]=true
        local journal=Raider.Services.RaidJournal
        local operation=journal.GetReferenceOperation and journal.GetReferenceOperation(db,ownerId) or state.operations[ownerId]
        if not operation or operation.compacted then return nil,"missing-saved-reference" end
        local cache=savedOperationCache[operation]
        if cache and cache.changes[key] then return ownerId end
        local base
        if cache and cache.complete then base=cache.seed
        else
            for _,change in ipairs(operation.changes) do
                if change.key==key then return ownerId end
                if change.key=="raid:seed" then base=change.base end
            end
        end
        ownerId=base
    end
    return nil,"invalid-saved-reference"
end
local function PinReference(db,state,ref,ownerId)
    if not ref then return nil end
    local journal=Raider.Services.RaidJournal
    local owner=journal.GetReferenceOperation and journal.GetReferenceOperation(db,ownerId) or state.operations[ownerId]
    local key,revision,reason=ExpandReference(ref,owner)
    if not key then return nil,reason end
    local result={key=key,revision=revision,kind=ref.kind}
    if result.revision=="@save" then
        local id,reason=SavedSource(db,state,ownerId,result.key)
        if not id then return nil,reason end
        result.revision=id
    end
    return result
end
-- A copied value has a different immutable owner. Resolve relative references
-- before committing it. Cross-raid merges own their chosen frozen facts in the
-- target, rather than depending on unrelated source-raid operation payloads.
function Audit.PinSavedMember(db,value,ownerId,targetRaidId,changes)
    if type(value)~="table" or value.contentVersion~=2 then return Copy(value) end
    if not Audit.ValidateSavedMember(value) then return nil,"invalid-saved-member" end
    local state=db and db.raidJournal
    local journal=Raider.Services.RaidJournal
    local owner=state and (journal.GetReferenceOperation and journal.GetReferenceOperation(db,ownerId) or state.operations[ownerId])
    if not owner or owner.compacted then return nil,"missing-saved-reference" end
    local result=Metadata(value);result.contentVersion=2
    if not targetRaidId or targetRaidId==owner.raidId then
        local reason
        result.srRef,reason=PinReference(db,state,value.srRef,ownerId);if reason then return nil,reason end
        result.lootRef,reason=PinReference(db,state,value.lootRef,ownerId);if reason then return nil,reason end
        result.entitlementRef,reason=PinReference(db,state,value.entitlementRef,ownerId);if reason then return nil,reason end
        if value.lootRefs then
            result.lootRefs={}
            for _,ref in ipairs(value.lootRefs) do local pinned;pinned,reason=PinReference(db,state,ref,ownerId);if not pinned then return nil,reason end;table.insert(result.lootRefs,pinned) end
        end
    else
        if type(changes)~="table" then return nil,"missing-save-changes" end
        local frozen,reason=Audit.ResolveSavedMember(db,owner.raidId,value,ownerId);if not frozen then return nil,reason end
        local target=state.raids[targetRaidId]
        local pending={};for _,change in ipairs(changes) do pending[change.key]=change end
        local function Ref(key,fact)
            local change=pending[key]
            if change and not change.deleted and journal.Equal(change.value,fact) then return {key=key,revision="@save"} end
            if change then return end
            local current=target and target.records[key]
            if current and not current.deleted and current.revision and journal.Equal(current.value,fact) then return {key=key,revision=current.revision} end
        end
        local function Own(key,fact)
            key=string.gsub(key,"^archive:","")
            local ref=Ref(key,fact);if ref then return ref end
            key="archive:"..key;ref=Ref(key,fact);if ref then return ref end
            if pending[key] then return nil,"inconsistent-saved-content" end
            local change={key=key,value=Copy(fact)};pending[key]=change;table.insert(changes,change)
            return {key=key,revision="@save"}
        end
        local function Fact(ref)
            local pinned,failure=PinReference(db,state,ref,ownerId);if not pinned then return nil,failure end
            local operation=journal.GetReferenceOperation and journal.GetReferenceOperation(db,pinned.revision) or state.operations[pinned.revision]
            if not operation or operation.compacted or operation.raidId~=owner.raidId then return nil,"missing-saved-reference" end
            local cache=savedOperationCache[operation]
            local known=cache and cache.changes[pinned.key]
            if known then if known.deleted then return nil,"invalid-saved-reference" end;return known.value end
            for _,change in ipairs(operation.changes) do if change.key==pinned.key and not change.deleted then return change.value end end
            return nil,"invalid-saved-reference"
        end
        if value.srRef then
            local reserve
            if value.srRef.kind=="saved" then
                reserve={name=value.name,items={},exception=frozen.srException==true,optOut=frozen.srOptOut,sourceName=frozen.srSourceName}
                for _,item in ipairs(frozen.srItems) do table.insert(reserve.items,Item(item)) end
            else reserve,reason=Fact(value.srRef);if not reserve then return nil,reason end end
            result.srRef,reason=Own("sr:"..string.lower(value.name),reserve);if not result.srRef then return nil,reason end
        end
        if value.entitlementRef then
            local entitlement;entitlement,reason=Fact(value.entitlementRef);if not entitlement then return nil,reason end
            result.entitlementRef,reason=Own("entitlement:"..string.lower(value.name),entitlement);if not result.entitlementRef then return nil,reason end
        end
        result.lootRefs={}
        for index,loot in ipairs(frozen.lootItems) do
            local allocation,key
            if value.lootRef then
                allocation={recipient=value.name,item=Item(loot),name=loot.name,count=loot.count or 1,timestamp=loot.timestamp,link=loot.link,
                    ordinary=loot.ordinaryReceipt,historyKey=loot.awardHistoryKey}
                key="loot:"..(loot.syncRecordId or journal.NewRecordId(db))
            else
                local ref=value.lootRefs[index];allocation,reason=Fact(ref);if not allocation then return nil,reason end
                key=ExpandReference(ref,owner)
            end
            local ref;ref,reason=Own(key,allocation);if not ref then return nil,reason end;table.insert(result.lootRefs,ref)
        end
    end
    CompactReference(state,result.srRef);CompactReference(state,result.lootRef);CompactReference(state,result.entitlementRef)
    for _,ref in ipairs(result.lootRefs or {}) do CompactReference(state,ref) end
    return result
end
-- Reopening freezes the completed result before the next live edit. Only
-- participants whose visible allocation or entitlement revisions changed
-- need a new checkpoint. Keep the original attendance, rank and SR revision.
function Audit.PinFinalLoot(db,id,statistic,changes)
    local state=db.raidJournal
    local records=state.raids[id].records
    local function Current(key)
        local record=records[key]
        if not record or record.deleted then return nil end
        if not record.revision or record.conflicted then return nil,"conflict-requires-resolution" end
        local ref={key=key,revision=record.revision}
        CompactReference(state,ref)
        return ref
    end
    for _,member in ipairs(statistic.members) do
        local name=string.lower(member.name)
        local key="saved:member:"..name
        local saved=records[key]
        if not saved or not saved.deleted and saved.value.contentVersion==2 then
            local value,reason
            if saved then value,reason=Audit.PinSavedMember(db,saved.value,saved.revision)
            else
                value=Metadata(member);value.contentVersion=2
                value.srRef,reason=Current("sr:"..name)
            end
            if reason then return false,reason end
            local rights,failure=Current("entitlement:"..name)
            if failure then return false,failure end
            local refs={}
            for index,loot in ipairs(member.lootItems) do
                local ref,err=Current("loot:"..loot.syncRecordId)
                if not ref then return false,err or "missing-saved-reference" end
                refs[index]=ref
            end
            local equal=Raider.Services.RaidJournal.Equal
            if value.lootRef or not equal(value.lootRefs or {},refs) or not equal(value.entitlementRef,rights) then
                value.lootRef=nil;value.lootRefs=refs;value.entitlementRef=rights
                if not Audit.ValidateSavedMember(value) then return false,"invalid-saved-member" end
                table.insert(changes,{key=key,value=value})
            end
        end
    end
    return true
end
local function SameSavedItems(left,right,loot)
    if table.getn(left or {})~=table.getn(right or {}) then return false end
    for index,item in ipairs(left or {}) do
        local other=right[index]
        if not other or not SameItem(Item(item),Item(other)) or (item.count or 1)~=(other.count or 1)
            or loot and (item.timestamp~=other.timestamp or item.syncRecordId and other.syncRecordId and item.syncRecordId~=other.syncRecordId) then return false end
    end
    return true
end
-- All producers (session saves and saved-history editors) enter here once.
-- Canonical reconciliations and references commit together, so a failed save
-- never publishes half a new frozen snapshot.
function Audit.NormalizeSavedChanges(record,changes,db,kind)
    local state=db and db.raidJournal
    local raid=state and record.syncRaidId and state.raids[record.syncRaidId]
    if not state then return nil,"invalid-database" end
    local journal=Raider.Services.RaidJournal
    local result,proposed={},{}
    for _,change in ipairs(changes) do result[table.getn(result)+1]=change;proposed[change.key]=change end
    local function Current(key) return raid and raid.records[key] end
    local function Source(key)
        local change=proposed[key]
        if change then return not change.deleted and change.value or nil end
        local current=Current(key);return current and not current.deleted and current.value
    end
    local function Ref(key)
        local change,current=proposed[key],Current(key)
        if change and (not current or current.deleted~=change.deleted or not journal.Equal(current.value,change.value)) then return {key=key,revision="@save"} end
        if not current or current.deleted or not current.revision then return nil,"missing-saved-reference" end
        return {key=key,revision=current.revision}
    end
    local function Add(key,value)
        if proposed[key] then return false,"inconsistent-saved-content" end
        local change={key=key,value=value};proposed[key]=change;table.insert(result,change)
        return true
    end
    for index,change in ipairs(changes) do
        local value=not change.deleted and change.value
        local _,_,name=string.find(change.key,"^saved:member:(.+)$")
        local archived=false
        if not name then _,_,name=string.find(change.key,"^archive:saved:member:(.+)$");archived=name~=nil end
        if name and type(value)=="table" and value.contentVersion==nil and (value.srItems~=nil or value.lootItems~=nil) then
            if not Dense(value.srItems or {},40,SavedItem) or not Dense(value.lootItems or {},maxSavedLoot,SavedItem) then return nil,"invalid-saved-member-items" end
            local previousKey=change.key
            local previous=Current(previousKey)
            if (not previous or previous.deleted) and archived then previousKey="saved:member:"..name;previous=Current(previousKey) end
            local old,reason
            if previous and not previous.deleted then
                old,reason=Audit.ResolveSavedMember(db,record.syncRaidId,previous.value,previous.revision)
                if not old then return nil,reason end
            end
            local sameSR=old and SameSavedItems(old.srItems,value.srItems,false)
            local sameLoot=old and SameSavedItems(old.lootItems,value.lootItems,true)
            local entitlementRef
            if previous and previous.value.contentVersion==2 then
                entitlementRef,reason=PinReference(db,state,previous.value.entitlementRef,previous.revision);if reason then return nil,reason end
            end
            local sameEntitlement=true
            if kind=="raid.save" then
                local current=Ref((archived and "archive:" or "").."entitlement:"..name)
                sameEntitlement=journal.Equal(entitlementRef,current);entitlementRef=current
            end
            if kind=="raid.save" and previous and previous.value.contentVersion==2 then
                if sameSR then
                    local pinned=PinReference(db,state,previous.value.srRef,previous.revision)
                    local current=Ref((archived and "archive:" or "").."sr:"..name)
                    sameSR=journal.Equal(pinned,current)
                end
                if sameLoot then
                    if previous.value.lootRef then sameLoot=false
                    else for _,ref in ipairs(previous.value.lootRefs or {}) do
                        local pinned=PinReference(db,state,ref,previous.revision)
                        local current=pinned and Ref(pinned.key)
                        if not journal.Equal(pinned,current) then sameLoot=false;break end
                    end end
                end
            end
            local normalized=Metadata(value);normalized.contentVersion=2
            if previous and previous.value.contentVersion==2 and sameSR and sameLoot and sameEntitlement and journal.Equal(Metadata(previous.value),Metadata(value)) then
                normalized=previous.value
            else
                if sameSR and previous then
                    if previous.value.contentVersion==2 then normalized.srRef,reason=PinReference(db,state,previous.value.srRef,previous.revision)
                    else normalized.srRef={kind="saved",key=previousKey,revision=previous.revision} end
                    if reason then return nil,reason end
                else
                    local key=(archived and "archive:" or "").."sr:"..name
                    local source=Source(key)
                    if not source and archived then key="sr:"..name;source=Source(key) end
                    local items={};for _,item in ipairs(value.srItems or {}) do table.insert(items,Item(item)) end
                    local matches=source and type(source.items)=="table" and table.getn(source.items)==table.getn(items)
                    if matches then for position,item in ipairs(items) do if not SameItem(item,source.items[position]) then matches=false;break end end end
                    if not matches then
                        key=(archived and "archive:" or "").."sr:"..name
                        local reserve=Copy(source or {});reserve.name=value.name;reserve.items=items;reserve.exception=reserve.exception==true
                        reserve.optOut=nil;reserve.custom=nil;reserve.sourceName=table.getn(items)>0 and (reserve.sourceName or value.name) or nil
                        local added,failure=Add(key,reserve);if not added then return nil,failure end
                    end
                    normalized.srRef,reason=Ref(key);if not normalized.srRef then return nil,reason end
                end
                if sameLoot and previous then
                    if previous.value.contentVersion==2 then
                        if previous.value.lootRef then normalized.lootRef,reason=PinReference(db,state,previous.value.lootRef,previous.revision)
                        else
                            normalized.lootRefs={}
                            for _,ref in ipairs(previous.value.lootRefs or {}) do
                                local pinned;pinned,reason=PinReference(db,state,ref,previous.revision)
                                if not pinned then return nil,reason end;table.insert(normalized.lootRefs,pinned)
                            end
                        end
                        if reason then return nil,reason end
                    else normalized.lootRef={kind="saved",key=previousKey,revision=previous.revision} end
                else
                    normalized.lootRefs={}
                    for _,loot in ipairs(value.lootItems or {}) do
                        local id=loot.syncRecordId or journal.NewRecordId(db)
                        local key=(archived and "archive:" or "").."loot:"..id
                        local source=Source(key)
                        if not source and archived then key="loot:"..id;source=Source(key) end
                        local matches=source and string.lower(source.recipient or "")==name and SameItem(source.item,Item(loot))
                            and (source.count or 1)==(loot.count or 1) and source.timestamp==loot.timestamp
                        if not matches then
                            key=(archived and "archive:" or "").."loot:"..id
                            local allocation=Copy(source or {});allocation.recipient=value.name;allocation.item=Item(loot);allocation.name=loot.name
                            allocation.count=loot.count or 1;allocation.timestamp=loot.timestamp;allocation.link=loot.link or allocation.link
                            local added,failure=Add(key,allocation);if not added then return nil,failure end
                        end
                        local ref;ref,reason=Ref(key);if not ref then return nil,reason end
                        table.insert(normalized.lootRefs,ref)
                    end
                end
            end
            if not previous or normalized~=previous.value then normalized.entitlementRef=entitlementRef end
            if not previous or normalized~=previous.value then
                CompactReference(state,normalized.srRef);CompactReference(state,normalized.lootRef);CompactReference(state,normalized.entitlementRef)
                for _,ref in ipairs(normalized.lootRefs or {}) do CompactReference(state,ref) end
            end
            result[index]={key=change.key,value=normalized}
        end
    end
    for _,prefix in ipairs({"","archive:"}) do
        local key=prefix.."saved:flags"
        local planned=proposed[key]
        local previous=Current(key) or prefix~="" and planned and Current("saved:flags")
        local checkpoint=(kind=="raid.save" or kind=="raid.start") and prefix==""
            and (Source("saved:snapshot")==true or Source("saved:statistic")==true)
        local preserve=planned and previous and not previous.deleted and type(previous.value)=="table" and previous.value.contentVersion==2
        if (checkpoint or preserve) and (not planned or not planned.deleted and type(planned.value)=="table") then
            local value=planned and planned.value or previous and not previous.deleted and previous.value or {}
            if type(value)~="table" then return nil,"invalid-save-options" end
            local flags=Copy(value)
            flags.contentVersion=2
            if planned then
                for index,entry in ipairs(result) do if entry.key==key then result[index]={key=key,value=flags};break end end
            else Add(key,flags) end
        end
    end
    return result
end
