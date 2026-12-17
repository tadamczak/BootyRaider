-- Shared, frame-free CSR reader/calculation. dofile returns this table outside WoW.
local CSR = { readVersion = 2 }
local GetN = table.getn or function(values)
    local n = 0; while values[n + 1] ~= nil do n = n + 1 end; return n
end
local GFind = string.gfind or string.gmatch
if type(BootyRaider) == "table" then
    BootyRaider.Services = BootyRaider.Services or {}
    BootyRaider.Services.CSR = CSR
end

local WINDOW_SECONDS = 60 * 24 * 60 * 60
local POINTS_PER_UNSUCCESSFUL_SR = 10
local KNOWN_RAIDS = { ["Blackwing Lair"] = true, ["Molten Core"] = true, ["Onyxia's Lair"] = true, ["Karazhan10"] = true, ["Zul'Gurub"] = true, ["Other"] = true }

function CSR.NormalizeName(value)
    if type(value) ~= "string" or string.find(value, "[%c|]") then return nil end
    local name = string.gsub(value, "%s+", " ")
    name = string.gsub(string.gsub(name, "^ +", ""), " +$", "")
    if name == "" or string.len(name) > 120 or tonumber(name) or string.find(name, "^item:") then return nil end
    return name
end

function CSR.Id(value)
    if value ~= nil and type(value) ~= "number" and type(value) ~= "string" then return nil end
    local id = tonumber(value)
    if not id and type(value) == "string" then
        local _, _, matched = string.find(value, "^item:(%d+)")
        if not matched then _, _, matched = string.find(value, "|Hitem:(%d+)") end
        id = tonumber(matched)
    end
    if id and id > 0 and id == math.floor(id) then return id end
end

function CSR.ItemName(value)
    if type(value) == "string" then
        local _, _, name = string.find(value, "|h%[([^%]]+)%]|h")
        if name then return CSR.NormalizeName(name) end
        if not CSR.Id(value) then return CSR.NormalizeName(value) end
    end
end


local lootAliases = { ["chimp banker"] = "chimp", ["silverback bank"] = "silverback" }
local lootRanks = { macaque = true, guest = true, alt = true, baboon = true, chimp = true, silverback = true }

function CSR.FindLootRank(value)
    local word
    for word in GFind(string.lower(tostring(value or "")), "%a+") do
        if lootRanks[word] then return word end
    end
    return nil
end

function CSR.GetOfficerLootRank(value, noteOrSavedRank)
    if string.lower(tostring(value or "")) == "officer wukong" then
        return CSR.FindLootRank(noteOrSavedRank) or "chimp"
    end
end

function CSR.GetLootAlias(value, officerLootRank)
    return lootAliases[string.lower(tostring(value or ""))] or CSR.GetOfficerLootRank(value, officerLootRank)
end


CSR.WINDOW_SECONDS = WINDOW_SECONDS
CSR.POINTS_PER_ITEM = POINTS_PER_UNSUCCESSFUL_SR
CSR.KNOWN_RAIDS = KNOWN_RAIDS


local DAY = 24 * 60 * 60
local POLICY_RANKS = {"silverback", "chimp", "baboon", "alt", "guest", "macaque"}
local LEGACY_POLICY = {version=1, decayDays=WINDOW_SECONDS / DAY, pointsByRank={}}
for _, rank in ipairs(POLICY_RANKS) do LEGACY_POLICY.pointsByRank[rank] = POINTS_PER_UNSUCCESSFUL_SR end
local DEFAULT_POLICY = {version=1, decayDays=90,
    pointsByRank={silverback=10,chimp=0,baboon=0,alt=0,guest=0,macaque=0}}
CSR.POLICY_RANKS = POLICY_RANKS
CSR.RULES_RAID_ID = "csr:global-rules"

-- These operations also form the CSR audit trail when Raid Log is paused.
function CSR.IsEndedSave(operation)
    if operation.detail and (operation.detail.endSession==true or operation.detail.csrSavedAndEnded==true) then return true end
    for _,change in ipairs(operation.changes or {}) do
        if type(change)=="table" and change.key=="raid:lifecycle" and change.value=="ended" then return true end
    end
    return false
end

function CSR.IsTrackedOperation(operation)
    if type(operation)~="table" or operation.compacted or type(operation.changes)~="table"
        or operation.detail~=nil and type(operation.detail)~="table" then return false end
    local kind=operation.kind
    if kind=="csr.rules" or kind=="csr.archive" or kind=="csr.activate" then
        local change=operation.changes[1]
        if operation.changes[2] or type(change)~="table" or type(change.key)~="string" or type(change.value)~="table" then return false end
        if kind=="csr.rules" then
            return operation.raidId==CSR.RULES_RAID_ID and string.find(change.key,"^csr:rules:")~=nil
                and CSR.ValidateRules(change.value)
        end
        return (string.find(change.key,"^csr:") or string.find(change.key,"^archive:csr:"))~=nil
            and type(change.value.player)=="string" and change.value.archived==(kind=="csr.archive")
    end
    local enabled=operation.detail and operation.detail.csrEnabled==true
    if kind=="raid.end" then return enabled end
    if kind~="raid.save" and kind~="raid.edit" and kind~="raid.flags" and kind~="raid.statistic.delete" and kind~="raid.metadata" then return false end
    if kind=="raid.save" and not CSR.IsEndedSave(operation) then return false end
    for _,change in ipairs(operation.changes) do
        if type(change)~="table" or type(change.key)~="string" then return false end
        local key=string.gsub(change.key,"^archive:","")
        if key=="saved:flags" then
            local before=type(change.before)=="table" and change.before.csrEnabled==true
            local after=type(change.value)=="table" and change.value.csrEnabled==true
            if before~=after then return true end
        elseif enabled and (key=="saved:statistic" or key=="raid:lifecycle" or key=="raid:metadata"
            or key=="raid:csr-policy" or string.find(key,"^saved:member:")) then
            return true
        end
    end
    return false
end

function CSR.ValidatePolicy(value)
    if type(value) ~= "table" or getmetatable(value) ~= nil or value.version ~= 1 then return false, "Expected CSR policy version 1." end
    for key in pairs(value) do
        if key ~= "version" and key ~= "decayDays" and key ~= "pointsByRank" then return false, "Unknown CSR policy field." end
    end
    local days = value.decayDays
    if type(days) ~= "number" or days ~= math.floor(days) or days < 1 or days > 3650 then return false, "Archive time must be 1 to 3650 whole days." end
    local points = value.pointsByRank
    if type(points) ~= "table" or getmetatable(points) ~= nil then return false, "Expected points for every loot rank." end
    for key in pairs(points) do
        if LEGACY_POLICY.pointsByRank[key] == nil then return false, "Unknown CSR loot rank." end
    end
    for _, rank in ipairs(POLICY_RANKS) do
        local amount = points[rank]
        if type(amount) ~= "number" or amount ~= math.floor(amount) or amount < 0 or amount > 1000000 then
            return false, "CSR points must be whole numbers from 0 to 1000000."
        end
    end
    return true
end

function CSR.CopyPolicy(value)
    if value == nil then value = LEGACY_POLICY end
    local valid, failure = CSR.ValidatePolicy(value)
    if not valid then return nil, failure end
    local copy = {version=1, decayDays=value.decayDays, pointsByRank={}}
    for _, rank in ipairs(POLICY_RANKS) do copy.pointsByRank[rank] = value.pointsByRank[rank] end
    return copy
end

function CSR.DefaultPolicy()
    return CSR.CopyPolicy(DEFAULT_POLICY)
end

function CSR.IsLegacyDefault(policy)
    if not CSR.ValidatePolicy(policy) or policy.decayDays~=LEGACY_POLICY.decayDays then return false end
    for _,rank in ipairs(POLICY_RANKS) do
        if policy.pointsByRank[rank]~=LEGACY_POLICY.pointsByRank[rank] then return false end
    end
    return true
end

function CSR.ReadSettings(db)
    local recorded=CSR.GetPublishedRules(db)
    local configured=recorded and recorded.policy or db and db.csrPolicy
    if configured==nil then configured=DEFAULT_POLICY end
    local policy, failure = CSR.CopyPolicy(configured)
    if not policy then return nil, failure end
    local apply
    if recorded then apply=recorded.applyToExisting else apply=db and db.csrApplyCurrentRulesToExisting end
    if apply ~= nil and type(apply) ~= "boolean" then return nil, "Expected a boolean history override." end
    return {policy=policy, applyToExisting=apply == true, revision=recorded and recorded.revision or 0}
end

function CSR.ValidateRules(value)
    if type(value)~="table" or type(value.applyToExisting)~="boolean" or type(value.revision)~="number"
        or value.revision<1 or value.revision>9007199254740991 or value.revision~=math.floor(value.revision) then return false end
    for key in pairs(value) do if key~="policy" and key~="applyToExisting" and key~="revision" then return false end end
    return CSR.ValidatePolicy(value.policy)
end

function CSR.GetPublishedRules(db)
    local journal=db and db.raidJournal
    local stream=journal and journal.raids and journal.raids[CSR.RULES_RAID_ID]
    local selected,owner
    for key,record in pairs(stream and stream.records or {}) do
        local value=not record.deleted and record.value
        if value and string.find(key,"^csr:rules:") and CSR.ValidateRules(value)
            and (not selected or value.revision>selected.revision or value.revision==selected.revision and key>owner) then
            selected,owner=value,key
        end
    end
    return selected,owner
end

function CSR.EffectivePolicy(raid, settings)
    if settings and settings.applyToExisting then return settings.policy end
    return raid.csrPolicy or LEGACY_POLICY
end

function CSR.SameSettings(left, right)
    local a, b = left and left.applyToExisting == true or false, right and right.applyToExisting == true or false
    if a ~= b then return false end
    if not a then return true end
    local x, y = left.policy, right.policy
    if x.decayDays ~= y.decayDays then return false end
    for _, rank in ipairs(POLICY_RANKS) do if x.pointsByRank[rank] ~= y.pointsByRank[rank] then return false end end
    return true
end

function CSR.ApplySummaryPolicy(summary, settings)
    local rate, days, mixedRate, mixedDays
    for _, row in ipairs(summary.players) do
        for _, source in ipairs(row.raids) do
            if rate == nil then rate = source.pointsPerMiss elseif rate ~= source.pointsPerMiss then mixedRate = true end
            local sourceDays = (source.expiresAt - source.savedAt) / DAY
            if days == nil then days = sourceDays elseif days ~= sourceDays then mixedDays = true end
        end
    end
    if days == nil then days = settings and settings.applyToExisting and settings.policy.decayDays or LEGACY_POLICY.decayDays end
    if rate == nil then
        local policy = settings and settings.applyToExisting and settings.policy or LEGACY_POLICY
        for _, rank in ipairs(POLICY_RANKS) do
            if rate == nil then rate = policy.pointsByRank[rank] elseif rate ~= policy.pointsByRank[rank] then mixedRate = true end
        end
    end
    summary.pointsPerItem = not mixedRate and rate or nil
    summary.decayDays = not mixedDays and days or nil
    summary.cutoff = not mixedDays and summary.now - days * DAY or nil
    summary.applyCurrentRulesToExisting = settings and settings.applyToExisting == true or false
end

function CSR.IsSavedAndEnded(raid, lifecycle, saved)
    if type(raid)~="table" then return false end
    if lifecycle==nil then lifecycle=raid.syncLifecycle;saved=raid.syncSaved end
    if lifecycle~=nil then return lifecycle=="ended" and saved==true end
    local endedAt,savedAt=tonumber(raid.endedAt or raid.completedAt),tonumber(raid.savedAt or raid.completedAt)
    return endedAt~=nil and endedAt>0 and endedAt-endedAt==0 and savedAt~=nil and savedAt>0 and savedAt-savedAt==0
end

local function Normalize(value)
    return string.lower(tostring(value or ""))
end

local function HasCsrRights(member, rules)
    if type(rules) ~= "table" then return false end
    local policy = CSR
    local key = policy.GetLootAlias(member.guildRank, member.lootRank) or policy.FindLootRank(member.lootRank)
    key = key or policy.FindLootRank(member.guildRank)
    if not key then return false end
    local rule = rules and rules[key]
    if rule then return rule.csr and true or false, key end
    -- This mirrors the defaults shown by Set Loot Rules before the user saves.
    return key == "silverback", key
end

local function ClearTable(target)
    local key
    for key in pairs(target) do target[key] = nil end
end

local function GetSavedAt(raid)
    if not raid then return 0 end
    -- Created At owns the configured archive window. Start/save dates are only legacy
    -- fallbacks; later metadata edits must never renew eligibility.
    return tonumber(raid.createdAt) or tonumber(raid.startedAt) or tonumber(raid.savedAt) or tonumber(raid.completedAt) or 0
end

CSR.GetRaidCreatedAt = GetSavedAt

local function GetReserveCount(member)
    if type(member.srItems) == "table" then return GetN(member.srItems), member.srItems, false end
    if type(member.srItemIds) == "table" then return GetN(member.srItemIds), member.srItemIds, true end
    return 0, nil, false
end

local function GetLootCount(member)
    if type(member.lootItems) == "table" then return GetN(member.lootItems), member.lootItems end
    if type(member.loot) == "table" then return GetN(member.loot), member.loot end
    return 0, nil
end

-- Numeric keys retain their existing contract. A name-only key is the full
-- normalized name; it never reaches native item APIs as an invented item ID.
function CSR.NormalizeItemReference(value)
    if type(value) ~= "number" and type(value) ~= "string" then return nil end
    local id = tonumber(value)
    if id then
        if id >= 1 and id <= 2147483647 and id == math.floor(id) then return id end
        return nil
    end
    local name = CSR.NormalizeName(value)
    return name and string.lower(name) or nil
end

local function ItemIdentity(item, scalar)
    local reference, name
    if not scalar and type(item) == "table" then
        reference = tonumber(item.itemId or item.id) or CSR.Id(item.link or item.itemLink)
        name = CSR.ItemName(item.name or item.itemName or item.link or item.itemLink)
    else reference = item end
    local key = CSR.NormalizeItemReference(reference) or CSR.NormalizeItemReference(name)
    if not name and type(key) == "string" then name = CSR.NormalizeName(reference) end
    return key, name
end

local function GetClass(member)
    if type(member.classFile) == "string" and member.classFile ~= "" then return member.classFile end
    return member.class
end

local function ConsumeSources(state, key, raid, loot)
    if not key then return end
    local received = state.receivedThisRaid[key]
    local at = type(loot) == "table" and tonumber(loot.timestamp) or nil
    -- Multiple receipts may be persisted out of order. Keep the earliest known
    -- timestamp in the raid that first consumed this reserve, without fake dates.
    if received and (not at or type(received) == "number" and at >= received) then return end
    local sources = state.sources[key]
    local count = state.sourceCounts[key] or 0
    local first = received and state.receiptStarts[key] or (state.awardedThrough[key] or 0) + 1
    state.receivedThisRaid[key] = at or true
    state.receiptStarts[key] = first
    if first <= count then
        local award = {at=at, raidCreatedAt=GetSavedAt(raid), raidId=raid.syncRaidId or raid.id,
            raidDisplayId=raid.id, recordId=type(loot) == "table" and loot.syncRecordId or nil}
        for index = first, count do
            sources[index].status = "AWARDED"
            sources[index].award = award
        end
    end
    state.awardedThrough[key] = count
end

-- A synchronized per-player calculation must use the same name/ID associations
-- as the complete eligible ledger. Ambiguity is shared across players.
function CSR.BuildItemIndex(ordered, now, selectedRaids)
    local nameIds, labels = {}, {}
    for _, raid in ipairs(ordered or {}) do
        local raidName = tostring(raid.raidName or "Other")
        local filter = KNOWN_RAIDS[raidName] and raidName or "Other"
        if not now or CSR.IsSavedAndEnded(raid) and raid.csrEnabled == true and GetSavedAt(raid) <= now
            and (not selectedRaids or selectedRaids[filter]) then
            for _, member in ipairs(raid.members or {}) do
                local _, reserves, scalar = GetReserveCount(member)
                local _, loot = GetLootCount(member)
                for collectionIndex = 1, 2 do
                    local values = collectionIndex == 1 and reserves or loot
                    for _, item in ipairs(values or {}) do
                        local key, name = ItemIdentity(item, collectionIndex == 1 and scalar)
                        if key and name then
                            if not labels[key] or name < labels[key] then labels[key] = name end
                            local nameKey = CSR.NormalizeItemReference(name)
                            if type(key) == "number" and nameKey then
                                if nameIds[nameKey] == nil then nameIds[nameKey] = key
                                elseif nameIds[nameKey] ~= key then nameIds[nameKey] = false end
                            end
                        end
                    end
                end
            end
        end
    end
    return nameIds, labels
end

-- Combine cached per-raid associations using the same ambiguity/label rules.
function CSR.MergeItemIndex(names, labels, sourceNames, sourceLabels)
    for name, id in pairs(sourceNames) do
        if names[name] == nil then names[name] = id
        elseif names[name] ~= id then names[name] = false end
    end
    for key, label in pairs(sourceLabels) do
        if not labels[key] or label < labels[key] then labels[key] = label end
    end
end

function CSR.BuildSummary(entries, rules, currentTime, target, rosterData, selectedRaids, searchText, showArchived)
    local summary = target or { players = {} }
    if summary._raidCSR then
        -- A direct switch to test/untracked data must release the incremental
        -- cache and its Lua 5.0 array sizes, just like the adapter fallback.
        summary._raidCSR = nil; summary.players = {}; summary.orderedScratch = nil
    end
    summary.provisional = nil
    summary.players = summary.players or {}
    local players, states = summary.players, summary.states or {}
    summary.states = states
    local index
    for index = GetN(players), 1, -1 do players[index] = nil end
    for index in pairs(states) do states[index] = nil end

    local now = tonumber(currentTime) or type(time) == "function" and time()
    assert(now and now >= 0 and now - now == 0, "CSR requires a finite current timestamp")
    local settings = entries and entries._csrSettings
    -- The eighth argument also accepts reusable visibility options. Keep the
    -- legacy boolean true meaning all nonactive history for existing callers.
    local visibility = type(showArchived) == "table" and showArchived or nil
    local archives = showArchived == true or visibility and visibility.showArchived == true or false
    local awards = showArchived == true or visibility and visibility.showAwarded == true or false
    local query = Normalize(searchText)
    -- Keep the public rules/rosterData arguments for callers. Eligibility belongs
    -- to each saved raid's rules/member records, never current defaults/roster.
    summary.rosterLootRanks = nil
    local ordered = summary.orderedScratch or {}
    summary.orderedScratch = ordered
    for index = GetN(ordered), 1, -1 do ordered[index] = nil end
    local orderedCount = 0
    for index = 1, GetN(entries or {}) do
        local savedAt = GetSavedAt(entries[index])
        local raidName = tostring(entries[index].raidName or "Other")
        local filterName = KNOWN_RAIDS[raidName] and raidName or "Other"
        if CSR.IsSavedAndEnded(entries[index]) and entries[index].csrEnabled == true and savedAt <= now
            and (not selectedRaids or selectedRaids[filterName]) then
            orderedCount = orderedCount + 1; ordered[orderedCount] = entries[index]
        end
    end
    table.sort(ordered, function(a, b)
        local left, right = GetSavedAt(a), GetSavedAt(b)
        if left == right then return tostring(a.syncRaidId or a.id or "") < tostring(b.syncRaidId or b.id or "") end
        return left < right
    end)

    -- Saved labels bridge manual names to known IDs without depending on the
    -- client's changing cache. Ambiguous names never merge two distinct IDs.
    local nameIds, labels
    if entries and entries._csrNameIds then nameIds, labels = entries._csrNameIds, entries._csrLabels or {}
    else nameIds, labels = CSR.BuildItemIndex(entries, now, selectedRaids) end
    local function Resolve(key) return nameIds[key] or key end
    local raidIndex, memberIndex, itemIndex
    for raidIndex = 1, GetN(ordered) do
        local raid = ordered[raidIndex]
        local savedAt = GetSavedAt(raid)
        local policy = CSR.EffectivePolicy(raid, settings)
        local expiresAt = savedAt + policy.decayDays * DAY
        for memberIndex = 1, GetN(raid.members or {}) do
            local member = raid.members[memberIndex]
            local key = Normalize(member.name)
            local lootCount, lootItems = GetLootCount(member)
            local reserveCount, reserveItems, scalarReserves = GetReserveCount(member)
            local hasLoot = lootCount > 0
            local hasRights, lootRank = HasCsrRights(member, raid.lootRules)
            local keepReserves = archives or awards or expiresAt >= now
            if key ~= "" and (hasLoot or hasRights and keepReserves) then
                local state = states[key]
                if not state then state = { name = member.name or "Unknown", class = GetClass(member),
                    pending = {}, sources = {}, sourceCounts = {}, awardedThrough = {}, receivedThisRaid = {}, receiptStarts = {} }; states[key] = state end
                if not state.class or state.class == "" then state.class = GetClass(member) end
                local provisional = raid.syncDisputed == true or type(raid.syncDisputedMembers) == "table" and raid.syncDisputedMembers[key] == true
                if provisional then state.provisional = true end
                state.sources = state.sources or {}
                ClearTable(state.receivedThisRaid)
                if hasRights and keepReserves then
                    for itemIndex = 1, reserveCount do
                        local reserve = reserveItems[itemIndex]
                        local originalKey = ItemIdentity(reserve, scalarReserves)
                        local itemId = Resolve(originalKey)
                        if itemId then
                            local count = type(reserve) == "table" and tonumber(reserve.count) or 1
                            count = count or 1
                            state.pending[itemId] = (state.pending[itemId] or 0) + count
                            state.sources[itemId] = state.sources[itemId] or {}
                            local sources = state.sources[itemId]
                            local sourceCount = state.sourceCounts[itemId] or 0
                            local previous = sources[sourceCount]
                            if previous and previous.raidId == (raid.syncRaidId or raid.id) and previous.savedAt == savedAt and previous.itemId == originalKey then
                                previous.count = previous.count + count
                            else
                                local archivedItems = type(raid.csrArchived) == "table" and raid.csrArchived[key]
                                local manuallyArchived = type(archivedItems) == "table" and archivedItems[originalKey] == true
                                local expired = expiresAt < now
                                sourceCount = sourceCount + 1; state.sourceCounts[itemId] = sourceCount
                                sources[sourceCount] = { id = raid.id, raidName = raid.raidName or "Other", savedAt = savedAt,
                                    playerName = state.name, itemId = originalKey, manuallyArchived = manuallyArchived,
                                    raidId = raid.syncRaidId or raid.id, raidSavedAt = raid.savedAt,
                                    expired = expired, expiresAt = expiresAt,
                                    pointsPerMiss = policy.pointsByRank[lootRank], lootRank = lootRank,
                                    provisional = provisional and true or nil,
                                    status = (expired or manuallyArchived) and "ARCHIVED" or "ACTIVE", count = count }
                            end
                        end
                    end
                end
                -- A receipt consumes the balance through this raid, but its
                -- provenance remains available in the archived ledger. Process
                -- reserves first so a reserved-and-received item is retained too.
                for itemIndex = 1, lootCount do
                    local key, name = ItemIdentity(lootItems[itemIndex], false)
                    ConsumeSources(state, Resolve(key), raid, lootItems[itemIndex])
                    -- Even an ambiguous label can consume its name-only bucket;
                    -- it must never consume a different known numeric ID.
                    ConsumeSources(state, name and CSR.NormalizeItemReference(name), raid, lootItems[itemIndex])
                end
            end
        end
    end

    local _, state
    local playerCount = 0
    for _, state in pairs(states) do
        local itemId, missed
        for itemId, missed in pairs(state.pending) do
            if missed > 0 and (query == "" or string.find(Normalize(state.name), query, 1, true)) then
                local activeCount, archivedCount, kept, totalArchived, totalAwarded, points = 0, 0, 0, 0, 0, 0
                local sources = state.sources and state.sources[itemId] or {}
                local sourceCount = GetN(sources)
                for index = 1, sourceCount do
                    local source = sources[index]
                    if source.status == "ARCHIVED" then totalArchived = totalArchived + source.count
                    elseif source.status == "AWARDED" then totalAwarded = totalAwarded + source.count end
                    local visible = source.status == "ACTIVE" or source.status == "ARCHIVED" and archives
                        or source.status == "AWARDED" and awards
                    if source.status == "ACTIVE" then activeCount = activeCount + source.count; points = points + source.count * source.pointsPerMiss
                    elseif visible then archivedCount = archivedCount + source.count end
                    if visible then
                        kept = kept + 1; sources[kept] = source
                    end
                end
                for index = sourceCount, kept + 1, -1 do sources[index] = nil end
                if activeCount + archivedCount > 0 then
                    playerCount = playerCount + 1
                    players[playerCount] = { name = state.name, class = state.class, itemId = itemId, itemName = labels[itemId] or type(itemId) == "string" and itemId or nil, items = activeCount, archivedItems = archivedCount,
                        csr = points, raids = sources, provisional = state.provisional,
                        playerName = state.name, numericItemId = type(itemId) == "number" and itemId or nil,
                        itemKey = type(itemId) == "number" and ("id:" .. itemId) or ("name:" .. itemId),
                        points = points,
                        activeCount = activeCount, archivedCount = totalArchived, awardedCount = totalAwarded, sources = sources }
                    if state.provisional then summary.provisional = true end
                end
            end
        end
    end
    table.sort(players, function(a, b)
        local left, right = string.lower(a.name), string.lower(b.name)
        if left == right then
            if type(a.itemId) ~= type(b.itemId) then return type(a.itemId) == "number" end
            if type(a.itemId) == "number" and type(b.itemId) == "number" then return a.itemId < b.itemId end
            return tostring(a.itemId) < tostring(b.itemId)
        end
        return left < right
    end)
    summary.now = now
    summary.showArchived = archives
    summary.showAwarded = awards
    CSR.ApplySummaryPolicy(summary, settings)
    return summary
end

-- Read the published statistics mirror. Journal records only decide whether a
-- published raid is still completed; partially received projections remain hidden.
local function ReadFailure(code, path, message)
    return nil, {code=code, path=path, message=message}
end

local function FiniteDate(value)
    if type(value) ~= "number" and type(value) ~= "string" then return false end
    local number=tonumber(value)
    return number and number>=0 and number==number and number-number==0
end

local function PlainCollection(value)
    return type(value)=="table" and getmetatable(value)==nil
end

local dateFields={"createdAt","startedAt","savedAt","completedAt","endedAt","modifiedAt"}
local itemFields={"srItems","srItemIds","lootItems","loot"}

local function ValidateRules(rules,path)
    if rules==nil then return true end
    if not PlainCollection(rules) then return ReadFailure("invalid-rules",path,"Expected the loot rules saved with this raid.") end
    for rank,rule in pairs(rules) do
        if type(rank)~="string" or not PlainCollection(rule) or rule.csr~=nil and type(rule.csr)~="boolean" then
            return ReadFailure("invalid-rules",path,"Invalid saved CSR permission.")
        end
    end
    return true
end

local function ValidateItems(items, path)
    if items==nil then return true end
    if not PlainCollection(items) then return ReadFailure("invalid-items",path,"Expected an item list.") end
    local count=GetN(items)
    for key in pairs(items) do
        if type(key)~="number" or key<1 or key>count or key~=math.floor(key) then
            return ReadFailure("invalid-items",path,"Expected a dense item list.")
        end
    end
    for index=1,count do
        local item=items[index]
        if type(item)~="string" and type(item)~="number" and not PlainCollection(item) then
            return ReadFailure("invalid-item",path.."["..index.."]","Expected an item ID, name or item record.")
        end
        local reference=type(item)=="table" and (item.itemId or item.id or item.name or item.itemName or item.link or item.itemLink) or item
        if type(item)=="table" then
            for _, field in ipairs({"itemId", "id"}) do
                if item[field] ~= nil and not CSR.NormalizeItemReference(item[field]) then
                    return ReadFailure("invalid-item", path.."["..index.."]."..field, "Expected a valid item identity.")
                end
                if item[field] ~= nil and type(CSR.NormalizeItemReference(item[field])) ~= "number" then
                    return ReadFailure("invalid-item", path.."["..index.."]."..field, "Expected a numeric item ID.")
                end
            end
            for _, field in ipairs({"name", "itemName", "link", "itemLink"}) do
                if item[field] ~= nil and type(item[field]) ~= "string" then
                    return ReadFailure("invalid-item", path.."["..index.."]."..field, "Expected item text.")
                end
            end
            if item.timestamp~=nil and not FiniteDate(item.timestamp) then
                return ReadFailure("invalid-time",path.."["..index.."].timestamp","Expected a finite nonnegative timestamp.")
            end
            if item.count~=nil then
                local quantity=tonumber(item.count)
                if not quantity or quantity<=0 or quantity>1000000 or quantity~=math.floor(quantity) or quantity-quantity~=0 then
                    return ReadFailure("invalid-count",path.."["..index.."].count","Expected an integer item count from 1 to 1000000.")
                end
            end
        end
        if reference==nil or (not CSR.NormalizeItemReference(reference) and not (type(reference)=="string" and string.find(reference,"|Hitem:%d+"))) then
            return ReadFailure("invalid-item",path.."["..index.."]","Expected a valid item ID or complete item name.")
        end
    end
    return true
end

local function ValidateStatistic(entry,path, skipMembers)
    if not PlainCollection(entry) then return ReadFailure("invalid-raid",path,"Expected a saved raid record.") end
    if type(entry.id)~="string" or entry.id=="" then return ReadFailure("invalid-identity",path..".id","Expected a raid display ID.") end
    if entry.syncRaidId~=nil and (type(entry.syncRaidId)~="string" or entry.syncRaidId=="") then
        return ReadFailure("invalid-identity",path..".syncRaidId","Expected a persistent raid identity.")
    end
    for _,key in ipairs(dateFields) do
        if entry[key]~=nil and not FiniteDate(entry[key]) then
            return ReadFailure("invalid-time",path.."."..key,"Expected a finite nonnegative timestamp.")
        end
    end
    if entry.csrEnabled ~= nil and type(entry.csrEnabled) ~= "boolean"
        or entry.syncSaved ~= nil and type(entry.syncSaved) ~= "boolean" then
        return ReadFailure("invalid-flag", path, "Expected saved boolean CSR and publication flags.")
    end
    if entry.syncLifecycle ~= nil and entry.syncLifecycle ~= false and entry.syncLifecycle ~= "active"
        and entry.syncLifecycle ~= "ended" and entry.syncLifecycle ~= "saved" and entry.syncLifecycle ~= "deleted" then
        return ReadFailure("invalid-lifecycle", path .. ".syncLifecycle", "Unknown saved raid lifecycle.")
    end
    if entry.csrEnabled == true and entry.createdAt == nil and entry.startedAt == nil
        and entry.savedAt == nil and entry.completedAt == nil then
        return ReadFailure("missing-time", path, "CSR requires the recorded raid creation/start/save date.")
    end
    if entry.csrPolicy ~= nil then
        local valid, reason = CSR.ValidatePolicy(entry.csrPolicy)
        if not valid then return ReadFailure("invalid-csr-policy", path .. ".csrPolicy", reason) end
    end
    local rulesValid,rulesFailure=ValidateRules(entry.lootRules,path..".lootRules")
    if not rulesValid then return nil,rulesFailure end
    if not PlainCollection(entry.members) then return ReadFailure("invalid-members",path..".members","Expected saved raid members.") end
    if not skipMembers then
        local count=GetN(entry.members)
        for key in pairs(entry.members) do
            if type(key)~="number" or key<1 or key>count or key~=math.floor(key) then
                return ReadFailure("invalid-members",path..".members","Expected a dense member list.")
            end
        end
        local memberNames = {}
        for index=1,count do
            local member=entry.members[index]
            local memberPath=path..".members["..index.."]"
            if not PlainCollection(member) or type(member.name)~="string" or member.name=="" then
                return ReadFailure("invalid-member",memberPath,"Expected a saved player name.")
            end
            local name = string.lower(member.name)
            if memberNames[name] then return ReadFailure("duplicate-member", memberPath, "One saved raid contains the same player twice.") end
            memberNames[name] = true
            for _,field in ipairs(itemFields) do
                local valid,failure=ValidateItems(member[field],memberPath.."."..field)
                if not valid then return nil,failure end
            end
        end
    end
    if entry.csrArchived~=nil then
        if not PlainCollection(entry.csrArchived) then return ReadFailure("invalid-archives",path..".csrArchived","Expected manual archive decisions.") end
        for name,items in pairs(entry.csrArchived) do
            if type(name)~="string" or not PlainCollection(items) then
                return ReadFailure("invalid-archives",path..".csrArchived","Invalid player archive decisions.")
            end
            for item,archived in pairs(items) do
                if not CSR.NormalizeItemReference(item) or type(archived)~="boolean" then
                    return ReadFailure("invalid-archives",path..".csrArchived","Invalid item archive decision.")
                end
            end
        end
    end
    return true
end

local function EffectiveLifecycle(db, entry)
    local id=entry.syncRaidId
    if not id or db.raidSyncProjectionPending and db.raidSyncProjectionPending[id] then return entry.syncLifecycle,entry.syncSaved end
    local journal=db.raidJournal
    local raid=journal and journal.raids[id]
    if not raid then return entry.syncLifecycle,entry.syncSaved end
    if not PlainCollection(raid) or not PlainCollection(raid.records) then
        return nil,nil,{code="invalid-journal-raid",path="raidJournal.raids["..id.."]",message="Expected published journal records."}
    end
    local lifecycle,stored=raid.records["raid:lifecycle"],raid.records["saved:statistic"]
    if lifecycle ~= nil and not PlainCollection(lifecycle) or stored ~= nil and not PlainCollection(stored) then
        return nil,nil,{code="invalid-journal-record",path="raidJournal.raids["..id.."].records",message="Expected a journal record."}
    end
    if lifecycle and not lifecycle.deleted and not lifecycle.pendingCheckpoint and lifecycle.value ~= "active"
        and lifecycle.value ~= "ended" and lifecycle.value ~= "saved" then
        return nil,nil,{code="invalid-lifecycle",path="raidJournal.raids["..id.."].records[raid:lifecycle]",message="Unknown raid lifecycle."}
    end
    local state=lifecycle and not lifecycle.deleted and not lifecycle.pendingCheckpoint and lifecycle.value or false
    local saved=stored and not stored.deleted and not stored.pendingCheckpoint and stored.value==true or false
    if state~=false and state~="active" and state~="ended" and state~="saved" then
        return nil,nil,{code="invalid-lifecycle",path="raidJournal.raids["..id.."].records[raid:lifecycle]",message="Unknown raid lifecycle."}
    end
    if stored and not stored.deleted and not stored.pendingCheckpoint and type(stored.value)~="boolean" then
        return nil,nil,{code="invalid-saved-marker",path="raidJournal.raids["..id.."].records[saved:statistic]",message="Expected a boolean saved marker."}
    end
    if state=="active" and lifecycle.revision then
        if type(lifecycle.revision)~="string" then
            return nil,nil,{code="invalid-journal-record",path="raidJournal.raids["..id.."].records[raid:lifecycle].revision",message="Expected a lifecycle operation identity."}
        end
        local removed=false
        for key,record in pairs(raid.records) do
            if type(key)=="string" and string.find(key,"^raid:session%-deleted:") then
                if not PlainCollection(record) then
                    return nil,nil,{code="invalid-journal-record",path="raidJournal.raids["..id.."].records["..key.."]",message="Expected a session deletion record."}
                end
                if not record.deleted then removed=true;break end
            end
        end
        if removed then
            local operation=journal.operations and journal.operations[lifecycle.revision]
            if operation~=nil and not PlainCollection(operation) then
                return nil,nil,{code="invalid-journal-operation",path="raidJournal.operations["..lifecycle.revision.."]",message="Expected the lifecycle operation."}
            end
            if operation and operation.kind=="raid.reopen" then
                if not PlainCollection(operation.changes) then
                    return nil,nil,{code="invalid-journal-operation",path="raidJournal.operations["..tostring(lifecycle.revision).."].changes",message="Expected the saved reopen changes."}
                end
                for _,change in ipairs(operation.changes) do
                    if type(change)=="table" and change.key=="raid:lifecycle" and change.before=="ended" then state="ended";break end
                end
            end
        end
    end
    return state,saved
end

function CSR.ReadDatabase(db, memberCache, revisionFor)
    if not PlainCollection(db) then return ReadFailure("invalid-database","BootyRaiderDB","Expected the BootyRaider SavedVariables database.") end
    if db.raidJournalDataVersion~=nil and db.raidJournalDataVersion~=1 then
        return ReadFailure("unsupported-data-version","raidJournalDataVersion","Unsupported raid data version.")
    end
    local settings, settingsFailure = CSR.ReadSettings(db)
    if not settings then return ReadFailure("invalid-csr-settings", "csrPolicy", settingsFailure) end
    local journal=db.raidJournal
    if journal~=nil and (not PlainCollection(journal) or journal.schema~=1 or not PlainCollection(journal.raids)
        or journal.operations~=nil and not PlainCollection(journal.operations)) then
        return ReadFailure("unsupported-journal","raidJournal","Expected journal schema 1 with raid records.")
    end
    if db.raidSyncProjectionPending~=nil and not PlainCollection(db.raidSyncProjectionPending) then
        return ReadFailure("invalid-publication-state","raidSyncProjectionPending","Expected pending raid identities.")
    end
    local rulesValid,rulesFailure=ValidateRules(db.lootRulesByRank,"lootRulesByRank")
    if not rulesValid then return nil,rulesFailure end
    local history=db.raidStatistics
    if history==nil then return {_csrSettings=settings} end
    if not PlainCollection(history) or not PlainCollection(history.order) or not PlainCollection(history.raids) then
        return ReadFailure("invalid-history","raidStatistics","Expected saved raid order and records.")
    end
    local positions,entries={},{}
    local count=GetN(history.order)
    for key in pairs(history.order) do
        if type(key)~="number" or key<1 or key>count or key~=math.floor(key) then
            return ReadFailure("invalid-history-order","raidStatistics.order","Expected a dense saved raid order.")
        end
    end
    for index=1,count do
        local key=history.order[index]
        if type(key)~="string" then return ReadFailure("invalid-identity","raidStatistics.order["..index.."]","Expected a saved raid ID.") end
        local entry=history.raids[key]
        local path="raidStatistics.raids["..key.."]"
        if entry==nil then return ReadFailure("incomplete-history",path,"Raid order references a missing saved record.") end
        local memo = memberCache and memberCache[entry]
        local generation, revision
        if revisionFor and type(entry) == "table" then generation, revision = revisionFor(entry.syncRaidId) end
        local skipMembers = revisionFor and memo and memo.members == entry.members and memo.generation == generation and memo.revision == revision
        local valid, failure = ValidateStatistic(entry, path, skipMembers)
        if not valid then return nil, failure end
        if memberCache and not skipMembers then
            memberCache[entry] = {members=entry.members, generation=generation, revision=revision, view=memo and memo.view}
        end
        local lifecycle,saved,problem=EffectiveLifecycle(db,entry)
        if problem then return nil,problem end
        do
            local effective=entry
            local rules=entry.lootRules
            if rules==nil then rules=db.lootRulesByRank end
            if rules~=nil and not PlainCollection(rules) then return ReadFailure("invalid-rules","lootRulesByRank","Expected fallback loot rules.") end
            if lifecycle~=entry.syncLifecycle or saved~=entry.syncSaved or rules~=entry.lootRules then
                local previous = memberCache and memberCache[entry] and memberCache[entry].view
                local equal = previous and previous.syncLifecycle == lifecycle and previous.syncSaved == saved and previous.lootRules == rules
                if equal then
                    for field, value in pairs(entry) do
                        if field ~= "syncLifecycle" and field ~= "syncSaved" and field ~= "lootRules" and previous[field] ~= value then equal = false; break end
                    end
                    if equal then
                        for field in pairs(previous) do
                            if field ~= "syncLifecycle" and field ~= "syncSaved" and field ~= "lootRules" and entry[field] == nil then equal = false; break end
                        end
                    end
                end
                if equal then effective = previous
                else
                    effective={};for field,value in pairs(entry) do effective[field]=value end
                    effective.syncLifecycle,effective.syncSaved,effective.lootRules=lifecycle,saved,rules
                end
            end
            if memberCache then memberCache[entry].view = effective end
            local identity=entry.syncRaidId and "sync:"..entry.syncRaidId or "legacy:"..entry.id
            local position=positions[identity]
            if not position then
                position=GetN(entries)+1;positions[identity]=position;entries[position]=effective
            else
                local previous=entries[position]
                local at,oldAt=tonumber(entry.savedAt) or 0,tonumber(previous.savedAt) or 0
                if at>oldAt or at==oldAt and entry.id<previous.id then entries[position]=effective end
            end
        end
    end
    -- A dangling record is incomplete data rather than a silent zero balance.
    local ordered={};for _,key in ipairs(history.order) do ordered[key]=true end
    for key in pairs(history.raids) do
        if not ordered[key] then return ReadFailure("incomplete-history","raidStatistics.raids["..tostring(key).."]","Saved raid is missing from the raid order.") end
    end
    local eligible={_csrSettings=settings}
    for _,entry in ipairs(entries) do
        if CSR.IsSavedAndEnded(entry) then eligible[GetN(eligible)+1]=entry end
    end
    return eligible
end

-- A consumer supplies Unix seconds explicitly, so expiry works while WoW is offline.
-- Visibility only controls returned history; item identity uses the full ledger.
function CSR.FromDatabase(db, now, options)
    if type(now) ~= "number" or now < 0 or now - now ~= 0 then
        return ReadFailure("invalid-time", "now", "Supply a finite nonnegative Unix timestamp.")
    end
    if options ~= nil and type(options) ~= "table" then
        return ReadFailure("invalid-options", "options", "Expected CSR read options.")
    end
    options = options or {}
    if options.selectedRaids ~= nil then
        if not PlainCollection(options.selectedRaids) then return ReadFailure("invalid-options", "options.selectedRaids", "Expected selected raid types.") end
        for key, selected in pairs(options.selectedRaids) do
            if type(key) ~= "string" or type(selected) ~= "boolean" then
                return ReadFailure("invalid-options", "options.selectedRaids", "Expected raid names with boolean selections.")
            end
        end
    end
    for _, field in ipairs({"showArchived", "showAwarded"}) do
        if options[field] ~= nil and type(options[field]) ~= "boolean" then
            return ReadFailure("invalid-options", "options." .. field, "Expected a visibility boolean.")
        end
    end
    if options.searchText ~= nil and type(options.searchText) ~= "string" then
        return ReadFailure("invalid-options", "options.searchText", "Expected player search text.")
    end
    local entries, failure = CSR.ReadDatabase(db)
    if not entries then return nil, failure end
    local visibility = {showArchived = options.showArchived ~= false, showAwarded = options.showAwarded ~= false}
    local summary = CSR.BuildSummary(entries, nil, now, nil, nil, options.selectedRaids, options.searchText, visibility)
    for _, row in ipairs(summary.players) do
        row.playerName, row.numericItemId = row.name, type(row.itemId) == "number" and row.itemId or nil
        row.itemKey = type(row.itemId) == "number" and ("id:" .. row.itemId) or ("name:" .. row.itemId)
        row.points, row.activeCount, row.sources = row.csr, row.items, row.raids
        for _, source in ipairs(row.sources) do
            source.raidDisplayId, source.raidCreatedAt = source.id, source.savedAt
            source.decayDays = (source.expiresAt - source.savedAt) / DAY
            source.archiveReason = source.manuallyArchived and "manual" or source.expired and "expired" or nil
            if source.award then
                local award = source.award
                source.awardedAt, source.awardedRaidId = award.at, award.raidId
                source.awardedRaidCreatedAt, source.awardedRaidDisplayId = award.raidCreatedAt, award.raidDisplayId
                source.awardedRecordId = award.recordId
                source.award = nil
            end
        end
    end
    summary.readVersion = CSR.readVersion
    summary.states, summary.orderedScratch = nil, nil
    return summary
end

return CSR
