local Raider = BootyRaider
local Roster = Raider.Modules.RaidRoster
local Groups = Roster.Groups

local groupMemberArtwork = {path="Interface\\RaidFrame\\UI-RaidFrame-GroupButton", width=164, height=14, inset=3, coords={0,0.640625,0,0.4375}}
local groupHoverArtwork = {path="Interface\\RaidFrame\\UI-RaidFrame-GroupButton", width=164, height=14, inset=3, coords={0,0.640625,0.46875,0.90625}}
local groupOutlineArtwork = {path="Interface\\RaidFrame\\UI-RaidFrame-GroupOutline", width=170, height=80, inset=4, coords={0,0.6640625,0,0.625}}

local stockVerticalFields = {
    raidGroupTileHeight = true, raidGroupHeaderHeight = true, raidGroupMargin = true,
    raidGroupGroupPadding = true, raidGroupTileSpacing = true,
}
for _, field in ipairs(Raider.Database.NativeRaidGroupFields) do
    local key = "raidGroup" .. field[1]
    if stockVerticalFields[key] then stockVerticalFields[key] = field[2] end
end

local function GroupSettings(page)
    return page and page.groupSettings or BootyRaiderDB
end

local function OnGroupViewportMouseWheel()
    local page = this.groupPage
    local maximum = math.max(0, page.groupCanvas:GetHeight() - (page.bootyGroupHeight or this:GetHeight()))
    local value = math.max(0, math.min(maximum, this:GetVerticalScroll() - (arg1 * 42)))
    if page.groupScrollBar then page.groupScrollBar:SetValue(value) else this:SetVerticalScroll(value) end
end

local function CreateGroupCanvas(page, scrollName)
    page.groupFrame = Raider.UI.ComponentsAPI.CreateScrollFrame(scrollName, page, "UIPanelScrollFrameTemplate")
    page.groupFrame:SetPoint("TOPLEFT", page, "TOPLEFT", 6, -72)
    page.groupFrame:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -24, 5)
    page.groupCanvas = Raider.UI.ComponentsAPI.CreateContainer(nil, page.groupFrame)
    page.groupCanvas:SetWidth(1); page.groupCanvas:SetHeight(1)
    page.groupFrame:SetScrollChild(page.groupCanvas)
    page.groupScrollBar = getglobal(scrollName .. "ScrollBar")
    Raider.UI.ComponentsAPI.RegisterSkinnedScrollBar(page.groupScrollBar)
    page.groupFrame.groupPage = page
    page.groupFrame:EnableMouseWheel(true); page.groupFrame:SetScript("OnMouseWheel", OnGroupViewportMouseWheel)
    page.groupFrame:Hide()
    return page.groupFrame
end

function Groups.CreateGroupViewport(page)
    page.raidView = "list"
    page.nativeRaidLayout = true
    return CreateGroupCanvas(page, "BootyRaiderRaidGroupScroll")
end

local compactGroupSerial = 0
function Groups.CreateCompactGroupView(parent, dependencies)
    dependencies = dependencies or {}
    local page = Raider.UI.ComponentsAPI.CreateContainer(nil, parent)
    page:SetAllPoints(parent); page:Hide()
    page.bootyGroupLayout = true; page.bootyGroupLeft = 0; page.bootyGroupTop = 0; page.bootyGroupBottom = 0
    page.isTestRaid = function() return false end
    page.getGroupSettings = dependencies.getGroupSettings
    page.nativeRaidLayout = dependencies.nativeRaidLayout == true
    page.canManageGroups = dependencies.canManageGroups
    page.moveMemberToSlot = dependencies.moveMemberToSlot or function() return false end
    compactGroupSerial = compactGroupSerial + 1
    CreateGroupCanvas(page, "BootyRaiderCompactRaidGroupScroll" .. compactGroupSerial)
    Groups.CreateDragGhost(page)
    local controller, members = {}, {}
    local function Changed() if dependencies.onChanged then dependencies.onChanged() end end
    Groups.CreateMemberMenu(page, function(member, action)
        if dependencies.runMemberAction and dependencies.runMemberAction(member, action) then Changed() end
    end, dependencies.isPlayerIgnored or function() return false end)
    Raider.UI.ComponentsAPI.Window.ApplyProjectSurface(page.memberMenu)
    Groups.CreateGroupGrid(page)
    Groups.SetGroupRenderer(page, {
        ensureDatabase = dependencies.ensureDatabase or function() end,
        getLootMasterInfo = dependencies.getLootMasterInfo or function() return nil end,
        getRaidMemberCount = function() return math.min(40, table.getn(members)) end,
        getRaidMemberIndex = function(index) return members[index] and members[index].raidIndex end,
        getRaidMemberInfo = function(index)
            local member = members[index]
            if member then return member.name, member.raidRank, member.subgroup, member.level, member.class, member.classFile, member.zone, member.online end
        end,
    })
    page.refreshGroupView = function()
        if dependencies.onChanged then Changed()
        elseif page:IsVisible() then Groups.RefreshGroupView(page) end
    end
    function controller:Render(currentMembers, width, height)
        members = currentMembers or {}
        page.bootyCompactGroupWidth = math.max(1, tonumber(width) or 1)
        page.bootyCompactGroupHeight = math.max(1, tonumber(height) or 1)
        page:SetWidth(page.bootyCompactGroupWidth); page:SetHeight(page.bootyCompactGroupHeight)
        page:Show(); page.groupFrame:Show()
        Groups.RefreshGroupView(page)
    end
    function controller:Hide()
        Groups.CancelDrag(page)
        page.memberMenu:Hide(); page.memberMenuDismiss:Hide(); page.contextSlot = nil
        page:Hide(); members = {}
    end
    function controller:IsVisible() return page:IsVisible() end
    page:SetScript("OnHide", function() controller:Hide() end)
    return controller
end

function Groups.ApplyGroupViewBackground(host, settings, nativeBackground)
    local UI = Raider.UI.ComponentsAPI
    local color = settings.raidGroupViewBackgroundColor or settings.raidGroupBackgroundColor
    if settings.raidGroupViewBackgroundTexture == "game" then
        -- The stock Friends artwork already owns the native stone background.
        -- Keep it visible; painting a stretched dialog image would replace it.
        if nativeBackground then UI.SetTextureBackground(host, nil)
        else UI.SetTextureBackground(host, "Interface\\DialogFrame\\UI-DialogBox-Background", nil, 1) end
    else UI.SetTextureBackground(host, "Interface\\Buttons\\WHITE8X8", color, 1) end
end

function Groups.ApplyGroupTileAppearance(panel, header, height, settings)
    settings = settings or BootyRaiderDB
    local text, background, border = settings.raidGroupHeaderTextColor, settings.raidGroupHeaderBackgroundColor, settings.raidGroupBorderColor
    local hoverText = settings.raidGroupHeaderHoverTextColor or text
    header:SetTextColor(unpack(panel.headerHovered and hoverText or text))
    local UI = Raider.UI.ComponentsAPI
    UI.SetInsetBorder(panel, false)
    -- This stock image contains all five empty slots, including their native
    -- transparent centers. A nine-slice outline discards those authored rows.
    if settings.raidGroupEmptySlotTexture == "game" then
        if not panel.stockSlots then
            panel.stockSlots = UI.CreateTexture(panel, nil, "BACKGROUND")
            UI.SetTextureSource(panel.stockSlots, groupOutlineArtwork.path, unpack(groupOutlineArtwork.coords))
        end
        panel.stockSlots:ClearAllPoints()
        panel.stockSlots:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -height)
        panel.stockSlots:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", 0, 0)
        panel.stockSlots:Show()
    elseif panel.stockSlots then panel.stockSlots:Hide() end
    if settings.raidGroupBorderTexture == "game" then
        if panel.bootyProjectOutline then panel.bootyProjectOutline:Hide() end
        UI.SetAtlasOutline(panel, settings.raidGroupShowBorder, groupOutlineArtwork, settings.raidGroupBorderSize, border, height, panel.outlineLevel)
    else
        if panel.bootyAtlasOutline then panel.bootyAtlasOutline:Hide() end
        if settings.raidGroupShowBorder or panel.bootyProjectOutline then
            UI.SetProjectButtonOutline(panel, settings.raidGroupShowBorder, settings.raidGroupBorderSize, border, height, panel.outlineLevel)
        end
    end
    UI.SetTextureFill(panel.headerBackground, background[1], background[2], background[3], 1)
    panel.headerBackground:SetAlpha(1 - (settings.raidGroupHeaderTransparency or 0) / 100)
    local inset = 0
    panel.headerBackground:ClearAllPoints()
    panel.headerBackground:SetPoint("TOPLEFT", panel, "TOPLEFT", inset, -inset)
    panel.headerBackground:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -inset, -inset)
    panel.headerBackground:SetHeight(math.max(1, height - inset))
    if settings.raidGroupShowHeader then panel.headerBackground:Show() else panel.headerBackground:Hide() end
end

local function SetGroupSlotHover(slot, settings, hovered)
    local UI = Raider.UI.ComponentsAPI
    if settings.raidGroupMemberTexture == "game" then
        if slot.bootyProjectOutline then slot.bootyProjectOutline:Hide() end
        UI.SetAtlasHighlight(slot, hovered and settings.raidGroupShowHoverBorder, groupHoverArtwork, settings.raidGroupHoverBorderSize, settings.raidGroupHoverBorderColor)
    else
        if slot.bootyAtlasHighlight then UI.SetAtlasHighlight(slot, false, groupHoverArtwork, 1, settings.raidGroupHoverBorderColor) end
        if settings.raidGroupShowHoverBorder or slot.bootyProjectOutline then
            UI.SetProjectButtonOutline(slot, hovered and settings.raidGroupShowHoverBorder, settings.raidGroupHoverBorderSize, settings.raidGroupHoverBorderColor)
        end
    end
end

local function ApplyGroupSlotAppearance(slot, settings)
    local UI=Raider.UI.ComponentsAPI
    local stockEmpty=not slot.hasMember and settings.raidGroupEmptySlotTexture=="game"
    local style=slot.hasMember and settings.raidGroupMemberTexture=="game" and groupMemberArtwork or nil
    if slot.bootyTransparentSurface~=stockEmpty then UI.SetSurfaceTransparent(slot,stockEmpty) end
    UI.SetAtlasSurface(slot,style)
    if stockEmpty or style then
        slot.topEdge:Hide();slot.bottomEdge:Hide();Raider.UI.ComponentsAPI.SetInsetBorder(slot, false)
        if stockEmpty and slot.bootyRowAlpha~=0 then UI.SetRowColor(slot,settings.raidGroupBackgroundColor,0) end
    else
        slot.topEdge:Show();slot.bottomEdge:Show();Raider.UI.ComponentsAPI.SetInsetBorder(slot, true)
        UI.SetAlternatingRowColor(slot,settings.raidGroupBackgroundColor,slot.slotIndex,settings.raidGroupOddLightness)
        if slot.bootyRaidHovered then UI.SetRowColor(slot,settings.raidGroupHoverColor,0.98) end
    end
    SetGroupSlotHover(slot,settings,slot.bootyRaidHovered)
    UI.SetClassicRowShade(slot,math.mod(slot.slotIndex,2)==0,false)
end

local function OnGroupHeaderEnter()
    local settings = GroupSettings(this.groupPage)
    this.groupPanel.headerHovered = true
    this.groupLabel:SetTextColor(unpack(settings.raidGroupHeaderHoverTextColor or settings.raidGroupHeaderTextColor))
end

local function OnGroupHeaderLeave()
    this.groupPanel.headerHovered = nil
    local settings = GroupSettings(this.groupPage)
    this.groupLabel:SetTextColor(unpack(settings.raidGroupHeaderTextColor))
end

function Groups.CalculateGroupGeometry(width, height, columns, preferredTileWidth, tileHeight, showHeader, autoTileWidth, configuredHeaderHeight, groupMargin, showBorder, fitWidth, visibleCount, autoVertical, autoHorizontal, fillHeight, groupPadding, tileSpacing, columnSpacing)
    local columnCount = math.floor(math.max(1, math.min(4, tonumber(columns) or 2)))
    local availableWidth = math.max(1, tonumber(width) or 1)
    local margin = math.max(0, tonumber(groupMargin) or 0)
    local columnGap = math.max(0, tonumber(columnSpacing) or margin)
    local padding = math.max(0, tonumber(groupPadding) or 0)
    local spacing = math.max(0, tonumber(tileSpacing) or 0)
    if fitWidth then
        columnCount = math.min(columnCount, math.max(1, math.floor(availableWidth)))
        if columnCount > 1 then columnGap = math.min(columnGap, math.max(0, math.floor((availableWidth - columnCount) / (columnCount - 1)))) end
    end
    visibleCount = math.floor(math.max(0, math.min(8, tonumber(visibleCount) or 8)))
    local groupRows = math.ceil(visibleCount / columnCount)
    local preferredWidth = (columnCount * (tonumber(preferredTileWidth) or 280)) + ((columnCount - 1) * columnGap)
    local layoutWidth = autoTileWidth and availableWidth or math.min(availableWidth, preferredWidth)
    local columnWidth = math.max(1, math.floor((layoutWidth - ((columnCount - 1) * columnGap)) / columnCount))
    padding = math.min(padding, math.max(0, (columnWidth - 1) / 2))
    local headerHeight = showHeader and math.max(12, tonumber(configuredHeaderHeight) or 18) or 0
    local rowHeight = tonumber(tileHeight) or 22
    local groupHeight = headerHeight + padding * 2 + rowHeight * 5 + spacing * 4
    if (autoVertical and visibleCount < 8 or fillHeight and visibleCount == 8) and visibleCount > 0 and math.mod(visibleCount, columnCount) == 0 then
        groupHeight = math.max(groupHeight, ((tonumber(height) or 1) - (groupRows - 1) * margin) / groupRows)
        rowHeight = (groupHeight - headerHeight - padding * 2 - spacing * 4) / 5
    end
    local contentHeight = math.max(0, (groupRows * groupHeight) + ((groupRows - 1) * margin))
    return {
        columns = columnCount,
        rows = groupRows,
        layoutWidth = layoutWidth,
        xOffset = math.max(0, math.floor((availableWidth - layoutWidth) / 2)),
        columnWidth = columnWidth,
        headerHeight = headerHeight,
        groupHeight = groupHeight,
        tileHeight = rowHeight, visibleCount = visibleCount, autoHorizontal = autoHorizontal,
        contentHeight = contentHeight,
        canvasHeight = math.max(tonumber(height) or 1, contentHeight),
        maximumScroll = math.max(0, contentHeight - (tonumber(height) or 1)),
        margin = margin,
        columnSpacing = columnGap, tileSpacing = spacing,
        tileInset = padding,
    }
end

function Groups.CalculateGroupSlotColumns(slotWidth, reserveRoleIcon, reserveLootIcon, showLevel, showClass, offline, fitWidth, nativeClassWidth, nativeLayout)
    if fitWidth then
        local width = math.max(1, tonumber(slotWidth) or 1)
        local padding = math.min(3, (width - 1) / 10)
        local right = math.min(3, (width - 1) / 10)
        local available = math.max(1, width - padding - right)
        local nameMinimum = math.min(16, available)
        -- The native Raid pane reserves its complete class caption before
        -- giving the remaining width to the player name (stock minimum50px).
        local classWidth = nativeClassWidth and showClass and math.max(0, math.min(nativeClassWidth, available - nameMinimum - 5)) or 0
        if classWidth > 0 then available = available - classWidth - 5 end
        local iconSize = nativeLayout and 14 or 10
        local iconStep = iconSize + 2
        local role = reserveRoleIcon and available >= nameMinimum + iconStep
        if role then available = available - iconStep end
        local loot = reserveLootIcon and available >= nameMinimum + iconStep
        if loot then available = available - iconStep end
        local offlineWidth = offline and available >= nameMinimum + 46 and 42 or 0
        if offlineWidth > 0 then available = available - offlineWidth - 4 end
        local desiredLevel = nativeLayout and 22 or 24
        local levelWidth = showLevel and available >= nameMinimum + desiredLevel + 5 and desiredLevel or 0
        if levelWidth > 0 then available = available - levelWidth - 5 end
        local preferredClass = math.max(36, math.min(64, math.floor(width * 0.25)))
        if not nativeClassWidth then
            classWidth = showClass and available >= nameMinimum + preferredClass + 5 and preferredClass or 0
            if classWidth > 0 then available = available - classWidth - 5 end
        end
        return { nameInset = padding + (role and iconStep or 0) + (loot and iconStep or 0), nameWidth = available,
            classWidth = classWidth, levelWidth = levelWidth, offlineWidth = offlineWidth,
            showRoleIcon = role, showLootIcon = loot, rightInset = right, iconInset = padding, iconSize = iconSize, iconStep = iconStep }
    end
    local width = math.max(80, tonumber(slotWidth) or 80)
    local nameInset = 5 + (reserveRoleIcon and 18 or 0) + (reserveLootIcon and 18 or 0)
    local offlineWidth = offline and 42 or 0
    local classWidth = showClass and math.max(36, math.min(64, math.floor(width * 0.25))) or 0
    local levelWidth = showLevel and 24 or 0
    local rightSpace = 6 + offlineWidth + (offlineWidth > 0 and 4 or 0) + classWidth + (showClass and 5 or 0) + levelWidth + (showLevel and 5 or 0)
    return {
        nameInset = nameInset,
        nameWidth = math.max(16, width - nameInset - rightSpace),
        levelWidth = levelWidth,
        classWidth = classWidth,
        offlineWidth = offlineWidth,
    }
end

local function SetFontSize(fontString, size)
    if not fontString or not fontString.GetFont or not fontString.SetFont then return end
    local path, currentSize, flags = fontString:GetFont()
    if path and currentSize ~= size then fontString:SetFont(path, size, flags) end
end

local function SetGroupFont(fontString, size, settings)
    if not fontString or not fontString.GetFont then return end
    local path, currentSize, flags = fontString:GetFont()
    local currentPath,currentFlags=path,flags
    if not fontString.bootyGroupFontPath then fontString.bootyGroupFontPath, fontString.bootyGroupFontFlags = path, flags end
    if settings.raidGroupFontStyle == "game" and GameFontNormalSmall and GameFontNormalSmall.GetFont then
        local ignored
        path, ignored, flags = GameFontNormalSmall:GetFont()
    else path, flags = fontString.bootyGroupFontPath, fontString.bootyGroupFontFlags end
    if path then
        if path~=currentPath or size~=currentSize or flags~=currentFlags then fontString:SetFont(path,size,flags) end
    else SetFontSize(fontString,size) end
end

local function MeasuredClassWidth(page, label)
    local font, size, flags = label:GetFont()
    if page.nativeClassFont ~= font or page.nativeClassSize ~= size or page.nativeClassFlags ~= flags then
        page.nativeClassWidths = nil
        page.nativeClassFont, page.nativeClassSize, page.nativeClassFlags = font, size, flags
    end
    local widths = page.nativeClassWidths or {};page.nativeClassWidths = widths
    local text = label:GetText() or ""
    if widths[text] then return widths[text] end
    local measure = page.nativeClassMeasure
    if not measure then
        measure = Raider.UI.ComponentsAPI.CreateLabel(page, nil, "OVERLAY", "GameFontNormalSmall")
        measure:SetWidth(0);measure:Hide();page.nativeClassMeasure = measure
    end
    measure:SetFont(font, size, flags);measure:SetText(text)
    widths[text] = math.ceil(measure:GetStringWidth()) + 2
    return widths[text]
end

local function StockSlotColumns(role, loot, showLevel, showClass)
    -- Stock RaidGroupButton keeps the rank spacer even when there is no icon.
    -- Its fixed anchors give the name, centered level and class their own space.
    local nameRight = showLevel and 81 or showClass and 105 or 153
    return { nameInset = 21, nameWidth = nameRight - 21, levelInset = 86,
        levelWidth = showLevel and 22 or 0, classInset = 110, classWidth = showClass and 46 or 0,
        offlineWidth = 0, showRoleIcon = role, showLootIcon = loot,
        iconInset = 5, iconSize = 14, iconStep = 16 }
end

function Groups.UpdateDragGhost(page)
    local cursorX, cursorY = GetCursorPosition()
    local uiScale = UIParent:GetEffectiveScale() or 1
    cursorX = cursorX / uiScale; cursorY = cursorY / uiScale
    page.dragGhost:ClearAllPoints()
    page.dragGhost:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", cursorX - (page.dragOffsetX or 0), cursorY - (page.dragOffsetY or 0))
end

local function PositionGroupGhostText(source, target, slot, ghost)
    local point, relative, relativePoint, x, y = source:GetPoint(1)
    if not point then return end
    if relative == slot then relative = ghost
    elseif relative == slot.class then relative = ghost.class
    elseif relative == slot.offline then relative = ghost.offline end
    target:ClearAllPoints(); target:SetPoint(point, relative, relativePoint, x, y); target:SetWidth(source:GetWidth())
end

local function CanDragGroupSlot(slot)
    if not slot:IsVisible() or not slot.raidIndex or not slot.displayedMember.name then return false end
    local page = slot.groupPage
    if page.canManageGroups then return page.canManageGroups() end
    if page.isTestRaid() then return true end
    local leader = type(IsRaidLeader) == "function" and IsRaidLeader()
    local officer = type(IsRaidOfficer) == "function" and IsRaidOfficer()
    return leader and leader ~= 0 or officer and officer ~= 0
end

function Groups.CancelDrag(page)
    local source = page.dragSource
    if not source then return end
    page.dragSource = nil;page.dragMemberName = nil
    page.dragGhost:SetScript("OnUpdate", nil);page.dragGhost:Hide()
    source:SetAlpha(1)
end

local function OnGroupSlotMouseDown()
    if arg1 ~= "LeftButton" or not CanDragGroupSlot(this) then return end
    Raider.UI.ComponentsAPI.SetRowColor(this, GroupSettings(this.groupPage).raidGroupPressedColor, 0.98)
end

local function OnGroupSlotDragStart()
    if not CanDragGroupSlot(this) then return end
    local page = this.groupPage
    Groups.CancelDrag(page)
    local settings = GroupSettings(page)
    local cursorX, cursorY = GetCursorPosition(); local uiScale = UIParent:GetEffectiveScale() or 1
    cursorX = cursorX / uiScale; cursorY = cursorY / uiScale
    page.dragOffsetX = cursorX - (this:GetLeft() or cursorX); page.dragOffsetY = cursorY - (this:GetBottom() or cursorY)
    local ghost = page.dragGhost
    ghost:SetWidth(this:GetWidth()); ghost:SetHeight(this:GetHeight())
    local background = settings.raidGroupBackgroundColor; Raider.UI.ComponentsAPI.SetRowColor(ghost, background, 0.98)
    ghost.name:SetText(this.name:GetText()); ghost.level:SetText(this.level:GetText()); ghost.class:SetText(this.class:GetText())
    ghost.name:SetFont(this.name:GetFont()); ghost.level:SetFont(this.level:GetFont()); ghost.class:SetFont(this.class:GetFont()); ghost.offline:SetFont(this.offline:GetFont())
    local r, g, b = this.name:GetTextColor(); ghost.name:SetTextColor(r, g, b)
    r, g, b = this.level:GetTextColor(); ghost.level:SetTextColor(r, g, b)
    r, g, b = this.class:GetTextColor(); ghost.class:SetTextColor(r, g, b)
    local hasRole, hasLootMaster = this.crown:IsVisible(), this.lootMasterIcon:IsVisible()
    if hasRole then Raider.UI.ComponentsAPI.SetTextureSource(ghost.crown, (this.crown:GetTexture())); ghost.crown:Show() else ghost.crown:Hide() end
    ghost.crown:ClearAllPoints(); ghost.crown:SetPoint("LEFT", ghost, "LEFT", 5, 0)
    ghost.lootMasterIcon:ClearAllPoints(); ghost.lootMasterIcon:SetPoint("LEFT", ghost, "LEFT", hasRole and 23 or 5, 0)
    if hasLootMaster then ghost.lootMasterIcon:Show() else ghost.lootMasterIcon:Hide() end
    ghost.name:ClearAllPoints(); ghost.name:SetPoint("LEFT", ghost, "LEFT", 5 + (hasRole and 18 or 0) + (hasLootMaster and 18 or 0), 0); ghost.name:SetWidth(this.name:GetWidth())
    ghost.level:SetWidth(this.level:GetWidth()); ghost.level:ClearAllPoints(); ghost.level:SetPoint("RIGHT", ghost, "RIGHT", -6, 0)
    ghost.level:SetJustifyH(this.stockSlotColumns and "CENTER" or "RIGHT")
    ghost.class:ClearAllPoints(); ghost.class:SetPoint("RIGHT", ghost, "RIGHT", -6 - (this.offline:IsVisible() and this.offline:GetWidth() + 4 or 0), 0); ghost.class:SetWidth(this.class:GetWidth())
    if this.class:IsVisible() then ghost.level:SetPoint("RIGHT", ghost.class, "LEFT", -5, 0) end
    if this.level:IsVisible() then ghost.level:Show() else ghost.level:Hide() end
    if this.class:IsVisible() then ghost.class:Show() else ghost.class:Hide() end
    if this.offline:IsVisible() then ghost.offline:Show() else ghost.offline:Hide() end
    PositionGroupGhostText(this.name, ghost.name, this, ghost)
    if page.nativeRaidLayout then
        PositionGroupGhostText(this.crown, ghost.crown, this, ghost);ghost.crown:SetHeight(this.crown:GetHeight())
        PositionGroupGhostText(this.lootMasterIcon, ghost.lootMasterIcon, this, ghost);ghost.lootMasterIcon:SetHeight(this.lootMasterIcon:GetHeight())
    end
    if this.class:IsVisible() then PositionGroupGhostText(this.class, ghost.class, this, ghost) end
    if this.level:IsVisible() then PositionGroupGhostText(this.level, ghost.level, this, ghost) end
    if this.offline:IsVisible() then PositionGroupGhostText(this.offline, ghost.offline, this, ghost) end
    page.dragSource = this;page.dragMemberName = this.displayedMember.name
    this:SetAlpha(0)
    ghost:SetScript("OnUpdate", page.updateDragGhost); ghost:Show(); page.updateDragGhost()
    if not page.isTestRaid() and type(SetRaidRosterSelection) == "function" then SetRaidRosterSelection(this.raidIndex) end
end

local function OnGroupSlotMouseUp()
    ApplyGroupSlotAppearance(this, GroupSettings(this.groupPage))
end

local function OnGroupSlotClick()
    if arg1 == "RightButton" and this.hasMember then
        if this.groupPage.showMemberMenu then this.groupPage.showMemberMenu(this)
        elseif Raider.ShowRaidMemberMenu then Raider.ShowRaidMemberMenu(this) end
    end
end

local function GroupFrameAtCursor(frame, x, y)
    local left, right, bottom, top = frame:GetLeft(), frame:GetRight(), frame:GetBottom(), frame:GetTop()
    if not left or not right or not bottom or not top then return false end
    local scale = frame:GetEffectiveScale() or 1
    return x >= left * scale and x < right * scale and y >= bottom * scale and y < top * scale
end

local function GroupDropTarget(page)
    -- The mouse can remain captured by the source until OnDragStop. Resolve
    -- its actual position over the clipped viewport instead of using hover.
    local x, y = GetCursorPosition()
    if not page.groupFrame:IsVisible() or not GroupFrameAtCursor(page.groupFrame, x, y) then return nil end
    for group, panel in ipairs(page.groupPanels) do
        if panel:IsVisible() and GroupFrameAtCursor(panel, x, y) then
            local empty
            for _, slot in ipairs(page.groupSlots[group]) do
                if GroupFrameAtCursor(slot, x, y) then return slot:IsVisible() and slot or nil end
                if not empty and slot:IsVisible() and not slot.hasMember then empty = slot end
            end
            return empty
        end
    end
end

local function OnGroupSlotDragStop()
    local page = this.groupPage
    if page.dragSource ~= this then return end
    local sourceName = page.dragMemberName
    Groups.CancelDrag(page)
    ApplyGroupSlotAppearance(this, GroupSettings(page))
    if this.displayedMember.name ~= sourceName or not CanDragGroupSlot(this) then return end
    local target = GroupDropTarget(page)
    if not target or target == this then return end
    local targetName = target.displayedMember.name
    local movedToOtherGroup = target.targetGroup ~= this.targetGroup
    if movedToOtherGroup then page.groupMovePending = true end
    if not page.moveMemberToSlot(this.displayedMember, target.displayedMember, target.targetGroup) then
        if movedToOtherGroup then page.groupMovePending = nil end
        return
    end
    page.groupDisplaySlots[sourceName] = { group = target.targetGroup, slot = target.slotIndex }
    if targetName then
        page.groupDisplaySlots[targetName] = { group = this.targetGroup, slot = this.slotIndex }
        page.groupVacantSlots[this.targetGroup][this.slotIndex] = nil
    else
        page.groupVacantSlots[this.targetGroup][this.slotIndex] = true
    end
    page.groupVacantSlots[target.targetGroup][target.slotIndex] = nil
    page.refreshGroupView()
end

local function OnGroupSlotEnter()
    if Raider.UI.ComponentsAPI.IsClassicSkin() then Raider.UI.ComponentsAPI.SetClassicRowShade(this, math.mod(this.slotIndex or 1, 2) == 0, true) end
    local settings = GroupSettings(this.groupPage)
    this.bootyRaidHovered = true
    SetGroupSlotHover(this, settings, true)
    local color = settings.raidGroupHoverColor; Raider.UI.ComponentsAPI.SetRowColor(this, color, this.bootyTransparentSurface and 0 or 0.98)
end

local function OnGroupSlotLeave()
    this.bootyRaidHovered = nil
    SetGroupSlotHover(this, GroupSettings(this.groupPage), false)
    if Raider.UI.ComponentsAPI.IsClassicSkin() then Raider.UI.ComponentsAPI.SetClassicRowShade(this, math.mod(this.slotIndex or 1, 2) == 0, false) end
    local settings = GroupSettings(this.groupPage)
    if this.bootyTransparentSurface then Raider.UI.ComponentsAPI.SetRowColor(this, settings.raidGroupBackgroundColor, 0)
    else Raider.UI.ComponentsAPI.SetAlternatingRowColor(this, settings.raidGroupBackgroundColor, this.slotIndex, settings.raidGroupOddLightness) end
end

function Groups.AttachGroupSlotHandlers(slot, page)
    slot:SetScript("OnHide",Roster.OnRaidMemberHide)
    slot.groupPage = page
    slot:SetScript("OnMouseDown", OnGroupSlotMouseDown); slot:SetScript("OnMouseUp", OnGroupSlotMouseUp)
    slot:SetScript("OnClick", OnGroupSlotClick); slot:SetScript("OnDragStart", OnGroupSlotDragStart); slot:SetScript("OnDragStop", OnGroupSlotDragStop)
    slot:SetScript("OnEnter", OnGroupSlotEnter); slot:SetScript("OnLeave", OnGroupSlotLeave)
end

function Groups.SetGroupRenderer(page, dependencies)
    page.groupRenderer = dependencies
end

local function GroupGeometry(page, width, height)
    local db = GroupSettings(page)
    if page.bootyCompactGroupWidth and not page.getGroupSettings then
        return Groups.CalculateGroupGeometry(width, height, width < 260 and 1 or 2, width, 20, true, true, 22, 6, db.raidGroupShowBorder)
    end
    local hidden = db.raidGroupHideEmptyGroups
    local geometry = Groups.CalculateGroupGeometry(width, height, db.raidGroupColumns, db.raidGroupTileWidth, db.raidGroupTileHeight, db.raidGroupShowHeader, db.raidGroupAutoTileWidth, db.raidGroupHeaderHeight, db.raidGroupMargin, db.raidGroupShowBorder, true,
        hidden and page.visibleGroupCount or 8, hidden and db.raidGroupAutoAdjustVertically, hidden and db.raidGroupAutoAdjustHorizontally, false,
        db.raidGroupGroupPadding, db.raidGroupTileSpacing, db.raidGroupColumnSpacing)
    if page.bootyCompactGroupWidth or geometry.columns ~= 2 or geometry.visibleCount ~= 8
        or geometry.headerHeight == 0 or geometry.contentHeight <= height then return geometry end
    for key, value in pairs(stockVerticalFields) do
        if db[key] ~= value then return geometry end
    end
    local minimumScale = math.max((db.raidGroupTileTextSize + 1) / geometry.tileHeight,
        (db.raidGroupHeaderTextSize + 1) / geometry.headerHeight)
    local contentHeight = math.max(math.floor(height), math.ceil(geometry.contentHeight * minimumScale))
    if contentHeight >= geometry.contentHeight then return geometry end
    -- Preserve the proportions of the stock five-slot backdrop and its hit areas.
    local scale = contentHeight / geometry.contentHeight
    geometry.groupHeight = geometry.groupHeight * scale
    geometry.margin = geometry.margin * scale
    geometry.headerHeight = geometry.headerHeight * scale
    geometry.tileHeight = geometry.tileHeight * scale
    geometry.tileSpacing = geometry.tileSpacing * scale
    geometry.tileTopInset = geometry.tileInset * scale
    geometry.contentHeight = contentHeight
    geometry.canvasHeight = math.max(height, contentHeight)
    geometry.maximumScroll = math.max(0, contentHeight - height)
    return geometry
end

function Groups.MeasureGroupHeight(width, page)
    local geometry = GroupGeometry(page, width, page.bootyGroupHeight)
    return geometry.contentHeight
end

function Groups.ResolveGroupViewport(page)
    local width, height
    if page.bootyGroupLayout then
        local pageWidth, pageHeight = Roster.GetPageSpan(page)
        width = pageWidth - page.bootyGroupLeft - (page.bootyCompactGroupWidth and 0 or 4)
        height = pageHeight + page.bootyGroupTop - page.bootyGroupBottom
    else width, height = Roster.GetPageSpan(page.groupFrame); width = width + (page.bootyGroupScrollGutter or 0) end
    width, height = math.max(1, width), math.max(1, height)
    page.bootyGroupHeight = height
    local overflow, maximum, measuredHeight
    width, measuredHeight, overflow, maximum = Raider.UI.ComponentsAPI.ResolveScrollLayout(width, height, 20, Groups.MeasureGroupHeight, page)
    page.bootyGroupScrollGutter = overflow and 20 or 0
    if page.bootyGroupLayout then
        page.groupFrame:ClearAllPoints()
        page.groupFrame:SetPoint("TOPLEFT", page, "TOPLEFT", page.bootyGroupLeft, page.bootyGroupTop)
        page.groupFrame:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -(page.bootyCompactGroupWidth and 0 or 4) - page.bootyGroupScrollGutter, page.bootyGroupBottom)
    end
    if page.bootyCompactGroupWidth then
        -- Wheel/clipping geometry uses the same supplied rectangle, even while
        -- native anchored descendants retain bounds from the preceding layout.
        page.groupFrame:SetWidth(width); page.groupFrame:SetHeight(height)
    end
    return width, height, maximum
end

function Groups.RefreshGroupView(page)
    if not page.groupFrame:IsVisible() then return end
    local renderer = page.groupRenderer
    renderer.ensureDatabase()
    if page.getGroupSettings then page.groupSettings = page.getGroupSettings() end
    local settings = GroupSettings(page)
    Groups.ApplyGroupViewBackground(page.groupCanvas, settings, page.getGroupSettings ~= nil)
    local roster = page.groupRoster or {}; page.groupRoster = roster
    local memberCount = math.floor(math.max(0, math.min(40, tonumber(renderer.getRaidMemberCount()) or 0)))
    local index
    for index = 1, 8 do page.groupCounts[index] = 0 end
    for index = 1, memberCount do
        local member = roster[index] or {}; roster[index] = member
        member[1], member[2], member[3], member[4], member[5], member[6], member[7], member[8] = renderer.getRaidMemberInfo(index)
        member[3] = math.floor(math.max(1, math.min(8, tonumber(member[3]) or 1)))
        if member[1] then page.groupCounts[member[3]] = page.groupCounts[member[3]] + 1 end
    end
    for index = memberCount + 1, table.getn(roster) do
        for field = 1, 8 do roster[index][field] = nil end
    end
    page.visibleGroupCount = 0
    for index = 1, 8 do if page.groupCounts[index] > 0 then page.visibleGroupCount = page.visibleGroupCount + 1 end end
    local width, height, maximum = Groups.ResolveGroupViewport(page)
    local textColor = settings.raidGroupTextColor
    local lootMethod, raidLootMasterIndex = renderer.getLootMasterInfo()
    local compact = page.bootyCompactGroupWidth ~= nil
    local legacyCompact = compact and not page.getGroupSettings
    local slotHeight = legacyCompact and 20 or tonumber(settings.raidGroupTileHeight) or 22
    local tileTextSize = legacyCompact and 10 or tonumber(settings.raidGroupTileTextSize) or 10
    local headerTextSize = legacyCompact and 10 or tonumber(settings.raidGroupHeaderTextSize) or 10
    local geometry = GroupGeometry(page, width, height)
    slotHeight = geometry.tileHeight
    local columns, groupRows = geometry.columns, geometry.rows
    local layoutWidth, xOffset, columnWidth = geometry.layoutWidth, geometry.xOffset, geometry.columnWidth
    local headerHeight, groupHeight = geometry.headerHeight, geometry.groupHeight
    local groupInset = geometry.tileInset
    local groupTopInset = geometry.tileTopInset or groupInset
    local contentHeight = geometry.contentHeight
    local yOffset = 0
    page.groupCanvas:SetWidth(width); page.groupCanvas:SetHeight(geometry.canvasHeight)
    if compact and page.groupFrame.UpdateScrollChildRect then page.groupFrame:UpdateScrollChildRect() end
    Raider.UI.ComponentsAPI.ApplyScrollRange(page.groupFrame, page.groupScrollBar, maximum)
    local matches = page.groupFilterMatches
    local groupIndex, slotIndex
    local visibleIndex = 0
    for groupIndex = 1, 8 do
        local visible = not settings.raidGroupHideEmptyGroups or page.groupCounts[groupIndex] > 0
        local column = math.mod(visibleIndex, columns)
        local row = math.floor(visibleIndex / columns)
        local rowCount = row == groupRows - 1 and geometry.visibleCount - row * columns or columns
        local panelWidth = geometry.autoHorizontal and rowCount > 0 and rowCount < columns
            and (layoutWidth - (rowCount - 1) * geometry.columnSpacing) / rowCount or columnWidth
        local x = math.floor(xOffset + column * (panelWidth + geometry.columnSpacing) + 0.5)
        local right = math.floor(xOffset + (column + 1) * (panelWidth + geometry.columnSpacing) - geometry.columnSpacing + 0.5)
        if column == (geometry.autoHorizontal and rowCount < columns and rowCount or columns) - 1 then right = math.floor(xOffset + layoutWidth) end
        panelWidth = math.max(1, right - x)
        local top = math.floor(yOffset + row * (groupHeight + geometry.margin) + 0.5)
        local bottom = math.floor(yOffset + row * (groupHeight + geometry.margin) + groupHeight + 0.5)
        local y = -top
        local panel = page.groupPanels[groupIndex]
        panel:ClearAllPoints(); panel:SetPoint("TOPLEFT", page.groupCanvas, "TOPLEFT", x, y); panel:SetWidth(panelWidth); panel:SetHeight(bottom - top)
        if visible then panel:Show(); visibleIndex = visibleIndex + 1 else panel:Hide() end
        -- Window focus reallocates absolute frame levels. Derive the outline
        -- from the current tiles instead of retaining their creation levels.
        panel.outlineLevel=panel:GetFrameLevel()+1
        for _,slot in ipairs(page.groupSlots[groupIndex]) do panel.outlineLevel=math.max(panel.outlineLevel,slot:GetFrameLevel()+2) end
        local header = page.groupHeaders[groupIndex]
        Groups.ApplyGroupTileAppearance(panel, header, headerHeight, settings)
        SetGroupFont(header, headerTextSize, settings)
        local headerInset = 0
        header:ClearAllPoints(); header:SetPoint("TOPLEFT", panel, "TOPLEFT", headerInset, 0); header:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -headerInset, 0)
        header.bootyFitFontSize = headerTextSize
        Raider.UI.ComponentsAPI.FitButtonLabel(header, math.max(1, panelWidth - headerInset * 2)); header:SetJustifyH("CENTER")
        if header.SetWordWrap then header:SetWordWrap(false) end
        header:SetHeight(math.max(1, headerHeight)); header:SetJustifyV("MIDDLE")
        panel.headerHit:ClearAllPoints(); panel.headerHit:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, 0); panel.headerHit:SetPoint("TOPRIGHT", panel, "TOPRIGHT", 0, 0); panel.headerHit:SetHeight(math.max(1, headerHeight))
        if visible and (legacyCompact or settings.raidGroupShowHeader) then header:Show(); panel.headerHit:Show(); panel.headerBackground:Show()
        else header:Hide(); panel.headerHit:Hide(); panel.headerBackground:Hide() end
        for slotIndex = 1, 5 do
            local slot = page.groupSlots[groupIndex][slotIndex]
            SetGroupFont(slot.name, tileTextSize, settings); SetGroupFont(slot.level, tileTextSize, settings); SetGroupFont(slot.class, tileTextSize, settings); SetGroupFont(slot.empty, tileTextSize, settings); SetGroupFont(slot.offline, tileTextSize, settings)
            local slotTop = math.floor(top + headerHeight + groupTopInset + (slotIndex - 1) * (slotHeight + geometry.tileSpacing) + 0.5)
            local slotBottom = math.floor(top + headerHeight + groupTopInset + slotIndex * slotHeight + (slotIndex - 1) * geometry.tileSpacing + 0.5)
            local slotWidth = math.max(1, panelWidth - groupInset * 2)
            slot:ClearAllPoints(); slot:SetPoint("TOPLEFT", page.groupCanvas, "TOPLEFT", x + groupInset, -slotTop); slot:SetWidth(slotWidth); slot:SetHeight(math.max(1, slotBottom - slotTop))
            slot.bootyGroupWidth = slotWidth
            if not visible then slot:Hide()
            elseif not matches then slot:Show() end
            if page.nativeRaidLayout or page.getGroupSettings then
                slot.empty.bootyFitFontSize = tileTextSize; Raider.UI.ComponentsAPI.FitButtonLabel(slot.empty, math.max(1, panelWidth - groupInset * 2 - 4)); slot.empty:SetJustifyH("CENTER")
            end
            slot.empty:SetTextColor(textColor[1] * 0.55, textColor[2] * 0.55, textColor[3] * 0.55); slot.offline:SetTextColor(textColor[1] * 0.55, textColor[2] * 0.55, textColor[3] * 0.55)
            if settings.raidGroupFontStyle == "game" and GameFontDarkGraySmall and GameFontDarkGraySmall.GetTextColor then slot.empty:SetTextColor(GameFontDarkGraySmall:GetTextColor()) end
            slot.raidIndex = nil; slot.hasMember = nil; slot.displayedMember.name = nil; slot.displayedMember.raidRank = nil
            slot.name:Hide(); slot.level:Hide(); slot.class:Hide(); slot.crown:Hide(); slot.lootMasterIcon:Hide(); slot.offline:Hide(); slot.empty:Show()
        end
    end
    local reserved = page.groupReservedSlots
    local activeNames = page.groupActiveNames
    local groupIndex, slotIndex
    for groupIndex = 1, 8 do
        for slotIndex = 1, 5 do reserved[groupIndex][slotIndex] = nil end
    end
    local activeName
    for activeName in pairs(activeNames) do activeNames[activeName] = nil end
    local raidIndex
    for raidIndex = 1, memberCount do
        local member = roster[raidIndex]
        local name, subgroup = member[1], member[3]
        subgroup = math.max(1, math.min(8, tonumber(subgroup) or 1))
        if name then activeNames[name] = true end
        local placement = name and page.groupDisplaySlots[name]
        if placement and placement.group == subgroup and placement.slot >= 1 and placement.slot <= 5 and not reserved[subgroup][placement.slot] then
            reserved[subgroup][placement.slot] = raidIndex
        end
    end
    for activeName in pairs(page.groupDisplaySlots) do
        if not activeNames[activeName] then page.groupDisplaySlots[activeName] = nil end
    end
    for raidIndex = 1, memberCount do
        local member = roster[raidIndex]
        local name, raidRank, subgroup, level = member[1], member[2], member[3], member[4]
        local class, classFile, zone, online = member[5], member[6], member[7], member[8]
        subgroup = math.max(1, math.min(8, tonumber(subgroup) or 1))
        local placement = name and page.groupDisplaySlots[name]
        local slot = placement and placement.group == subgroup and reserved[subgroup][placement.slot] == raidIndex and page.groupSlots[subgroup][placement.slot] or nil
        if not slot then
            for slotIndex = 1, 5 do
                if not reserved[subgroup][slotIndex] and not page.groupVacantSlots[subgroup][slotIndex] and not page.groupSlots[subgroup][slotIndex].hasMember then
                    slot = page.groupSlots[subgroup][slotIndex]
                    break
                end
            end
            if not slot then
                for slotIndex = 1, 5 do
                    if not page.groupSlots[subgroup][slotIndex].hasMember then slot = page.groupSlots[subgroup][slotIndex]; break end
                end
            end
        end
        if slot and name and matches and not matches[string.lower(name)] then
            -- A filter hides the tile without freeing its occupied raid slot.
            slot.hasMember = true
            slot:Hide()
        elseif slot and name then
            local memberIndex = raidIndex
            if renderer.getRaidMemberIndex then memberIndex = renderer.getRaidMemberIndex(raidIndex) end
            if matches then slot:Show() end
            slot.raidIndex = memberIndex
            slot.hasMember = true; slot.displayedMember.name = name or "Unknown"; slot.displayedMember.raidRank = raidRank or 0
            slot.displayedMember.raidIndex = memberIndex; slot.displayedMember.subgroup = subgroup
            slot.name:SetText(name or "Unknown"); slot.level:SetText(level or ""); slot.class:SetText(class or "")
            local showLootMasterIcon = settings.raidGroupShowLootMaster and lootMethod == "master" and tonumber(raidLootMasterIndex) == memberIndex
            local showRoleIcon = settings.raidGroupShowRoleIcon and (tonumber(raidRank) or 0) > 0
            local showLevel = not legacyCompact and online and settings.raidGroupShowLevel
            local showClass = not legacyCompact and settings.raidGroupShowClass
            local slotWidth = slot.bootyGroupWidth
            local showOffline = not online and (not settings.raidGroupShowClass or not (page.nativeRaidLayout or page.getGroupSettings))
            local classTextWidth = page.nativeRaidLayout and showClass and MeasuredClassWidth(page, slot.class) or nil
            local stockColumns = page.nativeRaidLayout and not compact and slotWidth == 156 and not showOffline
                and not (showRoleIcon and showLootMasterIcon) and (not classTextWidth or classTextWidth <= 46)
            local columns
            if stockColumns then
                columns = StockSlotColumns(showRoleIcon, showLootMasterIcon, showLevel, showClass)
            else
                local nativeClassWidth = classTextWidth and math.max(50, classTextWidth)
                columns = Groups.CalculateGroupSlotColumns(slotWidth, showRoleIcon, showLootMasterIcon, showLevel, showClass, showOffline, true, nativeClassWidth, page.nativeRaidLayout)
            end
            showRoleIcon, showLootMasterIcon = columns.showRoleIcon, columns.showLootIcon
            showLevel, showClass = columns.levelWidth > 0, columns.classWidth > 0
            if showRoleIcon and (tonumber(raidRank) or 0) == 2 then
                Raider.UI.ComponentsAPI.SetTextureSource(slot.crown, "Interface\\GroupFrame\\UI-Group-LeaderIcon"); slot.crown:Show()
            elseif showRoleIcon and (tonumber(raidRank) or 0) == 1 then
                Raider.UI.ComponentsAPI.SetTextureSource(slot.crown, "Interface\\GroupFrame\\UI-Group-AssistantIcon"); slot.crown:Show()
            else
                slot.crown:Hide()
            end
            local iconInset = columns.iconInset or 5
            slot.crown:ClearAllPoints(); slot.crown:SetPoint("LEFT", slot, "LEFT", iconInset, 0)
            slot.crown:SetWidth(columns.iconSize); slot.crown:SetHeight(columns.iconSize); slot.lootMasterIcon:SetWidth(columns.iconSize); slot.lootMasterIcon:SetHeight(columns.iconSize)
            slot.lootMasterIcon:ClearAllPoints(); slot.lootMasterIcon:SetPoint("LEFT", slot, "LEFT", iconInset + (showRoleIcon and columns.iconStep or 0), 0)
            if showLootMasterIcon then slot.lootMasterIcon:Show() else slot.lootMasterIcon:Hide() end
            local nameInset, nameWidth = columns.nameInset, columns.nameWidth
            local classWidth, levelWidth, offlineWidth = columns.classWidth, columns.levelWidth, columns.offlineWidth
            local textY = stockColumns and 1 or 0
            slot.name:ClearAllPoints(); slot.name:SetPoint("LEFT", slot, "LEFT", nameInset, textY); slot.name:SetWidth(nameWidth); slot.name:Show(); slot.empty:Hide()
            local rightInset = columns.rightInset or 6
            slot.offline:ClearAllPoints(); slot.offline:SetPoint("RIGHT", slot, "RIGHT", -rightInset, 0); slot.offline:SetWidth(offlineWidth); slot.offline:SetJustifyH("RIGHT")
            slot.class:ClearAllPoints(); slot.class:SetWidth(classWidth); slot.class:SetJustifyH("LEFT")
            if showClass then
                if stockColumns then slot.class:SetPoint("LEFT", slot, "LEFT", columns.classInset, textY)
                else slot.class:SetPoint("RIGHT", slot, "RIGHT", -rightInset - offlineWidth - (offlineWidth > 0 and 4 or 0), 0) end
            end
            slot.level:ClearAllPoints(); slot.level:SetWidth(levelWidth)
            if slot.stockSlotColumns ~= stockColumns then
                slot.level:SetJustifyH(stockColumns and "CENTER" or "RIGHT")
                slot.stockSlotColumns = stockColumns
            end
            if showLevel then
                if stockColumns then slot.level:SetPoint("LEFT", slot, "LEFT", columns.levelInset, textY)
                elseif showClass then slot.level:SetPoint("RIGHT", slot.class, "LEFT", -5, 0)
                elseif offlineWidth > 0 then slot.level:SetPoint("RIGHT", slot.offline, "LEFT", -5, 0)
                else slot.level:SetPoint("RIGHT", slot, "RIGHT", -rightInset, 0) end
            end
            if showLevel then slot.level:Show() else slot.level:Hide() end
            if showClass then slot.class:Show() else slot.class:Hide() end
            if online or offlineWidth == 0 then slot.offline:Hide() else slot.offline:Show() end
            local shade = online and 1 or 0.55
            local baseR, baseG, baseB = online and textColor[1] or 1, online and textColor[2] or 1, online and textColor[3] or 1
            slot.name:SetTextColor(baseR * shade, baseG * shade, baseB * shade); slot.level:SetTextColor(baseR * shade, baseG * shade, baseB * shade); slot.class:SetTextColor(baseR * shade, baseG * shade, baseB * shade)
            slot.offline:SetTextColor(baseR * shade, baseG * shade, baseB * shade)
            slot.crown:SetAlpha(online and 1 or 0.55); slot.lootMasterIcon:SetAlpha(online and 1 or 0.55)
            local classKey = string.upper(classFile or class or "")
            local color = (RAID_CLASS_COLORS and RAID_CLASS_COLORS[classKey]) or Raider.UI.ComponentsAPI.Theme.classColors[classKey]
            if online and settings.raidGroupClassColors and color then
                slot.name:SetTextColor(color.r, color.g, color.b); slot.class:SetTextColor(color.r, color.g, color.b)
                if stockColumns then slot.level:SetTextColor(color.r, color.g, color.b) end
            end
        end
    end
    for groupIndex=1,8 do
        local showEmpty = matches and page.groupPanels[groupIndex]:IsShown()
        for slotIndex=1,5 do
            local slot = page.groupSlots[groupIndex][slotIndex]
            if showEmpty and not slot.hasMember then slot:Show() end
            ApplyGroupSlotAppearance(slot,settings)
        end
    end
    local dragSource = page.dragSource
    if dragSource and (not dragSource:IsVisible() or dragSource.displayedMember.name ~= page.dragMemberName) then
        Groups.CancelDrag(page)
    end
end

function Groups.CreateDragGhost(page)
    local ghost = Raider.UI.ComponentsAPI.CreateContainer(nil, UIParent)
    ghost:SetWidth(300); ghost:SetHeight(20); ghost:EnableMouse(false)
    Raider.UI.ComponentsAPI.ApplyInsetSurface(ghost, "dragPreview")
    ghost.topEdge = Raider.UI.ComponentsAPI.CreateTexture(ghost, nil, "BORDER")
    ghost.topEdge:SetPoint("TOPLEFT", ghost, "TOPLEFT", 3, -2); ghost.topEdge:SetPoint("TOPRIGHT", ghost, "TOPRIGHT", -3, -2); ghost.topEdge:SetHeight(1); Raider.UI.ComponentsAPI.SetTextureFill(ghost.topEdge, 0.42, 0.42, 0.42, 0.8)
    ghost.bottomEdge = Raider.UI.ComponentsAPI.CreateTexture(ghost, nil, "BORDER")
    ghost.bottomEdge:SetPoint("BOTTOMLEFT", ghost, "BOTTOMLEFT", 3, 2); ghost.bottomEdge:SetPoint("BOTTOMRIGHT", ghost, "BOTTOMRIGHT", -3, 2); ghost.bottomEdge:SetHeight(1); Raider.UI.ComponentsAPI.SetTextureFill(ghost.bottomEdge, 0, 0, 0, 1)
    ghost.name = Raider.UI.ComponentsAPI.CreateLabel(ghost, nil, "OVERLAY", "GameFontHighlightSmall")
    ghost.name:SetPoint("LEFT", ghost, "LEFT", 6, 0); ghost.name:SetJustifyH("LEFT")
    ghost.crown = Raider.UI.ComponentsAPI.CreateTexture(ghost, nil, "OVERLAY")
    ghost.crown:SetPoint("LEFT", ghost, "LEFT", 5, 0); ghost.crown:SetWidth(13); ghost.crown:SetHeight(13); ghost.crown:Hide()
    ghost.lootMasterIcon = Raider.UI.ComponentsAPI.CreateTexture(ghost, nil, "OVERLAY")
    ghost.lootMasterIcon:SetPoint("LEFT", ghost, "LEFT", 5, 0); ghost.lootMasterIcon:SetWidth(13); ghost.lootMasterIcon:SetHeight(13); Raider.UI.ComponentsAPI.SetTextureSource(ghost.lootMasterIcon, "Interface\\GroupFrame\\UI-Group-MasterLooter"); ghost.lootMasterIcon:Hide()
    ghost.level = Raider.UI.ComponentsAPI.CreateLabel(ghost, nil, "OVERLAY", "GameFontHighlightSmall")
    ghost.level:SetPoint("RIGHT", ghost, "RIGHT", -76, 0); ghost.level:SetJustifyH("RIGHT")
    ghost.class = Raider.UI.ComponentsAPI.CreateLabel(ghost, nil, "OVERLAY", "GameFontHighlightSmall")
    ghost.class:SetPoint("RIGHT", ghost, "RIGHT", -6, 0); ghost.class:SetWidth(64); ghost.class:SetJustifyH("RIGHT")
    ghost.offline = Raider.UI.ComponentsAPI.CreateLabel(ghost, nil, "OVERLAY", "GameFontDisableSmall")
    ghost.offline:SetPoint("RIGHT", ghost, "RIGHT", -6, 0); ghost.offline:SetWidth(42); ghost.offline:SetJustifyH("RIGHT"); ghost.offline:SetText("Offline"); ghost.offline:Hide(); ghost:Hide()
    page.dragGhost = ghost
    page.updateDragGhost = function() Groups.UpdateDragGhost(page) end
    local stack = Raider.UI.ComponentsAPI.WindowStack
    if stack then
        if stack.GetWindow(page) then stack.Attach(ghost, page, 100)
        else stack.Register(ghost, {owner = page, kind = "popup"}) end
    end
    return ghost
end

function Groups.CreateGroupGrid(page)
    page.groupHeaders = {}; page.groupPanels = {}; page.groupSlots = {}; page.groupCounts = { 0, 0, 0, 0, 0, 0, 0, 0 }
    page.groupDisplaySlots = {}; page.groupActiveNames = {}; page.groupReservedSlots = { {}, {}, {}, {}, {}, {}, {}, {} }
    page.groupVacantSlots = { {}, {}, {}, {}, {}, {}, {}, {} }
    local groupIndex
    for groupIndex = 1, 8 do
        local panel = Raider.UI.ComponentsAPI.CreateContainer(nil, page.groupCanvas)
        Raider.UI.ComponentsAPI.SetSurfaceTransparent(panel, true)
        panel.headerBackground = Raider.UI.ComponentsAPI.CreateTexture(panel, nil, "BACKGROUND")
        panel.headerBackground:SetPoint("TOPLEFT", panel, "TOPLEFT", 3, -3)
        panel.headerBackground:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -3, -3)
        page.groupPanels[groupIndex] = panel
        local header = Raider.UI.ComponentsAPI.CreateLabel(panel, nil, "OVERLAY", "GameFontNormalSmall")
        header:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -4); header:SetPoint("TOPRIGHT", panel, "TOPRIGHT", 0, -4)
        header:SetText("Group " .. groupIndex); header:SetJustifyH("CENTER"); page.groupHeaders[groupIndex] = header
        panel.headerHit = Raider.UI.ComponentsAPI.CreateControl(nil, panel)
        panel.headerHit.groupPage, panel.headerHit.groupPanel, panel.headerHit.groupLabel = page, panel, header
        panel.headerHit:SetScript("OnEnter", OnGroupHeaderEnter); panel.headerHit:SetScript("OnLeave", OnGroupHeaderLeave); panel.headerHit:SetScript("OnHide", OnGroupHeaderLeave)
        page.groupSlots[groupIndex] = {}
        local slotIndex
        for slotIndex = 1, 5 do
            local slot = Raider.UI.ComponentsAPI.CreateControl(nil, page.groupCanvas)
            slot:SetHeight(18)
            Raider.UI.ComponentsAPI.ApplyInsetSurface(slot, "slot")
            slot.topEdge = Raider.UI.ComponentsAPI.CreateTexture(slot, nil, "BORDER"); slot.topEdge:SetPoint("TOPLEFT", slot, "TOPLEFT", 3, -2); slot.topEdge:SetPoint("TOPRIGHT", slot, "TOPRIGHT", -3, -2); slot.topEdge:SetHeight(1); Raider.UI.ComponentsAPI.SetTextureFill(slot.topEdge, 0.42, 0.42, 0.42, 0.8)
            slot.bottomEdge = Raider.UI.ComponentsAPI.CreateTexture(slot, nil, "BORDER"); slot.bottomEdge:SetPoint("BOTTOMLEFT", slot, "BOTTOMLEFT", 3, 2); slot.bottomEdge:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", -3, 2); slot.bottomEdge:SetHeight(1); Raider.UI.ComponentsAPI.SetTextureFill(slot.bottomEdge, 0, 0, 0, 1)
            slot.name = Raider.UI.ComponentsAPI.CreateLabel(slot, nil, "OVERLAY", "GameFontHighlightSmall"); slot.name:SetPoint("LEFT", slot, "LEFT", 6, 0); slot.name:SetJustifyH("LEFT")
            slot.crown = Raider.UI.ComponentsAPI.CreateTexture(slot, nil, "OVERLAY"); slot.crown:SetPoint("LEFT", slot, "LEFT", 5, 0); slot.crown:SetWidth(13); slot.crown:SetHeight(13); slot.crown:Hide()
            slot.lootMasterIcon = Raider.UI.ComponentsAPI.CreateTexture(slot, nil, "OVERLAY"); slot.lootMasterIcon:SetPoint("RIGHT", slot, "RIGHT", -4, 0); slot.lootMasterIcon:SetWidth(13); slot.lootMasterIcon:SetHeight(13); Raider.UI.ComponentsAPI.SetTextureSource(slot.lootMasterIcon, "Interface\\GroupFrame\\UI-Group-MasterLooter"); slot.lootMasterIcon:Hide()
            slot.level = Raider.UI.ComponentsAPI.CreateLabel(slot, nil, "OVERLAY", "GameFontHighlightSmall"); slot.level:SetPoint("RIGHT", slot, "RIGHT", -76, 0); slot.level:SetWidth(24); slot.level:SetJustifyH("RIGHT")
            slot.class = Raider.UI.ComponentsAPI.CreateLabel(slot, nil, "OVERLAY", "GameFontHighlightSmall"); slot.class:SetPoint("RIGHT", slot, "RIGHT", -6, 0); slot.class:SetWidth(64); slot.class:SetJustifyH("RIGHT")
            slot.empty = Raider.UI.ComponentsAPI.CreateLabel(slot, nil, "OVERLAY", "GameFontDisableSmall"); slot.empty:SetPoint("CENTER", slot, "CENTER", 0, 0); slot.empty:SetText("Empty")
            slot.offline = Raider.UI.ComponentsAPI.CreateLabel(slot, nil, "OVERLAY", "GameFontDisableSmall"); slot.offline:SetPoint("RIGHT", slot, "RIGHT", -6, 0); slot.offline:SetWidth(42); slot.offline:SetJustifyH("RIGHT"); slot.offline:SetText("Offline"); slot.offline:Hide()
            if (page.nativeRaidLayout or page.getGroupSettings) and slot.name.SetWordWrap then
                slot.name:SetWordWrap(false); slot.class:SetWordWrap(false); slot.level:SetWordWrap(false); slot.offline:SetWordWrap(false); slot.empty:SetWordWrap(false)
            end
            slot.targetGroup = groupIndex; slot.slotIndex = slotIndex; slot.displayedMember = {}; slot:RegisterForClicks("LeftButtonUp", "RightButtonUp"); slot:RegisterForDrag("LeftButton")
            Groups.AttachGroupSlotHandlers(slot, page)
            page.groupSlots[groupIndex][slotIndex] = slot
        end
    end
end

function Groups.CreateMemberMenu(page, runAction, isIgnored)
    local ancestor=page
    while ancestor and ancestor~=UIParent do
        Raider.UI.ComponentsAPI.InstallControlInput(ancestor)
        ancestor=ancestor:GetParent()
    end
    local dismiss = Raider.UI.ComponentsAPI.CreateControl(nil, UIParent)
    dismiss:SetAllPoints(UIParent); dismiss:EnableMouse(true);dismiss:RegisterForClicks("LeftButtonUp","RightButtonUp");dismiss:Hide()
    page.memberMenuDismiss = dismiss

    local menu = Raider.UI.ComponentsAPI.CreateContainer(nil, UIParent)
    menu:SetWidth(132); menu:SetHeight(168);menu:EnableMouse(true)
    Raider.UI.ComponentsAPI.Window.ApplyPanelSurface(menu, 0.98)
    menu.title = Raider.UI.ComponentsAPI.CreateLabel(menu, nil, "OVERLAY", "GameFontNormalSmall")
    menu.title:SetPoint("TOPLEFT", menu, "TOPLEFT", 10, -9); menu.title:SetWidth(112); menu.title:SetJustifyH("LEFT")
    menu.buttons = {}
    page.memberMenu = menu

    local menuSpecs = { { "New Leader", "leader" }, { "Promote", "assistant" }, { "Loot Master", "lootmaster" }, { "Remove", "remove" }, { "Report", "report" }, { "Ignore Player", "ignore" } }
    local menuIndex
    for menuIndex = 1, table.getn(menuSpecs) do
        local button = Raider.UI.ComponentsAPI.CreateMenuItem(menu, menuSpecs[menuIndex][1], 116, 19)
        button:SetPoint("TOPLEFT", menu, "TOPLEFT", 8, -24 - ((menuIndex - 1) * 20))
        button.action = menuSpecs[menuIndex][2]
        button:SetScript("OnClick", function()
            local member,action=menu.member,this.action
            menu:Hide()
            if member then
                local ok,reason=runAction(member,action)
                if ok==false and reason and Raider.Runtime then Raider.Runtime.Print(reason) end
            end
        end)
        menu.buttons[menuIndex] = button
    end

    menu.cancel = Raider.UI.ComponentsAPI.CreateMenuItem(menu, "Cancel", 116, 19)
    menu.cancel:SetPoint("TOPLEFT", menu, "TOPLEFT", 8, -144)
    menu.cancel:SetScript("OnClick", function() menu:Hide() end)
    dismiss:SetScript("OnClick", function() menu:Hide() end)
    menu:SetScript("OnHide", function()
        dismiss:Hide();page.contextSlot=nil;menu.member=nil
        if Raider.UI.ComponentsAPI.openDropdownPanel==menu then Raider.UI.ComponentsAPI.openDropdownPanel=nil end
    end); menu:Hide()

    page.showMemberMenu = function(owner) Groups.ShowMemberMenu(page, owner, isIgnored) end
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.Register(menu, {owner = page, kind = "popup", dismiss = dismiss}) end
    return menu
end

function Groups.ShowMemberMenu(page, owner, isIgnored)
    if not owner or not owner.displayedMember then return end
    local member = owner.displayedMember
    local previous=Raider.UI.ComponentsAPI.openDropdownPanel
    if previous and previous~=page.memberMenu then previous:Hide() end
    page.contextSlot = owner
    page.memberMenu.member={name=member.name,raidRank=member.raidRank,raidIndex=member.raidIndex}
    page.memberMenu.toggle=owner
    Raider.UI.ComponentsAPI.openDropdownPanel=page.memberMenu
    page.memberMenu.title:SetText(member.name or "Unknown")
    page.memberMenu.buttons[2].label:SetText((tonumber(member.raidRank) or 0) == 1 and "Demote" or "Promote")
    page.memberMenu.buttons[6].label:SetText(isIgnored(member.name) and "Unignore Player" or "Ignore Player")
    local cursorX, cursorY = GetCursorPosition()
    local uiScale = UIParent:GetEffectiveScale() or 1
    page.memberMenu:ClearAllPoints(); page.memberMenu:SetPoint("TOP", UIParent, "BOTTOMLEFT", cursorX / uiScale, (cursorY / uiScale) - 2)
    page.memberMenuDismiss:Show(); page.memberMenu:Show()
end

function Groups.CreateGroupSelector(page, getGroupCounts, moveMember, refresh)
    local dismiss = Raider.UI.ComponentsAPI.CreateControl(nil, page)
    dismiss:SetAllPoints(page); dismiss:SetFrameLevel(page:GetFrameLevel() + 38); dismiss:Hide()
    page.groupSelectDismiss = dismiss

    local menu = Raider.UI.ComponentsAPI.CreateContainer(nil, page)
    menu:SetWidth(76); menu:SetHeight(164); menu:SetFrameLevel(page:GetFrameLevel() + 40)
    Raider.UI.ComponentsAPI.Window.ApplyPanelSurface(menu, 0.98); menu:Hide()
    page.groupSelectMenu = menu
    page.groupSelectButtons = {}

    dismiss:SetScript("OnClick", function() menu:Hide(); dismiss:Hide() end)
    local index
    for index = 1, 8 do
        local button = Raider.UI.ComponentsAPI.CreateButton(menu, nil, "Group " .. index, 66, 18)
        button:SetPoint("TOPLEFT", menu, "TOPLEFT", 5, -5 - ((index - 1) * 19)); button.targetGroup = index
        button:SetScript("OnClick", function()
            if this.groupFull or not page.groupSelectRow or not page.groupSelectRow.displayedMember then return end
            if moveMember(page.groupSelectRow.displayedMember, this.targetGroup) then
                menu:Hide(); dismiss:Hide(); refresh()
            end
        end)
        page.groupSelectButtons[index] = button
    end

    page.openGroupSelector = function(row) Groups.OpenGroupSelector(page, row, getGroupCounts) end
    return menu
end

function Groups.OpenGroupSelector(page, row, getGroupCounts)
    if not row or not row.displayedMember then return end
    local counts = getGroupCounts()
    local index
    for index = 1, 8 do
        local button = page.groupSelectButtons[index]
        button.groupFull = counts[index] >= 5 and tonumber(row.displayedMember.subgroup) ~= index
        if button.groupFull then button.label:SetTextColor(0.45, 0.45, 0.45) else button.label:SetTextColor(1, 0.82, 0) end
    end
    page.groupSelectRow = row
    page.groupSelectMenu:ClearAllPoints(); page.groupSelectMenu:SetPoint("TOPLEFT", row.groupHit, "BOTTOMLEFT", 0, -2)
    page.groupSelectDismiss:Show(); page.groupSelectMenu:Show()
end
