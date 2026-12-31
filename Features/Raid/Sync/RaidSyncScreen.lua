local Raider = BootyRaider
local UI = Raider.UI.ComponentsAPI
local Sync = Raider.Modules.RaidSync
local Details = Raider.Services.RaidRecordDetails
local serial = 0
local minimumRowHeight, rowGap = 26, 2
local raidPageLimit = 50 -- RaidReplicaService accepts up to 50 records per read.

local function Label(parent,text,x,y,width,height)
    local label=UI.CreateLabel(parent,nil,"OVERLAY","GameFontHighlightSmall")
    label:SetPoint("TOPLEFT",parent,"TOPLEFT",x,y);label:SetWidth(width)
    label:SetJustifyH("LEFT");label:SetJustifyV("TOP");label:SetText(text or "")
    if height then label:SetHeight(height) end
    return label
end
local function SetVisible(widget,visible)
    if visible then
        if not widget:IsShown() then widget:Show() end
    elseif widget:IsShown() then widget:Hide() end
end
local function LayoutPoint(widget,point,anchor,relativePoint,x,y)
    local oldPoint,oldAnchor,oldRelativePoint,oldX,oldY=widget:GetPoint(1)
    if oldPoint==point and oldAnchor==anchor and oldRelativePoint==relativePoint and oldX==x and oldY==y then return end
    widget:ClearAllPoints()
    widget:SetPoint(point,anchor,relativePoint,x,y)
end
local function LayoutWidth(widget,width)
    if widget:GetWidth()~=width then widget:SetWidth(width) end
end
local function LayoutHeight(widget,height)
    if widget:GetHeight()~=height then widget:SetHeight(height) end
end
local function Dialog(parent,title,width,height,minWidth,minHeight)
    local frame=UI.CreateContainer(nil,UIParent)
    frame:SetWidth(width);frame:SetHeight(height);frame:SetPoint("CENTER",UIParent,"CENTER",0,0)
    if frame.SetClampedToScreen then frame:SetClampedToScreen(true) end
    frame.title=UI.CreateHeading(frame,title,3,"gold","raids")
    frame.close=UI.CreateWindowButton(frame,nil,"close")
    UI.Window.StyleProjectDialog(frame,"raids")
    if Raider.Artwork and title ~= "Raid synchronization" then Raider.Artwork.AttachWindow(frame) end
    if UI.WindowStack then UI.WindowStack.SetOwner(frame,parent) end
    frame.close:SetScript("OnClick",function() frame:Hide() end)
    local sizes=Raider.Database.Ensure().raidDialogSizes or {};Raider.Database.Ensure().raidDialogSizes=sizes
    local saved=sizes[title] or {}
    if title=="Resolve raid conflict" and saved.layoutVersion~=2 then saved={layoutVersion=2};sizes[title]=saved end
    UI.Window.MakeResizable(frame,{minWidth=minWidth or (title=="Raid synchronization" and 500 or width),minHeight=minHeight or height,width=saved.width,height=saved.height,
        save=function(w,h) sizes[title]={width=w,height=h,layoutVersion=2} end})
    frame:Hide();return frame
end
local function Button(parent,text,x,y,width,callback)
    local button=UI.CreateButton(parent,nil,text,width,22)
    button:SetPoint("TOPLEFT",parent,"TOPLEFT",x,y);button:SetScript("OnClick",callback)
    UI.AttachGoldHoverBorder(button,0.35,0.35,0.35,1)
    return button
end
local function SetSyncActionIcon(button,key)
    if not button.bootyActionIcon then
        button.bootyActionAlign="LEFT";button.bootyLabelJustify="LEFT"
        button.bootyCaptionBottomInset=0;button.bootyLabelInsets={26,4}
    end
    UI.SetActionButtonIcon(button,key)
end
local function PageArrow(parent,direction,x,y,callback)
    local icon=UI.ClassicAsset("Icons\\chevron_"..direction..".tga")
    local button=UI.CreateIconButton(parent,nil,icon,22,4,UI.Theme.colors.goldIcon)
    button:SetPoint("TOPLEFT",parent,"TOPLEFT",x,y);button:SetScript("OnClick",callback)
    UI.AttachGoldHoverBorder(button,0.35,0.35,0.35,1)
    return button
end
local function Timestamp(value)
    return type(value)=="number" and date("%Y-%m-%d %H:%M:%S",value) or "Unknown time"
end
local function Trim(value) return string.gsub(string.gsub(value or "","^%s+",""),"%s+$","") end
local function Copy(value)
    if type(value)~="table" then return value end
    local result={};for key,item in pairs(value) do result[key]=Copy(item) end;return result
end
local function Describe(value,indent,lines)
    if type(value)~="table" then table.insert(lines,indent..tostring(value==nil and "(none)" or value));return end
    local keys={};for key in pairs(value) do table.insert(keys,key) end
    table.sort(keys,function(a,b) return tostring(a)<tostring(b) end)
    if table.getn(keys)==0 then table.insert(lines,indent.."(empty)") end
    for _,key in ipairs(keys) do
        if type(value[key])=="table" then table.insert(lines,indent..tostring(key)..":");Describe(value[key],indent.."  ",lines)
        else table.insert(lines,indent..tostring(key)..": "..tostring(value[key])) end
    end
end
function Sync.FormatValue(value,deleted)
    if deleted then return "(deleted)" end
    local lines={};Describe(value,"",lines);return table.concat(lines,"\n")
end
local itemLabels={}
local function Item(value,knownName)
    local reference=Raider.Services.ItemReference
    local itemId=reference and reference.Id(value)
    if itemId then
        if not itemLabels[itemId] and GetItemInfo(itemId) then itemLabels[itemId]=UI.GetItemLabel(itemId) end
        local fallback=knownName or (type(value)=="string" and string.find(value,"|h",1,true) and reference.Name(value))
        return itemLabels[itemId] or (fallback and ("["..fallback.."]") or ("[Item "..itemId.."]"))
    end
    return reference and reference.Name(value) or tostring(value or "None")
end
local function Field(text)
    local c=UI.Theme.colors.goldText
    return string.format("|cff%02x%02x%02x",math.floor(c[1]*255),math.floor(c[2]*255),math.floor(c[3]*255))..text.."|r "
end
local pauseLabels={
    combat="Resumes after combat",
    ["raid-group"]="Sync for other raids resumes after leaving the raid group.",
    ["higher-priority"]="Another raid has priority",
    ["remote-policy"]="Waiting for the other officer to resume",
    ["directory-not-ready"]="Waiting for the guild roster",
    ["officer-unavailable"]="Waiting for an officer with the missing data",
}
local emptyProgress={}
local function OfficerPhase(peer)
    local reason=peer.reasonLabel
    if peer.compatible==false then return reason or "Incompatible addon" end
    if peer.syncState=="stopped" then return reason or "Sync turned off" end
    if peer.syncState=="interrupted" then return reason or "Sync interrupted" end
    if peer.syncState=="error" then return reason or "Sync error" end
    if peer.status=="Connecting" then return "Connecting" end
    if peer.available then return "Connected" end
    return "Offline"
end
local function OfficerSummary(count)
    return tostring(count)..(count==1 and " officer connected." or " officers connected.")
end
local function OfficerHasIssue(peer)
    return peer.compatible==false or peer.syncState=="interrupted" or peer.syncState=="error" or peer.syncState=="stopped"
end
local function OfficerDiagnostic(peer)
    return OfficerHasIssue(peer) and type(peer.message)=="string" and peer.message~="" and peer.message or nil
end
local emptyRtt={}
local function OfficerRttChanged(peer,previous)
    if not peer.available or peer.compatible==false then return false end
    local rtt,old=peer.rtt or emptyRtt,previous.rtt or emptyRtt
    return rtt.meanMs~=old.meanMs
end
local turboChoices={{value=0,text="Normal"},{value=1,text="Turbo 1.5×",rate="1,536 B/s"},{value=2,text="Turbo 2×",rate="2,048 B/s"}}
local emptyTurbo={}
local turboReasons={ ["no-peer"]="A compatible officer must be online.",
    ["no-reply"]="The officer did not respond.",declined="The officer declined Turbo.",expired="The Turbo agreement expired.",
    connection="The Turbo agreement ended.",retry="Three transfer retries restored the normal limit.",paused="Waiting for the guild roster.",
    ["awaiting-response"]="Waiting for the officer's reply.",
    ["awaiting-peer-opt-in"]="Waiting for the officer to select Turbo.",
    ["awaiting-ack"]="Waiting for confirmation of the Turbo limit." }
local function TurboChanged(status,previous)
    local turbo,old=status.turbo or emptyTurbo,previous.turbo or emptyTurbo
    if turbo.mode~=old.mode or turbo.requested~=old.requested or turbo.state~=old.state
        or turbo.activeCount~=old.activeCount or turbo.reason~=old.reason then return true end
    local peers,before=turbo.peers or emptyTurbo,old.peers or emptyTurbo
    if table.getn(peers)~=table.getn(before) then return true end
    for index,peer in ipairs(peers) do
        if peer.name~=before[index].name or peer.mode~=before[index].mode or peer.state~=before[index].state
            or peer.reason~=before[index].reason then return true end
    end
    return false
end
local function DescribeTurbo(turbo)
    local lines={}
    if turbo.state=="active" then
        local count=turbo.activeCount or 0
        table.insert(lines,tostring(count)..(count==1 and " Turbo link" or " Turbo links"))
    elseif turbo.state=="pending" then
        local waiting=turboReasons[turbo.reason] or "Waiting for another officer to opt into Turbo."
        local requested=turboChoices[(turbo.requested or 0)+1]
        table.insert(lines,requested and requested.value>0 and requested.text.." selected. "..waiting or waiting)
    elseif turbo.state=="unavailable" and (turbo.requested or 0)>0 then
        local instruction="Choose Normal to clear your selection."
        local reason=turboReasons[turbo.reason]
        table.insert(lines,reason and reason.." "..instruction or instruction)
    else return turboReasons[turbo.reason] end
    for _,peer in ipairs(turbo.peers or emptyTurbo) do
        local choice=turboChoices[peer.mode+1]
        local detail=choice and choice.rate or turboReasons[peer.reason]
        if detail then table.insert(lines,peer.name.." · "..detail) end
    end
    return table.concat(lines,"\n")
end
local syncInProgress={["Checking…"]=true,Queued=true,["Sending…"]=true,["Receiving…"]=true,["Applying…"]=true,
    ["Syncing…"]=true,["Retrying…"]=true,["Waiting for transfer"]=true,["Waiting for updates"]=true}
local function StableSyncStatus(status)
    return syncInProgress[status.syncStatus] and "Synchronizing" or status.syncStatus
end
local overallLabels={checking="Checking for changes",syncing="Synchronizing raids",paused="Synchronization paused",["history-incomplete"]="History incomplete",
    waiting="Waiting for officers",interrupted="Sync interrupted",["up-to-date"]="Up to date",
    disabled="Synchronization off",error="Sync error"}
local transferLabels={preparing="Preparing data",sending="Sending",receiving="Receiving",applying="Applying updates"}
local progressTones={syncing="active",paused="paused",interrupted="error",error="error",["up-to-date"]="complete"}
local activeTransferPhases={sending=true,receiving=true,applying=true,retrying=true}
local overallKinds={current="Raid snapshots and updates",history="Raid history",mixed="Raid data and history"}
local raidStatusDescription="Check which raids are shared, review conflicts, or compare with the open raid. Sync runs automatically."
local function IsGroupSyncLimited(progress)
    return progress.state=="paused" and progress.pauseReason=="raid-group"
end
local function HasMeasurement(done,total)
    return type(done)=="number" and done>=0 and type(total)=="number" and total>0 and done<=total
end
local function ProgressRaid(status)
    local progress=status.overall or emptyProgress
    if IsGroupSyncLimited(progress) or progress.state~="syncing" and progress.state~="paused" then return end
    local transfer=progress.transfer
    local id,name,kind,weight,multiple
    if transfer and transfer.raidId then id,name,kind,weight=transfer.raidId,transfer.raidName,transfer.kind,3 end
    for _,peer in ipairs(status.peers or {}) do
        local activity=peer.activity
        if peer.available and activity and activity.raidId and (progress.state=="paused" or activity.phase~="paused") then
            local score=(activeTransferPhases[activity.phase] or activity.unit) and 2 or 1
            if not weight or score>weight then
                id,name,kind,weight,multiple=activity.raidId,activity.raidName,activity.kind,score,false
            elseif id==activity.raidId then name=activity.raidName or name
            elseif score==weight then multiple=true end
        end
    end
    if multiple then return "Multiple raids" end
    return name,kind
end
local function ReadProgressMeasurement(status)
    local progress=status.overall or emptyProgress
    if IsGroupSyncLimited(progress) then return end
    local done,total=progress.done,progress.total
    local measured=HasMeasurement(done,total)
    if progress.state=="up-to-date" then
        if measured and done==total then return done,total,"raids" end
        return 1,1
    end
    local active=progress.state=="syncing" or progress.state=="paused"
    if measured and (done>0 or not active) then return done,total,"raids" end
    local transfer=active and progress.transfer
    if transfer and HasMeasurement(transfer.done,transfer.total) then return transfer.done,transfer.total end
    if measured then return done,total,"raids" end
end
local function PositiveRate(value)
    return type(value)=="number" and value>0 and value-value==0 and value or nil
end
local function ReadThroughput(status)
    local progress=status.overall or emptyProgress
    if progress.state~="syncing" or (progress.phase~="sending" and progress.phase~="receiving" and progress.phase~="exchanging") then return end
    local throughput=status.throughput or emptyProgress
    return PositiveRate(throughput.sent),PositiveRate(throughput.received)
end
local function FormatRate(rate)
    if rate>=1024 then return string.format("%.1f KiB/s",rate/1024) end
    if rate<1 then return "<1 B/s" end
    return string.format("%.0f B/s",rate)
end
local function SetProgressBar(bar,status,name,kind,sent,received)
    local progress=status.overall or emptyProgress
    local limited=IsGroupSyncLimited(progress)
    local caption=limited and "Active raid sync enabled" or progress.state=="syncing" and transferLabels[progress.phase] or overallLabels[progress.state]
        or StableSyncStatus(status) or overallLabels.waiting
    local done,total,unit=ReadProgressMeasurement(status)
    local counter
    if total then
        counter=tostring(math.floor(100*done/total)).."%"
        if unit then counter=counter.." · "..done.."/"..total.." "..unit end
    end
    if kind=="history" and (progress.phase=="sending" or progress.phase=="receiving") then caption=caption.." history" end
    if progress.sendRecipient then
        if progress.phase~="sending" then caption=caption.." · Sending" end
        caption=caption.." to "..progress.sendRecipient
        if (progress.sendRecipientCount or 0)>1 then caption=caption.." +"..(progress.sendRecipientCount-1) end
    end
    if name then caption=caption.." · "..name
    elseif kind=="snapshot" and progress.state=="syncing" then caption=caption.." · Raid snapshot" end
    if sent or received then caption=FormatRate((sent or 0)+(received or 0)).." · "..caption end
    local value,maximum=done or 0,total or 1
    if UI.ProgressBar.SetStatus then
        UI.ProgressBar.SetStatus(bar,caption,counter,value,maximum,limited and "neutral" or progressTones[progress.state] or "neutral")
    else
        bar:SetMinMaxValues(0,maximum);bar:SetValue(value)
        bar.text:SetText(counter and (caption.." · "..counter) or caption)
    end
end
local function ReadSavedMember(key,value,deleted,raidId,revision)
    if deleted or type(value)~="table" or value.contentVersion~=2 or not string.find(key or "","saved:member:") then return value end
    local audit=Raider.Services.RaidAudit
    if not audit or not audit.ResolveSavedMember then return nil,"missing-saved-reference" end
    return audit.ResolveSavedMember(Raider.Database.Ensure(),raidId,value,revision)
end
local function SavedDataPending(reason)
    return reason=="missing-saved-reference" or reason=="checkpoint-required"
end
local function ReadFailure(reason)
    if SavedDataPending(reason) then return "History is still downloading." end
    return "Saved data is unavailable. Please send the Sync log."
end
local function RecordFields(key,value,deleted)
    if deleted or type(value)~="table" then return end
    key=key or ""
    if string.sub(key,1,8)=="archive:" then key=string.sub(key,9) end
    if string.sub(key,1,3)=="sr:" then
        local item=value.items and value.items[1]
        return {{"Player:",value.name or string.sub(key,4)},
            {"Reserved item:",items=item and {{reference=item}} or nil},
            {"Loot rights exception:",value.exception and "Yes" or "No"}}
    elseif string.sub(key,1,5)=="loot:" then
        local quantity=tostring(value.count or 1)..(value.historyKey and ("\nAward reference: "..tostring(value.historyKey)) or "")
        return {{"Recipient:",value.recipient or "Unknown"},{"Item:",items={{reference=value.item}}},{"Quantity:",quantity}}
    elseif string.find(key,"^saved:member:") then
        local reserves,loot={},{}
        for _,entry in ipairs(value.srItems or {}) do table.insert(reserves,{reference=entry.itemId or entry.name,name=entry.name}) end
        for _,entry in ipairs(value.lootItems or {}) do
            table.insert(loot,{reference=entry.itemId or entry.name,name=entry.name,suffix=" x"..tostring(entry.count or 1)})
        end
        return {{"Player:",value.name or string.sub(key,14)},{"Soft Reserve:",items=reserves},
            {"Loot received:",items=loot},{"Attendance:",value.attendance or 0}}
    end
end
local recordCaptions={name="Player",raidName="Raid",id="Raid ID",startedAt="Started",savedAt="Last saved",endedAt="Ended",
    exception="Loot rights exception",online="Online",subgroup="Group",raidRank="Raid role",level="Level",class="Class",guildRank="Guild rank"}
local function PlainRecordFields(value,deleted)
    if deleted or type(value)~="table" then return {{"Value:",deleted and "Deleted" or value==nil and "None" or value}} end
    local fields={}
    local function Walk(values,prefix,depth,consumed)
        local keys={};for name in pairs(values) do table.insert(keys,name) end;table.sort(keys,function(a,b)return tostring(a)<tostring(b) end)
        for _,name in ipairs(keys) do
            local v=values[name]
            if consumed then
                local item=tonumber(name) or string.gsub(tostring(name),"^name:","")
                table.insert(fields,{prefix..":",(Item(item) or tostring(item)).." — "..Details.Time(v,"srConsumedAt")})
            else
                local label=Details.Caption(name,recordCaptions)
                local path=prefix=="" and label or prefix.." / "..label
                if type(v)=="table" then
                    if next(v)==nil then table.insert(fields,{path..":","None"})
                    elseif depth<8 then Walk(v,path,depth+1,name=="srConsumedAt") end
                elseif name=="reyCoinItemLink" then
                    table.insert(fields,{path..":",items={{reference=v}}})
                else
                    local text=type(v)=="boolean" and (v and "Yes" or "No") or Details.Time(v,name) or tostring(v)
                    table.insert(fields,{path..":",text})
                end
            end
        end
    end
    Walk(value,"",0,false)
    return table.getn(fields)>0 and fields or {{"Value:","None"}}
end
local function FormatFields(fields)
    local lines={}
    for _,field in ipairs(fields) do
        local value=field[2]
        if field.items then
            local names={}
            for _,entry in ipairs(field.items) do table.insert(names,Item(entry.reference,entry.name)..(entry.suffix or "")) end
            value=table.getn(names)>0 and table.concat(names,", ") or "None"
        end
        table.insert(lines,Field(field[1])..tostring(value))
    end
    return table.concat(lines,"\n\n")
end
local function FormatPlainRecord(value,deleted)
    if deleted or type(value)~="table" then return Sync.FormatValue(value,deleted) end
    return FormatFields(PlainRecordFields(value,deleted))
end
function Sync.FormatRecord(key,value,deleted,raidId,revision)
    local resolved,reason=ReadSavedMember(key,value,deleted,raidId,revision)
    if reason then return Field("Saved data:")..ReadFailure(reason) end
    local fields=RecordFields(key,resolved,deleted)
    return fields and FormatFields(fields) or FormatPlainRecord(resolved,deleted)
end
local function PaneRecord(pane,key,value,deleted,raidId,revision)
    local resolved,reason=ReadSavedMember(key,value,deleted,raidId,revision)
    local reset=pane.key~=key or pane.deleted~=deleted or pane.raidId~=raidId or pane.revision~=revision or not revision and pane.value~=value
    pane.key=key;pane.value=value;pane.deleted=deleted;pane.raidId=raidId;pane.revision=revision
    pane.readFailure=reason
    local fields=not reason and RecordFields(key,resolved,deleted)
    if pane.heading then
        pane:SetFields(fields or (reason and {{"Saved data:",ReadFailure(reason)}} or PlainRecordFields(resolved,deleted)),reset)
    elseif fields then
        pane:SetFields(fields,reset)
    else
        pane:SetText(reason and Field("Saved data:")..ReadFailure(reason) or FormatPlainRecord(resolved,deleted),reset)
    end
end
local function ClearPane(pane)
    pane.value=nil;pane.key=nil;pane.deleted=nil;pane.raidId=nil;pane.revision=nil;pane.readFailure=nil;pane:SetText("",true)
end
local function RecordName(record)
    local key=record.key or "Raid data"
    if string.sub(key,1,8)=="archive:" then key=string.sub(key,9) end
    local value=record.variant and record.variant.value or record.base and record.base.value or record.targetValue or record.sourceValue
    if string.sub(key,1,3)=="sr:" then return "Soft Reserve: "..tostring(type(value)=="table" and value.name or string.sub(key,4)) end
    if string.sub(key,1,5)=="loot:" then return "Loot: "..Item(type(value)=="table" and value.item).." - "..tostring(type(value)=="table" and value.recipient or "Unknown") end
    local names={["raid:metadata"]="Raid details",["raid:lifecycle"]="Raid session status",["raid:rules"]="Loot rules",
        ["raid:loot-rules"]="Loot rules",["import:sr"]="SR import"}
    if string.find(key,"^member:") then return "Raid member: "..tostring(type(value)=="table" and value.name or string.sub(key,8)) end
    if string.find(key,"^saved:member:") then return "Saved raid member: "..tostring(type(value)=="table" and value.name or string.sub(key,14)) end
    if string.find(key,"^entitlement:") then return "Loot eligibility: "..string.sub(key,13) end
    return names[key] or "Raid record: "..key
end
local function Message(controller,text)
    local value=tostring(text or "")
    if controller.message:GetText()==value then return end
    controller.message:SetText(value)
    if controller.messageTooltip and not controller.private then
        SetVisible(controller.messageTooltip,value~="")
        if controller.messageTooltip.RefreshTooltip then controller.messageTooltip:RefreshTooltip() end
    end
end
local function StatusChanged(self,status)
    local previous=self.renderedStatus
    if not previous or (status.dataRevision or status.revision)~=(previous.dataRevision or previous.revision)
        or status.retryAvailable~=previous.retryAvailable or status.raidName~=previous.raidName then return true end
    if self.toggleSync and self.api.IsSyncEnabled and self.syncEnabled~=self.api.IsSyncEnabled() then return true end
    local peers,before=status.peers or {},previous.peers or {}
    if table.getn(peers)~=table.getn(before) then return true end
    local officersChanged=false
    local diagnosticsChanged=false
    for index,peer in ipairs(peers) do
        local old=before[index]
        if peer.name~=old.name or peer.available~=old.available or OfficerPhase(peer)~=OfficerPhase(old) then return true end
        if OfficerRttChanged(peer,old) then officersChanged=true end
        if OfficerDiagnostic(peer)~=OfficerDiagnostic(old) then diagnosticsChanged=true end
    end
    local progress,oldProgress=status.overall or emptyProgress,previous.overall or emptyProgress
    local done,total,unit=ReadProgressMeasurement(status)
    local oldDone,oldTotal,oldUnit=ReadProgressMeasurement(previous)
    local name,kind=ProgressRaid(status)
    local oldName,oldKind=ProgressRaid(previous)
    local sent,received=ReadThroughput(status)
    local oldSent,oldReceived=ReadThroughput(previous)
    local progressChanged=diagnosticsChanged or sent~=oldSent or received~=oldReceived
        or progress.state~=oldProgress.state or progress.phase~=oldProgress.phase or progress.done~=oldProgress.done or progress.total~=oldProgress.total
        or progress.kind~=oldProgress.kind or progress.pauseReason~=oldProgress.pauseReason
        or progress.sendRecipient~=oldProgress.sendRecipient or progress.sendRecipients~=oldProgress.sendRecipients
        or progress.sendRecipientCount~=oldProgress.sendRecipientCount
        or done~=oldDone or total~=oldTotal or unit~=oldUnit or name~=oldName or kind~=oldKind
        or not progress.state and StableSyncStatus(status)~=StableSyncStatus(previous)
    local statuses={}
    if self.raidId then statuses[self.raidId]=status end
    for _,row in ipairs(self.rows) do
        local entry=row.entry
        if entry and not entry.log and not entry.conflict then
            local value=statuses[entry.id] or self.api.GetStatus(entry.id);statuses[entry.id]=value
            if StableSyncStatus(value)~=row.syncState:GetText() or value.conflictsPending~=row.conflictsPending
                or value.historyIncomplete~=row.historyIncomplete then return true,statuses end
        end
    end
    return false,statuses,progressChanged,officersChanged,TurboChanged(status,previous)
end
local function RefreshProgress(self,status)
    local progress=status.overall or emptyProgress
    local name,kind=ProgressRaid(status)
    local scope=kind=="snapshot" and "Raid snapshot" or kind=="history" and "Raid history"
        or kind=="updates" and "Raid updates" or overallKinds[progress.kind]
    local lines={}
    if status.catchingUp then table.insert(lines,"Raid data is incomplete. Conflict counts marked * are provisional.")
    elseif status.historyIncomplete then table.insert(lines,"Current raid data is available. The raid log is still incomplete.") end
    if scope and not IsGroupSyncLimited(progress) then table.insert(lines,scope) end
    if name then table.insert(lines,name) end
    if progress.sendRecipient then table.insert(lines,"Sending to "..(progress.sendRecipients or progress.sendRecipient)) end
    local pause=pauseLabels[progress.pauseReason]
    if pause then table.insert(lines,pause) end
    local sent,received=ReadThroughput(status)
    for _,peer in ipairs(status.peers or emptyProgress) do
        if OfficerHasIssue(peer) then
            local reason=OfficerPhase(peer)
            table.insert(lines,peer.name.." · "..reason)
            local message=OfficerDiagnostic(peer)
            if message and message~=reason then table.insert(lines,message) end
        end
    end
    local detail=lines[1] and table.concat(lines,"\n") or nil
    if self.progressDetail~=detail then
        self.progressDetail=detail
        SetVisible(self.progressTooltip,detail)
        if detail and self.progressTooltip.RefreshTooltip then self.progressTooltip:RefreshTooltip() end
    end
    SetProgressBar(self.progressBar,status,name,kind,sent,received)
end
local function RefreshSyncControls(self,status)
    local frame=self.frame
    if not self.api.IsSyncEnabled or not self.api.SetSyncEnabled then return end
    local enabled=self.api.IsSyncEnabled()
    if not self.toggleSync then
        self.toggleSync=Button(frame,"",10,-36,100,function()
            local ok,reason=self.api.SetSyncEnabled(not self.api.IsSyncEnabled())
            Message(self,ok and "" or reason or "Could not change synchronization.")
            if not ok and self.private then Raider.Runtime.Print(self.message:GetText()) end
            self:Refresh()
        end)
        UI.AttachTooltip(self.toggleSync,"Raid synchronization",function()
            return self.syncEnabled and "Stop sending and receiving raid updates on this character."
                or "Allow this character to synchronize shared raids."
        end)
        if self.api.SetTurboMode then
            local label,modeButton,panel=UI.CreateChoiceField({parent=frame,label="",x=0,y=0,
                buttonOffset=0,width=104,height=68,firstY=-6,step=20,initialText="Normal",choices=turboChoices,
                getValue=function() return self.turboValue or 0 end,
                onSelect=function(mode)
                    if self.private or not self.api.IsSyncEnabled() then return end
                    local choiceStatus=self.api.GetStatus(self.raidId).turbo or emptyTurbo
                    if choiceStatus.state=="unavailable" and (mode~=0 or (choiceStatus.requested or 0)==0) then return end
                    local ok,reason=self.api.SetTurboMode(mode)
                    Message(self,ok and "" or reason or "Could not change synchronization speed.")
                    self:Refresh()
                end})
            label:Hide()
            self.turboMode,self.turboPanel=modeButton,panel
            UI.AttachTooltip(self.turboMode,"Transfer speed",function()
                local summary="Both officers must choose Turbo. Each link uses the lower selected speed."
                return self.turboDetail and summary.."\n"..self.turboDetail or summary
            end,nil,true)
        end
    end
    if enabled~=self.syncEnabled then
        self.syncEnabled=enabled
        self.toggleSync:SetText(enabled and "Stop Sync" or "Start Sync")
        SetSyncActionIcon(self.toggleSync,enabled and "stop" or "start")
        UI.SetButtonEnabled(self.startSync,enabled)
    end
    if not self.turboMode then return end
    local turbo=enabled and status.turbo or emptyTurbo
    local canBoost=enabled and not self.private and turbo.state~="unavailable"
    local canChoose=canBoost or enabled and not self.private and (turbo.requested or 0)>0
    if self.turboEnabled~=canChoose then
        self.turboEnabled=canChoose
        UI.SetButtonEnabled(self.turboMode,canChoose)
    end
    if self.turboOptionsEnabled~=canBoost then
        if not canBoost then SetVisible(self.turboPanel,false) end
        self.turboOptionsEnabled=canBoost
        for index=2,table.getn(self.turboPanel.options) do UI.SetButtonEnabled(self.turboPanel.options[index],canBoost) end
    end
    local value=(turbo.state=="active" and (turbo.requested or turbo.mode) or turbo.state=="pending" and "Pending"
        or turbo.state=="unavailable" and "Turbo") or 0
    if self.turboValue~=value then
        self.turboValue=value
        self.turboMode:RefreshChoiceValues()
    end
    SetVisible(self.turboMode,not self.private)
    if not canChoose then SetVisible(self.turboPanel,false) end
    local detail=DescribeTurbo(turbo)
    if self.turboDetail~=detail then
        self.turboDetail=detail
        if self.turboMode.RefreshTooltip then self.turboMode:RefreshTooltip() end
    end
end
local function TextPane(frame,x,y,width,height,name,tableHeading)
    local host=UI.CreateContainer(nil,frame)
    host:SetPoint("TOPLEFT",frame,"TOPLEFT",x,y);host:SetWidth(width);host:SetHeight(height)
    local body,heading,panel=host
    if tableHeading then
        panel=UI.CreateContainer(nil,host);panel:SetPoint("TOPLEFT",host,"TOPLEFT",0,0)
        UI.ApplyInsetSurface(panel,"inset",true)
        heading=Label(host,tableHeading,7,-4,width-14,18)
        heading:SetJustifyV("MIDDLE")
        body=UI.CreateContainer(nil,host);body:SetPoint("TOPLEFT",host,"TOPLEFT",3,-23)
    end
    local canvas=UI.CreateResponsiveCanvas(body,name)
    local viewport=canvas.layoutViewport
    local text=Label(canvas,"",6,-6,width-12)
    if text.SetWordWrap then text:SetWordWrap(true) end
    if text.SetNonSpaceWrap then text:SetNonSpaceWrap(true) end
    local probe=Label(canvas,"",0,0,1)
    probe:Hide()
    local _,fontSize=text:GetFont()
    local lineHeight=math.max(16,(fontSize or 10)+4)
    local pane={host=host,canvas=canvas,text=text,rows={},heading=heading,panel=panel}

    local function FitItem(row)
        local suffixWidth=row.suffix:GetText()~="" and math.ceil(row.suffix:GetStringWidth()) or 0
        local width=math.max(1,(heading and pane.valueWidth or row:GetWidth())-suffixWidth)
        row.label:SetWidth(width)
        row.suffix:ClearAllPoints()
        row.suffix:SetPoint("TOPLEFT",row.label,"TOPLEFT",math.min(width,math.ceil(row.label:GetStringWidth())),0)
        if row.target then row.target:Fit(row.itemId,width) end
    end

    local function Render()
        local blocks=pane.blocks
        local used=0
        if blocks and not pane.layingOut then
            local top=viewport:GetVerticalScroll()
            local bottom=top+canvas.layoutHeight
            local first,last=1,table.getn(blocks)+1
            while first<last do
                local middle=math.floor((first+last)/2)
                local block=blocks[middle]
                if block.top+block.height<=top then first=middle+1 else last=middle end
            end
            for index=first,table.getn(blocks) do
                local block=blocks[index]
                if block.top>=bottom then break end
                used=used+1
                local row=pane.rows[used]
                if not row then
                    row=UI.CreateContainer(nil,canvas)
                    row.label=Label(row,"",0,0,1)
                    if heading then
                        row.caption=Label(row,"",6,0,1);row.caption:SetTextColor(unpack(UI.Theme.colors.goldText))
                        if row.caption.SetWordWrap then row.caption:SetWordWrap(true) end
                    end
                    row.suffix=Label(row,"",0,0,1)
                    row.suffix:SetWidth(0);row.suffix:SetJustifyV("MIDDLE")
                    if UI.CreateItemNameTarget then
                        row.target=UI.CreateItemNameTarget(row,row.label,function(source,target)
                            UI.ShowItemTooltip(source,target)
                            source.label:SetText(Item(source.reference,source.target.itemName))
                            FitItem(source)
                        end,function(source) UI.HandleItemClick(source.target) end)
                    end
                    pane.rows[used]=row
                end
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT",canvas,"TOPLEFT",heading and 0 or block.item and 14 or 6,-block.top)
                row:SetWidth(math.max(1,pane.contentWidth-(not heading and block.item and 8 or 0)))
                row:SetHeight(block.height)
                if heading then
                    UI.SetAlternatingRowColor(row,nil,block.fieldIndex)
                    row.caption:SetWidth(pane.captionWidth);row.caption:SetHeight(block.height-10)
                    LayoutPoint(row.caption,"TOPLEFT",row,"TOPLEFT",6,-5);row.caption:SetText(block.caption or "")
                    LayoutPoint(row.label,"TOPLEFT",row,"TOPLEFT",pane.captionWidth+12,-5)
                end
                row.label:SetHeight(heading and block.height-10 or block.height)
                row.label:SetJustifyV(not heading and block.item and "MIDDLE" or "TOP")
                row.suffix:SetHeight(heading and lineHeight or row.label:GetHeight())
                if row.label.SetWordWrap then row.label:SetWordWrap(not block.item) end
                if row.label.SetNonSpaceWrap then row.label:SetNonSpaceWrap(not block.item) end
                row.itemId=block.itemId;row.reference=block.reference
                if row.target then row.target.itemId=block.itemId;row.target.itemName=block.itemName end
                row.label:SetText(block.item and Item(block.reference,block.itemName) or block.text)
                row.suffix:SetText(block.suffix or "")
                if heading then
                    row.label:SetWidth(pane.valueWidth);row.suffix:SetWidth(0)
                    if block.item then FitItem(row) elseif row.target then row.target:Fit(nil) end
                else FitItem(row) end
                row:Show()
            end
        end
        for index=used+1,table.getn(pane.rows) do
            local row=pane.rows[index]
            if row.target then
                row.target:Fit(nil);row.target.itemId=nil;row.target.itemName=nil
            end
            row.itemId=nil;row.reference=nil
            row:Hide()
        end
    end

    local previousScroll=viewport:GetScript("OnVerticalScroll")
    viewport:SetScript("OnVerticalScroll",function()
        if previousScroll then previousScroll() end
        if not pane.layingOut then Render() end
    end)

    local function Measure(resolved)
        pane.contentWidth=math.max(1,resolved-(heading and 0 or 12))
        if not pane.blocks then
            text:SetWidth(pane.contentWidth);text:SetHeight(0)
            return UI.MeasureTextHeight(text,pane.contentWidth,true)+12
        end
        local top=heading and 0 or 6
        if heading then
            pane.captionWidth=math.min(pane.naturalCaptionWidth,math.floor(pane.contentWidth*0.40))
            pane.valueWidth=math.max(1,pane.contentWidth-pane.captionWidth-18)
        end
        for _,block in ipairs(pane.blocks) do
            if heading then
                local height=lineHeight
                if block.caption then
                    probe:SetText(block.caption)
                    height=math.max(height,UI.MeasureTextHeight(probe,pane.captionWidth,true))
                end
                if not block.item then
                    probe:SetText(block.text)
                    height=math.max(height,UI.MeasureTextHeight(probe,pane.valueWidth,true))
                end
                block.height=height+10
            elseif block.item then
                block.height=lineHeight
            else
                probe:SetText(block.text)
                block.height=math.max(lineHeight,UI.MeasureTextHeight(probe,pane.contentWidth,true))
            end
            top=top+(block.gap or 0)
            block.top=top
            top=top+block.height
        end
        if heading then pane.tableHeight=top end
        return top+(heading and 0 or 6)
    end
    local function Layout(w,h,reset)
        pane.layingOut=true
        if reset then viewport:SetVerticalScroll(0) end
        local bodyWidth,bodyHeight=w,h
        if heading then
            bodyWidth,bodyHeight=math.max(1,w-6),math.max(1,h-26)
            LayoutWidth(body,bodyWidth);LayoutHeight(body,bodyHeight)
        end
        UI.LayoutResponsiveCanvas(canvas,Measure,nil,bodyWidth,bodyHeight)
        if panel then
            LayoutWidth(panel,w)
            LayoutHeight(panel,math.min(h,(pane.blocks and pane.tableHeight or 0)+26))
        end
        pane.layingOut=false
        Render()
    end
    function pane:SetText(value,reset)
        self.blocks=nil
        text:SetText(value);text:Show()
        Layout(host:GetWidth(),host:GetHeight(),reset)
    end
    function pane:SetFields(fields,reset)
        local blocks={}
        local natural=1
        for index,field in ipairs(fields) do
            local items=field.items
            local withItems=items and table.getn(items)>0
            local value=withItems and "" or tostring(field[2] or "None")
            if heading then
                probe:SetWidth(0);probe:SetText(field[1]);natural=math.max(natural,math.ceil(probe:GetStringWidth()))
                if not withItems then table.insert(blocks,{text=value,caption=field[1],fieldIndex=index}) end
            else table.insert(blocks,{text=Field(field[1])..value,gap=index>1 and 6 or 0}) end
            if withItems then
                for itemIndex,entry in ipairs(items) do
                    table.insert(blocks,{item=true,reference=entry.reference,suffix=entry.suffix,
                        itemId=Raider.Services.ItemReference.Id(entry.reference),itemName=entry.name,
                        caption=heading and itemIndex==1 and field[1] or nil,fieldIndex=index})
                end
            end
        end
        self.blocks=blocks;self.naturalCaptionWidth=natural;text:SetText("");text:Hide()
        Layout(host:GetWidth(),host:GetHeight(),reset)
    end
    function pane:Resize(w,h)
        host:SetWidth(w);host:SetHeight(h)
        if heading then heading:SetWidth(w-14) end
        Layout(w,h)
    end
    return pane
end

-- Manual corrections keep one SR item and its exception together. Every record
-- in an atomic conflict needs a choice before the service publishes any of them.
function Sync.ManualValue(kind,original,fields)
    local value=Copy(original or {})
    local item=Trim(fields.item)
    if item=="" then return nil,"Enter one item name or ID." end
    item=tonumber(item) or item
    if kind=="sr" then
        value.items={item};value.exception=fields.exception==true
        return value
    elseif kind=="loot" then
        local recipient=Trim(fields.recipient)
        local count=tonumber(fields.count)
        if recipient=="" then return nil,"Enter the recipient's nickname." end
        if not count or count<1 or count~=math.floor(count) then return nil,"Quantity must be a positive whole number." end
        value.recipient=recipient;value.item=item;value.count=count
        return value
    end
    return nil,"Choose a complete variant for this conflict."
end

function Sync.Create(parent,api)
    serial=serial+1
    local id=serial
    local frame=Dialog(parent,"Raid synchronization",680,330)
    UI.SetHeadingIcon(frame.title,"refresh")
    local controller={frame=frame,api=api or Raider.Runtime and Raider.Runtime.replica,rows={},offset=0,tab="sessions",
        StatusChanged=StatusChanged,RefreshSyncControls=RefreshSyncControls,RefreshProgress=RefreshProgress}
    controller.message=Label(frame,"",10,-432,820,32)
    controller.message:SetJustifyV("MIDDLE")
    if controller.message.SetWordWrap then controller.message:SetWordWrap(false) end
    controller.messageTooltip=UI.AttachLabelTooltip(frame,controller.message,"Raid synchronization",
        function() return controller.message:GetText() end,{live=true})
    controller.messageTooltip:Hide()
    controller.toolbarDivider=UI.CreateToolbarSurface(frame,true,false)
    controller.toolbarDivider:SetFrameLevel(frame:GetFrameLevel())
    UI.JoinSurfaceEdges(controller.toolbarDivider,true,false,0,0)
    controller.toolbarDivider:Hide()
    controller.empty=Label(frame,"No entries.",14,-128,800,28)
    controller.count=Label(frame,"",80,-462,48,22)
    controller.count:SetJustifyH("CENTER");controller.count:SetJustifyV("MIDDLE")
    controller.previous=PageArrow(frame,"left",10,-458,function()
        if controller.offset>0 then controller.offset=math.max(0,controller.offset-controller.visiblePageSize);controller:Refresh() end
    end)
    controller.next=PageArrow(frame,"right",42,-458,function()
        local nextOffset=controller.offset+controller.visiblePageSize
        if nextOffset<controller.total then controller.offset=nextOffset;controller:Refresh() end
    end)
    controller.retry=Button(frame,"Retry Sync",10,-36,100,function()
        if not controller.retryEnabled or controller.api.IsSyncEnabled and not controller.api.IsSyncEnabled() then return end
        local ok,reason=controller.api.Discover();Message(controller,ok and "Retrying officer synchronization." or reason);controller:Refresh()
    end)
    SetSyncActionIcon(controller.retry,"refresh")
    UI.SetButtonEnabled(controller.retry,false);controller.retryEnabled=false
    controller.tabs={}
    for index,value in ipairs({{"sessions","Raid status","refresh"},{"log","Sync log","rules"},{"connections","Connections","raids"}}) do
        local key=value[1]
        controller.tabs[key]=Button(frame,value[2],10+(index-1)*98,-82,key=="connections" and 112 or 92,function() controller:SelectTab(key) end)
        controller.tabs[key].bootyClassicKeepNormalSurface=true
        controller.tabs[key].bootyHoverTextColor={1,0.82,0.28}
        UI.AttachGoldHoverBorder(controller.tabs[key],0.35,0.35,0.35,1)
        UI.SetClassicButtonIcon(controller.tabs[key],value[3],13,7,0)
    end
    for _,button in pairs(controller.tabs) do button.bootyCaptionBottomInset=0;button.bootyLabelInsets={22,4};UI.ApplyButtonCaptionBaseline(button) end
    controller.officers=Label(frame,"",360,-36,470,36)
    controller.officers:SetJustifyH("RIGHT");controller.officers:SetJustifyV("MIDDLE")
    controller.officers:SetTextColor(unpack(UI.Theme.colors.goldText))
    if controller.officers.SetWordWrap then controller.officers:SetWordWrap(false) end
    controller.officersTooltip=UI.AttachLabelTooltip(frame,controller.officers,"Connection status",
        function() return controller.officersText or OfficerSummary(0) end,{live=true})
    controller.progress=Label(frame,"Sync progress",14,0,100,22)
    controller.progress:SetJustifyV("MIDDLE")
    controller.progress:SetTextColor(unpack(UI.Theme.colors.goldText))
    controller.progressBar=UI.ProgressBar.Create(frame,410,22,true)
    UI.ApplyInsetSurface(controller.progressBar,"inset")
    controller.progressTooltip=UI.AttachLabelTooltip(frame,controller.progressBar,"Sync progress",
        function() return controller.progressDetail or "" end,{live=true})
    controller.progressTooltip:Hide()
    controller.raidStatusDescription=Label(frame,raidStatusDescription,14,0,638)
    controller.headings={}
    for _,title in ipairs({"#","Raid ID","Raid","Status","Sync status","Conflicts","Actions"}) do table.insert(controller.headings,Label(frame,title,10,-112,100,18)) end
    for _,heading in ipairs(controller.headings) do heading:SetTextColor(unpack(UI.Theme.colors.goldText)) end
    controller.selection=Label(frame,"",10,-398,820,24)
    controller.recover=Button(frame,"Join session",10,-400,150,function() end);controller.recover:Hide()
    controller.inspect=Button(frame,"Back to raids",310,-82,110,function() controller.expanded=nil;controller.offset=0;controller:Refresh() end);controller.inspect:Hide()
    controller.startSync=Button(frame,"Enable Sync for this raid",0,0,210,function()
        if controller.api.IsSyncEnabled and not controller.api.IsSyncEnabled() then return end
        local ok,reason=controller.api.SetRaidSyncEnabled(controller.raidId,true)
        if not ok then Raider.Runtime.Print(reason) end
        controller:Refresh()
    end)
    SetSyncActionIcon(controller.startSync,"start");controller.startSync:Hide()
    local function RowAction(row,kind)
        local entry=row.entry;if not entry then return end
        if kind=="stop" then
            local ok,reason=controller.api.SetRaidSyncEnabled(entry.id,false);if not ok then Message(controller,reason) end
        elseif kind=="join" then
            local raidId=entry.id
            local recover=controller.api.BeginRecover or function(id,viewEnded,complete) local ok,reason=controller.api.Recover(id,viewEnded);complete(ok,reason);return ok,reason end
            local ok,reason=recover(raidId,false,function(joined,failure,joinedId)
                if joined then
                    controller.raidId=joinedId or raidId
                    if Raider.Runtime and controller.api==Raider.Runtime.replica then Raider.Runtime.OnRaidJoined(controller.raidId) end
                end
                Message(controller,joined and "Joined raid session. Updates synchronize automatically." or failure);controller:Refresh()
            end)
            if not ok then Message(controller,reason) elseif reason=="pending" then Message(controller,"Preparing raid session…") end
        elseif kind=="reopen" then
            if not controller.reopenDialog then
                local confirm=Dialog(frame,"Reopen raid",420,150);controller.reopenDialog=confirm
                confirm.label=Label(confirm,"",12,-40,396,52)
                confirm.yes=Button(confirm,"Reopen",292,-116,108,function()
                    if confirm.preparing then return end
                    local raidId,revision=confirm.raidId,confirm.revision
                    local finished=false;confirm.preparing=true
                    UI.SetButtonEnabled(confirm.yes,false);UI.SetButtonEnabled(confirm.no,false)
                    local function Finish(joined,failure)
                        if finished then return end;finished=true;confirm.preparing=nil
                        UI.SetButtonEnabled(confirm.yes,true);UI.SetButtonEnabled(confirm.no,true)
                        if joined then controller.raidId=raidId;if confirm.raidId==raidId then confirm:Hide() end end
                        Message(controller,joined and "Raid reopened and joined. Updates synchronize automatically." or failure);controller:Refresh()
                    end
                    local function Recover(viewEnded,complete)
                        local called=false
                        local function CompleteOnce(ok,reason)
                            if called then return end;called=true;complete(ok,reason)
                        end
                        local ok,reason
                        if controller.api.BeginRecover then ok,reason=controller.api.BeginRecover(raidId,viewEnded,CompleteOnce)
                        else ok,reason=controller.api.Recover(raidId,viewEnded);CompleteOnce(ok,reason) end
                        if not ok and not called then CompleteOnce(false,reason) end
                        return ok,reason
                    end
                    local ok,reason=Recover(true,function(prepared,failure)
                        if not prepared then Finish(false,failure);return end
                        local status=controller.api.GetStatus and controller.api.GetStatus(raidId)
                        if status and status.lifecycle=="active" then Finish(true);return end
                        local opened,error=controller.api.Reopen(raidId,revision)
                        if not opened then Finish(false,error);return end
                        Recover(false,Finish)
                    end)
                    if ok and not finished then Message(controller,"Preparing raid session…") end
                end)
                confirm.no=Button(confirm,"Cancel",176,-116,108,function() confirm:Hide() end)
                function confirm:LayoutContent(w,h)
                    self.label:SetWidth(w-24);self.label:SetHeight(h-88)
                    self.yes:ClearAllPoints();self.yes:SetPoint("BOTTOMRIGHT",self,"BOTTOMRIGHT",-28,12)
                    self.no:ClearAllPoints();self.no:SetPoint("RIGHT",self.yes,"LEFT",-8,0)
                end
            end
            local confirm=controller.reopenDialog;confirm.raidId=entry.id;confirm.revision=entry.lifecycleRevision
            confirm.label:SetText("Reopen "..entry.name.." for all officers? To record, choose Resume recording in Session.")
            confirm:Show();confirm:LayoutContent(confirm:GetWidth(),confirm:GetHeight())
            if UI.WindowStack then UI.WindowStack.Raise(confirm,frame) end
        elseif kind=="conflicts" then
            controller.raidId=entry.id;controller.conflictTotal=nil;controller:ShowNextConflict()
        elseif kind=="resolve" then if entry.kind=="merge" then controller:ShowCompare(entry.source) else controller:ShowConflict(entry.conflictId) end
        elseif kind=="compare" then controller:ShowCompare(entry.id,entry.name) end
        controller:Refresh()
    end
    local function CreateRow(index)
        local row=UI.CreateControl(nil,frame)
        row.label=Label(row,"",6,-7,260,20);row.typeLabel=Label(row,"",280,-7,190,20);row.stateLabel=Label(row,"",480,-7,120,20);row.actions={}
        row.number=Label(row,"",0,-7,28,20);row.lifecycle=Label(row,"",0,-7,72,20);row.syncState=Label(row,"",0,-7,160,20)
        row.cells={row.number,row.label,row.typeLabel,row.lifecycle,row.syncState,row.stateLabel}
        for _,cell in ipairs(row.cells) do
            cell:SetJustifyV("MIDDLE");cell:SetHeight(0)
            if cell.SetWordWrap then cell:SetWordWrap(true) end
        end
        for actionIndex,spec in ipairs({{"stop","refresh","Stop Sync for this raid"},{"join","start","Join active raid"},{"reopen","refresh","Reopen and join raid"},{"conflicts","warning","Review conflicting changes"},{"compare","raids","Compare with the open raid"},{"resolve","fix","Resolve this conflict"}}) do
            local kind=spec[1];local button=Button(row,"",600+(actionIndex-1)*32,-3,26,function() RowAction(row,kind) end)
            UI.SetClassicButtonIcon(button,spec[2],14,6,0);UI.AttachTooltip(button,spec[3],spec[3]);row.actions[kind]=button
        end
        UI.StyleSelectableTableRow(row,math.mod(index,2)==0,false)
        UI.AttachTooltip(row,"Raid synchronization",function() return row.fullText or "" end)
        UI.SetAlternatingRowColor(row,nil,index)
        controller.rows[index]=row
    end

    function controller:ShowNextConflict()
        local status=self.api.GetStatus(self.raidId)
        if status.catchingUp then Message(self,"Raid data is incomplete. Review conflicts after synchronization.");return end
        local entries,total=self.api.ListConflicts(self.raidId,0,1)
        if not self.conflictTotal then self.conflictTotal=total;self.conflictPosition=1 end
        local entry=entries and entries[1]
        if entry then if entry.kind=="merge" then self:ShowCompare(entry.source) else self:ShowConflict(entry.id) end else Message(self,"No unresolved conflicts.") end
    end
    local conflict,comparison
    local function ConflictRefresh()
        if not conflict or not conflict:IsShown() then return end
        local data,reason=controller.api.GetConflict(controller.raidId,conflict.conflictId,conflict.recordIndex,1)
        if not data then Message(conflict,reason or "Conflict no longer pending.");UI.SetButtonEnabled(conflict.resolve,false);return end
        conflict.data=data;conflict.heads=conflict.heads or Copy(data.heads)
        local player=string.lower(type(UnitName)=="function" and UnitName("player") or "")
        local own,remote=nil,{}
        for index=1,data.record.variantCount do
            local candidate=controller.api.GetConflict(controller.raidId,conflict.conflictId,conflict.recordIndex,index)
            local variant=candidate and candidate.record.variant
            if variant then
                if string.lower(variant.author or "")==player and not own then own=variant else table.insert(remote,variant) end
            end
        end
        -- Without a local competing edit, our displayed value is the accepted base.
        conflict.leftIsVariant=own~=nil
        own=own or data.record.base or {deleted=true}
        if table.getn(remote)==0 then remote[1]=data.record.variant end
        conflict.remoteIndex=math.min(conflict.remoteIndex or 1,table.getn(remote))
        local incoming=remote[conflict.remoteIndex]
        conflict.leftValue=own;conflict.rightValue=incoming;conflict.remoteCount=table.getn(remote)
        for _,pair in ipairs({{conflict.basePane,own},{conflict.pane,incoming}}) do
            local variant=pair[2]
            PaneRecord(pair[1],data.record.key,variant and variant.value,variant and variant.deleted,controller.raidId,variant and (variant.ownerRevision or variant.revision or variant.id))
            for _,row in ipairs(pair[1].rows) do
                local itemId=row:IsShown() and row.itemId
                if itemId and not GetItemInfo(itemId) and not conflict.requested[itemId] then
                    conflict.requested[itemId]=true;conflict.loader:SetOwner(conflict,"ANCHOR_NONE");conflict.loader:SetHyperlink("item:"..itemId..":0:0:0");conflict.loader:Hide();conflict.itemWait=2
                    break
                end
            end
        end
        conflict.heading:SetText(tostring(controller.conflictPosition or 1).." of "..tostring(controller.conflictTotal or 1).." conflicts — "..RecordName(data.record))
        conflict.left:SetText("Your data");conflict.right:SetText(tostring(incoming and incoming.author or "Officer").." synced data")
        conflict.count:SetText(table.getn(remote)>1 and ("Officer version "..conflict.remoteIndex.." of "..table.getn(remote)) or "")
        if table.getn(remote)>1 then conflict.previous:Show();conflict.next:Show() else conflict.previous:Hide();conflict.next:Hide() end
        UI.SetButtonEnabled(conflict.previous,conflict.remoteIndex>1);UI.SetButtonEnabled(conflict.next,conflict.remoteIndex<table.getn(remote))
        UI.SetClassicButtonSelected(conflict.left,conflict.selection=="left");UI.SetClassicButtonSelected(conflict.right,conflict.selection=="right")
        local selected=conflict.selection=="left" and conflict.basePane or conflict.selection=="right" and conflict.pane
        UI.SetButtonEnabled(conflict.resolve,selected and not selected.readFailure or false)
        conflict.progress:SetText(data.recordCount>1 and ("Change "..conflict.recordIndex.." of "..data.recordCount) or "")
        Message(conflict,"")
        if conflict.itemWait then conflict:SetScript("OnUpdate",function() conflict.itemWait=conflict.itemWait-(arg1 or 0);if conflict.itemWait<=0 then conflict.itemWait=nil;conflict:SetScript("OnUpdate",nil);ConflictRefresh() end end) end
    end
    function controller:ShowConflict(conflictId)
        if not self:IsVisible() then return end
        if not conflict then
            conflict=Dialog(frame,"Resolve raid conflict",620,300);self.conflict=conflict
            conflict.heading=Label(conflict,"",12,-36,596,26);conflict.heading:SetTextColor(unpack(UI.Theme.colors.goldText))
            conflict.left=Button(conflict,"Your data",12,-70,286,function() conflict.selection="left";ConflictRefresh() end)
            conflict.right=Button(conflict,"Synced data",310,-70,298,function() conflict.selection="right";ConflictRefresh() end)
            conflict.basePane=TextPane(conflict,12,-102,286,120,"BootyRaidSyncOwn"..id)
            conflict.pane=TextPane(conflict,310,-102,298,120,"BootyRaidSyncIncoming"..id)
            conflict.requested={};conflict.loader=UI.CreateTooltip("BootyRaidSyncItemLoader"..id,conflict)
            conflict.previous=PageArrow(conflict,"left",310,-228,function() conflict.remoteIndex=conflict.remoteIndex-1;conflict.selection=nil;ConflictRefresh() end)
            conflict.next=PageArrow(conflict,"right",338,-228,function() conflict.remoteIndex=conflict.remoteIndex+1;conflict.selection=nil;ConflictRefresh() end)
            conflict.count=Label(conflict,"",370,-231,236,20)
            conflict.progress=Label(conflict,"",12,-264,300,20)
            conflict.message=Label(conflict,"",12,-288,596,32)
            conflict.resolve=Button(conflict,"Accept",510,-264,98,function()
                if not conflict.data or not conflict.selection then return end
                local pane=conflict.selection=="left" and conflict.basePane or conflict.pane
                if pane.readFailure then return end
                local value=conflict.selection=="left" and conflict.leftValue or conflict.rightValue
                if not value then return end
                conflict.choices[conflict.data.record.key]=(conflict.selection=="right" or conflict.leftIsVariant) and value.revision and {revision=value.revision} or {value=Copy(value.value),deleted=value.deleted}
                if conflict.recordIndex<conflict.data.recordCount then conflict.recordIndex=conflict.recordIndex+1;conflict.selection=nil;conflict.remoteIndex=1;ConflictRefresh();return end
                local ok,reason=controller.api.ResolveConflict(controller.raidId,conflict.conflictId,conflict.choices,conflict.heads)
                if not ok then Message(conflict,reason or "Data changed. Reopen the conflict.");return end
                conflict:Hide();controller.conflictPosition=(controller.conflictPosition or 1)+1;controller:Refresh();controller:ShowNextConflict()
            end)
            function conflict:LayoutContent(w,h)
                local half=(w-36)/2
                self.heading:SetWidth(w-24)
                self.left:SetWidth(half);self.right:SetWidth(half);self.right:ClearAllPoints();self.right:SetPoint("TOPLEFT",self,"TOPLEFT",half+24,-70)
                self.basePane:Resize(half,h-180);self.pane:Resize(half,h-180)
                self.pane.host:ClearAllPoints();self.pane.host:SetPoint("TOPLEFT",self,"TOPLEFT",half+24,-102)
                self.resolve:ClearAllPoints();self.resolve:SetPoint("BOTTOMRIGHT",self,"BOTTOMRIGHT",-12,12)
                self.previous:ClearAllPoints();self.previous:SetPoint("BOTTOMLEFT",self,"BOTTOMLEFT",half+24,44)
                self.next:ClearAllPoints();self.next:SetPoint("LEFT",self.previous,"RIGHT",4,0)
                self.count:ClearAllPoints();self.count:SetPoint("LEFT",self.next,"RIGHT",6,0);self.count:SetWidth(half-64)
                self.progress:ClearAllPoints();self.progress:SetPoint("BOTTOMLEFT",self,"BOTTOMLEFT",12,16)
                self.message:ClearAllPoints();self.message:SetPoint("BOTTOMLEFT",self,"BOTTOMLEFT",12,44);self.message:SetWidth(half)
            end
            conflict:SetScript("OnHide",function()
                conflict.data=nil;conflict.choices=nil;conflict.heads=nil;conflict.selection=nil;conflict.itemWait=nil
                conflict.leftValue=nil;conflict.rightValue=nil;ClearPane(conflict.basePane);ClearPane(conflict.pane);conflict:SetScript("OnUpdate",nil)
            end)
        end
        conflict.conflictId=conflictId;conflict.recordIndex=1;conflict.remoteIndex=1;conflict.choices={};conflict.heads=nil;conflict.selection=nil
        conflict:Show();conflict:LayoutContent(conflict:GetWidth(),conflict:GetHeight());ConflictRefresh()
        if UI.WindowStack then UI.WindowStack.Raise(conflict,frame) end
    end

    local choiceLabels={target="Keep current",source="Use incoming",separate="Separate awards",duplicate="Same award"}
    local compareInset,compareTop,compareRowHeight,compareFooter = 8, 84, 28, 62

    local function CompareProgress()
        local chosen=0;for _ in pairs(comparison.choices) do chosen=chosen+1 end
        comparison.progress:SetText(chosen.." / "..(comparison.total or 0).." decisions made")
        UI.SetButtonEnabled(comparison.merge,comparison.total~=nil and chosen==comparison.total)
    end
    local function OpenComparedDetails(entry)
        if not entry then return end
        if not comparison.details then
            local details=Dialog(comparison,"Compared values details",620,320,380,176)
            details.heading=Label(details,"",8,-34,604,22)
            details.heading:SetTextColor(1,1,1);details.heading:SetJustifyV("MIDDLE")
            details.leftPane=TextPane(details,8,-61,298,251,"BootyRaidCompareLeft"..id,"Current raid:")
            details.rightPane=TextPane(details,314,-61,298,251,"BootyRaidCompareRight"..id,"Compared raid:")
            details.leftHeading,details.rightHeading=details.leftPane.heading,details.rightPane.heading
            function details:LayoutContent(w,h)
                if not self:IsShown() then return end
                self.heading:SetWidth(w-16)
                local half=(w-22)/2
                LayoutPoint(self.rightPane.host,"TOPLEFT",self,"TOPLEFT",14+half,-61)
                self.leftPane:Resize(half,h-69);self.rightPane:Resize(half,h-69)
            end
            details:SetScript("OnHide",function() ClearPane(details.leftPane);ClearPane(details.rightPane) end)
            comparison.details=details
        end
        local details=comparison.details
        details.heading:SetText(RecordName(entry))
        details.leftHeading:SetText(Field("Current raid:")..tostring(controller.raidName or controller.raidId))
        details.rightHeading:SetText(Field("Compared raid:")..tostring(comparison.sourceName))
        details:Show();details:LayoutContent(details:GetWidth(),details:GetHeight())
        PaneRecord(details.leftPane,entry.key,entry.targetValue,entry.targetDeleted,controller.raidId,entry.targetRevision)
        PaneRecord(details.rightPane,entry.key,entry.sourceValue,entry.sourceDeleted,comparison.sourceId,entry.sourceRevision)
        if UI.WindowStack then UI.WindowStack.Raise(details,comparison) end
    end
    local function CreateComparedRow(index)
        local row=UI.CreateControl(nil,comparison)
        row.label=Label(row,"",6,0,1,compareRowHeight);row.buttons={}
        LayoutPoint(row.label,"LEFT",row,"LEFT",6,0)
        row.label:SetJustifyV("MIDDLE")
        if row.label.SetWordWrap then row.label:SetWordWrap(false) end
        for choiceIndex=1,2 do
            row.buttons[choiceIndex]=Button(row,"",0,0,1,function()
                if not row.entry or not this.choice then return end
                local id, choice = row.entry.id, this.choice
                if comparison.choices[id]==choice then choice=nil end
                comparison.choices[id]=choice
                for _,control in ipairs(row.buttons) do UI.SetClassicButtonSelected(control,choice~=nil and control.choice==choice) end
                CompareProgress()
            end)
        end
        local function OpenDetails() OpenComparedDetails(row.entry) end
        row:SetScript("OnClick",OpenDetails)
        row.details=Button(row,"Details",0,0,76,OpenDetails)
        UI.SetClassicButtonIcon(row.details,"info",12,5,0)
        UI.StyleSelectableTableRow(row,math.mod(index,2)==0,false)
        UI.AttachTooltip(row,"Compare raid records",function()
            return row.label:GetText().."\nDetails shows both values. Same award counts once; separate awards both remain."
        end)
        comparison.rows[index]=row
        return row
    end
    local function LayoutComparedRows()
        local rowWidth=comparison:GetWidth()-2*compareInset
        local buttonWidth=math.max(112,math.min(146,math.floor(rowWidth*0.20)))
        local actionsWidth=2*buttonWidth+76+18
        local recordWidth=rowWidth-actionsWidth
        LayoutPoint(comparison.choiceHeading,"TOPLEFT",comparison,"TOPLEFT",compareInset+recordWidth,-63)
        LayoutWidth(comparison.choiceHeading,actionsWidth)
        LayoutWidth(comparison.recordHeading,recordWidth-12)
        local visible=0
        for _,row in ipairs(comparison.rows) do
            if row.entry then
                LayoutPoint(row,"TOPLEFT",comparison,"TOPLEFT",compareInset,-compareTop-visible*(compareRowHeight+rowGap))
                LayoutWidth(row,rowWidth);LayoutHeight(row,compareRowHeight)
                LayoutWidth(row.label,recordWidth-12)
                LayoutPoint(row.details,"RIGHT",row,"RIGHT",-6,0)
                for index,button in ipairs(row.buttons) do
                    LayoutWidth(button,buttonWidth)
                    LayoutPoint(button,"RIGHT",row,"RIGHT",-88-(2-index)*(buttonWidth+6),0)
                end
                visible=visible+1
            end
        end
        local bottom=compareTop+(visible>0 and visible*(compareRowHeight+rowGap)-rowGap or comparison.empty:GetHeight())
        LayoutPoint(comparison.count,"TOP",comparison,"TOP",0,-bottom-4)
    end
    local function CompareRefresh()
        if not comparison:IsShown() or not comparison.choices then return end
        local offset,size=comparison.offset,comparison.pageSize
        local page=comparison.page
        -- Resize within a bounded cache without rebuilding the merge plan.
        if not page or offset<page.offset or math.min(offset+size,page.total)>page.offset+table.getn(page.rows) then
            local data,reason=controller.api.CompareRaids(controller.raidId,comparison.sourceId,offset,raidPageLimit)
            if not data then
                Message(comparison,reason or "These raids cannot be merged.")
                for _,row in ipairs(comparison.rows) do row.entry=nil;row:Hide() end
                comparison.empty:Hide()
                comparison.count:SetText("0/0")
                SetVisible(comparison.previous,false);SetVisible(comparison.count,false);SetVisible(comparison.next,false)
                UI.SetButtonEnabled(comparison.previous,false);UI.SetButtonEnabled(comparison.next,false)
                UI.SetButtonEnabled(comparison.merge,false)
                LayoutComparedRows()
                return
            end
            if not comparison.token then comparison.token=Copy(data.token) end
            page=data;page.offset=offset;comparison.page=page
        end
        comparison.total=page.total
        local lastPage=math.max(1,math.ceil(page.total/size))
        local maximum=(lastPage-1)*size
        if offset>maximum then comparison.offset=maximum;return CompareRefresh() end
        local count=math.min(size,page.total-offset)
        for index=1,math.max(count,table.getn(comparison.rows)) do
            local row=comparison.rows[index] or CreateComparedRow(index)
            local entry=index<=count and page.rows[offset-page.offset+index] or nil
            row.entry=entry;row.label:SetText(entry and RecordName(entry) or "")
            SetVisible(row,entry)
            if entry then
                UI.SetAlternatingRowColor(row,nil,offset+index)
                for choiceIndex,button in ipairs(row.buttons) do
                    local choice=entry.choices[choiceIndex]
                    button.choice=choice;button:SetText(choiceLabels[choice] or choice or "")
                    SetVisible(button,choice)
                    UI.SetClassicButtonSelected(button,comparison.choices[entry.id]==choice)
                end
            end
        end
        SetVisible(comparison.empty,page.total==0)
        local showPages=lastPage>1
        SetVisible(comparison.previous,showPages);SetVisible(comparison.count,showPages);SetVisible(comparison.next,showPages)
        comparison.count:SetText(page.total==0 and "0/0" or (math.floor(offset/size)+1).."/"..lastPage)
        UI.SetButtonEnabled(comparison.previous,offset>0)
        UI.SetButtonEnabled(comparison.next,offset+size<page.total)
        LayoutComparedRows();CompareProgress()
    end
    function controller:ShowCompare(sourceId,sourceName)
        if not self:IsVisible() or not self.raidId then return end
        if not comparison then
            comparison=Dialog(frame,"Compare independent raids",760,418,440,230);self.comparison=comparison
            comparison.heading=Label(comparison,"",compareInset,-34,744,28)
            comparison.recordHeading=Label(comparison,Field("Compared record"),compareInset+6,-63,220,17)
            comparison.choiceHeading=Label(comparison,Field("Choose what to keep"),0,-63,1,17)
            comparison.recordHeading:SetJustifyV("MIDDLE");comparison.choiceHeading:SetJustifyV("MIDDLE")
            comparison.empty=Label(comparison,"No conflicting values. Merge preserves both histories and their original authors.",compareInset,-compareTop,744,28)
            comparison.rows={}
            comparison.message=Label(comparison,"",0,0,1,22)
            comparison.progress=Label(comparison,"",0,0,1,22)
            comparison.message:SetJustifyV("MIDDLE");comparison.progress:SetJustifyV("MIDDLE")
            comparison.count=Label(comparison,"",0,0,48,22)
            comparison.count:SetJustifyH("CENTER");comparison.count:SetJustifyV("MIDDLE")
            comparison.previous=PageArrow(comparison,"left",0,0,function()
                comparison.offset=math.max(0,comparison.offset-comparison.pageSize);CompareRefresh()
            end)
            comparison.next=PageArrow(comparison,"right",0,0,function()
                local offset=comparison.offset+comparison.pageSize
                if offset<(comparison.total or 0) then comparison.offset=offset;CompareRefresh() end
            end)
            LayoutPoint(comparison.previous,"RIGHT",comparison.count,"LEFT",-4,0)
            LayoutPoint(comparison.next,"LEFT",comparison.count,"RIGHT",4,0)
            comparison.merge=Button(comparison,"Merge raids",0,0,126,function()
                local ok,reason=controller.api.MergeRaids(controller.raidId,comparison.sourceId,{token=comparison.token,choices=comparison.choices})
                if not ok then Message(comparison,reason or "The raids changed. Reopen the comparison before merging.");return end
                comparison:Hide();Message(controller,"Raids merged. Original actions remain in Raid Log.");controller:Refresh()
            end)
            function comparison:LayoutContent(w,h)
                if not self:IsShown() or not self.choices then return end
                LayoutWidth(self.heading,w-2*compareInset);LayoutWidth(self.message,w-2*compareInset);LayoutWidth(self.empty,w-2*compareInset)
                LayoutWidth(self.progress,w-2*compareInset-self.merge:GetWidth()-6)
                LayoutPoint(self.merge,"BOTTOMRIGHT",self,"BOTTOMRIGHT",-compareInset,compareInset)
                LayoutPoint(self.message,"BOTTOMLEFT",self,"BOTTOMLEFT",compareInset,36)
                LayoutPoint(self.progress,"BOTTOMLEFT",self,"BOTTOMLEFT",compareInset,compareInset)
                local size=math.max(1,math.min(raidPageLimit,math.floor((h-compareFooter-self.count:GetHeight()-4-compareTop+rowGap)/(compareRowHeight+rowGap))))
                if size~=self.pageSize then
                    self.pageSize=size
                    self.offset=math.floor(self.offset/size)*size
                    CompareRefresh()
                else LayoutComparedRows() end
            end
            comparison:SetScript("OnHide",function()
                comparison.choices=nil;comparison.token=nil;comparison.sourceId=nil;comparison.sourceName=nil;comparison.total=nil
                comparison.page=nil;comparison.pageSize=nil
                if comparison.details then comparison.details:Hide() end
                for _,row in ipairs(comparison.rows) do row.entry=nil;row.label:SetText("");row:Hide() end
            end)
        end
        if comparison.details then comparison.details:Hide() end
        comparison.sourceId=sourceId;comparison.offset=0;comparison.choices={};comparison.token=nil
        comparison.sourceName=sourceName or sourceId;comparison.page=nil;comparison.pageSize=nil;comparison.total=nil
        comparison.heading:SetText(Field("Current raid:")..tostring(self.raidName or self.raidId).."\n"..Field("Compared raid:")..tostring(comparison.sourceName))
        Message(comparison,"Choose which value to keep. Details shows both recordings.")
        comparison:Show();comparison:LayoutContent(comparison:GetWidth(),comparison:GetHeight())
        if UI.WindowStack then UI.WindowStack.Raise(comparison,frame) end
    end
    function controller:SelectTab(tab)
        self.tab=tab;self.expanded=nil;self.offset=0;Message(self,"")
        if conflict then conflict:Hide() end;if comparison then comparison:Hide() end
        self:Refresh()
    end
    function controller:RefreshPendingDetails()
        if conflict and conflict:IsVisible() and (SavedDataPending(conflict.basePane.readFailure) or SavedDataPending(conflict.pane.readFailure)) then
            ConflictRefresh()
        end
        local details=comparison and comparison.details
        if not details or not details:IsVisible() then return end
        for _,pane in ipairs({details.leftPane,details.rightPane}) do
            if SavedDataPending(pane.readFailure) then PaneRecord(pane,pane.key,pane.value,pane.deleted,pane.raidId,pane.revision) end
        end
    end
    function controller:RefreshOfficers(status)
        local details={}
        self.officerCount=0;self.interruptedCount=0
        for _,peer in ipairs(status.peers or {}) do
            if peer.available then self.officerCount=self.officerCount+1 end
            if peer.syncState=="interrupted" then self.interruptedCount=self.interruptedCount+1 end
            if peer.available and peer.compatible~=false then
                local mean=peer.rtt and peer.rtt.meanMs
                local value=type(mean)=="number" and string.format("%.0f ms",mean) or "No RTT sample"
                table.insert(details,peer.name.." · "..value)
            end
        end
        local summary=OfficerSummary(self.officerCount)
        if self.officers:GetText()~=summary then self.officers:SetText(summary) end
        local text=details[1] and table.concat(details,"\n") or summary
        if text~=self.officersText then
            self.officersText=text
            local tooltip=self.officersTooltip
            if tooltip and tooltip.RefreshTooltip then tooltip:RefreshTooltip() end
        end
    end
    function controller:RefreshConnections(status)
        if not self.connections then
            self.connections=Sync.CreateConnections(frame,"BootyRaiderConnectionsScroll"..id,function() self:RefreshConnections() end)
        end
        local data,expiry
        if self.api.GetConnections then data,expiry=self.api.GetConnections(not self.raidId and status or nil) end
        self.connections:Show(data or {},expiry)
    end
    function controller:Refresh(status,statuses)
        if not self:IsVisible() then return end
        self.refreshing=true
        self.private=self.raidId and self.api.IsRaidSyncEnabled and not self.api.IsRaidSyncEnabled(self.raidId)
        status=status or self.api.GetStatus(self.raidId);self.revision=status.revision
        self:RefreshSyncControls(status)
        if self.toggleSync then SetVisible(self.toggleSync,not self.private or self.syncEnabled==false) end
        SetVisible(self.retry,not self.private)
        local retryEnabled=not self.private and self.syncEnabled~=false and status.retryAvailable==true and type(self.api.Discover)=="function"
        if retryEnabled~=self.retryEnabled then
            self.retryEnabled=retryEnabled;UI.SetButtonEnabled(self.retry,retryEnabled)
        end
        for _,widget in ipairs({self.toolbarDivider,self.officers,self.tabs.sessions,self.tabs.log,self.tabs.connections,self.previous,self.next,self.count,
            self.progressBar}) do SetVisible(widget,not self.private) end
        if self.officersTooltip then SetVisible(self.officersTooltip,not self.private) end
        if self.private then
            if self.connections then self.connections:Hide() end
            self.officersText=nil;self.renderedStatus=nil
            for _,widget in ipairs({self.message,self.messageTooltip,self.empty,self.selection,self.inspect,self.recover,self.raidStatusDescription,
                self.progress,self.progressTooltip}) do SetVisible(widget,false) end
            for _,row in ipairs(self.rows) do SetVisible(row,false) end
            for _,heading in ipairs(self.headings) do SetVisible(heading,false) end
            frame:LayoutContent(frame:GetWidth(),frame:GetHeight())
            LayoutPoint(self.startSync,"CENTER",frame,"CENTER",0,0)
            SetVisible(self.startSync,self.syncEnabled~=false)
            self.refreshing=false;return
        end
        SetVisible(self.startSync,false);SetVisible(self.message,true)
        self.raidName=status.raidName or self.raidName
        statuses=statuses or {};if self.raidId then statuses[self.raidId]=status end
        local gold=UI.Theme.colors.goldText
        self:RefreshOfficers(status)
        self:RefreshProgress(status)
        if self.tab=="connections" then
            for _,widget in ipairs({self.message,self.messageTooltip,self.empty,self.selection,self.inspect,self.recover,self.raidStatusDescription,
                self.previous,self.next,self.count}) do SetVisible(widget,false) end
            for _,row in ipairs(self.rows) do row.entry=nil;SetVisible(row,false) end
            for _,heading in ipairs(self.headings) do SetVisible(heading,false) end
            for key,button in pairs(self.tabs) do UI.SetClassicButtonSelected(button,key==self.tab) end
            self:RefreshConnections(status)
            frame:LayoutContent(frame:GetWidth(),frame:GetHeight())
            self.renderedStatus=status;self.refreshing=false
            return
        elseif self.connections and self.connections.pane:IsShown() then self.connections:Hide() end
        frame:LayoutContent(frame:GetWidth(),frame:GetHeight())
        local visiblePageSize=self.visiblePageSize
        self.offset=math.floor(self.offset/visiblePageSize)*visiblePageSize
        local all,total={},0
        if self.tab=="log" then
            local log=self.api.GetSyncLog and self.api.GetSyncLog() or {};total=table.getn(log)
            local color=string.format("|cff%02x%02x%02x",math.floor(gold[1]*255),math.floor(gold[2]*255),math.floor(gold[3]*255))
            for index=self.offset+1,math.min(total,self.offset+visiblePageSize) do
                local entry=log[index]
                local message=self.api.FormatSyncLogMessage and self.api.FormatSyncLogMessage(entry.message) or entry.message
                table.insert(all,{name=color..Timestamp(entry.timestamp).."|r  "..message,log=true})
            end
        elseif self.expanded then
            local conflicts;conflicts,total=self.api.ListConflicts(self.expanded,self.offset,visiblePageSize)
            for _,item in ipairs(conflicts or {}) do table.insert(all,{name=item.subject or item.id,conflictId=item.id,id=self.expanded,conflict=true,kind=item.kind,source=item.source}) end
        else all,total=self.api.ListRaids(self.offset,visiblePageSize) end
        self.total=total
        local maximum=math.max(0,math.floor(math.max(0,total-1)/visiblePageSize)*visiblePageSize)
        if self.offset>maximum then self.offset=maximum;return self:Refresh(status,statuses) end
        SetVisible(self.inspect,self.expanded and self.tab~="log")
        self.pageRowCount=table.getn(all)
        for index=table.getn(self.rows)+1,table.getn(all) do CreateRow(index) end
        for index,row in ipairs(self.rows) do
            local entry=all[index];row.entry=entry
            row.fullText=entry and entry.name or ""
            row.label:SetText(entry and entry.name or "")
            row.typeLabel:SetText(entry and not entry.log and not entry.conflict and Raider.Services.RaidRes.ShortRaidName(entry.raidType) or "")
            row.number:SetText(entry and tostring(self.offset+index) or "")
            row.lifecycle:SetText(entry and (entry.state=="ended" and "Ended" or "Active") or "")
            local entryStatus
            if entry and not entry.log and not entry.conflict then entryStatus=statuses[entry.id] or self.api.GetStatus(entry.id);statuses[entry.id]=entryStatus end
            row.syncState:SetText(entryStatus and StableSyncStatus(entryStatus) or "")
            row.conflictsPending=entryStatus and entryStatus.conflictsPending
            row.historyIncomplete=entryStatus and entryStatus.historyIncomplete
            local count=entryStatus and (entryStatus.conflicts or entry.conflicts) or 0
            local label=count>0 and tostring(count)..(row.conflictsPending and "*" or "") or row.conflictsPending and "Pending" or "None"
            row.stateLabel:SetText(entryStatus and label or "")
            if entryStatus then
                row.fullText=entry.name.."  |  "..tostring(entry.raidType).."  |  "..(entry.state=="ended" and "Ended" or "Active").."  |  Conflicts: "..label
                if row.conflictsPending then row.fullText=row.fullText.."\nRaid data is incomplete. Conflict counts marked * are provisional."
                elseif row.historyIncomplete then row.fullText=row.fullText.."\nCurrent raid data is available. The raid log is still incomplete." end
            end
            for kind,button in pairs(row.actions) do
                local show
                if entry and not entry.log then
                    if entry.conflict then show=kind=="resolve"
                    elseif kind=="conflicts" then show=count>0 and not row.conflictsPending
                    elseif not entry.sessionRemoved and self.raidId then
                        show=kind=="compare" and self.raidId~=entry.id or kind=="stop" and self.raidId==entry.id
                            and (not self.api.IsRaidSyncEnabled or self.api.IsRaidSyncEnabled(entry.id))
                    end
                end
                SetVisible(button,show)
            end
            SetVisible(row,entry)
        end
        self.empty:SetText(self.tab=="log" and "No synchronization events yet." or self.expanded and "No unresolved conflicts for this raid." or "No shared raid sessions or saved snapshots.")
        SetVisible(self.empty,total==0)
        local pages=math.ceil(total/visiblePageSize)
        self.count:SetText(pages==0 and "0/0" or (math.floor(self.offset/visiblePageSize)+1).."/"..pages)
        UI.SetButtonEnabled(self.previous,self.offset>0);UI.SetButtonEnabled(self.next,self.offset+visiblePageSize<total)
        for key,button in pairs(self.tabs) do UI.SetClassicButtonSelected(button,key==self.tab) end
        frame:LayoutContent(frame:GetWidth(),frame:GetHeight());self.refreshing=false
        self.renderedStatus=status
        if self.visiblePageSize<visiblePageSize then return self:Refresh(status,statuses) end
        self.pageCapacitySettled=true
    end
    function frame:LayoutContent(w,h)
        if not self:IsShown() then return end
        local _,_,_,_,dividerTop=self.projectDivider:GetPoint(1)
        local dividerHeight=self.projectDivider:GetHeight()
        if controller.private then
            if controller.toggleSync then LayoutPoint(controller.toggleSync,"CENTER",self,"CENTER",0,0) end
            if Raider.Artwork then Raider.Artwork.AttachWindow(self,nil,-dividerTop+dividerHeight) end
            return
        end
        local progressGap=6
        local progressY=dividerTop-dividerHeight-progressGap
        local retryX=w-14-controller.retry:GetWidth()
        LayoutPoint(controller.retry,"TOPLEFT",self,"TOPLEFT",retryX,progressY)
        local barLeft,barRight=10,retryX-6
        if controller.toggleSync then
            local toggleX=barRight-controller.toggleSync:GetWidth()
            LayoutPoint(controller.toggleSync,"TOPLEFT",self,"TOPLEFT",toggleX,progressY)
            barRight=toggleX-6
        end
        local showCaption=w>=620 or not controller.toggleSync
        if showCaption then
            local labelWidth=math.max(1,math.ceil(controller.progress:GetStringWidth()))
            LayoutWidth(controller.progress,labelWidth)
            LayoutPoint(controller.progress,"TOPLEFT",self,"TOPLEFT",14,progressY)
            barLeft=14+labelWidth+8
        end
        SetVisible(controller.progress,showCaption)
        if controller.turboMode then
            local modeX=barRight-controller.turboMode:GetWidth()
            LayoutPoint(controller.turboMode,"TOPLEFT",self,"TOPLEFT",modeX,progressY)
            LayoutHeight(controller.turboMode,controller.retry:GetHeight())
            barRight=modeX-8
        end
        LayoutPoint(controller.progressBar,"TOPLEFT",self,"TOPLEFT",barLeft,progressY)
        LayoutWidth(controller.progressBar,math.max(1,barRight-barLeft))
        local separatorY=progressY-controller.progressBar:GetHeight()-progressGap
        local divider=controller.toolbarDivider
        LayoutPoint(divider,"TOPLEFT",self,"TOPLEFT",4,separatorY)
        LayoutWidth(divider,w-8)
        LayoutHeight(divider,dividerHeight)
        local tabsTop=-separatorY+dividerHeight+progressGap
        LayoutPoint(controller.tabs.sessions,"TOPLEFT",self,"TOPLEFT",10,-tabsTop)
        LayoutPoint(controller.tabs.log,"LEFT",controller.tabs.sessions,"RIGHT",6,0)
        LayoutPoint(controller.tabs.connections,"LEFT",controller.tabs.log,"RIGHT",6,0)
        LayoutPoint(controller.inspect,"LEFT",controller.tabs.connections,"RIGHT",6,0)
        local tabsHeight=controller.tabs.sessions:GetHeight()
        local navWidth=10+controller.tabs.sessions:GetWidth()+6+controller.tabs.log:GetWidth()+6+controller.tabs.connections:GetWidth()
        if controller.inspect:IsShown() then navWidth=navWidth+6+controller.inspect:GetWidth() end
        LayoutPoint(controller.officers,"TOPRIGHT",self,"TOPRIGHT",-14,-tabsTop)
        LayoutWidth(controller.officers,w-navWidth-24)
        LayoutHeight(controller.officers,tabsHeight)
        if Raider.Artwork then Raider.Artwork.AttachWindow(self, nil, tabsTop + tabsHeight + progressGap) end
        if controller.tab=="connections" then
            if controller.connections then controller.connections:Layout(w,h,tabsTop+tabsHeight+progressGap) end
            return
        end
        local tableY=tabsTop+tabsHeight+15
        local previous=controller.visiblePageSize
        local sameLayout=previous and controller.pageWidth==w and controller.pageHeight==h
            and controller.pageTab==controller.tab and controller.pageExpanded==controller.expanded
        if not sameLayout then controller.pageCapacitySettled=nil end
        local settled=controller.pageCapacitySettled
        local tableMode=controller.tab~="log" and not controller.expanded
        local description=controller.raidStatusDescription
        local widths
        local headingHeight=18
        if tableMode then
            LayoutPoint(description,"TOPLEFT",self,"TOPLEFT",14,-tableY)
            LayoutWidth(description,w-28)
            local descriptionHeight=math.max(14,UI.MeasureTextHeight(description,w-28,true))
            LayoutHeight(description,descriptionHeight)
            tableY=tableY+descriptionHeight+6
            local values={}
            for _,row in ipairs(controller.rows) do
                if row:IsShown() then
                    local cells={}
                    for c,cell in ipairs(row.cells) do cells[c]=cell:GetText() end
                    table.insert(values,cells)
                end
            end
            widths=Raider.Modules.RaidSession.FitRaidColumns(self,controller,controller.headings,values,w-20,88,5)
            for c,heading in ipairs(controller.headings) do
                headingHeight=math.max(headingHeight,UI.MeasureTextHeight(heading,widths[c]-6,true))
            end
            if settled then
                -- A later page may fit its values into different column widths,
                -- provided its headings still leave the same height for rows.
                if headingHeight>controller.pageHeadingHeight then widths=controller.pageColumnWidths end
                headingHeight=controller.pageHeadingHeight
            else
                controller.pageHeadingHeight,controller.pageColumnWidths=headingHeight,widths
            end
        end
        SetVisible(description,tableMode)
        local x=10
        for c,heading in ipairs(controller.headings) do
            if tableMode then
                LayoutPoint(heading,"TOPLEFT",self,"TOPLEFT",x,-tableY);LayoutWidth(heading,widths[c]-6);x=x+widths[c]
            end
            SetVisible(heading,tableMode)
        end
        if tableMode then for _,heading in ipairs(controller.headings) do LayoutHeight(heading,headingHeight) end end
        local headingSpace=tableMode and headingHeight+6 or 0
        local pagerGap,pagerHeight=4,controller.previous:GetHeight()
        local rowBottomLimit=h-8-pagerHeight-pagerGap
        local rowY=tableY+headingSpace
        local longestRow=math.max(minimumRowHeight,rowBottomLimit-rowY)
        local remaining=controller.pageRowCount or 0
        local lastRowBottom,measuredRows,fit=rowY,0,0
        for _,row in ipairs(controller.rows) do
            if row:IsShown() then
                local height,cellX=minimumRowHeight,4
                LayoutPoint(row,"TOPLEFT",self,"TOPLEFT",10,-rowY);LayoutWidth(row,w-20)
                for c,cell in ipairs(row.cells) do
                    if tableMode then
                        LayoutPoint(cell,"LEFT",row,"LEFT",cellX,0);LayoutWidth(cell,math.max(1,widths[c]-6));SetVisible(cell,true)
                        height=math.max(height,UI.MeasureTextHeight(cell,widths[c]-6,true)+10);cellX=cellX+widths[c]
                    elseif cell~=row.label then SetVisible(cell,false) end
                end
                if not tableMode then
                    local actionWidth=0
                    for _,button in pairs(row.actions) do if button:IsShown() then actionWidth=actionWidth+28 end end
                    LayoutPoint(row.label,"LEFT",row,"LEFT",4,0);LayoutWidth(row.label,w-28-actionWidth)
                    height=math.max(height,UI.MeasureTextHeight(row.label,w-28-actionWidth,true)+10);cellX=w-24-actionWidth
                end
                for _,key in ipairs({"stop","join","reopen","conflicts","compare","resolve"}) do
                    local button=row.actions[key]
                    if button:IsShown() then LayoutPoint(button,"LEFT",row,"LEFT",cellX,0);cellX=cellX+28 end
                end
                remaining=remaining-1
                -- Once measured, the page size defines stable offsets. Reserve one
                -- short row for each of the remaining entries before wrapping a
                -- long entry. Its hover tooltip still shows the complete text.
                local rowLimit=settled and math.max(minimumRowHeight,rowBottomLimit-rowY-remaining*(minimumRowHeight+rowGap)) or longestRow
                height=math.min(height,rowLimit)
                LayoutHeight(row,height)
                for _,cell in ipairs(row.cells) do
                    if cell:IsShown() then LayoutHeight(cell,height-10) end
                end
                lastRowBottom=rowY+height
                if lastRowBottom<=rowBottomLimit then fit=fit+1 end
                measuredRows=measuredRows+1
                rowY=lastRowBottom+rowGap
            end
        end
        local pagerTop=lastRowBottom+pagerGap
        if controller.total==0 then pagerTop=tableY+headingSpace+controller.empty:GetHeight()+pagerGap end
        LayoutPoint(controller.count,"TOP",self,"TOP",0,-pagerTop)
        LayoutPoint(controller.previous,"RIGHT",controller.count,"LEFT",-4,0)
        LayoutPoint(controller.next,"LEFT",controller.count,"RIGHT",4,0)
        LayoutPoint(controller.message,"TOPLEFT",self,"TOPLEFT",10,-pagerTop)
        LayoutWidth(controller.message,math.floor(w/2)-66)
        LayoutHeight(controller.message,pagerHeight)
        SetVisible(controller.messageTooltip,controller.message:GetText()~="")
        if fit==measuredRows then
            fit=fit+math.max(0,math.floor((rowBottomLimit-rowY+rowGap)/(minimumRowHeight+rowGap)))
        end
        local capacity=settled and previous or math.max(1,math.min(raidPageLimit,fit))
        if sameLayout then capacity=math.min(capacity,previous) end
        controller.visiblePageSize=capacity
        controller.pageWidth,controller.pageHeight,controller.pageTab,controller.pageExpanded=w,h,controller.tab,controller.expanded
        LayoutPoint(controller.empty,"TOPLEFT",self,"TOPLEFT",14,-tableY-headingSpace);LayoutWidth(controller.empty,w-28)
        if not controller.refreshing and controller:IsVisible() then
            if previous~=capacity then controller:Refresh() else controller.pageCapacitySettled=true end
        end
    end
    function controller:Open(raidId,tab)
        if conflict then conflict:Hide() end
        if comparison then comparison:Hide() end
        self.raidId=raidId;self.conflictTotal=nil;self.raidName=nil;self.offset=0
        self.tab=(tab=="log" or tab=="connections") and tab or "sessions";self.expanded=nil
        self.visiblePageSize=nil;self.pageCapacitySettled=nil;self.pageRowCount=nil
        Message(self,"");frame:Show();self:Refresh()
        if tab=="conflicts" then self:ShowNextConflict() end
        if UI.WindowStack then UI.WindowStack.Raise(frame,parent) end
    end
    function controller:IsVisible() return frame:IsVisible() end
    function controller:Close() frame:Hide() end
    frame:SetScript("OnHide",function()
        if controller.connections then controller.connections:Hide() end
        if controller.turboPanel then SetVisible(controller.turboPanel,false) end
        if controller.reopenDialog then controller.reopenDialog:Hide() end
        if conflict then conflict:Hide() end
        if comparison then comparison:Hide() end
        for _,row in ipairs(controller.rows) do
            row.entry=nil;row.fullText=nil
            for _,cell in ipairs(row.cells) do cell:SetText("") end
            SetVisible(row,false)
        end
        controller.raidId=nil;controller.raidName=nil;controller.revision=nil;controller.renderedStatus=nil
        controller.progressDetail=nil;controller.officersText=nil
        controller.progress:Hide();controller.progressBar:Hide();controller.progressTooltip:Hide();controller.raidStatusDescription:Hide()
        controller.messageTooltip:Hide()
    end)
    return controller
end
