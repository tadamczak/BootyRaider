local Raider = BootyRaider
local Loot = Raider.Modules.RaidLoot
local Roster = Raider.Modules.RaidRoster

function Loot.ReportSoftReserveFailure(reason)
    local message=reason or "Soft Reserves could not be changed. Reopen the raid and try again."
    if Raider.Runtime and Raider.Runtime.Print then Raider.Runtime.Print(message)
    elseif DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("[BootyRaider] "..message) end
end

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

function Loot.CreateSoftReserveImportDialog(options)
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
    dialog:SetWidth(620); dialog:SetHeight(360); dialog.save:SetText("Import"); dialog.cancel:SetText("Cancel")
    dialog.urlLabel = Raider.UI.ComponentsAPI.CreateLabel(dialog, nil, "OVERLAY", "GameFontNormalSmall")
    dialog.urlLabel:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -36); dialog.urlLabel:SetText("SR URL")
    dialog.url = Raider.UI.ComponentsAPI.CreateFramedEditBox(dialog, nil, 580)
    dialog.url:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -52); dialog.url:SetPoint("TOPRIGHT", dialog, "TOPRIGHT", -8, -52); dialog.url:SetMaxLetters(500)
    dialog.exportLabel = Raider.UI.ComponentsAPI.CreateLabel(dialog, nil, "OVERLAY", "GameFontNormalSmall")
    dialog.exportLabel:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -80); dialog.exportLabel:SetText("RollFor export")
    dialog.exportFrame = Raider.UI.ComponentsAPI.CreateContainer(nil, dialog)
    dialog.exportFrame:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -97)
    dialog.exportFrame:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -28, 38)
    Raider.UI.ComponentsAPI.MoveEditorSurface(dialog.scroll, dialog.exportFrame)
    dialog.scroll:ClearAllPoints(); dialog.scroll:SetPoint("TOPLEFT", dialog.exportFrame, "TOPLEFT", 6, -6)
    dialog.scroll:SetPoint("BOTTOMRIGHT", dialog.exportFrame, "BOTTOMRIGHT", -6, 6)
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
        if testMode then self.url:SetFocus() end
    end
    dialog.cancel:ClearAllPoints(); dialog.cancel:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -86, 8)
    dialog.review = Raider.UI.ComponentsAPI.CreateButton(dialog, nil, "Review custom changes", 180, 22)
    dialog.review:SetPoint("BOTTOMLEFT", dialog, "BOTTOMLEFT", 8, 8)
    dialog.review:SetScript("OnClick", function()
        if options.page and options.page.OpenSRReview and not options.page.OpenSRReview() then dialog:SetMessage("No custom changes are awaiting review.", false) end
    end)
    dialog.save:ClearAllPoints(); dialog.save:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -8, 8)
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

local function CreateWarningCard(page, dialogName, dialogTitle, background, border, textColor)
    local warning = Raider.UI.ComponentsAPI.CreateControl(nil, page)
    warning:SetHeight(58)
    warning:EnableMouse(true)
    Raider.UI.ComponentsAPI.Window.ApplyProjectSurface(warning)
    warning.badge = Raider.UI.ComponentsAPI.CreateLabel(warning, nil, "OVERLAY", "GameFontDisableSmall")
    warning.badge:SetPoint("TOPLEFT", warning, "TOPLEFT", 8, -5); warning.badge:SetText("Warning")
    warning.badge:SetTextColor(textColor[1], textColor[2], textColor[3])
    warning.classicHeader = Raider.UI.ComponentsAPI.CreateContainer(nil, warning)
    warning.classicHeader:SetPoint("TOPLEFT", warning, "TOPLEFT", 4, -4); warning.classicHeader:SetPoint("TOPRIGHT", warning, "TOPRIGHT", -4, -4); warning.classicHeader:SetHeight(22)
    warning.classicHeader.divider = Raider.UI.ComponentsAPI.CreateContainer(nil, warning)
    local divider = warning.classicHeader.divider
    divider:SetPoint("TOPLEFT", warning, "TOPLEFT", 4, -28)
    divider:SetPoint("TOPRIGHT", warning, "TOPRIGHT", -4, -28); divider:SetHeight(4)
    Raider.UI.ComponentsAPI.RegisterSkinnedSurface(divider, "content", nil, {0,0,0,0}, {0.68,0.54,0.27,1})
    Raider.UI.ComponentsAPI.JoinSurfaceEdges(divider, true, false)
    warning.classicHeader.icon = Raider.UI.ComponentsAPI.CreateTexture(warning.classicHeader, nil, "ARTWORK")
    warning.classicHeader.icon:SetTexture(Raider.UI.ComponentsAPI.ClassicAsset("Icons\\warning_triangle.tga")); warning.classicHeader.icon:SetWidth(12); warning.classicHeader.icon:SetHeight(12)
    warning.classicHeader.icon:SetPoint("LEFT", warning.classicHeader, "LEFT", 4, 0); warning.classicHeader.icon:SetVertexColor(1, 0.82, 0.28)
    warning.classicHeader.title = Raider.UI.ComponentsAPI.CreateLabel(warning.classicHeader, nil, "OVERLAY", "GameFontNormalSmall")
    warning.classicHeader.title:SetPoint("LEFT", warning.classicHeader.icon, "RIGHT", 6, 0); warning.classicHeader.title:SetText("Warning")
    warning.classicHeader.title:SetTextColor(1, 0.82, 0.28)
    local _, warningFontSize = warning.classicHeader.title:GetFont()
    warning.classicHeader.icon:SetWidth(warningFontSize); warning.classicHeader.icon:SetHeight(warningFontSize)
    warning.classicHeader.close = Raider.UI.ComponentsAPI.CreateWindowButton(warning.classicHeader, nil, "close")
    warning.classicHeader.close:SetPoint("RIGHT", warning.classicHeader, "RIGHT", -3, 0)
    warning.classicHeader.minimize = Raider.UI.ComponentsAPI.CreateWindowButton(warning.classicHeader, nil, "minimize")
    warning.classicHeader.minimize:SetPoint("RIGHT", warning.classicHeader.close, "LEFT", -2, 0)
    warning.classicHeader.title:SetPoint("RIGHT", warning.classicHeader.minimize, "LEFT", -4, 0)
    warning.classicHeader.title:SetJustifyH("LEFT")
    warning.classicHeader.minimize:SetScript("OnClick", function()
        warning.userMinimized = not warning.docked
        warning.forceExpanded = not warning.userMinimized
        if warning.onDismiss then warning.onDismiss() end
    end)
    warning.classicHeader.close:SetScript("OnClick", function()
        warning.userDismissed = true
        warning:Hide()
        if warning.onDismiss then warning.onDismiss() end
    end)
    Raider.UI.ComponentsAPI.AttachTooltip(warning.classicHeader.close, "Dismiss warning", "Hide this warning until its data is refreshed.")
    warning.classicHeader:Hide()
    warning.text = Raider.UI.ComponentsAPI.CreateLabel(warning, nil, "OVERLAY", "GameFontHighlightSmall")
    warning.text:SetPoint("LEFT", warning, "LEFT", 9, -5); warning.text:SetPoint("RIGHT", warning, "RIGHT", -9, -5)
    warning.text:SetJustifyH("CENTER"); warning.text:SetTextColor(textColor[1], textColor[2], textColor[3])
    Raider.UI.ComponentsAPI.RegisterSkinCallback(function()
        Raider.UI.ComponentsAPI.Window.ApplyProjectSurface(warning)
        warning.classicHeader:Show(); warning.badge:Hide()
        warning.text:SetTextColor(0.92, 0.91, 0.87)
    end)
    warning.dialog = Raider.UI.ComponentsAPI.CreateReadOnlyDialog(dialogName, dialogTitle, 430, 260, background)
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(warning.dialog, warning) end
    Raider.UI.ComponentsAPI.Window.StyleProjectDialog(warning.dialog, "warning_triangle")
    warning.dialog.title:SetTextColor(1, 1, 1)
    warning.dialog.icon = warning.dialog.title.bootyHeadingIcon
    warning.dialog.ok:ClearAllPoints(); warning.dialog.ok:SetPoint("BOTTOMRIGHT", warning.dialog, "BOTTOMRIGHT", -8, 8)
    warning.dialog.description = Raider.UI.ComponentsAPI.CreateLabel(warning.dialog, nil, "OVERLAY", "GameFontHighlightSmall")
    warning.dialog.description:SetPoint("TOPLEFT", warning.dialog, "TOPLEFT", 8, -36)
    warning.dialog.description:SetPoint("TOPRIGHT", warning.dialog, "TOPRIGHT", -8, -36)
    warning.dialog.description:SetHeight(20); warning.dialog.description:SetJustifyH("LEFT"); warning.dialog.description:SetJustifyV("TOP")
    warning.dialog:SetScript("OnShow", function() warning.dialog.dismiss:Hide() end)
    warning.dialog:SetScript("OnHide", function() warning.dialog.dismiss:Hide() end)
    warning.dialog.playerRows = {}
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
            missingNames = "Current raid members who do not have an imported Soft Reserve.",
            invalidNames = "Raid members whose Soft Reserve is excluded by their loot rights.",
        }
        dialog.description:SetText(descriptions[key])
        dialog:SetHeight(math.min(300, math.max(150, 106 + table.getn(names) * 24)))
        CenterOnScreen(dialog)
        dialog:Open(""); dialog.text:Hide()
        local contentHeight = table.getn(names) * 24
        local overflow = contentHeight > dialog:GetHeight() - 98
        dialog.scroll:ClearAllPoints(); dialog.scroll:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -60)
        dialog.scroll:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", overflow and -28 or -8, 38)
        local width = dialog:GetWidth() - (overflow and 36 or 16)
        dialog.canvas:SetWidth(width); dialog.canvas:SetHeight(math.max(1, contentHeight))
        if dialog.scrollBar then if overflow then dialog.scrollBar:Show() else dialog.scrollBar:Hide() end end
        for index=1, table.getn(names) do
            local row = dialog.playerRows[index]
            if not row then
                row = Raider.UI.ComponentsAPI.CreateButton(dialog.canvas, nil, "", width, 22)
                Raider.UI.ComponentsAPI.SetButtonLabelInsets(row, 6, 6)
                Raider.UI.ComponentsAPI.SetRowColor(row, warningRowColor, 1)
                dialog.playerRows[index] = row
            end
            row:ClearAllPoints(); row:SetPoint("TOPLEFT", dialog.canvas, "TOPLEFT", 0, -(index-1)*24)
            local caption = Loot.SoftReservePlayerLabel(names[index], attendance)
            if key == "invalidNames" then
                for _, member in ipairs(attendance and attendance.members or {}) do
                    if string.lower(member.name or "") == string.lower(names[index]) then
                        local rank = Raider.Services.RankPolicy.GetDisplayName((member.guildRank and member.guildRank ~= "" and member.guildRank) or "Guest")
                        local reason = Raider.Services.Raid.HasSoftReserveRights(member, rules)
                            and ": HCI item not allowed" or ": no SR rights"
                        caption = caption .. " - " .. rank .. reason
                        break
                    end
                end
            end
            row:SetWidth(width); row:SetText(caption); row:Show()
        end
        for index=table.getn(names)+1, table.getn(dialog.playerRows) do dialog.playerRows[index]:Hide() end
    end)
    warning:SetScript("OnHide", function() HideWarningDialogs(warning) end)
    warning:Hide()
    -- Cards sit above member content, below interactive dropdowns. Registering
    -- them as popups gives their children the same layer as menu choices.
    if Raider.UI.ComponentsAPI.WindowStack then
        Raider.UI.ComponentsAPI.WindowStack.Attach(warning, page, 100)
    end
    return warning
end

function Loot.HideSoftReserveWarnings(page)
    HideWarning(page.softReserveWarning)
    HideWarning(page.missingSoftReserveWarning)
    HideWarning(page.invalidSoftReserveWarning)
end

function Loot.CreateSoftReserveWarnings(page, clearUnmatched, refresh, getAttendance)
    page.getWarningAttendance = getAttendance
    page.softReserveWarning = CreateWarningCard(page, "BootyRaiderSoftReserveWarningDetails", "Soft Reserves outside raid", { 0.18, 0.08, 0.01 }, { 1, 0.55, 0.08 }, { 1, 0.72, 0.18 })
    page.softReserveWarning.onDismiss = refresh
    page.softReserveWarning.text:ClearAllPoints(); page.softReserveWarning.text:SetPoint("LEFT", page.softReserveWarning, "LEFT", 9, -5); page.softReserveWarning.text:SetPoint("RIGHT", page.softReserveWarning, "RIGHT", -84, -5)
    page.softReserveWarning.fix = Raider.UI.ComponentsAPI.CreateButton(page.softReserveWarning, nil, "FIX SR", 66, 22)
    Raider.UI.ComponentsAPI.SetClassicButtonVariant(page.softReserveWarning.fix, "red"); Raider.UI.ComponentsAPI.SetClassicButtonVariant(page.softReserveWarning.info, "red")
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(page.softReserveWarning.fix, "fix", 12); Raider.UI.ComponentsAPI.SetClassicButtonIcon(page.softReserveWarning.info, "info", 12)
    page.softReserveWarning.fix:SetPoint("TOPRIGHT", page.softReserveWarning, "TOPRIGHT", -8, -6); page.softReserveWarning.fix:SetHeight(20); page.softReserveWarning.fix:SetFrameLevel(page.softReserveWarning:GetFrameLevel() + 2)
    StaticPopupDialogs["BOOTY_RAIDER_CLEAR_UNMATCHED_SR"] = {
        text = "Remove every unassigned Soft Reserve from the current import? Assigned raid members will not be changed.", button1 = "Remove", button2 = "Cancel",
        OnAccept = function()
            local ok,reason=clearUnmatched(page.listRenderer.getData())
            if not ok then Loot.ReportSoftReserveFailure(reason);return end
            refresh()
        end,
        timeout = 0, whileDead = 1, hideOnEscape = 1,
    }
    local confirmBOOTY_RAIDER_CLEAR_UNMATCHED_SR = Raider.UI.ComponentsAPI.Window.CreateProjectConfirmation("BOOTY_RAIDER_CLEAR_UNMATCHED_SRDialog", "Fix Soft Reserves", "Remove", "fix")
    page.softReserveWarning.fixDialog = confirmBOOTY_RAIDER_CLEAR_UNMATCHED_SR
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(confirmBOOTY_RAIDER_CLEAR_UNMATCHED_SR, page.softReserveWarning) end
    page.softReserveWarning.fix:SetScript("OnClick", function() local spec=StaticPopupDialogs.BOOTY_RAIDER_CLEAR_UNMATCHED_SR; CenterOnScreen(confirmBOOTY_RAIDER_CLEAR_UNMATCHED_SR); confirmBOOTY_RAIDER_CLEAR_UNMATCHED_SR:Open(spec.text, spec.OnAccept) end)
    page.missingSoftReserveWarning = CreateWarningCard(page, "BootyRaiderMissingSoftReserveDetails", "Raid members without Soft Reserve", { 0.18, 0.08, 0.01 }, { 1, 0.55, 0.08 }, { 1, 0.72, 0.18 })
    page.missingSoftReserveWarning.onDismiss = refresh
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
    page.invalidSoftReserveWarning = CreateWarningCard(page, "BootyRaiderInvalidSoftReserveDetails", "Soft Reserve without loot rights", { 0.18, 0.08, 0.01 }, { 1, 0.55, 0.08 }, { 1, 0.72, 0.18 })
    page.invalidSoftReserveWarning.onDismiss = refresh
    local invalidWarning = page.invalidSoftReserveWarning
    invalidWarning.text:ClearAllPoints(); invalidWarning.text:SetPoint("LEFT", invalidWarning, "LEFT", 9, -5); invalidWarning.text:SetPoint("RIGHT", invalidWarning, "RIGHT", -84, -5)
    invalidWarning.fix = Raider.UI.ComponentsAPI.CreateButton(invalidWarning, nil, "FIX SR", 66, 14)
    invalidWarning.ping = Raider.UI.ComponentsAPI.CreateButton(invalidWarning, nil, "PING", 66, 14)
    Raider.UI.ComponentsAPI.SetClassicButtonVariant(invalidWarning.fix, "red"); Raider.UI.ComponentsAPI.SetClassicButtonVariant(invalidWarning.info, "red"); Raider.UI.ComponentsAPI.SetClassicButtonVariant(invalidWarning.ping, "red")
    Raider.UI.ComponentsAPI.SetClassicButtonIcon(invalidWarning.fix, "fix", 10, 5); Raider.UI.ComponentsAPI.SetClassicButtonIcon(invalidWarning.info, "info", 10, 5); Raider.UI.ComponentsAPI.SetClassicButtonIcon(invalidWarning.ping, "ping", 10, 5)
    invalidWarning.fix:SetPoint("TOPRIGHT", invalidWarning, "TOPRIGHT", -8, -4); invalidWarning.fix:SetFrameLevel(invalidWarning:GetFrameLevel() + 2)
    invalidWarning.info:ClearAllPoints(); invalidWarning.info:SetPoint("TOPRIGHT", invalidWarning, "TOPRIGHT", -8, -21); invalidWarning.info:SetWidth(66); invalidWarning.info:SetHeight(14)
    invalidWarning.ping:SetPoint("TOPRIGHT", invalidWarning, "TOPRIGHT", -8, -38); invalidWarning.ping:SetFrameLevel(invalidWarning:GetFrameLevel() + 2)
    StaticPopupDialogs["BOOTY_RAIDER_CLEAR_INVALID_SR"] = {
        text = "Remove invalid Soft Reserves from raid members?", button1 = "Remove SR", button2 = "Cancel",
        OnAccept = function()
            local count,reason=Raider.Services.RaidRes.ClearInvalidMemberReservations(getAttendance(), page.getSoftReserveRules and page.getSoftReserveRules())
            if count==false or count==nil then Loot.ReportSoftReserveFailure(reason);return end
            if count>0 then refresh() end
        end,
        timeout = 0, whileDead = 1, hideOnEscape = 1,
    }
    local confirmBOOTY_RAIDER_CLEAR_INVALID_SR = Raider.UI.ComponentsAPI.Window.CreateProjectConfirmation("BOOTY_RAIDER_CLEAR_INVALID_SRDialog", "Fix Soft Reserves", "Remove SR", "fix")
    invalidWarning.fixDialog = confirmBOOTY_RAIDER_CLEAR_INVALID_SR
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(confirmBOOTY_RAIDER_CLEAR_INVALID_SR, invalidWarning) end
    confirmBOOTY_RAIDER_CLEAR_INVALID_SR:SetWidth(300)
    invalidWarning.fix:SetScript("OnClick", function() local spec=StaticPopupDialogs.BOOTY_RAIDER_CLEAR_INVALID_SR; CenterOnScreen(confirmBOOTY_RAIDER_CLEAR_INVALID_SR); confirmBOOTY_RAIDER_CLEAR_INVALID_SR:Open(spec.text, spec.OnAccept) end)
    invalidWarning.ping:SetScript("OnClick", function()
        local names = Raider.Services.Raid.GetSoftReserveIssues(getAttendance(), page.getSoftReserveRules and page.getSoftReserveRules()).invalidNames
        if table.getn(names) == 0 then return end
        local sent = Raider.Services.Raid.SendLootMessage("InvalidSR", {players=table.concat(names, ", "), playerNames=names})
        if sent then Raider.Services.Raid.SendLootMessage("InvalidSRNotice") end
    end)
end

function Loot.SoftReservePlayerLabel(name, attendance, reservation)
    local member = reservation
    local function Find(members)
        for _, candidate in ipairs(members or {}) do
            if string.lower(candidate.name or "") == string.lower(name or "") then return candidate end
        end
    end
    member = Find(attendance and attendance.members) or member or Find(attendance and attendance.softReserveImport and attendance.softReserveImport.unmatchedReservations)
    if not member or not (member.classFile or member.class) then
        local roster = Raider.Database and Raider.Database.GetRosterData and Raider.Database.GetRosterData()
        member = Find(roster and roster.members) or member
    end
    local key = string.upper(member and (member.classFile or member.class) or "")
    local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[key] or Raider.UI.ComponentsAPI.Theme.classColors[key]
    if not color then return name or "" end
    return string.format("|cff%02x%02x%02x%s|r", math.floor(color.r*255), math.floor(color.g*255), math.floor(color.b*255), name or "")
end

function Loot.CreateSoftReserveFixDialog(page, applyAssignments, refresh)
    local dismiss = Raider.UI.ComponentsAPI.CreateControl(nil, UIParent)
    dismiss:SetAllPoints(UIParent); dismiss:Hide()
    local dialog = Raider.UI.ComponentsAPI.CreateContainer("BootyRaiderSoftReserveFixDialog", UIParent)
    dialog:SetWidth(700); dialog:SetHeight(430); dialog:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
    dialog:EnableMouse(true); dialog:Hide()
    if dialog.SetClampedToScreen then dialog:SetClampedToScreen(true) end
    Raider.UI.ComponentsAPI.Window.ApplyPanelSurface(dialog, 1, true)
    dialog.title = Raider.UI.ComponentsAPI.CreateHeading(dialog, "", 1, "gold", "fix"); dialog.title:SetPoint("TOPLEFT", dialog, "TOPLEFT", 8, -16); dialog.title:SetText("Fix Soft Reserve assignments")
    Raider.UI.ComponentsAPI.Window.StyleProjectDialog(dialog)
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
        local reservations = dialog.importInfo and dialog.importInfo.unmatchedReservations or {}
        local index
        for index = 1, table.getn(reservations) do if not used[string.lower(reservations[index].name or "")] then count = count + 1; dialog.available[count] = reservations[index] end end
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
                local label=assigned==false and "No Soft Reserve" or assigned and Loot.SoftReservePlayerLabel(assigned,dialog.attendance,dialog.reservationByName and dialog.reservationByName[string.lower(assigned)])
                left.label:SetText(Loot.SoftReservePlayerLabel(memberName,dialog.attendance)..(label and ("  <-  "..label) or ""))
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
                right.labelPrefix = Loot.SoftReservePlayerLabel(reservation.name, dialog.attendance, reservation) .. "  -  "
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
        self.attendance = attendance; self.importInfo = importInfo; self.missing = importInfo.missingNames; self.assignments = {}; self.selectedReservation=nil;self.dragged=nil;self.leftOffset = 0; self.rightOffset = 0
        self.raidId=attendance.syncRaidId
        local keys={"import:sr","raid:lifecycle"}
        for _,name in ipairs(self.missing) do table.insert(keys,"sr:"..string.lower(name)) end
        local audit=Raider.Services.RaidAudit
        self.editBase=audit and audit.CaptureEditBase and audit.CaptureEditBase(attendance,keys)
        self.reservationByName = {}
        for _, reservation in ipairs(importInfo.unmatchedReservations) do self.reservationByName[string.lower(reservation.name or "")] = reservation end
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

function Loot.ResetIssueAttention(page)
    page.bootyIssuesHidden = nil
    local button = page.classicIssues
    if not button then return end
    button.bootyIssueKeys = nil; button.bootyIssueScratch = nil
    Raider.UI.ComponentsAPI.SetAttentionPulse(button, false)
end

function Loot.UpdateIssueAttention(button, issues)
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
    button.bootyIssueKeys = current; button.bootyIssueScratch = previous
    Raider.UI.ComponentsAPI.SetAttentionPulse(button, count > 0 and (newIssue or button.bootyAttentionPending))
end

function Loot.LayoutSoftReserveWarnings(page, lootMasterMode, side, issues)
    -- A full refresh shares its freshly computed issues with the header. Direct
    -- layout calls still resolve current data; no result is retained on the page.
    if not issues then
        local attendance = page.getSoftReserveData and page.getSoftReserveData() or nil
        issues = Raider.Services.Raid.GetSoftReserveIssues(attendance, page.getSoftReserveRules and page.getSoftReserveRules())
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
    if not showUnmatched then page.softReserveWarning:Hide() end
    if not showMissing then page.missingSoftReserveWarning:Hide() end
    if not showInvalid then page.invalidSoftReserveWarning:Hide() end
    page.classicWarningBottom = 0
    local cards = {page.softReserveWarning, page.missingSoftReserveWarning, page.invalidSoftReserveWarning}
    for index = 1, 3 do
        local card = cards[index]
        card.text:Show(); card.info:Show(); card.fix:Show(); if card.ping then card.ping:Show() end
    end
    if not showUnmatched and not showMissing and not showInvalid then return 0, 0 end
    local visible = {showUnmatched, showMissing, showInvalid}
    local titles = {"Unassigned SR", "Missing SR", "Invalid SR"}
    local dockCount = 0
    for index = 1, 3 do
        local card = cards[index]
        card.docked = visible[index] and (card.userMinimized or (side and Roster.GetPageSpan(page) < 620 and not card.forceExpanded)) or false
        if card.docked then dockCount = dockCount + 1 end
        if card.classicHeader then
            if card.classicHeader.minimize then Raider.UI.ComponentsAPI.SetWindowButtonAction(card.classicHeader.minimize, card.docked and "maximize" or "minimize") end
            if card.classicHeader.divider then
                if card.docked then card.classicHeader.divider:Hide() else card.classicHeader.divider:Show() end
            end
        end
    end
    local dockIndex = 0
    for index = 1, 3 do
        local card = cards[index]
        if card.docked then
            local minimumContent = 339 -- minimum dashboard content without sidebar; dock width stays stable
            local width = math.max(1, math.min(minimumContent / 2, (Roster.GetPageSpan(page) - 4 - 2 * (dockCount - 1)) / dockCount))
            card:ClearAllPoints(); card:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", 2 + dockIndex * (width + 2), 2)
            card:SetWidth(width); card:SetHeight(30)
            card.text:Hide(); card.info:Hide(); card.fix:Hide(); if card.ping then card.ping:Hide() end
            if card.classicHeader then card.classicHeader:Show(); card.classicHeader.title:SetText(titles[index]); card.classicHeader.title:SetTextColor(1, 1, 1) end
            card:Show(); dockIndex = dockIndex + 1; visible[index] = false
        end
    end
    page.classicWarningBottom = dockCount > 0 and 34 or 0
    showUnmatched, showMissing, showInvalid = visible[1], visible[2], visible[3]
    if not showUnmatched and not showMissing and not showInvalid then return 0, page.classicWarningBottom end
    for index = 1, 3 do
        if cards[index].classicHeader and not cards[index].docked then cards[index].classicHeader.title:SetText("Warning"); cards[index].classicHeader.title:SetTextColor(1, 0.82, 0.28) end
    end
    if side then
        local pageWidth, pageHeight = Roster.GetPageSpan(page)
        local width = math.min(250, math.max(210, math.floor(pageWidth * 0.30)))
        local top = -100 - (page.classicSectionOffset or 0) - (page.classicActionOffset or 0) - (page.classicToolbarOffset or 0)
        local available = math.max(0, pageHeight + top - 8 - (page.classicWarningBottom or 0))
        local shownCount = (showUnmatched and 1 or 0) + (showMissing and 1 or 0) + (showInvalid and 1 or 0)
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

function Loot.RestoreDefaultWarningLayout(page)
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

function Loot.AttachReserveSharing(options)
    local pendingShareAction = nil
    local shareSrDialog = Raider.UI.ComponentsAPI.CreateTextPrompt("BootyRaiderShareSrDialog", "Share SR Link", "SR URL", "Save", function(value)
        value = string.gsub(tostring(value or ""), "^%s+", ""); value = string.gsub(value, "%s+$", "")
        if value == "" then return false, "SR URL is required." end
        if not options.setSrUrl(value) then return false, "Unable to save the SR URL." end
        local action = pendingShareAction or options.shareSrUrl
        local accepted, message = action(value)
        if accepted then pendingShareAction = nil end
        return accepted, message
    end, 500)
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(shareSrDialog, options.page) end
    Raider.UI.ComponentsAPI.SetHeadingIcon(shareSrDialog.title,"link")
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
    return ShareWithUrl
end
