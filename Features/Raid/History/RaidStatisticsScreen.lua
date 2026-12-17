local Raider = BootyRaider
local UI = Raider.UI.ComponentsAPI

Raider.Modules = Raider.Modules or {}
local RaidStatistics = {}
Raider.Modules.RaidStatistics = RaidStatistics
local FILTER_SETTINGS={"raidStatsShowRaidFilter","raidStatsShowSearchFilter","raidStatsShowFromFilter","raidStatsShowToFilter","raidStatsShowSelectAll"}
local sectionHeaderHeight = 38
local function ContentTopInset(host)
    if host.bootyContentTopInset then return host.bootyContentTopInset end
    local owner=host.bootyContentPanel
    if owner and host.GetPoint then
        local point,relative,relativePoint,_,y=host:GetPoint()
        if point=="TOPLEFT" and relative==(owner.bootyPageHost or owner) and relativePoint=="TOPLEFT" then return math.max(0,-(y or 0)) end
    end
    return 0
end
local function CanManageHistory()
    return Raider.Services.RankPolicy.CanManageHistory()
end

local function NewestRaidFirst(left,right)
    local leftTime,rightTime=tonumber(left.savedAt) or 0,tonumber(right.savedAt) or 0
    if leftTime~=rightTime then return leftTime>rightTime end
    return tostring(left.id or "")<tostring(right.id or "")
end

local function ClearEditDraft(controller)
    controller.editMode=false;controller.editMembers=nil;controller.editBase=nil;controller.editRules=nil
    if controller.lootRulesDialog then controller.lootRulesDialog:Close() end
    if controller.editDialog then controller.editDialog:Hide() end
end

local function OnRaidSelect()
    local controller = this.statisticsController
    ClearEditDraft(controller)
    if controller.selectedHistoryIds[this.raidId] then controller.selectedHistoryIds[this.raidId] = nil
    else controller.selectedHistoryIds[this.raidId] = true end
    controller.summaryDirty = true
    controller:Render()
end

local function CopyItems(source)
    local target,index={},nil
    for index=1,table.getn(source or {}) do local item={};local key,value;for key,value in pairs(source[index]) do item[key]=value end;target[index]=item end
    return target
end

local function ReserveText(member)
    local item=member.srItems and member.srItems[1]
    return tostring(item and (item.itemId or item.name) or "")
end

local function CopyEditableMember(source)
    local target={};local key,value
    for key,value in pairs(source or {}) do if key~="srItems" and key~="lootItems" then target[key]=value end end
    target.srItems=CopyItems(source and source.srItems);target.lootItems=CopyItems(source and source.lootItems)
    target.attendance=tonumber(target.attendance);if target.attendance==nil then target.attendance=1 end
    target.attendanceText=tostring(target.attendance)
    target.srItemText=ReserveText(target)
    return target
end

local function UpdateEditMember(row)
    local member=row and row.editMember
    if not member or row.bindingEditMember then return end
    member.name=row.nameEdit:GetText() or ""
    member.attendanceText=row.attendanceEdit:GetText() or ""
    member.srItemText=row.srEdit:GetText() or ""
end

local function OnItemsClick()
    if this.inactive or not this.ownerRow or not this.ownerRow.player then return end
    local player = this.ownerRow.player
    local items = this.itemKind == "sr" and player.srItems or player.lootItems
    local kind = this.itemKind == "sr" and "Soft Reserves" or "Loot received"
    local dialog=this.statisticsController.itemDialog
    if dialog:IsShown() and dialog.sourcePlayer==player.name and dialog.sourceKind==this.itemKind then dialog:Hide();return end
    dialog.sourcePlayer=player.name;dialog.sourceKind=this.itemKind
    dialog:Open(kind .. " - " .. tostring(player.name or "Player"), items,this.itemKind)
end

local function ShowDirectItem(owner, target)
    if owner.itemId then UI.ShowItemTooltip(owner, target)
    elseif owner.itemName then UI.AnchorTooltip(target);GameTooltip:SetText(owner.itemName);GameTooltip:Show() end
end

function RaidStatistics.Create(host, getEntries, deleteEntry, updateEntry, createArtwork)
    local page=UI.CreateResponsiveCanvas(host,"BootyRaiderRaidStatisticsPage")
    local updateArtwork = createArtwork and createArtwork(page)
    local isHostVisible = host.IsVisible or host.IsShown
    local controller = { page = page, getEntries = getEntries, deleteEntry = deleteEntry, updateEntry = updateEntry, selectedHistoryIds = {}, raidButtons = {}, rows = {}, filteredEntries = {}, selectedRaids = {}, visibleHistoryIds = {}, availableHistoryIds = {}, modelDirty = true, summaryDirty = true, emptySummary = { players = {} } }
    controller.historyEntries={}
    page.statisticsController = controller
    host.statisticsController = controller
    controller.itemDialog = Raider.UI.ComponentsAPI.CreateItemListDialog("BootyRaiderRaidStatisticsItems",{
        suppressRowHover=function(kind) return kind=="loot" end,
        getSize=function(kind)
            local sizes=Raider.Database.Ensure().raidStatsItemWindowSizes
            local size=type(sizes)=="table" and sizes[kind]
            if type(size)~="table" then size=nil end
            return size and size.width or (kind=="loot" and 380 or 430),size and size.height or 350
        end,
        saveSize=function(kind,width,height)
            local db=Raider.Database.Ensure()
            if type(db.raidStatsItemWindowSizes)~="table" then db.raidStatsItemWindowSizes={} end
            local size=db.raidStatsItemWindowSizes[kind]
            if type(size)~="table" then size={};db.raidStatsItemWindowSizes[kind]=size end
            size.width=width;size.height=height
        end,
    })
    controller.title = Raider.UI.ComponentsAPI.CreateHeading(page, "", 1, "gold", "raid_stats"); controller.title:SetPoint("TOPLEFT", page, "TOPLEFT", 6, -10); controller.title:SetText("Raid Statistics")
    if Raider.Artwork then Raider.Artwork.AttachWindow(controller.itemDialog, 38, nil, true) end
    local raidNames = Raider.Services.RaidStatistics.GetRaidNames(); local raidNameIndex
    for raidNameIndex = 1, table.getn(raidNames) do controller.selectedRaids[raidNames[raidNameIndex]] = true end
    controller.filterPanel = Raider.UI.ComponentsAPI.CreateContainer(nil, page); controller.filterPanel:SetPoint("TOPLEFT", page, "TOPLEFT", 2, -40); controller.filterPanel:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -40); controller.filterPanel:SetHeight(66)
    Raider.UI.ComponentsAPI.ApplyInsetSurface(controller.filterPanel, "filter")
    controller.filterTitle = Raider.UI.ComponentsAPI.CreateLabel(controller.filterPanel, nil, "OVERLAY", "GameFontNormalSmall"); controller.filterTitle:SetPoint("TOPLEFT", controller.filterPanel, "TOPLEFT", 10, -8); controller.filterTitle:SetText("Filters")
    Raider.UI.ComponentsAPI.SetHeadingIcon(controller.filterTitle,"list")
    controller.raidFilter = Raider.UI.ComponentsAPI.CreateDropdownButton(controller.filterPanel, nil, "Raid", 140); controller.raidFilter:SetPoint("TOPLEFT", controller.filterPanel, "TOPLEFT", 62, -6)
    controller.raidPanel = Raider.UI.ComponentsAPI.CreateDropdownPanel(controller.filterPanel, controller.raidFilter, 190, 178, 20)
    controller.raidDismiss = controller.raidPanel.dismiss
    controller.raidFilter:SetScript("OnClick", function() if controller.raidPanel:IsVisible() then controller.raidPanel:Hide() else controller.datePicker:Hide();controller.raidPanel:Show() end end)
    UI.FilterPanel.Refresh(controller.raidPanel,raidNames,controller.selectedRaids,function() controller:Refresh() end,true,true)
    controller.raidChecks=controller.raidPanel.options
    local historyLabels = page
    local redrawHistoryWall
    if UI.CreateStoneWall then
        controller.historyWall, redrawHistoryWall = UI.CreateStoneWall(page)
        historyLabels = UI.CreateContainer(nil,page)
        historyLabels:SetAllPoints(page)
        historyLabels:SetFrameLevel(page:GetFrameLevel()+1)
    end
    controller.listTitle = Raider.UI.ComponentsAPI.CreateLabel(historyLabels, nil, "OVERLAY", "GameFontNormal"); controller.listTitle:SetPoint("TOPLEFT", page, "TOPLEFT", 6, -120); controller.listTitle:SetText("Raids")
    Raider.UI.ComponentsAPI.SetHeadingIcon(controller.listTitle,"archive")
    controller.historyToggle = Raider.UI.ComponentsAPI.CreateButton(page, nil, "", 18, 18)
    Raider.UI.ComponentsAPI.SetClassicButtonCompact(controller.historyToggle, true); Raider.UI.ComponentsAPI.AttachGoldHoverBorder(controller.historyToggle, 0.35, 0.35, 0.35, 1)
    UI.SetChevronButtonIcon(controller.historyToggle,"left",11)
    Raider.UI.ComponentsAPI.AttachTooltip(controller.historyToggle, "Saved raids", "Collapse or restore the saved raid list.")
    controller.historyToggle:SetScript("OnClick", function() controller.historyCollapsed = not controller.historyCollapsed; controller:Render() end)
    controller.historyHeaders = {}
    for index, text in ipairs({"Raid ID", "Raid Type", "Time"}) do
        controller.historyHeaders[index] = Raider.UI.ComponentsAPI.CreateColumnLabel(historyLabels, text, "gold")
        controller.historyHeaders[index]:SetJustifyH("LEFT")
    end
    controller.fromLabel = Raider.UI.ComponentsAPI.CreateLabel(controller.filterPanel, nil, "OVERLAY", "GameFontHighlightSmall"); controller.fromLabel:SetPoint("TOPLEFT", controller.filterPanel, "TOPLEFT", 10, -38); controller.fromLabel:SetText("From")
    controller.fromDate = Raider.UI.ComponentsAPI.CreateFramedEditBox(controller.filterPanel, nil, 80); controller.fromDate:SetPoint("TOPLEFT", controller.filterPanel, "TOPLEFT", 48, -33); controller.fromDate:SetMaxLetters(10); controller.fromDate:EnableKeyboard(false)
    controller.datePicker = Raider.UI.ComponentsAPI.CreateDatePicker("BootyRaiderRaidStatisticsDatePicker")
    controller.dateDismiss = Raider.UI.ComponentsAPI.CreateControl(nil, UIParent); controller.dateDismiss:SetAllPoints(UIParent); controller.dateDismiss:Hide()
    if UI.WindowStack then
        UI.WindowStack.Register(controller.datePicker, {owner = page, dismiss = controller.dateDismiss})
    end
    local function CloseDatePicker() controller.datePicker:Hide(); controller.dateDismiss:Hide() end
    local function ToggleDatePicker(anchor, target)
        if controller.datePicker:IsShown() then CloseDatePicker() else
            controller.raidPanel:Hide()
            controller.dateDismiss:Show(); controller.datePicker:Open(anchor, target)
        end
    end
    controller.dateDismiss:SetScript("OnClick", CloseDatePicker)
    local datePickerOnHide = controller.datePicker:GetScript("OnHide")
    controller.datePicker:SetScript("OnHide", function() if datePickerOnHide then datePickerOnHide() end; controller.dateDismiss:Hide() end)
    controller.fromPicker = Raider.UI.ComponentsAPI.CreateIconButton(controller.filterPanel, nil, "Interface\\Icons\\INV_Misc_PocketWatch_01", 20, 2); controller.fromPicker:SetPoint("LEFT", controller.fromDate, "RIGHT", 2, 0)
    controller.fromPicker:SetScript("OnClick", function() ToggleDatePicker(this, controller.fromDate) end)
    controller.toLabel = Raider.UI.ComponentsAPI.CreateLabel(controller.filterPanel, nil, "OVERLAY", "GameFontHighlightSmall"); controller.toLabel:SetPoint("LEFT", controller.fromPicker, "RIGHT", 7, 0); controller.toLabel:SetText("To")
    controller.toDate = Raider.UI.ComponentsAPI.CreateFramedEditBox(controller.filterPanel, nil, 80); controller.toDate:SetPoint("LEFT", controller.toLabel, "RIGHT", 7, 0); controller.toDate:SetMaxLetters(10); controller.toDate:EnableKeyboard(false)
    controller.toPicker = Raider.UI.ComponentsAPI.CreateIconButton(controller.filterPanel, nil, "Interface\\Icons\\INV_Misc_PocketWatch_01", 20, 2); controller.toPicker:SetPoint("LEFT", controller.toDate, "RIGHT", 2, 0)
    controller.toPicker:SetScript("OnClick", function() ToggleDatePicker(this, controller.toDate) end)
    controller.searchLabel = Raider.UI.ComponentsAPI.CreateLabel(controller.filterPanel, nil, "OVERLAY", "GameFontHighlightSmall"); controller.searchLabel:SetPoint("LEFT", controller.raidFilter, "RIGHT", 14, 0); controller.searchLabel:SetText("Search")
    controller.search = Raider.UI.ComponentsAPI.CreateFramedEditBox(controller.filterPanel, nil, 160); controller.search:SetPoint("LEFT", controller.searchLabel, "RIGHT", 6, 0); controller.search:SetScript("OnTextChanged", function() controller:Refresh() end);Raider.UI.ComponentsAPI.AttachPlaceholder(controller.search,"Search...");controller.searchLabel:SetText("");controller.searchLabel:Hide()
    controller.fromDate:SetScript("OnMouseDown", function() ToggleDatePicker(this, controller.fromDate) end); controller.toDate:SetScript("OnMouseDown", function() ToggleDatePicker(this, controller.toDate) end)
    Raider.UI.ComponentsAPI.AttachTooltip(controller.fromDate, "From date", "Optional date in YYYY-MM-DD format."); Raider.UI.ComponentsAPI.AttachTooltip(controller.toDate, "To date", "Optional date in YYYY-MM-DD format.")
    Raider.UI.ComponentsAPI.AttachTooltip(controller.fromPicker, "Choose From date", "Open the calendar."); Raider.UI.ComponentsAPI.AttachTooltip(controller.toPicker, "Choose To date", "Open the calendar.")
    controller.filterStatus = Raider.UI.ComponentsAPI.CreateHeading(page, "", 1, "gold", "raid_stats"); controller.filterStatus:SetPoint("TOPLEFT", page, "TOPLEFT", 260, -120); controller.filterStatus:SetPoint("TOPRIGHT", page, "TOPRIGHT", -72, -120); controller.filterStatus:SetJustifyH("LEFT")
    controller.headerRemove = Raider.UI.ComponentsAPI.CreateDeleteButton(page, nil, 22, 2); controller.headerRemove:SetPoint("TOPRIGHT", page, "TOPRIGHT", -6, -115); controller.headerRemove.statisticsController = controller; Raider.UI.ComponentsAPI.AttachGoldHoverBorder(controller.headerRemove, 0.35, 0.35, 0.35, 1); Raider.UI.ComponentsAPI.AttachTooltip(controller.headerRemove, "Remove raid", "Remove the selected raid from Raid Statistics and CSR history."); controller.headerRemove:Hide()
    controller.headerEdit = Raider.UI.ComponentsAPI.CreateGoldToolbarButton(page, "fix"); controller.headerEdit:SetPoint("RIGHT", controller.headerRemove, "LEFT", -5, 0); controller.headerEdit.statisticsController = controller; Raider.UI.ComponentsAPI.AttachGoldHoverBorder(controller.headerEdit, 0.35, 0.35, 0.35, 1); Raider.UI.ComponentsAPI.AttachTooltip(controller.headerEdit, "Edit raid", "Edit statistics options for the selected raid."); controller.headerEdit:Hide()
    controller.editToolbar=UI.CreateToolbarSurface(page,true,true);controller.editToolbar:Hide()
    controller.editAdd=UI.CreateGoldToolbarButton(controller.editToolbar,"plus");controller.editAdd:SetText("Add Entry")
    UI.SetClassicButtonCompact(controller.editAdd,false)
    controller.editAdd.symbol:ClearAllPoints();controller.editAdd.symbol:SetPoint("LEFT",controller.editAdd,"LEFT",8,0)
    controller.editLootRules=UI.CreateButton(controller.editToolbar,nil,"Loot Rules",110,26)
    controller.editSave=UI.CreateButton(controller.editToolbar,nil,"Save",74,26)
    controller.editCancel=UI.CreateButton(controller.editToolbar,nil,"Cancel",82,26)
    UI.SetClassicButtonIcon(controller.editLootRules,"rules");UI.SetClassicButtonIcon(controller.editSave,"save");UI.SetClassicButtonIcon(controller.editCancel,"close")
    controller.editActions={controller.editAdd,controller.editLootRules,controller.editCancel,controller.editSave}
    for _,button in ipairs(controller.editActions) do
        UI.StyleActionButton(button);UI.SetButtonLabelInsets(button,26,6)
        button.bootyFlowWidth=math.max(74,button.label:GetStringWidth()+34);button.bootyFlowLabelPadding=34;button:Hide()
    end
    controller.editError=UI.CreateLabel(page,nil,"OVERLAY","GameFontHighlightSmall");controller.editError:SetTextColor(1,0.35,0.30);controller.editError:SetJustifyH("RIGHT");controller.editError:Hide()
    controller.raidScroll = Raider.UI.ComponentsAPI.CreateScrollFrame("BootyRaiderRaidStatisticsHistoryScroll", page, "FauxScrollFrameTemplate"); controller.raidScroll:SetPoint("TOPLEFT", page, "TOPLEFT", 2, -140); controller.raidScroll:SetPoint("BOTTOMRIGHT", page, "BOTTOMLEFT", 246, 5)
    Raider.UI.ComponentsAPI.RegisterSkinnedScrollBar(getglobal("BootyRaiderRaidStatisticsHistoryScrollScrollBar"))
    controller.raidScroll.refreshCallback = function() controller:RenderHistory() end; controller.raidScroll:SetScript("OnVerticalScroll", function() FauxScrollFrame_OnVerticalScroll(28, this.refreshCallback) end)
    local index
    for index = 1, 20 do
        local button = Raider.UI.ComponentsAPI.CreateSelectionButton(page, nil, "", 234, 26); button:SetPoint("TOPLEFT", page, "TOPLEFT", 6, -144 - ((index - 1) * 28)); button.statisticsController = controller; button:SetScript("OnClick", OnRaidSelect); button.label:Hide()
        button.allText = Raider.UI.ComponentsAPI.CreateLabel(button, nil, "OVERLAY", "GameFontHighlightSmall"); button.allText:SetPoint("LEFT", button, "LEFT", 8, 0); button.allText:SetPoint("RIGHT", button, "RIGHT", -8, 0); button.allText:SetJustifyH("LEFT")
        button.idText = Raider.UI.ComponentsAPI.CreateLabel(button, nil, "OVERLAY", "GameFontHighlightSmall"); button.idText:SetPoint("LEFT", button, "LEFT", 8, 0); button.idText:SetWidth(42); button.idText:SetJustifyH("LEFT")
        button.zoneText = Raider.UI.ComponentsAPI.CreateLabel(button, nil, "OVERLAY", "GameFontHighlightSmall"); button.zoneText:SetPoint("LEFT", button, "LEFT", 51, 0); button.zoneText:SetWidth(57); button.zoneText:SetJustifyH("LEFT")
        button.dateText = Raider.UI.ComponentsAPI.CreateLabel(button, nil, "OVERLAY", "GameFontDisableSmall"); button.dateText:SetPoint("RIGHT", button, "RIGHT", -91, 0); button.dateText:SetWidth(55); button.dateText:SetJustifyH("RIGHT")
        UI.AttachTooltip(button,"Saved raid",function() return this.allText:GetText() end)
        button:Hide(); controller.raidButtons[index] = button
    end
    local function CreateModal(name, title, height)
        local dialog = Raider.UI.ComponentsAPI.CreateContainer(name, UIParent)
        dialog:SetWidth(360); dialog:SetHeight(height); dialog:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
        dialog:EnableMouse(true)
        Raider.UI.ComponentsAPI.ApplyInsetSurface(dialog, "dialog")
        if dialog.SetClampedToScreen then dialog:SetClampedToScreen(true) end
        dialog.title = Raider.UI.ComponentsAPI.CreateHeading(dialog, "", 1, "gold", "raid_stats"); dialog.title:SetPoint("TOPLEFT", dialog, "TOPLEFT", 18, -17); dialog.title:SetText(title)
        dialog:Hide()
        if UI.WindowStack then UI.WindowStack.Register(dialog, {owner = page}) end
        return dialog
    end
    local removeDialog = UI.Window.CreateProjectConfirmation("BootyRaiderRemoveRaidStatisticDialog", "Remove raid from history?", "Remove", "trash")
    controller.removeDialog = removeDialog
    if Raider.Artwork then Raider.Artwork.AttachWindow(removeDialog) end
    if UI.WindowStack then UI.WindowStack.SetOwner(removeDialog, page) end
    local pendingRemove
    local hideRemoveDialog=removeDialog:GetScript("OnHide")
    removeDialog:SetScript("OnHide",function()
        if hideRemoveDialog then hideRemoveDialog() end
        if pendingRemove then
            local request=pendingRemove
            pendingRemove=nil;request.cancel()
        end
        UI.SetButtonEnabled(removeDialog.yes,true)
    end)
    controller.editDialog = CreateModal("BootyRaiderEditRaidStatisticDialog", "Save raid changes", 275)
    local function CreateEditCheckbox(label, y)
        local checkbox = Raider.UI.ComponentsAPI.CreateCheckButton(nil, controller.editDialog, "UICheckButtonTemplate")
        checkbox:SetPoint("TOPLEFT", controller.editDialog, "TOPLEFT", 18, y); checkbox:SetWidth(22); checkbox:SetHeight(22)
        checkbox.label = Raider.UI.ComponentsAPI.CreateLabel(controller.editDialog, nil, "OVERLAY", "GameFontHighlightSmall"); checkbox.label:SetPoint("LEFT", checkbox, "RIGHT", 3, 0); checkbox.label:SetText(label)
        return checkbox
    end
    controller.editDialog.message=UI.CreateLabel(controller.editDialog,nil,"OVERLAY","GameFontHighlightSmall");controller.editDialog.message:SetPoint("TOPLEFT",controller.editDialog,"TOPLEFT",18,-46);controller.editDialog.message:SetWidth(324);controller.editDialog.message:SetText("Save the edited attendance and Soft Reserve values for this raid?")
    controller.editDialog.attendance = CreateEditCheckbox("Save Attendance", -86)
    controller.editDialog.csr = CreateEditCheckbox("Save CSR", -116)
    Raider.Modules.RaidEdit.AttachRaidSelector(controller.editDialog, -150, -169)
    controller.editDialog.cancel = Raider.UI.ComponentsAPI.CreateButton(controller.editDialog, nil, "Cancel", 86, 24); controller.editDialog.cancel:SetPoint("BOTTOMLEFT", controller.editDialog, "BOTTOMLEFT", 72, 18)
    controller.editDialog.save = Raider.UI.ComponentsAPI.CreateButton(controller.editDialog, nil, "Save", 86, 24); controller.editDialog.save:SetPoint("BOTTOMRIGHT", controller.editDialog, "BOTTOMRIGHT", -72, 18)
    local function LayoutEditDialog()
        local dialog=controller.editDialog
        local width=dialog:GetWidth()-16
        local messageHeight=math.max(28,UI.MeasureTextHeight(dialog.message,width))
        dialog.message:ClearAllPoints();dialog.message:SetPoint("TOPLEFT",dialog,"TOPLEFT",8,-36)
        dialog.message:SetWidth(width);dialog.message:SetHeight(messageHeight)
        local y=36+messageHeight+10
        dialog.attendance:ClearAllPoints();dialog.attendance:SetPoint("TOPLEFT",dialog,"TOPLEFT",8,-y)
        dialog.csr:ClearAllPoints();dialog.csr:SetPoint("TOPLEFT",dialog,"TOPLEFT",8,-y-30)
        dialog.raidLabel:ClearAllPoints();dialog.raidLabel:SetPoint("TOPLEFT",dialog,"TOPLEFT",8,-y-62)
        dialog.raidSelect:ClearAllPoints();dialog.raidSelect:SetPoint("TOPLEFT",dialog,"TOPLEFT",8,-y-81)
        dialog.raidSelect:SetWidth(math.min(220,width))
        dialog:SetHeight(y+81+dialog.raidSelect:GetHeight()+44)
    end
    controller.editDialog.cancel:SetScript("OnClick", function() controller.editDialog:Hide() end)
    controller.editDialog.save:SetScript("OnClick", function()
        if not CanManageHistory() then ClearEditDraft(controller); controller:Refresh(); return end
        local audit=Raider.Services.RaidAudit
        if audit and audit.CheckEditBase then
            local current,reason=audit.CheckEditBase(controller.editBase)
            if not current then controller.editDialog.message:SetText(reason);LayoutEditDialog();return end
        end
        local raidId = controller.editDialog.raidId
        local attendanceEnabled = controller.editDialog.attendance:GetChecked() and true or false
        local csrEnabled = controller.editDialog.csr:GetChecked() and true or false
        if raidId and controller.updateEntry then
            local members, memberIndex = {}, nil
            for memberIndex = 1, table.getn(controller.editMembers or {}) do
                local member = CopyEditableMember(controller.editMembers[memberIndex])
                member.attendanceText = nil; member.srItemText = nil
                members[memberIndex] = member
            end
            local saved, reason = controller.updateEntry(raidId,members,attendanceEnabled,csrEnabled,controller.editDialog.selectedRaidName,controller.editRules)
            if saved then
                ClearEditDraft(controller);controller:Refresh()
                if StaticPopupDialogs and StaticPopupDialogs["BOOTY_RAIDER_ATTENDANCE_RELOAD"] then
                    local popup = UI.ShowOpaquePopup("BOOTY_RAIDER_ATTENDANCE_RELOAD")
                    if popup and UI.WindowStack then UI.WindowStack.Raise(popup, page) end
                end
            else controller.editDialog.message:SetText(reason or "Unable to save this raid.");LayoutEditDialog() end
        end
    end)
    local function OnEditRaid()
        if not CanManageHistory() then return end
        local raidId = this.raidId
        local entries = controller.getEntries()
        local entry, entryIndex
        for entryIndex = 1, table.getn(entries) do if entries[entryIndex].id == raidId then entry = entries[entryIndex]; break end end
        if not entry then return end
        controller.editingEntry=entry;controller.editingRaidId=raidId;controller.editMembers={}
        controller.editRules=Raider.Database.CopyLootRules(entry.lootRules or Raider.Database.GetDefaultLootRules())
        local audit=Raider.Services.RaidAudit
        controller.editBase=audit and audit.CaptureEditBase and audit.CaptureEditBase(entry) or nil
        for entryIndex=1,table.getn(entry.members or {}) do controller.editMembers[entryIndex]=CopyEditableMember(entry.members[entryIndex]) end
        controller.editMode=true;controller.editError:Hide();controller:Render()
    end
    local function OnRemoveRaid()
        local raidId = this.raidId
        if not raidId or not controller.deleteEntry or not CanManageHistory() then return end
        local expectedSyncRaidId = controller.singleRaid and controller.singleRaid.syncRaidId
        local function OpenConfirmation(message,action)
            removeDialog:Open(message,action)
            if UI.WindowStack then UI.WindowStack.Raise(removeDialog,page) end
        end
        local function Remove()
            if not CanManageHistory() then removeDialog:Hide();controller:Refresh();return end
            local ok, reason, reconcilingRaid = controller.deleteEntry(raidId,expectedSyncRaidId)
            if not ok then
                if reason=="reconciliation-pending" then
                    local replica=Raider.Runtime and Raider.Runtime.replica
                    if reconcilingRaid and replica and replica.AfterReconciliation then
                        expectedSyncRaidId=reconcilingRaid
                        local request={}
                        request.cancel=replica.AfterReconciliation(reconcilingRaid,function()
                            if pendingRemove~=request then return end
                            pendingRemove=nil
                            UI.SetButtonEnabled(removeDialog.yes,true)
                            if removeDialog:IsVisible() then Remove() end
                        end)
                        if request.cancel then
                            pendingRemove=request
                            OpenConfirmation("Finishing local raid history before removing " .. raidId .. ".")
                            UI.SetButtonEnabled(removeDialog.yes,false)
                            return
                        end
                    end
                    reason="Raid data is still being prepared. Try again shortly."
                elseif reason=="conflict-requires-resolution" then
                    reason="Resolve the synchronization conflict for this raid before removing it."
                end
                OpenConfirmation(reason or "This saved raid could not be removed.",Remove)
                return
            end
            removeDialog:Hide()
            controller.selectedHistoryIds[raidId] = nil
            controller:Refresh()
        end
        OpenConfirmation("Remove raid " .. raidId .. " from Raid Statistics and CSR history?",Remove)
    end
    controller.headerEdit:SetScript("OnClick", OnEditRaid); controller.headerRemove:SetScript("OnClick", OnRemoveRaid)
    local function EditFailure(message)
        if Raider.Runtime and Raider.Runtime.ActionMessage then message=Raider.Runtime.ActionMessage(message) end
        controller.editError:SetText(message);controller.editError:Show();controller:Render()
    end
    controller.editCancel:SetScript("OnClick",function() ClearEditDraft(controller);controller.editError:Hide();controller:Render() end)
    controller.editLootRules:SetScript("OnClick",function()
        if not controller.editMode or not CanManageHistory() then return end
        if not controller.lootRulesDialog then
            controller.lootRulesDialog=Raider.Modules.RaidLoot.CreateLootRulesDialog({
                name="BootyRaiderSavedLootRulesDialog",page=page,
                getRules=function() return controller.editRules end,
                saveRules=function(rules)
                    if not controller.editMode or not CanManageHistory() then return false,"This raid is no longer being edited." end
                    local audit=Raider.Services.RaidAudit
                    if audit and audit.CheckEditBase then
                        local current,reason=audit.CheckEditBase(controller.editBase)
                        if not current then return false,reason end
                    end
                    controller.editRules=Raider.Database.CopyLootRules(rules);return true
                end,
                refresh=function() controller:Render() end,
                printMessage=function() end,
            })
            controller.lootRulesDialog.title:SetText("Loot Rules - saved raid")
            UI.AttachTooltip(controller.lootRulesDialog.save,"Save loot rules","Save these rules to the edited raid. Use Save raid changes to keep them.")
        end
        controller.lootRulesDialog:Open()
    end)
    controller.editAdd:SetScript("OnClick",function()
        if not CanManageHistory() then return end
        local member={name="",class="",guildRank="Guest",lootRank="Guest",attendance=1,attendanceText="1",srItemText="",srCount=0,lootCount=0,srItems={},lootItems={}}
        table.insert(controller.editMembers,member);controller.scroll.offset=math.max(0,table.getn(controller.editMembers)-table.getn(controller.rows));controller:Render()
    end)
    controller.editSave:SetScript("OnClick",function()
        if not CanManageHistory() then ClearEditDraft(controller);controller:Refresh();return end
        local audit=Raider.Services.RaidAudit
        if audit and audit.CheckEditBase then
            local current=audit.CheckEditBase(controller.editBase)
            if not current then EditFailure("Raid changed. Close and reopen the editor.");return end
        end
        local rowIndex
        for rowIndex=1,table.getn(controller.rows) do UpdateEditMember(controller.rows[rowIndex]) end
        for rowIndex=1,table.getn(controller.editMembers or {}) do
            local member=controller.editMembers[rowIndex];local name=string.gsub(tostring(member.name or ""),"^%s+","");name=string.gsub(name,"%s+$","")
            local attendance=tonumber(member.attendanceText or member.attendance)
            local itemText=string.gsub(tostring(member.srItemText or ""),"^%s+","");itemText=string.gsub(itemText,"%s+$","")
            local itemId=Raider.Services.ItemReference.Id(itemText)
            local itemName=not itemId and Raider.Services.ItemReference.NormalizeName(itemText) or nil
            if name=="" then EditFailure("Player name is required.");return end
            if not attendance or attendance<0 then EditFailure("Attendance must be a non-negative number.");return end
            if itemText~="" and not itemId and not itemName then EditFailure("Enter a valid Item ID or item name (up to 120 characters).");return end
            -- Unrelated edits preserve every imported reservation and its data.
            if itemText~=ReserveText(member) then member.srItems=itemText~="" and {{itemId=itemId,name=itemName,count=1}} or {} end
            member.name=name;member.attendance=attendance;member.attendanceText=tostring(attendance);member.srItemText=ReserveText(member);member.srCount=table.getn(member.srItems or {})
        end
        controller.editError:Hide();controller.editDialog.raidId=controller.editingRaidId;controller.editDialog.attendance:SetChecked(controller.editingEntry.attendanceEnabled~=false and 1 or nil);controller.editDialog.csr:SetChecked(controller.editingEntry.csrEnabled~=false and 1 or nil)
        controller.editDialog:SetRaidType(controller.editingEntry.raidName);controller.editDialog.message:SetText("Save changes to this raid, its attendance, Soft Reserves and loot rules?");LayoutEditDialog();controller.editDialog:Show()
    end)
    UI.Window.StyleProjectDialog(controller.editDialog)
    if Raider.Artwork then Raider.Artwork.AttachWindow(controller.editDialog) end
    controller.playerHeader = Raider.UI.ComponentsAPI.Table.CreateHeader(page, nil, "Player", 264, -150, 120, nil, false)
    controller.attendanceHeader = Raider.UI.ComponentsAPI.Table.CreateHeader(page, nil, "Attendance", 386, -150, 66, nil, false)
    controller.srHeader = Raider.UI.ComponentsAPI.Table.CreateHeader(page, nil, "SR", 454, -150, 50, nil, false)
    controller.lootHeader = Raider.UI.ComponentsAPI.Table.CreateHeader(page, nil, "Loot", 0, -150, 28, nil, false)
    controller.lootHeader:ClearAllPoints(); controller.lootHeader:SetPoint("TOPRIGHT", page, "TOPRIGHT", -32, -150)
    controller.playerHeader:SetHeight(18); controller.attendanceHeader:SetHeight(18); controller.srHeader:SetHeight(18); controller.lootHeader:SetHeight(18)
    controller.scroll = Raider.UI.ComponentsAPI.CreateScrollFrame("BootyRaiderRaidStatisticsScroll", page, "FauxScrollFrameTemplate"); controller.scroll:SetPoint("TOPLEFT", page, "TOPLEFT", 260, -166); controller.scroll:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -22, 5)
    Raider.UI.ComponentsAPI.RegisterSkinnedScrollBar(getglobal("BootyRaiderRaidStatisticsScrollScrollBar"))
    controller.scroll.refreshCallback = function() controller:RenderRows() end; controller.scroll:SetScript("OnVerticalScroll", function() FauxScrollFrame_OnVerticalScroll(24, this.refreshCallback) end)
    for index = 1, 25 do
        local row = Raider.UI.ComponentsAPI.CreateContainer(nil, page); row:SetPoint("TOPLEFT", page, "TOPLEFT", 264, -170 - ((index - 1) * 24)); row:SetPoint("RIGHT", page, "RIGHT", -26, 0); row:SetHeight(23)
        Raider.UI.ComponentsAPI.ApplyInsetSurface(row, "row")
        row.name = Raider.UI.ComponentsAPI.CreateLabel(row, nil, "OVERLAY", "GameFontHighlightSmall"); row.name:SetPoint("LEFT", row, "LEFT", 0, 0); row.name:SetWidth(112); row.name:SetJustifyH("LEFT")
        row.attendance = Raider.UI.ComponentsAPI.CreateLabel(row, nil, "OVERLAY", "GameFontHighlightSmall"); row.attendance:SetPoint("LEFT", row, "LEFT", 122, 0); row.attendance:SetWidth(58)
        row.sr = Raider.UI.ComponentsAPI.CreateIconButton(row, nil, "Interface\\Icons\\INV_Misc_Note_01", 20, 2); row.sr:SetPoint("LEFT", row, "LEFT", 190, 0); row.sr.ownerRow = row; row.sr.itemKind = "sr"; row.sr.statisticsController = controller; row.sr:SetScript("OnClick", OnItemsClick)
        row.srDirect = Raider.UI.ComponentsAPI.CreateControl(nil, row); row.srDirect:SetPoint("LEFT", row, "LEFT", 190, 0); row.srDirect:SetPoint("RIGHT", row, "RIGHT", -42, 0); row.srDirect:SetHeight(22)
        row.srDirect.iconRegion = Raider.UI.ComponentsAPI.CreateTexture(row.srDirect, nil, "ARTWORK"); row.srDirect.iconRegion:SetPoint("LEFT", row.srDirect, "LEFT", 0, 0); row.srDirect.iconRegion:SetWidth(19); row.srDirect.iconRegion:SetHeight(19)
        row.srDirect.label = Raider.UI.ComponentsAPI.CreateLabel(row.srDirect, nil, "OVERLAY", "GameFontHighlightSmall"); row.srDirect.label:SetPoint("LEFT", row.srDirect.iconRegion, "RIGHT", 5, 0); row.srDirect.label:SetPoint("RIGHT", row.srDirect, "RIGHT", 0, 0); row.srDirect.label:SetJustifyH("LEFT")
        if UI.CreateItemNameTarget then
            row.srDirect.itemNameTarget = UI.CreateItemNameTarget(row.srDirect, row.srDirect.label, ShowDirectItem, UI.HandleItemClick)
        else
            row.srDirect:SetScript("OnEnter", function() ShowDirectItem(this, this) end)
            row.srDirect:SetScript("OnLeave", function() GameTooltip:Hide() end)
            row.srDirect:SetScript("OnClick", function() UI.HandleItemClick(this) end)
        end
        row.srDirect:Hide()
        row.srMissing = Raider.UI.ComponentsAPI.CreateLabel(row, nil, "OVERLAY", "GameFontHighlightSmall"); row.srMissing:SetPoint("LEFT", row, "LEFT", 190, 0); row.srMissing:SetText("-"); row.srMissing:Hide()
        row.loot = Raider.UI.ComponentsAPI.CreateIconButton(row, nil, "Interface\\Icons\\INV_Misc_Bag_10", 20, 2); row.loot:SetPoint("RIGHT", row, "RIGHT", -8, 0); row.loot.ownerRow = row; row.loot.itemKind = "loot"; row.loot.statisticsController = controller; row.loot:SetScript("OnClick", OnItemsClick)
        row.nameEdit=UI.CreateFramedEditBox(row,nil,110);row.nameEdit.ownerRow=row;row.nameEdit:SetScript("OnTextChanged",function() UpdateEditMember(this.ownerRow) end);row.nameEdit:Hide()
        row.attendanceEdit=UI.CreateFramedEditBox(row,nil,54);row.attendanceEdit.ownerRow=row;row.attendanceEdit:SetMaxLetters(8);row.attendanceEdit:SetScript("OnTextChanged",function() UpdateEditMember(this.ownerRow) end);row.attendanceEdit:Hide()
        row.srEdit=UI.CreateFramedEditBox(row,nil,70);row.srEdit.ownerRow=row;row.srEdit:SetMaxLetters(120);row.srEdit:SetScript("OnTextChanged",function() UpdateEditMember(this.ownerRow) end);row.srEdit:Hide()
        Raider.UI.ComponentsAPI.AttachTooltip(row.sr, "Soft Reserves", "Show every item reserved by this player in the selected raids."); Raider.UI.ComponentsAPI.AttachTooltip(row.loot, "Loot received", "Show every recorded item received by this player in the selected raids.")
        row:Hide(); controller.rows[index] = row
    end
    UI.StyleProjectPopup(controller.raidPanel); UI.StyleProjectPopup(controller.datePicker)
    for _,button in ipairs(controller.datePicker.days) do UI.ApplyDropdownChoiceSurface(button);UI.AttachGoldHoverBorder(button,0.35,0.35,0.35,1) end
    UI.ApplyDropdownChoiceSurface(controller.datePicker.previous);UI.ApplyDropdownChoiceSurface(controller.datePicker.next)
    UI.SetSurfaceHorizontalBorders(controller.filterPanel,true,true)
    controller.filterTitle:Hide()
    local function Group(width)
        local group=UI.CreateContainer(nil,controller.filterPanel);group:SetWidth(width);group:SetHeight(26);group.bootyFlowWidth=width;return group
    end
    controller.searchGroup=Group(166)
    controller.searchLabel:Hide()
    controller.search:SetParent(controller.searchGroup);controller.search:ClearAllPoints();controller.search:SetPoint("LEFT",controller.searchGroup,"LEFT",0,0);controller.search:SetWidth(166)
    controller.fromGroup=Group(130);controller.toGroup=Group(114)
    for _,key in ipairs({"from","to"}) do
        local group=controller[key.."Group"];local label=controller[key.."Label"];local field=controller[key.."Date"];local picker=controller[key.."Picker"]
        label:ClearAllPoints();label:SetPoint("LEFT",group,"LEFT",0,0)
        field:SetParent(group);field:ClearAllPoints();field:SetPoint("LEFT",group,"LEFT",key=="from" and 32 or 16,0);field:SetWidth(76)
        picker:SetParent(group);picker:ClearAllPoints();picker:SetPoint("LEFT",field,"RIGHT",2,0);picker:SetWidth(18);picker:SetHeight(18)
    end
    controller.raidFilter:SetHeight(26);controller.raidFilter.bootyFlowWidth=130
    controller.selectAllGroup=Group(100)
    controller.selectAll=UI.CreateCheckButton(nil,controller.selectAllGroup,"UICheckButtonTemplate")
    controller.selectAll:SetWidth(22);controller.selectAll:SetHeight(22);controller.selectAll:SetPoint("LEFT",controller.selectAllGroup,"LEFT",0,0)
    controller.selectAll.label=UI.CreateLabel(controller.selectAll,nil,"OVERLAY","GameFontHighlightSmall")
    controller.selectAll.label:SetPoint("LEFT",controller.selectAll,"RIGHT",2,0);controller.selectAll.label:SetText("Select all");controller.selectAll.label:SetJustifyH("LEFT")
    UI.BindCheckboxLabel(controller.selectAll,function(check) controller:SetFilteredSelection(check:GetChecked()) end)
    UI.AttachTooltip(controller.selectAll,"Select all","Select or deselect every raid currently shown by these filters.")
    controller.filterControls={controller.raidFilter,controller.searchGroup,controller.fromGroup,controller.toGroup,controller.selectAllGroup}
    controller.flow={}
    do
        local dialog=controller.editDialog
        dialog:SetWidth(320)
        if not dialog.close then dialog.close=UI.CreateWindowButton(dialog,nil,"close");dialog.close:SetPoint("TOPRIGHT",dialog,"TOPRIGHT",-6,-6);dialog.close:SetScript("OnClick",function() this:GetParent():Hide() end) end
        local action=dialog.save
        UI.StyleActionButton(action);UI.StyleActionButton(dialog.cancel)
        action:ClearAllPoints();action:SetPoint("BOTTOMRIGHT",dialog,"BOTTOMRIGHT",-8,8)
        dialog.cancel:ClearAllPoints();dialog.cancel:SetPoint("RIGHT",action,"LEFT",-8,0)
    end
    controller.editDialog.message:ClearAllPoints();controller.editDialog.message:SetPoint("TOPLEFT",controller.editDialog,"TOPLEFT",8,-36);controller.editDialog.message:SetWidth(304)
    controller.editDialog.attendance:ClearAllPoints();controller.editDialog.attendance:SetPoint("TOPLEFT",controller.editDialog,"TOPLEFT",8,-84)
    controller.editDialog.csr:ClearAllPoints();controller.editDialog.csr:SetPoint("TOPLEFT",controller.editDialog,"TOPLEFT",8,-114)
    UI.BindCheckboxLabel(controller.editDialog.attendance,function() end);UI.BindCheckboxLabel(controller.editDialog.csr,function() end)
    LayoutEditDialog()
    controller.datePicker:SetHeight(236)
    controller.datePicker.clear=UI.CreateButton(controller.datePicker,nil,"Clear date",100,26)
    UI.StyleActionButton(controller.datePicker.clear)
    controller.datePicker.clear:SetPoint("BOTTOMRIGHT",controller.datePicker,"BOTTOMRIGHT",-8,8)
    controller.datePicker.clear:SetScript("OnClick",function()
        if controller.datePicker.target then controller.datePicker.target:SetText("") end
        controller.datePicker:Hide()
        controller.raidScroll.offset=0;controller.scroll.offset=0;controller:Refresh()
    end)
    controller.datePicker.OnDateSelected=function()
        controller.raidScroll.offset=0;controller.scroll.offset=0;controller:Refresh()
    end
    controller.emptyHistory=UI.CreateLabel(historyLabels,nil,"OVERLAY","GameFontDisableSmall");controller.emptyHistory:SetText("No matching saved raids.")
    controller.emptyPlayers=UI.CreateLabel(page,nil,"OVERLAY","GameFontDisableSmall");controller.emptyPlayers:SetText("No matching players.")
    UI.AttachLabelTooltip(page,controller.filterStatus,"Selected raids",function() return controller.filterStatus:GetText() end)
    controller.headers={controller.playerHeader,controller.attendanceHeader,controller.srHeader,controller.lootHeader}
    controller.editHeaders={controller.playerHeader,controller.attendanceHeader,controller.srHeader}
    controller.visibleHeaders={}
    local function RefreshBackground()
        if not updateArtwork then return end
        if controller.filterPanel:IsShown() then
            updateArtwork(nil, controller.filterPanel)
        else
            updateArtwork(nil, nil, controller.title:IsShown() and sectionHeaderHeight or 0)
        end
    end
    local function LayoutContent(width,height,self)
        local available=math.max(80,width-16)
        local settings=BootyRaiderDB or {}
        local hideHeader=settings.raidStatsHideSectionHeader
        if hideHeader==nil then hideHeader=host.bootyHideSectionHeaderByDefault end
        local hiddenTopInset=hideHeader and ContentTopInset(host) or 0
        local filterTop=hideHeader and -hiddenTopInset or sectionHeaderHeight
        self.title:ClearAllPoints();self.title:SetPoint("TOPLEFT",page,"TOPLEFT",8,-8);UI.FitButtonLabel(self.title,available)
        if hideHeader then self.title:Hide() else self.title:Show() end
        for index=table.getn(self.flow),1,-1 do table.remove(self.flow,index) end
        for index,control in ipairs(self.filterControls) do
            if settings[FILTER_SETTINGS[index]]~=false then control:Show();table.insert(self.flow,control) else control:Hide() end
        end
        if settings.raidStatsShowFromFilter~=false then self.fromLabel:Show() else self.fromLabel:Hide() end
        if settings.raidStatsShowToFilter~=false then self.toLabel:Show() else self.toLabel:Hide() end
        if settings.raidStatsShowRaidFilter==false then self.raidPanel:Hide() end
        if (settings.raidStatsShowFromFilter==false and self.datePicker.target==self.fromDate)
            or (settings.raidStatsShowToFilter==false and self.datePicker.target==self.toDate) then CloseDatePicker() end
        local hasFilters=table.getn(self.flow)>0
        local borderTop=hasFilters and not hideHeader
        if self.filterPanel.bootyBorderTop~=borderTop or self.filterPanel.bootyBorderBottom~=hasFilters then
            UI.SetSurfaceHorizontalBorders(self.filterPanel,borderTop,hasFilters)
        end
        self.filterPanel:ClearAllPoints();self.filterPanel:SetPoint("TOPLEFT",page,"TOPLEFT",0,-filterTop);self.filterPanel:SetWidth(width)
        local filterBottom=hasFilters and (UI.LayoutFlow(self.filterPanel,self.flow,8,8,available,6)+8) or 0
        self.filterPanel:SetHeight(math.max(1,filterBottom))
        if hasFilters then self.filterPanel:Show() else self.filterPanel:Hide() end
        self.search:SetWidth(math.max(24,self.searchGroup:GetWidth()))
        for _,key in ipairs({"from","to"}) do
            self[key.."Date"]:SetWidth(math.max(24,self[key.."Group"]:GetWidth()-(key=="from" and 54 or 38)))
        end
        local top=hasFilters and (filterTop+filterBottom+8) or (hideHeader and 8-hiddenTopInset or sectionHeaderHeight)
        local stacked=available<650
        local historyShare=(34+(settings.raidStatsListShowId~=false and 38 or 0)+(settings.raidStatsListShowTime~=false and 28 or 0))/100
        local historyWidth=(stacked and available or math.min(270,available*0.34))*historyShare
        local remaining=math.max(96,height-top-8)
        local historyHeight=stacked and math.max(56,math.min(84,math.floor((remaining-100)/28)*28)) or remaining-44
        self.listTitle:ClearAllPoints();self.listTitle:SetPoint("TOPLEFT",page,"TOPLEFT",8,-top);self.listTitle:SetWidth(historyWidth);self.listTitle:SetJustifyH("LEFT")
        self.historyToggle:SetWidth(18);self.historyToggle:SetHeight(18);self.historyToggle:ClearAllPoints();self.historyToggle:SetPoint("TOPLEFT",page,"TOPLEFT",8+historyWidth-18,-top);UI.SetChevronButtonIcon(self.historyToggle,self.historyCollapsed and "right" or "left",11)
        self.historyRect=self.historyRect or {}
        self.historyRect.x=8;self.historyRect.y=top+44;self.historyRect.width=historyWidth;self.historyRect.height=historyHeight
        local wall=self.historyWall
        if wall then
            if self.historyCollapsed then wall:Hide()
            else
                wall:ClearAllPoints();wall:SetPoint("TOPLEFT",page,"TOPLEFT",4,-top+4)
                wall:SetWidth(historyWidth+8);wall:SetHeight(historyHeight+52)
                redrawHistoryWall();wall:Show()
            end
        end
        local playerX=self.historyCollapsed and 34 or (stacked and 8 or 8+historyWidth+12)
        local playerTop=self.historyCollapsed and top or (stacked and top+44+historyHeight+8 or top)
        local playerWidth=self.historyCollapsed and math.max(1,available-26) or (stacked and available or available-historyWidth-12)
        if self.historyCollapsed then
            self.listTitle:Hide();self.historyToggle:ClearAllPoints();self.historyToggle:SetPoint("TOPLEFT",page,"TOPLEFT",8,-top)
            for index=1,3 do self.historyHeaders[index]:Hide() end
        else self.listTitle:Show();for index=1,3 do self.historyHeaders[index]:Show() end end
        local statusHeight=self.showResultStatus and 22 or 0
        local editReserve=self.editMode and 0 or 54
        self.filterStatus:ClearAllPoints();self.filterStatus:SetPoint("TOPLEFT",page,"TOPLEFT",playerX,-playerTop);self.filterStatus:SetWidth(math.max(1,playerWidth-editReserve))
        local font,_,flags=self.filterStatus:GetFont();self.filterStatus:SetFont(font,12,flags);self.filterStatus:SetHeight(18)
        if self.filterStatus.SetWordWrap then self.filterStatus:SetWordWrap(false) end
        self.headerRemove:ClearAllPoints();self.headerRemove:SetPoint("TOPLEFT",page,"TOPLEFT",playerX+playerWidth-18,-playerTop);self.headerRemove:SetWidth(16);self.headerRemove:SetHeight(16)
        self.headerEdit:SetWidth(18);self.headerEdit:SetHeight(18)
        local rowsTop=playerTop+statusHeight
        if self.editMode then
            self.editToolbar:ClearAllPoints();self.editToolbar:SetPoint("TOPLEFT",page,"TOPLEFT",playerX,-rowsTop)
            self.editToolbar:SetWidth(playerWidth)
            for _,button in ipairs(self.editActions) do UI.SizeClassicButton(button,button.bootyFlowWidth,26,1) end
            local toolbarHeight=UI.LayoutFlow(self.editToolbar,self.editActions,6,6,math.max(1,playerWidth-12),6)+6
            self.editToolbar:SetHeight(toolbarHeight);rowsTop=rowsTop+toolbarHeight+6
            if self.editError:IsShown() then
                local errorHeight=math.max(16,UI.MeasureTextHeight(self.editError,playerWidth))
                self.editError:ClearAllPoints();self.editError:SetPoint("TOPLEFT",page,"TOPLEFT",playerX,-rowsTop)
                self.editError:SetWidth(playerWidth);self.editError:SetHeight(errorHeight);rowsTop=rowsTop+errorHeight+4
            end
        end
        self.playerRect=self.playerRect or {}
        self.playerRect.x=playerX;self.playerRect.y=rowsTop+22;self.playerRect.width=playerWidth;self.playerRect.height=math.max(48,height-rowsTop-30)
        return self.playerRect.y+self.playerRect.height+8
    end
    function controller:Layout()
        UI.LayoutResponsiveCanvas(page,LayoutContent,self)
        RefreshBackground()
    end
    function controller:LayoutColumns(width)
        local settings=BootyRaiderDB or {}
        local single=self.singleRaid~=nil
        self.showAttendance=self.editMode or (single and settings.raidStatsSingleShowAttendance~=false) or (not single and settings.raidStatsMultiShowAttendance~=false)
        self.showSR=self.editMode or single or settings.raidStatsMultiShowSR~=false
        self.showLoot=not self.editMode and (single or settings.raidStatsMultiShowLoot~=false)
        self.useClassColors=settings.raidStatsUseClassColors~=false
        local lootWidth=self.showLoot and 32 or 0
        local weight=30+(self.showAttendance and 23 or 0)+(self.showSR and 47 or 0)
        local nameWidth=math.floor((width-lootWidth)*30/weight)
        local attendanceWidth=self.showAttendance and math.floor((width-lootWidth)*23/weight) or 0
        local srX=nameWidth+attendanceWidth;local srWidth=self.showSR and math.max(24,width-srX-lootWidth) or 0
        if not self.showSR then nameWidth=width-attendanceWidth-lootWidth;srX=nameWidth+attendanceWidth end
        self.directItemLabel=srWidth>=90
        local starts={0,nameWidth,srX,width-lootWidth};local widths={nameWidth,attendanceWidth,srWidth,lootWidth}
        for index=table.getn(self.visibleHeaders),1,-1 do table.remove(self.visibleHeaders,index) end
        for i=1,4 do
            local header=self.headers[i];header:ClearAllPoints();header:SetPoint("TOPLEFT",page,"TOPLEFT",self.playerRect.x+starts[i],-self.playerRect.y+22);header:SetWidth(math.max(1,widths[i]));header:SetHeight(20)
            if widths[i]>0 then header:Show();table.insert(self.visibleHeaders,header) else header:Hide() end
        end
        self.attendanceHeader.label:SetText(width<420 and "Raids" or "Attendance")
        local font,size,flags=self.historyHeaders[2]:GetFont()
        for _,header in ipairs(self.visibleHeaders) do
            header.label:SetFont(font,size,flags);header.label:SetTextColor(unpack(UI.TextColors.gold))
            UI.Table.Cell(header.label,header,0,header:GetWidth(),header:GetHeight())
        end
        for _,row in ipairs(self.rows) do
            UI.Table.Cell(row.name,row,4,nameWidth-6,23);UI.Table.Cell(row.attendance,row,nameWidth,math.max(1,attendanceWidth-4),23)
            row.nameEdit:ClearAllPoints();row.nameEdit:SetPoint("LEFT",row,"LEFT",2,0);row.nameEdit:SetWidth(math.max(20,nameWidth-4))
            row.attendanceEdit:ClearAllPoints();row.attendanceEdit:SetPoint("LEFT",row,"LEFT",nameWidth,0);row.attendanceEdit:SetWidth(math.max(20,attendanceWidth-4))
            row.srEdit:ClearAllPoints();row.srEdit:SetPoint("LEFT",row,"LEFT",srX,0);row.srEdit:SetWidth(math.max(20,srWidth-4))
            row.sr:ClearAllPoints();row.sr:SetPoint("LEFT",row,"LEFT",srX,0)
            row.srDirect:ClearAllPoints();row.srDirect:SetPoint("LEFT",row,"LEFT",srX,0);row.srDirect:SetWidth(math.max(1,srWidth-4))
            UI.Table.Cell(row.srMissing,row,srX,math.max(1,srWidth-4),23)
            row.loot:ClearAllPoints();row.loot:SetPoint("LEFT",row,"LEFT",width-lootWidth+4,0)
        end
    end
    -- Only data/filter changes rebuild the filtered history. Selection changes
    -- rebuild its summary; viewport work binds the retained model directly.
    function controller:RebuildModel()
        if self.modelDirty then
            local available = self.getEntries()
            local raidId
            for raidId in pairs(self.availableHistoryIds) do self.availableHistoryIds[raidId] = nil end
            for index = 1, table.getn(available or {}) do
                local entry = available[index]
                if entry.statisticsEnabled ~= false then self.availableHistoryIds[entry.id] = true end
            end
            local entries, filterError = Raider.Services.RaidStatistics.FilterEntries(available, self.fromDate:GetText(), self.toDate:GetText(), self.filteredEntries, self.selectedRaids, self.search:GetText())
            if not entries then
                for index = table.getn(self.filteredEntries), 1, -1 do table.remove(self.filteredEntries, index) end
            end
            self.filterError = filterError
            for raidId in pairs(self.visibleHistoryIds) do self.visibleHistoryIds[raidId] = nil end
            local history=self.historyEntries
            for index=table.getn(history),table.getn(self.filteredEntries)+1,-1 do history[index]=nil end
            for index = 1, table.getn(self.filteredEntries) do
                local entry = self.filteredEntries[index]
                self.visibleHistoryIds[entry.id] = entry
                history[index]=entry
            end
            table.sort(history,NewestRaidFirst)
        end
        local visibleIds, selectedRaid, selectedCount = self.visibleHistoryIds, nil, 0
        for raidId in pairs(self.selectedHistoryIds) do
            if not self.availableHistoryIds[raidId] then self.selectedHistoryIds[raidId] = nil
            elseif visibleIds[raidId] then selectedCount = selectedCount + 1; selectedRaid = visibleIds[raidId] end
        end
        self.selectedCount = selectedCount
        local visibleCount = table.getn(self.filteredEntries)
        self.selectAll:SetChecked(visibleCount > 0 and selectedCount == visibleCount)
        if visibleCount > 0 then self.selectAll:Enable() else self.selectAll:Disable() end
        self.singleRaid = selectedCount == 1 and selectedRaid or nil
        self.summary = selectedCount > 0 and Raider.Services.RaidStatistics.BuildSummary(self.filteredEntries, self.selectedHistoryIds) or self.emptySummary
        self.modelDirty = false; self.summaryDirty = false
    end
    function controller:SetFilteredSelection(selected)
        if self.modelDirty then self:RebuildModel() end
        if table.getn(self.filteredEntries) == 0 then self.selectAll:SetChecked(false);return end
        ClearEditDraft(self)
        for index=1,table.getn(self.filteredEntries) do
            self.selectedHistoryIds[self.filteredEntries[index].id]=selected and true or nil
        end
        self.summaryDirty=true;self:Render()
    end
    function controller:RenderHeader()
        local canManage = CanManageHistory()
        if not canManage then
            ClearEditDraft(self);self.editingEntry=nil;self.editingRaidId=nil
            self.editDialog:Hide();self.removeDialog:Hide()
        end
        local filterError, selectedCount, singleRaid = self.filterError, self.selectedCount, self.singleRaid
        self.showResultStatus=filterError or selectedCount > 0
        if filterError then self.filterStatus:SetText(filterError);self.filterStatus:Show();self.headerEdit:Hide(); self.headerRemove:Hide()
        elseif singleRaid then self.filterStatus:SetText("|cffffd147" .. tostring(singleRaid.raidName or "Unknown zone") .. "|r |cffffffff| " .. tostring(singleRaid.id) .. " | " .. date("%Y-%m-%d", tonumber(singleRaid.savedAt) or 0) .. "|r"); self.filterStatus:Show();self.headerEdit.raidId = singleRaid.id; self.headerRemove.raidId = singleRaid.id; self.headerEdit:Show(); self.headerRemove:Show()
        elseif selectedCount > 1 then self.filterStatus:SetText("|cffffd147Selected:|r |cffffffff" .. selectedCount .. "|r");self.filterStatus:Show();self.headerEdit:Hide();self.headerRemove:Hide()
        else self.filterStatus:SetText("");self.filterStatus:Hide(); self.headerEdit:Hide(); self.headerRemove:Hide() end
        if not canManage then self.headerEdit:Hide(); self.headerRemove:Hide() end
        if self.editMode then
            self.headerEdit:Hide();self.headerRemove:Hide();self.editToolbar:Show()
            for _,button in ipairs(self.editActions) do button:Show() end
        else
            self.editToolbar:Hide();self.editError:Hide()
            for _,button in ipairs(self.editActions) do button:Hide() end
        end
    end
    function controller:BindHistory()
        local entries = self.historyEntries
        local rect=self.historyRect
        local raidOffset,visibleRaids,historyWidth=0,0,rect.width
        if self.historyCollapsed then
            self.raidScroll:Hide();UI.SetScrollBarVisible(getglobal("BootyRaiderRaidStatisticsHistoryScrollScrollBar"),false)
        else raidOffset,visibleRaids,historyWidth=UI.Table.LayoutViewport(self.raidScroll,page,rect.x,rect.y,rect.width,rect.height,table.getn(entries),28,table.getn(self.raidButtons)) end
        local settings=BootyRaiderDB or {}
        local showId=settings.raidStatsListShowId~=false;local showTime=settings.raidStatsListShowTime~=false
        local weight=(showId and 38 or 0)+34+(showTime and 28 or 0)
        local nameWidth=showId and math.floor(historyWidth*38/weight) or 0
        local timeWidth=showTime and math.floor(historyWidth*28/weight) or 0
        local raidWidth=historyWidth-nameWidth-timeWidth
        local starts={6,nameWidth+6,nameWidth+raidWidth};local widths={nameWidth-8,raidWidth-8,timeWidth-4}
        for index=1,3 do
            local header=self.historyHeaders[index]
            header:ClearAllPoints();header:SetPoint("TOPLEFT",page,"TOPLEFT",rect.x+starts[index],-rect.y+20)
            header:SetWidth(math.max(1,widths[index]));header:SetHeight(18);header:SetJustifyH("LEFT")
            if not self.historyCollapsed and (index==2 or (index==1 and showId) or (index==3 and showTime)) then header:Show() else header:Hide() end
        end
        for index = 1, table.getn(self.raidButtons) do
            local button, logicalIndex = self.raidButtons[index], raidOffset + index
            local raid = entries[logicalIndex]
            if raid and index <= visibleRaids then
                button:ClearAllPoints();button:SetPoint("TOPLEFT",page,"TOPLEFT",rect.x,-rect.y-(index-1)*28);button:SetWidth(historyWidth)
                button.raidId = raid.id
                button.idText:ClearAllPoints();button.idText:SetPoint("LEFT",button,"LEFT",starts[1],0);button.idText:SetWidth(math.max(1,widths[1]));button.idText:SetJustifyH("LEFT");button.idText:SetText(tostring(raid.id))
                button.zoneText:ClearAllPoints();button.zoneText:SetPoint("LEFT",button,"LEFT",starts[2],0);button.zoneText:SetWidth(widths[2]);button.zoneText:SetJustifyH("LEFT");button.zoneText:SetText(tostring(raid.raidName or "Unknown"));button.zoneText:Show()
                button.dateText:ClearAllPoints();button.dateText:SetPoint("LEFT",button,"LEFT",starts[3],0);button.dateText:SetWidth(math.max(1,widths[3]));button.dateText:SetJustifyH("LEFT");button.dateText:SetText(date("%Y-%m-%d",tonumber(raid.savedAt) or 0));button.allText:Hide()
                if showId then button.idText:Show() else button.idText:Hide() end
                if showTime then button.dateText:Show() else button.dateText:Hide() end
                button.allText:SetText(tostring(raid.id) .. " | " .. tostring(raid.raidName or "Unknown") .. " | " .. date("%Y-%m-%d",tonumber(raid.savedAt) or 0))
                local selected = self.selectedHistoryIds[raid.id] and true or false; button:Show()
                button.bootyClassicSelected=false
                Raider.UI.ComponentsAPI.StyleSelectableTableRow(button,math.mod(logicalIndex,2)==0,selected)
                Raider.UI.ComponentsAPI.SetAlternatingRowColor(button,nil,logicalIndex)
            else button.bootyClassicSelected=false;button.bootyTableRowSelected=false;UI.SetProjectButtonOutline(button,false);button:Hide() end
        end
        self.emptyHistory:ClearAllPoints();self.emptyHistory:SetPoint("TOPLEFT",page,"TOPLEFT",rect.x,-rect.y-4);self.emptyHistory:SetWidth(historyWidth)
        if not self.historyCollapsed and table.getn(entries)==0 then self.emptyHistory:Show() else self.emptyHistory:Hide() end
    end
    function controller:RenderHistory()
        if not isHostVisible(host) or self.modelDirty or self.summaryDirty or self.renderingHistory or not self.historyRect then return end
        self.renderingHistory = true
        self:BindHistory()
        self.renderingHistory = false
    end
    function controller:BindRows()
        local displayPlayers=self.editMode and self.editMembers or self.summary.players
        local selectedCount, singleRaid = self.selectedCount, self.singleRaid
        local body=self.playerRect
        local offset,visible,rowWidth=UI.Table.LayoutViewport(self.scroll,page,body.x,body.y,body.width,body.height,table.getn(displayPlayers),24,table.getn(self.rows))
        if self.columnsWidth ~= rowWidth or self.columnsEditMode ~= self.editMode then
            self:LayoutColumns(rowWidth); self.columnsWidth = rowWidth; self.columnsEditMode = self.editMode
        end
        self.emptyPlayers:ClearAllPoints();self.emptyPlayers:SetPoint("TOPLEFT",page,"TOPLEFT",body.x,-body.y-4);self.emptyPlayers:SetWidth(rowWidth)
        self.emptyPlayers:SetText(selectedCount==0 and "No selected raid." or "No matching players.");self.emptyPlayers:SetJustifyH("CENTER")
        if table.getn(displayPlayers)==0 then self.emptyPlayers:Show() else self.emptyPlayers:Hide() end
        for index = 1, table.getn(self.rows) do
            local row, player = self.rows[index], displayPlayers[offset + index]
            if player and index <= visible then
                Raider.UI.ComponentsAPI.SetAlternatingRowColor(row,nil,offset+index)
                row:ClearAllPoints();row:SetPoint("TOPLEFT",page,"TOPLEFT",body.x,-body.y-(index-1)*24);row:SetWidth(rowWidth)
                UI.ApplyRowBackground(row,offset+index,false)
                row.player = player
                if self.editMode then
                    row.bindingEditMember = true
                    row.editMember=player;row.name:Hide();row.attendance:Hide();row.sr:Hide();row.srDirect:Hide();row.srMissing:Hide();row.loot:Hide()
                    row.nameEdit:SetText(player.name or "");row.attendanceEdit:SetText(tostring(player.attendanceText or player.attendance or 1));local editItem=player.srItemText or (player.srItems and player.srItems[1] and player.srItems[1].itemId) or "";row.srEdit:SetText(tostring(editItem));row.nameEdit:Show();row.attendanceEdit:Show();row.srEdit:Show();row:Show()
                    row.bindingEditMember = nil
                else
                row.editMember=nil;row.nameEdit:Hide();row.attendanceEdit:Hide();row.srEdit:Hide();row.name:Show();row.attendance:Show();row.loot:Show();row.name:SetText(player.name)
                local classKey=string.upper(tostring(player.class or ""));local classColor=(RAID_CLASS_COLORS and RAID_CLASS_COLORS[classKey]) or UI.Theme.classColors[classKey]
                if self.useClassColors and classColor then row.name:SetTextColor(classColor.r,classColor.g,classColor.b) else row.name:SetTextColor(1,1,1) end
                if not self.showAttendance then row.attendance:Hide() end
                if not self.showLoot then row.loot:Hide() end
                row.attendance:SetText(player.attendanceOff and "Off" or player.raids); row.loot:SetInactive(table.getn(player.lootItems or {}) == 0)
                row.srMissing:Hide()
                if not self.showSR then row.srDirect.itemId=nil;row.srDirect:Hide();row.sr:Hide()
                elseif singleRaid and self.directItemLabel and player.srItems and player.srItems[1] and (player.srItems[1].itemId or player.srItems[1].name) and not player.srItems[1].missing then
                    local item = player.srItems[1]; row.sr:Hide(); row.srDirect.itemId = item.itemId; row.srDirect.itemName = item.name
                    row.srDirect.label:SetText((item.itemId and Raider.UI.ComponentsAPI.GetItemLabel(item.itemId) or item.name) .. (table.getn(player.srItems) > 1 and (" +" .. (table.getn(player.srItems) - 1)) or "")); row.srDirect:Show()
                    if row.srDirect.itemNameTarget then row.srDirect.itemNameTarget:Fit(item, math.max(1,row.srDirect:GetWidth()-24)) end
                    local texture = item.itemId and BootyLib.Core.Compatibility.ItemIcon(item.itemId) or nil; UI.SetTextureSource(row.srDirect.iconRegion, texture or "Interface\\Icons\\INV_Misc_QuestionMark")
                elseif singleRaid then row.srDirect.itemId = nil; row.srDirect:Hide(); row.sr:Hide(); row.srMissing:Show()
                else row.srDirect.itemId = nil; row.srDirect:Hide(); row.sr:SetInactive(table.getn(player.srItems or {}) == 0); row.sr:Show() end
                row:Show()
                end
            else row.player=nil;row.editMember=nil;row.nameEdit:Hide();row.attendanceEdit:Hide();row.srEdit:Hide();row.srDirect.itemId=nil;row.srDirect:Hide();row.srMissing:Hide();row:Hide() end
        end
    end
    function controller:RenderRows()
        if not isHostVisible(host) or self.modelDirty or self.summaryDirty or self.renderingRows or not self.playerRect then return end
        self.renderingRows = true
        self:BindRows()
        self.renderingRows = false
    end
    function controller:Render()
        if not isHostVisible(host) or self.refreshing then return end
        self.refreshing = true
        Raider.Diagnostics.Count("uiRefreshes")
        if self.modelDirty or self.summaryDirty then self:RebuildModel() end
        self:RenderHeader()
        self:Layout()
        -- Header positions move on resize even when the column width is equal.
        self.columnsWidth = nil
        self:RenderHistory()
        self:RenderRows()
        self.refreshing = false
    end
    function controller:Refresh()
        self.modelDirty = true; self.summaryDirty = true
        self:Render()
    end
    if Raider.Diagnostics.Wrap then
        controller.RebuildModel = Raider.Diagnostics.Wrap("Raid Statistics model", controller.RebuildModel, 1)
        controller.Layout = Raider.Diagnostics.Wrap("Raid Statistics layout", controller.Layout, 1)
        controller.BindHistory = Raider.Diagnostics.Wrap("Raid Statistics history", controller.BindHistory, 1)
        controller.BindRows = Raider.Diagnostics.Wrap("Raid Statistics rows", controller.BindRows, 1)
    end
    return {
        frame = page, page = page,
        Hide = function(self) controller.raidPanel:Hide(); controller.raidDismiss:Hide(); controller.dateDismiss:Hide(); controller.itemDialog:Hide(); controller.datePicker:Hide(); controller.editDialog:Hide(); controller.removeDialog:Hide(); if controller.lootRulesDialog then controller.lootRulesDialog:Close() end;page:Hide();host:Hide() end,
        Show = function(self) host:Show();page:Show(); controller:Refresh() end,
        Refresh = function(self) controller:Refresh() end,
        RefreshBackground = RefreshBackground,
        OnResize = function(self) controller.datePicker:Hide(); controller.raidPanel:Hide(); controller:Render() end,
        SelectRaid = function(self, raidId) ClearEditDraft(controller);for selectedId in pairs(controller.selectedHistoryIds) do controller.selectedHistoryIds[selectedId]=nil end; if raidId then controller.selectedHistoryIds[raidId]=true end; controller.raidScroll.offset = 0; controller.scroll.offset = 0; controller:Refresh() end,
    }
end
