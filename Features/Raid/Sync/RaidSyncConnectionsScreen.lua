local UI = BootyRaider.UI.ComponentsAPI
local Sync = BootyRaider.Modules.RaidSync
local inset, headingHeight, minimumStep = 12, 19, 20
local headings = {"Player", "Connection", "Sync", "With", "BootyRaider", "BootyLib"}
local columnDefinitions = {
    {key="name", minimumWidth=66, desiredWidth=110, fraction=3},
    {key="status", minimumWidth=91, desiredWidth=98, fraction=1},
    {key="activity", minimumWidth=57, desiredWidth=76, fraction=1},
    {key="partner", minimumWidth=57, desiredWidth=96, fraction=3},
    {key="raider", minimumWidth=82, desiredWidth=102, fraction=2},
    {key="lib", minimumWidth=75, desiredWidth=95, fraction=2},
}
local empty = {}
local function ContentHeight(_, view) return view.contentHeight end

function Sync.CreateConnections(parent, name, onExpire)
    local columns = {}
    for index, definition in ipairs(columnDefinitions) do
        columns[index] = {key=definition.key, minimumWidth=definition.minimumWidth,
            desiredWidth=definition.desiredWidth, fraction=definition.fraction}
    end
    local pane = UI.CreateContainer(nil, parent)
    pane:Hide()
    local scroll = UI.CreateScrollFrame(name, pane, "UIPanelScrollFrameTemplate")
    local bar = getglobal(name.."ScrollBar")
    UI.RegisterSkinnedScrollBar(bar)
    local canvas = UI.CreateContainer(nil, scroll)
    canvas:SetWidth(1); canvas:SetHeight(1)
    scroll:SetScrollChild(canvas)
    local captions = {}
    for index, title in ipairs(headings) do captions[index] = UI.CreateColumnLabel(pane, title, "gold") end
    local message = UI.CreateColumnLabel(pane, "No connections recorded.", "white")
    message:SetPoint("TOPLEFT", pane, "TOPLEFT", 5, -headingHeight)
    local view = {pane=pane, scroll=scroll, bar=bar, rows={}, data=empty}

    local function PositionCells(labels, row, height)
        local x = 5
        for index, column in ipairs(columns) do
            UI.Table.Cell(labels[index], row, x, column.width-6, height)
            x = x + column.width
        end
    end

    local function Paint()
        if not pane:IsShown() or not view.step then return end
        local offset = math.min(math.max(0, table.getn(view.data)-view.capacity),
            math.floor(scroll:GetVerticalScroll()/view.step+0.5))
        local count = math.min(view.capacity, table.getn(view.data))
        for index = table.getn(view.rows)+1, count do
            local row = UI.CreateControl(nil, pane)
            row:EnableMouse(false)
            row.labels = {}
            for col = 1, table.getn(columns) do row.labels[col] = UI.CreateColumnLabel(row, "", "white") end
            UI.StyleSelectableTableRow(row, false, false)
            view.rows[index] = row
        end
        for index, row in ipairs(view.rows) do
            local entry = index <= count and view.data[offset+index]
            if entry then
                if row.layoutRevision ~= view.layoutRevision then
                    row:ClearAllPoints()
                    row:SetPoint("TOPLEFT", pane, "TOPLEFT", 0, -headingHeight-(index-1)*view.step)
                    row:SetWidth(view.contentWidth); row:SetHeight(view.step-1)
                    PositionCells(row.labels, row, view.step-1)
                    row.layoutRevision = view.layoutRevision
                end
                if row.index ~= offset+index then
                    UI.SetAlternatingRowColor(row, nil, offset+index)
                    row.index = offset+index
                end
                for col, column in ipairs(columns) do
                    local label = row.labels[col]
                    local value = entry[column.key] or "—"
                    if label:GetText() ~= value then label:SetText(value) end
                end
                if row.offline ~= entry.offline then
                    local tone = entry.offline and 0.53 or 1
                    for _, label in ipairs(row.labels) do label:SetTextColor(tone,tone,tone) end
                    row.offline = entry.offline
                end
                if not row:IsShown() then row:Show() end
            elseif row:IsShown() then row:Hide() end
        end
    end
    local stockScroll = scroll:GetScript("OnVerticalScroll")
    scroll:SetScript("OnVerticalScroll", function()
        if stockScroll then stockScroll() end
        if not view.applying then Paint() end
    end)
    scroll:EnableMouseWheel(true)
    local function Wheel()
        if not view.maximum or view.maximum <= 0 then return end
        local offset = scroll:GetVerticalScroll() - (arg1 or 0)*view.step*3
        scroll:SetVerticalScroll(math.max(0, math.min(view.maximum, offset)))
        UI.ApplyScrollRange(scroll, bar, view.maximum)
        Paint()
    end
    scroll:SetScript("OnMouseWheel", Wheel)
    pane:EnableMouseWheel(true)
    pane:SetScript("OnMouseWheel", Wheel)

    local function Arrange()
        if not view.width then return end
        local height = math.max(1, view.height-headingHeight)
        local capacity = math.max(1, math.floor(height/minimumStep))
        local count = table.getn(view.data)
        local step = count >= capacity and height/capacity or math.min(height,minimumStep)
        view.contentHeight = math.max(height,count*step)
        local width, logicalHeight, _, maximum = UI.ResolveScrollLayout(view.width,height,UI.ScrollGutter,ContentHeight,view)
        local geometryChanged = width~=view.contentWidth or step~=view.step
        local scrollChanged = geometryChanged or height~=view.viewportHeight or maximum~=view.maximum
        local offset = view.step and math.floor(scroll:GetVerticalScroll()/view.step+0.5) or 0
        view.step,view.capacity,view.contentWidth,view.maximum,view.viewportHeight = step,capacity,width,maximum,height
        if geometryChanged then
            view.layoutRevision = (view.layoutRevision or 0) + 1
            UI.Table.AllocateColumnWidths(columns,width-5)
            PositionCells(captions,pane,headingHeight)
        end
        if scrollChanged then
            view.applying = true
            scroll:ClearAllPoints();scroll:SetPoint("TOPLEFT",pane,"TOPLEFT",0,-headingHeight)
            scroll:SetWidth(width);scroll:SetHeight(height)
            canvas:SetWidth(width);canvas:SetHeight(logicalHeight)
            UI.LayoutScrollBar(bar,pane,width+3,-headingHeight-12,height-24)
            if scroll.UpdateScrollChildRect then scroll:UpdateScrollChildRect() end
            scroll:SetVerticalScroll(math.min(maximum,offset*step))
            UI.ApplyScrollRange(scroll,bar,maximum)
            view.applying = nil
        end
        if count==0 then message:Show() else message:Hide() end
        Paint()
    end

    function view:Layout(width, height, top)
        local contentWidth, contentHeight = math.max(1,width-2*inset), math.max(1,height-top-inset)
        if contentWidth==self.width and contentHeight==self.height and top==self.top then return end
        self.width,self.height,self.top=contentWidth,contentHeight,top
        pane:ClearAllPoints();pane:SetPoint("TOPLEFT",parent,"TOPLEFT",inset,-top)
        pane:SetWidth(contentWidth);pane:SetHeight(contentHeight)
        Arrange()
    end

    local function Expire()
        local now=type(GetTime)=="function" and GetTime() or time()
        if view.expiry and now>=view.expiry then onExpire() end
    end
    function view:Show(data, expiry)
        self.data,self.expiry=data,expiry
        pane:Show()
        pane:SetScript("OnUpdate",expiry and Expire or nil)
        Arrange()
    end
    function view:Hide()
        pane:Hide()
        UI.SetScrollBarVisible(bar,false)
        pane:SetScript("OnUpdate",nil)
        self.data,self.expiry,self.maximum=empty,nil,nil
        scroll:SetVerticalScroll(0)
    end
    return view
end
