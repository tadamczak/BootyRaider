local Raider = BootyRaider
Raider.Modules = Raider.Modules or {}
local CSR = {}
Raider.Modules.CSR = CSR

function CSR.Create(host, getEntries, getRules, getRosterData, openRaidStatistics, options)
    return CSR.CreateScreen(host, getEntries, getRules, getRosterData, openRaidStatistics, options, CSR.CreateTestLab)
end
