local Raider = BootyRaider
local UI = Raider.UI.ComponentsAPI
local SoftReserve = Raider.Modules.SoftReserve

local function Dialog(name, title, page, height)
    local frame = UI.CreateContainer(name, UIParent)
    local width, inset, gap = 640, 12, 12
    frame:SetWidth(width); frame:SetHeight(height); frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    frame:EnableMouse(true); frame:Hide()
    if frame.SetClampedToScreen then frame:SetClampedToScreen(true) end
    UI.Window.ApplyProjectSurface(frame)
    frame.title = UI.CreateHeading(frame, title, 1, "gold", "raids")
    frame.title:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -12)
    frame.close = UI.CreateWindowButton(frame, nil, "close")
    frame.close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -8)
    frame.close:SetScript("OnClick", function() frame:Hide() end)
    frame.save = UI.CreateButton(frame, nil, "Save", 130, 22)
    frame.save:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -inset, inset)
    local messageWidth = width - 2*inset - gap - frame.save:GetWidth()
    frame.message = UI.CreateLabel(frame, nil, "OVERLAY", "GameFontHighlightSmall")
    frame.message:SetPoint("RIGHT", frame.save, "LEFT", -gap, 0)
    frame.message:SetWidth(messageWidth)
    frame.message:SetJustifyH("LEFT"); frame.message:SetJustifyV("MIDDLE")
    if frame.message.SetWordWrap then frame.message:SetWordWrap(true) end
    if frame.message.SetNonSpaceWrap then frame.message:SetNonSpaceWrap(true) end
    function frame:SetMessage(text)
        self.message:SetText(text or "")
        local buttonHeight = self.save:GetHeight()
        local footerHeight = math.ceil(math.max(buttonHeight, UI.MeasureTextHeight(self.message, messageWidth, true)))
        self.message:SetHeight(footerHeight)
        local extra = footerHeight - buttonHeight
        local fullHeight = (self.bodyHeight or height) + extra
        if self:GetHeight() ~= fullHeight then self:SetHeight(fullHeight) end
        self.save:ClearAllPoints()
        self.save:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", -inset, inset + extra/2)
    end
    UI.Window.StyleProjectDialog(frame, "raids")
    if Raider.Artwork then Raider.Artwork.AttachWindow(frame) end
    if UI.WindowStack then UI.WindowStack.SetOwner(frame, page) end
    return frame
end

-- Fixed-size row pools with explicit pages avoid hidden overflowing rows and
-- never allocate new controls while filtering or paging.
local function PageArrow(frame, direction)
    local icon = UI.ClassicAsset("Icons\\chevron_" .. direction .. ".tga")
    local button = UI.CreateIconButton(frame, nil, icon, 22, 4, UI.Theme.colors.goldIcon)
    UI.AttachGoldHoverBorder(button, 0.35, 0.35, 0.35, 1)
    return button
end

local function PagedList(frame, x, width, top, render, clicked, showItem, hideEmptyPager)
    local pageSize, rowHeight, rowStep = 9, 22, 23
    local list = {offset=0, values={}, rows={}}
    list.previous = PageArrow(frame, "left")
    function list:PlacePager(rows)
        if self.pagerRows == rows then return end
        self.pagerRows = rows
        self.previous:ClearAllPoints()
        self.previous:SetPoint("TOPLEFT", frame, "TOPLEFT", x, top - rows * rowStep - 3)
    end
    list:PlacePager(pageSize)
    list.count = UI.CreateLabel(frame, nil, "OVERLAY", "GameFontHighlightSmall")
    list.count:SetPoint("LEFT", list.previous, "RIGHT", 8, 0)
    list.next = PageArrow(frame, "right")
    list.next:SetPoint("LEFT", list.count, "RIGHT", 8, 0)
    function list:Refresh()
        local total = table.getn(self.values)
        self.offset = math.max(0, math.min(self.offset, math.floor((total-1)/pageSize)*pageSize))
        for index = 1, pageSize do
            local row, value = self.rows[index], self.values[self.offset+index]
            row.value, row.valueIndex = value, self.offset+index
            if value then render(row, value); row:Show() else row:Hide() end
            if row.itemNameTarget then row.itemNameTarget:Fit(value, width-12) end
        end
        self.count:SetText(total .. (total==1 and " entry" or " entries"))
        if hideEmptyPager then
            local setVisible = total > 0 and "Show" or "Hide"
            self.previous[setVisible](self.previous); self.count[setVisible](self.count); self.next[setVisible](self.next)
        end
        UI.SetButtonEnabled(self.previous, self.offset>0)
        UI.SetButtonEnabled(self.next, self.offset+pageSize<total)
    end
    for index = 1, pageSize do
        local row = UI.CreateSelectionButton(frame, nil, "", width, rowHeight)
        row:SetPoint("TOPLEFT", frame, "TOPLEFT", x, top-(index-1)*rowStep)
        UI.SetButtonLabelInsets(row, 6, 6); row.label:SetJustifyH("LEFT")
        local function Activate(source)
            if source.value then clicked(source.value, source.valueIndex) end
        end
        row:SetScript("OnClick", function() Activate(this) end)
        if showItem and UI.CreateItemNameTarget then
            row.itemNameTarget = UI.CreateItemNameTarget(row, row.label, showItem, Activate)
        elseif showItem then
            row:SetScript("OnEnter", function() showItem(this, this) end)
            row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        else
            UI.AttachTooltip(row, "Soft Reserve", function() return row.fullText or "" end)
        end
        list.rows[index] = row
    end
    list.previous:SetScript("OnClick", function() list.offset=math.max(0,list.offset-pageSize); list:Refresh() end)
    list.next:SetScript("OnClick", function() if list.offset+pageSize<table.getn(list.values) then list.offset=list.offset+pageSize; list:Refresh() end end)
    return list
end

local function ItemText(id)
    return Raider.Services.ItemReference.Name(id) or ("Item #" .. id)
end

function SoftReserve.CreateReserveEditor(page, getAttendance, refresh)
    local frame = Dialog("BootyRaiderReserveEditor", "Edit Soft Reserves", page, 366)
    local selected, allItems, originalIds, originalException = {}, {}, {}, false
    local reference = Raider.Services.ItemReference
    frame.search = UI.CreateFramedEditBox(frame, nil, 197)
    frame.search:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -62); frame.search:SetAutoFocus(false)
    frame.search:SetMaxLetters(300)
    UI.AttachPlaceholder(frame.search, "Search, type or link an item...")
    frame.selectedTitle = UI.CreateLabel(frame, nil, "OVERLAY", "GameFontNormalSmall")
    frame.selectedTitle:SetPoint("TOPLEFT", frame, "TOPLEFT", 330, -68)
    frame.selectedTitle:SetText("Selected SR (click to remove)")
    local available, chosen
    local itemLoader = UI.CreateTooltip("BootyRaiderReserveItemLoader", frame)
    frame.itemLoader=itemLoader
    local requested = {}
    -- Keep successful lookups for this editor's lifetime, including across
    -- row reuse and transient client cache misses. Never persist UI labels.
    local itemNames, itemLabels = {}, {}
    local function ResolvedName(id)
        return itemNames[tonumber(id)] or ItemText(id)
    end
    local function RefreshItemTick()
        frame.itemWait=frame.itemWait+(arg1 or 0);frame.itemElapsed=frame.itemElapsed+(arg1 or 0)
        if frame.itemElapsed>=0.25 then frame.itemElapsed=0;chosen:Refresh();available:Refresh() end
        if frame.itemWait>=2 then frame:SetScript("OnUpdate",nil);frame.itemWait=nil end
    end
    local function LoadItem(id)
        id=tonumber(id)
        if not id or itemLabels[id] or GetItemInfo(id) or requested[id] then return end
        requested[id]=true
        itemLoader:SetOwner(frame,"ANCHOR_NONE");itemLoader:SetHyperlink("item:"..id..":0:0:0");itemLoader:Hide()
        frame.itemWait=0;frame.itemElapsed=0
        frame:SetScript("OnUpdate",RefreshItemTick)
    end
    local function RenderItem(row, id)
        local linkedId = reference.LinkItemId(id)
        row.itemId, row.itemLink = linkedId or tonumber(id), linkedId and id or nil
        LoadItem(row.itemId)
        if row.itemId and GetItemInfo(row.itemId) then
            itemNames[row.itemId]=Raider.Services.ItemReference.Name(row.itemId)
            itemLabels[row.itemId]=UI.GetItemLabel(row.itemId)
        end
        row.fullText = ResolvedName(id)
        if row.itemId then
            row:SetText(row.itemLink or itemLabels[row.itemId] or UI.GetItemLabel(row.itemId))
        else row:SetText(UI.ShortenText(row.fullText, 38)) end
        local selectedId = reference.LinkItemId(selected[1]) or selected[1]
        UI.SetClassicButtonSelected(row, selectedId==(linkedId or id))
        UI.ApplyDropdownChoiceSurface(row)
    end
    local function LayoutOptions()
        local rows = math.min(9, math.max(table.getn(available.values), table.getn(chosen.values)))
        available:PlacePager(rows); chosen:PlacePager(rows)
        frame.bodyHeight = 133 + rows * 23 + (rows > 0 and 26 or 0)
        frame:SetMessage(frame.message:GetText())
    end
    local function Filter()
        local text = frame.search:GetText() or ""
        local linkedId = reference.LinkItemId(text)
        local query = string.lower(text)
        available.values = {}
        for _, id in ipairs(allItems) do
            if linkedId == id or not linkedId and (query=="" or string.find(string.lower(ResolvedName(id)),query,1,true) or string.find(tostring(id),query,1,true)) then
                table.insert(available.values,id)
            end
        end
        available.offset=0; available:Refresh(); LayoutOptions()
    end
    local function ShowReserveItem(row, target)
        if row.itemId then
            UI.ShowItemTooltip(row, target)
            if row.itemLink or itemLabels[row.itemId] then row:SetText(row.itemLink or itemLabels[row.itemId])
            elseif GetItemInfo(row.itemId) then chosen:Refresh(); available:Refresh() end
        elseif row.fullText then
            UI.AnchorTooltip(target); GameTooltip:SetText(row.fullText); GameTooltip:Show()
        end
    end
    available = PagedList(frame, 12, 295, -94, RenderItem, function(id)
        selected={id}; chosen.values=selected; chosen:Refresh(); available:Refresh(); LayoutOptions()
    end, ShowReserveItem, true)
    chosen = PagedList(frame, 330, 298, -94, RenderItem, function(_, index)
        table.remove(selected,index); chosen:Refresh(); available:Refresh(); LayoutOptions()
    end, ShowReserveItem, true)
    frame.addName = UI.CreateButton(frame, nil, "Add Item", 90, 22)
    frame.addName:SetPoint("TOPLEFT", frame, "TOPLEFT", 217, -62)
    frame.addName:SetScript("OnClick", function()
        local text = frame.search:GetText()
        local linkId = reference.LinkItemId(text)
        local item = linkId and text or reference.NormalizeName(text)
        if not item then frame:SetMessage("Enter an item name or Shift-click an item."); return end
        selected={item}; chosen.values=selected; chosen:Refresh(); available:Refresh(); LayoutOptions()
        frame:SetMessage(linkId and "Added: " .. (reference.Name(item) or ItemText(linkId)) or "Added by name: " .. item)
    end)
    frame.available, frame.chosen = available, chosen
    frame.search:SetScript("OnTextChanged", Filter)
    frame.exception = UI.CreateCheckButton(nil, frame, "UICheckButtonTemplate")
    frame.exception:SetWidth(22); frame.exception:SetHeight(22)
    frame.exception:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -34)
    frame.exceptionLabel = UI.CreateLabel(frame, nil, "OVERLAY", "GameFontHighlightSmall")
    frame.exceptionLabel:SetPoint("LEFT", frame.exception, "RIGHT", 4, 0)
    frame.exceptionLabel:SetText("Allow to SR without loot rights")
    local function CurrentMember()
        for collectionIndex=1,2 do
            local members=frame.attendance and (collectionIndex==1 and frame.attendance.members or frame.attendance.departedMembers)
            for _,member in ipairs(members or {}) do if member.name==frame.memberName then return member end end
        end
    end
    local function Save(confirmed)
        local audit=Raider.Services.RaidAudit
        if audit and audit.CheckEditBase then
            local current,reason=audit.CheckEditBase(frame.editBase)
            if not current then frame:SetMessage(reason);return end
        end
        if getAttendance() ~= frame.attendance then frame:SetMessage("The session roster changed. Reopen the editor."); return end
        local member=CurrentMember()
        if not member then frame:SetMessage("This player is no longer in the session. Reopen the editor.");return end
        local hasRights=Raider.Services.Raid.HasSoftReserveRights(member)
        local allowed = not hasRights and frame.exception:GetChecked() and true or false
        if allowed and table.getn(selected)==0 then frame:SetMessage("Select an SR before enabling an exception."); return end
        if not hasRights and not allowed and table.getn(selected)>0 and not confirmed then
            if not frame.confirm then
                frame.confirm=UI.Window.CreateProjectConfirmation("BootyRaiderReserveRightsConfirm","No SR loot rights","Save anyway","raids")
                if Raider.Artwork then Raider.Artwork.AttachWindow(frame.confirm) end
                if UI.WindowStack then UI.WindowStack.SetOwner(frame.confirm,frame) end
            end
            frame.confirm:Open(frame.memberName.." has no SR loot rights. Save this SR without an exception?",function() Save(true) end)
            return
        end
        local changed = table.getn(selected) ~= table.getn(originalIds)
        for index, id in ipairs(selected) do if (reference.LinkItemId(id) or id) ~= originalIds[index] then changed = true end end
        if changed or allowed ~= originalException then
            local ok, failure = Raider.Services.RaidRes.SetMemberReservations(frame.attendance,frame.memberName,selected,allowed)
            if not ok then frame:SetMessage(failure); return end
        end
        frame:Hide(); refresh()
    end
    frame.save:SetScript("OnClick",function() Save(false) end)
    function frame:Open(member)
        self.attendance=getAttendance(); self.memberName=member.name
        local audit=Raider.Services.RaidAudit
        self.editBase=audit and audit.CaptureEditBase and audit.CaptureEditBase(self.attendance,
            {"sr:"..string.lower(member.name),"member:"..string.lower(member.name),"raid:loot-rules"}) or nil
        self.title:SetText("Soft Reserves: " .. member.name)
        local failure
        allItems,failure=Raider.Services.RaidItemCatalog.GetItems(self.attendance.raidName)
        allItems=allItems or {}; selected={}; originalIds={}
        for index,id in ipairs(member.srItemIds or {}) do originalIds[index]=id end
        if originalIds[1] then selected[1]=originalIds[1] end
        originalException=member.srException==true
        local hasRights=Raider.Services.Raid.HasSoftReserveRights(member)
        UI.SetButtonEnabled(self.exception,not hasRights)
        self.exceptionLabel:SetAlpha(hasRights and 0.45 or 1)
        self.exception:SetChecked(not hasRights and originalException)
        local notice = failure and "Type an item name or Shift-click an item, then click Add Item."
        if table.getn(originalIds)>1 then notice="This editor saves one SR. Choose the item to keep or close this window to keep the imported reservations." end
        self:SetMessage(notice)
        chosen.values=selected; chosen.offset=0; chosen:Refresh(); self.search:SetText(""); Filter(); self:Show()
        if selected[1] then
            for index,id in ipairs(available.values) do if id==selected[1] then available.offset=math.floor((index-1)/9)*9;break end end
            available:Refresh()
        end
    end
    frame:SetScript("OnHide", function()
        frame.search:ClearFocus()
        frame:SetScript("OnUpdate",nil);frame.itemWait=nil;requested={};itemLoader:Hide()
        if frame.confirm then frame.confirm:Hide() end
        allItems={}; selected={}; originalIds={}; available.values={}; chosen.values={}
        available:Refresh(); chosen:Refresh(); frame.attendance=nil;frame.editBase=nil
    end)
    UI.AttachItemLinkInput(frame, frame.search, reference.LinkItemId)
    return frame
end

function SoftReserve.CreateReserveReview(page, getAttendance, refresh)
    local frame=Dialog("BootyRaiderReserveReview", "Reapply custom SR changes", page, 410)
    frame.help=UI.CreateLabel(frame,nil,"OVERLAY","GameFontHighlightSmall")
    frame.help:SetPoint("TOPLEFT",frame,"TOPLEFT",12,-45)
    frame.help:SetText("Select changes to apply to the new import. Unchecked changes will be discarded.")
    frame.selected={}
    frame.list=PagedList(frame,12,616,-78,function(row,change)
        local detail
        if change.kind=="exception" then detail=change.allowed and "Allow SR exception" or "Remove SR exception"
        elseif change.optOut then detail="No Soft Reserve"
        else
            local labels={}
            for _,id in ipairs(change.itemIds or {}) do table.insert(labels,ItemText(id)) end
            detail=table.getn(labels)>0 and ("Set SR: " .. table.concat(labels,", ")) or "Remove SR"
        end
        row.fullText=change.name .. " - " .. detail
        row:SetText((frame.selected[row.valueIndex] and "[x] " or "[ ] ") .. UI.ShortenText(row.fullText,90))
    end,function(_,index) frame.selected[index]=not frame.selected[index]; frame.list:Refresh() end)
    frame.save:SetText("Apply selected")
    frame.save:SetScript("OnClick",function()
        local attendance=getAttendance()
        if not frame.attendance or not attendance or attendance~=frame.attendance and
            (not frame.raidId or attendance.syncRaidId~=frame.raidId) then
            frame:SetMessage("The raid session changed. Reopen Import SR.");return
        end
        local audit=Raider.Services.RaidAudit
        if frame.editBase then
            -- Projection replaces the attendance table, even for this officer's
            -- own import. Check causal data, not that transient table identity.
            -- Unselected players may still receive unrelated SR edits.
            local baseline={raidId=frame.editBase.raidId,heads={},keys={"import:sr","raid:lifecycle"}}
            for index,change in ipairs(frame.list.values) do
                if frame.selected[index] then table.insert(baseline.keys,"sr:"..string.lower(change.name)) end
            end
            for _,key in ipairs(baseline.keys) do baseline.heads[key]=frame.editBase.heads[key] end
            if not audit.CheckEditBase(baseline) then
                frame:SetMessage("SR data changed. Your selections are kept.\nReopen Import SR to review the latest changes.");return
            end
        end
        local importInfo=attendance.softReserveImport
        if not importInfo or not Raider.Services.RaidJournal.Equal(frame.importValue,audit.ImportValue(importInfo)) then
            frame:SetMessage("The import changed. Reopen Import SR to review the latest changes.");return
        end
        if frame.editBase then
            -- A remote operation can arrive before Open, while its projection
            -- is still queued. Fresh heads alone do not make the old view fresh.
            local journal,db=Raider.Services.RaidJournal,Raider.Database.Ensure()
            local imported=journal.GetRecord(db,frame.raidId,"import:sr")
            local ready=not imported or not imported.deleted and journal.Equal(imported.value,frame.importValue)
            for index,change in ipairs(frame.list.values) do
                if ready and frame.selected[index] then
                    local record=journal.GetRecord(db,frame.raidId,"sr:"..string.lower(change.name))
                    for _,member in ipairs(attendance.members or {}) do
                        if string.lower(member.name)==string.lower(change.name) and record then
                            ready=not record.deleted and journal.Equal(record.value,audit.SRValue(member,attendance));break
                        end
                    end
                end
            end
            if not ready then frame:SetMessage("New SR updates are loading. Try Apply selected again.");return end
        end
        local ok,failure=Raider.Services.RaidRes.ReapplyCustomChanges(attendance,importInfo,frame.selected)
        if not ok then frame:SetMessage(failure); return end
        frame:Hide(); refresh()
    end)
    function frame:Open()
        self.attendance=getAttendance(); self.importInfo=self.attendance and self.attendance.softReserveImport
        local changes=self.importInfo and self.importInfo.customReview
        if table.getn(changes or {})==0 then return false end
        local audit=Raider.Services.RaidAudit
        self.raidId=self.attendance.syncRaidId
        local keys={"import:sr","raid:lifecycle"}
        for _,change in ipairs(changes) do table.insert(keys,"sr:"..string.lower(change.name)) end
        self.editBase=audit.CaptureEditBase(self.attendance,keys)
        self.importValue=audit.ImportValue(self.importInfo)
        self.selected={}; self.list.values=self.importValue.review; self.list.offset=0; self.list:Refresh()
        self:SetMessage("Closing this window keeps the review pending. Reopen it from Import SR.")
        if UI.WindowStack then UI.WindowStack.WithOwner(page, function() self:Show() end) else self:Show() end
        return true
    end
    frame:SetScript("OnHide",function()
        frame.list.values={};frame.list:Refresh();frame.attendance=nil;frame.importInfo=nil;frame.selected={}
        frame.importValue=nil;frame.editBase=nil;frame.raidId=nil
    end)
    return frame
end
