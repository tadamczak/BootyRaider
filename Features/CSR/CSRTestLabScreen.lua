local Raider = BootyRaider
local UI = Raider.UI.ComponentsAPI
local CSR = Raider.Modules.CSR

function CSR.CreateTestLab(owner, onChanged, onExit)
    local service = Raider.Services.CSRTest
    local dialog = UI.CreateContainer("BootyRaiderCSRTestLab", UIParent)
    dialog:SetWidth(560); dialog:SetHeight(620); dialog:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
    dialog:SetResizable(true); dialog:SetMinResize(320, 280); dialog:SetMaxResize(850, 700)
    if dialog.SetClampedToScreen then dialog:SetClampedToScreen(true) end
    dialog.title = UI.CreateHeading(dialog, "CSR Test Lab", 1, "gold", "csr")
    dialog.close = UI.CreateWindowButton(dialog, nil, "close")
    dialog.minimize = UI.CreateWindowButton(dialog, nil, "minimize")
    dialog.minimizeButton = dialog.minimize
    UI.Window.StyleProjectDialog(dialog)
    if Raider.Artwork then Raider.Artwork.AttachWindow(dialog) end
    dialog.minimize:SetPoint("RIGHT", dialog.close, "LEFT", -4, 0)
    dialog.title:SetPoint("RIGHT", dialog.minimize, "LEFT", -8, 0)
    dialog.host = UI.CreateContainer(nil, dialog)
    dialog.body = UI.CreateResponsiveCanvas(dialog.host, "BootyRaiderCSRTestLabBody")
    local body = dialog.body
    dialog.state = service.Create(function() return assert(Raider.Services.CSR.ReadSettings(Raider.Database.Ensure())) end); dialog.summary = { players = {} }
    dialog.help = UI.CreateLabel(body, nil, "OVERLAY", "GameFontHighlightSmall")
    dialog.help:SetText("Temporary simulation. Saved raids are unchanged.")
    dialog.error = UI.CreateLabel(body, nil, "OVERLAY", "GameFontHighlightSmall"); dialog.error:SetTextColor(1, 0.3, 0.3)
    local function Section(title)
        local section = UI.CreateContainer(nil, body)
        section.title = UI.CreateHeading(section, title, 3, "gold")
        return section
    end
    dialog.setupSection = Section("Player setup"); dialog.csrSection = Section("CSR Setup")
    dialog.timelineSection = Section("Timeline"); dialog.logSection = Section("Simulation Log")
    dialog.sections = {dialog.setupSection, dialog.csrSection, dialog.timelineSection, dialog.logSection}
    dialog.playerTitle, dialog.reserveTitle = dialog.setupSection.title, dialog.csrSection.title
    dialog.timeTitle, dialog.logTitle = dialog.timelineSection.title, dialog.logSection.title
    local function Action(parent, text, width, callback)
        local button = UI.CreateButton(parent, nil, text, width, 26)
        UI.StyleActionButton(button); button.bootyFlowWidth = width
        button:SetScript("OnClick", function()
            if dialog.minimized or not dialog:IsVisible() or not button:IsEnabled() then return end
            local accepted, reason = callback(dialog.state)
            dialog.actionError = accepted == false and reason or nil; dialog:Refresh()
        end)
        return button
    end
    dialog.setupPlayerGroup = UI.CreateContainer(nil, dialog.setupSection); dialog.setupPlayerGroup:SetHeight(26)
    dialog.setupPlayerLabel = UI.CreateLabel(dialog.setupPlayerGroup, nil, "OVERLAY", "GameFontHighlightSmall")
    dialog.setupPlayerLabel:SetText("Player:")
    dialog.setupPlayerSelect = UI.CreateDropdownButton(dialog.setupPlayerGroup, nil, "New player", 220)
    dialog.setupPlayerSelect:SetHeight(26)
    dialog.setupPlayerPanel = UI.CreateDropdownPanel(dialog.setupSection, dialog.setupPlayerSelect, 220, 80, 20)
    dialog.setupPlayerCanvas = UI.CreateResponsiveCanvas(dialog.setupPlayerPanel, "BootyRaiderCSRSetupPlayers")
    dialog.setupPlayerChoices = {}
    dialog.rankGroup = UI.CreateContainer(nil, dialog.setupSection)
    dialog.rankGroup:SetHeight(26)
    local rankChoices = {}
    for _, rank in ipairs(service.GetRanks()) do table.insert(rankChoices, {value = rank, text = rank}) end
    dialog.rankLabel, dialog.rankSelect, dialog.rankPanel = UI.CreateChoiceField({
        parent = dialog.rankGroup, label = "Rank:", x = 0, y = 0, width = 176, height = 202, firstY = -4, step = 24,
        initialText = dialog.state.setupRank, choices = rankChoices, getValue = function() return dialog.state.setupRank end,
        onSelect = function(rank)
            local accepted, reason = service.SetSetupRank(dialog.state, rank)
            dialog.actionError = accepted == false and reason or nil
        end, onChanged = function() dialog:Refresh() end,
    })
    dialog.rankSelect:SetHeight(26); dialog.rankChoices = dialog.rankPanel.options
    dialog.addPlayer = Action(dialog.setupSection, "Add player", 112, function(state)
        if state.setupPlayer then return service.UpdatePlayer(state) end
        return service.AddPlayer(state)
    end)
    dialog.itemGroup = UI.CreateContainer(nil, dialog.setupSection)
    dialog.itemCaption = UI.CreateLabel(dialog.itemGroup, nil, "OVERLAY", "GameFontHighlightSmall")
    dialog.itemCaption:SetText("Item:")
    dialog.item = UI.CreateLabel(dialog.itemGroup, nil, "OVERLAY", "GameFontHighlightSmall")
    dialog.item:SetJustifyH("LEFT"); dialog.item:SetJustifyV("MIDDLE")
    if dialog.item.SetWordWrap then dialog.item:SetWordWrap(false) end
    dialog.setupItem = dialog.item; dialog.itemGroup.label = dialog.item
    local smallFont, smallSize, smallFlags = dialog.item:GetFont()
    dialog.rankLabel:SetFont(smallFont, smallSize, smallFlags)
    if UI.CreateItemNameTarget then
        dialog.itemHit = UI.CreateItemNameTarget(dialog.itemGroup, dialog.item, UI.ShowItemTooltip, function()
            UI.HandleItemClick(dialog.itemHit)
        end)
    end
    dialog.nextItem = Action(dialog.setupSection, "Next Item", 96, service.NextSetupItem)
    dialog.setupItemControls = {dialog.rankGroup, dialog.itemGroup}
    dialog.playerControls = {dialog.addPlayer, dialog.nextItem}
    dialog.playerSelect = UI.CreateDropdownButton(dialog.csrSection, nil, "Select player and item", 260)
    dialog.playerSelect:SetHeight(26)
    dialog.playerPanel = UI.CreateDropdownPanel(dialog.csrSection, dialog.playerSelect, 260, 80, 20)
    dialog.playerCanvas = UI.CreateResponsiveCanvas(dialog.playerPanel, "BootyRaiderCSRTestPlayers")
    dialog.playerChoices = {}
    dialog.setupPlayerSelect:SetScript("OnClick", function()
        dialog.rankPanel:Hide(); dialog.playerPanel:Hide()
        if dialog.setupPlayerPanel:IsVisible() then dialog.setupPlayerPanel:Hide() else dialog.setupPlayerPanel:Show() end
    end)
    local toggleRank = dialog.rankSelect:GetScript("OnClick")
    dialog.rankSelect:SetScript("OnClick", function()
        dialog.setupPlayerPanel:Hide(); dialog.playerPanel:Hide(); toggleRank()
    end)
    dialog.playerSelect:SetScript("OnClick", function()
        if not dialog.playerSelect:IsEnabled() then return end
        dialog.rankPanel:Hide(); dialog.setupPlayerPanel:Hide()
        if dialog.playerPanel:IsVisible() then dialog.playerPanel:Hide() else dialog.playerPanel:Show() end
    end)
    dialog.contextStatus = UI.CreateContainer(nil, dialog.csrSection); dialog.contextStatus:SetHeight(26)
    dialog.statusRankLabel = UI.CreateLabel(dialog.contextStatus, nil, "OVERLAY", "GameFontHighlightSmall")
    dialog.statusRankLabel:SetText("Rank:"); dialog.statusRankLabel:SetTextColor(unpack(UI.Theme.colors.goldText))
    dialog.status = UI.CreateLabel(dialog.contextStatus, nil, "OVERLAY", "GameFontHighlightSmall")
    dialog.statusCsrLabel = UI.CreateLabel(dialog.contextStatus, nil, "OVERLAY", "GameFontHighlightSmall")
    dialog.statusCsrLabel:SetText("CSR:"); dialog.statusCsrLabel:SetTextColor(unpack(UI.Theme.colors.goldText))
    dialog.result = UI.CreateLabel(dialog.contextStatus, nil, "OVERLAY", "GameFontHighlightSmall")
    dialog.contextControls = {dialog.playerSelect, dialog.contextStatus}
    dialog.reserveActions = {
        Action(dialog.csrSection, "Add unsuccessful SR", 150, service.AddMissedReserve),
        Action(dialog.csrSection, "Award Item", 104, service.AwardItem),
    }
    dialog.dateStatus = UI.CreateLabel(dialog.timelineSection, nil, "OVERLAY", "GameFontHighlightSmall")
    dialog.dateGroup = UI.CreateContainer(nil, dialog.timelineSection)
    dialog.dateLabel = UI.CreateLabel(dialog.dateGroup, nil, "OVERLAY", "GameFontHighlightSmall")
    dialog.dateLabel:SetText("Date:"); dialog.dateLabel:SetTextColor(unpack(UI.Theme.colors.goldText))
    dialog.dateGroup:SetHeight(26)
    dialog.timeActions = {
        Action(dialog.timelineSection, "+1 Day", 80, function(state) return service.AdvanceDays(state, 1) end),
        Action(dialog.timelineSection, "+7 Days", 80, function(state) return service.AdvanceDays(state, 7) end),
    }
    dialog.timelineControls = {dialog.dateGroup, dialog.timeActions[1], dialog.timeActions[2]}
    dialog.actions = {dialog.addPlayer, dialog.nextItem, dialog.reserveActions[1], dialog.reserveActions[2],
        dialog.timeActions[1], dialog.timeActions[2]}
    dialog.logBody = UI.CreateContainer(nil, dialog.logSection); dialog.logBody:EnableMouse(false)
    UI.SetProjectButtonOutline(dialog.logBody, true, nil, nil, nil, nil, nil, nil, true)
    dialog.logRows, dialog.logLines = {}, {}
    for index = 1, 5 do
        local row = UI.CreateContainer(nil, dialog.logBody); row:EnableMouse(false)
        UI.SetAlternatingRowColor(row, nil, index)
        row.date = UI.CreateLabel(row, nil, "OVERLAY", "GameFontHighlightSmall")
        row.date:SetTextColor(unpack(UI.Theme.colors.goldText))
        row.label = UI.CreateLabel(row, nil, "OVERLAY", "GameFontHighlightSmall")
        dialog.logRows[index], dialog.logLines[index] = row, row.label
    end
    dialog.reset = UI.CreateButton(dialog, nil, "Reset Test", 90, 26)
    dialog.exit = UI.CreateButton(dialog, nil, "Exit Test", 80, 26)
    UI.StyleActionButton(dialog.reset); UI.StyleActionButton(dialog.exit)
    dialog.exit:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -20, 8)
    dialog.reset:SetPoint("RIGHT", dialog.exit, "LEFT", -8, 0)
    local function ClosePanels() dialog.playerPanel:Hide(); dialog.rankPanel:Hide(); dialog.setupPlayerPanel:Hide() end
    local function Exit() ClosePanels(); dialog:Hide(); if onExit then onExit() end end
    dialog.close:SetScript("OnClick", Exit); dialog.exit:SetScript("OnClick", Exit)
    dialog.reset:SetScript("OnClick", function() service.Reset(dialog.state); dialog.actionError = nil; dialog:Refresh() end)
    dialog.grip = UI.CreateResizeGrip(dialog)
    dialog.resizeGrip = dialog.grip
    UI.AttachTooltip(dialog.grip, "Resize CSR Test Lab", "Drag to change the window size.")
    dialog.grip:SetScript("OnMouseDown", function() if not dialog.minimized then dialog:StartSizing("BOTTOMRIGHT") end end)
    dialog.grip:SetScript("OnMouseUp", function() dialog:StopMovingOrSizing(); dialog:Layout() end)
    dialog.grip:SetScript("OnHide", function() dialog:StopMovingOrSizing() end)
    local function LabelHeight(label, width)
        label:SetWidth(math.max(1, width)); label:SetHeight(0); label:SetJustifyH("LEFT")
        if label.SetWordWrap then label:SetWordWrap(true) end
        local height = math.max(16, UI.MeasureTextHeight(label, width))
        label:SetHeight(height); return height
    end
    local function Line(label, parent, width, top)
        label:ClearAllPoints(); label:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -top)
        return top + LabelHeight(label, width) + 6
    end
    local function TextWidth(label)
        local previous = label:GetWidth()
        label:SetWidth(0)
        local width = math.ceil(label:GetStringWidth()) + 2
        label:SetWidth(previous)
        return width
    end
    local function Inline(label, parent, x)
        label:ClearAllPoints(); label:SetPoint("LEFT", parent, "LEFT", x, 0)
        label:SetWidth(TextWidth(label)); label:SetHeight(16); label:SetJustifyH("LEFT")
    end
    local function LayoutContent(width)
        local y = Line(dialog.help, body, width, 0)
        if dialog.actionError then y = Line(dialog.error, body, width, y); dialog.error:Show() else dialog.error:Hide() end
        local function Begin(section)
            section:ClearAllPoints(); section:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y); section:SetWidth(width)
            return Line(section.title, section, width, 0)
        end
        local function Finish(section, height) section:SetHeight(height); y = y + height + 12 end
        local top = Begin(dialog.setupSection)
        dialog.setupPlayerGroup:ClearAllPoints(); dialog.setupPlayerGroup:SetPoint("TOPLEFT", dialog.setupSection, "TOPLEFT", 0, -top)
        dialog.setupPlayerGroup:SetWidth(width)
        Inline(dialog.setupPlayerLabel, dialog.setupPlayerGroup, 0)
        dialog.setupPlayerSelect:ClearAllPoints(); dialog.setupPlayerSelect:SetPoint("LEFT", dialog.setupPlayerLabel, "RIGHT", 4, 0)
        dialog.setupPlayerSelect:SetWidth(math.max(1, width - TextWidth(dialog.setupPlayerLabel) - 4)); UI.ReflowControlText(dialog.setupPlayerSelect)
        top = top + 34
        local rankWidth = math.min(width, TextWidth(dialog.rankLabel) + 154)
        dialog.rankGroup.bootyFlowWidth = rankWidth
        Inline(dialog.rankLabel, dialog.rankGroup, 0)
        dialog.rankSelect:ClearAllPoints(); dialog.rankSelect:SetPoint("LEFT", dialog.rankLabel, "RIGHT", 4, 0)
        dialog.rankSelect:SetWidth(math.max(1, rankWidth - TextWidth(dialog.rankLabel) - 4)); UI.ReflowControlText(dialog.rankSelect)
        local itemWidth = width - rankWidth - 8
        if itemWidth < 120 then itemWidth = width end
        dialog.itemGroup.bootyFlowWidth = itemWidth; dialog.itemGroup:SetHeight(26)
        Inline(dialog.itemCaption, dialog.itemGroup, 0)
        dialog.item:ClearAllPoints(); dialog.item:SetPoint("LEFT", dialog.itemCaption, "RIGHT", 4, 0)
        local nameWidth = math.max(1, itemWidth - dialog.itemCaption:GetWidth() - 4)
        dialog.item:SetWidth(nameWidth); dialog.item:SetHeight(16)
        if dialog.itemHit then dialog.itemHit:Fit(dialog.itemGroup.itemId, nameWidth) end
        top = UI.LayoutFlow(dialog.setupSection, dialog.setupItemControls, 0, top, width, 8) + 8
        Finish(dialog.setupSection, UI.LayoutFlow(dialog.setupSection, dialog.playerControls, 0, top, width, 8))
        top = Begin(dialog.csrSection)
        Inline(dialog.statusRankLabel, dialog.contextStatus, 0)
        local rankValueX = TextWidth(dialog.statusRankLabel) + 4
        Inline(dialog.status, dialog.contextStatus, rankValueX)
        local csrLabelX = rankValueX + TextWidth(dialog.status) + 12
        Inline(dialog.statusCsrLabel, dialog.contextStatus, csrLabelX)
        local csrValueX = csrLabelX + TextWidth(dialog.statusCsrLabel) + 4
        Inline(dialog.result, dialog.contextStatus, csrValueX)
        dialog.contextStatus.bootyFlowWidth = csrValueX + TextWidth(dialog.result)
        local playerWidth = math.min(260, math.max(math.min(160, width), width - dialog.contextStatus.bootyFlowWidth - 8))
        dialog.playerSelect.bootyFlowWidth = playerWidth
        dialog.playerSelect:SetWidth(playerWidth); UI.ReflowControlText(dialog.playerSelect)
        if dialog.playerSelect.label.SetWordWrap then dialog.playerSelect.label:SetWordWrap(false) end
        dialog.playerSelect:SetHeight(26); dialog.contextStatus:SetHeight(26)
        top = UI.LayoutFlow(dialog.csrSection, dialog.contextControls, 0, top, width, 8) + 8
        Finish(dialog.csrSection, UI.LayoutFlow(dialog.csrSection, dialog.reserveActions, 0, top, width, 8))
        top = Begin(dialog.timelineSection)
        Inline(dialog.dateLabel, dialog.dateGroup, 0)
        Inline(dialog.dateStatus, dialog.dateGroup, TextWidth(dialog.dateLabel) + 4)
        dialog.dateGroup.bootyFlowWidth = TextWidth(dialog.dateLabel) + 4 + TextWidth(dialog.dateStatus)
        Finish(dialog.timelineSection, UI.LayoutFlow(dialog.timelineSection, dialog.timelineControls, 0, top, width, 4))
        top = Begin(dialog.logSection)
        dialog.logBody:ClearAllPoints(); dialog.logBody:SetPoint("TOPLEFT", dialog.logSection, "TOPLEFT", 0, -top)
        dialog.logBody:SetWidth(width)
        local logTop = 4
        for index, row in ipairs(dialog.logRows) do
            if dialog.logLines[index]:GetText() ~= "" then
                row:ClearAllPoints(); row:SetPoint("TOPLEFT", dialog.logBody, "TOPLEFT", 4, -logTop); row:SetWidth(math.max(1, width - 8))
                local dateWidth = math.max(72, TextWidth(row.date))
                row.date:ClearAllPoints(); row.date:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -4); row.date:SetWidth(dateWidth); row.date:SetHeight(16)
                row.label:ClearAllPoints(); row.label:SetPoint("TOPLEFT", row, "TOPLEFT", 14 + dateWidth, -4)
                row:SetHeight(math.max(24, LabelHeight(row.label, width - 28 - dateWidth) + 8))
                row:Show(); logTop = logTop + row:GetHeight()
            else row:Hide() end
        end
        dialog.logBody:SetHeight(logTop + 4)
        Finish(dialog.logSection, top + dialog.logBody:GetHeight())
        return y - 12
    end
    local function LayoutChoices(width, height, context)
        local y = 4
        for _, choice in ipairs(context.choices) do
            if choice:IsShown() then
                choice:ClearAllPoints(); choice:SetPoint("TOPLEFT", context.canvas, "TOPLEFT", 4, -y)
                choice:SetWidth(math.max(1, width - 8))
                choice.label:ClearAllPoints(); choice.label:SetPoint("TOPLEFT", choice, "TOPLEFT", 6, -4)
                choice:SetHeight(math.max(22, LabelHeight(choice.label, width - 20) + 8))
                y = y + choice:GetHeight() + 2
            end
        end
        return y + 2
    end
    local playerLayout = {canvas = dialog.playerCanvas, choices = dialog.playerChoices}
    local setupPlayerLayout = {canvas = dialog.setupPlayerCanvas, choices = dialog.setupPlayerChoices}
    local function LayoutPopup(panel, toggle, context)
        panel:SetWidth(toggle:GetWidth())
        panel:SetHeight(math.min(202, math.max(34, LayoutChoices(panel:GetWidth(), nil, context))))
        UI.LayoutResponsiveCanvas(context.canvas, LayoutChoices, context)
    end
    function dialog:Layout()
        if self.minimized or self.changingWindowState or not self:IsVisible() then return end
        ClosePanels()
        self.host:ClearAllPoints(); self.host:SetPoint("TOPLEFT", self, "TOPLEFT", 16, -40)
        self.host:SetWidth(self:GetWidth()-32); self.host:SetHeight(self:GetHeight()-90)
        UI.LayoutResponsiveCanvas(body, LayoutContent)
        LayoutPopup(self.playerPanel, self.playerSelect, playerLayout)
        LayoutPopup(self.setupPlayerPanel, self.setupPlayerSelect, setupPlayerLayout)
    end
    dialog:SetScript("OnSizeChanged", function() dialog:Layout() end)
    function dialog:Refresh()
        if self.minimized or not self:IsVisible() then self.refreshPending = true; return end
        self.refreshPending = nil
        self.error:SetText(self.actionError or "")
        service.BuildSummary(self.state, self.summary)
        local selected, selectedItem, selectedCsr = self.state.currentPlayer, service.GetItemId(self.state), 0
        for _, player in ipairs(self.summary.players) do
            if player.name == selected and player.itemId == selectedItem then selectedCsr = player.csr end
        end
        self.rankSelect:RefreshChoiceValues()
        self.itemGroup.itemId = service.GetSetupItemId(self.state)
        if self.itemHit then self.itemHit.itemId = self.itemGroup.itemId end
        self.item:SetText(UI.GetItemLabel(self.itemGroup.itemId))
        self.setupPlayerSelect:SetText(self.state.setupPlayer or "New player")
        self.addPlayer:SetText(self.state.setupPlayer and "Update player" or "Add player")
        local setupPlayers = service.GetPlayers(self.state)
        for index = 1, table.getn(setupPlayers) + 1 do
            local choice = self.setupPlayerChoices[index]
            if not choice then
                choice = UI.CreateButton(self.setupPlayerCanvas, nil, "", 220, 22); UI.StyleDropdownChoice(choice)
                choice:SetScript("OnClick", function()
                    local accepted, reason = service.SelectSetupPlayer(dialog.state, this.playerName)
                    dialog.actionError = accepted == false and reason or nil; dialog.setupPlayerPanel:Hide(); dialog:Refresh()
                end)
                self.setupPlayerChoices[index] = choice
            end
            choice.playerName = setupPlayers[index - 1]
            choice:SetText(choice.playerName or "New player"); choice:Show()
        end
        for index = table.getn(setupPlayers) + 2, table.getn(self.setupPlayerChoices) do self.setupPlayerChoices[index]:Hide() end
        self.playerSelect:SetText(selected and (selected .. " - " .. UI.GetItemLabel(selectedItem)) or "Select player and item")
        local players = service.GetPlayerItems(self.state)
        for index, context in ipairs(players) do
            local choice = self.playerChoices[index]
            if not choice then
                choice = UI.CreateButton(self.playerCanvas, nil, "", 240, 22); UI.StyleDropdownChoice(choice)
                choice:SetScript("OnClick", function()
                    local accepted, reason = service.SelectPlayer(dialog.state, this.playerName, this.itemId)
                    dialog.actionError = accepted == false and reason or nil; dialog.playerPanel:Hide(); dialog:Refresh()
                end)
                self.playerChoices[index] = choice
            end
            choice.playerName, choice.itemId = context.name, context.itemId
            choice:SetText(context.name .. " - " .. UI.GetItemLabel(context.itemId)); choice:Show()
        end
        for index = table.getn(players) + 1, table.getn(self.playerChoices) do self.playerChoices[index]:Hide() end
        if selected then self.playerSelect:Enable() else self.playerSelect:Disable() end
        for _, button in ipairs(self.reserveActions) do if selected then button:Enable() else button:Disable() end end
        self.status:SetText(selected and self.state.ranks[selected] or "-"); self.result:SetText(tostring(selectedCsr))
        self.dateStatus:SetText(date("%d.%m.%Y", self.state.now))
        for index, line in ipairs(self.logLines) do
            line:SetText(self.state.log[index] or "")
            local stamp = self.state.logTimes[index]
            self.logRows[index].date:SetText(stamp and date("%d.%m.%Y", stamp) or "")
        end
        self:Layout()
        if onChanged then onChanged() end
    end
    function dialog:SetMinimized(minimized)
        minimized = minimized and true or false
        if self.minimized == minimized then return end
        ClosePanels(); self:StopMovingOrSizing(); self.changingWindowState = true
        local left, top = self.GetLeft and self:GetLeft(), self.GetTop and self:GetTop()
        if left and top then
            self:ClearAllPoints(); self:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
        end
        self.minimized = minimized
        if minimized then
            self.expandedWidth, self.expandedHeight = self:GetWidth(), self:GetHeight()
            self.host:Hide(); body.layoutViewport:Hide(); self.reset:Hide(); self.exit:Hide(); self.grip:Hide()
            self:SetResizable(false); self:SetMinResize(320, UI.Window.MinimizedHeight)
            self:SetHeight(UI.Window.MinimizedHeight); UI.SetWindowButtonAction(self.minimize, "maximize")
        else
            self:SetMinResize(320, 280); self:SetMaxResize(850, 700); self:SetResizable(true)
            self:SetWidth(self.expandedWidth or 560); self:SetHeight(self.expandedHeight or 620)
            self.host:Show(); body.layoutViewport:Show(); self.reset:Show(); self.exit:Show(); self.grip:Show()
            UI.SetWindowButtonAction(self.minimize, "minimize")
        end
        self.changingWindowState = nil
        if not minimized then self:Refresh() end
    end
    dialog.minimize:SetScript("OnClick", function() dialog:SetMinimized(not dialog.minimized) end)
    function dialog:Open()
        self:Show()
        if self.minimized then self:SetMinimized(false) else self:Refresh() end
    end
    function dialog:Toggle()
        if self:IsShown() then Exit() else self:Open() end
    end
    dialog:SetScript("OnHide", function() ClosePanels(); dialog:StopMovingOrSizing(); GameTooltip:Hide() end)
    dialog:Hide()
    if UI.WindowStack then UI.WindowStack.Register(dialog, {owner = owner}) end
    return dialog
end
