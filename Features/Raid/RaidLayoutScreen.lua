local Raider = BootyRaider

Raider.Modules.RaidManagement = Raider.Modules.RaidManagement or {}
local RaidManagement = Raider.Modules.RaidManagement
local Roster = Raider.Modules.RaidRoster
local Session = Raider.Modules.RaidSession
local Loot = Raider.Modules.RaidLoot
local SoftReserve = Raider.Modules.SoftReserve
local UI = Raider.UI.ComponentsAPI

function RaidManagement.CreateSideWarning(page, refreshOnDismiss, dismissText)
    local warning = UI.CreateControl(nil, page)
    warning:SetHeight(58)
    warning:EnableMouse(true)
    UI.Window.ApplyProjectSurface(warning)

    local header = UI.CreateContainer(nil, warning)
    warning.classicHeader = header
    header:SetPoint("TOPLEFT", warning, "TOPLEFT", 4, -4)
    header:SetPoint("TOPRIGHT", warning, "TOPRIGHT", -4, -4)
    header:SetHeight(22)
    header.divider = UI.CreateContainer(nil, warning)
    header.divider:SetPoint("TOPLEFT", warning, "TOPLEFT", 4, -28)
    header.divider:SetPoint("TOPRIGHT", warning, "TOPRIGHT", -4, -28)
    header.divider:SetHeight(4)
    UI.RegisterSkinnedSurface(header.divider, "content", nil, {0,0,0,0}, {0.68,0.54,0.27,1})
    UI.JoinSurfaceEdges(header.divider, true, false)
    header.title = UI.CreateLabel(header, nil, "OVERLAY", "GameFontNormalSmall")
    header.title:SetText("Warning")
    header.title:SetTextColor(1, 0.82, 0.28)
    header.title:SetJustifyH("LEFT")
    local _, size = header.title:GetFont()
    header.icon = UI.CreateTexture(header, nil, "ARTWORK")
    UI.SetTextureSource(header.icon, UI.ClassicAsset("Icons\\warning_triangle.tga"))
    header.icon:SetWidth(size); header.icon:SetHeight(size)
    header.icon:SetPoint("LEFT", header, "LEFT", 4, 0)
    UI.SetTextureTint(header.icon, 1, 0.82, 0.28)
    header.title:SetPoint("LEFT", header.icon, "RIGHT", 6, 0)
    if refreshOnDismiss then
        header.close = UI.CreateWindowButton(header, nil, "close")
        header.close:SetPoint("RIGHT", header, "RIGHT", -3, 0)
        header.minimize = UI.CreateWindowButton(header, nil, "minimize")
        header.minimize:SetPoint("RIGHT", header.close, "LEFT", -2, 0)
        header.title:SetPoint("RIGHT", header.minimize, "LEFT", -4, 0)
        header.minimize:SetScript("OnClick", function()
            warning.userMinimized = not warning.docked
            warning.forceExpanded = not warning.userMinimized
            refreshOnDismiss()
        end)
        header.close:SetScript("OnClick", function()
            warning.userDismissed = true
            warning:Hide()
            refreshOnDismiss()
        end)
        UI.AttachTooltip(header.close, "Dismiss warning", dismissText or "Hide this warning until its data is refreshed.")
    end

    warning.text = UI.CreateLabel(warning, nil, "OVERLAY", "GameFontHighlightSmall")
    warning.text:SetPoint("LEFT", warning, "LEFT", 9, -5)
    warning.text:SetPoint("RIGHT", warning, "RIGHT", -9, -5)
    warning.text:SetJustifyH("CENTER")
    warning.text:SetTextColor(0.92, 0.91, 0.87)
    UI.RegisterSkinCallback(function() UI.Window.ApplyProjectSurface(warning) end)
    warning:Hide()
    -- Keep warning cards above the roster and below dropdowns.
    if UI.WindowStack then UI.WindowStack.Attach(warning, page, 100) end
    return warning
end

local function CreateRecordingWarning(page, refresh)
    local warning = RaidManagement.CreateSideWarning(page, refresh, "Hide this warning until recording stops again or you rejoin the session.")
    warning:SetHeight(88)
    warning.text:ClearAllPoints()
    warning.text:SetPoint("TOPLEFT", warning, "TOPLEFT", 15, -36)
    warning.text:SetPoint("TOPRIGHT", warning, "TOPRIGHT", -15, -36)
    warning.text:SetJustifyH("LEFT")
    warning.text:SetText("This raid is not being recorded.")
    warning.start = UI.CreateButton(warning, nil, "Start Recording", 128, 22)
    warning.start:SetPoint("BOTTOMRIGHT", warning, "BOTTOMRIGHT", -12, 8)
    UI.SetClassicButtonVariant(warning.start, "red")
    UI.SetClassicButtonIcon(warning.start, "start", 12)
    UI.AttachTooltip(warning.start, "Start Recording", function()
        if warning.start:IsEnabled() then return "Start recording with the current raid group." end
        return "Join an in-game raid to record this session."
    end)
    return warning
end

local function UpdateRecordingWarning(warning, attendance)
    local id = attendance and (attendance.syncRaidId or attendance.snapshotId)
    local startedAt = attendance and attendance.sessionStartedAt
    if warning.raidId ~= id or warning.raidStartedAt ~= startedAt then
        warning.raidId, warning.raidStartedAt = id, startedAt
        warning.userDismissed, warning.userMinimized, warning.forceExpanded = nil, nil, nil
    end
    if not attendance or warning.userDismissed then warning:Hide(); return end
    UI.SetButtonEnabled(warning.start, Raider.Services.Raid.IsInRaid())
    warning:Show()
end

function RaidManagement.HideRaidWarnings(page)
    if page.recordingWarning then page.recordingWarning:Hide() end
    SoftReserve.HideSoftReserveWarnings(page)
end

local function LayoutRaidWarnings(page, lootMasterMode, issues)
    local warning = page.recordingWarning
    local offset = 0
    if warning and warning:IsShown() then
        local minimized = warning.userMinimized == true
        if warning.docked ~= minimized then
            warning.docked = minimized
            local header = warning.classicHeader
            UI.SetWindowButtonAction(header.minimize, minimized and "maximize" or "minimize")
            header.title:SetText(minimized and "Not Recording" or "Warning")
            warning:SetHeight(minimized and 30 or 88)
            if minimized then
                warning.text:Hide(); warning.start:Hide(); header.divider:Hide()
            else
                warning.text:Show(); warning.start:Show(); header.divider:Show()
            end
        end
        local width = math.min(250, math.max(210, math.floor(Roster.GetPageSpan(page) * 0.30)))
        local top = -100 - (page.classicSectionOffset or 0) - (page.classicActionOffset or 0) - (page.classicToolbarOffset or 0)
        warning:ClearAllPoints()
        warning:SetPoint("TOPRIGHT", page, "TOPRIGHT", -2, top)
        warning:SetWidth(width)
        offset = warning:GetHeight() + 8
    end
    return SoftReserve.LayoutSoftReserveWarnings(page, lootMasterMode, true, issues, offset)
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
        SoftReserve.HideSoftReserveWarnings(page)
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
    Loot.CreateSidePanels(page, view)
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
    Raider.UI.ComponentsAPI.AttachTooltip(view.refreshButton, "Refresh raid data", "Refresh the raid roster when this session is not recording.")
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
        Raider.UI.ComponentsAPI.AttachTooltip(load, "Open saved raid", "Open this saved snapshot with its saved roster.")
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
    controls.trackingStatus=Raider.UI.ComponentsAPI.CreateLabel(page,nil,"OVERLAY","GameFontHighlightSmall")
    controls.trackingStatus:SetJustifyH("LEFT"); controls.trackingStatus:Hide()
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
    controls.live = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Resume recording", 172, 22)
    controls.live:SetPoint("TOPRIGHT", page, "TOPRIGHT", -416, -42); controls.live:Hide()
    return controls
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

function RaidManagement.MountList(page, chrome, options)
    page.getSoftReserveData = options.getData
    page.getSoftReserveRules = options.getRules
    page.OpenSREditor = function(member)
        if not page.srEditor then page.srEditor = SoftReserve.CreateReserveEditor(page, options.getData, options.refresh) end
        page.srEditor:Open(member)
    end
    page.OpenSRReview = function()
        local attendance = options.getData()
        local review = attendance and attendance.softReserveImport and attendance.softReserveImport.customReview
        if table.getn(review or {}) == 0 then return false end
        if not page.srReview then page.srReview = SoftReserve.CreateReserveReview(page, options.getData, options.refresh) end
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
    SoftReserve.CreateSoftReserveWarnings(page, options.clearUnmatchedSoftReserves, options.refresh, options.getData, RaidManagement.CreateSideWarning)
    page.recordingWarning = CreateRecordingWarning(page, options.refresh)
    SoftReserve.CreateSoftReserveFixDialog(page, options.applySoftReserveAssignments, options.refresh)
    local pendingSoftReserveRemoval = nil
    StaticPopupDialogs["BOOTY_RAIDER_REMOVE_MEMBER_SR"] = {
        text = "Remove the Soft Reserve assigned to %s?", button1 = "Remove SR", button2 = "Cancel",
        OnAccept = function()
            if pendingSoftReserveRemoval then
                local ok,reason=options.removeSoftReserve(pendingSoftReserveRemoval)
                if not ok then SoftReserve.ReportSoftReserveFailure(reason)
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
        quit = actions.quit, leave = actions.leave, session = actions.session, trackingStatus=actions.trackingStatus,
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
    SoftReserve.ResetIssueAttention(page)
    page.refreshControls.trackingStatus:Hide()
    UpdateRecordingWarning(page.recordingWarning)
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
    page.refreshControls.refreshButton:SetInactive(not renderer.isInRaid() or renderer.canRecordRaid())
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
            SoftReserve.UpdateIssueAttention(page.classicIssues, issues)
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
    RaidManagement.HideRaidWarnings(page)
    if page.toolDropdowns then for _, panel in pairs(page.toolDropdowns) do panel:Hide() end end
    local controls = page.refreshControls
    controls.leaderMode:Hide(); controls.resetFilters:Hide()
    controls.unavailable:Hide(); controls.status:Hide(); controls.scan:Hide(); controls.testRaid:Hide(); controls.raidLeaderTools:Hide(); controls.lootMasterTools:Hide(); controls.addStatistics:Hide(); controls.export:Hide(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Hide(); controls.lootRules:Hide(); controls.sendLootRules:Hide(); controls.import:Hide(); controls.shareSr:Hide(); controls.resetLoot:Hide(); controls.live:Hide()
    controls.searchLabel:Hide(); controls.searchBox:Hide(); controls.refreshButton:Hide(); controls.filterLabel:Hide(); controls.classButton:Hide(); controls.rankButton:Hide(); controls.classPanel:Hide(); controls.rankPanel:Hide()
    Session.HideRaidHistoryControls(controls)
    Roster.List.HideListTable(page, rows)
    controls.minimizedLabel:ClearAllPoints(); controls.minimizedLabel:SetPoint("LEFT", page, "LEFT", 5, 0); controls.minimizedLabel:SetWidth(68); controls.minimizedLabel:Show()
    controls.mode:ClearAllPoints(); controls.mode:SetPoint("RIGHT", page, "RIGHT", -5, 0); controls.mode:SetWidth(18); controls.mode:SetHeight(18); Raider.UI.ComponentsAPI.SetWindowButtonAction(controls.mode, "close"); controls.mode:Show()
    controls.minimize:ClearAllPoints(); controls.minimize:SetPoint("RIGHT", controls.mode, "LEFT", -4, 0); controls.minimize:SetWidth(18); controls.minimize:SetHeight(18); Raider.UI.ComponentsAPI.SetWindowButtonAction(controls.minimize, "maximize"); controls.minimize:Show()
    page.lmConfigToggle:ClearAllPoints(); page.lmConfigToggle:SetPoint("RIGHT", controls.minimize, "LEFT", -4, 0); page.lmConfigToggle:Show()
    page.reyCoinToggle:ClearAllPoints(); page.reyCoinToggle:SetPoint("RIGHT", page.lmConfigToggle, "LEFT", -4, 0); page.reyCoinToggle:Show()
end

function RaidManagement.ShowNoRaidState(page, rows)
    RaidManagement.HideRaidWarnings(page)
    if page.toolDropdowns then for _, panel in pairs(page.toolDropdowns) do panel:Hide() end end
    local controls = page.refreshControls
    controls.leaderMode:Hide(); controls.resetFilters:Hide(); controls.mode:Hide(); controls.unavailable:Show()
    controls.unavailable:ClearAllPoints(); controls.unavailable:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -48); controls.unavailable:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -48); controls.unavailable:SetHeight(0); if controls.unavailable.SetWordWrap then controls.unavailable:SetWordWrap(true) end
    controls.raidLeaderTools:Hide(); controls.lootMasterTools:Hide(); controls.addStatistics:Hide(); controls.export:Hide(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Hide(); controls.lootRules:Hide(); controls.sendLootRules:Hide(); controls.import:Hide(); controls.shareSr:Hide(); controls.resetLoot:Hide(); controls.minimize:Hide(); controls.live:Hide()
    controls.searchLabel:Hide(); controls.searchBox:Hide(); controls.refreshButton:Hide(); controls.filterLabel:Hide(); controls.classButton:Hide(); controls.rankButton:Hide(); controls.classPanel:Hide(); controls.rankPanel:Hide()
    Roster.List.HideListTable(page, rows); controls.status:SetText(""); controls.unavailable:SetText("Start a new session, or load a saved raid. You can prepare a session before joining a raid.")
    Session.ShowRaidHistoryControls(page, controls, true)
end

function RaidManagement.ShowScanRequiredState(page, rows)
    RaidManagement.HideRaidWarnings(page)
    if page.toolDropdowns then for _, panel in pairs(page.toolDropdowns) do panel:Hide() end end
    local controls = page.refreshControls
    controls.leaderMode:Hide(); controls.resetFilters:Hide(); controls.mode:Hide()
    controls.raidLeaderTools:Hide(); controls.lootMasterTools:Hide(); controls.addStatistics:Hide(); controls.export:Hide(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Hide(); controls.lootRules:Hide(); controls.sendLootRules:Hide(); controls.import:Hide(); controls.shareSr:Hide(); controls.resetLoot:Hide(); controls.minimize:Hide(); controls.live:Hide()
    controls.searchLabel:Hide(); controls.searchBox:Hide(); controls.refreshButton:Hide(); controls.filterLabel:Hide(); controls.classButton:Hide(); controls.rankButton:Hide()
    Roster.List.HideListTable(page, rows); controls.status:SetText("")
    Session.ShowRaidHistoryControls(page, controls, true)
end

function RaidManagement.ShowScanningState(page, rows)
    local controls = page.refreshControls
    page.groupFrame:Hide(); page.viewButton:Hide()
    controls.leaderMode:Hide(); controls.resetFilters:Hide(); controls.mode:Hide(); controls.raidLeaderTools:Hide(); controls.lootMasterTools:Hide(); controls.unavailable:Hide(); controls.status:Hide(); controls.scan:Hide()
    controls.addStatistics:Hide(); controls.export:Hide(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Hide(); controls.lootRules:Hide(); controls.sendLootRules:Hide(); controls.import:Hide(); controls.shareSr:Hide(); controls.resetLoot:Hide(); controls.minimize:Hide(); controls.live:Hide()
    controls.searchLabel:Hide(); controls.searchBox:Hide(); controls.refreshButton:Hide(); controls.filterLabel:Hide(); controls.classButton:Hide(); controls.rankButton:Hide(); controls.classPanel:Hide(); controls.rankPanel:Hide()
    Session.HideRaidHistoryControls(controls); Roster.List.HideListTable(page, rows)
    RaidManagement.HideRaidWarnings(page)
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
        local status=page.getRecordingStatus and page.getRecordingStatus()
        local attendance=Raider.Runtime.GetAttendance()
        controls.live:SetText(status=="recording" and "Pause recording" or "Resume recording")
        Raider.UI.ComponentsAPI.SetButtonEnabled(controls.live,not testRaid and status~=nil and attendance and not attendance.syncEnded and Raider.Runtime.IsInRaid())
    end
end

function RaidManagement.ShowReadyState(page, lootMasterMode)
    if lootMasterMode and page.toolDropdowns then for _, panel in pairs(page.toolDropdowns) do panel:Hide() end end
    local controls = page.refreshControls
    if Raider.UI.ComponentsAPI.IsClassicSkin() and not lootMasterMode then page.classicToolbar:Show() else page.classicToolbar:Hide() end
    page.classicSummary:Hide()
    controls.mode:Show(); controls.scan:Hide(); controls.live:Hide()
    local status=not lootMasterMode and page.getRecordingStatus and page.getRecordingStatus()
    if status then
        local recording = status == "recording"
        local icon = recording and "start" or "stop"
        if controls.trackingStatus.bootyHeadingIconKey ~= icon then UI.SetHeadingIcon(controls.trackingStatus, icon) end
        controls.trackingStatus:SetText(recording and "Recording" or "Not Recording")
        controls.trackingStatus:Show()
    else
        controls.trackingStatus:Hide()
    end
    if lootMasterMode then
        page.recordingWarning:Hide()
    else
        local attendance = page.listRenderer.getData()
        local showWarning = status and status ~= "recording" and Raider.raidSessionDraft and attendance and not attendance.syncEnded
        UpdateRecordingWarning(page.recordingWarning, showWarning and attendance or nil)
    end
    controls.testRaid:Hide()
    Session.HideRaidHistoryControls(controls)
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

function RaidManagement.ShowGroupView(page, rows, issues)
    local controls = page.refreshControls
    controls.resetFilters:Hide(); controls.searchLabel:Hide(); controls.searchBox:Hide(); controls.refreshButton:Hide(); controls.filterLabel:Hide()
    controls.classButton:Hide(); controls.rankButton:Hide(); controls.classPanel:Hide(); controls.rankPanel:Hide()
    if page.filterToolbar then page.filterToolbar:Hide() end
    Roster.List.HideListTable(page, rows)
    page.groupFrame:ClearAllPoints()
    LayoutRaidWarnings(page, false, issues)
    if Raider.UI.ComponentsAPI.IsClassicSkin() then
        -- 2px warning inset + 7.5px outer clearance (4px window + 1.5px page + 2px warning) + 20px scrollbar/gap.
        page.groupFrame:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -100 - (page.classicSectionOffset or 0) - (page.classicActionOffset or 0) - (page.classicToolbarOffset or 0)); page.groupFrame:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -24, 4)
        if page.groupScrollBar then
            page.groupScrollBar:ClearAllPoints(); page.groupScrollBar:SetWidth(16)
            page.groupScrollBar:SetPoint("TOPLEFT", page.groupFrame, "TOPRIGHT", 4, -12)
            page.groupScrollBar:SetPoint("BOTTOMLEFT", page.groupFrame, "BOTTOMRIGHT", 4, 12)
        end
    else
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
    if not page.detachedLootMaster then LayoutRaidWarnings(page, lootMasterMode, issues) end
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
        session = {{key="recording",source=controls.live,icon="refresh"},
            {key="save",source=controls.export,caption="Save Raid",icon="save"},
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

local function ToolAvailable(page,key)
    if key~="recording" then return true end
    return page.getRecordingStatus and page.getRecordingStatus()~=nil
end

function RaidManagement.InvokeToolChoice()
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
            if ToolAvailable(page,spec.key) then
                entries[table.getn(entries)+1] = {id = spec.key, text = ToolCaption(spec), icon = spec.source and spec.source.bootyClassicIconKey or spec.icon,
                    enabled = state.canTools and SourceEnabled(spec.source)}
            end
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
        if not page:IsVisible() and options.openRaidManagement then options.openRaidManagement() end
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
            option.toolKey=specs[index].key;option.toolSource=specs[index].source;option.toolCaption=specs[index].caption
            UI.SetProjectButtonOutline(option, false)
            option:SetScript("OnEnter", function() UI.SetProjectButtonOutline(this, true) end)
            option:SetScript("OnLeave", function() UI.SetProjectButtonOutline(this, false) end)
            option:SetScript("OnClick", RaidManagement.InvokeToolChoice)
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
    local choiceWidth,visible = 1,0
    for index = 1, table.getn(panel.options) do
        local option = panel.options[index]
        if ToolAvailable(page,option.toolKey) then
            local sourceLabel = option.toolSource and (option.toolSource.label or option.toolSource)
            local caption = sourceLabel and sourceLabel.GetText and sourceLabel:GetText()
            option:SetText(option.toolCaption or caption)
            option:ClearAllPoints();option:SetPoint("TOPLEFT",panel,"TOPLEFT",4,-4-visible*28)
            option.label:ClearAllPoints(); option.label:SetPoint("LEFT", option, "LEFT", 4, 0); option.label:SetWidth(0)
            choiceWidth = math.max(choiceWidth, option.label:GetStringWidth() + 16)
            UI.SetButtonEnabled(option, SourceEnabled(option.toolSource))
            option:Show();visible=visible+1
        else option:Hide() end
    end
    for index = 1, table.getn(panel.options) do
        panel.options[index]:SetWidth(choiceWidth)
        panel.options[index].label:SetWidth(choiceWidth - 8)
        panel.options[index].label:SetJustifyV("MIDDLE")
    end
    panel:SetWidth(choiceWidth + 8)
    panel:SetHeight(8+visible*24+math.max(0,visible-1)*4)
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
    local tracking=page.refreshControls.trackingStatus
    local trackingWidth=0
    if tracking:IsShown() then
        RestoreHeaderFont(tracking)
        trackingWidth=tracking:GetStringWidth()+4+(tracking.bootyHeadingIconInset or 0)
    end
    local trackingSpace=trackingWidth>0 and trackingWidth+8 or 0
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
        local total = nameWidth + metaWidth + savedWidth + (showIssues and 96 or 0) + 88 + (showIssues and 48 or 40) + trackingSpace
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
                scale = math.min(1, math.max(1, available - gaps - trackingSpace) / actionsWidth)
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
        if trackingWidth>0 then
            PlaceRaidHeaderLabel(page,tracking,math.min(trackingWidth,math.max(1,available+6-left)),top-actionOffset,left)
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
    local widthScale = math.min(1, math.max(1, Roster.GetPageSpan(page) - 12 - trackingSpace) / baseWidth)
    local actionX = 6
    for actionIndex = 1, actionCount do
        local action = page.actions[actionIndex]
        local width = math.floor(action.width * widthScale)
        action.button:ClearAllPoints(); action.button:SetScale(1); action.button:SetWidth(width); action.button:SetHeight(22)
        action.button:SetPoint("TOPLEFT", page, "TOPLEFT", actionX, -42)
        actionX = actionX + width + 6
    end
    if trackingWidth>0 then
        PlaceRaidHeaderLabel(page,tracking,math.min(trackingWidth,math.max(1,Roster.GetPageSpan(page)-6-actionX)),-44,actionX)
    end
end

function RaidManagement.AttachActionHandlers(options)
    options.page.getSoftReserveRules = options.getRules
    options.page.getRecordingStatus=options.getRecordingStatus
    local controls = options.page.refreshControls
    local contestedItemsDialog = Loot.CreateHighlyContestedItemsDialog(options)
    options.openHighlyContestedItems = function() contestedItemsDialog:OpenItems() end
    local importDialog = SoftReserve.CreateSoftReserveImportDialog(options)
    local lootRulesDialog = Loot.CreateLootRulesDialog(options)
    local newRaidDialog = Session.CreateStartDialog(options, controls)
    local ShareWithUrl = SoftReserve.AttachReserveSharing(options)
    options.page.lootRulesDialog = lootRulesDialog
    options.page.contestedItemsDialog = contestedItemsDialog
    options.page.softReserveImportDialog = importDialog
    local loadSelectedRaid, offerCurrentRaidRefresh = Session.AttachHistoryActions(options, controls, SoftReserve.ResetIssueAttention)
    controls.searchBox:SetScript("OnTextChanged", function() options.refresh() end)
    Raider.UI.ComponentsAPI.AttachPlaceholder(controls.searchBox,"Search...")
    controls.refreshButton:SetScript("OnClick", function()
        if this.inactive or options.canRecordRaid() or not options.isInRaid() then return end
        local attendance=options.getAttendance()
        if attendance and attendance.syncEnded then return end
        local status=options.getRecordingStatus()
        if status=="saved" or status=="waiting" then offerCurrentRaidRefresh();return end
        if options.hasPendingRaidTransition and options.hasPendingRaidTransition() then
            options.page.ShowSessionTransitionPrompt("different-raid-context|refresh")
            return
        end
        this:SetInactive(true)
        local refreshed,reason=options.refreshCurrentRaid()
        if not refreshed and reason then options.reportError(reason) end
        options.refresh()
    end)
    controls.scan:SetScript("OnClick", function()
        newRaidDialog:Open()
    end)
    controls.testRaid:SetScript("OnClick", function()
        options.startTestRaid(); options.beginRaidSession(); options.setHistoricalLoaded(false); options.setScanReady(true); options.refresh()
    end)
    Session.AttachSaveActions(options, controls, offerCurrentRaidRefresh, SoftReserve.ResetIssueAttention)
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
        if options.getRecordingStatus()=="recording" then options.pauseRecording();options.refresh()
        else offerCurrentRaidRefresh() end
    end)
    options.page.recordingWarning.start:SetScript("OnClick", offerCurrentRaidRefresh)
    return RaidManagement.CreateQuickActions(options, loadSelectedRaid)
end
