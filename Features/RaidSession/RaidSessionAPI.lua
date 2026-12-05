local Raider = BootyRaider
local Session = {}
Raider.Modules.RaidSession = Session

function Session.HandleEndedSession(options, attendance)
    if not attendance then return false end
    if options.handleEndedSession and options.handleEndedSession(attendance) then return true end
    return attendance.syncEnded and true or false
end
