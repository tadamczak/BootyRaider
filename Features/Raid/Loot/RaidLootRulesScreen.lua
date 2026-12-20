local Raider = BootyRaider

local Loot = Raider.Modules.RaidLoot
local defaultRules = {
    baboon = { sr = true, reyCoin = true },
    chimp = { sr = true, reyCoin = true, highlyContested = true },
    silverback = { sr = true, reyCoin = true, csr = true, highlyContested = true },
}

function Loot.CreateLootRulesDialog(options)
    local frame = Raider.UI.ComponentsAPI.CreateContainer(options.name or "BootyRaiderLootRulesDialog", UIParent)
    local inset, rowTop, rowHeight, rowStep, footerHeight = 8, 56, 24, 27, 22
    local presetRowHeight = options.getPresetRules and 29 or 0
    rowTop = rowTop + presetRowHeight
    local ranks = {
        {index = "silverback", name = "Silverback"}, {index = "chimp", name = "Chimp"}, {index = "baboon", name = "Baboon"},
        {index = "alt", name = "Alt"}, {index = "guest", name = "Guest"}, {index = "macaque", name = "Macaque"},
    }
    local expandedHeight = rowTop + (table.getn(ranks) - 1) * rowStep + rowHeight + 2 * inset + footerHeight
    frame:SetWidth(690); frame:SetHeight(expandedHeight); frame:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
    frame:EnableMouse(true); frame:Hide()
    local UI = Raider.UI.ComponentsAPI
    frame.title = UI.CreateHeading(frame, "Set Loot Rules", 3, "gold", "rules")
    frame.close = UI.CreateWindowButton(frame, nil, "close")
    frame.minimize = UI.CreateWindowButton(frame, nil, "minimize")
    frame.minimize:SetWidth(16); frame.minimize:SetHeight(16)
    frame.minimize:SetPoint("RIGHT", frame.close, "LEFT", -4, 0)
    UI.Window.StyleProjectDialog(frame, "rules", true)
    if frame.SetClampedToScreen then frame:SetClampedToScreen(true) end
    local content = UI.CreateContainer(nil, frame); content:SetAllPoints(frame); frame.content = content
    if Raider.Artwork then Raider.Artwork.AttachWindow(frame) end
    frame.minimize:SetScript("OnClick", function()
        frame.minimized = not frame.minimized
        if frame.minimized then
            if frame.preset then frame.preset.panel:Hide() end
            content:Hide(); frame.projectDivider:Hide(); frame:SetHeight(UI.Window.MinimizedHeight); UI.SetWindowButtonAction(frame.minimize, "maximize")
        else frame:SetHeight(expandedHeight); content:Show(); frame.projectDivider:Show(); UI.SetWindowButtonAction(frame.minimize, "minimize") end
    end)
    local headers = { { "Guild rank", 8, 190 }, { "SR", 224, 66 }, { "Reycoin", 310, 92 }, { "CSR", 422, 66 }, { "Highly Contested Items", 508, 158 } }
    local index
    for index = 1, table.getn(headers) do
        local header = Raider.UI.ComponentsAPI.CreateColumnLabel(content, "", "orange"); header:SetPoint("TOPLEFT", frame, "TOPLEFT", headers[index][2], -37 - presetRowHeight); header:SetWidth(headers[index][3]); header:SetJustifyH(index == 1 and "LEFT" or "CENTER"); header:SetText(headers[index][1])
    end
    frame.rows = {}; frame.working = {}
    local keys = { "sr", "reyCoin", "csr", "highlyContested" }
    local checkX = { 257, 356, 455, 587 }
    local mainRules, pugRules, selectedPreset
    local function CopyVisibleRules(saved)
        local rules = {}
        for _, rank in ipairs(ranks) do
            local source = saved[rank.index] or defaultRules[rank.index]
            local rule = {}
            for _, key in ipairs(keys) do rule[key] = source and source[key] and true or false end
            rules[rank.index] = rule
        end
        return rules
    end
    local function ShowRules(saved)
        frame.working = CopyVisibleRules(saved)
        for rowIndex, row in ipairs(frame.rows) do
            local rule = frame.working[ranks[rowIndex].index]
            for keyIndex, key in ipairs(keys) do row.checks[keyIndex]:SetChecked(rule[key] and 1 or nil) end
        end
    end
    local function RefreshPreset()
        if not frame.preset then return end
        local equal = Raider.Services.RaidJournal.Equal
        if equal(frame.working, mainRules) then selectedPreset = "main"
        elseif equal(frame.working, pugRules) then selectedPreset = "pug"
        else selectedPreset = nil end
        frame.preset:RefreshChoiceValues()
    end
    for index = 1, table.getn(ranks) do
        local row = Raider.UI.ComponentsAPI.CreateContainer(nil, content); row:SetPoint("TOPLEFT", frame, "TOPLEFT", inset, -rowTop - (index - 1) * rowStep); row:SetWidth(690 - 2 * inset); row:SetHeight(rowHeight)
        Raider.UI.ComponentsAPI.ApplyInsetSurface(row, "ruleRow")
        Raider.UI.ComponentsAPI.SetAlternatingRowColor(row, {0.085, 0.085, 0.085, 1}, index, 4.92)
        row.rank = Raider.UI.ComponentsAPI.CreateLabel(row, nil, "OVERLAY", "GameFontHighlightSmall"); row.rank:SetPoint("LEFT", row, "LEFT", 5, 0); row.rank:SetWidth(190); row.rank:SetJustifyH("LEFT")
        row.rankIndex = ranks[index].index; row.rank:SetText(ranks[index].name)
        row.checks = {}
        local keyIndex
        for keyIndex = 1, 4 do
            local check = Raider.UI.ComponentsAPI.CreateCheckButton(nil, row, "UICheckButtonTemplate"); check:SetWidth(22); check:SetHeight(22); check:SetPoint("CENTER", frame, "TOPLEFT", checkX[keyIndex], -rowTop - (index - 1) * rowStep - rowHeight / 2); check.ruleKey = keys[keyIndex]; check.ownerRow = row
            check:SetScript("OnClick", function()
                frame.working[this.ownerRow.rankIndex][this.ruleKey] = this:GetChecked() and true or false
                RefreshPreset()
            end)
            row.checks[keyIndex] = check
        end
        frame.rows[index] = row
    end
    if options.getPresetRules then
        local label, preset = UI.CreateChoiceField({parent=content, x=inset, y=-34,
            label="Preset", font=GameFontHighlightSmall, buttonOffset=55, width=120, height=50, firstY=-5, step=22,
            initialText="Custom", choices={{text="Main Raid", value="main"}, {text="PuG", value="pug"}},
            getValue=function() return selectedPreset end,
            onSelect=function(value)
                if value == selectedPreset then return end
                selectedPreset = value
                ShowRules(value == "main" and mainRules or pugRules)
            end,
        })
        label:ClearAllPoints()
        label:SetPoint("LEFT", content, "TOPLEFT", inset, -46)
        frame.preset = preset
    end
    frame.contestedItems = Raider.UI.ComponentsAPI.CreateButton(content, nil, "Set Highly Contested Items", 154, footerHeight)
    frame.contestedItems:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", inset, inset)
    if options.openHighlyContestedItems then frame.contestedItems:SetScript("OnClick", function() options.openHighlyContestedItems() end)
    else frame.contestedItems:Hide() end
    frame.save = Raider.UI.ComponentsAPI.CreateButton(content, nil, "Save", 78, footerHeight); frame.save:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -inset, inset)
    frame.cancel = Raider.UI.ComponentsAPI.CreateButton(content, nil, "Cancel", 78, footerHeight); frame.cancel:SetPoint("RIGHT", frame.save, "LEFT", -inset, 0)
    local function Close()
        if frame.preset then frame.preset.panel:Hide() end
        frame:Hide()
    end
    frame.Close = Close
    frame.close:SetScript("OnClick", Close); frame.cancel:SetScript("OnClick", Close)
    frame.save:SetScript("OnClick", function()
        local ok,reason=options.saveRules(frame.working)
        if ok==false then Raider.Runtime.Print(reason or "Loot rules could not be saved.");return end
        Close()
        options.refresh()
        options.printMessage(options.isTestRaid and options.isTestRaid() and "Loot rules saved for this Test Raid session." or "Loot rules saved.")
    end)
    frame.Open = function(self)
        self.minimized = false; self:SetHeight(expandedHeight)
        content:Show(); self.projectDivider:Show(); UI.SetWindowButtonAction(self.minimize, "minimize")
        if self.preset then
            self.preset.panel:Hide()
            mainRules = CopyVisibleRules(options.getPresetRules("main"))
            pugRules = CopyVisibleRules(options.getPresetRules("pug"))
        end
        ShowRules(options.getRules())
        RefreshPreset()
        self:Show()
    end
    if UI.WindowStack and UI.WindowStack.SetOwner then UI.WindowStack.SetOwner(frame, options.page) end
    return frame
end

function Loot.CreateHighlyContestedItemsDialog(options)
    local UI = Raider.UI.ComponentsAPI
    local dialog
    dialog = Raider.UI.ComponentsAPI.CreateTextEditor("BootyRaiderHighlyContestedItemsDialog", "Set Highly Contested Items", 8000, function(value)
        local items = {}
        for line in string.gfind((value or "") .. "\n", "([^\r\n]*)[\r\n]") do table.insert(items, line) end
        local count = options.saveHighlyContestedItems(items)
        options.refresh()
        options.printMessage("Highly Contested Items saved: " .. count .. ".")
        return true
    end)
    dialog:SetWidth(560); dialog:SetHeight(400); dialog.save:SetText("Save"); dialog.cancel:SetText("Close")
    UI.Window.StyleProjectDialog(dialog, "rules", true)
    dialog.save:ClearAllPoints(); dialog.save:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -8, 8)
    dialog.cancel:ClearAllPoints(); dialog.cancel:SetPoint("RIGHT", dialog.save, "LEFT", -8, 0)
    if Raider.Artwork then Raider.Artwork.AttachWindow(dialog) end
    if Raider.UI.ComponentsAPI.WindowStack then Raider.UI.ComponentsAPI.WindowStack.SetOwner(dialog, options.page) end
    dialog.description = Raider.UI.ComponentsAPI.CreateLabel(dialog, nil, "OVERLAY", "GameFontHighlightSmall")
    dialog.description:SetPoint("TOPLEFT", dialog, "TOPLEFT", 16, -39); dialog.description:SetWidth(528); dialog.description:SetJustifyH("LEFT")
    dialog.description:SetText("Enter one exact item name per line. Empty and duplicate lines are removed when saved.")
    dialog.bootyEditorTopInset = 68
    dialog.bootyEditorBottomInset = 52
    dialog.OpenItems = function(self)
        self:Open(table.concat(options.getHighlyContestedItems(), "\n"))
        self.scroll:Show(); self.edit:Show(); self:BringToFront(); self.edit:SetFocus()
    end
    return dialog
end
