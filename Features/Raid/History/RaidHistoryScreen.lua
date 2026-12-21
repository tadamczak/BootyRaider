local Raider = BootyRaider

local Session = Raider.Modules.RaidSession
local UI=Raider.UI.ComponentsAPI
local listInset, rowInset = 8, 4
local titleOffset, headingsOffset, rowsOffset = 38, 62, 82
local activeRaidLimit = 10
local ActiveSessions
local sessionSwitcher
local function ShortRaid(name) return Raider.Services.RaidRes.ShortRaidName(name) end
local function Stamp(value) return value and date("%Y-%m-%d %H:%M",value) or "Not saved yet" end

function Session.CheckActiveRaidLimit(replica)
    if replica and replica.CountActiveRaids and replica.CountActiveRaids() >= activeRaidLimit then
        return false, "You have too many active raids (maximum 10). End or remove one before starting another."
    end
    return true
end

local function UpdatePendingActiveRaids(controls,replica,status)
    if not replica or not status then return end
    local pending=replica.ListPendingActiveRaids(status.peers)
    local previous=controls.pendingActiveRaids
    local changed=not previous or table.getn(previous)~=table.getn(pending)
    if not changed then
        for index,entry in ipairs(pending) do
            local old=previous[index]
            if old.id~=entry.id or old.name~=entry.name or old.officer~=entry.officer then changed=true;break end
        end
    end
    if changed then controls.pendingActiveRaids=pending end
    return changed
end

function Session.RefreshSyncStatus(page, layoutInProgress)
    local controls=page.syncHistoryControls
    if not controls or not controls.syncStatus or not controls.syncStatus:IsShown() then return end
    local replica=Raider.Runtime and Raider.Runtime.replica
    local status=replica and replica.GetStatus()
    local gold=UI.Theme.colors.goldText
    local prefix=string.format("|cff%02x%02x%02xSync status:|r |cffffffff",math.floor(gold[1]*255),math.floor(gold[2]*255),math.floor(gold[3]*255))
    controls.syncStatus:SetText(prefix..(status and status.syncStatus or "Up to date").."|r")
    local allowed,reason=Raider.Runtime.CanStartNewRaid()
    if allowed and not controls.canStartRaid then allowed,reason=false,"Join a raid group before starting a new raid." end
    controls.scan.activeRaidLimitReason=reason
    if controls.scan.limitTooltip then
        if allowed then controls.scan.limitTooltip:Hide()
        else controls.scan.limitTooltip:Show() end
    end
    UI.SetButtonEnabled(controls.scan,allowed)
    if controls.raidListTab=="active" and UpdatePendingActiveRaids(controls,replica,status)
        and not layoutInProgress and controls.activeScroll and controls.activeScroll:IsShown() then
        ActiveSessions(page,controls,controls.activeWidth,controls.activeTop,controls.activeBottom)
    end
end

function Session.ToggleRaidSync(id)
    local api=Raider.Runtime.replica
    local ok,reason=api.SetRaidSyncEnabled(id,not api.IsRaidSyncEnabled(id))
    if not ok then Raider.Runtime.Print(reason) end
    Raider.Runtime.RefreshViews()
    if Raider.Modules.RaidSync then Raider.Modules.RaidSync.RefreshVisible() end
end
local function SyncButtonState(button,enabled)
    button.bootySyncEnabled=enabled and true or false
    local key=enabled and "refresh" or "disable"
    UI.SetTextureSource(button.icon, UI.ClassicAsset("Icons\\"..key..".tga"))
end
local function AttachSyncTooltip(button)
    UI.AttachTooltip(button,function() return button.bootySyncEnabled and "Raid sync: on" or "Raid sync: off" end,function()
        return button.bootySyncEnabled and "Stop synchronization on this character. Previously shared copies remain with other officers."
            or "Start synchronization with authorized officers."
    end)
end
local function ConfirmRaidDeletion(controls,page,active,message,remove,onRemoved)
    local key=active and "deleteActiveDialog" or "deleteSnapshotDialog"
    local dialog=controls[key]
    if not dialog then
        dialog=UI.Window.CreateProjectConfirmation(active and "BootyRaiderDeleteActiveSession" or "BootyRaiderDeleteSavedSnapshot",
            active and "Delete active session" or "Delete saved raid","Delete","trash")
        if Raider.Artwork then Raider.Artwork.AttachWindow(dialog) end
        dialog:SetWidth(390);controls[key]=dialog
        local onHide=dialog:GetScript("OnHide")
        dialog:SetScript("OnHide",function()
            if onHide then onHide() end
            if dialog.cancelWait then dialog.cancelWait();dialog.cancelWait=nil end
        end)
    end
    if UI.WindowStack then UI.WindowStack.SetOwner(dialog,page) end
    local function Delete()
        if not page:IsVisible() then return end
        local ok,reason,raidId=remove()
        if ok then dialog:Hide();onRemoved();return end
        if reason=="reconciliation-pending" then
            local replica=Raider.Runtime.replica
            if raidId and replica and replica.AfterReconciliation then
                dialog.cancelWait=replica.AfterReconciliation(raidId,function()
                    dialog.cancelWait=nil
                    if dialog:IsVisible() then Delete() end
                end)
                if dialog.cancelWait then
                    dialog:Open("Finishing local raid history before deleting this raid.")
                    UI.SetButtonEnabled(dialog.yes,false)
                    return
                end
            end
            reason="Raid history is still being prepared. Try deleting it again shortly."
        elseif reason=="conflict-requires-resolution" then
            reason="Resolve this raid's synchronization conflict before deleting it."
        end
        dialog.no:SetText("Close")
        dialog:Open(reason or "This raid could not be deleted.")
        UI.SetButtonEnabled(dialog.yes,false)
    end
    dialog:Hide()
    dialog.no:SetText("Cancel");UI.SetButtonEnabled(dialog.yes,true)
    dialog:Open(message,Delete)
end
local function FitColumns(page,controls,headers,values,available,actionWidth,flexibleColumn)
    if not controls.columnMeasure then
        local measure=UI.CreateLabel(page,nil,"OVERLAY","GameFontHighlightSmall")
        if flexibleColumn then
            measure:SetPoint("TOPLEFT",page,"TOPLEFT",0,0)
            measure:SetWidth(0);measure:SetHeight(0);measure:SetAlpha(0)
        else measure:Hide() end
        controls.columnMeasure=measure
    end
    local measure=controls.columnMeasure;local columns={};local total=0
    for index,header in ipairs(headers) do
        measure:SetText(header:GetText());local desired=measure:GetStringWidth()+12
        for _,row in ipairs(values) do measure:SetText(tostring(row[index] or ""));desired=math.max(desired,measure:GetStringWidth()+12) end
        if index==1 then desired=28 elseif index==table.getn(headers) then desired=math.max(actionWidth,desired) end
        local minimum=index==1 and 28 or math.min(desired,64)
        if flexibleColumn and index==table.getn(headers) then minimum=actionWidth end
        columns[index]={desiredWidth=desired,minimumWidth=minimum,growthWeight=index==flexibleColumn and 1 or 0};total=total+desired
    end
    measure:SetText("")
    UI.Table.AllocateColumnWidths(columns,flexibleColumn and available or math.min(available,total))
    local widths={};for index,column in ipairs(columns) do widths[index]=column.width end
    return widths
end

Session.FitRaidColumns=FitColumns

local function FitRaidListColumns(page,controls,headers,values,width,actionWidth)
    local widths=FitColumns(page,controls,headers,values,width,actionWidth)
    local actionColumn=table.getn(headers)
    local dataWidth=0
    for index=1,actionColumn-1 do dataWidth=dataWidth+widths[index] end
    local dataLimit=math.max(1,width-actionWidth)
    if dataWidth>dataLimit then
        for index=1,actionColumn-1 do widths[index]=widths[index]*dataLimit/dataWidth end
        dataWidth=dataLimit
    end
    widths[actionColumn]=actionWidth
    return widths,dataWidth
end

local function CreateRowContinuation(owner,anchor)
    local background=UI.CreateTexture(owner,nil,"BACKGROUND")
    background:SetPoint("TOPLEFT",anchor,"TOPRIGHT",0,0)
    background:SetPoint("BOTTOMLEFT",anchor,"BOTTOMRIGHT",0,0)
    return background
end

local function CreateRowFade(owner,anchor)
    local fade=CreateRowContinuation(owner,anchor)
    UI.SetTextureSource(fade,"Interface\\Buttons\\WHITE8X8")
    return fade
end

local function PaintRowContinuation(row)
    if not row.memberBackground then return end
    local red,green,blue=unpack(row.memberBackground)
    local hover=row.raidHoverAlpha
    if hover then
        red=red+((row.raidHoverRed or 1)-red)*hover
        green=green+((row.raidHoverGreen or 1)-green)*hover
        blue=blue+((row.raidHoverBlue or 1)-blue)*hover
    end
    if row.actionBackground then row.actionBackground:SetTexture(red,green,blue,1) end
    if row.backgroundFade:IsShown() then
        row.backgroundFade:SetGradientAlpha("HORIZONTAL",red,green,blue,1,red,green,blue,0)
    end
end

local function UpdateRowFade(row,width)
    local fade=row.backgroundFade
    if width>0 then fade:SetWidth(math.min(64,width));fade:Show()
    else fade:Hide() end
    PaintRowContinuation(row)
end

local function SetRowHoverTarget(row,target)
    local previous=row.raidHoverTarget
    if previous==target then return end
    row.raidHoverTarget=target
    if previous and target then return end
    if target then
        row.raidHoverAlpha,row.raidHoverRed,row.raidHoverGreen,row.raidHoverBlue=UI.SelectableTableRowEnter(row)
    else
        row.raidHoverAlpha=nil
        UI.SelectableTableRowLeave(row)
    end
    PaintRowContinuation(row)
end

local function AttachRowHover(row,actions)
    local function Leave(target)
        -- A late leave from the old control must not clear the new hover.
        if target==row.raidHoverTarget then SetRowHoverTarget(row,nil) end
    end
    row:SetScript("OnEnter",function() SetRowHoverTarget(row,row) end)
    row:SetScript("OnLeave",function() Leave(row) end)
    row:SetScript("OnHide",function() SetRowHoverTarget(row,nil) end)
    for _,button in pairs(actions) do
        local enter,leave,hide=button:GetScript("OnEnter"),button:GetScript("OnLeave"),button:GetScript("OnHide")
        button:SetScript("OnEnter",function() if enter then enter() end;SetRowHoverTarget(row,this) end)
        button:SetScript("OnLeave",function() if leave then leave() end;Leave(this) end)
        button:SetScript("OnHide",function() if hide then hide() end;Leave(this) end)
    end
end

ActiveSessions=function(page,controls,width,y,bottomY)
    local api=Raider.Runtime and Raider.Runtime.replica
    if not api or not api.ListActiveRaids then return end
    local joinOnly=controls.joinOnly
    local headingsY=y-(joinOnly and 0 or headingsOffset)
    local rowsY=y-(joinOnly and 20 or rowsOffset)
    controls.activeWidth,controls.activeTop,controls.activeBottom=width,y,bottomY
    if not controls.activeScroll then
        if not joinOnly then
            controls.activeTitle=UI.CreateLabel(page,nil,"OVERLAY","GameFontNormal")
            controls.activeTitle:SetText("Active raid sessions");UI.SetHeadingIcon(controls.activeTitle,"ping")
        end
        local scrollName=joinOnly and "BootyRaiderSwitchSessionScroll" or "BootyRaiderActiveRaidsScroll"
        controls.activeRows={};controls.activeHeaders={}
        controls.activeScroll=UI.CreateScrollFrame(scrollName,page,"UIPanelScrollFrameTemplate")
        controls.activeBar=getglobal(scrollName.."ScrollBar")
        UI.RegisterSkinnedScrollBar(controls.activeBar)
        controls.activeCanvas=UI.CreateContainer(nil,controls.activeScroll)
        controls.activeCanvas:SetWidth(1);controls.activeCanvas:SetHeight(1)
        controls.activeScroll:SetScrollChild(controls.activeCanvas)
        controls.activeScroll:EnableMouseWheel(true)
        controls.activeScroll:SetScript("OnMouseWheel",function()
            local scroll=controls.activeScroll
            local maximum=scroll.bootyActiveMaximum or 0
            local offset=scroll:GetVerticalScroll()-(arg1 or 0)*28
            scroll:SetVerticalScroll(math.max(0,math.min(maximum,offset)))
            UI.ApplyScrollRange(scroll,controls.activeBar,maximum)
        end)
        for index,text in ipairs({"#","Raid ID","Raid","Members","Created At","Storage","Last Saved","Actions"}) do controls.activeHeaders[index]=UI.CreateColumnLabel(page,text,"gold") end
        for index=1,activeRaidLimit do
            local row=UI.CreateButton(controls.activeCanvas,nil,"",width,26);row.name=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall")
            row.backgroundFade=CreateRowFade(row,row)
            row.raidType=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall")
            row.number=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall");row.members=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall");row.created=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall")
            row.storage=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall");row.lastSaved=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall")
            row.join=UI.CreateGoldToolbarButton(row,"start");row.join:SetWidth(24);row.join:SetHeight(24)
            UI.AttachTooltip(row.join,"Join session",function()
                if row.current then return "This session is already open." end
                return row.pending and "Available when the raid has synchronized." or "Continue this shared raid session."
            end)
            row.join:SetScript("OnClick",function()
                local raidId=row.raidId
                if not raidId or row.pending or row.current then return end
                local allowed,reason=Raider.Runtime.JoinActiveRaid(raidId,function(ok,failure)
                    if not ok then Raider.Runtime.Print(failure)
                    elseif joinOnly then page:Hide() end
                    Raider.Runtime.RefreshViews()
                end)
                if not allowed then Raider.Runtime.Print(reason) end
                Raider.Runtime.RefreshViews()
            end)
            if not joinOnly then
                row.sync=UI.CreateGoldToolbarButton(row,"refresh");row.sync:SetWidth(24);row.sync:SetHeight(24)
                AttachSyncTooltip(row.sync)
                row.sync:SetScript("OnClick",function() Session.ToggleRaidSync(row.raidId) end)
                row.delete=UI.CreateGoldToolbarButton(row,"trash");row.delete:SetWidth(24);row.delete:SetHeight(24)
                UI.AttachTooltip(row.delete,"Delete active session","Remove this active session for synchronizing officers. Saved snapshots are preserved.")
                row.delete:SetScript("OnClick",function()
                    local api=Raider.Runtime.replica;local id=row.raidId
                    if not id or not Raider.Services.RankPolicy.CanDeleteActiveRaid() then return end
                    local token=api.GetDeleteSessionToken(id)
                    ConfirmRaidDeletion(controls,page,true,"Delete '"..tostring(row.name:GetText())..
                        "' for all synchronizing officers? Unsaved session changes will be discarded. Saved snapshots will stay.",
                        function() return api.DeleteSession(id,token) end,Raider.Runtime.RefreshViews)
                end)
            end
            UI.StyleSelectableTableRow(row,math.mod(index,2)==0,false)
            AttachRowHover(row,{row.join,row.sync,row.delete})
            controls.activeRows[index]=row
        end
        controls.activeEmpty=UI.CreateLabel(page,nil,"OVERLAY","GameFontHighlightSmall");controls.activeEmpty:SetText("No active raid sessions")
    end
    if controls.activeTitle then
        controls.activeTitle:SetFont(controls.historyTitle:GetFont())
        controls.activeTitle:ClearAllPoints();controls.activeTitle:SetPoint("TOPLEFT",page,"TOPLEFT",listInset,y-titleOffset);controls.activeTitle:Show()
    end
    local currentId=joinOnly and api.GetJoinedRaidId()
    local list=api.ListActiveRaids(0,activeRaidLimit)
    for index,entry in ipairs(controls.pendingActiveRaids or {}) do
        if index>activeRaidLimit then break end
        table.insert(list,index,entry)
        list[activeRaidLimit+1]=nil
    end
    local values={}
    for index,entry in ipairs(list) do
        if entry.pending then
            values[index]={tostring(index),entry.name or ("Shared by "..entry.officer),"-","-","-","Receiving from "..entry.officer,"-",""}
        else
            local info=api.GetRaidInfo(entry.id)
            local members=tostring(entry.memberCount or 0)
            if entry.memberLimit then members=members.."/"..entry.memberLimit end
            values[index]={tostring(index),entry.name,ShortRaid(entry.raidType),members,
                entry.createdAt and date("%Y-%m-%d %H:%M",entry.createdAt) or "Unknown",info.storage,Stamp(info.lastSave),""}
        end
    end
    local function Measure(contentWidth)
        local actionWidth = joinOnly and 58 or 84
        local reservedFadeWidth = math.min(40, math.max(1, math.floor(contentWidth * 0.055)))
        local columnsWidth = math.max(actionWidth + 1, contentWidth - reservedFadeWidth)
        local widths,dataWidth=FitRaidListColumns(page,controls,controls.activeHeaders,values,columnsWidth,actionWidth)
        local rowWidth = dataWidth + actionWidth
        local x=listInset
        for index,label in ipairs(controls.activeHeaders) do label:ClearAllPoints();label:SetPoint("TOPLEFT",page,"TOPLEFT",x,headingsY);label:SetWidth(widths[index]-6);label:SetJustifyH("LEFT");label:Show();x=x+widths[index] end
        local rowY=0
        for index,row in ipairs(controls.activeRows) do
            local entry=list[index]
            row.raidId=nil;row.pending=nil;row.current=nil
            if entry then
                row:ClearAllPoints();row:SetPoint("TOPLEFT",controls.activeCanvas,"TOPLEFT",0,rowY);row:SetWidth(rowWidth)
                local labels={row.number,row.name,row.raidType,row.members,row.created,row.storage,row.lastSaved}
                local rowValues=values[index]
                local cellX=0;local rowHeight=26
                for column,label in ipairs(labels) do
                    local inset=column==1 and rowInset or 0
                    local cellWidth=widths[column]-4-inset
                    label:ClearAllPoints();label:SetPoint("LEFT",row,"LEFT",cellX+inset,0);label:SetWidth(cellWidth)
                    label:SetJustifyH("LEFT");label:SetJustifyV("MIDDLE");label:SetText(rowValues[column]);label:SetHeight(0)
                    local tone=entry.pending and 0.6 or 1
                    label:SetTextColor(tone,tone,tone)
                    rowHeight=math.max(rowHeight,UI.MeasureTextHeight(label,cellWidth,true)+10);cellX=cellX+widths[column]
                end
                row.raidId=entry.id;row.pending=entry.pending
                row.current=entry.id==currentId
                row.join:ClearAllPoints();row.join:SetPoint("LEFT",row,"RIGHT",rowInset-actionWidth,0)
                local canJoin=not row.pending and not row.current
                UI.SetButtonEnabled(row.join,canJoin)
                UI.SetTextureTint(row.join.icon,unpack(canJoin and UI.Theme.colors.goldIcon or UI.TextColors.gray))
                if row.sync then
                    row.sync:ClearAllPoints();row.sync:SetPoint("LEFT",row.join,"RIGHT",2,0)
                    row.delete:ClearAllPoints();row.delete:SetPoint("LEFT",row.sync,"RIGHT",2,0)
                    if row.pending then row.sync:Hide();row.delete:Hide()
                    else
                        SyncButtonState(row.sync,api.IsRaidSyncEnabled(entry.id));row.sync:Show()
                        UI.SetButtonEnabled(row.delete,Raider.Services.RankPolicy.CanDeleteActiveRaid());row.delete:Show()
                    end
                end
                UI.StyleSelectableTableRow(row,math.mod(index,2)==0,false);UI.SetAlternatingRowColor(row,nil,index)
                UpdateRowFade(row,contentWidth-rowWidth)
                row:SetHeight(rowHeight);row:Show();rowY=rowY-rowHeight-2
            end
            if not row.raidId then SetRowHoverTarget(row,nil);row:Hide() end
        end
        return -rowY
    end
    local viewportHeight=math.max(1,rowsY-bottomY)
    local contentWidth,contentHeight,_,maximum=UI.ResolveScrollLayout(width,viewportHeight,UI.ScrollGutter,Measure)
    local scroll=controls.activeScroll
    scroll:ClearAllPoints();scroll:SetPoint("TOPLEFT",page,"TOPLEFT",listInset,rowsY)
    scroll:SetWidth(contentWidth);scroll:SetHeight(viewportHeight)
    controls.activeCanvas:SetWidth(contentWidth);controls.activeCanvas:SetHeight(math.max(1,contentHeight))
    scroll.bootyActiveMaximum=maximum
    scroll:Show()
    UI.LayoutScrollBar(controls.activeBar,page,listInset+contentWidth+3,rowsY-12,viewportHeight-24)
    if scroll.UpdateScrollChildRect then scroll:UpdateScrollChildRect() end
    UI.ApplyScrollRange(scroll,controls.activeBar,maximum)
    controls.activeEmpty:ClearAllPoints();controls.activeEmpty:SetPoint("TOPLEFT",page,"TOPLEFT",listInset,rowsY-rowInset)
    if list[1] then controls.activeEmpty:Hide() else controls.activeEmpty:Show() end
end

function Session.RefreshSessionSwitcher(pendingOnly)
    local frame=sessionSwitcher
    if not frame or not frame:IsVisible() then return end
    local replica=Raider.Runtime.replica
    local changed=UpdatePendingActiveRaids(frame.controls,replica,replica and replica.GetStatus())
    if not pendingOnly or changed then frame:LayoutContent(frame:GetWidth(),frame:GetHeight()) end
end

function Session.OpenSessionSwitcher(owner)
    if not sessionSwitcher then
        local frame=UI.CreateContainer("BootyRaiderSwitchSessionDialog",UIParent)
        frame:Hide()
        frame:SetWidth(680);frame:SetHeight(315);frame:SetPoint("CENTER",UIParent,"CENTER",0,0)
        if frame.SetClampedToScreen then frame:SetClampedToScreen(true) end
        frame.controls={joinOnly=true}
        frame.title=UI.CreateHeading(frame,"Switch Session",3,"gold","ping")
        frame.close=UI.CreateWindowButton(frame,nil,"close")
        UI.Window.StyleProjectDialog(frame,"ping")
        UI.RegisterEscapeDialog(frame)
        frame.close:SetScript("OnClick",function() frame:Hide() end)
        function frame:LayoutContent(width,height)
            if self:IsVisible() then ActiveSessions(self,self.controls,width-2*listInset,-36,-height+listInset) end
        end
        UI.Window.MakeResizable(frame,{minWidth=480,minHeight=160})
        sessionSwitcher=frame
    end
    local frame=sessionSwitcher
    if UI.WindowStack then UI.WindowStack.SetOwner(frame,owner) end
    frame:Show()
    Session.RefreshSessionSwitcher()
    return frame
end

function Session.CloseSessionSwitcher()
    if sessionSwitcher then sessionSwitcher:Hide() end
end

local function HideActiveSessions(controls)
    if controls.deleteActiveDialog then controls.deleteActiveDialog:Hide() end
    for _,key in ipairs({"activeTitle","activeEmpty","activeScroll"}) do if controls[key] then controls[key]:Hide() end end
    UI.SetScrollBarVisible(controls.activeBar,false)
    for _,row in ipairs(controls.activeRows or {}) do SetRowHoverTarget(row,nil);row:Hide() end
    for _,label in ipairs(controls.activeHeaders or {}) do label:Hide() end
end

local function HideSavedRaids(controls)
    for _,button in ipairs(controls.historyButtons or {}) do
        SetRowHoverTarget(button,nil)
        if button.sync then button.sync:Hide() end
    end
    controls.historyScroll:Hide()
    UI.SetScrollBarVisible(getglobal("BootyRaiderRaidHistoryScrollScrollBar"),false)
    controls.loadRaid:Hide(); controls.historyTitle:Hide(); controls.historyEmpty:Hide()
    for _, group in ipairs({controls.historyButtons, controls.historyDeleteButtons, controls.historyLoadButtons, controls.historyEditButtons or {}, controls.historyLogButtons or {}, controls.historyHeaders}) do
        for index = 1, table.getn(group) do group[index]:Hide() end
    end
end

function Session.CloseRaidDeletion(controls)
    if not controls then return end
    if controls.deleteActiveDialog then controls.deleteActiveDialog:Hide() end
    if controls.deleteSnapshotDialog then controls.deleteSnapshotDialog:Hide() end
end
function Session.HideRaidHistoryControls(controls)
    controls.raidListTab=nil
    Session.CloseRaidDeletion(controls)
    HideActiveSessions(controls)
    HideSavedRaids(controls)
    for _,key in ipairs({"syncStatus","historyToolbar","activeRaids","savedRaids","testRaid","raidSync"}) do
        if controls[key] then controls[key]:Hide() end
    end
end

local function Cell(label, parent, x, width, text)
    label:ClearAllPoints(); label:SetPoint("LEFT", parent, "LEFT", x, 0); label:SetJustifyV("MIDDLE")
    label:SetWidth(width); label:SetHeight(0); label:SetJustifyH("LEFT")
    if label.SetWordWrap then label:SetWordWrap(true) end
    if label.SetNonSpaceWrap then label:SetNonSpaceWrap(true) end
    label:SetText(text); label:Show()
    return Raider.UI.ComponentsAPI.MeasureTextHeight(label, width, true) + 10
end

local function SnapshotStatus(info)
    if info.lifecycle=="deleted" then return info.savedLifecycle=="ended" and "Ended" or "Session removed" end
    return info.lifecycle and info.lifecycle~="ended" and "Active" or "Ended"
end

local function MeasureHistory(width, controls)
    local page, snapshots, actionY = controls.historyPage, controls.historyPage.raidHistorySnapshots, controls.historyActionY
    local canEdit = Raider.Services.RankPolicy.CanManageHistory()
    local values={}
    for index,snapshot in ipairs(snapshots) do
        local created,modified,duration=Raider.Services.RaidRes.GetSnapshotTimes(snapshot)
        local api=Raider.Runtime and Raider.Runtime.replica;local info=api and api.GetRaidInfo and api.GetRaidInfo(snapshot.syncRaidId) or {}
        modified=info.modifiedAt or modified
        values[index]={index,snapshot.id,ShortRaid(snapshot.raidName),Raider.Services.RaidRes.FormatDuration(duration),created and date("%Y-%m-%d %H:%M",created) or "Unknown",modified and date("%Y-%m-%d %H:%M",modified) or "Unknown",info.storage or "In memory",info.lastAuthor or "Unknown",SnapshotStatus(info),""}
    end
    if not controls.historyHeaders[10] then controls.historyHeaders[10]=UI.CreateColumnLabel(page,"Actions","gold") end
    local actionWidth=canEdit and 134 or 108
    -- At compact widths, give the viewport to the data and fixed action strip.
    local fadeReserve=math.min(40,math.max(0,math.floor((width-350)*0.08)))
    local widths,dataWidth=FitRaidListColumns(page,controls,controls.historyHeaders,values,width-fadeReserve,actionWidth)
    local numberWidth,nameWidth,raidWidth,durationWidth,createdWidth,modifiedWidth,storageWidth,authorWidth,statusWidth=unpack(widths)
    local x = listInset
    for index = 1, table.getn(controls.historyHeaders) do
        local heading = controls.historyHeaders[index]
        heading:ClearAllPoints(); heading:SetPoint("TOPLEFT", page, "TOPLEFT", x, actionY - headingsOffset); heading:SetWidth(widths[index] - 6); heading:SetJustifyH("LEFT"); heading:Show()
        x = x + widths[index]
    end
    controls.historyCanvas:SetWidth(width)
    local y = 0
    for index = 1, 10 do
        local snapshot, button = snapshots[index], controls.historyButtons[index]
        local deleteButton, load = controls.historyDeleteButtons[index], controls.historyLoadButtons[index]
        local edit = controls.historyEditButtons and controls.historyEditButtons[index]
        local log = controls.historyLogButtons and controls.historyLogButtons[index]
        button:ClearAllPoints(); button:SetPoint("TOPLEFT", controls.historyCanvas, "TOPLEFT", 0, y); button:SetWidth(dataWidth)
        if snapshot then
            if not button.actionBackground then
                -- Canvas textures sit beneath the action buttons and keep the row's selection hit area.
                button.actionBackground=CreateRowContinuation(controls.historyCanvas,button)
                button.backgroundFade=CreateRowFade(controls.historyCanvas,button.actionBackground)
            end
            if not button.storage then button.storage=UI.CreateLabel(button,nil,"OVERLAY","GameFontHighlightSmall");button.author=UI.CreateLabel(button,nil,"OVERLAY","GameFontHighlightSmall");button.status=UI.CreateLabel(button,nil,"OVERLAY","GameFontHighlightSmall") end
            if not button.sync then
                button.sync=UI.CreateGoldToolbarButton(controls.historyCanvas,"refresh");button.sync:SetWidth(24);button.sync:SetHeight(24)
                AttachSyncTooltip(button.sync)
                button.sync:SetScript("OnClick",function() Session.ToggleRaidSync(button.syncRaidId) end)
            end
            button.syncRaidId=snapshot.syncRaidId
            local api=Raider.Runtime and Raider.Runtime.replica
            local info=api and api.GetRaidInfo and api.GetRaidInfo(snapshot.syncRaidId) or {storage="In memory",lastAuthor="Unknown"}
            local createdAt, modifiedAt, duration = Raider.Services.RaidRes.GetSnapshotTimes(snapshot)
            modifiedAt=info.modifiedAt or modifiedAt
            local durationText = Raider.Services.RaidRes.FormatDuration(duration)
            local durationX = numberWidth + nameWidth + raidWidth
            local height = math.max(26,
                Cell(button.number, button, rowInset, numberWidth - 6, tostring(index)),
                Cell(button.label, button, numberWidth, nameWidth, tostring(snapshot.id or "Unknown")),
                Cell(button.raidName, button, numberWidth + nameWidth, raidWidth, ShortRaid(snapshot.raidName)),
                Cell(button.duration, button, durationX, durationWidth, durationText),
                Cell(button.createdAt, button, durationX + durationWidth, createdWidth, createdAt and date("%Y-%m-%d %H:%M", createdAt) or "Unknown"),
                Cell(button.savedAt, button, durationX + durationWidth + createdWidth, modifiedWidth, modifiedAt and date("%Y-%m-%d %H:%M", modifiedAt) or "Unknown"),
                Cell(button.storage,button,dataWidth-storageWidth-authorWidth-statusWidth,storageWidth,info.storage),
                Cell(button.author,button,dataWidth-authorWidth-statusWidth,authorWidth,info.lastAuthor or "Unknown"),
                Cell(button.status,button,dataWidth-statusWidth,statusWidth,SnapshotStatus(info)))
            button:SetHeight(height); button:Show()
            Raider.UI.ComponentsAPI.StyleSelectableTableRow(button, math.mod(index, 2) == 0, page.selectedRaidHistoryId == snapshot.id)
            if not button.bootySnapshotTooltip then
                button.bootySnapshotTooltip=true
                AttachRowHover(button,{load,edit,log,button.sync,deleteButton})
                UI.AttachTooltip(button,function() return button.status:GetText() end,function()
                    if button.status:GetText()=="Session removed" then
                        return "The active session was removed. Open this snapshot to recover the saved roster in a new session."
                    end
                    return "A saved copy of the raid. Open it to view the saved roster."
                end)
            end
            Raider.UI.ComponentsAPI.SetAlternatingRowColor(button, nil, index)
            button.actionBackground:SetWidth(actionWidth)
            button.actionBackground:Show()
            UpdateRowFade(button,width-dataWidth-actionWidth)
            load:SetWidth(24); load:SetHeight(24); deleteButton:SetWidth(24); deleteButton:SetHeight(24)
            load:ClearAllPoints(); load:SetPoint("LEFT", button, "RIGHT", rowInset, 0); load:Show()
            if edit then
                edit:SetWidth(24); edit:SetHeight(24); edit:ClearAllPoints(); edit:SetPoint("LEFT", load, "RIGHT", 2, 0)
                if canEdit then edit:Show() else edit:Hide() end
            end
            if log then
                log:SetWidth(24); log:SetHeight(24); log:ClearAllPoints(); log:SetPoint("LEFT", canEdit and edit or load, "RIGHT", 2, 0)
                Raider.UI.ComponentsAPI.SetButtonEnabled(log,snapshot.syncRaidId~=nil);log:Show()
            end
            button.sync:ClearAllPoints();button.sync:SetPoint("LEFT",log or canEdit and edit or load,"RIGHT",2,0);button.sync:Show()
            UI.SetButtonEnabled(button.sync,snapshot.syncRaidId~=nil and canEdit);SyncButtonState(button.sync,api and api.IsRaidSyncEnabled(snapshot.syncRaidId) and snapshot.syncRaidId~=nil)
            deleteButton:ClearAllPoints(); deleteButton:SetPoint("LEFT", button.sync, "RIGHT", 2, 0); deleteButton:Show()
            y = y - height - 2
        else
            SetRowHoverTarget(button,nil)
            if button.actionBackground then button.actionBackground:Hide();button.backgroundFade:Hide() end
            if button.sync then button.sync:Hide() end;button.number:Hide(); button:Hide(); load:Hide(); deleteButton:Hide(); if edit then edit:Hide() end; if log then log:Hide() end
        end
    end
    return math.max(1, -y - 2)
end

local function CreateRaidListTab(page,controls,tab,text,icon,description)
    local button=UI.CreateButton(page,nil,text,110,22)
    button.bootyClassicKeepNormalSurface=true
    UI.SetClassicButtonIcon(button,icon,13,7,0)
    UI.AttachGoldHoverBorder(button,0.35,0.35,0.35,1)
    UI.AttachTooltip(button,text,description)
    button:SetScript("OnClick",function()
        if controls.raidListTab==tab then return end
        controls.raidListTab=tab
        Session.ShowRaidHistoryControls(page,controls,controls.canStartRaid)
    end)
    return button
end

function Session.ShowRaidHistoryControls(page, controls, canStartRaid)
    if page.convertRaidButton then page.convertRaidButton:Hide() end
    page.syncHistoryControls=controls;controls.canStartRaid=canStartRaid
    local pageWidth, pageHeight = UI.GetFrameSpan(page)
    local width = math.max(1, pageWidth - 2*listInset)
    local tabWidth, buttonHeight = 110, 22
    local newWidth, testWidth, syncWidth = 88, 88, 64
    local footerTop = listInset + buttonHeight + rowInset
    local padding, outset = 8, page.bootyStandalone and 0 or 4
    local sideInset = padding - outset
    local toolbarWidth = math.max(1, pageWidth - 2*sideInset)
    local navigation = page.bootyStandalone and page:GetParent()
    local gap = navigation and navigation.bootyNavigationButtonGap or 4
    local hideHeading = Raider.Settings.HideSectionHeader(BootyRaiderDB,"raidHideSectionHeader",page.bootyStandalone)
    -- If the standalone tab rail is shared, its lower edge is slightly above the page.
    local toolbarY = hideHeading and (navigation and navigation.bootyContentTopInset or 0) or -38
    if controls.title then
        controls.title:SetText("Raid");controls.title:ClearAllPoints();controls.title:SetPoint("TOPLEFT",page,"TOPLEFT",8,-8)
        if hideHeading then controls.title:Hide() else controls.title:Show() end
    end
    if controls.unavailable then controls.unavailable:Hide() end
    if not controls.historyToolbar then
        controls.historyToolbar=UI.CreateToolbarSurface(page,true,true)
        controls.historyToolbar:SetFrameLevel(page:GetFrameLevel())
        -- Match the filter strip's host-specific inner rail alignment.
        controls.historyToolbar.bootyBorderOutsetLeft=outset;controls.historyToolbar.bootyBorderOutsetRight=outset
        UI.SetSurfaceHorizontalBorders(controls.historyToolbar,true,true)
    end
    if not controls.activeRaids then
        controls.activeRaids=CreateRaidListTab(page,controls,"active","Active Raids","ping","Open the list of active raid sessions.")
        controls.savedRaids=CreateRaidListTab(page,controls,"saved","Saved Raids","archive","Open the list of saved raids.")
    end
    controls.raidListTab=controls.raidListTab or "active"
    local canSync=controls.raidSync and Raider.Services.RankPolicy.CanManageHistory()
    local infoWidth=controls.raidInfo and controls.raidInfo:GetWidth()+gap or 0
    local actionsWidth=2*tabWidth+newWidth+testWidth+3*gap+(canSync and syncWidth+gap or 0)
    local compact=actionsWidth+infoWidth>toolbarWidth
    local rowOffset=compact and buttonHeight+gap or 0
    if not controls.syncStatus then controls.syncStatus=UI.CreateLabel(page,nil,"OVERLAY","GameFontHighlightSmall") end
    controls.syncStatus:ClearAllPoints();controls.syncStatus:SetPoint("BOTTOMLEFT",page,"BOTTOMLEFT",listInset,listInset)
    controls.syncStatus:SetWidth(width);controls.syncStatus:SetJustifyH("LEFT");controls.syncStatus:SetJustifyV("MIDDLE")
    if controls.syncStatus.SetWordWrap then controls.syncStatus:SetWordWrap(false) end
    controls.syncStatus:SetHeight(buttonHeight);controls.syncStatus:Show();Session.RefreshSyncStatus(page,true)
    local rowHeight=math.max(buttonHeight,controls.raidInfo and controls.raidInfo:GetHeight() or 0)
    local firstRowY=toolbarY-padding
    local rowCenterY=firstRowY-rowOffset-rowHeight/2
    local actionY=rowCenterY+buttonHeight/2
    local firstRowWidth=compact and math.max(1,math.min(tabWidth,math.floor((toolbarWidth-newWidth-2*gap)/2))) or tabWidth
    controls.activeRaids:ClearAllPoints();controls.activeRaids:SetPoint("TOPLEFT",page,"TOPLEFT",sideInset,compact and firstRowY or actionY)
    controls.activeRaids:SetWidth(firstRowWidth);controls.activeRaids:Show()
    controls.savedRaids:ClearAllPoints();controls.savedRaids:SetPoint("LEFT",controls.activeRaids,"RIGHT",gap,0)
    controls.savedRaids:SetWidth(firstRowWidth);controls.savedRaids:Show()
    UI.SetClassicButtonSelected(controls.activeRaids,controls.raidListTab=="active")
    UI.SetClassicButtonSelected(controls.savedRaids,controls.raidListTab=="saved")
    controls.scan:ClearAllPoints();controls.scan:SetPoint("LEFT",controls.savedRaids,"RIGHT",gap,0)
    controls.scan:SetWidth(newWidth);controls.scan:SetHeight(buttonHeight);controls.scan:SetText("New Raid");controls.scan:Show()
    controls.loadRaid:Hide()
    controls.testRaid:ClearAllPoints()
    if compact then
        controls.testRaid:SetPoint("TOPLEFT",page,"TOPLEFT",sideInset,actionY)
    else controls.testRaid:SetPoint("LEFT",controls.scan,"RIGHT",gap,0) end
    controls.testRaid:SetWidth(testWidth);controls.testRaid:SetHeight(buttonHeight);controls.testRaid:Show()
    UI.SetClassicButtonIcon(controls.scan,"start",13,7,0)
    UI.SetClassicButtonIcon(controls.testRaid,"analyze",13,7,0)
    if canSync then
        controls.raidSync:SetText("Sync");controls.raidSync:SetWidth(syncWidth);controls.raidSync:SetHeight(buttonHeight)
        UI.SetButtonEnabled(controls.raidSync,true)
        controls.raidSync:ClearAllPoints();controls.raidSync:SetPoint("LEFT",controls.testRaid,"RIGHT",gap,0);controls.raidSync:Show()
        UI.SetClassicButtonIcon(controls.raidSync,"refresh",13,7,0)
    elseif controls.raidSync then controls.raidSync:Hide() end
    if controls.raidInfo then
        controls.raidInfo:ClearAllPoints();controls.raidInfo:SetPoint("RIGHT",page,"TOPRIGHT",-sideInset,rowCenterY);controls.raidInfo:Show()
    end
    for _,button in ipairs({controls.activeRaids,controls.savedRaids,controls.scan,controls.testRaid,controls.raidSync,controls.raidInfo}) do
        button.bootyCaptionBottomInset=0;UI.ApplyButtonCaptionBaseline(button)
    end
    controls.historyToolbar:ClearAllPoints()
    controls.historyToolbar:SetPoint("TOPLEFT",page,"TOPLEFT",0,toolbarY)
    controls.historyToolbar:SetPoint("TOPRIGHT",page,"TOPRIGHT",0,toolbarY)
    controls.historyToolbar:SetHeight(rowHeight+rowOffset+2*padding);controls.historyToolbar:Show()
    actionY=firstRowY-rowOffset-rowHeight+buttonHeight
    if controls.raidListTab=="active" then
        HideSavedRaids(controls)
        ActiveSessions(page,controls,width,actionY,footerTop-pageHeight)
        return
    end
    HideActiveSessions(controls)
    controls.historyTitle:ClearAllPoints(); controls.historyTitle:SetPoint("TOPLEFT", page, "TOPLEFT", listInset, actionY - titleOffset); controls.historyTitle:Show()
    local snapshots = page.getRaidHistory and page.getRaidHistory() or {}; page.raidHistorySnapshots = snapshots
    if not Raider.UI.ComponentsAPI.ApplySelectionListStyle(controls.historyButtons, snapshots, page.selectedRaidHistoryId, controls.loadRaid) then page.selectedRaidHistoryId = nil end
    controls.historyPage = page; controls.historyActionY = actionY
    page.raidHistoryHeaderY = actionY - headingsOffset
    page.raidHistoryRowsY = actionY - rowsOffset
    local viewportHeight = math.max(1, pageHeight + actionY - rowsOffset - footerTop)
    local contentWidth, contentHeight, overflow, maximum = UI.ResolveScrollLayout(width, viewportHeight, UI.ScrollGutter, MeasureHistory, controls)
    controls.historyScroll:ClearAllPoints()
    controls.historyScroll:SetPoint("TOPLEFT", page, "TOPLEFT", listInset, actionY - rowsOffset)
    controls.historyScroll:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -listInset - (overflow and UI.ScrollGutter or 0), footerTop)
    controls.historyCanvas:SetWidth(contentWidth); controls.historyCanvas:SetHeight(contentHeight)
    controls.historyScroll.bootyHistoryMaximum=maximum
    controls.historyScroll:Show()
    local bar = getglobal("BootyRaiderRaidHistoryScrollScrollBar")
    if bar then
        bar:ClearAllPoints()
        UI.SetScrollBarPoint(bar, "TOPRIGHT", page, "TOPRIGHT", -listInset, actionY - 98)
        UI.SetScrollBarPoint(bar, "BOTTOMRIGHT", page, "BOTTOMRIGHT", -listInset, footerTop + 16)
    end
    if controls.historyScroll.UpdateScrollChildRect then controls.historyScroll:UpdateScrollChildRect() end
    UI.ApplyScrollRange(controls.historyScroll, bar, maximum)
    controls.historyScroll.bootyScrollGutter = overflow and UI.ScrollGutter or 0
    if table.getn(snapshots) == 0 then
        controls.historyEmpty:ClearAllPoints(); controls.historyEmpty:SetPoint("TOPLEFT", page, "TOPLEFT", listInset, actionY - rowsOffset - rowInset); controls.historyEmpty:Show()
    else controls.historyEmpty:Hide() end
end

function Session.AttachHistoryActions(options, controls, resetIssueAttention)
    options.page.getRaidHistory = options.getRaidHistory
    local editRaidDialog = Raider.Modules.RaidEdit.Create("BootyRaiderEditRaidDialog", options.page, options.updateRaidMetadata,
        function(previousId, nextId)
            if options.page.selectedRaidHistoryId == previousId then options.page.selectedRaidHistoryId = nextId end
            Session.ShowRaidHistoryControls(options.page, controls, options.isInRaid())
            options.refresh()
        end, options.showSavedPopup)
    options.page.editRaidDialog = editRaidDialog
    local historyIndex
    for historyIndex = 1, 10 do
        controls.historyButtons[historyIndex]:SetScript("OnClick", function()
            local snapshot = options.page.raidHistorySnapshots and options.page.raidHistorySnapshots[this.historyIndex]
            local snapshotId = snapshot and snapshot.id or nil
            if options.page.selectedRaidHistoryId == snapshotId then options.page.selectedRaidHistoryId = nil
            else options.page.selectedRaidHistoryId = snapshotId end
            Session.ShowRaidHistoryControls(options.page, controls, options.isInRaid())
        end)
        controls.historyDeleteButtons[historyIndex]:SetScript("OnClick", function()
            local snapshot = options.page.raidHistorySnapshots and options.page.raidHistorySnapshots[this.historyIndex]
            if not snapshot then return end
            local id=snapshot.id
            local expected={syncRaidId=snapshot.syncRaidId,savedAt=snapshot.savedAt,modifiedAt=snapshot.modifiedAt}
            ConfirmRaidDeletion(controls,options.page,false,"Delete saved raid '"..tostring(id).."'?",
                function() return options.deleteRaidSnapshot(id,expected) end,
                function()
                    if options.page.selectedRaidHistoryId==id then options.page.selectedRaidHistoryId=nil end
                    Session.ShowRaidHistoryControls(options.page,controls,options.isInRaid())
                end)
        end)
        controls.historyEditButtons[historyIndex]:SetScript("OnClick", function()
            if not Raider.Services.RankPolicy.CanManageHistory() then return end
            local snapshot = options.page.raidHistorySnapshots and options.page.raidHistorySnapshots[this.historyIndex]
            if snapshot then editRaidDialog:Open(snapshot) end
        end)
        controls.historyLogButtons[historyIndex]:SetScript("OnClick", function()
            local snapshot = options.page.raidHistorySnapshots and options.page.raidHistorySnapshots[this.historyIndex]
            if snapshot and options.page.OpenRaidLog then options.page.OpenRaidLog(snapshot) end
        end)
    end
    local function LoadSelectedRaid()
        if not options.page.selectedRaidHistoryId then return false end
        local function Loaded(attendance,reason)
            if not attendance then if reason then options.reportError(reason) end;options.refresh();return end
            resetIssueAttention(options.page)
            options.openSavedRaid()
            options.refresh()
        end
        if options.beginLoadRaidSnapshot then
            local started,reason=options.beginLoadRaidSnapshot(options.page.selectedRaidHistoryId,Loaded)
            if not started then Loaded(nil,reason) end
            return started
        end
        local attendance=options.loadRaidSnapshot(options.page.selectedRaidHistoryId)
        if attendance then Loaded(attendance);return true end
        return false
    end
    controls.loadRaid:SetScript("OnClick", LoadSelectedRaid)
    for _, button in ipairs(controls.historyLoadButtons) do
        button:SetScript("OnClick", function()
            local snapshot = options.page.raidHistorySnapshots and options.page.raidHistorySnapshots[this.historyIndex]
            if not snapshot then return end
            options.page.selectedRaidHistoryId = snapshot.id
            LoadSelectedRaid()
        end)
    end
    return LoadSelectedRaid, options.offerRecording
end
