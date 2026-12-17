local Raider = BootyRaider
local SoftReserve = Raider.Modules.SoftReserve
local Roster = Raider.Modules.RaidRoster

local function ShowItemTooltip()
    if this.itemId then Raider.UI.ComponentsAPI.ShowItemTooltip(this)
    elseif this.itemName then
        Raider.UI.ComponentsAPI.AnchorTooltip(this); GameTooltip:SetText(this.itemName); GameTooltip:Show()
    end
end
local function HideItemTooltip() GameTooltip:Hide() end
local function HandleItemClick() Raider.UI.ComponentsAPI.HandleItemClick(this) end
local warningRowColor = {0.10, 0.085, 0.055}

local function CenterOnScreen(frame)
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
end

local function IsCursorOverFrame(frame)
    if not frame or not frame:IsVisible() or not frame:GetLeft() then return false end
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    x = x / scale; y = y / scale
    return x >= frame:GetLeft() and x <= frame:GetRight() and y >= frame:GetBottom() and y <= frame:GetTop()
end

function SoftReserve.CreateSoftReserveImportDialog(options)
    local inset, footerHeight, statusHeight = 8, 22, 16
    local statusBottom = inset + footerHeight + inset
    local exportTop, editorInset = 97, 6
    local exportBottom = statusBottom + statusHeight + inset
    local dialog
    dialog = Raider.UI.ComponentsAPI.CreateTextEditor("BootyRaiderSoftReserveImport", "Import Soft Reserves", 16000, function(value)
        if options.isTestRaid and options.isTestRaid() then
            local url = dialog.url:GetText() or ""
            if not options.setSrUrl(url) then dialog:SetMessage("SR URL is required.", true); return false end
            options.refresh(); options.printMessage("Test Raid Soft Reserve URL updated.")
            return true
        end
        local result, importError = options.importData(value, dialog.url:GetText() or "")
        if not result then dialog:SetMessage(importError or "The Soft Reserve import failed.", true); return false end
        options.refresh()
        if options.page and options.page.OpenSRReview then options.page.OpenSRReview() end
        options.printMessage("Soft Reserves imported. Matched: " .. result.matched .. ", outside raid: " .. result.unmatched .. ", raid members without SR: " .. result.missing .. ".")
        return true
    end)
    dialog.close = Raider.UI.ComponentsAPI.CreateWindowButton(dialog, nil, "close")
    dialog.close:SetScript("OnClick", function() dialog:Hide() end)
    Raider.UI.ComponentsAPI.Window.StyleProjectDialog(dialog)
    if Raider.Artwork then Raider.Artwork.AttachWindow(dialog) end
    dialog:SetWidth(620); dialog:SetHeight(360); dialog.save:SetText("Import"); dialog.cancel:SetText("Cancel")
    dialog.urlLabel = Raider.UI.ComponentsAPI.CreateLabel(dialog, nil, "OVERLAY", "GameFontNormalSmall")
    dialog.urlLabel:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -36); dialog.urlLabel:SetText("SR URL")
    dialog.url = Raider.UI.ComponentsAPI.CreateFramedEditBox(dialog, nil, 580)
    dialog.url:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -52); dialog.url:SetPoint("TOPRIGHT", dialog, "TOPRIGHT", -8, -52); dialog.url:SetMaxLetters(500)
    dialog.exportLabel = Raider.UI.ComponentsAPI.CreateLabel(dialog, nil, "OVERLAY", "GameFontNormalSmall")
    dialog.exportLabel:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -80); dialog.exportLabel:SetText("RollFor export")
    dialog.exportFrame = Raider.UI.ComponentsAPI.CreateContainer(nil, dialog)
    dialog.exportFrame:SetPoint("TOPLEFT", dialog, "TOPLEFT", inset, -exportTop)
    dialog.exportFrame:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -inset, exportBottom)
    function dialog:ResolveEditorBounds()
        return self.exportFrame, editorInset, -editorInset, self:GetWidth() - 2 * (inset + editorInset),
            self:GetHeight() - exportTop - exportBottom - 2 * editorInset
    end
    Raider.UI.ComponentsAPI.MoveEditorSurface(dialog.scroll, dialog.exportFrame)
    dialog.counter:ClearAllPoints()
    dialog.counter:SetPoint("BOTTOMLEFT", dialog, "BOTTOMLEFT", inset, statusBottom)
    dialog.counter:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -inset, statusBottom)
    dialog.counter:SetHeight(statusHeight)
    dialog.counter:SetJustifyH("LEFT"); dialog.counter:SetJustifyV("MIDDLE")
    local setMessage = dialog.SetMessage
    function dialog:SetMessage(message, isError)
        setMessage(self, message, isError)
        self.counter:Show()
    end
    local openEditor = dialog.Open
    dialog.Open = function(self, value)
        local testMode = options.isTestRaid and options.isTestRaid()
        self.url:SetText(options.getSrUrl() or "")
        if testMode then
            self:SetHeight(175); self.exportLabel:Hide(); self.exportFrame:Hide(); self.scroll:Hide(); self.counter:Hide(); self.save:SetText("Save")
        else
            self:SetHeight(360); self.exportLabel:Show(); self.exportFrame:Show(); self.scroll:Show(); self.counter:Show(); self.save:SetText("Import")
        end
        openEditor(self, testMode and "" or (options.getRollForExport() or value or ""))
        self:RefreshReviewState()
        if testMode then self.url:SetFocus() end
    end
    dialog.cancel:ClearAllPoints(); dialog.cancel:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -86, inset)
    dialog.review = Raider.UI.ComponentsAPI.CreateButton(dialog, nil, "Review custom SR changes", 190, footerHeight)
    dialog.review:SetPoint("BOTTOMLEFT", dialog, "BOTTOMLEFT", inset, inset)
    function dialog:RefreshReviewState()
        local attendance=options.getAttendance and options.getAttendance()
        local pending=not (options.isTestRaid and options.isTestRaid()) and SoftReserve.GetPendingReview(attendance)
        Raider.UI.ComponentsAPI.SetButtonEnabled(self.review,pending and true or false)
    end
    dialog:RefreshReviewState()
    dialog.review:SetScript("OnClick", function()
        dialog:RefreshReviewState()
        if dialog.review:IsEnabled() and options.page and options.page.OpenSRReview then options.page.OpenSRReview() end
    end)
    dialog.save:ClearAllPoints(); dialog.save:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -inset, inset)
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(dialog, options.page) end
    return dialog
end

local function HideWarningDialogs(warning)
    warning.dialog:Hide()
    local fix = warning.fixDialog
    if fix then
        if fix.Close then fix:Close() else fix:Hide() end
    end
end

local function HideWarning(warning)
    if not warning then return end
    warning:Hide()
    HideWarningDialogs(warning)
end

local function CreateReserveListDialog(owner, name, title, width)
    local UI = Raider.UI.ComponentsAPI
    local dialog = UI.CreateReadOnlyDialog(name, title, width, 260, {0.18, 0.08, 0.01})
    UI.Window.StyleProjectDialog(dialog, "warning_triangle")
    if UI.WindowStack then UI.WindowStack.SetOwner(dialog, owner) end
    if Raider.Artwork then Raider.Artwork.AttachWindow(dialog) end
    dialog.ok:ClearAllPoints(); dialog.ok:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -8, 8)
    dialog.description = UI.CreateLabel(dialog, nil, "OVERLAY", "GameFontHighlightSmall")
    dialog.description:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -36)
    dialog.description:SetPoint("TOPRIGHT", dialog, "TOPRIGHT", -8, -36)
    dialog.description:SetHeight(20); dialog.description:SetJustifyH("LEFT"); dialog.description:SetJustifyV("TOP")
    dialog:SetScript("OnShow", function() dialog.dismiss:Hide() end)
    dialog:SetScript("OnHide", function() dialog.dismiss:Hide() end)
    dialog.playerRows = {}
    return dialog
end

local function ReserveWarningLabel(name, attendance, rules, key)
    local caption = SoftReserve.SoftReservePlayerLabel(name, attendance)
    if key ~= "invalidNames" then return caption end
    local member = Raider.Services.RaidRes.FindParticipant(attendance, name)
    if not member then return caption end
    local rankPolicy = Raider.Services.RankPolicy
    local guildRank = member.guildRank and member.guildRank ~= "" and member.guildRank or "Guest"
    local rank = rankPolicy.GetDisplayName(guildRank, rankPolicy.GetMemberLootAlias(member, true))
    local reason = Raider.Services.Raid.HasSoftReserveRights(member, rules)
        and ": HCI item not allowed" or ": no SR rights"
    return caption .. " - " .. rank .. reason
end

local function MeasureReserveRows(_, count) return count * 24 end

local function OpenReserveList(dialog, names, attendance, rules, key, onChecked)
    local UI = Raider.UI.ComponentsAPI
    local count = table.getn(names)
    local bottom = onChecked and 64 or 38
    dialog:SetHeight(math.min(300, math.max(150, 68 + bottom + count * 24)))
    CenterOnScreen(dialog)
    dialog:Open(""); dialog.text:Hide()
    local viewportHeight = dialog:GetHeight() - 60 - bottom
    local fullWidth = dialog:GetWidth() - 16
    local width, contentHeight, overflow, maximum = UI.ResolveScrollLayout(fullWidth, viewportHeight, UI.ScrollGutter, MeasureReserveRows, count)
    local gutter = overflow and UI.ScrollGutter or 0
    dialog.scroll:ClearAllPoints(); dialog.scroll:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -60)
    dialog.scroll:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -8 - gutter, bottom)
    dialog.canvas:SetWidth(width); dialog.canvas:SetHeight(contentHeight)
    UI.LayoutScrollBar(dialog.scrollBar, dialog, 8 + width + UI.ScrollGutter - UI.ScrollBarWidth, -72, viewportHeight - 24)
    if dialog.scroll.UpdateScrollChildRect then dialog.scroll:UpdateScrollChildRect() end
    UI.ApplyScrollRange(dialog.scroll, dialog.scrollBar, maximum)
    for index,name in ipairs(names) do
        local row = dialog.playerRows[index]
        if not row then
            row = UI.CreateButton(dialog.canvas, nil, "", width, 22)
            UI.SetButtonLabelInsets(row, onChecked and 28 or 6, 6)
            if onChecked then
                row.check = UI.CreateCheckButton(nil, row, "UICheckButtonTemplate")
                row.check:SetWidth(20); row.check:SetHeight(20)
                row.check:SetPoint("LEFT", row, "LEFT", 5, 0)
                row.check.label = row.label
            end
            dialog.playerRows[index] = row
        end
        if key == "missingNames" then
            UI.SetAlternatingRowColor(row, BootyRaiderDB.raidListBackgroundColor, index, BootyRaiderDB.raidListOddLightness)
            UI.SetClassicRowShade(row, math.mod(index, 2) == 0, false)
        else UI.SetRowColor(row, warningRowColor, 1) end
        row:ClearAllPoints(); row:SetPoint("TOPLEFT", dialog.canvas, "TOPLEFT", 0, -(index-1)*24)
        row:SetWidth(width); row:SetText(ReserveWarningLabel(name, attendance, rules, key))
        if row.check then
            row.check.playerName = name
            row.check:SetChecked(false)
            UI.BindCheckboxLabel(row.check, onChecked, width - 25)
        end
        row:Show()
    end
    for index=count+1, table.getn(dialog.playerRows) do
        local row = dialog.playerRows[index]
        if row.check then row.check.playerName = nil end
        row:Hide()
    end
end

local function CreateReserveWarning(page, createWarning, refresh, dialogName, dialogTitle)
    local warning = createWarning(page, refresh)
    warning.dialog = CreateReserveListDialog(warning, dialogName, dialogTitle, 430)
    warning.dialog.title:SetTextColor(1, 1, 1)
    warning.dialog.icon = warning.dialog.title.bootyHeadingIcon
    warning.info = Raider.UI.ComponentsAPI.CreateButton(warning, nil, "INFO", 66, 20)
    warning.info:SetPoint("BOTTOMRIGHT", warning, "BOTTOMRIGHT", -8, 6); warning.info:SetFrameLevel(warning:GetFrameLevel() + 2)
    warning.info:SetScript("OnClick", function()
        warning.dialog.title:SetText("|cffffd147Warning:|r " .. (warning.text:GetText() or dialogTitle))
        local attendance = page.getWarningAttendance and page.getWarningAttendance() or page.listRenderer and page.listRenderer.getData()
        local rules = page.getSoftReserveRules and page.getSoftReserveRules()
        local issues = Raider.Services.Raid.GetSoftReserveIssues(attendance, rules)
        local key = warning == page.softReserveWarning and "unmatchedNames" or warning == page.missingSoftReserveWarning and "missingNames" or "invalidNames"
        local names = issues[key] or {}
        local dialog = warning.dialog
        local descriptions = {
            unmatchedNames = "Imported Soft Reserves that are not assigned to a current raid member.",
            missingNames = "Raid participants who have yet to specify a Soft Reserve.",
            invalidNames = "Raid members whose Soft Reserve is excluded by their loot rights.",
        }
        dialog.description:SetText(descriptions[key])
        OpenReserveList(dialog, names, attendance, rules, key)
    end)
    warning:SetScript("OnHide", function() HideWarningDialogs(warning) end)
    return warning
end

function SoftReserve.HideSoftReserveWarnings(page)
    HideWarning(page.softReserveWarning)
    HideWarning(page.missingSoftReserveWarning)
    HideWarning(page.invalidSoftReserveWarning)
    if page.pendingSoftReserveWarning then page.pendingSoftReserveWarning:Hide() end
end

local function CreateInvalidReserveReview(warning, page, getAttendance, refresh)
    local UI = Raider.UI.ComponentsAPI
    local review = CreateReserveListDialog(warning, "BootyRaiderInvalidReserveReview", "Fix Soft Reserves", 480)
    review.description:SetText("Select players allowed to keep their SR without loot rights.")
    review.message = UI.CreateLabel(review, nil, "OVERLAY", "GameFontHighlightSmall")
    review.message:SetPoint("BOTTOMLEFT", review, "BOTTOMLEFT", 8, 34)
    review.message:SetPoint("BOTTOMRIGHT", review, "BOTTOMRIGHT", -8, 34)
    review.message:SetHeight(26); review.message:SetJustifyH("LEFT")
    review.save = review.ok; review.save:SetText("Save")
    review.cancel = UI.CreateButton(review, nil, "Cancel", 74, 22)
    review.cancel:SetPoint("RIGHT", review.save, "LEFT", -8, 0)
    review.cancel:SetScript("OnClick", function() review:Hide() end)
    review.remove = UI.CreateButton(review, nil, "Remove invalid SR", 122, 22)
    review.remove:SetPoint("BOTTOMLEFT", review, "BOTTOMLEFT", 8, 8)

    local function Checked(check)
        if not check.playerName then return end
        review.selected[check.playerName] = check:GetChecked() and true or nil
        UI.SetButtonEnabled(review.save, next(review.selected) ~= nil)
    end
    local function Open()
        local attendance = getAttendance()
        local rules = page.getSoftReserveRules and page.getSoftReserveRules()
        local names = Raider.Services.Raid.GetSoftReserveIssues(attendance, rules).invalidNames
        if not names[1] then return end
        local keys = {"raid:lifecycle", "raid:loot-rules"}
        for _, name in ipairs(names) do table.insert(keys, "sr:" .. string.lower(name)) end
        local audit = Raider.Services.RaidAudit
        review.editBase = audit and audit.CaptureEditBase(attendance, keys)
        review.attendance, review.raidId = attendance, attendance.syncRaidId
        review.names, review.selected = names, {}
        review.message:SetText("")
        UI.SetButtonEnabled(review.save, false)
        OpenReserveList(review, names, attendance, rules, "invalidNames", Checked)
    end
    local function GetSession()
        local attendance = getAttendance()
        if not attendance or attendance ~= review.attendance and (not review.raidId or attendance.syncRaidId ~= review.raidId) then
            review.message:SetText("The raid session changed. Reopen Fix SR.")
            return
        end
        return attendance
    end
    review.save:SetScript("OnClick", function()
        if not review:IsShown() or not next(review.selected) then return end
        local attendance = GetSession()
        if not attendance then return end
        local names = {}
        for _, name in ipairs(review.names) do
            if review.selected[name] then table.insert(names, name) end
        end
        local reserves = Raider.Services.RaidRes
        if review.editBase then
            local keys = {"raid:lifecycle", "raid:loot-rules"}
            for _, name in ipairs(names) do table.insert(keys, "sr:" .. string.lower(name)) end
            local baseline = {raidId=review.raidId, keys=keys, heads={}}
            for _, key in ipairs(keys) do baseline.heads[key] = review.editBase.heads[key] end
            local audit = Raider.Services.RaidAudit
            if not audit.CheckEditBase(baseline) then
                review.message:SetText("SR data changed. Reopen Fix SR to review it.")
                return
            end
            local journal, db = Raider.Services.RaidJournal, Raider.Database.Ensure()
            for _, name in ipairs(names) do
                local record = journal.GetRecord(db, review.raidId, "sr:" .. string.lower(name))
                local member = reserves.FindParticipant(attendance, name)
                if record then
                    local value = record.value
                    local projected = member and audit.SRValue(member, attendance)
                    if projected and value then
                        -- Older records omit fields that the roster projection fills in.
                        if not value.sourceName and projected.sourceName == value.name then projected.sourceName = nil end
                        if value.exception == nil and not projected.exception then projected.exception = nil end
                    end
                    if record.deleted or record.conflicted or not projected or not journal.Equal(value, projected) then
                        review.message:SetText("The selected SR changed. Review it again once synchronization finishes.")
                        return
                    end
                end
            end
        end
        local ok, reason = reserves.AllowInvalidMemberReservations(attendance, names, page.getSoftReserveRules and page.getSoftReserveRules())
        if not ok then review.message:SetText(reason or "The SR exceptions could not be saved."); return end
        review:Hide(); refresh()
    end)
    warning.fix:SetScript("OnClick", Open)
    return review, GetSession
end

function SoftReserve.CreateSoftReserveWarnings(page, clearUnmatched, refresh, getAttendance, createWarning)
    local pending = createWarning(page, refresh)
    page.pendingSoftReserveWarning = pending
    pending.text:SetText("Pending custom SR changes")
    pending.text:ClearAllPoints()
    pending.text:SetPoint("TOPLEFT",pending,"TOPLEFT",15,-36)
    pending.text:SetPoint("TOPRIGHT",pending,"TOPRIGHT",-15,-36)
    pending.text:SetJustifyH("LEFT")
    pending.review=Raider.UI.ComponentsAPI.CreateButton(pending,nil,"Review",82,22)
    pending.review:SetFrameLevel(pending:GetFrameLevel()+2)
    pending.review:SetPoint("BOTTOMRIGHT",pending,"BOTTOMRIGHT",-12,6)
    Raider.UI.ComponentsAPI.SetClassicButtonVariant(pending.review,"red")
    Raider.UI.ComponentsAPI.AttachTooltip(pending.review,"Pending custom SR changes","Review the changes saved before the last import.")
    pending.review:SetScript("OnClick",function() if page.OpenSRReview then page.OpenSRReview() end end)
    page.getWarningAttendance = getAttendance
    page.softReserveWarning = CreateReserveWarning(page, createWarning, refresh, "BootyRaiderSoftReserveWarningDetails", "Soft Reserves outside raid")
    page.softReserveWarning.text:ClearAllPoints(); page.softReserveWarning.text:SetPoint("LEFT", page.softReserveWarning, "LEFT", 9, -5); page.softReserveWarning.text:SetPoint("RIGHT", page.softReserveWarning, "RIGHT", -84, -5)
    page.softReserveWarning.fix = Raider.UI.ComponentsAPI.CreateButton(page.softReserveWarning, nil, "FIX SR", 66, 22)
    Raider.UI.ComponentsAPI.SetClassicButtonVariant(page.softReserveWarning.fix, "red"); Raider.UI.ComponentsAPI.SetClassicButtonVariant(page.softReserveWarning.info, "red")
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(page.softReserveWarning.fix, "fix", 12); Raider.UI.ComponentsAPI.SetClassicButtonIcon(page.softReserveWarning.info, "info", 12)
    page.softReserveWarning.fix:SetPoint("TOPRIGHT", page.softReserveWarning, "TOPRIGHT", -8, -6); page.softReserveWarning.fix:SetHeight(20); page.softReserveWarning.fix:SetFrameLevel(page.softReserveWarning:GetFrameLevel() + 2)
    StaticPopupDialogs["BOOTY_RAIDER_CLEAR_UNMATCHED_SR"] = {
        text = "Remove every unassigned Soft Reserve from the current import? Assigned raid members will not be changed.", button1 = "Remove", button2 = "Cancel",
        OnAccept = function()
            local ok,reason=clearUnmatched(page.listRenderer.getData())
            if not ok then SoftReserve.ReportSoftReserveFailure(reason);return end
            refresh()
        end,
        timeout = 0, whileDead = 1, hideOnEscape = 1,
    }
    local confirmBOOTY_RAIDER_CLEAR_UNMATCHED_SR = Raider.UI.ComponentsAPI.Window.CreateProjectConfirmation("BOOTY_RAIDER_CLEAR_UNMATCHED_SRDialog", "Fix Soft Reserves", "Remove", "fix")
    if Raider.Artwork then Raider.Artwork.AttachWindow(confirmBOOTY_RAIDER_CLEAR_UNMATCHED_SR) end
    page.softReserveWarning.fixDialog = confirmBOOTY_RAIDER_CLEAR_UNMATCHED_SR
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(confirmBOOTY_RAIDER_CLEAR_UNMATCHED_SR, page.softReserveWarning) end
    page.softReserveWarning.fix:SetScript("OnClick", function() local spec=StaticPopupDialogs.BOOTY_RAIDER_CLEAR_UNMATCHED_SR; CenterOnScreen(confirmBOOTY_RAIDER_CLEAR_UNMATCHED_SR); confirmBOOTY_RAIDER_CLEAR_UNMATCHED_SR:Open(spec.text, spec.OnAccept) end)
    page.missingSoftReserveWarning = CreateReserveWarning(page, createWarning, refresh, "BootyRaiderMissingSoftReserveDetails", "Raid members without Soft Reserve")
    page.missingSoftReserveWarning.text:ClearAllPoints(); page.missingSoftReserveWarning.text:SetPoint("LEFT", page.missingSoftReserveWarning, "LEFT", 9, -5); page.missingSoftReserveWarning.text:SetPoint("RIGHT", page.missingSoftReserveWarning, "RIGHT", -84, -5)
    page.missingSoftReserveWarning.fix = Raider.UI.ComponentsAPI.CreateButton(page.missingSoftReserveWarning, nil, "FIX SR", 66, 22)
    Raider.UI.ComponentsAPI.SetClassicButtonVariant(page.missingSoftReserveWarning.fix, "red"); Raider.UI.ComponentsAPI.SetClassicButtonVariant(page.missingSoftReserveWarning.info, "red")
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(page.missingSoftReserveWarning.fix, "fix", 10, 5); Raider.UI.ComponentsAPI.SetClassicButtonIcon(page.missingSoftReserveWarning.info, "info", 10, 5)
    page.missingSoftReserveWarning.fix:SetPoint("TOPRIGHT", page.missingSoftReserveWarning, "TOPRIGHT", -8, -4); page.missingSoftReserveWarning.fix:SetHeight(14); page.missingSoftReserveWarning.fix:SetFrameLevel(page.missingSoftReserveWarning:GetFrameLevel() + 2)
    page.missingSoftReserveWarning.info:ClearAllPoints(); page.missingSoftReserveWarning.info:SetPoint("TOPRIGHT", page.missingSoftReserveWarning, "TOPRIGHT", -8, -21); page.missingSoftReserveWarning.info:SetHeight(14)
    page.missingSoftReserveWarning.ping = Raider.UI.ComponentsAPI.CreateButton(page.missingSoftReserveWarning, nil, "PING", 66, 14)
    Raider.UI.ComponentsAPI.SetClassicButtonVariant(page.missingSoftReserveWarning.ping, "red")
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(page.missingSoftReserveWarning.ping, "ping", 10, 5)
    page.missingSoftReserveWarning.ping:SetPoint("TOPRIGHT", page.missingSoftReserveWarning, "TOPRIGHT", -8, -38); page.missingSoftReserveWarning.ping:SetFrameLevel(page.missingSoftReserveWarning:GetFrameLevel() + 2)
    page.missingSoftReserveWarning.fix:SetScript("OnClick", function() if page.softReserveFixDialog then CenterOnScreen(page.softReserveFixDialog); page.softReserveFixDialog:Open(getAttendance()) end end)
    page.missingSoftReserveWarning.ping:SetScript("OnClick", function() if page.pingMissingSoftReserves then page.pingMissingSoftReserves() end end)
    page.invalidSoftReserveWarning = CreateReserveWarning(page, createWarning, refresh, "BootyRaiderInvalidSoftReserveDetails", "Soft Reserve without loot rights")
    local invalidWarning = page.invalidSoftReserveWarning
    invalidWarning.text:ClearAllPoints(); invalidWarning.text:SetPoint("LEFT", invalidWarning, "LEFT", 9, -5); invalidWarning.text:SetPoint("RIGHT", invalidWarning, "RIGHT", -84, -5)
    invalidWarning.fix = Raider.UI.ComponentsAPI.CreateButton(invalidWarning, nil, "FIX SR", 66, 14)
    invalidWarning.ping = Raider.UI.ComponentsAPI.CreateButton(invalidWarning, nil, "PING", 66, 14)
    Raider.UI.ComponentsAPI.SetClassicButtonVariant(invalidWarning.fix, "red"); Raider.UI.ComponentsAPI.SetClassicButtonVariant(invalidWarning.info, "red"); Raider.UI.ComponentsAPI.SetClassicButtonVariant(invalidWarning.ping, "red")
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(invalidWarning.fix, "fix", 10, 5); Raider.UI.ComponentsAPI.SetClassicButtonIcon(invalidWarning.info, "info", 10, 5); Raider.UI.ComponentsAPI.SetClassicButtonIcon(invalidWarning.ping, "ping", 10, 5)
    invalidWarning.fix:SetPoint("TOPRIGHT", invalidWarning, "TOPRIGHT", -8, -4); invalidWarning.fix:SetFrameLevel(invalidWarning:GetFrameLevel() + 2)
    invalidWarning.info:ClearAllPoints(); invalidWarning.info:SetPoint("TOPRIGHT", invalidWarning, "TOPRIGHT", -8, -21); invalidWarning.info:SetWidth(66); invalidWarning.info:SetHeight(14)
    invalidWarning.ping:SetPoint("TOPRIGHT", invalidWarning, "TOPRIGHT", -8, -38); invalidWarning.ping:SetFrameLevel(invalidWarning:GetFrameLevel() + 2)
    local review, getReviewSession = CreateInvalidReserveReview(invalidWarning, page, getAttendance, refresh)
    invalidWarning.fixDialog = review
    StaticPopupDialogs["BOOTY_RAIDER_CLEAR_INVALID_SR"] = {
        text = "Remove invalid Soft Reserves from raid members?", button1 = "Remove SR", button2 = "Cancel",
        OnAccept = function()
            local count,reason=Raider.Services.RaidRes.ClearInvalidMemberReservations(getAttendance(), page.getSoftReserveRules and page.getSoftReserveRules())
            if count==false or count==nil then SoftReserve.ReportSoftReserveFailure(reason);return end
            if count>0 then review:Hide(); refresh() end
        end,
        timeout = 0, whileDead = 1, hideOnEscape = 1,
    }
    local confirmBOOTY_RAIDER_CLEAR_INVALID_SR = Raider.UI.ComponentsAPI.Window.CreateProjectConfirmation("BOOTY_RAIDER_CLEAR_INVALID_SRDialog", "Fix Soft Reserves", "Remove SR", "fix")
    if Raider.Artwork then Raider.Artwork.AttachWindow(confirmBOOTY_RAIDER_CLEAR_INVALID_SR) end
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(confirmBOOTY_RAIDER_CLEAR_INVALID_SR, review) end
    confirmBOOTY_RAIDER_CLEAR_INVALID_SR:SetWidth(300)
    review.remove:SetScript("OnClick", function()
        local spec = StaticPopupDialogs.BOOTY_RAIDER_CLEAR_INVALID_SR
        CenterOnScreen(confirmBOOTY_RAIDER_CLEAR_INVALID_SR)
        confirmBOOTY_RAIDER_CLEAR_INVALID_SR:Open(spec.text, function()
            if getReviewSession() then spec.OnAccept() end
        end)
    end)
    review:SetScript("OnHide", function()
        review.dismiss:Hide(); confirmBOOTY_RAIDER_CLEAR_INVALID_SR:Hide()
        review.attendance = nil; review.raidId = nil; review.editBase = nil
    end)
    invalidWarning.ping:SetScript("OnClick", function()
        local names = Raider.Services.Raid.GetSoftReserveIssues(getAttendance(), page.getSoftReserveRules and page.getSoftReserveRules()).invalidNames
        if table.getn(names) == 0 then return end
        local sent = Raider.Services.Raid.SendLootMessage("InvalidSR", {players=table.concat(names, ", "), playerNames=names})
        if sent then Raider.Services.Raid.SendLootMessage("InvalidSRNotice") end
    end)
end

function SoftReserve.SoftReservePlayerLabel(name, attendance, reservation)
    local member = reservation
    local function Find(members)
        for _, candidate in ipairs(members or {}) do
            if string.lower(candidate.name or "") == string.lower(name or "") then return candidate end
        end
    end
    member = Raider.Services.RaidRes.FindParticipant(attendance, name) or member
        or Find(attendance and attendance.softReserveImport and attendance.softReserveImport.unmatchedReservations)
    if not member or not (member.classFile or member.class) then
        local roster = Raider.Database and Raider.Database.GetRosterData and Raider.Database.GetRosterData()
        member = Find(roster and roster.members) or member
    end
    local key = string.upper(member and (member.classFile or member.class) or "")
    local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[key] or Raider.UI.ComponentsAPI.Theme.classColors[key]
    if not color then return name or "" end
    return string.format("|cff%02x%02x%02x%s|r", math.floor(color.r*255), math.floor(color.g*255), math.floor(color.b*255), name or "")
end

function SoftReserve.CreateSoftReserveFixDialog(page, applyAssignments, refresh)
    local dismiss = Raider.UI.ComponentsAPI.CreateControl(nil, UIParent)
    dismiss:SetAllPoints(UIParent); dismiss:Hide()
    local dialog = Raider.UI.ComponentsAPI.CreateContainer("BootyRaiderSoftReserveFixDialog", UIParent)
    dialog:SetWidth(700); dialog:SetHeight(430); dialog:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
    dialog:EnableMouse(true); dialog:Hide()
    if dialog.SetClampedToScreen then dialog:SetClampedToScreen(true) end
    Raider.UI.ComponentsAPI.Window.ApplyPanelSurface(dialog, 1, true)
    dialog.title = Raider.UI.ComponentsAPI.CreateHeading(dialog, "", 1, "gold", "fix"); dialog.title:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -16); dialog.title:SetText("Fix Soft Reserve assignments")
    Raider.UI.ComponentsAPI.Window.StyleProjectDialog(dialog)
    if Raider.Artwork then Raider.Artwork.AttachWindow(dialog) end
    dialog.help = Raider.UI.ComponentsAPI.CreateLabel(dialog, nil, "OVERLAY", "GameFontHighlightSmall"); dialog.help:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -36); dialog.help:SetText("Select a choice, then click players, or drag it onto a player.")
    dialog.leftTitle = Raider.UI.ComponentsAPI.CreateLabel(dialog, nil, "OVERLAY", "GameFontNormal"); dialog.leftTitle:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -72); dialog.leftTitle:SetText("Raid members without SR")
    dialog.rightTitle = Raider.UI.ComponentsAPI.CreateLabel(dialog, nil, "OVERLAY", "GameFontNormal"); dialog.rightTitle:SetPoint("TOPLEFT", dialog, "TOPLEFT", 354, -72); dialog.rightTitle:SetText("Available assignments")
    dialog.leftPanel = Raider.UI.ComponentsAPI.CreateContainer(nil, dialog); dialog.leftPanel:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -92); dialog.leftPanel:SetWidth(338); dialog.leftPanel:SetHeight(278)
    dialog.rightPanel = Raider.UI.ComponentsAPI.CreateContainer(nil, dialog); dialog.rightPanel:SetPoint("TOPLEFT", dialog, "TOPLEFT", 354, -92); dialog.rightPanel:SetWidth(338); dialog.rightPanel:SetHeight(278)
    local panels = { dialog.leftPanel, dialog.rightPanel }
    local panelIndex, rowIndex
    for panelIndex = 1, 2 do
        Raider.UI.ComponentsAPI.ApplyInsetSurface(panels[panelIndex], "inset")
        panels[panelIndex]:EnableMouseWheel(true)
    end
    dialog.leftRows = {}; dialog.rightRows = {}; dialog.assignments = {}
    for rowIndex = 1, 12 do
        local left = Raider.UI.ComponentsAPI.CreateButton(dialog.leftPanel, nil, "", 324, 20); left:SetPoint("TOPLEFT", dialog.leftPanel, "TOPLEFT", 7, -7 - ((rowIndex - 1) * 22)); left.label:SetJustifyH("LEFT")
        local right = Raider.UI.ComponentsAPI.CreateButton(dialog.rightPanel, nil, "", 324, 20); right:SetPoint("TOPLEFT", dialog.rightPanel, "TOPLEFT", 7, -7 - ((rowIndex - 1) * 22)); right.label:SetJustifyH("LEFT"); right:RegisterForDrag("LeftButton")
        Raider.UI.ComponentsAPI.SetRowColor(left, warningRowColor, 1); Raider.UI.ComponentsAPI.SetRowColor(right, warningRowColor, 1)
        Raider.UI.ComponentsAPI.SetButtonLabelInsets(left, 6, 6); Raider.UI.ComponentsAPI.SetButtonLabelInsets(right, 6, 6)
        right.itemHit = Raider.UI.ComponentsAPI.CreateControl(nil, right)
        right.itemHit:SetHeight(20); right.itemHit:RegisterForDrag("LeftButton")
        right.itemHit:SetScript("OnEnter", ShowItemTooltip); right.itemHit:SetScript("OnLeave", HideItemTooltip)
        right.itemHit:SetScript("OnClick", HandleItemClick)
        dialog.leftRows[rowIndex] = left; dialog.rightRows[rowIndex] = right
    end
    dialog.save = Raider.UI.ComponentsAPI.CreateButton(dialog, nil, "Save", 78, 22); dialog.save:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -94, 8)
    dialog.message=Raider.UI.ComponentsAPI.CreateLabel(dialog,nil,"OVERLAY","GameFontHighlightSmall")
    dialog.message:SetPoint("TOPLEFT",dialog,"TOPLEFT",8,-374);dialog.message:SetWidth(684);dialog.message:SetHeight(24)
    dialog.message:SetJustifyH("LEFT");dialog.message:SetTextColor(1,0.3,0.3)
    dialog.close = Raider.UI.ComponentsAPI.CreateButton(dialog, nil, "Close", 78, 22); dialog.close:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -8, 8)
    dialog.ghost = Raider.UI.ComponentsAPI.CreateContainer(nil, UIParent); dialog.ghost:SetWidth(260); dialog.ghost:SetHeight(22)
    Raider.UI.ComponentsAPI.ApplyInsetSurface(dialog.ghost, "dropTarget")
    dialog.ghost.text = Raider.UI.ComponentsAPI.CreateLabel(dialog.ghost, nil, "OVERLAY", "GameFontHighlightSmall"); dialog.ghost.text:SetPoint("LEFT", dialog.ghost, "LEFT", 8, 0); dialog.ghost:Hide()
    local function UpdateGhost() local x, y = GetCursorPosition(); local scale = UIParent:GetEffectiveScale(); this:ClearAllPoints(); this:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / scale, y / scale) end

    local function StopDrag() dialog.ghost:SetScript("OnUpdate",nil); dialog.ghost:Hide(); dialog.dragged=nil end
    local function CloseDialog() StopDrag(); dialog.selectedReservation=nil; dialog:Hide(); dismiss:Hide() end
    dialog:SetScript("OnHide",function() StopDrag();dialog.selectedReservation=nil;dismiss:Hide() end)
    dialog.Close = CloseDialog
    local noReserveChoice={name="No Soft Reserve",noReserve=true}
    local function BuildAvailable()
        local used = {}; local _, reservationName
        for _, reservationName in pairs(dialog.assignments) do if type(reservationName)=="string" then used[string.lower(reservationName)] = true end end
        dialog.available = {noReserveChoice}; local count = 1
        for _, reservation in ipairs(dialog.reservations) do
            if not used[string.lower(reservation.name or "")] then count = count + 1; dialog.available[count] = reservation end
        end
    end
    local function RefreshDialog()
        BuildAvailable()
        dialog.leftOffset = math.max(0, math.min(math.max(0, table.getn(dialog.missing) - 12), dialog.leftOffset or 0))
        dialog.rightOffset = math.max(0, math.min(math.max(0, table.getn(dialog.available) - 12), dialog.rightOffset or 0))
        local index
        for index = 1, 12 do
            local memberName = dialog.missing[dialog.leftOffset + index]; local left = dialog.leftRows[index]; left.memberName = memberName
            if memberName then
                local assigned=dialog.assignments[memberName]
                local label=assigned==false and "No Soft Reserve" or assigned and SoftReserve.SoftReservePlayerLabel(assigned,dialog.attendance,dialog.reservationByName and dialog.reservationByName[string.lower(assigned)])
                left.label:SetText(SoftReserve.SoftReservePlayerLabel(memberName,dialog.attendance)..(label and ("  <-  "..label) or ""))
                Raider.UI.ComponentsAPI.SetClassicButtonSelected(left,assigned~=nil);left:Show()
            else left:Hide() end
            local reservation = dialog.available[dialog.rightOffset + index]; local right = dialog.rightRows[index]; right.reservation = reservation
            Raider.UI.ComponentsAPI.SetClassicButtonSelected(right,reservation and reservation==dialog.selectedReservation)
            if reservation and reservation.noReserve then
                right.itemId=nil;right.labelPrefix=nil;right.itemHit.itemId=nil;right.itemHit.itemName=nil;right.itemHit:Hide()
                right.label:SetText("No Soft Reserve");right:Show()
            elseif reservation then
                local reference = reservation.itemIds and reservation.itemIds[1] or nil
                right.itemId = tonumber(reference)
                right.labelPrefix = SoftReserve.SoftReservePlayerLabel(reservation.name, dialog.attendance, reservation) .. "  -  "
                right.label:SetText(right.labelPrefix)
                local inset = math.min(260, right.label:GetStringWidth()) + 6
                local itemText = right.itemId and Raider.UI.ComponentsAPI.GetItemLabel(right.itemId) or reference or "No item"
                right.label:SetText(itemText)
                local itemWidth = math.min(306 - inset, right.label:GetStringWidth())
                right.label:SetText(right.labelPrefix .. itemText)
                right.itemHit.itemId = right.itemId
                right.itemHit.itemName = reference and Raider.Services.ItemReference.Name(reference)
                right.itemHit:ClearAllPoints(); right.itemHit:SetPoint("LEFT", right, "LEFT", inset, 0)
                right.itemHit:SetWidth(math.max(1,itemWidth)); right.itemHit:Show(); right:Show()
            else right.itemId = nil; right.labelPrefix = nil; right.itemHit.itemId=nil;right.itemHit.itemName=nil;right.itemHit:Hide();right:Hide() end
        end
    end
    local function Assign(memberName,reservation)
        if reservation.noReserve then dialog.assignments[memberName]=false
        else dialog.assignments[memberName]=reservation.name;dialog.selectedReservation=nil end
    end
    dialog.leftPanel:SetScript("OnMouseWheel", function() dialog.leftOffset = (dialog.leftOffset or 0) - arg1; RefreshDialog() end)
    dialog.rightPanel:SetScript("OnMouseWheel", function() dialog.rightOffset = (dialog.rightOffset or 0) - arg1; RefreshDialog() end)
    for rowIndex = 1, 12 do
        local left = dialog.leftRows[rowIndex]; left:SetScript("OnClick", function()
            if not this.memberName then return end
            if dialog.selectedReservation then Assign(this.memberName,dialog.selectedReservation)
            elseif dialog.assignments[this.memberName]~=nil then dialog.assignments[this.memberName]=nil end
            RefreshDialog()
        end)
        local right = dialog.rightRows[rowIndex]
        right:SetScript("OnEnter", nil); right:SetScript("OnLeave", HideItemTooltip)
        right:SetScript("OnClick",function()
            if dialog.selectedReservation==this.reservation then dialog.selectedReservation=nil else dialog.selectedReservation=this.reservation end
            RefreshDialog()
        end)
        right:SetScript("OnDragStart", function() if this.reservation then dialog.dragged = this.reservation; dialog.ghost.text:SetText(this.label:GetText() or this.reservation.name); dialog.ghost:SetScript("OnUpdate",UpdateGhost);dialog.ghost:Show() end end)
        right:SetScript("OnDragStop", function()
            dialog.ghost:SetScript("OnUpdate",nil);dialog.ghost:Hide(); if not dialog.dragged then return end
            local targetIndex
            for targetIndex = 1, 12 do local target = dialog.leftRows[targetIndex]; if target.memberName and IsCursorOverFrame(target) then Assign(target.memberName,dialog.dragged); break end end
            dialog.dragged = nil; RefreshDialog()
        end)
    end
    for _, row in ipairs(dialog.rightRows) do
        local owner = row
        for _, script in ipairs({"OnDragStart", "OnDragStop"}) do
            local handler = owner:GetScript(script)
            owner.itemHit:SetScript(script, function() local previous=this; this=owner; handler(); this=previous end)
        end
    end
    dismiss:SetScript("OnClick", CloseDialog); dialog.close:SetScript("OnClick", CloseDialog)
    dialog.save:SetScript("OnClick", function()
        local attendance=dialog.attendance
        if page.getSoftReserveData then attendance=page.getSoftReserveData() end
        if not attendance or attendance~=dialog.attendance and (not dialog.raidId or attendance.syncRaidId~=dialog.raidId) then
            dialog.message:SetText("The raid session changed. Reopen Fix SR.");return
        end
        local audit=Raider.Services.RaidAudit
        if dialog.editBase then
            local baseline={raidId=dialog.editBase.raidId,heads={},keys={"import:sr","raid:lifecycle"}}
            for name in pairs(dialog.assignments) do table.insert(baseline.keys,"sr:"..string.lower(name)) end
            for _,key in ipairs(baseline.keys) do baseline.heads[key]=dialog.editBase.heads[key] end
            if not audit.CheckEditBase(baseline) then dialog.message:SetText("SR data changed. Your choices are kept. Reopen Fix SR.");return end
            local journal,db=Raider.Services.RaidJournal,Raider.Database.Ensure()
            local imported=journal.GetRecord(db,dialog.raidId,"import:sr")
            local ready=not imported or not imported.deleted and journal.Equal(imported.value,audit.ImportValue(attendance.softReserveImport))
            for name in pairs(dialog.assignments) do
                local record=journal.GetRecord(db,dialog.raidId,"sr:"..string.lower(name))
                local member
                for _,candidate in ipairs(attendance.members or {}) do if string.lower(candidate.name)==string.lower(name) then member=candidate;break end end
                if not member then dialog.message:SetText("This player is no longer in the raid. Reopen Fix SR.");return end
                if table.getn(member.srItemIds or {})>0 then dialog.message:SetText("This player already has an SR. Reopen Fix SR.");return end
                if record and (record.deleted or not journal.Equal(record.value,audit.SRValue(member,attendance))) then ready=false end
            end
            if not ready then dialog.message:SetText("New SR updates are loading. Try Save again.");return end
        end
        local ok,reason=applyAssignments(attendance, dialog.assignments)
        if not ok then dialog.message:SetText(reason or "SR assignments could not be saved.");return end
        CloseDialog();refresh()
    end)
    dialog.Open = function(self, attendance)
        self.message:SetText("")
        local importInfo = attendance and attendance.softReserveImport
        if not importInfo or not importInfo.missingNames or not importInfo.unmatchedReservations then return end
        self.attendance = attendance; self.importInfo = importInfo; self.missing = Raider.Services.RaidRes.GetMissingNames(attendance); self.assignments = {}; self.selectedReservation=nil;self.dragged=nil;self.leftOffset = 0; self.rightOffset = 0
        self.raidId=attendance.syncRaidId
        local keys={"import:sr","raid:lifecycle"}
        for _,name in ipairs(self.missing) do table.insert(keys,"sr:"..string.lower(name)) end
        local audit=Raider.Services.RaidAudit
        self.editBase=audit and audit.CaptureEditBase and audit.CaptureEditBase(attendance,keys)
        self.reservationByName = {}; self.reservations = {}
        for _, reservation in ipairs(importInfo.unmatchedReservations) do
            if Raider.Services.RaidRes.IsUnassignedImportRow(importInfo, reservation) then
                self.reservationByName[string.lower(reservation.name or "")] = reservation
                table.insert(self.reservations, reservation)
            end
        end
        CenterOnScreen(self); RefreshDialog(); dismiss:Show(); self:Show()
    end
    page.softReserveFixDialog = dialog
    if page.missingSoftReserveWarning then page.missingSoftReserveWarning.fixDialog = dialog end
    if Raider.UI.ComponentsAPI.WindowStack then
        local stack = Raider.UI.ComponentsAPI.WindowStack
        stack.Register(dialog, {owner = page.missingSoftReserveWarning or page, dismiss = dismiss})
        stack.Attach(dialog.ghost, dialog, 100)
    end
end

function SoftReserve.ResetIssueAttention(page)
    page.bootyIssuesHidden = nil
    local button = page.classicIssues
    if not button then return end
    button.bootyIssueKeys = nil; button.bootyIssueScratch = nil
    Raider.UI.ComponentsAPI.SetAttentionPulse(button, false)
end

function SoftReserve.UpdateIssueAttention(button, issues)
    local previous, current = button.bootyIssueKeys or {}, button.bootyIssueScratch or {}
    for key in pairs(current) do current[key] = nil end
    local newIssue, count = false, 0
    local groups = {issues.unmatchedNames, issues.missingNames, issues.invalidNames}
    for category = 1, 3 do
        for index = 1, table.getn(groups[category] or {}) do
            local key = category .. ":" .. groups[category][index]
            current[key] = true; count = count + 1
            if not previous[key] then newIssue = true end
        end
    end
    if issues.pendingReview then
        current.pendingReview=true;count=count+1
        if not previous.pendingReview then newIssue=true end
    end
    button.bootyIssueKeys = current; button.bootyIssueScratch = previous
    Raider.UI.ComponentsAPI.SetAttentionPulse(button, count > 0 and (newIssue or button.bootyAttentionPending))
end

local function DockWarning(card, page, width, index)
    card:ClearAllPoints()
    card:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", 2 + index * (width + 2), 2)
    card:SetWidth(width)
    card:SetHeight(30)
end

function SoftReserve.LayoutSoftReserveWarnings(page, lootMasterMode, side, issues, topOffset, contentTop, dockedWarning)
    -- A full refresh shares its freshly computed issues with the header. Direct
    -- layout calls still resolve current data; no result is retained on the page.
    if not issues then
        local attendance = page.getSoftReserveData and page.getSoftReserveData() or nil
        issues = Raider.Services.Raid.GetSoftReserveIssues(attendance, page.getSoftReserveRules and page.getSoftReserveRules())
        issues.pendingReview = SoftReserve.GetPendingReview(attendance)
        issues.pendingReviewRaid = issues.pendingReview and (attendance.syncRaidId or attendance.snapshotId)
    end
    local unmatchedNames, missingNames, invalidNames = issues.unmatchedNames, issues.missingNames, issues.invalidNames
    local unmatchedCount = unmatchedNames and table.getn(unmatchedNames) or 0
    local missingCount = missingNames and table.getn(missingNames) or 0
    local invalidCount = table.getn(invalidNames)
    if page.softReserveWarning.lastDataCount == nil then page.softReserveWarning.lastDataCount = unmatchedCount
    elseif page.softReserveWarning.lastDataCount ~= unmatchedCount then page.softReserveWarning.lastDataCount = unmatchedCount; page.softReserveWarning.userDismissed = false end
    if page.missingSoftReserveWarning.lastDataCount == nil then page.missingSoftReserveWarning.lastDataCount = missingCount
    elseif page.missingSoftReserveWarning.lastDataCount ~= missingCount then page.missingSoftReserveWarning.lastDataCount = missingCount; page.missingSoftReserveWarning.userDismissed = false end
    if page.invalidSoftReserveWarning.lastDataCount == nil then page.invalidSoftReserveWarning.lastDataCount = invalidCount
    elseif page.invalidSoftReserveWarning.lastDataCount ~= invalidCount then page.invalidSoftReserveWarning.lastDataCount = invalidCount; page.invalidSoftReserveWarning.userDismissed = false end
    local showUnmatched = not lootMasterMode and unmatchedCount > 0 and not page.softReserveWarning.userDismissed
    local showMissing = not lootMasterMode and missingCount > 0 and not page.missingSoftReserveWarning.userDismissed
    local showInvalid = not lootMasterMode and invalidCount > 0 and not page.invalidSoftReserveWarning.userDismissed
    local pending = page.pendingSoftReserveWarning
    if pending and (not issues.pendingReview or pending.raidId ~= issues.pendingReviewRaid) then
        pending.raidId=issues.pendingReviewRaid
        pending.userDismissed=nil;pending.userMinimized=nil;pending.forceExpanded=nil
    end
    local showPending = pending and not lootMasterMode and issues.pendingReview ~= nil and not pending.userDismissed
    if not showUnmatched then page.softReserveWarning:Hide() end
    if not showMissing then page.missingSoftReserveWarning:Hide() end
    if not showInvalid then page.invalidSoftReserveWarning:Hide() end
    if pending and not showPending then pending:Hide() end
    page.classicWarningBottom = 0
    local cards = {page.softReserveWarning, page.missingSoftReserveWarning, page.invalidSoftReserveWarning, pending}
    for index = 1, 3 do
        local card = cards[index]
        card.text:Show(); card.info:Show(); card.fix:Show(); if card.ping then card.ping:Show() end
    end
    if not showUnmatched and not showMissing and not showInvalid and not showPending and not dockedWarning then return 0, 0 end
    local visible = {showUnmatched, showMissing, showInvalid, showPending}
    local titles = {"Unassigned SR", "Missing SR", "Invalid SR", "Pending SR changes"}
    local pageWidth, pageHeight = Roster.GetPageSpan(page)
    local sideTop = (contentTop or -100 - (page.classicSectionOffset or 0) - (page.classicActionOffset or 0)) - (topOffset or 0)
    local expandedCount = (showUnmatched and 1 or 0) + (showMissing and 1 or 0) + (showInvalid and 1 or 0) + (showPending and 1 or 0)
    -- Preserve space for the heading, body and action when the recording card is present.
    local insufficientHeight = ((topOffset or 0) > 0 or showPending) and pageHeight + sideTop < expandedCount * 90
    local autoDock = side and (pageWidth < 620 or insufficientHeight)
    local dockCount = dockedWarning and 1 or 0
    for index, card in ipairs(cards) do
        card.docked = visible[index] and (card.userMinimized or (autoDock and not card.forceExpanded)) or false
        if card.docked then dockCount = dockCount + 1 end
        if card.classicHeader then
            if card.classicHeader.minimize then Raider.UI.ComponentsAPI.SetWindowButtonAction(card.classicHeader.minimize, card.docked and "maximize" or "minimize") end
            if card.classicHeader.divider then
                if card.docked then card.classicHeader.divider:Hide() else card.classicHeader.divider:Show() end
            end
        end
    end
    local dockIndex = 0
    local dockWidth = dockCount > 0 and math.max(1, math.min(339 / 2, (pageWidth - 4 - 2 * (dockCount - 1)) / dockCount))
    for index, card in ipairs(cards) do
        if card.docked then
            DockWarning(card, page, dockWidth, dockIndex)
            card.text:Hide()
            if card.classicHeader then card.classicHeader:Show(); card.classicHeader.title:SetText(titles[index]); card.classicHeader.title:SetTextColor(1, 1, 1) end
            if card.review then card.review:Hide()
            else card.info:Hide();card.fix:Hide();if card.ping then card.ping:Hide() end end
            card:Show(); dockIndex = dockIndex + 1; visible[index] = false
        end
    end
    if dockedWarning then DockWarning(dockedWarning, page, dockWidth, dockIndex) end
    page.classicWarningBottom = dockCount > 0 and 34 or 0
    showUnmatched, showMissing, showInvalid, showPending = visible[1], visible[2], visible[3], visible[4]
    if not showUnmatched and not showMissing and not showInvalid and not showPending then return 0, page.classicWarningBottom end
    for _,card in ipairs(cards) do
        if card.classicHeader and not card.docked then card.classicHeader.title:SetText("Warning"); card.classicHeader.title:SetTextColor(1, 0.82, 0.28) end
    end
    if side then
        local width = math.min(250, math.max(210, math.floor(pageWidth * 0.30)))
        local top = sideTop
        local available = math.max(0, pageHeight + top - 8 - (page.classicWarningBottom or 0))
        local shownCount = (showUnmatched and 1 or 0) + (showMissing and 1 or 0) + (showInvalid and 1 or 0) + (showPending and 1 or 0)
        local gap = shownCount > 1 and 8 or 0
        local cardHeight = math.min(115, math.max(1, math.floor((available - gap * (shownCount - 1)) / shownCount)))
        local unmatchedHeight, missingHeight, invalidHeight = showUnmatched and cardHeight or 0, showMissing and cardHeight or 0, showInvalid and cardHeight or 0
        if showUnmatched then
            local warning = page.softReserveWarning
            warning:ClearAllPoints(); warning:SetPoint("TOPRIGHT", page, "TOPRIGHT", -2, top); warning:SetWidth(width); warning:SetHeight(unmatchedHeight)
            warning.text:SetText("Unassigned SR in imported SR"); warning.details = "The following players have Soft Reserves but are not currently in the raid:\n\n" .. table.concat(unmatchedNames, "\n"); warning:Show()
            local compact = unmatchedHeight < 90
            warning.text:ClearAllPoints(); warning.text:SetPoint("TOPLEFT", warning, "TOPLEFT", 15, -36); warning.text:SetPoint("TOPRIGHT", warning, "TOPRIGHT", -15, -36); warning.text:SetJustifyH("LEFT")
            warning.fix:ClearAllPoints(); warning.fix:SetPoint("BOTTOMLEFT", warning, "BOTTOMLEFT", 12, compact and 6 or 10); warning.fix:SetWidth(math.floor((width - 31) / 2)); warning.fix:SetHeight(22)
            warning.info:ClearAllPoints(); warning.info:SetPoint("LEFT", warning.fix, "RIGHT", 7, 0); warning.info:SetWidth(math.floor((width - 31) / 2)); warning.info:SetHeight(22)
            top = top - unmatchedHeight - gap
        end
        if showMissing then
            local warning = page.missingSoftReserveWarning
            warning:ClearAllPoints(); warning:SetPoint("TOPRIGHT", page, "TOPRIGHT", -2, top); warning:SetWidth(width); warning:SetHeight(missingHeight)
            warning.text:SetText("Raid members without SR"); warning.details = "The following raid members do not have a Soft Reserve:\n\n" .. table.concat(missingNames, "\n"); warning:Show()
            local compact = missingHeight < 90
            warning.text:ClearAllPoints(); warning.text:SetPoint("TOPLEFT", warning, "TOPLEFT", 15, -36); warning.text:SetPoint("TOPRIGHT", warning, "TOPRIGHT", -15, -36); warning.text:SetJustifyH("LEFT")
            local actionWidth = math.floor((width - 38) / 3)
            warning.fix:ClearAllPoints(); warning.fix:SetPoint("BOTTOMLEFT", warning, "BOTTOMLEFT", 12, compact and 6 or 10); warning.fix:SetWidth(actionWidth); warning.fix:SetHeight(22)
            warning.info:ClearAllPoints(); warning.info:SetPoint("LEFT", warning.fix, "RIGHT", 7, 0); warning.info:SetWidth(actionWidth); warning.info:SetHeight(22)
            warning.ping:ClearAllPoints(); warning.ping:SetPoint("LEFT", warning.info, "RIGHT", 7, 0); warning.ping:SetWidth(actionWidth); warning.ping:SetHeight(22)
            top = top - missingHeight - gap
        end
        if showInvalid then
            local warning = page.invalidSoftReserveWarning
            warning:ClearAllPoints(); warning:SetPoint("TOPRIGHT", page, "TOPRIGHT", -2, top); warning:SetWidth(width); warning:SetHeight(invalidHeight)
            warning.text:SetText("SR without loot rights")
            warning.details = "The following raid members have Soft Reserves without the required loot rights:\n\n" .. table.concat(invalidNames, "\n")
            warning:Show()
            warning.text:ClearAllPoints(); warning.text:SetPoint("TOPLEFT", warning, "TOPLEFT", 15, -36); warning.text:SetPoint("TOPRIGHT", warning, "TOPRIGHT", -15, -36); warning.text:SetJustifyH("LEFT")
            local actionWidth = math.floor((width - 38) / 3)
            warning.fix:ClearAllPoints(); warning.fix:SetPoint("BOTTOMLEFT", warning, "BOTTOMLEFT", 12, 6); warning.fix:SetWidth(actionWidth); warning.fix:SetHeight(22)
            warning.info:ClearAllPoints(); warning.info:SetPoint("LEFT", warning.fix, "RIGHT", 7, 0); warning.info:SetWidth(actionWidth); warning.info:SetHeight(22)
            warning.ping:ClearAllPoints(); warning.ping:SetPoint("LEFT", warning.info, "RIGHT", 7, 0); warning.ping:SetWidth(actionWidth); warning.ping:SetHeight(22)
            top = top - invalidHeight - gap
        end
        if showPending then
            pending:ClearAllPoints();pending:SetPoint("TOPRIGHT",page,"TOPRIGHT",-2,top)
            pending:SetWidth(width);pending:SetHeight(cardHeight)
            local header=pending.classicHeader
            if cardHeight<78 then pending.text:Hide();header.title:SetText("Pending SR changes")
            else pending.text:Show() end
            pending.review:Show();pending:Show()
        end
        for index = 1, 3 do
            local card = cards[index]
            for _, button in ipairs({card.fix, card.info, card.ping}) do
                Raider.UI.ComponentsAPI.FitButtonLabel(button, math.max(1, button:GetWidth() - 28))
                Raider.UI.ComponentsAPI.SetButtonLabelInsets(button, 23, 5)
            end
        end
        return width, page.classicWarningBottom
    end
    return 0, page.classicWarningBottom
end

function SoftReserve.RestoreDefaultWarningLayout(page)
    local outside, missing = page.softReserveWarning, page.missingSoftReserveWarning
    outside.text:ClearAllPoints(); outside.text:SetPoint("LEFT", outside, "LEFT", 9, -5); outside.text:SetPoint("RIGHT", outside, "RIGHT", -84, -5); outside.text:SetJustifyH("CENTER")
    outside.fix:ClearAllPoints(); outside.fix:SetPoint("TOPRIGHT", outside, "TOPRIGHT", -8, -6); outside.fix:SetWidth(66); outside.fix:SetHeight(20)
    outside.info:ClearAllPoints(); outside.info:SetPoint("BOTTOMRIGHT", outside, "BOTTOMRIGHT", -8, 6); outside.info:SetWidth(66); outside.info:SetHeight(20)
    missing.text:ClearAllPoints(); missing.text:SetPoint("LEFT", missing, "LEFT", 9, -5); missing.text:SetPoint("RIGHT", missing, "RIGHT", -84, -5); missing.text:SetJustifyH("CENTER")
    missing.fix:ClearAllPoints(); missing.fix:SetPoint("TOPRIGHT", missing, "TOPRIGHT", -8, -4); missing.fix:SetWidth(66); missing.fix:SetHeight(14)
    missing.info:ClearAllPoints(); missing.info:SetPoint("TOPRIGHT", missing, "TOPRIGHT", -8, -21); missing.info:SetWidth(66); missing.info:SetHeight(14)
    missing.ping:ClearAllPoints(); missing.ping:SetPoint("TOPRIGHT", missing, "TOPRIGHT", -8, -38); missing.ping:SetWidth(66); missing.ping:SetHeight(14)
    local invalid = page.invalidSoftReserveWarning
    invalid.text:ClearAllPoints(); invalid.text:SetPoint("LEFT", invalid, "LEFT", 9, -5); invalid.text:SetPoint("RIGHT", invalid, "RIGHT", -84, -5); invalid.text:SetJustifyH("CENTER")
    invalid.fix:ClearAllPoints(); invalid.fix:SetPoint("TOPRIGHT", invalid, "TOPRIGHT", -8, -4); invalid.fix:SetWidth(66); invalid.fix:SetHeight(14)
    invalid.info:ClearAllPoints(); invalid.info:SetPoint("TOPRIGHT", invalid, "TOPRIGHT", -8, -21); invalid.info:SetWidth(66); invalid.info:SetHeight(14)
    invalid.ping:ClearAllPoints(); invalid.ping:SetPoint("TOPRIGHT", invalid, "TOPRIGHT", -8, -38); invalid.ping:SetWidth(66); invalid.ping:SetHeight(14)
end

function SoftReserve.AttachReserveSharing(options)
    local UI = Raider.UI.ComponentsAPI
    local pendingShareAction = nil
    local shareSrDialog = UI.CreateTextPrompt("BootyRaiderShareSrDialog", "Share SR Link", "SR URL", "Share", function(value)
        value = string.gsub(tostring(value or ""), "^%s+", ""); value = string.gsub(value, "%s+$", "")
        if value == "" then return false, "SR URL is required." end
        if value ~= options.getSrUrl() and not options.setSrUrl(value) then return false, "Unable to save the SR URL." end
        local action = pendingShareAction or options.shareSrUrl
        local accepted, message = action(value)
        if accepted and action == options.shareSrUrl then options.printMessage("Soft Reserve link shared in Raid Warning.") end
        return accepted, message
    end, 500)
    UI.Window.StyleProjectDialog(shareSrDialog, "link", true)
    shareSrDialog:SetHeight(108)
    shareSrDialog.label:ClearAllPoints()
    shareSrDialog.label:SetPoint("LEFT", shareSrDialog, "TOPLEFT", 8, -43)
    shareSrDialog.edit:ClearAllPoints()
    shareSrDialog.edit:SetPoint("LEFT", shareSrDialog.label, "RIGHT", 8, 0)
    shareSrDialog.edit:SetPoint("TOPRIGHT", shareSrDialog, "TOPRIGHT", -8, -32)
    shareSrDialog.edit:SetHeight(22)
    shareSrDialog.message:ClearAllPoints()
    shareSrDialog.message:SetPoint("TOPLEFT", shareSrDialog, "TOPLEFT", 8, -60)
    shareSrDialog.message:SetWidth(344)
    shareSrDialog.accept:ClearAllPoints()
    shareSrDialog.accept:SetPoint("BOTTOMRIGHT", shareSrDialog, "BOTTOMRIGHT", -8, 8)
    shareSrDialog.cancel:ClearAllPoints()
    shareSrDialog.cancel:SetPoint("RIGHT", shareSrDialog.accept, "LEFT", -8, 0)
    options.page.shareSrDialog = shareSrDialog
    if Raider.Artwork then Raider.Artwork.AttachWindow(shareSrDialog) end
    if UI.WindowStack then UI.WindowStack.SetOwner(shareSrDialog, options.page) end
    UI.RegisterEscapeDialog(shareSrDialog)
    local previousHide = shareSrDialog:GetScript("OnHide")
    shareSrDialog:SetScript("OnHide", function()
        pendingShareAction = nil
        shareSrDialog.edit:ClearFocus()
        if previousHide then previousHide() end
    end)
    local function ShareWithUrl(action)
        local url = options.getSrUrl()
        if url and url ~= "" then
            local sent, message = action(url)
            if sent then options.printMessage("Soft Reserve link shared in Raid Warning.") end
            return sent, message
        end
        pendingShareAction = action; shareSrDialog:Open(); return true
    end
    options.page.pingMissingSoftReserves = function()
        local attendance = options.getAttendance()
        local missingNames = Raider.Services.Raid.GetSoftReserveIssues(attendance, options.getRules()).missingNames
        if table.getn(missingNames) == 0 then return end
        ShareWithUrl(function(url)
            local sent, message = options.shareMissingSrNames(missingNames)
            if not sent then return false, message end
            return options.shareSrUrl(url)
        end)
    end
    return function()
        if shareSrDialog:IsShown() then shareSrDialog:Hide(); return end
        pendingShareAction = options.shareSrUrl
        shareSrDialog:Open()
        shareSrDialog.edit:SetText(options.getSrUrl() or "")
    end
end
