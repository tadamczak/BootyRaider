local Raider = BootyRaider

Raider.Services = Raider.Services or {}
local RaidSession = {}
Raider.Services.RaidSession = RaidSession

local Session = {}
Session.__index = Session
local maxRaidIdBytes = 80
local presetKeys = {"lmAutoLootExceptions", "lmAutoLootPresets", "lmAutoLootInclusions", "lmAutoLootInclusionPresets"}

-- Dependencies are domain adapters, never UI objects or session flag owners.
-- Keeping their namespaces also preserves instrumentation installed afterward.
function RaidSession.Create(dependencies)
    return setmetatable({ dependencies = dependencies }, Session)
end

function RaidSession.IsSameRecording(previous, current)
    if not previous or not current then return false end
    local syncRaidId = previous.syncRaidId
    return previous == current or type(syncRaidId) == "string" and syncRaidId ~= "" and syncRaidId == current.syncRaidId
end

local function SameSavedState(previous, current)
    if previous == current then return true end
    local journal = Raider.Services.RaidJournal
    return previous ~= nil and current ~= nil and journal and journal.Equal(previous, current)
end

local function RemovedStatisticDestination(dependencies, statistic)
    return statistic and statistic.syncRaidId and dependencies.isSessionDeleted
        and dependencies.isSessionDeleted(statistic.syncRaidId)
end
local removedStatisticMessage = "This Raid ID still belongs to statistics from a removed session. Save under a different Raid ID or delete the previous statistics first."

function Session:RaidIdExists(raidId)
    local dependencies = self.dependencies
    local database = dependencies.database
    if database.HasSoftReserveSnapshot(raidId) then return true end
    if not database.HasRaidStatistic(raidId) then return false end
    local _, _, statistic = database.GetSavedRaidState(raidId)
    -- Removing an active session and its snapshot can leave useful statistics
    -- and CSR behind. They reserve their save destination, not a new session.
    return not RemovedStatisticDestination(dependencies, statistic)
end

function Session:SetRaidType(raidName, expectedAttendance)
    local dependencies = self.dependencies
    local attendance = dependencies.database.GetRaidAttendance()
    if dependencies.testRaid.IsActive() then return false, "End the test raid before editing a saved session." end
    if not dependencies.raidRes.HasSession(attendance) then return false, "Start a raid session first." end
    if attendance ~= expectedAttendance then return false, "The session changed. Select the raid type again." end
    local valid = false
    for _, name in ipairs(dependencies.raidStatistics.GetRaidNames()) do if name == raidName then valid = true end end
    if not valid then return false, "Select an available raid type." end
    if attendance.raidName == raidName then return true end
    local replacement = {}
    for key, value in pairs(attendance) do replacement[key] = value end
    replacement.raidName = raidName
    local database = dependencies.database
    local store = database.Ensure()
    local oldMask, oldExclusions, oldInclusions = store.lmAutoLootPresets, store.lmAutoLootExceptions, store.lmAutoLootInclusions
    local oldInclusionMask=store.lmAutoLootInclusionPresets
    local mask, exclusions, inclusions, inclusionMask = dependencies.autoLoot.GetRaidPreset(raidName, oldExclusions, oldInclusions, store)
    local function Publish(previous, current)
        if database.onRaidAttendanceMetadataChanged then database.onRaidAttendanceMetadataChanged(previous, current) end
        database.StoreRaidAttendance(current)
        if dependencies.onRaidTypeChanged then dependencies.onRaidTypeChanged() end
    end
    -- Publish only after both preset fields and the type have their final values.
    -- Preserve the loot-session owner; a failed refresh restores the same state.
    store.lmAutoLootPresets, store.lmAutoLootExceptions = mask, exclusions
    store.lmAutoLootInclusions = inclusions
    store.lmAutoLootInclusionPresets = inclusionMask or mask
    local function PublishChange()
        Publish(attendance,replacement)
        local audit=Raider.Services.RaidAudit
        if audit then
            local accepted,reason=audit.Commit(replacement,"raid.metadata",{{key="raid:metadata",value=audit.Metadata(replacement)}},{subject=replacement.snapshotId or ""})
            if not accepted then error(reason) end
        end
    end
    local ok, failure = pcall(PublishChange)
    if not ok then
        store.lmAutoLootPresets, store.lmAutoLootExceptions = oldMask, oldExclusions
        store.lmAutoLootInclusions = oldInclusions
        store.lmAutoLootInclusionPresets = oldInclusionMask
        local restored, reason = pcall(Publish, replacement, attendance)
        if not restored then return false, tostring(failure) .. " Restore failed: " .. tostring(reason) end
        return false, tostring(failure)
    end
    self.preparedSave = nil
    return true
end

local function SaveRequest(options, attendance)
    if type(options) ~= "table" then
        local enabled = options and true or false
        options = {saveRaidStatistics = enabled, saveAttendance = enabled, saveCSR = enabled}
    end
    local raidId = options.raidId or attendance and attendance.snapshotId or ""
    if type(raidId) ~= "string" then return nil, "Raid ID must be text." end
    raidId = string.gsub(string.gsub(raidId, "^%s+", ""), "%s+$", "")
    if raidId == "" then return nil, "Raid ID is required." end
    if string.len(raidId) > maxRaidIdBytes or string.find(raidId, "%c") then return nil, "Raid ID must contain at most 80 bytes without control characters." end
    local previousEnd = attendance and tonumber(attendance.endedAt)
    local modifyEnd = options.modifyRaidEndTime == true
    if modifyEnd and not previousEnd then return nil,"This raid does not have an end time to modify." end
    local endedAt = previousEnd
    if modifyEnd then endedAt = tonumber(options.endedAt) end
    if modifyEnd and (not endedAt or endedAt - endedAt ~= 0 or endedAt ~= math.floor(endedAt)) then
        return nil,"Enter a valid raid end time."
    end
    return {raidId = raidId, saveRaidStatistics = options.saveRaidStatistics and true or false,
        saveAttendance = options.saveAttendance and true or false, saveCSR = options.saveCSR and true or false,
        saveRaidEndTime = not previousEnd and options.saveRaidEndTime == true or false,
        modifyRaidEndTime = modifyEnd, endedAt = endedAt, endSession = options.endSession == true}
end

function Session:PrepareSave(options)
    local attendance = self.dependencies.database.GetRaidAttendance()
    if not attendance or self.dependencies.testRaid.IsActive() then return nil, "There is no saved raid session to save." end
    local request, failure = SaveRequest(options, attendance)
    if not request then return nil, failure end
    local canonical, snapshot, statistic = self.dependencies.database.GetSavedRaidState(request.raidId)
    if RemovedStatisticDestination(self.dependencies, statistic) then return nil, removedStatisticMessage end
    request.raidId = canonical or request.raidId
    local confirmation = {attendance = attendance, raidId = request.raidId, snapshot = snapshot, statistic = statistic,
        saveRaidStatistics = request.saveRaidStatistics, saveAttendance = request.saveAttendance, saveCSR = request.saveCSR,
        saveRaidEndTime = request.saveRaidEndTime, modifyRaidEndTime = request.modifyRaidEndTime, endedAt = request.endedAt, endSession = request.endSession}
    self.preparedSave = confirmation
    request.confirmation = confirmation
    return request, canonical ~= nil
end

function Session:CancelPreparedSave(confirmation)
    if self.preparedSave ~= confirmation then return false end
    self.preparedSave = nil
    return true
end

function Session:CaptureActiveRoster(isDraft, requirePhysicalRoster)
    local dependencies = self.dependencies
    if dependencies.testRaid.IsActive() then return dependencies.testRaid.GetRaidMemberCount() end
    local attendance = dependencies.database.GetRaidAttendance()
    if attendance and attendance.syncEnded then return nil,"This session has ended. Reopen it in Raid Sync before recording." end
    local count, failure = dependencies.raid.SaveRoster(requirePhysicalRoster)
    if count == nil then return nil, failure end
    attendance = dependencies.database.GetRaidAttendance()
    if attendance and isDraft() then attendance._sessionDraft = true end
    return count
end

function Session:CapturePendingRaid(getPendingId, getPendingName)
    local dependencies = self.dependencies
    local solo = self.pendingRaid and self.pendingRaid.offline and type(GetNumRaidMembers) == "function" and GetNumRaidMembers() == 0
    local count, attendance
    if solo then
        count, attendance = 0, {members = {}, scannedAt = dependencies.now(), updatedBy = UnitName("player")}
    else count, attendance = dependencies.raid.CaptureRoster(true, true) end
    if count == nil then return nil, attendance end
    if count <= 0 and not solo then return nil, "The physical raid roster is not ready. Retry or cancel the new session." end
    if attendance and getPendingId() then
        attendance.snapshotId = getPendingId()
        attendance.raidName = getPendingName() or attendance.raidName
        attendance.sessionStartedAt = dependencies.now()
        attendance.createdAt = attendance.sessionStartedAt
        attendance.softReserveImport = { id = getPendingId(), origin = "booty", importedAt = dependencies.now(), unmatchedNames = {}, unmatchedReservations = {}, missingNames = {} }
        attendance._sessionDraft = true
        attendance.lootRules = dependencies.database.CopyLootRules(dependencies.database.GetDefaultLootRules())
        if self.pendingRaid and self.pendingRaid.lootPreset == "pug" then
            dependencies.raid.ApplyPuGLootRules(attendance.lootRules)
        end
        attendance.csrPolicy = dependencies.database.GetCSRPolicy()
        attendance.saveOptions = {saveRaidStatistics = true, saveAttendance = true, saveCSR = true}
    end
    dependencies.database.StoreRaidAttendance(attendance)
    return count
end

function Session:BeginPendingRaid(syncEnabled, lootPreset)
    -- This reference is transient, never another durable copy of attendance.
    local database = self.dependencies.database
    local pending = {attendance = database.GetRaidAttendance(), presets = {}, syncEnabled=syncEnabled~=false, lootPreset=lootPreset,
        offline = type(GetNumRaidMembers) == "function" and GetNumRaidMembers() == 0}
    self.pendingRaid = pending
    local index
    for index = 1, table.getn(presetKeys) do pending.presets[presetKeys[index]] = database.GetSetting(presetKeys[index]) end
    self:ClearAttendance()
end

function Session:CapturePendingPreset()
    local pending = self.pendingRaid
    if not pending then return end
    pending.appliedPresets = {}
    local index
    for index = 1, table.getn(presetKeys) do
        pending.appliedPresets[presetKeys[index]] = self.dependencies.database.GetSetting(presetKeys[index])
    end
end

function Session:CommitPendingRaid()
    local attendance=self.dependencies.database.GetRaidAttendance()
    if self.pendingRaid and attendance and Raider.Services.RaidAudit then
        if self.pendingRaid.syncEnabled==false then
            local id=Raider.Services.RaidAudit.EnsureIdentity(attendance)
            local db=Raider.Database.Ensure();db.raidSyncDisabled=db.raidSyncDisabled or {};db.raidSyncDisabled[id]=true
            db.raidSyncPolicyRevision=(db.raidSyncPolicyRevision or 0)+1
        end
        local ok,reason=Raider.Services.RaidAudit.Start(attendance)
        if not ok then return false,reason end
    end
    self.pendingRaid = nil
    return true
end

function Session:CancelPendingRaid()
    local pending = self.pendingRaid
    if pending then
        local database, firstFailure = self.dependencies.database, nil
        if pending.appliedPresets then
            local index
            for index = 1, table.getn(presetKeys) do
                local key = presetKeys[index]
                local current = database.GetSetting(key)
                local retry = pending.failedPresetRestores and pending.failedPresetRestores[key]
                -- A later setting edit has its own owner. Roll back only the
                -- values still belonging to this attempted Start. A setter
                -- may write the old value before its owner refresh throws;
                -- retain that restoration until its effects also succeed.
                if retry and current == pending.presets[key] or pending.presets[key] ~= pending.appliedPresets[key]
                    and current == pending.appliedPresets[key] then
                    local ok, failure = pcall(database.SetSetting, key, pending.presets[key])
                    if not ok then
                        pending.failedPresetRestores = pending.failedPresetRestores or {}
                        pending.failedPresetRestores[key] = true
                        if not firstFailure then firstFailure = tostring(failure) end
                    elseif pending.failedPresetRestores then pending.failedPresetRestores[key] = nil end
                elseif retry then pending.failedPresetRestores[key] = nil
                end
            end
        end
        local ok, failure = pcall(database.StoreRaidAttendance, pending.attendance)
        if not ok and not firstFailure then firstFailure = tostring(failure) end
        if firstFailure then return false, firstFailure end
        self.pendingRaid = nil
    end
    return true
end

function Session:Complete(saveOptions)
    local dependencies = self.dependencies
    local keepSession = false
    if dependencies.testRaid.IsActive() then
        dependencies.testRaid.Stop()
    else
        local attendance = dependencies.database.GetRaidAttendance()
        if not attendance then return false, "There is no raid session to save." end
        local request, failure = SaveRequest(saveOptions, attendance)
        if not request then return false, failure end
        local canonical, snapshot, statistic = dependencies.database.GetSavedRaidState(request.raidId)
        if RemovedStatisticDestination(dependencies, statistic) then return false, removedStatisticMessage end
        request.raidId = canonical or request.raidId
        local confirmation = type(saveOptions) == "table" and saveOptions.confirmation
        local overwrite = type(saveOptions) == "table" and saveOptions.overwrite
        if confirmation or overwrite then
            -- A live projection replaces the attendance table without changing the recording.
            if confirmation ~= self.preparedSave or not confirmation or not RaidSession.IsSameRecording(confirmation.attendance, attendance)
                or confirmation.raidId ~= request.raidId or not SameSavedState(confirmation.snapshot, snapshot) or not SameSavedState(confirmation.statistic, statistic)
                or confirmation.saveRaidStatistics ~= request.saveRaidStatistics or confirmation.saveAttendance ~= request.saveAttendance
                or confirmation.saveCSR ~= request.saveCSR or confirmation.saveRaidEndTime ~= request.saveRaidEndTime
                or confirmation.endSession ~= request.endSession or confirmation.modifyRaidEndTime ~= request.modifyRaidEndTime or confirmation.endedAt ~= request.endedAt then
                self:CancelPreparedSave(confirmation)
                return false, "The raid or save destination changed. Review the save options and try again."
            end
        end
        if canonical and (not confirmation or overwrite ~= true) then return false, "Confirm replacement of the saved raid first." end
        -- Build from a staged owner so failed preparation and cancelled/stale
        -- confirmation never alter the active session or its historical source.
        local staged, key, value = {}, nil, nil
        for key, value in pairs(attendance) do staged[key] = value end
        local sourceId = attendance._loadedSnapshotId or attendance.snapshotId
        local sourceSnapshot, sourceStatistic
        if sourceId then sourceId, sourceSnapshot, sourceStatistic = dependencies.database.GetSavedRaidState(sourceId) end
        local sourceSyncId = sourceSnapshot and sourceSnapshot.syncRaidId or sourceStatistic and sourceStatistic.syncRaidId
        -- Reusing a removed session's visible name does not make its old saved
        -- statistics the source of this new recording's first save.
        if sourceSyncId and attendance.syncRaidId and sourceSyncId ~= attendance.syncRaidId then sourceId = nil end
        local targetSyncId = snapshot and snapshot.syncRaidId or statistic and statistic.syncRaidId
        local copySource
        if sourceId and string.lower(sourceId) ~= string.lower(request.raidId)
            or targetSyncId and targetSyncId ~= attendance.syncRaidId then
            -- Save As creates an independent raid, or replaces the explicitly
            -- confirmed destination. Never rename the source's journal identity.
            copySource = attendance
            staged.syncRaidId = targetSyncId
            if staged.syncRaidId == attendance.syncRaidId then staged.syncRaidId = nil end
        end
        staged.snapshotId, staged._loadedSnapshotId = request.raidId, nil
        local savedAt = dependencies.now()
        local endedAt = (request.endSession or request.saveRaidEndTime) and savedAt or request.endedAt
        local startedAt = tonumber(attendance.sessionStartedAt or attendance.createdAt)
        if endedAt and (not startedAt or endedAt < startedAt or endedAt > savedAt) then
            return false,"Raid end time must be between the raid start and the current time."
        end
        staged.lastSavedAt, staged._sessionDraft = savedAt, nil
        staged.createdAt = tonumber(attendance.createdAt or attendance.sessionStartedAt) or savedAt
        staged.modifiedAt = savedAt
        staged.endedAt = endedAt
        staged.duration = endedAt and endedAt - startedAt or nil
        staged.saveOptions = {saveRaidStatistics = request.saveRaidStatistics, saveAttendance = request.saveAttendance, saveCSR = request.saveCSR}
        local entry
        if request.saveRaidStatistics or request.saveCSR then
            entry = dependencies.raidStatistics.BuildEntry(staged, request)
            if not entry then return false, "Raid statistics could not be prepared." end
        end
        local preparedSnapshot
        if Raider.Services.RaidAudit then
            preparedSnapshot=dependencies.raidRes.BuildSnapshot(staged)
            if not preparedSnapshot then return false,"The raid snapshot could not be prepared." end
            local ok,reason=Raider.Services.RaidAudit.Save(staged,entry,preparedSnapshot,request.endSession,copySource)
            if not ok then return false,reason,reason=="reconciliation-pending" and staged.syncRaidId or nil end
            if entry then entry.syncRaidId=staged.syncRaidId end
            preparedSnapshot.syncRaidId=staged.syncRaidId
        end
        if preparedSnapshot then dependencies.database.StoreSoftReserveSnapshot(preparedSnapshot)
        elseif not dependencies.raidRes.SyncHistory(staged) then return false, "The raid snapshot could not be saved." end
        if entry then dependencies.database.StoreRaidStatistic(entry)
        elseif statistic then
            local removed, reason = dependencies.database.RemoveRaidStatisticForSave(request.raidId, attendance)
            if not removed then return false, reason or "The previous raid statistics could not be removed." end
        end
        self.preparedSave = nil
        if request.endSession then dependencies.database.StoreRaidAttendance(nil)
        else
            staged._sessionDraft = true
            local physical = self.physicalRaid
            if physical and physical.sessionId == attendance.snapshotId and physical.startedAt == attendance.sessionStartedAt then
                -- Save As renames the current recording. Its accepted physical roster remains the same.
                physical.sessionId = staged.snapshotId
            end
            dependencies.database.StoreRaidAttendance(staged)
            keepSession = true
        end
    end
    return true, nil, keepSession
end

local function RestoredRaidId(database, sourceId)
    local candidate, index = nil, 1
    repeat
        local suffix = index == 1 and " (restored)" or " (restored) " .. index
        local length = maxRaidIdBytes - string.len(suffix)
        -- Leave the entire last character out if the byte limit cuts through it.
        local nextByte = string.byte(sourceId, length + 1)
        while nextByte and nextByte >= 128 and nextByte <= 191 and length > 0 do
            length = length - 1
            nextByte = string.byte(sourceId, length + 1)
        end
        candidate = string.sub(sourceId, 1, length) .. suffix
        index = index + 1
    until not database.GetSavedRaidState(candidate)
    return candidate
end

-- Native controllers wait for a bounded projection before publishing the loaded view.
-- The synchronous entry point below remains available to offline/domain tooling.
function Session:BeginLoadSnapshot(snapshotId,onComplete)
    local dependencies=self.dependencies
    if self.loadingSnapshot then return nil,"A raid is already being prepared." end
    local _,snapshot=dependencies.database.GetSavedRaidState(snapshotId)
    if not snapshot then return nil,"The saved raid is no longer available." end
    if not snapshot.syncRaidId or not dependencies.beginRecover then
        local attendance,reason=self:LoadSnapshot(snapshotId);onComplete(attendance,reason);return attendance~=nil,reason
    end
    if dependencies.isSessionDeleted and dependencies.isSessionDeleted(snapshot.syncRaidId) then
        -- Restoring a removed session creates a separate raid through the existing
        -- explicit seed transaction; its history is prepared incrementally first.
        if not dependencies.beginSavedSnapshot then return nil,"Saved raid recovery is unavailable." end
        self.loadingSnapshot=snapshotId
        local started,reason=dependencies.beginSavedSnapshot(snapshot.syncRaidId,function(prepared,failure,id,attendance)
            self.loadingSnapshot=nil
            if not prepared or not attendance then onComplete(nil,failure or "Saved raid recovery failed.");return end
            if dependencies.database.GetRaidAttendance() then onComplete(nil,"Save or end your current session before loading this snapshot.");return end
            if dependencies.canJoinRaid then local ok,error=dependencies.canJoinRaid();if not ok then onComplete(nil,error);return end end
            local name=RestoredRaidId(dependencies.database,prepared.id)
            attendance.snapshotId=name;attendance._loadedSnapshotId=nil;attendance.syncRaidId=nil
            attendance.lastSavedAt=nil;attendance.endedAt=nil;attendance.duration=nil
            local ok,error=Raider.Services.RaidAudit.StartFromSnapshot(attendance)
            if not ok then onComplete(nil,error);return end
            dependencies.database.StoreRaidAttendance(attendance)
            dependencies.raidRes.Reconcile(attendance,attendance);onComplete(attendance)
        end)
        if not started then self.loadingSnapshot=nil end
        return started,reason
    end
    if dependencies.canJoinRaid then local ok,reason=dependencies.canJoinRaid(snapshot.syncRaidId);if not ok then return nil,reason end end
    self.loadingSnapshot=snapshotId
    local function Complete(ok,reason)
        self.loadingSnapshot=nil
        if not ok then onComplete(nil,reason);return end
        local attendance=dependencies.database.GetRaidAttendance()
        if not attendance or attendance.syncRaidId~=snapshot.syncRaidId then onComplete(nil,"The session changed while loading.");return end
        if attendance.syncEnded and dependencies.reopenRaid then
            local opened,failure=dependencies.reopenRaid(snapshot.syncRaidId)
            if not opened then onComplete(nil,failure);return end
            self.loadingSnapshot=snapshotId
            local started,message=dependencies.beginRecover(snapshot.syncRaidId,false,Complete)
            if not started then self.loadingSnapshot=nil;onComplete(nil,message) end
            return
        end
        attendance._loadedSnapshotId=snapshot.id;attendance._sessionDraft=true
        dependencies.database.StoreRaidAttendance(attendance)
        onComplete(attendance)
    end
    local started,reason=dependencies.beginRecover(snapshot.syncRaidId,true,Complete)
    if not started then self.loadingSnapshot=nil end
    return started,reason
end

function Session:LoadSnapshot(snapshotId)
    local dependencies = self.dependencies
    local _, snapshot = dependencies.database.GetSavedRaidState(snapshotId)
    if snapshot then
        local attendance
        if snapshot.syncRaidId and dependencies.isSessionDeleted and dependencies.isSessionDeleted(snapshot.syncRaidId) then
            if dependencies.database.GetRaidAttendance() then return nil,"Save or end your current session before loading this snapshot." end
            if dependencies.canJoinRaid then
                local ok,failure=dependencies.canJoinRaid();if not ok then return nil,failure end
            end
            attendance=dependencies.raidRes.RestoreSnapshot(snapshot,true)
            local name=RestoredRaidId(dependencies.database,snapshot.id)
            attendance.snapshotId=name;attendance._loadedSnapshotId=nil;attendance.syncRaidId=nil
            attendance.lastSavedAt=nil;attendance.endedAt=nil;attendance.duration=nil
            local ok,failure=Raider.Services.RaidAudit.StartFromSnapshot(attendance)
            if not ok then return nil,failure end
            dependencies.database.StoreRaidAttendance(attendance)
        elseif snapshot.syncRaidId and dependencies.getProjection then
            local reason
            if dependencies.canJoinRaid then
                local ok,failure=dependencies.canJoinRaid(snapshot.syncRaidId)
                if not ok then return nil,failure end
            end
            attendance,reason=dependencies.getProjection(snapshot.syncRaidId)
            if not attendance then return nil,reason end
            if attendance.syncEnded and dependencies.resumeRaid then
                local ok,failure=dependencies.resumeRaid(snapshot.syncRaidId)
                if not ok then return nil,failure end
                attendance,reason=dependencies.getProjection(snapshot.syncRaidId)
                if not attendance then return nil,reason end
            end
            attendance._loadedSnapshotId=snapshot.id;attendance._sessionDraft=true
            dependencies.database.StoreRaidAttendance(attendance)
        else attendance=dependencies.raidRes.RestoreSnapshot(snapshot) end
        dependencies.raidRes.Reconcile(attendance, attendance)
        return attendance
    end
    return nil
end

function Session:RestoreActive(onStateResolved)
    local dependencies = self.dependencies
    local attendance = dependencies.database.GetRaidAttendance()
    local importInfo = attendance and attendance.softReserveImport
    local raidId = attendance and (attendance.snapshotId or (importInfo and importInfo.id))
    local restorable = raidId and attendance.sessionStartedAt and type(attendance.members) == "table"
    local ready = restorable and true or false
    local draft = restorable and attendance._sessionDraft and true or false
    if onStateResolved then onStateResolved(ready, draft) end
    if restorable then dependencies.raidRes.Reconcile(attendance, attendance) end
    return attendance, ready, draft
end

function Session:BeginDraft()
    local dependencies = self.dependencies
    local attendance = dependencies.testRaid.IsActive() and dependencies.testRaid.GetAttendance()
        or dependencies.database.GetRaidAttendance()
    if attendance then attendance._sessionDraft = true end
end

function Session:ClearAttendance()
    if self.dependencies.cancelRecovery then self.dependencies.cancelRecovery() end
    self.loadingSnapshot=nil
    self.preparedSave = nil
    self.dependencies.database.StoreRaidAttendance(nil)
end

function Session:Quit(leaveOnly)
    if self.dependencies.cancelRecovery then self.dependencies.cancelRecovery() end
    self.loadingSnapshot=nil
    local dependencies = self.dependencies
    local wasTestRaid = dependencies.testRaid.IsActive()
    if not wasTestRaid and Raider.Services.RaidAudit then
        local attendance=dependencies.database.GetRaidAttendance()
        if attendance then
            local audit=Raider.Services.RaidAudit
            local ok,reason
            if leaveOnly then ok,reason=audit.Leave(attendance) else ok,reason=audit.End(attendance) end
            if not ok then return false,reason end
        end
    end
    dependencies.testRaid.Stop()
    self.preparedSave = nil
    if not wasTestRaid then dependencies.database.StoreRaidAttendance(nil) end
    return true
end

function Session:StartTest()
    self.dependencies.testRaid.Start()
end

local function ClearNames(names)
    local name
    for name in pairs(names) do names[name] = nil end
end

local function CopyMemberNames(names, members, playerName)
    ClearNames(names)
    local index, count = 0, 0
    if not members then return count end
    for index = 1, table.getn(members) do
        local name = members[index].name
        if name then
            name = string.lower(name)
            if name ~= playerName and not names[name] then names[name] = true; count = count + 1 end
        end
    end
    return count
end

local function PhysicalRaid(self)
    if not self.physicalRaid then self.physicalRaid = { reference = {}, current = {}, serial = 0 } end
    return self.physicalRaid
end

function Session:AttachCapturedRoster(count)
    local attendance = self.dependencies.database.GetRaidAttendance()
    if not attendance or not count or count <= 0 then return end
    local physical = PhysicalRaid(self)
    local playerName = type(UnitName) == "function" and UnitName("player") or nil
    playerName = playerName and string.lower(playerName)
    physical.sessionId, physical.startedAt = attendance.snapshotId, attendance.sessionStartedAt
    physical.referenceCount = CopyMemberNames(physical.reference, attendance.members, playerName)
    physical.initialized, physical.left, physical.candidate = true, false, nil
    physical.present, physical.ready = true, true
end

function Session:HasAcceptedPhysicalRaid(attendance)
    local physical = self.physicalRaid
    return attendance and physical and physical.initialized and physical.present and physical.ready
        and not physical.left and not physical.candidate and physical.sessionId == attendance.snapshotId
        and physical.startedAt == attendance.sessionStartedAt and true or false
end

function Session:ResetPhysicalRaid()
    local physical = self.physicalRaid
    if not physical then return end
    ClearNames(physical.reference); ClearNames(physical.current)
    physical.sessionId, physical.startedAt, physical.initialized = nil, nil, false
    physical.left, physical.candidate = false, nil
    physical.present, physical.ready, physical.currentCount, physical.referenceCount = false, false, 0, 0
end

-- The 1.12 client has no physical raid ID. Use observed group departure and
-- overlap with the accepted roster; subgroup/leader changes are not a new raid.
-- Tables are reused, and this is called only by client context events or their
-- existing one-shot confirmation, never an idle poll or a roster capture.
function Session:ReadPhysicalRaid(attendance)
    if type(GetNumRaidMembers) ~= "function" or type(GetRaidRosterInfo) ~= "function" then return nil, false end
    local physical = PhysicalRaid(self)
    local playerName = type(UnitName) == "function" and UnitName("player") or nil
    playerName = playerName and string.lower(playerName)
    if not attendance then self:ResetPhysicalRaid(); return nil, true end
    if not physical.initialized or physical.sessionId ~= attendance.snapshotId or physical.startedAt ~= attendance.sessionStartedAt then
        physical.sessionId, physical.startedAt = attendance.snapshotId, attendance.sessionStartedAt
        physical.referenceCount = CopyMemberNames(physical.reference, attendance.members, playerName)
        physical.initialized, physical.left, physical.candidate = true, false, nil
    end
    local count = GetNumRaidMembers()
    ClearNames(physical.current)
    physical.currentCount = 0
    if type(count) ~= "number" or count ~= count or count < 0 or count > 40 or count ~= math.floor(count) then
        physical.ready = false; return nil, false
    end
    if count == 0 then physical.present = false; physical.ready = true; return nil, true end
    local overlap, seenPlayer = false, false
    physical.present = true
    physical.ready = false
    for index = 1, count do
        local name = GetRaidRosterInfo(index)
        if type(name) ~= "string" or name == "" then return nil, false end
        name = string.lower(name)
        if name == playerName then
            if seenPlayer then return nil, false end
            seenPlayer = true
        else
            if physical.current[name] then return nil, false end
            physical.current[name] = true
            physical.currentCount = physical.currentCount + 1
            if physical.reference[name] then overlap = true end
        end
    end
    physical.ready = GetNumRaidMembers() == count
    if not physical.ready then return nil, false end
    local different = physical.left or (physical.referenceCount > 0 and physical.currentCount > 0 and not overlap)
    if not different then
        if physical.currentCount > 0 then
            ClearNames(physical.reference)
            for name in pairs(physical.current) do physical.reference[name] = true end
            physical.referenceCount = physical.currentCount
        end
        physical.candidate = nil
        return nil, true
    end
    if not physical.candidate then
        physical.serial = physical.serial + 1
        physical.candidate = "different-raid-context|" .. physical.serial
    end
    return physical.candidate, true
end

function Session:GetPhysicalTransition()
    if self.dependencies.testRaid.IsActive() then return nil, true end
    return self:ReadPhysicalRaid(self.dependencies.database.GetRaidAttendance())
end

function Session:ConfirmPhysicalDeparture()
    if self.physicalRaid and not self.physicalRaid.present then self.physicalRaid.left = true end
end

function Session:AcceptPhysicalRaid()
    local physical = self.physicalRaid
    if not physical or not physical.present or not physical.ready then return false end
    ClearNames(physical.reference)
    local name
    for name in pairs(physical.current) do physical.reference[name] = true end
    physical.referenceCount = physical.currentCount
    physical.left, physical.candidate = false, nil
    return true
end
