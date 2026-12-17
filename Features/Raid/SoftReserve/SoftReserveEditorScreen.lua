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
    UI.BindCheckboxLabel(frame.exception, function() end, frame.exceptionLabel:GetStringWidth() + 8)
    local function Save(confirmed)
        local audit=Raider.Services.RaidAudit
        if audit and audit.CheckEditBase then
            local current,reason=audit.CheckEditBase(frame.editBase)
            if not current then frame:SetMessage(reason);return end
        end
        if getAttendance() ~= frame.attendance then frame:SetMessage("The session roster changed. Reopen the editor."); return end
        local member=Raider.Services.RaidRes.FindParticipant(frame.attendance, frame.memberName)
        if not member then frame:SetMessage("This player is no longer in the session. Reopen the editor.");return end
        local hasRights=Raider.Services.Raid.HasSoftReserveRights(member)
        local allowed = (not hasRights or originalException) and frame.exception:GetChecked() and true or false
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
        local reserves = Raider.Services.RaidRes
        if changed or allowed ~= originalException or reserves.FindPendingCustomReview(frame.attendance,frame.memberName) then
            local ok, failure = reserves.SetMemberReservations(frame.attendance,frame.memberName,selected,allowed)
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
        local canEditException=not Raider.Services.Raid.HasSoftReserveRights(member) or originalException
        UI.SetButtonEnabled(self.exception,canEditException)
        UI.SetButtonEnabled(self.exception.labelHit,canEditException)
        self.exceptionLabel:SetAlpha(canEditException and 1 or 0.45)
        self.exception:SetChecked(originalException)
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
    local inset, listTop, lineHeight, footerHeight, pagerHeight = 8, 52, 23, 22, 24
    local minHeight = listTop + lineHeight + footerHeight + pagerHeight + 2 * inset + 12
    local frame=Dialog("BootyRaiderReserveReview", "Reapply custom SR changes", page, minHeight)
    frame.help=UI.CreateLabel(frame,nil,"OVERLAY","GameFontHighlightSmall")
    frame.help:SetPoint("TOPLEFT",frame,"TOPLEFT",inset,-32)
    frame.help:SetPoint("TOPRIGHT",frame,"TOPRIGHT",-inset,-32)
    frame.help:SetHeight(16);frame.help:SetJustifyH("LEFT")
    local setReserve="Set SR:"
    frame.help:SetText(setReserve)
    local itemInset=math.ceil(frame.help:GetStringWidth())+6
    frame.help:SetText("Select changes to apply. Unchecked changes will be discarded.")
    frame.selected={}
    local list={values={}, lines={}, rows={}, offset=0, pageSize=1}
    frame.list=list
    list.count=UI.CreateLabel(frame,nil,"OVERLAY","GameFontHighlightSmall")
    list.count:SetWidth(44);list.count:SetHeight(22);list.count:SetJustifyH("CENTER")
    list.previous=PageArrow(frame,"left");list.previous:SetPoint("RIGHT",list.count,"LEFT",-4,0)
    list.next=PageArrow(frame,"right");list.next:SetPoint("LEFT",list.count,"RIGHT",4,0)
    frame.selectAll=UI.CreateButton(frame,nil,"Select All",92,footerHeight)
    frame.save:SetText("Apply selected")
    UI.StyleActionButton(frame.save);UI.StyleActionButton(frame.selectAll)

    local function UpdateChecks()
        local all=table.getn(list.values)>0
        for index in ipairs(list.values) do if not frame.selected[index] then all=false;break end end
        for _,row in ipairs(list.rows) do
            if row.valueIndex then row.check:SetChecked(frame.selected[row.valueIndex] and 1 or nil) end
        end
        frame.selectAll:SetText(all and "Deselect All" or "Select All")
        return all
    end
    local function ToggleRow(row)
        if not row.valueIndex then return end
        frame.selected[row.valueIndex]=not frame.selected[row.valueIndex]
        UpdateChecks()
    end
    frame.selectAll:SetScript("OnClick",function()
        local all=UpdateChecks()
        for index in ipairs(list.values) do frame.selected[index]=not all end
        UpdateChecks()
    end)

    local function RowLabel(row)
        local label=UI.CreateLabel(row,nil,"OVERLAY","GameFontHighlightSmall")
        label:SetHeight(lineHeight);label:SetJustifyH("LEFT");label:SetJustifyV("MIDDLE")
        if label.SetWordWrap then label:SetWordWrap(false) end
        return label
    end
    local function CreateRow()
        local row=UI.CreateControl(nil,frame)
        UI.StyleSelectableTableRow(row,false,false)
        row.check=UI.CreateCheckButton(nil,row,"UICheckButtonTemplate")
        row.check:SetWidth(20);row.check:SetHeight(20)
        row.check:SetPoint("CENTER",row,"TOPLEFT",13,-lineHeight/2)
        row.check:SetScript("OnClick",function() ToggleRow(row) end)
        row:SetScript("OnClick",function() ToggleRow(row) end)
        row.player=RowLabel(row);row.player:SetPoint("TOPLEFT",row,"TOPLEFT",29,0)
        row.action=RowLabel(row);row.action:SetPoint("LEFT",row.player,"RIGHT",8,0)
        row.items={}
        return row
    end
    local function CreateItem(row)
        local item={caption=RowLabel(row)}
        item.target=UI.CreateItemNameTarget(row,item.caption,function(_,target)
            UI.ShowItemTooltip(item,target)
            if not item.itemLink then item.caption:SetText(UI.GetItemLabel(item.itemId,item.itemName)) end
        end,function(_,target)
            if not UI.HandleItemClick(item,target) then ToggleRow(row) end
        end)
        return item
    end
    function frame:LayoutContent(width,height)
        if not list.lines[1] then return end
        local contentWidth=width-2*inset
        local messageWidth=contentWidth-self.selectAll:GetWidth()-self.save:GetWidth()-2*inset
        self.message:SetWidth(messageWidth);self.message:SetHeight(0)
        local messageHeight=math.max(footerHeight,UI.MeasureTextHeight(self.message,messageWidth,true))
        self.message:SetHeight(messageHeight)
        local bodyHeight=height-listTop-messageHeight-2*inset
        local size=math.max(1,math.floor(bodyHeight/lineHeight))
        local total=table.getn(list.lines)
        local paging=total>size
        if paging then size=math.max(1,math.floor((bodyHeight-pagerHeight)/lineHeight)) end
        list.pageSize=size
        list.offset=math.min(math.floor(list.offset/size),math.floor((total-1)/size))*size
        local nextLine,lastLine=list.offset+1,math.min(total,list.offset+size)
        local playerWidth=math.floor(contentWidth*0.26)
        local actionX=29+playerWidth+8
        local rowIndex,y=0,listTop
        while nextLine<=lastLine do
            local line=list.lines[nextLine]
            local rowEnd=nextLine
            while rowEnd<lastLine and list.lines[rowEnd+1].index==line.index do rowEnd=rowEnd+1 end
            rowIndex=rowIndex+1
            local row=list.rows[rowIndex] or CreateRow()
            list.rows[rowIndex]=row
            row.valueIndex=line.index;row.value=list.values[line.index]
            row:ClearAllPoints();row:SetPoint("TOPLEFT",self,"TOPLEFT",inset,-y)
            row:SetWidth(contentWidth);row:SetHeight((rowEnd-nextLine+1)*lineHeight-1)
            UI.SetAlternatingRowColor(row,nil,line.index)
            row.player:SetWidth(playerWidth);row.player:SetText(line.player)
            row.action:SetWidth(contentWidth-actionX-8);row.action:SetText(line.action)
            local itemCount=0
            for index=nextLine,rowEnd do
                local entry=list.lines[index]
                if entry.item then
                    itemCount=itemCount+1
                    local item=row.items[itemCount] or CreateItem(row)
                    row.items[itemCount]=item
                    local itemId,_,name,color=UI.GetItemLinkParts(entry.item)
                    item.itemId=itemId or Raider.Services.ItemReference.Id(entry.item)
                    item.itemLink=itemId and entry.item or nil
                    item.itemName=name
                    item.caption:SetText(color and ("|c"..color.."["..name.."]|r")
                        or item.itemId and UI.GetItemLabel(item.itemId,name) or tostring(entry.item))
                    local itemX=actionX+itemInset
                    local itemWidth=contentWidth-itemX-8
                    item.caption:ClearAllPoints()
                    item.caption:SetPoint("TOPLEFT",row,"TOPLEFT",itemX,-(index-nextLine)*lineHeight)
                    item.caption:SetWidth(itemWidth);item.caption:Show()
                    item.target:Fit(item.itemId and entry.item or nil,itemWidth)
                end
            end
            for index=itemCount+1,table.getn(row.items) do
                local item=row.items[index];item.caption:Hide();item.target:Fit(nil)
            end
            row:Show();y=y+(rowEnd-nextLine+1)*lineHeight
            nextLine=rowEnd+1
        end
        for index=rowIndex+1,table.getn(list.rows) do
            local row=list.rows[index]
            row.value=nil;row.valueIndex=nil;row:Hide()
            for _,item in ipairs(row.items) do item.target:Fit(nil) end
        end
        UpdateChecks()
        local visibility=paging and "Show" or "Hide"
        list.count[visibility](list.count);list.previous[visibility](list.previous);list.next[visibility](list.next)
        if paging then
            list.count:ClearAllPoints();list.count:SetPoint("TOP",self,"TOP",0,-y-2)
            list.count:SetText((math.floor(list.offset/size)+1) .. "/" .. math.ceil(total/size))
            UI.SetButtonEnabled(list.previous,list.offset>0)
            UI.SetButtonEnabled(list.next,lastLine<total)
            y=y+pagerHeight
        end
        self.save:ClearAllPoints();self.save:SetPoint("TOPRIGHT",self,"TOPRIGHT",-inset,-y-5-(messageHeight-footerHeight)/2)
        self.selectAll:ClearAllPoints();self.selectAll:SetPoint("TOPLEFT",self,"TOPLEFT",inset,-y-5-(messageHeight-footerHeight)/2)
    end
    function list:Refresh() frame:LayoutContent(frame:GetWidth(),frame:GetHeight()) end
    function frame:SetMessage(text)
        self.message:SetText(text or "");list:Refresh()
    end
    list.previous:SetScript("OnClick",function() list.offset=math.max(0,list.offset-list.pageSize);list:Refresh() end)
    list.next:SetScript("OnClick",function()
        if list.offset+list.pageSize<table.getn(list.lines) then list.offset=list.offset+list.pageSize;list:Refresh() end
    end)
    UI.Window.MakeResizable(frame,{minWidth=580,minHeight=minHeight,save=function() frame.hasUserSize=true end})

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
        local selected={}
        for index,sourceIndex in ipairs(list.sourceIndices) do selected[sourceIndex]=frame.selected[index] end
        local ok,failure=Raider.Services.RaidRes.ReapplyCustomChanges(attendance,importInfo,selected)
        if not ok then frame:SetMessage(failure); return end
        frame:Hide(); refresh()
    end)
    function frame:Open()
        self.attendance=getAttendance(); self.importInfo=self.attendance and self.attendance.softReserveImport
        if not SoftReserve.GetPendingReview(self.attendance) then return false end
        local audit=Raider.Services.RaidAudit
        self.raidId=self.attendance.syncRaidId
        local keys={"import:sr","raid:lifecycle"}
        self.importValue=audit.ImportValue(self.importInfo)
        self.selected={};list.values={};list.sourceIndices={};list.lines={};list.offset=0
        for sourceIndex,change in ipairs(self.importValue.review or {}) do
            if Raider.Services.RaidRes.IsCustomReviewPending(self.attendance,change) then
                table.insert(list.values,change);table.insert(list.sourceIndices,sourceIndex)
                table.insert(keys,"sr:"..string.lower(change.name))
            end
        end
        self.editBase=audit.CaptureEditBase(self.attendance,keys)
        for index,change in ipairs(list.values) do
            local player=SoftReserve.SoftReservePlayerLabel(change.name,self.attendance)
            if change.kind=="exception" then
                table.insert(list.lines,{index=index,player=player,action=change.allowed and "Allow SR exception" or "Remove SR exception"})
            elseif change.optOut then
                table.insert(list.lines,{index=index,player=player,action="No Soft Reserve"})
            elseif change.itemIds and change.itemIds[1] then
                for _,item in ipairs(change.itemIds) do
                    table.insert(list.lines,{index=index,player=player,action=setReserve,item=item})
                end
            else table.insert(list.lines,{index=index,player=player,action="Remove SR"}) end
        end
        local lines=math.min(table.getn(list.lines),9)
        local initialHeight=listTop+lines*lineHeight+footerHeight+2*inset
        if table.getn(list.lines)>lines then initialHeight=initialHeight+pagerHeight end
        if not self.hasUserSize then self:SetHeight(math.max(minHeight,initialHeight)) end
        self:SetMessage()
        if UI.WindowStack then UI.WindowStack.WithOwner(page, function() self:Show() end) else self:Show() end
        return true
    end
    frame:SetScript("OnHide",function()
        list.values={};list.sourceIndices={};list.lines={};frame.attendance=nil;frame.importInfo=nil;frame.selected={}
        for _,row in ipairs(list.rows) do
            row.value=nil;row.valueIndex=nil;row:Hide()
            for _,item in ipairs(row.items) do item.target:Fit(nil);item.caption:Hide() end
        end
        frame.importValue=nil;frame.editBase=nil;frame.raidId=nil
    end)
    return frame
end
