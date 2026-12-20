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
    if not contextKey and inRaid and (not instanceType or instanceType == "") then
        if options.onStableRaid then options.onStableRaid() end
        return
    end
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
        if inRaid and options.onStableRaid then options.onStableRaid() end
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
        if not options.isPresentationActive() or not options.canRecordRaid() then return end
        Raider.Diagnostics.Count("raidRosterBatches")
        options.saveRaidRoster()
        options.refresh()
    end

    function lifecycle:SyncTrackingSetting(skipRefresh, skipCapture)
        if not options.isPresentationActive() then return end
        self.trackingStatus=options.getRecordingStatus()
        if not skipCapture and options.canRecordRaid() then options.saveRaidRoster() end
        if not skipRefresh then options.refresh() end
    end

    function lifecycle:CloseSessionEditors(detached)
        options.page.groupMovePending = nil
        Raider.Modules.RaidRoster.Groups.CancelDrag(options.page)
        hideWarnings(options.page)
        if not detached then self:CancelRosterUpdate() end
        if options.page.filterController then options.page.filterController:Hide() end
        options.page.activeToolMenu = nil
        if options.page.toolDropdowns then
            for _, panel in pairs(options.page.toolDropdowns) do panel:Hide() end
        end
        if options.page.memberMenu then options.page.memberMenu:Hide() end
        if options.page.memberMenuDismiss then options.page.memberMenuDismiss:Hide() end
        if not detached and options.page.softReserveImportDialog then options.page.softReserveImportDialog:Hide() end
        if not detached and options.page.shareSrDialog then options.page.shareSrDialog:Hide() end
        if not detached and options.page.shareRulesDialog then options.page.shareRulesDialog:Hide() end
        if options.page.raidTypePanel then options.page.raidTypePanel:Hide() end
        if options.page.lmConfigSolo then options.page.lmConfigPanel:Hide();options.page.lmConfigOpen=false end
        if options.page.srEditor then options.page.srEditor:Hide() end
        if options.page.srReview then options.page.srReview:Hide() end
        if options.page.softReserveFixDialog and options.page.softReserveFixDialog.Close then options.page.softReserveFixDialog:Close() end
        if not detached and options.page.lootRulesDialog and options.page.lootRulesDialog.Close then options.page.lootRulesDialog:Close() end
        if options.page.contestedItemsDialog then options.page.contestedItemsDialog:Hide() end
    end

    function lifecycle:Hide()
        self:CloseSessionEditors(options.isDetachedActive and options.isDetachedActive())
        options.page:Hide()
    end

    function lifecycle:Show()
        local alreadyVisible=options.page:IsVisible()
        options.page:Show()
        self:OnWorldContextChanged()
        self:SyncTrackingSetting(false,alreadyVisible)
    end

    function lifecycle:Refresh()
        options.refresh()
    end

    function lifecycle:OnResize()
        options.refresh()
    end

    function lifecycle:OnRosterUpdate()
        local pending=options.page.groupMovePending
        options.page.groupMovePending=nil
        local visible=options.isPresentationActive()
        if not visible or not options.canRecordRaid() then
            self:CancelRosterUpdate()
            if visible then
                local status=options.getRecordingStatus()
                if pending or status~=self.trackingStatus then self.trackingStatus=status;options.refresh() end
            end
            return
        end
        self.trackingStatus=options.getRecordingStatus()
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
