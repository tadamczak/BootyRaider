local Raider = BootyRaider
local Match = Raider.Core and Raider.Core.Compatibility and Raider.Core.Compatibility.Match or string.match

Raider.Services.Raid = Raider.Services.Raid or {}
local RaidService = Raider.Services.Raid
RaidService.debugReyCoin = false
RaidService.allowReyCoinSayTests = false

-- Rebuild only for a published guild generation; the directory reuses buffers.
-- Ordinary RAID_ROSTER_UPDATE work stays proportional to the raid (40 players),
-- rather than to the whole guild on every event.
local indexedGuildData
local indexedGuildGeneration, indexedGuildName, indexedGuildRealm
local indexedGuildMembers = {}
local emptyGuildMembers = {}
local guildRanksPending, guildRankViewRevision = false, 0
-- Provenance belongs to observed member objects, never persisted rank fields.
-- Scalar values avoid retaining an attendance graph through Lua 5.0 weak keys.
local trustedGuildRanks = setmetatable({}, { __mode = "k" })
local pendingRollAwards = {}
local pendingLootEchoes = {}
local pendingReyCoinAwards = {}
local pendingSoftReserveTrades = {}
local nextReyCoinTransactionId = 0
local lootSessionAttendance
local lootSessionToken = 0
local pendingLootExpiry
-- Weak keys release replaced loot lists. Values contain records only, never
-- their list/member/attendance (Lua 5.0 weak tables are not ephemerons).
local ordinaryLootIndexes = setmetatable({}, { __mode = "k" })
local lootDisplayIndexes = setmetatable({}, { __mode = "k" })

local function LootOrder(a,b)
    local aName,bName=string.lower(a.name or ""),string.lower(b.name or "")
    if aName==bName then return (tonumber(a.recordId) or 0)>(tonumber(b.recordId) or 0) end
    return aName<bName
end
local function LootSortKey(loot) return string.lower(loot.name or "").."\031"..tostring(loot.recordId or 0) end
function RaidService.GetLootDisplayOrder(list)
    local index=lootDisplayIndexes[list]
    if index and next(index.pending) then
        -- Item-cache enrichment can rename several visible rows while they are
        -- being drawn. Apply reordering only before the next read of the view.
        for loot in pairs(index.pending) do
            if index.keys[loot] then
                for position,value in ipairs(index.order) do if value==loot then table.remove(index.order,position);break end end
                index.keys[loot]=nil
            end
        end
        for loot,removed in pairs(index.pending) do
            if removed~=true then
                local first,last=1,table.getn(index.order)+1
                while first<last do
                    local middle=math.floor((first+last)/2)
                    if LootOrder(index.order[middle],loot) then first=middle+1 else last=middle end
                end
                table.insert(index.order,first,loot);index.keys[loot]=LootSortKey(loot)
            end
            index.pending[loot]=nil
        end
    end
    if not index or table.getn(index.order)~=table.getn(list) then
        index={order={},keys={},pending={}}
        for _,loot in ipairs(list) do table.insert(index.order,loot);index.keys[loot]=LootSortKey(loot) end
        table.sort(index.order,LootOrder);lootDisplayIndexes[list]=index
    end
    return index.order
end
function RaidService.LootDisplayChanged(list,loot,removed)
    local index=lootDisplayIndexes[list]
    if not index then return end
    local key=not removed and LootSortKey(loot)
    if not removed and index.keys[loot]==key then index.pending[loot]=nil;return end
    index.pending[loot]=removed==true
end

local function ItemPayload(link)
    local _, _, payload = string.find(tostring(link or ""), "|H(item:[^|]+)|h")
    return payload
end

local function LootQuantity(value)
    return math.max(1, math.floor(tonumber(value) or 1))
end

local function IsOrdinaryReceipt(loot)
    return loot.ordinaryReceipt == true and not loot.awardHistoryKey
        and not loot.tradedFrom and not loot.tradedTo
        and (not loot.rollHistory or table.getn(loot.rollHistory) == 0)
end

local function IndexOrdinaryLoot(index,loot,prefix,audit)
    -- Prefix lookup belongs to the batch, never one Database.Ensure per row.
    local localObservation=not loot.syncRecordId or prefix and string.find(loot.syncRecordId,prefix,1,true)==1
        or not prefix and (not audit or not audit.OwnsRecordId or audit.OwnsRecordId(loot.syncRecordId))
    local payload=localObservation and not loot.splitReceipt and IsOrdinaryReceipt(loot) and ItemPayload(loot.link)
    if payload and (not index[payload] or (tonumber(loot.timestamp) or 0)>(tonumber(index[payload].timestamp) or 0)) then index[payload]=loot end
end
function RaidService.BeginOrdinaryLootIndex(lootList)
    local index={};ordinaryLootIndexes[lootList]=index;return index
end
function RaidService.InstallOrdinaryLootIndex(lootList,index) ordinaryLootIndexes[lootList]=index end
function RaidService.IndexOrdinaryLootRecord(index,loot,prefix)
    IndexOrdinaryLoot(index,loot,prefix,Raider.Services.RaidAudit)
end
local function OrdinaryLootIndex(lootList)
    local index=ordinaryLootIndexes[lootList]
    if index then return index end
    index=RaidService.BeginOrdinaryLootIndex(lootList)
    local audit=Raider.Services.RaidAudit
    local prefix=audit and audit.GetLocalRecordPrefix and audit.GetLocalRecordPrefix()
    for position=1,table.getn(lootList) do IndexOrdinaryLoot(index,lootList[position],prefix,audit) end
    return index
end

-- Remote corrections can change a receipt in place without replacing its list.
function RaidService.InvalidateLootIndex(lootList) ordinaryLootIndexes[lootList]=nil end

local function NotifyPendingReyCoinChanged()
    if RaidService.onReyCoinChanged then RaidService.onReyCoinChanged() end
    if RaidService.onReyCoinPendingChanged then RaidService.onReyCoinPendingChanged() end
end

local function ActiveLootAttendance()
    local testing = Raider.Services.TestRaid
    if testing and testing.IsActive and testing.IsActive() then return testing.GetAttendance() end
    return Raider.Database.GetRaidAttendance()
end

local function FindLootMember(attendance, name)
    if not attendance or not name then return nil end
    local wanted, collectionIndex, memberIndex = string.lower(name), nil, nil
    for collectionIndex = 1, 2 do
        local collection = collectionIndex == 1 and attendance.members or attendance.departedMembers
        for memberIndex = 1, table.getn(collection or {}) do
            local member = collection[memberIndex]
            if member.name and string.lower(member.name) == wanted then return member end
        end
    end
    return nil
end

local function ArchiveLootMember(member)
    if not member then return nil end
    return { name=member.name, class=member.class, classFile=member.classFile,
        level=member.level, guildRank=member.guildRank, guildMember=member.guildMember,
        lootRank=member.lootRank or Raider.Services.RankPolicy.GetMemberLootAlias(member, true),
        sr=member.sr, srItemIds=member.srItemIds, srSourceName=member.srSourceName,
        srException=member.srException, srOptOut=member.srOptOut,
        joinedAt=member.joinedAt, leftAt=member.leftAt,
        loot=member.loot, srConsumedAt=member.srConsumedAt,
        entitlementAuditFailure=member.entitlementAuditFailure,
        pendingConsumption=member.pendingConsumption,
        syncEntitlementDisputed=member.syncEntitlementDisputed,
        reyCoinUsedAt=member.reyCoinUsedAt, reyCoinItemLink=member.reyCoinItemLink }
end

local function EnsureConfirmedLootMember(attendance, name, source)
    local member = FindLootMember(attendance, name)
    if member then return member end
    if not source or string.lower(source.name or "") ~= string.lower(name or "") then return nil end
    -- Pending context is transient. A matching confirmed receipt/trade is the
    -- only path that turns an otherwise empty departed recipient into history.
    member = ArchiveLootMember(source)
    member.loot = {}
    if source.srItemIds then
        member.srItemIds = {}
        local index
        for index = 1, table.getn(source.srItemIds) do table.insert(member.srItemIds, source.srItemIds[index]) end
    end
    if source.srConsumedAt then
        member.srConsumedAt = {}
        local itemId, usedAt
        for itemId, usedAt in pairs(source.srConsumedAt) do member.srConsumedAt[itemId] = usedAt end
    end
    attendance.departedMembers = attendance.departedMembers or {}
    table.insert(attendance.departedMembers, member)
    return member
end

local function NotifyLootExpiryChanged()
    if RaidService.onPendingLootExpiryChanged then RaidService.onPendingLootExpiryChanged() end
end

local function ClearPendingLoot()
    local hadTransfers = table.getn(pendingSoftReserveTrades) > 0 or table.getn(pendingReyCoinAwards) > 0
    local key, index
    for key in pairs(pendingRollAwards) do pendingRollAwards[key] = nil end
    for key in pairs(pendingLootEchoes) do pendingLootEchoes[key] = nil end
    for index = table.getn(pendingSoftReserveTrades), 1, -1 do table.remove(pendingSoftReserveTrades, index) end
    for index = table.getn(pendingReyCoinAwards), 1, -1 do
        pendingReyCoinAwards[index].state = "cancelled"
        table.remove(pendingReyCoinAwards, index)
    end
    pendingLootExpiry = nil
    NotifyLootExpiryChanged()
    if hadTransfers then NotifyPendingReyCoinChanged() end
end

local function BindLootSession(attendance, force)
    if not force and lootSessionAttendance == attendance then return end
    lootSessionAttendance = attendance
    lootSessionToken = lootSessionToken + 1
    ordinaryLootIndexes = setmetatable({}, { __mode = "k" })
    ClearPendingLoot()
    if RaidService.onLootSessionChanged then RaidService.onLootSessionChanged() end
end

function RaidService.GetLootSessionToken()
    BindLootSession(ActiveLootAttendance())
    return lootSessionToken
end

function RaidService.IsLootSessionCurrent(token)
    return token ~= nil and token == RaidService.GetLootSessionToken()
end

-- Database notifies replacements; normal roster refresh explicitly transfers
-- the runtime owner before StoreRaidAttendance. No token is durable data.
function RaidService.OnRaidAttendanceChanged(previous, attendance)
    local testing = Raider.Services.TestRaid
    if testing and testing.IsActive and testing.IsActive() then return end
    BindLootSession(attendance)
end

function RaidService.PreserveLootSession(previous, attendance)
    if previous and lootSessionAttendance == previous then lootSessionAttendance = attendance end
end

function RaidService.ResetLootSession()
    BindLootSession(ActiveLootAttendance(), true)
end

local function ScheduleLootExpiry(expiresAt)
    if not pendingLootExpiry or expiresAt < pendingLootExpiry then pendingLootExpiry = expiresAt end
    NotifyLootExpiryChanged()
end

local function StopLootExpiryIfEmpty()
    if pendingLootExpiry and not next(pendingRollAwards) and not next(pendingLootEchoes) then
        pendingLootExpiry = nil
        NotifyLootExpiryChanged()
    end
end

function RaidService.GetNextPendingLootExpiry() return pendingLootExpiry end

-- Cache retention queries are read-only: they must not bind a provider,
-- prune transactions, or invoke callbacks while a window is evicting data.
local function PendingLootHistoryKeys(historyKey, target)
    if ActiveLootAttendance() ~= lootSessionAttendance then return false end
    local index, pending
    if next(pendingRollAwards) then
        local now = GetTime()
        for index, pending in pairs(pendingRollAwards) do
            if pending.lootSessionToken == lootSessionToken and pending.historyKey and pending.at + 30 > now then
                if target then target[pending.historyKey] = true end
                if pending.historyKey == historyKey then return true end
            end
        end
    end
    for index = 1, table.getn(pendingSoftReserveTrades) do
        pending = pendingSoftReserveTrades[index]
        if pending.lootSessionToken == lootSessionToken and pending.historyKey
            and (pending.state == "awaiting_receipt" or pending.state == "awaiting_trade") then
            if target then target[pending.historyKey] = true end
            if pending.historyKey == historyKey then return true end
        end
    end
    for index = 1, table.getn(pendingReyCoinAwards) do
        pending = pendingReyCoinAwards[index]
        if pending.lootSessionToken == lootSessionToken and pending.historyKey
            and (pending.state == "awaiting_item" or pending.state == "awaiting_trade") then
            if target then target[pending.historyKey] = true end
            if pending.historyKey == historyKey then return true end
        end
    end
    return false
end

function RaidService.IsLootHistoryPending(historyKey)
    if not historyKey then return false end
    return PendingLootHistoryKeys(historyKey)
end

function RaidService.FillPendingLootHistoryKeys(target)
    if not target then return nil end
    PendingLootHistoryKeys(nil, target)
    return target
end

function RaidService.PrunePendingLoot(now)
    now = tonumber(now) or GetTime()
    local key, pending
    pendingLootExpiry = nil
    for key, pending in pairs(pendingRollAwards) do
        local expiresAt = pending.at + 30
        if expiresAt <= now then pendingRollAwards[key] = nil
        elseif not pendingLootExpiry or expiresAt < pendingLootExpiry then pendingLootExpiry = expiresAt end
    end
    for key, pending in pairs(pendingLootEchoes) do
        if pending.expiresAt <= now then pendingLootEchoes[key] = nil
        elseif not pendingLootExpiry or pending.expiresAt < pendingLootExpiry then pendingLootExpiry = pending.expiresAt end
    end
    NotifyLootExpiryChanged()
end

local function FindPendingReyCoinIndex(transfer)
    local index
    for index = 1, table.getn(pendingReyCoinAwards) do
        if pendingReyCoinAwards[index] == transfer then return index end
    end
end

local function CompletePendingReyCoin(transfer, recipient, traded)
    if not RaidService.IsLootSessionCurrent(transfer.lootSessionToken) then return false end
    local index = FindPendingReyCoinIndex(transfer)
    if index and transfer.recipientStates then
        EnsureConfirmedLootMember(ActiveLootAttendance(), recipient, transfer.recipientStates[string.lower(recipient or "")])
    end
    if not index or not RaidService.SetReyCoinUsage(recipient, transfer.link, true, transfer.lootSessionToken,traded) then return false end
    if not RaidService.IsLootSessionCurrent(transfer.lootSessionToken) then return false end
    index = FindPendingReyCoinIndex(transfer)
    if not index then return false end
    if traded then RaidService.RecordReyCoinTrade(transfer, recipient, true) end
    transfer.state = "completed"
    table.remove(pendingReyCoinAwards, index)
    NotifyPendingReyCoinChanged()
    if traded and RaidService.onReyCoinTradeConfirmed then
        RaidService.onReyCoinTradeConfirmed(transfer.carrier, recipient, transfer.link, transfer.historyKey)
    end
    return true
end

local raidNameScratch = {}

local defaultSoftReserveRanks = { silverback = true, chimp = true, baboon = true }
local defaultHighlyContestedRanks = { silverback = true, chimp = true }
local defaultReyCoinRanks = { silverback = true, chimp = true, baboon = true }
local lootRuleRanks = {
    { "Silverback", "silverback" }, { "Chimp", "chimp" }, { "Baboon", "baboon" },
    { "Guest", "guest" }, { "Alt", "alt" }, { "Macaque", "macaque" },
}

function RaidService.ApplyPuGLootRules(rules)
    for _, rank in ipairs(lootRuleRanks) do
        local key = rank[2]
        rules[key] = rules[key] or {}
    end
    for _, rule in pairs(rules) do
        rule.sr, rule.highlyContested = true, true
        rule.csr, rule.reyCoin = false, false
    end
end
local function GetSoftReserveRank(member)
    local rank = string.lower(member.guildRank or "")
    return Raider.Services.RankPolicy.GetMemberLootAlias(member, true) or (rank ~= "" and rank) or "guest"
end

function RaidService.HasSoftReserveRights(member, rules)
    if not member then return false end
    rules = rules or Raider.Database.GetLootRules()
    local rank = GetSoftReserveRank(member)
    local rule = rules and rules[rank]
    if rule then return rule.sr == true end
    return defaultSoftReserveRanks[rank] == true
end

local contestedSource, contestedNames = nil, {}
local noContestedItems = {}
function RaidService.GetHighlyContestedItems(attendance)
    local testRaid = Raider.Services.TestRaid
    local testing = testRaid and testRaid.IsActive and testRaid.IsActive()
    attendance = attendance or (testing and testRaid.GetAttendance()) or Raider.Database.GetRaidAttendance()
    local getItems = Raider.Database.GetHighlyContestedItems
    local items = getItems and getItems(attendance and attendance.raidName,attendance) or noContestedItems
    if testing then items = testRaid.GetHighlyContestedItems(items) end
    return items
end

local function ContestedNameKey(name)
    local key = string.gsub(string.lower(name), " %- %a+ prio$", "")
    if key == "chromatically tempered swords" then return "chromatically tempered sword" end
    return key
end

function RaidService.IsHighlyContestedItem(itemReference, items)
    items = items or RaidService.GetHighlyContestedItems()
    if contestedSource ~= items then
        contestedSource = items
        contestedNames = {}
        local index
        for index = 1, table.getn(items) do
            contestedNames[ContestedNameKey(items[index])] = true
        end
    end
    local reference = tostring(itemReference or "")
    local name = Match(reference, "|h%[([^%]]+)%]|h")
    if not name and tonumber(reference) and type(GetItemInfo) == "function" then name = GetItemInfo(tonumber(reference)) end
    if not name and not tonumber(reference) then name = reference end
    return name and contestedNames[ContestedNameKey(name)] and true or false
end

function RaidService.GetInvalidSoftReserveItemIds(member, rules, contestedItems)
    local invalid = {}
    local itemIds = member and member.srItemIds
    if not itemIds then return invalid end
    if member.srException == true then return invalid end
    rules = rules or Raider.Database.GetLootRules()
    local rank = GetSoftReserveRank(member)
    local rule = rules and rules[rank]
    local canReserve = (rule and rule.sr) or (not rule and defaultSoftReserveRanks[rank])
    local canContested = canReserve and ((rule and rule.highlyContested) or (not rule and defaultHighlyContestedRanks[rank]))
    local index
    for index = 1, table.getn(itemIds) do
        local itemId = itemIds[index]
        if not canReserve or (not canContested and RaidService.IsHighlyContestedItem(itemId, contestedItems)) then
            invalid[table.getn(invalid) + 1] = itemId
        end
    end
    return invalid
end

local reserveParticipantFields = {"members", "departedMembers"}
function RaidService.GetSoftReserveIssues(attendance, rules)
    local issues = { missingNames = {}, invalidNames = {}, unmatchedNames = {} }
    if not attendance then return issues end
    local importInfo = attendance.softReserveImport
    if importInfo and importInfo.unmatchedReservations then
        for _, row in ipairs(importInfo.unmatchedReservations) do
            if table.getn(row.itemIds or {}) > 0 and Raider.Services.RaidRes.IsUnassignedImportRow(importInfo, row) then
                table.insert(issues.unmatchedNames, row.name)
            end
        end
        table.sort(issues.unmatchedNames)
    elseif importInfo and importInfo.unmatchedNames then issues.unmatchedNames = importInfo.unmatchedNames end
    rules = rules or Raider.Database.GetLootRules()
    local contestedItems = RaidService.GetHighlyContestedItems(attendance)
    for _, field in ipairs(reserveParticipantFields) do
        for _, member in ipairs(attendance[field] or {}) do
            if member.name then
                local hasReserve = member.srItemIds and table.getn(member.srItemIds) > 0
                if hasReserve then
                    if table.getn(RaidService.GetInvalidSoftReserveItemIds(member, rules, contestedItems)) > 0 then
                        table.insert(issues.invalidNames, member.name)
                    end
                elseif importInfo and RaidService.HasSoftReserveRights(member, rules)
                    and not Raider.Services.RaidRes.HasNoReserve(attendance, member) then
                    table.insert(issues.missingNames, member.name)
                end
            end
        end
    end
    table.sort(issues.missingNames)
    table.sort(issues.invalidNames)
    return issues
end

function RaidService.GetSoftReserveRollRights(itemLink)
    local reserved, allowed, names, rankRights, rankNames, reyCoinRights, reyCoinUsed = {}, {}, {}, {}, {}, {}, {}
    local reference = Raider.Services.ItemReference
    local itemKey = reference.Key(itemLink)
    if not itemKey then return false, reserved, allowed, names, rankRights, rankNames, reyCoinRights, reyCoinUsed end
    local testRaid = Raider.Services.TestRaid
    local testing = testRaid and testRaid.IsActive and testRaid.IsActive()
    local attendance = testing and testRaid.GetAttendance() or Raider.Database.GetRaidAttendance()
    if not testing and not Raider.raidSessionTransitionPending then
        local raidCount = GetNumRaidMembers() or 0
        if raidCount > 0 then
            local needsSync = not attendance or not attendance.members or table.getn(attendance.members) ~= raidCount
            if not needsSync then
                local name
                for name in pairs(raidNameScratch) do raidNameScratch[name] = nil end
                local memberIndex
                for memberIndex = 1, table.getn(attendance.members) do
                    local member = attendance.members[memberIndex]
                    if member.name then raidNameScratch[string.lower(member.name)] = true end
                end
                local raidIndex
                for raidIndex = 1, raidCount do
                    local raidName = GetRaidRosterInfo(raidIndex)
                    if raidName and not raidNameScratch[string.lower(raidName)] then needsSync = true; break end
                end
            end
            if needsSync then RaidService.SaveRoster(); attendance = Raider.Database.GetRaidAttendance() end
        end
    end
    local rules = Raider.Database.GetLootRules()
    if testing then rules = testRaid.GetLootRules(rules) end
    if not testing then RaidService.RefreshGuildRanks(attendance) end
    local contested = RaidService.IsHighlyContestedItem(itemLink, RaidService.GetHighlyContestedItems(attendance))
    local hasReserve = false
    if attendance and attendance.members then
        local memberIndex
        for memberIndex = 1, table.getn(attendance.members) do
            local member = attendance.members[memberIndex]
            local itemIds = member.srItemIds
            if member.name then
                local rank = GetSoftReserveRank(member)
                local rule = rules and rules[rank]
                local name = string.lower(member.name)
                local displayRank = Raider.Services.RankPolicy.GetDisplayName(member.guildRank, rank)
                rankNames[name] = (displayRank ~= member.guildRank and displayRank) or (rank and rank ~= "" and rank) or (member.guildRank and member.guildRank ~= "" and member.guildRank) or "Guest"
                local exception = false
                if member.srException == true then
                    for _, reservedId in ipairs(itemIds or {}) do if reference.Matches(reservedId, itemLink) then exception = true; break end end
                end
                if exception or (rule and rule.sr) or (not rule and defaultSoftReserveRanks[rank]) then
                    rankRights[name] = true
                end
                if (rule and rule.reyCoin) or (not rule and defaultReyCoinRanks[rank]) then reyCoinRights[name] = true end
                local usedAt = tonumber(member.reyCoinUsedAt) or 0
                if member.syncEntitlementDisputed or usedAt > 0 and usedAt >= (tonumber(attendance.sessionStartedAt) or 0) then reyCoinUsed[name] = true end
            end
            if member.name and itemIds then
                local reserveIndex
                for reserveIndex = 1, table.getn(itemIds) do
                    local consumed = member.srConsumedAt
                    local consumedAt = consumed and math.max(tonumber(consumed[itemKey]) or 0,
                        tonumber(consumed[reference.Key(itemIds[reserveIndex])]) or 0) or 0
                    if not member.syncEntitlementDisputed and reference.Matches(itemIds[reserveIndex], itemLink)
                        and (consumedAt <= 0 or consumedAt < (tonumber(attendance.sessionStartedAt) or 0)) then
                        local name = string.lower(member.name)
                        reserved[name] = true
                        local rank = GetSoftReserveRank(member)
                        local rule = rules and rules[rank]
                        local canContested = (rule and rule.highlyContested) or (not rule and defaultHighlyContestedRanks[rank])
                        if rankRights[name] and (member.srException == true or not contested or canContested) then
                            hasReserve = true
                            allowed[name] = true
                            names[table.getn(names) + 1] = member.name
                        end
                        break
                    end
                end
            end
        end
    end
    return hasReserve, reserved, allowed, names, rankRights, rankNames, reyCoinRights, reyCoinUsed
end

-- Roll strategies are stateless and shared by all rounds. Transmog remains a
-- separate carrier pool; SR takes precedence over ordinary main-pool rules.
local transmogPolicy = {
    pool = "transmog",
    valid = function(roll)
        if roll.transmogEligible ~= nil then return roll.transmogEligible end
        return Raider.Services.LootRollRequest.IsTransmogEligible(roll.link)
    end,
    reason = function() return "this item cannot be rolled for Transmog" end,
}
local srPolicy = {
    pool = "main",
    valid = function(roll, name, range)
        return range == 102 and roll.srReserved[name] and roll.srAllowed[name]
    end,
    reason = function(roll, name)
        if not roll.srRankRights[name] then
            return "no SR for rank " .. (roll.srRankNames[name] or "Unknown")
        end
        if not roll.srReserved[name] then return "no SR for this item" end
        if not roll.srAllowed[name] then return "no loot rights for Highly Contested item" end
        return "wrong roll, use /roll 102"
    end,
}
local reyCoinPolicy = {
    pool = "main", usesReyCoin = true,
    valid = function(roll, name, range, used)
        return roll.reyCoinRights[name] and not used
    end,
    reason = function(roll, name, range, used, usedItem)
        if not roll.reyCoinRights[name] then
            return "no loot rights to Reycoin for rank " .. (roll.srRankNames[name] or "Unknown")
        end
        return "Reycoin already used for: " .. tostring(usedItem or "unknown item")
    end,
}
local regularPolicy = { pool = "main", valid = function() return true end }
local wrongRangePolicy = {
    pool = "main", valid = function() return false end,
    reason = function(roll)
        local transmog = roll.transmogEligible
        if transmog == nil then transmog = Raider.Services.LootRollRequest.IsTransmogEligible(roll.link) end
        return transmog and "wrong roll, use /roll 98, 99, 100 or 101" or "wrong roll, use /roll 99, 100 or 101"
    end,
}
local openItemPolicies = {
    [99] = regularPolicy, [100] = regularPolicy, [101] = reyCoinPolicy,
}

function RaidService.GetLootRollPolicy(roll, range)
    if range == 98 then return transmogPolicy end
    if roll.allowedTypes then
        if range == 102 then return srPolicy end
        return openItemPolicies[range] or wrongRangePolicy
    end
    if roll.srRestricted then return srPolicy end
    return openItemPolicies[range] or wrongRangePolicy
end

function RaidService.ProcessLootRoll(roll, name, value, range, reyCoinUsed, reyCoinItem)
    local normalizedName = string.lower(name)
    if roll.allowedNames and not roll.allowedNames[normalizedName] then return nil, "not selected for this roll" end
    local policy = RaidService.GetLootRollPolicy(roll, range)
    local selected = not roll.allowedTypes or roll.allowedTypes[range]
    local valid = selected and policy.valid(roll, normalizedName, range, reyCoinUsed) and true or false
    local invalidReason = not selected and "wrong roll, use a selected roll type"
        or (not valid and policy.reason(roll, normalizedName, range, reyCoinUsed, reyCoinItem) or nil)

    local rollKey = name .. ":" .. range
    local previousResult = roll.seen[rollKey]
    if previousResult and not (valid and previousResult.valid == false) then return nil, invalidReason end

    local priority = valid and range or -1
    local results = roll.results
    local position = table.getn(results) + 1
    while position > 1 and (results[position - 1].priority < priority
        or (results[position - 1].priority == priority and results[position - 1].value < value)) do
        position = position - 1
    end
    local result = { name = name, value = value, range = range, priority = priority,
        valid = valid, invalidReason = invalidReason, shortInvalidReason = invalidReason }
    table.insert(results, position, result)
    roll.seen[rollKey] = result
    if valid and policy.pool == "transmog" then
        if value > roll.transmogHighest then
            roll.transmogHighest = value; roll.transmogWinner = name; roll.transmogResult = result
        end
    elseif valid and (priority > roll.highestPriority
        or (priority == roll.highestPriority and value > roll.highest)) then
        roll.highestPriority = priority; roll.highest = value; roll.winner = name
        roll.winnerResult = result; roll.winnerUsesReyCoin = policy.usesReyCoin and true or false
    end
    return result, invalidReason
end

local offlineLootRecipients = {}
local function ReadOfflineLootRecipients(testRaid)
    for name in pairs(offlineLootRecipients) do offlineLootRecipients[name] = nil end
    local count = testRaid and testRaid.GetRaidMemberCount() or GetNumRaidMembers()
    local readMember = testRaid and testRaid.GetRaidMemberInfo or GetRaidRosterInfo
    local player = UnitName and UnitName("player")
    for index = 1, count or 0 do
        local name, _, group, _, _, _, _, online = readMember(index)
        if name and name ~= player and group and (not online or online == 0) then
            offlineLootRecipients[string.lower(name)] = true
        end
    end
    return offlineLootRecipients
end

function RaidService.IsLootRecipientOffline(name)
    if not name then return false end
    return ReadOfflineLootRecipients()[string.lower(name)] == true
end

function RaidService.FinalizeLootRoll(roll)
    local offline
    if roll.srRestricted or roll.allowedTypes and roll.allowedTypes[102] then
        local testRaid = Raider.Services.TestRaid
        offline = ReadOfflineLootRecipients(testRaid and testRaid.IsActive() and testRaid or nil)
    end
    if roll.srRestricted and not roll.allowedTypes and not roll.srAutomaticChecked then
        roll.srAutomaticChecked = true
        local onlyName
        local allowedCount = 0
        local normalizedName
        for normalizedName in pairs(roll.srAllowed or {}) do
            allowedCount = allowedCount + 1
            onlyName = normalizedName
            if allowedCount > 1 then break end
        end
        if not roll.winner and allowedCount == 1 and not offline[onlyName] then
            local nameIndex
            for nameIndex = 1, table.getn(roll.srNames or {}) do
                if string.lower(roll.srNames[nameIndex]) == onlyName then onlyName = roll.srNames[nameIndex]; break end
            end
            local automatic = { name = onlyName, value = 0, range = 102, priority = 102,
                valid = true, automatic = true }
            table.insert(roll.results, 1, automatic)
        end
    end
    local main, transmog
    roll.hasCountedRolls = false
    local index
    for index = 1, table.getn(roll.results or {}) do
        local result = roll.results[index]
        if offline and result.range == 102 and result.valid ~= false and offline[string.lower(result.name)] then
            result.valid = false
            result.offlineAtFinish = true
            result.invalidReason = "player is offline"
            result.shortInvalidReason = result.invalidReason
        end
        if not result.offlineAtFinish then roll.hasCountedRolls = true end
        if result.valid ~= false then
            if result.range == 98 then
                if not transmog or result.value > transmog.value then transmog = result end
            elseif not main or result.priority > main.priority
                or (result.priority == main.priority and result.value > main.value) then main = result end
        end
    end
    roll.highestPriority = main and main.priority or -1
    roll.transmogHighest = transmog and transmog.value or -1
    roll.transmogWinner = transmog and transmog.name or nil
    roll.transmogResult = transmog
    local chosen = roll.manualWinnerResult
    if chosen and chosen.valid == false then chosen = nil; roll.manualWinnerResult = nil end
    if not chosen then chosen = transmog or main end
    roll.winnerResult = chosen
    roll.winner = chosen and chosen.name or nil
    roll.highest = chosen and chosen.value or -1
    roll.winnerUsesReyCoin = chosen and chosen.range == 101 or false
    roll.tradeWinner = chosen and chosen.range == 98 and main and main.name ~= chosen.name and main.name or nil
    roll.tradeWinnerResult = roll.tradeWinner and main or nil
    return roll.winner, roll.tradeWinner
end

local function EntitlementValue(member,attendance)
    local audit=Raider.Services.RaidAudit
    if audit and audit.EntitlementValue then return audit.EntitlementValue(member,attendance) end
    local consumed={};for key,value in pairs(member.srConsumedAt or {}) do consumed[key]=value end
    return {name=member.name,srConsumedAt=consumed,reyCoinUsedAt=member.reyCoinUsedAt,reyCoinItemLink=member.reyCoinItemLink}
end
local function PublishEntitlement(member,value)
    member.srConsumedAt=next(value.srConsumedAt or {}) and value.srConsumedAt or nil
    member.reyCoinUsedAt=value.reyCoinUsedAt;member.reyCoinItemLink=value.reyCoinItemLink
    member.entitlementAuditFailure=nil
    member.pendingConsumption=nil
end
local function CommitEntitlement(attendance,member,value,kind,visible,physical)
    local audit=Raider.Services.RaidAudit
    if audit and audit.Entitlement then
        local ok,reason=audit.Entitlement(attendance,member,value,kind,visible)
        if not ok then
            if not physical then return false,reason end
            -- Receipt already happened. Keep the local restriction rather than
            -- grant a second use while its journal failure is investigated.
            PublishEntitlement(member,value)
            audit.MarkEntitlementFailure(attendance,member,reason)
            attendance.syncLocalAuditFailure=tostring(reason)
            local runtime=Raider.Runtime
            if runtime and runtime.Print then runtime.Print("Loot rights recorded locally, but synchronization needs attention: "..tostring(reason)) end
            return true
        end
    end
    PublishEntitlement(member,value);return true
end

function RaidService.ConfirmSoftReserveReceipt(recipient, itemLink, expectedSessionToken,deferAudit)
    if expectedSessionToken ~= nil and not RaidService.IsLootSessionCurrent(expectedSessionToken) then return false end
    local reference = Raider.Services.ItemReference
    local itemKey = reference.Key(itemLink)
    local attendance = ActiveLootAttendance()
    if not recipient or not itemKey or not attendance or not attendance.members then return false end
    local member = FindLootMember(attendance, recipient)
    if member then
        local value=EntitlementValue(member,attendance)
        local usedAt = value.srConsumedAt[itemKey] or time()
        value.srConsumedAt[itemKey] = usedAt
        local nameKey = reference.NameKey(itemLink)
        if nameKey then value.srConsumedAt[nameKey] = usedAt end
        for _, reserved in ipairs(member.srItemIds or {}) do
            if reference.Matches(reserved, itemLink) then value.srConsumedAt[reference.Key(reserved)] = usedAt end
        end
        if deferAudit then PublishEntitlement(member,value);return true end
        return CommitEntitlement(attendance,member,value,"entitlement.observe",false,true)
    end
    return false
end

function RaidService.GetReyCoinAttendance()
    local testRaid = Raider.Services.TestRaid
    local testing = testRaid and testRaid.IsActive and testRaid.IsActive()
    return testing and testRaid.GetAttendance() or Raider.Database.GetRaidAttendance()
end

function RaidService.HasUsedReyCoin(playerName)
    local attendance = RaidService.GetReyCoinAttendance()
    if not playerName or not attendance or not attendance.members then return false end
    local member = FindLootMember(attendance, playerName)
    if member then
        if member.syncEntitlementDisputed then return true,"an unresolved loot-rights conflict" end
        local usedAt = tonumber(member.reyCoinUsedAt) or 0
        local used = usedAt > 0 and usedAt >= (tonumber(attendance.sessionStartedAt) or 0)
        return used, used and member.reyCoinItemLink or nil
    end
    return false
end

function RaidService.SetReyCoinUsage(playerName, itemLink, used, expectedSessionToken,deferAudit)
    if expectedSessionToken ~= nil and not RaidService.IsLootSessionCurrent(expectedSessionToken) then return false end
    local attendance = RaidService.GetReyCoinAttendance()
    if not playerName then return false end
    local member = FindLootMember(attendance, playerName)
    local testRaid = Raider.Services.TestRaid
    if not member and not Raider.raidSessionTransitionPending and not (testRaid and testRaid.IsActive and testRaid.IsActive()) and (GetNumRaidMembers() or 0) > 0 then
        RaidService.SaveRoster()
        attendance = Raider.Database.GetRaidAttendance()
        member = FindLootMember(attendance, playerName)
    end
    if expectedSessionToken ~= nil and not RaidService.IsLootSessionCurrent(expectedSessionToken) then return false end
    if not member then
        return false
    end
    local value=EntitlementValue(member,attendance)
    value.reyCoinUsedAt=used and (value.reyCoinUsedAt or time()) or nil
    value.reyCoinItemLink=used and itemLink or nil
    if deferAudit then PublishEntitlement(member,value)
    else
        local physical=expectedSessionToken~=nil
        local ok,reason=CommitEntitlement(attendance,member,value,physical and "entitlement.observe" or used and "reycoin.set" or "reycoin.reset",not physical,physical)
        if not ok then return false,reason end
    end
    if RaidService.onReyCoinChanged then RaidService.onReyCoinChanged() end
    return true
end

function RaidService.ResetReyCoinUsage(attendance,deferAudit)
    local included
    if attendance and not deferAudit and Raider.Services.RaidAudit then
        local changes={}
        included={}
        for _,group in ipairs({attendance.members or {},attendance.departedMembers or {}}) do
            for _,member in ipairs(group) do
                local key=string.lower(member.name)
                if not included[key] then
                    local value=EntitlementValue(member,attendance)
                    value.reyCoinUsedAt=nil;value.reyCoinItemLink=nil
                    included[key]=value
                    table.insert(changes,{key="entitlement:"..key,value=value})
                end
            end
        end
        local ok,reason=Raider.Services.RaidAudit.Commit(attendance,"reycoin.reset",changes,{subject="All players"})
        if not ok then return false,reason end
    end
    if attendance then
        local index, collectionIndex
        for collectionIndex = 1, 2 do
            local collection = collectionIndex == 1 and attendance.members or attendance.departedMembers
            for index = 1, table.getn(collection or {}) do
                local member=collection[index]
                if included then PublishEntitlement(member,included[string.lower(member.name)])
                else member.reyCoinUsedAt=nil;member.reyCoinItemLink=nil end
            end
        end
    end
    pendingReyCoinAwards = {}
    NotifyPendingReyCoinChanged()
    return true
end

function RaidService.ConsumeReyCoin(playerName, itemLink)
    return RaidService.SetReyCoinUsage(playerName, itemLink, true)
end

function RaidService.GetBagItemCount(itemLink)
    local itemId = Match(tostring(itemLink or ""), "item:(%d+)")
    if not itemId then return 0 end
    local total = 0
    local bag, slot
    for bag = 0, 4 do
        for slot = 1, GetContainerNumSlots(bag) do
            local link = GetContainerItemLink(bag, slot)
            if link and Match(link, "item:(%d+)") == itemId then
                local texture, count = GetContainerItemInfo(bag, slot)
                total = total + (count or 1)
            end
        end
    end
    return total
end

function RaidService.QueueReyCoinAward(winner, itemLink, carrier, reyCoinRollers, historyKey, rollHistory, quantity)
    local token = RaidService.GetLootSessionToken()
    if not lootSessionAttendance then return false end
    local itemId = Match(tostring(itemLink or ""), "item:(%d+)")
    if not winner or not itemId then return false end
    reyCoinRollers = reyCoinRollers or {}
    reyCoinRollers[string.lower(winner)] = true
    local recipientStates, name = {}, nil
    for name in pairs(reyCoinRollers) do recipientStates[string.lower(name)] = ArchiveLootMember(FindLootMember(lootSessionAttendance, name)) end
    nextReyCoinTransactionId = nextReyCoinTransactionId + 1
    if RaidService.debugReyCoin and DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("Raider Reycoin trace: queued winner=" .. tostring(winner)
            .. " carrier=" .. tostring(carrier or winner) .. " item=" .. tostring(itemId))
    end
    local pending = {
        transactionId = nextReyCoinTransactionId, state = "awaiting_item",
        lootSessionToken = token,
        winner = winner, carrier = carrier or winner, link = itemLink, itemId = itemId,
        reyCoinRollers = reyCoinRollers, historyKey = historyKey, rollHistory = rollHistory,
        recipientStates = recipientStates,
        quantity = quantity and LootQuantity(quantity) or nil,
    }
    table.insert(pendingReyCoinAwards, pending)
    NotifyPendingReyCoinChanged()
    return true, pending
end

function RaidService.HasPendingReyCoinAward()
    RaidService.GetLootSessionToken()
    return table.getn(pendingReyCoinAwards) > 0
end

function RaidService.GetPendingReyCoinTransfers()
    RaidService.GetLootSessionToken()
    return pendingReyCoinAwards
end

function RaidService.CancelPendingReyCoinTransfer(transfer)
    local index
    for index = 1, table.getn(pendingReyCoinAwards) do
        if pendingReyCoinAwards[index] == transfer then
            transfer.state = "cancelled"
            table.remove(pendingReyCoinAwards, index)
            NotifyPendingReyCoinChanged()
            return true
        end
    end
    return false
end

function RaidService.ConfirmPendingReyCoinTransfer(transfer)
    if not transfer or not transfer.carrierReceived or string.lower(transfer.carrier or "") == string.lower(transfer.winner or "") then return false end
    return CompletePendingReyCoin(transfer, transfer.winner, true)
end

function RaidService.ConfirmReyCoinReceipt(recipient, itemLink)
    RaidService.GetLootSessionToken()
    local itemId = Match(tostring(itemLink or ""), "item:(%d+)")
    if not itemId or not recipient then return false end
    if RaidService.debugReyCoin and DEFAULT_CHAT_FRAME and table.getn(pendingReyCoinAwards) > 0 then
        DEFAULT_CHAT_FRAME:AddMessage("Raider Reycoin trace: receipt recipient=" .. tostring(recipient)
            .. " item=" .. tostring(itemId) .. " pending=" .. tostring(table.getn(pendingReyCoinAwards)))
    end
    local index
    for index = table.getn(pendingReyCoinAwards), 1, -1 do
        local pending = pendingReyCoinAwards[index]
        if pending.itemId == itemId then
            if string.lower(recipient) == string.lower(pending.winner) then
                return CompletePendingReyCoin(pending, pending.winner, false)
            end
            if string.lower(recipient) == string.lower(pending.carrier) then
                if pending.state ~= "awaiting_trade" then
                    pending.carrierReceived = true
                    pending.state = "awaiting_trade"
                    NotifyPendingReyCoinChanged()
                end
                return true
            end
        end
    end
    if RaidService.debugReyCoin and DEFAULT_CHAT_FRAME and table.getn(pendingReyCoinAwards) > 0 then
        local first = pendingReyCoinAwards[1]
        DEFAULT_CHAT_FRAME:AddMessage("Raider Reycoin trace: receipt unmatched; first pending winner="
            .. tostring(first.winner) .. " carrier=" .. tostring(first.carrier) .. " item=" .. tostring(first.itemId))
    end
    return false
end

-- CHAT_MSG_LOOT also carries roll choices, winners and crafting messages.
-- Require a complete receipt before touching pending awards or their echoes.
local function LootReceipt(message)
    if type(message)~="string" then return end
    local first,last,id=string.find(message,"|c%x+|Hitem:(%d+)[%d:%-]*|h%[[^|]+%]|h|r")
    if not first then first,last,id=string.find(message,"|Hitem:(%d+)[%d:%-]*|h%[[^|]+%]|h") end
    if not first or tonumber(id)<1 or tonumber(id)>2147483647 then return end
    local link=string.sub(message,first,last)
    local prefix,suffix=string.sub(message,1,first-1),string.sub(message,last+1)
    local digits=Match(suffix,"(%d+)")
    local count=tonumber(digits)
    if count and (count<1 or count>1000000) then return end
    local name=Match(prefix,"^([^%s:|]+)")
    -- Also accepts the slot-confirmed receipt synthesized by RecordPendingAwardReceipt.
    if suffix=="" or suffix=="." or string.find(suffix,"^%s*x%d+%.?$") then
        if prefix=="You receive loot: " or prefix=="You receive item: " then return UnitName("player"),link,id,count or 1 end
        if name and prefix==name.." receives loot: " then return name,link,id,count or 1 end
    end
    if LOOT_ITEM_SELF and string.format(LOOT_ITEM_SELF,link)==message then return UnitName("player"),link,id,1 end
    if count and LOOT_ITEM_SELF_MULTIPLE and string.format(LOOT_ITEM_SELF_MULTIPLE,link,count)==message then
        return UnitName("player"),link,id,count
    end
    if name and LOOT_ITEM and string.format(LOOT_ITEM,name,link)==message then return name,link,id,1 end
    if name and count and LOOT_ITEM_MULTIPLE and string.format(LOOT_ITEM_MULTIPLE,name,link,count)==message then
        return name,link,id,count
    end
end

function RaidService.ConfirmReyCoinLoot(message)
    local recipient,link=LootReceipt(message)
    if not recipient then return false end
    return RaidService.ConfirmReyCoinReceipt(recipient,link)
end

function RaidService.IsPendingReyCoinTrade(sender, itemLink)
    RaidService.GetLootSessionToken()
    local itemId = Match(tostring(itemLink or ""), "item:(%d+)")
    if not sender or not itemId then return false end
    local index
    for index = 1, table.getn(pendingReyCoinAwards) do
        local pending = pendingReyCoinAwards[index]
        if pending.itemId == itemId and string.lower(pending.carrier) == string.lower(sender) and pending.carrierReceived then return true end
    end
    return false
end

function RaidService.ConfirmReyCoinTrade(sender, recipient, itemLink)
    RaidService.GetLootSessionToken()
    local itemId = Match(tostring(itemLink or ""), "item:(%d+)")
    if not sender or not recipient or not itemLink then return false end
    local itemName = string.gsub(string.gsub(tostring(itemLink), "^%[", ""), "%]$", "")
    local failure = "no matching item"
    local index
    for index = table.getn(pendingReyCoinAwards), 1, -1 do
        local pending = pendingReyCoinAwards[index]
        local pendingName = Match(tostring(pending.link or ""), "|h%[([^%]]+)%]|h")
        local itemMatches = (itemId and pending.itemId == itemId)
            or (not itemId and pendingName and string.lower(pendingName) == string.lower(itemName))
        if itemMatches then
            if string.lower(pending.carrier) ~= string.lower(sender) then failure = "sender mismatch"
            elseif not pending.reyCoinRollers or not pending.reyCoinRollers[string.lower(recipient)] then failure = "recipient not in valid Reycoin rolls"
            else failure = "usage save failed" end
        end
        if itemMatches and pending.state == "awaiting_trade"
            and string.lower(pending.carrier) == string.lower(sender)
            and pending.reyCoinRollers and pending.reyCoinRollers[string.lower(recipient)] then
            if CompletePendingReyCoin(pending, recipient, true) then
                return true, pending.link
            end
        end
    end
    return false, failure
end

function RaidService.PrefixLootMasterMessage(message)
    return Raider.Services.LootMessages.Prefix(tostring(message or ""))
end

function RaidService.QueueLootAwardForReceipt(recipient, itemLink, historyKey, lines, quantity, softReserve)
    local token = RaidService.GetLootSessionToken()
    if not lootSessionAttendance then return false end
    local itemId = Match(tostring(itemLink or ""), "item:(%d+)")
    if not recipient or not itemId then return false end
    local copy = lines and {} or nil
    local index
    for index = 1, table.getn(lines or {}) do copy[index] = lines[index] end
    local now = GetTime()
    local receiptKey = string.lower(recipient) .. ":" .. itemId
    local pending = {
        receiptKey = receiptKey,
        softReserve = softReserve,
        lines = copy, at = now, lootSessionToken = token, historyKey = historyKey,
        recipientState = ArchiveLootMember(FindLootMember(lootSessionAttendance, recipient)),
        quantity = quantity and LootQuantity(quantity) or nil }
    pendingRollAwards[receiptKey] = pending
    ScheduleLootExpiry(now + 30)
    return true, pending
end

function RaidService.QueueRollHistoryForAward(recipient, itemLink, lines)
    if not lines or table.getn(lines) == 0 then return end
    RaidService.QueueLootAwardForReceipt(recipient, itemLink, nil, lines)
end

local function TakeRollHistory(recipient, itemId)
    local key = string.lower(recipient or "") .. ":" .. tostring(itemId or "")
    local pending = pendingRollAwards[key]
    pendingRollAwards[key] = nil
    StopLootExpiryIfEmpty()
    if pending and pending.lootSessionToken == lootSessionToken and GetTime() - pending.at < 30 then return pending.lines, pending end
end

local function AppendRollHistory(loot, history)
    if not history then return end
    loot.rollHistory = loot.rollHistory or {}
    local index
    for index = 1, table.getn(history) do
        table.insert(loot.rollHistory, history[index])
    end
end

function RaidService.RecordReyCoinTrade(pending, recipient, consumed)
    if not pending then return false end
    if pending.lootSessionToken ~= nil and not RaidService.IsLootSessionCurrent(pending.lootSessionToken) then return false end
    local attendance = ActiveLootAttendance()
    if not attendance or not attendance.members or not pending or not recipient then return false end
    local sender = pending.carrier
    local senderMember, recipientMember = FindLootMember(attendance, sender), FindLootMember(attendance, recipient)
    local index
    if not recipientMember then return false end
    local loot, candidateIndex, fallbackIndex, remainder
    if senderMember and senderMember.loot then
        for index = table.getn(senderMember.loot), 1, -1 do
            local candidate = senderMember.loot[index]
            local candidatePayload, pendingPayload = ItemPayload(candidate.link), ItemPayload(pending.link)
            if tostring(candidate.itemId or "") == tostring(pending.itemId or "") and not candidate.tradedTo
                and (not candidatePayload or not pendingPayload or candidatePayload == pendingPayload) then
                if pending.historyKey and candidate.awardHistoryKey == pending.historyKey then
                    candidateIndex = index; break
                elseif not candidate.awardHistoryKey and not fallbackIndex then
                    fallbackIndex = index
                elseif not pending.historyKey and not candidateIndex then
                    candidateIndex = index
                end
            end
        end
        candidateIndex = candidateIndex or fallbackIndex
        if candidateIndex then
            local candidate = senderMember.loot[candidateIndex]
            local available = LootQuantity(candidate.count)
            local quantity = pending.quantity and LootQuantity(pending.quantity)
                or (IsOrdinaryReceipt(candidate) and 1 or available)
            quantity = math.min(available, quantity)
            if quantity < available then
                loot = {}
                local key, value
                for key, value in pairs(candidate) do
                    if key ~= "rollHistory" then loot[key] = value end
                end
                AppendRollHistory(loot, candidate.rollHistory)
                candidate.count = available - quantity
                -- Keep single-unit trade defaults but close this stack to new receipts.
                candidate.splitReceipt=candidate.ordinaryReceipt
                ordinaryLootIndexes[senderMember.loot]=nil
                remainder=candidate
                loot.syncRecordId=nil
                attendance.nextLootRecordId = (tonumber(attendance.nextLootRecordId) or 0) + 1
                loot.sourceRecordId = candidate.recordId
                loot.recordId = attendance.nextLootRecordId
                loot.count = quantity
            else
                loot = table.remove(senderMember.loot, candidateIndex)
                ordinaryLootIndexes[senderMember.loot] = nil
                RaidService.LootDisplayChanged(senderMember.loot,loot,true)
            end
        end
    end
    if not loot then
        local itemName = Match(tostring(pending.link or ""), "%[([^%]]+)%]") or "Unknown item"
        local itemTexture = BootyLib.Core.Compatibility.ItemIcon(pending.itemId or pending.link)
        attendance.nextLootRecordId = (tonumber(attendance.nextLootRecordId) or 0) + 1
        loot = { recordId = attendance.nextLootRecordId, itemId = pending.itemId,
            name = itemName, link = pending.link, icon = itemTexture,
            count = pending.quantity and LootQuantity(pending.quantity) or 1 }
    end
    if not loot.rollHistory or table.getn(loot.rollHistory) == 0 then
        AppendRollHistory(loot, pending.rollHistory)
    end
    loot.rollHistory = loot.rollHistory or {}
    table.insert(loot.rollHistory, sender .. " traded " .. pending.link .. " to " .. recipient .. ".")
    loot.tradedFrom = sender
    loot.tradedTo = recipient
    loot.timestamp = time()
    loot.ordinaryReceipt = nil
    loot.splitReceipt = nil
    loot.awardHistoryKey = loot.awardHistoryKey or pending.historyKey
    recipientMember.loot = recipientMember.loot or {}
    table.insert(recipientMember.loot, loot)
    RaidService.LootDisplayChanged(recipientMember.loot,loot)
    local audit=Raider.Services.RaidAudit
    if audit then
        local ok,reason=audit.Trade(attendance,senderMember,remainder,recipientMember,loot,consumed)
        if not ok then
            audit.LootFailure(loot,reason)
            if consumed then audit.MarkEntitlementFailure(attendance,recipientMember,reason) end
        end
    end
    return true
end

local function NotifySoftReserveTradeChanged()
    if RaidService.onReyCoinPendingChanged then RaidService.onReyCoinPendingChanged() end
end

function RaidService.HasPendingSoftReserveAward()
    RaidService.GetLootSessionToken()
    return table.getn(pendingSoftReserveTrades) > 0
end

function RaidService.HasPendingSoftReserveTrade()
    RaidService.GetLootSessionToken()
    local index
    for index = 1, table.getn(pendingSoftReserveTrades) do
        if pendingSoftReserveTrades[index].state == "awaiting_trade" then return true end
    end
    return false
end

function RaidService.QueueSoftReserveTrade(recipient, itemLink, carrier, historyKey, rollHistory, quantity)
    local token = RaidService.GetLootSessionToken()
    if not lootSessionAttendance then return false end
    local itemId = tonumber(Match(tostring(itemLink or ""), "item:(%d+)"))
    if not recipient or not carrier or not itemId then return false end
    local copy = {}
    local index
    for index = 1, table.getn(rollHistory or {}) do copy[index] = rollHistory[index] end
    local pending = {
        recipient = recipient, carrier = carrier, link = itemLink, itemId = itemId,
        recipientState = ArchiveLootMember(FindLootMember(lootSessionAttendance, recipient)),
        historyKey = historyKey, rollHistory = copy, state = "awaiting_receipt", lootSessionToken = token,
        quantity = quantity and LootQuantity(quantity) or nil }
    table.insert(pendingSoftReserveTrades, pending)
    NotifySoftReserveTradeChanged()
    return true, pending
end

-- Release only the unconfirmed records owned by this native award attempt.
-- A receipt may already have advanced a transfer before SLOT_CLEARED arrives.
function RaidService.CancelLootAwardAttempt(receipt, reyCoin, softReserve)
    if receipt and pendingRollAwards[receipt.receiptKey] == receipt then
        pendingRollAwards[receipt.receiptKey] = nil
        StopLootExpiryIfEmpty()
    end
    if reyCoin and reyCoin.state == "awaiting_item" then RaidService.CancelPendingReyCoinTransfer(reyCoin) end
    if softReserve and softReserve.state == "awaiting_receipt" then
        local index
        for index = 1, table.getn(pendingSoftReserveTrades) do
            if pendingSoftReserveTrades[index] == softReserve then
                table.remove(pendingSoftReserveTrades, index)
                NotifySoftReserveTradeChanged()
                break
            end
        end
    end
end

function RaidService.ConfirmSoftReserveCarrierReceipt(carrier, itemLink)
    RaidService.GetLootSessionToken()
    local itemId = tonumber(Match(tostring(itemLink or ""), "item:(%d+)"))
    if not carrier or not itemId then return false end
    local index
    for index = 1, table.getn(pendingSoftReserveTrades) do
        local pending = pendingSoftReserveTrades[index]
        if pending.state == "awaiting_receipt" and pending.itemId == itemId
            and string.lower(pending.carrier) == string.lower(carrier) then
            pending.state = "awaiting_trade"
            NotifySoftReserveTradeChanged()
            return true
        end
    end
    return false
end

function RaidService.IsPendingSoftReserveTrade(sender, itemLink)
    RaidService.GetLootSessionToken()
    local itemId = tonumber(Match(tostring(itemLink or ""), "item:(%d+)"))
    local index
    for index = 1, table.getn(pendingSoftReserveTrades) do
        local pending = pendingSoftReserveTrades[index]
        if pending.state == "awaiting_trade" and pending.itemId == itemId
            and string.lower(pending.carrier) == string.lower(sender or "") then return true end
    end
    return false
end

function RaidService.ConfirmSoftReserveTrade(sender, recipient, itemReference)
    RaidService.GetLootSessionToken()
    if not sender or not recipient or not itemReference then return false end
    local itemName = Match(tostring(itemReference), "%[([^%]]+)%]") or tostring(itemReference)
    local itemId = tonumber(Match(tostring(itemReference), "item:(%d+)"))
    local index
    for index = 1, table.getn(pendingSoftReserveTrades) do
        local pending = pendingSoftReserveTrades[index]
        local expectedName = Match(tostring(pending.link), "%[([^%]]+)%]")
        if pending.state == "awaiting_trade"
            and string.lower(pending.carrier) == string.lower(sender)
            and string.lower(pending.recipient) == string.lower(recipient)
            and ((itemId and pending.itemId == itemId)
                or (expectedName and string.lower(expectedName) == string.lower(itemName))) then
            EnsureConfirmedLootMember(ActiveLootAttendance(), recipient, pending.recipientState)
            if not RaidService.ConfirmSoftReserveReceipt(recipient, pending.link, pending.lootSessionToken,true) then return false end
            RaidService.RecordReyCoinTrade(pending, recipient, true)
            table.remove(pendingSoftReserveTrades, index)
            NotifySoftReserveTradeChanged()
            if RaidService.onReyCoinTradeConfirmed then
                RaidService.onReyCoinTradeConfirmed(sender, recipient, pending.link, pending.historyKey)
            end
            return true, pending.link
        end
    end
    return false
end

local function GetGuildMemberIndex(guildData)
    if guildData == indexedGuildData and guildData.generation == indexedGuildGeneration
        and guildData.guildName == indexedGuildName and guildData.realmName == indexedGuildRealm then return indexedGuildMembers end
    indexedGuildData = guildData
    indexedGuildGeneration, indexedGuildName, indexedGuildRealm = guildData.generation, guildData.guildName, guildData.realmName
    indexedGuildMembers = {}
    trustedGuildRanks = setmetatable({}, { __mode = "k" })
    if guildData and guildData.members then
        local guildIndex
        for guildIndex = 1, table.getn(guildData.members) do
            local member = guildData.members[guildIndex]
            indexedGuildMembers[string.lower(member.name or "")] = member
        end
    end
    return indexedGuildMembers
end

function RaidService.GetGuildRankViewRevision() return guildRankViewRevision end

function RaidService.GetRosterGuildRank(member)
    local rank = member.guildRank
    if rank and rank ~= "" then return rank end
    if guildRanksPending and member.raidIndex and not member.leftAt and trustedGuildRanks[member] == nil then
        return "Pending"
    end
    return "Guest"
end

function RaidService.PreserveRosterGuildRank(previous, projected)
    local rank = trustedGuildRanks[previous]
    if rank == nil then return end
    projected.guildRank = rank or ""
    projected.guildMember = rank ~= false
    projected.lootRank = previous.lootRank
    trustedGuildRanks[projected] = rank
end

local function CurrentGuildMembers()
    local guildData = Raider.Database.GetRosterData()
    local inGuild = type(IsInGuild) ~= "function" or IsInGuild()
    local pending = not guildData and type(IsInGuild) == "function" and inGuild and inGuild ~= 0 and true or false
    if pending ~= guildRanksPending then
        guildRanksPending = pending
        guildRankViewRevision = guildRankViewRevision + 1
    end
    if not inGuild or inGuild == 0 then
        if indexedGuildData then
            indexedGuildData, indexedGuildGeneration, indexedGuildName, indexedGuildRealm = nil, nil, nil, nil
            indexedGuildMembers = {}
            trustedGuildRanks = setmetatable({}, { __mode = "k" })
        end
        return emptyGuildMembers, false, false
    end
    if guildData then return GetGuildMemberIndex(guildData), false, true end
    local guildName = type(GetGuildInfo) == "function" and GetGuildInfo("player")
    local realmName = type(GetRealmName) == "function" and GetRealmName()
    -- A pending shared capture is not evidence of a demotion. Never carry
    -- that knowledge across an observed guild/realm change.
    local changed = indexedGuildName and guildName and indexedGuildName ~= guildName
        or indexedGuildRealm and realmName and indexedGuildRealm ~= realmName
    if changed then
        indexedGuildData, indexedGuildGeneration, indexedGuildName, indexedGuildRealm = nil, nil, nil, nil
        indexedGuildMembers = {}
        trustedGuildRanks = setmetatable({}, { __mode = "k" })
    end
    return emptyGuildMembers, indexedGuildName ~= nil and guildName == indexedGuildName
        and indexedGuildRealm ~= nil and realmName == indexedGuildRealm, false
end

function RaidService.RefreshGuildRanks(attendance)
    local guildMembers, pending, authoritative = CurrentGuildMembers()
    if not attendance or not attendance.members then return false end
    local changed, index = false, nil
    for index = 1, table.getn(attendance.members) do
        local member = attendance.members[index]
        local guildMember = guildMembers[string.lower(member.name or "")]
        local rank, belongs = guildMember and guildMember.rank or "", guildMember and true or false
        local lootRank = guildMember and Raider.Services.RankPolicy.GetOfficerLootRank(rank, guildMember.officerNote)
        if pending then
            local trustedRank = trustedGuildRanks[member]
            belongs = type(trustedRank) == "string"
            rank = belongs and trustedRank or ""
            lootRank = belongs and member.lootRank or nil
        elseif authoritative then trustedGuildRanks[member] = belongs and rank or false end
        if member.guildRank ~= rank or member.guildMember ~= belongs or member.lootRank ~= lootRank then
            member.guildRank, member.guildMember, member.lootRank = rank, belongs, lootRank
            changed = true
        end
    end
    if changed then guildRankViewRevision = guildRankViewRevision + 1 end
    return changed
end

function RaidService.ResetRecordedLoot(attendance)
    if attendance then
        if Raider.Services.RaidAudit then
            local ok,reason=Raider.Services.RaidAudit.ResetLoot(attendance)
            if not ok then return false,reason end
        end
        local collectionIndex, memberIndex
        for collectionIndex = 1, 2 do
            local collection = collectionIndex == 1 and attendance.members or attendance.departedMembers
            for memberIndex = 1, table.getn(collection or {}) do
                collection[memberIndex].loot = {};collection[memberIndex].srConsumedAt=nil;collection[memberIndex].entitlementAuditFailure=nil
                collection[memberIndex].pendingConsumption=nil
            end
        end
        RaidService.ResetReyCoinUsage(attendance,true)
        attendance.syncLocalAuditFailure=nil
    else RaidService.ResetReyCoinUsage(attendance) end
    RaidService.ResetLootSession()
    return true
end

function RaidService.CaptureRoster(requirePhysicalRoster, freshSession)
    Raider.Diagnostics.Count("scans")
    Raider.Database.Ensure()
    if type(GetNumRaidMembers) ~= "function" or type(GetRaidRosterInfo) ~= "function" then
        return nil, "The physical raid roster API is unavailable. Retry when the client roster is ready."
    end
    local total = GetNumRaidMembers()
    if type(total) ~= "number" or total ~= total or total < 0 or total > 40 or total ~= math.floor(total) then
        return nil, "The physical raid member count is unavailable or invalid. Retry the roster scan."
    end
    local guildMembers, pendingGuild, authoritativeGuild = CurrentGuildMembers()

    -- One borrowed index preserves participant history without copying an SR
    -- descriptor and seven lookup tables for every complete roster observation.
    local previousMembers = {}
    local previousGuild = pendingGuild and {} or nil
    local currentRaidName = GetRealZoneText() or ""
    local previousAttendance = Raider.Database.GetRaidAttendance()
    local activeSession = not freshSession and Raider.Services.RaidRes and Raider.Services.RaidRes.HasSession(previousAttendance)
    -- Starting or explicitly refreshing a physical raid still needs a complete
    -- nonempty roster. Live tracking may observe a stable disband without
    -- deleting the session or any participant's history.
    if total == 0 and requirePhysicalRoster then
        return nil, "The physical raid roster is not ready. Previous session data was retained."
    end
    local preservePrevious = not freshSession and previousAttendance and previousAttendance.members
        and (activeSession or previousAttendance.raidName == currentRaidName)
    local scanTimestamp = time()
    if preservePrevious then
        local previousIndex, collectionIndex
        for collectionIndex = 1, 2 do
            local collection = collectionIndex == 1 and previousAttendance.departedMembers or previousAttendance.members
            for previousIndex = 1, table.getn(collection or {}) do
                local previousMember = collection[previousIndex]
                local key = string.lower(previousMember.name or "")
                previousMembers[key] = previousMember
                if previousGuild and trustedGuildRanks[previousMember] ~= nil then previousGuild[key] = previousMember end
            end
        end
    end

    local members, presentNames = {}, {}
    local raidIndex
    for raidIndex = 1, total do
        local name, raidRank, subgroup, level, class, classFile, zone, online, dead = GetRaidRosterInfo(raidIndex)
        if type(name) ~= "string" or name == "" or presentNames[string.lower(name)] then
            return nil, "The physical raid roster is incomplete or has duplicate names. Retry when all members are available."
        end
        local key = string.lower(name)
        presentNames[key] = true
        local previousMember = previousMembers[key]
        local guildMember = guildMembers[key]
        local previousGuildMember = previousGuild and previousGuild[key]
        local trustedRank = previousGuildMember and trustedGuildRanks[previousGuildMember]
        local lootRank
        if not guildMember and type(trustedRank) == "string" then
            guildMember = {rank = trustedRank, publicNote = previousGuildMember.publicNote,
                officerNote = previousGuildMember.officerNote, class = previousGuildMember.class}
            lootRank = previousGuildMember.lootRank
        end
        table.insert(members, {
            raidIndex = raidIndex,
            name = name,
            joinedAt = previousMember and (previousMember.joinedAt or previousAttendance.sessionStartedAt or previousAttendance.scannedAt) or scanTimestamp,
            raidRank = tonumber(raidRank) or 0,
            subgroup = subgroup or 0,
            level = level or 0,
            class = class or (guildMember and guildMember.class) or "",
            classFile = classFile or "",
            zone = zone or "",
            online = online and true or false,
            dead = dead and true or false,
            guildRank = guildMember and guildMember.rank or "",
            lootRank = lootRank or (guildMember and Raider.Services.RankPolicy.GetOfficerLootRank(guildMember.rank, guildMember.officerNote)),
            publicNote = guildMember and guildMember.publicNote or "",
            officerNote = guildMember and guildMember.officerNote or "",
            guildMember = guildMember and true or false,
            sr = previousMember and previousMember.sr or "",
            srItemIds = previousMember and previousMember.srItemIds or nil,
            srSourceName = previousMember and previousMember.srSourceName or nil,
            srException = previousMember and previousMember.srException or nil,
            srOptOut = previousMember and previousMember.srOptOut or nil,
            entitlementAuditFailure = previousMember and previousMember.entitlementAuditFailure or nil,
            pendingConsumption = previousMember and previousMember.pendingConsumption or nil,
            syncEntitlementDisputed = previousMember and previousMember.syncEntitlementDisputed or nil,
            srConsumedAt = previousMember and previousMember.srConsumedAt,
            reyCoinUsedAt = previousMember and previousMember.reyCoinUsedAt,
            reyCoinItemLink = previousMember and previousMember.reyCoinItemLink,
            loot = previousMember and previousMember.loot or {},
        })
    end
    -- The native count may change while its individual slots are being read.
    -- Publish only one complete observation; no partial roster reaches storage.
    if GetNumRaidMembers() ~= total then
        return nil, "The physical raid roster changed during capture. Previous data was retained; retry the scan."
    end

    -- Every participant remains part of this session, including people without
    -- loot or an SR. Rejoins move their existing history back to the live roster.
    local departedMembers
    if preservePrevious then
        local archivedNames, collectionIndex, previousIndex = {}, nil, nil
        for collectionIndex = 1, 2 do
            local collection = collectionIndex == 1 and previousAttendance.members or previousAttendance.departedMembers
            for previousIndex = 1, table.getn(collection or {}) do
                local member = collection[previousIndex]
                local key = string.lower(member.name or "")
                if key ~= "" and not presentNames[key] and not archivedNames[key] then
                    departedMembers = departedMembers or {}
                    local departed = ArchiveLootMember(member)
                    local previousMember = previousMembers[key]
                    departed.joinedAt = previousMember.joinedAt or previousAttendance.sessionStartedAt or previousAttendance.scannedAt or scanTimestamp
                    departed.leftAt = member.leftAt or math.max(scanTimestamp, departed.joinedAt)
                    table.insert(departedMembers, departed)
                    archivedNames[key] = true
                end
            end
        end
    end

    local attendance = {
        addonVersion = Raider.version,
        scannedAt = scanTimestamp,
        scannedAtText = date("%Y-%m-%d %H:%M:%S", scanTimestamp),
        raidName = activeSession and previousAttendance.raidName or currentRaidName,
        updatedBy = UnitName("player"),
        members = members,
        departedMembers = departedMembers,
        snapshotId = preservePrevious and previousAttendance.snapshotId or nil,
        syncRaidId = preservePrevious and previousAttendance.syncRaidId or nil,
        _sessionDraft = preservePrevious and previousAttendance._sessionDraft or nil,
        _loadedSnapshotId = preservePrevious and previousAttendance._loadedSnapshotId or nil,
        sessionStartedAt = preservePrevious and previousAttendance.sessionStartedAt or nil,
        lastSavedAt = preservePrevious and previousAttendance.lastSavedAt or nil,
        softReserveImport = preservePrevious and previousAttendance.softReserveImport or nil,
        srCustomChanges = preservePrevious and previousAttendance.srCustomChanges or nil,
        lootRules = preservePrevious and previousAttendance.lootRules or nil,
        csrPolicy = preservePrevious and previousAttendance.csrPolicy or nil,
        saveOptions = preservePrevious and previousAttendance.saveOptions or nil,
        createdAt = preservePrevious and previousAttendance.createdAt or nil,
        modifiedAt = preservePrevious and previousAttendance.modifiedAt or nil,
        duration = preservePrevious and previousAttendance.duration or nil,
        endedAt = preservePrevious and previousAttendance.endedAt or nil,
        displayName = preservePrevious and previousAttendance.displayName or nil,
        nextLootRecordId = preservePrevious and previousAttendance.nextLootRecordId or 0,
        syncLocalAuditFailure = preservePrevious and previousAttendance.syncLocalAuditFailure or nil,
    }
    -- Publish provenance only after the entire capture succeeds. Departed
    -- copies retain knowledge without borrowing another snapshot's rank fields.
    local collectionIndex, memberIndex
    for collectionIndex = 1, 2 do
        local collection = collectionIndex == 1 and members or departedMembers
        for memberIndex = 1, table.getn(collection or {}) do
            local member = collection[memberIndex]
            local key = string.lower(member.name or "")
            if authoritativeGuild then
                local guildMember = guildMembers[key]
                trustedGuildRanks[member] = guildMember and (guildMember.rank or "") or false
            elseif previousGuild and previousGuild[key] then
                trustedGuildRanks[member] = trustedGuildRanks[previousGuild[key]]
            end
        end
    end
    local reserves=Raider.Services.RaidRes
    local lateReserves,importChanged
    if preservePrevious and attendance.softReserveImport and reserves and reserves.Reconcile then
        local _,assigned,changed=reserves.Reconcile(previousAttendance,attendance)
        lateReserves,importChanged=assigned,changed
    end
    if preservePrevious and attendance.syncRaidId and Raider.Services.RaidAudit then
        local ok,reason=Raider.Services.RaidAudit.ObserveRoster(attendance,lateReserves,importChanged,previousAttendance)
        if not ok then return nil,reason end
    end
    return table.getn(members), attendance, previousAttendance, preservePrevious
end

function RaidService.SaveRoster(requirePhysicalRoster)
    local count, attendance, previousAttendance, preservePrevious = RaidService.CaptureRoster(requirePhysicalRoster)
    if count == nil then return nil, attendance end
    if preservePrevious then RaidService.PreserveLootSession(previousAttendance, attendance) end
    Raider.Database.StoreRaidAttendance(attendance)
    return count
end

local function PendingReceiptTransfer(recipient, itemId)
    local normalizedName = string.lower(recipient)
    local index, pending
    for index = 1, table.getn(pendingSoftReserveTrades) do
        pending = pendingSoftReserveTrades[index]
        if pending.lootSessionToken == lootSessionToken and pending.state == "awaiting_receipt"
            and tostring(pending.itemId) == tostring(itemId)
            and string.lower(pending.carrier) == normalizedName then return pending end
    end
    for index = 1, table.getn(pendingReyCoinAwards) do
        pending = pendingReyCoinAwards[index]
        if pending.lootSessionToken == lootSessionToken and pending.state == "awaiting_item"
            and tostring(pending.itemId) == tostring(itemId)
            and string.lower(pending.carrier) == normalizedName then return pending end
    end
end

function RaidService.RecordLoot(message, confirmedAward,confirmedSoftReserve)
    local recipient,itemLink,parsedItemId,quantity=LootReceipt(message)
    if not recipient then return false end
    RaidService.GetLootSessionToken()
    local attendance = ActiveLootAttendance()
    if not attendance or not attendance.members then return false end

    local member = FindLootMember(attendance, recipient)
    if not member and parsedItemId then
        local pending = pendingRollAwards[string.lower(recipient) .. ":" .. parsedItemId]
        if pending and pending.lootSessionToken == lootSessionToken and GetTime() - pending.at < 30 then
            member = EnsureConfirmedLootMember(attendance, recipient, pending.recipientState)
        end
    end
    if not member then return false end

    recipient=member.name
    local _, _, parsedItemName = string.find(itemLink, "%[([^%]]+)%]")
    local itemName = parsedItemName or "Unknown item"
    local itemId = parsedItemId or itemName
    local receiptKey = string.lower(recipient) .. ":" .. tostring(itemId)
    local echo = pendingLootEchoes[receiptKey]
    if echo and not confirmedAward then
        if GetTime() <= echo.expiresAt then
            echo.count = echo.count - 1
            if echo.count <= 0 then pendingLootEchoes[receiptKey] = nil end
            StopLootExpiryIfEmpty()
            return false
        end
        pendingLootEchoes[receiptKey] = nil
        StopLootExpiryIfEmpty()
    end
    local rollHistory, award = TakeRollHistory(recipient, itemId)
    local transfer = not award and PendingReceiptTransfer(recipient, itemId)
    local ordinary = not confirmedAward and not award and not transfer
    member.loot = member.loot or {}
    local payload = ordinary and ItemPayload(itemLink)
    local ordinaryIndex = payload and OrdinaryLootIndex(member.loot)
    local previous = ordinaryIndex and ordinaryIndex[payload]
    local receivedAt=time()
    -- A later drop needs its own time and identity for cross-recorder matching.
    local first=previous and tonumber(previous.timestamp)
    if first and receivedAt>=first and receivedAt-first<=Raider.Services.RaidOperations.receiptWindow then
        local count=LootQuantity(previous.count)+quantity
        if Raider.Services.RaidAudit then
            local proposed={}
            for key,value in pairs(previous) do proposed[key]=value end
            proposed.count=count
            local ok,reason=Raider.Services.RaidAudit.Loot(attendance,member,proposed,"loot.observe",false)
            if not ok then Raider.Services.RaidAudit.LootFailure(previous,reason) end
            previous.syncRecordId=proposed.syncRecordId
        end
        previous.count = count
        return true,member.name
    end
    local itemTexture = BootyLib.Core.Compatibility.ItemIcon(itemId or itemLink)
    attendance.nextLootRecordId = (tonumber(attendance.nextLootRecordId) or 0) + 1
    local loot = { recordId = attendance.nextLootRecordId, itemId = itemId, name = itemName,
        link = itemLink, icon = itemTexture, count = quantity, timestamp = receivedAt,
        ordinaryReceipt = ordinary and true or nil,
        awardHistoryKey = award and award.historyKey or (transfer and transfer.historyKey) }
    AppendRollHistory(loot, rollHistory)
    -- Either CHAT_MSG_LOOT or LOOT_SLOT_CLEARED can confirm the award first.
    local consumed
    if confirmedSoftReserve or award and award.softReserve then
        consumed=RaidService.ConfirmSoftReserveReceipt(recipient,itemLink,lootSessionToken,true)
        if award then award.srConfirmed=consumed end
    end
    if not ordinary and not consumed then
        for _,pending in ipairs(pendingReyCoinAwards) do
            if pending.lootSessionToken==lootSessionToken and pending.state=="awaiting_item"
                and tostring(pending.itemId)==tostring(itemId) and string.lower(pending.winner)==string.lower(recipient)
                and string.lower(pending.carrier)==string.lower(recipient) then
                consumed=RaidService.SetReyCoinUsage(recipient,itemLink,true,lootSessionToken,true)
                break
            end
        end
    end
    if Raider.Services.RaidAudit then
        local ok,reason=Raider.Services.RaidAudit.Loot(attendance,member,loot,ordinary and "loot.observe" or "loot.award",not ordinary,consumed)
        if not ok then
            Raider.Services.RaidAudit.LootFailure(loot,reason)
            if consumed then Raider.Services.RaidAudit.MarkEntitlementFailure(attendance,member,reason) end
        end
    end
    table.insert(member.loot, loot)
    if ordinaryIndex then ordinaryIndex[payload] = loot end
    RaidService.LootDisplayChanged(member.loot,loot)
    return true,member.name
end

function RaidService.RecordPendingAwardReceipt(recipient, itemLink,softReserve)
    RaidService.GetLootSessionToken()
    local itemId = Match(tostring(itemLink or ""), "item:(%d+)")
    if not recipient or not itemId then return false end
    local key = string.lower(recipient) .. ":" .. itemId
    local pending = pendingRollAwards[key]
    if not pending then return false end
    if pending.at + 30 <= GetTime() then
        pendingRollAwards[key] = nil
        StopLootExpiryIfEmpty()
        return false
    end
    local quantitySuffix = pending.quantity and (" x" .. pending.quantity) or ""
    local recorded = RaidService.RecordLoot(recipient .. " receives loot: " .. itemLink .. quantitySuffix, true,softReserve)
    if recorded then
        local echo = pendingLootEchoes[key]
        if not echo or GetTime() > echo.expiresAt then
            echo = { count = 0, expiresAt = GetTime() + 5 }
            pendingLootEchoes[key] = echo
        end
        echo.count = echo.count + 1
        ScheduleLootExpiry(echo.expiresAt)
    end
    return recorded
end

function RaidService.IsPlayerIgnored(name)
    if type(GetNumIgnores) ~= "function" or type(GetIgnoreName) ~= "function" then return false end
    local index
    for index = 1, GetNumIgnores() do
        if string.lower(GetIgnoreName(index) or "") == string.lower(name or "") then return true end
    end
    return false
end

local function HasRaidPermission(value)
    return value ~= nil and value ~= false and value ~= 0
end

local function MemberAction(member, action)
    if not member or type(member.name)~="string" or member.name=="" then return nil end
    local name=member.name
    local key=string.lower(name)
    local selfTarget=key==string.lower(UnitName("player") or "")
    if action=="ignore" then
        if selfTarget then return nil end
        if RaidService.IsPlayerIgnored(name) then return DelIgnore,name end
        return AddIgnore,name
    elseif action=="report" then
        if selfTarget then return nil end
        return type(ReportPlayer)=="function" and ReportPlayer or ToggleHelpFrame,name
    end
    local leader=type(IsRaidLeader)=="function" and HasRaidPermission(IsRaidLeader())
    local assistant=type(IsRaidOfficer)=="function" and HasRaidPermission(IsRaidOfficer())
    if not leader and not (assistant and action=="remove") then return nil end
    local target,rank
    -- Cached row ranks can outlive a promotion or a change to the roster.
    for index=1,RaidService.GetRaidMemberCount() do
        target,rank=GetRaidRosterInfo(index)
        if target and string.lower(target)==key then break end
        target=nil
    end
    if not target then return nil end
    rank=tonumber(rank) or 0
    if action == "leader" then
        if rank<2 and not selfTarget then return type(PromoteByName)=="function" and PromoteByName or PromoteToLeader,target end
    elseif action == "assistant" then
        if rank<2 and not selfTarget then
            if rank==1 then return DemoteAssistant,target end
            return PromoteToAssistant,target
        end
    elseif action=="remove" then
        if not selfTarget and rank<2 then return UninviteByName,target end
    elseif action=="lootmaster" then
        return SetLootMethod,target
    end
end

function RaidService.CanRunMemberAction(member,action)
    return type(MemberAction(member,action))=="function"
end

function RaidService.RunMemberAction(member,action)
    local method,name=MemberAction(member,action)
    if type(method)~="function" then return false,"This raid action is no longer available." end
    if action=="lootmaster" then method("master",name)
    elseif action=="report" and method~=ReportPlayer then method()
    else method(name) end
    return true
end

function RaidService.GetGroupCounts()
    local counts = { 0, 0, 0, 0, 0, 0, 0, 0 }
    local raidIndex
    for raidIndex = 1, (GetNumRaidMembers() or 0) do
        local _, _, subgroup = GetRaidRosterInfo(raidIndex)
        subgroup = math.max(1, math.min(8, tonumber(subgroup) or 1))
        counts[subgroup] = counts[subgroup] + 1
    end
    return counts
end

function RaidService.GetLootMasterInfo()
    local lootMethod, partyLootMasterIndex, raidLootMasterIndex = GetLootMethod()
    return lootMethod, raidLootMasterIndex
end

function RaidService.IsPlayerLootMaster()
    if (GetNumRaidMembers() or 0) == 0 then return false end
    local method, _, index = GetLootMethod()
    if method ~= "master" or not index then return false end
    local unit = "raid" .. index
    if type(UnitIsUnit) == "function" and UnitIsUnit(unit, "player") then return true end
    return UnitName(unit) == UnitName("player")
end

function RaidService.CanControlBossLoot()
    return type(IsRaidLeader) == "function" and HasRaidPermission(IsRaidLeader())
        and type(SetLootMethod) == "function" and type(GetLootMethod) == "function"
        and type(UnitClassification) == "function" and type(UnitCanAttack) == "function"
        and type(UnitIsDead) == "function" and type(UnitAffectingCombat) == "function"
        and type(GetNumRaidMembers) == "function" and GetNumRaidMembers() > 0
end

local function BossLootGuid(unit)
    if type(UnitGUID) == "function" then
        local guid = UnitGUID(unit)
        if type(guid) == "string" and guid ~= "" then return guid end
    end
    if type(UnitExists) == "function" then
        local _, guid = UnitExists(unit)
        if type(guid) == "string" and guid ~= "" then return guid end
    end
end

local bossLootEliteNpcIds = {
    [15084] = true, -- Renataki, Zul'Gurub
    [61319] = true, -- Master Blacksmith Rolfen, Lower Karazhan Halls
}

local function BossLootNpcId(unit)
    if type(UnitCreatureID) == "function" then
        local npcId = UnitCreatureID(unit)
        if npcId then return npcId end
    end
    local guid = BossLootGuid(unit)
    if guid then
        -- The six hex digits after the creature type encode the Vanilla NPC entry.
        local _, _, entry = string.find(guid, "^0[xX][fF]130(%x%x%x%x%x%x)%x%x%x%x%x%x$")
        if entry then return tonumber(entry, 16) end
    end
end

local function BossLootTarget(unit)
    local classification = UnitClassification(unit)
    if classification ~= "worldboss"
        and (classification ~= "elite" or not bossLootEliteNpcIds[BossLootNpcId(unit)]) then return nil end
    local dead = UnitIsDead(unit)
    if dead or UnitCanAttack("player", unit) then return UnitName(unit), dead end
end

function RaidService.GetBossLootTarget()
    local name, dead = BossLootTarget("target")
    local fighting = name and not dead and UnitAffectingCombat("target")
    return name, dead, fighting, fighting and BossLootGuid("target"), fighting and UnitAffectingCombat("player")
end

function RaidService.FindEngagedLootBoss()
    for index = 1, GetNumRaidMembers() do
        local member = "raid" .. index
        if UnitAffectingCombat(member) then
            local unit = member .. "target"
            if UnitAffectingCombat(unit) then
                local name, dead = BossLootTarget(unit)
                if name and not dead then return name, BossLootGuid(unit) end
            end
        end
    end
end

function RaidService.GetLootSourceGuid(count)
    if type(GetLootSourceInfo) ~= "function" then return nil end
    for slot = 1, count do
        if LootSlotIsItem(slot) then
            local ok, guid = pcall(GetLootSourceInfo, slot)
            if ok and type(guid) == "string" and guid ~= "" then return guid end
            break
        end
    end
end

function RaidService.ReadBossLootSlots(slots)
    if type(GetNumLootItems) ~= "function" or type(LootSlotIsItem) ~= "function" or type(LootSlotIsCoin) ~= "function" then return nil end
    if type(IsFishingLoot) == "function" and IsFishingLoot() then return nil end
    local count = GetNumLootItems()
    if type(count) ~= "number" then return nil end
    for slot = 1, count do
        if LootSlotIsItem(slot) or LootSlotIsCoin(slot) then slots[slot] = true end
    end
    local corpse = UnitIsDead("mouseover") and UnitName("mouseover")
    if not corpse and UnitIsDead("target") then corpse = UnitName("target") end
    return true, corpse, RaidService.GetLootSourceGuid(count)
end

function RaidService.ApplyBossLootMethod(master)
    local method = GetLootMethod()
    if master then
        local player = UnitName("player")
        if player and (method ~= "master" or not RaidService.IsPlayerLootMaster()) then
            SetLootMethod("master", player)
        end
    elseif method and method ~= "group" then SetLootMethod("group") end
end

function RaidService.GetCurrentRoles(target)
    for name in pairs(target) do target[name]=nil end
    local count=type(GetNumRaidMembers)=="function" and GetNumRaidMembers() or 0
    if count<=0 or type(GetRaidRosterInfo)~="function" then return false end
    for index=1,count do
        local name,rank=GetRaidRosterInfo(index)
        if not name then return false end
        target[string.lower(name)]=tonumber(rank) or 0
    end
    return true
end

function RaidService.GetRaidMemberCount()
    return GetNumRaidMembers() or 0
end

function RaidService.IsInRaid()
    return RaidService.GetRaidMemberCount() > 0
end

function RaidService.CanReadyCheck()
    if type(DoReadyCheck) ~= "function" or not RaidService.IsInRaid() then return false end
    return (type(IsRaidLeader) == "function" and HasRaidPermission(IsRaidLeader()))
        or (type(IsRaidOfficer) == "function" and HasRaidPermission(IsRaidOfficer())) or false
end

function RaidService.ReadyCheck()
    if not RaidService.CanReadyCheck() then return false end
    DoReadyCheck()
    return true
end

function RaidService.SendRaidWarning(message, prefix, recipient)
    if not RaidService.IsInRaid() or type(SendChatMessage) ~= "function" then return false, "You must be in a raid." end
    if recipient ~= nil then
        if not Raider.Services.LootRollRequest.CanOrganize() then return false, "Only the Loot Master, raid leader or an assistant can send a Loot Master whisper." end
        local currentRecipient, index
        for index = 1, RaidService.GetRaidMemberCount() do
            local name = GetRaidRosterInfo(index)
            if name and type(recipient) == "string" and string.lower(name) == string.lower(recipient) then currentRecipient = name; break end
        end
        if not currentRecipient then return false, "The Loot Master whisper recipient is not in the current raid." end
        local ok = pcall(SendChatMessage, prefix == false and message or RaidService.PrefixLootMasterMessage(message), "WHISPER", nil, currentRecipient)
        if not ok then return false, "The Loot Master whisper could not be sent." end
        return true
    end
    local playerName = UnitName("player")
    local index, canWarn
    for index = 1, RaidService.GetRaidMemberCount() do
        local name, rank = GetRaidRosterInfo(index)
        local isPlayer = type(UnitIsUnit) == "function" and UnitIsUnit("raid" .. index, "player") or name == playerName
        if isPlayer then canWarn = (tonumber(rank) or 0) > 0; break end
    end
    if not canWarn then return false, "Only the raid leader or an assistant can send a Raid Warning." end
    local ok=pcall(SendChatMessage,prefix == false and message or RaidService.PrefixLootMasterMessage(message),"RAID_WARNING")
    if not ok then return false,"The raid warning could not be sent." end
    return true
end

function RaidService.SendLootRules(rules)
    rules = rules or Raider.Database.GetLootRules()
    local sent, errorMessage = RaidService.SendLootMessage("RulesHeader")
    if not sent then return false, errorMessage end
    local index
    for index = 1, table.getn(lootRuleRanks) do
        local rankName, rankKey = lootRuleRanks[index][1], lootRuleRanks[index][2]
        local rule = rules[rankKey]
        local hasSR = rule and rule.sr or (not rule and defaultSoftReserveRanks[rankKey])
        local hasContested = hasSR and (rule and rule.highlyContested or (not rule and defaultHighlyContestedRanks[rankKey]))
        local hasReyCoin = rule and rule.reyCoin or (not rule and defaultReyCoinRanks[rankKey])
        local hasCSR = rule and rule.csr or (not rule and rankKey == "silverback")
        local parts = {}
        if hasSR then parts[table.getn(parts) + 1] = hasContested and "SR + HCI" or "SR" end
        if hasReyCoin then parts[table.getn(parts) + 1] = "RC" end
        if hasCSR then parts[table.getn(parts) + 1] = "CSR" end
        local rights = table.getn(parts) > 0 and table.concat(parts, ", ") or "Standard MS/OS"
        sent, errorMessage = RaidService.SendLootMessage("RankRules", {rank=rankName, rights=rights})
        if not sent then return false, errorMessage end
    end
    return true
end

function RaidService.SendRaidWarningList(names)
    if not names or table.getn(names) == 0 then return false, "There are no raid members missing a Soft Reserve." end
    return RaidService.SendLootMessage("MissingSR", {players=table.concat(names, ", "), playerNames=names})
end

function RaidService.SendLootMessage(key, values)
    return Raider.Services.LootMessages.Send(key, values, RaidService.SendRaidWarning)
end

function RaidService.GetRaidMemberInfo(index)
    return GetRaidRosterInfo(index)
end

local function FindCurrentRaidMember(name)
    if not name then return nil, nil end
    local wanted = string.lower(tostring(name))
    local index
    for index = 1, RaidService.GetRaidMemberCount() do
        local currentName, _, subgroup = GetRaidRosterInfo(index)
        if currentName and string.lower(currentName) == wanted then return index, tonumber(subgroup) or 0 end
    end
    return nil, nil
end

function RaidService.MoveMemberToGroup(member, targetGroup)
    if not member or type(SetRaidSubgroup) ~= "function" then return false end
    local memberIndex, currentGroup = FindCurrentRaidMember(member.name)
    if not memberIndex then return false end
    local group = math.max(1, math.min(8, tonumber(targetGroup) or 1))
    local counts = RaidService.GetGroupCounts()
    if counts[group] >= 5 and currentGroup ~= group then return false end
    if currentGroup == group then return true end
    if SetRaidSubgroup(memberIndex, group) == false then return false end
    member.raidIndex = memberIndex
    member.subgroup = group
    return true
end

function RaidService.MoveMemberToSlot(member, targetMember, targetGroup)
    if not member then return false end
    local memberIndex, memberGroup = FindCurrentRaidMember(member.name)
    if not memberIndex then return false end
    local group = math.max(1, math.min(8, tonumber(targetGroup) or 1))
    -- Slot positions within one subgroup are owned by the display.
    if memberGroup == group then return true end
    local targetIndex, targetMemberGroup = nil, nil
    if targetMember then targetIndex, targetMemberGroup = FindCurrentRaidMember(targetMember.name) end
    if targetIndex and targetIndex ~= memberIndex and memberGroup ~= targetMemberGroup and type(SwapRaidSubgroup) == "function" then
        return SwapRaidSubgroup(memberIndex, targetIndex) ~= false
    end
    if targetIndex and memberGroup == targetMemberGroup then return true end
    return RaidService.MoveMemberToGroup(member, group)
end

function RaidService.CanConvertPartyToRaid()
    local leader = type(IsPartyLeader) == "function" and IsPartyLeader()
    return type(ConvertToRaid) == "function" and type(GetNumPartyMembers) == "function" and GetNumPartyMembers() > 0
        and GetNumRaidMembers() == 0 and leader ~= nil and leader ~= false and leader ~= 0
end

function RaidService.ConvertPartyToRaid()
    if not RaidService.CanConvertPartyToRaid() then return false, "Only the leader of a party can convert it to a raid." end
    local called, result = pcall(ConvertToRaid)
    if not called or result == false then return false, "Raid conversion failed: " .. tostring(result) end
    return true
end

function RaidService.GetFilterValues(members)
    local classes, ranks, seenClasses, seenRanks = {}, {}, {}, {}
    local memberIndex
    for memberIndex = 1, table.getn(members) do
        local className = members[memberIndex].class ~= "" and members[memberIndex].class or "Unknown"
        local rankName = RaidService.GetRosterGuildRank(members[memberIndex])
        if not seenClasses[className] then seenClasses[className] = true; classes[table.getn(classes) + 1] = className end
        if not seenRanks[rankName] then seenRanks[rankName] = true; ranks[table.getn(ranks) + 1] = rankName end
    end
    return classes, ranks
end
