local Raider=BootyRaider
local SyncRuntime={}
Raider.Modules.RaidSyncRuntime=SyncRuntime
local runtime,nextWake,changed,statusChanged,registered,rosterAt,rosterRetry,lastRosterFailure
local statusRefreshAt
local lootRefresh,lootRefreshAt={},nil
local onlineOfficers,worldReadyPending,worldInstance
local groupMembers,groupChanged,inRaidGroup={},nil,false
local transferStarts,transferStartCount,transferOrder={},0,0
local transferLogLimit=100

local function ForgetTransfers(name,id,direction,keepHistory)
    if transferStartCount==0 then return end
    if not name and not id and not direction then
        transferStarts={};transferStartCount=0;transferOrder=0;return
    end
    for key,entry in pairs(transferStarts) do
        if (not name or entry.name==name) and (not id or entry.id==id)
            and (not direction or entry.direction==direction) and (not keepHistory or entry.kind~="history") then
            transferStarts[key]=nil;transferStartCount=transferStartCount-1
        end
    end
end
local function TransferKey(name,id,direction,kind) return name.."\031"..id.."\031"..direction.."\031"..kind end
local function LogTransfer(name,id,direction,phase,kind,count,complete)
    if (kind~="snapshot" and kind~="history") or not id or not name or (direction~="send" and direction~="receive") then return end
    local key=TransferKey(name,id,direction,kind)
    local entry=transferStarts[key]
    if phase=="history-progress" and kind=="history" and entry then
        local amount=count or 1
        entry.confirmed=(entry.confirmed or 0)+amount
        local unit
        if count then unit=entry.confirmed==1 and "change" or "changes"
        else unit=entry.confirmed==1 and "batch confirmed" or "batches confirmed" end
        local action=direction=="send" and "Sent " or "Received "
        local officer=direction=="send" and " to " or " from "
        local subject=runtime.replica.DescribeSyncTransfer(id,kind)
        entry.complete=entry.complete or complete
        local message=(entry.complete and "History complete. " or "")..action..subject..officer..name.." ("..entry.confirmed.." "..unit..")."
        entry.row=runtime.replica.LogSyncProgress(message,entry.row)
        statusChanged=true;SyncRuntime.Wake()
        return
    end
    if phase~="start" or entry and not entry.complete then return end
    if entry then transferStarts[key]=nil;transferStartCount=transferStartCount-1 end
    -- Keep deduplication bounded independently of raid history and peer count.
    if transferStartCount>=transferLogLimit then
        local oldest
        for candidate,entry in pairs(transferStarts) do
            if not oldest or entry.order<transferStarts[oldest].order then oldest=candidate end
        end
        transferStarts[oldest]=nil;transferStartCount=transferStartCount-1
    end
    transferOrder=transferOrder+1;transferStartCount=transferStartCount+1
    local subject=runtime.replica.DescribeSyncTransfer(id,kind)
    local message=direction=="send" and "Preparing "..subject.." for "..name.."." or "Requested "..subject.." from "..name.."."
    local row
    if kind=="history" then row=runtime.replica.LogSyncProgress(message) else runtime.replica.LogSync(message) end
    transferStarts[key]={name=name,id=id,direction=direction,kind=kind,order=transferOrder,row=row}
    statusChanged=true;SyncRuntime.Wake()
end
local maintenance,waitingConfirmation,compactedAt,maintenanceArmed={},{},{},false
local maintenanceJob,maintenanceSeed,maintenanceCursor
local function Now() return type(GetTime)=="function" and GetTime() or time() end
local function RecordLog(id,kind,database) return Raider.Services.RaidAudit.IsLogRecording(id,database) end
local function Combat() return type(UnitAffectingCombat)=="function" and UnitAffectingCombat("player") and true or false end
local function Scope()
    -- A bounded directory refresh temporarily has no snapshot. Membership and
    -- scope are live client facts; officer authority still requires fresh rows.
    local member=type(IsInGuild)=="function" and IsInGuild()
    if member==false or member==0 then return nil end
    local guild=type(GetGuildInfo)=="function" and GetGuildInfo("player")
    if type(guild)~="string" or guild=="" then
        -- The client may report membership before the guild name is ready.
        -- Keep only the paused session identity; this never authorizes traffic.
        return member and runtime and runtime.raidSync and runtime.raidSync.scope or nil
    end
    local realm=type(GetRealmName)=="function" and GetRealmName() or "UnknownRealm"
    return realm.."|"..guild
end
local function DirectoryReady()
    return BootyLib.GuildDirectory and BootyLib.GuildDirectory.GetSnapshot()~=nil
end
local function ConnectionPresence(name)
    if not DirectoryReady() then return nil end
    local member=BootyLib.GuildDirectory.Find(name)
    return member ~= nil and member.online ~= false
end
local function ConnectionActivityChanged()
    local sync=Raider.Modules.RaidSync
    if sync and sync.ConnectionsVisible and sync.ConnectionsVisible() then statusChanged=true;SyncRuntime.Wake() end
end
local function NoticeAuthority(name,scope)
    if not Raider.active or not runtime or scope~=Scope() then return false end
    return Raider.Services.RankPolicy.HasOfficerAuthority(name)
end
local function Authority(name,scope)
    return Raider.Database.GetSetting("raidSyncEnabled")~=false and NoticeAuthority(name,scope)
end
local function LocalAuthority()
    return Raider.Services.RankPolicy.CanManageHistory()
end
function SyncRuntime.WantsDirectory()
    return Raider.active and type(SendAddonMessage)=="function" and Raider.Database.GetSetting("raidSyncEnabled")~=false
end
local function GroupSize()
    local raid=type(GetNumRaidMembers)=="function" and GetNumRaidMembers() or 0
    if raid>0 then return raid,true end
    return type(GetNumPartyMembers)=="function" and GetNumPartyMembers() or 0,false
end
local function RefreshGroupMembers()
    for name in pairs(groupMembers) do groupMembers[name]=nil end
    local count,raid=GroupSize()
    inRaidGroup=raid
    local token=raid and "raid" or "party"
    for index=1,count do
        local name=UnitName(token..index)
        if name then groupMembers[name]=true end
    end
end
function SyncRuntime.CanJoinRaid(id)
    if not runtime or not runtime.replica then return true end
    local count,raid=GroupSize()
    if count==0 then return true end
    local own=runtime.replica.GetJoinedRaidId()
    if own and own~=id then return false,"An active session already exists. Join it from Active raid sessions." end
    local peers=runtime.replica.GetStatus().peers
    if table.getn(peers)==0 then return true end
    local checking,receiving
    for index=1,count do
        local name
        if raid then name=GetRaidRosterInfo(index) else name=UnitName("party"..index) end
        for _,peer in ipairs(peers) do
            if peer.available and peer.name==name then
                if peer.activeRaidId and peer.activeRaidId~=id then
                    local status=runtime.replica.GetStatus(peer.activeRaidId)
                    if not status.lifecycle then receiving=receiving or name
                    elseif status.lifecycle~="ended" and status.lifecycle~="deleted" then
                        local raidName=status.raidName or peer.activeRaidName
                        local sessionName=raidName and ' "'..raidName..'"' or ""
                        return false,"Join the active raid session"..sessionName.." shared by "..name.."."
                    end
                end
                if not id and peer.activeSessionPending then checking=checking or name end
            end
        end
    end
    if receiving then return false,"Waiting for the active raid session shared by "..receiving.." to synchronize." end
    if checking then return false,"Checking the active session with "..checking.."." end
    return true
end
local function MaintenanceReady()
    return maintenanceArmed and (maintenanceJob or maintenanceSeed or next(maintenance)~=nil) and not Combat()
        and not Raider.Services.Raid.IsInRaid()
        and runtime and runtime.replica and not runtime.replica.HasWork()
        and (not runtime.raidSync or not runtime.raidSync:HasWork())
end
local function HasWork()
    return changed or statusChanged or lootRefreshAt or rosterAt or groupChanged or MaintenanceReady() or runtime and runtime.replica and runtime.replica.HasWork()
        or runtime and runtime.raidSync and runtime.raidSync:HasWork()
end
local function QueueMaintenance(id,initial)
    local journal=BootyRaiderDB.raidJournal;local raid=journal and journal.raids[id]
    if raid and (initial or table.getn(raid.operationIds or {})>=(compactedAt[id] or 0)+128) then maintenance[id]=true;maintenanceArmed=true end
end
local function ArmMaintenance()
    for id in pairs(waitingConfirmation) do maintenance[id]=true;waitingConfirmation[id]=nil end
    maintenanceArmed=true
end
local function CompactOne()
    if not MaintenanceReady() then return end
    if maintenanceSeed then
        local id=next(maintenanceSeed,maintenanceCursor);maintenanceCursor=id
        if id then QueueMaintenance(id,true) else maintenanceSeed=nil;maintenanceCursor=nil end
        return
    end
    local id=maintenanceJob and maintenanceJob.raidId or next(maintenance)
    if not id then return end
    local journal=Raider.Services.RaidJournal
    if not maintenanceJob then
        local reason
        local archive=Raider.Services.RaidArchive
        if archive then
            maintenanceJob,reason=archive.Begin(BootyRaiderDB,id,type(time)=="function" and time() or 0)
            if not maintenanceJob and reason=="archive-unchanged" then
                maintenance[id]=nil
                local raid=BootyRaiderDB.raidJournal.raids[id];compactedAt[id]=raid and table.getn(raid.operationIds or {}) or 0
                return
            end
        end
        if not maintenanceJob then maintenanceJob,reason=journal.BeginCompaction(BootyRaiderDB,id,runtime.raidSync and runtime.raidSync:GetConfirmedFrontiers(id)) end
        if not maintenanceJob then
            maintenance[id]=nil
            if reason~="compaction-catchup-pending" and reason~="compaction-reconciliation-pending" then runtime.Print("Raid checkpoint: "..tostring(reason)) end
            return
        end
    end
    local retaining=maintenanceJob.retention
    local done,report,reason
    if retaining then done,report,reason=maintenanceJob:Step(8) else done,report,reason=journal.StepCompaction(maintenanceJob,8) end
    if done and retaining and (reason=="archive-too-recent" or reason=="archive-source-incomplete") then
        maintenanceJob=journal.BeginCompaction(BootyRaiderDB,id,runtime.raidSync and runtime.raidSync:GetConfirmedFrontiers(id));return
    end
    if not done then return end
    maintenanceJob=nil
    if reason=="compaction-source-changed" or reason=="archive-source-changed" then return end -- retry current state after a live mutation
    maintenance[id]=nil
    if reason then runtime.Print("Raid checkpoint: "..tostring(reason));return end
    local state=BootyRaiderDB.raidJournal;local raid=state and state.raids[id]
    compactedAt[id]=raid and table.getn(raid.operationIds or {}) or 0
    if (report.pendingConfirmation or 0)>0 then waitingConfirmation[id]=true end
    if retaining and report.deleted and runtime.raidSync then runtime.raidSync:NotifyChanged(id) end
end
local function HiddenRecording()
    if not runtime or not runtime.replica or not LocalAuthority() then return false end
    local view=runtime.views.raid
    if view and view.page and (view.page:IsVisible() or view.page.lootMasterController and view.page.lootMasterController.IsVisible()) then return false end
    return runtime.CanRecordRaid()
end
function SyncRuntime.Tick()
    if not Raider.active then this:SetScript("OnUpdate",nil);nextWake=nil;return end
    local now=Now();if nextWake and now<nextWake then return end
    -- Wake clears the deadline when client events add work. Until then, avoid
    -- walking peers, queues and maintenance state on every rendered frame.
    if not HasWork() then this:SetScript("OnUpdate",nil);nextWake=nil;return end
    if groupChanged then
        groupChanged=nil
        RefreshGroupMembers()
        if runtime.raidSync then runtime.raidSync:RefreshSchedulingPolicy() end
        statusChanged=true
    end
    -- Local projection and history maintenance can run while transport sleeps.
    if runtime.raidSync and runtime.raidSync:HasWork() then runtime.raidSync:Tick() end
    if rosterAt and now>=rosterAt then
        local retry=rosterRetry
        rosterAt=nil;rosterRetry=nil
        if retry and runtime.HasRosterRetry() or not retry and HiddenRecording() then
            local count,reason=runtime.CaptureActiveRoster()
            if count==nil then
                if reason~="raid-sr-projection-pending" and reason~=lastRosterFailure then
                    runtime.Print("Raid observation retained previous data: "..tostring(reason))
                end
                lastRosterFailure=reason
            else
                lastRosterFailure=nil
                if retry then changed=true end
            end
        end
    end
    runtime.replica.Flush(1)
    CompactOne()
    if lootRefreshAt and now>=lootRefreshAt and not changed then
        for id,names in pairs(lootRefresh) do runtime.RefreshLootViews(id,names);lootRefresh[id]=nil end
        lootRefreshAt=nil
    end
    if changed or statusChanged and (not statusRefreshAt or now>=statusRefreshAt) then
        local refresh=changed;changed=false;statusChanged=false
        statusRefreshAt=now+0.25
        local view=runtime.views.raid
        if view and view.page and view.page:IsVisible() and Raider.Modules.RaidSession.RefreshSyncStatus then Raider.Modules.RaidSession.RefreshSyncStatus(view.page) end
        if refresh then
            lootRefresh={};lootRefreshAt=nil
            runtime.RefreshViews()
        elseif Raider.Modules.RaidSession.RefreshSessionSwitcher then
            Raider.Modules.RaidSession.RefreshSessionSwitcher(true)
        end
        if Raider.Modules.RaidSync then Raider.Modules.RaidSync.RefreshVisible() end
    end
    if runtime.replica.HasWork() then nextWake=now else nextWake=runtime.raidSync and runtime.raidSync:NextWake() end
    if rosterAt and (not nextWake or rosterAt<nextWake) then nextWake=rosterAt end
    if lootRefreshAt and (not nextWake or lootRefreshAt<nextWake) then nextWake=lootRefreshAt end
    if statusChanged and (not nextWake or (statusRefreshAt or now)<nextWake) then nextWake=statusRefreshAt or now end
    if changed or MaintenanceReady() then nextWake=now end
    if not HasWork() then runtime.events:SetScript("OnUpdate",nil);nextWake=nil end
end
local function Update() SyncRuntime.Tick() end
function SyncRuntime.QueueLootRefresh(id,names)
    if not id then return end
    lootRefresh[id]=lootRefresh[id] or {}
    for name in pairs(names or {}) do lootRefresh[id][name]=true end
    lootRefreshAt=lootRefreshAt or Now()+0.05
    SyncRuntime.Wake()
end
function SyncRuntime.OnGroupChanged()
    if runtime and runtime.raidSync and SyncRuntime.WantsDirectory() then groupChanged=true end
    SyncRuntime.Wake()
end
function SyncRuntime.OnRosterUpdate()
    if HiddenRecording() then rosterAt=Now()+0.25
    elseif not rosterRetry then rosterAt=nil end
    SyncRuntime.OnGroupChanged()
end
function SyncRuntime.OnWorldReady(areaChanged)
    if not runtime or not runtime.replica or not SyncRuntime.WantsDirectory() then return false end
    local instance
    local inside,kind,hasInstanceState=runtime.GetPhysicalInstanceState()
    if hasInstanceState then
        instance=inside and inside~=0 and (kind or true) or false
    end
    -- Outdoor zone changes are frequent. The world event also covers clients
    -- without an instance API and lets a reload resume durable work.
    if areaChanged and (worldInstance==nil or instance==nil or instance==worldInstance) then return true end
    worldInstance=instance;worldReadyPending=true
    local ok,reason=SyncRuntime.RefreshAuthority()
    if not ok and (reason=="directory-not-ready" or reason=="guild-scope-unavailable") then
        runtime.RequestHistoryAuthority()
    end
    return ok,reason
end
function SyncRuntime.Wake()
    if runtime and runtime.events and Raider.active and HasWork() then nextWake=nil;runtime.events:SetScript("OnUpdate",Update) end
end
local function Restore(attendance,previous)
    if Raider.pendingRaidSessionId then return false,"Finish or cancel the current raid scan first." end
    if runtime.IsTestRaid() or Raider.Services.Raid.HasPendingReyCoinAward() or Raider.Services.Raid.HasPendingSoftReserveTrade()
        or Raider.Modules.MasterLootWindow.IsBusy and Raider.Modules.MasterLootWindow.IsBusy() then return false,"Finish the current loot action or Test Raid before recovering a session." end
    local database=Raider.Database
    local defaults=database.Ensure()
    if database.GetRaidLocalSettings(attendance)==defaults then
        local ok,settings=pcall(Raider.Services.AutoLoot.CopyRaidPreset,defaults,attendance.raidName,defaults)
        if not ok then return false,tostring(settings) end
        attendance.localRaidSettings=settings
    end
    if previous then
        -- Recovery has validated the destination. Leave only this character's
        -- recording in the source before its attendance editor is replaced.
        local ok,reason=Raider.Services.RaidAudit.Leave(previous)
        if not ok then return false,reason end
        local view=runtime.views.raid
        if view then view:CloseSessionEditors() end
        runtime.PauseRaidRecording()
    end
    Raider.Database.StoreRaidAttendance(attendance)
    runtime.sessionController:RestoreActive();runtime.sessionController:Begin();runtime.historicalLoaded=true
    if attendance.syncEnded then Raider.raidSessionPaused=true;runtime.PauseRaidRecording() end
    runtime.CloseSessionPrompts()
    attendance.syncRecoveryNotice=attendance.syncRecoveryNotice or "Recovered agreed data. Events missed by every recorder cannot be reconstructed."
    runtime.RefreshViews();return true
end
function SyncRuntime.Initialize(owner)
    runtime=owner
    local database=Raider.Database.Ensure()
    maintenanceSeed=database.raidJournal and database.raidJournal.raids;maintenanceCursor=nil;maintenanceArmed=true
    Raider.Services.RaidJournal.SetAuditPolicy(database,RecordLog)
    Raider.Services.RaidJournal.SetReferenceDependencies(database,Raider.Services.RaidAudit.GetSavedReferenceDependencies)
    if not runtime.replica then
        runtime.replica=Raider.Services.RaidReplica.Create({deferReconciliation=true,db=Raider.Database.Ensure(),authorize=LocalAuthority,wake=SyncRuntime.Wake,
            connectionScope=Scope,connectionPresence=ConnectionPresence,connectionPlayer=function() return UnitName("player") end,
            isSyncEnabled=function() return Raider.Database.GetSetting("raidSyncEnabled")~=false end,
            setSyncEnabled=function(enabled) return Raider.Database.SetSetting("raidSyncEnabled",enabled) end,
            recorderAvailable=function(name,id,peers)
                if string.lower(name)==string.lower(UnitName("player") or "") then
                    local active=Raider.Database.GetRaidAttendance()
                    return active and active.syncRaidId==id and runtime.CanRecordRaid(active)
                end
                local member=BootyLib.GuildDirectory.Find(name)
                if not member or member.online==false then return false end
                for _,peer in ipairs(peers) do
                    if string.lower(peer.name)==string.lower(name) and peer.available then return true end
                end
                return false
            end,
            onStatusChanged=function() statusChanged=true;SyncRuntime.Wake() end,
            restore=Restore,onChanged=function(id,names,kind)
                if kind=="loot" then SyncRuntime.QueueLootRefresh(id,names) elseif kind~="recorder" then changed=true end
                QueueMaintenance(id)
            end,
            onAuditChanged=function()
                if Raider.Modules.RaidLog then Raider.Modules.RaidLog.RefreshVisible() end
            end,
            onSessionDeleted=function(previous,id) runtime.OnSessionDeleted(previous,id) end,
            onAttendance=function(previous,attendance)
                Raider.Services.Raid.PreserveLootSession(previous,attendance)
                if attendance.syncEnded then
                    Raider.raidSessionPaused=true;runtime.PauseRaidRecording()
                    runtime.ShowEndedSessionPrompt(attendance)
                elseif runtime.HasRosterRetry(attendance) then
                    rosterRetry=true;rosterAt=rosterAt or Now()+0.25
                    SyncRuntime.Wake()
                end
                local database=Raider.Database
                local identityChanged=previous.syncRaidId~=attendance.syncRaidId
                if identityChanged and database.GetRaidLocalSettings(attendance)==database.Ensure() then
                    database.StoreRaidLocalSettings(attendance,Raider.Services.AutoLoot.CopySettings(database.GetRaidLocalSettings(previous)))
                end
                if not identityChanged and previous.raidName~=attendance.raidName then
                    local settings=database.GetRaidLocalSettings(attendance)
                    database.StoreRaidLocalSettings(attendance,Raider.Services.AutoLoot.CopyRaidPreset(settings,attendance.raidName,database.Ensure()))
                    Raider.OnSettingChanged("lmAutoLootPresets")
                end
                if identityChanged or previous.syncEnded~=attendance.syncEnded then runtime.RefreshRaidLootSettings() end
            end})
    end
    if not registered and type(SendAddonMessage)=="function" then
        runtime.events:RegisterEvent("CHAT_MSG_ADDON");runtime.events:RegisterEvent("PLAYER_REGEN_ENABLED");registered=true
    end
    return SyncRuntime.RefreshAuthority()
end
function SyncRuntime.RefreshAuthority()
    if not runtime or not runtime.replica then return false end
    local scope=Scope()
    local enabled=Raider.Database.GetSetting("raidSyncEnabled")~=false
    if not Raider.active or type(SendAddonMessage)~="function" or not enabled then
        if runtime.raidSync then
            if not enabled then runtime.raidSync:StopByChoice() else runtime.raidSync:Stop("officer-authority-or-messaging-unavailable") end
        end
        worldReadyPending=nil;ForgetTransfers();statusChanged=true;SyncRuntime.Wake();return false
    end
    if runtime.raidSync and runtime.raidSync.scope~=scope then
        runtime.raidSync:Stop("guild-scope-changed");runtime.raidSync=nil;onlineOfficers=nil;ForgetTransfers()
    end
    if not scope then SyncRuntime.Wake();return false,"guild-scope-unavailable" end
    if not DirectoryReady() then
        if runtime.raidSync then runtime.raidSync:RefreshReadiness() end
        SyncRuntime.Wake();return false,"directory-not-ready"
    end
    if not LocalAuthority() then
        if runtime.raidSync then runtime.raidSync:Stop("officer-authority-or-messaging-unavailable") end
        worldReadyPending=nil;ForgetTransfers();SyncRuntime.Wake();return false
    end
    if not runtime.raidSync then
        RefreshGroupMembers()
        local connections=Raider.Services.RaidSyncConnections
        local database=Raider.Database.Ensure()
        runtime.raidSync=Raider.Services.RaidSync.Create({db=Raider.Database.Ensure(),journal=Raider.Services.RaidJournal,
            codec=Raider.Services.RaidSyncCodec,now=Now,actor=function() return UnitName("player") end,scope=Scope,authorize=Authority,
            rttClock=type(GetTime)=="function" and GetTime or nil,authorizeNotice=NoticeAuthority,
            isDirectoryReady=DirectoryReady,
            isOnline=ConnectionPresence,
            raiderVersion=connections.Version(Raider.version),libVersion=connections.Version(BootyLib.version),
            connections=connections.Track(database,Now,time,ConnectionActivityChanged),
            presenceRevision=BootyLib.GuildDirectory.GetGeneration,
            send=function(prefix,text,channel) return SendAddonMessage(prefix,text,channel) end,
            activeRaidId=function() return runtime.replica.GetJoinedRaidId() end,
            isGroupMember=function(name) return groupMembers[name]==true end,
            raidLabel=function(id) return runtime.replica.GetSyncRaidLabel(id) or "with name pending" end,
            describeTransfer=runtime.replica.DescribeSyncTransfer,
            isRaidEnabled=function(id) return runtime.replica.IsRaidSyncEnabled(id) end,
            isSessionDeleted=runtime.replica.IsSessionDeleted,
            getPendingRaidIds=function() return runtime.replica.GetPendingRaidIds() end,
            onRaidCaughtUp=function(id)
                ForgetTransfers(nil,id,"receive",true)
                runtime.replica.OnRaidCaughtUp(id)
            end,
            onRetiredRaidPendingCleared=runtime.replica.OnRetiredRaidPendingCleared,
            priority=function(id)
                local current=Raider.Database.GetRaidAttendance();if current and current.syncRaidId==id then return 1 end
                local record=Raider.Services.RaidJournal.GetRecord(BootyRaiderDB,id,"saved:flags")
                return record and record.value and record.value.csrEnabled and 2 or 3
            end,
            inCombat=Combat,
            backgroundAllowed=function() return not inRaidGroup end,
            validateOperation=Raider.Services.RaidOperations.ValidateOperation,
            validateCheckpoint=Raider.Services.RaidOperations.ValidateCheckpoint,
            stateDependencies=Raider.Services.RaidAudit.GetSavedReferenceDependencies,
            onStateAvailable=function(id,token,source) runtime.replica.OnStateSnapshotApplied(id,source);SyncRuntime.Wake() end,
            onApply=function(operation,reason,source) runtime.replica.OnOperation(operation,reason,false,source) end,
            onConnected=function(name)
                ForgetTransfers(name)
                runtime.replica.LogSync("Connected to "..name..".")
            end,
            onDisconnected=function(name,reason,reported)
                ForgetTransfers(name)
                if not reported then runtime.replica.LogSync("Lost connection to "..name.." ("..tostring(reason or "offline")..").") end
            end,
            onFailure=function(message,reason,name)
                if reason=="source-timeout" or reason=="transfer-timeout" or reason=="send-failed" then ForgetTransfers(name) end
                runtime.replica.LogSync(message);statusChanged=true;SyncRuntime.Wake()
            end,
            onPeerStopped=function(name)
                ForgetTransfers(name);runtime.replica.LogSync(name.." turned off raid synchronization.")
            end,
            onRaidTransfer=LogTransfer,
            onRaidDelivered=function(name,id,count,lastOperationId)
                ArmMaintenance()
                local requestedSnapshot=transferStarts[TransferKey(name,id,"send","snapshot")]
                ForgetTransfers(name,id,"send",true)
                -- A different officer may have completed the same request.
                if requestedSnapshot then
                    local subject=runtime.replica.DescribeSyncTransfer(id,"snapshot")
                    runtime.replica.LogSync(name.." confirmed current data for "..string.gsub(subject," %(snapshot%)$","")..".")
                end
                local operation=count==1 and lastOperationId and Raider.Services.RaidJournal.GetOperation(BootyRaiderDB,lastOperationId)
                if count>0 and (not operation or operation.kind~="raid.observe" and operation.kind~="raid.seed") then
                    runtime.replica.LogSyncRaidUpdates(id,name,"send",count,operation and not operation.compacted and operation or nil)
                end
            end,
            onStatus=function(status)
                statusChanged=true;SyncRuntime.Wake() end})
        runtime.replica.SetTransport(runtime.raidSync)
    end
    local ok,reason=runtime.raidSync:Start()
    if not ok then SyncRuntime.Wake();return false,reason end
    local transport=runtime.raidSync
    transport:RefreshPresence()
    local names={};local added=false;local snapshot=BootyLib.GuildDirectory.GetSnapshot()
    for _,member in ipairs(snapshot and snapshot.members or {}) do
        if member.online~=false and member.name~=UnitName("player") and Authority(member.name,scope) then
            names[member.name]=true
            if (not onlineOfficers or not onlineOfficers[member.name]) and not transport:HasKnownPeer(member.name) then added=true end
        end
    end
    onlineOfficers=names
    if added then transport:Discover() end
    if worldReadyPending then
        worldReadyPending=nil
        RefreshGroupMembers()
        transport:RefreshSchedulingPolicy();transport:RefreshPeerPath()
    end
    SyncRuntime.Wake();return ok,reason
end
function SyncRuntime.Receive(prefix,text,channel,sender)
    local protocol=Raider.Services.RaidSync
    if prefix~=protocol.PREFIX and prefix~=protocol.TURBO_PREFIX and prefix~=protocol.NOTICE_PREFIX then return end
    if runtime and runtime.raidSync then
        local accepted=runtime.raidSync:Receive(prefix,text,channel,sender)
        -- Rejected input reports errors through onFailure/onStatus; unrelated input must
        -- not erase a waiting retry deadline or wake an otherwise idle worker.
        if accepted then statusChanged=true;SyncRuntime.Wake() end
    end
end
function SyncRuntime.Stop()
    if runtime and runtime.raidSync then runtime.raidSync:Stop("disabled") end
    if runtime and runtime.events then
        runtime.events:SetScript("OnUpdate",nil)
        if registered then runtime.events:UnregisterEvent("CHAT_MSG_ADDON");runtime.events:UnregisterEvent("PLAYER_REGEN_ENABLED") end
    end
    onlineOfficers=nil;worldReadyPending=nil;worldInstance=nil;registered=nil;nextWake=nil;rosterAt=nil;rosterRetry=nil;changed=nil;statusChanged=nil;statusRefreshAt=nil;maintenanceArmed=false;lastRosterFailure=nil
    lootRefresh={};lootRefreshAt=nil
    groupMembers={};groupChanged=nil;inRaidGroup=false
    maintenanceJob=nil;maintenanceSeed=nil;maintenanceCursor=nil
    maintenance={};waitingConfirmation={};compactedAt={};ForgetTransfers()
    if Raider.Modules.RaidSync then Raider.Modules.RaidSync.Close() end
end
