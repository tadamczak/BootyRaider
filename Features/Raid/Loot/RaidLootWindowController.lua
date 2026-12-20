local Raider = BootyRaider
local Loot = Raider.Modules.RaidLoot
local Roster = Raider.Modules.RaidRoster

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

function Loot.CreateLootMasterController(options)
    local UI = Raider.UI.ComponentsAPI
    local window = UI.CreateContainer("BootyRaiderLootMasterMode", UIParent)
    window:SetWidth(400); window:SetHeight(210); window:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    window:SetMovable(true); window:SetResizable(true); window:EnableMouse(true); window:RegisterForDrag("LeftButton")
    if window.SetClampedToScreen then window:SetClampedToScreen(true) end
    UI.Window.ApplyProjectSurface(window)
    UI.RegisterSkinCallback(function() UI.Window.ApplyProjectSurface(window) end)
    window:Hide()
    if UI.WindowStack then UI.WindowStack.Register(window, {owner = options.page}) end
    local divider = UI.CreateToolbarSurface(window, true, false, true)
    divider:SetPoint("TOPLEFT", window, "TOPLEFT", 4, -26)
    divider:SetPoint("TOPRIGHT", window, "TOPRIGHT", -4, -26)
    divider:SetHeight(4)
    window.projectDivider = divider
    local refreshArtwork = Raider.Artwork and Raider.Artwork.AttachWindow(window)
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
    SetupSidePanelResize(options.page.lmConfigPanel, "lmConfigWidth", "lmConfigHeight", 260, 386)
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
    controller.ToggleSoloReyCoin = function()
        if options.page.reyCoinSolo and reyPanel:IsShown() then reyPanel:Hide()
        else controller.OpenSoloReyCoin() end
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
    local suspendedRaid
    local resizing, layingOut, layoutWidth, layoutHeight

    local function SaveGeometry()
        local settings = options.getSettings()
        if not window.minimized then settings.lootMasterWidth = window:GetWidth(); settings.lootMasterHeight = window:GetHeight() end
        local left, bottom = window:GetLeft(), window:GetBottom()
        if window.minimized then
            local top = window:GetTop()
            bottom = top and top - window.expandedHeight
        end
        if left and bottom then settings.lootMasterLeft = left; settings.lootMasterBottom = bottom end
    end

    local function ResizeAtTop(height)
        local left, top = window:GetLeft(), window:GetTop()
        if left and top then
            window:ClearAllPoints()
            window:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
        end
        window:SetHeight(height)
    end

    local function HideMenus()
        for _, panel in pairs(menus) do panel:Hide() end
    end

    local function LayoutToolbar()
        local available = math.max(1, window:GetWidth() - 160)
        title:ClearAllPoints(); title:SetPoint("TOPLEFT", window, "TOPLEFT", 6, -6)
        UI.FitButtonLabel(title, available); title:SetHeight(18)
    end

    local function LayoutRoster(force)
        if layingOut or not window:IsVisible() or not compact then return end
        local width, height = window:GetWidth(), window:GetHeight()
        if not force and width == layoutWidth and height == layoutHeight then return end
        local widthChanged = width ~= layoutWidth
        layoutWidth, layoutHeight = width, height
        layingOut = true
        if refreshArtwork then refreshArtwork() end
        if force or widthChanged then LayoutToolbar() end
        if not window.minimized then
            -- The native frame changes size before the paced resize callback.
            -- Reflow the existing bindings immediately to keep rows inside it.
            options.refreshListView(compact, rows, members, selectedName, sortKey, true, options.getSettings(), nil, resizing and not force)
            compact.listHeaderUI.level:Hide(); compact.listHeaderUI.levelButton:Hide()
            compact.listHeaderUI.online:Hide(); compact.listHeaderUI.onlineButton:Hide()
        end
        layingOut = nil
    end

    controller.Refresh = function()
        if layingOut or not window:IsVisible() or not compact then return end
        local settings=options.getSettings()
        local focused,unfocused=LootMasterOpacity(settings.lootMasterOpacity),LootMasterOpacity(settings.outOfFocusOpacity)
        if focused==unfocused then
            alphaWatcher:SetScript("OnUpdate",nil);alphaWatcher:Hide();ApplyLootMasterOpacity(controller,focused)
        elseif not alphaWatcher:GetScript("OnUpdate") then
            alphaWatcher.elapsed=0;alphaWatcher:SetScript("OnUpdate",OnLootMasterAlphaUpdate);alphaWatcher:Show()
        end
        UI.SetButtonEnabled(newRoll, Raider.Modules.MasterLootWindow and Raider.Modules.MasterLootWindow.CanStartManualRoll and Raider.Modules.MasterLootWindow.CanStartManualRoll() or false)
        if window.minimized then LayoutRoster(true); return end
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
        LayoutRoster(true)
    end
    controller.RefreshLoot = function(names)
        if window:IsVisible() and not window.minimized and compact then
            Roster.List.RefreshLootRows(rows, names, controller.Refresh)
        end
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
            choice:SetScript("OnClick", options.onToolChoice)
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
        newRoll:SetScript("OnClick",function() if Raider.Modules.MasterLootWindow then Raider.Modules.MasterLootWindow.ToggleNewRollDialog() end end)
        UI.AttachTooltip(sr, "SR", "Import SR or share the SR link.")
        UI.AttachTooltip(rules, "Loot Rules", "Set or share loot rules.")
        title = UI.CreateHeading(window, "Loot Master Mode", 3, "gold", "lootmaster")
        title.bootyFitFontSize = UI.Window.SetCompactTitleFont(title)
        title:SetText("Loot Master Mode"); title:SetPoint("TOPLEFT", window, "TOPLEFT", 6, -6)
        title:SetJustifyH("LEFT"); title:SetJustifyV("MIDDLE"); title:SetHeight(18)
        controller.title = title; controller.configButton = config; controller.reycoinButton = reycoin
        local controls = options.page.refreshControls
        BuildMenu(sr, {"Import SR", "Share SR Link"}, {controls.import, controls.shareSr})
        BuildMenu(rules, {"Set Loot Rules", "Share Loot Rules"}, {controls.lootRules, controls.sendLootRules})
        controller.srButton = sr; controller.rulesButton = rules
        controller.newRollButton = newRoll
        grip = UI.CreateResizeGrip(window)
        controller.resizeGrip = grip
        UI.Dashboard.BindResize(window, grip, {
            begin = function() resizing = true end,
            cancel = function() resizing = nil end,
            refresh = function() LayoutRoster() end,
            finish = function() LayoutRoster(); SaveGeometry() end,
        })
        controller.closeButton = close; controller.minimizeButton = minimize
    end

    local function CloseWindow(restoreRaid)
        local owner = suspendedRaid
        suspendedRaid = nil
        if window:IsShown() then SaveGeometry() end
        HideMenus(); controller.closePanels()
        alphaWatcher:Hide(); alphaWatcher:SetScript("OnUpdate", nil)
        window:Hide()
        if options.page.lifecycle then options.page.lifecycle:SyncTrackingSetting(); options.page.lifecycle:CancelRosterUpdate() end
        if restoreRaid and owner then options.restoreRaid(owner) end
    end
    controller.Close = function() CloseWindow(true) end
    controller.Stop = function() CloseWindow() end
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
        divider:Show(); compact:Show(); grip:Show(); UI.SetWindowButtonAction(minimize, "minimize")
        window:Show()
        local owner = options.suspendRaid()
        if owner == false then CloseWindow(); return false end
        suspendedRaid = owner
        if options.page.lifecycle then options.page.lifecycle:SyncTrackingSetting() end
        controller.Refresh()
    end
    controller.toggleMinimize = function()
        if not window:IsVisible() then return end
        HideMenus(); controller.closePanels()
        if window.minimized then
            window.minimized = false; window:SetMinResize(300, 140)
            divider:Show(); ResizeAtTop(window.expandedHeight or 210); compact:Show(); grip:Show()
            UI.SetWindowButtonAction(minimize, "minimize")
        else
            SaveGeometry(); window.expandedHeight = window:GetHeight(); window.minimized = true
            window:SetMinResize(300, UI.Window.MinimizedHeight); divider:Hide(); compact:Hide(); grip:Hide(); ResizeAtTop(UI.Window.MinimizedHeight)
            UI.SetWindowButtonAction(minimize, "maximize")
        end
        controller.Refresh()
    end
    window:SetScript("OnDragStart", function() window:StartMoving() end)
    window:SetScript("OnDragStop", function() window:StopMovingOrSizing(); controller.ReanchorPanels(); SaveGeometry() end)
    window:SetScript("OnSizeChanged", function() LayoutRoster() end)
    window:SetScript("OnHide", function()
        window:StopMovingOrSizing(); HideMenus(); controller.closePanels()
        alphaWatcher:Hide(); alphaWatcher:SetScript("OnUpdate", nil)
    end)
    UI.RegisterSkinCallback(function() controller.Refresh() end)
    options.page.lootMasterController = controller
    return controller
end
