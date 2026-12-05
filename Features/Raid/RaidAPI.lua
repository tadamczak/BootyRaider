local Raider = BootyRaider
local Runtime = Raider.Runtime
local Raid = {}
Raider.Modules.Raid = Raid
Raider.Modules.RaidScreen = Raid

function Raid.RequestHistoryOnShow(view)
    local show=view.Show
    function view:Show()
        show(self)
        Runtime.RequestHistoryAuthority()
    end
    return view
end
