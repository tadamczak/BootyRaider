local Raider = BootyRaider
local Roster = Raider.Modules.RaidRoster
local List = Roster.List
local Match = Raider.Core and Raider.Core.Compatibility and Raider.Core.Compatibility.Match or string.match

local normalHeaderPositions = { 12, 172, 252, 347, 500 }
local normalHeaderWidths = { 155, 70, 85, 138, 55 }
local lootHeaderPositions = { 3, 0, 105, 170, 250 }
local lootHeaderWidths = { 90, 0, 55, 72, 35 }
local lootRowStep, lootRowsTop, lootBottom = 24, 48, 8
local emptyLootHeight = 52

local raidActionSpecs = { { "Leader", "leader" }, { "Assist", "assistant" }, { "Loot Master", "lootmaster" }, { "Remove", "remove" }, { "Report", "report" }, { "Ignore", "ignore" } }
local listHeaderSpecs = {
    { "Name", "name", 12, 155 },
    { "Group", "subgroup", 172, 70 },
    { "Class", "class", 252, 85 },
    { "Guild rank", "guildRank", 347, 138 },
    { "SR", "sr", 500, 55 },
    { "Lvl", "level", 555, 45 },
}

local function OnListHeaderClick()
    this.headerController.onSort(this.sortKey, this.defaultAscending)
end

local function OnListViewportScroll()
    FauxScrollFrame_OnVerticalScroll(this.rowStep or 21, this.refreshCallback)
end

local function OnRaidActionClick()
    local row = this.ownerRow
    if row and row.controller and row.controller.onAction then row.controller.onAction(row, this.action) end
end

local function OnGroupClick()
    local row = this.ownerRow
    if row and row.displayedMember and row.displayedMember.leftAt then return end
    if row and row.controller and row.controller.onGroup then row.controller.onGroup(row) end
end

local function ShowSoftReserveItem(owner, target)
    if owner.itemId then Raider.UI.ComponentsAPI.ShowItemTooltip(owner, target)
    elseif owner.itemName then
        Raider.UI.ComponentsAPI.AnchorTooltip(target); GameTooltip:SetText(owner.itemName); GameTooltip:Show()
    end
end
local function OnSoftReserveClick() Raider.UI.ComponentsAPI.HandleItemClick(this) end
local function OnSoftReserveLeave() GameTooltip:Hide() end
local function OnSoftReserveDeleteClick()
    local row = this.ownerRow
    if row and row.controller and row.controller.onRemoveSoftReserve then row.controller.onRemoveSoftReserve(row) end
end
local function OnSoftReserveEditClick()
    local row = this.ownerRow
    if row and row.controller and row.controller.onEditSoftReserve then row.controller.onEditSoftReserve(row) end
end
local function OpenLootItem(owner, target)
    if not IsShiftKeyDown() and not IsControlKeyDown() and Raider.Modules.MasterLootWindow and Raider.Modules.MasterLootWindow.ShowHistory then
        Raider.Modules.MasterLootWindow.ShowHistory(owner.itemLink or owner.itemName, owner.rollHistory, owner.itemId, owner.itemName)
    else
        Raider.UI.ComponentsAPI.HandleItemClick(owner, target)
    end
end

local function OnRaidRowClick()
    if not this.displayedMember or not this.controller then return end
    if arg1 == "RightButton" then
        if this.displayedMember.leftAt then return end
        if this.controller.onContext then this.controller.onContext(this) end
    elseif this.controller.onSelect then
        this.controller.onSelect(this)
    end
end

local function OnRaidRowEnter()
    local settings = BootyRaiderDB
    this.bootyRaidHovered = true
    if settings.raidListShowHoverBorder or this.bootyProjectOutline then
        Raider.UI.ComponentsAPI.SetProjectButtonOutline(this, settings.raidListShowHoverBorder, settings.raidListHoverBorderSize, settings.raidListHoverBorderColor)
    end
    if this.displayedMember and this.controller and not this.controller.isSelected(this.displayedMember) then
        local color = BootyRaiderDB.raidListHoverColor
        Raider.UI.ComponentsAPI.SetRowColor(this, color, 0.98)
    end
end

local function OnRaidRowLeave()
    this.bootyRaidHovered = nil
    if this.bootyProjectOutline then this.bootyProjectOutline:Hide() end
    if this.displayedMember and this.controller and not this.controller.isSelected(this.displayedMember) then
        local color = BootyRaiderDB.raidListBackgroundColor
        Raider.UI.ComponentsAPI.SetAlternatingRowColor(this, color, this.visibleIndex, BootyRaiderDB.raidListOddLightness)
    end
end

local function OnLootScroll()
    local row = this.ownerRow
    if row and row.controller and row.controller.refresh then FauxScrollFrame_OnVerticalScroll(lootRowStep, row.controller.refresh) end
end

local function AddRaidCell(parent, row, key, x, width, hidden)
    row[key] = Raider.UI.ComponentsAPI.CreateLabel(row, nil, "OVERLAY", "GameFontHighlightSmall")
    row[key]:SetPoint("TOPLEFT", parent, "TOPLEFT", x, row.initialY)
    row[key]:SetWidth(width); row[key]:SetHeight(20); row[key]:SetJustifyH("LEFT")
    if hidden then row[key]:Hide() end
end

function List.CreateListRow(parent, index, controller)
    local row = Raider.UI.ComponentsAPI.CreateControl(nil, parent)
    row.controller = controller
    row:SetScript("OnHide",Roster.OnRaidMemberHide)
    row.initialY = -132 - ((index - 1) * 21)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 12, row.initialY)
    row:SetWidth(543); row:SetHeight(20)
    row.name = Raider.UI.ComponentsAPI.CreateLabel(row, nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0); row.name:SetWidth(148); row.name:SetHeight(20); row.name:SetJustifyH("LEFT")
    row.crown = Raider.UI.ComponentsAPI.CreateTexture(row, nil, "OVERLAY")
    row.crown:SetWidth(14); row.crown:SetHeight(14); row.crown:SetPoint("LEFT", row, "LEFT", 1, 0); Raider.UI.ComponentsAPI.SetTextureSource(row.crown, "Interface\\GroupFrame\\UI-Group-LeaderIcon"); row.crown:Hide()
    row.lootMasterIcon = Raider.UI.ComponentsAPI.CreateTexture(row, nil, "OVERLAY")
    row.lootMasterIcon:SetWidth(13); row.lootMasterIcon:SetHeight(13); row.lootMasterIcon:SetPoint("RIGHT", row, "RIGHT", -3, 0); Raider.UI.ComponentsAPI.SetTextureSource(row.lootMasterIcon, "Interface\\GroupFrame\\UI-Group-MasterLooter"); row.lootMasterIcon:Hide()
    AddRaidCell(parent, row, "level", 0, 45, true)
    AddRaidCell(parent, row, "status", 0, 62, true)
    AddRaidCell(parent, row, "group", 172, 70, false)
    row.groupHit = Raider.UI.ComponentsAPI.CreateControl(nil, parent); row.groupHit.ownerRow = row; row.groupHit:Hide()
    row.groupHit:SetScript("OnClick", OnGroupClick)
    AddRaidCell(parent, row, "class", 252, 85, false)
    AddRaidCell(parent, row, "rank", 347, 135, false)
    AddRaidCell(parent, row, "sr", 500, 55, false)
    row.srHit = Raider.UI.ComponentsAPI.CreateControl(nil, row)
    row.srHit.ownerRow = row; row.srHit.label = row.sr; row.srHit:Hide()
    row.srDelete = Raider.UI.ComponentsAPI.CreateGoldToolbarButton(row.srHit, "trash")
    row.srDelete:SetPoint("LEFT", row.srHit, "LEFT", 0, 0); row.srDelete.ownerRow = row; row.srDelete:SetScript("OnClick", OnSoftReserveDeleteClick); row.srDelete:Hide()
    Raider.UI.ComponentsAPI.AttachTooltip(row.srDelete, "Remove Soft Reserve", "Remove this player's assigned Soft Reserve.")
    row.srAdd = Raider.UI.ComponentsAPI.CreateGoldToolbarButton(row.srHit, "plus")
    row.srAdd.ownerRow = row; row.srAdd:SetScript("OnClick", OnSoftReserveEditClick)
    Raider.UI.ComponentsAPI.AttachTooltip(row.srAdd, "Add Soft Reserve", "Choose one SR for this player.")
    row.srEdit = Raider.UI.ComponentsAPI.CreateGoldToolbarButton(row.srHit, "fix")
    row.srActions = {row.srAdd, row.srEdit, row.srDelete}
    row.srEdit:SetPoint("LEFT", row.srDelete, "RIGHT", 2, 0); row.srEdit.ownerRow = row
    row.srEdit:SetScript("OnClick", OnSoftReserveEditClick)
    Raider.UI.ComponentsAPI.AttachTooltip(row.srEdit, "Edit Soft Reserves", "Add or change SR items and allow a loot-rights exception.")
    row.srIcon = Raider.UI.ComponentsAPI.CreateTexture(row.srHit, nil, "ARTWORK")
    row.srIcon:SetWidth(16); row.srIcon:SetHeight(16); row.srIcon:SetPoint("LEFT", row.srHit, "LEFT", 20, 0); row.srIcon:Hide()
    row.srHit.iconRegion = row.srIcon
    local UI = Raider.UI.ComponentsAPI
    if UI.CreateItemNameTarget then
        row.srNameTarget = UI.CreateItemNameTarget(row.srHit, row.sr, ShowSoftReserveItem, UI.HandleItemClick)
    else
        row.srHit:SetScript("OnEnter", function() ShowSoftReserveItem(this, this) end)
        row.srHit:SetScript("OnLeave", OnSoftReserveLeave)
        row.srHit:SetScript("OnClick", OnSoftReserveClick)
    end
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    Raider.UI.ComponentsAPI.ApplyInsetSurface(row, "borderedRow")
    row.lootPanel = Raider.UI.ComponentsAPI.CreateContainer(nil, row)
    row.lootPanel:SetPoint("TOPLEFT", row, "TOPLEFT", 4, -21); row.lootPanel:SetWidth(535); row.lootPanel:SetHeight(106)
    Raider.UI.ComponentsAPI.ApplyInsetSurface(row.lootPanel, "inset")
    row.actions = Raider.UI.ComponentsAPI.CreateContainer(nil, row.lootPanel)
    row.actions:SetPoint("TOPLEFT", row.lootPanel, "TOPLEFT", 7, -7); row.actions:SetPoint("TOPRIGHT", row.lootPanel, "TOPRIGHT", -7, -7); row.actions:SetHeight(22)
    row.actionButtons = {}
    local actionIndex
    for actionIndex = 1, table.getn(raidActionSpecs) do
        local actionButton = Raider.UI.ComponentsAPI.CreateButton(row.actions, nil, raidActionSpecs[actionIndex][1], 58, 19)
        actionButton:SetPoint("LEFT", row.actions, "LEFT", (actionIndex - 1) * 62, 0)
        actionButton.action = raidActionSpecs[actionIndex][2]; actionButton.ownerRow = row; actionButton:SetScript("OnClick", OnRaidActionClick)
        row.actionButtons[actionIndex] = actionButton
    end
    local gold = UI.Theme.colors.goldText
    row.presence = {}
    for index, caption in ipairs({"Joined raid:", "Left raid:"}) do
        local field = {}
        field.label = Raider.UI.ComponentsAPI.CreateLabel(row.lootPanel, nil, "OVERLAY", "GameFontHighlightSmall")
        field.label:SetText(caption)
        field.label:SetTextColor(gold[1], gold[2], gold[3])
        field.value = Raider.UI.ComponentsAPI.CreateLabel(row.lootPanel, nil, "OVERLAY", "GameFontHighlightSmall")
        field.value:SetPoint("LEFT", field.label, "RIGHT", 8, 0);field.value:SetTextColor(1,1,1)
        row.presence[index] = field
    end
    row.presence[1].label:SetPoint("TOPLEFT", row.lootPanel, "TOPLEFT", 10, -8)
    row.presence[2].label:SetPoint("LEFT", row.presence[1].value, "RIGHT", 16, 0)
    row.presenceFont, row.presenceFontSize, row.presenceFontFlags = row.presence[1].label:GetFont()
    row.lootTitle = Raider.UI.ComponentsAPI.CreateLabel(row.lootPanel, nil, "OVERLAY", "GameFontHighlightSmall")
    row.lootTitle:SetPoint("TOPLEFT", row.lootPanel, "TOPLEFT", 10, -29)
    row.lootTitle:SetText("Loot received:"); row.lootTitle:SetTextColor(gold[1], gold[2], gold[3])
    row.lootEmpty = Raider.UI.ComponentsAPI.CreateLabel(row.lootPanel, nil, "OVERLAY", "GameFontDisableSmall")
    row.lootEmpty:SetPoint("LEFT", row.lootTitle, "RIGHT", 8, 0); row.lootEmpty:SetText("No recorded items.")
    row.lootRows = {}
    local lootIndex
    for lootIndex = 1, 25 do
        local lootRow = {}
        lootRow.hit = Raider.UI.ComponentsAPI.CreateControl(nil, row.lootPanel); lootRow.hit:SetHeight(22)
        lootRow.hit:SetPoint("TOPLEFT", row.lootPanel, "TOPLEFT", 8, -lootRowsTop - (lootIndex - 1) * lootRowStep)
        local highlight = Raider.UI.ComponentsAPI.CreateTexture(lootRow.hit, nil, "HIGHLIGHT"); highlight:SetAllPoints(lootRow.hit); Raider.UI.ComponentsAPI.SetTextureFill(highlight, 1, 0.72, 0.12, 0.14)
        lootRow.icon = Raider.UI.ComponentsAPI.CreateTexture(lootRow.hit, nil, "ARTWORK")
        lootRow.icon:SetPoint("LEFT", lootRow.hit, "LEFT", 2, 0); lootRow.icon:SetWidth(20); lootRow.icon:SetHeight(20)
        lootRow.name = Raider.UI.ComponentsAPI.CreateLabel(lootRow.hit, nil, "OVERLAY", "GameFontHighlightSmall")
        lootRow.name:SetPoint("LEFT", lootRow.icon, "RIGHT", 7, 0); lootRow.name:SetJustifyH("LEFT")
        lootRow.hit.label = lootRow.name; lootRow.hit.iconRegion = lootRow.icon
        if not UI.CreateItemNameTarget then
            lootRow.hit:SetScript("OnEnter", function() UI.ShowItemTooltip(this) end)
            lootRow.hit:SetScript("OnLeave", OnSoftReserveLeave)
            lootRow.hit:SetScript("OnClick", function() OpenLootItem(this) end)
        end
        lootRow.hit:Hide()
        row.lootRows[lootIndex] = lootRow
    end
    row.lootScroll = Raider.UI.ComponentsAPI.CreateScrollFrame((parent.bootyLootScrollPrefix or "BootyRaiderRaidLootScroll") .. index, row.lootPanel, "FauxScrollFrameTemplate")
    row.lootScrollBar = getglobal(row.lootScroll:GetName() .. "ScrollBar")
    UI.RegisterSkinnedScrollBar(row.lootScrollBar)
    if row.lootScrollBar then
        row.lootScrollBar:ClearAllPoints()
        UI.SetScrollBarPoint(row.lootScrollBar, "TOPRIGHT", row.lootPanel, "TOPRIGHT", -7, -lootRowsTop - 1)
        UI.SetScrollBarPoint(row.lootScrollBar, "BOTTOMRIGHT", row.lootPanel, "BOTTOMRIGHT", -7, 20)
    end
    row.lootScroll.ownerRow = row; row.lootScroll:SetScript("OnVerticalScroll", OnLootScroll)
    row.lootPanel:Hide(); row:SetScript("OnClick", OnRaidRowClick); row:SetScript("OnEnter", OnRaidRowEnter); row:SetScript("OnLeave", OnRaidRowLeave)
    row:Hide(); row.name:Hide(); row.group:Hide(); row.class:Hide(); row.rank:Hide(); row.sr:Hide(); row.level:Hide()
    row.initialY = nil
    return row
end

function List.CreateListHeaders(page, onSort)
    local ui = { buttons = {}, controller = { onSort = onSort } }
    local index
    for index = 1, table.getn(listHeaderSpecs) do
        local spec = listHeaderSpecs[index]
        local label = Raider.UI.ComponentsAPI.CreateColumnLabel(page, spec[1], "gold")
        label:SetPoint("TOPLEFT", page, "TOPLEFT", spec[3], -110)
        label:SetWidth(spec[4]); label:SetJustifyH("LEFT"); label:SetText(spec[1]); label:Hide()
        local button = Raider.UI.ComponentsAPI.CreateControl(nil, page)
        button:SetPoint("TOPLEFT", page, "TOPLEFT", spec[3], -106); button:SetWidth(spec[4]); button:SetHeight(22)
        button.label = label; button.baseText = spec[1]; button.sortKey = spec[2]; button.defaultAscending = true; button.headerController = ui.controller
        Raider.UI.ComponentsAPI.Table.ApplyHeaderHover(button)
        button:SetScript("OnClick", OnListHeaderClick); button:Hide()
        ui.buttons[index] = button
    end
    ui.name = ui.buttons[1].label; ui.group = ui.buttons[2].label; ui.class = ui.buttons[3].label
    ui.rank = ui.buttons[4].label; ui.sr = ui.buttons[5].label; ui.level = ui.buttons[6].label; ui.levelButton = ui.buttons[6]

    ui.online = Raider.UI.ComponentsAPI.CreateColumnLabel(page, "Status", "gold")
    ui.online:SetWidth(62); ui.online:SetJustifyH("LEFT"); ui.online:SetText("Status"); ui.online:Hide()
    ui.onlineButton = Raider.UI.ComponentsAPI.CreateControl(nil, page)
    ui.onlineButton:SetWidth(62); ui.onlineButton:SetHeight(22); ui.onlineButton.label = ui.online; ui.onlineButton.baseText = "Status"
    ui.onlineButton.sortKey = "online"; ui.onlineButton.defaultAscending = false; ui.onlineButton.headerController = ui.controller
    Raider.UI.ComponentsAPI.Table.ApplyHeaderHover(ui.onlineButton)
    ui.onlineButton:SetScript("OnClick", OnListHeaderClick); ui.onlineButton:Hide()

    page.listColumns = {
        { key = "name", setting = "raidListShowName", fraction = 0.20, header = ui.name, button = ui.buttons[1] },
        { key = "level", setting = "raidListShowLevel", fraction = 0.07, header = ui.level, button = ui.levelButton },
        { key = "status", setting = "raidListShowStatus", fraction = 0.10, header = ui.online, button = ui.onlineButton },
        { key = "group", setting = "raidListShowGroup", fraction = 0.10, header = ui.group, button = ui.buttons[2] },
        { key = "class", setting = "raidListShowClass", fraction = 0.14, header = ui.class, button = ui.buttons[3] },
        { key = "rank", setting = "raidListShowGuildRank", fraction = 0.17, header = ui.rank, button = ui.buttons[4] },
        { key = "sr", setting = "raidListShowSR", fraction = 0.22, header = ui.sr, button = ui.buttons[5] },
    }
    page.listEnabled = {}; page.listPositions = {}; page.listWidths = {}
    page.headerLabels = { ui.name, ui.group, ui.class, ui.rank, ui.sr }
    local headerFont, headerBaseSize, headerFlags = ui.name:GetFont()
    page.bootyHeaderFont, page.bootyHeaderFlags = headerFont, headerFlags
    page.bootyHeaderBaseSize = headerBaseSize
    page.listHeaderUI = ui
    return ui
end

function List.CreateListController(options)
    local controller = {}
    controller.refresh = options.refresh
    controller.isSelected = options.isSelected
    controller.onSelect = options.onSelect
    controller.onRemoveSoftReserve = function(row)
        local member = row and row.displayedMember
        if member and options.removeSoftReserve(member.name) then options.refresh() end
    end
    controller.onAction = function(row, action)
        local member = row and row.displayedMember
        if member and options.runMemberAction(member, action) then options.refresh() end
    end
    controller.onGroup = function(row)
        if options.page.openGroupSelector then options.page.openGroupSelector(row) end
    end
    controller.onContext = function(row)
        if options.page.showMemberMenu then options.page.showMemberMenu(row) end
    end
    options.page.rowController = controller
    return controller
end

function List.CreateListViewport(page, rowCount, controller, scrollName)
    local rows = {}
    local index
    for index = 1, rowCount do rows[index] = List.CreateListRow(page, index, controller) end
    scrollName = scrollName or "BootyRaiderRaidScrollFrame"
    local scrollFrame = Raider.UI.ComponentsAPI.CreateScrollFrame(scrollName, page, "FauxScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", page, "TOPLEFT", -4, -121)
    scrollFrame:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -6, 18)
    page.listRows = rows; page.listScrollFrame = scrollFrame
    page.listScrollBar = getglobal(scrollName .. "ScrollBar")
    Raider.UI.ComponentsAPI.RegisterSkinnedScrollBar(page.listScrollBar)
    return rows, scrollFrame
end

function List.AttachListScroll(page, refresh)
    page.listScrollFrame.refreshCallback = refresh
    page.listScrollFrame:SetScript("OnVerticalScroll", OnListViewportScroll)
end

function List.HideListColumnHeaders(page)
    for _, column in ipairs(page.listColumns) do
        column.header:Hide()
        column.button:Hide()
    end
end

function List.HideListChrome(page)
    if page.filterToolbar then page.filterToolbar:Hide() end
    List.HideListColumnHeaders(page)
    page.listScrollFrame:Hide()
end

function List.HideListTable(page, rows)
    List.HideListChrome(page)
    local index
    for index = 1, table.getn(rows) do
        local row = rows[index]
        row:Hide(); row.name:Hide(); row.level:Hide(); row.status:Hide(); row.group:Hide(); row.groupHit:Hide()
        row.class:Hide(); row.rank:Hide(); row.sr:Hide(); row.lootPanel:Hide()
    end
end

function List.SetListToolbar(page, controls)
    page.listToolbar = controls
end

local function FilterCaptionWidth(page, button)
    local caption = button:GetText() or ""
    local font, size, flags = button.label:GetFont()
    if button.bootyRaidFilterCaption == caption and button.bootyRaidFilterFont == font
        and button.bootyRaidFilterSize == size and button.bootyRaidFilterFlags == flags then
        return button.bootyRaidFilterWidth
    end
    -- A clipped field may report clipped native string bounds. Measure the
    -- full caption with one pooled, unbounded region, using the field's font.
    local measure = page.bootyRaidFilterMeasure
    if not measure then
        measure = Raider.UI.ComponentsAPI.CreateLabel(page, nil, "OVERLAY", "GameFontHighlightSmall")
        measure:SetWidth(0); measure:Hide(); page.bootyRaidFilterMeasure = measure
    end
    measure:SetFont(font, size, flags); measure:SetText(caption)
    local width = math.max(84, math.ceil(measure:GetStringWidth()) + 30)
    button.bootyRaidFilterCaption, button.bootyRaidFilterFont = caption, font
    button.bootyRaidFilterSize, button.bootyRaidFilterFlags, button.bootyRaidFilterWidth = size, flags, width
    return width
end

function List.LayoutListToolbar(page, lootMasterMode, settings)
    local controls = page.listToolbar
    if lootMasterMode then
        page.reyCoinToggle:Show()
        if not page.reyCoinConfigWrapped then
            local configClick = page.lmConfigToggle:GetScript("OnClick")
            if configClick then
                page.lmConfigToggle:SetScript("OnClick", function()
                    page.reyCoinPanel:Hide()
                    configClick()
                end)
                page.reyCoinConfigWrapped = true
            end
        end
        controls.filterLabel:Hide(); controls.resetButton:Hide(); controls.refreshButton:Hide(); controls.searchLabel:Hide(); if page.filterToolbar then page.filterToolbar:Hide() end
        controls.modeButton:SetScale(1); controls.minimizeButton:SetScale(1)
        controls.modeButton:ClearAllPoints(); controls.modeButton:SetPoint("TOPRIGHT", page, "TOPRIGHT", -6, -8); controls.modeButton:SetWidth(18); controls.modeButton:SetHeight(18); Raider.UI.ComponentsAPI.SetWindowButtonAction(controls.modeButton, "close")
        controls.minimizeButton:ClearAllPoints(); controls.minimizeButton:SetPoint("RIGHT", controls.modeButton, "LEFT", -4, 0); controls.minimizeButton:SetWidth(18); controls.minimizeButton:SetHeight(18); Raider.UI.ComponentsAPI.SetWindowButtonAction(controls.minimizeButton, "minimize")
        Raider.UI.ComponentsAPI.SetClassicButtonCompact(controls.modeButton, true)
        if controls.modeButton.bootyClassicIconKey then Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.modeButton, nil) end
        controls.searchLabel:ClearAllPoints(); controls.searchLabel:SetPoint("TOPLEFT", page, "TOPLEFT", 4, -10); controls.searchLabel:SetWidth(52); controls.searchLabel:SetJustifyH("LEFT"); controls.searchLabel:SetText("LM Mode")
        page.lmConfigToggle:ClearAllPoints(); page.lmConfigToggle:SetPoint("RIGHT", controls.minimizeButton, "LEFT", -4, 0)
        controls.searchLabel:Hide(); controls.searchBox:Hide(); controls.classButton:Hide(); controls.rankButton:Hide()
        return
    end

    local classic = Raider.UI.ComponentsAPI.IsClassicSkin()
    page.reyCoinToggle:Hide(); page.lmConfigToggle:Hide()
    if not page.lootMasterController or not page.lootMasterController.IsVisible() then if not page.reyCoinSolo then page.reyCoinPanel:Hide() end; if not page.lmConfigSolo then page.lmConfigPanel:Hide() end end
    local submenuOffset = (page.raidToolsOffset or 0) + (classic and ((page.classicSectionOffset or 0) + (page.classicActionOffset or 0)) or 0)
    local pageWidth = Roster.GetPageSpan(page)
    local available = math.max(1, pageWidth - 12)
    local toolbar = page.filterToolbar or page
    local view = page.viewButton
    local showFilters = settings.raidListShowFilters
    local showSearch = settings.raidListShowSearch
    local toolbarTop = -92 - submenuOffset
    local bottomBevel = 0
    if classic and page.classicToolbar then
        local _, _, _, _, toolsTop = page.classicToolbar:GetPoint(1)
        toolbarTop = toolsTop - page.classicToolbar:GetHeight()
        -- The lower nine-slice includes three dark inset pixels before its visible edge.
        bottomBevel = 3
    end
    local baseHeight = toolbarTop + 130 + submenuOffset
    local rowHeight, rowGap = 24, 6
    local rowTop = (baseHeight - rowHeight - bottomBevel) / 2
    local viewWidth, viewGap = 0, 8
    local firstRowWidth = available
    if view then
        view.bootyFlowWidth = view.bootyFlowWidth or view:GetWidth()
        viewWidth = math.min(available, view.bootyFlowWidth)
        firstRowWidth = math.max(0, available - viewWidth - viewGap)
    end
    controls.filterLabel:Hide()
    local filterBottom, filterWidth = rowTop + rowHeight, 0
    local wrappedRight = 0
    local refreshWidth = controls.refreshButton:GetWidth() + 4
    local inlineSearch = false
    if showFilters then
        controls.classButton.bootyFlowWidth = FilterCaptionWidth(page, controls.classButton)
        controls.rankButton.bootyFlowWidth = FilterCaptionWidth(page, controls.rankButton)
        controls.classButton:SetHeight(24); controls.rankButton:SetHeight(24); controls.resetButton:SetHeight(24)
        local flow = page.bootyRaidFilterFlow
        if not flow then
            controls.resetButton.bootyFlowWidth = controls.resetButton:GetWidth()
            flow = {controls.classButton, controls.rankButton, controls.resetButton}; page.bootyRaidFilterFlow = flow
        end
        filterWidth = controls.classButton.bootyFlowWidth + controls.rankButton.bootyFlowWidth + controls.resetButton.bootyFlowWidth + 16
        inlineSearch = showSearch and firstRowWidth - filterWidth - 10 - refreshWidth >= 90
        local shareFirstRow = inlineSearch or (not showSearch and filterWidth <= firstRowWidth)
        filterBottom = Raider.UI.ComponentsAPI.LayoutFlow(toolbar, flow, 6, rowTop, shareFirstRow and firstRowWidth or available, 8)
        if filterBottom > rowTop + rowHeight then
            for _, control in ipairs(flow) do
                local _, _, _, x, y = control:GetPoint(1)
                if y < -rowTop then wrappedRight = math.max(wrappedRight, x + control:GetWidth()) end
            end
        end
        Raider.UI.ComponentsAPI.FitButtonLabel(controls.classButton, math.max(1, controls.classButton:GetWidth() - 28))
        Raider.UI.ComponentsAPI.FitButtonLabel(controls.rankButton, math.max(1, controls.rankButton:GetWidth() - 28))
    end
    Raider.UI.ComponentsAPI.SetClassicButtonCompact(controls.modeButton, false)
    controls.modeButton:SetWidth(96); controls.modeButton:SetHeight(22)
    if not controls.modeButton.bootyClassicIconKey then Raider.UI.ComponentsAPI.SetClassicButtonIcon(controls.modeButton, "loot_tools", 13, 7, 0) end
    controls.searchLabel:Hide()
    controls.searchBox:ClearAllPoints()
    local searchTop, viewTop = rowTop, rowTop
    local searchWidth = firstRowWidth - refreshWidth
    if inlineSearch then
        searchWidth = searchWidth - filterWidth - 10
        controls.searchBox:SetPoint("LEFT", controls.resetButton, "RIGHT", 10, 0)
    else
        if showFilters and showSearch then searchTop = filterBottom + rowGap end
        if view then
            if showSearch and searchWidth >= 1 then
                viewTop = searchTop
            elseif showSearch then
                viewTop = searchTop + rowHeight + rowGap
                searchWidth = available - refreshWidth
            elseif showFilters and filterWidth > firstRowWidth then
                viewTop = filterBottom + rowGap
            end
        end
        controls.searchBox:SetPoint("TOPLEFT", toolbar, "TOPLEFT", 6, -searchTop)
    end
    local bottom = filterBottom
    if showSearch then bottom = math.max(bottom, searchTop + rowHeight) end
    page.classicSearchWidth = math.max(1, math.min(178, searchWidth))
    local searchRight = 6 + page.classicSearchWidth + refreshWidth
    if view then
        local besideSearch = showSearch and searchTop > rowTop and viewTop == searchTop
        view:ClearAllPoints()
        if besideSearch then
            view:SetPoint("LEFT", controls.refreshButton, "RIGHT", viewGap, 0)
        else
            view:SetPoint("TOPRIGHT", toolbar, "TOPRIGHT", -6, -viewTop)
        end
        view:SetWidth(viewWidth); view:SetHeight(rowHeight)
        view:SetFrameLevel(toolbar:GetFrameLevel() + 2); view:Show()
        bottom = math.max(bottom, viewTop + rowHeight)
        if viewTop > rowTop then
            local viewRight = besideSearch and searchRight + viewGap + viewWidth or pageWidth - 6
            wrappedRight = math.max(wrappedRight, viewRight)
        end
    end
    page.classicSearchOffset = bottom - rowTop - rowHeight
    if showSearch and searchTop > rowTop then
        wrappedRight = math.max(wrappedRight, searchRight)
    end
    controls.searchBox:SetHeight(24)
    controls.searchBox:SetWidth(page.classicSearchWidth)
    controls.refreshButton:ClearAllPoints(); controls.refreshButton:SetPoint("LEFT", controls.searchBox, "RIGHT", 4, 0)
    local toolbarHeight = baseHeight + page.classicSearchOffset
    if page.filterToolbar then
        page.filterToolbar:ClearAllPoints(); page.filterToolbar:SetPoint("TOPLEFT", page, "TOPLEFT", 0, toolbarTop); page.filterToolbar:SetPoint("TOPRIGHT", page, "TOPRIGHT", 0, toolbarTop)
        page.filterToolbar:SetHeight(toolbarHeight)
    end
    if showFilters then
        controls.filterLabel:Hide(); controls.classButton:Show(); controls.rankButton:Show(); controls.resetButton:Show()
    else
        controls.filterLabel:Hide(); controls.classButton:Hide(); controls.rankButton:Hide(); controls.resetButton:Hide()
    end
    if showSearch then controls.searchLabel:Hide(); controls.searchBox:Show(); controls.refreshButton:Show()
    else controls.searchLabel:Hide(); controls.searchBox:Hide(); controls.refreshButton:Hide() end
    if page.filterToolbar then
        if view or showFilters or showSearch then page.filterToolbar:Show() else page.filterToolbar:Hide() end
    end
    return toolbarTop - toolbarHeight - 4, toolbarTop - baseHeight - 4, wrappedRight
end

function List.SetListRenderer(page, dependencies)
    page.listRenderer = dependencies
end

function List.PrepareListMembers(page, target, data, query, selectedClasses, selectedRanks, selectedName)
    local members = page.participantRows or {};page.participantRows = members
    local names = page.participantNames or {};page.participantNames = names
    -- Stock Lua 5.0 retains the length set by table.insert after nil assignments.
    for index=table.getn(members),1,-1 do table.remove(members,index) end
    for key in pairs(names) do names[key] = nil end
    for collectionIndex = 1, 2 do
        local source = data and (collectionIndex == 1 and data.members or data.departedMembers)
        for _, member in ipairs(source or {}) do
            local key = string.lower(member.name or "")
            if not names[key] then table.insert(members, member);names[key] = true end
        end
    end
    local rankRevision = Raider.Services.Raid.GetGuildRankViewRevision()
    if page.filterData ~= data or page.filterGuildRankRevision ~= rankRevision then
        page.filterController:Build(members)
        page.filterData, page.filterGuildRankRevision = data, rankRevision
    end
    List.FilterMembers(target, members, query, selectedClasses, selectedRanks)
    table.sort(target, page.listRenderer.sortMembers)
    local selectedVisible = false
    local index
    for index = 1, table.getn(target) do
        if target[index].name == selectedName then selectedVisible = true; break end
    end
    if not selectedVisible then page.listRenderer.onSelectionMissing() end
    page.refreshControls.status:SetText(table.getn(target) .. " / " .. table.getn(members) .. " members")
    page.refreshControls.status:Hide()
    return members
end

local function HasRecordedLoot(member)
    return member.loot ~= nil and table.getn(member.loot) > 0
end

local function ExpandedListHeight(availableHeight, memberCount, lootMasterMode, rowStep, member)
    if not member then return nil end
    local panelOffset = rowStep + 4
    if not HasRecordedLoot(member) then
        local height = panelOffset + emptyLootHeight
        if height <= availableHeight then return height end
        return nil
    end
    local minimum = panelOffset + lootRowsTop + lootRowStep + lootBottom
    if minimum > availableHeight then return nil end
    local neighborHeight = lootMasterMode and math.min(2, math.max(0, memberCount - 1)) * rowStep or 0
    return math.min(lootMasterMode and 171 or 195, math.max(minimum, availableHeight - neighborHeight))
end

function List.CompareMembers(a, b, sortKey, ascending)
    if not sortKey then
        if (tonumber(a.subgroup) or 0) == (tonumber(b.subgroup) or 0) then
            return string.lower(a.name or "") < string.lower(b.name or "")
        end
        return (tonumber(a.subgroup) or 0) < (tonumber(b.subgroup) or 0)
    end
    local av, bv = a[sortKey] or "", b[sortKey] or ""
    if sortKey == "subgroup" or sortKey == "level" then
        av, bv = tonumber(av) or 0, tonumber(bv) or 0
    else
        av, bv = string.lower(tostring(av)), string.lower(tostring(bv))
    end
    if av == bv then av, bv = string.lower(a.name or ""), string.lower(b.name or "") end
    if ascending then return av < bv end
    return av > bv
end

function List.CalculateVisibleRows(pageHeight, reservedHeight, rowStep, poolSize, minimum)
    local height = math.max(0, (tonumber(pageHeight) or 0) - (tonumber(reservedHeight) or 0))
    local step = math.max(1, tonumber(rowStep) or 1)
    return math.max(tonumber(minimum) or 0, math.min(tonumber(poolSize) or 0, math.floor(height / step)))
end

function List.PrintListLayoutDiagnostics(page, members, selectedName)
    local frame = page.listScrollFrame
    local rows = page.listRows
    local first = rows and rows[1]
    local last
    local shown = 0
    local index
    for index = 1, table.getn(rows or {}) do
        if rows[index]:IsShown() then last = rows[index]; shown = shown + 1 end
    end
    local function number(value) return tonumber(value) or 0 end
    DEFAULT_CHAT_FRAME:AddMessage(string.format("Raider raid bounds: page %.0fx%.0f at %.0f..%.0f; viewport %.0fx%.0f", number(page:GetWidth()), number(page:GetHeight()), number(page:GetLeft()), number(page:GetRight()), number(frame:GetWidth()), number(frame:GetHeight())))
    DEFAULT_CHAT_FRAME:AddMessage(string.format("Raider raid rows: members=%d shown=%d selected=%s step=%d offset=%d warnings=%s/%s", table.getn(members or {}), shown, tostring(selectedName or "none"), number(frame.rowStep), number(frame.offset), tostring(page.softReserveWarning:IsShown()), tostring(page.missingSoftReserveWarning:IsShown())))
    DEFAULT_CHAT_FRAME:AddMessage(string.format("Raider raid edges: page right=%.0f bottom=%.0f; row right=%.0f last bottom=%.0f; scroll right=%.0f bottom=%.0f", number(page:GetRight()), number(page:GetBottom()), first and number(first:GetRight()) or 0, last and number(last:GetBottom()) or 0, page.listScrollBar and number(page.listScrollBar:GetRight()) or 0, page.listScrollBar and number(page.listScrollBar:GetBottom()) or 0))
end


function List.FilterMembers(target, members, query, selectedClasses, selectedRanks)
    local targetIndex
    for targetIndex = table.getn(target), 1, -1 do table.remove(target, targetIndex) end
    local memberIndex
    for memberIndex = 1, table.getn(members) do
        local member = members[memberIndex]
        local className = member.class ~= "" and member.class or "Unknown"
        local rankName = Raider.Services.Raid.GetRosterGuildRank(member)
        if selectedClasses[className] and selectedRanks[rankName] then
            if query == "" then
                table.insert(target, member)
            else
                local searchable = string.lower((member.name or "") .. " " .. tostring(member.subgroup or "") .. " " .. className .. " " .. rankName .. " " .. tostring(member.sr or ""))
                if string.find(searchable, query, 1, true) then table.insert(target, member) end
            end
        end
    end
    return target
end

function List.MeasureListHeight(width, page)
    return page.bootyListMeasuredHeight
end

function List.FitListHeaders(page, headerButtons, lootMasterMode)
    if not lootMasterMode then
        for _,column in ipairs(page.listColumns) do
            local label=column.button.label
            label:SetFont(page.bootyHeaderFont,page.bootyHeaderBaseSize,page.bootyHeaderFlags)
            label:SetTextColor(unpack(Raider.UI.ComponentsAPI.TextColors.gold))
            label:SetWidth(math.max(1,column.button:GetWidth()-3));label:SetHeight(page.bootyHeaderBaseSize+3)
        end
        return
    end
    local scale = 1
    local baseSize = lootMasterMode and 10 or (page.bootyHeaderBaseSize or 12)
    local count = lootMasterMode and table.getn(headerButtons) or table.getn(page.listColumns)
    for index = 1, count do
        local button = lootMasterMode and headerButtons[index] or page.listColumns[index].button
        local enabled = lootMasterMode and button:IsVisible() or not lootMasterMode and page.listEnabled[index]
        if enabled then
            local label = button.label
            local font, _, flags = label:GetFont()
            label:SetFont(font, baseSize, flags); label:SetWidth(0)
            if label.SetWordWrap then label:SetWordWrap(false) end
            if label.SetNonSpaceWrap then label:SetNonSpaceWrap(false) end
            scale = math.min(scale, math.max(1, button:GetWidth() - 3) / math.max(1, label:GetStringWidth()))
        end
    end
    for index = 1, count do
        local button = lootMasterMode and headerButtons[index] or page.listColumns[index].button
        local label = button.label
        local font, _, flags = label:GetFont()
        label:SetFont(font, baseSize * scale, flags); label:SetWidth(math.max(1, button:GetWidth() - 3)); label:SetHeight(baseSize * scale + 3)
    end
end

function List.LayoutListHeaders(page, headerButtons, sortKey, lootMasterMode, configuredRowWidth, memberCount, selectedMember, warningHeight)
    local submenuOffset = not lootMasterMode and ((page.raidToolsOffset or 0) + (page.classicSearchOffset or 0)
        + (Raider.UI.ComponentsAPI.IsClassicSkin() and ((page.classicSectionOffset or 0) + (page.classicActionOffset or 0)) or 0)) or 0
    local filterOffset = not lootMasterMode and not page.viewButton and BootyRaiderDB.raidListShowFilters == false and BootyRaiderDB.raidListShowSearch == false and 34 or 0
    local headerY = lootMasterMode and -29 or -134 - submenuOffset + filterOffset
    local rowStartY = lootMasterMode and -46 or -156 - submenuOffset + filterOffset
    local positions = lootMasterMode and lootHeaderPositions or normalHeaderPositions
    local widths = lootMasterMode and lootHeaderWidths or normalHeaderWidths
    local headerIndex
    for headerIndex = 1, 5 do
        local label = page.headerLabels[headerIndex]
        label:ClearAllPoints()
        label:SetPoint("TOPLEFT", page, "TOPLEFT", positions[headerIndex], headerY)
        label:SetWidth(widths[headerIndex])
        label:SetFontObject(lootMasterMode and GameFontNormalSmall or GameFontNormal)
        local button = headerButtons[headerIndex]
        button:ClearAllPoints()
        button:SetPoint("TOPLEFT", page, "TOPLEFT", positions[headerIndex], headerY + 4)
        button:SetWidth(widths[headerIndex])
        button:SetHeight(lootMasterMode and 15 or 22)
    end
    page.headerLabels[1]:Show()
    if lootMasterMode then page.headerLabels[2]:Hide() else page.headerLabels[2]:Show() end
    page.headerLabels[3]:Show(); page.headerLabels[4]:Show(); page.headerLabels[5]:Show()
    for headerIndex = 1, table.getn(headerButtons) do
        local header = headerButtons[headerIndex]
        if lootMasterMode and header.sortKey == "subgroup" then header:Hide() else header:Show() end
        header.label:SetText(header.baseText)
        header.label:SetTextColor(1, 0.82, 0)
    end

    local tableLeft = lootMasterMode and 1.5 or 6
    local pageWidth, pageHeight = Roster.GetPageSpan(page)
    local classic = Raider.UI.ComponentsAPI.IsClassicSkin()
    local rowStep = lootMasterMode and 21 or ((tonumber(BootyRaiderDB.raidListRowHeight) or 20) + 1)
    local bottom = lootMasterMode and 1.5 or ((classic and 4 or 11) + (warningHeight or 0))
    local bodyHeight = math.max(1, pageHeight + rowStartY - bottom)
    local count = memberCount or 0
    local expandedHeight = ExpandedListHeight(bodyHeight, count, lootMasterMode, rowStep, selectedMember)
    page.bootyListMeasuredHeight = count * rowStep + (expandedHeight and expandedHeight - rowStep or 0)
    local fullWidth = math.max(1, pageWidth - tableLeft - (lootMasterMode and 3 or 4))
    local UI = Raider.UI.ComponentsAPI
    local resolvedWidth, _, overflow = UI.ResolveScrollLayout(fullWidth, bodyHeight, UI.ScrollGutter, List.MeasureListHeight, page)
    page.bootyListScrollGutter = overflow and UI.ScrollGutter or 0
    local tableRight = tableLeft + resolvedWidth
    local availableWidth = math.max(1, tableRight - tableLeft)
    local tableWidth = availableWidth
    if lootMasterMode then
        local columns = page.bootyLootColumns or {}; page.bootyLootColumns = columns
        local scale = math.min(1, math.max(1, tableWidth - 35) / 250)
        local fontSize
        if page.listRows and page.listRows[1] then local _, size = page.listRows[1].name:GetFont(); fontSize = size end
        columns.nameInset = math.max(2, (20 - (fontSize or 12)) / 2)
        columns.nameWidth = math.max(1, 105 * scale - 5)
        columns.classX = tableLeft + 105 * scale
        columns.rankX = tableLeft + 170 * scale
        columns.srX = tableLeft + 250 * scale
        columns.classWidth = math.max(1, columns.rankX - columns.classX - 5)
        columns.rankWidth = math.max(1, columns.srX - columns.rankX - 5)
        columns.srWidth = math.max(1, tableWidth - 250 * scale)
        local labels, buttons = page.headerLabels, headerButtons
        labels[1]:ClearAllPoints(); labels[1]:SetPoint("TOPLEFT", page, "TOPLEFT", tableLeft + columns.nameInset, headerY); labels[1]:SetWidth(math.max(1, columns.nameWidth - columns.nameInset))
        buttons[1]:ClearAllPoints(); buttons[1]:SetPoint("TOPLEFT", page, "TOPLEFT", tableLeft + columns.nameInset, headerY + 4); buttons[1]:SetWidth(math.max(1, columns.nameWidth - columns.nameInset))
        for headerIndex = 3, 5 do
            local x = headerIndex == 3 and columns.classX or (headerIndex == 4 and columns.rankX or columns.srX)
            local width = headerIndex == 3 and columns.classWidth or (headerIndex == 4 and columns.rankWidth or columns.srWidth)
            labels[headerIndex]:ClearAllPoints(); labels[headerIndex]:SetPoint("TOPLEFT", page, "TOPLEFT", x, headerY); labels[headerIndex]:SetWidth(width)
            buttons[headerIndex]:ClearAllPoints(); buttons[headerIndex]:SetPoint("TOPLEFT", page, "TOPLEFT", x, headerY + 4); buttons[headerIndex]:SetWidth(width)
        end
    end
    local proportionalWidth = math.min(tableWidth, tonumber(configuredRowWidth) or tableWidth)
    if not lootMasterMode then
        local fractionTotal, lastEnabled = 0, nil
        for headerIndex = 1, table.getn(page.listColumns) do
            local column = page.listColumns[headerIndex]
            local enabled = BootyRaiderDB[column.setting] ~= false
            page.listEnabled[headerIndex] = enabled
            column.header:Hide(); column.button:Hide()
            if enabled then fractionTotal = fractionTotal + column.fraction; lastEnabled = headerIndex end
        end
        local columnX = tableLeft
        for headerIndex = 1, table.getn(page.listColumns) do
            local column = page.listColumns[headerIndex]
            local width = 0
            if page.listEnabled[headerIndex] then
                if headerIndex == lastEnabled then width = tableLeft + tableWidth - columnX
                else width = math.floor(proportionalWidth * column.fraction / fractionTotal) end
                page.listPositions[headerIndex] = columnX
                page.listWidths[headerIndex] = width
                column.header:ClearAllPoints(); column.header:SetPoint("TOPLEFT", page, "TOPLEFT", columnX, headerY); column.header:SetWidth(width); column.header:Show()
                column.button:ClearAllPoints(); column.button:SetPoint("TOPLEFT", page, "TOPLEFT", columnX, headerY + 4); column.button:SetWidth(width); column.button:Show()
                column.button.label:SetText(column.button.baseText)
                column.button.label:SetTextColor(1, 0.82, 0)
                columnX = columnX + width
            else
                page.listPositions[headerIndex] = columnX
                page.listWidths[headerIndex] = 0
            end
        end
    end
    List.FitListHeaders(page, headerButtons, lootMasterMode)
    return rowStartY, tableLeft, tableWidth, expandedHeight
end

function List.PositionListRow(page, row, rowY, lootMasterMode, tableLeft, tableWidth)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", page, "TOPLEFT", tableLeft, rowY)
    if lootMasterMode then
        local columns = page.bootyLootColumns
        local srWidth = columns and columns.srWidth or math.max(35, tableWidth - 250)
        local classX, rankX, srX = columns and columns.classX or 105, columns and columns.rankX or 170, columns and columns.srX or 250
        local nameInset = columns and columns.nameInset or 2
        row.name:ClearAllPoints(); row.name:SetPoint("TOPLEFT", row, "TOPLEFT", nameInset, 0)
        row.name:SetWidth(math.max(1, (columns and columns.nameWidth or 90) - nameInset))
        row.class:ClearAllPoints(); row.class:SetPoint("TOPLEFT", page, "TOPLEFT", classX, rowY); row.class:SetWidth(columns and columns.classWidth or 55)
        row.rank:ClearAllPoints(); row.rank:SetPoint("TOPLEFT", page, "TOPLEFT", rankX, rowY); row.rank:SetWidth(columns and columns.rankWidth or 72)
        row.srHit:ClearAllPoints(); row.srHit:SetPoint("TOPLEFT", page, "TOPLEFT", srX, rowY); row.srHit:SetWidth(srWidth); row.srHit:SetHeight(20)
        return
    end
    local columnIndex
    for columnIndex = 1, table.getn(page.listColumns) do
        local column = page.listColumns[columnIndex]
        local cell = row[column.key]
        cell:ClearAllPoints()
        if column.key == "name" then cell:SetPoint("TOPLEFT", row, "TOPLEFT", page.listPositions[columnIndex] - tableLeft, 0)
        else cell:SetPoint("TOPLEFT", page, "TOPLEFT", page.listPositions[columnIndex], rowY) end
        cell:SetWidth(page.listWidths[columnIndex]); cell:SetHeight(tonumber(BootyRaiderDB.raidListRowHeight) or 20); cell:SetJustifyV("MIDDLE")
        if column.key == "group" then
            row.groupHit:ClearAllPoints()
            row.groupHit:SetPoint("TOPLEFT", page, "TOPLEFT", page.listPositions[columnIndex], rowY)
            row.groupHit:SetWidth(page.listWidths[columnIndex])
            row.groupHit:SetHeight(tonumber(BootyRaiderDB.raidListRowHeight) or 20)
        elseif column.key == "sr" then
            row.sr:ClearAllPoints(); row.sr:SetPoint("TOPLEFT", page, "TOPLEFT", page.listPositions[columnIndex] + 74, rowY)
            row.sr:SetWidth(math.max(1, page.listWidths[columnIndex] - 74))
            row.srHit:ClearAllPoints(); row.srHit:SetPoint("TOPLEFT", page, "TOPLEFT", page.listPositions[columnIndex], rowY)
            row.srHit:SetWidth(page.listWidths[columnIndex]); row.srHit:SetHeight(tonumber(BootyRaiderDB.raidListRowHeight) or 20)
            row.srIcon:ClearAllPoints(); row.srIcon:SetPoint("LEFT", row.srHit, "LEFT", 56, 0)
        end
    end
end

local function LayoutPresence(row, member, panelWidth)
    row.presence[1].value:SetText(member.joinedAt and date("%Y-%m-%d %H:%M:%S", member.joinedAt) or "Not recorded")
    row.presence[2].value:SetText(member.leftAt and date("%Y-%m-%d %H:%M:%S", member.leftAt) or "Still in raid")
    local font, size, flags = row.presenceFont, row.presenceFontSize, row.presenceFontFlags
    local width = 0
    for _, field in ipairs(row.presence) do
        field.label:SetFont(font, size, flags)
        field.value:SetFont(font, size, flags)
        width = width + field.label:GetStringWidth() + field.value:GetStringWidth()
    end
    local available = math.max(1, panelWidth - 52) -- Side padding, field gaps and the gap between the two times.
    if width > available then
        local fittedSize = math.max(1, math.floor(size * available / width))
        for _, field in ipairs(row.presence) do
            field.label:SetFont(font, fittedSize, flags)
            field.value:SetFont(font, fittedSize, flags)
        end
    end
end

function List.LayoutLootPanel(row, member, tableWidth, expandedHeight, rowStep)
    row.lootPanel:ClearAllPoints()
    row.lootPanel:SetPoint("TOPLEFT", row, "TOPLEFT", 4, -rowStep)
    row.lootPanel:SetWidth(tableWidth - 8)
    local panelHeight = expandedHeight - rowStep - 4
    row.lootPanel:SetHeight(panelHeight)
    LayoutPresence(row, member, tableWidth - 8)
    row.visibleLootRows = math.max(1, math.min(table.getn(row.lootRows), math.floor((panelHeight - lootRowsTop - lootBottom) / lootRowStep)))
    row.actions:Hide()
end

local offlineTextColor = { 1, 1, 1 }
local function SetListTextColor(row, color, shade)
    local r, g, b = color[1] * shade, color[2] * shade, color[3] * shade
    row.name:SetTextColor(r, g, b); row.level:SetTextColor(r, g, b); row.status:SetTextColor(r, g, b)
    row.group:SetTextColor(r, g, b); row.class:SetTextColor(r, g, b); row.rank:SetTextColor(r, g, b); row.sr:SetTextColor(r, g, b)
end

function List.BindListMember(page, row, member, lootMethod, raidLootMasterIndex, lootMasterMode, tableLeft, shorten, attendance)
    if row.bootyProjectOutline then
        local settings = BootyRaiderDB
        Raider.UI.ComponentsAPI.SetProjectButtonOutline(row, row.bootyRaidHovered and settings.raidListShowHoverBorder, settings.raidListHoverBorderSize, settings.raidListHoverBorderColor)
    end
    row.name:SetText(shorten(member.name, 22))
    local memberRank = page.currentRaidRoles and (page.currentRaidRoles[string.lower(member.name or "")] or 0) or tonumber(member.raidRank) or 0
    local showRole = not member.leftAt and not lootMasterMode and BootyRaiderDB.raidListShowRoleIcon and memberRank > 0
    if showRole then
        Raider.UI.ComponentsAPI.SetTextureSource(row.crown, memberRank == 2 and "Interface\\GroupFrame\\UI-Group-LeaderIcon" or "Interface\\GroupFrame\\UI-Group-AssistantIcon")
        row.crown:SetAlpha(1); row.crown:Show()
    else
        row.crown:Hide()
    end
    local showLootMaster = not member.leftAt and not lootMasterMode and BootyRaiderDB.raidListShowLootMaster and lootMethod == "master" and tonumber(raidLootMasterIndex) == tonumber(member.raidIndex)
    local _, fontSize = row.name:GetFont()
    local leftPadding = math.max(2, (row:GetHeight() - (fontSize or 12)) / 2)
    row.crown:ClearAllPoints(); row.crown:SetPoint("LEFT", row, "LEFT", leftPadding, 0)
    row.lootMasterIcon:ClearAllPoints(); row.lootMasterIcon:SetPoint("LEFT", row, "LEFT", leftPadding + (showRole and 15 or 0), 0)
    if showLootMaster then row.lootMasterIcon:Show() else row.lootMasterIcon:Hide() end
    local nameInset = leftPadding + (showRole and 17 or 0) + (showLootMaster and 14 or 0)
    row.name:ClearAllPoints()
    row.name:SetPoint("TOPLEFT", row, "TOPLEFT", (lootMasterMode and 0 or page.listPositions[1] - tableLeft) + nameInset, 0)
    row.name:SetWidth(math.max(1, (lootMasterMode and (page.bootyLootColumns and page.bootyLootColumns.nameWidth or 90) or page.listWidths[1]) - nameInset))
    row.group:SetText(tostring(member.subgroup or ""))
    row.level:SetText(tostring(member.level or ""))
    row.status:SetText(member.leftAt and "Left raid" or member.online and "Online" or "Offline")
    row.class:SetText(shorten(member.class, 12))
    local rankPolicy = Raider.Services.RankPolicy
    local guildRank = Raider.Services.Raid.GetRosterGuildRank(member)
    local displayRank = rankPolicy.GetDisplayName(guildRank, rankPolicy.GetMemberLootAlias(member, true))
    row.rank:SetText(displayRank ~= guildRank and displayRank or shorten(guildRank, 18))
    local itemId = member.srItemIds and member.srItemIds[1]
    local numericId = tonumber(itemId)
    row.srHit.labelPrefix = member.srException and "* " or ""
    local noReserve = not itemId and Raider.Services.RaidRes.HasNoReserve(attendance, member)
    row.sr:SetText(itemId and (row.srHit.labelPrefix .. (numericId and Raider.UI.ComponentsAPI.GetItemLabel(numericId) or itemId)) or noReserve and "No soft reserve" or "")
    row.srHit.itemId, row.srHit.itemName = numericId, itemId and Raider.Services.ItemReference.Name(itemId)
    local srTexture = numericId and BootyLib.Core.Compatibility.ItemIcon(numericId) or nil
    if srTexture then Raider.UI.ComponentsAPI.SetTextureSource(row.srIcon, srTexture); row.srIcon:Show() else row.srIcon:Hide() end
    if itemId and not lootMasterMode then row.srDelete:Show() else row.srDelete:Hide() end
    if not itemId and not lootMasterMode then row.srAdd:Show() else row.srAdd:Hide() end
    if itemId and not lootMasterMode then row.srEdit:Show() else row.srEdit:Hide() end
    local srInset = 0
    for _, action in ipairs(row.srActions) do
        action:ClearAllPoints()
        if action:IsShown() then action:SetPoint("LEFT", row.srHit, "LEFT", srInset, 0); srInset=srInset+action:GetWidth()+2 end
    end
    row.srIcon:ClearAllPoints(); row.srIcon:SetPoint("LEFT", row.srHit, "LEFT", srInset, 0)
    if srTexture then srInset=srInset+18 end
    row.sr:ClearAllPoints(); row.sr:SetPoint("LEFT", row.srHit, "LEFT", srInset, 0)
    row.sr:SetWidth(math.max(1,row.srHit:GetWidth()-srInset))
    if row.srNameTarget then row.srNameTarget:Fit(itemId, row.sr:GetWidth()) end
    local shade = member.online and 1 or 0.55
    SetListTextColor(row, member.online and BootyRaiderDB.raidListTextColor or offlineTextColor, shade)
    row.crown:SetAlpha(member.online and 1 or 0.55); row.lootMasterIcon:SetAlpha(member.online and 1 or 0.55)
    if member.online and BootyRaiderDB.raidClassColors then
        local classKey = string.upper(member.classFile or "")
        local className = string.upper(member.class or "")
        local classColor = (RAID_CLASS_COLORS and (RAID_CLASS_COLORS[classKey] or RAID_CLASS_COLORS[className])) or Raider.UI.ComponentsAPI.Theme.classColors[classKey] or Raider.UI.ComponentsAPI.Theme.classColors[className]
        if classColor then
            row.name:SetTextColor(classColor.r * shade, classColor.g * shade, classColor.b * shade)
            row.class:SetTextColor(classColor.r * shade, classColor.g * shade, classColor.b * shade)
        end
    end
    row:Show()
    if lootMasterMode then
        row.groupHit:Hide(); row.name:Show(); row.level:Hide(); row.group:Hide(); row.status:Hide(); row.class:Show(); row.rank:Show(); row.sr:Show()
        if itemId then row.srHit:Show() else row.srHit:Hide() end
        return
    end
    local columnIndex
    for columnIndex = 1, table.getn(page.listColumns) do
        local column = page.listColumns[columnIndex]
        if page.listEnabled[columnIndex] then row[column.key]:Show() else row[column.key]:Hide() end
    end
    if page.listEnabled[4] then row.groupHit:Show() else row.groupHit:Hide() end
    if page.listEnabled[7] then row.srHit:Show() else row.srHit:Hide() end
    if not page.listEnabled[1] then row.crown:Hide() end
end

local function LayoutLootViewport(row, overflow)
    local UI = Raider.UI.ComponentsAPI
    local rightInset = 7 + (overflow and row.lootScrollBar and UI.ScrollGutter or 0)
    local width = math.max(1, row.lootPanel:GetWidth() - 8 - rightInset)
    if row.lootViewportInset == rightInset and row.lootViewportWidth == width then return end
    row.lootViewportInset = rightInset
    row.lootViewportWidth = width
    row.lootScroll:ClearAllPoints()
    row.lootScroll:SetPoint("TOPLEFT", row.lootPanel, "TOPLEFT", 8, -lootRowsTop)
    row.lootScroll:SetPoint("BOTTOMRIGHT", row.lootPanel, "BOTTOMRIGHT", -rightInset, lootBottom)
    for _, lootRow in ipairs(row.lootRows) do
        lootRow.hit:SetWidth(width)
        lootRow.name:SetWidth(math.max(1, width - 33))
    end
end

function List.ExpandListRow(row, member, expandedHeight, layoutOnly)
    row:SetHeight(expandedHeight)
    local pressedColor = BootyRaiderDB.raidListPressedColor
    Raider.UI.ComponentsAPI.SetRowColor(row, pressedColor, 0.98)
    Raider.UI.ComponentsAPI.SetInsetBorder(row, true, true)
    Raider.UI.ComponentsAPI.SetClassicRowShade(row, false, false, true)
    row.lootPanel:Show()
    local loot = Raider.Services.Raid.GetLootDisplayOrder(member.loot or {})
    local lootCount = table.getn(loot)
    row.lootHasItems = lootCount > 0
    local visibleLootRows = row.visibleLootRows or table.getn(row.lootRows)
    local overflow = lootCount > visibleLootRows
    LayoutLootViewport(row, overflow)
    local lootOffset = Raider.UI.ComponentsAPI.UpdateScrollFrame(row.lootScroll, lootCount, visibleLootRows, lootRowStep)
    if row.lootHasItems then row.lootEmpty:Hide() else row.lootEmpty:Show() end
    local lootIndex
    for lootIndex = 1, table.getn(row.lootRows) do
        local item = lootIndex <= visibleLootRows and loot[lootOffset + lootIndex] or nil
        local lootRow = row.lootRows[lootIndex]
        if item and layoutOnly and lootRow.boundItem == item then
            if lootRow.itemNameTarget then lootRow.itemNameTarget:Fit(lootRow.hit.itemId, lootRow.name:GetWidth()) end
        elseif item then
            lootRow.boundItem = item
            local itemId = tonumber(item.itemId) or tonumber(Match(tostring(item.link or ""), "item:(%d+)"))
            local realName, realLink, _, _, _, _, _, _, ninth, tenth = GetItemInfo(itemId or item.link)
            local refreshedTexture = BootyLib.Core.Compatibility.ItemTexture(ninth, tenth)
            if itemId and type(GetItemIcon) == "function" then refreshedTexture = GetItemIcon(itemId) or refreshedTexture end
            if realName and realName~=item.name then item.name=realName;Raider.Services.Raid.LootDisplayChanged(member.loot,item) end
            if realLink then item.link = realLink end; if refreshedTexture then item.icon = refreshedTexture end
            Raider.UI.ComponentsAPI.SetTextureSource(lootRow.icon, item.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
            lootRow.name:SetText((itemId and Raider.UI.ComponentsAPI.GetItemLabel(itemId) or (item.name or "Unknown item")) .. ((tonumber(item.count) or 1) > 1 and (" x " .. item.count) or ""))
            lootRow.hit.itemId = itemId; lootRow.hit.itemName = item.name; lootRow.hit.itemLink = item.link; lootRow.hit.itemCount = item.count; lootRow.hit.rollHistory = item.rollHistory; lootRow.hit.labelSuffix = (tonumber(item.count) or 1) > 1 and (" x " .. item.count) or ""; lootRow.hit:Show(); lootRow.icon:Show(); lootRow.name:Show()
            local UI = Raider.UI.ComponentsAPI
            if UI.CreateItemNameTarget and itemId and not lootRow.itemNameTarget then
                lootRow.itemNameTarget = UI.CreateItemNameTarget(lootRow.hit, lootRow.name, UI.ShowItemTooltip, OpenLootItem)
            end
            if lootRow.itemNameTarget then lootRow.itemNameTarget:Fit(itemId, lootRow.name:GetWidth()) end
        else
            lootRow.boundItem = nil
            if lootRow.itemNameTarget then lootRow.itemNameTarget:Fit(nil) end
            lootRow.hit.itemId = nil; lootRow.hit.itemName = nil; lootRow.hit.itemLink = nil; lootRow.hit.itemCount = nil; lootRow.hit.rollHistory = nil; lootRow.hit.labelSuffix = nil; lootRow.hit:Hide(); lootRow.icon:Hide(); lootRow.name:Hide()
        end
    end
    return expandedHeight
end

function List.RefreshLootRows(rows, names, refreshList)
    for _,row in ipairs(rows) do
        local member=row.displayedMember
        if member and row:IsVisible() and row.lootPanel:IsShown() and names[string.lower(member.name)] then
            if row.lootHasItems ~= HasRecordedLoot(member) then
                refreshList()
                return
            end
            List.ExpandListRow(row, member, row:GetHeight())
        end
    end
end

function List.CollapseListRow(row, visibleIndex, lootMasterMode, rowStep)
    row:SetHeight(lootMasterMode and 20 or (tonumber(BootyRaiderDB.raidListRowHeight) or 20))
    local background = BootyRaiderDB.raidListBackgroundColor
    Raider.UI.ComponentsAPI.SetAlternatingRowColor(row, background, visibleIndex, BootyRaiderDB.raidListOddLightness)
    Raider.UI.ComponentsAPI.SetInsetBorder(row, false)
    Raider.UI.ComponentsAPI.SetClassicRowShade(row, math.mod(visibleIndex, 2) == 0, false)
    row.lootPanel:Hide()
    return rowStep
end

function List.HideListRow(row)
    row.bootyRaidHovered=nil
    if row.bootyProjectOutline then row.bootyProjectOutline:Hide() end
    row.displayedMember = nil
    row.crown:Hide(); row.lootMasterIcon:Hide(); row.groupHit:Hide(); row.srHit:Hide(); row.srDelete:Hide(); row.srIcon:Hide(); row.srHit.itemId = nil; row:Hide()
    row.name:Hide(); row.level:Hide(); row.status:Hide(); row.group:Hide()
    row.class:Hide(); row.rank:Hide(); row.sr:Hide(); row.lootPanel:Hide()
end

function List.KeepSelectionVisible(scrollFrame, members, selectedName, visibleCount, rowStep)
    if not selectedName then return end
    local selectedIndex = nil
    local memberIndex
    for memberIndex = 1, table.getn(members) do
        if members[memberIndex].name == selectedName then selectedIndex = memberIndex; break end
    end
    if not selectedIndex then return end
    local currentOffset = scrollFrame.offset or 0
    if selectedIndex <= currentOffset then currentOffset = selectedIndex - 1
    elseif selectedIndex > currentOffset + visibleCount then currentOffset = selectedIndex - visibleCount end
    currentOffset = math.max(0, currentOffset)
    scrollFrame.offset = currentOffset
    scrollFrame:SetVerticalScroll(currentOffset * rowStep)
end

local function FitBoundLootMasterReserve(row)
    local inset = row.srIcon:IsShown() and 18 or 0
    row.sr:SetWidth(math.max(1, row.srHit:GetWidth() - inset))
    if row.srNameTarget then row.srNameTarget:Fit(row.srNameTarget.reference, row.sr:GetWidth()) end
end

function List.RenderListRows(page, rows, members, offset, visibleCount, rowStep, rowStartY, lootMasterMode, tableLeft, tableWidth, lootMethod, raidLootMasterIndex, selectedName, shorten, expandedHeight, layoutOnly)
    page.currentRaidRoles = nil
    local runtime = Raider.Runtime
    local attendance = runtime and runtime.GetAttendance and runtime.GetAttendance()
    if not lootMasterMode and attendance and not attendance.syncEnded and not (page.isTestRaid and page.isTestRaid()) then
        page.raidRoleBuffer = page.raidRoleBuffer or {}
        if Raider.Services.Raid.GetCurrentRoles(page.raidRoleBuffer) then page.currentRaidRoles = page.raidRoleBuffer end
    end
    local rowY = rowStartY
    local rowIndex
    for rowIndex = 1, table.getn(rows) do
        local member = members[offset + rowIndex]
        local row = rows[rowIndex]
        if member and rowIndex <= visibleCount then
            local alreadyBound = layoutOnly and row.displayedMember == member
            local wasExpanded = row.lootPanel:IsShown()
            List.PositionListRow(page, row, rowY, lootMasterMode, tableLeft, tableWidth)
            row.displayedMember = member
            row.visibleIndex = offset + rowIndex
            if row:GetWidth() ~= tableWidth then row:SetWidth(tableWidth) end
            if alreadyBound then FitBoundLootMasterReserve(row)
            else
                row:SetHeight(rowStep - 1)
                List.BindListMember(page, row, member, lootMethod, raidLootMasterIndex, lootMasterMode, tableLeft, shorten, attendance)
            end
            if expandedHeight and member.name == selectedName then
                List.LayoutLootPanel(row, member, tableWidth, expandedHeight, rowStep)
                rowY = rowY - List.ExpandListRow(row, member, expandedHeight, alreadyBound and wasExpanded)
            elseif alreadyBound and not wasExpanded then
                rowY = rowY - rowStep
            else
                rowY = rowY - List.CollapseListRow(row, offset + rowIndex, lootMasterMode, rowStep)
            end
        elseif row.displayedMember or row:IsShown() then
            List.HideListRow(row)
        end
    end
    return rowY
end

function List.CreateFilterController(options)
    local controller = {
        page = options.page,
        classButton = options.classButton,
        rankButton = options.rankButton,
        classPanel = options.classPanel,
        rankPanel = options.rankPanel,
        dismiss = options.dismiss,
        searchBox = options.searchBox,
        selectedClasses = options.selectedClasses,
        selectedRanks = options.selectedRanks,
        getFilterValues = options.getFilterValues,
        refresh = options.refresh,
        onReset = options.onReset,
        initialized = false,
    }

    function controller:Hide()
        self.classPanel:Hide(); self.rankPanel:Hide(); self.dismiss:Hide()
    end

    function controller:Build(members)
        local classes, ranks = self.getFilterValues(members)
        local index
        if not self.initialized then
            for index = 1, table.getn(classes) do self.selectedClasses[classes[index]] = true end
            for index = 1, table.getn(ranks) do self.selectedRanks[ranks[index]] = true end
            self.initialized = true
        end
        for index = 1, table.getn(classes) do
            if self.selectedClasses[classes[index]] == nil then self.selectedClasses[classes[index]] = true end
        end
        for index = 1, table.getn(ranks) do
            if self.selectedRanks[ranks[index]] == nil then self.selectedRanks[ranks[index]] = true end
        end
        Raider.UI.ComponentsAPI.FilterPanel.Refresh(self.classPanel, classes, self.selectedClasses, self.refresh, true)
        Raider.UI.ComponentsAPI.FilterPanel.Refresh(self.rankPanel, ranks, self.selectedRanks, self.refresh, true)
    end

    function controller:Reset()
        local name
        for name in pairs(self.selectedClasses) do self.selectedClasses[name] = true end
        for name in pairs(self.selectedRanks) do self.selectedRanks[name] = true end
        self.page.filterData = nil
        self.searchBox:SetText("")
        self:Hide()
        self.onReset()
    end

    controller.dismiss:SetScript("OnClick", function() controller:Hide() end)
    controller.classButton:SetScript("OnClick", function()
        local show = not controller.classPanel:IsVisible()
        controller:Hide()
        if show then controller.classPanel:Show() end
    end)
    controller.rankButton:SetScript("OnClick", function()
        local show = not controller.rankPanel:IsVisible()
        controller:Hide()
        if show then controller.rankPanel:Show() end
    end)
    options.resetButton:SetScript("OnClick", function() controller:Reset() end)
    options.page.filterController = controller
    return controller
end
