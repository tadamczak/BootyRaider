local Raider = BootyRaider
local Roster = { List = {}, Groups = {} }
Raider.Modules.RaidRoster = Roster

function Roster.GetPageSpan(page)
    if page.bootyCompactGroupWidth then return page.bootyCompactGroupWidth, page.bootyCompactGroupHeight end
    if page.detachedLootMaster then return math.max(1, page:GetParent():GetWidth() - 8), math.max(1, page:GetParent():GetHeight() - 28) end
    local left, right = page:GetLeft(), page:GetRight()
    local bottom, top = page:GetBottom(), page:GetTop()
    return left and right and (right - left) or page:GetWidth(),
        bottom and top and (top - bottom) or page:GetHeight()
end

function Roster.OnRaidMemberHide()
    this.bootyRaidHovered=nil
    if this.bootyProjectOutline then this.bootyProjectOutline:Hide() end
    Raider.UI.ComponentsAPI.SetAtlasHighlight(this, false)
end
