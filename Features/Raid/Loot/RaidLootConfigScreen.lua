local Raider = BootyRaider
local Loot = Raider.Modules.RaidLoot
local UI = Raider.UI.ComponentsAPI

local function ClassColoredName(name, member)
    if not name or name == "" then return "Unknown" end
    local class = member and string.upper(member.classFile or member.class or "")
    local color = class and ((RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]) or Raider.UI.ComponentsAPI.Theme.classColors[class])
    if not color then return name end
    return string.format("|cff%02x%02x%02x%s|r", math.floor(color.r * 255 + 0.5),
        math.floor(color.g * 255 + 0.5), math.floor(color.b * 255 + 0.5), name)
end

local function SetReyCoinRowText(row, player, text, fallback)
    if type(text) ~= "string" or text == "" then text = fallback end
    local itemId, itemName, color
    if UI.GetItemLinkParts then
        local payload
        itemId, payload, itemName, color = UI.GetItemLinkParts(text)
    elseif text then
        local _, _, name = string.find(text, "%[([^%]]+)%]")
        text = name or text
    end
    row.itemId, row.itemName, row.itemLink = itemId, itemName, itemId and text or nil
    if itemId then
        row.caption:SetText(player .. " -")
        row.itemCaption:SetText(color and ("|c" .. color .. "[" .. itemName .. "]|r") or UI.GetItemLabel(itemId, itemName))
        row.itemCaption:Show()
    else
        row.caption:SetText(text and (player .. " - " .. text) or player)
        row.itemCaption:Hide()
    end
end

local function AttachReyCoinAdd(view, refresh)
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

function Loot.CreateSidePanels(page, view)
    page.lmConfigOpen = false
    view.lmConfigPanel = Raider.UI.ComponentsAPI.CreateContainer(nil, page)
    view.lmConfigPanel:SetWidth(340)
    view.lmConfigPanel:SetPoint("TOPLEFT", page, "TOPRIGHT", 0, 0)
    view.lmConfigPanel:SetPoint("BOTTOMLEFT", page, "BOTTOMRIGHT", 0, 0)
    view.lmConfigPanel:SetFrameLevel(page:GetFrameLevel() + 12)
    view.lmConfigPanel:Hide()
    view.lmConfigTitle = Raider.UI.ComponentsAPI.CreateLabel(view.lmConfigPanel, nil, "OVERLAY", "GameFontNormalSmall")
    view.lmConfigTitle:SetText("Loot Master Config")
    view.lmConfigClose = Raider.UI.ComponentsAPI.CreateWindowButton(view.lmConfigPanel, nil, "close")
    view.lmConfigPanel.title, view.lmConfigPanel.close = view.lmConfigTitle, view.lmConfigClose
    UI.Window.StyleProjectDialog(view.lmConfigPanel, "settings", true)
    if Raider.Artwork then Raider.Artwork.AttachWindow(view.lmConfigPanel) end
    view.lmConfigClose:SetScript("OnClick", function() page.lmConfigOpen = false; view.lmConfigPanel:Hide() end)
    page.lmConfigClose = view.lmConfigClose
    Loot.CreateAutoLootControls(page, view)
    view.lmConfigToggle = Raider.UI.ComponentsAPI.CreateButton(page, nil, "", 18, 18)
    Raider.UI.ComponentsAPI.SetClassicButtonCompact(view.lmConfigToggle, true)
    Raider.UI.ComponentsAPI.AttachGoldHoverBorder(view.lmConfigToggle, 0.35, 0.35, 0.35, 1)
    view.lmConfigToggle:SetPoint("RIGHT", view.minimizeButton, "LEFT", -4, 0)
    view.lmConfigToggle:SetFrameLevel(page:GetFrameLevel() + 13)
    view.lmConfigIcon = Raider.UI.ComponentsAPI.CreateTexture(view.lmConfigToggle, nil, "OVERLAY")
    view.lmConfigIcon:SetWidth(12); view.lmConfigIcon:SetHeight(12)
    view.lmConfigIcon:SetPoint("CENTER", view.lmConfigToggle, "CENTER", 0, 0)
    Raider.UI.ComponentsAPI.SetTextureSource(view.lmConfigIcon, "Interface\\Icons\\INV_Misc_Gear_01")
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
    if Raider.Artwork then Raider.Artwork.AttachWindow(view.reyCoinPanel, 28) end
    view.reyCoinTitle = Raider.UI.ComponentsAPI.CreateLabel(view.reyCoinPanel, nil, "OVERLAY", "GameFontNormalSmall")
    UI.Window.SetCompactTitleFont(view.reyCoinTitle)
    view.reyCoinTitle:SetPoint("TOPLEFT", view.reyCoinPanel, "TOPLEFT", 8, -8)
    view.reyCoinTitle:SetText("Reycoin list")
    view.reyCoinTitle:SetTextColor(unpack(Raider.UI.ComponentsAPI.Theme.colors.goldText))
    Raider.UI.ComponentsAPI.SetHeadingIcon(view.reyCoinTitle,"list")
    view.reyCoinTitle:SetPoint("TOPRIGHT",view.reyCoinPanel,"TOPRIGHT",-34,-8)
    local listInset, listTop = 6, 29
    -- Keep the 12px corner resize grip clear of the footer controls.
    local footerInset, inputHeight, inputGap, addWidth = 12, 22, 4, 40
    local feedbackBottom, feedbackHeight = footerInset + inputHeight + 3, 16
    local listBottom = feedbackBottom + feedbackHeight + 2
    view.reyCoinScroll = Raider.UI.ComponentsAPI.CreateScrollFrame(nil, view.reyCoinPanel)
    view.reyCoinScroll:SetPoint("TOPLEFT", view.reyCoinPanel, "TOPLEFT", listInset, -listTop)
    view.reyCoinScroll:SetPoint("BOTTOMRIGHT", view.reyCoinPanel, "BOTTOMRIGHT", -listInset, listBottom)
    view.reyCoinCanvas = Raider.UI.ComponentsAPI.CreateContainer(nil, view.reyCoinScroll)
    view.reyCoinCanvas:SetWidth(130); view.reyCoinCanvas:SetHeight(1)
    view.reyCoinScroll:SetScrollChild(view.reyCoinCanvas)
    local measure = UI.CreateLabel(view.reyCoinPanel, nil, "OVERLAY", "GameFontHighlightSmall")
    measure:SetPoint("TOPLEFT", view.reyCoinPanel, "TOPLEFT", 0, 0)
    measure:SetWidth(0); measure:SetAlpha(0)
    local function MeasureReyCoin(width)
        view.reyCoinCanvas:SetWidth(width)
        return math.max(1, (view.reyCoinCount or 0) * 25)
    end
    local function RenderReyCoinRows()
        if view.reyCoinRendering then return end
        view.reyCoinRendering = true
        local panelWidth, panelHeight = UI.GetFrameSpan(view.reyCoinPanel)
        local width, height = math.max(1, panelWidth - 2 * listInset), math.max(1, panelHeight - listTop - listBottom)
        local inputWidth = math.max(40, (panelWidth - 2 * footerInset - 2 * inputGap - addWidth) / 2)
        if view.reyCoinItem and view.reyCoinInput:GetWidth() ~= inputWidth then
            view.reyCoinInput:SetWidth(inputWidth); view.reyCoinItem:SetWidth(inputWidth)
        end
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
            if index <= (view.reyCoinCount or 0) and top >= 0 and top + 24 <= height then
                local labelWidth = math.max(1, width - 20)
                if row.itemId then
                    local text = row.caption:GetText()
                    local font, size, flags = row.caption:GetFont()
                    if row.measuredCaption ~= text or row.measuredFont ~= font or row.measuredSize ~= size or row.measuredFlags ~= flags then
                        row.measuredCaption, row.measuredFont, row.measuredSize, row.measuredFlags = text, font, size, flags
                        measure:SetFont(font, size, flags); measure:SetText(text)
                        row.captionWidth = math.ceil(measure:GetStringWidth()) + 2
                    end
                    local playerWidth = math.min(row.captionWidth, math.max(1, labelWidth - 64))
                    local itemWidth = math.max(1, labelWidth - playerWidth - 4)
                    row.caption:SetWidth(playerWidth); row.itemCaption:SetWidth(itemWidth)
                    if row.itemTarget then row.itemTarget:Fit(row.itemLink, itemWidth) end
                else
                    row.caption:SetWidth(labelWidth)
                    if row.itemTarget then row.itemTarget:Fit(nil) end
                end
                row:Show()
            else
                if row.itemTarget then row.itemTarget:Fit(nil) end
                row:Hide()
            end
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
    local membersByName = {}
    local function RefreshReyCoinList()
        local attendance = Raider.Services.Raid.GetReyCoinAttendance()
        local members = attendance and attendance.members
        local transfers = Raider.Services.Raid.GetPendingReyCoinTransfers()
        if attendance and transfers[1] then
            for _, member in ipairs(attendance.departedMembers or {}) do membersByName[string.lower(member.name or "")] = member end
            for _, member in ipairs(members or {}) do membersByName[string.lower(member.name or "")] = member end
        end
        local count = 0
        local transferIndex
        for transferIndex = 1, table.getn(transfers) do
            local transfer = transfers[transferIndex]
            if string.lower(transfer.carrier or "") ~= string.lower(transfer.winner or "") and count < table.getn(view.reyCoinRows) then
                count = count + 1
                local row = view.reyCoinRows[count]
                row.pendingTransfer = transfer; row.playerName = nil
                local winner = ClassColoredName(transfer.winner, membersByName[string.lower(transfer.winner or "")])
                SetReyCoinRowText(row, winner .. (transfer.state == "awaiting_trade" and " - awaiting trade" or " - awaiting item"), transfer.link)
                row.remove.text:SetText("X")
                row:Show()
            end
        end
        for key in pairs(membersByName) do membersByName[key] = nil end
        local memberIndex
        for memberIndex = 1, table.getn(members or {}) do
            local member = members[memberIndex]
            local usedAt = tonumber(member.reyCoinUsedAt) or 0
            if usedAt > 0 and count < table.getn(view.reyCoinRows) then
                count = count + 1
                local row = view.reyCoinRows[count]
                row.pendingTransfer = nil; row.playerName = member.name
                SetReyCoinRowText(row, ClassColoredName(member.name, member), member.reyCoinItemLink, "Manual")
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
        Raider.UI.ComponentsAPI.SetTextureFill(row.shade, 1,1,1, math.mod(index,2)==0 and 0.09 or 0)
        row:SetHeight(24); row:SetPoint("TOPLEFT", view.reyCoinScroll, "TOPLEFT", 0, -(index - 1) * 25)
        row.caption = UI.CreateLabel(row, nil, "OVERLAY", "GameFontHighlightSmall")
        row.caption:SetPoint("LEFT", row, "LEFT", 2, 0); row.caption:SetJustifyH("LEFT")
        row.itemCaption = UI.CreateLabel(row, nil, "OVERLAY", "GameFontHighlightSmall")
        row.itemCaption:SetPoint("LEFT", row.caption, "RIGHT", 4, 0); row.itemCaption:SetJustifyH("LEFT")
        if row.caption.SetWordWrap then row.caption:SetWordWrap(false); row.itemCaption:SetWordWrap(false) end
        if UI.CreateItemNameTarget then
            row.itemTarget = UI.CreateItemNameTarget(row, row.itemCaption, UI.ShowItemTooltip, UI.HandleItemClick)
        end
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
    view.reyCoinInput:SetHeight(inputHeight); view.reyCoinInput:SetPoint("BOTTOMLEFT", view.reyCoinPanel, "BOTTOMLEFT", footerInset, footerInset); view.reyCoinInput:SetAutoFocus(false)
    view.reyCoinInput:SetScript("OnEscapePressed", function() this:ClearFocus() end); view.reyCoinInput:SetScript("OnEnterPressed", function() this:ClearFocus() end)
    view.reyCoinItem = Raider.UI.ComponentsAPI.CreateFramedEditBox(view.reyCoinPanel, nil, 68)
    view.reyCoinItem:SetHeight(inputHeight); view.reyCoinItem:SetAutoFocus(false)
    view.reyCoinItem:SetPoint("LEFT", view.reyCoinInput, "RIGHT", inputGap, 0)
    view.reyCoinItem:SetScript("OnEscapePressed", function() this:ClearFocus() end)
    Raider.UI.ComponentsAPI.AttachPlaceholder(view.reyCoinInput, "Player name")
    Raider.UI.ComponentsAPI.AttachPlaceholder(view.reyCoinItem, "Item")
    if Raider.UI.ComponentsAPI.AttachItemLinkInput then
        Raider.UI.ComponentsAPI.AttachItemLinkInput(view.reyCoinPanel, view.reyCoinItem,
            function(link) return Raider.Services.LootRollRequest.Normalize({link=link}) end)
    end
    page.reyCoinItem = view.reyCoinItem
    view.reyCoinAdd = Raider.UI.ComponentsAPI.CreateButton(view.reyCoinPanel, nil, "Add", addWidth, inputHeight)
    page.reyCoinInput = view.reyCoinInput; page.reyCoinAdd = view.reyCoinAdd
    view.reyCoinAdd:SetPoint("LEFT", view.reyCoinItem, "RIGHT", inputGap, 0)
    view.reyCoinInput:SetFrameLevel(view.reyCoinPanel:GetFrameLevel() + 3); view.reyCoinAdd:SetFrameLevel(view.reyCoinPanel:GetFrameLevel() + 3)
    view.reyCoinFeedback = Raider.UI.ComponentsAPI.CreateLabel(view.reyCoinPanel, nil, "OVERLAY", "GameFontHighlightSmall")
    view.reyCoinFeedback:SetTextColor(unpack(Raider.UI.ComponentsAPI.Theme.colors.goldText))
    view.reyCoinFeedback:SetPoint("BOTTOMLEFT", view.reyCoinPanel, "BOTTOMLEFT", footerInset, feedbackBottom)
    view.reyCoinFeedback:SetPoint("BOTTOMRIGHT", view.reyCoinPanel, "BOTTOMRIGHT", -footerInset, feedbackBottom)
    view.reyCoinFeedback:SetHeight(feedbackHeight); view.reyCoinFeedback:SetJustifyH("LEFT")
    AttachReyCoinAdd(view, RefreshReyCoinList)
    view.reyCoinPanel:SetScript("OnSizeChanged", RenderReyCoinRows)
    view.reyCoinToggle = Raider.UI.ComponentsAPI.CreateButton(page, nil, "", 18, 18)
    Raider.UI.ComponentsAPI.SetClassicButtonCompact(view.reyCoinToggle, true)
    page.reyCoinToggle = view.reyCoinToggle
    view.reyCoinToggle:SetWidth(18); view.reyCoinToggle:SetHeight(18)
    view.reyCoinToggle:SetPoint("RIGHT", view.lmConfigToggle, "LEFT", -4, 0)
    view.reyCoinToggle.icon = Raider.UI.ComponentsAPI.CreateTexture(view.reyCoinToggle, nil, "ARTWORK")
    view.reyCoinToggle.icon:SetPoint("CENTER", view.reyCoinToggle, "CENTER", 0, 0)
    view.reyCoinToggle.icon:SetWidth(12); view.reyCoinToggle.icon:SetHeight(12)
    Raider.UI.ComponentsAPI.SetTextureSource(view.reyCoinToggle.icon, "Interface\\Icons\\INV_Misc_Coin_01")
    Raider.UI.ComponentsAPI.AttachGoldHoverBorder(view.reyCoinToggle, 0.38, 0.38, 0.38, 0.95)
    view.reyCoinToggle:SetScript("OnClick", function()
        if view.reyCoinPanel:IsShown() then view.reyCoinPanel:Hide(); return end
        if view.lmConfigPanel:IsShown() then view.lmConfigToggle:Click() end
        RefreshReyCoinList()
        view.reyCoinPanel:Show()
    end)
    view.reyCoinToggle:Hide()
end

function Loot.RegisterResetLootDialog(options)
    Loot.resetLootDialog = Raider.UI.ComponentsAPI.Window.CreateProjectConfirmation("BootyRaiderResetLootDialog", "Reset Loot", "Reset Loot", "reset")
    if Raider.Artwork then Raider.Artwork.AttachWindow(Loot.resetLootDialog) end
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

function Loot.CreateAutoLootControls(page, view)
    local UI = Raider.UI.ComponentsAPI
    local panel = view.lmConfigPanel
    local autoLoot=Raider.Services.AutoLoot
    local names = autoLoot.RarityNames
    local selected = {}
    local function Apply()
        if Raider.Modules.MasterLootWindow and Raider.Modules.MasterLootWindow.ApplyAutoLootSetting then Raider.Modules.MasterLootWindow.ApplyAutoLootSetting() end
    end
    local bossLabel = UI.CreateComponentLabel(panel, "Boss only LM", "white")
    local bossOnly = UI.CreateCheckButton(nil, panel, "UICheckButtonTemplate")
    bossOnly:SetWidth(22); bossOnly:SetHeight(22)
    bossOnly:SetPoint("TOPLEFT", panel, "TOPLEFT", 142, -34)
    bossLabel:SetPoint("LEFT", panel, "TOPLEFT", 8, -45)
    bossOnly:SetScript("OnClick", function()
        local checked = bossOnly:GetChecked()
        Raider.Database.SetSetting("lmBossOnlyLoot", checked == 1 or checked == true)
    end)
    UI.AttachTooltip(bossOnly, "Boss only LM", "Master Loot starts when a boss enters combat. Group Loot resumes after all boss loot is distributed.")
    view.lmBossOnlyLoot = bossOnly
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
    UI.InstallControlInput(panel)
    UI.InstallControlInput(exceptions)
    UI.InstallControlInput(inclusions)
    if exceptions.scrollBar then UI.InstallControlInput(exceptions.scrollBar) end
    if inclusions.scrollBar then UI.InstallControlInput(inclusions.scrollBar) end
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
    local font, size, flags = mode.label:GetFont()
    modeLabel:SetFont(font, size, flags); label:SetFont(font, size, flags); exceptionsLabel:SetFont(font, size, flags)
    inclusionsLabel:SetFont(font, size, flags)
    bossLabel:SetFont(font, size, flags)
    view.lmConfigLabels = { modeLabel, label, bossLabel, exceptionsLabel, inclusionsLabel }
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
        mode:ClearAllPoints(); mode:SetPoint("TOPLEFT", panel, "TOPLEFT", 142, -60)
        rarity:ClearAllPoints(); rarity:SetPoint("TOPLEFT", panel, "TOPLEFT", 142, -90)
        mode:SetWidth(width); rarity:SetWidth(width); presets:SetWidth(width)
        presets:ClearAllPoints(); presets:SetPoint("TOPLEFT", panel, "TOPLEFT", 160, -120); presets:SetWidth(math.max(84,panel:GetWidth()-168))
        local areaHeight = math.max(64, (panel:GetHeight() - 244) / 2)
        inclusionPresets:ClearAllPoints();inclusionPresets:SetPoint("TOPLEFT",panel,"TOPLEFT",160,-180-areaHeight)
        inclusionPresets:SetWidth(math.max(84,panel:GetWidth()-168))
        for _, pair in ipairs({{modeLabel,mode},{label,rarity},{presetLabel,presets},{inclusionPresetLabel,inclusionPresets}}) do
            local caption,field=pair[1],pair[2]
            caption:ClearAllPoints();caption:SetPoint("RIGHT",field,"LEFT",-8,0)
            caption:SetWidth((pair[1]==presetLabel or pair[1]==inclusionPresetLabel) and 144 or 126);caption:SetHeight(field:GetHeight());caption:SetJustifyH("LEFT");caption:SetJustifyV("MIDDLE")
        end
        exceptionsLabel:ClearAllPoints(); exceptionsLabel:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -150)
        exclusionsArea:ClearAllPoints(); exclusionsArea:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -170)
        exclusionsArea:SetWidth(math.max(1,panel:GetWidth()-16)); exclusionsArea:SetHeight(areaHeight)
        inclusionsLabel:ClearAllPoints(); inclusionsLabel:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -210-areaHeight)
        inclusionsArea:ClearAllPoints(); inclusionsArea:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -230-areaHeight)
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
        bossOnly:SetChecked(Raider.Database.GetSetting("lmBossOnlyLoot") == true and 1 or nil)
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
        bossOnly:SetFrameStrata(strata); bossOnly:SetFrameLevel(level)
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
