local Raider = BootyRaider
local UI = Raider.UI.ComponentsAPI

local function ItemLabel(reference, name)
    if type(reference) == "number" then return UI.GetItemLabel(reference) end
    return name or reference or "Unknown item"
end

local function ItemTooltip()
    if this.itemId then UI.ShowItemTooltip(this)
    elseif this.itemName then UI.AnchorTooltip(this); GameTooltip:SetText(this.itemName); GameTooltip:Show() end
end

local function FitItemHit(hit, label)
    hit:ClearAllPoints(); hit:SetPoint("LEFT", label, "LEFT", 0, 0)
    hit:SetWidth(math.max(1, math.min(label:GetWidth(), math.ceil(label:GetStringWidth()))))
    hit:SetHeight(math.max(1, math.min(24, math.ceil(label:GetStringHeight()))))
end

local CSR = Raider.Modules.CSR

local function PairKey(player)
    return string.lower(player.name or "") .. ":" .. tostring(player.itemId or "")
end

local function ClearArray(values)
    for index = table.getn(values), 1, -1 do table.remove(values, index) end
end

local reportHeaderColor, reportSectionColor = {1, 1, 1}, {0.015, 0.015, 0.015}
local function ReportFont(label)
    local font, _, flags = label:GetFont()
    label:SetFont(font, 10 + (UI.GetTextSizeDelta(label:GetParent()) or 0), flags)
end

local function StyleReportRow(row, index, accordion, header)
    if accordion then UI.SetRowColor(row, reportSectionColor, 1)
    elseif header then UI.SetRowColor(row, reportHeaderColor, 0)
    else UI.SetAlternatingRowColor(row, nil, index) end
    UI.SetProjectButtonOutline(row, accordion, nil, nil, nil, nil, nil, nil, true)
    row.bootyTableRowHover:Hide(); row.bootyTableRowSelection:Hide()
    row.bootyTableRowSelected = false; row.bootyTableRowHovered = nil
    row:EnableMouse(not header)
end

function CSR.CreateScreen(host, getEntries, getRules, getRosterData, openRaidStatistics, options, createTestLab)
    options = options or {}
    local page = UI.CreateResponsiveCanvas(host, "BootyRaiderCSRPage")
    local updateArtwork = options.createArtwork and options.createArtwork(page)
    local controller = { page = page, rows = {}, detailRows = {}, detailLines = {}, viewButtons = {},
        summary = { players = {} }, selectedRaids = {}, expanded = {}, sortStates = {},
        nodes = {}, pairs = {}, groups = {}, layoutRows = {}, groupMode = "default", showArchived = true,
        showAwarded = true, visibility = {} }
    page.csrController = controller; host.csrController = controller
    local raidNames = Raider.Services.RaidStatistics.GetRaidNames()
    for _, name in ipairs(raidNames) do controller.selectedRaids[name] = true end
    controller.testLab = createTestLab(page, function() controller.testMode = true; controller:Refresh() end,
        function() controller.testMode = false; controller:Refresh() end)
    controller.title = UI.CreateHeading(page, "CSR", 1, "gold", "csr")
    controller.notice = UI.CreateLabel(page, nil, "OVERLAY", "GameFontHighlightSmall")
    controller.notice:SetJustifyH("LEFT")
    if controller.notice.SetWordWrap then controller.notice:SetWordWrap(true) end
    controller.notice:Hide()
    controller.testButton = UI.CreateButton(page, nil, "CSR Test Lab", 96, 26)
    UI.StyleActionButton(controller.testButton)
    controller.testButton:SetScript("OnClick", function() controller.testLab:Toggle() end)
    local log,logJob,logResult,logError
    local function RefreshLog()
        if not log or not log:IsVisible() or logJob and logJob:IsCurrent() then return end
        local service=Raider.Services.CSRLog
        logJob,logError=service.Begin(options.getCSRLogDatabase())
        if not logJob then log:Refresh();return end
        log.frame:SetScript("OnUpdate",function()
            local done,result,reason=logJob:Step(96)
            if not done then return end
            log.frame:SetScript("OnUpdate",nil)
            if reason=="source-changed" then RefreshLog();return end
            if result then service.Prepare(result) end
            logResult,logError=result,reason
            log:Refresh()
        end)
    end
    if options.getCSRRules and CSR.CreateRules then
        controller.rules=CSR.CreateRules(page,options)
        controller.rulesButton=UI.CreateButton(page,nil,"CSR Rules",78,26)
        UI.StyleActionButton(controller.rulesButton)
        controller.rulesButton:SetScript("OnClick",function() controller.rules:Toggle() end)
    end
    if options.getCSRLogDatabase then
        controller.logButton=UI.CreateButton(page,nil,"CSR Log",70,26)
        UI.StyleActionButton(controller.logButton)
        controller.logButton:SetScript("OnClick",function()
            if not log then
                log=Raider.Modules.RaidLog.Create(page,"CSR Log")
                controller.log=log
                local hide=log.frame:GetScript("OnHide")
                log.frame:SetScript("OnHide",function()
                    log.frame:SetScript("OnUpdate",nil)
                    logJob,logResult,logError=nil,nil,nil
                    if hide then hide() end
                end)
            end
            if log:IsVisible() then log:Close();return end
            log:Open("csr",function(_,offset,limit)
                if logError then return {},0,tostring(logError) end
                return Raider.Services.CSRLog.Page(logResult,offset,limit)
            end)
            RefreshLog()
        end)
    end
    controller.raidFilter = UI.CreateDropdownButton(page, nil, "Raid", 87)
    controller.raidFilter.bootyFlowWidth = 87; controller.raidFilter:SetHeight(26)
    controller.raidPanel = UI.CreateDropdownPanel(page, controller.raidFilter, 190, 178, 20)
    controller.raidDismiss = controller.raidPanel.dismiss
    controller.raidFilter:SetScript("OnClick", function()
        if controller.raidPanel:IsVisible() then controller.raidPanel:Hide() else controller.raidPanel:Show() end
    end)
    UI.FilterPanel.Refresh(controller.raidPanel, raidNames, controller.selectedRaids, function() controller:Refresh() end, true, true)
    controller.raidChecks = controller.raidPanel.options
    controller.searchGroup = UI.CreateContainer(nil, page)
    controller.searchGroup:SetWidth(108); controller.searchGroup:SetHeight(26); controller.searchGroup.bootyFlowWidth = 108
    controller.search = UI.CreateFramedEditBox(controller.searchGroup, nil, 108)
    controller.search:SetPoint("LEFT", controller.searchGroup, "LEFT", 0, 0); controller.search:SetHeight(26)
    controller.search:SetAutoFocus(false)
    controller.search:SetScript("OnEscapePressed", function() this:ClearFocus() end)
    controller.search:SetScript("OnEnterPressed", function() this:ClearFocus() end)
    controller.search:SetScript("OnTextChanged", function() controller:Refresh() end)
    UI.AttachPlaceholder(controller.search, "Search...")
    controller.groupBox = UI.CreateContainer(nil, page)
    controller.groupBox:SetWidth(128); controller.groupBox:SetHeight(26)
    local groupLabel
    groupLabel, controller.groupBy = UI.CreateChoiceField({ parent = controller.groupBox, label = "Group By", x = 0, y = 0,
        buttonOffset = 48, width = 80, height = 76, firstY = -5, step = 22, initialText = "Default", font = "GameFontHighlightSmall",
        choices = {{ value = "default", text = "Default" }, { value = "player", text = "Player" }, { value = "item", text = "Item" }},
        getValue = function() return controller.groupMode end,
        onSelect = function(value) controller:SetGroupBy(value) end })
    groupLabel:ClearAllPoints(); groupLabel:SetPoint("LEFT", controller.groupBox, "LEFT", 0, 0)
    groupLabel:SetJustifyV("MIDDLE"); groupLabel:SetHeight(26); controller.groupLabel = groupLabel
    controller.groupBy:SetHeight(26)
    local function HistoryFilter(text, field)
        local group = UI.CreateContainer(nil, page)
        group:SetWidth(156); group:SetHeight(26); group.bootyFlowWidth = 156
        local check = UI.CreateCheckButton(nil, group, "UICheckButtonTemplate")
        check:SetPoint("LEFT", group, "LEFT", 0, 0)
        check:SetWidth(18); check:SetHeight(18); check:SetChecked(controller[field])
        check.label = UI.CreateLabel(group, nil, "OVERLAY", "GameFontHighlightSmall")
        check.label:SetPoint("LEFT", check, "RIGHT", 0, 0); check.label:SetText(text)
        check.label:SetJustifyH("LEFT"); check.label:SetJustifyV("MIDDLE")
        if check.label.SetWordWrap then check.label:SetWordWrap(false) end
        check:SetScript("OnClick", function()
            controller[field] = this:GetChecked() and true or false; controller:Refresh()
        end)
        check.labelHit = UI.CreateControl(nil, group)
        check.labelHit:SetPoint("LEFT", check, "RIGHT", 0, 0); check.labelHit:SetHeight(26)
        check.labelHit:SetScript("OnClick", function()
            check:SetChecked(not check:GetChecked())
            controller[field] = check:GetChecked() and true or false; controller:Refresh()
        end)
        return group, check
    end
    controller.archivedGroup, controller.archivedCheck = HistoryFilter("Show archived CSR", "showArchived")
    controller.awardedGroup, controller.awardedCheck = HistoryFilter("Show awarded CSR", "showAwarded")
    controller.filterControls = { controller.raidFilter, controller.searchGroup, controller.groupBox, controller.archivedGroup, controller.awardedGroup }
    local filterSettings = { "csrShowRaidFilter", "csrShowSearchFilter", "csrShowGroupFilter", "csrShowArchivedFilter", "csrShowAwardedFilter" }
    controller.flow = {}
    local divider = UI.CreateContainer(nil, host)
    UI.RegisterSkinnedSurface(divider, "content", nil, {0, 0, 0, 0}, {0.68, 0.54, 0.27, 1})
    UI.JoinSurfaceEdges(divider, true, false); divider:SetHeight(4)
    controller.filterDivider = divider
    controller.headers = {}
    local function OnSort() controller:Sort(this.tableKey, this.sortKey) end
    for index, text in ipairs({ "Player name", "Item", "CSR" }) do
        local header = UI.Table.CreateHeader(page, nil, text, 0, 0, 100, nil, false)
        header.tableKey = "root"; header:SetScript("OnClick", OnSort); controller.headers[index] = header
    end
    controller.playerHeader, controller.itemsHeader, controller.csrHeader = unpack(controller.headers)
    controller.scroll = UI.CreateScrollFrame("BootyRaiderCSRScroll", page, "UIPanelScrollFrameTemplate")
    UI.RegisterSkinnedScrollBar(getglobal("BootyRaiderCSRScrollScrollBar"))
    controller.canvas = UI.CreateContainer(nil, controller.scroll); controller.scroll:SetScrollChild(controller.canvas)
    controller.measure = UI.CreateLabel(page, nil, "ARTWORK", "GameFontHighlightSmall"); controller.measure:SetAlpha(0)
    if controller.measure.SetWordWrap then controller.measure:SetWordWrap(true) end
    controller.empty = UI.CreateLabel(page, nil, "OVERLAY", "GameFontDisableSmall")
    controller.empty:SetText("No matching Soft Reserves.")
    controller.sourceColumns = {
        { field = "no", text = "#", desiredWidth = 30, minimumWidth = 22, fraction = 0.04 },
        { field = "raid", text = "Raid", desiredWidth = 284, minimumWidth = 45, fraction = 0.55 },
        { field = "date", text = "Date", desiredWidth = 100, minimumWidth = 65, fraction = 0.15 },
        { field = "expires", text = "Expires in", desiredWidth = 88, minimumWidth = 54, fraction = 0.12 },
        { field = "status", text = "Status", desiredWidth = 94, minimumWidth = 60, fraction = 0.14 },
    }
    local function SourceLabel(source)
        return tostring(source.id or "-") .. " | " .. tostring(source.raidName or "Other")
    end
    local function ItemText(player)
        local count = (tonumber(player.items) or 0) + (tonumber(player.archivedItems) or 0)
        return ItemLabel(player.itemId, player.itemName) .. (count > 1 and (" x " .. count) or "")
    end
    local function KeyValue(node, field)
        local player = node.player
        if field == "csr" then return player and player.csr or node.csr end
        if field == "count" then return table.getn(node.children or {}) end
        if field == "item" then
            local itemId = player and player.itemId or node.itemId
            local itemName = type(itemId) == "number" and GetItemInfo(itemId) or itemId
            return string.lower(itemName or ("Item " .. tostring(itemId)))
        end
        return string.lower(player and player.name or node.name or "")
    end
    local function SortNodes(values, state, defaultField)
        local field, descending = state and state.field or defaultField or "name", state and state.descending
        table.sort(values, function(a, b)
            local left, right = KeyValue(a, field), KeyValue(b, field)
            if left == right then return a.key < b.key end
            if descending then return left > right end
            return left < right
        end)
    end
    local function SourceValue(source, field)
        if field == "raid" then return source.sortRaid end
        if field == "date" then return tonumber(source.raid.savedAt) or 0 end
        if field == "expires" then return tonumber(source.raid.expiresAt) or 0 end
        if field == "status" then return source.raid.status or "ACTIVE" end
        return source.no
    end
    function controller:Sort(tableKey, field)
        local state = self.sortStates[tableKey]
        if state and state.field == field then state.descending = not state.descending
        else self.sortStates[tableKey] = { field = field, descending = false } end
        self:SortNodes(); self:RefreshLayout()
    end
    function controller:SortNodes()
        SortNodes(self.nodes, self.sortStates["root:" .. self.groupMode], self.groupMode == "item" and "item" or "name")
        for _, group in pairs(self.groups) do SortNodes(group.children, self.sortStates[group.key], self.groupMode == "player" and "item" or "name") end
        for _, node in ipairs(self.pairs) do
            local state = self.sortStates[node.key]
            table.sort(node.sources, function(a, b)
                local field = state and state.field or "no"
                local left, right = SourceValue(a, field), SourceValue(b, field)
                if left == right then return a.no < b.no end
                if state and state.descending then return left > right end
                return left < right
            end)
        end
    end
    function controller:BuildNodes()
        ClearArray(self.nodes); ClearArray(self.pairs)
        for key in pairs(self.groups) do self.groups[key] = nil end
        for _, player in ipairs(self.summary.players) do
            local node = { kind = "pair", key = PairKey(player), player = player, sources = {} }
            for index, raid in ipairs(player.raids or {}) do
                local raidText = SourceLabel(raid)
                local expires = "-"
                if raid.status ~= "AWARDED" then
                    local days = math.max(0, math.ceil(((tonumber(raid.expiresAt) or 0) - (self.summary.now or time())) / 86400))
                    expires = tostring(days) .. "d"
                end
                node.sources[index] = { no = index, raid = raid, sortRaid = string.lower(raidText),
                    texts = { tostring(index), raidText, date("%Y-%m-%d", tonumber(raid.savedAt) or 0), expires, (raid.status or "ACTIVE") .. (raid.provisional and " *" or "") } }
            end
            table.insert(self.pairs, node)
            if self.groupMode == "default" then table.insert(self.nodes, node)
            else
                local key = self.groupMode .. ":" .. (self.groupMode == "player" and string.lower(player.name or "") or tostring(player.itemId))
                local group = self.groups[key]
                if not group then
                    group = { kind = "group", key = key, name = player.name, class = player.class, itemId = player.itemId, itemName = player.itemName, children = {}, csr = 0 }
                    self.groups[key] = group; table.insert(self.nodes, group)
                end
                group.csr = group.csr + player.csr; group.provisional = group.provisional or player.provisional; table.insert(group.children, node)
            end
        end
        self:SortNodes()
    end
    function controller:SetGroupBy(value)
        if value ~= "default" and value ~= "player" and value ~= "item" then return end
        self.groupMode = value; self.expandedKey = nil
        self:BuildNodes(); self:RefreshLayout()
    end
    function controller:IsExpanded(node)
        if self.groupMode == "default" then return self.expandedKey == node.key end
        return self.expanded[node.key] and true or false
    end
    function controller:Toggle(node)
        if self.groupMode == "default" then self.expandedKey = self.expandedKey ~= node.key and node.key or nil
        else self.expanded[node.key] = not self.expanded[node.key] end
        self:RefreshLayout()
    end
    local function OnRowClick() if this.node then controller:Toggle(this.node) end end
    function controller:AcquireRow(index)
        if self.rows[index] then return self.rows[index] end
        local row = UI.CreateControl(nil, self.canvas)
        -- Only the fixed-height family heading owns its fill/outline. The
        -- transparent wrapper can grow around independently styled children.
        row.heading = UI.CreateControl(nil, row)
        row.heading:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0); row.heading:SetHeight(24)
        UI.StyleSelectableTableRow(row.heading, false, false)
        row.heading.ownerRow = row
        row.heading:SetScript("OnClick", function() if this.ownerRow.node then controller:Toggle(this.ownerRow.node) end end)
        row.name = UI.CreateLabel(row.heading, nil, "OVERLAY", "GameFontHighlightSmall")
        row.label = UI.CreateLabel(row.heading, nil, "OVERLAY", "GameFontHighlightSmall")
        row.csr = UI.CreateLabel(row.heading, nil, "OVERLAY", "GameFontHighlightSmall")
        row.toggle = UI.CreateLabel(row.heading, nil, "OVERLAY", "GameFontHighlightSmall")
        for _, label in ipairs({row.name, row.label, row.csr, row.toggle}) do ReportFont(label) end
        row.classIcon = UI.CreateClassIcon(row.heading, 16)
        row.iconRegion = UI.CreateTexture(row.heading, nil, "ARTWORK"); row.iconRegion:SetWidth(19); row.iconRegion:SetHeight(19)
        row.itemHit = UI.CreateControl(nil, row.heading); row.itemHit.ownerRow = row
        row.itemHit:SetScript("OnEnter", ItemTooltip)
        row.itemHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row.itemHit:SetScript("OnClick", function() if this.ownerRow.node then controller:Toggle(this.ownerRow.node) end end)
        row:SetScript("OnClick", OnRowClick); self.rows[index] = row
        return row
    end
    function controller:AcquireDetail(index, owner)
        local row = self.detailRows[index]
        if row then row:SetParent(owner); return row end
        row = UI.CreateControl(nil, owner); row.labels = {}; row.headers = {}; row.visibleHeaders = {}
        UI.StyleSelectableTableRow(row, false, false)
        for cell = 1, 5 do
            row.labels[cell] = UI.CreateLabel(row, nil, "OVERLAY", "GameFontHighlightSmall")
            ReportFont(row.labels[cell])
            local header = UI.Table.CreateHeader(row, nil, "", 0, 0, 20, nil, false)
            header:SetScript("OnClick", OnSort); row.headers[cell] = header
        end
        row.toggle = UI.CreateLabel(row, nil, "OVERLAY", "GameFontHighlightSmall"); ReportFont(row.toggle)
        row.classIcon = UI.CreateClassIcon(row, 16)
        row.iconRegion = UI.CreateTexture(row, nil, "ARTWORK"); row.iconRegion:SetWidth(19); row.iconRegion:SetHeight(19)
        row.itemHit = UI.CreateControl(nil, row); row.itemHit.ownerRow = row
        row.itemHit:SetScript("OnEnter", ItemTooltip)
        row.itemHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row.itemHit:SetScript("OnClick", function() if this.ownerRow.node then controller:Toggle(this.ownerRow.node) end end)
        row.view = UI.CreateIconButton(row, nil, "Interface\\AddOns\\BootyLib\\Assets\\Skins\\Classic\\Icons\\view.tga", 16, 2, UI.Theme.colors.goldIcon)
        UI.AttachTooltip(row.view, "View raid", function()
            return controller.testMode and "Simulated contributions have no saved raid to open." or "Open this saved raid in Raid Statistics."
        end)
        row.archive = UI.CreateIconButton(row, nil, "Interface\\AddOns\\BootyLib\\Assets\\Skins\\Classic\\Icons\\archive.tga", 16, 2, UI.Theme.colors.goldIcon)
        row.archive.ownerRow = row
        UI.AttachTooltip(row.archive, "Archive CSR", "Archive this raid contribution without deleting its history.")
        row.activate = UI.CreateIconButton(row, nil, "Interface\\AddOns\\BootyLib\\Assets\\Skins\\Classic\\Icons\\enable.tga", 16, 2, UI.Theme.colors.goldIcon)
        row.activate.ownerRow = row
        UI.AttachTooltip(row.activate, "Activate CSR", "Restore this contribution while its original 60-day validity remains.")
        local function ChangeArchive()
            local source = this.ownerRow.source
            if not source then return end
            local accepted, reason
            if controller.testMode then
                accepted, reason = Raider.Services.CSRTest.SetSourceArchived(controller.testLab.state, source.id,
                    source.playerName, source.itemId, this == this.ownerRow.archive)
            else
                if not options.canManageHistory or not options.canManageHistory() or not options.setSourceArchived then return end
                accepted, reason = options.setSourceArchived(source.id, source.playerName, source.itemId, this == this.ownerRow.archive, controller.selectedRaids)
            end
            if not accepted and reason then controller.actionError = reason else controller.actionError = nil end
            controller:Refresh()
        end
        row.archive:SetScript("OnClick", ChangeArchive); row.activate:SetScript("OnClick", ChangeArchive)
        row.view:SetScript("OnClick", function() if not controller.testMode and openRaidStatistics and this.raidId then openRaidStatistics(this.raidId) end end)
        row.raidHit = UI.CreateControl(nil, row)
        UI.AttachTooltip(row.raidHit, "Raid contribution", function() return row.source and SourceLabel(row.source) or "" end)
        row:SetScript("OnClick", OnRowClick)
        self.detailRows[index] = row; self.detailLines[index] = row.labels[1]; self.viewButtons[index] = row.view
        return row
    end
    local function SetSourceWidths(width)
        local actionsWidth = (controller.canManageHistory or controller.testMode) and 52 or 32
        local available = math.max(5, math.min(596, width - actionsWidth))
        UI.Table.AllocateColumnWidths(controller.sourceColumns, available)
        return available
    end
    local function AppendDetail(entry, kind, node, source, indent, height)
        entry.count = entry.count + 1
        local detail = entry.details[entry.count]
        if not detail then detail = {}; entry.details[entry.count] = detail end
        detail.kind, detail.node, detail.source, detail.indent = kind, node, source, indent
        detail.y, detail.height = entry.height, height
        entry.height = entry.height + height
    end
    local function AppendSources(entry, node, width, indent)
        AppendDetail(entry, "sourceHeader", node, nil, indent, 26)
        SetSourceWidths(math.max(1, width - indent))
        for index, source in ipairs(node.sources) do
            AppendDetail(entry, "source", node, source, indent, 22)
            entry.details[entry.count].stripe = index
        end
    end
    local function MeasureRows(width, self)
        local total = 0
        ReportFont(self.measure)
        for index, node in ipairs(self.nodes) do
            local entry = self.layoutRows[index]
            if not entry then entry = { details = {} }; self.layoutRows[index] = entry end
            entry.y, entry.node, entry.count, entry.height = total, node, 0, 26
            if self:IsExpanded(node) then
                if node.kind == "pair" then AppendSources(entry, node, width, 16)
                else
                    for _, child in ipairs(node.children) do
                        AppendDetail(entry, "pair", child, nil, 16, 26)
                        if self:IsExpanded(child) then AppendSources(entry, child, width, 32) end
                    end
                end
                if entry.count > 0 and index < table.getn(self.nodes) then entry.height = entry.height + 8 end
            end
            total = total + entry.height
        end
        for index = table.getn(self.layoutRows), table.getn(self.nodes) + 1, -1 do self.layoutRows[index] = nil end
        return total
    end
    local function PanelWidth(frame)
        if frame.bootyWidthOwner and frame.bootyWidthInset then return UI.GetFrameSpan(frame.bootyWidthOwner) - frame.bootyWidthInset end
        return UI.GetFrameSpan(frame)
    end
    local function LayoutDivider(divider, top)
        local panel = host.bootyContentPanel or host
        local width, hostWidth = PanelWidth(panel), PanelWidth(host)
        local pageLeft, panelLeft = page.GetLeft and page:GetLeft(), panel.GetLeft and panel:GetLeft()
        local inset = pageLeft and panelLeft and (pageLeft - panelLeft) or (width - hostWidth) / 2
        divider:ClearAllPoints(); divider:SetPoint("TOPLEFT", page, "TOPLEFT", -inset, -top)
        divider:SetWidth(width)
        UI.JoinSurfaceEdges(divider, true, false, panel.bootyBorderOutsetLeft, panel.bootyBorderOutsetRight)
    end
    function controller:SyncFilterDivider()
        local viewport = page.layoutViewport
        local offset = viewport:GetVerticalScroll()
        local bottom = offset + viewport:GetHeight()
        local top = self.filterBottom
        if host:IsShown() and page:IsShown() and top and top >= offset and top + 4 <= bottom then self.filterDivider:Show() else self.filterDivider:Hide() end
    end
    local function LayoutContent(width, height, self)
        local available = math.max(80, width - 16)
        self.title:ClearAllPoints(); self.title:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -8)
        UI.FitButtonLabel(self.title, available)
        local settings=BootyRaiderDB or {}
        local hideTitle=settings.csrHideSectionHeader
        if hideTitle==nil then hideTitle=host.bootyHideSectionHeaderByDefault end
        if hideTitle then self.title:Hide() else self.title:Show() end
        local font, size, flags = self.archivedCheck.label:GetFont()
        self.groupLabel:SetFont(font, size, flags); self.groupLabel:SetWidth(0)
        self.groupLabelWidth = math.ceil(self.groupLabel:GetStringWidth())
        self.groupBox.bootyFlowWidth = self.groupLabelWidth + 4 + 80
        self.groupBy:ClearAllPoints(); self.groupBy:SetPoint("LEFT", self.groupBox, "LEFT", self.groupLabelWidth + 4, 0)
        self.groupBy:SetWidth(80)
        self.archivedCheck.label:SetWidth(0); self.awardedCheck.label:SetWidth(0)
        self.archivedGroup.bootyFlowWidth = 18 + math.ceil(self.archivedCheck.label:GetStringWidth()) + 2
        self.awardedGroup.bootyFlowWidth = 18 + math.ceil(self.awardedCheck.label:GetStringWidth()) + 2
        for index=table.getn(self.flow),1,-1 do table.remove(self.flow,index) end
        for index,control in ipairs(self.filterControls) do
            if settings[filterSettings[index]]~=false then control:Show();table.insert(self.flow,control) else control:Hide() end
        end
        if not self.raidFilter:IsShown() then self.raidPanel:Hide() end
        if not self.groupBox:IsShown() then self.groupBy.panel:Hide() end
        if not self.searchGroup:IsShown() then self.search:ClearFocus() end
        local padding = 8
        self.filterTop = hideTitle and -(host.bootyContentTopInset or 0) or 34
        local buttonTop = self.filterTop + padding
        local bottom = UI.LayoutFlow(page, self.flow, padding, buttonTop, available, padding)
        local last = self.flow[table.getn(self.flow)]
        if last then
            local _, _, _, lastLeft, lastY = last:GetPoint()
            local used = lastLeft - padding + last:GetWidth()
            local toolsWidth=self.testButton:GetWidth()+(self.rulesButton and self.rulesButton:GetWidth()+6 or 0)
                +(self.logButton and self.logButton:GetWidth()+6 or 0)
            if used + padding + toolsWidth <= available then
                buttonTop = -lastY + (bottom + lastY - self.testButton:GetHeight()) / 2
            else
                buttonTop = bottom + padding
            end
        end
        self.testButton:ClearAllPoints(); self.testButton:SetPoint("TOPRIGHT", page, "TOPRIGHT", -padding, -buttonTop)
        if self.rulesButton then self.rulesButton:SetPoint("RIGHT",self.testButton,"LEFT",-6,0) end
        if self.logButton then self.logButton:SetPoint("RIGHT",self.rulesButton or self.testButton,"LEFT",-6,0) end
        self.filterBottom = math.max(bottom, buttonTop + self.testButton:GetHeight()) + padding
        LayoutDivider(self.filterDivider, self.filterBottom)
        local top = self.filterBottom + 12
        if self.notice:IsShown() then
            self.notice:SetWidth(available); self.notice:SetHeight(0)
            local noticeHeight = UI.MeasureTextHeight(self.notice, available, true)
            self.notice:ClearAllPoints(); self.notice:SetPoint("TOPLEFT", page, "TOPLEFT", padding, -top)
            self.notice:SetHeight(noticeHeight)
            top = top + noticeHeight + padding
        end
        self.search:SetWidth(math.max(24, self.searchGroup:GetWidth()))
        self.archivedCheck.label:SetWidth(math.max(1, self.archivedGroup:GetWidth() - 18))
        self.archivedCheck.labelHit:SetWidth(math.max(1, self.archivedGroup:GetWidth() - 18))
        self.awardedCheck.label:SetWidth(math.max(1, self.awardedGroup:GetWidth() - 18))
        self.awardedCheck.labelHit:SetWidth(math.max(1, self.awardedGroup:GetWidth() - 18))
        self.headerTop, self.bodyTop = top, top + 24
        self.bodyHeight, self.bodyWidth = math.max(48, height - self.bodyTop - 8), available
        return self.bodyTop + self.bodyHeight + 8
    end
    local function RefreshBackground()
        if updateArtwork and controller.filterBottom then
            updateArtwork(nil, nil, controller.filterBottom + 4)
        end
    end
    function controller:Layout()
        UI.LayoutResponsiveCanvas(page, LayoutContent, self)
        self:SyncFilterDivider()
        RefreshBackground()
    end
    local previousPageScroll = page.layoutViewport:GetScript("OnVerticalScroll")
    page.layoutViewport:SetScript("OnVerticalScroll", function()
        if previousPageScroll then previousPageScroll() end
        controller:SyncFilterDivider()
    end)
    local function CloseCSRDialogs()
        if controller.rules and controller.rules:IsShown() then controller.rules:Hide() end
        if log and log:IsVisible() then log:Close() end
    end
    page:SetScript("OnHide",function()
        controller.filterDivider:Hide()
        CloseCSRDialogs()
    end)
    local function HeaderCells(row, fields, widths, tableKey)
        local x = 8
        for index, field in ipairs(fields) do
            local header = row.headers[index]
            header:ClearAllPoints(); header:SetPoint("TOPLEFT", row, "TOPLEFT", x, 0)
            header:SetWidth(widths[index]); header:SetHeight(22)
            header.tableKey, header.sortKey = tableKey, field.field
            header.label:SetText(field.text); header:Show(); x = x + widths[index]
            header.label:SetTextColor(unpack(UI.Theme.colors.goldText))
            row.visibleHeaders[index] = header
        end
        for index = table.getn(row.visibleHeaders), table.getn(fields) + 1, -1 do row.visibleHeaders[index] = nil end
        UI.Table.FitHeaders(row.visibleHeaders, 10 + (UI.GetTextSizeDelta(row) or 0))
    end
    local function ItemIcon(row, itemId, x)
        local owner = row.heading or row
        row.itemId = itemId; row.iconRegion:ClearAllPoints(); row.iconRegion:SetPoint("TOPLEFT", owner, "TOPLEFT", x, -2)
        row.itemHit.itemId, row.itemHit.iconRegion = tonumber(itemId), row.iconRegion
        row.itemHit.itemName = type(itemId) == "string" and itemId or nil
        UI.SetTextureSource(row.iconRegion, tonumber(itemId) and BootyLib.Core.Compatibility.ItemIcon(itemId) or "Interface\\Icons\\INV_Misc_QuestionMark")
        row.iconRegion:Show(); row.itemHit:Show()
    end
    local function PlayerColor(label, class)
        local settings = BootyRaiderDB or {}
        local key = string.upper(tostring(class or ""))
        local color = settings.csrUseClassColors ~= false and ((RAID_CLASS_COLORS and RAID_CLASS_COLORS[key]) or UI.Theme.classColors[key])
        if color then label:SetTextColor(color.r, color.g, color.b)
        else label:SetTextColor(unpack(UI.Theme.colors.goldText)) end
    end
    local function AccordionLead(row, node, itemMode, x)
        local owner = row.heading or row
        UI.Table.Cell(row.toggle, owner, x, 10, 24, controller:IsExpanded(node) and "-" or "+")
        row.toggle:SetTextColor(unpack(UI.Theme.colors.goldText)); row.toggle:Show()
        local nextX = x + 14
        if itemMode then ItemIcon(row, node.player and node.player.itemId or node.itemId, nextX); nextX = nextX + 24
        else
            local settings = BootyRaiderDB or {}
            local class = node.player and node.player.class or node.class
            if settings.csrShowClassIcon ~= false and UI.SetClassIcon(row.classIcon, class) then
                row.classIcon:ClearAllPoints(); row.classIcon:SetPoint("LEFT", owner, "LEFT", nextX, 0)
                nextX = nextX + 20
            end
        end
        return nextX
    end
    local function RenderDetail(row, detail, width)
        row.node, row.source, row.kind, row.itemId = nil, detail.source and detail.source.raid, detail.kind, nil
        for index = 1, 5 do ReportFont(row.labels[index]); row.labels[index]:Hide(); row.headers[index]:Hide() end
        row.view:Hide(); row.archive:Hide(); row.activate:Hide(); row.raidHit:Hide(); row.iconRegion:Hide(); row.classIcon:Hide(); row.itemHit:Hide(); row.toggle:Hide()
        if detail.kind == "source" or detail.kind == "sourceHeader" then
            local columnsWidth = SetSourceWidths(width)
            local x = 8
            if detail.kind == "sourceHeader" then
                local widths = {}
                for index, column in ipairs(controller.sourceColumns) do widths[index] = column.width end
                HeaderCells(row, controller.sourceColumns, widths, detail.node.key)
            else
                local raid = detail.source.raid
                for index, column in ipairs(controller.sourceColumns) do
                    local label = row.labels[index]
                    UI.Table.Cell(label, row, x, column.width - 8, row:GetHeight(), detail.source.texts[index])
                    if column.field == "status" and raid.status == "AWARDED" then label:SetTextColor(0.2, 1, 0.2)
                    elseif raid.status == "ARCHIVED" or raid.status == "AWARDED" then label:SetTextColor(0.5, 0.5, 0.5)
                    elseif column.field == "status" then label:SetTextColor(1, 1, 0)
                    else label:SetTextColor(1, 1, 1) end
                    label:Show(); x = x + column.width
                end
                row.raidHit:ClearAllPoints(); row.raidHit:SetPoint("LEFT", row, "LEFT", 8 + controller.sourceColumns[1].width, 0)
                row.raidHit:SetWidth(math.max(1, controller.sourceColumns[2].width - 8)); row.raidHit:SetHeight(row:GetHeight()); row.raidHit:Show()
                row.view:ClearAllPoints(); row.view:SetPoint("LEFT", row, "LEFT", columnsWidth + ((controller.canManageHistory or controller.testMode) and 28 or 8), 0)
                row.view.raidId = raid.id; row.view:Show()
                if controller.testMode then row.view:Disable(); row.view:SetAlpha(0.35)
                else row.view:Enable(); row.view:SetAlpha(1) end
                if controller.canManageHistory or controller.testMode then
                    local action = raid.status == "ACTIVE" and row.archive or raid.status == "ARCHIVED" and raid.manuallyArchived and not raid.expired and row.activate or nil
                    if action then action:ClearAllPoints(); action:SetPoint("RIGHT", row.view, "LEFT", -4, 0); action:Show() end
                end
            end
        else
            local player = detail.node.player
            row.node = detail.node
            local itemMode = controller.groupMode == "player"
            local textX = AccordionLead(row, detail.node, itemMode, 8)
            local csrX = math.max(8, math.min(720, controller.renderWidth) - 40 - detail.indent)
            UI.Table.Cell(row.labels[1], row, textX, math.max(1, csrX - textX - 8), 24, itemMode and ItemText(player) or player.name); row.labels[1]:Show()
            PlayerColor(row.labels[1], itemMode and "" or player.class)
            UI.Table.Cell(row.labels[2], row, csrX, 40, 24, tostring(player.csr) .. (player.provisional and " *" or "")); row.labels[2]:Show()
            row.labels[2]:SetTextColor(1, 1, 1)
            if itemMode then FitItemHit(row.itemHit, row.labels[1]) end
        end
    end
    function controller:Render(changed)
        if self.rendering then return end
        self.rendering = true
        self.canManageHistory = options.canManageHistory and options.canManageHistory() and true or false
        if changed or not self.renderWidth then
            local width, total, _, maximum = UI.ResolveScrollLayout(self.bodyWidth, self.bodyHeight, UI.ScrollGutter, MeasureRows, self)
            self.renderWidth, self.renderHeight, self.renderMaximum = width, total, maximum
        end
        local width = self.renderWidth
        self.scroll:ClearAllPoints(); self.scroll:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -self.bodyTop)
        self.scroll:SetWidth(width); self.scroll:SetHeight(self.bodyHeight)
        self.canvas:SetWidth(width); self.canvas:SetHeight(self.renderHeight)
        local bar = getglobal(self.scroll:GetName() .. "ScrollBar")
        UI.LayoutScrollBar(bar, page, 8 + width + UI.ScrollGutter - UI.ScrollBarWidth, -self.bodyTop - 16, self.bodyHeight - 32)
        UI.ApplyScrollRange(self.scroll, bar, self.renderMaximum)
        local csrWidth = 40
        local columnsWidth = math.min(720, width)
        local nameWidth = self.groupMode == "default" and math.floor(columnsWidth * 0.30) or math.max(1, columnsWidth - csrWidth - 90)
        local itemWidth = columnsWidth - nameWidth - csrWidth
        local starts, widths = {0, nameWidth, columnsWidth - csrWidth}, {nameWidth, itemWidth, csrWidth}
        local texts, fields
        if self.groupMode == "player" then texts, fields = {"Player", "Items", "CSR"}, {"name", "count", "csr"}
        elseif self.groupMode == "item" then texts, fields = {"Item", "Players", "CSR"}, {"item", "count", "csr"}
        else texts, fields = {width < 420 and "Player" or "Player name", "Item", "CSR"}, {"name", "item", "csr"} end
        for index, header in ipairs(self.headers) do
            header:ClearAllPoints(); header:SetPoint("TOPLEFT", page, "TOPLEFT", 8 + starts[index], -self.headerTop)
            header:SetWidth(widths[index]); header:SetHeight(20); header.label:SetText(texts[index])
            header.label:SetTextColor(unpack(UI.Theme.colors.goldText))
            header.tableKey, header.sortKey = "root:" .. self.groupMode, fields[index]
        end
        UI.Table.FitHeaders(self.headers, 10 + (UI.GetTextSizeDelta(page) or 0))
        local top, bottom = self.scroll:GetVerticalScroll(), self.scroll:GetVerticalScroll() + self.bodyHeight
        for _, detail in ipairs(self.detailRows) do detail:Hide() end
        local used, detailUsed = 0, 0
        for index, entry in ipairs(self.layoutRows) do
            if entry.y >= bottom then break end
            if entry.y + entry.height > top then
                used = used + 1
                local row, node = self:AcquireRow(used), entry.node
                row.node, row.player = node, node.player
                row:ClearAllPoints(); row:SetPoint("TOPLEFT", self.canvas, "TOPLEFT", 0, -entry.y)
                row:SetWidth(width); row:SetHeight(entry.height - 2)
                row.heading:SetWidth(width)
                ReportFont(row.name); ReportFont(row.label); ReportFont(row.csr); ReportFont(row.toggle)
                row.iconRegion:Hide(); row.classIcon:Hide(); row.itemHit:Hide(); row.itemId = nil
                local textX = AccordionLead(row, node, not node.player and self.groupMode == "item", 8)
                if node.player then
                    UI.Table.Cell(row.name, row.heading, textX, nameWidth - textX - 8, 24, node.player.name)
                    UI.Table.Cell(row.label, row.heading, nameWidth + 32, itemWidth - 40, 24, ItemText(node.player))
                    UI.Table.Cell(row.csr, row.heading, columnsWidth - csrWidth, csrWidth - 8, 24, tostring(node.player.csr) .. (node.player.provisional and " *" or ""))
                    ItemIcon(row, node.player.itemId, nameWidth + 8)
                    FitItemHit(row.itemHit, row.label)
                else
                    local itemMode = self.groupMode == "item"
                    UI.Table.Cell(row.name, row.heading, textX, nameWidth - textX - 8, 24,
                        itemMode and ItemLabel(node.itemId, node.itemName) or node.name)
                    UI.Table.Cell(row.label, row.heading, nameWidth + 8, itemWidth - 16, 24, tostring(table.getn(node.children)))
                    UI.Table.Cell(row.csr, row.heading, columnsWidth - csrWidth, csrWidth - 8, 24, tostring(node.csr) .. (node.provisional and " *" or ""))
                    if itemMode then FitItemHit(row.itemHit, row.name) end
                end
                PlayerColor(row.name, node.player and node.player.class or self.groupMode == "player" and node.class)
                row.label:SetTextColor(1, 1, 1); row.csr:SetTextColor(1, 1, 1)
                StyleReportRow(row.heading, index, true, false)
                for detailIndex = 1, entry.count do
                    local detail = entry.details[detailIndex]
                    if entry.y + detail.y + detail.height > top and entry.y + detail.y < bottom then
                        detailUsed = detailUsed + 1
                        local child = self:AcquireDetail(detailUsed, row)
                        child:ClearAllPoints(); child:SetPoint("TOPLEFT", row, "TOPLEFT", detail.indent, -detail.y)
                        child:SetWidth(math.max(1, width - detail.indent)); child:SetHeight(detail.height - 2)
                        RenderDetail(child, detail, child:GetWidth())
                        StyleReportRow(child, detail.kind == "source" and detail.stripe or detailIndex,
                            detail.kind == "pair", detail.kind == "sourceHeader")
                        child:Show()
                    end
                end
                row:Show()
            end
        end
        for index = used + 1, table.getn(self.rows) do self.rows[index].node = nil; self.rows[index].player = nil; self.rows[index]:Hide() end
        self.empty:ClearAllPoints(); self.empty:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -self.bodyTop - 4); self.empty:SetWidth(width)
        if table.getn(self.nodes) == 0 then self.empty:Show() else self.empty:Hide() end
        self.rendering = false
    end
    function controller:RefreshLayout()
        if not host:IsShown() then return end
        Raider.Diagnostics.Count("uiRefreshes"); self:Layout(); self:Render(true)
    end
    function controller:Refresh()
        if not host:IsShown() then return end
        RefreshLog()
        self.visibility.showArchived, self.visibility.showAwarded = self.showArchived, self.showAwarded
        if self.testMode then
            local state = self.testLab.state
            Raider.Services.CSRTest.BuildSummary(state, self.summary, nil, self.search:GetText(), self.visibility)
        else
            local service = Raider.Services.RaidCSR or Raider.Services.CSR
            service.BuildSummary(getEntries(), nil, time(), self.summary, getRosterData(), self.selectedRaids, self.search:GetText(), self.visibility)
        end
        local messages = {}
        if self.summary.applyCurrentRulesToExisting then table.insert(messages, "Current CSR settings apply to existing entries.") end
        if self.summary.provisional then table.insert(messages, "* Provisional: unresolved raid changes may affect these points.") end
        if self.actionError then table.insert(messages, "|cffff5555" .. tostring(self.actionError) .. "|r") end
        self.notice:SetText(table.concat(messages, "\n"))
        if table.getn(messages) > 0 then self.notice:Show() else self.notice:Hide() end
        self:BuildNodes(); self:RefreshLayout()
    end
    controller.scroll:SetScript("OnVerticalScroll", function() this:SetVerticalScroll(arg1 or 0); controller:Render() end)
    return { frame = page, page = page, Show = function(self) host:Show(); page:Show(); controller:Refresh() end,
        Hide = function(self)
            controller.testMode = false
            CloseCSRDialogs()
            controller.testLab:Hide(); controller.raidPanel:Hide(); controller.raidDismiss:Hide()
            controller.groupBy.panel:Hide(); controller.groupBy.panel.dismiss:Hide(); page:Hide(); host:Hide()
        end,
        Refresh = function(self) controller:Refresh() end,
        RefreshBackground = RefreshBackground,
        OnResize = function(self) controller.raidPanel:Hide(); controller.groupBy.panel:Hide(); controller:RefreshLayout() end }
end
