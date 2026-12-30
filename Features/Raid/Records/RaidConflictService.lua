local Raider=BootyRaider
local J=Raider.Services.RaidJournal
local C={}
Raider.Services.RaidConflict=C
local compactBases=setmetatable({}, {__mode="k"})
local initialized=setmetatable({}, {__mode="k"})
local auditIndexes=setmetatable({}, {__mode="k"})
local liveRaids=setmetatable({}, {__mode="k"})
local multiCounts=setmetatable({}, {__mode="k"})
local deletedRaids=setmetatable({}, {__mode="k"})
local deferred=setmetatable({}, {__mode="k"})
local function Operation(state,id)
    local actual=state.operations[id]
    return actual and not actual.compacted and actual or state.bootstrapAnchors and state.bootstrapAnchors[id] or actual or Raider.Services.RaidArchive and Raider.Services.RaidArchive.Lookup(state,id)
end
function C.RememberBase(state,id,key,value,deleted)
    local cache=compactBases[state] or {};compactBases[state]=cache
    cache[id]=cache[id] or {};cache[id][key]={revision=id,value=value,deleted=deleted}
end
local function Copy(value)
    if type(value)~="table" then return value end
    local out={};for key,entry in pairs(value) do out[key]=Copy(entry) end;return out
end
local function Sorted(set)
    local result={};for key in pairs(set or {}) do table.insert(result,key) end;table.sort(result);return result
end
local function Parents(change)
    if change.bases then return change.bases end
    return change.base and {change.base} or {}
end
local function Change(state,id,key)
    local operation=Operation(state,id)
    if operation then for _,change in ipairs(operation.changes) do if change.key==key then return change end end end
end
local function Ancestors(state,id,key,result)
    local pending={id}
    while table.getn(pending)>0 do
        local current=table.remove(pending)
        if not result[current] then
            result[current]=true
            local change=Change(state,current,key)
            if change then for _,parent in ipairs(Parents(change)) do if not result[parent] then table.insert(pending,parent) end end end
        end
    end
end
local function Record(state,key,id)
    local change=Change(state,id,key)
    if change and change.valueFingerprint then
        local cache=compactBases[state]
        local operation=Operation(state,id);local raid=operation and state.raids[operation.raidId]
        return cache and cache[id] and cache[id][key] or raid and raid.bootstrapBases and raid.bootstrapBases[id] and raid.bootstrapBases[id][key]
            or raid and raid.archiveValues and raid.archiveValues[id] and raid.archiveValues[id][key]
            or {revision=id,deleted=change.deleted,pendingCheckpoint=not change.deleted and true or nil}
    end
    return change and {revision=id,value=change.value,deleted=change.deleted} or nil
end
local function AuditIndex(state,raid)
    local result={pending={},changes={}}
    for _,conflict in pairs(raid.conflicts or {}) do
        for _,id in ipairs(conflict.operationIds or conflict.heads) do result.pending[id]=true end
    end
    -- A later accepted resolution decides which earlier resolution has effect.
    -- Rejected resolutions only supply weak rejection defaults, so an accepted
    -- sibling's explicit choice remains authoritative for their shared parents.
    local ordered,visited={},{}
    for _,root in ipairs(raid.operationIds or {}) do
        local rootOperation=state.operations[root] or state.bootstrapAnchors and state.bootstrapAnchors[root]
        if rootOperation and rootOperation.resolution then
            local stack={{id=root}}
            while table.getn(stack)>0 do
                local item=table.remove(stack);local operation=Operation(state,item.id)
                if item.expanded then
                    if operation.resolution then table.insert(ordered,item.id) end
                elseif operation and not visited[item.id] then
                    visited[item.id]=true;table.insert(stack,{id=item.id,expanded=true})
                    for _,change in ipairs(operation.changes) do for _,parent in ipairs(Parents(change)) do if not visited[parent] then table.insert(stack,{id=parent}) end end end
                end
            end
        end
    end
    for position=table.getn(ordered),1,-1 do
        local id=ordered[position];local operation=Operation(state,id)
        if operation.resolution and not result.pending[id] then
            for _,change in ipairs(operation.changes) do
                local own=result.changes[id] and result.changes[id][change.key]
                local rejected=own and own.status=="rejected"
                for _,parent in ipairs(Parents(change)) do
                    local value=Record(state,change.key,parent)
                    local status=not rejected and value and value.deleted==change.deleted and J.Equal(value.value,change.value) and "accepted" or "rejected"
                    local strength=rejected and 1 or 2
                    result.changes[parent]=result.changes[parent] or {}
                    local previous=result.changes[parent][change.key]
                    if not previous or strength>previous.strength then result.changes[parent][change.key]={status=status,strength=strength} end
                end
            end
        end
    end
    return result
end
local function RefreshAuditIndex(state,raid)
    local previous=auditIndexes[raid]
    local current=AuditIndex(state,raid)
    if previous and not J.Equal(previous,current) then raid.logStatusRevision=(raid.logStatusRevision or 0)+1 end
    auditIndexes[raid]=current
end
function C.AuditStatus(state,raid,id,key)
    if not raid then return "accepted" end
    local index=auditIndexes[raid]
    if not index then
        if deferred[state] and C.RequestAudit then C.RequestAudit(state,raid);return "checking" end
        index=AuditIndex(state,raid);auditIndexes[raid]=index
    end
    if index.pending[id] then return "pending" end
    local changes=index.changes[id]
    if not changes then return "accepted" end
    if key then return changes[key] and changes[key].status or "accepted" end
    local accepted,rejected=false,false
    for _,change in ipairs(Operation(state,id).changes) do
        if changes[change.key] and changes[change.key].status=="rejected" then rejected=true else accepted=true end
    end
    return rejected and (accepted and "partial" or "rejected") or "accepted"
end
function C.Common(state,key,heads)
    if table.getn(heads)==0 then return nil end
    local first=Record(state,key,heads[1]);local same=true
    for index=2,table.getn(heads) do
        local value=Record(state,key,heads[index])
        if not value or not first or value.pendingCheckpoint or first.pendingCheckpoint or value.deleted~=first.deleted or not J.Equal(value.value,first.value) then same=false;break end
    end
    if same then return first end
    local common={};Ancestors(state,heads[1],key,common)
    for index=2,table.getn(heads) do
        local ancestors={};Ancestors(state,heads[index],key,ancestors)
        for id in pairs(common) do if not ancestors[id] then common[id]=nil end end
    end
    -- Common ancestry is closed under parents. Only direct parents need to be
    -- removed to find its maximal revisions; avoid pairwise ancestry walks.
    local dominated={};local best={}
    for id in pairs(common) do
        local change=Change(state,id,key)
        for _,parent in ipairs(change and Parents(change) or {}) do dominated[parent]=true end
    end
    for id in pairs(common) do if not dominated[id] then table.insert(best,id) end end
    table.sort(best)
    if table.getn(best)==0 then return nil end
    local value=Record(state,key,best[1])
    for index=2,table.getn(best) do
        local other=Record(state,key,best[index])
        if not other or not value then return nil end
        if other.pendingCheckpoint or value.pendingCheckpoint then return {pendingCheckpoint=true} end
        if other.deleted~=value.deleted or not J.Equal(other.value,value.value) then return C.Common(state,key,best) end
    end
    return value
end
local ImmediateCommon=C.Common
local function AddHeads(raid,operation)
    raid.heads=raid.heads or {};raid.operationIds=raid.operationIds or {}
    if table.getn(raid.operationIds)==0 and not next(raid.heads) then multiCounts[raid]=0 end
    table.insert(raid.operationIds,operation.id)
    for _,change in ipairs(operation.changes) do
        local heads=raid.heads[change.key] or {};raid.heads[change.key]=heads
        local before=0;if multiCounts[raid]~=nil then for _ in pairs(heads) do before=before+1 end end
        for _,parent in ipairs(Parents(change)) do heads[parent]=nil end
        heads[operation.id]=true
        if multiCounts[raid]~=nil then
            local after=0;for _ in pairs(heads) do after=after+1 end
            multiCounts[raid]=multiCounts[raid]+(after>1 and 1 or 0)-(before>1 and 1 or 0)
        end
    end
end
local function EndsSessionOnly(operation)
    if operation.kind~="raid.end" or not operation.resolution then return false end
    local ends=false
    for _,change in ipairs(operation.changes) do
        if change.key=="raid:lifecycle" and change.value=="ended" and not change.deleted then ends=true
        elseif not (string.find(change.key,"^recorder:") and type(change.value)=="table" and change.value.state=="ended" and not change.deleted) then return false end
    end
    return ends
end
-- Causal descendants already replace their parents in heads. Concurrent
-- heads use timestamp then immutable operation ID, never arrival order.
local function Later(op,previous)
    return op and (not previous or op.timestamp>previous.timestamp or op.timestamp==previous.timestamp and op.id>previous.id)
end
local function Latest(state,heads)
    local best
    for id in pairs(heads or {}) do
        local op=Operation(state,id);local previous=best and Operation(state,best)
        if Later(op,previous) then best=id end
    end
    return best
end
-- Officers timestamp the same roster transition on their own clients. Compare
-- the whole spread, not adjacent pairs. Keep the live winner and all causal
-- heads; Common must still reconstruct the original wire "before" value.
local observationSkew=10
local function IncludeObservation(state,key,id,span)
    local op=Operation(state,id)
    if not op or op.kind~="raid.observe" or op.resolution then return false end
    local record=Record(state,key,id)
    local m=record and record.value
    if type(m)~="table" or record.deleted or record.pendingCheckpoint or type(m.name)~="string" or "member:"..string.lower(m.name)~=key
        or type(m.joinedAt)~="number" or m.leftAt~=nil and (type(m.leftAt)~="number" or m.leftAt<m.joinedAt) then return false end
    local first=span.first
    if not first then
        span.first=m;span.minJoin=m.joinedAt;span.maxJoin=m.joinedAt;span.minLeave=m.leftAt;span.maxLeave=m.leftAt
    else
        if (m.leftAt==nil)~=(first.leftAt==nil) then return false end
        for field,value in pairs(m) do
            if field~="joinedAt" and field~="leftAt" and first[field]~=value then return false end
        end
        for field in pairs(first) do if m[field]==nil then return false end end
        span.minJoin=math.min(span.minJoin,m.joinedAt);span.maxJoin=math.max(span.maxJoin,m.joinedAt)
        if span.maxJoin-span.minJoin>observationSkew then return false end
        if m.leftAt then
            span.minLeave=math.min(span.minLeave,m.leftAt);span.maxLeave=math.max(span.maxLeave,m.leftAt)
            if span.maxLeave-span.minLeave>observationSkew or span.minLeave<span.maxJoin then return false end
        end
    end
    if Later(op,span.latest) then span.latest=op;span.winner=record end
    return true
end
local function ReconciledRecord(value,heads,blocked)
    if value then value={revision=value.revision,value=value.value,deleted=value.deleted,pendingCheckpoint=value.pendingCheckpoint}
    elseif blocked then value={deleted=true} end
    if value then value.conflicted=blocked and true or nil;value.heads=heads end
    return value
end
local function LiveRaid(state,raid)
    -- Deletion preserves the last live lifecycle for historical eligibility.
    -- Its saved-history corrections still require explicit conflict resolution.
    if deletedRaids[raid]==nil then
        deletedRaids[raid]=false
        for key,heads in pairs(raid.heads or {}) do if string.find(key,"^raid:session%-deleted:") and next(heads) then deletedRaids[raid]=true;break end end
    end
    if deletedRaids[raid] then return false end
    local id=Latest(state,raid.heads and raid.heads["raid:lifecycle"])
    local value=id and Record(state,"raid:lifecycle",id)
    return value and value.value=="active" and not value.deleted
end
local function Rebuild(state,raid)
    local multi=0;for _,heads in pairs(raid.heads or {}) do local count=0;for _ in pairs(heads) do count=count+1 end;if count>1 then multi=multi+1 end end;multiCounts[raid]=multi
    liveRaids[raid]=LiveRaid(state,raid) and true or false
    if liveRaids[raid] then
        raid.conflicts={};raid.records={}
        for key,heads in pairs(raid.heads) do
            local id=Latest(state,heads);local value=id and Record(state,key,id)
            if value then raid.records[key]={revision=value.revision,value=value.value,deleted=value.deleted,pendingCheckpoint=value.pendingCheckpoint,heads=Sorted(heads)} end
        end
        RefreshAuditIndex(state,raid);return
    end
    if not auditIndexes[raid] then auditIndexes[raid]=AuditIndex(state,raid) end
    local blocked,links,observations={},{},{}
    for key,heads in pairs(raid.heads) do
        local ids=Sorted(heads)
        local first=Record(state,key,ids[1]);local different=false
        for index=2,table.getn(ids) do
            local other=Record(state,key,ids[index])
            if other.deleted~=first.deleted or not J.Equal(other.value,first.value) then different=true;break end
        end
        if different and string.find(key,"^member:") then
            local span={}
            for _,id in ipairs(ids) do if not IncludeObservation(state,key,id,span) then span=nil;break end end
            if span then observations[key]=span.winner;different=false end
        end
        if different then
            local base=C.Common(state,key,ids)
            local branch={}
            local pending=Copy(ids)
            while table.getn(pending)>0 do
                local id=table.remove(pending)
                if not branch[id] and not (base and id==base.revision) then
                    branch[id]=true
                    local change=Change(state,id,key)
                    for _,parent in ipairs(change and Parents(change) or {}) do table.insert(pending,parent) end
                end
            end
            local root=ids[1]
            for id in pairs(branch) do
                blocked[id]=true;links[id]=links[id] or {};links[root]=links[root] or {}
                links[id][root]=true;links[root][id]=true
            end
        end
    end
    for _,id in ipairs(raid.operationIds) do
        local operation=Operation(state,id)
        local endsSession=EndsSessionOnly(operation)
        for _,change in ipairs(operation.changes) do
            for _,parent in ipairs(Parents(change)) do
                -- An explicit session stop does not decide disputed loot/SR values.
                if blocked[parent] and not endsSession then
                    blocked[id]=true;links[id]=links[id] or {};links[parent]=links[parent] or {}
                    links[id][parent]=true;links[parent][id]=true
                end
            end
        end
    end
    raid.conflicts={}
    local visited={}
    for _,root in ipairs(Sorted(blocked)) do
        if not visited[root] then
            local stack={root};local component,keys={},{ }
            while table.getn(stack)>0 do
                local id=table.remove(stack)
                if not visited[id] then
                    visited[id]=true;component[id]=true
                    for _,change in ipairs(Operation(state,id).changes) do keys[change.key]=true end
                    for peer in pairs(links[id] or {}) do if not visited[peer] then table.insert(stack,peer) end end
                end
            end
            local ids=Sorted(component)
            local frontier={}
            for key in pairs(keys) do for id in pairs(raid.heads[key] or {}) do frontier[id]=true end end
            -- Variants stay owned by immutable operations. The conflict index
            -- stores causal identity only; UI reads one requested value lazily.
            local conflict={id=ids[1],heads=Sorted(frontier),operationIds=ids,keys=Sorted(keys)}
            raid.conflicts[conflict.id]=conflict
        end
    end
    raid.records={}
    for key,heads in pairs(raid.heads) do
        local candidates={};local seen={};local hadBlocked=false
        local pending=Sorted(heads)
        while table.getn(pending)>0 do
            local id=table.remove(pending)
            if not seen[id] then
                seen[id]=true
                if blocked[id] then
                    hadBlocked=true
                    local change=Change(state,id,key)
                    for _,parent in ipairs(change and Parents(change) or {}) do table.insert(pending,parent) end
                else candidates[id]=true end
            end
        end
        local value=not hadBlocked and observations[key] or C.Common(state,key,Sorted(candidates))
        raid.records[key]=ReconciledRecord(value,Sorted(heads),hadBlocked)
    end
    RefreshAuditIndex(state,raid)
end
-- The client scheduler opts into these continuations. Public offline journal
-- readers retain their synchronous contract; raid events never drain history.
local function EqualJob(left,right)
    local job={stack={{left=left,right=right}},equal=true}
    function job:Step()
        local frame=self.stack[table.getn(self.stack)]
        if not frame then return true,self.equal end
        if frame.phase==nil then
            if frame.left==frame.right then table.remove(self.stack)
            elseif type(frame.left)~=type(frame.right) or type(frame.left)~="table" then self.equal=false;self.stack={};return true,false
            else frame.phase="left" end
        elseif frame.phase=="left" then
            local key,value=next(frame.left,frame.key);frame.key=key
            if key==nil then frame.phase="right";frame.key=nil
            elseif frame.right[key]==nil then self.equal=false;self.stack={};return true,false
            else table.insert(self.stack,{left=value,right=frame.right[key]}) end
        else
            local key=next(frame.right,frame.key);frame.key=key
            if key==nil then table.remove(self.stack)
            elseif frame.left[key]==nil then self.equal=false;self.stack={};return true,false end
        end
        return false
    end
    return job
end
local function SortJob(values)
    local job={values=values,scratch={},width=1,start=1}
    function job:Step()
        local count=table.getn(self.values)
        if self.width>=count then return true,self.values end
        if not self.i then
            if self.start>count then
                self.values,self.scratch=self.scratch,self.values;self.width=self.width*2;self.start=1
            else
                self.i=self.start;self.j=math.min(count+1,self.start+self.width);self.mid=self.j-1
                self.finish=math.min(count,self.start+self.width*2-1);self.out=self.start
            end
        elseif self.out>self.finish then self.start=self.start+self.width*2;self.i=nil
        else
            if self.i<=self.mid and (self.j>self.finish or self.values[self.i]<self.values[self.j]) then
                self.scratch[self.out]=self.values[self.i];self.i=self.i+1
            else self.scratch[self.out]=self.values[self.j];self.j=self.j+1 end
            self.out=self.out+1
        end
        return false
    end
    return job
end
local function SortSetJob(set)
    local job={values={},set=set}
    function job:Step()
        if self.child then return self.child:Step() end
        local key=next(self.set,self.cursor);self.cursor=key
        if key then table.insert(self.values,key) else self.child=SortJob(self.values) end
        return false
    end
    return job
end
local NewCommonJob
NewCommonJob=function(state,key,heads)
    local first=Record(state,key,heads[1])
    local job={phase="same",heads=heads,index=2,first=first}
    function job:Step()
        if self.child then
            local done,value=self.child:Step()
            if not done then return false end
            self.child=nil
            if self.wait=="same" then
                if not value then self.phase="ancestors";self.index=1;self.sets={};self.stack={} else self.index=self.index+1 end
            elseif self.wait=="choose" then
                if value then self.index=self.index+1 else self.child=NewCommonJob(state,key,self.best);self.wait="nested" end
            elseif self.wait=="sort" then self.best=value;self.phase="choose";self.index=2;self.first=Record(state,key,value[1])
            else return true,value end
            return false
        end
        if self.phase=="same" then
            if table.getn(heads)==0 then return true,nil end
            if self.index>table.getn(heads) then return true,self.first end
            local other=Record(state,key,heads[self.index])
            if not other or not self.first or other.pendingCheckpoint or self.first.pendingCheckpoint or other.deleted~=self.first.deleted then
                self.phase="ancestors";self.index=1;self.sets={};self.stack={}
            else self.child=EqualJob(self.first.value,other.value);self.wait="same" end
        elseif self.phase=="ancestors" then
            if not self.sets[self.index] then self.sets[self.index]={};table.insert(self.stack,heads[self.index]) end
            local id=table.remove(self.stack)
            if id then
                local set=self.sets[self.index]
                if not set[id] then
                    set[id]=true;local change=Change(state,id,key)
                    for _,parent in ipairs(change and Parents(change) or {}) do if not set[parent] then table.insert(self.stack,parent) end end
                end
            elseif self.index==table.getn(heads) then self.common=self.sets[1];self.index=2;self.phase="intersect"
            else self.index=self.index+1 end
        elseif self.phase=="intersect" then
            if self.index>table.getn(heads) then self.phase="dominated";self.cursor=nil;self.dominated={}
            else
                local id=next(self.common,self.cursor);self.cursor=id
                if not id then self.index=self.index+1;self.cursor=nil
                elseif not self.sets[self.index][id] then self.common[id]=nil end
            end
        elseif self.phase=="dominated" then
            local id=next(self.common,self.cursor);self.cursor=id
            if not id then self.phase="best";self.cursor=nil;self.best={}
            else local change=Change(state,id,key);for _,parent in ipairs(change and Parents(change) or {}) do self.dominated[parent]=true end end
        elseif self.phase=="best" then
            local id=next(self.common,self.cursor);self.cursor=id
            if id then if not self.dominated[id] then table.insert(self.best,id) end
            elseif table.getn(self.best)==0 then return true,nil
            else self.child=SortJob(self.best);self.wait="sort" end
        else
            if self.index>table.getn(self.best) then return true,self.first end
            local other=Record(state,key,self.best[self.index])
            if not other or not self.first then return true,nil end
            if other.pendingCheckpoint or self.first.pendingCheckpoint then return true,{pendingCheckpoint=true} end
            if other.deleted~=self.first.deleted then self.child=NewCommonJob(state,key,self.best);self.wait="nested"
            else self.child=EqualJob(other.value,self.first.value);self.wait="choose" end
        end
        return false
    end
    return job
end
local function AuditJob(state,raid,conflicts,operationIds)
    local job={phase="pending",pending={},changes={},conflicts=conflicts,cursor=nil,ordered={},visited={},stack={},index=1}
    function job:Step()
        if self.phase=="pending" then
            if self.conflict then
                local id=(self.conflict.operationIds or self.conflict.heads)[self.conflictIndex];self.conflictIndex=self.conflictIndex+1
                if id then self.pending[id]=true else self.conflict=nil end
            else
                local id,conflict=next(self.conflicts,self.cursor);self.cursor=id
                if id then self.conflict=conflict;self.conflictIndex=1 else self.phase="order" end
            end
        elseif self.phase=="order" then
            local item=table.remove(self.stack)
            if item then
                local operation=Operation(state,item.id)
                if item.expanded then if operation and operation.resolution then table.insert(self.ordered,item.id) end
                elseif operation and not self.visited[item.id] then
                    self.visited[item.id]=true;table.insert(self.stack,{id=item.id,expanded=true})
                    for _,change in ipairs(operation.changes) do for _,parent in ipairs(Parents(change)) do if not self.visited[parent] then table.insert(self.stack,{id=parent}) end end end
                end
            else
                local id=operationIds[self.index];self.index=self.index+1
                if not id then self.phase="apply";self.index=table.getn(self.ordered)
                else
                    local operation=state.operations[id] or state.bootstrapAnchors and state.bootstrapAnchors[id]
                    if operation and operation.resolution then table.insert(self.stack,{id=id}) end
                end
            end
        elseif self.phase=="equal" then
            local done,same=self.equal:Step()
            if done then
                local status=not self.rejected and same and "accepted" or "rejected"
                local strength=self.rejected and 1 or 2;self.changes[self.parent]=self.changes[self.parent] or {}
                local previous=self.changes[self.parent][self.change.key]
                if not previous or strength>previous.strength then self.changes[self.parent][self.change.key]={status=status,strength=strength} end
                self.phase="parents"
            end
        elseif self.phase=="parents" then
            local parent=self.parents[self.parentIndex];self.parentIndex=self.parentIndex+1
            if parent then
                self.parent=parent;local value=Record(state,self.change.key,parent)
                if value and value.deleted==self.change.deleted then self.equal=EqualJob(value.value,self.change.value)
                else self.equal=EqualJob({},false) end
                self.phase="equal"
            else self.changeIndex=self.changeIndex+1;self.phase="changes" end
        elseif self.phase=="changes" then
            local change=self.operation.changes[self.changeIndex]
            if not change then self.index=self.index-1;self.phase="apply"
            else
                self.change=change;local own=self.changes[self.operation.id] and self.changes[self.operation.id][change.key]
                self.rejected=own and own.status=="rejected";self.parents=Parents(change);self.parentIndex=1;self.phase="parents"
            end
        else
            local id=self.ordered[self.index]
            if not id then return true,{pending=self.pending,changes=self.changes} end
            self.operation=Operation(state,id)
            if self.pending[id] then self.index=self.index-1 else self.changeIndex=1;self.phase="changes" end
        end
        return false
    end
    return job
end
local function DeferredState(state)
    local own=deferred[state]
    if not own then own={raids={},audits={},common={},commonOrder={},contexts={},contextOrder={},completed={}};deferred[state]=own end
    return own
end
local function CacheCommon(own,state,key,heads,value)
    local signature=key.."\030"..table.concat(heads,"\031")
    if not own.common[signature] then table.insert(own.commonOrder,signature) end
    local operation=Operation(state,heads[1])
    own.common[signature]={done=true,value=value,raidId=operation and operation.raidId}
end
local function InvalidateCommon(own,state,raid)
    local firstId=(raid.operationIds or {})[1] or raid.bootstrapLatest
    local operation=firstId and Operation(state,firstId);local raidId=operation and operation.raidId
    for position=table.getn(own.commonOrder),1,-1 do
        local signature=own.commonOrder[position];local item=own.common[signature]
        if item and item.raidId==raidId then own.common[signature]=nil;table.remove(own.commonOrder,position) end
    end
end
function C.SetDeferred(state,enabled)
    C.Ensure(state)
    if enabled then DeferredState(state)
    elseif C.HasPending(state) then return false,"reconciliation-pending"
    else deferred[state]=nil end
    return true
end
function C.Common(state,key,heads)
    local own=deferred[state]
    if not own or table.getn(heads)<=1 then return ImmediateCommon(state,key,heads) end
    -- The common two-officer fork has one identical direct parent. No graph
    -- traversal or scheduled retry is needed for its next live correction.
    local change=Change(state,heads[1],key);local parents=change and Parents(change) or {}
    if table.getn(parents)==1 then
        local same=true
        for index=2,table.getn(heads) do
            local other=Change(state,heads[index],key);local bases=other and Parents(other) or {}
            if table.getn(bases)~=1 or bases[1]~=parents[1] then same=false;break end
        end
        if same then return Record(state,key,parents[1]) end
    end
    local signature=key.."\030"..table.concat(heads,"\031")
    local known=own.common[signature]
    if known and known.done then return known.value end
    if not known then
        local operation=Operation(state,heads[1])
        known={job=NewCommonJob(state,key,heads),raidId=operation and operation.raidId};own.common[signature]=known;table.insert(own.commonOrder,signature)
    end
    return {pendingReconcile=true}
end
function C.BeginReconcile(state,raidOrId)
    local raid=type(raidOrId)=="table" and raidOrId or state.raids[raidOrId]
    if not raid then return nil,"missing-raid" end
    local firstId=(raid.operationIds or {})[1] or raid.bootstrapLatest
    local first=firstId and Operation(state,firstId)
    local raidId=type(raidOrId)=="string" and raidOrId or first and first.raidId
    local own=DeferredState(state)
    if own.raids[raid] then return own.raids[raid] end
    local job={phase="live",records={},conflicts={},keys={},blocked={},links={},observations={},dependents={},opIds={},opSeen={},cursor=nil,version=raid.stateRevision or 0,multi=0}
    local function Link(a,b)
        job.links[a]=job.links[a] or {};job.links[b]=job.links[b] or {};job.links[a][b]=true;job.links[b][a]=true
    end
    function job:Step(limit)
        limit=math.max(1,math.min(128,math.floor(tonumber(limit) or 32)))
        for unit=1,limit do
            self.work=(self.work or 0)+1
            if self.version~=(raid.stateRevision or 0) or raidId and state.raids[raidId]~=raid then own.raids[raid]=nil;return true,nil,"reconciliation-changed" end
            if self.child then
                local done,value=self.child:Step()
                if done then
                    self.child=nil
                    if self.wait=="different" then
                        if value then self.headIndex=self.headIndex+1;self.phase="different"
                        elseif string.find(self.key,"^member:") then self.phase="observation";self.span={};self.headIndex=1
                        else self.child=NewCommonJob(state,self.key,self.ids);self.wait="base" end
                    elseif self.wait=="base" then
                        CacheCommon(own,state,self.key,self.ids,value)
                        if self.observations[self.key] then self.phase="disputed"
                        else self.base=value;self.branch={};self.stack=Copy(self.ids);self.phase="branch" end
                    elseif self.wait=="ids" then self.ids=value;self.headIndex=2;self.first=Record(state,self.key,value[1]);self.phase="different"
                    elseif self.wait=="componentIds" then self.componentIds=value;self.child=SortJob(self.componentKeys);self.wait="componentKeys"
                    elseif self.wait=="componentKeys" then self.componentKeys=value;self.frontier={};self.keyIndex=1;self.phase="frontier"
                    elseif self.wait=="frontier" then
                        self.conflicts[self.componentIds[1]]={id=self.componentIds[1],heads=value,operationIds=self.componentIds,keys=self.componentKeys}
                        self.phase="components"
                    elseif self.wait=="recordHeads" then self.ids=value;self.stack=Copy(value);self.seen={};self.candidates={};self.hadBlocked=false;self.phase="candidates"
                    elseif self.wait=="candidates" then self.child=NewCommonJob(state,self.key,value);self.wait="value"
                    elseif self.wait=="value" then
                        self.records[self.key]=ReconciledRecord(value,self.ids,self.hadBlocked)
                        self.phase="records"
                    elseif self.wait=="audit" then self.audit=value;self.phase="publish" end
                end
            elseif self.phase=="live" then
                local key,heads=next(raid.heads or {},self.cursor);self.cursor=key
                if key then
                    table.insert(self.keys,key);local count=0;for _ in pairs(heads) do count=count+1 end;if count>1 then self.multi=self.multi+1 end
                    if string.find(key,"^raid:session%-deleted:") and next(heads) then self.deleted=true end
                else
                    local id=Latest(state,raid.heads and raid.heads["raid:lifecycle"]);local value=id and Record(state,"raid:lifecycle",id)
                    self.live=not self.deleted and value and value.value=="active" and not value.deleted or false
                    self.index=1;self.phase=self.live and "liveRecords" or "disputed"
                end
            elseif self.phase=="liveRecords" then
                local key=self.keys[self.index];self.index=self.index+1
                if key then
                    local heads=raid.heads[key];local id=Latest(state,heads);local value=id and Record(state,key,id)
                    if value then self.records[key]={revision=value.revision,value=value.value,deleted=value.deleted,pendingCheckpoint=value.pendingCheckpoint,heads=Sorted(heads)} end
                else self.phase="auditStart" end
            elseif self.phase=="disputed" then
                local key=self.keys[self.index];self.index=self.index+1
                if not key then self.phase="operations";self.index=1
                else
                    local heads=raid.heads[key];local id=next(heads)
                    if id and next(heads,id) then self.key=key;self.child=SortSetJob(heads);self.wait="ids" end
                end
            elseif self.phase=="different" then
                local other=Record(state,self.key,self.ids[self.headIndex])
                if self.headIndex>table.getn(self.ids) then CacheCommon(own,state,self.key,self.ids,self.first);self.phase="disputed"
                elseif not other or not self.first or other.deleted~=self.first.deleted then self.child=NewCommonJob(state,self.key,self.ids);self.wait="base"
                else self.child=EqualJob(other.value,self.first.value);self.wait="different" end
            elseif self.phase=="observation" then
                local id=self.ids[self.headIndex];self.headIndex=self.headIndex+1
                if not id or not IncludeObservation(state,self.key,id,self.span) then
                    if not id then self.observations[self.key]=self.span.winner end
                    self.span=nil;self.child=NewCommonJob(state,self.key,self.ids);self.wait="base"
                end
            elseif self.phase=="branch" then
                local id=table.remove(self.stack)
                if id then
                    if not self.branch[id] and not (self.base and id==self.base.revision) then
                        self.branch[id]=true;self.blocked[id]=true;Link(id,self.ids[1]);local change=Change(state,id,self.key)
                        for _,parent in ipairs(change and Parents(change) or {}) do table.insert(self.stack,parent) end
                    end
                else self.phase="disputed" end
            elseif self.phase=="operations" then
                local id=(raid.operationIds or {})[self.index];self.index=self.index+1
                if not id then self.phase="anchors";self.cursor=nil
                elseif not self.opSeen[id] then self.opSeen[id]=true;table.insert(self.opIds,id) end
            elseif self.phase=="anchors" then
                local id,operation=next(state.bootstrapAnchors or {},self.cursor);self.cursor=id
                if not id then self.phase="edges";self.index=1;self.changeIndex=1
                elseif operation.raidId==raidOrId or operation.raidId and state.raids[operation.raidId]==raid then
                    if not self.opSeen[id] then self.opSeen[id]=true;table.insert(self.opIds,id) end
                end
            elseif self.phase=="edges" then
                local id=self.opIds[self.index];local operation=id and Operation(state,id)
                if not id then self.phase="seed";self.cursor=nil;self.queue={};self.queueIndex=1
                elseif not operation or EndsSessionOnly(operation) then self.index=self.index+1;self.changeIndex=1
                else
                    local change=operation.changes[self.changeIndex];self.changeIndex=self.changeIndex+1
                    if not change then self.index=self.index+1;self.changeIndex=1
                    else for _,parent in ipairs(Parents(change)) do self.dependents[parent]=self.dependents[parent] or {};self.dependents[parent][id]=true end end
                end
            elseif self.phase=="seed" then
                local id=next(self.blocked,self.cursor);self.cursor=id
                if id then table.insert(self.queue,id) else self.phase="propagate";self.parent=nil end
            elseif self.phase=="propagate" then
                if not self.parent then self.parent=self.queue[self.queueIndex];self.queueIndex=self.queueIndex+1;self.cursor=nil end
                if not self.parent then self.phase="components";self.cursor=nil;self.visited={}
                else
                    local id=next(self.dependents[self.parent] or {},self.cursor);self.cursor=id
                    if not id then self.parent=nil
                    else Link(id,self.parent);if not self.blocked[id] then self.blocked[id]=true;table.insert(self.queue,id) end end
                end
            elseif self.phase=="components" then
                local id=next(self.blocked,self.cursor);self.cursor=id
                if not id then self.phase="records";self.index=1
                elseif not self.visited[id] then self.stack={id};self.componentIds={};self.componentKeySet={};self.componentKeys={};self.phase="component" end
            elseif self.phase=="component" then
                local id=table.remove(self.stack)
                if not id then self.child=SortJob(self.componentIds);self.wait="componentIds"
                elseif not self.visited[id] then
                    self.visited[id]=true;table.insert(self.componentIds,id);local operation=Operation(state,id)
                    for _,change in ipairs(operation and operation.changes or {}) do
                        if not self.componentKeySet[change.key] then self.componentKeySet[change.key]=true;table.insert(self.componentKeys,change.key) end
                    end
                    self.componentPeer=id;self.peerCursor=nil;self.phase="componentPeers"
                end
            elseif self.phase=="componentPeers" then
                local peer=next(self.links[self.componentPeer] or {},self.peerCursor);self.peerCursor=peer
                if peer then if not self.visited[peer] then table.insert(self.stack,peer) end else self.phase="component" end
            elseif self.phase=="frontier" then
                local key=self.componentKeys[self.keyIndex];self.keyIndex=self.keyIndex+1
                if key then for id in pairs(raid.heads[key] or {}) do self.frontier[id]=true end
                else self.child=SortSetJob(self.frontier);self.wait="frontier" end
            elseif self.phase=="records" then
                local key=self.keys[self.index];self.index=self.index+1
                if key then
                    local heads=raid.heads[key];local id=next(heads)
                    if id and not next(heads,id) and not self.blocked[id] then
                        local value=Record(state,key,id)
                        if value then self.records[key]={revision=value.revision,value=value.value,deleted=value.deleted,pendingCheckpoint=value.pendingCheckpoint,heads={id}} end
                    else self.key=key;self.child=SortSetJob(heads);self.wait="recordHeads" end
                else self.phase="auditStart" end
            elseif self.phase=="candidates" then
                local id=table.remove(self.stack)
                if not id and not self.hadBlocked and self.observations[self.key] then
                    self.records[self.key]=ReconciledRecord(self.observations[self.key],self.ids,false);self.phase="records"
                elseif not id then self.child=SortSetJob(self.candidates);self.wait="candidates"
                elseif not self.seen[id] then
                    self.seen[id]=true
                    if self.blocked[id] then self.hadBlocked=true;local change=Change(state,id,self.key);for _,parent in ipairs(change and Parents(change) or {}) do table.insert(self.stack,parent) end
                    else self.candidates[id]=true end
                end
            elseif self.phase=="auditStart" then
                self.child=AuditJob(state,raid,self.conflicts,self.live and raid.operationIds or self.opIds);self.wait="audit"
            else
                raid.records=self.records;raid.conflicts=self.conflicts;liveRaids[raid]=self.live and true or false
                multiCounts[raid]=self.multi
                deletedRaids[raid]=self.deleted and true or false
                if auditIndexes[raid] then raid.logStatusRevision=(raid.logStatusRevision or 0)+1 end
                auditIndexes[raid]=self.audit;raid.stateRevision=(raid.stateRevision or 0)+1
                if raidId then table.insert(own.completed,raidId) end
                own.raids[raid]=nil;self.done=true;return true,raid
            end
        end
        return false
    end
    own.raids[raid]=job
    return job
end
function C.IsReconciling(state,raidOrId)
    local own=deferred[state];local raid=type(raidOrId)=="table" and raidOrId or state.raids[raidOrId]
    return own and own.raids[raid]~=nil or false
end
function C.HeadRecord(state,key,id) return Record(state,key,id) end
-- nil means a cold legacy raid has not been inspected yet. Callers can retain
-- their existing bounded fallback instead of forcing a history scan here.
function C.GetSessionDeleted(state,raidOrId)
    local raid=type(raidOrId)=="table" and raidOrId or state.raids[raidOrId]
    return raid and deletedRaids[raid]
end
function C.HasPending(state,raidId)
    local own=deferred[state];if not own then return false end
    local raid=raidId and state.raids[raidId]
    if raidId then
        if raid and (own.raids[raid] or own.audits[raid]) then return true end
    elseif next(own.raids) or next(own.audits) then return true end
    for _,id in ipairs(own.contextOrder) do
        local item=own.contexts[id]
        if item and not item.done and (not raidId or item.raidId==raidId) then return true end
    end
    for _,signature in ipairs(own.commonOrder) do
        local item=own.common[signature]
        if item and not item.done and (not raidId or item.raidId==raidId) then return true end
    end
    return false
end
function C.RequestAudit(state,raid)
    local own=deferred[state]
    if not own then RefreshAuditIndex(state,raid);return end
    if not own.raids[raid] and not own.audits[raid] then own.audits[raid]={job=AuditJob(state,raid,raid.conflicts or {},raid.operationIds or {}),revision=raid.stateRevision or 0,count=table.getn(raid.operationIds or {})} end
end
function C.StepPending(state,budget,preferredRaidId)
    local own=deferred[state];if not own then return 0 end
    budget=math.max(1,math.min(128,math.floor(tonumber(budget) or 32)))
    local work,auditChanged=0,false
    while work<budget do
        local used=false
        local preferred=preferredRaidId and state.raids[preferredRaidId]
        if preferred and own.raids[preferred] then own.raids[preferred]:Step(1);used=true end
        for _,signature in ipairs(own.commonOrder) do
            local item=own.common[signature]
            if not used and item and not item.done and (not preferredRaidId or item.raidId==preferredRaidId) then item.done,item.value=item.job:Step();if item.done then item.job=nil end;used=true;break end
        end
        if not used then local raid,job=next(own.raids);if job then job:Step(1);used=true end end
        if not used then
            for _,id in ipairs(own.contextOrder) do
                local item=own.contexts[id]
                if item and not item.done and (not preferredRaidId or item.raidId==preferredRaidId) then item.done,item.value=item.job:Step();if item.done then item.job=nil end;used=true;break end
            end
        end
        if not used then
            for _,signature in ipairs(own.commonOrder) do
                local item=own.common[signature]
                if item and not item.done then item.done,item.value=item.job:Step();if item.done then item.job=nil end;used=true;break end
            end
        end
        if not used then
            for _,id in ipairs(own.contextOrder) do
                local item=own.contexts[id]
                if item and not item.done then item.done,item.value=item.job:Step();if item.done then item.job=nil end;used=true;break end
            end
        end
        if not used then
            local raid,item=next(own.audits)
            if item then
                if item.revision~=(raid.stateRevision or 0) or item.count~=table.getn(raid.operationIds or {}) then own.audits[raid]=nil;C.RequestAudit(state,raid)
                else
                    local done,value=item.job:Step()
                    if done then
                        auditIndexes[raid]=value;raid.logStatusRevision=(raid.logStatusRevision or 0)+1;own.audits[raid]=nil
                        auditChanged=true
                    end
                end
                used=true
            end
        end
        if not used then break end;work=work+1
    end
    while table.getn(own.commonOrder)>64 do
        local signature=own.commonOrder[1];if not own.common[signature].done then break end
        table.remove(own.commonOrder,1);own.common[signature]=nil
    end
    while table.getn(own.contextOrder)>64 do
        local id=own.contextOrder[1];if not own.contexts[id].done then break end
        table.remove(own.contextOrder,1);own.contexts[id]=nil
    end
    local completed=own.completed;own.completed={}
    return work,completed,auditChanged
end
function C.Ensure(state)
    if initialized[state] then return end
    if state.causalModel~=1 then
        for _,raid in pairs(state.raids) do raid.heads={};raid.operationIds={} end
        local visited={}
        for _,id in ipairs(Sorted(state.operations)) do
            local pending={{id=id}}
            while table.getn(pending)>0 do
                local item=table.remove(pending);local operation=Operation(state,item.id)
                if item.expanded then
                    AddHeads(state.raids[operation.raidId],operation)
                elseif not visited[item.id] and operation then
                    visited[item.id]=true;table.insert(pending,{id=item.id,expanded=true})
                    for _,change in ipairs(operation.changes) do for _,parent in ipairs(Parents(change)) do if not visited[parent] then table.insert(pending,{id=parent}) end end end
                end
            end
        end
    end
    for _,operation in pairs(state.operations) do
        if not operation.compacted then
            for _,change in ipairs(operation.changes) do
                if change.base and Operation(state,change.base) and Operation(state,change.base).compacted then
                    C.RememberBase(state,change.base,change.key,change.before,change.beforeDeleted)
                end
            end
        end
    end
    if state.causalModel~=1 or state.liveConflictPolicy~=1 then for _,raid in pairs(state.raids) do Rebuild(state,raid) end end
    state.liveConflictPolicy=1
    state.causalModel=1
    initialized[state]=true
end
function C.Refresh(state,raid)
    raid.stateRevision=(raid.stateRevision or 0)+1
    local own=deferred[state]
    if own then
        own.raids[raid]=nil;own.audits[raid]=nil;InvalidateCommon(own,state,raid)
        C.BeginReconcile(state,raid)
    else Rebuild(state,raid) end
end
function C.PublishMarker(state,operation)
    local raid=state.raids[operation.raidId]
    AddHeads(raid,operation)
end
function C.Publish(state,operation)
    local raid=state.raids[operation.raidId]
    raid.stateRevision=(raid.stateRevision or 0)+1
    local own=deferred[state]
    if own and own.raids[raid] then
        for _,change in ipairs(operation.changes) do if string.find(change.key,"^raid:session%-deleted:") then deletedRaids[raid]=true end end
        AddHeads(raid,operation);own.raids[raid]=nil;own.audits[raid]=nil;C.BeginReconcile(state,operation.raidId);return
    end
    local live=liveRaids[raid]
    if live==nil then live=LiveRaid(state,raid);liveRaids[raid]=live and true or false end
    local hasConflicts=raid.conflicts and next(raid.conflicts)~=nil
    local needsRebuild=false
    local structural,concurrent=false,false
    for _,change in ipairs(operation.changes) do
        if change.key=="raid:lifecycle" or string.find(change.key,"^raid:session%-deleted:") then needsRebuild=true;structural=true end
        if string.find(change.key,"^raid:session%-deleted:") then deletedRaids[raid]=true end
        if raid.records[change.key] and raid.records[change.key].conflicted then needsRebuild=true end
        local heads=raid.heads and raid.heads[change.key]
        local parents={};for _,id in ipairs(Parents(change)) do parents[id]=true end
        for id in pairs(heads or {}) do if not parents[id] then needsRebuild=true;concurrent=true end end
    end
    -- Live concurrent edits only change their own records. Keep unrelated
    -- loot indexes intact; ending/deleting still reconciles the whole history.
    local livePatch=live and not structural and not (raid.conflicts and next(raid.conflicts))
    -- A lifecycle label does not require traversing an uncontested history.
    -- New session multipart seeds must remain usable within the same action.
    if structural and not concurrent and not hasConflicts and (multiCounts[raid]==0 or not next(raid.heads or {})) then needsRebuild=false end
    if needsRebuild and not livePatch and not auditIndexes[raid] and not deferred[state] then auditIndexes[raid]=AuditIndex(state,raid) end
    AddHeads(raid,operation)
    if structural and not needsRebuild then liveRaids[raid]=LiveRaid(state,raid) and true or false end
    if needsRebuild and not livePatch then
        if deferred[state] then C.BeginReconcile(state,raid) else Rebuild(state,raid) end
    else
        for _,change in ipairs(operation.changes) do
            local heads=raid.heads[change.key]
            if not needsRebuild then
                raid.records[change.key]={revision=operation.id,value=change.value,deleted=change.deleted,heads={operation.id}}
            else
                local revision=Latest(state,heads)
                local value=revision==operation.id and change or Record(state,change.key,revision)
                if value then raid.records[change.key]={revision=revision,value=value.value,deleted=value.deleted,pendingCheckpoint=value.pendingCheckpoint,heads=Sorted(heads)} end
            end
        end
        if operation.resolution then C.RequestAudit(state,raid) end
    end
end
function J.GetConflicts(db,raidId,offset,limit)
    local state,reason=J.Ensure(db);if not state then return nil,reason end;C.Ensure(state)
    local raid=state.raids[raidId];local ids=Sorted(raid and raid.conflicts)
    offset=math.max(0,math.floor(tonumber(offset) or 0));limit=math.max(1,math.min(50,math.floor(tonumber(limit) or 10)))
    local page={}
    for index=offset+1,math.min(table.getn(ids),offset+limit) do
        local conflict=raid.conflicts[ids[index]]
        table.insert(page,{id=conflict.id,heads=Copy(conflict.heads),keys=Copy(conflict.keys),recordCount=table.getn(conflict.keys)})
    end
    return page,table.getn(ids)
end
function J.GetConflict(db,raidId,id)
    local state,reason=J.Ensure(db);if not state then return nil,reason end;C.Ensure(state)
    local raid=state.raids[raidId];local conflict=raid and raid.conflicts and raid.conflicts[id]
    if not conflict then return nil end
    local result={id=id,heads=Copy(conflict.heads),keys=Copy(conflict.keys),records={}}
    for _,key in ipairs(conflict.keys) do
        if deferred[state] then C.Common(state,key,Sorted(raid.heads[key])) end
        local record={key=key,base=Copy(raid.records[key]),variants={}}
        for _,revision in ipairs(Sorted(raid.heads[key])) do
            local value=Record(state,key,revision);local operation=Operation(state,revision)
            table.insert(record.variants,{revision=revision,author=operation.author,timestamp=operation.timestamp,value=Copy(value.value),deleted=value.deleted})
        end
        table.insert(result.records,record)
    end
    return result
end
function J.GetConflictRecord(db,raidId,id,recordIndex,variantIndex)
    local state,reason=J.Ensure(db);if not state then return nil,reason end;C.Ensure(state)
    local raid=state.raids[raidId];local conflict=raid and raid.conflicts and raid.conflicts[id]
    if not conflict then return nil end
    local key=conflict.keys[recordIndex]
    local result={id=conflict.id,heads=Copy(conflict.heads),recordCount=table.getn(conflict.keys)}
    if key then
        local ids=Sorted(raid.heads[key]);local revision=ids[variantIndex or 1]
        if deferred[state] then C.Common(state,key,ids) end
        result.record={key=key,base=Copy(raid.records[key]),variantCount=table.getn(ids)}
        if revision then
            local operation=Operation(state,revision);local value=Record(state,key,revision)
            result.record.variant={revision=revision,author=operation.author,timestamp=operation.timestamp,value=Copy(value.value),deleted=value.deleted}
        end
    end
    return result
end
function J.Resolve(db,raidId,conflictId,choices,detail,expectedHeads)
    local conflict=J.GetConflict(db,raidId,conflictId)
    if not conflict then return false,"conflict-no-longer-exists" end
    if not expectedHeads or not J.Equal(expectedHeads,conflict.heads) then return false,"conflict-changed" end
    if type(choices)~="table" or table.getn(choices)~=table.getn(conflict.keys) then return false,"resolve-all-records" end
    local selected={};for _,choice in ipairs(choices) do if type(choice)~="table" or selected[choice.key] then return false,"invalid-resolution" end;selected[choice.key]=true end
    for _,key in ipairs(conflict.keys) do if not selected[key] then return false,"resolve-all-records" end end
    return J.Commit(db,raidId,"conflict.resolve",choices,detail or {subject=raidId},true,true)
end

-- State-first import owns materialized heads before historical payloads arrive.
-- Hydrating covered ancestry must not make obsolete operations current again.
function C.PublishHistorical(state,operation)
    local raid=state.raids[operation.raidId]
    raid.operationIds=raid.operationIds or {};table.insert(raid.operationIds,operation.id)
    auditIndexes[raid]=nil
end
function C.InstallState(state,raid,policy)
    initialized[state]=true
    if deferred[state] then InvalidateCommon(deferred[state],state,raid) end
    if policy then deletedRaids[raid]=policy.deleted and true or false;multiCounts[raid]=policy.multi or 0 end
    liveRaids[raid]=LiveRaid(state,raid) and true or false
    auditIndexes[raid]=nil
end
function C.MissingContext(state,raid,operation)
    if not raid or not raid.stateBootstrap then return {} end
    local ending=false;local changes={}
    for _,change in ipairs(operation.changes or {}) do
        changes[change.key]=change
        if change.key=="raid:lifecycle" and (change.deleted or change.value~="active") or string.find(change.key,"^raid:session%-deleted:") then ending=true end
    end
    if LiveRaid(state,raid) and not ending then return {} end
    if ending then for key,heads in pairs(raid.heads or {}) do if not changes[key] and table.getn(Sorted(heads))>1 then changes[key]={key=key,force=true} end end end
    local missing,seen={},{}
    for _,change in pairs(changes) do
        local heads=raid.heads and raid.heads[change.key] or {}
        local bases={};for _,id in ipairs(Parents(change)) do bases[id]=true end
        local concurrent=change.force
        for id in pairs(heads) do if not bases[id] then concurrent=true end end
        if concurrent then
            local stack={};for id in pairs(heads) do table.insert(stack,id) end
            for id in pairs(bases) do table.insert(stack,id) end
            while table.getn(stack)>0 do
                local id=table.remove(stack)
                if not seen[id] then
                    seen[id]=true;local own=Change(state,id,change.key)
                    if not own then missing[id]=true
                    else for _,parent in ipairs(Parents(own)) do table.insert(stack,parent) end end
                end
            end
        end
    end
    return Sorted(missing)
end
local ImmediateMissingContext=C.MissingContext
function C.MissingContext(state,raid,operation)
    local own=deferred[state]
    if not own or not raid or not raid.stateBootstrap then return ImmediateMissingContext(state,raid,operation) end
    local ending,concurrent=false,false
    local changes={}
    for _,change in ipairs(operation.changes or {}) do
        changes[change.key]=change
        if change.key=="raid:lifecycle" and (change.deleted or change.value~="active") or string.find(change.key,"^raid:session%-deleted:") then ending=true end
        local heads=raid.heads and raid.heads[change.key]
        local head=heads and next(heads)
        if head and (head~=change.base or next(heads,head)) then concurrent=true end
    end
    if LiveRaid(state,raid) and not ending then return {} end
    -- A current linear change needs no ancestry walk. Active-session
    -- deletion still checks all forked fields before preserving history.
    if not concurrent and (not ending or multiCounts[raid]==0) then return {} end
    local version=tostring(raid.stateRevision or 0)..":"..tostring(state.bootstrapAnchorRevision or 0)..":"..table.getn(raid.operationIds or {})
    local known=own.contexts[operation.id]
    if known and known.version==version then return known.done and known.value or {pendingReconcile=true} end
    local job={phase=ending and "keys" or "changes",changes=changes,missing={}}
    function job:Step()
        if self.child then
            local done,value=self.child:Step();if done then return true,value end;return false
        end
        if self.phase=="keys" then
            local key,heads=next(raid.heads or {},self.cursor);self.cursor=key
            if not key then self.phase="changes";self.cursor=nil
            elseif not self.changes[key] then
                local first=next(heads);if first and next(heads,first) then self.changes[key]={key=key,force=true} end
            end
        elseif self.phase=="changes" then
            local key,change=next(self.changes,self.cursor);self.cursor=key
            if not key then self.child=SortSetJob(self.missing)
            else
                local heads=raid.heads and raid.heads[key] or {};local bases={};for _,id in ipairs(Parents(change)) do bases[id]=true end
                local concurrent=change.force;for id in pairs(heads) do if not bases[id] then concurrent=true end end
                if concurrent then
                    self.key=key;self.stack={};self.seen={};for id in pairs(heads) do table.insert(self.stack,id) end;for id in pairs(bases) do table.insert(self.stack,id) end
                    self.phase="walk"
                end
            end
        else
            local id=table.remove(self.stack)
            if not id then self.phase="changes"
            elseif not self.seen[id] then
                self.seen[id]=true;local change=Change(state,id,self.key)
                if not change then self.missing[id]=true else for _,parent in ipairs(Parents(change)) do table.insert(self.stack,parent) end end
            end
        end
        return false
    end
    if not known then table.insert(own.contextOrder,operation.id) end
    own.contexts[operation.id]={job=job,version=version,raidId=operation.raidId}
    return {pendingReconcile=true}
end
