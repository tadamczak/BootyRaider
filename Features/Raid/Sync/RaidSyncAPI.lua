local Raider = BootyRaider
local UI = Raider.UI.ComponentsAPI
local Sync = {}
Raider.Modules.RaidSync = Sync

local current
function Sync.ConnectionsVisible() return current and current.tab=="connections" and current:IsVisible() and not current.private end
function Sync.Open(record,owner,switchSessions)
    if not Raider.Runtime or not Raider.Runtime.replica then return false,"Raid synchronization is unavailable." end
    local id=type(record)=="table" and record.syncRaidId or record
    if not current then current=Sync.Create(owner) else current.api=Raider.Runtime.replica end
    if UI.WindowStack then UI.WindowStack.SetOwner(current.frame,owner) end
    current:Open(id,nil,switchSessions);return true,current
end
function Sync.RefreshVisible()
    if not current or not current:IsVisible() then return end
    local status=current.api.GetStatus(current.raidId)
    if status.revision~=current.revision or status.syncEnabled~=nil and status.syncEnabled~=current.syncEnabled then
        local changed,statuses,progressChanged,officersChanged,controlsChanged=current:StatusChanged(status)
        current.revision=status.revision
        if changed then current:Refresh(status,statuses)
        else
            if officersChanged then current:RefreshOfficers(status) end
            if progressChanged then current:RefreshProgress(status) end
            if controlsChanged then current:RefreshSyncControls(status) end
            current.renderedStatus=status
            if Sync.ConnectionsVisible() then current:RefreshConnections(status) end
        end
        current:RefreshPendingDetails()
    elseif Sync.ConnectionsVisible() then current:RefreshConnections(status) end
end
function Sync.Close() if current then current:Close();current.api=nil end end
