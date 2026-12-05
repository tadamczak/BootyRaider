local Raider = BootyRaider
local Session = Raider.Modules.RaidSession

local function OnRosterDebounceUpdate()
    local lifecycle = this.raidLifecycle
    this.remaining = this.remaining - arg1
    if this.remaining > 0 then return end
    this:Hide()
    lifecycle:FlushRosterUpdate()
end

function Session.HandleWorldContext(options, context, confirmed)
    if options.setTransitionPending then options.setTransitionPending(nil) end
    local attendance = options.getAttendance()
    if not options.isTestRaid() and Session.HandleEndedSession(options, attendance) then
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

function Session.CreateWorldContextController(options)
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
        local pending = Session.HandleWorldContext(options, controller.context, confirmedContext)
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

function Session.CreateLifecycle(options, hideWarnings)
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
        hideWarnings(options.page)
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
