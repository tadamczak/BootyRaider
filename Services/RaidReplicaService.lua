local Raider=BootyRaider
local Replica={policy=2}
Raider.Services.RaidReplica=Replica
local function Copy(value)
    if type(value)~="table" then return value end
    local result={};for key,item in pairs(value) do result[key]=Copy(item) end;return result
end
-- Bounded explicit copy/sort cursors also work on clients without coroutine.
local function CopyLater(job,value,target,key)
    if type(value)~="table" then target[key]=value;return end
    local result={};target[key]=result
    job.copies=job.copies or {};table.insert(job.copies,{source=value,target=result})
end
local function CopyUnit(job)
    local stack=job.copies;local cursor=stack and stack[table.getn(stack)]
    if not cursor then return false end
    local key,value=next(cursor.source,cursor.key);cursor.key=key
    if key==nil then table.remove(stack)
    elseif type(value)=="table" then local target={};cursor.target[key]=target;table.insert(stack,{source=value,target=target})
    else cursor.target[key]=value end
    return true
end
local function SortLater(job,values,less)
    job.sort={values=values,original=values,other={},less=less,width=1,left=1}
end
local function SortUnit(job)
    local sort=job.sort;if not sort then return false end
    local n=table.getn(sort.values)
    if sort.copy then
        if sort.copy>n then job.sort=nil else sort.original[sort.copy]=sort.values[sort.copy];sort.copy=sort.copy+1 end
        return true
    end
    if sort.width>=n then job.sort=nil;return true end
    if not sort.i then
        if sort.left>n then
            local old=sort.values;sort.values=sort.other;sort.other=old;sort.width=sort.width*2;sort.left=1
            if sort.width>=n then
                sort.copy=1;return true
            end
        end
        sort.i=sort.left;sort.middle=math.min(n+1,sort.left+sort.width);sort.j=sort.middle
        sort.finish=math.min(n+1,sort.left+sort.width*2);sort.output=sort.left
    end
    if sort.output>=sort.finish then sort.left=sort.finish;sort.i=nil;return true end
    if sort.i<sort.middle and (sort.j>=sort.finish or not sort.less(sort.values[sort.j],sort.values[sort.i])) then
        sort.other[sort.output]=sort.values[sort.i];sort.i=sort.i+1
    else sort.other[sort.output]=sort.values[sort.j];sort.j=sort.j+1 end
    sort.output=sort.output+1;return true
end
local function BeginEqual(a,b) return {stack={{a=a,b=b,phase=1}}} end
local function EqualUnit(job)
    local frame=job.stack[table.getn(job.stack)]
    if not frame then job.done=true;job.equal=true;return end
    if type(frame.a)~=type(frame.b) or type(frame.a)~="table" and frame.a~=frame.b then job.done=true;job.equal=false;return end
    if type(frame.a)~="table" or frame.a==frame.b then table.remove(job.stack);return end
    if frame.phase==1 then
        local key,value=next(frame.a,frame.cursor);frame.cursor=key
        if key then table.insert(job.stack,{a=value,b=frame.b[key],phase=1}) else frame.phase=2;frame.cursor=nil end
    else
        local key=next(frame.b,frame.cursor);frame.cursor=key
        if not key then table.remove(job.stack)
        elseif frame.a[key]==nil then job.done=true;job.equal=false end
    end
end
local function BeginFingerprint(value) return {stack={{value=value}},hash=1,second=7,length=0} end
local function FingerprintUnit(job)
    if job.feed then
        local last=math.min(string.len(job.feed),job.offset+63)
        for index=job.offset,last do
            local byte=string.byte(job.feed,index);local a,b=job.hash*31+byte,job.second*131+byte
            job.hash=a-math.floor(a/2147483647)*2147483647;job.second=b-math.floor(b/2147483629)*2147483629
        end
        job.offset=last+1;if job.offset>string.len(job.feed) then job.feed=nil end;return
    end
    local frame=job.stack[table.getn(job.stack)]
    if not frame then job.result=tostring(job.hash)..":"..tostring(job.second)..":"..job.length;return end
    if SortUnit(frame) then return end
    local kind=type(frame.value);local text
    if kind=="table" then
        if not frame.phase then frame.phase="keys";frame.keys={};text="{"
        elseif frame.phase=="keys" then
            local key=next(frame.value,frame.cursor);frame.cursor=key
            if key then table.insert(frame.keys,key);return end
            SortLater(frame,frame.keys,function(a,b)if type(a)~=type(b)then return type(a)<type(b)end;return a<b end)
            frame.phase="items";frame.index=1;return
        elseif frame.keys[frame.index] then
            local key=frame.keys[frame.index];frame.index=frame.index+1
            table.insert(job.stack,{value=frame.value[key]});table.insert(job.stack,{value=key});return
        else table.remove(job.stack);text="}" end
    else
        table.remove(job.stack)
        if kind=="string" then text="s"..string.len(frame.value)..":"..frame.value
        elseif kind=="number" then text="n"..string.format("%.17g",frame.value)..";"
        elseif kind=="boolean" then text=frame.value and "t" or "f" else text="z" end
    end
    job.feed=text;job.offset=1;job.length=job.length+string.len(text)
end
local projectionCollections={"items","srItems","lootItems","lootRefs","unmatched","exportChunks"}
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
local function Keys(value)
    local result={};for key in pairs(value or {}) do table.insert(result,key) end;table.sort(result);return result
end
local function Page(values,offset,limit)
    offset=math.max(0,math.floor(tonumber(offset) or 0));limit=math.max(1,math.min(50,math.floor(tonumber(limit) or 8)))
    local result={};for index=offset+1,math.min(table.getn(values),offset+limit) do table.insert(result,values[index]) end
    return result,table.getn(values)
end
local function ShortId(value)
    local hash=0;for index=1,string.len(value) do hash=math.mod(hash*31+string.byte(value,index),16777213) end
    return string.format("%06x",hash)
end

-- Semantic validation is separate from the journal's structural bounds. A
-- trusted officer relay still cannot publish frames, executable code or an
-- invalid SR/loot value into the application's durable domain tables.
function Replica.ValidateOperation(operation)
    if type(operation)~="table" or not List(operation.changes,512,function(change)
        return type(change)=="table" and type(change.key)=="string"
    end) then return false,"invalid-domain-operation" end
    local seed,metadata
    for _,change in ipairs(operation.changes) do
        local key,value=change.key,change.value
        if type(key)~="string" then return false,"invalid-domain-key" end
        if not KnownKey(key) then return false,"unknown-domain-record" end
        local archiveKey=string.sub(key,1,8)=="archive:"
        if archiveKey then key=string.sub(key,9) end
        local archiveDeleted=archiveKey and value==false and (key=="saved:snapshot" or key=="saved:statistic" or string.find(key,"^saved:member:"))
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
function Replica.ValidateCheckpoint(entry)
    if type(entry)~="table" then return false,"invalid-checkpoint" end
    if not entry.compacted then return Replica.ValidateOperation(entry) end
    if not List(entry.changes,512,function(change) return type(change)=="table" and type(change.key)=="string" end) then return false,"invalid-checkpoint-records" end
    for _,change in ipairs(entry.changes) do if not KnownKey(change.key) then return false,"unknown-domain-record" end end
    return true
end

function Replica.Create(options)
    options=options or {}
    local J=Raider.Services.RaidJournal
    local db=options.db or Raider.Database.Ensure()
    if options.deferReconciliation and J.SetDeferredReconciliation then J.SetDeferredReconciliation(db,true) end
    local state={revision=0,dirty={},deferred={},receivedCounts={},receivedSources={},catalogEntries={},dirtyNames={},aliases={},aliasSources={},mergeConflicts={},metadata={},transport=nil,projected={},waiting={}}
    local api={}
    local jobs,prepared,recoveries,snapshotRequests={},{},{},{}
    local CompleteRecovery
    local CatalogEntry
    local publishedConflicts={}
    local function Operation(id) return J.GetReferenceOperation and J.GetReferenceOperation(db,id) or J.GetOperation(db,id) end
    -- Transient indexes belong to materialized live sessions, never SavedVariables.
    -- A structural change/checkpoint invalidates them and uses the full projection.
    local lootCaches,lootChanges={},{}
    local function DirectlyFollows(operation,previous)
        for _,change in ipairs(operation.changes or {}) do
            if change.base==previous.id then return true end
            for _,base in ipairs(change.bases or {}) do if base==previous.id then return true end end
        end
        return false
    end
    local function LaterChange(operation,previous)
        if not previous then return true end
        if DirectlyFollows(operation,previous) then return true end
        if DirectlyFollows(previous,operation) then return false end
        return operation.timestamp>previous.timestamp or operation.timestamp==previous.timestamp and operation.id>previous.id
    end
    state.loadedRaids={};state.changedRaids={};state.raidInfo={};state.latestOperations={};state.receivedLast={}
    for id in pairs(db.raidJournal and db.raidJournal.raids or {}) do state.loadedRaids[id]=true end
    local syncLog=type(db.raidSyncLog)=="table" and db.raidSyncLog or {};db.raidSyncLog=syncLog
    function api.LogSync(message)
        if syncLog[1] and syncLog[1].message==message then return end
        table.insert(syncLog,1,{timestamp=time(),message=message});if table.getn(syncLog)>100 then table.remove(syncLog) end
        state.revision=state.revision+1
    end
    function api.GetSyncLog() return syncLog end
    local function Authorized()
        if options.authorize then return options.authorize() end
        return Raider.Services.RankPolicy.CanManageHistory()
    end
    local function Record(id,key)
        local record=J.GetRecord(db,id,key)
        return record and not record.deleted and record.value or nil,record
    end
    local function Raid(id) local journal=J.Ensure(db);return journal and journal.raids[id] end
    local function Canonical(id)
        local visited={}
        while state.aliases[id] and not visited[id] do visited[id]=true;id=state.aliases[id] end
        if visited[id] then
            local values=Keys(visited);return values[1]
        end
        return id
    end
    local function CatchingUp(id)
        return id and (db.raidSyncProjectionPending and db.raidSyncProjectionPending[id]
            or state.transport and state.transport.IsRaidCatchingUp and state.transport:IsRaidCatchingUp(id)) and true or false
    end
    function api.GetPendingRaidIds() return db.raidSyncProjectionPending or {} end
    state.deletedSessions={}
    local function DeletionKey(id)
        if state.deletedSessions[id]==nil then
            local conflict=Raider.Services.RaidConflict
            local deleted=conflict and conflict.GetSessionDeleted and conflict.GetSessionDeleted(db.raidJournal,id)
            if deleted~=nil then state.deletedSessions[id]=deleted and true or false;return state.deletedSessions[id] end
            local found
            for key,record in pairs(Raid(id) and Raid(id).records or {}) do
                if string.find(key,"^raid:session%-deleted:") and not record.deleted and (not found or key<found) then found=key end
            end
            state.deletedSessions[id]=found or false
        end
        return state.deletedSessions[id]
    end
    function api.IsSessionDeleted(id) return id and (DeletionKey(id) or DeletionKey(Canonical(id))) and true or false end
    state.aliasInputs={}
    local function AliasInputs(id)
        if CatchingUp(id) then
            return db.raidSyncProjectionAliases and db.raidSyncProjectionAliases[id] or state.aliasInputs[id] or {records={}}
        end
        if state.aliasInputs[id] then return state.aliasInputs[id] end
        local inputs={records={},deleted=DeletionKey(id) and true or nil}
        for key,record in pairs(Raid(id) and Raid(id).records or {}) do
            if key=="raid:alias-decision" or string.find(key,"^merge:") then
                local value=record.value
                if string.find(key,"^merge:") then value=value and {source=value.source} end
                inputs.records[key]={revision=record.revision,value=value,deleted=record.deleted,conflicted=record.conflicted,pendingCheckpoint=record.pendingCheckpoint,heads=record.heads}
            end
        end
        state.aliasInputs[id]=inputs
        return inputs
    end
    local function AliasRecord(inputs,key)
        local record=inputs.records[key]
        return record and not record.deleted and record.value or nil,record
    end
    local function ReindexAliases()
        state.aliases={};state.aliasSources={};state.mergeConflicts={};state.aliasBlocked={};state.aliasGroups={};state.aliasDecisions={};state.aliasPlans={}
        local journal=J.Ensure(db)
        local graph,claims,targets,uncertain={},{},{},{}
        for _,target in ipairs(Keys(journal.raids)) do
            local inputs=AliasInputs(target)
            for _,key in ipairs(Keys(inputs.records)) do
                if string.find(key,"^merge:") then
                    local merge,record=AliasRecord(inputs,key);local source=merge and merge.source or string.sub(key,7)
                    if record and not record.deleted and Text(source,300) and source~=target and not AliasInputs(source).deleted and not inputs.deleted then
                        graph[source]=graph[source] or {};graph[target]=graph[target] or {}
                        graph[source][target]=true;graph[target][source]=true
                        targets[source]=targets[source] or {};targets[source][target]=true
                        claims[target]=claims[target] or {};claims[target][key]=Copy(record.heads or {record.revision})
                        if record.conflicted or record.pendingCheckpoint then uncertain[target]=true;uncertain[source]=true end
                    end
                end
            end
        end
        local visited={}
        for _,start in ipairs(Keys(graph)) do
            if not visited[start] then
                local stack={start};local members={};local componentClaims={};local blocked=false
                while table.getn(stack)>0 do
                    local id=table.remove(stack)
                    if not visited[id] then
                        visited[id]=true;table.insert(members,id)
                        if claims[id] then componentClaims[id]=claims[id] end
                        if uncertain[id] or table.getn(Keys(targets[id]))>1 then blocked=true end
                        for peer in pairs(graph[id]) do if not visited[peer] then table.insert(stack,peer) end end
                    end
                end
                table.sort(members);local coordinator=members[1]
                local finished={}
                for _,id in ipairs(members) do
                    local path={};local cursor=id
                    while cursor and not finished[cursor] do
                        if path[cursor] then blocked=true;break end
                        path[cursor]=true;cursor=Keys(targets[cursor])[1]
                    end
                    for seen in pairs(path) do finished[seen]=true end
                end
                local decision,record=AliasRecord(AliasInputs(coordinator),"raid:alias-decision")
                local valid=decision and record and not record.conflicted and not record.pendingCheckpoint
                    and J.Equal(decision.members,members) and J.Equal(decision.claims,componentClaims)
                if valid then
                    state.aliasDecisions[coordinator]=decision
                    state.aliasSources[coordinator]={}
                    for _,id in ipairs(members) do if id~=coordinator then state.aliases[id]=coordinator;table.insert(state.aliasSources[coordinator],id) end end
                elseif blocked or record then
                    local group={id=coordinator,members=members,claims=componentClaims,decisionConflict=record and record.conflicted}
                    state.aliasGroups[coordinator]=group
                    for _,id in ipairs(members) do state.aliasBlocked[id]=group;state.mergeConflicts[id]=true end
                else
                    for _,source in ipairs(members) do local values=Keys(targets[source]);if values[1] then state.aliases[source]=values[1] end end
                end
            end
        end
        for source in pairs(state.aliases) do
            local target=Canonical(source)
            if target~=source and not state.aliasDecisions[target] then
                state.aliasSources[target]=state.aliasSources[target] or {};table.insert(state.aliasSources[target],source)
            end
        end
        for _,entry in pairs(db.raidStatistics and db.raidStatistics.raids or {}) do
            if state.aliasBlocked[entry.syncRaidId] then
                entry.csrEnabled=false;entry.syncDisputed=true;entry.syncAliasBlocked=true
                if Raider.Services.RaidCSR then Raider.Services.RaidCSR.Invalidate(entry.syncRaidId) end
            end
        end
    end
    local function AllRecords(id)
        local result={};local raid=Raid(id)
        for _,key in ipairs(Keys(raid and raid.records)) do result[key]=J.GetRecord(db,id,key) end
        return result
    end
    local function RevisionToken(id)
        local values={id=id,heads={}}
        for key,record in pairs(AllRecords(id)) do values.heads[key]=record.heads or {record.revision} end
        return values
    end
    local function Queue(id,names,lootKeys)
        id=Canonical(id)
        state.projectionEpoch=state.projectionEpoch or {};state.projectionEpoch[id]=(state.projectionEpoch[id] or 0)+1
        if lootKeys and lootCaches[id] then
            lootChanges[id]=lootChanges[id] or {}
            for key in pairs(lootKeys) do lootChanges[id][key]=true end
            if state.conflictCache then state.conflictCache[id]=nil end
        else lootCaches[id]=nil;lootChanges[id]=nil;state.conflictCache=nil end
        if CatchingUp(id) then state.deferred[id]=true
        else state.catalog=nil;if not state.dirty[id] then state.pendingList=nil end;state.dirty[id]=true end
        state.revision=state.revision+1
        if not names then state.dirtyNames[id]=false
        elseif state.dirtyNames[id]~=false then
            state.dirtyNames[id]=state.dirtyNames[id] or {}
            for name in pairs(names) do state.dirtyNames[id][name]=true end
        end
    end
    local function ReindexAndQueue()
        local previousTargets={}
        for id in pairs(J.Ensure(db).raids) do previousTargets[id]={canonical=Canonical(id),blocked=state.aliasBlocked[id] and true or false} end
        ReindexAliases()
        for id,previous in pairs(previousTargets) do
            if Canonical(id)~=previous.canonical or (state.aliasBlocked[id] and true or false)~=previous.blocked then Queue(id) end
        end
    end
    function api.OnRaidCaughtUp(id)
        if state.transport and state.transport.IsRaidCatchingUp and state.transport:IsRaidCatchingUp(id) then return false end
        if not state.deferred[id] and not (db.raidSyncProjectionPending and db.raidSyncProjectionPending[id]) then return true end
        if db.raidSyncProjectionPending then db.raidSyncProjectionPending[id]=nil end
        if db.raidSyncProjectionAliases then db.raidSyncProjectionAliases[id]=nil end
        ReindexAndQueue()
        local count=state.receivedCounts[id]
        if count then
            local operation=count==1 and state.receivedLast[id] and Operation(state.receivedLast[id])
            if operation and operation.kind~="raid.observe" and operation.kind~="raid.seed" and not operation.compacted then
                local action=Raider.Modules and Raider.Modules.RaidLog and Raider.Modules.RaidLog.FormatAction(operation) or operation.kind
                api.LogSync("Received update by "..tostring(operation.author)..": "..tostring(action))
            elseif count>1 then
                local sources=Keys(state.receivedSources[id]);local from=table.getn(sources)>0 and " from "..table.concat(sources,", ") or ""
                api.LogSync("Received raid "..tostring((Record(id,"raid:metadata") or {}).id or id)..from.." ("..count.." updates).")
            end
            state.receivedCounts[id],state.receivedSources[id],state.receivedLast[id]=nil,nil,nil
        end
        state.receivedSinceLoad=true;state.receivedRaids=state.receivedRaids or {};state.receivedRaids[id]=true
        state.deferred[id]=nil;state.raidInfo[id]=nil;state.aliasInputs[id]=nil;Queue(id)
        if options.wake then options.wake() end
        return true
    end
    function api.OnOperation(operation,status,localChange,source)
        if not operation or status=="duplicate" then return end
        if status=="history-hydrated" then state.revision=state.revision+1;return end
        -- No projection or action log until the seed's final metadata arrives.
        if operation.kind=="raid.seed" then return end
        local catchingUp=CatchingUp(operation.raidId)
        if not localChange and catchingUp then
            -- Only alias inputs need an import checkpoint: saved raid data is
            -- already retained by the normal projection hold. Never write these
            -- inputs back into the journal, including after a local edit.
            db.raidSyncProjectionAliases=db.raidSyncProjectionAliases or {}
            if not db.raidSyncProjectionAliases[operation.raidId] then
                db.raidSyncProjectionAliases[operation.raidId]=Copy(state.aliasInputs[operation.raidId] or {records={}})
            end
            db.raidSyncProjectionPending=db.raidSyncProjectionPending or {};db.raidSyncProjectionPending[operation.raidId]=true
            state.receivedCounts[operation.raidId]=(state.receivedCounts[operation.raidId] or 0)+1
            state.receivedLast[operation.raidId]=operation.id
            if source then state.receivedSources[operation.raidId]=state.receivedSources[operation.raidId] or {};state.receivedSources[operation.raidId][source]=true end
        end
        state.changedRaids[operation.raidId]=true
        if not catchingUp then state.raidInfo[operation.raidId]=nil end
        local latestId=state.latestOperations[operation.raidId]
        local latest=latestId and (J.GetReferenceOperation and J.GetReferenceOperation(db,latestId) or J.GetOperation(db,latestId))
        if latestId~=nil and operation.kind~="raid.observe" and LaterChange(operation,latest) then state.latestOperations[operation.raidId]=operation.id end
        if not localChange and not catchingUp then state.receivedSinceLoad=true;state.receivedRaids=state.receivedRaids or {};state.receivedRaids[operation.raidId]=true end
        if localChange and operation.kind=="raid.save" and operation.detail and operation.detail.endSession then
            -- Only End & Save closes the workspace. Save As keeps the local
            -- participant attached to the newly saved copy.
            db.syncJoinedRaidId=nil
        elseif localChange and (operation.kind=="raid.start" or operation.kind=="raid.reopen" or operation.kind=="raid.save") then db.syncJoinedRaidId=operation.raidId end
        if not localChange and not catchingUp and operation.kind~="raid.observe" then
            local action=Raider.Modules and Raider.Modules.RaidLog and Raider.Modules.RaidLog.FormatAction(operation) or operation.kind
            api.LogSync("Received update by "..tostring(operation.author)..": "..tostring(action))
        end
        if localChange and operation.kind=="raid.leave" and db.syncJoinedRaidId==operation.raidId then db.syncJoinedRaidId=nil end
        local reindex=operation.kind=="raid.merge"
        for _,change in ipairs(operation.changes or {}) do
            if change.key=="raid:alias-decision" or string.find(change.key,"^merge:") then reindex=true end
            if string.find(change.key,"^raid:session%-deleted:") then state.deletedSessions[operation.raidId]=nil;reindex=true end
        end
        if reindex then
            state.aliasInputs[operation.raidId]=nil
            if Raider.Services.RaidConflict.IsReconciling and Raider.Services.RaidConflict.IsReconciling(db.raidJournal,operation.raidId) then
                state.aliasPending=state.aliasPending or {};state.aliasPending[operation.raidId]=true
            else ReindexAndQueue() end
        else state.aliasPlans={} end
        local names={};local all=false
        for _,change in ipairs(operation.changes or {}) do
            local _,_,name=string.find(change.key,"^sr:(.+)$")
            if not name then _,_,name=string.find(change.key,"^member:(.+)$") end
            if not name then _,_,name=string.find(change.key,"^saved:member:(.+)$") end
            if not name then _,_,name=string.find(change.key,"^entitlement:(.+)$") end
            if name then names[name]=true
            elseif string.find(change.key,"^loot:") then
                if change.value then names[Lower(change.value.recipient)]=true end
                if change.before then names[Lower(change.before.recipient)]=true end
            elseif string.find(change.key,"^csr:") and change.value then names[Lower(change.value.player)]=true
            elseif not string.find(change.key,"^recorder:") then all=true end
        end
        local cache=lootCaches[operation.raidId]
        local raid=Raid(operation.raidId)
        local lootKeys
        if cache and status=="applied" and not catchingUp and cache.records==raid.records
            -- Local trades may remove/replace array entries before publication.
            -- Reconcile those rare structural edits instead of indexing a tail.
            and (not localChange or operation.kind~="loot.correct")
            and cache.count+1==table.getn(raid.operationIds or {}) then
            lootKeys={}
            for _,change in ipairs(operation.changes or {}) do
                if string.find(change.key,"^loot:") or string.find(change.key,"^entitlement:") or string.find(change.key,"^sr:") or string.find(change.key,"^member:") or string.find(change.key,"^recorder:") then lootKeys[change.key]=true
                else lootKeys=nil;break end
            end
            if lootKeys then cache.count=table.getn(raid.operationIds) end
        end
        Queue(operation.raidId,not all and names or nil,lootKeys)
        if localChange and state.transport and state.transport.NotifyChanged then state.transport:NotifyChanged(operation.raidId) end
        if options.wake then options.wake() end
    end
    local function Commit(id,kind,changes,detail,audit)
        local allowed,reason=Authorized();if not allowed then return false,reason or "Current guild officer authority is required." end
        local ok,operation=J.Commit(db,id,kind,changes,detail,audit)
        if ok and operation then api.OnOperation(operation,"applied",true) end
        return ok,operation
    end
    function api.SetTransport(transport) state.transport=transport end
    function api.IsRaidSyncEnabled(id)
        return not id or not (db.raidSyncDisabled and (db.raidSyncDisabled[id] or db.raidSyncDisabled[Canonical(id)]))
    end
    function api.SetRaidSyncEnabled(id,enabled)
        if not id or not Raid(Canonical(id)) then return false,"Raid not found." end
        if options.authorize and not options.authorize() then return false,"Officer access required." end
        id=Canonical(id);db.raidSyncDisabled=db.raidSyncDisabled or {}
        if api.IsRaidSyncEnabled(id)==(enabled==true) then return true end
        db.raidSyncDisabled[id]=not enabled or nil;db.raidSyncPolicyRevision=(db.raidSyncPolicyRevision or 0)+1
        state.revision=state.revision+1
        local restarted,failure=true,nil
        if state.transport and state.transport.RefreshRaidPolicy then restarted,failure=state.transport:RefreshRaidPolicy() end
        api.LogSync((enabled and "Started" or "Stopped").." synchronization for "..tostring((Record(id,"raid:metadata") or {}).id or id).." on this character.")
        if options.wake then options.wake() end
        if restarted==false then return false,failure or "The raid setting was saved, but synchronization could not restart." end
        return true
    end
    function api.Discover()
        local allowed,reason=Authorized();if not allowed then return false,reason end
        if not state.transport then return false,"Synchronization is unavailable until the guild directory and client messaging are ready." end
        local retry=state.transport.Retry or state.transport.Discover
        local ok,failure=retry(state.transport)
        if options.wake then options.wake() end
        return ok,failure
    end

    local function Ambiguities(id)
        local groups,results={},{}
        for key,record in pairs(Raid(id) and Raid(id).records or {}) do
            if string.find(key,"^loot:") and not record.deleted and record.value then
                local value=record.value
                local group=Lower(value.recipient).."|"..Lower(value.item)
                groups[group]=groups[group] or {};table.insert(groups[group],{key=key,record=record})
            end
        end
        for _,group in pairs(groups) do
            table.sort(group,function(a,b)return a.key<b.key end)
            local first=group[1]
            local original=first and J.GetOperationOrigin(db,first.record.revision)
            for index=2,table.getn(group) do
                local candidate=group[index];local operation=J.GetOperationOrigin(db,candidate.record.revision)
                local decision=Record(id,"allocation:"..string.sub(candidate.key,6))
                local resolved=decision and decision.observed and decision.observed[1]==first.record.revision and decision.observed[2]==candidate.record.revision
                if original and operation and original~=operation and not resolved then
                    table.insert(results,{id="duplicate:"..candidate.key,kind="loot",subject="Possible duplicate: "..tostring(candidate.record.value.item),
                        first=Copy(first),second=Copy(candidate),heads={first.record.revision,candidate.record.revision},variantCount=2})
                end
            end
        end
        table.sort(results,function(a,b)return a.id<b.id end);return results
    end
    local function PendingMerges(id)
        local result={}
        local blocked=state.aliasBlocked[id]
        if blocked then return {{id="alias:"..blocked.id,kind="alias",subject="Overlapping raid recordings - CSR withheld",variantCount=table.getn(blocked.members)}} end
        local decision=state.aliasDecisions[id]
        for _,source in ipairs(state.aliasSources[id] or {}) do
            local merge=Record(id,"merge:"..source)
            local current=decision and decision.observed[source]==J.Fingerprint(RevisionToken(source))
            if not current and (decision or not merge or not J.Equal(merge.token,RevisionToken(source)) or state.mergeConflicts[source]) then
                table.insert(result,{id="merge:"..source,source=source,kind="merge",subject="Merged recording has new changes",variantCount=2})
            end
        end
        return result
    end
    local function Conflicts(id)
        id=Canonical(id)
        state.conflictCache=state.conflictCache or {}
        if state.conflictCache[id] then return state.conflictCache[id] end
        local result={};local offset,total=0,0
        repeat
            local values,count=J.GetConflicts(db,id,offset,50);total=count or 0
            for _,entry in ipairs(values or {}) do table.insert(result,entry) end
            offset=offset+50
        until offset>=total
        for _,entry in ipairs(result) do
            entry.subject=entry.subject or (entry.keys and table.concat(entry.keys,", ")) or "Conflicting changes"
            entry.kind=entry.kind or "change";entry.variantCount=entry.variantCount or table.getn(entry.heads or {})
        end
        for _,entry in ipairs(Ambiguities(id)) do table.insert(result,entry) end
        for _,entry in ipairs(PendingMerges(id)) do table.insert(result,entry) end
        state.conflictCache[id]=result
        return result
    end
    function api.ListConflicts(id,offset,limit) return Page(Conflicts(id),offset,limit) end

    local Build
    function api.GetProjectionSync(id)
        if api.IsSessionDeleted(id) then return nil,"This active session was deleted. Load its saved snapshot to start a new session." end
        return Build(id)
    end
    function api.GetProjection(id)
        id=Canonical(id)
        if api.IsSessionDeleted(id) then return nil,"This active session was deleted. Load its saved snapshot to start a new session." end
        local count=0
        for key,record in pairs(Raid(id) and Raid(id).records or {}) do
            local value=record.value;count=count+1
            if type(value)=="table" then for _,field in ipairs(projectionCollections) do if type(value[field])=="table" then count=count+table.getn(value[field]) end end end
            if count>64 then
            local attendance,statistic=api.GetPreparedProjection(id)
            if attendance then return attendance,statistic end
            api.BeginProjection(id);return nil,"Raid data is being prepared."
        end end
        return Build(id)
    end
    function api.GetJoinedRaidId()
        local id=db.syncJoinedRaidId
        if db.raidAttendance then id=db.raidAttendance.syncRaidId end
        if id and CatchingUp(id) and db.raidAttendance and not db.raidAttendance.syncEnded then return id end
        return id and not api.IsSessionDeleted(id) and Raid(Canonical(id)) and Record(Canonical(id),"raid:lifecycle")~="ended" and id or nil
    end
    function api.GetRaidInfo(id)
        if not id then return {storage="In memory"} end
        id=Canonical(id)
        if state.raidInfo[id] then return state.raidInfo[id] end
        if CatchingUp(id) then
            local visible=state.catalogEntries[id]
            return {storage=state.loadedRaids[id] and not state.changedRaids[id] and "On disk" or "In memory",lifecycle=visible and visible.state,
                lastAuthor=visible and visible.author or "Unknown",modifiedAt=visible and visible.updatedAt}
        end
        local metadata=Record(id,"raid:metadata") or {};local latestId=state.latestOperations[id]
        local latest=latestId and Operation(latestId)
        local raid=Raid(id)
        if latestId==nil then
            for _,operationId in ipairs(raid and raid.operationIds or {}) do
                local operation=Operation(operationId)
                if operation and operation.kind~="raid.observe" and operation.kind~="raid.seed" and LaterChange(operation,latest) then latest=operation end
            end
            state.latestOperations[id]=latest and latest.id or false
        end
        local removed=api.IsSessionDeleted(id)
        local lifecycle,record=Record(id,"raid:lifecycle")
        local savedLifecycle
        if removed and lifecycle=="active" and record and record.revision then
            local operation=Operation(record.revision)
            -- Reopening changes the live lifecycle, not the earlier completion.
            -- Its current head survives compaction; an end-time field alone is
            -- insufficient because Save can record a time without ending.
            if operation and operation.kind=="raid.reopen" then
                for _,change in ipairs(operation.changes) do
                    if change.key=="raid:lifecycle" and change.before=="ended" then savedLifecycle="ended";break end
                end
            end
        end
        local info={storage=state.loadedRaids[id] and not state.changedRaids[id] and "On disk" or "In memory",
            lifecycle=removed and "deleted" or lifecycle or "active",savedLifecycle=savedLifecycle,
            lastAuthor=latest and latest.author or "Unknown",lastSave=metadata.savedAt,modifiedAt=latest and latest.timestamp}
        state.raidInfo[id]=info;return info
    end

    local function ExistingHistory(field,id)
        for _,entry in pairs(db[field] and db[field].raids or {}) do if entry.syncRaidId==id then return entry end end
    end
    local function PackHistory(entry)
        if not entry then return false end
        local result=Copy(entry)
        if result.rollForExport then
            result.exportChunks={}
            for index=1,string.len(result.rollForExport),4096 do table.insert(result.exportChunks,string.sub(result.rollForExport,index,index+4095)) end
            result.rollForExport=nil
        end
        return result
    end
    -- A rope keeps equal-time archive ordering deterministic without producing
    -- a whole-history serialization in one frame.
    local function BeginOrder(value)
        return {stack={{value=value,keys={},phase="scan"}}}
    end
    local function OrderUnit(order)
        local stack=order.stack;local frame=stack[table.getn(stack)]
        if not frame then return true end
        if type(frame.value)~="table" then
            frame.result=type(frame.value)..":"..tostring(frame.value);frame.size=string.len(frame.result)
        elseif SortUnit(frame) then return false
        elseif frame.phase=="scan" then
            local key=next(frame.value,frame.cursor);frame.cursor=key
            if key then table.insert(frame.keys,key);return false end
            SortLater(frame,frame.keys,function(a,b)return type(a)..tostring(a)<type(b)..tostring(b) end)
            frame.phase="children";frame.index=1;frame.result={parts={},size=0};return false
        elseif frame.child then
            local child=frame.child;frame.child=nil
            local parts=frame.result.parts
            if frame.index>1 then table.insert(parts,";");frame.result.size=frame.result.size+1 end
            local prefix=tostring(frame.keys[frame.index])..":"..child.size..":"
            table.insert(parts,prefix);table.insert(parts,child.result);frame.result.size=frame.result.size+string.len(prefix)+child.size
            frame.index=frame.index+1;return false
        elseif frame.keys[frame.index] then
            table.insert(stack,{value=frame.value[frame.keys[frame.index]],keys={},phase="scan"});return false
        else frame.size=frame.result.size end
        table.remove(stack)
        local parent=stack[table.getn(stack)]
        if parent then parent.child=frame else order.result=frame.result;return true end
        return false
    end
    local function RopeReader(value) return {stack={{value=value,index=1}}} end
    local function RopeRead(reader)
        local stack=reader.stack;local frame=stack[table.getn(stack)]
        if not frame then return nil,true end
        if type(frame.value)=="string" then table.remove(stack);return frame.value,false end
        local part=frame.value.parts[frame.index];frame.index=frame.index+1
        if part then table.insert(stack,{value=part,index=1}) else table.remove(stack) end
        return nil,false
    end
    local function CompareArchiveUnit(job)
        local state=job.archiveCompare
        if not state.leftOrder.result then OrderUnit(state.leftOrder);return end
        if not state.rightOrder.result then OrderUnit(state.rightOrder);return end
        state.left=state.left or RopeReader(state.leftOrder.result);state.right=state.right or RopeReader(state.rightOrder.result)
        if not state.a and not state.aEnd then state.a,state.aEnd=RopeRead(state.left);state.ai=1;return end
        if not state.b and not state.bEnd then state.b,state.bEnd=RopeRead(state.right);state.bi=1;return end
        if state.aEnd or state.bEnd then state.done=true;state.newer=not state.aEnd and state.bEnd;return end
        local size=math.min(256,string.len(state.a)-state.ai+1,string.len(state.b)-state.bi+1)
        local a,b=string.sub(state.a,state.ai,state.ai+size-1),string.sub(state.b,state.bi,state.bi+size-1)
        if a~=b then state.done=true;state.newer=a>b;return end
        state.ai=state.ai+size;state.bi=state.bi+size
        if state.ai>string.len(state.a) then state.a=nil end
        if state.bi>string.len(state.b) then state.b=nil end
    end
    function api.GetDeleteSessionToken(id) return RevisionToken(Canonical(id)) end
    function api.DeleteSession(id,expected)
        local allowed,reason=Authorized();if not allowed then return false,reason or "Current guild officer authority is required." end
        id=Canonical(id)
        if not Raid(id) then return false,"Raid session not found." end
        if api.IsSessionDeleted(id) then return false,"This active session was already deleted." end
        if Record(id,"raid:lifecycle")=="ended" then return false,"This raid has already ended. Refresh the active session list." end
        if not expected or not J.Equal(expected,RevisionToken(id)) then return false,"The raid changed. Review it and confirm deletion again." end
        local archive={snapshot=PackHistory(ExistingHistory("softReserveHistory",id)),statistic=PackHistory(ExistingHistory("raidStatistics",id))}
        if Record(id,"saved:snapshot")==true and not archive.snapshot then
            return false,"Wait for the saved snapshot to finish synchronizing before deleting this session."
        end
        -- Immutable per-action keys make concurrent deletions terminal without
        -- mixing their saved copies or allowing later live edits to resurrect it.
        local changes={{key="raid:session-deleted:"..J.NewRecordId(db),value=archive}}
        local valid,failure=Replica.ValidateOperation({raidId=id,changes=changes});if not valid then return false,failure end
        local ok,operation=Commit(id,"raid.session.delete",changes,
            {subject=(Record(id,"raid:metadata") or {}).id or id})
        if not ok then return false,operation end
        api.Flush(1,id)
        return true
    end
    local function LootGroup(value) return Lower(value.recipient).."|"..Lower(value.item) end
    local function IndexLootGroup(cache,key,record)
        local previous=cache.allocations[key]
        if previous then
            local group=cache.groups[previous.group]
            group[previous.origin]=group[previous.origin]-1
            if group[previous.origin]==0 then group[previous.origin]=nil end
            if not next(group) then cache.groups[previous.group]=nil end
            cache.allocations[key]=nil
        end
        if record and not record.deleted and record.value then
            local group=LootGroup(record.value)
            local origin=J.GetOperationOrigin(db,record.revision)
            if not origin then return false end
            cache.groups[group]=cache.groups[group] or {}
            cache.groups[group][origin]=(cache.groups[group][origin] or 0)+1
            cache.allocations[key]={group=group,origin=origin,recipient=Lower(record.value.recipient)}
        end
        return true
    end
    local function IndexLootList(member,statistic)
        local list=statistic and member.lootItems or member.loot
        return {member=member,list=list or {},items={},count=0,statistic=statistic}
    end
    local function CatchUpLootList(index)
        local count=table.getn(index.list)
        if count<index.count then index.items={};index.count=0 end
        -- Local receipt recording appends before its queued projection. The UI
        -- sorts a separate view, so only this new tail needs indexing.
        for position=index.count+1,count do
            local loot=index.list[position]
            if loot.syncRecordId then index.items[loot.syncRecordId]=loot end
        end
        index.count=count
    end
    local function ActiveTarget(id)
        local active=db.raidAttendance
        return active and active.syncRaidId==id and active or nil
    end
    local function InvalidateReceiptIndex(list)
        local service=Raider.Services.Raid
        if service and service.InvalidateLootIndex then service.InvalidateLootIndex(list) end
    end
    local function PatchLoot(index,id,value,target)
        CatchUpLootList(index)
        local previous=index.items[id]
        if previous and previous.auditFailure then return end
        local oldCount=previous and previous.count or 0
        if not value then
            if previous then
                for position,loot in ipairs(index.list) do
                    if loot==previous then table.remove(index.list,position);break end
                end
                index.items[id]=nil;index.count=table.getn(index.list)
                InvalidateReceiptIndex(index.list)
                if Raider.Services.Raid and Raider.Services.Raid.LootDisplayChanged then Raider.Services.Raid.LootDisplayChanged(index.list,previous,true) end
            end
        else
            local loot=previous
            if not loot then
                loot={syncRecordId=id};index.items[id]=loot;table.insert(index.list,loot);index.count=index.count+1
                if not index.statistic then
                    target.nextRecordId=math.max(target.nextRecordId,target.value.nextLootRecordId or 0)+1
                    loot.recordId=target.nextRecordId
                    if target.value.nextLootRecordId then target.value.nextLootRecordId=loot.recordId end
                end
                InvalidateReceiptIndex(index.list)
            elseif loot.link~=value.link or loot.ordinaryReceipt~=(value.ordinary or nil) or loot.awardHistoryKey~=value.historyKey then
                InvalidateReceiptIndex(index.list)
            end
            loot.itemId=type(value.item)=="number" and value.item or nil
            loot.name=value.name or tostring(value.item);loot.count=value.count;loot.timestamp=value.timestamp
            if not index.statistic then loot.link=value.link;loot.ordinaryReceipt=value.ordinary or nil;loot.awardHistoryKey=value.historyKey end
            if Raider.Services.Raid and Raider.Services.Raid.LootDisplayChanged then Raider.Services.Raid.LootDisplayChanged(index.list,loot) end
        end
        if index.statistic then index.member.lootCount=(index.member.lootCount or 0)-oldCount+(value and value.count or 0) end
    end
    local function PatchReserve(target,name,value)
        local member=target.members[name].member
        local items=value and value.items or {}
        if target.members[name].statistic then
            member.srItems={};member.srCount=table.getn(items)
            for _,item in ipairs(items) do table.insert(member.srItems,{itemId=type(item)=="number" and item or nil,name=type(item)=="string" and item or nil,count=1}) end
            return
        end
        member.srItemIds=Copy(items);member.srException=value and value.exception and true or nil
        member.srOptOut=value and value.optOut==true and true or nil
        member.srSourceName=table.getn(items)>0 and (value.sourceName or member.name) or nil
        local labels={};for _,item in ipairs(items) do table.insert(labels,tostring(item)) end
        member.sr=table.concat(labels,", ")
        local custom=target.value.srCustomChanges
        if custom then custom["items:"..name]=nil;custom["exception:"..name]=nil end
        for kind,change in pairs(value and value.custom or {}) do
            custom=custom or {};target.value.srCustomChanges=custom
            custom[kind..":"..name]={name=member.name,kind=kind,itemIds=Copy(change.itemIds),sourceName=change.sourceName,allowed=change.allowed,optOut=change.optOut}
        end
    end
    local function PatchMember(target,name,value,id)
        local member=target.members[name].member
        if target.members[name].statistic then
            -- Saved member records can contain a long loot history. Read their
            -- immutable scalar overrides without cloning those arrays.
            local record=Raid(id).records["saved:member:"..name]
            local saved=record and not record.deleted and record.value or {}
            member.name=value.name;member.class=saved.class or value.class or value.classFile or ""
            member.guildRank=saved.guildRank or value.guildRank or "Guest";member.lootRank=saved.lootRank or member.guildRank
            member.joinedAt=value.joinedAt;member.leftAt=value.leftAt
        else
            for field in pairs(memberFields) do
                -- Physical roster fields remain client-owned while a native index exists.
                local native=target.value==db.raidAttendance and member.raidIndex and not member.leftAt
                    and (field=="level" or field=="subgroup" or field=="raidRank" or field=="online" or field=="zone")
                if not native then member[field]=value[field] end
            end
            member.guildRank=member.guildRank or "Guest"
        end
    end
    local function RefreshMissingReserves(target)
        local imported=target and target.value.softReserveImport
        if not imported then return end
        local missing=imported.missingNames or {};imported.missingNames=missing
        for index=table.getn(missing),1,-1 do table.remove(missing,index) end
        for _,member in ipairs(target.value.members or {}) do
            if not member.leftAt and not member.srOptOut and table.getn(member.srItemIds or {})==0 then table.insert(missing,member.name) end
        end
    end
    local function PatchLootProjection(id,affected,limit)
        local cache,changes=lootCaches[id],lootChanges[id]
        local count=0;for key in pairs(changes or {}) do count=count+1;if count>(limit or 32) then return false end end
        local raid=Raid(id)
        if not cache or not changes or cache.records~=raid.records or cache.count~=table.getn(raid.operationIds or {})
            or raid.conflicts and next(raid.conflicts) then return false end
        if cache.active and cache.active.value.syncLocalAuditFailure then return false end
        if (cache.active and cache.active.value)~=ActiveTarget(id)
            or cache.snapshot and (not db.softReserveHistory or db.softReserveHistory.raids[cache.snapshot.value.id]~=cache.snapshot.value)
            or cache.statistic and (not db.raidStatistics or db.raidStatistics.raids[cache.statistic.value.id]~=cache.statistic.value) then return false end
        local targets={cache.active,cache.snapshot,cache.statistic}
        -- Validate the entire batch before changing any visible/persisted view.
        -- Structural/conflicting edits retain the full reconciliation path.
        local previousOwners={}
        for key in pairs(changes) do
            local record=raid.records[key]
            if not record or record.conflicted or record.pendingCheckpoint then return false end
            local value=not record.deleted and record.value
            if string.find(key,"^loot:") then
                if raid.records["allocation:"..string.sub(key,6)] then return false end
                local previous=cache.allocations[key];previousOwners[key]=previous and previous.recipient
                if not IndexLootGroup(cache,key,record) then return false end
                if value then
                    local origins=cache.groups[LootGroup(value)];local origin=next(origins)
                    if next(origins,origin) then return false end
                end
            end
            if not string.find(key,"^recorder:") then
            local name=value and Lower(value.recipient or value.name) or string.find(key,"^sr:") and string.sub(key,4) or string.sub(key,13)
            for targetIndex=1,3 do
                local target=targets[targetIndex]
                if target then
                    local member=target.members[name]
                    if (value or string.find(key,"^sr:")) and (not member or member.member.entitlementAuditFailure) then return false end
                    if string.find(key,"^member:") and (not value or not member or member.member.leftAt~=value.leftAt) then return false end
                    if member and member.list~=(member.statistic and member.member.lootItems or member.member.loot) then return false end
                end
            end
            end
        end
        local playerChanges=false;local lootChanged=false
        for key in pairs(changes) do
            local record=raid.records[key];local value=not record.deleted and record.value
            if string.find(key,"^recorder:") then
                -- Recorder presence changes no SR, attendance or loot values.
            elseif string.find(key,"^sr:") or string.find(key,"^member:") then
                local reserve=string.find(key,"^sr:")
                local name=reserve and string.sub(key,4) or string.sub(key,8);affected[name]=true;playerChanges=true
                for targetIndex=1,3 do
                    local target=targets[targetIndex]
                    local saved=raid.records["saved:member:"..name]
                    if target and (targetIndex==1 or not (saved and saved.value and saved.value.contentVersion==2)) then
                        if reserve then PatchReserve(target,name,value) else PatchMember(target,name,value,id) end
                    end
                end
            elseif string.find(key,"^loot:") then
                lootChanged=true
                local recordId=string.sub(key,6);local previous=previousOwners[key];local recipient=value and Lower(value.recipient)
                if previous then affected[previous]=true end
                if recipient then affected[recipient]=true end
                for targetIndex=1,3 do
                    local target=targets[targetIndex]
                    local saved=raid.records["saved:member:"..tostring(recipient or previous)]
                    if target and (targetIndex==1 or not (saved and saved.value and saved.value.contentVersion==2)) then
                        if previous and previous~=recipient and target.members[previous] then PatchLoot(target.members[previous],recordId,nil,target) end
                        if recipient then PatchLoot(target.members[recipient],recordId,value,target) end
                    end
                end
            else
                lootChanged=true
                local name=string.sub(key,13);affected[name]=true
                for targetIndex=1,2 do
                    local target=targets[targetIndex];local index=target and target.members[name]
                    local saved=raid.records["saved:member:"..name]
                    if index and (targetIndex==1 or not (saved and saved.value and saved.value.contentVersion==2)) then
                        local member=index.member
                        member.srConsumedAt=value and next(value.srConsumedAt or {}) and Copy(value.srConsumedAt) or nil
                        member.reyCoinUsedAt=value and value.reyCoinUsedAt;member.reyCoinItemLink=value and value.reyCoinItemLink
                        member.syncEntitlementDisputed=nil
                    end
                end
            end
        end
        if playerChanges then
            RefreshMissingReserves(cache.active)
            if Raider.Services.RaidCSR then Raider.Services.RaidCSR.Invalidate(id,affected) end
        end
        lootChanges[id]=nil
        if not playerChanges and not lootChanged and prepared[id] then prepared[id].count=table.getn(raid.operationIds or {});prepared[id].stateRevision=raid.stateRevision end
        state.conflictCache=state.conflictCache or {};state.conflictCache[id]={}
        return true,playerChanges and "players" or lootChanged and "loot" or "recorder",count*8+4
    end
    -- Structural work is staged off the published database. A work unit visits
    -- one record, collection item, copy node or sort comparison.
    local function Raw(job,key)
        local record=job.records[key]
        return record and not record.deleted and record.value or nil,record
    end
    local function JobMember(job,name)
        local key=Lower(name);local member=job.byName[key]
        if not member then member={name=name,sr="",srItemIds={},loot={},guildRank="Guest"};job.byName[key]=member;table.insert(job.participants,member) end
        return member
    end
    local function JobValid(job)
        local raid=Raid(job.id)
        return raid and Canonical(job.id)==job.id and raid.records==job.source
            and (raid.stateRevision~=nil and raid.stateRevision==job.stateRevision or raid.stateRevision==nil and table.getn(raid.operationIds or {})==job.count)
            and (state.projectionEpoch and state.projectionEpoch[job.id] or 0)==job.epoch
    end
    local function NewBuild(id)
        id=Canonical(id);local raid=Raid(id)
        if not raid then return nil,"Raid metadata is not available yet. Wait for synchronization." end
        return {id=id,source=raid.records,records={},count=table.getn(raid.operationIds or {}),stateRevision=raid.stateRevision or 0,
            epoch=state.projectionEpoch and state.projectionEpoch[id] or 0,keys={},phase="scan",index=1,byName={},participants={},savedParticipants={},groups={},conflicts={},ambiguous={},units=0}
    end
    local function NextPhase(job,phase) job.phase=phase;job.index=1;job.cursor=nil end
    local function SelectArchive(job,field,value,isLocal)
        local current=job.archiveBest[field]
        if not value then return end
        local newer=(value.savedAt or value.updatedAt or 0)>(current and (current.savedAt or current.updatedAt or 0) or -1)
        if isLocal and job.archiveEdited and current and not newer then return end
        if not current or newer then job.archiveBest[field]=value;if isLocal then job.archiveRelay=true end
        elseif (value.savedAt or value.updatedAt or 0)==(current.savedAt or current.updatedAt or 0) then
            job.archiveCompare={leftOrder=BeginOrder(value),rightOrder=BeginOrder(current),value=value,field=field,isLocal=isLocal}
        end
    end
    local function StepDeletedBuild(job)
        local phase=job.phase
        if job.archiveCompare then
            local comparison=job.archiveCompare;CompareArchiveUnit(job)
            if comparison.done then
                if comparison.newer then job.archiveBest[comparison.field]=comparison.value;if comparison.isLocal then job.archiveRelay=true end end
                job.archiveCompare=nil
            end
            return
        end
        if phase=="archive-init" then
            job.archiveBest={snapshot=false,statistic=false};job.archiveCandidates={};job.index=1;job.phase="archive-select"
            local lifecycle,record=Raw(job,"raid:lifecycle")
            local operation=record and record.revision and (J.GetReferenceOperation and J.GetReferenceOperation(db,record.revision))
            if lifecycle=="active" and operation and operation.kind=="raid.reopen" then
                for _,change in ipairs(operation.changes or {}) do if change.key=="raid:lifecycle" and change.before=="ended" then job.archiveLifecycle="ended" end end
            end
        elseif phase=="archive-select" then
            local key=job.keys[job.index];job.index=job.index+1
            if not key then job.index=1;job.phase="archive-candidates";return end
            local value,record=Raw(job,key)
            if string.sub(key,1,8)=="archive:" then job.archiveEdited=true end
            if string.find(key,"^raid:session%-deleted:") then
                if not value or record.conflicted or record.pendingCheckpoint then job.error="Waiting for the preserved saved raid.";return end
                if value.snapshot then table.insert(job.archiveCandidates,{field="snapshot",value=value.snapshot}) end
                if value.statistic then table.insert(job.archiveCandidates,{field="statistic",value=value.statistic}) end
            end
        elseif phase=="archive-candidates" then
            local candidate=job.archiveCandidates[job.index];job.index=job.index+1
            if candidate then SelectArchive(job,candidate.field,candidate.value)
            else job.historyIndex=1;job.phase="archive-local-scan";job.cursor=nil end
        elseif phase=="archive-local-scan" then
            local field=job.historyIndex==1 and "softReserveHistory" or job.historyIndex==2 and "raidStatistics"
            if not field then
                CopyLater(job,job.archiveBest,job,"archiveValue");job.phase="archive-copied";return
            end
            local key,entry=next(db[field] and db[field].raids or {},job.cursor);job.cursor=key
            if entry and entry.syncRaidId==job.id then
                job.archiveLocalSource=entry;job.archiveLocal={};job.localCursor=nil;job.phase="archive-local-copy";job.chunkIndex=1
            elseif not key then job.historyIndex=job.historyIndex+1;job.cursor=nil end
        elseif phase=="archive-local-copy" then
            local key,value=next(job.archiveLocalSource,job.localCursor);job.localCursor=key
            if key then job.archiveLocal[key]=value else job.phase="archive-local-pack" end
        elseif phase=="archive-local-pack" then
            local value=job.archiveLocal
            if value.rollForExport then
                if job.chunkIndex==1 then value.exportChunks={} end
                local first=(job.chunkIndex-1)*4096+1
                if first<=string.len(value.rollForExport) then table.insert(value.exportChunks,string.sub(value.rollForExport,first,first+4095));job.chunkIndex=job.chunkIndex+1;return end
                value.rollForExport=nil
            end
            SelectArchive(job,job.historyIndex==1 and "snapshot" or "statistic",value,true)
            job.historyIndex=job.historyIndex+1;job.cursor=nil;job.phase="archive-local-scan"
        elseif phase=="archive-copied" then
            local value=job.archiveValue
            if value.statistic and job.archiveLifecycle then value.statistic.syncLifecycle=job.archiveLifecycle end
            job.snapshot=value.snapshot or nil;job.savedStatistic=value.statistic or nil;job.archiveMemberMap={snapshot={},statistic={}}
            job.archiveTargetIndex=1;job.collection=1;job.memberIndex=1;job.phase="archive-member-index"
        elseif phase=="archive-member-index" then
            local name=job.archiveTargetIndex==1 and "snapshot" or job.archiveTargetIndex==2 and "statistic"
            if not name then job.index=1;job.phase="archive-edits";return end
            local value;if name=="snapshot" then value=job.snapshot else value=job.savedStatistic end
            local list=value and (job.collection==1 and value.members or value.departedMembers)
            local member=list and list[job.memberIndex]
            if member then job.archiveMemberMap[name][Lower(member.name)]={list=list,index=job.memberIndex,member=member};job.memberIndex=job.memberIndex+1
            elseif job.collection==1 then job.collection=2;job.memberIndex=1
            else job.archiveTargetIndex=job.archiveTargetIndex+1;job.collection=1;job.memberIndex=1 end
        elseif phase=="archive-edits" then
            local key=job.keys[job.index];job.index=job.index+1
            if not key then job.phase="archive-flags";return end
            if string.sub(key,1,8)~="archive:" then return end
            local value,record=Raw(job,key);local field=string.sub(key,9)
            if record.conflicted then
                if job.snapshot then job.snapshot.syncDisputed=true end;if job.savedStatistic then job.savedStatistic.syncDisputed=true end
                if not record.revision then return end
            end
            if field=="raid:metadata" and value then
                for _,entry in pairs({snapshot=job.snapshot,statistic=job.savedStatistic}) do entry.id=value.id;entry.raidName=value.raidName;entry.displayName=value.displayName;entry.modifiedAt=value.modifiedAt end
            elseif field=="raid:loot-rules" or field=="raid:csr-policy" then
                if value then local target=field=="raid:loot-rules" and "lootRules" or "csrPolicy"
                    if job.snapshot then CopyLater(job,value,job.snapshot,target) end;if job.savedStatistic then CopyLater(job,value,job.savedStatistic,target) end
                end
            elseif field=="saved:flags" and value and job.savedStatistic then
                job.savedStatistic.attendanceEnabled=value.attendanceEnabled;job.savedStatistic.csrEnabled=value.csrEnabled
            elseif string.find(field,"^saved:member:") then
                job.archiveName=string.sub(field,14);job.archiveMember=value;job.archiveTargetIndex=1
                if value and value.contentVersion==2 then
                    local reason;job.savedJob,reason=Raider.Services.RaidAudit.BeginResolveSavedMember(db,job.id,value,record.revision)
                    if not job.savedJob then job.error=reason;return end;job.phase="archive-resolve"
                else job.phase="archive-replace" end
            elseif string.find(field,"^csr:") and value and job.savedStatistic then
                local statistic=job.savedStatistic;local name=Lower(value.player);statistic.csrArchived=statistic.csrArchived or {}
                statistic.csrArchived[name]=statistic.csrArchived[name] or {};statistic.csrArchived[name][value.item]=value.archived and true or nil
                if not next(statistic.csrArchived[name]) then statistic.csrArchived[name]=nil end
            end
        elseif phase=="archive-resolve" then
            local done,value,reason=job.savedJob:Step(1)
            if done then if not value then job.error=reason;return end;job.archiveMember=value;job.savedJob=nil;job.phase="archive-replace" end
        elseif phase=="archive-replace" then
            local name=job.archiveTargetIndex==1 and "snapshot" or job.archiveTargetIndex==2 and "statistic"
            if not name then job.archiveMember=nil;job.phase="archive-edits";return end
            local entry;if name=="snapshot" then entry=job.snapshot else entry=job.savedStatistic end
            local previous=job.archiveMemberMap[name][job.archiveName]
            if not entry then job.archiveTargetIndex=job.archiveTargetIndex+1;return end
            if not job.archiveMember then
                if previous then previous.list[previous.index]=false end
                job.archiveTargetIndex=job.archiveTargetIndex+1;return
            end
            CopyLater(job,job.archiveMember,job,"archiveReplacement")
            job.archivePrevious=previous;job.archiveTargetName=name;job.phase="archive-replacement";job.itemIndex=1
        elseif phase=="archive-replacement" then
            local member=job.archiveReplacement;local previous=job.archivePrevious and job.archivePrevious.member
            if job.archiveTargetName=="snapshot" then
                member.srItemIds=member.srItemIds or {};local item=(member.srItems or {})[job.itemIndex]
                if item then table.insert(member.srItemIds,item.itemId or item.name);job.itemIndex=job.itemIndex+1;return end
                member.srItems=nil;member.sr=nil;member.loot=member.lootItems or {};member.lootItems=nil
                if previous then
                    for field,value in pairs(previous) do if member[field]==nil and field~="loot" and field~="srItemIds" and field~="sr" then CopyLater(job,value,member,field) end end
                end
            else
                local loot=(member.lootItems or {})[job.itemIndex]
                if loot then member.lootCount=(member.lootCount or 0)+(loot.count or 1);job.itemIndex=job.itemIndex+1;return end
                member.srCount=table.getn(member.srItems or {});member.lootCount=member.lootCount or 0
                member.joinedAt=member.joinedAt or previous and previous.joinedAt;member.leftAt=member.leftAt or previous and previous.leftAt
            end
            local entry;if job.archiveTargetName=="snapshot" then entry=job.snapshot else entry=job.savedStatistic end
            if job.archivePrevious then job.archivePrevious.list[job.archivePrevious.index]=member
            else table.insert(member.leftAt and job.archiveTargetName=="snapshot" and entry.departedMembers or entry.members,member) end
            job.archiveTargetIndex=job.archiveTargetIndex+1;job.phase="archive-replace"
        elseif phase=="archive-flags" then
            for _,pair in ipairs({{"snapshot","saved:snapshot"},{"savedStatistic","saved:statistic"}}) do
                local _,record=Raw(job,"archive:"..pair[2]);if record and record.conflicted and not record.revision then record=nil end
                if not record then _,record=Raw(job,pair[2]) end
                if record and (record.deleted or record.value==false) then job[pair[1]]=nil;job[pair[1].."Removed"]=true end
            end
            job.archiveTargetIndex=1;job.collection=1;job.memberIndex=1;job.compactIndex=1;job.phase="archive-compact"
        elseif phase=="archive-compact" then
            local entry=job.archiveTargetIndex==1 and job.snapshot or job.archiveTargetIndex==2 and job.savedStatistic
            if job.archiveTargetIndex>2 then
                if job.snapshot and job.snapshot.exportChunks then job.snapshot.rollForExport=table.concat(job.snapshot.exportChunks);job.snapshot.exportChunks=nil end
                if job.archiveRelay then
                    local changes={{key="raid:session-deleted:"..J.NewRecordId(db),value=job.archiveBest}}
                    local valid,reason=Replica.ValidateOperation({raidId=job.id,changes=changes})
                    if not valid then job.error=reason;return end
                    local ok,message=Commit(job.id,"raid.session.preserve",changes,nil,false)
                    if not ok then job.error=message;return end
                    job.restart=true;return
                end
                job.cursor=nil;job.phase="archive-conflicts";return
            end
            local list=entry and (job.collection==1 and entry.members or entry.departedMembers)
            if not list then job.archiveTargetIndex=job.archiveTargetIndex+1;job.collection=1;job.memberIndex=1;job.compactIndex=1;return end
            local value=list[job.memberIndex]
            if value~=nil then
                if value then list[job.compactIndex]=value;job.compactIndex=job.compactIndex+1 end
                job.memberIndex=job.memberIndex+1
            elseif list and job.compactIndex<job.memberIndex then
                list[job.memberIndex-1]=nil;job.memberIndex=job.memberIndex-1
            elseif job.collection==1 then job.collection=2;job.memberIndex=1;job.compactIndex=1
            else job.archiveTargetIndex=job.archiveTargetIndex+1;job.collection=1;job.memberIndex=1;job.compactIndex=1 end
        elseif phase=="archive-conflicts" then
            local key,conflict=next(Raid(job.id).conflicts or {},job.cursor);job.cursor=key
            if key then
                local entry={id=conflict.id,kind="change",subject=conflict.keys and table.concat(conflict.keys,", ") or "Conflicting saved changes",recordCount=table.getn(conflict.keys or {}),variantCount=table.getn(conflict.heads or {})}
                table.insert(job.conflicts,entry);CopyLater(job,conflict.keys,entry,"keys");CopyLater(job,conflict.heads,entry,"heads")
            else job.attendance={syncConflictCount=table.getn(job.conflicts)};job.statistic=job.savedStatistic;job.complete=true end
        end
    end

    local function StepBuild(job)
        if CopyUnit(job) or SortUnit(job) then return end
        local phase=job.phase
        if string.sub(phase,1,8)=="archive-" then StepDeletedBuild(job);return end
        if phase=="scan" then
            local key,record=next(job.source,job.cursor);job.cursor=key
            if key then
                if record.pendingCheckpoint then job.error="Waiting for checkpoint data. The previous agreed raid is retained.";return end
                job.records[key]=record;table.insert(job.keys,key)
                local operation=record.revision and Operation(record.revision)
                if operation and operation.kind~="raid.observe" and operation.kind~="raid.seed" and LaterChange(operation,job.latestChange) then job.latestChange=operation end
                if string.find(key,"^raid:session%-deleted:") then job.deleted=true end
                if string.find(key,"^saved:member:") and not record.deleted and record.value then
                    if record.value.contentVersion==2 then job.normalizedSave=true end;table.insert(job.savedParticipants,{name=record.value.name})
                end
            else SortLater(job,job.keys,function(a,b)return a<b end);NextPhase(job,"init") end
        elseif phase=="init" then
            if job.deleted then NextPhase(job,"archive-init");return end
            local savedFlags=Raw(job,"saved:flags");if savedFlags and savedFlags.contentVersion==2 then job.normalizedSave=true end
            local m=Raw(job,"raid:metadata")
            if not m then job.error="Raid metadata is not available yet. Wait for synchronization.";return end
            local attendance={syncRaidId=job.id,snapshotId=m.id,raidName=m.raidName,displayName=m.displayName,
                sessionStartedAt=m.startedAt,createdAt=m.startedAt,endedAt=m.endedAt,lastSavedAt=m.savedAt,
                modifiedAt=m.modifiedAt or m.savedAt or m.startedAt,duration=m.endedAt and m.startedAt and m.endedAt-m.startedAt or nil,
                members={},departedMembers={},_sessionDraft=true,nextLootRecordId=0,syncEnded=Raw(job,"raid:lifecycle")=="ended" or nil}
            job.attendance=attendance;job.metadata=m
            CopyLater(job,Raw(job,"raid:loot-rules") or {},attendance,"lootRules")
            CopyLater(job,assert(Raider.Services.CSR.CopyPolicy(Raw(job,"raid:csr-policy"))),attendance,"csrPolicy")
            CopyLater(job,Raw(job,"raid:save") or {},attendance,"saveOptions")
            NextPhase(job,"members")
        elseif phase=="members" then
            local key=job.keys[job.index];job.index=job.index+1
            if not key then NextPhase(job,"facts");return end
            local value=Raw(job,key)
            if value and string.find(key,"^member:") then
                local member=JobMember(job,value.name)
                for field,item in pairs(value) do CopyLater(job,item,member,field) end
            end
        elseif phase=="facts" then
            local key=job.keys[job.index];job.index=job.index+1
            if not key then NextPhase(job,"journal-conflicts");return end
            local value,record=Raw(job,key)
            if value and string.find(key,"^sr:") then
                local member=JobMember(job,value.name)
                member.srException=value.exception and true or nil;member.srOptOut=value.optOut==true and true or nil
                member.srSourceName=table.getn(value.items or {})>0 and (value.sourceName or member.name) or nil
                CopyLater(job,value.items or {},member,"srItemIds")
                for kind,change in pairs(value.custom or {}) do
                    job.attendance.srCustomChanges=job.attendance.srCustomChanges or {}
                    CopyLater(job,{name=member.name,kind=kind,itemIds=change.itemIds,sourceName=change.sourceName,allowed=change.allowed,optOut=change.optOut},
                        job.attendance.srCustomChanges,kind..":"..Lower(member.name))
                end
            elseif value and string.find(key,"^entitlement:") then
                local member=JobMember(job,value.name)
                if next(value.srConsumedAt or {}) then CopyLater(job,value.srConsumedAt,member,"srConsumedAt") end
                member.reyCoinUsedAt=value.reyCoinUsedAt;member.reyCoinItemLink=value.reyCoinItemLink;member.syncEntitlementDisputed=record.conflicted and true or nil
            elseif value and string.find(key,"^loot:") then
                local groupKey=Lower(value.recipient).."|"..Lower(value.item)
                local first=job.groups[groupKey]
                local original=first and J.GetOperationOrigin(db,first.record.revision)
                local origin=J.GetOperationOrigin(db,record.revision)
                local decision=Raw(job,"allocation:"..string.sub(key,6))
                local resolved=first and decision and decision.observed and decision.observed[1]==first.record.revision and decision.observed[2]==record.revision
                if first and original and origin and original~=origin and not resolved then
                    job.ambiguous[key]=true
                    local conflict={id="duplicate:"..key,kind="loot",subject="Possible duplicate: "..tostring(value.item),
                        heads={first.record.revision,record.revision},variantCount=2}
                    table.insert(job.conflicts,conflict)
                    CopyLater(job,first,conflict,"first");CopyLater(job,{key=key,record=record},conflict,"second")
                end
                if not first then job.groups[groupKey]={key=key,record=record} end
                if not job.ambiguous[key] and (not decision or not decision.duplicateOf) then
                    local member=JobMember(job,value.recipient);job.attendance.nextLootRecordId=job.attendance.nextLootRecordId+1
                    table.insert(member.loot,{syncRecordId=string.sub(key,6),recordId=job.attendance.nextLootRecordId,itemId=type(value.item)=="number" and value.item or nil,
                        name=value.name or tostring(value.item),link=value.link,count=value.count,timestamp=value.timestamp,ordinaryReceipt=value.ordinary or nil,awardHistoryKey=value.historyKey})
                end
            end
        elseif phase=="journal-conflicts" then
            local source=Raid(job.id).conflicts or {}
            local key,conflict=next(source,job.cursor);job.cursor=key
            if key then
                local entry={id=conflict.id,recordCount=table.getn(conflict.keys or {}),kind="change",variantCount=table.getn(conflict.heads or {})}
                table.insert(job.conflicts,entry);CopyLater(job,conflict.heads,entry,"heads");CopyLater(job,conflict.keys,entry,"keys")
            else NextPhase(job,"merge-init") end
        elseif phase=="merge-init" then
            local blocked=state.aliasBlocked[job.id]
            if blocked then table.insert(job.conflicts,{id="alias:"..blocked.id,kind="alias",subject="Overlapping raid recordings - CSR withheld",variantCount=table.getn(blocked.members)});NextPhase(job,"merge-done")
            else NextPhase(job,"merge-source") end
        elseif phase=="merge-source" then
            local source=(state.aliasSources[job.id] or {})[job.index]
            if not source then NextPhase(job,"merge-done");return end
            job.mergeSource=source;job.mergeToken={id=source,heads={}};job.mergeCursor=nil;job.phase="merge-token"
        elseif phase=="merge-token" then
            local source=Raid(job.mergeSource);local key,record=next(source and source.records or {},job.mergeCursor);job.mergeCursor=key
            if key then job.mergeToken.heads[key]=record.heads or {record.revision}
            else
                local decision=state.aliasDecisions[job.id];job.mergeDecision=decision
                if decision then job.fingerprint=BeginFingerprint(job.mergeToken);job.phase="merge-fingerprint"
                else local merge=Raw(job,"merge:"..job.mergeSource);job.mergeEqual=BeginEqual(merge and merge.token,job.mergeToken);job.phase="merge-equal" end
            end
        elseif phase=="merge-fingerprint" then
            FingerprintUnit(job.fingerprint)
            if job.fingerprint.result then
                if job.mergeDecision.observed[job.mergeSource]~=job.fingerprint.result then
                    table.insert(job.conflicts,{id="merge:"..job.mergeSource,source=job.mergeSource,kind="merge",subject="Merged recording has new changes",variantCount=2})
                end
                job.fingerprint=nil;job.index=job.index+1;job.phase="merge-source"
            end
        elseif phase=="merge-equal" then
            EqualUnit(job.mergeEqual)
            if job.mergeEqual.done then
                if not job.mergeEqual.equal or state.mergeConflicts[job.mergeSource] then table.insert(job.conflicts,{id="merge:"..job.mergeSource,source=job.mergeSource,kind="merge",subject="Merged recording has new changes",variantCount=2}) end
                job.mergeEqual=nil;job.index=job.index+1;job.phase="merge-source"
            end
        elseif phase=="merge-done" then
            SortLater(job,job.conflicts,function(a,b)return a.id<b.id end);NextPhase(job,"conflict-mark")
            job.attendance.syncConflictCount=table.getn(job.conflicts);job.attendance.syncDisputedMembers={}
        elseif phase=="conflict-mark" then
            local conflict=job.conflicts[job.index]
            if not conflict then
                SortLater(job,job.participants,function(a,b)return Lower(a.name)<Lower(b.name) end);NextPhase(job,"participants");return
            end
            conflict.subject=conflict.subject or (conflict.keys and table.concat(conflict.keys,", ")) or "Conflicting changes"
            local keys=conflict.keys or (conflict.second and {conflict.second.key}) or {}
            if conflict.kind=="merge" or table.getn(keys)==0 then job.attendance.syncDisputed=true end
            local key=keys[job.conflictIndex or 1]
            if key then
                local _,_,name=string.find(key,"^sr:(.+)$")
                if not name then _,_,name=string.find(key,"^saved:member:(.+)$") end
                if not name then _,_,name=string.find(key,"^entitlement:(.+)$");if name then JobMember(job,name).syncEntitlementDisputed=true end end
                if name then job.attendance.syncDisputedMembers[name]=true
                elseif string.find(key,"^loot:") then local value=Raw(job,key);if value then job.attendance.syncDisputedMembers[Lower(value.recipient)]=true else job.attendance.syncDisputed=true end
                else job.attendance.syncDisputed=true end
                job.conflictIndex=(job.conflictIndex or 1)+1
            else job.index=job.index+1;job.conflictIndex=nil end
        elseif phase=="participants" then
            local member=job.participants[job.index];job.index=job.index+1
            if not member then NextPhase(job,"import");return end
            local labels={};for _,item in ipairs(member.srItemIds) do table.insert(labels,tostring(item)) end;member.sr=table.concat(labels,", ")
            table.insert(member.leftAt and job.attendance.departedMembers or job.attendance.members,member)
        elseif phase=="import" then
            local imported=Raw(job,"import:sr") or {id=job.metadata.id,origin="officer-sync"}
            local target={id=imported.id,origin=imported.origin,url=imported.url or "",rollForExport=table.concat(imported.exportChunks or {}),unmatchedNames={},missingNames={}}
            job.attendance.softReserveImport=target
            CopyLater(job,imported.review,target,"customReview");CopyLater(job,imported.unmatched or {},target,"unmatchedReservations")
            NextPhase(job,"import-names")
        elseif phase=="import-names" then
            local imported=job.attendance.softReserveImport
            local value=imported.unmatchedReservations[job.index]
            if value then table.insert(imported.unmatchedNames,value.name);job.index=job.index+1 else NextPhase(job,"missing-names") end
        elseif phase=="missing-names" then
            local member=job.attendance.members[job.index];job.index=job.index+1
            if member then
                if not member.srOptOut and table.getn(member.srItemIds)==0 then table.insert(job.attendance.softReserveImport.missingNames,member.name) end
            else NextPhase(job,"stat-init") end
        elseif phase=="stat-init" then
            local m,a=job.metadata,job.attendance;local flags=Raw(job,"saved:flags") or {}
            if job.normalizedSave then SortLater(job,job.savedParticipants,function(a,b)return Lower(a.name)<Lower(b.name) end) end
            job.statistic={id=m.id,syncRaidId=job.id,displayName=m.displayName,raidName=m.raidName,syncLifecycle=Raw(job,"raid:lifecycle") or "active",
                syncSaved=Raw(job,"saved:statistic")==true,createdAt=m.startedAt,startedAt=m.startedAt,endedAt=m.endedAt,savedAt=m.savedAt or m.startedAt,
                modifiedAt=m.modifiedAt or m.savedAt or m.startedAt,members={},attendanceEnabled=flags.attendanceEnabled~=false,csrEnabled=flags.csrEnabled==true,
                statisticsEnabled=a.saveOptions.saveRaidStatistics~=false,csrArchived={},syncDisputed=a.syncDisputed}
            CopyLater(job,a.lootRules,job.statistic,"lootRules");CopyLater(job,a.csrPolicy,job.statistic,"csrPolicy");CopyLater(job,a.syncDisputedMembers,job.statistic,"syncDisputedMembers")
            NextPhase(job,"stat-member")
        elseif phase=="stat-member" then
            local member=(job.normalizedSave and job.savedParticipants or job.participants)[job.index]
            if not member then NextPhase(job,"csr");return end
            member=job.byName[Lower(member.name)] or {name=member.name,srItemIds={},loot={}}
            local saved,savedRecord=Raw(job,"saved:member:"..Lower(member.name))
            local target={name=member.name,class=member.class or member.classFile or "",guildRank=member.guildRank,lootRank=member.guildRank,
                attendance=1,joinedAt=member.joinedAt,leftAt=member.leftAt,srItems={},lootItems={},srCount=table.getn(member.srItemIds),lootCount=0}
            if saved then target.class=saved.class or target.class;target.guildRank=saved.guildRank or target.guildRank;target.lootRank=saved.lootRank or target.guildRank;target.attendance=saved.attendance or 0
                if job.normalizedSave then target.joinedAt=saved.joinedAt;target.leftAt=saved.leftAt;target.classFile=saved.classFile end
            end
            job.statMember=target;job.sourceMember=member;job.itemIndex=1;job.saved=saved;job.savedRecord=savedRecord
            if saved and job.normalizedSave and Raider.Services.RaidAudit and Raider.Services.RaidAudit.BeginResolveSavedMember then
                local reason;job.savedJob,reason=Raider.Services.RaidAudit.BeginResolveSavedMember(db,job.id,saved,savedRecord.revision)
                if not job.savedJob then job.error=reason;return end;job.phase="stat-resolve"
            else job.phase="stat-sr" end
        elseif phase=="stat-resolve" then
            local done,value,reason=job.savedJob:Step(1)
            if done then
                if not value then job.error=reason;return end
                job.frozenSaved=job.frozenSaved or {};job.frozenSaved[Lower(job.sourceMember.name)]=value
                job.resolvedSaved=value;job.savedJob=nil;job.statMember.srCount=table.getn(value.srItems or {});job.phase="stat-sr"
            end
        elseif phase=="stat-sr" then
            local items=job.resolvedSaved and job.resolvedSaved.srItems or job.sourceMember.srItemIds
            local item=items[job.itemIndex];job.itemIndex=job.itemIndex+1
            if item then
                if type(item)=="table" then CopyLater(job,item,job.statMember.srItems,table.getn(job.statMember.srItems)+1)
                else table.insert(job.statMember.srItems,{itemId=type(item)=="number" and item or nil,name=type(item)=="string" and item or nil,count=1}) end
            else job.itemIndex=1;job.phase="stat-loot" end
        elseif phase=="stat-loot" then
            local items=job.resolvedSaved and job.resolvedSaved.lootItems or job.sourceMember.loot
            local loot=items[job.itemIndex];job.itemIndex=job.itemIndex+1
            if loot then
                table.insert(job.statMember.lootItems,{itemId=loot.itemId,name=loot.name,count=loot.count,timestamp=loot.timestamp,syncRecordId=loot.syncRecordId})
                job.statMember.lootCount=job.statMember.lootCount+(loot.count or 1)
            else
                if not job.savedRecord or not job.savedRecord.deleted then table.insert(job.statistic.members,job.statMember) end
                job.index=job.index+1;job.resolvedSaved=nil;job.statMember=nil;job.sourceMember=nil;job.phase="stat-member"
            end
        elseif phase=="csr" then
            local key=job.keys[job.index];job.index=job.index+1
            if not key then
                if state.aliasBlocked[job.id] then
                    job.attendance.syncDisputed=true;job.attendance.syncAliasBlocked=true
                    job.attendance.syncRecoveryNotice="Overlapping raid recordings: CSR is withheld until their identities are resolved."
                    job.statistic.syncDisputed=true;job.statistic.syncAliasBlocked=true;job.statistic.csrEnabled=false
                end
                job.complete=true;return
            end
            local value=Raw(job,key)
            if value and string.find(key,"^csr:") and value.archived then
                local player=Lower(value.player);job.statistic.csrArchived[player]=job.statistic.csrArchived[player] or {};job.statistic.csrArchived[player][value.item]=true
            end
        else job.error="Unknown projection phase." end
    end
    local function AdvanceBuild(job,budget,milliseconds)
        if not JobValid(job) then return false,"changed",0 end
        local clock=type(options.now)=="function" and options.now or GetTime
        local start=type(clock)=="function" and clock() or nil
        local used=0
        while not job.complete and not job.error and not job.restart and used<budget do
            StepBuild(job);used=used+1;job.units=job.units+1
            if start and used>=8 and clock()-start>=(milliseconds or 0.002) then break end
        end
        if job.restart then return false,"changed",used end
        if job.error then return false,job.error,used end
        return job.complete and true or nil,nil,used
    end

    -- Explicit synchronous consumers share the same transformation contract.
    Build=function(id)
        local job,reason=NewBuild(id);if not job then return nil,reason end
        while not job.complete and not job.error and not job.restart do StepBuild(job) end
        if job.error or job.restart then return nil,job.error or "Raid data changed while it was being prepared." end
        return job.attendance,job.statistic
    end

    local function SnapshotSkeleton(a)
        return {version=4,id=a.snapshotId,syncRaidId=a.syncRaidId,raidName=a.raidName,displayName=a.displayName,startedAt=a.sessionStartedAt,
            createdAt=a.createdAt,endedAt=a.endedAt,modifiedAt=a.modifiedAt,duration=a.duration,savedAt=a.lastSavedAt,updatedAt=a.lastSavedAt,
            raidResId=a.softReserveImport.id or a.snapshotId,srUrl=a.softReserveImport.url,rollForExport=a.softReserveImport.rollForExport,
            source=a.softReserveImport.origin or "officer-sync"}
    end
    local function BeginPublish(job)
        job.recoveryRequest=recoveries[job.id];job.snapshotRequest=snapshotRequests[job.id]
        job.originalActive=ActiveTarget(job.id)
        job.activeRecordId=job.originalActive and job.originalActive.nextLootRecordId
        job.activeFailure=job.originalActive and job.originalActive.syncLocalAuditFailure
        job.localMembers={};job.localLoot={};job.failedLoot={};job.projectedMembers={}
        if (job.originalActive or recoveries[job.id]) and Raider.Services.Raid and Raider.Services.Raid.BeginOrdinaryLootIndex then
            job.receiptIndexes={};job.receiptPrefix=Raider.Services.RaidAudit and Raider.Services.RaidAudit.GetLocalRecordPrefix and Raider.Services.RaidAudit.GetLocalRecordPrefix()
        end
        if job.snapshotOnly then job.publishPhase="snapshot-read";return end
        if job.recoveryOnly then CopyLater(job,job.attendance,job,"recoveryAttendance");job.collection=1;job.memberIndex=1;job.lootIndex=1;job.publishPhase="local-index";return end
        if job.deleted then job.publishPhase="history-init";job.historyIndex=1;return end
        if job.originalActive then CopyLater(job,job.attendance,job,"activeValue") end
        if recoveries[job.id] then CopyLater(job,job.attendance,job,"recoveryAttendance") end
        if Raw(job,"saved:snapshot")==true then
            job.snapshot=SnapshotSkeleton(job.attendance)
            for _,field in ipairs({"members","departedMembers","lootRules","csrPolicy","saveOptions","srCustomChanges"}) do
                if not job.normalizedSave or field~="members" and field~="departedMembers" then CopyLater(job,job.attendance[field],job.snapshot,field) end
            end
            if job.normalizedSave then job.snapshot.members={};job.snapshot.departedMembers={} end
            CopyLater(job,job.attendance.softReserveImport.customReview,job.snapshot,"srCustomReview")
            CopyLater(job,job.attendance.softReserveImport.unmatchedReservations,job.snapshot,"unmatched")
        end
        if Raw(job,"saved:statistic")==true then job.savedStatistic=job.statistic end
        job.collection=1;job.memberIndex=1;job.lootIndex=1;job.publishPhase="local-index"
    end
    local function CollectionMember(value,collection,index)
        local list=collection==1 and value.members or value.departedMembers
        return list and list[index]
    end
    local function MoveMember(job)
        job.memberIndex=job.memberIndex+1;job.lootIndex=1
    end
    local function StepPublish(job)
        if CopyUnit(job) then return end
        local phase=job.publishPhase
        if phase=="local-index" then
            local a=job.originalActive
            if not a or job.collection>2 then job.collection=1;job.memberIndex=1;job.lootIndex=1;job.publishPhase=job.recoveryOnly and "recovery-prime" or "local-merge";return end
            local member=CollectionMember(a,job.collection,job.memberIndex)
            if not member then job.collection=job.collection+1;job.memberIndex=1;job.lootIndex=1;return end
            job.localMembers[Lower(member.name)]=member
            if member.entitlementAuditFailure then job.localFacts=true end
            local loot=(member.loot or {})[job.lootIndex]
            if loot then
                if loot.syncRecordId then job.localLoot[loot.syncRecordId]=loot end
                if loot.auditFailure then job.localFacts=true;job.failedLoot[loot.syncRecordId or "local:"..Lower(member.name)..":"..tostring(loot.recordId)]={member=member,loot=loot} end
                job.lootIndex=job.lootIndex+1
            else MoveMember(job) end
        elseif phase=="local-merge" then
            local a=job.activeValue
            if not a or job.collection>2 then job.publishPhase="local-failures";job.cursor=nil;return end
            local member=CollectionMember(a,job.collection,job.memberIndex)
            if not member then job.collection=job.collection+1;job.memberIndex=1;job.lootIndex=1;return end
            local previous=job.localMembers[Lower(member.name)]
            if job.lootIndex==1 then
                job.projectedMembers[Lower(member.name)]=member
                if not member.leftAt and previous and previous.raidIndex then
                    for _,field in ipairs({"raidIndex","dead","subgroup","online","raidRank","zone","level"}) do member[field]=previous[field] end
                end
                if previous and previous.entitlementAuditFailure then
                    CopyLater(job,previous.srConsumedAt,member,"srConsumedAt")
                    member.reyCoinUsedAt=previous.reyCoinUsedAt;member.reyCoinItemLink=previous.reyCoinItemLink
                    member.entitlementAuditFailure=previous.entitlementAuditFailure;a.syncLocalAuditFailure=previous.entitlementAuditFailure
                end
            end
            local loot=(member.loot or {})[job.lootIndex]
            if loot then
                local old=job.localLoot[loot.syncRecordId]
                if job.failedLoot[loot.syncRecordId] then table.remove(member.loot,job.lootIndex)
                else if old then loot.icon=old.icon;loot.rollHistory=old.rollHistory end;job.lootIndex=job.lootIndex+1 end
            else MoveMember(job) end
        elseif phase=="local-failures" then
            local key,failure=next(job.failedLoot,job.cursor);job.cursor=key
            if not key then
                if job.activeValue then job.activeValue._sessionDraft=job.originalActive._sessionDraft;job.activeValue.lastSavedAt=job.originalActive.lastSavedAt end
                job.publishPhase="snapshot-frozen";job.collection=1;job.memberIndex=1;return
            end
            local name=Lower(failure.member.name);local member=job.projectedMembers[name]
            if not member then
                member={};job.projectedMembers[name]=member
                for field,value in pairs(failure.member) do if field~="loot" then CopyLater(job,value,member,field) end end
                member.loot={};table.insert(member.leftAt and job.activeValue.departedMembers or job.activeValue.members,member)
            end
            CopyLater(job,failure.loot,member.loot,table.getn(member.loot)+1);job.activeValue.syncLocalAuditFailure=failure.loot.auditFailure
        elseif phase=="snapshot-frozen" then
            if not job.snapshot or job.collection>2 then job.publishPhase="history-init";job.historyIndex=1;return end
            local member=job.normalizedSave and job.statistic.members[job.memberIndex] or CollectionMember(job.snapshot,job.collection,job.memberIndex)
            if job.normalizedSave then
                if not member then job.publishPhase="history-init";job.historyIndex=1;return end
                local saved=job.frozenSaved[Lower(member.name)];local target={name=member.name,class=member.class,classFile=member.classFile,guildRank=member.guildRank,joinedAt=member.joinedAt,leftAt=member.leftAt,srItemIds={},sr=""}
                local labels={};for _,item in ipairs(saved.srItems or {}) do table.insert(target.srItemIds,item.itemId or item.name);table.insert(labels,tostring(item.itemId or item.name)) end
                target.sr=table.concat(labels,", ");target.srException=saved.srException;target.srOptOut=saved.srOptOut;target.srSourceName=saved.srSourceName;target.reyCoinUsedAt=saved.reyCoinUsedAt;target.reyCoinItemLink=saved.reyCoinItemLink
                CopyLater(job,saved.srConsumedAt,target,"srConsumedAt");CopyLater(job,saved.lootItems or {},target,"loot")
                table.insert(target.leftAt and job.snapshot.departedMembers or job.snapshot.members,target);job.memberIndex=job.memberIndex+1;return
            end
            if not member then job.collection=job.collection+1;job.memberIndex=1;return end
            local saved=job.frozenSaved and job.frozenSaved[Lower(member.name)]
            if saved then
                member.srItemIds={};local labels={}
                for _,item in ipairs(saved.srItems or {}) do table.insert(member.srItemIds,item.itemId or item.name);table.insert(labels,tostring(item.itemId or item.name)) end
                member.sr=table.concat(labels,", ");CopyLater(job,saved.lootItems or {},member,"loot")
            end
            job.memberIndex=job.memberIndex+1
        elseif phase=="history-init" then
            local field=job.historyIndex==1 and "softReserveHistory" or job.historyIndex==2 and "raidStatistics"
            if not field then job.publishPhase="cache-init";return end
            local old=db[field] or {raids={},order={}}
            job.histories=job.histories or {};job.histories[field]={raids={},order={}}
            job.historyField=field;job.historySource=old;job.historyPhase="raids";job.cursor=nil
            if field=="softReserveHistory" then job.historyValue=job.snapshot else job.historyValue=job.savedStatistic end
            local _,saved=Raw(job,field=="softReserveHistory" and "saved:snapshot" or "saved:statistic")
            job.historyRemove=job.deleted and (field=="softReserveHistory" and job.snapshotRemoved or field=="raidStatistics" and job.savedStatisticRemoved)
                or saved and (saved.deleted or field=="raidStatistics" and saved.value==false)
            job.historyRemoved={};job.historyOwnKeys={};job.historyHadOwn=false;job.historyInserted=false
            job.historyAliases={};for _,source in ipairs(state.aliasSources[job.id] or {}) do job.historyAliases[source]=true end
            job.historyRenamedOld=nil;job.historyRenamedNew=nil;job.publishPhase="history-copy"
        elseif phase=="history-copy" then
            local plan=job.histories[job.historyField]
            if job.historyPhase=="raids" then
                local key,entry=next(job.historySource.raids or {},job.cursor);job.cursor=key
                if key then
                    local own=entry.syncRaidId==job.id
                    if own and (job.historyValue or job.historyRemove) or job.historyAliases[entry.syncRaidId] then
                        job.historyRemoved[key]=true
                        if own then job.historyOwnKeys[key]=true;job.historyHadOwn=true end
                    else plan.raids[key]=entry end
                else job.historyPhase="choose" end
            elseif job.historyPhase=="choose" then
                local value=job.historyValue;local other=value and plan.raids[value.id]
                if other and other.syncRaidId~=value.syncRaidId then
                    job.historyRenameOther=other.syncRaidId and other.syncRaidId>value.syncRaidId and other or nil
                    local renamed=job.historyRenameOther or value
                    job.historyRenameStem=renamed.id.." ["..ShortId(renamed.syncRaidId).."]";job.historyCandidate=job.historyRenameStem;job.historyProbe=2;job.historyPhase="probe"
                else job.historyPhase="order-init" end
            elseif job.historyPhase=="probe" then
                if plan.raids[job.historyCandidate] then
                    job.historyCandidate=job.historyRenameStem.." "..job.historyProbe;job.historyProbe=job.historyProbe+1
                elseif job.historyRenameOther then
                    job.historyRenamedOld=job.historyRenameOther.id;job.historyRenamedNew=job.historyCandidate
                    job.historyRenamedCopy={};job.cursor=nil;job.historyPhase="rename"
                else job.historyValue.id=job.historyCandidate;job.historyPhase="order-init" end
            elseif job.historyPhase=="rename" then
                local key,value=next(job.historyRenameOther,job.cursor);job.cursor=key
                if key then job.historyRenamedCopy[key]=value
                else
                    job.historyRenamedCopy.id=job.historyRenamedNew;plan.raids[job.historyRenamedOld]=nil;plan.raids[job.historyRenamedNew]=job.historyRenamedCopy;job.historyPhase="order-init"
                end
            elseif job.historyPhase=="order-init" then
                if job.historyValue then
                    plan.raids[job.historyValue.id]=job.historyValue
                    if not job.historyHadOwn then table.insert(plan.order,job.historyValue.id);job.historyInserted=true end
                end
                job.historyOrder=1;job.historyPhase="order"
            else
                local key=(job.historySource.order or {})[job.historyOrder];job.historyOrder=job.historyOrder+1
                if key then
                    if job.historyRemoved[key] then
                        if job.historyOwnKeys[key] and job.historyValue and not job.historyInserted then table.insert(plan.order,job.historyValue.id);job.historyInserted=true end
                    else table.insert(plan.order,key==job.historyRenamedOld and job.historyRenamedNew or key) end
                else job.historyIndex=job.historyIndex+1;job.publishPhase="history-init" end
            end
        elseif phase=="cache-init" then
            if job.deleted then job.publishPhase="snapshot-read";return end
            if job.attendance.syncConflictCount~=0 or job.attendance.syncDisputed or job.attendance.syncLocalAuditFailure
                or job.activeValue and job.activeValue.syncLocalAuditFailure or state.aliases[job.id] or next(state.aliasSources[job.id] or {})
                or Raw(job,"raid:lifecycle")~="active" then job.publishPhase="recovery-prime";return end
            job.cache={records=job.source,count=job.count,allocations={},groups={}}
            job.targetIndex=1;job.collection=1;job.memberIndex=1;job.lootIndex=1;job.publishPhase="cache-target"
        elseif phase=="cache-target" then
            local targets={job.activeValue,job.snapshot,job.savedStatistic};local name=job.targetIndex==1 and "active" or job.targetIndex==2 and "snapshot" or "statistic"
            if job.targetIndex>3 then job.publishPhase="cache-records";job.index=1;return end
            local target=targets[job.targetIndex]
            if not target or job.collection>2 then job.targetIndex=job.targetIndex+1;job.collection=1;job.memberIndex=1;job.lootIndex=1;return end
            local indexed=job.cache[name]
            if not indexed then indexed={value=target,members={},nextRecordId=0};job.cache[name]=indexed end
            local member=CollectionMember(target,job.collection,job.memberIndex)
            if not member then job.collection=job.collection+1;job.memberIndex=1;job.lootIndex=1;return end
            local index=indexed.members[Lower(member.name)]
            if not index then
                index=IndexLootList(member,job.targetIndex==3);indexed.members[Lower(member.name)]=index
                if job.targetIndex==1 and job.receiptIndexes then index.receipts=Raider.Services.Raid.BeginOrdinaryLootIndex(index.list);job.receiptIndexes[index.list]=index.receipts end
            end
            local loot=index.list[job.lootIndex]
            if loot then
                if index.receipts then Raider.Services.Raid.IndexOrdinaryLootRecord(index.receipts,loot,job.receiptPrefix) end
                if loot.syncRecordId then index.items[loot.syncRecordId]=loot end
                indexed.nextRecordId=math.max(indexed.nextRecordId,tonumber(loot.recordId) or 0);index.count=job.lootIndex;job.lootIndex=job.lootIndex+1
            else MoveMember(job) end
        elseif phase=="cache-records" then
            local key=job.keys[job.index];job.index=job.index+1
            if not key then job.publishPhase="recovery-prime";return end
            if string.find(key,"^loot:") and not IndexLootGroup(job.cache,key,job.records[key]) then job.cache=nil;job.publishPhase="recovery-prime" end
        elseif phase=="recovery-prime" then
            if not job.recoveryAttendance or not job.receiptIndexes then job.publishPhase="snapshot-read";return end
            job.receiptCollection=job.receiptCollection or 1;job.receiptMember=job.receiptMember or 1;job.receiptLoot=job.receiptLoot or 1
            if job.receiptCollection>2 then job.publishPhase="snapshot-read";return end
            local member=CollectionMember(job.recoveryAttendance,job.receiptCollection,job.receiptMember)
            if not member then job.receiptCollection=job.receiptCollection+1;job.receiptMember=1;job.receiptLoot=1;return end
            local list=member.loot or {};local index=job.receiptIndexes[list]
            if not index then index=Raider.Services.Raid.BeginOrdinaryLootIndex(list);job.receiptIndexes[list]=index end
            local loot=list[job.receiptLoot]
            if loot then Raider.Services.Raid.IndexOrdinaryLootRecord(index,loot,job.receiptPrefix);job.receiptLoot=job.receiptLoot+1
            else job.receiptMember=job.receiptMember+1;job.receiptLoot=1 end
        elseif phase=="snapshot-read" then
            if snapshotRequests[job.id] then CopyLater(job,job.snapshot,job,"requestedSnapshot") end
            job.publishPhase="snapshot-restore"
        elseif phase=="snapshot-restore" then
            if job.requestedSnapshot and Raider.Services.RaidRes and Raider.Services.RaidRes.BeginRestoreSnapshot then
                if not job.snapshotRestore then
                    local reason;job.snapshotRestore,reason=Raider.Services.RaidRes.BeginRestoreSnapshot(job.requestedSnapshot,true)
                    if not job.snapshotRestore then job.error=reason;return end
                end
                local done,attendance,reason=job.snapshotRestore:Step(1)
                if reason then job.error=reason;return end
                if not done then return end
                job.requestedAttendance=attendance;job.snapshotRestore=nil
            end
            job.publishPhase="commit"
        elseif phase=="commit" then
            local active=ActiveTarget(job.id)
            if active~=job.originalActive or active and (active.nextLootRecordId~=job.activeRecordId or active.syncLocalAuditFailure~=job.activeFailure) then job.restart=true;return end
            if job.deleted and active then db.raidAttendance=nil;db.syncJoinedRaidId=nil
            elseif job.activeValue then db.raidAttendance=job.activeValue end
            -- Detach only this publication's requests before callbacks may queue
            -- another recovery/read for the same raid. New requests belong to
            -- the next job, even when a completion starts them synchronously.
            local request=job.recoveryRequest
            if recoveries[job.id]~=request then request=nil end
            local snapshotRequest=job.snapshotRequest
            if snapshotRequests[job.id]~=snapshotRequest then snapshotRequest=nil end
            if request then recoveries[job.id]=nil end
            if snapshotRequest then snapshotRequests[job.id]=nil end
            for field,value in pairs(job.histories or {}) do db[field]=value end
            state.conflictCache=state.conflictCache or {};state.conflictCache[job.id]=job.conflicts;publishedConflicts[job.id]=job.conflicts
            lootCaches[job.id]=job.cache;lootChanges[job.id]=nil;state.projected[job.id]=true;state.waiting[job.id]=nil;state.revision=state.revision+1
            if job.deleted then prepared[job.id]=nil
            else prepared[job.id]={attendance=job.attendance,statistic=job.statistic,snapshot=job.snapshot,source=job.source,count=job.count,stateRevision=job.stateRevision} end
            if job.latestChange then state.latestOperations[job.id]=job.latestChange.id;state.raidInfo[job.id]=nil end
            state.catalogEntries[job.id]=CatalogEntry and CatalogEntry(job.id) or nil;state.catalog=nil
            if not job.recoveryOnly and not job.snapshotOnly and Raider.Services.RaidCSR then Raider.Services.RaidCSR.Invalidate(job.id,job.affected or nil) end
            if job.deleted and job.originalActive then
                if options.onSessionDeleted then options.onSessionDeleted(job.originalActive,job.id) end
            elseif job.activeValue and options.onAttendance then options.onAttendance(job.originalActive,job.activeValue) end
            if options.onChanged then options.onChanged(job.id) end
            if request and not request.cancelled then
                local ok,reason=CompleteRecovery(job.id,request,job.recoveryAttendance,job.localFacts)
                if not ok then state.waiting[job.id]=reason end
                if request.callback then request.callback(ok,reason,job.id) end
            end
            if job.receiptIndexes and Raider.Services.Raid.InstallOrdinaryLootIndex then
                for list,index in pairs(job.receiptIndexes) do Raider.Services.Raid.InstallOrdinaryLootIndex(list,index) end
            end
            if snapshotRequest and not snapshotRequest.cancelled then local failure;if not job.requestedSnapshot then failure="Saved snapshot is not available." end;snapshotRequest.callback(job.requestedSnapshot,failure,job.id,job.requestedAttendance) end
            job.published=true
        else job.error="Unknown projection publication phase." end
    end
    local function AdvancePublish(job,budget,milliseconds)
        if not JobValid(job) then return false,"changed",0 end
        local clock=type(options.now)=="function" and options.now or GetTime
        local start=type(clock)=="function" and clock() or nil;local used=0
        if not job.publishPhase then BeginPublish(job) end
        while not job.published and not job.error and not job.restart and used<budget do
            StepPublish(job);used=used+1;job.units=job.units+1
            if start and used>=8 and clock()-start>=(milliseconds or 0.002) then break end
        end
        if job.restart then return false,"changed",used end
        if job.error then return false,job.error,used end
        return job.published and true or nil,nil,used
    end

    function api.GetProjectionWork(id)
        local job=jobs[Canonical(id)]
        return job and {phase=job.publishPhase or job.phase,units=job.units,pending=true} or nil
    end
    function api.BeginProjection(id)
        id=Canonical(id)
        if not jobs[id] then
            local job,reason=NewBuild(id);if not job then return false,reason end
            jobs[id]=job;if not state.dirty[id] then state.pendingList=nil end;state.dirty[id]=true
        end
        if options.wake then options.wake() end
        return true,"pending"
    end
    function api.BeginSavedSnapshot(id,onComplete)
        if type(onComplete)~="function" then return false,"A completion callback is required." end
        id=Canonical(id)
        if snapshotRequests[id] then return false,"This snapshot is already being prepared." end
        snapshotRequests[id]={callback=onComplete};jobs[id]=nil
        local value=prepared[id];local attendance=api.GetPreparedProjection(id)
        if attendance and value.snapshot then
            local job=NewBuild(id);job.attendance=value.attendance;job.statistic=value.statistic;job.snapshot=value.snapshot;job.conflicts=state.conflictCache and state.conflictCache[id] or {};job.complete=true;job.snapshotOnly=true
            jobs[id]=job;state.pendingList=nil;state.dirty[id]=true;if options.wake then options.wake() end;return true,"pending"
        end
        local ok,reason=api.BeginProjection(id)
        if not ok then snapshotRequests[id]=nil;return false,reason end
        return true,"pending"
    end
    function api.GetPreparedProjection(id)
        id=Canonical(id);local value=prepared[id];local raid=Raid(id)
        if value and raid and value.source==raid.records and (raid.stateRevision~=nil and value.stateRevision==raid.stateRevision
            or raid.stateRevision==nil and value.count==table.getn(raid.operationIds or {})) then return value.attendance,value.statistic end
        return nil,"Raid data is being prepared."
    end
    local function FailPreparation(id,reason)
        local recovery,request=recoveries[id],snapshotRequests[id]
        recoveries[id]=nil;snapshotRequests[id]=nil
        if recovery and recovery.callback then recovery.callback(false,reason,id) end
        if request then request.callback(nil,reason,id) end
    end
    function api.Flush(limit,onlyRaid,workBudget,timeBudget)
        local used,units=0,0;local budget=math.max(1,math.min(8192,math.floor(tonumber(workBudget or options.projectionWorkBudget) or 512)))
        local clock=type(options.now)=="function" and options.now or GetTime
        local started=type(clock)=="function" and clock() or nil;local duration=tonumber(timeBudget) or 0.002
        local deadline=started and started+duration
        local active=not onlyRaid and db.raidAttendance and db.raidAttendance.syncRaidId
        if J.HasReconcileWork and J.HasReconcileWork(db) then
            local completed;units,completed=J.StepReconcile(db,math.min(128,budget),onlyRaid or active);units=units or 0
            local reindex=false
            for _,id in ipairs(completed or {}) do if state.aliasPending and state.aliasPending[id] then state.aliasPending[id]=nil;state.aliasInputs[id]=nil;reindex=true end end
            if reindex then ReindexAndQueue() end
        end
        if not onlyRaid and not state.pendingList then state.pendingList=Keys(state.dirty) end
        local pending=onlyRaid and {Canonical(onlyRaid)} or state.pendingList
        if active and state.dirty[active] then
            for index,id in ipairs(pending) do if id==active then table.remove(pending,index);table.insert(pending,1,id);break end end
        end
        for _,id in ipairs(pending) do
            if used>=(limit or 1) or units>=budget or units>=8 and deadline and clock()>=deadline then break end
            if Canonical(id)~=id then state.pendingList=nil;state.dirty[id]=nil;jobs[id]=nil
            elseif CatchingUp(id) then state.pendingList=nil;state.dirty[id]=nil;state.deferred[id]=true;jobs[id]=nil
            elseif Raider.Services.RaidConflict.IsReconciling and Raider.Services.RaidConflict.IsReconciling(db.raidJournal,id) then
                -- Current record heads are still being reconciled offscreen.
            else
                local job=jobs[id]
                if job and not JobValid(job) then jobs[id]=nil;job=nil end
                local affected=state.dirtyNames[id]
                if not job then
                    local names=affected or {};local incremental,kind,cost
                    if budget-units>=12 then incremental,kind,cost=PatchLootProjection(id,names,math.min(32,math.floor((budget-units-4)/8))) end
                    if incremental then
                        units=units+(cost or 0)
                        state.pendingList=nil;state.dirty[id]=nil;state.dirtyNames[id]=nil
                        if options.onChanged then options.onChanged(id,names,kind) end
                    else
                        local reason;job,reason=NewBuild(id)
                        if job then job.affected=affected or nil;jobs[id]=job
                        else state.waiting[id]=reason;state.pendingList=nil;state.dirty[id]=nil;FailPreparation(id,reason) end
                    end
                end
                if job then
                    used=used+1
                    local done,reason,count
                    if not job.complete then done,reason,count=AdvanceBuild(job,budget-units,deadline and math.max(0,deadline-clock()) or duration);units=units+(count or 0) end
                    if job.complete and units<budget and (not deadline or clock()<deadline) then done,reason,count=AdvancePublish(job,budget-units,deadline and math.max(0,deadline-clock()) or duration);units=units+(count or 0) end
                    if reason=="changed" then jobs[id]=nil
                    elseif reason then state.waiting[id]=reason;jobs[id]=nil;state.pendingList=nil;state.dirty[id]=nil;FailPreparation(id,reason)
                    elseif job.published and jobs[id]==job then
                        jobs[id]=nil
                        if (state.projectionEpoch and state.projectionEpoch[id] or 0)==job.epoch then state.pendingList=nil;state.dirty[id]=nil;state.dirtyNames[id]=nil end
                    end
                else used=used+1 end
            end
        end
        state.lastProjectionUnits=units
        return used,units
    end
    function api.FlushSync(limit,onlyRaid)
        local count=0;local pending=onlyRaid and {Canonical(onlyRaid)} or Keys(state.dirty)
        local active=not onlyRaid and db.raidAttendance and db.raidAttendance.syncRaidId
        if active and state.dirty[active] then for index,id in ipairs(pending) do if id==active then table.remove(pending,index);table.insert(pending,1,id);break end end end
        for _,id in ipairs(pending) do
            if count>=(limit or 512) then break end
            repeat api.Flush(1,id,8192,60) until not state.dirty[id]
            count=count+1
        end
        return count
    end
    function api.HasWork() return next(state.dirty)~=nil or J.HasReconcileWork and J.HasReconcileWork(db) or false end
    function api.OnStateSnapshotApplied(id,source)
        state.receivedSinceLoad=true;state.receivedRaids=state.receivedRaids or {};state.receivedRaids[id]=true
        state.changedRaids[id]=true;state.latestOperations[id]=nil
        if source then api.LogSync("Received current raid "..tostring((Record(id,"raid:metadata") or {}).id or id).." from "..tostring(source)..".") end
        state.deletedSessions[id]=nil;state.raidInfo[id]=nil;prepared[id]=nil;jobs[id]=nil;state.aliasInputs[id]=nil
        ReindexAndQueue();Queue(id);if options.wake then options.wake() end
    end
    function api.RecoverSync(id,viewEnded)
        local allowed,reason=Authorized();if not allowed then return false,reason end
        id=Canonical(id)
        if api.IsSessionDeleted(id) then return false,"This active session was deleted. Load its saved snapshot to start a new session." end
        local active=db.raidAttendance
        -- Physical receipts cannot be replayed. Preserve their local fallback
        -- until Save has successfully included them in the journal projection.
        local localFacts=active and active.syncLocalAuditFailure
        for _,members in ipairs({active and active.members or {},active and active.departedMembers or {}}) do
            for _,member in ipairs(members) do
                if member.entitlementAuditFailure then localFacts=true end
                for _,loot in ipairs(member.loot or {}) do if loot.auditFailure then localFacts=true end end
            end
        end
        if localFacts then return false,"Save the current raid successfully before recovering a session. Confirmed loot or loot-right changes are still recorded only locally." end
        if active and active.syncRaidId and Canonical(active.syncRaidId)~=id then return false,"Save or end your current session before recovering another raid." end
        local attendance,failure=Build(id);if not attendance then return false,failure end
        if CatchingUp(id) then attendance.syncRecoveryNotice="Recovered partial agreed data. Synchronization is incomplete; later updates may change this session." end
        if Record(id,"raid:lifecycle")=="ended" and not viewEnded then return false,"This raid was explicitly ended. Its history is still available." end
        if options.restore then
            local ok,message=options.restore(attendance);if ok==false then return false,message end
        else db.raidAttendance=attendance end
        db.syncJoinedRaidId=id
        if state.transport and state.transport.NotifyChanged then state.transport:NotifyChanged() end
        state.revision=state.revision+1
        return true
    end
    CompleteRecovery=function(id,request,attendance,localFacts)
        local allowed,reason=Authorized()
        if not allowed then return false,reason end
        local active=db.raidAttendance
        if localFacts or active and active.syncLocalAuditFailure then return false,"Save the current raid successfully before recovering a session. Confirmed loot or loot-right changes are still recorded only locally." end
        if active and active.syncRaidId and Canonical(active.syncRaidId)~=id then return false,"Save or end your current session before recovering another raid." end
        if api.IsSessionDeleted(id) then return false,"This active session was deleted. Load its saved snapshot to start a new session." end
        if Raw({records=Raid(id).records},"raid:lifecycle")=="ended" and not request.viewEnded then return false,"This raid was explicitly ended. Its history is still available." end
        if CatchingUp(id) then attendance.syncRecoveryNotice="Recovered partial agreed data. Synchronization is incomplete; later updates may change this session." end
        if options.restore then local ok,message=options.restore(attendance);if ok==false then return false,message end
        else db.raidAttendance=attendance end
        db.syncJoinedRaidId=id;state.revision=state.revision+1
        if state.transport and state.transport.NotifyChanged then state.transport:NotifyChanged() end
        return true
    end
    function api.CancelRecovery(id)
        local function Cancel(key)
            recoveries[key]=nil;snapshotRequests[key]=nil
            local job=jobs[key]
            if job and job.recoveryRequest then job.recoveryRequest.cancelled=true end
            if job and job.snapshotRequest then job.snapshotRequest.cancelled=true end
            if job and (job.recoveryOnly or job.snapshotOnly) and JobValid(job) then
                jobs[key]=nil;state.dirty[key]=nil;state.dirtyNames[key]=nil;state.pendingList=nil
            end
        end
        if id then Cancel(Canonical(id))
        else
            for key in pairs(recoveries) do Cancel(key) end
            for key in pairs(snapshotRequests) do Cancel(key) end
            for key,job in pairs(jobs) do if job.recoveryRequest or job.snapshotRequest then Cancel(key) end end
        end
        return true
    end
    function api.BeginRecover(id,viewEnded,onComplete)
        local allowed,reason=Authorized();if not allowed then return false,reason end
        id=Canonical(id)
        if api.IsSessionDeleted(id) then return false,"This active session was deleted. Load its saved snapshot to start a new session." end
        local active=db.raidAttendance
        if active and active.syncRaidId and Canonical(active.syncRaidId)~=id then return false,"Save or end your current session before recovering another raid." end
        if recoveries[id] then return false,"This raid is already being prepared." end
        recoveries[id]={viewEnded=viewEnded,callback=onComplete}
        local value=prepared[id];local attendance=api.GetPreparedProjection(id)
        if attendance then
            local job=NewBuild(id);job.attendance=value.attendance;job.statistic=value.statistic;job.snapshot=value.snapshot;job.conflicts=state.conflictCache and state.conflictCache[id] or {};job.complete=true;job.recoveryOnly=true
            jobs[id]=job;state.pendingList=nil;state.dirty[id]=true;if options.wake then options.wake() end;return true,"pending"
        end
        jobs[id]=nil;local ok,message=api.BeginProjection(id)
        if not ok then recoveries[id]=nil;return false,message end
        return true,"pending"
    end
    function api.Recover(id,viewEnded)
        local count=0
        for key in pairs(Raid(Canonical(id)) and Raid(Canonical(id)).records or {}) do count=count+1;if count>64 then return api.BeginRecover(id,viewEnded) end end
        return api.RecoverSync(id,viewEnded)
    end
    function api.Reopen(id,expected)
        if api.IsSessionDeleted(id) then return false,"A deleted session cannot be reopened. Load its saved snapshot to start a new session." end
        local current=Record(Canonical(id),"raid:lifecycle")
        if current~="ended" then return false,"This session is no longer ended. Refresh and try again." end
        local _,record=Record(Canonical(id),"raid:lifecycle")
        if expected and record.revision~=expected then return false,"Session status changed. Review it again." end
        local ok,reason=Commit(Canonical(id),"raid.reopen",{{key="raid:lifecycle",value="active"}},{subject="Reopened raid session"})
        if ok then api.LogSync("Reopened the raid session for all officers.") end
        return ok,reason
    end
    function api.GetStatus(id)
        local transport=state.transport and state.transport.GetStatus and state.transport:GetStatus(id) or {}
        local catchingUp=id and api.IsRaidSyncEnabled(id) and CatchingUp(id) or false
        if not id then
            for pendingId in pairs(db.raidSyncProjectionPending or {}) do
                if api.IsRaidSyncEnabled(pendingId) then catchingUp=true;break end
            end
        end
        local waitingForSource=catchingUp and (not state.transport or transport.availableCount==0)
            and not transport.paused and not (state.transport and state.transport.HasWork and state.transport:HasWork())
        local conflicts=id and table.getn(state.conflictCache and state.conflictCache[Canonical(id)] or publishedConflicts[Canonical(id)] or {}) or 0
        local blocked=id and state.aliasBlocked[Canonical(id)]
        local message=blocked and "Overlapping raid recordings: CSR is withheld until their identities are resolved." or id and state.waiting[Canonical(id)] or transport.message or "Waiting for another officer."
        local recordingGap
        if id and options.recorderAvailable and not api.IsSessionDeleted(id) and Record(Canonical(id),"raid:lifecycle")~="ended" then
            local found=false
            local raid=Raid(Canonical(id))
            for key in pairs(raid and raid.records or {}) do
                if string.find(key,"^recorder:") then
                    local value=Record(Canonical(id),key)
                    if value and value.state=="active" and options.recorderAvailable(value.name,id,transport.peers or {}) then found=true;break end
                end
            end
            recordingGap=not found
            if recordingGap and not blocked and not transport.lastError then message="Nobody is recording new raid events. Use Start Live Tracking to record on this character." end
        end
        local active=db.raidAttendance
        local localFailure=active and id and Canonical(active.syncRaidId)==Canonical(id) and active.syncLocalAuditFailure
        local lifecycle=id and (api.IsSessionDeleted(id) and "deleted" or Record(Canonical(id),"raid:lifecycle"))
        if catchingUp and id then
            local visible=state.catalogEntries[id]
            lifecycle=visible and visible.state or nil
            if active and active.syncRaidId==id then lifecycle=active.syncEnded and "ended" or "active" end
        end
        local metadata=id and Record(Canonical(id),"raid:metadata")
        local lifecycleRevision,endedBy,savedAndEnded
        if lifecycle=="ended" and not catchingUp then
            local _,record=Record(Canonical(id),"raid:lifecycle")
            local operation=record and record.revision and Operation(record.revision)
            lifecycleRevision=record and record.revision
            endedBy=operation and operation.author
            savedAndEnded=operation and operation.kind=="raid.save" and operation.detail and operation.detail.endSession==true or false
            if not blocked and not transport.lastError then
                message=tostring(endedBy or "An officer").." ended this raid. Updates still synchronize. Reopen it to continue recording."
            end
        end
        if lifecycle=="deleted" then message="The active session was deleted. Its saved snapshot is preserved." end
        if catchingUp then message="Receiving the remaining raid history. Previously available data is unchanged until this raid is complete." end
        if waitingForSource then message="Synchronization is incomplete. Waiting for another officer to resume; previously available data is unchanged." end
        if localFailure then message="Needs attention: a confirmed loot change is stored only locally. Save the raid to retry synchronization. "..tostring(localFailure) end
        local syncStatus=(transport.hasError or transport.lastError and not transport.interrupted) and "Sync error! Send log" or (transport.interrupted or waitingForSource) and "Sync interrupted" or (catchingUp or (transport.pending or 0)>0) and "Syncing…"
            or (id and state.receivedRaids and state.receivedRaids[Canonical(id)] or not id and state.receivedSinceLoad) and "New data received. Please reload!" or "Up to date"
        if id and not api.IsRaidSyncEnabled(id) then syncStatus="Sync off" end
        return {syncStatus=syncStatus,dataRevision=state.revision,revision=state.revision+(transport.revision or 0),localOnly=transport.localOnly~=false,pending=transport.pending or 0,catchingUp=catchingUp or nil,
            conflicts=conflicts,compatible=transport.compatible~=false,peers=type(transport.peers)=="table" and transport.peers or {},
            raidName=metadata and metadata.id,retryAvailable=transport.interrupted or waitingForSource or transport.lastError~=nil,lifecycle=lifecycle,lifecycleRevision=lifecycleRevision,
            endedBy=endedBy,savedAndEnded=savedAndEnded,recordingGap=recordingGap,csrWithheld=blocked and true or false,needsAttention=localFailure and true or false,message=message}
    end
    CatalogEntry=function(id)
            if Canonical(id)==id then
                local metadata,record=Record(id,"raid:metadata")
                local lifecycle=Record(id,"raid:lifecycle")
                local saved=Record(id,"saved:snapshot")
                if metadata and not api.IsSessionDeleted(id) and (lifecycle=="active" or lifecycle=="saved" or saved==true) then
                    local operation=record.revision and J.GetOperation(db,record.revision)
                    local lifecycle,lifecycleRecord=Record(id,"raid:lifecycle");lifecycle=lifecycle or "active"
                    local memberCount=0
                    for key,value in pairs(Raid(id).records or {}) do if string.find(key,"^member:") and not value.deleted then memberCount=memberCount+1 end end
                    local limits={["Molten Core"]=40,["Blackwing Lair"]=40,["Onyxia's Lair"]=40,["Zul'Gurub"]=20,["Karazhan10"]=10,["Lower Karazhan Halls"]=10}
                    return {createdAt=metadata.startedAt,memberCount=memberCount,memberLimit=limits[metadata.raidName],id=id,name=metadata.id,raidType=metadata.raidName,state=lifecycle,author=operation and operation.author,
                        updatedAt=operation and operation.timestamp or metadata.startedAt or 0,conflicts=table.getn(state.conflictCache and state.conflictCache[id] or publishedConflicts[id] or {}),lifecycleRevision=lifecycleRecord and lifecycleRecord.revision,recoverable=true}
                end
            end
    end
    local function PreviousCatalogEntry(id)
        if state.catalogEntries[id] then return state.catalogEntries[id] end
        local entry=db.raidAttendance and db.raidAttendance.syncRaidId==id and db.raidAttendance
        if not entry then
            for _,history in ipairs({db.softReserveHistory or {},db.raidStatistics or {}}) do
                for _,saved in pairs(history.raids or {}) do if saved.syncRaidId==id then entry=saved;break end end
                if entry then break end
            end
        end
        if not entry then return nil end
        return {id=id,name=entry.snapshotId or entry.id,raidType=entry.raidName,state=(entry.endedAt or entry.syncEnded) and "ended" or "active",
            createdAt=entry.sessionStartedAt or entry.startedAt,updatedAt=entry.modifiedAt or entry.savedAt or entry.createdAt or 0,
            memberCount=table.getn(entry.members or {})+table.getn(entry.departedMembers or {}),conflicts=0,recoverable=true}
    end
    local function RaidList()
        if state.catalog then return state.catalog end
        local list={};local journal=J.Ensure(db)
        for id in pairs(journal.raids) do
            local entry
            if CatchingUp(id) then entry=PreviousCatalogEntry(id) else entry=CatalogEntry(id) end
            state.catalogEntries[id]=entry
            if entry then table.insert(list,entry) end
        end
        table.sort(list,function(a,b)if a.updatedAt==b.updatedAt then return a.id<b.id end return a.updatedAt>b.updatedAt end)
        state.catalog=list;return list
    end
    function api.ListRaids(offset,limit)
        return Page(RaidList(),offset,limit)
    end
    function api.ListActiveRaids(offset,limit)
        local list={};for _,entry in ipairs(RaidList()) do if entry.state~="ended" then table.insert(list,entry) end end
        return Page(list,offset,limit)
    end
    function api.ListMergeCandidates(id,offset,limit)
        local list,result=RaidList(),{};id=Canonical(id)
        local metadata=Record(id,"raid:metadata") or {}
        local members=Raid(id) and Raid(id).records or {}
        for _,entry in ipairs(list) do
            if entry.id~=id and entry.raidType==metadata.raidName then
                local candidate=Copy(entry);candidate.overlap=0
                for key in pairs(Raid(entry.id).records) do
                    if string.find(key,"^member:") and members[key] then candidate.overlap=candidate.overlap+1 end
                end
                local other=Record(entry.id,"raid:metadata")
                candidate.timeDistance=math.abs((tonumber(metadata.startedAt) or 0)-(tonumber(other.startedAt) or 0))
                table.insert(result,candidate)
            end
        end
        for _,source in ipairs(state.aliasSources[id] or {}) do
            local meta=Record(source,"raid:metadata")
            if meta then table.insert(result,{id=source,name=meta.id,raidType=meta.raidName,state="merged",conflicts=1,recoverable=false,overlap=1000000,timeDistance=0}) end
        end
        table.sort(result,function(a,b)
            if a.overlap~=b.overlap then return a.overlap>b.overlap end
            if a.timeDistance~=b.timeDistance then return a.timeDistance<b.timeDistance end
            return a.id<b.id
        end)
        return Page(result,offset,limit)
    end

    local function MergePlan(target,source)
        target=Canonical(target)
        if api.IsSessionDeleted(target) or api.IsSessionDeleted(source) then return nil,"Deleted active sessions cannot be merged. Load a saved snapshot as a new session first." end
        if state.aliasBlocked[target] or state.aliasBlocked[source] then return nil,"Resolve the overlapping recording identities in Conflicts before comparing another merge." end
        if target==source or not Raid(target) or not Raid(source) then return nil,"Select two distinct known raid recordings." end
        local targetMeta=Record(target,"raid:metadata");local sourceMeta=Record(source,"raid:metadata")
        if not targetMeta or not sourceMeta then return nil,"Wait for both raid recordings to finish synchronizing." end
        local _,sourceConflicts=J.GetConflicts(db,source,0,1)
        if sourceConflicts>0 then return nil,"Resolve source recording conflicts before merging it." end
        local previous=Record(target,"merge:"..source)
        local targetRecords,sourceRecords=AllRecords(target),AllRecords(source)
        local plan={target=target,source=source,rows={},automatic={},owners={},mapping=Copy(previous and previous.mapping or {}),
            token={target=RevisionToken(target),source=RevisionToken(source)}}
        for _,sourceKey in ipairs(Keys(sourceRecords)) do
            local incoming=sourceRecords[sourceKey]
            local known=previous and previous.token and previous.token.heads and previous.token.heads[sourceKey]
            if not string.find(sourceKey,"^merge:") and not string.find(sourceKey,"^recorder:") and sourceKey~="raid:lifecycle" and sourceKey~="raid:alias-decision" and sourceKey~="raid:seed"
                and not J.Equal(known,plan.token.source.heads[sourceKey]) then
                local key=plan.mapping[sourceKey] or sourceKey
                local current=targetRecords[key]
                local same=current and current.deleted==incoming.deleted and J.Equal(current.value,incoming.value)
                if not same and not (not current and incoming.deleted) then
                    local duplicate
                    if string.find(sourceKey,"^loot:") and not current and not incoming.deleted then
                        for _,candidate in ipairs(Keys(targetRecords)) do
                            local other=targetRecords[candidate]
                            if string.find(candidate,"^loot:") and not other.deleted and other.value
                                and Lower(other.value.item)==Lower(incoming.value.item) and Lower(other.value.recipient)==Lower(incoming.value.recipient) then duplicate=candidate;break end
                        end
                    end
                    if current or duplicate then
                        table.insert(plan.rows,{id=sourceKey,key=key,label=duplicate and "Same drop or a separate allocation?" or sourceKey,
                            sourceValue=Copy(incoming.value),targetValue=Copy(current and current.value or duplicate and targetRecords[duplicate].value),
                            sourceRevision=incoming.revision,targetRevision=current and current.revision or duplicate and targetRecords[duplicate].revision,
                            sourceDeleted=incoming.deleted,targetDeleted=current and current.deleted,duplicate=duplicate,
                            choices=duplicate and {"separate","duplicate"} or {"target","source"}})
                    else table.insert(plan.automatic,{key=key,value=Copy(incoming.value),deleted=incoming.deleted});plan.owners[key]=incoming.revision end
                end
            end
        end
        return plan
    end
    function api.CompareRaids(target,source,offset,limit)
        local plan,reason=MergePlan(target,source);if not plan then return nil,reason end
        local rows,total=Page(plan.rows,offset,limit)
        return {rows=rows,total=total,token=plan.token}
    end
    local function SelectionFingerprint(id,changes)
        local selected={}
        local function Include(key) return key~="raid:alias-decision" and not string.find(key,"^merge:") and not string.find(key,"^recorder:") end
        for key,record in pairs(AllRecords(id)) do if Include(key) then selected[key]={value=record.value,deleted=record.deleted} end end
        for _,change in ipairs(changes) do if Include(change.key) then selected[change.key]={value=change.value,deleted=change.deleted} end end
        return J.Fingerprint(selected)
    end
    function api.MergeRaids(target,source,decisions)
        if api.IsRaidSyncEnabled(target)~=api.IsRaidSyncEnabled(source) then return false,"Both raids must use the same synchronization setting before merging." end
        local allowed,reason=Authorized();if not allowed then return false,reason end
        local plan,failure=MergePlan(target,source);if not plan then return false,failure end
        if type(decisions)~="table" or not J.Equal(decisions.token,plan.token) then return false,"The recordings changed. Compare them again before merging." end
        local changes=plan.automatic
        for _,row in ipairs(plan.rows) do
            local choice=decisions.choices and decisions.choices[row.id]
            if choice~=row.choices[1] and choice~=row.choices[2] then return false,"Choose an outcome for every difference before merging." end
            if choice=="source" or choice=="separate" then
                local value=Copy(row.sourceValue)
                if row.key=="raid:metadata" and value and row.targetValue then
                    value.startedAt=math.min(tonumber(value.startedAt) or 0,tonumber(row.targetValue.startedAt) or 0)
                end
                table.insert(changes,{key=row.key,value=value,deleted=row.sourceDeleted})
                plan.owners[row.key]=row.sourceRevision
                plan.mapping[row.id]=row.key
            elseif choice=="duplicate" then plan.mapping[row.id]=row.duplicate
            else plan.mapping[row.id]=row.key end
        end
        local originalCount=table.getn(changes)
        for index=1,originalCount do
            local change=changes[index]
            if not change.deleted and string.find(change.key,"saved:member:") and type(change.value)=="table" and change.value.contentVersion==2 then
                local value,reason=Raider.Services.RaidAudit.PinSavedMember(db,change.value,plan.owners[change.key],plan.target,changes)
                if not value then return false,reason end;change.value=value
            end
        end
        local decision=state.aliasDecisions[plan.target]
        if decision then
            decision=Copy(decision);decision.observed[source]=J.Fingerprint(plan.token.source)
            decision.selectionFingerprint=SelectionFingerprint(plan.target,changes)
            table.insert(changes,{key="raid:alias-decision",value=decision})
        else table.insert(changes,{key="merge:"..source,value={source=source,token=plan.token.source,mapping=plan.mapping}}) end
        local ok,operation=Commit(plan.target,"raid.merge",changes,{subject=Record(source,"raid:metadata").id})
        if ok then ReindexAliases();Queue(plan.target);api.Flush(1) end
        return ok,not ok and operation or nil
    end
    local function AliasNativeConflict(group)
        if not group.decisionConflict then return nil end
        local offset,total=0,0
        repeat
            local entries,count=J.GetConflicts(db,group.id,offset,50);total=count or 0
            for _,entry in ipairs(entries or {}) do for _,key in ipairs(entry.keys) do if key=="raid:alias-decision" then return entry.id end end end
            offset=offset+50
        until offset>=total
    end
    local function AliasPlan(group)
        if state.aliasPlans[group.id] then return state.aliasPlans[group.id] end
        local plan={group=group,token={claims=Copy(group.claims),records={}},all={},rows={}}
        local count=0
        for _,member in ipairs(group.members) do
            if not Raid(member) or not Record(member,"raid:metadata") then return nil,"Wait for every overlapping recording to finish synchronizing." end
            local _,conflicts=J.GetConflicts(db,member,0,1)
            if conflicts>0 then return nil,"Resolve record conflicts in the overlapping recordings before deciding their shared identity." end
            plan.token.records[member]=RevisionToken(member)
            local metadata=Record(member,"raid:metadata")
            for key,record in pairs(AllRecords(member)) do
                if record.pendingCheckpoint then return nil,"Wait for checkpoint data before resolving these recording identities." end
                if key~="raid:alias-decision" and not string.find(key,"^merge:") and not string.find(key,"^recorder:") then
                    local variants=plan.all[key]
                    if not variants then variants={};plan.all[key]=variants;count=count+1 end
                    if count>510 then return nil,"This identity comparison exceeds the atomic record limit. Resolve smaller recording groups first." end
                    local same=false
                    for _,variant in ipairs(variants) do if variant.deleted==record.deleted and J.Equal(variant.value,record.value) then same=true;break end end
                    if not same then table.insert(variants,{revision=member,ownerRevision=record.revision,author="Recording: "..metadata.id,timestamp=metadata.startedAt or 0,value=record.value,deleted=record.deleted}) end
                end
            end
        end
        local awards={}
        for _,key in ipairs(Keys(plan.all)) do
            local variants=plan.all[key]
            if table.getn(variants)>1 then table.insert(plan.rows,{key=key,base=J.GetRecord(db,group.id,key),variants=variants}) end
            local first=variants[1]
            if string.find(key,"^loot:") and not first.deleted and first.value then
                local decision=plan.all["allocation:"..string.sub(key,6)]
                if not (decision and table.getn(decision)==1 and decision[1].value and (decision[1].value.separate or decision[1].value.duplicateOf)) then
                    local signature=Lower(first.value.recipient).."|"..Lower(first.value.item)
                    awards[signature]=awards[signature] or {};table.insert(awards[signature],{key=key,value=first.value})
                end
            end
        end
        for _,signature in ipairs(Keys(awards)) do
            local groupAwards=awards[signature];local first=groupAwards[1]
            for position=2,table.getn(groupAwards) do
                local candidate=groupAwards[position]
                table.insert(plan.rows,{key="alias-award:"..candidate.key,keep=first.key,duplicate=candidate.key,base={value=first.value},variants={
                    {revision="separate",author="Separate allocations",timestamp=0,value={decision="Separate awards",keep=first.value,other=candidate.value}},
                    {revision="duplicate",author="Same physical allocation",timestamp=0,value={decision="Same award",keep=first.value,other=candidate.value}},
                }})
            end
        end
        if table.getn(plan.rows)==0 then
            table.insert(plan.rows,{key="alias-confirm",confirm=true,variants={{revision="confirm",author="Confirm one shared recording",timestamp=0,value={recordings=Copy(group.members)}}}})
        end
        state.aliasPlans[group.id]=plan;return plan
    end
    local function ResolveAlias(group,choices,expected)
        local plan,reason=AliasPlan(group);if not plan then return false,reason end
        if not J.Equal(expected,plan.token) then return false,"The overlapping recordings changed. Review their identities again." end
        local selected,owners={},{}
        for key,variants in pairs(plan.all) do selected[key]={value=Copy(variants[1].value),deleted=variants[1].deleted};owners[key]=variants[1].ownerRevision end
        local duplicateChoices={}
        for _,row in ipairs(plan.rows) do
            local choice=choices and choices[row.key];if not choice then return false,"Choose an outcome for every identity difference." end
            local value,deleted,owner,found
            for _,variant in ipairs(row.variants) do if choice.revision==variant.revision then value,deleted,owner,found=variant.value,variant.deleted,variant.ownerRevision,true;break end end
            if row.duplicate then
                if not found then return false,"Choose the same physical award or separate awards." end
                if choice.revision=="duplicate" then table.insert(duplicateChoices,row) end
            elseif row.confirm then if not found then return false,"Confirm the shared recording identity." end
            else
                if not found and choice.value and (string.find(row.key,"^sr:") or string.find(row.key,"^loot:")) then value,deleted,found=choice.value,choice.deleted,true end
                if not found then return false,"Choose an available recording variant." end
                if string.find(row.key,"^sr:") and value and table.getn(value.items or {})>1 then return false,"A corrected SR may contain only one item." end
                selected[row.key]={value=Copy(value),deleted=deleted}
                owners[row.key]=owner
            end
        end
        for _,row in ipairs(duplicateChoices) do
            local first,candidate=selected[row.keep],selected[row.duplicate]
            if not first or not candidate or first.deleted or candidate.deleted or Lower(first.value.item)~=Lower(candidate.value.item)
                or Lower(first.value.recipient)~=Lower(candidate.value.recipient) then return false,"These chosen allocations differ. Keep them as separate awards." end
            selected[row.duplicate]={deleted=true}
        end
        local changes={}
        for _,key in ipairs(Keys(selected)) do local value=selected[key];table.insert(changes,{key=key,value=value.value,deleted=value.deleted}) end
        local originalCount=table.getn(changes)
        for index=1,originalCount do
            local change=changes[index]
            if not change.deleted and string.find(change.key,"saved:member:") and type(change.value)=="table" and change.value.contentVersion==2 then
                local value,reason=Raider.Services.RaidAudit.PinSavedMember(db,change.value,owners[change.key],group.id,changes)
                if not value then return false,reason end;change.value=value
            end
        end
        for _,change in ipairs(changes) do selected[change.key]={value=change.value,deleted=change.deleted} end
        local decision={members=Copy(group.members),claims=Copy(group.claims),observed={},selectionFingerprint=J.Fingerprint(selected)}
        for _,member in ipairs(group.members) do if member~=group.id then decision.observed[member]=J.Fingerprint(plan.token.records[member]) end end
        table.insert(changes,{key="raid:alias-decision",value=decision})
        local valid,failure=Replica.ValidateOperation({changes=changes});if not valid then return false,failure end
        local ok,operation=Commit(group.id,"raid.alias.resolve",changes,{subject="Shared recording identity"})
        if ok then api.Flush(1) end
        return ok,not ok and operation or nil
    end
    function api.GetConflict(id,conflictId,recordIndex,variantIndex)
        id=Canonical(id);recordIndex=math.max(1,tonumber(recordIndex) or 1);variantIndex=math.max(1,tonumber(variantIndex) or 1)
        if string.find(conflictId or "","^alias:") then
            local group=state.aliasGroups[string.sub(conflictId,7)]
            if not group or state.aliasBlocked[id]~=group then return nil,"This identity comparison is no longer pending." end
            local native=AliasNativeConflict(group)
            if native then
                local detail=J.GetConflictRecord(db,group.id,native,recordIndex,variantIndex)
                detail.id=conflictId;detail.heads={coordinator=group.id,conflictId=native,heads=detail.heads};return detail
            end
            local plan,reason=AliasPlan(group);if not plan then return nil,reason end
            local row=plan.rows[recordIndex]
            return {id=conflictId,heads=Copy(plan.token),recordCount=table.getn(plan.rows),record=row and {
                key=row.key,base=Copy(row.base),variant=Copy(row.variants[variantIndex]),variantCount=table.getn(row.variants)}}
        end
        if string.find(conflictId or "","^merge:") then
            local source=string.sub(conflictId,7);local plan,reason=MergePlan(id,source)
            if not plan then return nil,reason end
            local row=plan.rows[recordIndex]
            if not row then return nil,"Use Compare to acknowledge the newly received recording changes." end
            local choice=row.choices[math.min(2,variantIndex)]
            return {id=conflictId,heads=plan.token,recordCount=table.getn(plan.rows),record={key=row.id,base={value=row.targetValue},
                variant={revision=choice,author=choice,timestamp=0,value=(choice=="target" or choice=="duplicate") and row.targetValue or row.sourceValue},variantCount=2}}
        end
        if string.find(conflictId or "","^duplicate:") then
            for _,conflict in ipairs(Ambiguities(id)) do
                if conflict.id==conflictId then
                    local choice=variantIndex==1 and "separate" or "duplicate"
                    return {id=conflictId,heads=conflict.heads,recordCount=1,record={key="allocation:"..string.sub(conflict.second.key,6),
                        base={value=Copy(conflict.first.record.value)},variant={revision=choice,author=choice,timestamp=0,
                            value={decision=choice,first=Copy(conflict.first.record.value),second=Copy(conflict.second.record.value)}},variantCount=2}}
                end
            end
            return nil,"This allocation comparison is no longer pending."
        end
        if J.GetConflictRecord then return J.GetConflictRecord(db,id,conflictId,recordIndex,variantIndex) end
        local conflict=J.GetConflict(db,id,conflictId)
        if not conflict then return nil,"This conflict is no longer pending." end
        local record=conflict.records[recordIndex]
        if not record then return nil,"This conflict record is no longer available." end
        local variant=record.variants[variantIndex]
        return {id=conflict.id,heads=Copy(conflict.heads),recordCount=table.getn(conflict.records),record={key=record.key,
            base=Copy(record.base),variant=Copy(variant),variantCount=table.getn(record.variants)}}
    end
    function api.ResolveConflict(id,conflictId,choices,expectedHeads)
        local allowed,reason=Authorized();if not allowed then return false,reason end
        id=Canonical(id)
        if string.find(conflictId or "","^alias:") then
            local group=state.aliasGroups[string.sub(conflictId,7)]
            if not group or state.aliasBlocked[id]~=group then return false,"This identity comparison is no longer pending." end
            local native=AliasNativeConflict(group)
            if native then
                if type(expectedHeads)~="table" or expectedHeads.coordinator~=group.id or expectedHeads.conflictId~=native then return false,"The identity decisions changed. Review them again." end
                return api.ResolveConflict(group.id,native,choices,expectedHeads.heads)
            end
            return ResolveAlias(group,choices,expectedHeads)
        end
        if string.find(conflictId or "","^merge:") then
            local values={};for key,choice in pairs(choices or {}) do values[key]=choice.revision end
            return api.MergeRaids(id,string.sub(conflictId,7),{token=expectedHeads,choices=values})
        end
        if string.find(conflictId or "","^duplicate:") then
            for _,conflict in ipairs(Ambiguities(id)) do
                if conflict.id==conflictId then
                    if not J.Equal(expectedHeads,conflict.heads) then return false,"The allocation changed. Review it again." end
                    local key="allocation:"..string.sub(conflict.second.key,6);local choice=choices and choices[key] and choices[key].revision
                    if choice~="separate" and choice~="duplicate" then return false,"Choose separate allocations or the same drop." end
                    local ok,op=Commit(id,"loot.reconcile",{{key=key,value={duplicateOf=choice=="duplicate" and string.sub(conflict.first.key,6) or nil,
                        separate=choice=="separate",observed=conflict.heads}}},{subject="Allocation comparison"})
                    return ok,not ok and op or nil
                end
            end
            return false,"This allocation comparison is no longer pending."
        end
        local conflict=J.GetConflict(db,id,conflictId)
        if not conflict then return false,"This conflict is no longer pending." end
        local changes={}
        for _,record in ipairs(conflict.records) do
            local choice=choices and choices[record.key];if not choice then return false,"Choose a value for every affected record." end
            local value,deleted,owner=choice.value,choice.deleted,nil
            if choice.revision then
                local found
                for _,variant in ipairs(record.variants) do if variant.revision==choice.revision then value,deleted,owner,found=variant.value,variant.deleted,variant.revision,true;break end end
                if not found then return false,"The selected variant changed. Review the conflict again." end
            elseif string.find(record.key,"^sr:") then
                if type(value)~="table" or type(value.items)~="table" or table.getn(value.items)>1 then return false,"A corrected SR may contain only one item." end
            elseif not string.find(record.key,"^loot:") then return false,"Select an existing variant for this record." end
            if value and value.contentVersion==2 and string.find(record.key,"saved:member:") then
                local pinned,reason=Raider.Services.RaidAudit.PinSavedMember(db,value,owner)
                if not pinned then return false,reason end;value=pinned
            end
            table.insert(changes,{key=record.key,value=Copy(value),deleted=deleted})
        end
        for _,change in ipairs(changes) do
            if change.key=="raid:alias-decision" and change.value then change.value.selectionFingerprint=SelectionFingerprint(id,changes) end
        end
        local valid,failure=Replica.ValidateOperation({changes=changes});if not valid then return false,failure end
        local metadata=Record(id,"raid:metadata") or {}
        local detail={subject=metadata.id or id,raidName=metadata.id or id,count=table.getn(changes)}
        if table.getn(changes)==1 and string.find(changes[1].key,"^sr:") then
            local change=changes[1];local value=change.value or {}
            detail.conflictKind="sr";detail.player=value.name or string.sub(change.key,4)
            detail.item=not change.deleted and value.items and value.items[1] or nil
            detail.exception=not change.deleted and value.exception or false
        end
        local ok,operation=J.Resolve(db,id,conflictId,changes,detail,expectedHeads)
        if ok and operation then api.OnOperation(operation,"applied",true) end
        return ok,not ok and operation or nil
    end
    api._state=state;api._db=db;api._record=Record;api._records=AllRecords;api._canonical=Canonical
    api._token=RevisionToken;api._commit=Commit;api._conflicts=Conflicts;api._copy=Copy;api._page=Page;api._reindex=ReindexAliases
    ReindexAliases()
    RaidList()
    for id in pairs(J.Ensure(db).raids) do if Canonical(id)==id then Queue(id) end end
    return api
end
