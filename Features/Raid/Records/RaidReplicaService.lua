local Raider=BootyRaider
local Replica={policy=2}
Raider.Services.RaidReplica=Replica
local Operations=Raider.Services.RaidOperations
local PreserveRosterGuildRank=Raider.Services.Raid and Raider.Services.Raid.PreserveRosterGuildRank
Replica.ValidateOperation=Operations.ValidateOperation
Replica.ValidateCheckpoint=Operations.ValidateCheckpoint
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

function Replica.Create(options)
    options=options or {}
    local J=Raider.Services.RaidJournal
    local db=options.db or Raider.Database.Ensure()
    if options.deferReconciliation and J.SetDeferredReconciliation then J.SetDeferredReconciliation(db,true) end
    local state={revision=0,dirty={},deferred={},receivedCounts={},receivedSources={},catalogEntries={},dirtyNames={},aliases={},aliasSources={},mergeConflicts={},metadata={},transport=nil,projected={},waiting={}}
    local api={}
    local jobs,prepared,recoveries,snapshotRequests={},{},{},{}
    local CompleteRecovery, reconciliationWaiter
    local CatalogEntry
    local publishedConflicts={}
    local partialCounts,historyGaps={},{}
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
    local syncLogGroups=setmetatable({}, {__mode="k"})
    local function PushSyncLog(message,timestamp)
        local row={timestamp=timestamp,message=message}
        table.insert(syncLog,1,row);if table.getn(syncLog)>100 then table.remove(syncLog) end
        state.revision=state.revision+1
        return row
    end
    function api.LogSync(message)
        if syncLog[1] and syncLog[1].message==message then return end
        return PushSyncLog(message,time())
    end
    function api.LogSyncProgress(message,previous)
        if previous then
            for index,row in ipairs(syncLog) do
                if row==previous then
                    if row.message==message then return row end
                    row.message=message;row.timestamp=time()
                    if index>1 then table.remove(syncLog,index);table.insert(syncLog,1,row) end
                    state.revision=state.revision+1
                    return row
                end
            end
        end
        return PushSyncLog(message,time())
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
    local function SyncLabel(value)
        if type(value)~="string" then return nil end
        local text=string.gsub(value,"[%c|]"," ")
        if string.find(text,"%S") then return text end
    end
    local function FindSyncRaidName(id,includeHistory)
        local metadata=id and Record(id,"raid:metadata")
        local published=state.catalogEntries[id]
        local active=db.raidAttendance
        local label=SyncLabel(metadata and metadata.id) or SyncLabel(published and published.name)
            or SyncLabel(active and active.syncRaidId==id and (active.snapshotId or active.id))
        if not label and includeHistory and id and Raid(id) then
            for _,history in ipairs({db.softReserveHistory or {},db.raidStatistics or {}}) do
                for _,entry in pairs(history.raids or {}) do
                    if entry.syncRaidId==id then label=SyncLabel(entry.id);if label then return label end end
                end
            end
        end
        return label
    end
    function api.GetSyncRaidLabel(id)
        if Raider.Services.CSR and id==Raider.Services.CSR.RULES_RAID_ID then return "CSR Rules" end
        return FindSyncRaidName(id,true)
    end
    local transferScopes={snapshot={"snapshot","raid snapshot"},history={"history","raid history"},updates={"updates","raid updates"}}
    function api.DescribeSyncTransfer(id,kind)
        local scope=transferScopes[kind]
        if not scope then return nil end
        local raid=kind=="snapshot" and Raid(id)
        if raid and raid.tombstone then return "raid deletion marker" end
        local label=api.GetSyncRaidLabel(id)
        return label and "raid "..label.." ("..scope[1]..")" or scope[2]
    end
    local function MatchLegacyRaidId(message,first,last,realmLength)
        if not realmLength or realmLength<1 or realmLength>96 then return end
        local actorPrefix=last+1+realmLength
        local actorStart,actorEnd,actorLength=string.find(message,":(%d+):",actorPrefix)
        if actorStart~=actorPrefix then return end
        actorLength=tonumber(actorLength)
        if not actorLength or actorLength<1 or actorLength>96 then return end
        local stampPrefix=actorEnd+1+actorLength
        local stampStart,stampEnd=string.find(message,":%d+:",stampPrefix)
        if stampStart~=stampPrefix then return end
        local entropyEnd,identityEnd=string.find(message,":raid:%d+",stampEnd+1)
        if entropyEnd and entropyEnd>stampEnd+1 and entropyEnd<=stampEnd+49 then
            return string.sub(message,first,identityEnd),identityEnd
        end
    end
    function api.FormatSyncLogMessage(message)
        if string.find(message,"an unnamed raid",1,true) then
            message=string.gsub(message,"^Requested an unnamed raid %(current data%) from ","Requested raid snapshot from ")
            message=string.gsub(message,"^Requested an unnamed raid %(history%) from ","Requested raid history from ")
            message=string.gsub(message,"^Preparing an unnamed raid %(current data%) for ","Preparing raid snapshot for ")
            message=string.gsub(message,"^Preparing an unnamed raid %(history%) for ","Preparing raid history for ")
            message=string.gsub(message,"^(.+) confirmed an unnamed raid: ","%1 confirmed a raid update: ")
            message=string.gsub(message,"^(.+) confirmed an unnamed raid %((%d+ updates?)%)%.$","%1 confirmed %2.")
            message=string.gsub(message,"^Received an unnamed raid from (.+) %((%d+ updates?)%)%.$","Received %2 from %1.")
        end
        message=string.gsub(message,"^Requested current raid data from ","Requested raid snapshot from ")
        message=string.gsub(message,"^Preparing current raid data for ","Preparing raid snapshot for ")
        local first,last,realmLength=string.find(message,"r:(%d+):")
        if not first then return message end
        local parts={};local start=1
        while first do
            local id,identityEnd=MatchLegacyRaidId(message,first,last,tonumber(realmLength))
            if identityEnd then
                table.insert(parts,string.sub(message,start,first-1))
                table.insert(parts,FindSyncRaidName(id,true) or "with unknown name")
                start=identityEnd+1;last=identityEnd
            end
            first,last,realmLength=string.find(message,"r:(%d+):",last+1)
        end
        if start==1 then return message end
        table.insert(parts,string.sub(message,start))
        return table.concat(parts)
    end
    local function SyncAction(operation,label)
        local log=Raider.Modules and Raider.Modules.RaidLog
        if not log then return operation.kind end
        return log.FormatAction({kind=operation.kind,status=operation.status,detail=operation.detail,raidId=label})
    end
    function api.LogSyncRaidUpdates(id,name,direction,count,operation)
        local officer=SyncLabel(name)
        if not officer or type(count)~="number" or count<1 then return end
        local label=api.GetSyncRaidLabel(id)
        local kind=operation and operation.kind
        local action=count==1 and operation and SyncAction(operation,label)
        local timestamp=time()
        local row,group
        if kind then
            -- Merge short bursts without retaining operation bodies or changing SavedVariables.
            for index=1,math.min(8,table.getn(syncLog)) do
                local previous=syncLog[index]
                local candidate=syncLogGroups[previous]
                if not candidate or timestamp<previous.timestamp or timestamp-previous.timestamp>10 then break end
                if candidate.id==id and candidate.officer==officer and candidate.direction==direction and candidate.kind==kind then
                    group=candidate;count=count+candidate.count;row=table.remove(syncLog,index);break
                end
            end
        end
        local updates=count..(count==1 and " update" or " updates")
        local summary=" ("..updates..")."
        local message
        if direction=="send" then
            if label then message=officer.." confirmed raid "..label..(count==1 and action and ": "..action or summary)
            elseif count==1 and action then message=officer.." confirmed a raid update: "..action
            else message=officer.." confirmed "..updates.."." end
        elseif count==1 and action then
            message="Received update by "..officer..(label and " for "..label or "")..": "..action
        elseif label then message="Received raid "..label.." from "..officer..summary
        else message="Received "..updates.." from "..officer.."." end
        if row then
            row.timestamp=timestamp;row.message=message;group.count=count
            table.insert(syncLog,1,row);state.revision=state.revision+1
        else
            row=PushSyncLog(message,timestamp)
            syncLogGroups[row]={id=id,officer=officer,direction=direction,kind=kind,count=count}
        end
    end
    local function CatchingUp(id)
        return id and (db.raidSyncProjectionPending and db.raidSyncProjectionPending[id]
            or state.transport and state.transport.IsRaidCatchingUp and state.transport:IsRaidCatchingUp(id)) and true or false
    end
    local synchronizationPending="This raid is waiting for synchronization. Try again after its updates have finished."
    local function ConflictTotal(id)
        local known=publishedConflicts[id] or state.conflictCache and state.conflictCache[id]
        if known then return table.getn(known) end
        if partialCounts[id] then return partialCounts[id] end
        local active=db.raidAttendance
        if active and active.syncRaidId==id then return active.syncConflictCount end
    end
    local function CheckHistory(id)
        local raid=Raid(id)
        historyGaps[id]=raid and raid.stateBootstrap and not J.GetStateStatus(db,id).historyComplete or nil
        return historyGaps[id]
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
    -- Only incoming work can leave an officer looking at an older version of
    -- an already committed change. Local actions normally update both at once.
    state.pendingInput={}
    local function Queue(id,names,lootKeys,incoming)
        id=Canonical(id)
        if Raider.Services.CSR and id==Raider.Services.CSR.RULES_RAID_ID then
            state.revision=state.revision+1
            if CatchingUp(id) then state.deferred[id]=true
            elseif options.onChanged then options.onChanged(id,nil,"csr") end
            return
        end
        if incoming then state.pendingInput[id]=true end
        if jobs[id] and jobs[id].countOnly then
            jobs[id]=nil;state.pendingList=nil;state.dirty[id]=nil
        end
        if partialCounts[id]==false then partialCounts[id]=nil end
        state.projectionEpoch=state.projectionEpoch or {};state.projectionEpoch[id]=(state.projectionEpoch[id] or 0)+1
        if lootKeys and lootCaches[id] then
            lootChanges[id]=lootChanges[id] or {}
            for key in pairs(lootKeys) do lootChanges[id][key]=true end
            if state.conflictCache then state.conflictCache[id]=nil end
        else lootCaches[id]=nil;lootChanges[id]=nil;state.conflictCache=nil end
        if CatchingUp(id) then
            state.deferred[id]=true
            local visible=state.catalogEntries[id]
            local deleted=api.IsSessionDeleted(id)
            if visible and not visible.sessionRemoved and deleted then
                -- A terminal deletion supersedes the last published active row.
                -- Leave the projection hold in place for everything else.
                state.catalogEntries[id]=nil;state.catalog=nil;state.raidInfo[id]=nil
                if options.onChanged then options.onChanged(id) end
            end
            if deleted and db.raidAttendance and Canonical(db.raidAttendance.syncRaidId)==id then
                state.pendingList=nil;state.dirty[id]=true
            end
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
    local function ClearStoredProjectionHold(id)
        if db.raidSyncProjectionPending then db.raidSyncProjectionPending[id]=nil end
        if db.raidSyncProjectionAliases then db.raidSyncProjectionAliases[id]=nil end
    end
    function api.OnRetiredRaidPendingCleared(id)
        local raid=Raid(id)
        if not raid or raid.tombstone~=true then return false end
        if not state.deferred[id] and not (db.raidSyncProjectionPending and db.raidSyncProjectionPending[id])
            and not (db.raidSyncProjectionAliases and db.raidSyncProjectionAliases[id]) then return true end
        ClearStoredProjectionHold(id)
        state.deferred[id]=nil;state.raidInfo[id]=nil;state.aliasInputs[id]=nil;state.deletedSessions[id]=nil
        state.receivedCounts[id],state.receivedSources[id],state.receivedLast[id]=nil,nil,nil
        ReindexAndQueue();Queue(id)
        if options.wake then options.wake() end
        return true
    end
    function api.OnRaidCaughtUp(id)
        if state.transport and state.transport.IsRaidCatchingUp and state.transport:IsRaidCatchingUp(id) then return false end
        if not state.deferred[id] and not (db.raidSyncProjectionPending and db.raidSyncProjectionPending[id]) then return true end
        ClearStoredProjectionHold(id)
        ReindexAndQueue()
        local count=state.receivedCounts[id]
        if count then
            local operation=count==1 and state.receivedLast[id] and Operation(state.receivedLast[id])
            if operation and operation.kind~="raid.observe" and operation.kind~="raid.seed" and not operation.compacted then
                api.LogSyncRaidUpdates(id,operation.author,"receive",1,operation)
            elseif count>1 then
                local sources=Keys(state.receivedSources[id])
                local from=table.getn(sources)>0 and table.concat(sources,", ") or "another officer"
                api.LogSyncRaidUpdates(id,from,"receive",count)
            end
            state.receivedCounts[id],state.receivedSources[id],state.receivedLast[id]=nil,nil,nil
        end
        state.receivedSinceLoad=true;state.receivedRaids=state.receivedRaids or {};state.receivedRaids[id]=true
        state.deferred[id]=nil;state.raidInfo[id]=nil;state.aliasInputs[id]=nil;Queue(id,nil,nil,true)
        if options.wake then options.wake() end
        return true
    end
    local function PublishCSRArchiveWhileHeld(operation)
        if operation.kind~="csr.archive" and operation.kind~="csr.activate" then return end
        if not Raider.Services.CSR or not Raider.Services.CSR.IsTrackedOperation(operation) then return end
        local change=operation.changes[1]
        local value,record=Record(operation.raidId,change.key)
        if not value or record.revision~=operation.id then return end
        for _,entry in pairs(db.raidStatistics and db.raidStatistics.raids or {}) do
            if entry.syncRaidId==operation.raidId then
                local name=Lower(value.player)
                local archive=entry.csrArchived
                if value.archived then
                    archive=archive or {};entry.csrArchived=archive
                    archive[name]=archive[name] or {};archive[name][value.item]=true
                elseif archive and archive[name] then
                    archive[name][value.item]=nil
                    if not next(archive[name]) then archive[name]=nil end
                    if not next(archive) then entry.csrArchived=nil end
                end
                local affected={[name]=true}
                if Raider.Services.RaidCSR then Raider.Services.RaidCSR.Invalidate(operation.raidId,affected) end
                if options.onChanged then options.onChanged(operation.raidId,affected,"csr") end
                return
            end
        end
    end
    function api.OnOperation(operation,status,localChange,source)
        if not operation or status=="duplicate" then return end
        if status=="history-hydrated" then CheckHistory(operation.raidId);state.revision=state.revision+1;return end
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
            PublishCSRArchiveWhileHeld(operation)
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
            api.LogSyncRaidUpdates(operation.raidId,operation.author,"receive",1,operation)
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
            elseif string.find(change.key,"^csr:") and change.value and change.value.player then names[Lower(change.value.player)]=true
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
        Queue(operation.raidId,not all and names or nil,lootKeys,not localChange)
        if localChange and state.transport and state.transport.NotifyChanged then
            state.transport:NotifyChanged(operation.raidId,operation.kind=="raid.leave")
        end
        if options.wake then options.wake() end
    end
    local function Commit(id,kind,changes,detail,audit)
        local allowed,reason=Authorized();if not allowed then return false,reason or "Current guild officer authority is required." end
        return Operations.CommitPreparedLocal(db,api,id,kind,changes,detail,audit)
    end
    function api.SetTransport(transport) state.transport=transport end
    function api.GetConnections(status)
        if not options.connectionScope then return {} end
        local scope=options.connectionScope()
        local traffic, now
        if state.transport and state.transport.scope==scope and state.transport.GetConnectionTraffic then
            traffic,now=state.transport:GetConnectionTraffic()
        else status=nil end
        local peers=status and status.peers
        if not peers and state.transport and state.transport.scope==scope then peers=state.transport:GetStatus().peers end
        return Raider.Services.RaidSyncConnections.List(db,scope,peers,options.connectionPresence,
            options.connectionPlayer(),traffic,now)
    end
    function api.IsSyncEnabled()
        return not options.isSyncEnabled or options.isSyncEnabled()
    end
    function api.SetSyncEnabled(enabled)
        if type(enabled)~="boolean" or not options.setSyncEnabled then return false,"Raid synchronization setting is unavailable." end
        local value,reason=options.setSyncEnabled(enabled)
        if value==nil then return false,reason end
        state.revision=state.revision+1
        return true
    end
    function api.SetTurboMode(mode)
        if not api.IsSyncEnabled() or not state.transport then return false,"Enable Raid Sync before choosing Turbo." end
        local ok,reason=state.transport:SetTurboMode(mode)
        if options.wake then options.wake() end
        return ok,reason
    end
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
        api.LogSync((enabled and "Started" or "Stopped").." synchronization for "..(api.GetSyncRaidLabel(id) or "this raid").." on this character.")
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

    local function LootGroup(value) return Lower(value.recipient).."|"..Lower(value.item) end

    -- The trade carries the original pickup even in a fresh checkpoint
    -- where the previous operation may no longer be present.
    local function ReceiptSource(record)
        local value=record.value
        local source=value.pickup
        if source and Operations.ValidPickup(source) then
            return {recipient=source.recipient,timestamp=source.timestamp,count=source.count,item=value.item,link=value.link},source,true
        end
        return value,Operation(record.revision)
    end
    local function IdentifyReceipt(plan,entry)
        local item=entry.item
        if entry.origin and not entry.record.conflicted and type(item.timestamp)=="number" and item.timestamp>0
            and (entry.award or entry.kind=="loot.observe" and item.ordinary and not item.historyKey) then
            local _,_,payload=string.find(item.link or "","|H(item:[^|]+)|h")
            local _,_,id=string.find(payload or "","^item:(%d+)")
            if id and tonumber(id)==tonumber(item.item) then entry.payload=payload end
        end
        plan.receipts[entry.key]=entry
    end
    -- The journal retains each recorder's own allocations. Both the conflict
    -- list and the sliced projection classify the same key-ordered records.
    local function RegisterReceipt(plan,key,record)
        local item,op,traded=ReceiptSource(record)
        local group=LootGroup(item)
        local first=plan.groups[group]
        local entry={key=key,record=record,item=item,origin=op and op.origin,kind=op and op.kind,
            award=traded or op and op.kind=="loot.award" and not item.ordinary}
        local decision=plan.records["allocation:"..string.sub(key,6)]
        decision=decision and not decision.deleted and not decision.conflicted and decision.value
        if decision and decision.observed and decision.observed[2]==record.revision then
            entry.decision=decision
        end
        if not first then plan.groups[group]=entry;return end
        if not plan.receipts[first.key] then
            IdentifyReceipt(plan,first)
            if first.payload then table.insert(plan.timed,first) end
        end
        IdentifyReceipt(plan,entry)
        if not first.payload or not entry.payload then
            if first.origin and entry.origin and first.origin~=entry.origin then entry.compare=first end
        elseif entry.decision and entry.decision.observed[1]==first.record.revision then
            entry.compare=first
        else
            table.insert(plan.timed,entry)
        end
    end
    local function ReceiptEarlier(a,b)
        local left,right=a.item.timestamp,b.item.timestamp
        if left==right then
            if a.item.count~=b.item.count then return a.item.count>b.item.count end
            return a.key<b.key
        end
        return left<right
    end
    local function MatchReceipt(plan,entry)
        local item=entry.item
        local key=Lower(item.recipient).."|"..entry.payload
        local timeline=plan.bursts[key]
        if not timeline then timeline={streams={}};plan.bursts[key]=timeline end
        -- Measure each stream from its own first timestamp. Two receipts at
        -- 02/11 on one client can arrive at 08/17 on the other.
        local stream=timeline.streams[entry.origin]
        -- Across the aggregation boundary, only consume units actually
        -- reported by another recorder within the matching window.
        local other=stream and stream.burst.largest
        local outstanding=other and other.count>=stream.count+item.count and item.timestamp-other.at<=Operations.receiptWindow
        if not stream or item.timestamp-stream.at>Operations.receiptWindow and not outstanding then
            local current=timeline.current
            if not current or item.timestamp-current.at>Operations.receiptWindow then
                current={at=item.timestamp};timeline.current=current
            end
            stream={at=item.timestamp,first=entry,count=0,burst=current}
            timeline.streams[entry.origin]=stream
        end
        local burst=stream.burst
        entry.stream=stream
        stream.count=stream.count+item.count
        entry.through=stream.count
        if entry.award then stream.award=stream.award or entry end
        -- Keep a complete recorder's actual records, never publish an invented
        -- count under somebody else's ID. A master-loot receipt owns its roll.
        local best=burst.largest
        if not best or stream.count>best.count or stream.count==best.count and stream.first.key<best.first.key then
            burst.largest=stream
        end
        if stream.award then
            local master=burst.master
            if not master or stream.count>master.count or stream.count==master.count and stream.first.key<master.first.key then
                burst.master=stream
            end
        end
    end
    local function Classify(entry)
        if not entry then return true end
        local compare=entry.compare
        local burst=entry.stream and entry.stream.burst
        local best=burst and (burst.master or burst.largest)
        if best and best~=entry.stream then
            if not entry.stream.award then
                if entry.through<=best.count or entry.stream~=burst.largest then return false end
                if entry.through-entry.item.count>=best.count then return true end
                -- A single aggregate straddles the last award. There is no
                -- allocation ID for a partial count, so keep it reviewable.
            end
            compare=best.award or best.first
        end
        if not compare then return true end
        local revision=compare.record.revision
        if entry.decision and entry.decision.observed[1]==revision then
            return entry.decision.separate==true,nil,compare
        end
        return false,{id="duplicate:"..entry.key,kind="loot",subject="Possible duplicate: "..tostring(entry.record.value.item),
            heads={revision,entry.record.revision},variantCount=2},compare
    end
    local function Allocation(entry) return {key=entry.key,record=entry.record} end
    local function ReceiptPlan(records,subset)
        local plan={records=records,groups={},receipts={},timed={},bursts={}}
        local keys={}
        for key,record in pairs(subset or records) do
            if string.find(key,"^loot:") and not record.deleted and record.value then table.insert(keys,key) end
        end
        table.sort(keys)
        for _,key in ipairs(keys) do RegisterReceipt(plan,key,records[key]) end
        table.sort(plan.timed,ReceiptEarlier)
        for _,entry in ipairs(plan.timed) do MatchReceipt(plan,entry) end
        return plan
    end
    local function Ambiguities(id)
        local results={}
        local raid=Raid(id)
        for _,entry in pairs(ReceiptPlan(raid and raid.records or {}).receipts) do
            local _,conflict,first=Classify(entry)
            if conflict then
                conflict.first=Copy(Allocation(first));conflict.second=Copy(Allocation(entry))
                table.insert(results,conflict)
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
        local attendance=db.raidAttendance
        local id=db.syncJoinedRaidId
        if attendance then id=attendance.syncRaidId end
        if not id or api.IsSessionDeleted(id) then return nil end
        local canonical=Canonical(id)
        if CatchingUp(id) or canonical~=id and CatchingUp(canonical) then
            local published=state.catalogEntries[canonical]
            if attendance and not attendance.syncEnded and Raid(canonical) or published and published.state~="ended" then
                return canonical
            end
            return nil
        end
        -- A retained ID can point to history received before the session's
        -- metadata or lifecycle. Only advertise a raid the catalog can open.
        if not Record(canonical,"raid:metadata") then return nil end
        local lifecycle=Record(canonical,"raid:lifecycle")
        if lifecycle=="active" or lifecycle=="saved" or not lifecycle and Record(canonical,"saved:snapshot")==true then
            return canonical
        end
    end
    local function HasFinalLoot(lifecycle,record)
        local ending=lifecycle=="ended" and record.revision and Operation(record.revision)
        return ending and ending.kind=="raid.save" and type(ending.detail)=="table" and ending.detail.finalLoot==true
    end
    local function WasEndedBeforeReopen(lifecycle,record)
        if lifecycle~="active" or not record or not record.revision then return false end
        local operation=Operation(record.revision)
        -- The lifecycle head preserves completion across compaction. A saved
        -- end time alone does not mean the session was completed.
        if operation and operation.kind=="raid.reopen" then
            for _,change in ipairs(operation.changes) do
                if change.key=="raid:lifecycle" and change.before=="ended" then return true end
            end
        end
        return false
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
        local savedLifecycle=removed and WasEndedBeforeReopen(lifecycle,record) and "ended" or nil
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
        if not Authorized() then return false,"Only guild officers and the guild master can delete an active raid." end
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
        local valid,failure=Operations.ValidateOperation({raidId=id,changes=changes});if not valid then return false,failure end
        local ok,operation=Operations.CommitPreparedLocal(db,api,id,"raid.session.delete",changes,
            {subject=(Record(id,"raid:metadata") or {}).id or id})
        if not ok and operation=="reconciliation-pending" then return false,operation,id end
        if not ok then return false,operation end
        api.Flush(1,id)
        return true
    end
    local function IndexLootGroup(cache,key,record)
        local previous=cache.allocations[key]
        if previous then
            local group=cache.groups[previous.group]
            group[key]=nil
            if not next(group) then cache.groups[previous.group]=nil end
            cache.allocations[key]=nil
        end
        if record and not record.deleted and record.value then
            local group=LootGroup(ReceiptSource(record))
            cache.groups[group]=cache.groups[group] or {}
            cache.groups[group][key]=true
            cache.allocations[key]={group=group,recipient=Lower(record.value.recipient)}
        end
    end
    -- A new winner can replace the visible ID, and removing one can expose
    -- a previously hidden observation. Revisit just the affected groups.
    local function PatchReceipts(raid,cache,changes,count,limit)
        local touched,owners={},{}
        for key in pairs(changes) do
            if string.find(key,"^loot:") then
                local previous=cache.allocations[key]
                if previous then
                    touched[previous.group]=true
                    owners[key]=previous.recipient
                end
                IndexLootGroup(cache,key,raid.records[key])
                local current=cache.allocations[key]
                if current then touched[current.group]=true end
            end
        end
        local related
        for group in pairs(touched) do
            local keys=cache.groups[group]
            for key in pairs(keys or {}) do
                if not changes[key] then
                    count=count+1
                    if count>limit then return end
                    changes[key]=true
                end
                if next(keys,next(keys)) then
                    related=related or {};related[key]=raid.records[key]
                end
            end
        end
        local hidden
        if related then
            for key,entry in pairs(ReceiptPlan(raid.records,related).receipts) do
                local visible,conflict=Classify(entry)
                if conflict then return end
                if not visible then
                    hidden=hidden or {};hidden[key]=true
                    owners[key]=owners[key] or cache.allocations[key].recipient
                end
            end
        end
        return owners,hidden,count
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
            elseif loot.link~=value.link or loot.ordinaryReceipt~=(value.ordinary or nil) or loot.awardHistoryKey~=value.historyKey
                or loot.splitReceipt~=(value.pickup and value.ordinary or nil) then
                InvalidateReceiptIndex(index.list)
            end
            loot.itemId=type(value.item)=="number" and value.item or nil
            loot.name=value.name or tostring(value.item);loot.count=value.count;loot.timestamp=value.timestamp
            if not index.statistic then
                loot.link=value.link;loot.ordinaryReceipt=value.ordinary or nil;loot.awardHistoryKey=value.historyKey
                loot.splitReceipt=value.pickup and value.ordinary or nil
            end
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
            -- Physical roster fields remain client-owned while a native index exists.
            local native=target.value==db.raidAttendance and member.raidIndex and not member.leftAt
            local previousRank=member.guildRank
            for field in pairs(Operations.MemberFields) do
                if not native or not (field=="level" or field=="subgroup" or field=="raidRank" or field=="online" or field=="zone") then
                    member[field]=value[field]
                end
            end
            if native and PreserveRosterGuildRank then PreserveRosterGuildRank(member,member) end
            member.guildRank=member.guildRank or "Guest"
            if member.guildRank~=previousRank then member.lootRank=nil;member.officerNote=nil end
        end
    end
    local function RefreshMissingReserves(target)
        local imported=target and target.value.softReserveImport
        if not imported then return end
        local missing=imported.missingNames or {};imported.missingNames=missing
        for index=table.getn(missing),1,-1 do table.remove(missing,index) end
        for _,member in ipairs(target.value.members or {}) do
            if not member.srOptOut and table.getn(member.srItemIds or {})==0 then table.insert(missing,member.name) end
        end
        for _,member in ipairs(target.value.departedMembers or {}) do
            if not member.srOptOut and table.getn(member.srItemIds or {})==0 then table.insert(missing,member.name) end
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
        local previousOwners,hidden,work=PatchReceipts(raid,cache,changes,count,limit or 32)
        if not previousOwners then return false end
        for key in pairs(changes) do
            local record=raid.records[key]
            if not record or record.conflicted or record.pendingCheckpoint then return false end
            local value=not record.deleted and record.value
            if string.find(key,"^loot:") and raid.records["allocation:"..string.sub(key,6)] then return false end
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
                if hidden and hidden[key] then value=nil end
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
        publishedConflicts[id]=state.conflictCache[id]
        return true,playerChanges and "players" or lootChanged and "loot" or "recorder",work*8+4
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
    local function HistoryRaidMap(field)
        local history=db[field]
        return history and history.raids or nil
    end
    local function JobValid(job)
        if job.heldRecovery then return Canonical(job.id)==job.id and not api.IsSessionDeleted(job.id) end
        local raid=Raid(job.id)
        if job.archiveHistoryInputs then
            -- Another projection may replace saved history between slices. A
            -- cursor and any selected saved entry belong to the original map.
            for field,input in pairs(job.archiveHistoryInputs) do
                local source=HistoryRaidMap(field)
                if source~=input.source or input.key and source[input.key]~=input.entry then return false end
            end
            if job.localCursor and job.archiveLocalSource[job.localCursor]==nil then return false end
        end
        return raid and Canonical(job.id)==job.id and raid.records==job.source
            and (raid.stateRevision~=nil and raid.stateRevision==job.stateRevision or raid.stateRevision==nil and table.getn(raid.operationIds or {})==job.count)
            and (state.projectionEpoch and state.projectionEpoch[job.id] or 0)==job.epoch
    end
    local function NewBuild(id)
        id=Canonical(id);local raid=Raid(id)
        if not raid then return nil,"Raid metadata is not available yet. Wait for synchronization." end
        return {id=id,source=raid.records,records={},count=table.getn(raid.operationIds or {}),stateRevision=raid.stateRevision or 0,
            epoch=state.projectionEpoch and state.projectionEpoch[id] or 0,keys={},phase="scan",index=1,byName={},participants={},savedParticipants={},
            groups={},conflicts={},receipts={},timed={},bursts={},units=0}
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
            else job.historyIndex=1;job.phase="archive-local-scan";job.cursor=nil;job.archiveHistoryInputs={} end
        elseif phase=="archive-local-scan" then
            local field=job.historyIndex==1 and "softReserveHistory" or job.historyIndex==2 and "raidStatistics"
            if not field then
                CopyLater(job,job.archiveBest,job,"archiveValue");job.phase="archive-copied";return
            end
            local input=job.archiveHistoryInputs[field]
            if not input then input={source=HistoryRaidMap(field)};job.archiveHistoryInputs[field]=input end
            local key,entry
            if input.source then key,entry=next(input.source,job.cursor) end
            job.cursor=key
            if key then input.key=key;input.entry=entry end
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
                -- A blocked save with no common base produces a synthetic absent flag.
                -- The preserved copy is removed only by an accepted saved-history flag.
                if record and record.revision and (record.deleted or record.value==false) then
                    job[pair[1]]=nil;job[pair[1].."Removed"]=true
                end
            end
            job.archiveTargetIndex=1;job.collection=1;job.memberIndex=1;job.compactIndex=1;job.phase="archive-compact"
        elseif phase=="archive-compact" then
            local entry=job.archiveTargetIndex==1 and job.snapshot or job.archiveTargetIndex==2 and job.savedStatistic
            if job.archiveTargetIndex>2 then
                if job.snapshot and job.snapshot.exportChunks then job.snapshot.rollForExport=table.concat(job.snapshot.exportChunks);job.snapshot.exportChunks=nil end
                if job.archiveRelay then
                    local changes={{key="raid:session-deleted:"..J.NewRecordId(db),value=job.archiveBest}}
                    local valid,reason=Operations.ValidateOperation({raidId=job.id,changes=changes})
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
            -- End & Save closes recording, but other officers may still be
            -- delivering the last awards. Older and interim saves stay frozen.
            local lifecycle,record=Raw(job,"raid:lifecycle")
            job.finalLoot=HasFinalLoot(lifecycle,record)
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
            if not key then
                if next(job.timed) then SortLater(job,job.timed,ReceiptEarlier);NextPhase(job,"receipts")
                else NextPhase(job,"facts") end
                return
            end
            local value=Raw(job,key)
            if value and string.find(key,"^member:") then
                local member=JobMember(job,value.name)
                for field,item in pairs(value) do CopyLater(job,item,member,field) end
            elseif value and string.find(key,"^loot:") then
                RegisterReceipt(job,key,job.records[key])
            end
        elseif phase=="receipts" then
            local entry=job.timed[job.index];job.index=job.index+1
            if entry then MatchReceipt(job,entry) else NextPhase(job,"facts") end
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
                local entry=job.receipts[key]
                local visible,conflict,first=Classify(entry)
                if conflict then
                    table.insert(job.conflicts,conflict)
                    CopyLater(job,Allocation(first),conflict,"first");CopyLater(job,Allocation(entry),conflict,"second")
                end
                if visible then
                    local member=JobMember(job,value.recipient);job.attendance.nextLootRecordId=job.attendance.nextLootRecordId+1
                    table.insert(member.loot,{syncRecordId=string.sub(key,6),recordId=job.attendance.nextLootRecordId,itemId=type(value.item)=="number" and value.item or nil,
                        name=value.name or tostring(value.item),link=value.link,count=value.count,timestamp=value.timestamp,ordinaryReceipt=value.ordinary or nil,
                        splitReceipt=value.pickup and value.ordinary or nil,awardHistoryKey=value.historyKey})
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
            if job.countOnly then job.complete=true;return end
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
            -- A transfer may name a recipient before their roster update
            -- arrives. Never reinstate a player removed by a history edit.
            if job.finalLoot and member.loot[1] and not job.records["saved:member:"..Lower(member.name)] then
                table.insert(job.savedParticipants,{name=member.name})
            end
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
            local member=job.participants[job.index];job.index=job.index+1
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
            elseif job.finalLoot and job.normalizedSave then
                target.classFile=member.classFile
                if not Raw(job,"member:"..Lower(member.name)) then target.attendance=0 end
                job.frozenSaved=job.frozenSaved or {}
                job.frozenSaved[Lower(member.name)]={lootRank=target.lootRank,srItems=target.srItems,
                    srException=member.srException,srOptOut=member.srOptOut,srSourceName=member.srSourceName,
                    lootItems={},srConsumedAt=member.srConsumedAt,reyCoinUsedAt=member.reyCoinUsedAt,reyCoinItemLink=member.reyCoinItemLink}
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
                if job.finalLoot then
                    local member=job.sourceMember
                    value.lootItems={}
                    value.srConsumedAt=member.srConsumedAt
                    value.reyCoinUsedAt=member.reyCoinUsedAt
                    value.reyCoinItemLink=member.reyCoinItemLink
                end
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
            local items=not job.finalLoot and job.resolvedSaved and job.resolvedSaved.lootItems or job.sourceMember.loot
            local loot=items[job.itemIndex];job.itemIndex=job.itemIndex+1
            if loot then
                if job.finalLoot and job.normalizedSave then
                    local key="loot:"..loot.syncRecordId
                    loot=Raider.Services.RaidAudit.SavedLootValue(Raw(job,key),key)
                    table.insert(job.frozenSaved[Lower(job.sourceMember.name)].lootItems,loot)
                end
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
                if previous and member.guildRank==previous.guildRank then member.lootRank=previous.lootRank or member.lootRank end
                if not member.leftAt and previous and previous.raidIndex then
                    for _,field in ipairs({"raidIndex","dead","subgroup","online","raidRank","zone","level"}) do member[field]=previous[field] end
                    if PreserveRosterGuildRank then PreserveRosterGuildRank(previous,member) end
                end
                if previous and previous.entitlementAuditFailure then
                    Raider.Services.RaidAudit.MergePendingEntitlements(member,previous)
                    if previous.pendingConsumption then CopyLater(job,previous.pendingConsumption,member,"pendingConsumption") end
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
                if job.activeValue then
                    job.activeValue._sessionDraft=job.originalActive._sessionDraft
                    job.activeValue._loadedSnapshotId=job.originalActive._loadedSnapshotId
                    job.activeValue.lastSavedAt=job.originalActive.lastSavedAt
                end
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
                local saved=job.frozenSaved[Lower(member.name)];local target={name=member.name,class=member.class,classFile=member.classFile,guildRank=member.guildRank,lootRank=saved.lootRank,joinedAt=member.joinedAt,leftAt=member.leftAt,srItemIds={},sr=""}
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
            if job.deleted then
                job.historyRemove=field=="softReserveHistory" and job.snapshotRemoved or field=="raidStatistics" and job.savedStatisticRemoved
            else job.historyRemove=saved and (saved.deleted or field=="raidStatistics" and saved.value==false) end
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
            -- Active raids with a frozen save can have later participants.
            -- Only the live roster receives incremental loot in that case.
            if job.targetIndex>3 or job.targetIndex>1 and job.normalizedSave then
                job.publishPhase="cache-records";job.index=1;return
            end
            local targets={job.activeValue,job.snapshot,job.savedStatistic};local name=job.targetIndex==1 and "active" or job.targetIndex==2 and "snapshot" or "statistic"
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
            if string.find(key,"^loot:") then IndexLootGroup(job.cache,key,job.records[key]) end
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
            if job.heldRecovery then
                if request then
                    local ok,reason=CompleteRecovery(job.id,request,job.recoveryAttendance,job.localFacts)
                    if request.callback then request.callback(ok,reason,job.id) end
                end
                if job.receiptIndexes and Raider.Services.Raid.InstallOrdinaryLootIndex then
                    for list,index in pairs(job.receiptIndexes) do Raider.Services.Raid.InstallOrdinaryLootIndex(list,index) end
                end
                job.published=true;return
            end
            for field,value in pairs(job.histories or {}) do db[field]=value end
            state.conflictCache=state.conflictCache or {};state.conflictCache[job.id]=job.conflicts;publishedConflicts[job.id]=job.conflicts
            partialCounts[job.id]=nil
            lootCaches[job.id]=job.cache;lootChanges[job.id]=nil;state.projected[job.id]=true;state.waiting[job.id]=nil;state.revision=state.revision+1
            state.pendingInput[job.id]=nil
            if job.deleted then
                prepared[job.id]=nil
                if db.raidLocalSettings then db.raidLocalSettings[job.id]=nil end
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
        if CatchingUp(id) then return false,synchronizationPending end
        if snapshotRequests[id] then return false,"This snapshot is already being prepared." end
        snapshotRequests[id]={callback=onComplete};jobs[id]=nil
        local value=prepared[id];local attendance=api.GetPreparedProjection(id)
        if attendance and value.snapshot then
            local job=NewBuild(id);job.attendance=value.attendance;job.statistic=value.statistic;job.snapshot=value.snapshot;job.conflicts=publishedConflicts[id];job.complete=true;job.snapshotOnly=true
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
    function api.SaveBlocker(id)
        if not id then return end
        id=Canonical(id)
        -- An advertised gap alone can outlive its sender. Only a partially
        -- applied batch makes the published roster unsafe to write back.
        if db.raidSyncProjectionPending and db.raidSyncProjectionPending[id] then return synchronizationPending end
        if state.pendingInput[id] then
            if CatchingUp(id) then return synchronizationPending end
            if state.deferred[id] and not state.dirty[id] then
                -- A stopped transfer may release the hold without a completion
                -- callback. Requeue the local read instead of waiting forever.
                state.deferred[id]=nil
                Queue(id)
            end
            if not state.dirty[id] then return state.waiting[id] or synchronizationPending end
            return "reconciliation-pending"
        end
        if J.IsReconciling(db,id) then return "reconciliation-pending" end
    end
    function api.AfterReconciliation(id,onComplete)
        if reconciliationWaiter or not (J.HasReconcileWork(db,id) or state.pendingInput[Canonical(id)] and state.dirty[Canonical(id)]) then return nil end
        local request={id=id,callback=onComplete}
        reconciliationWaiter=request
        if options.wake then options.wake() end
        return function()
            if reconciliationWaiter==request then reconciliationWaiter=nil end
        end
    end
    function api.Flush(limit,onlyRaid,workBudget,timeBudget)
        local used,units=0,0;local budget=math.max(1,math.min(8192,math.floor(tonumber(workBudget or options.projectionWorkBudget) or 512)))
        local clock=type(options.now)=="function" and options.now or GetTime
        local started=type(clock)=="function" and clock() or nil;local duration=tonumber(timeBudget) or 0.002
        local deadline=started and started+duration
        local active=not onlyRaid and db.raidAttendance and db.raidAttendance.syncRaidId
        local auditChanged
        if J.HasReconcileWork and J.HasReconcileWork(db) then
            local preferred=onlyRaid or reconciliationWaiter and reconciliationWaiter.id or active
            local completed
            units,completed,auditChanged=J.StepReconcile(db,math.min(128,budget),preferred);units=units or 0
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
            if Canonical(id)~=id then
                state.pendingList=nil;state.dirty[id]=nil;jobs[id]=nil
                FailPreparation(id,"This raid was merged into another session. Refresh and try again.")
            elseif jobs[id] and jobs[id].countOnly then
                -- A cold partial import has no published index. Reuse the
                -- budgeted conflict pass without publishing roster, CSR or loot.
                local job=jobs[id]
                if not CatchingUp(id) then jobs[id]=nil
                elseif not J.IsReconciling(db,id) then
                    local done,reason,count=AdvanceBuild(job,budget-units,deadline and math.max(0,deadline-clock()) or duration)
                    used=used+1;units=units+(count or 0)
                    if done or reason then
                        jobs[id]=nil;state.pendingList=nil;state.dirty[id]=nil
                        if reason~="changed" then
                            partialCounts[id]=done and table.getn(job.conflicts) or false
                            local entry=state.catalogEntries[id]
                            if entry then entry.conflicts=ConflictTotal(id) end
                            state.revision=state.revision+1
                            if options.onStatusChanged then options.onStatusChanged() end
                        end
                    end
                end
            elseif CatchingUp(id) and not (jobs[id] and jobs[id].heldRecovery and JobValid(jobs[id]))
                and not (db.raidAttendance and Canonical(db.raidAttendance.syncRaidId)==id and api.IsSessionDeleted(id)) then
                state.pendingList=nil;state.dirty[id]=nil;state.deferred[id]=true;jobs[id]=nil
                FailPreparation(id,synchronizationPending)
            elseif Raider.Services.RaidConflict.IsReconciling and Raider.Services.RaidConflict.IsReconciling(db.raidJournal,id) then
                -- Current record heads are still being reconciled offscreen.
            else
                local job=jobs[id]
                if job and not JobValid(job) then jobs[id]=nil;job=nil end
                local affected=state.dirtyNames[id]
                if not job then
                    local names=affected or {};local incremental,kind,cost
                    -- A pending read needs publication to prepare its copy and invoke completion.
                    if not recoveries[id] and not snapshotRequests[id] and budget-units>=12 then
                        incremental,kind,cost=PatchLootProjection(id,names,math.min(32,math.floor((budget-units-4)/8)))
                    end
                    if incremental then
                        units=units+(cost or 0)
                        state.pendingInput[id]=nil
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
        local waiting=reconciliationWaiter
        if waiting and (not onlyRaid or onlyRaid==waiting.id) and not state.dirty[Canonical(waiting.id)]
            and not J.HasReconcileWork(db,waiting.id) then
            reconciliationWaiter=nil
            waiting.callback()
        end
        if auditChanged and options.onAuditChanged then options.onAuditChanged() end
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
    function api.HasWork() return reconciliationWaiter~=nil or next(state.dirty)~=nil or J.HasReconcileWork and J.HasReconcileWork(db) or false end
    function api.OnStateSnapshotApplied(id,source)
        CheckHistory(id)
        state.receivedSinceLoad=true;state.receivedRaids=state.receivedRaids or {};state.receivedRaids[id]=true
        state.changedRaids[id]=true;state.latestOperations[id]=nil
        if source then
            api.LogSync("Received "..api.DescribeSyncTransfer(id,"snapshot").." from "..(SyncLabel(source) or "another officer")..".")
        end
        state.deletedSessions[id]=nil;state.raidInfo[id]=nil;prepared[id]=nil;jobs[id]=nil;state.aliasInputs[id]=nil
        ReindexAndQueue();Queue(id,nil,nil,true);if options.wake then options.wake() end
    end
    -- Physical receipts cannot be replayed. Keep their local fallback until
    -- Save has successfully included them in the journal projection.
    local function HasLocalRecoveryFacts(attendance)
        if not attendance then return false end
        if attendance.syncLocalAuditFailure then return true end
        for _,members in ipairs({attendance.members or {},attendance.departedMembers or {}}) do
            for _,member in ipairs(members) do
                if member.entitlementAuditFailure then return true end
                for _,loot in ipairs(member.loot or {}) do if loot.auditFailure then return true end end
            end
        end
        return false
    end
    local recoveryLocalFactsMessage="Save the current raid successfully before recovering a session. Confirmed loot or loot-right changes are still recorded only locally."
    local recoveryBusyMessage="Save or end your current session before recovering another raid."
    function api.RecoverSync(id,viewEnded)
        local allowed,reason=Authorized();if not allowed then return false,reason end
        id=Canonical(id)
        if api.IsSessionDeleted(id) then return false,"This active session was deleted. Load its saved snapshot to start a new session." end
        local active=db.raidAttendance
        if HasLocalRecoveryFacts(active) then return false,recoveryLocalFactsMessage end
        if active and active.syncRaidId and Canonical(active.syncRaidId)~=id then return false,recoveryBusyMessage end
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
        local previous
        if request.switchFrom then
            if not active or Canonical(active.syncRaidId)~=Canonical(request.switchFrom) then
                return false,"The current raid changed while preparing this session. Try joining again."
            end
            if Canonical(active.syncRaidId)~=id then previous=active end
        elseif active and (active.syncRaidId or request.switchSession) and Canonical(active.syncRaidId)~=id then
            return false,recoveryBusyMessage
        end
        if localFacts or active and active.syncLocalAuditFailure or HasLocalRecoveryFacts(previous) then return false,recoveryLocalFactsMessage end
        if api.IsSessionDeleted(id) then return false,"This active session was deleted. Load its saved snapshot to start a new session." end
        if (attendance.syncEnded or Raw({records=Raid(id).records},"raid:lifecycle")=="ended") and not request.viewEnded then return false,"This raid was explicitly ended. Its history is still available." end
        if CatchingUp(id) then attendance.syncRecoveryNotice="Recovered partial agreed data. Synchronization is incomplete; later updates may change this session." end
        if options.restore then local ok,message=options.restore(attendance,previous);if ok==false then return false,message end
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
    function api.BeginRecover(id,viewEnded,onComplete,switchSession)
        local allowed,reason=Authorized();if not allowed then return false,reason end
        id=Canonical(id)
        if api.IsSessionDeleted(id) then return false,"This active session was deleted. Load its saved snapshot to start a new session." end
        local value=prepared[id]
        local held=CatchingUp(id)
        local published=state.catalogEntries[id]
        if held and (viewEnded or not value or not published or published.state=="ended") then return false,synchronizationPending end
        local active=db.raidAttendance
        local switchFrom
        if active and (active.syncRaidId or switchSession) and Canonical(active.syncRaidId)~=id then
            if not switchSession or viewEnded or not options.restore or not active.syncRaidId then return false,recoveryBusyMessage end
            switchFrom=active.syncRaidId
        end
        if recoveries[id] then return false,"This raid is already being prepared." end
        if switchSession and next(recoveries) then return false,"A raid session is already being prepared." end
        recoveries[id]={viewEnded=viewEnded,callback=onComplete,switchSession=switchSession,switchFrom=switchFrom}
        local attendance
        if held then attendance=value.attendance else attendance=api.GetPreparedProjection(id) end
        if attendance then
            local job=NewBuild(id);job.attendance=value.attendance;job.statistic=value.statistic;job.snapshot=value.snapshot;job.conflicts=publishedConflicts[id];job.complete=true;job.recoveryOnly=true
            if held then job.heldRecovery=true;state.deferred[id]=true end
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
        id=Canonical(id)
        local current,record=Record(id,"raid:lifecycle")
        if current~="ended" then return false,"This session is no longer ended. Refresh and try again." end
        if expected and record.revision~=expected then return false,"Session status changed. Review it again." end
        local changes={{key="raid:lifecycle",value="active"}}
        if HasFinalLoot(current,record) then
            if CatchingUp(id) then return false,synchronizationPending end
            local attendance,statistic=api.GetPreparedProjection(id)
            if not attendance then attendance,statistic=api.GetProjection(id) end
            if not attendance then return false,statistic end
            local ok,reason=Raider.Services.RaidAudit.PinFinalLoot(db,id,statistic,changes)
            if not ok then return false,reason end
        end
        local ok,reason=Commit(id,"raid.reopen",changes,{subject="Reopened raid session"})
        if ok then api.LogSync("Reopened the raid session for all officers.") end
        return ok,reason
    end
    local syncActivityLabels={checking="Checking…",queued="Queued",sending="Sending…",receiving="Receiving…",
        applying="Applying…",transferring="Syncing…",retrying="Retrying…",waiting="Waiting for transfer",paused="Sync paused"}
    local overallSyncLabels={checking="Checking for changes",syncing="Syncing…",paused="Sync paused",waiting="Waiting for officers",
        interrupted="Sync interrupted",disabled="Sync off",error="Sync error! Send log"}
    local turboOffline={mode=0,state="unavailable",reason="no-peer"}
    function api.GetStatus(id)
        local canonical=id and Canonical(id)
        local transport=state.transport and state.transport.GetStatus and state.transport:GetStatus(canonical) or {}
        local overall=transport.overall
        for _,peer in ipairs(transport.peers or {}) do
            local activity=peer.activity
            if activity and activity.raidId then
                activity.raidName=FindSyncRaidName(Canonical(activity.raidId)) or activity.raidName
            end
        end
        local held=canonical and CatchingUp(canonical)
        local catchingUp=held and api.IsRaidSyncEnabled(id) or false
        -- Historical bodies bypass the live operation callback. Consult the
        -- journal for previously incomplete logs before showing their status.
        local historyIncomplete=canonical and historyGaps[canonical] and CheckHistory(canonical)
        if not id then
            for pendingId in pairs(db.raidSyncProjectionPending or {}) do
                if api.IsRaidSyncEnabled(pendingId) then catchingUp=true;break end
            end
            for historyId in pairs(historyGaps) do
                if api.IsRaidSyncEnabled(historyId) and CheckHistory(historyId) then historyIncomplete=true;break end
            end
        end
        local waitingForSource=catchingUp and (not state.transport or transport.availableCount==0
            or overall and overall.pauseReason=="officer-unavailable") and not transport.paused
        local conflicts=canonical and ConflictTotal(canonical)
        local conflictsPending=canonical and (held or conflicts==nil or state.pendingInput[canonical]
            or state.dirty[canonical] and not publishedConflicts[canonical]) or nil
        local blocked=id and state.aliasBlocked[Canonical(id)]
        local message=blocked and "Overlapping raid recordings: CSR is withheld until their identities are resolved." or id and state.waiting[Canonical(id)] or transport.message or "Waiting for officers."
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
            if recordingGap and not blocked and not transport.lastError then message="Nobody is recording new raid events. In Session, choose Resume recording to record here." end
        end
        local active=db.raidAttendance
        local localFailure=active and id and Canonical(active.syncRaidId)==Canonical(id) and active.syncLocalAuditFailure
        local lifecycle=id and (api.IsSessionDeleted(id) and "deleted" or Record(Canonical(id),"raid:lifecycle"))
        if catchingUp and id and lifecycle~="deleted" then
            local visible=state.catalogEntries[id]
            lifecycle=visible and visible.state or nil
            if active and active.syncRaidId==id then lifecycle=active.syncEnded and "ended" or "active" end
        end
        local raidName=id and FindSyncRaidName(Canonical(id))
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
        if catchingUp then message="Raid data is incomplete. Previously available data is unchanged until synchronization finishes."
        elseif historyIncomplete and not transport.lastError then message="Current raid data is available. The raid log is still incomplete." end
        if waitingForSource then message="Synchronization is incomplete. Waiting for another officer to resume; previously available data is unchanged." end
        if localFailure then message="Needs attention: a confirmed loot change is stored only locally. Save the raid to retry synchronization. "..tostring(localFailure) end
        local syncStatus
        if transport.hasError or transport.lastError and not transport.interrupted then syncStatus="Sync error! Send log"
        elseif transport.paused then syncStatus="Sync paused"
        elseif transport.raidGroupPaused and (catchingUp or (transport.pending or 0)>0) then syncStatus="Sync paused"
        elseif transport.availableCount==0 and (transport.connectingCount or 0)>0 then syncStatus="Connecting…"
        elseif waitingForSource then syncStatus="Sync interrupted"
        elseif transport.availableCount==0 and transport.enabled and not transport.interrupted then syncStatus="Waiting for officers"
        elseif syncActivityLabels[transport.phase] then syncStatus=syncActivityLabels[transport.phase]
        elseif transport.interrupted then syncStatus="Sync interrupted"
        elseif transport.phase and catchingUp then syncStatus="Waiting for updates"
        elseif not transport.phase and (catchingUp or (transport.pending or 0)>0) then syncStatus="Syncing…"
        elseif id and state.receivedRaids and state.receivedRaids[Canonical(id)] or not id and state.receivedSinceLoad then syncStatus="New data received. Please reload!"
        else syncStatus="Up to date" end
        -- The transport can be idle before the saved import marker clears or
        -- while the only holder of older log entries is offline. Never mutate
        -- the shared progress object or hide a real transfer on another raid.
        if overall and (overall.state=="up-to-date" or overall.state=="waiting") then
            if catchingUp and (transport.connectingCount or 0)==0 then
                overall=waitingForSource and {state="interrupted"} or {state="waiting",pauseReason="officer-unavailable"}
            elseif historyIncomplete and overall.state=="up-to-date" then overall={state="history-incomplete"} end
        end
        if historyIncomplete and (syncStatus=="Up to date" or syncStatus=="New data received. Please reload!") then
            syncStatus="History incomplete"
        end
        if not id and overall then
            local overallState=overall.state
            if overallState=="up-to-date" then syncStatus=state.receivedSinceLoad and "New data received. Please reload!" or "Up to date"
            elseif overallState=="history-incomplete" then syncStatus="History incomplete"
            elseif overallState=="paused" and overall.pauseReason=="raid-group" then syncStatus="Active raid sync enabled"
            else syncStatus=overallSyncLabels[overallState] or syncStatus end
        end
        if syncStatus=="Sync interrupted" and transport.reasonLabel then syncStatus=transport.reasonLabel end
        local syncEnabled=api.IsSyncEnabled()
        if not syncEnabled or id and not api.IsRaidSyncEnabled(id) then syncStatus="Sync off" end
        return {syncStatus=syncStatus,dataRevision=state.revision,revision=state.revision+(transport.revision or 0),localOnly=transport.localOnly~=false,pending=math.max(transport.pending or 0,catchingUp and 1 or 0),catchingUp=catchingUp or nil,
            conflicts=conflicts,conflictsPending=conflictsPending,historyIncomplete=historyIncomplete,
            compatible=transport.compatible~=false,peers=type(transport.peers)=="table" and transport.peers or {},overall=overall,
            syncEnabled=syncEnabled,turbo=transport.turbo or (not transport.enabled and turboOffline or nil),
            throughput=transport.throughput,reasonLabel=transport.reasonLabel,
            raidName=raidName,retryAvailable=syncEnabled and (transport.interrupted or waitingForSource or transport.lastError~=nil),lifecycle=lifecycle,lifecycleRevision=lifecycleRevision,
            endedBy=endedBy,savedAndEnded=savedAndEnded,recordingGap=recordingGap,csrWithheld=blocked and true or false,needsAttention=localFailure and true or false,message=message}
    end
    CatalogEntry=function(id)
            if Canonical(id)==id then
                local metadata,record=Record(id,"raid:metadata")
                local lifecycle,lifecycleRecord=Record(id,"raid:lifecycle")
                local saved=Record(id,"saved:snapshot")
                local sessionRemoved=api.IsSessionDeleted(id)
                if sessionRemoved then
                    saved=WasEndedBeforeReopen(lifecycle,lifecycleRecord) and ExistingHistory("softReserveHistory",id)~=nil
                end
                if metadata and (saved==true or not sessionRemoved and (lifecycle=="active" or lifecycle=="saved")) then
                    local operation=record.revision and J.GetOperation(db,record.revision)
                    lifecycle=sessionRemoved and "ended" or lifecycle or "active"
                    local memberCount=0
                    for key,value in pairs(Raid(id).records or {}) do if string.find(key,"^member:") and not value.deleted then memberCount=memberCount+1 end end
                    local limits={["Molten Core"]=40,["Blackwing Lair"]=40,["Onyxia's Lair"]=40,["Zul'Gurub"]=20,["Karazhan10"]=10,["Lower Karazhan Halls"]=10}
                    return {createdAt=metadata.startedAt,memberCount=memberCount,memberLimit=limits[metadata.raidName],id=id,name=metadata.id,raidType=metadata.raidName,state=lifecycle,author=operation and operation.author,
                        updatedAt=operation and operation.timestamp or metadata.startedAt or 0,conflicts=ConflictTotal(id),lifecycleRevision=lifecycleRecord and lifecycleRecord.revision,
                        sessionRemoved=sessionRemoved, recoverable=not sessionRemoved}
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
            memberCount=table.getn(entry.members or {})+table.getn(entry.departedMembers or {}),conflicts=ConflictTotal(id),recoverable=true}
    end
    local function RaidList()
        if state.catalog then return state.catalog end
        local list,activeCount={},0;local journal=J.Ensure(db)
        for id in pairs(journal.raids) do
            local entry
            if CatchingUp(id) and not api.IsSessionDeleted(id) then entry=PreviousCatalogEntry(id) else entry=CatalogEntry(id) end
            state.catalogEntries[id]=entry
            if entry then
                table.insert(list,entry)
                if entry.state~="ended" then activeCount=activeCount+1 end
            end
        end
        table.sort(list,function(a,b)if a.updatedAt==b.updatedAt then return a.id<b.id end return a.updatedAt>b.updatedAt end)
        state.catalog,state.activeCatalogCount=list,activeCount;return list
    end
    function api.ListRaids(offset,limit)
        local entries,total=Page(RaidList(),offset,limit)
        for _,entry in ipairs(entries) do
            local id=entry.id
            if state.deferred[id] and partialCounts[id]==nil and not publishedConflicts[id]
                and not state.dirty[id] and not entry.sessionRemoved and CatchingUp(id) then
                local job=NewBuild(id)
                if job then
                    job.countOnly=true;jobs[id]=job;state.pendingList=nil;state.dirty[id]=true
                    if options.wake then options.wake() end
                end
            end
        end
        return entries,total
    end
    function api.ListActiveRaids(offset,limit)
        local list={};for _,entry in ipairs(RaidList()) do if entry.state~="ended" then table.insert(list,entry) end end
        return Page(list,offset,limit)
    end
    function api.ListPendingActiveRaids(peers)
        local pending={}
        local seen
        for _,peer in ipairs(peers or {}) do
            local advertised=peer.activeRaidId or peer.drainingRaidId
            if peer.available and peer.inCurrentGroup and advertised then
                local id=Canonical(advertised)
                if not seen then RaidList();seen={} end
                if not seen[id] and not state.catalogEntries[id] and not api.IsSessionDeleted(id) then
                    seen[id]=true
                    table.insert(pending,{id=id,name=peer.activeRaidName,officer=peer.name,pending=true})
                end
            end
        end
        return pending
    end
    function api.CountActiveRaids()
        RaidList()
        return state.activeCatalogCount
    end
    function api.ListMergeCandidates(id,offset,limit)
        local list,result=RaidList(),{};id=Canonical(id)
        local metadata=Record(id,"raid:metadata") or {}
        local members=Raid(id) and Raid(id).records or {}
        for _,entry in ipairs(list) do
            if entry.id~=id and not entry.sessionRemoved and entry.raidType==metadata.raidName then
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
        local valid,failure=Operations.ValidateOperation({changes=changes});if not valid then return false,failure end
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
        if db.raidSyncProjectionPending and db.raidSyncProjectionPending[id] then return false,synchronizationPending end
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
        local valid,failure=Operations.ValidateOperation({changes=changes});if not valid then return false,failure end
        local metadata=Record(id,"raid:metadata") or {}
        local detail={subject=metadata.id or id,raidName=metadata.id or id,count=table.getn(changes)}
        if table.getn(changes)==1 and string.find(changes[1].key,"^sr:") then
            local change=changes[1];local value=change.value or {}
            detail.conflictKind="sr";detail.player=value.name or string.sub(change.key,4)
            detail.item=not change.deleted and value.items and value.items[1] or nil
            detail.exception=not change.deleted and value.exception or false
        end
        local ok,operation=Operations.ResolveLocal(db,api,id,conflictId,changes,detail,expectedHeads)
        return ok,not ok and operation or nil
    end
    api._state=state;api._db=db;api._record=Record;api._records=AllRecords;api._canonical=Canonical
    api._token=RevisionToken;api._commit=Commit;api._conflicts=Conflicts;api._copy=Copy;api._page=Page;api._reindex=ReindexAliases
    ReindexAliases()
    RaidList()
    for id in pairs(J.Ensure(db).raids) do
        if Canonical(id)==id then CheckHistory(id);Queue(id,nil,nil,db.raidAttendance and db.raidAttendance.syncRaidId==id) end
    end
    return api
end
