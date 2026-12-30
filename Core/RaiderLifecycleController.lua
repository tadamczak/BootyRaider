local Raider = BootyRaider
local UI = Raider.UI.ComponentsAPI
local Runtime = {views = {}, historicalLoaded = false}
Raider.Runtime = Runtime
local function CleanupMessage(value, fallback)
    if type(value)=="table" then value=value.message or value.code end
    return tostring(value or fallback or "BootyRaider cleanup failed.")
end

function Runtime.ActionMessage(message)
    if message=="reconciliation-pending" then return "BootyRaider is still preparing the local raid history. Try again shortly." end
    return message
end
function Runtime.Print(message)
    message=Runtime.ActionMessage(message)
    if Runtime.host and Runtime.host.Print then Runtime.host.Print(message)
    elseif DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("[BootyRaider] " .. tostring(message)) end
end
function Runtime.PrintAction(message)
    if Raider.Database.GetSetting("chatActionLogs") then Runtime.Print(message) end
end
function Runtime.OpenView(id)
    if Runtime.host and Runtime.host.OpenView then return Runtime.host.OpenView(id or "raid") end
    return false
end
function Runtime.GetView(id)
    return Runtime.host and Runtime.host.GetView and Runtime.host.GetView(id)
end
function Runtime.IsTestRaid() return Raider.Services.TestRaid.IsActive() end
function Runtime.GetAttendance()
    return Runtime.IsTestRaid() and Raider.Services.TestRaid.GetAttendance() or Raider.Database.GetRaidAttendance()
end
function Runtime.IsInRaid() return Runtime.IsTestRaid() or Raider.Services.Raid.IsInRaid() end
function Runtime.CanStartNewRaid()
    if Runtime.IsTestRaid() then return false,"End the test raid before starting a new raid." end
    if Raider.pendingRaidSessionId then return false,"Finish or cancel the current raid scan first." end
    if Raider.raidSessionDraft or Raider.raidScanReady then return false,"Leave or end the current session first." end
    return Raider.Modules.RaidSession.CheckActiveRaidLimit(Runtime.replica)
end
function Runtime.ActiveRaidService() return Runtime.IsTestRaid() and Raider.Services.TestRaid or Raider.Services.Raid end
function Runtime.CanRecordRaid(attendance)
    if not Raider.active or not Runtime.session or not Raider.raidRecordingWanted
        or not Raider.raidSessionDraft or not Raider.raidScanReady or Raider.pendingRaidSessionId
        or Raider.raidSessionPaused or Raider.raidSessionTransitionPending or Runtime.historicalLoaded
        or Runtime.IsTestRaid() or not Raider.Services.Raid.IsInRaid() then return false end
    attendance=attendance or Raider.Database.GetRaidAttendance()
    if not Raider.Services.RaidRes.HasSession(attendance) or attendance.syncEnded
        or not Runtime.session:HasAcceptedPhysicalRaid(attendance) then return false end
    return true,attendance
end
function Runtime.GetRaidRecordingStatus()
    if not Raider.active or not Runtime.session or Runtime.IsTestRaid() then return nil end
    local attendance=Raider.Database.GetRaidAttendance()
    if not Raider.Services.RaidRes.HasSession(attendance) then return nil end
    if Runtime.historicalLoaded or attendance.syncEnded then return "saved" end
    if Runtime.CanRecordRaid(attendance) then return "recording" end
    if Raider.raidSessionTransitionPending or not Raider.Services.Raid.IsInRaid()
        or not Runtime.session:HasAcceptedPhysicalRaid(attendance) then return "waiting" end
    return "paused"
end
function Runtime.PauseRaidRecording()
    Runtime.rosterRetryRaidId=nil;Runtime.rosterRetryStartedAt=nil
    if Runtime.sessionController then Runtime.sessionController:PauseRecording() end
end
function Runtime.ResumeWithCurrentGroup()
    if not Raider.active or not Raider.raidSessionDraft or Raider.pendingRaidSessionId or Runtime.IsTestRaid()
        or not Raider.Services.Raid.IsInRaid() then return false,"Join a raid and open an active session to start recording." end
    local attendance=Raider.Database.GetRaidAttendance()
    if not Raider.Services.RaidRes.HasSession(attendance) or attendance.syncEnded then return false,"This session must be active before recording." end
    local ok,reason=Runtime.sessionController:RefreshCurrentRaid()
    if not ok then return false,reason end
    Runtime.rosterRetryRaidId=nil;Runtime.rosterRetryStartedAt=nil
    Runtime.pendingRecordingPrompt=nil
    Runtime.CloseSessionPrompts()
    Runtime.worldContext.context.active=false
    Runtime.worldContext.Update()
    return true
end
function Runtime.RefreshViews()
    local _,view
    for _,view in pairs(Runtime.views) do if view.Refresh then view:Refresh() end end
end
function Runtime.RefreshLootViews(id,names)
    local attendance=Runtime.GetAttendance()
    local view=Runtime.views.raid
    if attendance and attendance.syncRaidId==id and view and view.RefreshLoot then view:RefreshLoot(names) end
    if Raider.Modules.RaidLog then Raider.Modules.RaidLog.RefreshVisible() end
end
function Runtime.WantsGuildDirectory()
    if not Raider.active then return false end
    if Raider.Modules.RaidSyncRuntime and Raider.Modules.RaidSyncRuntime.WantsDirectory() then return true end
    if Raider.Services.Raid.IsInRaid() then return true end
    for _,view in pairs(Runtime.views) do
        if view and view.page and view.page:IsVisible() then return true end
    end
    return false
end
function Runtime.GetPhysicalInstanceState()
    if type(IsInInstance)~="function" then return false,"",false end
    local inside,kind=IsInInstance()
    return inside,kind,true
end
function Runtime.RequestHistoryAuthority()
    local shared=BootyLib.Core.Runtime
    if shared and shared.RefreshDirectory then shared.RefreshDirectory(true) end
end
function Runtime.OnGuildDirectoryUpdated()
    if not Raider.active then return end
    if Raider.Modules.RaidSyncRuntime then Raider.Modules.RaidSyncRuntime.RefreshAuthority() end
    if not Runtime.IsTestRaid() then Raider.Services.Raid.RefreshGuildRanks(Raider.Database.GetRaidAttendance()) end
    Runtime.RefreshViews()
end
function Runtime.CaptureActiveRoster()
    local count,reason=Runtime.sessionController:CaptureActiveRoster()
    if count~=nil then Runtime.rosterRetryRaidId=nil;Runtime.rosterRetryStartedAt=nil
    elseif reason=="raid-sr-projection-pending" then
        local attendance=Raider.Database.GetRaidAttendance()
        Runtime.rosterRetryRaidId=attendance and attendance.syncRaidId
        Runtime.rosterRetryStartedAt=attendance and attendance.sessionStartedAt
    end
    return count,reason
end
function Runtime.HasRosterRetry(attendance)
    if not Runtime.rosterRetryRaidId then return false end
    attendance=attendance or Raider.Database.GetRaidAttendance()
    if not attendance or attendance.syncRaidId~=Runtime.rosterRetryRaidId
        or attendance.sessionStartedAt~=Runtime.rosterRetryStartedAt then
        Runtime.rosterRetryRaidId=nil;Runtime.rosterRetryStartedAt=nil
        return false
    end
    return Runtime.CanRecordRaid(attendance)
end
function Runtime.RequestRaidScan()
    if not Raider.active or not Raider.pendingRaidSessionId then return false end
    local previousThis, previousEvent, previousArg = this, event, arg1
    local called, count, failure = pcall(Runtime.sessionController.CompletePendingRaidScan, Runtime.sessionController)
    this, event, arg1 = previousThis, previousEvent, previousArg
    if not called then failure, count = tostring(count), nil end
    Runtime.RefreshViews()
    if count == nil then
        failure = failure or "The physical raid roster is not ready. Retry or cancel the new session."
        Runtime.Print(failure)
        return false, failure
    end
    Runtime.RefreshRaidLootSettings()
    return true
end
function Runtime.SaveSession(options)
    if type(options)=="table" and options.endSession and Runtime.ShowEndedSessionPrompt(Raider.Database.GetRaidAttendance()) then
        return false,"This raid has already ended. Choose Continue Session or Quit."
    end
    local saved,failure,reconcilingRaid=Runtime.sessionController:Complete(options)
    if saved then
        if not Raider.raidSessionDraft then
            Runtime.joinedActiveRaidId=nil
            Runtime.PauseRaidRecording()
        end
        Runtime.CloseSessionPrompts();Runtime.RefreshViews()
        Runtime.RefreshRaidLootSettings()
    end
    return saved,failure,reconcilingRaid
end
function Runtime.QuitSession(leaveOnly)
    local ok,reason=Runtime.sessionController:Quit(leaveOnly)
    if ok==false then return false,reason end
    Runtime.joinedActiveRaidId=nil
    Runtime.pendingRecordingPrompt=nil
    Runtime.PauseRaidRecording()
    Runtime.CloseSessionPrompts()
    Runtime.RefreshViews()
    Runtime.RefreshRaidLootSettings()
    return true
end
function Runtime.OnSessionDeleted(previous,id)
    Runtime.pendingRecordingPrompt=nil
    Runtime.CloseSessionPrompts()
    local view=Runtime.views.raid
    if view and view.CancelSessionSave then view:CancelSessionSave() end
    local ok,reason=Runtime.sessionController:Quit(true)
    if ok==false then Runtime.Print(reason) else Runtime.joinedActiveRaidId=nil end
    Runtime.PauseRaidRecording()
    Runtime.Print("The active raid session was deleted. Saved snapshots are preserved.")
end
function Runtime.AcceptLoadedSnapshot()
    -- Loading the same saved ID can occur after a zone change. Re-observe the
    -- current context before acknowledging it, rather than keeping its old zone.
    Runtime.worldContext:CancelConfirmation()
    Runtime.worldContext.context.active=false
    Runtime.worldContext.Update()
    local accepted=Runtime.sessionController:AcceptLoadedSnapshot()
    if Runtime.transitionPrompt then Runtime.transitionPrompt:Hide() end
    Runtime.worldContext:CancelConfirmation()
    Runtime.worldContext.Update()
    return accepted
end
local checkingSavedRaidReload
function Runtime.IsBusy()
    local loot=Raider.Modules.MasterLootWindow
    return Raider.pendingRaidSessionId ~= nil or Runtime.IsTestRaid()
        or Raider.Services.Raid.HasPendingReyCoinAward() or Raider.Services.Raid.HasPendingSoftReserveTrade()
        or loot and loot.IsBusy and loot.IsBusy()
        or not checkingSavedRaidReload and (Raider.raidSessionDraft or Raider.raidScanReady and not Runtime.historicalLoaded) or false
end

local function HasRecoverableSavedRaid()
    local attendance=Raider.Database.GetRaidAttendance()
    if not attendance or not attendance.snapshotId or not attendance.syncRaidId or not attendance.lastSavedAt or not Runtime.replica then return false end
    local _,snapshot=Raider.Database.GetSavedRaidState(attendance.snapshotId)
    if not snapshot or snapshot.syncRaidId~=attendance.syncRaidId or snapshot.savedAt~=attendance.lastSavedAt then return false end
    return not Runtime.replica.GetStatus(attendance.syncRaidId).needsAttention
end

local function Reload()
    local shared = BootyLib.Core.Runtime
    if not shared or type(shared.CanReload) ~= "function" then
        Runtime.Print("Cannot verify active Booty work before reloading.")
        return false
    end
    -- Saving an active raid makes it recoverable. Only its active-session
    -- condition is exempt while the shared guard checks every product.
    local previousCheck=checkingSavedRaidReload
    local checked, allowed, reason = pcall(function()
        checkingSavedRaidReload=HasRecoverableSavedRaid()
        return shared.CanReload()
    end)
    checkingSavedRaidReload=previousCheck
    if not checked or not allowed then
        Runtime.Print(CleanupMessage(reason or allowed,"Finish active Booty work before reloading."))
        return false
    end
    local reload,argument=ReloadUI,nil
    if type(reload)~="function" then reload,argument=ConsoleExec,"reloadui" end
    if type(reload)~="function" then Runtime.Print("Reload is unavailable.");return false end
    local called,result=pcall(reload,argument)
    if not called or result==false or result==0 then Runtime.Print(CleanupMessage(result,"Reload failed."));return false end
    return true
end
local function RaidPromptOwner()
    local host = Runtime.host
    return host and (host.windows and host.windows.raid or host.window)
end
local function RegisterPrompts()
    StaticPopupDialogs["BOOTY_RAIDER_ATTENDANCE_RELOAD"]={
        bootyProjectDecorate=Raider.Artwork and Raider.Artwork.AttachWindow,bootyProjectTitle="Save Raid",bootyProjectOwner=RaidPromptOwner,text="Raid data is saved in memory. Reload the UI now to write it to disk?",
        button1="Reload now",button2="Later",OnAccept=Reload,
        OnCancel=function() Runtime.Print("Raid data remains in memory until /reload or normal logout.") end,
        timeout=0,whileDead=1,hideOnEscape=1,
    }
    StaticPopupDialogs["BOOTY_RAIDER_START_RAID_REMINDER"]={
        bootyProjectDecorate=Raider.Artwork and Raider.Artwork.AttachWindow,bootyProjectTitle="Start Raid",bootyProjectOwner=RaidPromptOwner,
        text="You entered a raid instance without an active BootyRaider session.",button1="Later",button2="New Raid",
        OnAccept=function() Raider.raidStartReminderContext=Raider.raidStartReminderShownContext end,
        OnCancel=function()
            Raider.raidStartReminderContext=Raider.raidStartReminderShownContext
            Runtime.OpenView("raid")
            local view=Runtime.GetView("raid")
            if view and view.quickActions then view.quickActions:Run("primary") end
        end,timeout=0,whileDead=1,
    }
end

local function HideTransitionPrompt()
    if Runtime.transitionPrompt then Runtime.transitionPrompt:Hide() end
end
local function HideRecordingPrompt()
    if Runtime.recordingPrompt then Runtime.recordingPrompt:Hide() end
end
local function RecordingAttendance()
    if not Raider.active or not Raider.raidSessionDraft or not Raider.raidScanReady
        or Raider.pendingRaidSessionId or Runtime.IsTestRaid() then return nil end
    local attendance=Raider.Database.GetRaidAttendance()
    if Raider.Services.RaidRes.HasSession(attendance) and not attendance.syncEnded then return attendance end
end
local function ArmRecordingPrompt()
    local attendance=RecordingAttendance()
    Runtime.pendingRecordingPrompt=attendance and {syncRaidId=attendance.syncRaidId,
        snapshotId=attendance.snapshotId,sessionStartedAt=attendance.sessionStartedAt}
end
function Runtime.OfferRecording(contextKey)
    local attendance=RecordingAttendance()
    if not attendance or not Raider.Services.Raid.IsInRaid() or Runtime.CanRecordRaid(attendance)
        or Runtime.ShowEndedSessionPrompt(attendance) then return false end
    local dialog=Runtime.recordingPrompt
    if not dialog then
        dialog=Raider.Modules.RaidSession.CreateRecordingPrompt(RaidPromptOwner)
        Runtime.recordingPrompt=dialog
    end
    Runtime.pendingRecordingPrompt=nil
    dialog.no:SetText(contextKey and "End & Save" or "Cancel")
    if contextKey then dialog.close:Show() else dialog.close:Hide() end
    local function IsCurrent()
        local current=RecordingAttendance()
        return Raider.Services.RaidSession.IsSameRecording(attendance,current) and not Runtime.ShowEndedSessionPrompt(current)
    end
    local function Resume()
        if not IsCurrent() then return end
        local resumed,reason=Runtime.ResumeWithCurrentGroup()
        if not resumed then Runtime.Print(reason or "The current raid roster is not ready. Try again in a moment.") end
        Runtime.RefreshViews()
    end
    local function EndAndSave()
        if not IsCurrent() then return end
        Runtime.OpenView("raid")
        local view=Runtime.GetView("raid")
        if view and view.OpenSaveDialog then view:OpenSaveDialog(contextKey,true) end
    end
    dialog:Open("Refresh the roster from your current group and start recording this session? Matching members keep their loot and Soft Reserves.",
        Resume,contextKey and EndAndSave or nil)
    return true
end
local function OfferPendingRecording()
    local pending=Runtime.pendingRecordingPrompt
    if not pending or Raider.raidPhysicalRosterReady~=true then return end
    local attendance=RecordingAttendance()
    if not attendance or attendance.syncRaidId~=pending.syncRaidId
        or attendance.sessionStartedAt~=pending.sessionStartedAt or attendance.snapshotId~=pending.snapshotId then
        Runtime.pendingRecordingPrompt=nil
        return
    end
    Runtime.OfferRecording()
end
function Runtime.OnRaidJoined(id)
    local attendance=RecordingAttendance()
    if not attendance or attendance.syncRaidId~=id then return end
    -- Recovered sessions still need confirmation before recording the current
    -- group. Track the explicit active join separately from that safeguard.
    Runtime.joinedActiveRaidId=id
    ArmRecordingPrompt()
    Runtime.worldContext.Update()
    local view=Runtime.views.raid
    if view and view.page:IsVisible() then view:Refresh() end
end
function Runtime.JoinActiveRaid(id,onComplete)
    if Raider.pendingRaidSessionId or Runtime.session.loadingSnapshot then
        return false,"Finish or cancel the current raid scan or load first."
    end
    return Runtime.replica.BeginRecover(id,false,function(ok,reason,joinedId)
        if ok then Runtime.OnRaidJoined(joinedId or id) end
        onComplete(ok,reason,joinedId)
    end,true)
end
function Runtime.ContinueSession(contextKey)
    Runtime.sessionController:Continue(contextKey)
    if contextKey=="outside-raid-context" and not Raider.Services.Raid.IsInRaid() then
        Runtime.PauseRaidRecording()
        ArmRecordingPrompt()
    end
end
function Runtime.CloseSessionPrompts()
    if Runtime.worldContext then Runtime.worldContext:CancelConfirmation() end
    HideTransitionPrompt()
    HideRecordingPrompt()
    local view=Runtime.views.raid
    if view and view.HideSessionTransitionPrompt then view:HideSessionTransitionPrompt() end
    if Runtime.endedSessionPrompt then Runtime.endedSessionPrompt:Hide() end
end
function Runtime.ShowEndedSessionPrompt(attendance)
    local current=Raider.Database.GetRaidAttendance()
    if not Raider.active or not attendance or attendance~=current or not attendance.syncRaidId or not Runtime.replica or Runtime.IsTestRaid() then return false end
    local id=attendance.syncRaidId
    -- Most context events read only the cached lifecycle. Attribution is needed
    -- once an end is observed, not on each roster/world notification.
    if Runtime.replica.GetRaidInfo(id).lifecycle~="ended" then return false end
    local status=Runtime.replica.GetStatus(id)
    local revision=status.lifecycleRevision
    Runtime.pendingRecordingPrompt=nil
    Raider.raidSessionPaused=true;Runtime.PauseRaidRecording()
    local dialog=Runtime.endedSessionPrompt
    if dialog and dialog.raidId==id and dialog.endRevision==revision then return true end
    Runtime.CloseSessionPrompts()
    local view=Runtime.views.raid
    if view and view.CancelSessionSave then view:CancelSessionSave() end
    if not dialog then
        dialog=UI.Window.CreateProjectConfirmation("BootyRaiderSessionEnded","Raid ended","Continue Session","raids",{modal=false})
        if Raider.Artwork then Raider.Artwork.AttachWindow(dialog) end
        if UI.WindowStack then UI.WindowStack.SetOwner(dialog,RaidPromptOwner) end
        dialog:SetWidth(430);dialog.no:SetText("Quit");dialog.no:SetWidth(96);dialog.yes:SetWidth(132)
        dialog.yes:ClearAllPoints();dialog.yes:SetPoint("BOTTOMRIGHT",dialog,"BOTTOMRIGHT",-8,8)
        dialog.no:ClearAllPoints();dialog.no:SetPoint("RIGHT",dialog.yes,"LEFT",-10,0)
        Runtime.endedSessionPrompt=dialog
    end
    dialog.raidId=id;dialog.endRevision=revision
    local message=tostring(status.endedBy or "An officer")..(status.savedAndEnded and " has saved and ended the raid." or " has ended the raid.")
        .." Do you want to continue this session?"
    local function Owner()
        local owner=Raider.Database.GetRaidAttendance()
        if not Raider.active or not owner or owner.syncRaidId~=id or dialog.raidId~=id or dialog.endRevision~=revision then return nil end
        local latest=Runtime.replica.GetStatus(id)
        if latest.lifecycle=="ended" and latest.lifecycleRevision~=revision then Runtime.ShowEndedSessionPrompt(owner);return nil end
        return owner,latest
    end
    local onContinue,onQuit
    local function Failure(reason)
        dialog:Open(message.."\n"..tostring(reason),onContinue,onQuit)
    end
    onContinue=function()
        local owner,latest=Owner();if not owner then return end
        if latest.lifecycle=="ended" then
            local ok,reason=Runtime.replica.Reopen(id,revision)
            if not ok then Failure(reason);return end
        end
        -- Keep local physical receipts. Recovering a fresh projection here
        -- could discard facts still awaiting a successful journal write.
        owner.syncEnded=nil
        Runtime.sessionController:Continue(nil)
        Runtime.CloseSessionPrompts()
        Runtime.AcceptLoadedSnapshot()
        Runtime.RefreshViews()
    end
    onQuit=function()
        local owner,latest=Owner();if not owner then return end
        if latest.needsAttention then
            Failure("Some loot changes exist only on this character. Continue the session and save them before quitting.")
            return
        end
        local ok,reason=Runtime.QuitSession(true)
        if not ok then Failure(reason) end
    end
    dialog:Open(message,onContinue,onQuit)
    return true
end
local function ShowTransitionPrompt(contextKey)
    local attendance=Raider.Database.GetRaidAttendance()
    if Runtime.ShowEndedSessionPrompt(attendance) then return false end
    if not Raider.raidSessionDraft or not Raider.Services.RaidRes.HasSession(attendance) then Runtime.CloseSessionPrompts(); return false end
    Runtime.sessionController:ConfirmTransition(contextKey)
    if string.find(contextKey or "","different-raid-context|",1,true)==1 then
        HideTransitionPrompt()
        Runtime.PauseRaidRecording()
        return Runtime.OfferRecording(contextKey)
    end
    HideRecordingPrompt()
    if not Runtime.transitionPrompt then
        local dialog=UI.Window.CreateProjectConfirmation("BootyRaiderSessionTransition","Raid session is still active","Continue Session","raids",{modal=false})
        if Raider.Artwork then Raider.Artwork.AttachWindow(dialog) end
        if UI.WindowStack then UI.WindowStack.SetOwner(dialog, function()
            local host = Runtime.host
            return host and (host.windows and host.windows.raid or host.window)
        end) end
        dialog:SetWidth(390);dialog.no:SetText("End & Save");dialog.no:SetWidth(112);dialog.yes:SetWidth(132)
        dialog.no:ClearAllPoints();dialog.no:SetPoint("BOTTOMLEFT",dialog,"BOTTOMLEFT",48,12)
        dialog.yes:ClearAllPoints();dialog.yes:SetPoint("LEFT",dialog.no,"RIGHT",18,0)
        dialog.close:SetScript("OnClick",function()
            Runtime.sessionController:DismissTransition(dialog.contextKey);dialog:Hide();Runtime.RefreshViews()
        end)
        Runtime.transitionPrompt=dialog
    end
    local dialog=Runtime.transitionPrompt
    local message="You left the raid context. Continue this session, or save and end it?"
    dialog.contextKey=contextKey
    dialog:Open(message,function()
        if Runtime.ShowEndedSessionPrompt(Raider.Database.GetRaidAttendance()) then return end
        if Raider.Database.GetRaidAttendance()~=attendance or not Raider.raidSessionDraft then Runtime.CloseSessionPrompts(); return end
        Runtime.ContinueSession(contextKey)
        Runtime.RefreshViews()
    end,function()
        if Runtime.ShowEndedSessionPrompt(Raider.Database.GetRaidAttendance()) then return end
        if Raider.Database.GetRaidAttendance()~=attendance or not Raider.raidSessionDraft then Runtime.CloseSessionPrompts(); return end
        Runtime.OpenView("raid")
        local view=Runtime.GetView("raid")
        if view and view.OpenSaveDialog then view:OpenSaveDialog(contextKey,true) end
    end)
end

local function OpenMasterLoot()
    if Runtime.bossLoot then Runtime.bossLoot.OnLootOpened() end
    return Raider.Modules.MasterLootWindow.Open()
end

local function InstallLootHook()
    if Runtime.lootBinding then Runtime.lootBinding.active=true;return end
    if type(LootFrame_OnEvent)~="function" then return end
    local binding={active=true,original=LootFrame_OnEvent}
    binding.wrapper=function(lootEvent)
        if binding.active and Raider.active and lootEvent=="LOOT_OPENED" and Raider.Services.Raid.IsPlayerLootMaster() then
            local ok,message=pcall(OpenMasterLoot)
            if ok then return end
            Runtime.Print("Master Loot: "..tostring(message))
        end
        return binding.original(lootEvent)
    end
    Runtime.lootBinding=binding;LootFrame_OnEvent=binding.wrapper
end
local function RestoreLootHook()
    local binding=Runtime.lootBinding
    if not binding then return end
    binding.active=false
    if LootFrame_OnEvent==binding.wrapper then LootFrame_OnEvent=binding.original end
    Runtime.lootBinding=nil
end

local eventNames={"PARTY_MEMBERS_CHANGED","PARTY_LEADER_CHANGED","RAID_ROSTER_UPDATE","PLAYER_ENTERING_WORLD","ZONE_CHANGED_NEW_AREA","CHAT_MSG_LOOT"}
local bossLootRaid
local function RefreshBossLoot(reset)
    if Runtime.bossLoot then
        local attendance=Raider.Database.GetRaidAttendance()
        local raid=attendance and (attendance.syncRaidId or attendance.snapshotId)
        local changed=raid~=bossLootRaid
        bossLootRaid=raid
        local enabled=not Runtime.IsTestRaid() and not (attendance and attendance.syncEnded)
            and Raider.Database.GetLootMasterSettings().lmBossOnlyLoot==true
        Runtime.bossLoot.Refresh(enabled,reset or changed)
    end
end
Runtime.RefreshRaidLootSettings=RefreshBossLoot
local function Dispatch()
    if not Raider.active then return end
    Raider.Diagnostics.Count("events")
    if event=="CHAT_MSG_ADDON" then Raider.Modules.RaidSyncRuntime.Receive(arg1,arg2,arg3,arg4);return end
    if event=="PLAYER_REGEN_ENABLED" then if Runtime.raidSync then Runtime.raidSync:RefreshSchedulingPolicy() end;Raider.Modules.RaidSyncRuntime.Wake();return end
    if event~="CHAT_MSG_LOOT" then RefreshBossLoot(event=="PLAYER_ENTERING_WORLD" or event=="ZONE_CHANGED_NEW_AREA") end
    if event=="PARTY_MEMBERS_CHANGED" or event=="PARTY_LEADER_CHANGED" then
        local view=Runtime.views.raid
        if view and view.OnGroupChanged then view:OnGroupChanged() end
        Raider.Modules.RaidSyncRuntime.OnGroupChanged()
    elseif event=="CHAT_MSG_LOOT" then
        local recording,attendance=Runtime.CanRecordRaid()
        if not recording then return end
        local recorded,name=Raider.Services.Raid.RecordLoot(arg1)
        if recorded then Raider.Modules.RaidSyncRuntime.QueueLootRefresh(attendance.syncRaidId,name and {[string.lower(name)]=true}) end
    else
        Runtime.worldContext.Update()
        local view=Runtime.views.raid
        if event=="RAID_ROSTER_UPDATE" and view and view.OnRosterUpdate then view:OnRosterUpdate() end
        if Raider.Modules.RaidSyncRuntime then
            if event=="RAID_ROSTER_UPDATE" then Raider.Modules.RaidSyncRuntime.OnRosterUpdate()
            elseif event=="PLAYER_ENTERING_WORLD" then Raider.Modules.RaidSyncRuntime.OnWorldReady()
            elseif event=="ZONE_CHANGED_NEW_AREA" then Raider.Modules.RaidSyncRuntime.OnWorldReady(true) end
        end
    end
end

function Runtime.Initialize(host)
    if Runtime.cleanupPending then return false,"BootyRaider cleanup is incomplete. Retry Stop before resuming." end
    if host then Runtime.host=host end
    local store=Raider.Database.Ensure()
    if Runtime.initialized then
        if not Raider.active then
            local called,result,reason=pcall(function()
                Raider.active=true
                for _,name in ipairs(eventNames) do Runtime.events:RegisterEvent(name) end
                InstallLootHook()
                RefreshBossLoot()
                Runtime.worldContext.Update()
                if Raider.Modules.RaidSyncRuntime then Raider.Modules.RaidSyncRuntime.Initialize(Runtime) end
                local ready,message=Runtime.nativeRaidTab:Sync()
                if ready==false and message then return false,message end
                return true
            end)
            if not called or result==false then
                local failure=CleanupMessage(reason or result,"BootyRaider could not resume.")
                local cleaned,message=Runtime.OnActivationFailed()
                if not cleaned then failure=failure.." Resume cleanup failed: "..message end
                return false,failure
            end
        end
        return true
    end
    Raider.active=true
    local migrated, result, failure = pcall(Raider.Services.AutoLoot.UpgradeZGExclusions, store)
    if not migrated or result == false then Runtime.Print(failure or result) end
    if Raider.Diagnostics.Wrap and not Runtime.diagnosticsWrapped then
        Raider.Services.Raid.SaveRoster=Raider.Diagnostics.Wrap("Raid roster scan",Raider.Services.Raid.SaveRoster,1)
        Raider.Services.Raid.CaptureRoster=Raider.Diagnostics.Wrap("Raid roster scan",Raider.Services.Raid.CaptureRoster,2)
        Raider.Services.Raid.RecordLoot=Raider.Diagnostics.Wrap("Loot message",Raider.Services.Raid.RecordLoot,3)
        Raider.Services.RaidStatistics.BuildSummary=Raider.Diagnostics.Wrap("Raid summary",Raider.Services.RaidStatistics.BuildSummary,2)
        Raider.Services.CSR.BuildSummary=Raider.Diagnostics.Wrap("CSR model",Raider.Services.CSR.BuildSummary,8)
        Raider.Services.RaidRes.Import=Raider.Diagnostics.Wrap("SR import",Raider.Services.RaidRes.Import,3)
        Raider.Services.RaidRes.BuildSnapshot=Raider.Diagnostics.Wrap("SR snapshot",Raider.Services.RaidRes.BuildSnapshot,1)
        Raider.Modules.RaidManagement.RefreshPage=Raider.Diagnostics.Wrap("Raid refresh",Raider.Modules.RaidManagement.RefreshPage,1)
        Runtime.diagnosticsWrapped=true
    end
    Raider.Database.onRaidAttendanceChanged=function(previous,attendance)
        Raider.Database.EnsureRaidLocalSettings(attendance)
        Raider.Services.Raid.OnRaidAttendanceChanged(previous,attendance)
        if not Raider.pendingRaidSessionId and not Raider.Services.RaidSession.IsSameRecording(previous,attendance) then RefreshBossLoot() end
    end
    Raider.Database.onRaidAttendanceMetadataChanged=Raider.Services.Raid.PreserveLootSession
    Runtime.session=Raider.Services.RaidSession.Create({
        cancelRecovery=function(id) return Runtime.replica.CancelRecovery(id) end,
        beginRecover=function(id,viewEnded,complete) return Runtime.replica.BeginRecover(id,viewEnded,complete) end,
        beginSavedSnapshot=function(id,complete) return Runtime.replica.BeginSavedSnapshot(id,complete) end,
        saveBlocker=function(id) return Runtime.replica.SaveBlocker(id) end,
        reopenRaid=function(id) return Runtime.replica.Reopen(id) end,
        getProjection=function(id) return Runtime.replica.GetProjection(id) end,
        isSessionDeleted=function(id) return Runtime.replica.IsSessionDeleted(id) end,
        canJoinRaid=Raider.Modules.RaidSyncRuntime.CanJoinRaid,
        resumeRaid=function(id)
            local allowed,reason=Raider.Modules.RaidSyncRuntime.CanJoinRaid(id);if not allowed then return false,reason end
            -- Recover validates local unsaved loot and the current session before
            -- publishing a shared reopen. A rejected load must not reopen a raid.
            local recovered,failure=Runtime.replica.Recover(id,true)
            if not recovered then return false,failure end
            if Runtime.replica.GetStatus(id).lifecycle=="ended" then return Runtime.replica.Reopen(id) end
            return recovered
        end,database=Raider.Database,raid=Raider.Services.Raid,raidRes=Raider.Services.RaidRes,
        raidStatistics=Raider.Services.RaidStatistics,testRaid=Raider.Services.TestRaid,now=function() return time() end,
        autoLoot=Raider.Services.AutoLoot,onRaidTypeChanged=function() Raider.OnSettingChanged("lmAutoLootPresets") end})
    Runtime.sessionController=Raider.Modules.RaidSessionController.Create({state=Raider,session=Runtime.session,
        setHistoricalLoaded=function(value) Runtime.historicalLoaded=value and true or false end,
        getHistoricalLoaded=function() return Runtime.historicalLoaded end,
        clearSelection=function() if Runtime.views.raid then Runtime.views.raid:ClearSelection() end end,
        showSavedPopup=function() UI.ShowOpaquePopup("BOOTY_RAIDER_ATTENDANCE_RELOAD") end,
        canStartNewRaid=Runtime.CanStartNewRaid,
    })
    RegisterPrompts()
    Raider.Database.EnsureRaidLocalSettings(Raider.Database.GetRaidAttendance(),true)
    Runtime.sessionController:RestoreActive();ArmRecordingPrompt()
    Runtime.worldContext=Raider.Modules.RaidSession.CreateWorldContextController({
        getAttendance=Raider.Database.GetRaidAttendance,getZone=function() return GetRealZoneText() or "" end,
        getInstanceState=Runtime.GetPhysicalInstanceState,
        hasSession=Raider.Services.RaidRes.HasSession,isSessionDraft=function() return Raider.raidSessionDraft end,
        isHistoricalLoaded=function() return Runtime.historicalLoaded end,
        isTestRaid=Runtime.IsTestRaid,isInRaid=Raider.Services.Raid.IsInRaid,
        getReminderContext=function() return Raider.raidStartReminderContext end,
        setReminderContext=function(value) Raider.raidStartReminderContext=value end,
        getReminderShownContext=function() return Raider.raidStartReminderShownContext end,
        setReminderShownContext=function(value) Raider.raidStartReminderShownContext=value end,
        getContinuedContext=function() return Raider.raidSessionContinuedContext end,
        setContinuedContext=function(value) Raider.raidSessionContinuedContext=value end,
        getSessionTransitionContext=function() return Runtime.sessionController:GetTransitionContext() end,
        setTransitionPending=function(value) Runtime.sessionController:SetTransitionPending(value) end,
        showRaidStartReminder=function() UI.ShowOpaquePopup("BOOTY_RAIDER_START_RAID_REMINDER") end,
        hideRaidStartReminder=function() UI.HideOpaquePopup("BOOTY_RAIDER_START_RAID_REMINDER") end,
        showSessionTransitionPrompt=ShowTransitionPrompt,hideSessionTransitionPrompt=HideTransitionPrompt,
        handleEndedSession=Runtime.ShowEndedSessionPrompt,
        onStableRaid=OfferPendingRecording,
    })
    Runtime.nativeRaidTab=Raider.Modules.NativeRaidTab.Create({
        isEnabled=function() return Raider.active and not Runtime.stoppingNativeContent and Raider.Database.GetSetting("useBootyRaidTab") end,
        ensureDatabase=Raider.Database.Ensure,openRaidInfo=Raider.Modules.RaidInfo.Toggle,closeRaidInfo=Raider.Modules.RaidInfo.CloseOwned,
        openSettings=function() if Runtime.host and Runtime.host.OpenSettings then return Runtime.host.OpenSettings() end end,
    })
    Runtime.events=Runtime.events or UI.CreateContainer("BootyRaiderEvents",UIParent)
    for _,name in ipairs(eventNames) do Runtime.events:RegisterEvent(name) end
    Runtime.events:SetScript("OnEvent",Dispatch)
    Runtime.bossLoot=Raider.Modules.BossLoot.Create()
    RefreshBossLoot()
    InstallLootHook();Runtime.nativeRaidTab:Sync()
    Raider.CompleteRaidSession=Runtime.SaveSession
    Runtime.initialized=true
    if Raider.Modules.RaidSyncRuntime then Raider.Modules.RaidSyncRuntime.Initialize(Runtime) end
    if Runtime.pendingRecordingPrompt then Runtime.worldContext.Update() end
    return true
end
local function SyncNative()
    if not Runtime.nativeRaidTab then return true end
    local ok,result,reason=pcall(Runtime.nativeRaidTab.Sync,Runtime.nativeRaidTab)
    if not ok or result==false then return false,CleanupMessage(reason or result,"Native Raid cleanup refused.") end
    return true
end
local function RestoreNative(reason)
    Runtime.stoppingNativeContent=nil
    local restored,failure=SyncNative()
    if not restored then reason=reason.." Native Raid content could not be restored: "..failure end
    return false,reason
end
local function ReleaseResources()
    local failures={}
    local function Attempt(callback,owner,value)
        local ok,result,reason=pcall(callback,owner,value)
        if not ok or result==false then table.insert(failures,CleanupMessage(reason or result)) end
    end
    Raider.active=false
    if Runtime.bossLoot then Attempt(Runtime.bossLoot.Refresh,false) end
    if Raider.Modules.RaidSyncRuntime then Attempt(Raider.Modules.RaidSyncRuntime.Stop) end
    if Runtime.events then
        for _,name in ipairs(eventNames) do Attempt(Runtime.events.UnregisterEvent,Runtime.events,name) end
    end
    Attempt(RestoreLootHook)
    Attempt(Runtime.CloseSessionPrompts)
    if Runtime.endedSessionPrompt then Runtime.endedSessionPrompt.raidId=nil;Runtime.endedSessionPrompt.endRevision=nil end
    for _,view in pairs(Runtime.views) do
        if view.Stop then Attempt(view.Stop,view) elseif view.Hide then Attempt(view.Hide,view) end
    end
    if table.getn(failures)>0 then return false,table.concat(failures," ") end
    return true
end
function Runtime.OnActivationFailed()
    local failures={}
    Runtime.stoppingNativeContent=true
    local native,reason=SyncNative()
    if not native then table.insert(failures,reason) end
    local released,failure=ReleaseResources()
    if not released then table.insert(failures,failure) end
    local stopped,result,message=pcall(Raider.Modules.MasterLootWindow.Stop)
    if not stopped or result==false then table.insert(failures,CleanupMessage(message or result)) end
    Runtime.stoppingNativeContent=nil
    Runtime.host=nil
    Runtime.cleanupPending=table.getn(failures)>0 or nil
    if Runtime.cleanupPending then return false,table.concat(failures," ") end
    return true
end
function Runtime.Stop()
    if Runtime.cleanupPending and not Runtime.initialized then return Runtime.OnActivationFailed() end
    if Runtime.IsBusy() then return false,"Save or end the active raid and finish loot operations before stopping BootyRaider." end
    if not Runtime.initialized and not Runtime.cleanupPending then return true end
    Runtime.stoppingNativeContent=true
    local native,reason=SyncNative()
    if not native then return RestoreNative(reason) end
    local called,stopped,failure=pcall(Raider.Modules.MasterLootWindow.Stop)
    if not called or stopped==false then return RestoreNative(CleanupMessage(failure or stopped,"Loot cleanup refused.")) end
    local released,message=ReleaseResources()
    local reset,result,resetFailure=pcall(Raider.Services.Raid.ResetLootSession)
    Runtime.stoppingNativeContent=nil
    Runtime.cleanupPending=not released or not reset or result==false or nil
    if not reset or result==false then
        local failure=CleanupMessage(resetFailure or result)
        message=message and message.." "..failure or failure
    end
    if Runtime.cleanupPending then return false,message end
    return true
end
local function ApplySettingChanges(keys)
    if not Runtime.initialized or not Raider.active then return end
    if keys.lmBossOnlyLoot or keys.profile then RefreshBossLoot() end
    if (keys.profile or keys.hideMinimapIcon or keys.raidHeaderBackground)
        and Runtime.host and Runtime.host.standalone and Runtime.host.ApplySettings then Runtime.host.ApplySettings() end
    if Raider.Artwork and (keys.profile or keys.raidWindowBackground or keys.raidWindowHeaderBackground) then
        Raider.Artwork.RefreshWindows()
    end
    local native,autoLoot,csr,statistics=false,false,false,false
    for key in pairs(keys) do
        if (key=="profile" or key=="raidSyncEnabled") and Raider.Modules.RaidSyncRuntime then Raider.Modules.RaidSyncRuntime.RefreshAuthority() end
        if key=="profile" or key=="useBootyRaidTab" or key=="useBootyRaidLogo" or string.find(key,"^nativeRaid") then native=true end
        if key=="profile" or string.find(key,"^lmAutoLoot") then autoLoot=true end
        if key=="profile" or string.find(key,"^csr") then csr=true end
        if key=="profile" or string.find(key,"^raidStats") then statistics=true end
    end
    if native then Runtime.nativeRaidTab:Sync() end
    if autoLoot then Raider.Modules.MasterLootWindow.ApplyAutoLootSetting() end
    local view=Runtime.views.raid
    if view then view:Refresh() end
    if csr and Runtime.views.csr then Runtime.views.csr:Refresh() end
    if statistics and Runtime.views.raidStatistics then Runtime.views.raidStatistics:Refresh() end
    if keys.raidMainBackground then
        local csrView, statisticsView = Runtime.views.csr, Runtime.views.raidStatistics
        if not csr and csrView and csrView.RefreshBackground then csrView.RefreshBackground() end
        if not statistics and statisticsView and statisticsView.RefreshBackground then statisticsView.RefreshBackground() end
    end
end
function Runtime.BeginSettingsBatch()
    Runtime.settingsBatchDepth=(Runtime.settingsBatchDepth or 0)+1
    if not Runtime.pendingSettings then Runtime.pendingSettings={} end
end
function Runtime.EndSettingsBatch(success)
    Runtime.settingsBatchDepth=math.max(0,(Runtime.settingsBatchDepth or 0)-1)
    if Runtime.settingsBatchDepth>0 then return end
    local keys=Runtime.pendingSettings
    Runtime.pendingSettings=nil
    if success==false then return end
    if keys and next(keys) then ApplySettingChanges(keys) end
end
function Raider.OnSettingChanged(key)
    if type(key)~="string" then return end
    if (Runtime.settingsBatchDepth or 0)>0 then Runtime.pendingSettings[key]=true;return end
    ApplySettingChanges({[key]=true})
end
function Runtime.OnSettingsProfileApplied(keys)
    if (Runtime.settingsBatchDepth or 0)>0 then
        for key in pairs(keys or {}) do Runtime.pendingSettings[key]=true end
    else ApplySettingChanges(keys or {profile=true}) end
end
