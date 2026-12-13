local Raider = BootyRaider
local Roster = Raider.Modules.RaidRoster
local Session = Raider.Modules.RaidSession
local Loot = Raider.Modules.RaidLoot
local SoftReserve = Raider.Modules.SoftReserve
local UI = Raider.UI.ComponentsAPI
local Raid = Raider.Modules.RaidManagement
local Runtime = Raider.Runtime
local Screen = Raider.Modules.Raid
local backgroundDirectory = "Interface\\AddOns\\BootyRaider\\Textures\\RaidBackground\\"
local graphitePath = "Interface\\AddOns\\BootyLib\\Textures\\GraphiteBackground.tga"
local backgrounds = {
    default = {path = graphitePath, aspect = 768 / 504, left = 64 / 1024, right = 832 / 1024, bottom = 504 / 512, fade = "graphite"},
    battlefield = {
        path = "Interface\\AddOns\\BootyLib\\Textures\\RaidContentBackground.tga",
        aspect = (16 / 9) / 0.92, right = 1, bottom = 0.92, shade = 0.32, fade = "battlefield",
    },
    ragnaros = {path = backgroundDirectory .. "Ragnaros.tga", aspect = 1024 / 410, right = 1, bottom = 410 / 512, fade = true},
    suiteHeader = {path = UI.ClassicAsset("Surfaces\\header.tga"), aspect = 4, right = 1, bottom = 1, fade = true},
}
local activeRaidArtwork = {["Blackwing Lair"] = "dragon", ["Molten Core"] = "ragnaros"}

function Screen.CreateArtwork(page)
    if not UI.CreateArtworkFade then return end
    local bounds = UI.CreateContainer(nil, page)
    local background = UI.CreateTexture(page, nil, "BACKGROUND")
    background:SetAllPoints(bounds)

    local fades, layoutFade = {}
    local current, lastWidth, lastHeight
    local left, right, bottom
    local function UpdateCrop()
        if not current or not bounds:IsVisible() then return end
        local width, height = UI.GetFrameSpan(bounds)
        if not width or not height or width <= 0 or height <= 0 then return end
        if width == lastWidth and height == lastHeight then return end
        if current ~= "black" then
            UI.SetAspectCoverTexCoord(background, width, height, left, right, 0, bottom)
        end
        if layoutFade then layoutFade(width, height) end
        lastWidth, lastHeight = width, height
    end
    -- Let the native anchors follow the window between the throttled Raid layouts.
    bounds:SetScript("OnSizeChanged", UpdateCrop)
    local topOwner, topInset = page, 0
    bounds:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
    bounds:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 0)
    return function(selected, owner, inset)
        if not page:IsVisible() then return end
        selected = selected or Raider.RaidBackgrounds.Resolve(BootyRaiderDB.raidMainBackground).value
        if selected ~= current then
            if layoutFade then layoutFade(0, 0) end
            current = selected
            layoutFade = nil
            if current == "black" then
                UI.SetTextureFill(background, 0, 0, 0, 1)
                background:SetVertexColor(1, 1, 1, 1)
            else
                local style = backgrounds[current]
                local path, shade
                local edges
                if style then
                    path, shade = style.path, style.shade or 1
                    left, right, bottom = style.left or 0, style.right, style.bottom
                    background.bootyImageAspect = style.aspect
                    edges = style.fade
                else
                    path = backgroundDirectory .. string.upper(string.sub(current, 1, 1)) .. string.sub(current, 2) .. ".tga"
                    shade = 1
                    left, right, bottom = 0, 896 / 1024, 504 / 512
                    background.bootyImageAspect = 16 / 9
                    edges = true
                end
                fades[edges] = fades[edges] or UI.CreateArtworkFade(page, background, edges)
                layoutFade = fades[edges]
                UI.SetTextureSource(background, path, left, right, 0, bottom)
                background:SetVertexColor(shade, shade, shade, 1)
            end
            lastWidth, lastHeight = nil, nil
        end
        owner, inset = owner or page, inset or 0
        if owner ~= topOwner or inset ~= topInset then
            bounds:ClearAllPoints()
            bounds:SetPoint("TOPLEFT", owner, owner == page and "TOPLEFT" or "BOTTOMLEFT", 0, -inset)
            bounds:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 0)
            topOwner, topInset = owner, inset
        end
        UpdateCrop()
    end
end

function Screen.Create(parent, host)
    Runtime.Initialize(host)
    local page = UI.CreateContainer(nil,parent)
    page.bootyStandalone = host and host.standalone or false
    page:SetAllPoints(parent);page.bootyWidthOwner=parent;page.bootyHeightOwner=parent
    page.bootyWidthInset=0;page.bootyHeightInset=0;page:Hide()
    local updateArtwork = Screen.CreateArtwork(page)
    local function SizePage()
        local width,height=UI.GetFrameSpan(parent)
        page:SetWidth(math.max(1,width));page:SetHeight(math.max(1,height))
    end
    SizePage()
    local controller={page=page,frame=page}
    Runtime.views.raid=controller
    local selectedClasses,selectedRanks,visibleMembers={},{},{}
    local sortKey,ascending,selectedName=nil,true,nil
    local Refresh
    local chrome=Raid.CreateChrome(page,{
        toggleLootMaster=function() if page.lootMasterController then page.lootMasterController.toggle() end end,
        toggleMinimize=function() if page.lootMasterController then page.lootMasterController.toggleMinimize() end end,
    })
    local actions=Raid.CreateActionControls(page)
    function page.OpenRaidLog(record)
        if Runtime.IsTestRaid() then return false end
        local ok,result=Raider.Modules.RaidLog.Open(record or Runtime.GetAttendance(),page)
        if not ok then Runtime.Print(result) end
        return ok,result
    end
    function page.OpenRaidSync(record)
        local ok,result=Raider.Modules.RaidSync.Open(record or Runtime.GetAttendance(),page)
        if not ok then Runtime.Print(result) end
        return ok,result
    end
    local function RunAction(member,action) return Runtime.ActiveRaidService().RunMemberAction(member,action) end
    local function Counts() return Runtime.ActiveRaidService().GetGroupCounts() end
    local function MoveGroup(member,group) return Runtime.ActiveRaidService().MoveMemberToGroup(member,group) end
    local function MoveSlot(member,target,group) return Runtime.ActiveRaidService().MoveMemberToSlot(member,target,group) end
    local function LootInfo() return Runtime.ActiveRaidService().GetLootMasterInfo() end
    local function MemberCount() return Runtime.ActiveRaidService().GetRaidMemberCount() end
    local function MemberInfo(index) return Runtime.ActiveRaidService().GetRaidMemberInfo(index) end
    local function Ignored(name) return Runtime.ActiveRaidService().IsPlayerIgnored(name) end
    local function Rules()
        local rules=Raider.Database.GetLootRules()
        return Runtime.IsTestRaid() and Raider.Services.TestRaid.GetLootRules(rules) or rules
    end
    local list=Raid.MountList(page,chrome,{
        selectedClasses=selectedClasses,selectedRanks=selectedRanks,getData=Runtime.GetAttendance,getRules=Rules,
        getFilterValues=Raider.Services.Raid.GetFilterValues,runMemberAction=RunAction,
        isSelected=function(member) return selectedName==member.name end,
        refresh=function() Refresh() end,
        onReset=function() sortKey=nil;ascending=true;selectedName=nil;Refresh() end,
        onSort=function(key,defaultAscending)
            if sortKey~=key then sortKey=key;ascending=defaultAscending
            elseif ascending then ascending=false else sortKey=nil;ascending=true end
            Refresh()
        end,
        onSelect=function(row)
            if selectedName==row.displayedMember.name then selectedName=nil
            else selectedName=row.displayedMember.name end
            Refresh()
        end,
        applySoftReserveAssignments=Raider.Services.RaidRes.ApplyAssignments,
        clearUnmatchedSoftReserves=Raider.Services.RaidRes.ClearUnmatched,
        removeSoftReserve=function(name) return Raider.Services.RaidRes.RemoveMemberReservation(Runtime.GetAttendance(),name) end,
        rowCount=25,
    })
    Raid.MountGroupView(page,{
        getGroupCounts=Counts,moveMemberToGroup=MoveGroup,moveMemberToSlot=MoveSlot,isTestRaid=Runtime.IsTestRaid,
        isPlayerIgnored=Ignored,runMemberAction=RunAction,ensureDatabase=Raider.Database.Ensure,getLootMasterInfo=LootInfo,
        getRaidMemberCount=MemberCount,getRaidMemberInfo=MemberInfo,refresh=function() Refresh() end,
        onViewChanged=function() selectedName=nil;Refresh() end,
    })
    Raider.OpenRaidGroupSelector=page.openGroupSelector;Raider.UpdateRaidDragGhost=page.updateDragGhost
    Raider.ShowRaidMemberMenu=page.showMemberMenu;Raider.RefreshRaidGroupView=page.refreshGroupView
    Raid.MountChrome(page,chrome,actions)
    Roster.List.SetListRenderer(page,{
        updateScrollFrame=UI.UpdateScrollFrame,getLootMasterInfo=LootInfo,getData=Runtime.GetAttendance,shorten=UI.ShortenText,
        sortMembers=function(a,b) return Roster.List.CompareMembers(a,b,sortKey,ascending) end,
        onSelectionMissing=function() selectedName=nil end,
    })
    local renderer=Raid.CreateRenderer({
        page=page,rows=list.rows,unavailable=chrome.unavailable,searchBox=chrome.searchBox,visibleMembers=visibleMembers,
        selectedClasses=selectedClasses,selectedRanks=selectedRanks,countRefresh=function() Raider.Diagnostics.Count("uiRefreshes") end,
        isLootMasterMode=function() return false end,isLootMasterMinimized=function() return false end,
        isTestRaid=Runtime.IsTestRaid,isInRaid=Runtime.IsInRaid,isHistoricalLoaded=function() return Runtime.historicalLoaded end,
        canRecordRaid=Runtime.CanRecordRaid,
        isScanReady=function() return Raider.raidScanReady end,setScanReady=function(value) Raider.raidScanReady=value end,
        getData=Runtime.GetAttendance,getSelectedName=function() return selectedName end,getSortKey=function() return sortKey end,
        getSettings=function() return BootyRaiderDB end,
    })
    local raidTypeButton=UI.CreateControl(nil,page)
    page.raidTypeButton=raidTypeButton
    UI.AttachTooltip(raidTypeButton,"Raid Type","Click to change the type of this session. Existing SR and loot are preserved.")
    raidTypeButton:Hide()
    local selectedAttendance
    raidTypeButton:SetScript("OnClick",function()
        if page.raidTypePanel and page.raidTypePanel:IsShown() then page.raidTypePanel:Hide();return end
        selectedAttendance=Runtime.GetAttendance()
        if Runtime.IsTestRaid() or not Raider.Services.RaidRes.HasSession(selectedAttendance) then return end
        if not page.raidTypePanel then
            local names=Raider.Services.RaidStatistics.GetRaidNames()
            local panel=UI.CreateDropdownPanel(page,raidTypeButton,200,16+table.getn(names)*24,10)
            page.raidTypePanel=panel
            panel.options={}
            for _,name in ipairs(names) do
                local choice=UI.CreateButton(panel,nil,name,184,22)
                choice:SetPoint("TOPLEFT",panel,"TOPLEFT",8,-8-table.getn(panel.options)*24)
                choice.raidName=name;table.insert(panel.options,choice)
                choice:SetScript("OnClick",function()
                    local ok,reason=Runtime.session:SetRaidType(this.raidName,selectedAttendance)
                    if not ok then Runtime.Print(reason);panel:Hide();return end
                    if page.srEditor then page.srEditor:Hide() end
                    if page.srReview then page.srReview:Hide() end
                    panel:Hide();Refresh()
                end)
            end
        end
        page.raidTypePanel:Show()
    end)
    Refresh=function()
        if Raider.Modules.RaidLog then Raider.Modules.RaidLog.RefreshVisible() end
        if Raider.Modules.RaidSync then Raider.Modules.RaidSync.RefreshVisible() end
        if not page:IsVisible() and not (page.lootMasterController and page.lootMasterController.IsVisible()) then return end
        if page:IsVisible() then
            Raid.RefreshPage(renderer)
            local attendance=Runtime.GetAttendance()
            local hasSession = Raider.Services.RaidRes.HasSession(attendance)
            if updateArtwork then
                local history = page.syncHistoryControls and page.syncHistoryControls.historyToolbar
                local owner = page.filterToolbar:IsShown() and page.filterToolbar or (history and history:IsShown() and history)
                local joinedActive = hasSession and Runtime.joinedActiveRaidId and attendance.syncRaidId == Runtime.joinedActiveRaidId
                local selected = hasSession and (joinedActive or not Runtime.historicalLoaded) and not attendance.syncEnded
                    and activeRaidArtwork[attendance.raidName]
                updateArtwork(selected, owner)
            end
            local label=UI.IsClassicSkin() and page.classicRaidName or page.refreshControls.title
            if not Runtime.IsTestRaid() and hasSession and label:IsShown() then
                raidTypeButton:ClearAllPoints();raidTypeButton:SetAllPoints(label);raidTypeButton:Show()
            else raidTypeButton:Hide();if page.raidTypePanel then page.raidTypePanel:Hide() end end
        end
        if page.lootMasterController then page.lootMasterController.Refresh() end
        if page.lmConfigPanel:IsShown() and page.RefreshAutoLootConfig then page.RefreshAutoLootConfig() end
    end
    Loot.RegisterResetLootDialog({getAttendance=Runtime.GetAttendance,clearSelection=function() selectedName=nil end,
        refresh=Refresh,printMessage=Runtime.PrintAction})
    local lifecycle=Session.CreateLifecycle({
        page=page,canRecordRaid=Runtime.CanRecordRaid,getRecordingStatus=Runtime.GetRaidRecordingStatus,
        isPresentationActive=function() return page:IsVisible() or page.lootMasterController and page.lootMasterController.IsVisible() end,
        isDetachedActive=function() return page.lootMasterController and page.lootMasterController.IsVisible() end,
        saveRaidRoster=Runtime.CaptureActiveRoster,refresh=Refresh,onWorldContextChanged=Runtime.worldContext.Update,
    }, Raid.HideRaidWarnings)
    local function SuspendRaidForLootMaster()
        if not page:IsVisible() then return end
        local owner=UI.WindowStack and UI.WindowStack.GetWindow(page)
        if owner and owner~=page and host and host.ToggleView then
            local ready, reason=host.ToggleView("raid")
            if ready==false then
                if reason then Runtime.Print(reason) end
                return false
            end
            if not owner:IsVisible() then return owner end
            return false
        end
        controller:Hide()
        return page
    end
    local function RestoreRaidAfterLootMaster(owner)
        if owner:IsVisible() then return end
        if host and host.OpenView then return host.OpenView("raid") end
        controller:Show()
    end
    Loot.CreateLootMasterController({page=page,getSettings=function() return BootyRaiderDB end,refresh=Refresh,
        suspendRaid=SuspendRaidForLootMaster,restoreRaid=RestoreRaidAfterLootMaster,
        refreshListView=Raid.RefreshListView,onToolChoice=Raid.InvokeToolChoice})
    controller.quickActions=Raid.AttachActionHandlers({
        page=page,isTestRaid=Runtime.IsTestRaid,
        importData=function(value,url) return Raider.Services.RaidRes.Import(value,Runtime.GetAttendance(),url) end,
        getSrUrl=function() return Raider.Services.RaidRes.GetUrl(Runtime.GetAttendance()) end,
        getRollForExport=function() return Raider.Services.RaidRes.GetRollForExport(Runtime.GetAttendance()) end,
        setSrUrl=function(value) return Raider.Services.RaidRes.SetUrl(Runtime.GetAttendance(),value) end,
        shareSrUrl=function(value) return Raider.Services.Raid.SendLootMessage("SRLink",{link=tostring(value or "")}) end,
        shareMissingSrNames=Raider.Services.Raid.SendRaidWarningList,getAttendance=Runtime.GetAttendance,
        getRaidHistory=Raider.Database.GetSoftReserveHistory,raidIdExists=function(id) return Runtime.session:RaidIdExists(id) end,
        deleteRaidSnapshot=Raider.Database.DeleteSoftReserveSnapshot,beginLoadRaidSnapshot=function(id,complete) return Runtime.session:BeginLoadSnapshot(id,complete) end,
        loadRaidSnapshot=function(id) return Runtime.session:LoadSnapshot(id) end,
        prepareRaidSave=function(options) return Runtime.session:PrepareSave(options) end,
        cancelRaidSave=function(confirmation) return Runtime.session:CancelPreparedSave(confirmation) end,
        waitForRaidReconciliation=function(id,complete) return Runtime.replica.AfterReconciliation(id,complete) end,
        updateRaidMetadata=Raider.Database.UpdateRaidMetadata,
        showSavedPopup=function() UI.ShowOpaquePopup("BOOTY_RAIDER_ATTENDANCE_RELOAD") end,
        openSavedRaid=function()
            Runtime.joinedActiveRaidId=nil
            Runtime.historicalLoaded=true
            Runtime.sessionController:Begin()
            Raider.raidScanReady=true
        end,
        setHistoricalLoaded=function(value) Runtime.historicalLoaded=value and true or false end,getRules=Rules,
        saveRules=function(rules)
            if Runtime.IsTestRaid() then return Raider.Services.TestRaid.SaveLootRules(rules) else return Raider.Database.SaveLootRules(rules) end
        end,
        getHighlyContestedItems=function()
            local items=Raider.Database.GetHighlyContestedItems()
            return Runtime.IsTestRaid() and Raider.Services.TestRaid.GetHighlyContestedItems(items) or items
        end,
        saveHighlyContestedItems=function(items)
            if Runtime.IsTestRaid() then return Raider.Services.TestRaid.SaveHighlyContestedItems(items) end
            return Raider.Database.SaveHighlyContestedItems(items)
        end,
        isInRaid=Runtime.IsInRaid,isSessionActive=function() return Raider.raidSessionDraft or Raider.raidScanReady or Runtime.IsTestRaid() end,
        requestRosterScan=Runtime.RequestRaidScan,saveRaidRoster=Runtime.CaptureActiveRoster,
        beginRaidSession=function() Runtime.sessionController:Begin();Runtime.worldContext.Update() end,
        startNewRaid=function(id,name,syncEnabled) return Runtime.sessionController:StartNew(id,name,syncEnabled) end,
        saveRaidSession=Runtime.SaveSession,quitRaidSession=Runtime.QuitSession,
        handleEndedSession=Runtime.ShowEndedSessionPrompt,
        continueRaidSession=Runtime.ContinueSession,
        dismissRaidSessionTransition=function(context) Runtime.sessionController:DismissTransition(context) end,
        hasPendingRaidTransition=function() return Raider.raidSessionTransitionPending end,
        refreshCurrentRaid=function() return Runtime.sessionController:RefreshCurrentRaid(false) end,
        cancelPendingRaidScan=function() return Runtime.sessionController:CancelPendingRaidScan() end,
        getPendingRaidToken=function() return Runtime.session.pendingRaid end,
        dismissRaidStartReminder=function(context) Raider.raidStartReminderContext=context end,openRaidManagement=function() Runtime.OpenView("raid") end,
        startTestRaid=function() Runtime.sessionController:StartTest() end,refresh=Refresh,printMessage=Runtime.PrintAction,showPopup=UI.ShowOpaquePopup,
        canRecordRaid=Runtime.CanRecordRaid,getRecordingStatus=Runtime.GetRaidRecordingStatus,
        pauseRecording=Runtime.PauseRaidRecording,offerRecording=Runtime.OfferRecording,reportError=Runtime.Print,
        setScanReady=function(value) Raider.raidScanReady=value end,
    })
    Raid.AttachResizeHandler(page,Refresh);Roster.List.AttachListScroll(page,Refresh)
    function controller:Show() if not Raider.active then return end;SizePage();lifecycle:Show() end
    function controller:Hide() page:Hide();lifecycle:Hide() end
    function controller:Refresh() Refresh() end
    function controller:RefreshLoot(names)
        if page:IsVisible() then Roster.List.RefreshLootRows(list.rows, names, Refresh) end
        if page.lootMasterController then page.lootMasterController.RefreshLoot(names) end
        if page.reyCoinPanel and page.reyCoinPanel:IsVisible() and page.RefreshReyCoinList then page.RefreshReyCoinList() end
    end
    function controller:HideSessionTransitionPrompt() page.HideSessionTransitionPrompt() end
    function controller:CancelSessionSave() page.CancelSessionSave() end
    function controller:OnResize() SizePage();Refresh() end
    function controller:OnGroupChanged()
        if page:IsVisible() then Raid.UpdateConvertRaidButton(page, false) end
    end
    function controller:OnRosterUpdate() self:OnGroupChanged();lifecycle:OnRosterUpdate() end
    function controller:SyncTrackingSetting(skipRefresh) lifecycle:SyncTrackingSetting(skipRefresh) end
    function controller:Stop()
        page.CancelSessionSave()
        if Raider.Modules.RaidLog then Raider.Modules.RaidLog.Close() end
        if page.lootMasterController then page.lootMasterController.Stop() end
        page.reyCoinSolo = nil
        page.reyCoinPanel:Hide()
        page:Hide();lifecycle:Hide();lifecycle:CancelRosterUpdate()
    end
    function controller:ClearSelection() selectedName=nil end
    function controller:OpenSaveDialog(context, endSession) page.OpenSaveDialog(context, endSession) end
    page.lootMasterController.resetOnLoad()
    return controller
end
