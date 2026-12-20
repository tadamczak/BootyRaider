local Raider = BootyRaider
local Session = Raider.Modules.RaidSession

function Session.CreateStartDialog(options, controls)
    local UI = Raider.UI.ComponentsAPI
    local inset, width, baseHeight, raidTypeWidth = 9, 300, 176, 144
    local selectedRaidName = "Molten Core"
    local selectedLootPreset = "main"
    local failedCancellationId, failedCancellationToken, failedOperationReason, failedCancellationMessage
    local function CleanupMessage(reason)
        return failedOperationReason .. " Cleanup failed: " .. (reason or "Unable to cancel the pending scan. Please try again.")
    end
    local function RetryFailedCancellation()
        if not failedCancellationId then return true end
        -- Only this dialog's failed rollback is ours to retry. A later session
        -- may already have committed or replaced the original pending handle.
        if Raider.pendingRaidSessionId ~= failedCancellationId or options.getPendingRaidToken
            and options.getPendingRaidToken() ~= failedCancellationToken then
            failedCancellationId, failedCancellationToken, failedOperationReason, failedCancellationMessage = nil, nil, nil, nil
            return true
        end
        local cancelled, reason = options.cancelPendingRaidScan()
        if cancelled == false then
            failedCancellationMessage = CleanupMessage(reason)
            return false, failedCancellationMessage
        end
        failedCancellationId, failedCancellationToken, failedOperationReason, failedCancellationMessage = nil, nil, nil, nil
        return true
    end
    local newRaidDialog
    local function ShowFailure(message)
        local label = newRaidDialog.message
        label:SetText(message or "")
        label:SetTextColor(1, 0.25, 0.2)
        local extraHeight = message and UI.MeasureTextHeight(label, width - inset * 2) + 4 or 0
        newRaidDialog:SetHeight(baseHeight + extraHeight)
        return false, message
    end
    newRaidDialog = UI.CreateTextPrompt("BootyRaiderNewRaidDialog", "Start New Raid", "Raid ID", "Start", function(value)
        local cleaned, cleanupFailure = RetryFailedCancellation()
        if cleaned == false then return ShowFailure(cleanupFailure) end
        value = string.gsub(tostring(value or ""), "^%s+", ""); value = string.gsub(value, "%s+$", "")
        if value == "" then return ShowFailure("Raid ID is required.") end
        if options.raidIdExists(value) then return ShowFailure("This raid ID already exists.") end
        local priorPendingId = Raider.pendingRaidSessionId
        local checked = newRaidDialog.raidSync:GetChecked()
        local started, startFailure = options.startNewRaid(value, selectedRaidName, checked == 1 or checked == true, selectedLootPreset)
        if started == false then
            local message = startFailure or "Finish the current session or scan first."
            if not priorPendingId and Raider.pendingRaidSessionId == value then
                failedCancellationId, failedOperationReason, failedCancellationMessage = value, message, message
                failedCancellationToken = options.getPendingRaidToken and options.getPendingRaidToken()
            end
            return ShowFailure(message)
        end
        local scanned, scanFailure = options.requestRosterScan("raid")
        if scanned == false then
            local message = scanFailure or "The scan could not start. Please try again."
            if options.cancelPendingRaidScan then
                local pendingId = Raider.pendingRaidSessionId
                local cancelled, cancellationFailure = options.cancelPendingRaidScan()
                if cancelled == false then
                    failedCancellationId, failedOperationReason = pendingId, message
                    failedCancellationToken = options.getPendingRaidToken and options.getPendingRaidToken()
                    failedCancellationMessage = CleanupMessage(cancellationFailure)
                    message = failedCancellationMessage
                end
            end
            options.refresh()
            return ShowFailure(message)
        end
        controls.scan:Hide(); controls.status:SetText("Scanning raid...")
        return true
    end)
    UI.Window.StyleProjectDialog(newRaidDialog, "raids")
    if Raider.Artwork then Raider.Artwork.AttachWindow(newRaidDialog) end
    newRaidDialog:SetWidth(width)
    newRaidDialog:SetHeight(baseHeight)
    local title = newRaidDialog.title
    title:ClearAllPoints()
    title:SetPoint("TOPLEFT", newRaidDialog, "TOPLEFT", 7, -6)
    title:SetHeight(18)

    newRaidDialog.raidLabel = UI.CreateLabel(newRaidDialog, nil, "OVERLAY", "GameFontHighlightSmall")
    newRaidDialog.raidLabel:SetText("Raid Type")
    local syncLabel = UI.CreateLabel(newRaidDialog, nil, "OVERLAY", "GameFontHighlightSmall")
    syncLabel:SetText("Enable Raid Sync")
    for _, label in ipairs({newRaidDialog.label, newRaidDialog.raidLabel, syncLabel}) do
        UI.ApplyTextSizeDelta(label, newRaidDialog)
    end
    local labelColumnWidth = math.max(newRaidDialog.label:GetStringWidth(), newRaidDialog.raidLabel:GetStringWidth(), syncLabel:GetStringWidth()) + 8
    local controlLeft = inset + labelColumnWidth
    -- InputBoxTemplate's border extends left of the edit box, while the
    -- 22-unit native checkbox texture has padding inside its frame.
    local inputBorderOutset, checkboxPadding = 5, 3
    newRaidDialog.label:ClearAllPoints()
    newRaidDialog.label:SetPoint("LEFT", newRaidDialog, "TOPLEFT", inset, -44)
    newRaidDialog.edit:ClearAllPoints()
    newRaidDialog.edit:SetPoint("TOPLEFT", newRaidDialog, "TOPLEFT", controlLeft + inputBorderOutset, -34)
    newRaidDialog.edit:SetWidth(width - inset - controlLeft - inputBorderOutset)
    newRaidDialog.message:ClearAllPoints()
    newRaidDialog.message:SetPoint("TOPLEFT", newRaidDialog, "TOPLEFT", inset, -142)
    newRaidDialog.message:SetWidth(width - inset * 2)
    newRaidDialog.accept:ClearAllPoints()
    newRaidDialog.accept:SetPoint("BOTTOMRIGHT", newRaidDialog, "BOTTOMRIGHT", -inset, 8)
    newRaidDialog.cancel:ClearAllPoints()
    newRaidDialog.cancel:SetPoint("RIGHT", newRaidDialog.accept, "LEFT", -8, 0)

    newRaidDialog:SetScript("OnHide", function()
        newRaidDialog.raidPanel:Hide()
        newRaidDialog.lootRulesSelect.panel:Hide()
        local cleaned, message = RetryFailedCancellation()
        if cleaned == false then ShowFailure(message) end
    end)
    local openNewRaidDialog = newRaidDialog.Open
    newRaidDialog.Open = function(self)
        self.raidSync:SetChecked(1)
        selectedLootPreset = "main"
        self.lootRulesSelect:SetText("Main raid")
        openNewRaidDialog(self)
        ShowFailure(failedCancellationMessage)
    end
    newRaidDialog.raidSync = UI.CreateCheckButton(nil, newRaidDialog, "UICheckButtonTemplate")
    newRaidDialog.raidSync:SetWidth(22)
    newRaidDialog.raidSync:SetHeight(22)
    newRaidDialog.raidSync:SetPoint("TOPLEFT", newRaidDialog, "TOPLEFT", controlLeft - checkboxPadding, -116)
    newRaidDialog.raidSync:SetChecked(1)
    newRaidDialog.raidSync.label = syncLabel
    syncLabel:SetPoint("LEFT", newRaidDialog, "TOPLEFT", inset, -127)
    local syncDescription = "Share this raid and its CSR data with authorized officers. Uncheck to keep it local. You can enable synchronization later."
    UI.AttachTooltip(newRaidDialog.raidSync, "Enable Raid Sync", syncDescription, nil, true)
    newRaidDialog.raidSync.labelTooltip = UI.AttachLabelTooltip(newRaidDialog, syncLabel, "Enable Raid Sync", syncDescription, {live=true})
    if UI.WindowStack then UI.WindowStack.SetOwner(newRaidDialog, options.page) end
    newRaidDialog.raidSelect = UI.CreateDropdownButton(newRaidDialog, nil, selectedRaidName, raidTypeWidth)
    newRaidDialog.raidSelect:SetPoint("TOPLEFT", newRaidDialog, "TOPLEFT", controlLeft, -60)
    newRaidDialog.raidLabel:SetPoint("LEFT", newRaidDialog, "TOPLEFT", inset, -72)
    local raidNames = Raider.Services.RaidStatistics.GetRaidNames()
    newRaidDialog.raidPanel = UI.CreateDropdownPanel(newRaidDialog, newRaidDialog.raidSelect, raidTypeWidth, 16 + table.getn(raidNames) * 22, 10)
    local raidNameIndex
    for raidNameIndex = 1, table.getn(raidNames) do
        local option = UI.CreateButton(newRaidDialog.raidPanel, nil, raidNames[raidNameIndex], raidTypeWidth - 16, 20)
        option:SetPoint("TOPLEFT", newRaidDialog.raidPanel, "TOPLEFT", 8, -8 - ((raidNameIndex - 1) * 22)); option.raidName = raidNames[raidNameIndex]
        option:SetScript("OnClick", function() selectedRaidName = this.raidName; newRaidDialog.raidSelect:SetText(selectedRaidName); newRaidDialog.raidPanel:Hide() end)
    end
    local lootRulesLabel, lootRulesSelect = UI.CreateChoiceField({parent=newRaidDialog, x=inset, y=-88,
        label="Loot Rules", font=GameFontHighlightSmall, buttonOffset=labelColumnWidth, width=raidTypeWidth, height=50, firstY=-5, step=22, initialText="Main raid",
        choices={{text="Main raid", value="main"}, {text="PuG", value="pug"}},
        getValue=function() return selectedLootPreset end,
        onSelect=function(value) selectedLootPreset = value end,
    })
    newRaidDialog.lootRulesSelect = lootRulesSelect
    lootRulesLabel:ClearAllPoints()
    lootRulesLabel:SetPoint("LEFT", newRaidDialog, "TOPLEFT", inset, -100)
    local lootRulesClick = lootRulesSelect:GetScript("OnClick")
    lootRulesSelect:SetScript("OnClick", function() newRaidDialog.raidPanel:Hide(); lootRulesClick() end)
    newRaidDialog.raidSelect:SetScript("OnClick", function()
        lootRulesSelect.panel:Hide()
        if newRaidDialog.raidPanel:IsVisible() then newRaidDialog.raidPanel:Hide() else newRaidDialog.raidPanel:Show() end
    end)
    return newRaidDialog
end
