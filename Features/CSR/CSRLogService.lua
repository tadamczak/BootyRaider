local Raider=BootyRaider
local CSR=Raider.Services.CSR
local Log={}
Raider.Services.CSRLog=Log

local function IsAddition(operation)
    if operation.kind=="raid.end" then return true end
    if operation.kind~="raid.save" then return false end
    if operation.detail and operation.detail.csrEnabled then return true end
    for _,change in ipairs(operation.changes) do
        if change.key=="saved:flags" and change.value and change.value.csrEnabled then return true end
    end
    return false
end

local function Order(a,b)
    if a.timestamp~=b.timestamp then return a.timestamp>b.timestamp end
    if a.origin==b.origin then return a.sequence>b.sequence end
    return a.origin>b.origin
end

function Log.Begin(db)
    local journal=Raider.Services.RaidJournal
    local state,reason=journal.Ensure(db)
    if not state then return nil,reason end
    local operations,anchors=state.operations,state.bootstrapAnchors or {}
    local epoch,anchorEpoch=journal.GetOperationEpoch(state),state.bootstrapAnchorRevision
    local rows,firstSave={},{}
    local source,key=operations,nil
    local job={}
    function job:IsCurrent()
        return state==db.raidJournal and epoch==journal.GetOperationEpoch(state) and anchorEpoch==state.bootstrapAnchorRevision
    end
    function job:Step(budget)
        if not self:IsCurrent() then return true,nil,"source-changed" end
        for index=1,budget do
            local item
            key,item=next(source,key)
            if not key then
                if source==operations then source=anchors
                else return true,{rows=rows,firstSave=firstSave} end
            elseif (source==operations or not operations[key]) and CSR.IsTrackedOperation(item) then
                table.insert(rows,item)
                if IsAddition(item) then
                    local earlier=firstSave[item.raidId]
                    if not earlier or Order(earlier,item) then firstSave[item.raidId]=item end
                end
            end
        end
        return false
    end
    return job
end

local captions={
    ["csr.rules"]="Changed CSR rules",["csr.archive"]="Archived CSR",["csr.activate"]="Activated CSR",
    ["raid.save"]="Updated raid CSR",["raid.end"]="Ended CSR raid",["raid.edit"]="Edited raid CSR",["raid.metadata"]="Changed CSR raid details",
    ["raid.statistic.delete"]="Removed raid from CSR",["raid.flags"]="Changed CSR eligibility"
}

local function RulesFields(settings)
    if type(settings)~="table" or not CSR.ValidatePolicy(settings.policy) then return nil end
    local fields={["Archive after (days)"]=settings.policy.decayDays,["Apply to existing CSR"]=settings.applyToExisting}
    for _,rank in ipairs(CSR.POLICY_RANKS) do
        fields[string.upper(string.sub(rank,1,1))..string.sub(rank,2).." points"]=settings.policy.pointsByRank[rank]
    end
    return fields
end

function Log.Prepare(result)
    table.sort(result.rows,Order)
end

function Log.Page(result,offset,limit)
    local page={}
    if not result then return page,0,"Loading CSR Log…" end
    for index=offset+1,math.min(table.getn(result.rows),offset+limit) do
        local operation=result.rows[index]
        local detail=operation.detail or {}
        local caption=result.firstSave[operation.raidId]==operation and "Added raid to CSR" or captions[operation.kind]
        local context=detail.subject
        if detail.raidName and (operation.kind=="csr.archive" or operation.kind=="csr.activate") then
            context=detail.raidName.." · "..tostring(detail.subject or "")
        end
        table.insert(page,{
            id=operation.id,timestamp=operation.timestamp,author=operation.author,kind=operation.kind,
            caption=caption,detail={subject=context,item=detail.item},
            loadChanges=function()
                if operation.kind=="csr.rules" then
                    return {{key="CSR rules",before=RulesFields(detail.before),value=RulesFields(operation.changes[1].value)}}
                end
                if operation.kind=="csr.archive" or operation.kind=="csr.activate" then
                    local value=operation.changes[1].value
                    return {{key="CSR source",before={item=value.item,["Archived"]=not value.archived},value={item=value.item,["Archived"]=value.archived}}}
                end
                return operation.changes
            end
        })
    end
    return page,table.getn(result.rows)
end
