local Raider = BootyRaider
local Session = Raider.Modules.RaidSession

function Session.CreateRecordingPrompt(owner)
    local UI = Raider.UI.ComponentsAPI
    local dialog = UI.Window.CreateProjectConfirmation("BootyRaiderLiveLoad", "Resume recording", "Resume recording", "start")
    if Raider.Artwork then Raider.Artwork.AttachWindow(dialog) end
    if UI.WindowStack then UI.WindowStack.SetOwner(dialog, owner) end
    dialog:SetWidth(390); dialog.yes:SetWidth(138)
    dialog.no:ClearAllPoints(); dialog.no:SetPoint("RIGHT", dialog.yes, "LEFT", -8, 0)
    return dialog
end

function Session.AttachSaveActions(options, controls, offerCurrentRaidRefresh, resetIssueAttention)
    local sessionPrompt
    local saveDialog = Raider.UI.ComponentsAPI.CreateContainer("BootyRaiderSaveRaidSessionDialog", UIParent)
    saveDialog:SetWidth(340); saveDialog:SetHeight(250); saveDialog:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
    saveDialog:EnableMouse(true)
    Raider.UI.ComponentsAPI.ApplyInsetSurface(saveDialog, "dialog")
    if saveDialog.SetClampedToScreen then saveDialog:SetClampedToScreen(true) end
    saveDialog.title = Raider.UI.ComponentsAPI.CreateHeading(saveDialog, "", 1, "gold", "save")
    saveDialog.title:SetPoint("TOPLEFT", saveDialog, "TOPLEFT", 18, -17); saveDialog.title:SetText("Save Raid")
    local function CreateSaveCheckbox(label, y)
        local checkbox = Raider.UI.ComponentsAPI.CreateCheckButton(nil, saveDialog, "UICheckButtonTemplate")
        checkbox:SetPoint("TOPLEFT", saveDialog, "TOPLEFT", 18, y); checkbox:SetWidth(22); checkbox:SetHeight(22)
        checkbox.label = Raider.UI.ComponentsAPI.CreateLabel(saveDialog, nil, "OVERLAY", "GameFontHighlightSmall")
        checkbox.label:SetPoint("LEFT", checkbox, "RIGHT", 3, 0); checkbox.label:SetText(label)
        return checkbox
    end
    Raider.UI.ComponentsAPI.Window.StyleProjectDialog(saveDialog)
    if Raider.Artwork then Raider.Artwork.AttachWindow(saveDialog) end
    saveDialog.idLabel=Raider.UI.ComponentsAPI.CreateLabel(saveDialog,nil,"OVERLAY","GameFontHighlightSmall");saveDialog.idLabel:SetPoint("TOPLEFT",saveDialog,"TOPLEFT",18,-42);saveDialog.idLabel:SetText("Raid ID")
    saveDialog.raidId=Raider.UI.ComponentsAPI.CreateFramedEditBox(saveDialog,nil,190);saveDialog.raidId:SetPoint("LEFT",saveDialog.idLabel,"RIGHT",8,0);saveDialog.raidId:SetMaxLetters(80)
    saveDialog.error=Raider.UI.ComponentsAPI.CreateLabel(saveDialog,nil,"OVERLAY","GameFontHighlightSmall");saveDialog.error:SetPoint("TOPLEFT",saveDialog,"TOPLEFT",18,-68);saveDialog.error:SetWidth(264);saveDialog.error:SetTextColor(1,0.35,0.30);saveDialog.error:Hide()
    saveDialog.statistics = CreateSaveCheckbox("Save raid statistics", -88)
    saveDialog.attendance = CreateSaveCheckbox("Save attendance", -116)
    saveDialog.csr = CreateSaveCheckbox("Save CSR", -144)
    saveDialog.endTimeLabel = Raider.UI.ComponentsAPI.CreateLabel(saveDialog,nil,"OVERLAY","GameFontHighlightSmall")
    saveDialog.endTimeLabel:SetPoint("TOPLEFT",saveDialog,"TOPLEFT",18,-70); saveDialog.endTimeLabel:SetText("Raid end time:")
    saveDialog.raidEndTime = Raider.UI.ComponentsAPI.CreateFramedEditBox(saveDialog,nil,180)
    saveDialog.raidEndTime:SetPoint("LEFT",saveDialog.endTimeLabel,"RIGHT",8,0);saveDialog.raidEndTime:SetMaxLetters(19);saveDialog.raidEndTime:SetAutoFocus(false)
    saveDialog.endTimeCheck = CreateSaveCheckbox("Save raid end time", -70)
    local function SyncEndTimeInput()
        local editable = saveDialog.hasEndTime and saveDialog.endTimeCheck:GetChecked()
        Raider.UI.ComponentsAPI.Settings.SetTextFieldEnabled(saveDialog.raidEndTime,editable)
        if saveDialog.hasEndTime and not editable then saveDialog.raidEndTime:SetText(Raider.Services.RaidRes.FormatRaidEndTime(saveDialog.originalEndTime)) end
    end
    saveDialog.endTimeCheck:SetScript("OnClick",SyncEndTimeInput)
    local function SyncAttendanceOption()
        if saveDialog.statistics:GetChecked() then
            saveDialog.attendance:Enable(); saveDialog.attendance.label:SetTextColor(1, 1, 1)
        else
            saveDialog.attendance:Disable(); saveDialog.attendance.label:SetTextColor(0.5, 0.5, 0.5)
        end
    end
    saveDialog.statistics:SetScript("OnClick", SyncAttendanceOption)
    saveDialog.cancel = Raider.UI.ComponentsAPI.CreateButton(saveDialog, nil, "Cancel", 90, 24)
    saveDialog.cancel:SetPoint("BOTTOMLEFT", saveDialog, "BOTTOMLEFT", 12, 12)
    saveDialog.save = Raider.UI.ComponentsAPI.CreateButton(saveDialog, nil, "Save Raid", 112, 24)
    saveDialog.save:SetPoint("BOTTOMRIGHT", saveDialog, "BOTTOMRIGHT", -12, 12)
    local pendingSaveRequest, cancelSaveWait
    local overwriteDialog = Raider.UI.ComponentsAPI.Window.CreateProjectConfirmation("BootyRaiderOverwriteRaid", "Replace Saved Raid", "Replace", "save")
    if Raider.Artwork then Raider.Artwork.AttachWindow(overwriteDialog) end
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(overwriteDialog, saveDialog) end
    saveDialog.overwriteDialog = overwriteDialog
    local function SetWaiting(waiting)
        local UI = Raider.UI.ComponentsAPI
        saveDialog.save:SetText(waiting and "Saving…" or saveDialog.endSession and "End & Save" or "Save")
        UI.SetButtonEnabled(saveDialog.save, not waiting)
        UI.Settings.SetTextFieldEnabled(saveDialog.raidId, not waiting)
        UI.SetButtonEnabled(saveDialog.statistics, not waiting)
        UI.SetButtonEnabled(saveDialog.csr, not waiting)
        UI.SetButtonEnabled(saveDialog.endTimeCheck, not waiting and not saveDialog.endSession)
        if waiting then
            saveDialog.raidId:ClearFocus()
            UI.SetButtonEnabled(saveDialog.attendance, false)
            UI.Settings.SetTextFieldEnabled(saveDialog.raidEndTime, false)
        else
            SyncAttendanceOption()
            SyncEndTimeInput()
        end
    end
    local function CancelPreparedSave()
        if cancelSaveWait then
            cancelSaveWait(); cancelSaveWait=nil
            SetWaiting(false)
        end
        if pendingSaveRequest and options.cancelRaidSave then options.cancelRaidSave(pendingSaveRequest.confirmation) end
        pendingSaveRequest = nil
    end
    options.page.CancelSessionSave = function()
        saveDialog.transitionContext = nil
        CancelPreparedSave(); overwriteDialog:Hide(); saveDialog:Hide()
        saveDialog.attendanceOwner = nil
    end
    local function StopEndedTransition()
        if not Session.HandleEndedSession(options, options.getAttendance()) then return false end
        if sessionPrompt then sessionPrompt:Hide() end
        options.page.CancelSessionSave()
        return true
    end
    local overwriteHide = overwriteDialog:GetScript("OnHide")
    overwriteDialog:SetScript("OnHide", function()
        if overwriteHide then overwriteHide() end
        if not overwriteDialog.accepting then CancelPreparedSave() end
    end)
    overwriteDialog.yes:SetScript("OnClick", function()
        local callback = overwriteDialog.onYes
        overwriteDialog.accepting = true; overwriteDialog:Hide(); overwriteDialog.accepting = nil
        if callback then callback() end
    end)
    local function SaveFailure(message)
        saveDialog.error:SetText(message or "The raid could not be saved."); saveDialog.error:Show()
    end
    local function SubmitSave(request)
        if StopEndedTransition() then return end
        local saved, failure, reconcilingRaid = options.saveRaidSession(request)
        if saved == true then
            saveDialog.transitionContext = nil; saveDialog:Hide()
            return
        end
        if failure=="reconciliation-pending" then
            if reconcilingRaid and options.waitForRaidReconciliation then
                cancelSaveWait=options.waitForRaidReconciliation(reconcilingRaid,function()
                    if pendingSaveRequest~=request then return end
                    cancelSaveWait=nil; SetWaiting(false)
                    SubmitSave(request)
                end)
                if cancelSaveWait then saveDialog.error:Hide(); SetWaiting(true); return end
            end
            failure="Raid data is still being prepared. Try again shortly."
        end
        CancelPreparedSave()
        SaveFailure(failure)
    end
    local saveHide = saveDialog:GetScript("OnHide")
    saveDialog:SetScript("OnHide", function()
        if saveHide then saveHide() end
        CancelPreparedSave(); overwriteDialog:Hide(); saveDialog.attendanceOwner = nil
    end)
    saveDialog.cancel:SetScript("OnClick", function()
        local transitionContext = saveDialog.transitionContext
        saveDialog:Hide()
        saveDialog.transitionContext = nil
        if transitionContext and not StopEndedTransition() then options.page.ShowSessionTransitionPrompt(transitionContext) end
    end)
    saveDialog.save:SetScript("OnClick", function()
        if cancelSaveWait then return end
        if StopEndedTransition() then return end
        local raidId=string.gsub(tostring(saveDialog.raidId:GetText() or ""),"^%s+","");raidId=string.gsub(raidId,"%s+$","")
        if raidId=="" then saveDialog.error:SetText("Raid ID is required.");saveDialog.error:Show();return end
        if not Raider.Services.RaidSession.IsSameRecording(saveDialog.attendanceOwner, options.getAttendance()) then
            SaveFailure("The active raid changed. Reopen Save Raid before saving."); return
        end
        local saveStatistics = saveDialog.statistics:GetChecked() and true or false
        local saveAttendance = saveStatistics and saveDialog.attendance:GetChecked() and true or false
        local saveCSR = saveDialog.csr:GetChecked() and true or false
        local modifyEnd = saveDialog.hasEndTime and saveDialog.endTimeCheck:GetChecked() and true or false
        local endedAt
        if modifyEnd then
            local message
            endedAt,message = Raider.Services.RaidRes.ParseRaidEndTime(saveDialog.raidEndTime:GetText())
            if not endedAt then SaveFailure(message);return end
        end
        CancelPreparedSave()
        local request, exists = options.prepareRaidSave({raidId=raidId,saveRaidStatistics=saveStatistics,saveAttendance=saveAttendance,saveCSR=saveCSR,
            saveRaidEndTime=not saveDialog.hasEndTime and saveDialog.endTimeCheck:GetChecked() and true or false,
            modifyRaidEndTime=modifyEnd,endedAt=endedAt,endSession=saveDialog.endSession})
        if not request then SaveFailure(exists); return end
        pendingSaveRequest = request
        if exists then
            overwriteDialog:Open("Raid with '" .. request.raidId .. "' already exists. Are you sure you want to override it?", function()
                local confirmed = pendingSaveRequest
                if not confirmed then return end
                confirmed.overwrite = true; SubmitSave(confirmed)
            end, CancelPreparedSave)
        else SubmitSave(request) end
    end)
    saveDialog.Open = function(self)
        self.save:SetText(self.endSession and "End & Save" or "Save")
        self.title:SetText(self.endSession and "End & Save" or "Save Raid")
        CancelPreparedSave(); overwriteDialog:Hide()
        local attendance=options.getAttendance and options.getAttendance()
        self.attendanceOwner=attendance
        local flags=attendance and attendance.saveOptions
        self.originalEndTime=attendance and tonumber(attendance.endedAt)
        self.hasEndTime=not self.endSession and self.originalEndTime~=nil
        local offset=self.hasEndTime and 28 or 0
        self:SetHeight(250+offset)
        self.endTimeCheck:ClearAllPoints();self.endTimeCheck:SetPoint("TOPLEFT",self,"TOPLEFT",18,-70-offset)
        self.endTimeCheck.label:SetText(self.endSession and "End session for all officers" or self.hasEndTime and "Modify raid end time" or "Save raid end time")
        self.endTimeCheck:SetChecked(self.endSession or not self.hasEndTime and attendance and not attendance._loadedSnapshotId)
        Raider.UI.ComponentsAPI.SetButtonEnabled(self.endTimeCheck,not self.endSession)
        if self.hasEndTime then self.endTimeLabel:Show();self.raidEndTime:Show() else self.endTimeLabel:Hide();self.raidEndTime:Hide() end
        self.error:ClearAllPoints();self.error:SetPoint("TOPLEFT",self,"TOPLEFT",18,-98-offset);self.error:SetWidth(304);self.error:SetHeight(22)
        self.statistics:ClearAllPoints();self.statistics:SetPoint("TOPLEFT",self,"TOPLEFT",18,-126-offset)
        self.attendance:ClearAllPoints();self.attendance:SetPoint("TOPLEFT",self,"TOPLEFT",18,-154-offset)
        self.csr:ClearAllPoints();self.csr:SetPoint("TOPLEFT",self,"TOPLEFT",18,-182-offset)
        SyncEndTimeInput()
        self.statistics:SetChecked(not flags or flags.saveRaidStatistics); self.attendance:SetChecked(not flags or flags.saveAttendance); self.csr:SetChecked(not flags or flags.saveCSR)
        self.raidId:SetText(attendance and (attendance.snapshotId or (attendance.softReserveImport and attendance.softReserveImport.id)) or "")
        self.error:Hide();SyncAttendanceOption(); self:Show();self.raidId:SetFocus();self.raidId:HighlightText()
    end
    options.page.OpenSaveDialog = function(contextKey, endSession)
        if StopEndedTransition() then return end
        saveDialog.transitionContext=contextKey;saveDialog.endSession=endSession==true;saveDialog:Open()
    end
    saveDialog:Hide()
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.Register(saveDialog, {owner = options.page}) end
    options.page.saveSessionDialog = saveDialog
    controls.export:SetScript("OnClick", function()
        if options.isTestRaid and options.isTestRaid() then return end
        options.page.OpenSaveDialog(nil,false)
    end)
    controls.addStatistics:Hide()
    local leaveDialog = Raider.UI.ComponentsAPI.Window.CreateProjectConfirmation("BootyRaiderLeaveSessionDialog", "Leave Session", "Leave", "quit")
    if Raider.Artwork then Raider.Artwork.AttachWindow(leaveDialog) end
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(leaveDialog, options.page) end
    options.page.quitDialog = leaveDialog
    controls.leave:SetScript("OnClick", function()
        leaveDialog:Open("Leave this session on your character? Other officers can continue. No new snapshot will be created.", function()
            local ok,reason=options.quitRaidSession(true)
            if ok==false then Raider.Runtime.Print(reason or "Could not leave the session.");return end
            resetIssueAttention(options.page);options.refresh()
        end)
    end)
    controls.quit:SetScript("OnClick", function()
        if options.isTestRaid and options.isTestRaid() then options.quitRaidSession(true);options.refresh();return end
        options.page.OpenSaveDialog(nil,true)
    end)

    sessionPrompt = Raider.UI.ComponentsAPI.CreateContainer("BootyRaiderRaidSessionPrompt", UIParent)
    sessionPrompt:SetWidth(390); sessionPrompt:SetHeight(150); sessionPrompt:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
    sessionPrompt:EnableMouse(true)
    Raider.UI.ComponentsAPI.ApplyInsetSurface(sessionPrompt, "dialog")
    if sessionPrompt.SetClampedToScreen then sessionPrompt:SetClampedToScreen(true) end
    local promptTitle = Raider.UI.ComponentsAPI.CreateHeading(sessionPrompt, "", 1, "gold", "raids")
    sessionPrompt.title = promptTitle
    promptTitle:SetPoint("TOPLEFT", sessionPrompt, "TOPLEFT", 18, -16); promptTitle:SetText("Raid session is still active")
    local promptText = Raider.UI.ComponentsAPI.CreateLabel(sessionPrompt, nil, "OVERLAY", "GameFontHighlight")
    promptText:SetPoint("TOPLEFT", promptTitle, "BOTTOMLEFT", 0, -12); promptText:SetWidth(350); promptText:SetJustifyH("LEFT")
    promptText:SetText("You left the raid context. Do you want to continue this session or end and save it?")
    local continueButton = Raider.UI.ComponentsAPI.CreateButton(sessionPrompt, nil, "Continue Session", 132, 24)
    local saveButton = Raider.UI.ComponentsAPI.CreateButton(sessionPrompt, nil, "End & Save", 112, 24)
    saveButton:SetPoint("BOTTOMLEFT", sessionPrompt, "BOTTOMLEFT", 48, 18)
    continueButton:SetPoint("LEFT", saveButton, "RIGHT", 18, 0)
    local closeButton = Raider.UI.ComponentsAPI.CreateWindowButton(sessionPrompt, nil, "close")
    sessionPrompt.close = closeButton
    closeButton:SetPoint("TOPRIGHT", sessionPrompt, "TOPRIGHT", -10, -10)
    Raider.UI.ComponentsAPI.AttachTooltip(closeButton, "Not now", "Keep the session data and pause tracking until you choose what to do.")
    Raider.UI.ComponentsAPI.Window.StyleProjectDialog(sessionPrompt)
    if Raider.Artwork then Raider.Artwork.AttachWindow(sessionPrompt) end
    promptTitle:SetHeight(16); promptTitle:SetJustifyV("MIDDLE")
    promptText:ClearAllPoints(); promptText:SetPoint("TOPLEFT", sessionPrompt.projectDivider, "BOTTOMLEFT", 6, -10)
    promptText:SetPoint("TOPRIGHT", sessionPrompt.projectDivider, "BOTTOMRIGHT", -6, -10)
    promptText:SetHeight(48); promptText:SetJustifyV("TOP")
    sessionPrompt.continueButton, sessionPrompt.saveButton, sessionPrompt.closeButton = continueButton, saveButton, closeButton
    sessionPrompt:Hide()
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.Register(sessionPrompt, {owner = options.page}) end
    continueButton:SetScript("OnClick", function()
        if StopEndedTransition() then return end
        sessionPrompt:Hide()
        if options.continueRaidSession then options.continueRaidSession(sessionPrompt.contextKey) end
    end)
    saveButton:SetScript("OnClick", function()
        if StopEndedTransition() then return end
        sessionPrompt:Hide()
        options.page.OpenSaveDialog(sessionPrompt.contextKey,true)
    end)
    closeButton:SetScript("OnClick", function()
        if StopEndedTransition() then return end
        sessionPrompt:Hide()
        if options.dismissRaidSessionTransition then options.dismissRaidSessionTransition(sessionPrompt.contextKey) end
        options.refresh()
    end)
    options.page.ShowSessionTransitionPrompt = function(contextKey)
        if StopEndedTransition() then return end
        if contextKey and string.find(contextKey, "different-raid-context|", 1, true) == 1 then
            offerCurrentRaidRefresh(contextKey)
            return
        end
        if sessionPrompt:IsVisible() then return end
        sessionPrompt.contextKey = contextKey
        sessionPrompt:Show()
    end
    options.page.HideSessionTransitionPrompt = function() sessionPrompt:Hide() end

    -- The native world event can show this prompt before the Raid view exists.
    -- Keep its pooled window while installing the page-specific callbacks.
    local previousRaidReminder = StaticPopupDialogs["BOOTY_RAIDER_START_RAID_REMINDER"]
    StaticPopupDialogs["BOOTY_RAIDER_START_RAID_REMINDER"] = {
        bootyProjectDecorate = Raider.Artwork and Raider.Artwork.AttachWindow, bootyProjectTitle = "Start Raid", bootyProjectOwner = options.page,
        bootyProjectFrame = previousRaidReminder and previousRaidReminder.bootyProjectFrame,
        text = "You entered a raid instance without an active Raider raid session.",
        button1 = "No", button2 = "Start New Raid",
        OnAccept = function()
            if options.dismissRaidStartReminder then options.dismissRaidStartReminder(options.page.raidStartReminderContext) end
        end,
        OnCancel = function()
            if options.dismissRaidStartReminder then options.dismissRaidStartReminder(options.page.raidStartReminderContext) end
            if options.openRaidManagement then options.openRaidManagement() end
        end,
        timeout = 0, whileDead = 1,
    }
    options.page.ShowRaidStartReminder = function(contextKey)
        options.page.raidStartReminderContext = contextKey
        Raider.UI.ComponentsAPI.ShowOpaquePopup("BOOTY_RAIDER_START_RAID_REMINDER")
    end
    options.page.HideRaidStartReminder = function()
        Raider.UI.ComponentsAPI.HideOpaquePopup("BOOTY_RAIDER_START_RAID_REMINDER")
    end
end
