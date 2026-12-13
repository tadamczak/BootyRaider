local Raider = BootyRaider
local SoftReserve = {}
Raider.Modules.SoftReserve = SoftReserve

function SoftReserve.GetPendingReview(attendance)
    local import = attendance and attendance.softReserveImport
    local review = import and import.customReview
    if review and review[1] then return Raider.Services.RaidRes.FindPendingCustomReview(attendance) end
end

function SoftReserve.ReportSoftReserveFailure(reason)
    local message=reason or "Soft Reserves could not be changed. Reopen the raid and try again."
    if Raider.Runtime and Raider.Runtime.Print then Raider.Runtime.Print(message)
    elseif DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("[BootyRaider] "..message) end
end
