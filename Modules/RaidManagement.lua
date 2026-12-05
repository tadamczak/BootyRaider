local Raider = BootyRaider
local Match = Raider.Core and Raider.Core.Compatibility and Raider.Core.Compatibility.Match or string.match

Raider.Modules.RaidManagement = Raider.Modules.RaidManagement or {}
local RaidManagement = Raider.Modules.RaidManagement
local Roster = Raider.Modules.RaidRoster

local function HandleEndedSession(options, attendance)
    if not attendance then return false end
    if options.handleEndedSession and options.handleEndedSession(attendance) then return true end
    return attendance.syncEnded and true or false
end

function RaidManagement.ResetIssueAttention(page)
    page.bootyIssuesHidden = nil
    local button = page.classicIssues
    if not button then return end
    button.bootyIssueKeys = nil; button.bootyIssueScratch = nil
    Raider.UI.ComponentsAPI.SetAttentionPulse(button, false)
end

function RaidManagement.UpdateIssueAttention(button, issues)
    local previous, current = button.bootyIssueKeys or {}, button.bootyIssueScratch or {}
    for key in pairs(current) do current[key] = nil end
    local newIssue, count = false, 0
    local groups = {issues.unmatchedNames, issues.missingNames, issues.invalidNames}
    for category = 1, 3 do
        for index = 1, table.getn(groups[category] or {}) do
            local key = category .. ":" .. groups[category][index]
            current[key] = true; count = count + 1
            if not previous[key] then newIssue = true end
        end
    end
    button.bootyIssueKeys = current; button.bootyIssueScratch = previous
    Raider.UI.ComponentsAPI.SetAttentionPulse(button, count > 0 and (newIssue or button.bootyAttentionPending))
end

function RaidManagement.AttachReyCoinAdd(view, refresh)
    local function Submit()
        local name = string.gsub(view.reyCoinInput:GetText() or "", "^%s*(.-)%s*$", "%1")
        if name == "" then view.reyCoinFeedback:SetText("Enter a player name."); return end
        local item = view.reyCoinItem and string.gsub(view.reyCoinItem:GetText() or "", "^%s*(.-)%s*$", "%1") or ""
        local ok,reason=Raider.Services.Raid.SetReyCoinUsage(name, item ~= "" and item or nil, true)
        if not ok then
            view.reyCoinFeedback:SetText(reason or "Player not found in this raid."); return
        end
        view.reyCoinFeedback:SetText(""); view.reyCoinInput:SetText(""); view.reyCoinInput:ClearFocus(); if view.reyCoinItem then view.reyCoinItem:SetText(""); view.reyCoinItem:ClearFocus() end; refresh()
    end
    view.reyCoinAdd:SetScript("OnClick", Submit)
    view.reyCoinInput:SetScript("OnEnterPressed", Submit)
    if view.reyCoinItem then view.reyCoinItem:SetScript("OnEnterPressed", Submit) end
end

local function RestoreHeaderFont(control)
    local label = control.label or control
    if not label.GetFont then return end
    local font, size, flags = label:GetFont()
    control.bootyFitFontSize = control.bootyFitFontSize or size
    label:SetFont(font, control.bootyFitFontSize, flags)
    label:SetHeight(control.bootyFitFontSize + 4); label:SetWidth(0)
end

function RaidManagement.CreateChrome(page, callbacks)
    local view = {}
    view.classicToolbar = Raider.UI.ComponentsAPI.CreateContainer(nil, page)
    page.classicToolbar = view.classicToolbar
    local toolbarInset = page.bootyStandalone and 0 or 4
    view.classicToolbar:SetPoint("TOPLEFT", page, "TOPLEFT", toolbarInset, -48); view.classicToolbar:SetPoint("TOPRIGHT", page, "TOPRIGHT", -toolbarInset, -48); view.classicToolbar:SetHeight(42)
    Raider.UI.ComponentsAPI.ApplyInsetSurface(view.classicToolbar, "toolbar"); view.classicToolbar:Hide()
    Raider.UI.ComponentsAPI.SetSurfaceHorizontalBorders(view.classicToolbar, true, true)
    view.classicToolbar:SetFrameLevel(page:GetFrameLevel())
    view.classicSummary = Raider.UI.ComponentsAPI.CreateLabel(page, nil, "OVERLAY", "GameFontDisableSmall")
    view.classicSummary:SetPoint("TOPLEFT", page, "TOPLEFT", 6, -31); view.classicSummary:SetWidth(245); view.classicSummary:SetHeight(14); view.classicSummary:SetJustifyH("LEFT"); view.classicSummary:Hide()
    page.classicSummary = view.classicSummary
    view.title = Raider.UI.ComponentsAPI.CreateHeading(page, "", 1, "gold", "raids")
    view.title:SetPoint("TOPLEFT", page, "TOPLEFT", 6, -8); view.title:SetHeight(18); view.title:SetText("Raid")
    view.classicRaidName = Raider.UI.ComponentsAPI.CreateHeading(page, "", 1, "gold")
    view.classicRaidName:SetPoint("TOPLEFT", page, "TOPLEFT", 6, -10); view.classicRaidName:SetWidth(120); view.classicRaidName:SetJustifyH("LEFT"); view.classicRaidName:Hide()
    view.classicMeta = Raider.UI.ComponentsAPI.CreateLabel(page, nil, "OVERLAY", "GameFontHighlightSmall")
    view.classicMeta:SetPoint("LEFT", view.classicRaidName, "RIGHT", 10, 0); view.classicMeta:SetWidth(82); view.classicMeta:SetJustifyH("LEFT"); view.classicMeta:Hide()
    view.classicSaved = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Not saved yet", 108, 24)
    view.classicSaved:SetPoint("LEFT", view.classicMeta, "RIGHT", 8, 0); Raider.UI.ComponentsAPI.SetClassicButtonGold(view.classicSaved, true); view.classicSaved:Hide()
    Raider.UI.ComponentsAPI.AttachTooltip(view.classicSaved, "Raid save status", function() return view.classicSaved.bootyRaidSavedText or view.classicSaved:GetText() end)
    Raider.UI.ComponentsAPI.SetClassicButtonLabelOffset(view.classicSaved, 2)
    Raider.UI.ComponentsAPI.SetButtonLabelInsets(view.classicSaved, 8, 4)
    view.classicIssues = Raider.UI.ComponentsAPI.CreateButton(page, nil, "", 96, 24)
    view.classicIssues:SetPoint("LEFT", view.classicSaved, "RIGHT", 8, 0); Raider.UI.ComponentsAPI.SetClassicButtonIcon(view.classicIssues, "warning_triangle", 13, 7, 1); Raider.UI.ComponentsAPI.SetClassicButtonGold(view.classicIssues, true); view.classicIssues:Hide()
    Raider.UI.ComponentsAPI.SetClassicButtonLabelOffset(view.classicIssues, 2, 4)
    Raider.UI.ComponentsAPI.AttachTooltip(view.classicIssues, "Raid issues", "Review missing, invalid or unmatched Soft Reserves.")
    view.classicIssues:SetScript("OnClick", function()
        Raider.UI.ComponentsAPI.SetAttentionPulse(view.classicIssues, false)
        local collapse = false
        for _, card in ipairs({page.softReserveWarning, page.missingSoftReserveWarning, page.invalidSoftReserveWarning}) do
            if card:IsShown() and not card.docked then collapse=true end
        end
        page.bootyIssuesHidden = nil
        RaidManagement.HideSoftReserveWarnings(page)
        for _, card in ipairs({page.softReserveWarning, page.missingSoftReserveWarning, page.invalidSoftReserveWarning}) do
            card.userDismissed = false; card.userMinimized = collapse; card.forceExpanded = not collapse
        end
        if page.resizeRefresh then page.resizeRefresh() end
    end)
    page.classicRaidName = view.classicRaidName; page.classicMeta = view.classicMeta; page.classicSaved = view.classicSaved; page.classicIssues = view.classicIssues
    view.modeButton = Raider.UI.ComponentsAPI.CreateButton(page, "BootyRaiderRaidModeButton", "LM Mode", 96, 22)
    view.modeButton.bootyClassicReserveIconSpace = true
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(view.modeButton, "loot_tools", 13, 7, 0)
    Raider.UI.ComponentsAPI.AttachGoldHoverBorder(view.modeButton, 0.35, 0.35, 0.35, 1)
    view.modeButton:SetPoint("TOPRIGHT", page, "TOPRIGHT", -4, -8)
    view.modeButton:SetScript("OnClick", callbacks.toggleLootMaster); view.modeButton:Hide()
    view.minimizeButton = Raider.UI.ComponentsAPI.CreateWindowButton(page, "BootyRaiderRaidMinimizeButton", "minimize")
    view.minimizeButton:SetScript("OnClick", callbacks.toggleMinimize); view.minimizeButton:Hide()
    page.lmConfigOpen = false
    view.lmConfigPanel = Raider.UI.ComponentsAPI.CreateContainer(nil, page)
    view.lmConfigPanel:SetWidth(340)
    view.lmConfigPanel:SetPoint("TOPLEFT", page, "TOPRIGHT", 0, 0)
    view.lmConfigPanel:SetPoint("BOTTOMLEFT", page, "BOTTOMRIGHT", 0, 0)
    Raider.UI.ComponentsAPI.Window.ApplyPanelSurface(view.lmConfigPanel, 0.96)
    view.lmConfigPanel:SetFrameLevel(page:GetFrameLevel() + 12)
    view.lmConfigPanel:Hide()
    view.lmConfigTitle = Raider.UI.ComponentsAPI.CreateLabel(view.lmConfigPanel, nil, "OVERLAY", "GameFontNormalSmall")
    view.lmConfigTitle:SetPoint("TOPLEFT", view.lmConfigPanel, "TOPLEFT", 8, -8)
    view.lmConfigTitle:SetText("Loot Master Config")
    view.lmConfigClose = Raider.UI.ComponentsAPI.CreateWindowButton(view.lmConfigPanel, nil, "close")
    view.lmConfigClose:SetPoint("TOPRIGHT", view.lmConfigPanel, "TOPRIGHT", -6, -6)
    view.lmConfigClose:SetScript("OnClick", function() page.lmConfigOpen = false; view.lmConfigPanel:Hide() end)
    page.lmConfigClose = view.lmConfigClose
    view.lmConfigTitle:SetTextColor(unpack(Raider.UI.ComponentsAPI.Theme.colors.goldText))
    Raider.UI.ComponentsAPI.SetHeadingIcon(view.lmConfigTitle,"settings")
    view.lmConfigTitle:SetPoint("TOPRIGHT",view.lmConfigPanel,"TOPRIGHT",-34,-8)
    RaidManagement.CreateAutoLootControls(page, view)
    view.lmConfigToggle = Raider.UI.ComponentsAPI.CreateButton(page, nil, "", 18, 18)
    Raider.UI.ComponentsAPI.SetClassicButtonCompact(view.lmConfigToggle, true)
    Raider.UI.ComponentsAPI.AttachGoldHoverBorder(view.lmConfigToggle, 0.35, 0.35, 0.35, 1)
    view.lmConfigToggle:SetPoint("RIGHT", view.minimizeButton, "LEFT", -4, 0)
    view.lmConfigToggle:SetFrameLevel(page:GetFrameLevel() + 13)
    view.lmConfigIcon = Raider.UI.ComponentsAPI.CreateTexture(view.lmConfigToggle, nil, "OVERLAY")
    view.lmConfigIcon:SetWidth(12); view.lmConfigIcon:SetHeight(12)
    view.lmConfigIcon:SetPoint("CENTER", view.lmConfigToggle, "CENTER", 0, 0)
    view.lmConfigIcon:SetTexture("Interface\\Icons\\INV_Misc_Gear_01")
    view.lmConfigToggle:SetScript("OnClick", function()
        page.lmConfigOpen = not page.lmConfigOpen
        if page.lmConfigOpen then
            view.lmConfigPanel:Show()
        else
            view.lmConfigPanel:Hide()
        end
    end)
    view.lmConfigToggle:Hide()
    page.lmConfigPanel = view.lmConfigPanel; page.lmConfigToggle = view.lmConfigToggle
    view.reyCoinPanel = Raider.UI.ComponentsAPI.CreateContainer(nil, page)
    view.reyCoinPanel:SetWidth(150); view.reyCoinPanel:SetHeight(210)
    view.reyCoinPanel:SetPoint("TOPLEFT", page, "TOPRIGHT", 0, 0)
    view.reyCoinPanel:SetFrameLevel(view.lmConfigPanel:GetFrameLevel() + 1)
    Raider.UI.ComponentsAPI.Window.ApplyPanelSurface(view.reyCoinPanel, 0.98)
    view.reyCoinPanel:EnableMouse(true)
    view.reyCoinPanel:Hide()
    page.reyCoinPanel = view.reyCoinPanel
    view.reyCoinTitle = Raider.UI.ComponentsAPI.CreateLabel(view.reyCoinPanel, nil, "OVERLAY", "GameFontNormalSmall")
    view.reyCoinTitle:SetPoint("TOPLEFT", view.reyCoinPanel, "TOPLEFT", 8, -8)
    view.reyCoinTitle:SetText("Reycoin list")
    view.reyCoinTitle:SetTextColor(unpack(Raider.UI.ComponentsAPI.Theme.colors.goldText))
    Raider.UI.ComponentsAPI.SetHeadingIcon(view.reyCoinTitle,"list")
    view.reyCoinTitle:SetPoint("TOPRIGHT",view.reyCoinPanel,"TOPRIGHT",-34,-8)
    view.reyCoinScroll = Raider.UI.ComponentsAPI.CreateScrollFrame(nil, view.reyCoinPanel)
    view.reyCoinScroll:SetPoint("TOPLEFT", view.reyCoinPanel, "TOPLEFT", 6, -29)
    view.reyCoinScroll:SetPoint("BOTTOMRIGHT", view.reyCoinPanel, "BOTTOMRIGHT", -6, 61)
    view.reyCoinCanvas = Raider.UI.ComponentsAPI.CreateContainer(nil, view.reyCoinScroll)
    view.reyCoinCanvas:SetWidth(130); view.reyCoinCanvas:SetHeight(1)
    view.reyCoinScroll:SetScrollChild(view.reyCoinCanvas)
    local function MeasureReyCoin(width)
        view.reyCoinCanvas:SetWidth(width)
        return math.max(1, (view.reyCoinCount or 0) * 25)
    end
    local function RenderReyCoinRows()
        if view.reyCoinRendering then return end
        view.reyCoinRendering = true
        local width, height = Raider.UI.ComponentsAPI.GetFrameSpan(view.reyCoinPanel)
        width, height = math.max(1, width - 12), math.max(1, height - 90)
        view.reyCoinScroll:SetWidth(width); view.reyCoinScroll:SetHeight(height)
        local _, contentHeight = Raider.UI.ComponentsAPI.ResolveScrollLayout(width, height, 0, MeasureReyCoin)
        view.reyCoinCanvas:SetHeight(contentHeight)
        local slots = Raider.UI.ComponentsAPI.CalculateVisibleRows(height, 0, 25, 40, 0)
        local maximum = math.max(0, ((view.reyCoinCount or 0) - slots) * 25)
        local offset = math.min(maximum, math.floor(view.reyCoinScroll:GetVerticalScroll() / 25) * 25)
        view.reyCoinScroll:SetVerticalScroll(offset)
        Raider.UI.ComponentsAPI.ApplyScrollRange(view.reyCoinScroll, nil, maximum)
        view.reyCoinScroll.bootyMaximumScroll = maximum
        for index = 1, table.getn(view.reyCoinRows) do
            local row, top = view.reyCoinRows[index], (index - 1) * 25 - offset
            row:ClearAllPoints(); row:SetPoint("TOPLEFT", view.reyCoinScroll, "TOPLEFT", 0, -top); row:SetWidth(width)
            -- Native 1.12 scroll children can draw elevated rows outside their
            -- viewport. Only complete, explicitly positioned rows are shown.
            if index <= (view.reyCoinCount or 0) and top >= 0 and top + 24 <= height then row:Show() else row:Hide() end
        end
        view.reyCoinRendering = nil
    end
    page.RenderReyCoinRows = RenderReyCoinRows
    view.reyCoinScroll:EnableMouseWheel(true)
    view.reyCoinScroll:SetScript("OnMouseWheel", function()
        view.reyCoinScroll:SetVerticalScroll(math.max(0, math.min(view.reyCoinScroll.bootyMaximumScroll or 0, view.reyCoinScroll:GetVerticalScroll() - arg1 * 25)))
        RenderReyCoinRows()
    end)
    view.reyCoinScroll:SetScript("OnVerticalScroll", RenderReyCoinRows)
    view.reyCoinRows = {}
    page.reyCoinScroll = view.reyCoinScroll
    page.reyCoinCanvas = view.reyCoinCanvas
    page.reyCoinRows = view.reyCoinRows
    local function RefreshReyCoinList()
        local attendance = Raider.Services.Raid.GetReyCoinAttendance()
        local members = attendance and attendance.members
        local count = 0
        local transfers = Raider.Services.Raid.GetPendingReyCoinTransfers()
        local transferIndex
        for transferIndex = 1, table.getn(transfers) do
            local transfer = transfers[transferIndex]
            if string.lower(transfer.carrier or "") ~= string.lower(transfer.winner or "") and count < table.getn(view.reyCoinRows) then
                count = count + 1
                local row = view.reyCoinRows[count]
                row.pendingTransfer = transfer; row.playerName = nil
                row.label:SetText((transfer.winner or "Unknown") .. (transfer.state == "awaiting_trade" and " - awaiting trade" or " - awaiting item"))
                row.remove.text:SetText("X")
                row:Show()
            end
        end
        local memberIndex
        for memberIndex = 1, table.getn(members or {}) do
            local member = members[memberIndex]
            local usedAt = tonumber(member.reyCoinUsedAt) or 0
            if usedAt > 0 and count < table.getn(view.reyCoinRows) then
                count = count + 1
                local row = view.reyCoinRows[count]
                row.pendingTransfer = nil; row.playerName = member.name
                row.label:SetText((member.name or "Unknown") .. " - " .. (member.reyCoinItemLink and (Match(member.reyCoinItemLink, "%[([^%]]+)%]") or member.reyCoinItemLink) or "Manual"))
                row.remove.text:SetText("X")
                row:Show()
            end
        end
        local index
        for index = count + 1, table.getn(view.reyCoinRows) do view.reyCoinRows[index]:Hide() end
        view.reyCoinCount = count
        RenderReyCoinRows()
    end
    page.RefreshReyCoinList = RefreshReyCoinList
    Raider.Services.Raid.onReyCoinChanged = function()
        if view.reyCoinPanel:IsShown() then RefreshReyCoinList() end
    end
    for index = 1, 40 do
        local row = Raider.UI.ComponentsAPI.CreateContainer(nil, view.reyCoinPanel)
        row.shade = Raider.UI.ComponentsAPI.CreateTexture(row, nil, "BACKGROUND"); row.shade:SetAllPoints(row)
        row.shade:SetTexture(1,1,1, math.mod(index,2)==0 and 0.09 or 0)
        row:SetHeight(24); row:SetPoint("TOPLEFT", view.reyCoinScroll, "TOPLEFT", 0, -(index - 1) * 25)
        row.label = Raider.UI.ComponentsAPI.CreateLabel(row, nil, "OVERLAY", "GameFontHighlightSmall")
        row.label:SetPoint("LEFT", row, "LEFT", 2, 0); row.label:SetPoint("RIGHT", row, "RIGHT", -18, 0)
        row.label:SetJustifyH("LEFT")
        row.remove = Raider.UI.ComponentsAPI.CreateControl(nil, row)
        row.remove:SetWidth(16); row.remove:SetHeight(16); row.remove:SetPoint("RIGHT", row, "RIGHT", 0, 0)
        row.remove.text = Raider.UI.ComponentsAPI.CreateLabel(row.remove, nil, "OVERLAY", "GameFontNormalSmall")
        row.remove.text:SetAllPoints(row.remove); row.remove.text:SetText("X")
        Raider.UI.ComponentsAPI.AttachGoldHoverBorder(row.remove, 0, 0, 0, 0)
        row.remove:SetScript("OnEnter", function() this.text:SetTextColor(1, 0.82, 0.28); Raider.UI.ComponentsAPI.SetProjectButtonOutline(this, true) end)
        row.remove:SetScript("OnLeave", function() this.text:SetTextColor(1, 1, 1); Raider.UI.ComponentsAPI.SetProjectButtonOutline(this, false) end)
        row.remove:SetScript("OnClick", function()
            local selected = this:GetParent()
            if selected.pendingTransfer then
                Raider.Services.Raid.CancelPendingReyCoinTransfer(selected.pendingTransfer)
            else
                local ok,reason=Raider.Services.Raid.SetReyCoinUsage(selected.playerName, nil, false)
                if not ok then
                    if view.reyCoinFeedback then view.reyCoinFeedback:SetText(reason or "Could not reset Reycoin usage.") end
                    return
                end
            end
            RefreshReyCoinList()
        end)
        row:Hide(); view.reyCoinRows[index] = row
    end
    view.reyCoinInput = Raider.UI.ComponentsAPI.CreateFramedEditBox(view.reyCoinPanel, nil, 68)
    view.reyCoinInput:SetHeight(22); view.reyCoinInput:ClearAllPoints(); view.reyCoinInput:SetPoint("BOTTOMLEFT", view.reyCoinPanel, "BOTTOMLEFT", 8, 18); view.reyCoinInput:SetAutoFocus(false)
    view.reyCoinInput:SetScript("OnEscapePressed", function() this:ClearFocus() end); view.reyCoinInput:SetScript("OnEnterPressed", function() this:ClearFocus() end)
    view.reyCoinItem = Raider.UI.ComponentsAPI.CreateFramedEditBox(view.reyCoinPanel, nil, 68)
    view.reyCoinItem:SetHeight(22); view.reyCoinItem:SetAutoFocus(false)
    view.reyCoinItem:SetPoint("LEFT", view.reyCoinInput, "RIGHT", 4, 0)
    view.reyCoinItem:SetScript("OnEscapePressed", function() this:ClearFocus() end)
    Raider.UI.ComponentsAPI.AttachPlaceholder(view.reyCoinInput, "Player name")
    Raider.UI.ComponentsAPI.AttachPlaceholder(view.reyCoinItem, "Item")
    page.reyCoinItem = view.reyCoinItem
    view.reyCoinAdd = Raider.UI.ComponentsAPI.CreateButton(view.reyCoinPanel, nil, "Add", 40, 22)
    page.reyCoinInput = view.reyCoinInput; page.reyCoinAdd = view.reyCoinAdd
    view.reyCoinAdd:SetPoint("LEFT", view.reyCoinItem, "RIGHT", 4, 0)
    view.reyCoinInput:SetFrameLevel(view.reyCoinPanel:GetFrameLevel() + 3); view.reyCoinAdd:SetFrameLevel(view.reyCoinPanel:GetFrameLevel() + 3)
    view.reyCoinFeedback = Raider.UI.ComponentsAPI.CreateComponentLabel(view.reyCoinPanel, "", "gold")
    view.reyCoinFeedback:SetPoint("BOTTOMLEFT", view.reyCoinPanel, "BOTTOMLEFT", 8, 43)
    view.reyCoinFeedback:SetPoint("BOTTOMRIGHT", view.reyCoinPanel, "BOTTOMRIGHT", -8, 43)
    view.reyCoinFeedback:SetHeight(16); view.reyCoinFeedback:SetJustifyH("LEFT")
    view.reyCoinScroll:ClearAllPoints()
    view.reyCoinScroll:SetPoint("TOPLEFT", view.reyCoinPanel, "TOPLEFT", 6, -29)
    view.reyCoinScroll:SetPoint("BOTTOMRIGHT", view.reyCoinPanel, "BOTTOMRIGHT", -6, 61)
    RaidManagement.AttachReyCoinAdd(view, RefreshReyCoinList)
    view.reyCoinPanel:SetScript("OnSizeChanged", function()
        local width = math.max(40, (view.reyCoinPanel:GetWidth() - 64) / 2)
        view.reyCoinInput:SetWidth(width); view.reyCoinItem:SetWidth(width)
        RenderReyCoinRows()
    end)
    view.reyCoinToggle = Raider.UI.ComponentsAPI.CreateButton(page, nil, "", 18, 18)
    Raider.UI.ComponentsAPI.SetClassicButtonCompact(view.reyCoinToggle, true)
    page.reyCoinToggle = view.reyCoinToggle
    view.reyCoinToggle:SetWidth(18); view.reyCoinToggle:SetHeight(18)
    view.reyCoinToggle:SetPoint("RIGHT", view.lmConfigToggle, "LEFT", -4, 0)
    view.reyCoinToggle.icon = Raider.UI.ComponentsAPI.CreateTexture(view.reyCoinToggle, nil, "ARTWORK")
    view.reyCoinToggle.icon:SetPoint("CENTER", view.reyCoinToggle, "CENTER", 0, 0)
    view.reyCoinToggle.icon:SetWidth(12); view.reyCoinToggle.icon:SetHeight(12)
    view.reyCoinToggle.icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
    Raider.UI.ComponentsAPI.AttachGoldHoverBorder(view.reyCoinToggle, 0.38, 0.38, 0.38, 0.95)
    view.reyCoinToggle:SetScript("OnClick", function()
        if view.reyCoinPanel:IsShown() then view.reyCoinPanel:Hide(); return end
        if view.lmConfigPanel:IsShown() then view.lmConfigToggle:Click() end
        RefreshReyCoinList()
        view.reyCoinPanel:Show()
    end)
    view.reyCoinToggle:Hide()
    view.minimizedLabel = Raider.UI.ComponentsAPI.CreateLabel(page, nil, "OVERLAY", "GameFontNormalSmall")
    view.minimizedLabel:SetTextColor(unpack(Raider.UI.ComponentsAPI.Theme.colors.goldText))
    view.minimizedLabel:SetText("LM Mode"); view.minimizedLabel:SetJustifyH("LEFT"); view.minimizedLabel:Hide()
    view.info = Raider.UI.ComponentsAPI.CreateLabel(page, nil, "OVERLAY", "GameFontDisableSmall")
    view.info:SetPoint("TOPRIGHT", page, "TOPRIGHT", -6, -15); view.info:SetText(""); view.info:Hide()

    view.searchLabel = Raider.UI.ComponentsAPI.CreateLabel(page, nil, "OVERLAY", "GameFontNormalSmall")
    view.searchLabel:SetPoint("TOPRIGHT", page, "TOPRIGHT", -192, -82); view.searchLabel:SetText(""); view.searchLabel:Hide()
    view.searchBox = Raider.UI.ComponentsAPI.CreateFramedEditBox(page, "BootyRaiderRaidSearch", 178)
    view.searchBox:SetPoint("TOPRIGHT", page, "TOPRIGHT", -4, -76); view.searchBox:Hide()
    Raider.UI.ComponentsAPI.AttachPlaceholder(view.searchBox,"Search...")
    view.refreshButton = Raider.UI.ComponentsAPI.CreateIconButton(page, nil, "Interface\\Buttons\\UI-RotationRight-Button-Up", 24)
    view.refreshButton:SetPoint("LEFT", view.searchBox, "RIGHT", 4, 0); view.refreshButton:Hide()
    Raider.UI.ComponentsAPI.AttachTooltip(view.refreshButton, "Refresh raid data", "Refresh the raid roster now. Disabled while Live tracking is enabled in Settings.")
    view.filterLabel = Raider.UI.ComponentsAPI.CreateLabel(page, nil, "OVERLAY", "GameFontNormalSmall")
    view.filterLabel:SetPoint("TOPLEFT", page, "TOPLEFT", 6, -82); view.filterLabel:SetText(""); view.filterLabel:Hide()
    view.filterToolbar = Raider.UI.ComponentsAPI.CreateToolbarSurface(page, false, true); page.filterToolbar = view.filterToolbar; view.filterToolbar:Hide()
    -- Standalone pages already reach the same inner rails as their tab strip.
    local filterOutset = page.bootyStandalone and 0 or 4
    view.filterToolbar.bootyBorderOutsetLeft=filterOutset;view.filterToolbar.bootyBorderOutsetRight=filterOutset
    Raider.UI.ComponentsAPI.SetSurfaceHorizontalBorders(view.filterToolbar,false,true)

    local function CreateFilterButton(text, x)
        local button = Raider.UI.ComponentsAPI.CreateDropdownButton(page, nil, text, 84)
        button:SetPoint("TOPLEFT", page, "TOPLEFT", x, -76)
        button:Hide()
        return button
    end
    view.classButton = CreateFilterButton("Class", 50)
    view.rankButton = CreateFilterButton("Rank", 142)
    view.classPanel = Raider.UI.ComponentsAPI.CreateDropdownPanel(page, view.classButton, 130, 80, 25)
    view.rankPanel = Raider.UI.ComponentsAPI.CreateDropdownPanel(page, view.rankButton, 130, 80, 25)
    view.dismiss = view.classPanel.dismiss
    view.classPanel:SetFrameLevel(page:GetFrameLevel() + 30); view.rankPanel:SetFrameLevel(page:GetFrameLevel() + 30)
    view.classButton:SetFrameLevel(page:GetFrameLevel() + 31); view.rankButton:SetFrameLevel(page:GetFrameLevel() + 31)

    view.unavailable = Raider.UI.ComponentsAPI.CreateLabel(page, nil, "OVERLAY", "GameFontHighlight")
    view.unavailable:SetPoint("CENTER", page, "CENTER", 0, 12)
    view.unavailable:SetText("You must be in a raid to scan the raid roster.")
    view.status = Raider.UI.ComponentsAPI.CreateLabel(page, nil, "OVERLAY", "GameFontHighlightSmall")
    view.status:SetPoint("TOPLEFT", page, "TOPLEFT", 6, -48); view.status:SetWidth(245); view.status:SetJustifyH("LEFT")

    page.leaderModeButton = Raider.UI.ComponentsAPI.CreateButton(page, nil, "RL Mode", 118, 22)
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(page.leaderModeButton, "raid_tools")
    page.leaderModeButton:SetPoint("TOPRIGHT", view.modeButton, "BOTTOMRIGHT", 0, -8)
    page.leaderModeButton:Disable(); page.leaderModeButton:Hide()
    Raider.UI.ComponentsAPI.AttachTooltip(page.leaderModeButton, "Raid Leader Mode", "Reserved for a future raid-leader workspace.")
    page.resetFiltersButton = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Reset Filters", 104, 22)
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(page.resetFiltersButton, "reset")
    Raider.UI.ComponentsAPI.SizeClassicButton(page.resetFiltersButton, 104, 22, 1)
    page.resetFiltersButton:SetPoint("TOPLEFT", page, "TOPLEFT", 242, -76); page.resetFiltersButton:Hide()
    Raider.UI.ComponentsAPI.RegisterSkinCallback(function(skin)
        if skin == "classic" then view.classicToolbar:Show()
        else view.classicToolbar:Hide(); view.classicSummary:Hide(); view.classicRaidName:Hide(); view.classicMeta:Hide(); view.classicSaved:Hide(); view.classicIssues:Hide(); view.title:Show() end
    end)
    return view
end

function RaidManagement.CreateActionControls(page)
    local controls = {}
    controls.readyCheck = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Ready Check", 118, 22)
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.readyCheck, "check", 13, 7, 2)
    controls.readyCheck:SetScript("OnClick", function()
        if page.isTestRaid and page.isTestRaid() then return end
        if Raider.Services.Raid.ReadyCheck then Raider.Services.Raid.ReadyCheck() end
    end)
    controls.readyCheck:Hide()
    controls.raidLog = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Raid Log", 118, 22)
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.raidLog, "rules", 13, 7, 2)
    controls.raidLog:SetScript("OnClick", function() if page.OpenRaidLog then page.OpenRaidLog() end end)
    controls.raidLog:Hide()
    controls.raidSync = Raider.UI.ComponentsAPI.CreateButton(page,nil,"Sync",78,22)
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.raidSync,"refresh",13,7,2)
    controls.raidSync:SetScript("OnClick",function() if page.OpenRaidSync then page.OpenRaidSync() end end)
    controls.raidSync:Hide();page.raidSyncButton=controls.raidSync
    controls.raidInfo = Raider.UI.ComponentsAPI.CreateIconButton(page, nil, "Interface\\AddOns\\BootyLib\\Assets\\Skins\\Classic\\Icons\\info.tga", 26, 6, Raider.UI.ComponentsAPI.Theme.colors.goldIcon)
    Raider.UI.ComponentsAPI.ApplyDropdownChoiceSurface(controls.raidInfo)
    Raider.UI.ComponentsAPI.AttachGoldHoverBorder(controls.raidInfo, 0.35, 0.35, 0.35, 1)
    Raider.UI.ComponentsAPI.AttachTooltip(controls.raidInfo, "Raid Info", "Your saved instances, raid IDs and time until reset.")
    controls.raidInfo:SetScript("OnClick", function() if Raider.Modules.RaidInfo then Raider.Modules.RaidInfo.Toggle(this) end end)
    controls.raidInfo:Hide(); page.raidInfoButton = controls.raidInfo
    page.convertRaidButton = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Convert to Raid", 112, 24)
    page.convertRaidButton:SetPoint("RIGHT", controls.raidSync, "LEFT", -6, 0)
    Raider.UI.ComponentsAPI.AttachTooltip(page.convertRaidButton, "Convert to Raid", "The party leader can convert the current party to a raid.")
    page.convertRaidButton:SetScript("OnClick", function()
        local ok, failure = Raider.Services.Raid.ConvertPartyToRaid()
        if not ok and Raider.Runtime then Raider.Runtime.Print(failure) end
    end)
    controls.scan = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Scan Raid", 140, 24)
    controls.scan:SetPoint("CENTER", page, "CENTER", 0, 12); controls.scan:Hide()
    controls.loadRaid = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Load", 78, 24); controls.loadRaid:Hide(); Raider.UI.ComponentsAPI.SetButtonEnabled(controls.loadRaid, false)
    Raider.UI.ComponentsAPI.AttachGoldHoverBorder(controls.scan, 0.35, 0.35, 0.35, 1)
    Raider.UI.ComponentsAPI.AttachTooltip(controls.scan, "New Raid", "Create a new raid session with a unique ID and scan the current raid roster.")
    Raider.UI.ComponentsAPI.AttachTooltip(controls.loadRaid, "Load Raid", "Load the selected saved raid snapshot.", true)
    controls.testRaid = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Test Raid", 88, 24); controls.testRaid:Hide()
    Raider.UI.ComponentsAPI.AttachTooltip(controls.testRaid, "Test Raid", "Open a transient 40-player raid sandbox. Test data is never saved.")
    controls.historyTitle = Raider.UI.ComponentsAPI.CreateLabel(page, nil, "OVERLAY", "GameFontNormal"); controls.historyTitle:SetText("Saved raids"); controls.historyTitle:Hide()
    Raider.UI.ComponentsAPI.SetHeadingIcon(controls.historyTitle,"archive")
    controls.historyScroll = Raider.UI.ComponentsAPI.CreateScrollFrame("BootyRaiderRaidHistoryScroll", page, "UIPanelScrollFrameTemplate")
    Raider.UI.ComponentsAPI.RegisterSkinnedScrollBar(getglobal("BootyRaiderRaidHistoryScrollScrollBar"))
    controls.historyCanvas = Raider.UI.ComponentsAPI.CreateContainer(nil, controls.historyScroll)
    controls.historyCanvas:SetWidth(300); controls.historyCanvas:SetHeight(1)
    controls.historyScroll:SetScrollChild(controls.historyCanvas); controls.historyScroll:Hide()
    -- Native range callbacks can arrive after layout; the measured range owns visibility.
    controls.historyScroll:SetScript("OnScrollRangeChanged",function()
        local bar=getglobal("BootyRaiderRaidHistoryScrollScrollBar")
        Raider.UI.ComponentsAPI.ApplyScrollRange(this,bar,this.bootyHistoryMaximum or 0)
        if not this:IsShown() then Raider.UI.ComponentsAPI.SetScrollBarVisible(bar,false) end
    end)
    controls.historyScroll:EnableMouseWheel(true)
    controls.historyScroll:SetScript("OnMouseWheel", function()
        local maximum = math.max(0, controls.historyCanvas:GetHeight() - this:GetHeight())
        local value = math.max(0, math.min(maximum, this:GetVerticalScroll() - arg1 * 32))
        local bar = getglobal("BootyRaiderRaidHistoryScrollScrollBar")
        if bar then bar:SetValue(value) else this:SetVerticalScroll(value) end
    end)
    controls.historyButtons = {}
    controls.historyDeleteButtons = {}
    controls.historyLoadButtons = {}
    controls.historyEditButtons = {}
    controls.historyLogButtons = {}
    controls.historyHeaders = {}
    for index, text in ipairs({"#", "Raid ID", "Raid", "Duration", "Created At", "Modified At", "Storage", "Last changed by", "Status"}) do controls.historyHeaders[index] = Raider.UI.ComponentsAPI.CreateColumnLabel(page, text, "gold"); controls.historyHeaders[index]:Hide() end
    local historyIndex
    for historyIndex = 1, 10 do
        local button = Raider.UI.ComponentsAPI.CreateSelectionButton(controls.historyCanvas, nil, "", 380, 26); button.historyIndex = historyIndex; button:Hide()
        Raider.UI.ComponentsAPI.SetButtonLabelInsets(button, 8, 126)
        button.number = Raider.UI.ComponentsAPI.CreateLabel(button, nil, "OVERLAY", "GameFontHighlightSmall")
        button.savedAt = Raider.UI.ComponentsAPI.CreateLabel(button, nil, "OVERLAY", "GameFontHighlightSmall")
        button.createdAt = Raider.UI.ComponentsAPI.CreateLabel(button, nil, "OVERLAY", "GameFontHighlightSmall")
        button.duration = Raider.UI.ComponentsAPI.CreateLabel(button, nil, "OVERLAY", "GameFontHighlightSmall")
        button.raidName = Raider.UI.ComponentsAPI.CreateLabel(button, nil, "OVERLAY", "GameFontHighlightSmall")
        button.savedAt:SetPoint("RIGHT", button, "RIGHT", -8, 0); button.savedAt:SetWidth(112); button.savedAt:SetJustifyH("RIGHT"); button.savedAt:SetTextColor(0.78, 0.78, 0.72)
        controls.historyButtons[historyIndex] = button
        local deleteButton = Raider.UI.ComponentsAPI.CreateGoldToolbarButton(controls.historyCanvas, "trash")
        deleteButton.historyIndex = historyIndex; deleteButton:Hide()
        Raider.UI.ComponentsAPI.AttachTooltip(deleteButton, "Delete saved raid", "Permanently remove this raid snapshot from saved history.")
        controls.historyDeleteButtons[historyIndex] = deleteButton
        local load = Raider.UI.ComponentsAPI.CreateGoldToolbarButton(controls.historyCanvas, "start")
        load.historyIndex = historyIndex; load:Hide()
        Raider.UI.ComponentsAPI.AttachTooltip(load, "Load raid", "Open this saved raid snapshot.")
        controls.historyLoadButtons[historyIndex] = load
        local edit = Raider.UI.ComponentsAPI.CreateGoldToolbarButton(controls.historyCanvas, "fix")
        edit.historyIndex = historyIndex; edit:Hide()
        Raider.UI.ComponentsAPI.AttachTooltip(edit, "Edit raid", "Change this saved raid's ID, name and raid type.")
        controls.historyEditButtons[historyIndex] = edit
        local log = Raider.UI.ComponentsAPI.CreateGoldToolbarButton(controls.historyCanvas, "rules")
        log.historyIndex = historyIndex; log:Hide()
        Raider.UI.ComponentsAPI.AttachTooltip(log, "Raid Log", "View officer changes made to this raid.")
        controls.historyLogButtons[historyIndex] = log
    end
    controls.historyEmpty = Raider.UI.ComponentsAPI.CreateLabel(page, nil, "OVERLAY", "GameFontDisable"); controls.historyEmpty:SetText("No raids to load"); controls.historyEmpty:Hide()
    controls.addStatistics = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Add to Raid Statistics", 132, 22); controls.addStatistics:Hide()
    Raider.UI.ComponentsAPI.SetClassicButtonVariant(controls.addStatistics, "red")
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.addStatistics, "raid_stats")
    controls.addStatistics.bootyClassicPersistentRed = true
    Raider.UI.ComponentsAPI.SetClassicButtonGold(controls.addStatistics, true)
    Raider.UI.ComponentsAPI.AttachTooltip(controls.addStatistics, "Add to Raid Statistics", "Save this session and add its compact result to Raid Statistics.")
    controls.export = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Save Raid", 88, 22)
    Raider.UI.ComponentsAPI.SetClassicButtonVariant(controls.export, "red")
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.export, "save")
    controls.export.bootyClassicPersistentRed = true
    Raider.UI.ComponentsAPI.SetClassicButtonGold(controls.export, true)
    controls.export:SetPoint("TOPRIGHT", page, "TOPRIGHT", -110, -42); controls.export:Hide()
    Raider.UI.ComponentsAPI.AttachTooltip(controls.export, "Save Raid", "Save this raid snapshot.")
    controls.quit = Raider.UI.ComponentsAPI.CreateButton(page, nil, "End & Save", 110, 22); controls.quit:Hide()
    Raider.UI.ComponentsAPI.SetClassicButtonVariant(controls.quit, "red")
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.quit, "quit")
    Raider.UI.ComponentsAPI.SetClassicButtonGold(controls.quit, true)
    Raider.UI.ComponentsAPI.AttachTooltip(controls.quit, "End & Save", "Save a snapshot and end the shared session for all officers.")
    controls.leave = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Leave Session", 120, 22); controls.leave:Hide()
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.leave, "quit")
    Raider.UI.ComponentsAPI.AttachTooltip(controls.leave, "Leave Session", "Leave on this character. Other officers can continue the raid.")
    page.leaveButton = controls.leave
    controls.session=Raider.UI.ComponentsAPI.CreateButton(page,nil,"Session",88,22);controls.session:Hide()
    controls.session.bootyClassicKeepNormalSurface=true
    controls.session.bootyHoverTextColor={1,0.82,0.28}
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.session,"list",13,7,0)
    Raider.UI.ComponentsAPI.AttachGoldHoverBorder(controls.session,0.35,0.35,0.35,1)
    page.sessionButton=controls.session
    controls.raidLeaderTools = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Raid Leader Tools", 118, 22); controls.raidLeaderTools:Hide()
    controls.raidLeaderTools.bootyClassicKeepNormalSurface = true
    controls.raidLeaderTools.bootyHoverTextColor = {1, 0.82, 0.28}
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.raidLeaderTools, "raid_tools", 13, 7, 2)
    Raider.UI.ComponentsAPI.SetClassicButtonLabelOffset(controls.raidLeaderTools, 2)
    controls.lootMasterTools = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Loot Master Tools", 118, 22); controls.lootMasterTools:Hide()
    controls.lootMasterTools.bootyClassicKeepNormalSurface = true
    controls.lootMasterTools.bootyHoverTextColor = {1, 0.82, 0.28}
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.lootMasterTools, "loot_tools", 13, 7, 2)
    Raider.UI.ComponentsAPI.SetClassicButtonLabelOffset(controls.lootMasterTools, 2)
    Raider.UI.ComponentsAPI.AttachGoldHoverBorder(controls.raidLeaderTools, 0.35, 0.35, 0.35, 1)
    Raider.UI.ComponentsAPI.AttachGoldHoverBorder(controls.lootMasterTools, 0.35, 0.35, 0.35, 1)
    controls.reycoin = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Reycoin list", 100, 22)
    controls.reycoin:Hide()
    controls.reycoin:SetScript("OnClick", function() page.lootMasterController.OpenSoloReyCoin() end)
    controls.newRoll = Raider.UI.ComponentsAPI.CreateButton(page, nil, "New Roll", 90, 22)
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.newRoll,"dice")
    controls.newRoll:Hide()
    controls.newRoll:SetScript("OnClick",function()
        if Raider.Modules.MasterLootWindow then Raider.Modules.MasterLootWindow.OpenNewRollDialog() end
    end)
    controls.lootRules = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Set Loot Rules", 102, 22)
    controls.lootRules.bootyClassicReserveIconSpace = true
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.lootRules, "rules")
    controls.lootRules:SetPoint("TOPRIGHT", page, "TOPRIGHT", -326, -42); controls.lootRules:Hide()
    controls.sendLootRules = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Send Loot Rules", 112, 22)
    controls.sendLootRules.bootyClassicReserveIconSpace = true
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.sendLootRules, "rules")
    controls.sendLootRules:Hide()
    controls.import = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Import SR", 82, 22)
    controls.import.bootyClassicReserveIconSpace = true
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.import, "import")
    controls.import:SetPoint("TOPRIGHT", page, "TOPRIGHT", -236, -42); controls.import:Hide()
    controls.shareSr = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Share SR Link", 92, 22); controls.shareSr:Hide()
    controls.shareSr.bootyClassicReserveIconSpace = true
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.shareSr, "link")
    Raider.UI.ComponentsAPI.AttachTooltip(controls.shareSr, "Share SR Link", "Send the saved Soft Reserve URL to the raid as a Raid Warning.")
    controls.resetLoot = Raider.UI.ComponentsAPI.CreateButton(page, "BootyRaiderRaidResetLootButton", "Reset loot", 82, 22)
    controls.resetLoot.bootyClassicReserveIconSpace = true
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.resetLoot, "reset")
    controls.resetLoot:SetPoint("TOPRIGHT", page, "TOPRIGHT", -326, -42); controls.resetLoot:Hide()
    controls.resetLoot:SetScript("OnClick", function() RaidManagement.resetLootDialog:Open("Reset all recorded raid loot?", StaticPopupDialogs.BOOTY_RAIDER_RESET_LOOT.OnAccept) end)
    controls.live = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Record raid events", 118, 22)
    controls.live:SetPoint("TOPRIGHT", page, "TOPRIGHT", -416, -42); controls.live:Hide()
    return controls
end

function RaidManagement.RegisterResetLootDialog(options)
    RaidManagement.resetLootDialog = Raider.UI.ComponentsAPI.Window.CreateProjectConfirmation("BootyRaiderResetLootDialog", "Reset Loot", "Reset Loot", "reset")
    StaticPopupDialogs["BOOTY_RAIDER_RESET_LOOT"] = {
        text = "Reset all recorded raid loot?", button1 = "Reset loot", button2 = "Cancel",
        OnAccept = function()
            local attendance = options.getAttendance()
            local ok,reason = Raider.Services.Raid.ResetRecordedLoot(attendance)
            if ok==false then Raider.Runtime.Print(reason or "Raid loot history could not be reset.");return end
            options.clearSelection(); options.refresh(); options.printMessage("Raid loot history reset.")
        end,
        timeout = 0, whileDead = 1, hideOnEscape = 1,
    }
end

local function OnRaidPageSizeChanged()
    if not this:IsVisible() then return end
    -- The standalone host sizes content and invokes OnResize as one layout.
    -- Native width/height notifications inside that batch must not render again.
    local owner=this
    while owner do
        if owner.bootyResizeInProgress then return end
        owner=owner:GetParent()
    end
    local currentWidth, currentHeight = Roster.GetPageSpan(this)
    if math.abs(currentWidth - (this.layoutWidth or 0)) <= 0.5 and math.abs(currentHeight - (this.layoutHeight or 0)) <= 0.5 then return end
    this.layoutWidth, this.layoutHeight = currentWidth, currentHeight
    this.resizeRefresh()
end

local function LootMasterOpacity(value)
    return math.max(0,math.min(100,tonumber(value) or 100))/100
end

local function ApplyLootMasterOpacity(controller,opacity)
    if controller.appliedOpacity==opacity then return end
    controller.appliedOpacity=opacity;controller.dashboard:SetAlpha(opacity)
end

local function OnLootMasterAlphaUpdate()
    this.elapsed = this.elapsed + arg1
    if this.elapsed < 0.08 then return end
    this.elapsed = 0
    local controller = this.lootMasterController
    local dashboard = controller.dashboard
    local cursorX, cursorY = GetCursorPosition()
    local uiScale = UIParent:GetEffectiveScale()
    cursorX = cursorX / uiScale; cursorY = cursorY / uiScale
    local inside = dashboard:GetLeft() and cursorX >= dashboard:GetLeft() and cursorX <= dashboard:GetRight() and cursorY >= dashboard:GetBottom() and cursorY <= dashboard:GetTop()
    local settings = controller.getSettings()
    local opacity
    if inside then opacity = settings.lootMasterOpacity else opacity = settings.outOfFocusOpacity end
    ApplyLootMasterOpacity(controller,LootMasterOpacity(opacity))
end

function RaidManagement.MountList(page, chrome, options)
    page.getSoftReserveData = options.getData
    page.getSoftReserveRules = options.getRules
    page.OpenSREditor = function(member)
        if not page.srEditor then page.srEditor = RaidManagement.CreateReserveEditor(page, options.getData, options.refresh) end
        page.srEditor:Open(member)
    end
    page.OpenSRReview = function()
        local attendance = options.getData()
        local review = attendance and attendance.softReserveImport and attendance.softReserveImport.customReview
        if table.getn(review or {}) == 0 then return false end
        if not page.srReview then page.srReview = RaidManagement.CreateReserveReview(page, options.getData, options.refresh) end
        return page.srReview:Open()
    end
    Roster.List.CreateFilterController({
        page = page, classButton = chrome.classButton, rankButton = chrome.rankButton,
        classPanel = chrome.classPanel, rankPanel = chrome.rankPanel, dismiss = chrome.dismiss,
        resetButton = page.resetFiltersButton, searchBox = chrome.searchBox,
        selectedClasses = options.selectedClasses, selectedRanks = options.selectedRanks,
        getFilterValues = options.getFilterValues, refresh = options.refresh, onReset = options.onReset,
    })
    Roster.List.CreateListHeaders(page, options.onSort)
    RaidManagement.CreateSoftReserveWarnings(page, options.clearUnmatchedSoftReserves, options.refresh, options.getData)
    RaidManagement.CreateSoftReserveFixDialog(page, options.applySoftReserveAssignments, options.refresh)
    local pendingSoftReserveRemoval = nil
    StaticPopupDialogs["BOOTY_RAIDER_REMOVE_MEMBER_SR"] = {
        text = "Remove the Soft Reserve assigned to %s?", button1 = "Remove SR", button2 = "Cancel",
        OnAccept = function()
            if pendingSoftReserveRemoval then
                local ok,reason=options.removeSoftReserve(pendingSoftReserveRemoval)
                if not ok then RaidManagement.ReportSoftReserveFailure(reason)
                else options.refresh() end
            end
            pendingSoftReserveRemoval = nil
        end,
        OnCancel = function() pendingSoftReserveRemoval = nil end,
        timeout = 0, whileDead = 1, hideOnEscape = 1,
    }
    local removeSRDialog = Raider.UI.ComponentsAPI.Window.CreateProjectConfirmation("BootyRaiderRemoveMemberSR", "Remove Soft Reserve", "Remove SR", "fix")
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(removeSRDialog, page) end
    local controller = Roster.List.CreateListController({
        page = page, runMemberAction = options.runMemberAction, isSelected = options.isSelected,
        refresh = options.refresh, onSelect = options.onSelect, removeSoftReserve = function(memberName)
            pendingSoftReserveRemoval = memberName
            removeSRDialog:Open("Remove the Soft Reserve assigned to " .. memberName .. "?", StaticPopupDialogs.BOOTY_RAIDER_REMOVE_MEMBER_SR.OnAccept, StaticPopupDialogs.BOOTY_RAIDER_REMOVE_MEMBER_SR.OnCancel)
            return false
        end,
    })
    local rows, scrollFrame = Roster.List.CreateListViewport(page, options.rowCount or 25, controller)
    controller.onEditSoftReserve = function(row) if row.displayedMember then page.OpenSREditor(row.displayedMember) end end
    return { rows = rows, scrollFrame = scrollFrame }
end

function RaidManagement.AttachResizeHandler(page, refresh)
    page.layoutWidth, page.layoutHeight = Roster.GetPageSpan(page)
    page.resizeRefresh = refresh
    page:SetScript("OnUpdate", nil)
    page:SetScript("OnSizeChanged", OnRaidPageSizeChanged)
    Raider.UI.ComponentsAPI.RegisterSkinCallback(function() if page:IsVisible() then refresh() end end)
end

function RaidManagement.BeginRefresh(page, rows)
    page.groupFrame:Hide(); Raider.UI.ComponentsAPI.SetScrollBarVisible(page.groupScrollBar, false); page.viewButton:Hide()
    page.classicToolbar:Hide()
    if page.filterToolbar then page.filterToolbar:Hide() end
    page.classicSummary:Hide()
    page.lmConfigToggle:Hide()
    page.classicListButton:Hide(); page.classicGroupButton:Hide(); page.classicTwoButton:Hide(); page.classicFourButton:Hide()
    page.refreshControls.minimizedLabel:Hide()
    -- Warning visibility belongs to the final layout. A transient Hide here
    -- also closes the INFO/Fix windows owned by an otherwise unchanged card.
    page.listHeaderUI.online:Hide(); page.listHeaderUI.onlineButton:Hide()
    page.listHeaderUI.level:Hide(); page.listHeaderUI.levelButton:Hide()
    page.groupSelectMenu:Hide(); page.groupSelectDismiss:Hide()
    local index
    for index = 1, table.getn(rows) do
        rows[index].status:Hide(); rows[index].level:Hide(); rows[index].groupHit:Hide()
    end
end

function RaidManagement.SetRefreshControls(page, controls)
    page.refreshControls = controls
end

function RaidManagement.MountChrome(page, chrome, actions)
    RaidManagement.SetActions(page, page.viewButton, actions.raidLeaderTools, actions.lootMasterTools, actions.addStatistics, actions.export, actions.quit)
    Roster.List.SetListToolbar(page, {
        filterLabel = chrome.filterLabel,
        classButton = chrome.classButton,
        rankButton = chrome.rankButton,
        resetButton = page.resetFiltersButton,
        searchLabel = chrome.searchLabel,
        searchBox = chrome.searchBox,
        refreshButton = chrome.refreshButton,
        modeButton = chrome.modeButton,
        minimizeButton = chrome.minimizeButton,
    })
    RaidManagement.SetRefreshControls(page, {
        leaderMode = page.leaderModeButton,
        readyCheck = actions.readyCheck, raidInfo = actions.raidInfo, raidLog = actions.raidLog, raidSync = actions.raidSync,
        title = chrome.title,
        resetFilters = page.resetFiltersButton,
        unavailable = chrome.unavailable,
        status = chrome.status,
        scan = actions.scan,
        loadRaid = actions.loadRaid,
        testRaid = actions.testRaid,
        raidLeaderTools = actions.raidLeaderTools,
        lootMasterTools = actions.lootMasterTools,
        historyTitle = actions.historyTitle,
        historyButtons = actions.historyButtons,
        historyDeleteButtons = actions.historyDeleteButtons,
        historyLoadButtons = actions.historyLoadButtons,
        historyEditButtons = actions.historyEditButtons,
        historyLogButtons = actions.historyLogButtons,
        historyHeaders = actions.historyHeaders,
        historyScroll = actions.historyScroll, historyCanvas = actions.historyCanvas,
        historyEmpty = actions.historyEmpty,
        export = actions.export,
        addStatistics = actions.addStatistics,
        quit = actions.quit, leave = actions.leave, session = actions.session,
        lootRules = actions.lootRules,
        sendLootRules = actions.sendLootRules,
        reycoin = actions.reycoin,
        newRoll = actions.newRoll,
        import = actions.import,
        shareSr = actions.shareSr,
        resetLoot = actions.resetLoot,
        live = actions.live,
        searchLabel = chrome.searchLabel,
        searchBox = chrome.searchBox,
        refreshButton = chrome.refreshButton,
        filterLabel = chrome.filterLabel,
        classButton = chrome.classButton,
        rankButton = chrome.rankButton,
        classPanel = chrome.classPanel,
        rankPanel = chrome.rankPanel,
        mode = chrome.modeButton,
        minimize = chrome.minimizeButton,
        minimizedLabel = chrome.minimizedLabel,
    })
end

function RaidManagement.MountGroupView(page, options)
    page.isTestRaid = options.isTestRaid
    page.moveMemberToSlot = options.moveMemberToSlot
    Roster.Groups.CreateGroupSelector(page, options.getGroupCounts, options.moveMemberToGroup, options.refresh)
    Roster.Groups.CreateGroupViewport(page)
    Roster.Groups.CreateDragGhost(page)
    Roster.Groups.CreateMemberMenu(page, function(member, action)
        if options.runMemberAction(member, action) then options.refresh() end
    end, options.isPlayerIgnored)
    Roster.Groups.CreateGroupGrid(page)
    Roster.Groups.SetGroupRenderer(page, {
        ensureDatabase = options.ensureDatabase,
        getLootMasterInfo = options.getLootMasterInfo,
        getRaidMemberCount = options.getRaidMemberCount,
        getRaidMemberInfo = options.getRaidMemberInfo,
    })
    page.refreshGroupView = function() Roster.Groups.RefreshGroupView(page) end
    RaidManagement.AttachViewToggle(page, options.onViewChanged)
end

function RaidManagement.CreateRenderer(options)
    return options
end

function RaidManagement.ClearSessionHeader(page)
    RaidManagement.ResetIssueAttention(page)
    page.classicRaidName:Hide(); page.classicRaidName.bootyRaidName = nil; page.classicMeta:Hide(); page.classicMeta.bootyRaidId = nil; page.classicSaved:Hide(); page.classicIssues:Hide(); page.classicSummary:Hide()
    page.refreshControls.title:SetText("Raid"); if BootyRaiderDB and BootyRaiderDB.raidHideSectionHeader then page.refreshControls.title:Hide() else page.refreshControls.title:Show() end
end

function RaidManagement.ApplySectionHeaderVisibility(page, raidId, lootMasterMode)
    if lootMasterMode then return end
    page.refreshControls.title:SetText("Raid")
    if BootyRaiderDB.raidHideSectionHeader then page.refreshControls.title:Hide() else page.refreshControls.title:Show() end
end

function RaidManagement.GetToolToolbarOffset(pageWidth, raidView)
    return tonumber(pageWidth) < (raidView == "groups" and 604 or 464) and 30 or 0
end

function RaidManagement.RefreshPage(renderer)
    local page, rows = renderer.page, renderer.rows
    renderer.countRefresh()
    RaidManagement.BeginRefresh(page, rows)
    page.refreshControls.refreshButton:SetInactive(BootyRaiderDB.raidLiveTrackingEnabled)
    local pageWidth, pageHeight = Roster.GetPageSpan(page)
    -- A late anchored size notification must recognize the host's completed layout.
    page.layoutWidth, page.layoutHeight = pageWidth, pageHeight
    page.classicActionOffset = 0
    page.classicActionScale = 1
    -- The normal metadata row already has nine pixels of top padding. The
    -- added section consumes18px of text plus8px above and below it.
    page.classicSectionOffset = Raider.UI.ComponentsAPI.IsClassicSkin() and not BootyRaiderDB.raidHideSectionHeader and 25 or 0
    page.classicToolbarOffset = Raider.UI.ComponentsAPI.IsClassicSkin() and RaidManagement.GetToolToolbarOffset(pageWidth, page.raidView) or 0
    local lootMasterMode = renderer.isLootMasterMode()
    if page.raidInfoButton then
        if lootMasterMode then page.raidInfoButton:Hide() else
            page.raidInfoButton:ClearAllPoints(); page.raidInfoButton:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -9 - page.classicSectionOffset); page.raidInfoButton:Show()
        end
    end
    RaidManagement.UpdateConvertRaidButton(page, lootMasterMode)
    local attendance = renderer.getData()
    local issues
    local importInfo = attendance and attendance.softReserveImport
    local raidId = attendance and (attendance.snapshotId or (importInfo and importInfo.id))
    if attendance and raidId and renderer.isScanReady() then
        local savedText = attendance.lastSavedAt and ("Last save: "..date("%Y-%m-%d %H:%M", attendance.lastSavedAt)) or "Not saved yet"
        if Raider.UI.ComponentsAPI.IsClassicSkin() and not lootMasterMode then
            local issueCount = 0
            issues = Raider.Services.Raid.GetSoftReserveIssues(attendance, page.getSoftReserveRules and page.getSoftReserveRules())
            if table.getn(issues.unmatchedNames) > 0 then issueCount = issueCount + 1 end
            if table.getn(issues.missingNames) > 0 then issueCount = issueCount + 1 end
            if table.getn(issues.invalidNames) > 0 then issueCount = issueCount + 1 end
            page.classicRaidName.bootyRaidName = attendance.raidName or "Unknown zone"; page.classicRaidName:SetText(page.classicRaidName.bootyRaidName); page.classicRaidName:Show()
            page.classicMeta.bootyRaidId = tostring(raidId); page.classicMeta:SetText("|  " .. page.classicMeta.bootyRaidId); page.classicMeta:Show()
            page.classicSaved.bootyRaidSavedText = savedText; page.classicSaved:SetText(savedText); page.classicSaved:Show()
            RaidManagement.UpdateIssueAttention(page.classicIssues, issues)
            if issueCount > 0 then page.classicIssues.bootyRaidIssuesText = issueCount .. " issues"; page.classicIssues:SetText(page.classicIssues.bootyRaidIssuesText); page.classicIssues:Show() else page.classicIssues:Hide() end
            RestoreHeaderFont(page.classicRaidName); RestoreHeaderFont(page.classicMeta)
            local titleWidth = math.max(48, page.classicRaidName:GetStringWidth() + 4)
            local metaWidth = math.max(42, page.classicMeta:GetStringWidth() + 4)
            page.classicRaidName:SetWidth(titleWidth); page.classicMeta:SetWidth(metaWidth)
            page.classicActionOffset = 0
        else
            page.refreshControls.title:Show(); page.classicRaidName:Hide(); page.classicMeta:Hide(); page.classicSaved:Hide(); page.classicIssues:Hide()
            page.refreshControls.title:SetText(attendance.raidName or "Raid")
        end
    else
        page.refreshControls.title:Show(); page.classicRaidName:Hide(); page.classicMeta:Hide(); page.classicSaved:Hide(); page.classicIssues:Hide()
        page.refreshControls.title:SetText("Raid")
    end
    if lootMasterMode then
        page.classicRaidName:Hide(); page.classicMeta:Hide()
        page.classicSaved:Hide(); page.classicIssues:Hide()
        page.refreshControls.title:SetText("Loot Master Mode")
        if renderer.isLootMasterMinimized() then page.refreshControls.title:Hide() else page.refreshControls.title:Show() end
    end
    RaidManagement.ApplySectionHeaderVisibility(page, raidId, lootMasterMode)
    page.classicSummary:Hide()
    if lootMasterMode and renderer.isLootMasterMinimized() then
        RaidManagement.ShowMinimizedLootMasterState(page, rows)
        return
    end
    if not renderer.isInRaid() and not renderer.isHistoricalLoaded() and not Raider.Services.RaidRes.HasSession(attendance) then
        RaidManagement.ClearSessionHeader(page)
        renderer.setScanReady(false)
        RaidManagement.ShowNoRaidState(page, rows)
        return
    end
    renderer.unavailable:Hide()
    if not renderer.isScanReady() then
        RaidManagement.ClearSessionHeader(page)
        RaidManagement.ShowScanRequiredState(page, rows)
        return
    end
    RaidManagement.ShowReadyState(page, lootMasterMode)
    local query = string.lower(renderer.searchBox:GetText() or "")
    Roster.List.PrepareListMembers(page, renderer.visibleMembers, attendance, query, renderer.selectedClasses, renderer.selectedRanks, renderer.getSelectedName())
    RaidManagement.UpdateViewSelector(page, lootMasterMode)
    if not lootMasterMode and page.raidView == "groups" then
        RaidManagement.ShowGroupView(page, rows, issues)
        return
    end
    RaidManagement.RefreshListView(page, rows, renderer.visibleMembers, renderer.getSelectedName(), renderer.getSortKey(), lootMasterMode, renderer.getSettings(), issues)
end

function RaidManagement.ShowMinimizedLootMasterState(page, rows)
    RaidManagement.HideSoftReserveWarnings(page)
    if page.toolDropdowns then for _, panel in pairs(page.toolDropdowns) do panel:Hide() end end
    local controls = page.refreshControls
    controls.leaderMode:Hide(); controls.resetFilters:Hide()
    controls.unavailable:Hide(); controls.status:Hide(); controls.scan:Hide(); controls.testRaid:Hide(); controls.raidLeaderTools:Hide(); controls.lootMasterTools:Hide(); controls.addStatistics:Hide(); controls.export:Hide(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Hide(); controls.lootRules:Hide(); controls.sendLootRules:Hide(); controls.import:Hide(); controls.shareSr:Hide(); controls.resetLoot:Hide(); controls.live:Hide()
    controls.searchLabel:Hide(); controls.searchBox:Hide(); controls.refreshButton:Hide(); controls.filterLabel:Hide(); controls.classButton:Hide(); controls.rankButton:Hide(); controls.classPanel:Hide(); controls.rankPanel:Hide()
    RaidManagement.HideRaidHistoryControls(controls)
    Roster.List.HideListTable(page, rows)
    controls.minimizedLabel:ClearAllPoints(); controls.minimizedLabel:SetPoint("LEFT", page, "LEFT", 5, 0); controls.minimizedLabel:SetWidth(68); controls.minimizedLabel:Show()
    controls.mode:ClearAllPoints(); controls.mode:SetPoint("RIGHT", page, "RIGHT", -5, 0); controls.mode:SetWidth(18); controls.mode:SetHeight(18); Raider.UI.ComponentsAPI.SetWindowButtonAction(controls.mode, "close"); controls.mode:Show()
    controls.minimize:ClearAllPoints(); controls.minimize:SetPoint("RIGHT", controls.mode, "LEFT", -4, 0); controls.minimize:SetWidth(18); controls.minimize:SetHeight(18); Raider.UI.ComponentsAPI.SetWindowButtonAction(controls.minimize, "maximize"); controls.minimize:Show()
    page.lmConfigToggle:ClearAllPoints(); page.lmConfigToggle:SetPoint("RIGHT", controls.minimize, "LEFT", -4, 0); page.lmConfigToggle:Show()
    page.reyCoinToggle:ClearAllPoints(); page.reyCoinToggle:SetPoint("RIGHT", page.lmConfigToggle, "LEFT", -4, 0); page.reyCoinToggle:Show()
end

function RaidManagement.ShowNoRaidState(page, rows)
    RaidManagement.HideSoftReserveWarnings(page)
    if page.toolDropdowns then for _, panel in pairs(page.toolDropdowns) do panel:Hide() end end
    local controls = page.refreshControls
    controls.leaderMode:Hide(); controls.resetFilters:Hide(); controls.mode:Hide(); controls.unavailable:Show()
    controls.unavailable:ClearAllPoints(); controls.unavailable:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -48); controls.unavailable:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -48); controls.unavailable:SetHeight(0); if controls.unavailable.SetWordWrap then controls.unavailable:SetWordWrap(true) end
    controls.raidLeaderTools:Hide(); controls.lootMasterTools:Hide(); controls.addStatistics:Hide(); controls.export:Hide(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Hide(); controls.lootRules:Hide(); controls.sendLootRules:Hide(); controls.import:Hide(); controls.shareSr:Hide(); controls.resetLoot:Hide(); controls.minimize:Hide(); controls.live:Hide()
    controls.searchLabel:Hide(); controls.searchBox:Hide(); controls.refreshButton:Hide(); controls.filterLabel:Hide(); controls.classButton:Hide(); controls.rankButton:Hide(); controls.classPanel:Hide(); controls.rankPanel:Hide()
    Roster.List.HideListTable(page, rows); controls.status:SetText(""); controls.unavailable:SetText("Start a new session, or load a saved raid. You can prepare a session before joining a raid.")
    RaidManagement.ShowRaidHistoryControls(page, controls, true)
end

function RaidManagement.ShowScanRequiredState(page, rows)
    RaidManagement.HideSoftReserveWarnings(page)
    if page.toolDropdowns then for _, panel in pairs(page.toolDropdowns) do panel:Hide() end end
    local controls = page.refreshControls
    controls.leaderMode:Hide(); controls.resetFilters:Hide(); controls.mode:Hide()
    controls.raidLeaderTools:Hide(); controls.lootMasterTools:Hide(); controls.addStatistics:Hide(); controls.export:Hide(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Hide(); controls.lootRules:Hide(); controls.sendLootRules:Hide(); controls.import:Hide(); controls.shareSr:Hide(); controls.resetLoot:Hide(); controls.minimize:Hide(); controls.live:Hide()
    controls.searchLabel:Hide(); controls.searchBox:Hide(); controls.refreshButton:Hide(); controls.filterLabel:Hide(); controls.classButton:Hide(); controls.rankButton:Hide()
    Roster.List.HideListTable(page, rows); controls.status:SetText("")
    RaidManagement.ShowRaidHistoryControls(page, controls, true)
end

function RaidManagement.ShowScanningState(page, rows)
    local controls = page.refreshControls
    page.groupFrame:Hide(); page.viewButton:Hide()
    controls.leaderMode:Hide(); controls.resetFilters:Hide(); controls.mode:Hide(); controls.raidLeaderTools:Hide(); controls.lootMasterTools:Hide(); controls.unavailable:Hide(); controls.status:Hide(); controls.scan:Hide()
    controls.addStatistics:Hide(); controls.export:Hide(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Hide(); controls.lootRules:Hide(); controls.sendLootRules:Hide(); controls.import:Hide(); controls.shareSr:Hide(); controls.resetLoot:Hide(); controls.minimize:Hide(); controls.live:Hide()
    controls.searchLabel:Hide(); controls.searchBox:Hide(); controls.refreshButton:Hide(); controls.filterLabel:Hide(); controls.classButton:Hide(); controls.rankButton:Hide(); controls.classPanel:Hide(); controls.rankPanel:Hide()
    RaidManagement.HideRaidHistoryControls(controls); Roster.List.HideListTable(page, rows)
    page.softReserveWarning:Hide(); page.missingSoftReserveWarning:Hide(); page.invalidSoftReserveWarning:Hide()
end

function RaidManagement.UpdateActionAvailability(page, testRaid)
    local controls = page.refreshControls
    Raider.UI.ComponentsAPI.SetButtonEnabled(controls.export, not testRaid)
    Raider.UI.ComponentsAPI.SetClassicButtonDisabled(controls.export, testRaid and true or false)
    controls.shareSr:Enable(); controls.import:Enable()
    if controls.newRoll then
        local rolls=Raider.Modules.MasterLootWindow
        Raider.UI.ComponentsAPI.SetButtonEnabled(controls.newRoll,not testRaid and rolls and rolls.CanStartManualRoll and rolls.CanStartManualRoll() or false)
    end
    if controls.readyCheck then
        Raider.UI.ComponentsAPI.SetButtonEnabled(controls.readyCheck, not testRaid and Raider.Services.Raid.CanReadyCheck and Raider.Services.Raid.CanReadyCheck() or false)
    end
    if controls.raidLog then Raider.UI.ComponentsAPI.SetButtonEnabled(controls.raidLog,not testRaid) end
    if controls.raidSync then
        local attendance=page.listRenderer and page.listRenderer.getData()
        local count=attendance and attendance.syncConflictCount or 0
        controls.raidSync:SetText("Sync")
        controls.raidSync:Hide()
        Raider.UI.ComponentsAPI.SetButtonEnabled(controls.raidSync,not testRaid)
    end
    if controls.live then
        local runtime=Raider.Runtime
        local historical=runtime and runtime.historicalLoaded
        controls.live:SetText(not historical and Raider.raidLiveTracking and "Pause recording" or "Record raid events")
        Raider.UI.ComponentsAPI.SetButtonEnabled(controls.live,not testRaid and runtime and runtime.IsInRaid() and not (runtime.GetAttendance() and runtime.GetAttendance().syncEnded))
    end
end

function RaidManagement.ShowReadyState(page, lootMasterMode)
    if lootMasterMode and page.toolDropdowns then for _, panel in pairs(page.toolDropdowns) do panel:Hide() end end
    local controls = page.refreshControls
    if Raider.UI.ComponentsAPI.IsClassicSkin() and not lootMasterMode then page.classicToolbar:Show() else page.classicToolbar:Hide() end
    page.classicSummary:Hide()
    controls.mode:Show(); controls.scan:Hide(); controls.live:Hide()
    controls.testRaid:Hide()
    RaidManagement.HideRaidHistoryControls(controls)
    controls.scan:ClearAllPoints(); controls.scan:SetPoint("TOPRIGHT", page, "TOPRIGHT", -4, -42); controls.scan:SetWidth(98); controls.scan:SetHeight(22); controls.scan:SetText("Scan again")
    if lootMasterMode then
        page.lmConfigToggle:Show()
        if page.lmConfigOpen then page.lmConfigPanel:Show() end
        controls.leaderMode:Hide(); controls.resetFilters:Hide(); controls.raidLeaderTools:Hide(); controls.lootMasterTools:Hide(); controls.addStatistics:Hide(); controls.export:Hide(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Hide(); controls.lootRules:Hide(); controls.sendLootRules:Hide(); controls.import:Hide(); controls.shareSr:Hide(); controls.scan:Hide(); controls.resetLoot:Hide(); controls.live:Hide()
        controls.mode:ClearAllPoints(); controls.mode:SetPoint("TOPRIGHT", page, "TOPRIGHT", -6, -8); controls.mode:SetWidth(18); controls.mode:SetHeight(18); Raider.UI.ComponentsAPI.SetWindowButtonAction(controls.mode, "close"); controls.mode:Show()
        controls.minimize:ClearAllPoints(); controls.minimize:SetPoint("RIGHT", controls.mode, "LEFT", -4, 0); controls.minimize:SetWidth(18); controls.minimize:SetHeight(18); controls.minimize:Show(); Raider.UI.ComponentsAPI.SetWindowButtonAction(controls.minimize, "minimize")
        controls.classButton:Hide(); controls.rankButton:Hide(); controls.classPanel:Hide(); controls.rankPanel:Hide()
    else
        controls.resetFilters:Show(); controls.raidLeaderTools:Show(); controls.lootMasterTools:Show(); controls.addStatistics:Hide(); controls.export:Show(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Show()
        controls.leaderMode:Hide(); controls.mode:Hide(); controls.lootRules:Hide(); controls.sendLootRules:Hide(); controls.import:Hide(); controls.shareSr:Hide(); controls.resetLoot:Hide()
        RaidManagement.UpdateActionAvailability(page, page.isTestRaid and page.isTestRaid())
        controls.live:Hide(); controls.scan:Hide(); controls.minimize:Hide()
        RaidManagement.UpdateToolSubmenu(page)
    end
end

function RaidManagement.UpdateViewSelector(page, lootMasterMode)
    if lootMasterMode then return end
    if Raider.UI.ComponentsAPI.IsClassicSkin() then
        page.viewButton:Hide()
        page.classicListButton:Show(); page.classicGroupButton:Show()
        if page.raidView == "groups" then page.classicTwoButton:Show(); page.classicFourButton:Show()
        else page.classicTwoButton:Hide(); page.classicFourButton:Hide() end
        Raider.UI.ComponentsAPI.SetClassicButtonSelected(page.classicListButton, page.raidView == "list")
        Raider.UI.ComponentsAPI.SetClassicButtonSelected(page.classicGroupButton, page.raidView == "groups")
        Raider.UI.ComponentsAPI.SetClassicButtonSelected(page.classicTwoButton, page.raidView == "groups" and tonumber(BootyRaiderDB.raidGroupColumns) == 2)
        Raider.UI.ComponentsAPI.SetClassicButtonSelected(page.classicFourButton, page.raidView == "groups" and tonumber(BootyRaiderDB.raidGroupColumns) == 4)
        RaidManagement.LayoutActions(page)
        return
    end
    page.classicListButton:Hide(); page.classicGroupButton:Hide(); page.classicTwoButton:Hide(); page.classicFourButton:Hide()
    page.viewButton:SetText(page.raidView == "groups" and "List View" or "Group View")
    page.viewButton:Show()
    RaidManagement.LayoutActions(page)
end

function RaidManagement.LayoutSoftReserveWarnings(page, lootMasterMode, side, issues)
    -- A full refresh shares its freshly computed issues with the header. Direct
    -- layout calls still resolve current data; no result is retained on the page.
    if not issues then
        local attendance = page.getSoftReserveData and page.getSoftReserveData() or nil
        issues = Raider.Services.Raid.GetSoftReserveIssues(attendance, page.getSoftReserveRules and page.getSoftReserveRules())
    end
    local unmatchedNames, missingNames, invalidNames = issues.unmatchedNames, issues.missingNames, issues.invalidNames
    local unmatchedCount = unmatchedNames and table.getn(unmatchedNames) or 0
    local missingCount = missingNames and table.getn(missingNames) or 0
    local invalidCount = table.getn(invalidNames)
    if page.softReserveWarning.lastDataCount == nil then page.softReserveWarning.lastDataCount = unmatchedCount
    elseif page.softReserveWarning.lastDataCount ~= unmatchedCount then page.softReserveWarning.lastDataCount = unmatchedCount; page.softReserveWarning.userDismissed = false end
    if page.missingSoftReserveWarning.lastDataCount == nil then page.missingSoftReserveWarning.lastDataCount = missingCount
    elseif page.missingSoftReserveWarning.lastDataCount ~= missingCount then page.missingSoftReserveWarning.lastDataCount = missingCount; page.missingSoftReserveWarning.userDismissed = false end
    if page.invalidSoftReserveWarning.lastDataCount == nil then page.invalidSoftReserveWarning.lastDataCount = invalidCount
    elseif page.invalidSoftReserveWarning.lastDataCount ~= invalidCount then page.invalidSoftReserveWarning.lastDataCount = invalidCount; page.invalidSoftReserveWarning.userDismissed = false end
    local showUnmatched = not lootMasterMode and unmatchedCount > 0 and not page.softReserveWarning.userDismissed
    local showMissing = not lootMasterMode and missingCount > 0 and not page.missingSoftReserveWarning.userDismissed
    local showInvalid = not lootMasterMode and invalidCount > 0 and not page.invalidSoftReserveWarning.userDismissed
    if not showUnmatched then page.softReserveWarning:Hide() end
    if not showMissing then page.missingSoftReserveWarning:Hide() end
    if not showInvalid then page.invalidSoftReserveWarning:Hide() end
    page.classicWarningBottom = 0
    local cards = {page.softReserveWarning, page.missingSoftReserveWarning, page.invalidSoftReserveWarning}
    for index = 1, 3 do
        local card = cards[index]
        card.text:Show(); card.info:Show(); card.fix:Show(); if card.ping then card.ping:Show() end
    end
    if not showUnmatched and not showMissing and not showInvalid then return 0, 0 end
    local visible = {showUnmatched, showMissing, showInvalid}
    local titles = {"Unassigned SR", "Missing SR", "Invalid SR"}
    local dockCount = 0
    for index = 1, 3 do
        local card = cards[index]
        card.docked = visible[index] and (card.userMinimized or (side and Roster.GetPageSpan(page) < 620 and not card.forceExpanded)) or false
        if card.docked then dockCount = dockCount + 1 end
        if card.classicHeader then
            if card.classicHeader.minimize then Raider.UI.ComponentsAPI.SetWindowButtonAction(card.classicHeader.minimize, card.docked and "maximize" or "minimize") end
            if card.classicHeader.divider then
                if card.docked then card.classicHeader.divider:Hide() else card.classicHeader.divider:Show() end
            end
        end
    end
    local dockIndex = 0
    for index = 1, 3 do
        local card = cards[index]
        if card.docked then
            local minimumContent = 339 -- minimum dashboard content without sidebar; dock width stays stable
            local width = math.max(1, math.min(minimumContent / 2, (Roster.GetPageSpan(page) - 4 - 2 * (dockCount - 1)) / dockCount))
            card:ClearAllPoints(); card:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", 2 + dockIndex * (width + 2), 2)
            card:SetWidth(width); card:SetHeight(30)
            card.text:Hide(); card.info:Hide(); card.fix:Hide(); if card.ping then card.ping:Hide() end
            if card.classicHeader then card.classicHeader:Show(); card.classicHeader.title:SetText(titles[index]); card.classicHeader.title:SetTextColor(1, 1, 1) end
            card:Show(); dockIndex = dockIndex + 1; visible[index] = false
        end
    end
    page.classicWarningBottom = dockCount > 0 and 34 or 0
    showUnmatched, showMissing, showInvalid = visible[1], visible[2], visible[3]
    if not showUnmatched and not showMissing and not showInvalid then return 0, page.classicWarningBottom end
    for index = 1, 3 do
        if cards[index].classicHeader and not cards[index].docked then cards[index].classicHeader.title:SetText("Warning"); cards[index].classicHeader.title:SetTextColor(1, 0.82, 0.28) end
    end
    if side then
        local pageWidth, pageHeight = Roster.GetPageSpan(page)
        local width = math.min(250, math.max(210, math.floor(pageWidth * 0.30)))
        local top = -100 - (page.classicSectionOffset or 0) - (page.classicActionOffset or 0) - (page.classicToolbarOffset or 0)
        local available = math.max(0, pageHeight + top - 8 - (page.classicWarningBottom or 0))
        local shownCount = (showUnmatched and 1 or 0) + (showMissing and 1 or 0) + (showInvalid and 1 or 0)
        local gap = shownCount > 1 and 8 or 0
        local cardHeight = math.min(115, math.max(1, math.floor((available - gap * (shownCount - 1)) / shownCount)))
        local unmatchedHeight, missingHeight, invalidHeight = showUnmatched and cardHeight or 0, showMissing and cardHeight or 0, showInvalid and cardHeight or 0
        if showUnmatched then
            local warning = page.softReserveWarning
            warning:ClearAllPoints(); warning:SetPoint("TOPRIGHT", page, "TOPRIGHT", -2, top); warning:SetWidth(width); warning:SetHeight(unmatchedHeight)
            warning.text:SetText("Unassigned SR in imported SR"); warning.details = "The following players have Soft Reserves but are not currently in the raid:\n\n" .. table.concat(unmatchedNames, "\n"); warning:Show()
            local compact = unmatchedHeight < 90
            warning.text:ClearAllPoints(); warning.text:SetPoint("TOPLEFT", warning, "TOPLEFT", 15, -36); warning.text:SetPoint("TOPRIGHT", warning, "TOPRIGHT", -15, -36); warning.text:SetJustifyH("LEFT")
            warning.fix:ClearAllPoints(); warning.fix:SetPoint("BOTTOMLEFT", warning, "BOTTOMLEFT", 12, compact and 6 or 10); warning.fix:SetWidth(math.floor((width - 31) / 2)); warning.fix:SetHeight(22)
            warning.info:ClearAllPoints(); warning.info:SetPoint("LEFT", warning.fix, "RIGHT", 7, 0); warning.info:SetWidth(math.floor((width - 31) / 2)); warning.info:SetHeight(22)
            top = top - unmatchedHeight - gap
        end
        if showMissing then
            local warning = page.missingSoftReserveWarning
            warning:ClearAllPoints(); warning:SetPoint("TOPRIGHT", page, "TOPRIGHT", -2, top); warning:SetWidth(width); warning:SetHeight(missingHeight)
            warning.text:SetText("Raid members without SR"); warning.details = "The following raid members do not have a Soft Reserve:\n\n" .. table.concat(missingNames, "\n"); warning:Show()
            local compact = missingHeight < 90
            warning.text:ClearAllPoints(); warning.text:SetPoint("TOPLEFT", warning, "TOPLEFT", 15, -36); warning.text:SetPoint("TOPRIGHT", warning, "TOPRIGHT", -15, -36); warning.text:SetJustifyH("LEFT")
            local actionWidth = math.floor((width - 38) / 3)
            warning.fix:ClearAllPoints(); warning.fix:SetPoint("BOTTOMLEFT", warning, "BOTTOMLEFT", 12, compact and 6 or 10); warning.fix:SetWidth(actionWidth); warning.fix:SetHeight(22)
            warning.info:ClearAllPoints(); warning.info:SetPoint("LEFT", warning.fix, "RIGHT", 7, 0); warning.info:SetWidth(actionWidth); warning.info:SetHeight(22)
            warning.ping:ClearAllPoints(); warning.ping:SetPoint("LEFT", warning.info, "RIGHT", 7, 0); warning.ping:SetWidth(actionWidth); warning.ping:SetHeight(22)
            top = top - missingHeight - gap
        end
        if showInvalid then
            local warning = page.invalidSoftReserveWarning
            warning:ClearAllPoints(); warning:SetPoint("TOPRIGHT", page, "TOPRIGHT", -2, top); warning:SetWidth(width); warning:SetHeight(invalidHeight)
            warning.text:SetText("SR without loot rights")
            warning.details = "The following raid members have Soft Reserves without the required loot rights:\n\n" .. table.concat(invalidNames, "\n")
            warning:Show()
            warning.text:ClearAllPoints(); warning.text:SetPoint("TOPLEFT", warning, "TOPLEFT", 15, -36); warning.text:SetPoint("TOPRIGHT", warning, "TOPRIGHT", -15, -36); warning.text:SetJustifyH("LEFT")
            local actionWidth = math.floor((width - 38) / 3)
            warning.fix:ClearAllPoints(); warning.fix:SetPoint("BOTTOMLEFT", warning, "BOTTOMLEFT", 12, 6); warning.fix:SetWidth(actionWidth); warning.fix:SetHeight(22)
            warning.info:ClearAllPoints(); warning.info:SetPoint("LEFT", warning.fix, "RIGHT", 7, 0); warning.info:SetWidth(actionWidth); warning.info:SetHeight(22)
            warning.ping:ClearAllPoints(); warning.ping:SetPoint("LEFT", warning.info, "RIGHT", 7, 0); warning.ping:SetWidth(actionWidth); warning.ping:SetHeight(22)
        end
        for index = 1, 3 do
            local card = cards[index]
            for _, button in ipairs({card.fix, card.info, card.ping}) do
                Raider.UI.ComponentsAPI.FitButtonLabel(button, math.max(1, button:GetWidth() - 28))
                Raider.UI.ComponentsAPI.SetButtonLabelInsets(button, 23, 5)
            end
        end
        return width, page.classicWarningBottom
    end
    return 0, page.classicWarningBottom
end

function RaidManagement.RestoreDefaultWarningLayout(page)
    local outside, missing = page.softReserveWarning, page.missingSoftReserveWarning
    outside.text:ClearAllPoints(); outside.text:SetPoint("LEFT", outside, "LEFT", 9, -5); outside.text:SetPoint("RIGHT", outside, "RIGHT", -84, -5); outside.text:SetJustifyH("CENTER")
    outside.fix:ClearAllPoints(); outside.fix:SetPoint("TOPRIGHT", outside, "TOPRIGHT", -8, -6); outside.fix:SetWidth(66); outside.fix:SetHeight(20)
    outside.info:ClearAllPoints(); outside.info:SetPoint("BOTTOMRIGHT", outside, "BOTTOMRIGHT", -8, 6); outside.info:SetWidth(66); outside.info:SetHeight(20)
    missing.text:ClearAllPoints(); missing.text:SetPoint("LEFT", missing, "LEFT", 9, -5); missing.text:SetPoint("RIGHT", missing, "RIGHT", -84, -5); missing.text:SetJustifyH("CENTER")
    missing.fix:ClearAllPoints(); missing.fix:SetPoint("TOPRIGHT", missing, "TOPRIGHT", -8, -4); missing.fix:SetWidth(66); missing.fix:SetHeight(14)
    missing.info:ClearAllPoints(); missing.info:SetPoint("TOPRIGHT", missing, "TOPRIGHT", -8, -21); missing.info:SetWidth(66); missing.info:SetHeight(14)
    missing.ping:ClearAllPoints(); missing.ping:SetPoint("TOPRIGHT", missing, "TOPRIGHT", -8, -38); missing.ping:SetWidth(66); missing.ping:SetHeight(14)
    local invalid = page.invalidSoftReserveWarning
    invalid.text:ClearAllPoints(); invalid.text:SetPoint("LEFT", invalid, "LEFT", 9, -5); invalid.text:SetPoint("RIGHT", invalid, "RIGHT", -84, -5); invalid.text:SetJustifyH("CENTER")
    invalid.fix:ClearAllPoints(); invalid.fix:SetPoint("TOPRIGHT", invalid, "TOPRIGHT", -8, -4); invalid.fix:SetWidth(66); invalid.fix:SetHeight(14)
    invalid.info:ClearAllPoints(); invalid.info:SetPoint("TOPRIGHT", invalid, "TOPRIGHT", -8, -21); invalid.info:SetWidth(66); invalid.info:SetHeight(14)
    invalid.ping:ClearAllPoints(); invalid.ping:SetPoint("TOPRIGHT", invalid, "TOPRIGHT", -8, -38); invalid.ping:SetWidth(66); invalid.ping:SetHeight(14)
end

function RaidManagement.ShowGroupView(page, rows, issues)
    local controls = page.refreshControls
    controls.resetFilters:Hide(); controls.searchLabel:Hide(); controls.searchBox:Hide(); controls.refreshButton:Hide(); controls.filterLabel:Hide()
    controls.classButton:Hide(); controls.rankButton:Hide(); controls.classPanel:Hide(); controls.rankPanel:Hide()
    if page.filterToolbar then page.filterToolbar:Hide() end
    Roster.List.HideListTable(page, rows)
    page.groupFrame:ClearAllPoints()
    if Raider.UI.ComponentsAPI.IsClassicSkin() then
        local warningWidth = RaidManagement.LayoutSoftReserveWarnings(page, false, true, issues)
        if not page.softReserveWarning:IsShown() and not page.missingSoftReserveWarning:IsShown() and not page.invalidSoftReserveWarning:IsShown() then warningWidth = 0 end
        -- 2px warning inset + 7.5px outer clearance (4px window + 1.5px page + 2px warning) + 20px scrollbar/gap.
        page.groupFrame:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -100 - (page.classicSectionOffset or 0) - (page.classicActionOffset or 0) - (page.classicToolbarOffset or 0)); page.groupFrame:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -24, 4)
        if page.groupScrollBar then
            page.groupScrollBar:ClearAllPoints(); page.groupScrollBar:SetWidth(16)
            page.groupScrollBar:SetPoint("TOPLEFT", page.groupFrame, "TOPRIGHT", 4, -12)
            page.groupScrollBar:SetPoint("BOTTOMLEFT", page.groupFrame, "BOTTOMRIGHT", 4, 12)
        end
    else
        local warningWidth = RaidManagement.LayoutSoftReserveWarnings(page, false, true, issues)
        page.groupFrame:SetPoint("TOPLEFT", page, "TOPLEFT", 6, -72); page.groupFrame:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -24, 5)
    end
    page.bootyGroupLayout = true
    page.bootyGroupLeft = Raider.UI.ComponentsAPI.IsClassicSkin() and 10 or 6
    page.bootyGroupTop = Raider.UI.ComponentsAPI.IsClassicSkin() and (-100 - (page.classicSectionOffset or 0) - (page.classicActionOffset or 0) - (page.classicToolbarOffset or 0)) or -72
    page.bootyGroupBottom = Raider.UI.ComponentsAPI.IsClassicSkin() and 4 or 5
    page.groupFrame:Show(); if page.listScrollBar then page.listScrollBar:Hide() end
    page.refreshGroupView()
end

function RaidManagement.RefreshListView(page, rows, members, selectedName, sortKey, lootMasterMode, settings, issues)
    local renderer = page.listRenderer
    if not page.detachedLootMaster then RaidManagement.LayoutSoftReserveWarnings(page, lootMasterMode, true, issues) end
    page.classicWarningWidth = 0
    if not page.detachedLootMaster then Roster.List.LayoutListToolbar(page, lootMasterMode, settings) end
    local rowStartY, tableLeft, tableWidth = Roster.List.LayoutListHeaders(page, page.listHeaderUI.buttons, sortKey, lootMasterMode, settings.raidListRowWidth, table.getn(members), selectedName)
    local warningHeight = 0
    local scrollFrame = page.listScrollFrame
    local listBottom = lootMasterMode and 1.5 or (Raider.UI.ComponentsAPI.IsClassicSkin() and 4 or 11)
    scrollFrame:ClearAllPoints(); scrollFrame:SetPoint("TOPLEFT", page, "TOPLEFT", tableLeft, rowStartY); scrollFrame:SetPoint("BOTTOMRIGHT", page, "BOTTOMLEFT", tableLeft + tableWidth, listBottom + warningHeight)
    if page.listScrollBar then
        local scrollBarBottom = lootMasterMode and (listBottom + 12) or (Raider.UI.ComponentsAPI.IsClassicSkin() and 16 or listBottom)
        page.listScrollBar:ClearAllPoints(); page.listScrollBar:SetWidth(16); page.listScrollBar:SetPoint("TOPLEFT", page, "TOPLEFT", tableLeft + tableWidth + 4, rowStartY); page.listScrollBar:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", tableLeft + tableWidth + 4, scrollBarBottom + warningHeight)
    end
    local rowStep = lootMasterMode and 21 or ((tonumber(settings.raidListRowHeight) or 20) + 1)
    scrollFrame.rowStep = rowStep
    -- Anchor resolution can lag this refresh in the 1.12 client. Derive the
    -- viewport from the same page bounds used to place the rows and scrollbar.
    local _, pageHeight = Roster.GetPageSpan(page)
    local rowAreaHeight = math.max(0, pageHeight + rowStartY - listBottom - warningHeight)
    local availableRows = Roster.List.CalculateVisibleRows(rowAreaHeight, 0, rowStep, table.getn(rows), 3)
    scrollFrame:Show()
    local expandedHeight, visibleRowCount = nil, availableRows
    if selectedName then
        if lootMasterMode then
            expandedHeight = Roster.List.LootMasterExpandedHeight(rowAreaHeight, table.getn(members))
            visibleRowCount = math.max(1, math.min(table.getn(rows), 1 + math.floor((rowAreaHeight - expandedHeight) / rowStep)))
        else
            expandedHeight = math.min(195, math.max(122, rowAreaHeight))
            visibleRowCount = math.max(1, math.min(table.getn(rows), 1 + math.floor((rowAreaHeight - expandedHeight) / rowStep)))
        end
    end
    if not lootMasterMode or page.bootyLastLootSelection ~= selectedName then
        Roster.List.KeepSelectionVisible(scrollFrame, members, selectedName, visibleRowCount, rowStep)
    end
    page.bootyLastLootSelection = selectedName
    local offset = renderer.updateScrollFrame(scrollFrame, table.getn(members), visibleRowCount, rowStep)
    local lootMethod, raidLootMasterIndex = renderer.getLootMasterInfo()
    Roster.List.RenderListRows(page, rows, members, offset, visibleRowCount, rowStep, rowStartY, lootMasterMode, tableLeft, tableWidth, lootMethod, raidLootMasterIndex, selectedName, renderer.shorten, expandedHeight)
end

function RaidManagement.UpdateConvertRaidButton(page, lootMasterMode)
    local button = page.convertRaidButton
    if not button then return end
    if lootMasterMode or Raider.Services.Raid.IsInRaid() or page.syncHistoryControls and page.syncHistoryControls.historyToolbar and page.syncHistoryControls.historyToolbar:IsShown() then button:Hide(); return end
    button:ClearAllPoints();button:SetPoint("RIGHT",page.raidSyncButton and page.raidSyncButton:IsShown() and page.raidSyncButton or page.raidInfoButton,"LEFT",-6,0)
    button:Show()
    Raider.UI.ComponentsAPI.SetButtonEnabled(button, Raider.Services.Raid.CanConvertPartyToRaid())
end

function RaidManagement.AttachViewToggle(page, onChanged)
    page.viewButton:SetScript("OnClick", function()
        page.raidView = page.raidView == "groups" and "list" or "groups"
        onChanged()
    end)
    page.classicListButton:SetScript("OnClick", function() page.raidView = "list"; onChanged() end)
    page.classicGroupButton:SetScript("OnClick", function() page.raidView = "groups"; onChanged() end)
    page.classicTwoButton:SetScript("OnClick", function() Raider.Database.SetSetting("raidGroupColumns", 2); page.raidView = "groups"; onChanged() end)
    page.classicFourButton:SetScript("OnClick", function() Raider.Database.SetSetting("raidGroupColumns", 4); page.raidView = "groups"; onChanged() end)
end

function RaidManagement.SetActions(page, viewButton, raidLeaderToolsButton, lootMasterToolsButton, addStatisticsButton, exportButton, quitButton)
    page.raidLeaderToolsButton = raidLeaderToolsButton; page.lootMasterToolsButton = lootMasterToolsButton
    page.addStatisticsButton = addStatisticsButton; page.exportButton = exportButton; page.quitButton = quitButton
    page.actions = {
        { button = viewButton, width = 92 },
        { button = raidLeaderToolsButton, width = 118 },
        { button = lootMasterToolsButton, width = 118 },
        { button = page.sessionButton, width = 88 },
    }
end

local function InvokeActionSource(source)
    local handler = source:GetScript("OnClick")
    if not handler then return false end
    local invoker = this
    local function Invoke()
        local previous = this
        this = source
        local ok, message = pcall(handler)
        this = previous
        if not ok then error(message) end
        return true
    end
    -- Detached tool menus reuse Raid actions. Keep their real invoking window
    -- while the callback temporarily uses the original source control as this.
    local stack = Raider.UI.ComponentsAPI.WindowStack
    if stack then return stack.WithOwner(invoker, Invoke) end
    return Invoke()
end

local function ToolSpecs(page, kind)
    local controls = page.refreshControls
    page.toolActionSpecs = page.toolActionSpecs or {
        session = {{key="save",source=controls.export,caption="Save Raid",icon="save"},
            {key="sync",source=controls.raidSync,caption="Raid Sync",icon="refresh"},
            {key="leave",source=controls.leave,caption="Leave Session",icon="quit"},
            {key="quit",source=controls.quit,caption="End & Save",icon="save"}},
        leader = {{key = "rl-mode", source = controls.leaderMode, caption = "RL Mode", icon = "raid_tools", openRaid = true},
            {key = "ready-check", source = controls.readyCheck, caption = "Ready Check", icon = "check"},
            {key = "raid-log", source = controls.raidLog, caption = "Raid Log", icon = "rules"}},
        loot = {
            {key = "loot-mode", source = controls.mode, caption = "LM Mode", icon = "loot_tools"},
            {key = "lm-config", source = page.lmConfigToggle, caption = "LM Config", icon = "settings"},
            {key = "new-roll", source = controls.newRoll, caption = "New Roll", icon = "dice"},
            {key = "reycoin", source = controls.reycoin, caption = "Reycoin list", icon = "lootmaster"},
            {key = "import-sr", source = controls.import, caption = "Import SR", icon = "import"},
            {key = "share-sr", source = controls.shareSr, caption = "Share SR link", icon = "link"},
            {key = "loot-rules", source = controls.lootRules, caption = "Set Loot Rules", icon = "rules"},
            {key = "send-loot-rules", source = controls.sendLootRules, caption = "Send Loot Rules", icon = "rules"},
            {key = "reset-loot", source = controls.resetLoot, caption = "Reset Loot History", icon = "reset"},
        },
    }
    return page.toolActionSpecs[kind]
end

local function SourceEnabled(source)
    if not source then return false end
    if not source.IsEnabled then return true end
    local enabled = source:IsEnabled()
    return enabled ~= nil and enabled ~= false and enabled ~= 0
end

local function ToolCaption(spec)
    local caption = spec.source and spec.source.label and spec.source.label:GetText()
    return spec.caption or caption
end

local function InvokeToolChoice()
    local option = this
    option:GetParent():Hide()
    InvokeActionSource(option.toolSource)
end

-- Explicit actions let other entry points reuse the actual dialogs and session
-- workflows without reaching into this module's private controls.
function RaidManagement.CreateQuickActions(options, loadSelectedRaid)
    local page, controls = options.page, options.page.refreshControls
    local actions = {}
    local function ActiveSession()
        if options.isTestRaid and options.isTestRaid() then return true end
        if options.isSessionActive then return options.isSessionActive() and true or false end
        local attendance = options.getAttendance()
        return attendance and (attendance._sessionDraft or attendance.sessionStartedAt) and true or false
    end
    function actions:GetState()
        local active = ActiveSession()
        local test = options.isTestRaid and options.isTestRaid() and true or false
        local attendance = options.getAttendance()
        return {
            active = active, test = test, primaryLabel = active and "Open Raid" or "Start new raid",
            canStart = not active,
            canTest = not active, canLoad = not active,
            canSave = active and not test and attendance ~= nil, canQuit = active,
            canTools = active and attendance ~= nil,
        }
    end
    function actions:GetTools(kind)
        local specs, entries = ToolSpecs(page, kind), {}
        local state = self:GetState()
        RaidManagement.UpdateActionAvailability(page, state.test)
        for index = 1, table.getn(specs or {}) do
            local spec = specs[index]
            entries[index] = {id = spec.key, text = ToolCaption(spec), icon = spec.source and spec.source.bootyClassicIconKey or spec.icon,
                enabled = state.canTools and SourceEnabled(spec.source)}
        end
        return entries
    end
    function actions:GetRecentSnapshots(limit)
        local history, entries = options.getRaidHistory() or {}, {}
        local canLoad = self:GetState().canLoad
        limit = math.max(0, math.min(5, math.floor(tonumber(limit) or 5)))
        for index = 1, math.min(limit, table.getn(history)) do
            local snapshot = history[index]
            local savedAt = snapshot.savedAt or snapshot.updatedAt
            local stamp = savedAt and date("%Y-%m-%d", savedAt) or ""
            entries[index] = {id = snapshot.id, date = stamp,
                text = tostring(snapshot.id or "Unknown") .. (stamp ~= "" and " | " .. stamp or ""),
                enabled = canLoad}
        end
        return entries
    end
    local function OpenRaid()
        if options.openRaidManagement then options.openRaidManagement() end
    end
    function actions:Run(key, snapshotId)
        local state = self:GetState()
        if key == "primary" then
            if not state.active and not state.canStart then return false end
            OpenRaid()
            if not state.active then return InvokeActionSource(controls.scan) end
            return true
        elseif key == "test" then
            if not state.canTest then return false end
            OpenRaid(); return InvokeActionSource(controls.testRaid)
        elseif key == "save" then
            if not state.canSave then return false end
            OpenRaid(); return InvokeActionSource(controls.export)
        elseif key == "leave" then
            if not state.canQuit then return false end
            OpenRaid(); return InvokeActionSource(controls.leave)
        elseif key == "quit" then
            if not state.canQuit then return false end
            OpenRaid(); return InvokeActionSource(controls.quit)
        elseif key == "load" then
            if not state.canLoad or not snapshotId then return false end
            local history, found = options.getRaidHistory() or {}, false
            for index = 1, table.getn(history) do
                if history[index].id == snapshotId then found = true; break end
            end
            if not found then return false end
            OpenRaid()
            if not self:GetState().canLoad then return false end
            history, found = options.getRaidHistory() or {}, false
            for index = 1, table.getn(history) do
                if history[index].id == snapshotId then found = true; break end
            end
            if not found then return false end
            page.selectedRaidHistoryId = snapshotId
            return loadSelectedRaid() and true or false
        end
        if not state.canTools then return false end
        for _, kind in ipairs({"leader", "loot"}) do
            local specs = ToolSpecs(page, kind)
            for index = 1, table.getn(specs) do
                local spec = specs[index]
                if spec.key == key then
                    if spec.openRaid then OpenRaid() end
                    local current = self:GetState()
                    RaidManagement.UpdateActionAvailability(page, current.test)
                    if not current.canTools or not SourceEnabled(spec.source) then return false end
                    return InvokeActionSource(spec.source)
                end
            end
        end
        return false
    end
    return actions
end

function RaidManagement.UpdateToolSubmenu(page)
    local UI = Raider.UI.ComponentsAPI
    local controls = page.refreshControls
    controls.leaderMode:Hide(); controls.mode:Hide(); controls.resetLoot:Hide(); controls.import:Hide(); controls.shareSr:Hide(); controls.lootRules:Hide(); controls.sendLootRules:Hide()
    page.toolDropdowns = page.toolDropdowns or {}
    for key, panel in pairs(page.toolDropdowns) do if key ~= page.activeToolMenu then panel:Hide() end end
    UI.SetClassicButtonSelected(controls.raidLeaderTools, page.activeToolMenu == "leader")
    UI.SetClassicButtonSelected(controls.lootMasterTools, page.activeToolMenu == "loot")
    UI.SetClassicButtonSelected(controls.session, page.activeToolMenu == "session")
    if not page.activeToolMenu then return end
    local key = page.activeToolMenu
    local toggle = key=="session" and controls.session or key == "leader" and controls.raidLeaderTools or controls.lootMasterTools
    local panel = page.toolDropdowns[key]
    if not panel then
        local specs = ToolSpecs(page, key)
        panel = UI.CreateDropdownPanel(page, toggle, 230, 8 + table.getn(specs) * 24 + (table.getn(specs) - 1) * 4, 80)
        panel.bootyMinimumFrameLevel = page:GetFrameLevel() + 80
        UI.Window.ApplyProjectSurface(panel)
        UI.RegisterSkinCallback(function() UI.Window.ApplyProjectSurface(panel) end)
        panel:ClearAllPoints(); panel:SetPoint("TOPRIGHT", toggle, "BOTTOMRIGHT", 0, -2)
        if panel.SetClampedToScreen then panel:SetClampedToScreen(true) end
        for index = 1, table.getn(specs) do
            local option = UI.CreateButton(panel, nil, "", 222, 24)
            option:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4 - (index - 1) * 28)
            option.toolSource = specs[index].source; option.toolCaption = specs[index].caption
            UI.SetProjectButtonOutline(option, false)
            option:SetScript("OnEnter", function() UI.SetProjectButtonOutline(this, true) end)
            option:SetScript("OnLeave", function() UI.SetProjectButtonOutline(this, false) end)
            option:SetScript("OnClick", InvokeToolChoice)
            panel.options[index] = option
        end
        local onHide = panel:GetScript("OnHide")
        panel:SetScript("OnHide", function()
            if panel.IsShown and panel:IsShown() then panel:Hide() end
            if onHide then onHide() end
            if page.activeToolMenu == key then page.activeToolMenu = nil end
            UI.SetClassicButtonSelected(toggle, false)
        end)
        page.toolDropdowns[key] = panel
    end
    local choiceWidth = 1
    for index = 1, table.getn(panel.options) do
        local option = panel.options[index]
        local sourceLabel = option.toolSource and (option.toolSource.label or option.toolSource)
        local caption = sourceLabel and sourceLabel.GetText and sourceLabel:GetText()
        option:SetText(option.toolCaption or caption)
        option.label:ClearAllPoints(); option.label:SetPoint("LEFT", option, "LEFT", 4, 0); option.label:SetWidth(0)
        choiceWidth = math.max(choiceWidth, option.label:GetStringWidth() + 16)
        UI.SetButtonEnabled(option, SourceEnabled(option.toolSource))
    end
    for index = 1, table.getn(panel.options) do
        panel.options[index]:SetWidth(choiceWidth)
        panel.options[index].label:SetWidth(choiceWidth - 8)
        panel.options[index].label:SetJustifyV("MIDDLE")
    end
    panel:SetWidth(choiceWidth + 8)
    panel:Show(); UI.RefreshDropdownLayers(panel, toggle)
end

local function PlaceRaidHeaderButton(page, button, width, y, left, scale)
    button.bootyCaptionBottomInset = 4
    Raider.UI.ComponentsAPI.SizeClassicButton(button, width, 26, scale)
    local inset = button.bootyClassicIconKey and ((button.bootyClassicIconInset or 7) + (button.bootyClassicIconSize or 13) + 3) or 0
    button.bootyLabelJustify = (button == page.classicSaved or inset > 0) and "LEFT" or "CENTER"
    if width > 26 then Raider.UI.ComponentsAPI.FitButtonLabel(button, math.max(1, width - (inset > 0 and inset + 4 or 16))) end
    Raider.UI.ComponentsAPI.ApplyButtonCaptionBaseline(button)
    button:ClearAllPoints(); button:SetPoint("TOPLEFT", page, "TOPLEFT", left, y)
    return left + width + 8
end

local function PlaceRaidHeaderLabel(page, control, width, y, left)
    local label = control.label or control
    control:ClearAllPoints(); control:SetPoint("TOPLEFT", page, "TOPLEFT", left, y)
    control:SetWidth(width); control:SetHeight(26)
    label:SetJustifyH("LEFT"); if label.SetJustifyV then label:SetJustifyV("MIDDLE") end
    Raider.UI.ComponentsAPI.FitButtonLabel(control, width)
    local font, size, flags = label:GetFont()
    if size < 9 then label:SetFont(font, 9, flags) end
    if label.SetWordWrap then label:SetWordWrap(false) end
    if control.label then control.bootyCaptionBottomInset = 4; Raider.UI.ComponentsAPI.ApplyButtonCaptionBaseline(control)
    else label:SetHeight(math.max(26, size + 4)); label:SetJustifyV("MIDDLE") end
    control:Show()
    return left + width + 8
end

function RaidManagement.LayoutActions(page)
    if Raider.UI.ComponentsAPI.IsClassicSkin() then
        local toolbarOffset = page.classicToolbarOffset or 0
        local sectionOffset = page.classicSectionOffset or 0
        local UI = Raider.UI.ComponentsAPI
        local pageWidth = Roster.GetPageSpan(page)
        local trailing = page.raidInfoButton and page.raidInfoButton:IsShown() and page.raidInfoButton:GetWidth()+8 or 0
        if page.raidSyncButton and page.raidSyncButton:IsShown() then trailing=trailing+page.raidSyncButton:GetWidth()+6 end
        if page.convertRaidButton and page.convertRaidButton:IsShown() then trailing=trailing+page.convertRaidButton:GetWidth()+6 end
        local available = math.max(1, pageWidth - 12 - trailing)
        local showIssues = page.classicIssues:IsShown()
        RestoreHeaderFont(page.classicRaidName); RestoreHeaderFont(page.classicMeta)
        local nameLabel = page.classicRaidName.label or page.classicRaidName
        local metaLabel = page.classicMeta.label or page.classicMeta
        local raidId = page.classicMeta.bootyRaidId or string.gsub(metaLabel:GetText() or "", "^|%s*", "")
        metaLabel:SetText(raidId)
        local raidName = page.classicRaidName.bootyRaidName or string.gsub(nameLabel:GetText() or "", "^|%s*", "")
        nameLabel:SetText("|  " .. raidName)
        local savedText = page.classicSaved.bootyRaidSavedText or page.classicSaved:GetText()
        page.classicSaved.bootyRaidSavedText = savedText
        page.classicSaved:SetText(savedText)
        if showIssues then
            page.classicIssues.bootyRaidIssuesText = page.classicIssues.bootyRaidIssuesText or page.classicIssues:GetText()
            page.classicIssues:SetText(page.classicIssues.bootyRaidIssuesText)
        end
        page.sessionButton.label:Show();page.exportButton:Hide();page.quitButton:Hide();page.leaveButton:Hide()
        local nameWidth = math.max(48, nameLabel:GetStringWidth() + 4)
        local metaWidth = math.max(42, metaLabel:GetStringWidth() + 4)
        local savedWidth = math.min(pageWidth-24, math.max(108, page.classicSaved.label:GetStringWidth()+20))
        local total = nameWidth + metaWidth + savedWidth + (showIssues and 96 or 0) + 88 + (showIssues and 48 or 40)
        local compact = total > available
        page.classicActionOffset = compact and math.max(30, nameLabel:GetHeight()+4, metaLabel:GetHeight()+4) or 0
        local actionOffset = page.classicActionOffset
        local top, left = -9 - sectionOffset, 6
        local scale = 1
        if compact then
            page.classicRaidName:Show()
            metaLabel:SetText(raidId)
            local iconOnly = pageWidth < 300
            page.classicSaved:SetText(savedText)
            metaWidth = math.min(math.max(42, metaLabel:GetStringWidth() + 4), math.max(1, (pageWidth - 36 - savedWidth) * 0.45))
            left = PlaceRaidHeaderLabel(page, page.classicMeta, metaWidth, top, left)
            left = PlaceRaidHeaderLabel(page, page.classicRaidName, math.min(nameWidth, math.max(1, pageWidth - savedWidth - metaWidth - 36)), top, left)
            left = PlaceRaidHeaderButton(page, page.classicSaved, savedWidth, top, left, scale)
            left = 6
            local actionsWidth = 88 + (showIssues and 96 or 0)
            local gaps = showIssues and 24 or 16
            if iconOnly then
                if showIssues then
                    page.classicIssues:SetText(string.gsub(page.classicIssues.bootyRaidIssuesText, "[^%d].*$", ""))
                    left = PlaceRaidHeaderButton(page, page.classicIssues, 40, top - actionOffset, left, 1)
                end
                left = PlaceRaidHeaderButton(page, page.sessionButton, 26, top - actionOffset, left, 1)
                page.sessionButton.label:Hide()
            else
                scale = math.min(1, math.max(1, available - gaps) / actionsWidth)
                if showIssues then left = PlaceRaidHeaderButton(page, page.classicIssues, math.floor(96 * scale), top - actionOffset, left, scale) end
                left = PlaceRaidHeaderButton(page, page.sessionButton, math.floor(88 * scale), top - actionOffset, left, scale)
            end
        else
            page.classicRaidName:Show()
            left = PlaceRaidHeaderLabel(page, page.classicMeta, metaWidth, top, left)
            left = PlaceRaidHeaderLabel(page, page.classicRaidName, nameWidth, top, left)
            left = PlaceRaidHeaderButton(page, page.classicSaved, savedWidth, top, left, scale)
            if showIssues then left = PlaceRaidHeaderButton(page, page.classicIssues, 96, top, left, scale) end
            left=PlaceRaidHeaderButton(page,page.sessionButton,88,top,left,scale)
        end
        page.classicActionScale = scale
        UI.SetButtonLabelInsets(page.classicSaved, 8, 4)
        if page.raidInfoButton then
            page.raidInfoButton:ClearAllPoints(); page.raidInfoButton:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, top - actionOffset)
            page.raidInfoButton:Show()
        end
        local toolbarInset = page.bootyStandalone and 0 or 4
        page.classicToolbar:ClearAllPoints(); page.classicToolbar:SetPoint("TOPLEFT", page, "TOPLEFT", toolbarInset, -48 - sectionOffset - actionOffset); page.classicToolbar:SetPoint("TOPRIGHT", page, "TOPRIGHT", -toolbarInset, -48 - sectionOffset - actionOffset); page.classicToolbar:SetHeight(42 + toolbarOffset)
        page.classicListButton:ClearAllPoints(); page.classicListButton:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -56 - sectionOffset - actionOffset)
        page.classicGroupButton:ClearAllPoints(); page.classicGroupButton:SetPoint("LEFT", page.classicListButton, "RIGHT", 8, 0)
        page.classicTwoButton:ClearAllPoints(); page.classicTwoButton:SetPoint("LEFT", page.classicGroupButton, "RIGHT", 8, 0)
        page.classicFourButton:ClearAllPoints(); page.classicFourButton:SetPoint("LEFT", page.classicTwoButton, "RIGHT", 8, 0)
        local selectorScale = math.min(1, math.max(1, Roster.GetPageSpan(page) - 32) / 300)
        if page.raidView == "groups" then
            Raider.UI.ComponentsAPI.SizeClassicButton(page.classicListButton, 76 * selectorScale, 26, selectorScale)
            Raider.UI.ComponentsAPI.SizeClassicButton(page.classicGroupButton, 76 * selectorScale, 26, selectorScale)
            Raider.UI.ComponentsAPI.SizeClassicButton(page.classicTwoButton, 62 * selectorScale, 26, selectorScale)
            Raider.UI.ComponentsAPI.SizeClassicButton(page.classicFourButton, 62 * selectorScale, 26, selectorScale)
        else
            Raider.UI.ComponentsAPI.SizeClassicButton(page.classicListButton, 76, 26, 1)
            Raider.UI.ComponentsAPI.SizeClassicButton(page.classicGroupButton, 76, 26, 1)
        end
        local pageWidth = Roster.GetPageSpan(page)
        local groupToolsScale = page.raidView == "groups" and toolbarOffset == 0 and math.max(0.75, math.min(1, (pageWidth - 394) / 296)) or 1
        page.lootMasterToolsButton:ClearAllPoints(); Raider.UI.ComponentsAPI.SizeClassicButton(page.lootMasterToolsButton, math.floor(138 * groupToolsScale), 26, groupToolsScale); page.lootMasterToolsButton:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -56 - sectionOffset - actionOffset - toolbarOffset)
        page.raidLeaderToolsButton:ClearAllPoints(); Raider.UI.ComponentsAPI.SizeClassicButton(page.raidLeaderToolsButton, math.floor(134 * groupToolsScale), 26, groupToolsScale); page.raidLeaderToolsButton:SetPoint("RIGHT", page.lootMasterToolsButton, "LEFT", -8, 0)
        if toolbarOffset > 0 then
            local toolScale = math.min(1, math.max(1, pageWidth - 16) / 296)
            Raider.UI.ComponentsAPI.SizeClassicButton(page.raidLeaderToolsButton, math.floor(134 * toolScale), 26, toolScale)
            Raider.UI.ComponentsAPI.SizeClassicButton(page.lootMasterToolsButton, math.floor(138 * toolScale), 26, toolScale)
            page.raidLeaderToolsButton:ClearAllPoints(); page.raidLeaderToolsButton:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -56 - sectionOffset - actionOffset - toolbarOffset)
            page.lootMasterToolsButton:ClearAllPoints(); page.lootMasterToolsButton:SetPoint("LEFT", page.raidLeaderToolsButton, "RIGHT", 8, 0)
        end
        page.classicSummary:Hide()
        local toolbarLevel = page.classicToolbar:GetFrameLevel() + 2
        page.classicListButton:SetFrameLevel(toolbarLevel); page.classicGroupButton:SetFrameLevel(toolbarLevel)
        page.classicTwoButton:SetFrameLevel(toolbarLevel); page.classicFourButton:SetFrameLevel(toolbarLevel)
        page.raidLeaderToolsButton:SetFrameLevel(toolbarLevel); page.lootMasterToolsButton:SetFrameLevel(toolbarLevel)
        return
    end
    local actionCount = table.getn(page.actions)
    local baseWidth = math.max(1, (actionCount - 1) * 6)
    local actionIndex
    for actionIndex = 1, actionCount do baseWidth = baseWidth + page.actions[actionIndex].width end
    local widthScale = math.min(1, math.max(1, page:GetWidth() - 12) / baseWidth)
    local actionX = 6
    for actionIndex = 1, actionCount do
        local action = page.actions[actionIndex]
        local width = math.floor(action.width * widthScale)
        action.button:ClearAllPoints(); action.button:SetScale(1); action.button:SetWidth(width); action.button:SetHeight(22)
        action.button:SetPoint("TOPLEFT", page, "TOPLEFT", actionX, -42)
        actionX = actionX + width + 6
    end
end

local function OnRosterDebounceUpdate()
    local lifecycle = this.raidLifecycle
    this.remaining = this.remaining - arg1
    if this.remaining > 0 then return end
    this:Hide()
    lifecycle:FlushRosterUpdate()
end

function RaidManagement.HandleWorldContext(options, context, confirmed)
    if options.setTransitionPending then options.setTransitionPending(nil) end
    local attendance = options.getAttendance()
    if not options.isTestRaid() and HandleEndedSession(options, attendance) then
        context.active = false; context.observedRaid = false
        context.raidZone = nil; context.promptedContext = nil
        options.setContinuedContext(nil)
        options.hideSessionTransitionPrompt(); options.hideRaidStartReminder()
        return
    end
    local zone = options.getZone() or ""
    local inInstance, instanceType = options.getInstanceState()
    local inRaidInstance = inInstance and instanceType == "raid"
    local hasSession = options.hasSession(attendance) and options.isSessionDraft()
    if not options.isTestRaid() and inRaidInstance and not hasSession then
        local reminderKey = zone ~= "" and zone or "raid-instance"
        if options.getReminderContext() ~= reminderKey and options.getReminderShownContext() ~= reminderKey then
            options.setReminderShownContext(reminderKey)
            options.showRaidStartReminder(reminderKey)
        end
    else
        if not inRaidInstance then
            options.setReminderContext(nil)
            options.setReminderShownContext(nil)
        end
        options.hideRaidStartReminder()
    end
    if options.isTestRaid() or not hasSession then
        context.active = false
        context.observedRaid = false
        context.raidZone = nil
        context.promptedContext = nil
        options.setContinuedContext(nil)
        options.hideSessionTransitionPrompt()
        return
    end
    local inRaid = options.isInRaid()
    if not context.active or context.sessionId ~= attendance.snapshotId or context.startedAt ~= attendance.sessionStartedAt then
        context.active = true
        context.sessionId = attendance.snapshotId
        context.startedAt = attendance.sessionStartedAt
        context.raidZone = nil
        context.observedRaid = false
        context.promptedContext = nil
        options.setContinuedContext(nil)
        options.hideSessionTransitionPrompt()
    end
    -- A saved/session display name is not an instance identity. Observe the
    -- actual client context instead, without persisting derived zone state.
    local contextKey = options.getSessionTransitionContext and options.getSessionTransitionContext()
    -- Saved attendance can outlive the physical group. Initial absence after
    -- login is a baseline, not evidence that the player just left a raid.
    if inRaid then context.observedRaid = true end
    if not contextKey and inRaid and (not instanceType or instanceType == "") then return end
    if contextKey then
        -- A saved roster can belong to another physical group in the same zone.
        -- Preserve it until the user makes the existing session choice.
    elseif not inRaid then
        if context.observedRaid then contextKey = "outside-raid-context" end
    elseif context.raidZone and not inRaidInstance then
        contextKey = "outside-raid-context"
    elseif context.raidZone and zone ~= "" and context.raidZone ~= zone then
        contextKey = "raid-instance|" .. zone
    end
    if not contextKey then
        if inRaidInstance and zone ~= "" then context.raidZone = zone end
        context.promptedContext = nil
        options.setContinuedContext(nil)
        options.hideSessionTransitionPrompt()
        return
    end
    if options.setTransitionPending then options.setTransitionPending(contextKey) end
    if options.getContinuedContext() == contextKey then
        if options.setTransitionPending then options.setTransitionPending(nil) end
        return
    end
    if context.promptedContext == contextKey then return end
    if confirmed ~= contextKey then return contextKey end
    context.promptedContext = contextKey
    options.showSessionTransitionPrompt(contextKey)
end

local function OnWorldContextConfirmationUpdate()
    this.remaining = this.remaining - arg1
    if this.remaining > 0 then return end
    local controller = this.contextController
    local contextKey = this.pendingContext
    controller:CancelConfirmation()
    controller.Update(contextKey)
end

function RaidManagement.CreateWorldContextController(options)
    local controller = { options = options, context = {} }
    function controller:CancelConfirmation()
        if not self.timer then return end
        self.timer:SetScript("OnUpdate", nil)
        self.timer:Hide()
        self.timer.pendingContext = nil
    end
    -- Event driven; a short one-shot confirmation exists only for a potential
    -- departure. Roster bursts do not restart it or allocate more frames.
    function controller.Update(confirmedContext)
        local pending = RaidManagement.HandleWorldContext(options, controller.context, confirmedContext)
        if not pending then controller:CancelConfirmation(); return end
        local timer = controller.timer
        if not timer then
            timer = Raider.UI.ComponentsAPI.CreateContainer(nil, UIParent)
            timer.contextController = controller
            controller.timer = timer
        end
        if timer.pendingContext == pending then return end
        timer.pendingContext = pending
        timer.remaining = 2
        timer:SetScript("OnUpdate", OnWorldContextConfirmationUpdate)
        timer:Show()
    end
    return controller
end

function RaidManagement.CreateLifecycle(options)
    local lifecycle = {}
    local rosterDebounce = Raider.UI.ComponentsAPI.CreateContainer(nil, UIParent)
    rosterDebounce.raidLifecycle = lifecycle
    rosterDebounce.remaining = 0
    rosterDebounce:SetScript("OnUpdate", OnRosterDebounceUpdate)
    rosterDebounce:Hide()
    lifecycle.rosterDebounce = rosterDebounce

    function lifecycle:CancelRosterUpdate()
        self.rosterDebounce.remaining = 0
        self.rosterDebounce:Hide()
    end

    function lifecycle:FlushRosterUpdate()
        local inRaid = options.isInRaid()
        local tracking = options.getTrackingEnabled() and inRaid and options.isPresentationActive()
        options.setLiveTracking(tracking and true or false)
        if not tracking then return end
        if not options.isPresentationActive() then return end
        if options.getScanReady() and not options.isHistoricalLoaded() then
            Raider.Diagnostics.Count("raidRosterBatches")
            options.saveRaidRoster()
            options.setScanReady(true)
        end
        if options.isPresentationActive() then options.refresh() end
    end

    function lifecycle:SyncTrackingSetting(skipRefresh)
        local tracking = options.isPresentationActive() and options.isInRaid() and options.getScanReady() and options.getTrackingEnabled()
        options.setLiveTracking(tracking and true or false)
        options.page.refreshControls.refreshButton:SetInactive(BootyRaiderDB.raidLiveTrackingEnabled)
        if tracking then options.saveRaidRoster() end
        if not skipRefresh and options.isPresentationActive() then options.refresh() end
    end

    function lifecycle:Hide()
        options.page.groupMovePending = nil
        local ghost=options.page.dragGhost
        if ghost and (ghost:IsShown() or ghost:GetScript("OnUpdate")) then
            Raider.dragRaidIndex=nil;Raider.raidDropSlot=nil;Raider.raidDragStarted=nil
            ghost:SetScript("OnUpdate",nil);ghost:Hide()
        end
        RaidManagement.HideSoftReserveWarnings(options.page)
        local detached = options.isDetachedActive and options.isDetachedActive()
        if not detached then options.setLiveTracking(false); self:CancelRosterUpdate() end
        if options.page.filterController then options.page.filterController:Hide() end
        if options.page.memberMenu then options.page.memberMenu:Hide() end
        if options.page.memberMenuDismiss then options.page.memberMenuDismiss:Hide() end
        if not detached and options.page.softReserveImportDialog then options.page.softReserveImportDialog:Hide() end
        if options.page.raidTypePanel then options.page.raidTypePanel:Hide() end
        if options.page.lmConfigSolo then options.page.lmConfigPanel:Hide();options.page.lmConfigOpen=false end
        if options.page.srEditor then options.page.srEditor:Hide() end
        if options.page.srReview then options.page.srReview:Hide() end
        if options.page.softReserveFixDialog and options.page.softReserveFixDialog.Close then options.page.softReserveFixDialog:Close() end
        if not detached and options.page.lootRulesDialog and options.page.lootRulesDialog.Close then options.page.lootRulesDialog:Close() end
        if options.page.contestedItemsDialog then options.page.contestedItemsDialog:Hide() end
        options.page:Hide()
    end

    function lifecycle:Show()
        options.page:Show()
        self:OnWorldContextChanged()
        self:SyncTrackingSetting()
    end

    function lifecycle:Refresh()
        options.refresh()
    end

    function lifecycle:OnResize()
        options.refresh()
    end

    function lifecycle:OnRosterUpdate()
        if options.page.groupMovePending then
            options.page.groupMovePending = nil
            if not options.getTrackingEnabled() and options.isPresentationActive() then options.refresh() end
        end
        local inRaid = options.isInRaid()
        local tracking = options.getTrackingEnabled() and inRaid and options.isPresentationActive()
        options.setLiveTracking(tracking and true or false)
        if not inRaid then
            self:CancelRosterUpdate()
            options.setLiveTracking(false)
            if options.isPresentationActive() then options.refresh() end
            return
        end
        if not tracking or not options.isPresentationActive() then
            self:CancelRosterUpdate()
            return
        end
        -- RAID_ROSTER_UPDATE often arrives in bursts. Restarting this short
        -- timer coalesces the burst into one roster scan and one UI refresh.
        self.rosterDebounce.remaining = 0.25
        self.rosterDebounce:Show()
    end

    function lifecycle:OnWorldContextChanged()
        if options.onWorldContextChanged then options.onWorldContextChanged() end
    end

    options.page.lifecycle = lifecycle
    return lifecycle
end

function RaidManagement.CreateLootMasterController(options)
    local UI = Raider.UI.ComponentsAPI
    local window = UI.CreateContainer("BootyRaiderLootMasterMode", UIParent)
    window:SetWidth(400); window:SetHeight(210); window:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    window:SetMovable(true); window:SetResizable(true); window:EnableMouse(true); window:RegisterForDrag("LeftButton")
    if window.SetClampedToScreen then window:SetClampedToScreen(true) end
    UI.Window.ApplyProjectSurface(window)
    UI.RegisterSkinCallback(function() UI.Window.ApplyProjectSurface(window) end)
    window:Hide()
    if UI.WindowStack then UI.WindowStack.Register(window, {owner = options.page}) end
    -- This controller owns a separate window; it never changes dashboard chrome or geometry.
    options.dashboard = window
    local controller = { dashboard = window, getSettings = options.getSettings }
    options.page.lmDashboard = options.dashboard
    options.page.lmConfigPanel:SetParent(UIParent)
    options.page.lmConfigPanel:ClearAllPoints()
    options.page.lmConfigPanel:SetPoint("TOPLEFT", options.dashboard, "TOPRIGHT", 0, 0)
    options.page.reyCoinPanel:SetParent(UIParent)
    options.page.reyCoinPanel:ClearAllPoints()
    options.page.reyCoinPanel:SetPoint("TOPLEFT", options.page.lmConfigPanel, "TOPLEFT", 0, 0)
    if UI.WindowStack then
        UI.WindowStack.Register(options.page.lmConfigPanel, {owner = function() return options.page.lmConfigSolo and options.page or window end})
        UI.WindowStack.Register(options.page.reyCoinPanel, {owner = function()
            return options.page.reyCoinSolo and options.page or window
        end})
    end
    controller.ReanchorPanels = function()
        if not options.page.lmConfigSolo then
            options.page.lmConfigPanel:ClearAllPoints()
            options.page.lmConfigPanel:SetPoint("TOPLEFT", window, "TOPRIGHT", 0, 0)
        end
        if not options.page.reyCoinSolo then
            options.page.reyCoinPanel:ClearAllPoints()
            options.page.reyCoinPanel:SetPoint("TOPLEFT", window, "TOPRIGHT", 0, 0)
        end
    end
    controller.ToggleConfig = function()
        local panel=options.page.lmConfigPanel
        if panel:IsShown() then options.page.lmConfigOpen=false;panel:Hide();return end
        options.page.lmConfigSolo=not window:IsShown()
        if options.page.lmConfigSolo then panel:ClearAllPoints();panel:SetPoint("CENTER",UIParent,"CENTER",0,0)
        else controller.ReanchorPanels() end
        options.page.reyCoinPanel:Hide();options.page.lmConfigOpen=true;panel:Show()
    end
    options.page.lmConfigToggle:SetScript("OnClick",controller.ToggleConfig)
    local function SetupSidePanelResize(panel, widthKey, heightKey, minimumWidth, minimumHeight)
        minimumWidth = minimumWidth or 150; minimumHeight = minimumHeight or 90
        local settings = options.getSettings()
        panel:SetResizable(true)
        panel:SetMinResize(minimumWidth, minimumHeight); panel:SetMaxResize(520, 760)
        panel:SetWidth(math.max(minimumWidth, math.min(520, tonumber(settings[widthKey]) or minimumWidth)))
        panel:SetHeight(math.max(minimumHeight, math.min(760, tonumber(settings[heightKey]) or 210)))
        local grip = Raider.UI.ComponentsAPI.CreateResizeGrip(panel)
        panel.resizeGrip = grip
        grip:SetScript("OnMouseDown", function() panel:StartSizing("BOTTOMRIGHT") end)
        grip:SetScript("OnMouseUp", function()
            panel:StopMovingOrSizing()
            local saved = options.getSettings()
            saved[widthKey] = panel:GetWidth(); saved[heightKey] = panel:GetHeight()
            controller.ReanchorPanels()
        end)
        grip:SetScript("OnHide", function() panel:StopMovingOrSizing(); controller.ReanchorPanels() end)
    end
    SetupSidePanelResize(options.page.lmConfigPanel, "lmConfigWidth", "lmConfigHeight", 260, 360)
    SetupSidePanelResize(options.page.reyCoinPanel, "reyCoinPanelWidth", "reyCoinPanelHeight", 240, 120)
    local configGrip = options.page.lmConfigPanel.resizeGrip
    configGrip:ClearAllPoints(); configGrip:SetPoint("BOTTOMRIGHT", options.page.lmConfigPanel, "BOTTOMRIGHT", 0, 0)
    configGrip:SetWidth(12); configGrip:SetHeight(12); configGrip.texture:Hide()
    UI.RegisterSkinCallback(function() configGrip.texture:Hide() end)
    local reyGrip = options.page.reyCoinPanel.resizeGrip
    reyGrip:ClearAllPoints(); reyGrip:SetPoint("BOTTOMRIGHT", options.page.reyCoinPanel, "BOTTOMRIGHT", 0, 0)
    reyGrip:SetWidth(12); reyGrip:SetHeight(12)
    options.page.reyCoinPanel.resizeGrip.texture:Hide()
    UI.RegisterSkinCallback(function() options.page.reyCoinPanel.resizeGrip.texture:Hide() end)
    local configPanel=options.page.lmConfigPanel
    configPanel:SetMovable(true);configPanel:EnableMouse(true);configPanel:RegisterForDrag("LeftButton")
    configPanel:SetScript("OnDragStart",function() if options.page.lmConfigSolo then configPanel:StartMoving() end end)
    configPanel:SetScript("OnDragStop",function() configPanel:StopMovingOrSizing();controller.ReanchorPanels() end)
    local reyPanel = options.page.reyCoinPanel
    reyPanel:SetMovable(true); reyPanel:RegisterForDrag("LeftButton")
    reyPanel:SetScript("OnDragStart", function() if options.page.reyCoinSolo then reyPanel:StartMoving() end end)
    reyPanel:SetScript("OnDragStop", function() reyPanel:StopMovingOrSizing(); controller.ReanchorPanels() end)
    local reyClose = UI.CreateWindowButton(reyPanel, nil, "close")
    reyClose:SetPoint("TOPRIGHT", reyPanel, "TOPRIGHT", -4, -4)
    reyClose:SetScript("OnClick", function() reyPanel:Hide() end)
    controller.OpenSoloReyCoin = function()
        reyPanel:Hide()
        options.page.reyCoinSolo = true
        reyPanel:ClearAllPoints(); reyPanel:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
        if options.page.RefreshReyCoinList then options.page.RefreshReyCoinList() end
        reyPanel:Show(); reyPanel:Raise()
    end
    local alphaWatcher = Raider.UI.ComponentsAPI.CreateContainer(nil, options.dashboard)
    alphaWatcher.elapsed = 0; alphaWatcher.lootMasterController = controller
    alphaWatcher:Hide()
    controller.alphaWatcher = alphaWatcher

    controller.closePanels = function()
        options.page.lmConfigOpen = false
        options.page.lmConfigPanel:Hide(); if not options.page.reyCoinSolo then options.page.reyCoinPanel:Hide() end
        options.page.lmConfigToggle:Hide(); options.page.reyCoinToggle:Hide()
    end

    local compact, rows, members = nil, nil, {}
    local selectedName, sortKey, ascending = nil, nil, true
    local emptyFilters = {}
    local menus = {}
    local close, minimize, config, reycoin, sr, rules, grip, title, newRoll

    local function SaveGeometry()
        local settings = options.getSettings()
        if not window.minimized then settings.lootMasterWidth = window:GetWidth(); settings.lootMasterHeight = window:GetHeight() end
        local left, bottom = window:GetLeft(), window:GetBottom()
        if left and bottom then settings.lootMasterLeft = left; settings.lootMasterBottom = bottom end
    end

    local function HideMenus()
        for _, panel in pairs(menus) do panel:Hide() end
    end

    local function LayoutToolbar()
        local available = math.max(1, window:GetWidth() - 160)
        title.bootyFitFontSize = 12
        title:ClearAllPoints(); title:SetPoint("TOPLEFT", window, "TOPLEFT", 6, window.minimized and -4 or -6)
        UI.FitButtonLabel(title, available); title:SetHeight(window.minimized and 22 or 18)
    end

    controller.Refresh = function()
        if not window:IsVisible() or not compact then return end
        local settings=options.getSettings()
        local focused,unfocused=LootMasterOpacity(settings.lootMasterOpacity),LootMasterOpacity(settings.outOfFocusOpacity)
        if focused==unfocused then
            alphaWatcher:SetScript("OnUpdate",nil);alphaWatcher:Hide();ApplyLootMasterOpacity(controller,focused)
        elseif not alphaWatcher:GetScript("OnUpdate") then
            alphaWatcher.elapsed=0;alphaWatcher:SetScript("OnUpdate",OnLootMasterAlphaUpdate);alphaWatcher:Show()
        end
        LayoutToolbar()
        UI.SetButtonEnabled(newRoll, Raider.Modules.MasterLootWindow and Raider.Modules.MasterLootWindow.CanStartManualRoll and Raider.Modules.MasterLootWindow.CanStartManualRoll() or false)
        if window.minimized then return end
        local data = options.page.listRenderer.getData()
        local source = data and data.members or emptyFilters
        for index = table.getn(members), 1, -1 do table.remove(members, index) end
        local found = false
        for index = 1, table.getn(source) do
            table.insert(members, source[index])
            if source[index].name == selectedName then found = true end
        end
        if not found then selectedName = nil end
        table.sort(members, compact.listRenderer.sortMembers)
        Roster.List.HideListTable(compact, rows)
        RaidManagement.RefreshListView(compact, rows, members, selectedName, sortKey, true, options.getSettings())
        compact.listHeaderUI.level:Hide(); compact.listHeaderUI.levelButton:Hide()
        compact.listHeaderUI.online:Hide(); compact.listHeaderUI.onlineButton:Hide()
    end
    controller.RefreshLoot = function(names)
        if window:IsVisible() and not window.minimized and compact then Roster.List.RefreshLootRows(rows,names,true) end
    end

    local function BuildMenu(button, captions, sources)
        local width = 1
        local panel = UI.CreateDropdownPanel(window, button, 180, 48, 30)
        UI.Window.ApplyProjectSurface(panel)
        UI.RegisterSkinCallback(function() UI.Window.ApplyProjectSurface(panel) end)
        panel:ClearAllPoints(); panel:SetPoint("TOPLEFT", button, "BOTTOMLEFT", 0, -2)
        if panel.SetClampedToScreen then panel:SetClampedToScreen(true) end
        for index = 1, table.getn(captions) do
            local choice = UI.CreateButton(panel, nil, captions[index], 166, 18)
            UI.StyleDropdownChoice(choice)
            choice:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4 - (index - 1) * 22)
            choice.toolSource = sources[index]
            choice:SetScript("OnClick", InvokeToolChoice)
            width = math.max(width, choice.label:GetStringWidth() + 20)
            panel.options[index] = choice
        end
        panel:SetWidth(width + 8); panel:SetHeight(8 + table.getn(captions) * 18 + (table.getn(captions) - 1) * 4)
        for index = 1, table.getn(panel.options) do panel.options[index]:SetWidth(width) end
        menus[button] = panel; button.panel = panel
        button:SetScript("OnClick", function()
            local shown = panel:IsVisible()
            HideMenus()
            if not shown then
                for index = 1, table.getn(panel.options) do
                    local source = panel.options[index].toolSource
                    local enabled = not source.IsEnabled or source:IsEnabled()
                    UI.SetButtonEnabled(panel.options[index], enabled ~= false and enabled ~= 0)
                end
                panel:Show(); UI.RefreshDropdownLayers(panel, button)
            end
        end)
    end

    local function Build()
        if compact then return end
        compact = UI.CreateContainer(nil, window); compact.detachedLootMaster = true
        compact.bootyLootScrollPrefix = "BootyRaiderDetachedLootScroll"
        compact:SetPoint("TOPLEFT", window, "TOPLEFT", 4, -4); compact:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -4, 24)
        controller.page = compact
        local source = options.page.rowController
        local rowController = {
            refresh = controller.Refresh, onAction = source.onAction, onContext = source.onContext,
            onGroup = source.onGroup, onRemoveSoftReserve = source.onRemoveSoftReserve,
            isSelected = function(member) return member.name == selectedName end,
            onSelect = function(row)
                if selectedName == row.displayedMember.name then selectedName = nil else selectedName = row.displayedMember.name end
                controller.Refresh()
            end,
        }
        Roster.List.CreateListHeaders(compact, function(key, defaultAscending)
            if sortKey ~= key then sortKey = key; ascending = defaultAscending
            elseif ascending then ascending = false else sortKey = nil; ascending = true end
            controller.Refresh()
        end)
        rows = Roster.List.CreateListViewport(compact, 35, rowController, "BootyRaiderLootMasterListScroll")
        Roster.List.AttachListScroll(compact, controller.Refresh)
        Roster.List.SetListRenderer(compact, {
            getLootMasterInfo = options.page.listRenderer.getLootMasterInfo,
            updateScrollFrame = options.page.listRenderer.updateScrollFrame,
            shorten = options.page.listRenderer.shorten,
            sortMembers = function(a, b) return Roster.List.CompareMembers(a, b, sortKey, ascending) end,
        })
        close = UI.CreateWindowButton(window, nil, "close"); close:SetPoint("TOPRIGHT", window, "TOPRIGHT", -6, -6)
        close:SetScript("OnClick", function() controller.Close() end)
        minimize = UI.CreateWindowButton(window, nil, "minimize"); minimize:SetPoint("RIGHT", close, "LEFT", -2, 0)
        minimize:SetScript("OnClick", function() controller.toggleMinimize() end)
        config = UI.CreateSettingsButton(window); config:SetPoint("RIGHT", minimize, "LEFT", -2, 0)
        UI.AttachTooltip(config, "LM Config", "Open Loot Master configuration.")
        config:SetScript("OnClick", controller.ToggleConfig)
        reycoin = UI.CreateGoldToolbarButton(window, "list")
        UI.AttachTooltip(reycoin, "Reycoin List", "View used Reycoins and pending item trades.")
        reycoin:SetPoint("RIGHT", config, "LEFT", -2, 0)
        reycoin.toolSource = options.page.reyCoinToggle
        reycoin:SetScript("OnClick", function()
            if options.page.reyCoinSolo then options.page.reyCoinPanel:Hide(); options.page.reyCoinSolo = false end
            controller.ReanchorPanels()
            local handler = options.page.reyCoinToggle:GetScript("OnClick")
            if handler then handler() end
        end)
        sr = UI.CreateGoldToolbarButton(window, "import")
        rules = UI.CreateGoldToolbarButton(window, "rules")
        rules:SetPoint("RIGHT", reycoin, "LEFT", -2, 0); sr:SetPoint("RIGHT", rules, "LEFT", -2, 0)
        newRoll=UI.CreateGoldToolbarButton(window,"dice")
        newRoll:SetPoint("RIGHT",sr,"LEFT",-2,0)
        UI.AttachTooltip(newRoll,"New Roll","Link an item and choose who may roll and which roll types are allowed.")
        newRoll:SetScript("OnClick",function() if Raider.Modules.MasterLootWindow then Raider.Modules.MasterLootWindow.OpenNewRollDialog() end end)
        UI.AttachTooltip(sr, "SR", "Import SR or share the SR link.")
        UI.AttachTooltip(rules, "Loot Rules", "Set or share loot rules.")
        title = UI.CreateHeading(window, "Loot Master Mode", 3, "gold", "lootmaster")
        title:SetText("Loot Master Mode"); title:SetPoint("TOPLEFT", window, "TOPLEFT", 6, -6)
        title:SetJustifyH("LEFT"); title:SetJustifyV("MIDDLE"); title:SetHeight(18)
        controller.title = title; controller.configButton = config; controller.reycoinButton = reycoin
        local controls = options.page.refreshControls
        BuildMenu(sr, {"Import SR", "Share SR Link"}, {controls.import, controls.shareSr})
        BuildMenu(rules, {"Set Loot Rules", "Share Loot Rules"}, {controls.lootRules, controls.sendLootRules})
        controller.srButton = sr; controller.rulesButton = rules
        controller.newRollButton = newRoll
        grip = UI.CreateResizeGrip(window)
        grip:ClearAllPoints(); grip:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -6, 6)
        controller.resizeGrip = grip
        grip:SetScript("OnMouseDown", function() window:StartSizing("BOTTOMRIGHT") end)
        grip:SetScript("OnMouseUp", function() window:StopMovingOrSizing(); SaveGeometry(); controller.Refresh() end)
        grip:SetScript("OnHide", function() window:StopMovingOrSizing() end)
        controller.closeButton = close; controller.minimizeButton = minimize
    end

    controller.Close = function()
        SaveGeometry(); HideMenus(); controller.closePanels()
        alphaWatcher:Hide(); alphaWatcher:SetScript("OnUpdate", nil)
        window:Hide()
        if options.page.lifecycle then options.page.lifecycle:SyncTrackingSetting(); options.page.lifecycle:CancelRosterUpdate() end
    end
    controller.IsVisible = function() return window:IsVisible() end
    controller.resetOnLoad = function()
        Raider.lootMasterMode = false; Raider.lootMasterMinimized = false
    end
    controller.toggle = function()
        if options.page.reyCoinSolo then options.page.reyCoinPanel:Hide(); options.page.reyCoinSolo = false end
        controller.ReanchorPanels()
        Build()
        if window:IsVisible() then
            if window.minimized then controller.toggleMinimize() end
            window:Raise(); return
        end
        local settings = options.getSettings()
        window.minimized = false
        window:SetMinResize(300, 140); window:SetMaxResize(900, 760)
        window:SetWidth(math.max(300, math.min(900, tonumber(settings.lootMasterWidth) or 400)))
        window:SetHeight(math.max(140, math.min(760, tonumber(settings.lootMasterHeight) or 210)))
        window:ClearAllPoints()
        if tonumber(settings.lootMasterLeft) and tonumber(settings.lootMasterBottom) then
            window:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", settings.lootMasterLeft, settings.lootMasterBottom)
        else window:SetPoint("CENTER", UIParent, "CENTER", 0, 0) end
        compact:Show(); grip:Show(); UI.SetWindowButtonAction(minimize, "minimize")
        window:Show()
        if options.page.lifecycle then options.page.lifecycle:SyncTrackingSetting() end
        controller.Refresh()
    end
    controller.toggleMinimize = function()
        if not window:IsVisible() then return end
        HideMenus(); controller.closePanels()
        if window.minimized then
            window.minimized = false; window:SetMinResize(300, 140)
            window:SetHeight(window.expandedHeight or 210); compact:Show(); grip:Show()
            UI.SetWindowButtonAction(minimize, "minimize")
        else
            SaveGeometry(); window.expandedHeight = window:GetHeight(); window.minimized = true
            window:SetMinResize(300, UI.Window.MinimizedHeight); compact:Hide(); grip:Hide(); window:SetHeight(UI.Window.MinimizedHeight)
            UI.SetWindowButtonAction(minimize, "maximize")
        end
        controller.Refresh()
    end
    window:SetScript("OnDragStart", function() window:StartMoving() end)
    window:SetScript("OnDragStop", function() window:StopMovingOrSizing(); controller.ReanchorPanels(); SaveGeometry() end)
    window:SetScript("OnSizeChanged", function() controller.Refresh() end)
    window:SetScript("OnHide", function()
        window:StopMovingOrSizing(); HideMenus(); controller.closePanels()
        alphaWatcher:Hide(); alphaWatcher:SetScript("OnUpdate", nil)
    end)
    UI.RegisterSkinCallback(function() controller.Refresh() end)
    options.page.lootMasterController = controller
    return controller
end

function RaidManagement.AttachActionHandlers(options)
    options.page.getSoftReserveRules = options.getRules
    local controls = options.page.refreshControls
    local contestedItemsDialog = RaidManagement.CreateHighlyContestedItemsDialog(options)
    options.openHighlyContestedItems = function() contestedItemsDialog:OpenItems() end
    local importDialog = RaidManagement.CreateSoftReserveImportDialog(options)
    local lootRulesDialog = RaidManagement.CreateLootRulesDialog(options)
    local selectedRaidName = "Molten Core"
    local failedCancellationId, failedCancellationToken, failedOperationReason, failedCancellationMessage
    local function CleanupMessage(reason)
        return failedOperationReason .. " Cleanup failed: " .. (reason or "Unable to cancel the pending scan. Please try again.")
    end
    local function RetryFailedCancellation()
        if not failedCancellationId then return true end
        -- Only this dialog's failed rollback is ours to retry. A later session
        -- may already have committed or replaced the original pending handle.
        if Raider.pendingRaidSessionId ~= failedCancellationId or options.getPendingRaidToken
            and options.getPendingRaidToken() ~= failedCancellationToken then
            failedCancellationId, failedCancellationToken, failedOperationReason, failedCancellationMessage = nil, nil, nil, nil
            return true
        end
        local cancelled, reason = options.cancelPendingRaidScan()
        if cancelled == false then
            failedCancellationMessage = CleanupMessage(reason)
            return false, failedCancellationMessage
        end
        failedCancellationId, failedCancellationToken, failedOperationReason, failedCancellationMessage = nil, nil, nil, nil
        return true
    end
    local newRaidDialog
    newRaidDialog = Raider.UI.ComponentsAPI.CreateTextPrompt("BootyRaiderNewRaidDialog", "Start New Raid", "Unique raid ID", "Start", function(value)
        local cleaned, cleanupFailure = RetryFailedCancellation()
        if cleaned == false then return false, cleanupFailure end
        value = string.gsub(tostring(value or ""), "^%s+", ""); value = string.gsub(value, "%s+$", "")
        if value == "" then return false, "Raid ID is required." end
        if options.raidIdExists(value) then return false, "This raid ID already exists." end
        local priorPendingId = Raider.pendingRaidSessionId
        local started, startFailure = options.startNewRaid(value, selectedRaidName, newRaidDialog.raidSync:GetChecked() and true or false)
        if started == false then
            local message = startFailure or "Finish the current session or scan first."
            if not priorPendingId and Raider.pendingRaidSessionId == value then
                failedCancellationId, failedOperationReason, failedCancellationMessage = value, message, message
                failedCancellationToken = options.getPendingRaidToken and options.getPendingRaidToken()
            end
            return false, message
        end
        local scanned, scanFailure = options.requestRosterScan("raid")
        if scanned == false then
            local message = scanFailure or "The scan could not start. Please try again."
            if options.cancelPendingRaidScan then
                local pendingId = Raider.pendingRaidSessionId
                local cancelled, cancellationFailure = options.cancelPendingRaidScan()
                if cancelled == false then
                    failedCancellationId, failedOperationReason = pendingId, message
                    failedCancellationToken = options.getPendingRaidToken and options.getPendingRaidToken()
                    failedCancellationMessage = CleanupMessage(cancellationFailure)
                    message = failedCancellationMessage
                end
            end
            options.refresh()
            return false, message
        end
        controls.scan:Hide(); controls.status:SetText("Scanning raid...")
        return true
    end)
    newRaidDialog:SetScript("OnHide", function()
        local cleaned, message = RetryFailedCancellation()
        if cleaned == false then newRaidDialog.message:SetText(message); newRaidDialog.message:SetTextColor(1, 0.25, 0.2) end
    end)
    local openNewRaidDialog = newRaidDialog.Open
    newRaidDialog.Open = function(self)
        self.raidSync:SetChecked(true)
        openNewRaidDialog(self)
        if failedCancellationMessage then self.message:SetText(failedCancellationMessage); self.message:SetTextColor(1, 0.25, 0.2) end
    end
    newRaidDialog:SetHeight(220)
    newRaidDialog.raidSync=Raider.UI.ComponentsAPI.CreateCheckButton(nil,newRaidDialog,"UICheckButtonTemplate")
    newRaidDialog.raidSync:SetWidth(22);newRaidDialog.raidSync:SetHeight(22);newRaidDialog.raidSync:SetPoint("TOPLEFT",newRaidDialog,"TOPLEFT",18,-142);newRaidDialog.raidSync:SetChecked(true)
    newRaidDialog.raidSync.label=Raider.UI.ComponentsAPI.CreateLabel(newRaidDialog,nil,"OVERLAY","GameFontHighlightSmall")
    newRaidDialog.raidSync.label:SetPoint("LEFT",newRaidDialog.raidSync,"RIGHT",3,0);newRaidDialog.raidSync.label:SetText("Raid sync")
    Raider.UI.ComponentsAPI.AttachTooltip(newRaidDialog.raidSync,"Raid sync","Share this raid and its CSR data with authorized officers. Uncheck to keep it local. You can enable synchronization later.")
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(newRaidDialog, options.page) end
    Raider.UI.ComponentsAPI.SetHeadingIcon(newRaidDialog.title,"raids")
    newRaidDialog.raidLabel = Raider.UI.ComponentsAPI.CreateLabel(newRaidDialog, nil, "OVERLAY", "GameFontHighlightSmall")
    newRaidDialog.raidLabel:SetPoint("TOPLEFT", newRaidDialog, "TOPLEFT", 18, -91); newRaidDialog.raidLabel:SetText("Raid Type")
    newRaidDialog.raidSelect = Raider.UI.ComponentsAPI.CreateDropdownButton(newRaidDialog, nil, selectedRaidName, 180)
    newRaidDialog.raidSelect:SetPoint("TOPLEFT", newRaidDialog, "TOPLEFT", 18, -108)
    newRaidDialog.raidPanel = Raider.UI.ComponentsAPI.CreateDropdownPanel(newRaidDialog, newRaidDialog.raidSelect, 180, 148, 10)
    local raidNames = Raider.Services.RaidStatistics.GetRaidNames()
    local raidNameIndex
    for raidNameIndex = 1, table.getn(raidNames) do
        local option = Raider.UI.ComponentsAPI.CreateButton(newRaidDialog.raidPanel, nil, raidNames[raidNameIndex], 164, 20)
        option:SetPoint("TOPLEFT", newRaidDialog.raidPanel, "TOPLEFT", 8, -8 - ((raidNameIndex - 1) * 22)); option.raidName = raidNames[raidNameIndex]
        option:SetScript("OnClick", function() selectedRaidName = this.raidName; newRaidDialog.raidSelect.label:SetText(selectedRaidName); newRaidDialog.raidPanel:Hide() end)
    end
    newRaidDialog.raidSelect:SetScript("OnClick", function() if newRaidDialog.raidPanel:IsVisible() then newRaidDialog.raidPanel:Hide() else newRaidDialog.raidPanel:Show() end end)
    local pendingShareAction = nil
    local shareSrDialog = Raider.UI.ComponentsAPI.CreateTextPrompt("BootyRaiderShareSrDialog", "Share SR Link", "SR URL", "Save", function(value)
        value = string.gsub(tostring(value or ""), "^%s+", ""); value = string.gsub(value, "%s+$", "")
        if value == "" then return false, "SR URL is required." end
        if not options.setSrUrl(value) then return false, "Unable to save the SR URL." end
        local action = pendingShareAction or options.shareSrUrl
        local accepted, message = action(value)
        if accepted then pendingShareAction = nil end
        return accepted, message
    end, 500)
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(shareSrDialog, options.page) end
    Raider.UI.ComponentsAPI.SetHeadingIcon(shareSrDialog.title,"link")
    local function ShareWithUrl(action)
        local url = options.getSrUrl()
        if url and url ~= "" then
            local sent, message = action(url)
            if sent then options.printMessage("Soft Reserve link shared in Raid Warning.") end
            return sent, message
        end
        pendingShareAction = action; shareSrDialog:Open(); return true
    end
    options.page.pingMissingSoftReserves = function()
        local attendance = options.getAttendance()
        local missingNames = Raider.Services.Raid.GetSoftReserveIssues(attendance, options.getRules()).missingNames
        if table.getn(missingNames) == 0 then return end
        ShareWithUrl(function(url)
            local sent, message = options.shareMissingSrNames(missingNames)
            if not sent then return false, message end
            return options.shareSrUrl(url)
        end)
    end
    options.page.lootRulesDialog = lootRulesDialog
    options.page.contestedItemsDialog = contestedItemsDialog
    options.page.softReserveImportDialog = importDialog
    options.page.getRaidHistory = options.getRaidHistory
    local editRaidDialog = Raider.Modules.RaidEdit.Create("BootyRaiderEditRaidDialog", options.page, options.updateRaidMetadata,
        function(previousId, nextId)
            if options.page.selectedRaidHistoryId == previousId then options.page.selectedRaidHistoryId = nextId end
            RaidManagement.ShowRaidHistoryControls(options.page, controls, options.isInRaid())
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
                RaidManagement.ShowRaidHistoryControls(options.page, controls, options.isInRaid())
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
            RaidManagement.ShowRaidHistoryControls(options.page, controls, options.isInRaid())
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
    local liveLoadDialog = Raider.UI.ComponentsAPI.Window.CreateProjectConfirmation("BootyRaiderLiveLoad", "Live Tracking", "Yes", "refresh")
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(liveLoadDialog, options.page) end
    liveLoadDialog.no:SetText("No")
    liveLoadDialog.close:Hide()
    local function StopLoadedTracking()
        options.setLiveTracking(false)
        if Raider.Database.SetSetting then Raider.Database.SetSetting("raidLiveTrackingEnabled", false) end
        controls.refreshButton:SetInactive(false)
        options.refresh()
    end
    local function OfferCurrentRaidRefresh()
        if not options.isInRaid() or (options.getAttendance() and options.getAttendance().syncEnded) then return end
        liveLoadDialog:Open("Refresh members from your current raid? This replaces the member list. Matching members keep their loot and SR. Choose No to keep the current data.", function()
            if options.acceptLoadedRaid and options.acceptLoadedRaid()==false then
                if Raider.Runtime and Raider.Runtime.Print then Raider.Runtime.Print("The current raid roster is not ready. Try Record raid events again in a moment.") end
                return
            end
            local updated
            if options.refreshCurrentRaid then updated = options.refreshCurrentRaid()
            else options.saveRaidRoster(); options.setHistoricalLoaded(false); updated = true end
            if updated == false then
                if Raider.Runtime and Raider.Runtime.Print then Raider.Runtime.Print("The current raid roster is not ready. Try Record raid events again in a moment.") end
                return
            end
            Raider.Database.SetSetting("raidLiveTrackingEnabled", true); options.setLiveTracking(true); options.refresh()
        end, StopLoadedTracking)
    end
    options.page.OfferCurrentRaidRefresh = OfferCurrentRaidRefresh
    local function LoadSelectedRaid()
        if not options.page.selectedRaidHistoryId then return false end
        local resumeTracking = Raider.Database.GetSetting("raidLiveTrackingEnabled")
        local function Loaded(attendance,reason)
            if not attendance then if reason and Raider.Runtime and Raider.Runtime.Print then Raider.Runtime.Print(reason) end;options.refresh();return end
            if resumeTracking then Raider.Database.SetSetting("raidLiveTrackingEnabled", false); options.setLiveTracking(false) end
            RaidManagement.ResetIssueAttention(options.page)
            options.beginRaidSession()
            if options.acceptLoadedRaid then options.acceptLoadedRaid() end
            options.setHistoricalLoaded(true); options.setScanReady(true); options.refresh()
            if resumeTracking and not (options.getAttendance() and options.getAttendance().syncEnded) and not (options.hasPendingRaidTransition and options.hasPendingRaidTransition()) then
                options.setLiveTracking(false)
                liveLoadDialog:Open("Do you want to refresh saved raid data with current raid? Pressing No turns off Live Tracking option in Settings. Remember to turn it on if desired.", function()
                    options.saveRaidRoster(); options.setHistoricalLoaded(false); Raider.Database.SetSetting("raidLiveTrackingEnabled", true); options.setLiveTracking(true); options.refresh()
                end, StopLoadedTracking)
            end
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
    controls.searchBox:SetScript("OnTextChanged", function() options.refresh() end)
    Raider.UI.ComponentsAPI.AttachPlaceholder(controls.searchBox,"Search...")
    controls.refreshButton:SetScript("OnClick", function()
        if this.inactive or BootyRaiderDB.raidLiveTrackingEnabled or not options.isInRaid() then return end
        if options.hasPendingRaidTransition and options.hasPendingRaidTransition() then
            options.page.ShowSessionTransitionPrompt("different-raid-context|refresh")
            return
        end
        this:SetInactive(true)
        if options.refreshCurrentRaid then options.refreshCurrentRaid() else options.saveRaidRoster() end
        options.setScanReady(true); options.refresh()
        this:SetInactive(BootyRaiderDB.raidLiveTrackingEnabled)
    end)
    controls.scan:SetScript("OnClick", function()
        newRaidDialog:Open()
    end)
    controls.testRaid:SetScript("OnClick", function()
        options.startTestRaid(); options.beginRaidSession(); options.setHistoricalLoaded(false); options.setScanReady(true); options.refresh()
    end)
    local sessionPrompt
    local saveDialog = Raider.UI.ComponentsAPI.CreateContainer("BootyRaiderSaveRaidSessionDialog", UIParent)
    saveDialog:SetWidth(340); saveDialog:SetHeight(250); saveDialog:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
    saveDialog:EnableMouse(true)
    Raider.UI.ComponentsAPI.ApplyInsetSurface(saveDialog, "dialog")
    if saveDialog.SetClampedToScreen then saveDialog:SetClampedToScreen(true) end
    saveDialog.title = Raider.UI.ComponentsAPI.CreateHeading(saveDialog, "", 1, "gold", "save")
    saveDialog.title:SetPoint("TOPLEFT", saveDialog, "TOPLEFT", 18, -17); saveDialog.title:SetText("Save Raid")
    local function CreateSaveCheckbox(label, y)
        local checkbox = Raider.UI.ComponentsAPI.CreateCheckButton(nil, saveDialog, "UICheckButtonTemplate")
        checkbox:SetPoint("TOPLEFT", saveDialog, "TOPLEFT", 18, y); checkbox:SetWidth(22); checkbox:SetHeight(22)
        checkbox.label = Raider.UI.ComponentsAPI.CreateLabel(saveDialog, nil, "OVERLAY", "GameFontHighlightSmall")
        checkbox.label:SetPoint("LEFT", checkbox, "RIGHT", 3, 0); checkbox.label:SetText(label)
        return checkbox
    end
    Raider.UI.ComponentsAPI.Window.StyleProjectDialog(saveDialog)
    saveDialog.idLabel=Raider.UI.ComponentsAPI.CreateLabel(saveDialog,nil,"OVERLAY","GameFontHighlightSmall");saveDialog.idLabel:SetPoint("TOPLEFT",saveDialog,"TOPLEFT",18,-42);saveDialog.idLabel:SetText("Raid ID")
    saveDialog.raidId=Raider.UI.ComponentsAPI.CreateFramedEditBox(saveDialog,nil,190);saveDialog.raidId:SetPoint("LEFT",saveDialog.idLabel,"RIGHT",8,0);saveDialog.raidId:SetMaxLetters(80)
    saveDialog.error=Raider.UI.ComponentsAPI.CreateLabel(saveDialog,nil,"OVERLAY","GameFontHighlightSmall");saveDialog.error:SetPoint("TOPLEFT",saveDialog,"TOPLEFT",18,-68);saveDialog.error:SetWidth(264);saveDialog.error:SetTextColor(1,0.35,0.30);saveDialog.error:Hide()
    saveDialog.statistics = CreateSaveCheckbox("Save raid statistics", -88)
    saveDialog.attendance = CreateSaveCheckbox("Save attendance", -116)
    saveDialog.csr = CreateSaveCheckbox("Save CSR", -144)
    saveDialog.endTimeLabel = Raider.UI.ComponentsAPI.CreateLabel(saveDialog,nil,"OVERLAY","GameFontHighlightSmall")
    saveDialog.endTimeLabel:SetPoint("TOPLEFT",saveDialog,"TOPLEFT",18,-70); saveDialog.endTimeLabel:SetText("Raid end time:")
    saveDialog.raidEndTime = Raider.UI.ComponentsAPI.CreateFramedEditBox(saveDialog,nil,180)
    saveDialog.raidEndTime:SetPoint("LEFT",saveDialog.endTimeLabel,"RIGHT",8,0);saveDialog.raidEndTime:SetMaxLetters(19);saveDialog.raidEndTime:SetAutoFocus(false)
    saveDialog.endTimeCheck = CreateSaveCheckbox("Save raid end time", -70)
    local function SyncEndTimeInput()
        local editable = saveDialog.hasEndTime and saveDialog.endTimeCheck:GetChecked()
        Raider.UI.ComponentsAPI.Settings.SetTextFieldEnabled(saveDialog.raidEndTime,editable)
        if saveDialog.hasEndTime and not editable then saveDialog.raidEndTime:SetText(Raider.Services.RaidRes.FormatRaidEndTime(saveDialog.originalEndTime)) end
    end
    saveDialog.endTimeCheck:SetScript("OnClick",SyncEndTimeInput)
    local function SyncAttendanceOption()
        if saveDialog.statistics:GetChecked() then
            saveDialog.attendance:Enable(); saveDialog.attendance.label:SetTextColor(1, 1, 1)
        else
            saveDialog.attendance:Disable(); saveDialog.attendance.label:SetTextColor(0.5, 0.5, 0.5)
        end
    end
    saveDialog.statistics:SetScript("OnClick", SyncAttendanceOption)
    saveDialog.cancel = Raider.UI.ComponentsAPI.CreateButton(saveDialog, nil, "Cancel", 90, 24)
    saveDialog.cancel:SetPoint("BOTTOMLEFT", saveDialog, "BOTTOMLEFT", 12, 12)
    saveDialog.save = Raider.UI.ComponentsAPI.CreateButton(saveDialog, nil, "Save Raid", 112, 24)
    saveDialog.save:SetPoint("BOTTOMRIGHT", saveDialog, "BOTTOMRIGHT", -12, 12)
    local pendingSaveRequest
    local overwriteDialog = Raider.UI.ComponentsAPI.Window.CreateProjectConfirmation("BootyRaiderOverwriteRaid", "Replace Saved Raid", "Replace", "save")
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(overwriteDialog, saveDialog) end
    saveDialog.overwriteDialog = overwriteDialog
    local function CancelPreparedSave()
        if pendingSaveRequest and options.cancelRaidSave then options.cancelRaidSave(pendingSaveRequest.confirmation) end
        pendingSaveRequest = nil
    end
    options.page.CancelSessionSave = function()
        saveDialog.transitionContext = nil
        CancelPreparedSave(); overwriteDialog:Hide(); saveDialog:Hide()
        saveDialog.attendanceOwner = nil
    end
    local function StopEndedTransition()
        if not HandleEndedSession(options, options.getAttendance()) then return false end
        if sessionPrompt then sessionPrompt:Hide() end
        options.page.CancelSessionSave()
        return true
    end
    local overwriteHide = overwriteDialog:GetScript("OnHide")
    overwriteDialog:SetScript("OnHide", function()
        if overwriteHide then overwriteHide() end
        if not overwriteDialog.accepting then CancelPreparedSave() end
    end)
    overwriteDialog.yes:SetScript("OnClick", function()
        local callback = overwriteDialog.onYes
        overwriteDialog.accepting = true; overwriteDialog:Hide(); overwriteDialog.accepting = nil
        if callback then callback() end
    end)
    local function SaveFailure(message)
        saveDialog.error:SetText(message or "The raid could not be saved."); saveDialog.error:Show()
    end
    local function SubmitSave(request)
        if StopEndedTransition() then return end
        pendingSaveRequest = nil
        local saved, failure = options.saveRaidSession(request)
        if saved == true then saveDialog.transitionContext = nil; saveDialog:Hide()
        else
            if options.cancelRaidSave then options.cancelRaidSave(request.confirmation) end
            SaveFailure(failure)
        end
    end
    local saveHide = saveDialog:GetScript("OnHide")
    saveDialog:SetScript("OnHide", function()
        if saveHide then saveHide() end
        CancelPreparedSave(); overwriteDialog:Hide(); saveDialog.attendanceOwner = nil
    end)
    saveDialog.cancel:SetScript("OnClick", function()
        local transitionContext = saveDialog.transitionContext
        saveDialog:Hide()
        saveDialog.transitionContext = nil
        if transitionContext and not StopEndedTransition() then options.page.ShowSessionTransitionPrompt(transitionContext) end
    end)
    saveDialog.save:SetScript("OnClick", function()
        if StopEndedTransition() then return end
        local raidId=string.gsub(tostring(saveDialog.raidId:GetText() or ""),"^%s+","");raidId=string.gsub(raidId,"%s+$","")
        if raidId=="" then saveDialog.error:SetText("Raid ID is required.");saveDialog.error:Show();return end
        if not Raider.Services.RaidSession.IsSameRecording(saveDialog.attendanceOwner, options.getAttendance()) then
            SaveFailure("The active raid changed. Reopen Save Raid before saving."); return
        end
        local saveStatistics = saveDialog.statistics:GetChecked() and true or false
        local saveAttendance = saveStatistics and saveDialog.attendance:GetChecked() and true or false
        local saveCSR = saveDialog.csr:GetChecked() and true or false
        local modifyEnd = saveDialog.hasEndTime and saveDialog.endTimeCheck:GetChecked() and true or false
        local endedAt
        if modifyEnd then
            local message
            endedAt,message = Raider.Services.RaidRes.ParseRaidEndTime(saveDialog.raidEndTime:GetText())
            if not endedAt then SaveFailure(message);return end
        end
        CancelPreparedSave()
        local request, exists = options.prepareRaidSave({raidId=raidId,saveRaidStatistics=saveStatistics,saveAttendance=saveAttendance,saveCSR=saveCSR,
            saveRaidEndTime=not saveDialog.hasEndTime and saveDialog.endTimeCheck:GetChecked() and true or false,
            modifyRaidEndTime=modifyEnd,endedAt=endedAt,endSession=saveDialog.endSession})
        if not request then SaveFailure(exists); return end
        pendingSaveRequest = request
        if exists then
            overwriteDialog:Open("Raid with '" .. request.raidId .. "' already exists. Are you sure you want to override it?", function()
                local confirmed = pendingSaveRequest
                if not confirmed then return end
                confirmed.overwrite = true; SubmitSave(confirmed)
            end, CancelPreparedSave)
        else SubmitSave(request) end
    end)
    saveDialog.Open = function(self)
        self.save:SetText(self.endSession and "End & Save" or "Save")
        self.title:SetText(self.endSession and "End & Save" or "Save Raid")
        CancelPreparedSave(); overwriteDialog:Hide()
        local attendance=options.getAttendance and options.getAttendance()
        self.attendanceOwner=attendance
        local flags=attendance and attendance.saveOptions
        self.originalEndTime=attendance and tonumber(attendance.endedAt)
        self.hasEndTime=not self.endSession and self.originalEndTime~=nil
        local offset=self.hasEndTime and 28 or 0
        self:SetHeight(250+offset)
        self.endTimeCheck:ClearAllPoints();self.endTimeCheck:SetPoint("TOPLEFT",self,"TOPLEFT",18,-70-offset)
        self.endTimeCheck.label:SetText(self.endSession and "End session for all officers" or self.hasEndTime and "Modify raid end time" or "Save raid end time")
        self.endTimeCheck:SetChecked(self.endSession or not self.hasEndTime and attendance and not attendance._loadedSnapshotId)
        Raider.UI.ComponentsAPI.SetButtonEnabled(self.endTimeCheck,not self.endSession)
        if self.hasEndTime then self.endTimeLabel:Show();self.raidEndTime:Show() else self.endTimeLabel:Hide();self.raidEndTime:Hide() end
        self.error:ClearAllPoints();self.error:SetPoint("TOPLEFT",self,"TOPLEFT",18,-98-offset);self.error:SetWidth(304);self.error:SetHeight(22)
        self.statistics:ClearAllPoints();self.statistics:SetPoint("TOPLEFT",self,"TOPLEFT",18,-126-offset)
        self.attendance:ClearAllPoints();self.attendance:SetPoint("TOPLEFT",self,"TOPLEFT",18,-154-offset)
        self.csr:ClearAllPoints();self.csr:SetPoint("TOPLEFT",self,"TOPLEFT",18,-182-offset)
        SyncEndTimeInput()
        self.statistics:SetChecked(not flags or flags.saveRaidStatistics); self.attendance:SetChecked(not flags or flags.saveAttendance); self.csr:SetChecked(not flags or flags.saveCSR)
        self.raidId:SetText(attendance and (attendance.snapshotId or (attendance.softReserveImport and attendance.softReserveImport.id)) or "")
        self.error:Hide();SyncAttendanceOption(); self:Show();self.raidId:SetFocus();self.raidId:HighlightText()
    end
    options.page.OpenSaveDialog = function(contextKey, endSession)
        if StopEndedTransition() then return end
        saveDialog.transitionContext=contextKey;saveDialog.endSession=endSession==true;saveDialog:Open()
    end
    saveDialog:Hide()
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.Register(saveDialog, {owner = options.page}) end
    options.page.saveSessionDialog = saveDialog
    controls.export:SetScript("OnClick", function()
        if options.isTestRaid and options.isTestRaid() then return end
        options.page.OpenSaveDialog(nil,false)
    end)
    controls.addStatistics:Hide()
    local leaveDialog = Raider.UI.ComponentsAPI.Window.CreateProjectConfirmation("BootyRaiderLeaveSessionDialog", "Leave Session", "Leave", "quit")
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(leaveDialog, options.page) end
    options.page.quitDialog = leaveDialog
    controls.leave:SetScript("OnClick", function()
        leaveDialog:Open("Leave this session on your character? Other officers can continue. No new snapshot will be created.", function()
            local ok,reason=options.quitRaidSession(true)
            if ok==false then Raider.Runtime.Print(reason or "Could not leave the session.");return end
            RaidManagement.ResetIssueAttention(options.page);options.refresh()
        end)
    end)
    controls.quit:SetScript("OnClick", function()
        if options.isTestRaid and options.isTestRaid() then options.quitRaidSession(true);options.refresh();return end
        options.page.OpenSaveDialog(nil,true)
    end)

    sessionPrompt = Raider.UI.ComponentsAPI.CreateContainer("BootyRaiderRaidSessionPrompt", UIParent)
    sessionPrompt:SetWidth(390); sessionPrompt:SetHeight(150); sessionPrompt:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
    sessionPrompt:EnableMouse(true)
    Raider.UI.ComponentsAPI.ApplyInsetSurface(sessionPrompt, "dialog")
    if sessionPrompt.SetClampedToScreen then sessionPrompt:SetClampedToScreen(true) end
    local promptTitle = Raider.UI.ComponentsAPI.CreateHeading(sessionPrompt, "", 1, "gold", "raids")
    sessionPrompt.title = promptTitle
    promptTitle:SetPoint("TOPLEFT", sessionPrompt, "TOPLEFT", 18, -16); promptTitle:SetText("Raid session is still active")
    local promptText = Raider.UI.ComponentsAPI.CreateLabel(sessionPrompt, nil, "OVERLAY", "GameFontHighlight")
    promptText:SetPoint("TOPLEFT", promptTitle, "BOTTOMLEFT", 0, -12); promptText:SetWidth(350); promptText:SetJustifyH("LEFT")
    promptText:SetText("You left the raid context. Do you want to continue this session or end and save it?")
    local continueButton = Raider.UI.ComponentsAPI.CreateButton(sessionPrompt, nil, "Continue Session", 132, 24)
    local saveButton = Raider.UI.ComponentsAPI.CreateButton(sessionPrompt, nil, "End & Save", 112, 24)
    saveButton:SetPoint("BOTTOMLEFT", sessionPrompt, "BOTTOMLEFT", 48, 18)
    continueButton:SetPoint("LEFT", saveButton, "RIGHT", 18, 0)
    local closeButton = Raider.UI.ComponentsAPI.CreateWindowButton(sessionPrompt, nil, "close")
    sessionPrompt.close = closeButton
    closeButton:SetPoint("TOPRIGHT", sessionPrompt, "TOPRIGHT", -10, -10)
    Raider.UI.ComponentsAPI.AttachTooltip(closeButton, "Not now", "Keep the session data and pause tracking until you choose what to do.")
    Raider.UI.ComponentsAPI.Window.StyleProjectDialog(sessionPrompt)
    promptTitle:SetHeight(16); promptTitle:SetJustifyV("MIDDLE")
    promptText:ClearAllPoints(); promptText:SetPoint("TOPLEFT", sessionPrompt.projectDivider, "BOTTOMLEFT", 6, -10)
    promptText:SetPoint("TOPRIGHT", sessionPrompt.projectDivider, "BOTTOMRIGHT", -6, -10)
    promptText:SetHeight(48); promptText:SetJustifyV("TOP")
    sessionPrompt.continueButton, sessionPrompt.saveButton, sessionPrompt.closeButton = continueButton, saveButton, closeButton
    sessionPrompt:Hide()
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.Register(sessionPrompt, {owner = options.page}) end
    continueButton:SetScript("OnClick", function()
        if StopEndedTransition() then return end
        sessionPrompt:Hide()
        if options.continueRaidSession then options.continueRaidSession(sessionPrompt.contextKey) end
        if sessionPrompt.contextKey and string.find(sessionPrompt.contextKey, "different-raid-context|", 1, true) == 1 then OfferCurrentRaidRefresh() end
    end)
    saveButton:SetScript("OnClick", function()
        if StopEndedTransition() then return end
        sessionPrompt:Hide()
        options.page.OpenSaveDialog(sessionPrompt.contextKey,true)
    end)
    closeButton:SetScript("OnClick", function()
        if StopEndedTransition() then return end
        sessionPrompt:Hide()
        if options.dismissRaidSessionTransition then options.dismissRaidSessionTransition(sessionPrompt.contextKey) end
        options.refresh()
    end)
    options.page.ShowSessionTransitionPrompt = function(contextKey)
        if StopEndedTransition() then return end
        if sessionPrompt:IsVisible() then return end
        sessionPrompt.contextKey = contextKey
        if contextKey and string.find(contextKey, "different-raid-context|", 1, true) == 1 then
            promptText:SetText("You joined a different raid. Continue this session, or save and end it before starting a new one?")
        else promptText:SetText("You left the raid context. Continue this session, or save and end it?") end
        sessionPrompt:Show()
    end
    options.page.HideSessionTransitionPrompt = function() sessionPrompt:Hide() end

    -- The native world event can show this prompt before the Raid view exists.
    -- Keep its pooled window while installing the page-specific callbacks.
    local previousRaidReminder = StaticPopupDialogs["BOOTY_RAIDER_START_RAID_REMINDER"]
    StaticPopupDialogs["BOOTY_RAIDER_START_RAID_REMINDER"] = {
        bootyProjectTitle = "Start Raid", bootyProjectOwner = options.page,
        bootyProjectFrame = previousRaidReminder and previousRaidReminder.bootyProjectFrame,
        text = "You entered a raid instance without an active Raider raid session.",
        button1 = "No", button2 = "Start New Raid",
        OnAccept = function()
            if options.dismissRaidStartReminder then options.dismissRaidStartReminder(options.page.raidStartReminderContext) end
        end,
        OnCancel = function()
            if options.dismissRaidStartReminder then options.dismissRaidStartReminder(options.page.raidStartReminderContext) end
            if options.openRaidManagement then options.openRaidManagement() end
        end,
        timeout = 0, whileDead = 1,
    }
    options.page.ShowRaidStartReminder = function(contextKey)
        options.page.raidStartReminderContext = contextKey
        Raider.UI.ComponentsAPI.ShowOpaquePopup("BOOTY_RAIDER_START_RAID_REMINDER")
    end
    options.page.HideRaidStartReminder = function()
        Raider.UI.ComponentsAPI.HideOpaquePopup("BOOTY_RAIDER_START_RAID_REMINDER")
    end
    controls.session:SetScript("OnClick",function()
        options.page.activeToolMenu=options.page.activeToolMenu~="session" and "session" or nil;options.refresh()
    end)
    controls.raidLeaderTools:SetScript("OnClick", function()
        if options.page.activeToolMenu == "leader" then options.page.activeToolMenu = nil else options.page.activeToolMenu = "leader" end
        options.refresh()
    end)
    controls.lootMasterTools:SetScript("OnClick", function()
        if options.page.activeToolMenu == "loot" then options.page.activeToolMenu = nil else options.page.activeToolMenu = "loot" end
        options.refresh()
    end)
    controls.import:SetScript("OnClick", function()
        importDialog:Open("")
    end)
    controls.shareSr:SetScript("OnClick", function()
        local sent, message = ShareWithUrl(options.shareSrUrl)
        if not sent and message then options.printMessage(message) end
    end)
    controls.lootRules:SetScript("OnClick", function() lootRulesDialog:Open() end)
    controls.sendLootRules:SetScript("OnClick", function()
        local sent, message = Raider.Services.Raid.SendLootRules(options.getRules())
        if not sent and message then options.printMessage(message) end
    end)
    controls.live:SetScript("OnClick", function()
        if options.isTestRaid and options.isTestRaid() then return end
        local historical=Raider.Runtime and Raider.Runtime.historicalLoaded
        if not historical and options.getLiveTracking() then StopLoadedTracking()
        elseif options.isInRaid() then OfferCurrentRaidRefresh() end
    end)
    return RaidManagement.CreateQuickActions(options, LoadSelectedRaid)
end

function RaidManagement.CreateAutoLootControls(page, view)
    local UI = Raider.UI.ComponentsAPI
    local panel = view.lmConfigPanel
    local autoLoot=Raider.Services.AutoLoot
    local names = autoLoot.RarityNames
    local selected = {}
    local function Apply()
        if Raider.Modules.MasterLootWindow and Raider.Modules.MasterLootWindow.ApplyAutoLootSetting then Raider.Modules.MasterLootWindow.ApplyAutoLootSetting() end
    end
    local modeLabel, mode = UI.CreateChoiceField({ parent = panel, x = 8, y = -34,
        label = "LM Auto Loot:", buttonOffset = 134, width = 184, height = 76,
        initialText = "Off", firstY = -8, step = 20,
        choices = autoLoot.ModeChoices,
        getValue = function() return Raider.Database.GetSetting("lmAutoLootMode") end,
        onSelect = function(value)
            Raider.Database.SetSetting("lmAutoLootMode", value)
            Raider.Database.SetSetting("lmAutoLoot", value == "auto")
        end, onChanged = Apply,
    })
    view.lmAutoLoot = mode; page.lmAutoLoot = mode
    local label = UI.CreateComponentLabel(panel, "Auto Loot Rarity:", "white")
    label:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -64)
    local rarity = UI.CreateDropdownButton(panel, nil, "", 184)
    rarity:SetPoint("TOPLEFT", panel, "TOPLEFT", 142, -64)
    local choices = UI.CreateDropdownPanel(panel, rarity, 184, 138, 20)
    local function RefreshRarity()
        local mask = Raider.Database.GetSetting("lmAutoLootRarities")
        local index
        for index = 1, table.getn(names) do
            selected[names[index]] = math.mod(math.floor(mask / (2 ^ (index - 1))), 2) == 1
        end
        UI.FilterPanel.SetCaption(rarity,names,selected)
    end
    local function SaveRarity()
        local mask, index = 0, nil
        for index = 1, table.getn(names) do if selected[names[index]] then mask = mask + 2 ^ (index - 1) end end
        Raider.Database.SetSetting("lmAutoLootRarities", mask); RefreshRarity(); Apply()
    end
    local showMode = mode:GetScript("OnClick")
    mode:SetScript("OnClick", function() choices:Hide(); showMode() end)
    rarity:SetScript("OnClick", function()
        if choices:IsVisible() then choices:Hide() else
            mode.panel:Hide(); RefreshRarity()
            UI.FilterPanel.Refresh(choices, names, selected, SaveRarity, false, true)
            for index = 1, table.getn(names) do
                local red, green, blue = GetItemQualityColor(index - 1)
                choices.options[index].label:SetTextColor(red, green, blue)
            end
            choices:Show()
        end
    end)
    view.lmAutoLootRarity = rarity; rarity.panel = choices
    local exceptionsLabel = UI.CreateComponentLabel(panel, "Auto Loot Exclusions:", "white")
    exceptionsLabel:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -96)
    local exceptions = UI.CreateTextArea(panel, 324, 76, 2048)
    exceptions:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -116)
    exceptions:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -8, -116)
    exceptions:SetTextInsets(8, 8, 8, 8)
    local tooltipHit = UI.AttachLabelTooltip(panel, exceptionsLabel, "Auto Loot Exclusions:", "Never auto loot matching items; overrides Inclusions. Comma-separated names, case-insensitive. * matches any text: Recipe *, * Coin.")
    exceptions:SetScript("OnTextChanged", function() Raider.Database.SetSetting("lmAutoLootExceptions", this:GetText()) end)
    exceptions:SetScript("OnEditFocusLost", Apply)
    local inclusionsLabel = UI.CreateComponentLabel(panel, "Auto Loot Inclusions:", "white")
    local inclusions = UI.CreateTextArea(panel, 324, 76, 2048)
    inclusions:SetTextInsets(8, 8, 8, 8)
    inclusions:SetScript("OnTextChanged", function() Raider.Database.SetSetting("lmAutoLootInclusions", this:GetText()) end)
    inclusions:SetScript("OnEditFocusLost", Apply)
    local inclusionTooltip = UI.AttachLabelTooltip(panel, inclusionsLabel, "Auto Loot Inclusions", "Auto loot regardless of rarity while enabled. Exclusions win. Comma-separated names, case-insensitive; * matches any text.")
    local exclusionsArea = UI.MakeTextAreaScrollable(exceptions, panel)
    local inclusionsArea = UI.MakeTextAreaScrollable(inclusions, panel)
    local focusDismiss = UI.CreateControl(nil, UIParent)
    focusDismiss:SetAllPoints(UIParent); focusDismiss:EnableMouse(true); focusDismiss:Hide()
    if UI.WindowStack then UI.WindowStack.Attach(focusDismiss, panel, -1) end
    local function ClearTextFocus() exceptions:ClearFocus(); inclusions:ClearFocus(); focusDismiss:Hide() end
    focusDismiss:SetScript("OnMouseDown", ClearTextFocus)
    panel:SetScript("OnMouseDown", ClearTextFocus)
    tooltipHit:SetScript("OnMouseDown", ClearTextFocus); inclusionTooltip:SetScript("OnMouseDown", ClearTextFocus)
    local function FocusText()
        focusDismiss:Show()
    end
    exceptions:SetScript("OnEditFocusGained", FocusText); inclusions:SetScript("OnEditFocusGained", FocusText)
    exceptions:SetScript("OnEditFocusLost", function() focusDismiss:Hide(); Apply() end)
    inclusions:SetScript("OnEditFocusLost", function() focusDismiss:Hide(); Apply() end)
    view.lmAutoLootInclusions = inclusions
    view.lmAutoLootExceptions = exceptions
    view.lmExceptionsTooltip = tooltipHit
    local font, size, flags = view.lmConfigTitle:GetFont()
    modeLabel:SetFont(font, size, flags); label:SetFont(font, size, flags); exceptionsLabel:SetFont(font, size, flags)
    inclusionsLabel:SetFont(font, size, flags)
    view.lmConfigLabels = { modeLabel, label, exceptionsLabel, inclusionsLabel }
    local presetLabel = UI.CreateComponentLabel(panel, "Add Exclusion Preset:", "white")
    presetLabel:SetFont(font, size, flags); table.insert(view.lmConfigLabels, presetLabel)
    presetLabel:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 8, 34)
    local presets = UI.CreateDropdownButton(panel, nil, "None", 184)
    presets:SetPoint("LEFT", presetLabel, "LEFT", 134, 0)
    local presetPanel = UI.CreateDropdownPanel(panel, presets, 184, 138, 20)
    presets.panel = presetPanel; view.lmExceptionPresets = presets
    local inclusionPresetLabel=UI.CreateComponentLabel(panel,"Add Inclusion Preset:","white")
    inclusionPresetLabel:SetFont(font,size,flags);table.insert(view.lmConfigLabels,inclusionPresetLabel)
    local inclusionPresets=UI.CreateDropdownButton(panel,nil,"None",184)
    local inclusionPresetPanel=UI.CreateDropdownPanel(panel,inclusionPresets,184,138,20)
    inclusionPresets.panel=inclusionPresetPanel;view.lmInclusionPresets=inclusionPresets
    local function StylePanels()
        UI.Window.ApplyProjectSurface(presetPanel); UI.Window.ApplyProjectSurface(inclusionPresetPanel); UI.Window.ApplyProjectSurface(mode.panel)
    end
    StylePanels(); UI.RegisterSkinCallback(StylePanels)
    presetPanel.contentPadding = 4
    inclusionPresetPanel.contentPadding=4
    local optionIndex
    mode.panel:SetHeight(70)
    for optionIndex = 1, table.getn(mode.panel.options) do
        local option = mode.panel.options[optionIndex]
        option:ClearAllPoints(); option:SetPoint("TOPLEFT", mode.panel, "TOPLEFT", 4, -4 - (optionIndex - 1) * 22)
        option:SetPoint("TOPRIGHT", mode.panel, "TOPRIGHT", -4, -4 - (optionIndex - 1) * 22)
    end
    local function LayoutConfig()
        local width = math.max(94, panel:GetWidth() - 150)
        mode:ClearAllPoints(); mode:SetPoint("TOPLEFT", panel, "TOPLEFT", 142, -34)
        mode:SetWidth(width); rarity:SetWidth(width); presets:SetWidth(width)
        presets:ClearAllPoints(); presets:SetPoint("TOPLEFT", panel, "TOPLEFT", 160, -94); presets:SetWidth(math.max(84,panel:GetWidth()-168))
        local areaHeight = math.max(64, (panel:GetHeight() - 218) / 2)
        inclusionPresets:ClearAllPoints();inclusionPresets:SetPoint("TOPLEFT",panel,"TOPLEFT",160,-154-areaHeight)
        inclusionPresets:SetWidth(math.max(84,panel:GetWidth()-168))
        for _, pair in ipairs({{modeLabel,mode},{label,rarity},{presetLabel,presets},{inclusionPresetLabel,inclusionPresets}}) do
            local caption,field=pair[1],pair[2]
            caption:ClearAllPoints();caption:SetPoint("RIGHT",field,"LEFT",-8,0)
            caption:SetWidth((pair[1]==presetLabel or pair[1]==inclusionPresetLabel) and 144 or 126);caption:SetHeight(field:GetHeight());caption:SetJustifyH("LEFT");caption:SetJustifyV("MIDDLE")
        end
        exceptionsLabel:ClearAllPoints(); exceptionsLabel:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -124)
        exclusionsArea:ClearAllPoints(); exclusionsArea:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -144)
        exclusionsArea:SetWidth(math.max(1,panel:GetWidth()-16)); exclusionsArea:SetHeight(areaHeight)
        inclusionsLabel:ClearAllPoints(); inclusionsLabel:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -184-areaHeight)
        inclusionsArea:ClearAllPoints(); inclusionsArea:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -204-areaHeight)
        inclusionsArea:SetWidth(math.max(1,panel:GetWidth()-16)); inclusionsArea:SetHeight(areaHeight)
        exceptions.LayoutScroll(); inclusions.LayoutScroll()
    end
    panel:SetScript("OnSizeChanged", LayoutConfig)
    LayoutConfig()
    local presetNames, inclusionPresetNames, presetSelected, inclusionSelected = {}, {}, {}, {}
    local function RefreshPresets()
        presetNames=autoLoot.GetPresetNames(Raider.Database.Ensure(),"exclusions")
        inclusionPresetNames=autoLoot.GetPresetNames(Raider.Database.Ensure(),"inclusions")
        autoLoot.MaskSelection(Raider.Database.GetSetting("lmAutoLootPresets"),presetNames,presetSelected)
        autoLoot.MaskSelection(Raider.Database.GetSetting("lmAutoLootInclusionPresets"),inclusionPresetNames,inclusionSelected)
        UI.FilterPanel.SetCaption(presets,presetNames,presetSelected)
        UI.FilterPanel.SetCaption(inclusionPresets,inclusionPresetNames,inclusionSelected)
    end
    local function SavePresets()
        local mask = autoLoot.SelectionMask(presetSelected,presetNames)
        Raider.Database.SetSetting("lmAutoLootPresets", mask)
        local text = Raider.Services.AutoLoot.ApplyPresets(exceptions:GetText(), mask)
        Raider.Database.SetSetting("lmAutoLootExceptions", text); exceptions:SetText(text)
        RefreshPresets(); Apply()
    end
    local function SaveInclusionPresets()
        local mask=autoLoot.SelectionMask(inclusionSelected,inclusionPresetNames)
        Raider.Database.SetSetting("lmAutoLootInclusionPresets",mask)
        local text=autoLoot.ApplyInclusionPresets(inclusions:GetText(),mask)
        Raider.Database.SetSetting("lmAutoLootInclusions",text);inclusions:SetText(text)
        RefreshPresets();Apply()
    end
    presets:SetScript("OnClick", function()
        ClearTextFocus()
        if presetPanel:IsVisible() then presetPanel:Hide() else
            mode.panel:Hide(); choices:Hide(); inclusionPresetPanel:Hide(); RefreshPresets()
            UI.FilterPanel.Refresh(presetPanel, presetNames, presetSelected, SavePresets, false, true); presetPanel:Show()
        end
    end)
    inclusionPresets:SetScript("OnClick",function()
        ClearTextFocus()
        if inclusionPresetPanel:IsVisible() then inclusionPresetPanel:Hide() else
            mode.panel:Hide();choices:Hide();presetPanel:Hide();RefreshPresets()
            UI.FilterPanel.Refresh(inclusionPresetPanel,inclusionPresetNames,inclusionSelected,SaveInclusionPresets,false,true);inclusionPresetPanel:Show()
        end
    end)
    local modeClick, rarityClick = mode:GetScript("OnClick"), rarity:GetScript("OnClick")
    mode:SetScript("OnClick", function() ClearTextFocus(); presetPanel:Hide(); inclusionPresetPanel:Hide(); modeClick() end)
    rarity:SetScript("OnClick", function() ClearTextFocus(); presetPanel:Hide(); inclusionPresetPanel:Hide(); rarityClick() end)
    local shownPresetMask, shownExclusions, shownInclusions, shownInclusionMask, shownDefinitions, shownInclusionDefinitions
    page.RefreshAutoLootConfig = function(force)
        local mask=Raider.Database.GetSetting("lmAutoLootPresets")
        local text=Raider.Database.GetSetting("lmAutoLootExceptions")
        local included=Raider.Database.GetSetting("lmAutoLootInclusions")
        local inclusionMask=Raider.Database.GetSetting("lmAutoLootInclusionPresets")
        local definitions=autoLoot.GetDefinitions(Raider.Database.Ensure(),"exclusions")
        local inclusionDefinitions=autoLoot.GetDefinitions(Raider.Database.Ensure(),"inclusions")
        if force or included~=shownInclusions then
            shownInclusions=included
            if inclusions:GetText()~=included then inclusions:SetText(included) end
        end
        if force or mask~=shownPresetMask or text~=shownExclusions or inclusionMask~=shownInclusionMask or definitions~=shownDefinitions or inclusionDefinitions~=shownInclusionDefinitions then
            shownPresetMask,shownExclusions=mask,text
            shownInclusionMask,shownDefinitions=inclusionMask,definitions
            shownInclusionDefinitions=inclusionDefinitions
            RefreshPresets()
            if presetPanel:IsShown() then UI.FilterPanel.Refresh(presetPanel, presetNames, presetSelected, SavePresets, false, true) end
            if inclusionPresetPanel:IsShown() then UI.FilterPanel.Refresh(inclusionPresetPanel,inclusionPresetNames,inclusionSelected,SaveInclusionPresets,false,true) end
            if exceptions:GetText()~=text then exceptions:SetText(text) end
        end
    end
    panel:SetScript("OnShow", function()
        LayoutConfig()
        if page.lootMasterController then page.lootMasterController.ReanchorPanels() end
        local strata, level = panel:GetFrameStrata(), panel:GetFrameLevel() + 1
        mode:SetFrameStrata(strata); mode:SetFrameLevel(level)
        rarity:SetFrameStrata(strata); rarity:SetFrameLevel(level)
        exceptions:SetFrameStrata(strata); exceptions:SetFrameLevel(level)
        inclusions:SetFrameStrata(strata); inclusions:SetFrameLevel(level + 2)
        exceptions:SetFrameLevel(level + 2)
        exclusionsArea:SetFrameLevel(level); inclusionsArea:SetFrameLevel(level)
        exceptions.viewport:SetFrameLevel(level+1); inclusions.viewport:SetFrameLevel(level+1)
        inclusionTooltip:SetFrameStrata(strata); inclusionTooltip:SetFrameLevel(level)
        tooltipHit:SetFrameStrata(strata); tooltipHit:SetFrameLevel(level)
        presets:SetFrameStrata(strata); presets:SetFrameLevel(level)
        inclusionPresets:SetFrameStrata(strata);inclusionPresets:SetFrameLevel(level)
        page.RefreshAutoLootConfig(true)
        local value = Raider.Database.GetSetting("lmAutoLootMode")
        mode:SetText(value == "auto" and "Auto Loot" or value == "shift" and "Shift Loot" or "Off")
        RefreshRarity(); exceptions:SetText(Raider.Database.GetSetting("lmAutoLootExceptions"))
        inclusions:SetText(Raider.Database.GetSetting("lmAutoLootInclusions"))
    end)
    panel:SetScript("OnHide", function() mode.panel:Hide(); choices:Hide(); presetPanel:Hide(); inclusionPresetPanel:Hide(); ClearTextFocus() end)
end
