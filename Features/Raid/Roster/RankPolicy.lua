local Raider = BootyRaider

Raider.Services = Raider.Services or {}
local RankPolicy = {}
Raider.Services.RankPolicy = RankPolicy

local guildRanks = { "Mukla", "Officer Wukong", "Silverback", "Chimp", "Baboon", "Alt", "Guest", "Macaque" }

function RankPolicy.GetGuildRanks()
    return guildRanks
end

-- Exact names only: callers retain their own empty/default and raw-rank policy.
function RankPolicy.GetLootAlias(value, officerLootRank) return Raider.Services.CSR.GetLootAlias(value, officerLootRank) end
function RankPolicy.GetOfficerLootRank(value, note) return Raider.Services.CSR.GetOfficerLootRank(value, note) end

function RankPolicy.GetMemberLootAlias(member, live)
    local rank = member.guildRank
    local officerRank = member.lootRank or member.officerNote
    local alias = RankPolicy.GetLootAlias(rank, officerRank)
    -- A just-recovered live roster may precede the next local roster refresh.
    if live and alias == "chimp" and not officerRank and not member.leftAt and RankPolicy.GetOfficerLootRank(rank) then
        local directory = BootyLib and BootyLib.GuildDirectory
        local current = directory and directory.Find and member.name and directory.Find(member.name)
        if current then return RankPolicy.GetOfficerLootRank(current.rank, current.officerNote) or alias end
    end
    return alias
end

function RankPolicy.GetDisplayName(value, officerLootRank)
    local rank = RankPolicy.GetOfficerLootRank(value, officerLootRank)
    if rank then return "Officer (" .. string.upper(string.sub(rank, 1, 1)) .. string.sub(rank, 2) .. ")" end
    return value
end

-- CSR historically accepts the first known alphabetic token in a saved rank.
function RankPolicy.FindLootRank(value) return BootyRaider.Services.CSR.FindLootRank(value) end

local function IsOfficer(rank,index)
    rank=string.lower(tostring(rank or ""))
    return index==0 or rank=="officer wukong" or rank=="mukla"
end

-- Peer authority still requires a current roster entry.
function RankPolicy.HasOfficerAuthority(name)
    local directory = BootyLib and BootyLib.GuildDirectory
    local member = directory and directory.Find and name and directory.Find(name)
    return member and IsOfficer(member.rank,member.rankIndex) or false
end
local function HasLocalOfficerAuthority()
    local directory=BootyLib and BootyLib.GuildDirectory
    if directory and directory.GetPlayerRank then
        local rank,index=directory.GetPlayerRank()
        -- WoW supplies the local rank even while the officer roster refreshes.
        if index==0 or type(rank)=="string" and rank~="" then return IsOfficer(rank,index) end
    end
    local name = type(UnitName) == "function" and UnitName("player")
    return RankPolicy.HasOfficerAuthority(name)
end
function RankPolicy.CanManageHistory()
    if HasLocalOfficerAuthority() then return true end
    return false, "Only guild officers and the guild master can change Raid Stats and CSR."
end
function RankPolicy.CanDeleteActiveRaid()
    if RankPolicy.CanManageHistory() then return true end
    return false, "Only guild officers and the guild master can delete an active raid."
end
