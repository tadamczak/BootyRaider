local Raider = BootyRaider

local Session = Raider.Modules.RaidSession
local UI=Raider.UI.ComponentsAPI
local listInset, rowInset = 8, 4
local titleOffset, headingsOffset, rowsOffset = 38, 62, 82
local function ShortRaid(name) return Raider.Services.RaidRes.ShortRaidName(name) end
local function Stamp(value) return value and date("%Y-%m-%d %H:%M",value) or "Not saved yet" end

function Session.RefreshSyncStatus(page)
    local controls=page.syncHistoryControls
    if not controls or not controls.syncStatus or not controls.syncStatus:IsShown() then return end
    local replica=Raider.Runtime and Raider.Runtime.replica
    local status=replica and replica.GetStatus()
    local gold=UI.Theme.colors.goldText
    local prefix=string.format("|cff%02x%02x%02xSync status:|r |cffffffff",math.floor(gold[1]*255),math.floor(gold[2]*255),math.floor(gold[3]*255))
    controls.syncStatus:SetText(prefix..(status and status.syncStatus or "Up to date").."|r")
    local canJoin=Raider.Modules.RaidSyncRuntime.CanJoinRaid()
    UI.SetButtonEnabled(controls.scan,controls.canStartRaid and canJoin)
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
    UI.AttachTooltip(button,enabled and "Raid sync: on" or "Raid sync: off",enabled and "Stop synchronization on this character. Previously shared copies remain with other officers." or "Start synchronization with authorized officers.")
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

local function ActiveSessions(page,controls,width,y)
    local api=Raider.Runtime and Raider.Runtime.replica
    if not api or not api.ListActiveRaids then return end
    if not controls.activeTitle then
        controls.activeTitle=UI.CreateLabel(page,nil,"OVERLAY","GameFontNormal")
        controls.activeTitle:SetText("Active raid sessions");UI.SetHeadingIcon(controls.activeTitle,"ping")
        controls.activeRows={};controls.activeOffset=0;controls.activeHeaders={}
        for index,text in ipairs({"#","Raid ID","Raid","Members","Created At","Storage","Last Saved","Actions"}) do controls.activeHeaders[index]=UI.CreateColumnLabel(page,text,"gold") end
        for index=1,4 do
            local row=UI.CreateButton(page,nil,"",width,26);row.name=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall")
            row.backgroundFade=UI.CreateTexture(row,nil,"BACKGROUND")
            UI.SetTextureSource(row.backgroundFade,"Interface\\Buttons\\WHITE8X8")
            row.backgroundFade:SetPoint("TOPLEFT",row,"TOPRIGHT",0,0)
            row.backgroundFade:SetPoint("BOTTOMLEFT",row,"BOTTOMRIGHT",0,0)
            row.raidType=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall")
            row.number=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall");row.members=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall");row.created=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall")
            row.storage=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall");row.lastSaved=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall")
            row.join=UI.CreateGoldToolbarButton(row,"start");row.join:SetWidth(24);row.join:SetHeight(24)
            UI.AttachTooltip(row.join,"Join session","Continue this shared raid session.")
            row.join:SetScript("OnClick",function()
                local raidId=row.raidId
                local allowed,reason=Raider.Modules.RaidSyncRuntime.CanJoinRaid(raidId)
                if allowed then allowed,reason=Raider.Runtime.replica.BeginRecover(raidId,false,function(ok,failure,joinedId)
                    if ok then Raider.Runtime.OnRaidJoined(joinedId or raidId)
                    else Raider.Runtime.Print(failure) end
                    Raider.Runtime.RefreshViews()
                end) end
                if not allowed then Raider.Runtime.Print(reason) end
                Raider.Runtime.RefreshViews()
            end)
            row.sync=UI.CreateGoldToolbarButton(row,"refresh");row.sync:SetWidth(24);row.sync:SetHeight(24)
            UI.AttachTooltip(row.sync,"Raid sync","Toggle synchronization on this character. Stopping does not remove copies already shared with other officers.")
            row.sync:SetScript("OnClick",function() Session.ToggleRaidSync(row.raidId) end)
            row.delete=UI.CreateGoldToolbarButton(row,"trash");row.delete:SetWidth(24);row.delete:SetHeight(24)
            UI.AttachTooltip(row.delete,"Delete active session","Remove this active session for synchronizing officers. Saved snapshots are preserved.")
            row.delete:SetScript("OnClick",function()
                local api=Raider.Runtime.replica;local id=row.raidId
                if not id or not Raider.Services.RankPolicy.CanManageHistory() then return end
                local token=api.GetDeleteSessionToken(id)
                if not controls.deleteActiveDialog then
                    controls.deleteActiveDialog=UI.Window.CreateProjectConfirmation("BootyRaiderDeleteActiveSession","Delete active session","Delete","trash")
                    controls.deleteActiveDialog:SetWidth(390)
                end
                local dialog=controls.deleteActiveDialog
                if UI.WindowStack then UI.WindowStack.SetOwner(dialog,page) end
                dialog:Open("Delete '"..tostring(row.name:GetText()).."' for all synchronizing officers? Unsaved session changes will be discarded. Saved snapshots will stay.",function()
                    local ok,reason=api.DeleteSession(id,token)
                    if not ok then Raider.Runtime.Print(reason) end
                    Raider.Runtime.RefreshViews()
                end)
            end)
            controls.activeRows[index]=row
        end
        controls.activeEmpty=UI.CreateLabel(page,nil,"OVERLAY","GameFontHighlightSmall");controls.activeEmpty:SetText("No active raid sessions")
        controls.activePrevious=UI.CreateButton(page,nil,"<",24,22)
        controls.activeNext=UI.CreateButton(page,nil,">",24,22)
        controls.activePrevious:SetScript("OnClick",function() controls.activeOffset=math.max(0,controls.activeOffset-4);Raider.Runtime.RefreshViews() end)
        controls.activeNext:SetScript("OnClick",function() controls.activeOffset=controls.activeOffset+4;Raider.Runtime.RefreshViews() end)
    end
    controls.activeTitle:SetFont(controls.historyTitle:GetFont())
    local list,total=api.ListActiveRaids(controls.activeOffset,4)
    if controls.activeOffset>=total and controls.activeOffset>0 then controls.activeOffset=0;list,total=api.ListActiveRaids(0,4) end
    controls.activeTitle:ClearAllPoints();controls.activeTitle:SetPoint("TOPLEFT",page,"TOPLEFT",listInset,y-titleOffset);controls.activeTitle:Show()
    controls.activePrevious:ClearAllPoints();controls.activePrevious:SetPoint("TOPRIGHT",page,"TOPRIGHT",-40,y-30)
    controls.activeNext:ClearAllPoints();controls.activeNext:SetPoint("TOPRIGHT",page,"TOPRIGHT",-8,y-30)
    if total>4 then controls.activePrevious:Show();controls.activeNext:Show() else controls.activePrevious:Hide();controls.activeNext:Hide() end
    UI.SetButtonEnabled(controls.activePrevious,controls.activeOffset>0);UI.SetButtonEnabled(controls.activeNext,controls.activeOffset+4<total)
    local values={}
    for index,entry in ipairs(list) do local info=api.GetRaidInfo(entry.id);values[index]={tostring(controls.activeOffset+index),entry.name,ShortRaid(entry.raidType),tostring(entry.memberCount or 0).."/"..tostring(entry.memberLimit or "?"),entry.createdAt and date("%Y-%m-%d %H:%M",entry.createdAt) or "Unknown",info.storage,Stamp(info.lastSave),""} end
    local actionWidth = 84
    local reservedFadeWidth = math.min(40, math.max(1, math.floor(width * 0.055)))
    local columnsWidth = math.max(actionWidth + 1, width - reservedFadeWidth)
    local widths=FitColumns(page,controls,controls.activeHeaders,values,columnsWidth,actionWidth)
    local dataWidth=0;for index=1,7 do dataWidth=dataWidth+widths[index] end
    local dataLimit=columnsWidth-actionWidth
    if dataWidth>dataLimit then
        for index=1,7 do widths[index]=widths[index]*dataLimit/dataWidth end
        dataWidth=dataLimit
    end
    local rowWidth = dataWidth + actionWidth
    local fadeWidth = math.max(1, math.min(64, width - rowWidth))
    widths[8]=actionWidth
    local x=listInset
    for index,label in ipairs(controls.activeHeaders) do label:ClearAllPoints();label:SetPoint("TOPLEFT",page,"TOPLEFT",x,y-headingsOffset);label:SetWidth(widths[index]-6);label:SetJustifyH("LEFT");label:Show();x=x+widths[index] end
    local rowY=y-rowsOffset
    for index,row in ipairs(controls.activeRows) do
        local entry=list[index];row.raidId=entry and entry.id
        if entry then
            row:ClearAllPoints();row:SetPoint("TOPLEFT",page,"TOPLEFT",listInset,rowY);row:SetWidth(rowWidth)
            local labels={row.number,row.name,row.raidType,row.members,row.created,row.storage,row.lastSaved}
            local info=api.GetRaidInfo(entry.id)
            local values={tostring(controls.activeOffset+index),entry.name,ShortRaid(entry.raidType),tostring(entry.memberCount or 0).."/"..tostring(entry.memberLimit or "?"),entry.createdAt and date("%Y-%m-%d %H:%M",entry.createdAt) or "Unknown",info.storage,Stamp(info.lastSave)}
            local cellX=0;local rowHeight=26
            for column,label in ipairs(labels) do
                local inset=column==1 and rowInset or 0
                local cellWidth=widths[column]-4-inset
                label:ClearAllPoints();label:SetPoint("LEFT",row,"LEFT",cellX+inset,0);label:SetWidth(cellWidth)
                label:SetJustifyH("LEFT");label:SetJustifyV("MIDDLE");label:SetText(values[column]);label:SetHeight(0)
                rowHeight=math.max(rowHeight,UI.MeasureTextHeight(label,cellWidth,true)+10);cellX=cellX+widths[column]
            end
            row.join:ClearAllPoints();row.join:SetPoint("LEFT",row,"RIGHT",rowInset-actionWidth,0)
            row.sync:ClearAllPoints();row.sync:SetPoint("LEFT",row.join,"RIGHT",2,0);SyncButtonState(row.sync,api.IsRaidSyncEnabled(entry.id))
            row.delete:ClearAllPoints();row.delete:SetPoint("LEFT",row.sync,"RIGHT",2,0)
            UI.SetButtonEnabled(row.delete,Raider.Services.RankPolicy.CanManageHistory())
            UI.StyleSelectableTableRow(row,math.mod(index,2)==0,false);UI.SetAlternatingRowColor(row,nil,index)
            local red, green, blue = unpack(row.memberBackground)
            row.backgroundFade:SetWidth(fadeWidth)
            row.backgroundFade:SetGradientAlpha("HORIZONTAL",red,green,blue,1,red,green,blue,0)
            row:SetHeight(rowHeight);row:Show();rowY=rowY-rowHeight-2
        else row:Hide() end
    end
    controls.activeEmpty:ClearAllPoints();controls.activeEmpty:SetPoint("TOPLEFT",page,"TOPLEFT",listInset,y-rowsOffset-rowInset)
    if total==0 then controls.activeEmpty:Show() else controls.activeEmpty:Hide() end
end

local function HideActiveSessions(controls)
    if controls.deleteActiveDialog then controls.deleteActiveDialog:Hide() end
    for _,key in ipairs({"activeTitle","activeEmpty","activePrevious","activeNext"}) do if controls[key] then controls[key]:Hide() end end
    for _,row in ipairs(controls.activeRows or {}) do row:Hide() end
    for _,label in ipairs(controls.activeHeaders or {}) do label:Hide() end
end

local function HideSavedRaids(controls)
    for _,button in ipairs(controls.historyButtons or {}) do if button.sync then button.sync:Hide() end end
    controls.historyScroll:Hide()
    UI.SetScrollBarVisible(getglobal("BootyRaiderRaidHistoryScrollScrollBar"),false)
    controls.loadRaid:Hide(); controls.historyTitle:Hide(); controls.historyEmpty:Hide()
    for _, group in ipairs({controls.historyButtons, controls.historyDeleteButtons, controls.historyLoadButtons, controls.historyEditButtons or {}, controls.historyLogButtons or {}, controls.historyHeaders}) do
        for index = 1, table.getn(group) do group[index]:Hide() end
    end
end

function Session.HideRaidHistoryControls(controls)
    controls.raidListTab=nil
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
    local widths=FitColumns(page,controls,controls.historyHeaders,values,width,canEdit and 134 or 108)
    local numberWidth,nameWidth,raidWidth,durationWidth,createdWidth,modifiedWidth,storageWidth,authorWidth,statusWidth=unpack(widths)
    local dataWidth=0;for index=1,9 do dataWidth=dataWidth+widths[index] end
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
            if not button.storage then button.storage=UI.CreateLabel(button,nil,"OVERLAY","GameFontHighlightSmall");button.author=UI.CreateLabel(button,nil,"OVERLAY","GameFontHighlightSmall");button.status=UI.CreateLabel(button,nil,"OVERLAY","GameFontHighlightSmall") end
            if not button.sync then
                button.sync=UI.CreateGoldToolbarButton(controls.historyCanvas,"refresh");button.sync:SetWidth(24);button.sync:SetHeight(24)
                UI.AttachTooltip(button.sync,"Raid sync","Toggle synchronization on this character. Stopping does not remove previously shared copies.")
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
                UI.AttachTooltip(button,function() return button.status:GetText() end,function()
                    if button.status:GetText()=="Session removed" then
                        return "The active session was removed. Open this snapshot to recover the saved roster in a new session."
                    end
                    return "A saved copy of the raid. Open it to view the saved roster."
                end)
            end
            Raider.UI.ComponentsAPI.SetAlternatingRowColor(button, nil, index)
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
        else if button.sync then button.sync:Hide() end;button.number:Hide(); button:Hide(); load:Hide(); deleteButton:Hide(); if edit then edit:Hide() end; if log then log:Hide() end end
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
    local pageWidth = UI.GetFrameSpan(page)
    local width = math.max(1, pageWidth - 16)
    local rightInset, buttonWidth, buttonHeight, syncWidth = 8, 110, 22, 78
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
    local statusX=4*(buttonWidth+gap)+(canSync and syncWidth+gap or 0)
    local compact=toolbarWidth-statusX-infoWidth<170
    local rowOffset=compact and buttonHeight+gap or 0
    local testWidth=compact and 94 or buttonWidth
    if compact then statusX=testWidth+gap+(canSync and syncWidth+gap or 0) end
    if not controls.syncStatus then controls.syncStatus=UI.CreateLabel(page,nil,"OVERLAY","GameFontHighlightSmall") end
    local statusWidth=math.max(1,toolbarWidth-statusX-infoWidth)
    controls.syncStatus:SetWidth(statusWidth);controls.syncStatus:SetJustifyH("LEFT");controls.syncStatus:SetJustifyV("MIDDLE")
    if controls.syncStatus.SetWordWrap then controls.syncStatus:SetWordWrap(true) end
    controls.syncStatus:SetHeight(0);controls.syncStatus:Show();Session.RefreshSyncStatus(page)
    local rowHeight=math.max(buttonHeight,controls.raidInfo and controls.raidInfo:GetHeight() or 0,
        UI.MeasureTextHeight(controls.syncStatus,statusWidth,true))
    local firstRowY=toolbarY-padding
    local rowCenterY=firstRowY-rowOffset-rowHeight/2
    local actionY=rowCenterY+buttonHeight/2
    local firstRowWidth=compact and math.max(1,math.min(buttonWidth,math.floor((toolbarWidth-2*gap)/3))) or buttonWidth
    controls.activeRaids:ClearAllPoints();controls.activeRaids:SetPoint("TOPLEFT",page,"TOPLEFT",sideInset,compact and firstRowY or actionY)
    controls.activeRaids:SetWidth(firstRowWidth);controls.activeRaids:Show()
    controls.savedRaids:ClearAllPoints();controls.savedRaids:SetPoint("LEFT",controls.activeRaids,"RIGHT",gap,0)
    controls.savedRaids:SetWidth(firstRowWidth);controls.savedRaids:Show()
    UI.SetClassicButtonSelected(controls.activeRaids,controls.raidListTab=="active")
    UI.SetClassicButtonSelected(controls.savedRaids,controls.raidListTab=="saved")
    controls.scan:ClearAllPoints();controls.scan:SetPoint("LEFT",controls.savedRaids,"RIGHT",gap,0)
    controls.scan:SetWidth(firstRowWidth);controls.scan:SetHeight(buttonHeight);controls.scan:SetText("New Raid");controls.scan:Show()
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
    controls.syncStatus:ClearAllPoints();controls.syncStatus:SetPoint("LEFT",canSync and controls.raidSync or controls.testRaid,"RIGHT",gap,0)
    controls.historyToolbar:ClearAllPoints()
    controls.historyToolbar:SetPoint("TOPLEFT",page,"TOPLEFT",0,toolbarY)
    controls.historyToolbar:SetPoint("TOPRIGHT",page,"TOPRIGHT",0,toolbarY)
    controls.historyToolbar:SetHeight(rowHeight+rowOffset+2*padding);controls.historyToolbar:Show()
    actionY=firstRowY-rowOffset-rowHeight+buttonHeight
    if controls.raidListTab=="active" then
        HideSavedRaids(controls)
        ActiveSessions(page,controls,width,actionY)
        return
    end
    HideActiveSessions(controls)
    controls.historyTitle:ClearAllPoints(); controls.historyTitle:SetPoint("TOPLEFT", page, "TOPLEFT", listInset, actionY - titleOffset); controls.historyTitle:Show()
    local snapshots = page.getRaidHistory and page.getRaidHistory() or {}; page.raidHistorySnapshots = snapshots
    if not Raider.UI.ComponentsAPI.ApplySelectionListStyle(controls.historyButtons, snapshots, page.selectedRaidHistoryId, controls.loadRaid) then page.selectedRaidHistoryId = nil end
    controls.historyPage = page; controls.historyActionY = actionY
    page.raidHistoryHeaderY = actionY - headingsOffset
    page.raidHistoryRowsY = actionY - rowsOffset
    local _, pageHeight = Raider.UI.ComponentsAPI.GetFrameSpan(page)
    local viewportHeight = math.max(1, pageHeight + actionY - rowsOffset - listInset)
    local UI = Raider.UI.ComponentsAPI
    local contentWidth, contentHeight, overflow, maximum = UI.ResolveScrollLayout(width, viewportHeight, UI.ScrollGutter, MeasureHistory, controls)
    controls.historyScroll:ClearAllPoints()
    controls.historyScroll:SetPoint("TOPLEFT", page, "TOPLEFT", listInset, actionY - rowsOffset)
    controls.historyScroll:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -rightInset - (overflow and UI.ScrollGutter or 0), listInset)
    controls.historyCanvas:SetWidth(contentWidth); controls.historyCanvas:SetHeight(contentHeight)
    controls.historyScroll.bootyHistoryMaximum=maximum
    controls.historyScroll:Show()
    local bar = getglobal("BootyRaiderRaidHistoryScrollScrollBar")
    if bar then
        bar:ClearAllPoints()
        UI.SetScrollBarPoint(bar, "TOPRIGHT", page, "TOPRIGHT", -rightInset, actionY - 98)
        UI.SetScrollBarPoint(bar, "BOTTOMRIGHT", page, "BOTTOMRIGHT", -rightInset, 24)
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
    local pendingDeleteRaidId = nil
    StaticPopupDialogs["BOOTY_RAIDER_DELETE_RAID_SNAPSHOT"] = {
        bootyProjectTitle = "Delete Raid", bootyProjectOwner = options.page,
        text = "Delete this saved raid snapshot?", button1 = "Delete", button2 = "Cancel",
        OnAccept = function()
            if pendingDeleteRaidId and options.deleteRaidSnapshot(pendingDeleteRaidId) then
                if options.page.selectedRaidHistoryId == pendingDeleteRaidId then options.page.selectedRaidHistoryId = nil end
                Session.ShowRaidHistoryControls(options.page, controls, options.isInRaid())
            end
            pendingDeleteRaidId = nil
        end,
        OnCancel = function() pendingDeleteRaidId = nil end,
        timeout = 0, whileDead = 1, hideOnEscape = 1,
    }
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
            pendingDeleteRaidId = snapshot.id
            Raider.UI.ComponentsAPI.ShowOpaquePopup("BOOTY_RAIDER_DELETE_RAID_SNAPSHOT")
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
