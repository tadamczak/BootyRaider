local Raider = BootyRaider
local UI = Raider.UI.ComponentsAPI
local Details = Raider.Services.RaidRecordDetails
local Log = {}
Raider.Modules.RaidLog = Log
local serial = 0
local logTop, rowHeight, inset, footerHeight, pagerGap = 82, 24, 8, 22, 4
local pageLimit = 50
local captions = {
    ["raid.leave"]="Left session", ["raid.reopen"]="Reopened raid", ["raid.start"]="Started raid", ["raid.save"]="Saved raid", ["raid.end"]="Ended raid",
    ["raid.metadata"]="Changed raid details", ["raid.edit"]="Edited saved raid", ["raid.delete"]="Deleted raid",
    ["raid.snapshot.delete"]="Deleted raid snapshot", ["raid.statistic.delete"]="Deleted raid statistics",
    ["raid.session.delete"]="Deleted active raid session",
    ["sr.edit"]="Changed SR", ["sr.assign"]="Assigned SR", ["sr.clear"]="Removed SR",
    ["sr.link"]="Changed SR link", ["sr.import"]="Imported SR", ["sr.reapply"]="Reapplied custom SR changes",
    ["loot.award"]="Recorded loot", ["loot.correct"]="Corrected loot", ["loot.reset"]="Reset loot history",
    ["csr.archive"]="Archived CSR source", ["csr.activate"]="Activated CSR source",
    ["raid.flags"]="Changed raid options", ["raid.members"]="Changed raid participants",
    ["raid.rules"]="Changed loot rules",
    ["conflict.resolve"]="Resolved conflict", ["raid.merge"]="Merged recordings",
    ["loot.reconcile"]="Reconciled loot recordings",
    ["raid.alias.resolve"]="Resolved recording identities", ["reycoin.set"]="Marked Reycoin used", ["reycoin.reset"]="Reset Reycoin usage",
}
local statusCaptions={accepted="Accepted",pending="Pending decision",rejected="Rejected",partial="Partly accepted"}
local function WithStatus(text,entry,status)
    status=status or entry.status
    local caption=statusCaptions[status]
    if caption and (status~="accepted" or entry.kind=="conflict.resolve") then return caption.." - "..text end
    return text
end

local function StatusCaption(status)
    return status=="checking" and "Checking status..." or statusCaptions[status] or status
end

local function Item(value)
    local reference=Raider.Services.ItemReference
    return reference and reference.Name(value) or (tonumber(value) and ("Item #"..value) or tostring(value or ""))
end

function Log.FormatAction(entry,status)
    local detail=entry.detail or {}
    if entry.kind=="conflict.resolve" and detail.conflictKind=="sr" then
        local item=detail.item and (tonumber(detail.item) and UI.GetItemLabel and UI.GetItemLabel(tonumber(detail.item)) or Item(detail.item)) or "None"
        if tonumber(detail.item) and type(GetItemInfo)=="function" then local _,link=GetItemInfo(tonumber(detail.item));if link then item=link end end
        return "SR conflict for "..tostring(detail.raidName or entry.raidId or "raid")..": "..tostring(detail.player or "Unknown").." SR resolved to "..item
    end
    if entry.kind=="conflict.resolve" and detail.raidName then return "Resolved "..tostring(detail.count or 1).." conflicts for "..detail.raidName end
    local text=entry.caption or entry.kind=="raid.save" and detail.endSession and "Saved and ended raid" or captions[entry.kind] or "Changed raid data"
    if entry.kind=="sr.import" or entry.kind=="sr.reapply" then
        local count=tonumber(detail.count)
        if count then return WithStatus(text..": "..count..(count==1 and " player changed" or " players changed"),entry,status) end
    end
    if detail.subject and detail.subject~="" then text=text..": "..tostring(detail.subject) end
    if detail.item then text=text.." - "..Item(detail.item) end
    return WithStatus(text,entry,status)
end

local function Timestamp(value)
    if type(value)~="number" then return "Unknown" end
    return date("%Y-%m-%d %H:%M:%S",value)
end

-- Only the selected change is expanded. The journal validates bounded plain
-- payloads; refreshing rows never copies or formats whole historical batches.
local function Gold(text)
    local color=UI.Theme.colors.goldText
    return string.format("|cff%02x%02x%02x",math.floor(color[1]*255),math.floor(color[2]*255),math.floor(color[3]*255))..text.."|r"
end
local fieldNames={id="Raid ID",raidName="Raid type",name="Player",items="Soft Reserve",srItems="Soft Reserve",lootItems="Loot",exception="Loot rights exception",recipient="Recipient",item="Item",itemId="Item",count="Quantity",raidRank="Raid role",subgroup="Group",level="Level",online="Online",guildRank="Guild rank",class="Class",classFile="Class",attendance="Attendance",savedAt="Saved at",endedAt="Ended at",startedAt="Started at",joinedAt="Joined raid",leftAt="Left raid",timestamp="Received at",saveCSR="CSR",saveRaidStatistics="Raid statistics"}
local function Value(value,key)
    if value==nil then return "None" end
    if key=="item" or key=="itemId" or key=="reyCoinItemLink" then return Item(value) end
    if key=="items" and type(value)=="table" then local names={};for _,item in ipairs(value) do table.insert(names,Item(item)) end;return table.getn(names)>0 and table.concat(names,", ") or "None" end
    if type(value)=="boolean" then return value and "Yes" or "No" end
    if type(value)=="table" then return "Nested values" end
    return Details.Time(value,key) or tostring(value)
end

local function Field(value,key) if type(value)=="table" then return value[key] end end
local function White(text) return "|cffffffff"..tostring(text or "None").."|r" end
local function Same(a,b) return Raider.Services.RaidJournal and Raider.Services.RaidJournal.Equal(a,b) or a==b end
local function DetailsFields(change)
    local fields={}
    if not change then return fields end
    local key=change.key or "";local archived=string.sub(key,1,8)=="archive:"
    if archived then key=string.sub(key,9) end
    local before,after=change.before,change.value
    if change.beforeDeleted then before=nil end;if change.deleted then after=nil end
    if archived and string.find(key,"^saved:") then if before==false then before=nil end;if after==false then after=nil end end
    local function Add(label,old,new,field,rightLabel)
        if table.getn(fields)>=24 then fields.omitted=true;return end
        table.insert(fields,{leftLabel=label,rightLabel=rightLabel or label,before=old,after=new,field=field})
    end
    if change.beforeReadError or change.valueReadError then
        Add("Saved data",change.beforeReadError and "History is still downloading." or "Available",
            change.valueReadError and "History is still downloading." or "Available","message")
        return fields
    end
    if string.find(key,"^sr:") then
        local name=Field(after,"name") or Field(before,"name") or string.sub(key,4)
        Add("Player",Field(before,"name") or name,Field(after,"name") or name,"name")
        Add("Previous SR",Field(before,"optOut") and "No Soft Reserve" or Field(before,"items") or Field(before,"item"),Field(after,"optOut") and "No Soft Reserve" or Field(after,"items") or Field(after,"item"),"items","New SR")
        if not Same(Field(before,"exception"),Field(after,"exception")) then Add("Loot rights exception",Field(before,"exception"),Field(after,"exception"),"exception") end
        return fields
    end
    if string.find(key,"^loot:") then
        Add("Recipient",Field(before,"recipient"),Field(after,"recipient"),"recipient")
        Add("Item",Field(before,"item"),Field(after,"item"),"item")
        Add("Quantity",Field(before,"count"),Field(after,"count"),"count")
        if Field(before,"timestamp") or Field(after,"timestamp") then Add("Received at",Field(before,"timestamp"),Field(after,"timestamp"),"timestamp") end
        return fields
    end
    local named=string.find(key,"^member:") or string.find(key,"^saved:member:")
    if named then Add("Player",Field(before,"name") or Field(after,"name"),Field(after,"name") or Field(before,"name"),"name") end
    local function Walk(old,new,path,field,depth)
        if Same(old,new) then return end
        if field=="items" or field=="srItems" or field=="lootItems" or field=="item" or field=="itemId" then Add(path,old,new,field);return end
        if (type(old)=="table" or type(new)=="table") and depth<4 then
            local keys={};for k in pairs(type(old)=="table" and old or {}) do keys[k]=true end;for k in pairs(type(new)=="table" and new or {}) do keys[k]=true end
            local sorted={};for k in pairs(keys) do table.insert(sorted,k) end;table.sort(sorted,function(a,b)return tostring(a)<tostring(b) end)
            for _,k in ipairs(sorted) do
                if k~="custom" and k~="sourceName" and k~="syncRecordId" and k~="historyKey" and not (named and k=="name") then
                    local label=Details.Caption(k,fieldNames)
                    Walk(Field(old,k),Field(new,k),path=="" and label or path.." / "..label,field=="srConsumedAt" and field or k,depth+1)
                end
            end
        else Add(path~="" and path or (key=="raid:lifecycle" and "Session status" or "Value"),old,new,field) end
    end
    Walk(before,after,"",nil,0)
    return fields
end

local function ItemValues(value,field)
    if value==nil or value==false then return {} end
    if field=="item" or field=="itemId" or type(value)~="table" then return {value} end
    return value
end
function Log.FormatChange(change)
    if change.beforeReadError or change.valueReadError then return Gold("Saved data:").." History is still downloading." end
    local key=change.key or "";local before=change.before;local after=change.value
    if string.sub(key,1,8)=="archive:" then key=string.sub(key,9) end
    if change.beforeDeleted then before=nil end
    if change.deleted then after=nil end
    local subject=string.sub(key,1,3)=="sr:" and ("Soft Reserve: "..tostring(type(after)=="table" and after.name or type(before)=="table" and before.name or string.sub(key,4)))
        or string.sub(key,1,5)=="loot:" and "Loot" or key=="raid:lifecycle" and "Session status" or key=="raid:metadata" and "Raid details" or "Changed data"
    local lines={Gold(subject),""};local shown=0
    local function Diff(old,new,path,field,depth)
        if Raider.Services.RaidJournal and Raider.Services.RaidJournal.Equal(old,new) or old==new then return end
        if shown>=12 then return end
        if (type(old)=="table" or type(new)=="table") and field~="items" and depth<5 then
            local keys={};for k in pairs(type(old)=="table" and old or {}) do keys[k]=true end;for k in pairs(type(new)=="table" and new or {}) do keys[k]=true end
            local sorted={};for k in pairs(keys) do table.insert(sorted,k) end;table.sort(sorted,function(a,b)return tostring(a)<tostring(b) end)
            for _,k in ipairs(sorted) do
                if k~="custom" and k~="sourceName" then
                    local label=Details.Caption(k,fieldNames)
                    Diff(Field(old,k),Field(new,k),path=="" and label or path.." / "..label,field=="srConsumedAt" and field or k,depth+1)
                end
            end
        else
            shown=shown+1;table.insert(lines,Gold((path~="" and path or subject)..":").." "..Value(old,field).." → "..Value(new,field))
        end
    end
    Diff(before,after,"",nil,0)
    if shown==0 then table.insert(lines,change.deleted and "Removed." or "No visible value changed.") end
    if shown>=12 then table.insert(lines,"Further fields omitted from this summary.") end
    if change.status and change.status~="accepted" then table.insert(lines,"\n"..Gold("Status:").." "..StatusCaption(change.status)) end
    return table.concat(lines,"\n")
end

local function Label(parent,text,x,y,width)
    local label=UI.CreateLabel(parent,nil,"OVERLAY","GameFontHighlightSmall")
    label:SetPoint("TOPLEFT",parent,"TOPLEFT",x,y);label:SetWidth(width)
    label:SetJustifyH("LEFT");label:SetJustifyV("TOP");label:SetText(text)
    return label
end

local function Dialog(parent,title,width,height)
    local frame=UI.CreateContainer(nil,UIParent)
    frame:SetWidth(width);frame:SetHeight(height);frame:SetPoint("CENTER",UIParent,"CENTER",0,0)
    if frame.SetClampedToScreen then frame:SetClampedToScreen(true) end
    frame.title=UI.CreateHeading(frame,title,3,"gold","rules")
    frame.close=UI.CreateWindowButton(frame,nil,"close")
    UI.Window.StyleProjectDialog(frame,"rules")
    if Raider.Artwork then Raider.Artwork.AttachWindow(frame) end
    if UI.WindowStack then UI.WindowStack.SetOwner(frame,parent) end
    frame.close:SetScript("OnClick",function() frame:Hide() end)
    local sizes=Raider.Database.Ensure().raidDialogSizes or {};Raider.Database.Ensure().raidDialogSizes=sizes
    local saved=sizes[title] or {}
    UI.Window.MakeResizable(frame,{minWidth=title=="Raid Log" and 520 or 480,minHeight=title=="Raid Log" and 200 or 240,width=saved.width,height=saved.height,
        save=function(w,h) sizes[title]={width=w,height=h} end})
    frame:Hide()
    return frame
end

local function DefaultProvider(raidId,offset,limit)
    return Raider.Services.RaidAudit.GetLogSummary(raidId,offset,limit)
end
local function RecordingStatus(raidId)
    local runtime=Raider.Runtime
    local current=runtime and runtime.GetAttendance and runtime.GetAttendance()
    local audit=Raider.Services.RaidAudit
    if not audit or not current or current.syncRaidId~=raidId or current.syncEnded then return nil end
    local replica=runtime.replica
    local info=replica and replica.GetRaidInfo and replica.GetRaidInfo(raidId)
    if info and (info.lifecycle=="ended" or info.lifecycle=="deleted") then return nil end
    return audit.IsLogRecording(raidId)
end

local dialog
function Log.Open(record,owner)
    local id=type(record)=="table" and record.syncRaidId or record
    if type(id)~="string" or id=="" then return false,"No Raid Log is available for this raid." end
    if not dialog then dialog=Log.Create(owner) end
    if UI.WindowStack then UI.WindowStack.SetOwner(dialog.frame,owner) end
    dialog:Open(id)
    dialog.revision=Raider.Services.RaidAudit.GetRevision(id)
    if UI.WindowStack then UI.WindowStack.Raise(dialog.frame,owner) end
    return true,dialog
end

function Log.RefreshVisible()
    if not dialog or not dialog:IsVisible() or not dialog.raidId then return end
    local revision=Raider.Services.RaidAudit.GetRevision(dialog.raidId)
    if revision~=dialog.revision or dialog.recording~=RecordingStatus(dialog.raidId) then dialog.revision=revision;dialog:Refresh() end
end

function Log.Close()
    if dialog then dialog:Close() end
end

local function CreatePager(parent, owner)
    local function Arrow(direction)
        local icon = UI.ClassicAsset("Icons\\chevron_" .. direction .. ".tga")
        local button = UI.CreateIconButton(parent, nil, icon, 22, 4, UI.Theme.colors.goldIcon)
        UI.AttachGoldHoverBorder(button, 0.35, 0.35, 0.35, 1)
        return button
    end
    owner.count = UI.CreateLabel(parent, nil, "OVERLAY", "GameFontHighlightSmall")
    owner.count:SetWidth(56); owner.count:SetHeight(22)
    owner.count:SetJustifyH("CENTER"); owner.count:SetJustifyV("MIDDLE")
    owner.previous = Arrow("left"); owner.previous:SetPoint("RIGHT", owner.count, "LEFT", -pagerGap, 0)
    owner.next = Arrow("right"); owner.next:SetPoint("LEFT", owner.count, "RIGHT", pagerGap, 0)
end

local function SetPage(owner, page, pages, visible)
    owner.count:SetText(page .. "/" .. pages)
    UI.SetButtonEnabled(owner.previous, page > 1)
    UI.SetButtonEnabled(owner.next, page < pages)
    local method = visible and "Show" or "Hide"
    owner.count[method](owner.count); owner.previous[method](owner.previous); owner.next[method](owner.next)
end

local function CreateOK(frame)
    local button = UI.CreateButton(frame, nil, "OK", 72, footerHeight)
    UI.StyleActionButton(button)
    button:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -inset, inset)
    button:SetScript("OnClick", function() frame:Hide() end)
    return button
end

function Log.Create(parent,title)
    serial=serial+1
    local id=serial
    title=title or "Raid Log"
    local raidRecording=title=="Raid Log"
    local frame=Dialog(parent,title,820,340)
    local controller={frame=frame,rows={},offset=0}
    local recordingButton=UI.CreateButton(frame,nil,"Start Recording",146,22)
    controller.recordingButton=recordingButton
    UI.StyleActionButton(recordingButton)
    UI.AttachTooltip(recordingButton,"Raid Log Recording","Choose whether to record future officer actions from this character for this raid.")
    recordingButton:SetScript("OnClick",function()
        local recording=RecordingStatus(controller.raidId)
        if recording==nil then controller:Refresh();return end
        local audit=Raider.Services.RaidAudit
        local setRecording=recording and audit.StopLogRecording or audit.StartLogRecording
        local ok,reason=setRecording(controller.raidId)
        if not ok then if Raider.Runtime and Raider.Runtime.Print then Raider.Runtime.Print(reason) end;return end
        controller:Refresh()
    end)
    recordingButton:Hide()
    controller.hint=Label(frame,"Click an action for before/after details.",inset,-36,800)
    controller.hint:SetHeight(22);controller.hint:SetJustifyV("MIDDLE")
    controller.ok=CreateOK(frame)
    local headings={"Timestamp","Nickname","Action"}
    local positions,widths={inset,154,258},{140,98,550}
    controller.headings={}
    for index=1,3 do
        local label=Label(frame,headings[index],positions[index],-64,widths[index])
        label:SetTextColor(unpack(UI.Theme.colors.goldText));controller.headings[index]=label
    end
    controller.empty=Label(frame,raidRecording and "No officer changes recorded for this raid." or "No CSR changes recorded.",inset,-logTop,800)
    controller.empty:SetHeight(rowHeight);controller.empty:SetJustifyV("MIDDLE")
    CreatePager(frame,controller)

    local detail
    local function ItemControl(parent)
        local control=UI.CreateControl(nil,parent)
        control.label=Label(control,"",0,0,100)
        control.label:SetTextColor(1,1,1)
        if control.label.SetWordWrap then control.label:SetWordWrap(true) end
        if control.label.SetNonSpaceWrap then control.label:SetNonSpaceWrap(true) end
        control:SetScript("OnEnter",function()
            UI.ShowItemTooltip(this)
            if detail and detail:IsShown() then detail:LayoutContent(detail:GetWidth(),detail:GetHeight()) end
        end)
        control:SetScript("OnLeave",function() if GameTooltip then GameTooltip:Hide() end end)
        control:SetScript("OnClick",function() UI.HandleItemClick(this) end)
        return control
    end
    local function Cell(parent)
        local cell=UI.CreateContainer(nil,parent);cell.links={}
        UI.ApplyInsetSurface(cell,"ruleRow")
        cell.caption=Label(cell,"",0,0,100);cell.caption:SetTextColor(unpack(UI.Theme.colors.goldText))
        cell.text=Label(cell,"",0,-18,100);cell.text:SetTextColor(1,1,1)
        if cell.text.SetWordWrap then cell.text:SetWordWrap(true) end
        if cell.text.SetNonSpaceWrap then cell.text:SetNonSpaceWrap(true) end
        return cell
    end
    local function MeasureCaption(cell,label)
        cell.caption:SetWidth(0);cell.caption:SetHeight(0)
        cell.caption:SetText(label..":")
        return math.ceil(cell.caption:GetStringWidth())
    end
    local function LayoutCell(cell,value,field,captionWidth,width,index)
        local padding=6
        cell:SetWidth(width)
        UI.SetAlternatingRowColor(cell,nil,index)
        cell.caption:ClearAllPoints();cell.caption:SetPoint("TOPLEFT",cell,"TOPLEFT",padding,-5)
        cell.caption:SetWidth(captionWidth)
        local captionHeight=UI.MeasureTextHeight(cell.caption,captionWidth,true);cell.caption:SetHeight(captionHeight)
        local valueX=captionWidth+padding+6;local valueWidth=math.max(1,width-valueX-padding)
        local y=5;local items=field=="items" or field=="srItems" or field=="lootItems" or field=="item" or field=="itemId"
        local values=items and ItemValues(value,field) or nil
        local count=values and table.getn(values) or 0
        if count>0 then
            cell.text:Hide()
            for index=1,math.min(count,40) do
                local control=cell.links[index]
                if not control then control=ItemControl(cell);cell.links[index]=control end
                local item=values[index];local reference=type(item)=="table" and (item.itemId or item.name or item.item) or item
                control.itemId=tonumber(reference);control.itemName=type(item)=="table" and item.name or (type(reference)=="string" and reference or nil)
                local quantity=type(item)=="table" and tonumber(item.count) or 1
                control.labelSuffix=quantity and quantity>1 and (" x "..quantity) or ""
                control.label:SetText((control.itemId and UI.GetItemLabel(control.itemId) or tostring(reference or "None"))..control.labelSuffix)
                control:ClearAllPoints();control:SetPoint("TOPLEFT",cell,"TOPLEFT",valueX,-y);control:SetWidth(valueWidth)
                control.label:SetWidth(0);control.label:SetHeight(0)
                control:SetWidth(math.max(1,math.min(valueWidth,control.label:GetStringWidth())))
                control.label:SetWidth(valueWidth)
                local height=UI.MeasureTextHeight(control.label,valueWidth,true);control.label:SetHeight(height);control:SetHeight(height)
                control:EnableMouse(control.itemId~=nil);control:Show();y=y+height
                if index<math.min(count,40) or count>40 then y=y+4 end
            end
            if count>40 then cell.text:SetText(White((count-40).." additional items."));cell.text:Show() end
        else cell.text:SetText(White(items and "None" or Value(value,field)));cell.text:Show() end
        if cell.text:IsShown() then
            cell.text:ClearAllPoints();cell.text:SetPoint("TOPLEFT",cell,"TOPLEFT",valueX,-y);cell.text:SetWidth(valueWidth);cell.text:SetHeight(0)
            local height=UI.MeasureTextHeight(cell.text,valueWidth,true);cell.text:SetHeight(height);y=y+height
        end
        for index=math.min(count,40)+1,table.getn(cell.links) do cell.links[index].itemId=nil;cell.links[index]:Hide() end
        cell:Show();return math.max(y,5+captionHeight)+5
    end
    local function LayoutDetails(width,height)
        -- Showing or resizing the native window can request layout before the
        -- selected change has populated the comparison.
        if not detail or not detail.fields then return end
        local top=34
        local contentWidth=width-2*inset
        for _,field in ipairs(detail.summary) do
            if field.value:IsShown() then
                field.label:ClearAllPoints();field.label:SetPoint("TOPLEFT",detail,"TOPLEFT",inset,-top)
                field.value:SetWidth(contentWidth-55);field.value:SetHeight(0)
                local textHeight=UI.MeasureTextHeight(field.value,contentWidth-55,true)
                field.value:SetHeight(textHeight);top=top+math.max(14,textHeight)+5
            end
        end
        local bottom=inset+footerHeight+pagerGap
        local bodyHeight=math.max(1,height-top-bottom)
        detail.body:ClearAllPoints();detail.body:SetPoint("TOPLEFT",detail,"TOPLEFT",inset,-top)
        detail.body:SetWidth(contentWidth);detail.body:SetHeight(bodyHeight)
        UI.LayoutResponsiveCanvas(detail.canvas,function(available)
            local gap, cellInset = 6, 3
            local column=math.max(1,(available-gap)/2)
            detail.beforePanel:SetWidth(column);detail.afterPanel:SetWidth(column)
            detail.afterPanel:ClearAllPoints();detail.afterPanel:SetPoint("TOPLEFT",detail.canvas,"TOPLEFT",column+gap,0)
            local cellWidth=math.max(1,column-2*cellInset)
            detail.before:SetWidth(cellWidth);detail.after:SetWidth(cellWidth)
            local leftCaption,rightCaption=1,1
            for index,field in ipairs(detail.fields) do
                local row=detail.fieldRows[index]
                if not row then
                    row={left=Cell(detail.beforePanel),right=Cell(detail.afterPanel)}
                    detail.fieldRows[index]=row
                end
                leftCaption=math.max(leftCaption,MeasureCaption(row.left,field.leftLabel))
                rightCaption=math.max(rightCaption,MeasureCaption(row.right,field.rightLabel))
            end
            local maxCaption=math.max(1,math.floor(cellWidth*0.40))
            leftCaption=math.min(leftCaption,maxCaption);rightCaption=math.min(rightCaption,maxCaption)
            local y=23
            for index,field in ipairs(detail.fields) do
                local row=detail.fieldRows[index]
                row.left:ClearAllPoints();row.left:SetPoint("TOPLEFT",detail.beforePanel,"TOPLEFT",cellInset,-y)
                row.right:ClearAllPoints();row.right:SetPoint("TOPLEFT",detail.afterPanel,"TOPLEFT",cellInset,-y)
                local left=LayoutCell(row.left,field.before,field.field,leftCaption,cellWidth,index)
                local right=LayoutCell(row.right,field.after,field.field,rightCaption,cellWidth,index)
                local height=math.max(left,right)
                row.left:SetHeight(height);row.right:SetHeight(height)
                y=y+height
            end
            for index=table.getn(detail.fields)+1,table.getn(detail.fieldRows) do
                detail.fieldRows[index].left:Hide();detail.fieldRows[index].right:Hide()
            end
            local empty=table.getn(detail.fields)==0
            detail.beforePanel:SetHeight(y+3);detail.afterPanel:SetHeight(y+3)
            if empty then detail.beforePanel:Hide();detail.afterPanel:Hide();y=0
            else detail.beforePanel:Show();detail.afterPanel:Show();y=y+3 end
            detail.empty:ClearAllPoints();detail.empty:SetPoint("TOPLEFT",detail.canvas,"TOPLEFT",0,-y)
            detail.empty:SetWidth(available)
            if empty or detail.fields.omitted then
                detail.empty:SetText(empty and "No record details." or "Further changed fields omitted from this summary.")
                detail.empty:Show();y=y+24
            else detail.empty:Hide() end
            return y
        end,nil,contentWidth,bodyHeight)
    end
    local function ShowChange()
        if not detail or not detail.entry then return end
        local changes=detail.entry.changes
        local total=changes and table.getn(changes) or detail.entry.changeCount or 0
        detail.index=math.max(1,math.min(detail.index,total))
        local change
        if changes then change=changes[detail.index]
        else change,total=Raider.Services.RaidAudit.GetChange(detail.entry.id,detail.index) end
        local action=string.gsub(string.gsub(Log.FormatAction(detail.entry,change and change.operationStatus),"|c%x%x%x%x%x%x%x%x",""),"|r","")
        detail.summary[1].value:SetText(detail.entry.author or "Unknown")
        detail.summary[2].value:SetText(action)
        detail.summary[3].value:SetText(Timestamp(detail.entry.timestamp))
        local status=change and change.status
        local statusField=detail.summary[4]
        if status and status~="accepted" then
            statusField.value:SetText(StatusCaption(status));statusField.label:Show();statusField.value:Show()
        else statusField.label:Hide();statusField.value:Hide() end
        detail.fields=DetailsFields(change)
        SetPage(detail,total==0 and 0 or detail.index,total,total>1)
        detail.canvas.layoutViewport:SetVerticalScroll(0)
        LayoutDetails(detail:GetWidth(),detail:GetHeight())
    end
    function controller:ShowDetails(entry)
        if not self:IsVisible() or not entry then return end
        if not detail then
            detail=Dialog(frame,title.." details",560,290);self.details=detail;detail.fieldRows={}
            detail.summary={}
            for index,caption in ipairs({"Who:","Action:","Time:","Status:"}) do
                local label=Label(detail,caption,inset,0,50);label:SetTextColor(unpack(UI.Theme.colors.goldText))
                local value=Label(detail,"",inset+55,0,0)
                value:ClearAllPoints();value:SetPoint("TOPLEFT",label,"TOPLEFT",55,0)
                if value.SetWordWrap then value:SetWordWrap(true) end
                if value.SetNonSpaceWrap then value:SetNonSpaceWrap(true) end
                detail.summary[index]={label=label,value=value}
            end
            detail.body=UI.CreateContainer(nil,detail)
            detail.canvas=UI.CreateResponsiveCanvas(detail.body,"BootyRaiderLogDetail"..id)
            detail.beforePanel=UI.CreateContainer(nil,detail.canvas)
            detail.afterPanel=UI.CreateContainer(nil,detail.canvas)
            detail.beforePanel:SetPoint("TOPLEFT",detail.canvas,"TOPLEFT",0,0)
            UI.ApplyInsetSurface(detail.beforePanel,"inset",true);UI.ApplyInsetSurface(detail.afterPanel,"inset",true)
            detail.before=Label(detail.beforePanel,"Before",7,-5,0);detail.before:SetTextColor(unpack(UI.Theme.colors.goldText))
            detail.after=Label(detail.afterPanel,"After",7,-5,0);detail.after:SetTextColor(unpack(UI.Theme.colors.goldText))
            detail.empty=Label(detail.canvas,"",0,0,0)
            detail.ok=CreateOK(detail)
            CreatePager(detail,detail)
            detail.count:SetPoint("BOTTOM",detail,"BOTTOM",0,inset)
            detail.previous:SetScript("OnClick",function() detail.index=detail.index-1;ShowChange() end)
            detail.next:SetScript("OnClick",function() detail.index=detail.index+1;ShowChange() end)
            function detail:LayoutContent(w,h) if self:IsShown() then LayoutDetails(w,h) end end
            detail:SetScript("OnHide",function()
                detail.entry=nil;detail.fields=nil
                for _,row in ipairs(detail.fieldRows) do for _,cell in ipairs({row.left,row.right}) do
                    cell:Hide();for _,link in ipairs(cell.links) do link.itemId=nil;link:Hide() end
                end end
            end)
        end
        if entry.loadChanges then entry.changes=entry.loadChanges() end
        detail.entry=entry;detail.index=1;detail:Show();ShowChange()
        if UI.WindowStack then UI.WindowStack.Raise(detail,frame) end
    end

    local function CreateRow(index)
        local row=UI.CreateControl(nil,frame)
        row:SetWidth(800);row:SetHeight(rowHeight);row.cells={}
        for cell=1,3 do
            local label=Label(row,"",0,0,widths[cell])
            label:ClearAllPoints();label:SetPoint("LEFT",row,"LEFT",positions[cell]-inset,0)
            label:SetHeight(rowHeight-10);label:SetJustifyV("MIDDLE")
            row.cells[cell]=label
            if cell==1 then row.cells[cell]:SetTextColor(unpack(UI.Theme.colors.goldText)) end
            if row.cells[cell].SetWordWrap then row.cells[cell]:SetWordWrap(false) end
        end
        row:SetScript("OnClick",function() controller:ShowDetails(this.entry) end)
        UI.AttachTooltip(row,title,function()
            if not row.entry then return "" end
            return Timestamp(row.entry.timestamp).." - "..tostring(row.entry.author or "Unknown").."\n"..Log.FormatAction(row.entry)
        end)
        UI.StyleSelectableTableRow(row,math.mod(index,2)==0,false)
        UI.SetAlternatingRowColor(row,nil,index)
        controller.rows[index]=row
        return row
    end

    function controller:Refresh()
        local pageSize=self.pageSize or 1
        if not self:IsVisible() or not self.raidId then return end
        local journal=Raider.Services.RaidJournal
        local state=raidRecording and journal and journal.GetStateStatus and journal.GetStateStatus(BootyRaiderDB,self.raidId)
        self.recording=nil
        if raidRecording then self.recording=RecordingStatus(self.raidId) end
        local showOnlyStart=self.recording==false
        if self.recording==nil then
            recordingButton:Hide()
        else
            local caption=self.recording and "Stop Recording" or "Start Recording"
            local icon=self.recording and "stop" or "start"
            if recordingButton:GetText()~=caption then recordingButton:SetText(caption) end
            if recordingButton.bootyActionIconKey~=icon then UI.SetActionButtonIcon(recordingButton,icon) end
            recordingButton:ClearAllPoints()
            recordingButton:SetPoint("TOPRIGHT",frame,"TOPRIGHT",-inset,-36)
            recordingButton:Show()
        end
        self.hint:SetWidth(self.contentWidth-(recordingButton:IsShown() and recordingButton:GetWidth()+inset or 0))
        self.hint:Show()
        for _,heading in ipairs(self.headings) do if showOnlyStart then heading:Hide() else heading:Show() end end
        if showOnlyStart then
            self.hint:SetText("Raid Log recording is paused.")
            self.total=nil;SetPage(self,0,0,false)
            self.empty:Hide()
            if detail then detail:Hide() end
            for _,row in ipairs(self.rows) do row.entry=nil;row:Hide() end
            return
        end
        self.offset=math.floor(self.offset/pageSize)*pageSize
        local entries,total,notice=self.provider(self.raidId,self.offset,pageSize)
        if type(entries)~="table" or type(total)~="number" then error("Raid Log provider must return entries and total") end
        local offset=math.max(0,math.floor(math.max(0,total-1)/pageSize)*pageSize)
        if self.offset>offset then
            self.offset=offset;entries,total=self.provider(self.raidId,self.offset,pageSize)
        end
        self.total=total
        local y=logTop
        local visible=math.min(pageSize,table.getn(entries))
        local checking=false
        for index=1,visible do
            local row=self.rows[index] or CreateRow(index)
            local entry=entries[index]
            if entry.status=="checking" then checking=true end
            row.entry=entry
            row.cells[1]:SetText(Timestamp(entry.timestamp))
            row.cells[2]:SetText(tostring(entry.author or "Unknown"))
            row.cells[3]:SetText(Log.FormatAction(entry));row.cells[3]:SetWidth(self.contentWidth-250)
            row:SetWidth(self.contentWidth)
            row:ClearAllPoints();row:SetPoint("TOPLEFT",frame,"TOPLEFT",inset,-y)
            row:Show();y=y+rowHeight
        end
        local hint="Click an action for before/after details."
        if checking then
            hint="Checking Raid Log statuses..."
            local sync=Raider.Modules.RaidSyncRuntime
            if sync then sync.Wake() end
        elseif state and state.ready and not state.historyComplete then
            hint="Raid data is ready. Earlier actions are still downloading."
        end
        self.hint:SetText(notice or hint)
        for index=visible+1,table.getn(self.rows) do
            local row=self.rows[index]
            row.entry=nil;row:Hide()
        end
        if total==0 and not notice then self.empty:Show();y=y+rowHeight else self.empty:Hide() end
        self.count:ClearAllPoints();self.count:SetPoint("TOP",frame,"TOP",0,-y-pagerGap)
        SetPage(self,total==0 and 0 or (math.floor(self.offset/pageSize)+1),math.ceil(total/pageSize),true)
        if detail and detail:IsVisible() and detail.entry then ShowChange() end
    end
    function frame:LayoutContent(w,h)
        local contentWidth=w-2*inset
        controller.contentWidth=contentWidth
        controller.hint:SetWidth(contentWidth-(recordingButton:IsShown() and recordingButton:GetWidth()+inset or 0))
        controller.empty:SetWidth(contentWidth)
        local previous=controller.pageSize
        local available=h-logTop-inset-footerHeight-controller.count:GetHeight()-2*pagerGap
        controller.pageSize=math.max(1,math.min(pageLimit,math.floor(available/rowHeight)))
        controller.headings[3]:SetWidth(contentWidth-250)
        for _,row in ipairs(controller.rows) do row:SetWidth(contentWidth);row.cells[3]:SetWidth(contentWidth-250) end
        if previous~=nil and previous~=controller.pageSize and controller:IsVisible() and controller.raidId then controller:Refresh() end
    end
    function controller:Open(raidId,provider)
        self.raidId=raidId;self.provider=provider or DefaultProvider;self.offset=0
        if detail then detail:Hide() end
        frame:Show();frame:LayoutContent(frame:GetWidth(),frame:GetHeight());self:Refresh()
        if UI.WindowStack then UI.WindowStack.Raise(frame,parent) end
    end
    function controller:Close() frame:Hide() end
    function controller:IsVisible() return frame:IsVisible() end
    controller.previous:SetScript("OnClick",function() controller.offset=math.max(0,controller.offset-controller.pageSize);controller:Refresh() end)
    controller.next:SetScript("OnClick",function()
        if controller.offset+controller.pageSize<(controller.total or 0) then controller.offset=controller.offset+controller.pageSize;controller:Refresh() end
    end)
    frame:SetScript("OnHide",function()
        if detail then detail:Hide();detail.entry=nil;detail.fields=nil end
        for _,row in ipairs(controller.rows) do row.entry=nil;for _,cell in ipairs(row.cells) do cell:SetText("") end end
        controller.provider=nil;controller.raidId=nil;controller.total=nil;controller.revision=nil
    end)
    return controller
end
