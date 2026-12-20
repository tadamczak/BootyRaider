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
            warning.forceExpanded = warning.docked and true or nil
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
    if Raider.Artwork then Raider.Artwork.AttachWindow(warning, 26, 32) end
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
        warning.userDismissed, warning.userMinimized = nil, nil
    end
    if not attendance or warning.userDismissed then warning:Hide(); return end
    UI.SetButtonEnabled(warning.start, Raider.Services.Raid.IsInRaid())
    warning:Show()
end

function RaidManagement.HideRaidWarnings(page)
    if page.recordingWarning then page.recordingWarning:Hide() end
    SoftReserve.HideSoftReserveWarnings(page)
end

local function LayoutRaidWarnings(page, lootMasterMode, issues, contentTop, firstRowTop, wrappedRight)
    local warning = page.recordingWarning
    local offset = 0
    local dockedWarning
    local pageWidth, pageHeight = Roster.GetPageSpan(page)
    local width = math.min(250, math.max(210, math.floor(pageWidth * 0.30)))
    if firstRowTop and wrappedRight + 4 <= pageWidth - width - 2 then
        -- Side cards can share the height of left-aligned wrapped filters.
        contentTop = firstRowTop
    end
    if warning and warning:IsShown() then
        local top = contentTop or -100 - (page.classicSectionOffset or 0) - (page.classicActionOffset or 0)
        local minimized = warning.userMinimized == true
        -- Leave room for the bottom SR dock when wrapped filters occupy the full row.
        local compact = not minimized and pageHeight + top < 88 + 34
        local presentation = minimized and "minimized" or compact and "compact" or "expanded"
        if warning.presentation ~= presentation then
            warning.presentation = presentation
            warning.docked = minimized
            local header = warning.classicHeader
            UI.SetWindowButtonAction(header.minimize, minimized and "maximize" or "minimize")
            header.title:SetText((minimized or compact) and "Not Recording" or "Warning")
            if minimized then header.title:SetTextColor(1, 1, 1) else header.title:SetTextColor(1, 0.82, 0.28) end
            warning:SetHeight(minimized and 30 or compact and 58 or 88)
            if minimized or compact then warning.text:Hide() else warning.text:Show() end
            if minimized then warning.start:Hide(); header.divider:Hide()
            else warning.start:Show(); header.divider:Show() end
        end
        if minimized then
            dockedWarning = warning
        else
            -- Wrapped tools can use the space above the roster in a short window.
            -- Keep the compact action and window controls above the warning dock.
            if compact then top = math.max(top, 34 + warning:GetHeight() - pageHeight) end
            warning:ClearAllPoints()
            warning:SetPoint("TOPRIGHT", page, "TOPRIGHT", -2, top)
            warning:SetWidth(width)
            offset = warning:GetHeight() + 8
        end
    end
    return SoftReserve.LayoutSoftReserveWarnings(page, lootMasterMode, true, issues, offset, contentTop, dockedWarning)
end

local function RestoreHeaderFont(control)
    local label = control.label or control
    if not label.GetFont then return end
    local font, size, flags = label:GetFont()
    control.bootyFitFontSize = control.bootyFitFontSize or size
    label:SetFont(font, control.bootyFitFontSize, flags)
    label:SetHeight(control.bootyFitFontSize + 4); label:SetWidth(0)
end

local function PlaceToolsToolbar(page, top, extraHeight)
    local outset = page.bootyStandalone and 0 or 4
    local toolbar = page.classicToolbar
    toolbar:ClearAllPoints()
    toolbar:SetPoint("TOPLEFT", page, "TOPLEFT", -outset, top)
    toolbar:SetPoint("TOPRIGHT", page, "TOPRIGHT", outset, top)
    toolbar:SetHeight(42 + (extraHeight or 0))
end

function RaidManagement.CreateChrome(page, callbacks)
    local view = {}
    view.classicToolbar = Raider.UI.ComponentsAPI.CreateContainer(nil, page)
    page.classicToolbar = view.classicToolbar
    PlaceToolsToolbar(page, -48)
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
    Raider.UI.ComponentsAPI.AttachTooltip(view.classicIssues, "Raid issues", "Review missing, invalid or unmatched Soft Reserves and pending custom SR changes.")
    view.classicIssues:SetScript("OnClick", function()
        Raider.UI.ComponentsAPI.SetAttentionPulse(view.classicIssues, false)
        local collapse = false
        local cards={page.softReserveWarning,page.missingSoftReserveWarning,page.invalidSoftReserveWarning,page.pendingSoftReserveWarning}
        for _, card in ipairs(cards) do
            if card:IsShown() and not card.docked then collapse=true end
        end
        page.bootyIssuesHidden = nil
        SoftReserve.HideSoftReserveWarnings(page)
        for _, card in ipairs(cards) do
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

local function CreateLootToolbarButton(page, caption, width, icon)
    local button = UI.CreateButton(page, nil, caption, width, 22)
    button.bootyFlowWidth = width
    button.bootyClassicKeepNormalSurface = true
    button.bootyHoverTextColor = {1, 0.82, 0.28}
    UI.SetClassicButtonIcon(button, icon, 13, 7, 0)
    UI.SetButtonLabelInsets(button, 24, 4)
    UI.AttachGoldHoverBorder(button, 0.35, 0.35, 0.35, 1)
    button:Hide()
    return button
end

function RaidManagement.CreateActionControls(page)
    local controls = {}
    controls.raidLog = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Raid Log", 118, 22)
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.raidLog, "rules", 13, 7, 2)
    controls.raidLog:SetScript("OnClick", function() if page.OpenRaidLog then page.OpenRaidLog() end end)
    controls.raidLog:Hide()
    controls.raidSync = Raider.UI.ComponentsAPI.CreateButton(page,nil,"Sync",78,22)
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.raidSync,"refresh",13,7,2)
    controls.raidSync:SetScript("OnClick",function() if page.OpenRaidSync then page.OpenRaidSync() end end)
    controls.raidSync:Hide();page.raidSyncButton=controls.raidSync
    controls.switchSession = UI.CreateButton(page, nil, "Switch Session", 118, 22)
    controls.switchSession:SetScript("OnClick", function()
        local ok,reason=Raider.Modules.RaidSync.Open(nil,page,true)
        if not ok then Raider.Runtime.Print(reason) end
    end)
    controls.switchSession:Hide()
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
    Raider.UI.ComponentsAPI.AttachTooltip(controls.scan, "New Raid", function()
        return controls.scan.activeRaidLimitReason or "Create a new raid session with a unique ID and scan the current raid roster."
    end)
    local limitTooltip = Raider.UI.ComponentsAPI.CreateContainer(nil, controls.scan)
    limitTooltip:SetAllPoints(controls.scan);limitTooltip:EnableMouse(true);limitTooltip:Hide()
    Raider.UI.ComponentsAPI.AttachTooltip(limitTooltip,"New Raid",function() return controls.scan.activeRaidLimitReason end,nil,true)
    controls.scan.limitTooltip=limitTooltip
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
    controls.view = UI.CreateSelectionButton(page, nil, "View", 76, 24); controls.view:Hide()
    controls.view.bootyHoverTextColor = {1, 0.82, 0.28}
    UI.SetClassicButtonIcon(controls.view, "view", 13, 7, 0)
    UI.SetButtonLabelInsets(controls.view, 24, 4)
    page.viewButton = controls.view
    controls.lootMasterMode = CreateLootToolbarButton(page, "Loot Master Mode", 140, "loot_tools")
    controls.lootConfig = CreateLootToolbarButton(page, "Raid Config", 96, "settings")
    controls.reycoin = CreateLootToolbarButton(page, "Reycoin List", 102, "lootmaster")
    controls.reycoin:SetScript("OnClick", function() page.lootMasterController.ToggleSoloReyCoin() end)
    controls.newRoll = CreateLootToolbarButton(page, "New Roll", 88, "dice")
    controls.newRoll:SetScript("OnClick",function()
        if Raider.Modules.MasterLootWindow then Raider.Modules.MasterLootWindow.ToggleNewRollDialog() end
    end)
    controls.lootRules = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Set Loot Rules", 102, 22)
    controls.lootRules.bootyClassicReserveIconSpace = true
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.lootRules, "rules")
    controls.lootRules:SetPoint("TOPRIGHT", page, "TOPRIGHT", -326, -42); controls.lootRules:Hide()
    controls.sendLootRules = CreateLootToolbarButton(page, "Share Rules", 102, "rules")
    controls.import = Raider.UI.ComponentsAPI.CreateButton(page, nil, "Import SR", 82, 22)
    controls.import.bootyClassicReserveIconSpace = true
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.import, "import")
    controls.import:SetPoint("TOPRIGHT", page, "TOPRIGHT", -236, -42); controls.import:Hide()
    controls.shareSr = CreateLootToolbarButton(page, "Share SR", 88, "link")
    UI.AttachTooltip(controls.shareSr, "Share SR", "Open the saved Soft Reserve URL before sharing it as a Raid Warning.")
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
        if not SoftReserve.GetPendingReview(attendance) then return false end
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
    if Raider.Artwork then Raider.Artwork.AttachWindow(removeSRDialog) end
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
    page.classicToolbar:Hide()
    if page.filterToolbar then page.filterToolbar:Hide() end
    page.classicSummary:Hide()
    page.lmConfigToggle:Hide()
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
    page.addStatisticsButton = actions.addStatistics; page.exportButton = actions.export; page.quitButton = actions.quit
    page.lootToolbar = {actions.lootMasterMode, actions.newRoll, actions.reycoin,
        actions.lootConfig, actions.shareSr, actions.sendLootRules}
    actions.lootMasterMode:SetScript("OnClick", chrome.modeButton:GetScript("OnClick"))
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
        raidInfo = actions.raidInfo, raidLog = actions.raidLog, raidSync = actions.raidSync, switchSession = actions.switchSession,
        title = chrome.title,
        resetFilters = page.resetFiltersButton,
        unavailable = chrome.unavailable,
        status = chrome.status,
        scan = actions.scan,
        loadRaid = actions.loadRaid,
        testRaid = actions.testRaid,
        lootMasterMode = actions.lootMasterMode,
        lootConfig = actions.lootConfig,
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

local function SetLootToolbarVisible(page, shown)
    for _, button in ipairs(page.lootToolbar) do
        if shown then button:Show() else button:Hide() end
    end
end

function RaidManagement.MountGroupView(page, options)
    page.isTestRaid = options.isTestRaid
    page.moveMemberToSlot = options.moveMemberToSlot
    Roster.Groups.CreateGroupSelector(page, options.getGroupCounts, options.moveMemberToGroup, options.refresh)
    Roster.Groups.CreateGroupViewport(page)
    Roster.Groups.CreateDragGhost(page)
    Roster.Groups.CreateMemberMenu(page, function(member, action)
        local ok,reason=options.runMemberAction(member,action)
        if ok then options.refresh() end
        return ok,reason
    end, options.isPlayerIgnored,options.canRunMemberAction)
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
    page.refreshControls.title:SetText("Raid")
    if Raider.Settings.HideSectionHeader(BootyRaiderDB,"raidHideSectionHeader",page.bootyStandalone) then page.refreshControls.title:Hide() else page.refreshControls.title:Show() end
end

function RaidManagement.ApplySectionHeaderVisibility(page, raidId, lootMasterMode)
    if lootMasterMode then return end
    page.refreshControls.title:SetText("Raid")
    if Raider.Settings.HideSectionHeader(BootyRaiderDB,"raidHideSectionHeader",page.bootyStandalone) then page.refreshControls.title:Hide() else page.refreshControls.title:Show() end
end

local function GroupFilterMatches(page, query, members)
    if query == "" and table.getn(members) == table.getn(page.participantRows) then return nil end
    local matches = page.groupFilterNames or {}
    page.groupFilterNames = matches
    for name in pairs(matches) do matches[name] = nil end
    for _, member in ipairs(members) do matches[string.lower(member.name or "")] = true end
    return matches
end

function RaidManagement.RefreshPage(renderer)
    local page, rows = renderer.page, renderer.rows
    renderer.countRefresh()
    RaidManagement.BeginRefresh(page, rows)
    local inRaid = renderer.isInRaid()
    page.refreshControls.refreshButton:SetInactive(not inRaid or renderer.canRecordRaid())
    local pageWidth, pageHeight = Roster.GetPageSpan(page)
    -- A late anchored size notification must recognize the host's completed layout.
    page.layoutWidth, page.layoutHeight = pageWidth, pageHeight
    page.classicActionOffset = 0
    page.raidToolsOffset = 0
    -- The normal metadata row already has nine pixels of top padding. The
    -- added section consumes18px of text plus8px above and below it.
    local hideSectionHeader = Raider.Settings.HideSectionHeader(BootyRaiderDB,"raidHideSectionHeader",page.bootyStandalone)
    page.classicSectionOffset = Raider.UI.ComponentsAPI.IsClassicSkin() and not hideSectionHeader and 25 or 0
    local lootMasterMode = renderer.isLootMasterMode()
    if page.raidInfoButton then
        if lootMasterMode then page.raidInfoButton:Hide() else
            page.raidInfoButton:ClearAllPoints(); page.raidInfoButton:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -9 - page.classicSectionOffset); page.raidInfoButton:Show()
        end
    end
    RaidManagement.UpdateConvertRaidButton(page, lootMasterMode)
    local attendance = renderer.getData()
    local pendingReview = SoftReserve.GetPendingReview(attendance)
    if page.softReserveImportDialog and page.softReserveImportDialog:IsVisible() then
        page.softReserveImportDialog:RefreshReviewState()
    end
    if not pendingReview and page.srReview and page.srReview:IsShown() then page.srReview:Hide() end
    local hasSession = inRaid or renderer.isHistoricalLoaded() or Raider.Services.RaidRes.HasSession(attendance)
    local scanReady = renderer.isScanReady()
    local showingGroups = not lootMasterMode and page.raidView == "groups" and hasSession and scanReady
    if not showingGroups then
        Roster.Groups.CancelDrag(page)
        page.groupFrame:Hide(); UI.SetScrollBarVisible(page.groupScrollBar, false)
    end
    local issues
    local importInfo = attendance and attendance.softReserveImport
    local raidId = attendance and (attendance.snapshotId or (importInfo and importInfo.id))
    if attendance and raidId and scanReady then
        local savedText = attendance.lastSavedAt and ("Last save: "..date("%Y-%m-%d %H:%M", attendance.lastSavedAt)) or "Not saved yet"
        if Raider.UI.ComponentsAPI.IsClassicSkin() and not lootMasterMode then
            local issueCount = 0
            issues = Raider.Services.Raid.GetSoftReserveIssues(attendance, page.getSoftReserveRules and page.getSoftReserveRules())
            issues.pendingReview = pendingReview
            issues.pendingReviewRaid = pendingReview and (attendance.syncRaidId or attendance.snapshotId)
            if table.getn(issues.unmatchedNames) > 0 then issueCount = issueCount + 1 end
            if table.getn(issues.missingNames) > 0 then issueCount = issueCount + 1 end
            if table.getn(issues.invalidNames) > 0 then issueCount = issueCount + 1 end
            if pendingReview then issueCount = issueCount + 1 end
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
    if not hasSession then
        RaidManagement.ClearSessionHeader(page)
        renderer.setScanReady(false)
        RaidManagement.ShowNoRaidState(page, rows)
        return
    end
    renderer.unavailable:Hide()
    if not scanReady then
        RaidManagement.ClearSessionHeader(page)
        RaidManagement.ShowScanRequiredState(page, rows)
        return
    end
    RaidManagement.ShowReadyState(page, lootMasterMode)
    local query = string.lower(renderer.searchBox:GetText() or "")
    Roster.List.PrepareListMembers(page, renderer.visibleMembers, attendance, query, renderer.selectedClasses, renderer.selectedRanks, renderer.getSelectedName())
    if showingGroups then
        page.groupFilterMatches = GroupFilterMatches(page, query, renderer.visibleMembers)
        RaidManagement.ShowGroupView(page, rows, issues)
        return
    end
    page.groupFilterMatches = nil
    RaidManagement.RefreshListView(page, rows, renderer.visibleMembers, renderer.getSelectedName(), renderer.getSortKey(), lootMasterMode, renderer.getSettings(), issues)
end

function RaidManagement.ShowMinimizedLootMasterState(page, rows)
    RaidManagement.HideRaidWarnings(page)
    page.viewButton:Hide()
    if page.toolDropdowns then for _, panel in pairs(page.toolDropdowns) do panel:Hide() end end
    local controls = page.refreshControls
    SetLootToolbarVisible(page, false)
    controls.resetFilters:Hide()
    controls.unavailable:Hide(); controls.status:Hide(); controls.scan:Hide(); controls.testRaid:Hide(); controls.addStatistics:Hide(); controls.export:Hide(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Hide(); controls.live:Hide()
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
    page.viewButton:Hide()
    if page.toolDropdowns then for _, panel in pairs(page.toolDropdowns) do panel:Hide() end end
    local controls = page.refreshControls
    SetLootToolbarVisible(page, false)
    controls.resetFilters:Hide(); controls.mode:Hide(); controls.unavailable:Show()
    controls.unavailable:ClearAllPoints(); controls.unavailable:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -48); controls.unavailable:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -48); controls.unavailable:SetHeight(0); if controls.unavailable.SetWordWrap then controls.unavailable:SetWordWrap(true) end
    controls.addStatistics:Hide(); controls.export:Hide(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Hide(); controls.minimize:Hide(); controls.live:Hide()
    controls.searchLabel:Hide(); controls.searchBox:Hide(); controls.refreshButton:Hide(); controls.filterLabel:Hide(); controls.classButton:Hide(); controls.rankButton:Hide(); controls.classPanel:Hide(); controls.rankPanel:Hide()
    Roster.List.HideListTable(page, rows); controls.status:SetText(""); controls.unavailable:SetText("Start a new session, or load a saved raid. You can prepare a session before joining a raid.")
    Session.ShowRaidHistoryControls(page, controls, true)
end

function RaidManagement.ShowScanRequiredState(page, rows)
    RaidManagement.HideRaidWarnings(page)
    page.viewButton:Hide()
    if page.toolDropdowns then for _, panel in pairs(page.toolDropdowns) do panel:Hide() end end
    local controls = page.refreshControls
    SetLootToolbarVisible(page, false)
    controls.resetFilters:Hide(); controls.mode:Hide()
    controls.addStatistics:Hide(); controls.export:Hide(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Hide(); controls.minimize:Hide(); controls.live:Hide()
    controls.searchLabel:Hide(); controls.searchBox:Hide(); controls.refreshButton:Hide(); controls.filterLabel:Hide(); controls.classButton:Hide(); controls.rankButton:Hide()
    Roster.List.HideListTable(page, rows); controls.status:SetText("")
    Session.ShowRaidHistoryControls(page, controls, true)
end

function RaidManagement.ShowScanningState(page, rows)
    local controls = page.refreshControls
    page.groupFrame:Hide(); page.viewButton:Hide()
    SetLootToolbarVisible(page, false)
    controls.resetFilters:Hide(); controls.mode:Hide(); controls.unavailable:Hide(); controls.status:Hide(); controls.scan:Hide()
    controls.addStatistics:Hide(); controls.export:Hide(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Hide(); controls.minimize:Hide(); controls.live:Hide()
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
    if controls.raidLog then Raider.UI.ComponentsAPI.SetButtonEnabled(controls.raidLog,not testRaid) end
    if controls.switchSession then UI.SetButtonEnabled(controls.switchSession,not testRaid) end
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
        UI.SetClassicButtonIcon(controls.live, status=="recording" and "pause" or "start")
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
        page.viewButton:Hide()
        page.lmConfigToggle:Show()
        if page.lmConfigOpen then page.lmConfigPanel:Show() end
        SetLootToolbarVisible(page, false)
        controls.resetFilters:Hide(); controls.addStatistics:Hide(); controls.export:Hide(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Hide(); controls.scan:Hide(); controls.live:Hide()
        controls.mode:ClearAllPoints(); controls.mode:SetPoint("TOPRIGHT", page, "TOPRIGHT", -6, -8); controls.mode:SetWidth(18); controls.mode:SetHeight(18); Raider.UI.ComponentsAPI.SetWindowButtonAction(controls.mode, "close"); controls.mode:Show()
        controls.minimize:ClearAllPoints(); controls.minimize:SetPoint("RIGHT", controls.mode, "LEFT", -4, 0); controls.minimize:SetWidth(18); controls.minimize:SetHeight(18); controls.minimize:Show(); Raider.UI.ComponentsAPI.SetWindowButtonAction(controls.minimize, "minimize")
        controls.classButton:Hide(); controls.rankButton:Hide(); controls.classPanel:Hide(); controls.rankPanel:Hide()
    else
        SetLootToolbarVisible(page, true)
        controls.resetFilters:Show(); controls.addStatistics:Hide(); controls.export:Show(); controls.quit:Hide(); controls.leave:Hide(); controls.session:Show()
        controls.mode:Hide()
        RaidManagement.UpdateActionAvailability(page, page.isTestRaid and page.isTestRaid())
        controls.live:Hide(); controls.scan:Hide(); controls.minimize:Hide()
        RaidManagement.LayoutActions(page)
        RaidManagement.UpdateToolSubmenu(page)
    end
end

function RaidManagement.ShowGroupView(page, rows, issues)
    Roster.List.HideListTable(page, rows)
    local contentTop, firstRowTop, wrappedRight = Roster.List.LayoutListToolbar(page, false, BootyRaiderDB)
    page.groupFrame:ClearAllPoints()
    LayoutRaidWarnings(page, false, issues, contentTop, firstRowTop, wrappedRight)
    local classic = UI.IsClassicSkin()
    page.bootyGroupLayout = true
    page.bootyGroupLeft = classic and 10 or 6
    page.bootyGroupTop = contentTop
    page.bootyGroupBottom = (classic and 4 or 5) + (page.classicWarningBottom or 0)
    local _, pageHeight = Roster.GetPageSpan(page)
    if pageHeight + contentTop - page.bootyGroupBottom <= 24 then
        page.groupFrame:Hide(); UI.SetScrollBarVisible(page.groupScrollBar, false)
        Roster.Groups.CancelDrag(page)
        return
    end
    page.groupFrame:SetPoint("TOPLEFT", page, "TOPLEFT", page.bootyGroupLeft, page.bootyGroupTop)
    page.groupFrame:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -4, page.bootyGroupBottom)
    page.groupFrame:Show(); if page.listScrollBar then page.listScrollBar:Hide() end
    page.refreshGroupView()
end

function RaidManagement.RefreshListView(page, rows, members, selectedName, sortKey, lootMasterMode, settings, issues, layoutOnly)
    local renderer = page.listRenderer
    page.classicWarningWidth = 0
    if not page.detachedLootMaster then
        local contentTop, firstRowTop, wrappedRight = Roster.List.LayoutListToolbar(page, lootMasterMode, settings)
        LayoutRaidWarnings(page, lootMasterMode, issues, contentTop, firstRowTop, wrappedRight)
    end
    local selectedMember
    if selectedName then
        for _, member in ipairs(members) do
            if member.name == selectedName then selectedMember = member; break end
        end
    end
    local warningHeight = not lootMasterMode and (page.classicWarningBottom or 0) or 0
    local rowStartY, tableLeft, tableWidth, expandedHeight = Roster.List.LayoutListHeaders(page,
        page.listHeaderUI.buttons, sortKey, lootMasterMode, settings.raidListRowWidth, table.getn(members), selectedMember, warningHeight)
    local scrollFrame = page.listScrollFrame
    local listBottom = lootMasterMode and 1.5 or (Raider.UI.ComponentsAPI.IsClassicSkin() and 4 or 11)
    local rowStep = lootMasterMode and 21 or ((tonumber(settings.raidListRowHeight) or 20) + 1)
    -- Anchor resolution can lag this refresh in the 1.12 client. Derive the
    -- viewport from the same page bounds used to place the rows and scrollbar.
    local _, pageHeight = Roster.GetPageSpan(page)
    local rowAreaHeight = math.max(0, pageHeight + rowStartY - listBottom - warningHeight)
    local availableRows = Roster.List.CalculateVisibleRows(rowAreaHeight, 0, rowStep, table.getn(rows), 0)
    if availableRows == 0 then
        if rowAreaHeight == 0 then Roster.List.HideListColumnHeaders(page) end
        scrollFrame:Hide()
        UI.SetScrollBarVisible(page.listScrollBar, false)
        for _, row in ipairs(rows) do Roster.List.HideListRow(row) end
        return
    end
    scrollFrame:ClearAllPoints(); scrollFrame:SetPoint("TOPLEFT", page, "TOPLEFT", tableLeft, rowStartY); scrollFrame:SetPoint("BOTTOMRIGHT", page, "BOTTOMLEFT", tableLeft + tableWidth, listBottom + warningHeight)
    if page.listScrollBar then
        local scrollBarBottom = lootMasterMode and (listBottom + 12) or (Raider.UI.ComponentsAPI.IsClassicSkin() and 16 or listBottom)
        local barX = tableLeft + tableWidth + UI.ScrollGutter - UI.ScrollBarWidth
        page.listScrollBar:ClearAllPoints()
        UI.SetScrollBarPoint(page.listScrollBar, "TOPLEFT", page, "TOPLEFT", barX, rowStartY)
        UI.SetScrollBarPoint(page.listScrollBar, "BOTTOMLEFT", page, "BOTTOMLEFT", barX, scrollBarBottom + warningHeight)
    end
    scrollFrame.rowStep = rowStep
    scrollFrame:Show()
    local visibleRowCount = availableRows
    if expandedHeight then
        visibleRowCount = math.max(1, math.min(table.getn(rows), 1 + math.floor((rowAreaHeight - expandedHeight) / rowStep)))
    end
    if not lootMasterMode or page.bootyLastLootSelection ~= selectedName then
        Roster.List.KeepSelectionVisible(scrollFrame, members, selectedName, visibleRowCount, rowStep)
    end
    page.bootyLastLootSelection = selectedName
    local offset = renderer.updateScrollFrame(scrollFrame, table.getn(members), visibleRowCount, rowStep)
    UI.SetScrollBarVisible(page.listScrollBar, page.bootyListScrollGutter > 0)
    local lootMethod, raidLootMasterIndex
    if not layoutOnly then lootMethod, raidLootMasterIndex = renderer.getLootMasterInfo() end
    Roster.List.RenderListRows(page, rows, members, offset, visibleRowCount, rowStep, rowStartY, lootMasterMode, tableLeft, tableWidth,
        lootMethod, raidLootMasterIndex, selectedName, renderer.shorten, expandedHeight, layoutOnly)
end

local function PlaceConvertRaidButton(page, button)
    local nextButton = page.sessionButton and page.sessionButton:IsShown() and page.sessionButton
        or page.raidSyncButton and page.raidSyncButton:IsShown() and page.raidSyncButton or page.raidInfoButton
    button:ClearAllPoints()
    button:SetPoint("RIGHT", nextButton, "LEFT", -6, 0)
end

function RaidManagement.UpdateConvertRaidButton(page, lootMasterMode)
    local button = page.convertRaidButton
    if not button then return end
    if lootMasterMode or page.isTestRaid and page.isTestRaid() or Raider.Services.Raid.IsInRaid()
        or page.syncHistoryControls and page.syncHistoryControls.historyToolbar and page.syncHistoryControls.historyToolbar:IsShown() then button:Hide(); return end
    PlaceConvertRaidButton(page, button)
    button:Show()
    Raider.UI.ComponentsAPI.SetButtonEnabled(button, Raider.Services.Raid.CanConvertPartyToRaid())
end

function RaidManagement.AttachViewToggle(page, onChanged)
    page.onRaidViewChanged = onChanged
    page.viewButton:SetScript("OnClick", function()
        page.activeToolMenu = page.activeToolMenu ~= "view" and "view" or nil
        RaidManagement.UpdateToolSubmenu(page)
    end)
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
    if page.toolActionSpecs then return page.toolActionSpecs[kind] end
    local importSr = {key = "import-sr", source = controls.import, caption = "Import SR", icon = "import"}
    local lootRules = {key = "loot-rules", source = controls.lootRules, caption = "Set Loot Rules", icon = "rules"}
    local lmConfig = {key = "lm-config", source = page.lmConfigToggle, caption = "LM Config", icon = "settings"}
    local resetLoot = {key = "reset-loot", source = controls.resetLoot, caption = "Reset Loot History", icon = "reset"}
    page.toolActionSpecs = {
        view = {{key="list",caption="List",icon="list"}, {key="groups",caption="Groups",icon="groups"}},
        session = {{key="recording",source=controls.live,icon="start"},
            {key="switch-session",source=controls.switchSession,caption="Switch Session",icon="ping"},
            {key="sync",source=controls.raidSync,caption="Raid Sync",icon="refresh"},
            {key = "raid-log", source = controls.raidLog, caption = "Raid Log", icon = "rules"},
            {key="save",source=controls.export,caption="Save Raid",icon="save"},
            {key="leave",source=controls.leave,caption="Leave Session",icon="quit"},
            {key="quit",source=controls.quit,caption="End & Save",icon="stop"}},
        config = {importSr, lootRules, lmConfig, resetLoot},
        loot = {
            {key = "loot-mode", source = controls.lootMasterMode, caption = "Loot Master Mode", icon = "loot_tools"},
            lmConfig,
            {key = "new-roll", source = controls.newRoll, caption = "New Roll", icon = "dice"},
            {key = "reycoin", source = controls.reycoin, caption = "Reycoin List", icon = "lootmaster"},
            importSr,
            {key = "share-sr", source = controls.shareSr, caption = "Share SR", icon = "link"},
            lootRules,
            {key = "send-loot-rules", source = controls.sendLootRules, caption = "Share Rules", icon = "rules"},
            resetLoot,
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
    local panel = option:GetParent()
    panel:Hide()
    local viewPage = panel.raidViewPage
    if viewPage then
        viewPage.raidView = option.toolKey
        viewPage.onRaidViewChanged()
    else InvokeActionSource(option.toolSource) end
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
        local belowLimit = Session.CheckActiveRaidLimit(Raider.Runtime and Raider.Runtime.replica)
        return {
            active = active, test = test, primaryLabel = active and "Open Raid" or "Start new raid",
            canStart = not active and belowLimit,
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
        local source = key == "raid-log" and controls.raidLog
        if key == "switch-session" then source=controls.switchSession end
        if not source then
            for _, spec in ipairs(ToolSpecs(page, "loot")) do
                if spec.key == key then source = spec.source; break end
            end
        end
        RaidManagement.UpdateActionAvailability(page, state.test)
        if not SourceEnabled(source) then return false end
        return InvokeActionSource(source)
    end
    return actions
end

function RaidManagement.UpdateToolSubmenu(page)
    local UI = Raider.UI.ComponentsAPI
    local controls = page.refreshControls
    page.toolDropdowns = page.toolDropdowns or {}
    for key, panel in pairs(page.toolDropdowns) do if key ~= page.activeToolMenu then panel:Hide() end end
    UI.SetClassicButtonSelected(controls.lootConfig, page.activeToolMenu == "config")
    UI.SetClassicButtonSelected(controls.session, page.activeToolMenu == "session")
    UI.SetClassicButtonSelected(page.viewButton, page.activeToolMenu == "view")
    if not page.activeToolMenu then return end
    local key = page.activeToolMenu
    local toggle = key == "view" and page.viewButton or key == "session" and controls.session or controls.lootConfig
    local iconSize, iconInset, labelRight = 13, 7, 8
    local labelLeft = iconInset + iconSize + 4
    local panel = page.toolDropdowns[key]
    if not panel then
        local specs = ToolSpecs(page, key)
        panel = UI.CreateDropdownPanel(page, toggle, 230, 8 + table.getn(specs) * 24 + (table.getn(specs) - 1) * 4, 80)
        if key == "view" then panel.raidViewPage = page end
        panel.bootyMinimumFrameLevel = page:GetFrameLevel() + 80
        UI.Window.ApplyProjectSurface(panel)
        UI.RegisterSkinCallback(function() UI.Window.ApplyProjectSurface(panel) end)
        panel:ClearAllPoints(); panel:SetPoint("TOPRIGHT", toggle, "BOTTOMRIGHT", 0, -2)
        if panel.SetClampedToScreen then panel:SetClampedToScreen(true) end
        for index = 1, table.getn(specs) do
            local option = UI.CreateSelectionButton(panel, nil, "", 222, 24)
            option.toolKey=specs[index].key;option.toolSource=specs[index].source;option.toolCaption=specs[index].caption
            option.bootyHoverTextColor = {1, 0.82, 0.28}
            UI.SetClassicButtonIcon(option, specs[index].icon, iconSize, iconInset, 0)
            UI.SetButtonLabelInsets(option, labelLeft, labelRight)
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
            if option.toolKey == "recording" then
                UI.SetClassicButtonIcon(option, option.toolSource.bootyClassicIconKey, iconSize, iconInset, 0)
            end
            UI.SetButtonEnabled(option, key == "view" or SourceEnabled(option.toolSource))
            if key == "view" then UI.SetClassicButtonSelected(option, option.toolKey == page.raidView) end
            option.label:ClearAllPoints(); option.label:SetPoint("LEFT", option, "LEFT", labelLeft, 0); option.label:SetWidth(0)
            choiceWidth = math.max(choiceWidth, math.ceil(option.label:GetStringWidth()) + labelLeft + labelRight + 2)
            option:Show();visible=visible+1
        else option:Hide() end
    end
    for index = 1, table.getn(panel.options) do
        panel.options[index]:SetWidth(choiceWidth)
        panel.options[index].label:SetWidth(math.max(1, choiceWidth - labelLeft - labelRight))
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

local function PlaceSessionButton(page, height)
    local session = page.sessionButton
    UI.SizeClassicButton(session, 88, height, 1)
    session:ClearAllPoints()
    session:SetPoint("RIGHT", page.raidInfoButton, "LEFT", -6, 0)
    if page.convertRaidButton:IsShown() then PlaceConvertRaidButton(page, page.convertRaidButton) end
end

local function PlaceLootToolbarButtons(page, pageWidth, top, height, leftReserve)
    local edge, gap, rowGap = 8, 8, 6
    local rowWidth = math.max(1, pageWidth - 2 * edge)
    local available = math.max(1, rowWidth - leftReserve)
    local used, offset = 0, 0
    local level = page.classicToolbar:GetFrameLevel() + 2
    for _, button in ipairs(page.lootToolbar) do
        if used > 0 and used + button.bootyFlowWidth > available then
            used = 0
            offset = offset + height + rowGap
            available = rowWidth
        end
        local width = math.min(button.bootyFlowWidth, available)
        UI.SizeClassicButton(button, width, height, 1)
        button:ClearAllPoints()
        button:SetPoint("TOPRIGHT", page, "TOPRIGHT", -edge - used, top - offset)
        button:SetFrameLevel(level)
        used = used + width + gap
    end
    page.raidToolsOffset = offset
    return offset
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
        local sectionOffset = page.classicSectionOffset or 0
        local UI = Raider.UI.ComponentsAPI
        local pageWidth = Roster.GetPageSpan(page)
        local trailing = page.raidInfoButton and page.raidInfoButton:IsShown() and page.raidInfoButton:GetWidth()+8 or 0
        trailing = trailing + page.sessionButton:GetWidth()+6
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
        page.exportButton:Hide();page.quitButton:Hide();page.leaveButton:Hide()
        local nameWidth = math.max(48, nameLabel:GetStringWidth() + 4)
        local metaWidth = math.max(42, metaLabel:GetStringWidth() + 4)
        local savedWidth = math.min(pageWidth-24, math.max(108, page.classicSaved.label:GetStringWidth()+20))
        local total = nameWidth + metaWidth + savedWidth + (showIssues and 96 or 0) + (showIssues and 32 or 24) + trackingSpace
        local compact = total > available
        local actionOffset = compact and math.max(30, nameLabel:GetHeight()+4, metaLabel:GetHeight()+4) or 0
        local extraOffset = 0
        local top, left = -9 - sectionOffset, 6
        local labelY, labelLimit = top - actionOffset, available
        if compact then
            page.classicRaidName:Show()
            metaLabel:SetText(raidId)
            page.classicSaved:SetText(savedText)
            metaWidth = math.min(math.max(42, metaLabel:GetStringWidth() + 4), math.max(1, (pageWidth - 36 - savedWidth) * 0.45))
            left = PlaceRaidHeaderLabel(page, page.classicMeta, metaWidth, top, left)
            left = PlaceRaidHeaderLabel(page, page.classicRaidName, math.min(nameWidth, math.max(1, pageWidth - savedWidth - metaWidth - 36)), top, left)
            PlaceRaidHeaderButton(page, page.classicSaved, savedWidth, top, left, 1)
            left = 6
            if showIssues then
                local issueWidth = 96
                if issueWidth + trackingSpace > available then
                    page.classicIssues:SetText(string.gsub(page.classicIssues.bootyRaidIssuesText, "[^%d].*$", ""))
                    issueWidth = 40
                end
                if issueWidth > available then
                    extraOffset = 30
                    labelY, labelLimit = labelY - extraOffset, pageWidth - 12
                end
                left = PlaceRaidHeaderButton(page, page.classicIssues, issueWidth, labelY, left, 1)
            end
        else
            page.classicRaidName:Show()
            left = PlaceRaidHeaderLabel(page, page.classicMeta, metaWidth, top, left)
            left = PlaceRaidHeaderLabel(page, page.classicRaidName, nameWidth, top, left)
            left = PlaceRaidHeaderButton(page, page.classicSaved, savedWidth, top, left, 1)
            if showIssues then left = PlaceRaidHeaderButton(page, page.classicIssues, 96, top, left, 1) end
        end
        if trackingWidth>0 then
            if compact and extraOffset == 0 and trackingWidth > labelLimit + 6 - left then
                extraOffset = 30
                labelY, labelLimit, left = labelY - extraOffset, pageWidth - 12, 6
            end
            PlaceRaidHeaderLabel(page,tracking,math.min(trackingWidth,math.max(1,labelLimit+6-left)),labelY,left)
        end
        page.classicActionOffset = actionOffset + extraOffset
        UI.SetButtonLabelInsets(page.classicSaved, 8, 4)
        if page.raidInfoButton then
            page.raidInfoButton:ClearAllPoints(); page.raidInfoButton:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, top - actionOffset)
            page.raidInfoButton:Show()
        end
        PlaceSessionButton(page, 26)
        local toolbarTop = -48 - sectionOffset - page.classicActionOffset
        local extraHeight = PlaceLootToolbarButtons(page, pageWidth, toolbarTop - 8, 26, 0)
        PlaceToolsToolbar(page, toolbarTop, extraHeight)
        page.classicSummary:Hide()
        return
    end
    PlaceSessionButton(page, 22)
    local pageWidth = Roster.GetPageSpan(page)
    local availableOnLeft = math.max(0, pageWidth - page.lootToolbar[1].bootyFlowWidth - 16)
    local export = page.exportButton
    local saveSpace = export:GetWidth() + 8
    if saveSpace <= availableOnLeft then
        export:ClearAllPoints()
        export:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -42)
    else
        saveSpace = 0
        export:Hide()
    end
    local trackingReserve = math.min(trackingSpace, availableOnLeft - saveSpace)
    PlaceLootToolbarButtons(page, pageWidth, -42, 22, saveSpace + trackingReserve)
    if trackingWidth>0 then
        PlaceRaidHeaderLabel(page, tracking, math.max(1, trackingReserve - 8), -44, 8 + saveSpace)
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
    local ToggleReserveSharing = SoftReserve.AttachReserveSharing(options)
    local function SendRules()
        local sent, message = Raider.Services.Raid.SendLootRules(options.getRules())
        if not sent and message then options.printMessage(message) end
    end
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
        local allowed,reason=Raider.Runtime.CanStartNewRaid()
        if not allowed then options.reportError(reason); return end
        newRaidDialog:Open()
    end)
    controls.testRaid:SetScript("OnClick", function()
        options.startTestRaid(); options.beginRaidSession(); options.setHistoricalLoaded(false); options.setScanReady(true); options.refresh()
    end)
    Session.AttachSaveActions(options, controls, offerCurrentRaidRefresh, SoftReserve.ResetIssueAttention)
    controls.session:SetScript("OnClick",function()
        options.page.activeToolMenu=options.page.activeToolMenu~="session" and "session" or nil;options.refresh()
    end)
    controls.lootConfig:SetScript("OnClick", function()
        options.page.activeToolMenu = options.page.activeToolMenu ~= "config" and "config" or nil
        options.refresh()
    end)
    controls.import:SetScript("OnClick", function()
        importDialog:Open("")
    end)
    controls.shareSr:SetScript("OnClick", ToggleReserveSharing)
    controls.lootRules:SetScript("OnClick", function() lootRulesDialog:Open() end)
    controls.sendLootRules:SetScript("OnClick", function()
        local dialog = options.page.shareRulesDialog
        if dialog and dialog:IsShown() then dialog:Hide(); return end
        if not dialog then
            dialog = UI.Window.CreateProjectConfirmation("BootyRaiderShareRulesDialog", "Share Rules", "Share", "rules", {modal=false})
            if Raider.Artwork then Raider.Artwork.AttachWindow(dialog) end
            options.page.shareRulesDialog = dialog
            if UI.WindowStack then UI.WindowStack.SetOwner(dialog, options.page) end
            UI.RegisterEscapeDialog(dialog)
        end
        dialog:Open("Send the current loot rules to the raid as a Raid Warning?", SendRules)
    end)
    controls.live:SetScript("OnClick", function()
        if options.isTestRaid and options.isTestRaid() then return end
        if options.getRecordingStatus()=="recording" then options.pauseRecording();options.refresh()
        else offerCurrentRaidRefresh() end
    end)
    options.page.recordingWarning.start:SetScript("OnClick", offerCurrentRaidRefresh)
    return RaidManagement.CreateQuickActions(options, loadSelectedRaid)
end
