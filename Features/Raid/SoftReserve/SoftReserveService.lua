local Raider = BootyRaider

Raider.Services = Raider.Services or {}
local RaidResService = {}
Raider.Services.RaidRes = RaidResService

local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local decodeMap = {}
local alphabetIndex
for alphabetIndex = 1, string.len(alphabet) do
    decodeMap[string.sub(alphabet, alphabetIndex, alphabetIndex)] = alphabetIndex - 1
end
decodeMap["-"] = 62
decodeMap["_"] = 63

-- Import is an explicit user operation, bounded by the existing editor budget.
-- Keep parsing local to Raider: no shared codec, polling or client dependency.
local MAX_IMPORT_BYTES, MAX_JSON_DEPTH = 16000, 32
local JSON_NULL = {}
local jsonEscapes = { ['"'] = '"', ['\\'] = '\\', ['/'] = '/', b = '\b', f = '\f', n = '\n', r = '\r', t = '\t' }

local function DecodeBase64(value)
    if type(value) ~= "string" then return nil, "Paste a Base64 RaidRes export." end
    if string.len(value) > MAX_IMPORT_BYTES then return nil, "The RaidRes export exceeds the 16000-byte import limit." end
    value = string.gsub(value, "%s", "")
    if value == "" then return nil, "Paste the RaidRes export first." end
    if math.mod(string.len(value), 4) == 1 then return nil, "The Base64 text has an invalid length." end
    local output = {}
    local outputCount = 0
    local index = 1
    while index <= string.len(value) do
        local a = decodeMap[string.sub(value, index, index)]
        local b = decodeMap[string.sub(value, index + 1, index + 1)]
        local cChar = string.sub(value, index + 2, index + 2)
        local dChar = string.sub(value, index + 3, index + 3)
        local c, d
        if cChar ~= "=" and cChar ~= "" then c = decodeMap[cChar] end
        if dChar ~= "=" and dChar ~= "" then d = decodeMap[dChar] end
        if not a or not b or (cChar ~= "=" and cChar ~= "" and not c) or (dChar ~= "=" and dChar ~= "" and not d) then
            return nil, "The pasted text is not valid Base64."
        end
        if (cChar == "=" and dChar ~= "=") or (d and not c)
            or ((cChar == "=" or dChar == "=") and index + 3 ~= string.len(value))
            or (not c and math.mod(b, 16) ~= 0) or (c and not d and math.mod(c, 4) ~= 0) then
            return nil, "The pasted text has invalid Base64 padding."
        end
        local combined = (a * 262144) + (b * 4096) + ((c or 0) * 64) + (d or 0)
        outputCount = outputCount + 1; output[outputCount] = string.char(math.floor(combined / 65536))
        if c then outputCount = outputCount + 1; output[outputCount] = string.char(math.mod(math.floor(combined / 256), 256)) end
        if d then outputCount = outputCount + 1; output[outputCount] = string.char(math.mod(combined, 256)) end
        index = index + 4
    end
    return table.concat(output)
end

local function Utf8(code)
    if code < 128 then return string.char(code) end
    if code < 2048 then return string.char(192 + math.floor(code / 64), 128 + math.mod(code, 64)) end
    if code < 65536 then return string.char(224 + math.floor(code / 4096), 128 + math.mod(math.floor(code / 64), 64), 128 + math.mod(code, 64)) end
    return string.char(240 + math.floor(code / 262144), 128 + math.mod(math.floor(code / 4096), 64), 128 + math.mod(math.floor(code / 64), 64), 128 + math.mod(code, 64))
end

local function RawUtf8Length(text, index)
    local first, second = string.byte(text, index), string.byte(text, index + 1)
    local third, fourth = string.byte(text, index + 2), string.byte(text, index + 3)
    if not second or second < 128 or second > 191 then return nil end
    if first >= 194 and first <= 223 then return 2 end
    if not third or third < 128 or third > 191 then return nil end
    if first >= 224 and first <= 239 then
        if first == 224 and second < 160 or first == 237 and second > 159 then return nil end
        return 3
    end
    if not fourth or fourth < 128 or fourth > 191 then return nil end
    if first >= 240 and first <= 244 then
        if first == 240 and second < 144 or first == 244 and second > 143 then return nil end
        return 4
    end
    return nil
end

local function ParseJson(text)
    local position, length, kinds = 1, string.len(text), {}
    local failure, ReadValue
    local function Fail(message)
        failure = failure or ("Invalid RaidRes JSON at byte " .. position .. ": " .. message)
        return nil
    end
    local function SkipSpace()
        while position <= length do
            local byte = string.byte(text, position)
            if byte ~= 32 and byte ~= 9 and byte ~= 10 and byte ~= 13 then return end
            position = position + 1
        end
    end
    local function ReadHex()
        local hex = string.sub(text, position, position + 3)
        if string.len(hex) ~= 4 or string.find(hex, "[^%x]") then return Fail("invalid Unicode escape.") end
        position = position + 4
        return tonumber(hex, 16)
    end
    local function ReadString()
        position = position + 1
        local parts, segment = {}, position
        while position <= length do
            local byte = string.byte(text, position)
            if byte == 34 then
                table.insert(parts, string.sub(text, segment, position - 1))
                position = position + 1
                return table.concat(parts)
            elseif byte == 92 then
                table.insert(parts, string.sub(text, segment, position - 1))
                position = position + 1
                local escape = string.sub(text, position, position)
                position = position + 1
                if escape == "u" then
                    local code = ReadHex()
                    if not code then return nil end
                    if code >= 55296 and code <= 56319 then
                        if string.sub(text, position, position + 1) ~= "\\u" then return Fail("missing low surrogate.") end
                        position = position + 2
                        local low = ReadHex()
                        if not low then return nil end
                        if low < 56320 or low > 57343 then return Fail("invalid low surrogate.") end
                        code = 65536 + (code - 55296) * 1024 + low - 56320
                    elseif code >= 56320 and code <= 57343 then return Fail("unexpected low surrogate.") end
                    table.insert(parts, Utf8(code))
                elseif jsonEscapes[escape] then table.insert(parts, jsonEscapes[escape])
                else return Fail("invalid string escape.") end
                segment = position
            elseif byte < 32 then return Fail("unescaped control character.")
            elseif byte >= 128 then
                local size = RawUtf8Length(text, position)
                if not size then return Fail("invalid UTF-8.") end
                position = position + size
            else position = position + 1 end
        end
        return Fail("unterminated string.")
    end
    local function ReadNumber()
        local start = position
        if string.sub(text, position, position) == "-" then position = position + 1 end
        local first = string.sub(text, position, position)
        if first == "0" then position = position + 1
        elseif first ~= "" and string.find(first, "[1-9]") then
            repeat position = position + 1 until not string.find(string.sub(text, position, position), "%d")
        else return Fail("invalid number.") end
        if string.sub(text, position, position) == "." then
            position = position + 1
            if not string.find(string.sub(text, position, position), "%d") then return Fail("missing decimal digits.") end
            repeat position = position + 1 until not string.find(string.sub(text, position, position), "%d")
        end
        local exponent = string.sub(text, position, position)
        if exponent == "e" or exponent == "E" then
            position = position + 1
            local sign = string.sub(text, position, position)
            if sign == "+" or sign == "-" then position = position + 1 end
            if not string.find(string.sub(text, position, position), "%d") then return Fail("missing exponent digits.") end
            repeat position = position + 1 until not string.find(string.sub(text, position, position), "%d")
        end
        local number = tonumber(string.sub(text, start, position - 1))
        if not number or number - number ~= 0 then return Fail("number is outside the supported range.") end
        return number
    end
    local function ReadCollection(depth, object)
        local result, closing = {}, object and "}" or "]"
        kinds[result] = object and "object" or "array"
        position = position + 1; SkipSpace()
        if string.sub(text, position, position) == closing then position = position + 1; return result end
        while true do
            local key
            if object then
                if string.sub(text, position, position) ~= '"' then return Fail("object key must be a string.") end
                key = ReadString()
                if key == nil then return nil end
                if result[key] ~= nil then return Fail("duplicate object key.") end
                SkipSpace()
                if string.sub(text, position, position) ~= ":" then return Fail("missing colon.") end
                position = position + 1
            end
            local value = ReadValue(depth + 1)
            if value == nil then return nil end
            if object then result[key] = value else table.insert(result, value) end
            SkipSpace()
            local separator = string.sub(text, position, position)
            position = position + 1
            if separator == closing then return result end
            if separator ~= "," then return Fail("missing collection separator or closing bracket.") end
            SkipSpace()
        end
    end
    ReadValue = function(depth)
        SkipSpace()
        if depth > MAX_JSON_DEPTH then return Fail("import structure limit exceeded.") end
        local char = string.sub(text, position, position)
        if char == '"' then return ReadString() end
        if char == "{" then return ReadCollection(depth, true) end
        if char == "[" then return ReadCollection(depth, false) end
        if char == "-" or string.find(char, "%d") then return ReadNumber() end
        if string.sub(text, position, position + 3) == "true" then position = position + 4; return true end
        if string.sub(text, position, position + 4) == "false" then position = position + 5; return false end
        if string.sub(text, position, position + 3) == "null" then position = position + 4; return JSON_NULL end
        return Fail("expected a JSON value.")
    end
    local result = ReadValue(1)
    if result == nil then return nil, failure end
    SkipSpace()
    if position <= length then return nil, "Invalid RaidRes JSON: unexpected trailing input." end
    return result, nil, kinds
end

local function ImportText(value, field, optional)
    if optional and (value == nil or value == JSON_NULL) then return nil end
    if type(value) ~= "string" or string.len(value) > 128 or string.find(value, "%c") then
        return nil, "RaidRes " .. field .. " must be a string of at most 128 bytes without control characters."
    end
    local trimmed = string.gsub(string.gsub(value, "^%s+", ""), "%s+$", "")
    if trimmed == "" then return nil, "RaidRes " .. field .. " must not be blank." end
    return value
end

local function ReadImport(encoded)
    local json, decodeError = DecodeBase64(encoded)
    if not json then return nil, decodeError end
    local document, parseError, kinds = ParseJson(json)
    if document == nil then return nil, parseError end
    if kinds[document] ~= "object" or kinds[document.softreserves] ~= "array" then
        return nil, "The decoded data must contain a RaidRes softreserves array."
    end
    local id, idError = ImportText(document.id, "id", true)
    if idError then return nil, idError end
    local origin, originError = ImportText(document.origin, "origin", true)
    if originError then return nil, originError end
    local reservations, index, itemIndex = {}, nil, nil
    for index = 1, table.getn(document.softreserves) do
        local row = document.softreserves[index]
        if kinds[row] ~= "object" then return nil, "Each RaidRes reservation must be an object." end
        local name, nameError = ImportText(row.name, "reservation name", false)
        if nameError then return nil, nameError end
        -- RaidRes can retain a participant without a reservation. Omitted/null
        -- items mean no SR; any populated collection still requires valid items.
        local items = row.items
        if items ~= nil and items ~= JSON_NULL and kinds[items] ~= "array" then
            return nil, "Each RaidRes reservation must contain an items array when items are present and not null."
        end
        local ids, itemCount = {}, items ~= nil and items ~= JSON_NULL and table.getn(items) or 0
        for itemIndex = 1, itemCount do
            local item = items[itemIndex]
            local itemId = kinds[item] == "object" and item.id
            -- Saved RaidRes exports use these singleton pairs for no reserve.
            -- Keep the participant, but never turn a placeholder into loot rights.
            local noReserve = kinds[item] == "object" and ((itemId == 0 and item.quality == 0) or (itemId == 1 and item.quality == 1))
            if noReserve and itemCount ~= 1 then
                return nil, "A RaidRes no-reserve placeholder cannot be combined with reserved items."
            elseif not noReserve and (type(itemId) ~= "number" or itemId < 1 or itemId > 2147483647 or itemId ~= math.floor(itemId)) then
                return nil, "Each RaidRes item must contain a positive integer id."
            end
            if not noReserve then table.insert(ids, itemId) end
        end
        table.insert(reservations, { name = name, itemIds = ids })
    end
    return { id = id, origin = origin, reservations = reservations }
end

local function NormalizeName(value)
    value = string.lower(tostring(value or ""))
    value = string.gsub(value, "^%s+", "")
    value = string.gsub(value, "%s+$", "")
    value = string.gsub(value, "%-[^%-]+$", "")
    return value
end

local function HasLocalReserveMetadata(importInfo)
    if importInfo.rollForExport and importInfo.rollForExport ~= "" then return false end
    local origin = importInfo.origin
    return origin == "booty" or origin == "manual" or origin == "officer-sync"
end

function RaidResService.IsUnassignedImportRow(importInfo, reservation)
    -- Older builds placed released manual items in the same list as imports.
    return reservation.manualOnly ~= true or not HasLocalReserveMetadata(importInfo)
end

local function EnsureSnapshotImport(attendance)
    local importInfo = attendance.softReserveImport
    if not importInfo then
        attendance.snapshotId = attendance.snapshotId or ((attendance.raidName or "raid") .. "-" .. time())
        importInfo = { id = attendance.snapshotId, origin = "booty", importedAt = time(), unmatchedNames = {}, unmatchedReservations = {}, missingNames = {} }
        attendance.softReserveImport = importInfo
    end
    return importInfo
end

-- Mutations do not consume snapshots. Keep metadata preparation, but omit
-- member/item copies when draft or transient changes cannot be persisted.
local function SyncMutation(attendance)
    if attendance and attendance._auditStaged then return end
    if attendance and (attendance._transient or attendance._sessionDraft) then
        if type(attendance.members) == "table" then EnsureSnapshotImport(attendance) end
        return
    end
    RaidResService.SyncHistory(attendance)
end

function RaidResService.HasSession(attendance)
    local importInfo = attendance and attendance.softReserveImport
    local raidId = attendance and (attendance.snapshotId or (importInfo and importInfo.id))
    return raidId and attendance.sessionStartedAt and type(attendance.members) == "table" and true or false
end

local function CopyIds(values)
    local copy = {}
    for index = 1, table.getn(values or {}) do copy[index] = values[index] end
    return copy
end

local participantFields={"members","departedMembers"}
function RaidResService.FindParticipant(attendance, name)
    local key = NormalizeName(name)
    for _,field in ipairs(participantFields) do
        for _, member in ipairs(attendance and attendance[field] or {}) do
            if NormalizeName(member.name) == key then return member end
        end
    end
end

local function ChangeKey(name,kind)
    return kind .. ":" .. NormalizeName(name)
end

function RaidResService.IsCustomReviewPending(attendance,change)
    -- Import clears this map after building the review. An entry here was
    -- confirmed after that import, even if the original review is still stored.
    local confirmed=attendance.srCustomChanges
    return not confirmed or not confirmed[ChangeKey(change.name,change.kind)]
end

function RaidResService.FindPendingCustomReview(attendance,name,kind)
    local import=attendance and attendance.softReserveImport
    local key=name and NormalizeName(name)
    for _,change in ipairs(import and import.customReview or {}) do
        if (not key or key==NormalizeName(change.name)) and (not kind or kind==change.kind)
            and RaidResService.IsCustomReviewPending(attendance,change) then
            return change
        end
    end
end

local function RecordChange(attendance, member, kind)
    attendance.srCustomChanges = attendance.srCustomChanges or {}
    local change = {name = member.name, kind = kind}
    if kind == "items" then change.itemIds = CopyIds(member.srItemIds); change.sourceName = member.srSourceName; change.optOut = member.srOptOut
    else change.allowed = member.srException == true end
    attendance.srCustomChanges[ChangeKey(member.name,kind)] = change
end

local function CopyChanges(source)
    if not source then return nil end
    local copy = {}
    for key, change in pairs(source) do
        copy[key] = {name = change.name, kind = change.kind, allowed = change.allowed,
            sourceName = change.sourceName, itemIds = change.itemIds and CopyIds(change.itemIds), optOut = change.optOut}
    end
    return copy
end

function RaidResService.GetCustomChanges(attendance)
    local changes = {}
    local byKey = {}
    for _, source in ipairs(attendance and attendance.softReserveImport and attendance.softReserveImport.customReview or {}) do
        byKey[ChangeKey(source.name,source.kind)] = source
    end
    for key, source in pairs(attendance and attendance.srCustomChanges or {}) do byKey[key] = source end
    for _, source in pairs(byKey) do
        table.insert(changes, {name = source.name, kind = source.kind, itemIds = source.itemIds and CopyIds(source.itemIds),
            sourceName = source.sourceName, allowed = source.allowed, optOut = source.optOut})
    end
    table.sort(changes, function(a,b) if a.name == b.name then return a.kind < b.kind end return a.name < b.name end)
    return changes
end

-- Older imports retained the export but did not project explicit empty rows.
-- Cache one source and let officer item edits take precedence over that source.
local lastExport, importedOptOuts
function RaidResService.HasNoReserve(attendance, member)
    if member.srOptOut then return true end
    if not attendance or member.srException or table.getn(member.srItemIds or {}) > 0 then return false end
    local importInfo = attendance.softReserveImport
    local encoded = importInfo and importInfo.rollForExport
    if type(encoded) ~= "string" or encoded == "" then return false end
    local key = NormalizeName(member.name)
    if attendance.srCustomChanges and attendance.srCustomChanges["items:" .. key] then return false end
    if lastExport ~= encoded then
        lastExport, importedOptOuts = encoded, {}
        local imported = ReadImport(encoded)
        for _, row in ipairs(imported and imported.reservations or {}) do
            importedOptOuts[NormalizeName(row.name)] = table.getn(row.itemIds) == 0 and true or nil
        end
    end
    return importedOptOuts[key] == true
end

function RaidResService.GetMissingNames(attendance)
    local missing = {}
    for _, field in ipairs(participantFields) do
        for _, member in ipairs(attendance[field] or {}) do
            if table.getn(member.srItemIds or {}) == 0 and not RaidResService.HasNoReserve(attendance, member) then
                table.insert(missing, member.name)
            end
        end
    end
    table.sort(missing)
    return missing
end

local function UpdateMissing(attendance)
    EnsureSnapshotImport(attendance).missingNames = RaidResService.GetMissingNames(attendance)
end

local function AssignItems(member, ids, sourceName, optOut)
    local labels = {}
    for index = 1, table.getn(ids) do labels[index] = tostring(ids[index]) end
    member.srItemIds = table.getn(ids) > 0 and CopyIds(ids) or nil
    member.sr = table.concat(labels, ", ")
    member.srSourceName = table.getn(ids) > 0 and (sourceName or member.name) or nil
    member.srOptOut = optOut == true and true or nil
    if member.srOptOut then member.srException = nil end
end

function RaidResService.SetMemberReservations(attendance, name, ids, exception)
    local member = RaidResService.FindParticipant(attendance, name)
    if not member then return false, "This player is no longer in the session roster." end
    if type(ids) ~= "table" or table.getn(ids) > 40 then return false, "Select up to 40 reservations." end
    local catalogue = Raider.Services.RaidItemCatalog.GetItems(attendance.raidName)
    local allowed, normalized = {}, {}
    for _, id in ipairs(catalogue or {}) do allowed[id] = true end
    -- Imported custom-server IDs can be retained while adding or removing a
    -- manual name, even when this raid's built-in catalogue does not know them.
    for _, id in ipairs(member.srItemIds or {}) do if type(id) == "number" then allowed[id] = true end end
    for index, id in ipairs(ids) do
        if type(id) == "number" then
            if not allowed[id] then return false, "Select items from this raid's catalogue." end
            normalized[index] = id
        else
            normalized[index] = Raider.Services.ItemReference.LinkItemId(id) or Raider.Services.ItemReference.NormalizeName(id)
            if not normalized[index] then return false, "Enter an item name (up to 120 characters) or a complete item link." end
        end
    end
    if exception and table.getn(normalized)==0 then return false,"Select an SR before enabling an exception." end
    AssignItems(member, normalized)
    if exception ~= nil and ((member.srException==true) ~= (exception==true)
        or RaidResService.FindPendingCustomReview(attendance,member.name,"exception")) then
        member.srException=exception==true and true or nil
        RecordChange(attendance, member, "exception")
    end
    RecordChange(attendance, member, "items"); UpdateMissing(attendance); SyncMutation(attendance)
    return true
end

local function SetException(attendance, member, allowed)
    member.srException = allowed == true and true or nil
    RecordChange(attendance, member, "exception")
end

function RaidResService.SetMemberException(attendance, name, allowed)
    local member = RaidResService.FindParticipant(attendance, name)
    if not member then return false, "This player is no longer in the session roster." end
    if allowed and table.getn(member.srItemIds or {}) == 0 then return false, "Assign a Soft Reserve before allowing an exception." end
    if (member.srException==true)==(allowed==true) and not RaidResService.FindPendingCustomReview(attendance,member.name,"exception") then return true end
    SetException(attendance, member, allowed)
    SyncMutation(attendance)
    return true
end

function RaidResService.AllowInvalidMemberReservations(attendance, names, rules)
    local raid = Raider.Services.Raid
    local contested = raid.GetHighlyContestedItems(attendance)
    local members = {}
    for _, name in ipairs(names) do
        local member = RaidResService.FindParticipant(attendance, name)
        if not member or table.getn(raid.GetInvalidSoftReserveItemIds(member, rules, contested)) == 0 then
            return false, "Soft Reserve status changed for " .. name .. ". Reopen Fix SR."
        end
        table.insert(members, member)
    end
    if not members[1] then return false, "Select a player to allow their Soft Reserve." end
    for _, member in ipairs(members) do SetException(attendance, member, true) end
    SyncMutation(attendance)
    return true
end

function RaidResService.ReapplyCustomChanges(attendance, importInfo, selected)
    if not attendance or attendance.softReserveImport ~= importInfo or not importInfo.customReview then
        return false, "The import changed. Reopen the review for the current import."
    end
    local selectedChanges={}
    for index, change in ipairs(importInfo.customReview) do
        if selected[index] and RaidResService.IsCustomReviewPending(attendance,change) then
            if not RaidResService.FindParticipant(attendance,change.name) then
                return false,change.name .. " is no longer in the session roster. Uncheck this change."
            end
            table.insert(selectedChanges,change)
        end
    end
    -- Apply item edits first, then exceptions, independent of display order.
    for _, kind in ipairs({"items", "exception"}) do
        for _, change in ipairs(selectedChanges) do
            if change.kind == kind then
                local member = RaidResService.FindParticipant(attendance, change.name)
                if kind == "items" then
                    AssignItems(member, change.itemIds, change.sourceName, change.optOut)
                    -- Reassigning a previously unmatched import must not leave
                    -- a second copy under its source name after reimport.
                    if change.sourceName and NormalizeName(change.sourceName) ~= NormalizeName(member.name) then
                        for _,field in ipairs(participantFields) do
                            for _, other in ipairs(attendance[field] or {}) do
                                if other ~= member and NormalizeName(other.srSourceName) == NormalizeName(change.sourceName) then
                                    AssignItems(other, {}); RecordChange(attendance, other, "items")
                                end
                            end
                        end
                        for position = table.getn(importInfo.unmatchedReservations or {}), 1, -1 do
                            if NormalizeName(importInfo.unmatchedReservations[position].name) == NormalizeName(change.sourceName) then
                                table.remove(importInfo.unmatchedReservations,position)
                            end
                        end
                        importInfo.unmatchedNames = {}
                        for _, reservation in ipairs(importInfo.unmatchedReservations or {}) do table.insert(importInfo.unmatchedNames,reservation.name) end
                        table.sort(importInfo.unmatchedNames)
                    end
                else
                    if change.allowed and member.srOptOut then return false,"No Soft Reserve cannot also be a loot-right exception." end
                    member.srException = change.allowed == true and true or nil
                end
                RecordChange(attendance, member, kind)
            end
        end
    end
    importInfo.customReview = nil; UpdateMissing(attendance); SyncMutation(attendance)
    return true
end

function RaidResService.Import(encoded, attendance, srUrl)
    if type(attendance) ~= "table" or type(attendance.members) ~= "table" then return nil, "Scan the raid roster before importing Soft Reserves." end
    local imported, importError = ReadImport(encoded)
    if not imported then return nil, importError end
    if srUrl ~= nil and type(srUrl) ~= "string" then return nil, "The SR URL must be text." end
    local cleanUrl = string.gsub(string.gsub(srUrl or "", "^%s+", ""), "%s+$", "")
    local reservations = imported.reservations
    local byName = {}
    local reservationIndex
    for reservationIndex = 1, table.getn(reservations) do
        local reservation = reservations[reservationIndex]
        -- Existing exports can repeat names or item IDs. Last normalized name
        -- wins; repeated item IDs retain their reservation multiplicity.
        byName[NormalizeName(reservation.name)] = reservation
    end

    -- Prepare every member result and metadata before replacing any live SR.
    -- Parser/schema failures, including a bad later row, leave history untouched.
    local matched, missingNames, updates, included = 0, {}, {}, {}
    local memberIndex
    for _,field in ipairs(participantFields) do
      for memberIndex = 1, table.getn(attendance[field] or {}) do
        local member = attendance[field][memberIndex]
        if type(member) ~= "table" or type(member.name) ~= "string" or member.name == "" or included[NormalizeName(member.name)] then
            return nil, "The raid roster contains an invalid member. Refresh it before importing Soft Reserves."
        end
        included[NormalizeName(member.name)]=true
        local reservation = byName[NormalizeName(member.name)]
        local update = { member = member, sr = "" }
        if reservation then
            if table.getn(reservation.itemIds) > 0 then
                update.sr = table.concat(reservation.itemIds, ", ")
                update.itemIds = reservation.itemIds
                update.sourceName = reservation.name
                matched = matched + 1
            else update.optOut = true end
            byName[NormalizeName(member.name)] = nil
        else
            missingNames[table.getn(missingNames) + 1] = member.name
        end
        table.insert(updates, update)
      end
    end
    local unmatchedNames, unmatchedReservations, unmatched = {}, {}, 0
    for _, reservation in pairs(byName) do
        unmatched = unmatched + 1
        unmatchedNames[unmatched] = reservation.name
        unmatchedReservations[unmatched] = reservation
    end
    table.sort(unmatchedNames)
    table.sort(unmatchedReservations, function(a, b) return string.lower(a.name or "") < string.lower(b.name or "") end)
    table.sort(missingNames)
    local importInfo = {
        id = imported.id or ((attendance.raidName or "raid") .. "-" .. time()),
        origin = imported.origin,
        url = cleanUrl,
        rollForExport = encoded,
        importedAt = time(),
        unmatchedNames = unmatchedNames,
        unmatchedReservations = unmatchedReservations,
        missingNames = missingNames,
        customReview = RaidResService.GetCustomChanges(attendance),
    }
    -- A dismissed review stays durable until explicitly resolved or reimported.
    if table.getn(importInfo.customReview) == 0 and attendance.softReserveImport then
        importInfo.customReview = attendance.softReserveImport.customReview
    end
    for memberIndex = 1, table.getn(updates) do
        local update = updates[memberIndex]
        update.member.sr, update.member.srItemIds, update.member.srSourceName = update.sr, update.itemIds, update.sourceName
        update.member.srException = nil
        update.member.srOptOut = update.optOut
    end
    attendance.srCustomChanges = nil
    attendance.softReserveImport = importInfo
    SyncMutation(attendance)
    return { matched = matched, total = table.getn(reservations), unmatched = unmatched, missing = table.getn(missingNames) }
end

function RaidResService.ApplyAssignments(attendance, assignments)
    local importInfo = attendance and attendance.softReserveImport
    local members = attendance and attendance.members
    local reservations = importInfo and importInfo.unmatchedReservations
    if type(members) ~= "table" or type(reservations) ~= "table" or type(assignments) ~= "table" then return false end

    local membersByName, reservationsByName = {}, {}
    local index
    for _, field in ipairs(participantFields) do
        for _, member in ipairs(attendance[field] or {}) do
            membersByName[NormalizeName(member.name)] = member
        end
    end
    for _, reservation in ipairs(reservations) do
        if RaidResService.IsUnassignedImportRow(importInfo, reservation) then
            reservationsByName[NormalizeName(reservation.name)] = reservation
        end
    end

    -- false is an explicit no-reserve choice, never an item or an import name.
    for memberName,choice in pairs(assignments) do
        if choice == false and not membersByName[NormalizeName(memberName)] then
            return false,"This player is no longer in the session roster. Reopen Fix SR."
        end
    end

    local assignedReservations = {}
    local memberName, reservationName
    for memberName, reservationName in pairs(assignments) do
        local member = membersByName[NormalizeName(memberName)]
        local reservation = type(reservationName)=="string" and reservationsByName[NormalizeName(reservationName)] or nil
        local source = reservation and NormalizeName(reservation.name)
        if member and (reservationName == false or source and not assignedReservations[source]) then
            local items = reservation and reservation.itemIds or {}
            local optOut = table.getn(items) == 0
            local hadException = optOut and (member.srException or attendance.srCustomChanges and attendance.srCustomChanges["exception:"..NormalizeName(member.name)])
            AssignItems(member, items, reservation and reservation.name, optOut)
            RecordChange(attendance, member, "items")
            if hadException then RecordChange(attendance, member, "exception") end
            if source then assignedReservations[source] = true end
        end
    end

    local remainingReservations, remainingNames, remainingCount = {}, {}, 0
    for index = 1, table.getn(reservations) do
        if not assignedReservations[NormalizeName(reservations[index].name)] then
            remainingCount = remainingCount + 1
            remainingReservations[remainingCount] = reservations[index]
            remainingNames[remainingCount] = reservations[index].name
        end
    end
    importInfo.unmatchedReservations = remainingReservations
    importInfo.unmatchedNames = remainingNames
    UpdateMissing(attendance)
    SyncMutation(attendance)
    return true
end

function RaidResService.ClearUnmatched(attendance)
    local importInfo = attendance and attendance.softReserveImport
    if not importInfo then return false end
    importInfo.unmatchedNames = {}
    importInfo.unmatchedReservations = {}
    SyncMutation(attendance)
    return true
end

function RaidResService.RemoveMemberReservation(attendance, memberName)
    local members = attendance and attendance.members
    local importInfo = attendance and attendance.softReserveImport
    if type(members) ~= "table" or not importInfo then return false end
    local member=RaidResService.FindParticipant(attendance,memberName)
    if not member or not member.srItemIds or table.getn(member.srItemIds) == 0 then return false end
    local releasedItemIds = member.srItemIds
    local releasedName = member.srSourceName or member.name
    member.sr = ""; member.srItemIds = nil; member.srSourceName = nil
    RecordChange(attendance, member, "items")
    if not HasLocalReserveMetadata(importInfo) then
        local unmatchedReservations = importInfo.unmatchedReservations or {}
        local unmatchedNames = importInfo.unmatchedNames or {}
        local reservationExists = false
        local releasedKey = NormalizeName(releasedName)
        for _, reservation in ipairs(unmatchedReservations) do
            if NormalizeName(reservation.name) == releasedKey then
                reservation.manualOnly = true
                reservationExists = true
                break
            end
        end
        if not reservationExists then
            -- A released import remains available for an explicit reassignment.
            table.insert(unmatchedReservations, { name = releasedName, itemIds = CopyIds(releasedItemIds), manualOnly = true })
            table.insert(unmatchedNames, releasedName)
            table.sort(unmatchedReservations, function(a, b) return string.lower(a.name or "") < string.lower(b.name or "") end)
            table.sort(unmatchedNames)
        end
        importInfo.unmatchedReservations = unmatchedReservations
        importInfo.unmatchedNames = unmatchedNames
    end
    UpdateMissing(attendance)
    SyncMutation(attendance)
    return true
end

function RaidResService.ClearInvalidMemberReservations(attendance, rules)
    if not attendance or type(attendance.members) ~= "table" then return 0 end
    local raid = Raider.Services.Raid
    local contestedItems = raid.GetHighlyContestedItems(attendance)
    local cleared = 0
    for _, field in ipairs(participantFields) do
        for _, member in ipairs(attendance[field] or {}) do
            local invalidIds = raid.GetInvalidSoftReserveItemIds(member, rules, contestedItems)
            if table.getn(invalidIds) > 0 then
                local invalid = {}
                local invalidIndex
                for invalidIndex = 1, table.getn(invalidIds) do invalid[tostring(invalidIds[invalidIndex])] = true end
                local remaining = {}
                local itemIndex
                for itemIndex = 1, table.getn(member.srItemIds) do
                    local itemId = member.srItemIds[itemIndex]
                    if not invalid[tostring(itemId)] then remaining[table.getn(remaining) + 1] = itemId end
                end
                member.srItemIds = table.getn(remaining) > 0 and remaining or nil
                if table.getn(remaining) == 0 then member.srSourceName = nil end
                local labels = {}
                for itemIndex = 1, table.getn(remaining) do labels[itemIndex] = tostring(remaining[itemIndex]) end
                member.sr = table.concat(labels, ", ")
                RecordChange(attendance, member, "items")
                cleared = cleared + table.getn(invalidIds)
            end
        end
    end
    if cleared > 0 then
        if attendance.softReserveImport then UpdateMissing(attendance) end
        SyncMutation(attendance)
    end
    return cleared
end

function RaidResService.GetUrl(attendance)
    return attendance and attendance.softReserveImport and attendance.softReserveImport.url or ""
end

function RaidResService.GetRollForExport(attendance)
    return attendance and attendance.softReserveImport and attendance.softReserveImport.rollForExport or ""
end

-- Imported rows are replaced on successful edits. Keep the name index for as
-- long as a roster observation still shares the same unmatched array.
local reservationIndexes = setmetatable({}, {__mode="k"})
local function ReservationPositions(reservations)
    if not reservations then return nil end
    local count = table.getn(reservations)
    if count==0 then return nil end
    local cached = reservationIndexes[reservations]
    if cached and cached.count==count then return cached.positions end
    local positions = {}
    for index,reservation in ipairs(reservations) do
        local key = NormalizeName(reservation.name)
        if key~="" then
            if positions[key]~=nil then positions[key]=false
            else positions[key]=index end
        end
    end
    reservationIndexes[reservations]={count=count,positions=positions}
    return positions
end

local function PreviousMembers(attendance)
    local result = {}
    for _,field in ipairs(participantFields) do
        for _,member in ipairs(attendance[field] or {}) do
            local key = NormalizeName(member.name)
            if not result[key] then result[key]=member end
        end
    end
    return result
end

local function SameNames(left,right)
    if not right or table.getn(left)~=table.getn(right) then return false end
    for index,name in ipairs(left) do if name~=right[index] then return false end end
    return true
end

function RaidResService.Reconcile(previousAttendance, attendance)
    local previousImport = previousAttendance and previousAttendance.softReserveImport
    if not attendance or type(attendance.members) ~= "table" or not previousImport then return false end
    attendance.snapshotId = previousAttendance.snapshotId
    attendance.syncRaidId = previousAttendance.syncRaidId
    attendance.sessionStartedAt = previousAttendance.sessionStartedAt
    attendance.lastSavedAt = previousAttendance.lastSavedAt
    attendance._sessionDraft = previousAttendance._sessionDraft
    attendance.srCustomChanges = previousAttendance.srCustomChanges
    local reservations = previousImport.unmatchedReservations
    local positions = ReservationPositions(reservations)
    local activeMatches, previousMembers, matchedRows, matchedMembers
    for _,member in ipairs(attendance.members) do
        local key = NormalizeName(member.name)
        -- Physical captures already carry current and departed SR state.
        -- A bare roster, for example after restoring a saved snapshot, may
        -- still need to recover those fields from its predecessor.
        if member.sr==nil and not member.srItemIds and not member.srOptOut then
            previousMembers=previousMembers or PreviousMembers(previousAttendance)
            local previous=previousMembers[key]
            if previous then
                member.sr,member.srItemIds,member.srSourceName=previous.sr,previous.srItemIds,previous.srSourceName
                member.srException,member.srOptOut=previous.srException,previous.srOptOut
            end
        end
        if member.srOptOut then
            member.sr="";member.srItemIds=nil;member.srSourceName=nil;member.srException=nil
        elseif table.getn(member.srItemIds or {})==0 then
            member.sr = ""; member.srItemIds = nil; member.srSourceName = nil
        end
        if positions and positions[key] then
            -- Two roster names can normalize to the same spelling. A match
            -- is only safe if exactly one current character owns that key.
            activeMatches=activeMatches or {}
            if activeMatches[key]~=nil then activeMatches[key]=false
            else activeMatches[key]=member end
        end
        local exception = attendance.srCustomChanges and attendance.srCustomChanges["exception:"..key]
        if exception and not member.srOptOut then member.srException=exception.allowed==true and true or nil end
    end
    if activeMatches then
        for key,member in pairs(activeMatches) do
            local index = positions[key]
            local reservation = reservations[index]
            local manual = attendance.srCustomChanges and attendance.srCustomChanges["items:"..key]
            local hasItems=table.getn(reservation.itemIds or {})>0
            if member and reservation.manualOnly~=true and not manual and not member.srOptOut and not member.srItemIds
                and (hasItems or not member.srException) then
                matchedRows=matchedRows or {}
                matchedRows[index]=true
                AssignItems(member,reservation.itemIds or {},reservation.name,not hasItems)
                matchedMembers=matchedMembers or {}
                table.insert(matchedMembers,member)
            end
        end
    end
    attendance.softReserveImport=previousImport
    local missingNames=RaidResService.GetMissingNames(attendance)
    if matchedRows or not SameNames(missingNames,previousImport.missingNames) then
        local importInfo = {}
        for key,value in pairs(previousImport) do importInfo[key]=value end
        importInfo.missingNames=missingNames
        if matchedRows then
            local unmatchedNames, unmatchedReservations = {}, {}
            for index,reservation in ipairs(reservations) do
                if not matchedRows[index] then
                    table.insert(unmatchedNames,reservation.name)
                    table.insert(unmatchedReservations,reservation)
                end
            end
            table.sort(unmatchedNames)
            importInfo.unmatchedNames=unmatchedNames
            importInfo.unmatchedReservations=unmatchedReservations
        end
        attendance.softReserveImport=importInfo
    end
    return true,matchedMembers,matchedRows~=nil
end

function RaidResService.SetUrl(attendance, value)
    if not attendance then return false end
    local url = string.gsub(tostring(value or ""), "^%s+", ""); url = string.gsub(url, "%s+$", "")
    if url == "" then return false end
    if not attendance.softReserveImport then
        attendance.softReserveImport = {
            id = attendance.snapshotId or ((attendance.raidName or "raid") .. "-" .. time()), origin = "manual", importedAt = time(),
            unmatchedNames = {}, unmatchedReservations = {}, missingNames = {},
        }
    end
    attendance.softReserveImport.url = url
    SyncMutation(attendance)
    return true
end

-- Saved raids own their durable loot records. Runtime award queues, lookup
-- indexes and UI objects stay with their controllers and are never copied.
local lootScalarFields = { "recordId", "sourceRecordId", "syncRecordId", "auditFailure", "itemId", "name", "link", "icon", "count", "timestamp", "ordinaryReceipt", "splitReceipt", "awardHistoryKey", "tradedFrom", "tradedTo" }
local memberScalarFields = { "name", "raidRank", "subgroup", "level", "class", "classFile", "zone", "online", "guildRank", "lootRank", "guildMember", "joinedAt", "leftAt", "sr", "srSourceName", "srException", "srOptOut" }
local function CopyLootRecords(source)
    local records, index, fieldIndex = {}, nil, nil
    for index = 1, table.getn(source or {}) do
        local original, record = source[index], {}
        for fieldIndex = 1, table.getn(lootScalarFields) do
            local key = lootScalarFields[fieldIndex]
            local value = original[key]
            if type(value) == "string" or type(value) == "number" or type(value) == "boolean" then record[key] = value end
        end
        record.timestamp=tonumber(original.timestamp or original.time)
        if original.rollHistory and table.getn(original.rollHistory) > 0 then
            record.rollHistory = {}
            local historyIndex
            for historyIndex = 1, table.getn(original.rollHistory) do
                if type(original.rollHistory[historyIndex]) == "string" then table.insert(record.rollHistory, original.rollHistory[historyIndex]) end
            end
        end
        table.insert(records, record)
    end
    return records
end

local function CopyConsumedReserves(source)
    if type(source) ~= "table" then return nil end
    local consumed, itemId, usedAt = {}, nil, nil
    for itemId, usedAt in pairs(source) do
        if (tonumber(itemId) or (type(itemId) == "string" and string.find(itemId, "^name:"))) and type(usedAt) == "number" then consumed[itemId] = usedAt end
    end
    if next(consumed) == nil then return nil end
    return consumed
end

local function CopySavedMember(member, snapshot)
    local savedMember, fieldIndex = {}, nil
    for fieldIndex = 1, table.getn(memberScalarFields) do
        local key = memberScalarFields[fieldIndex]
        local value = member[key]
        if type(value) == "string" or type(value) == "number" or type(value) == "boolean" then savedMember[key] = value end
    end
    if member.srItemIds and table.getn(member.srItemIds) > 0 then
        savedMember.srItemIds = {}
        local itemIndex
        for itemIndex = 1, table.getn(member.srItemIds) do table.insert(savedMember.srItemIds, member.srItemIds[itemIndex]) end
    end
    if member.loot and table.getn(member.loot) > 0 then
        savedMember.loot = CopyLootRecords(member.loot)
        local lootIndex
        for lootIndex = 1, table.getn(savedMember.loot) do
            snapshot.nextLootRecordId = math.max(snapshot.nextLootRecordId, tonumber(savedMember.loot[lootIndex].recordId) or 0)
        end
    end
    savedMember.reyCoinUsedAt = tonumber(member.reyCoinUsedAt)
    savedMember.reyCoinItemLink = type(member.reyCoinItemLink) == "string" and member.reyCoinItemLink or nil
    savedMember.srConsumedAt = CopyConsumedReserves(member.srConsumedAt)
    return savedMember
end

local function CopySaveOptions(options)
    if type(options) ~= "table" then return nil end
    return { saveRaidStatistics = options.saveRaidStatistics == true,
        saveAttendance = options.saveAttendance == true, saveCSR = options.saveCSR == true }
end

function RaidResService.GetSnapshotTimes(snapshot)
    local createdAt = tonumber(snapshot.createdAt or snapshot.startedAt or snapshot.savedAt or snapshot.updatedAt)
    local modifiedAt = tonumber(snapshot.modifiedAt or snapshot.savedAt or snapshot.updatedAt) or createdAt
    local startedAt = tonumber(snapshot.sessionStartedAt or snapshot.startedAt or snapshot.createdAt)
    local endedAt = tonumber(snapshot.endedAt)
    local duration = startedAt and endedAt and endedAt >= startedAt and endedAt - startedAt or nil
    return createdAt, modifiedAt, duration
end

local raidAbbreviations={["Molten Core"]="MC",["Blackwing Lair"]="BWL",["Zul'Gurub"]="ZG",["Zul Gurub"]="ZG",["Onyxia's Lair"]="Ony",["Karazhan10"]="K10",["Karazhan 10"]="K10",["Lower Karazhan Halls"]="K10"}
function RaidResService.ShortRaidName(name) return raidAbbreviations[name] or name or "Unknown" end
function RaidResService.FormatDuration(duration)
    duration = tonumber(duration)
    if not duration then return "Unknown" end
    duration = math.max(0, math.floor(duration))
    return string.format("%02d:%02d:%02d", math.floor(duration / 3600), math.floor(math.mod(duration,3600) / 60), math.mod(duration,60))
end

function RaidResService.FormatRaidEndTime(endedAt)
    return endedAt and date("%d.%m.%Y %H:%M:%S", endedAt) or ""
end

function RaidResService.ParseRaidEndTime(value)
    if type(value) ~= "string" then return nil,"Enter the raid end time as DD.MM.YYYY HH:MM:SS." end
    local _,_,day,month,year,hour,minute,second = string.find(value,"^(%d%d)%.(%d%d)%.(%d%d%d%d) (%d%d):(%d%d):(%d%d)$")
    if not day then return nil,"Enter the raid end time as DD.MM.YYYY HH:MM:SS." end
    day,month,year,hour,minute,second = tonumber(day),tonumber(month),tonumber(year),tonumber(hour),tonumber(minute),tonumber(second)
    if month<1 or month>12 or day<1 or day>31 or hour>23 or minute>59 or second>59 then return nil,"The raid end time is not a valid date." end
    local ok,stamp = pcall(time,{year=year,month=month,day=day,hour=hour,min=minute,sec=second})
    if not ok or not stamp or date("%d.%m.%Y %H:%M:%S",stamp) ~= value then return nil,"The raid end time is not a valid date." end
    return stamp
end

function RaidResService.BuildSnapshot(attendance)
    if not attendance or type(attendance.members) ~= "table" then return nil end
    local importInfo = EnsureSnapshotImport(attendance)
    if not importInfo.id and not attendance.snapshotId then return nil end
    local snapshot = { version = 4, id = attendance.snapshotId or importInfo.id, raidResId = importInfo.id, srUrl = importInfo.url, rollForExport = importInfo.rollForExport, raidName = attendance.raidName, source = importInfo.origin or "raidres", startedAt = attendance.sessionStartedAt or attendance.scannedAt, savedAt = attendance.lastSavedAt, updatedAt = time(), assignedCount = 0, unmatched = {}, missingNames = {}, members = {}, nextLootRecordId = tonumber(attendance.nextLootRecordId) or 0 }
    snapshot.lootRules = Raider.Database.CopyLootRules(Raider.Database.EnsureRaidLootRules(attendance))
    snapshot.csrPolicy = assert(Raider.Services.CSR.CopyPolicy(attendance.csrPolicy))
    snapshot.syncRaidId = attendance.syncRaidId
    snapshot.saveOptions = CopySaveOptions(attendance.saveOptions)
    snapshot.srCustomChanges = CopyChanges(attendance.srCustomChanges)
    snapshot.srCustomReview = CopyChanges(importInfo.customReview)
    snapshot.createdAt = attendance.createdAt or attendance.sessionStartedAt or attendance.scannedAt
    snapshot.modifiedAt = attendance.modifiedAt or attendance.lastSavedAt or snapshot.updatedAt
    snapshot.endedAt, snapshot.displayName = attendance.endedAt, attendance.displayName
    local _,_,duration = RaidResService.GetSnapshotTimes(attendance)
    snapshot.duration = duration
    local index, itemIndex, savedNames = nil, nil, {}
    for index = 1, table.getn(attendance.members or {}) do
        local member = attendance.members[index]
        local key=string.lower(member.name or "")
        if key~="" and not savedNames[key] then
            local savedMember = CopySavedMember(member, snapshot)
            if savedMember.srItemIds then snapshot.assignedCount = snapshot.assignedCount + 1 end
            savedNames[key] = true
            table.insert(snapshot.members, savedMember)
        end
    end
    for index = 1, table.getn(attendance.departedMembers or {}) do
        local member = attendance.departedMembers[index]
        local key = string.lower(member.name or "")
        if key ~= "" and not savedNames[key] then
            snapshot.departedMembers = snapshot.departedMembers or {}
            table.insert(snapshot.departedMembers, CopySavedMember(member, snapshot))
            savedNames[key] = true
        end
    end
    for index = 1, table.getn(importInfo.unmatchedReservations or {}) do
        local reservation = importInfo.unmatchedReservations[index]; local itemIds = {}
        for itemIndex = 1, table.getn(reservation.itemIds or {}) do itemIds[itemIndex] = reservation.itemIds[itemIndex] end
        table.insert(snapshot.unmatched, { name = reservation.name, itemIds = itemIds, manualOnly = reservation.manualOnly == true and true or nil })
    end
    for index = 1, table.getn(importInfo.missingNames or {}) do snapshot.missingNames[index] = importInfo.missingNames[index] end
    return snapshot
end

-- Snapshot restoration shares the runtime's explicit work budget. No member or
-- loot array is copied as one step, including roll history and reserve usage.
function RaidResService.BeginRestoreSnapshot(snapshot,prepareOnly)
    if not snapshot or not snapshot.id then return nil,"Saved snapshot is not available." end
    local hasLoot=(tonumber(snapshot.version) or 0)>=4
    local createdAt,modifiedAt,duration=RaidResService.GetSnapshotTimes(snapshot)
    local attendance={addonVersion=Raider.version,scannedAt=snapshot.updatedAt,scannedAtText=snapshot.updatedAt and date("%Y-%m-%d %H:%M:%S",snapshot.updatedAt) or "",
        sessionStartedAt=snapshot.startedAt or snapshot.createdAt or snapshot.updatedAt,lastSavedAt=snapshot.savedAt or snapshot.updatedAt,
        raidName=snapshot.raidName,snapshotId=snapshot.id,updatedBy=UnitName("player"),members={},nextLootRecordId=hasLoot and (tonumber(snapshot.nextLootRecordId) or 0) or 0,
        csrPolicy=assert(Raider.Services.CSR.CopyPolicy(snapshot.csrPolicy)),saveOptions=CopySaveOptions(snapshot.saveOptions),createdAt=createdAt,modifiedAt=modifiedAt,duration=duration,
        endedAt=snapshot.endedAt,displayName=snapshot.displayName,syncRaidId=snapshot.syncRaidId,_loadedSnapshotId=snapshot.id,_sessionDraft=true,
        softReserveImport={id=snapshot.raidResId or snapshot.id,origin=snapshot.source,url=snapshot.srUrl or "",rollForExport=snapshot.rollForExport or "",importedAt=snapshot.updatedAt,
            unmatchedNames={},unmatchedReservations={},missingNames={}}}
    local job={phase="members",collection=1,index=1,names={},result=attendance,used=0,copies={}}
    local function CopyLater(value,target,key)
        if type(value)~="table" then target[key]=value;return end
        local copy={};target[key]=copy;table.insert(job.copies,{source=value,target=copy})
    end
    CopyLater(snapshot.lootRules or Raider.Database.GetDefaultLootRules(),attendance,"lootRules")
    local function CopyUnit()
        local frame=job.copies[table.getn(job.copies)];if not frame then return false end
        local key,value=next(frame.source,frame.cursor);frame.cursor=key
        if not key then table.remove(job.copies)
        elseif type(value)=="table" then CopyLater(value,frame.target,key) else frame.target[key]=value end
        return true
    end
    local function MemberDone()
        local member=job.member
        if not next(member.srConsumedAt or {}) then member.srConsumedAt=nil end
        if job.collection==1 then table.insert(attendance.members,member)
        else attendance.departedMembers=attendance.departedMembers or {};table.insert(attendance.departedMembers,member) end
        job.member=nil;job.source=nil;job.index=job.index+1;job.phase="members"
    end
    local function Unit()
        if CopyUnit() then return end
        if job.phase=="members" then
            local source;if job.collection==1 then source=(snapshot.members or {})[job.index] else source=(snapshot.departedMembers or {})[job.index] end
            if not source then
                if job.collection==1 and table.getn(snapshot.members or {})==0 and table.getn(snapshot.departedMembers or {})==0 then
                    job.index=1;job.phase="legacy-reserves"
                elseif job.collection==1 and hasLoot then job.collection=2;job.index=1
                else job.index=1;job.phase="unmatched" end
                return
            end
            local key=string.lower(source.name or "")
            if key=="" or job.names[key] then job.index=job.index+1;return end
            job.names[key]=true;job.source=source;job.member={loot={}};job.itemIndex=1
            if hasLoot then
                for _,field in ipairs(memberScalarFields) do local value=source[field];if type(value)=="string" or type(value)=="number" or type(value)=="boolean" then job.member[field]=value end end
                job.member.reyCoinUsedAt=tonumber(source.reyCoinUsedAt);job.member.reyCoinItemLink=type(source.reyCoinItemLink)=="string" and source.reyCoinItemLink or nil
            else for field,value in pairs(source) do if field~="srItemIds" and field~="loot" and field~="srConsumedAt" and field~="reyCoinUsedAt" and field~="reyCoinItemLink" then job.member[field]=value end end end
            if source.srItemIds and (job.collection==1 or table.getn(source.srItemIds)>0) then job.member.srItemIds={} end
            job.phase="reserves"
        elseif job.phase=="reserves" then
            local item=(job.source.srItemIds or {})[job.itemIndex]
            if item then table.insert(job.member.srItemIds,item);job.itemIndex=job.itemIndex+1
            else job.itemIndex=1;job.phase=hasLoot and "loot" or "member-done" end
        elseif job.phase=="loot" then
            local source=(job.source.loot or {})[job.itemIndex]
            if not source then job.cursor=nil;job.member.srConsumedAt={};job.phase="consumed";return end
            local record={};for _,field in ipairs(lootScalarFields) do local value=source[field];if type(value)=="string" or type(value)=="number" or type(value)=="boolean" then record[field]=value end end
            record.timestamp=tonumber(source.timestamp or source.time);table.insert(job.member.loot,record)
            attendance.nextLootRecordId=math.max(attendance.nextLootRecordId,tonumber(record.recordId) or 0)
            if source.rollHistory and table.getn(source.rollHistory)>0 then record.rollHistory={};job.rollSource=source.rollHistory;job.rollTarget=record.rollHistory;job.rollIndex=1;job.phase="roll-history"
            else job.itemIndex=job.itemIndex+1 end
        elseif job.phase=="roll-history" then
            local value=job.rollSource[job.rollIndex]
            if value~=nil then if type(value)=="string" then table.insert(job.rollTarget,value) end;job.rollIndex=job.rollIndex+1
            else job.itemIndex=job.itemIndex+1;job.phase="loot" end
        elseif job.phase=="consumed" then
            local key,value=next(job.source.srConsumedAt or {},job.cursor);job.cursor=key
            if not key then job.phase="member-done"
            elseif (tonumber(key) or type(key)=="string" and string.find(key,"^name:")) and type(value)=="number" then job.member.srConsumedAt[key]=value end
        elseif job.phase=="member-done" then MemberDone()
        elseif job.phase=="legacy-reserves" then
            local reserve=(snapshot.softReserves or {})[job.index]
            if not reserve then job.index=1;job.phase="legacy-missing";return end
            local key=string.lower(reserve.name or "");job.index=job.index+1
            if key~="" and not job.names[key] then
                job.names[key]=true;local ids,labels={},{}
                for _,item in ipairs(reserve.itemIds or {}) do table.insert(ids,item);table.insert(labels,tostring(item)) end
                table.insert(attendance.members,{name=reserve.name,subgroup=0,level=0,class="",classFile="",zone="",online=false,guildRank="",srItemIds=ids,sr=table.concat(labels,", "),loot={}})
            end
        elseif job.phase=="legacy-missing" then
            local name=(snapshot.missingNames or {})[job.index];job.index=job.index+1
            if not name then job.index=1
                if hasLoot then job.collection=2;job.phase="members" else job.phase="unmatched" end;return
            end
            local key=string.lower(name);if key~="" and not job.names[key] then job.names[key]=true;table.insert(attendance.members,{name=name,subgroup=0,level=0,class="",classFile="",zone="",online=false,guildRank="",sr="",loot={}}) end
        elseif job.phase=="unmatched" then
            local source=(snapshot.unmatched or {})[job.index]
            if not source then job.index=1;job.phase="missing";return end
            local copy={name=source.name,itemIds={},manualOnly=source.manualOnly==true and true or nil}
            table.insert(attendance.softReserveImport.unmatchedNames,source.name);table.insert(attendance.softReserveImport.unmatchedReservations,copy)
            CopyLater(source.itemIds or {},copy,"itemIds");job.index=job.index+1
        elseif job.phase=="missing" then
            local name=(snapshot.missingNames or {})[job.index];job.index=job.index+1
            if name then table.insert(attendance.softReserveImport.missingNames,name)else job.changeIndex=1;job.cursor=nil;job.phase="changes" end
        elseif job.phase=="changes" then
            local source;if job.changeIndex==1 then source=snapshot.srCustomChanges else source=snapshot.srCustomReview end
            local key,value=next(source or {},job.cursor);job.cursor=key
            if key then
                local target
                if job.changeIndex==1 then attendance.srCustomChanges=attendance.srCustomChanges or {};target=attendance.srCustomChanges
                else attendance.softReserveImport.customReview=attendance.softReserveImport.customReview or {};target=attendance.softReserveImport.customReview end
                local change={name=value.name,kind=value.kind,allowed=value.allowed,sourceName=value.sourceName,optOut=value.optOut};target[key]=change
                CopyLater(value.itemIds,change,"itemIds")
            elseif job.changeIndex==1 then job.changeIndex=2;job.cursor=nil
            else
                if snapshot.srCustomChanges and not attendance.srCustomChanges then attendance.srCustomChanges={} end
                if snapshot.srCustomReview and not attendance.softReserveImport.customReview then attendance.softReserveImport.customReview={} end
                job.done=true
                if not prepareOnly then job.result=Raider.Database.StoreRaidAttendance(attendance) end
            end
        end
    end
    function job:Step(budget)
        local used=0;budget=math.max(1,math.floor(tonumber(budget) or 64))
        while not self.done and used<budget do Unit();used=used+1;self.used=self.used+1 end
        return self.done,self.done and self.result or nil,nil,used
    end
    return job
end
function RaidResService.RestoreSnapshot(snapshot,prepareOnly)
    local job=RaidResService.BeginRestoreSnapshot(snapshot,prepareOnly);if not job then return nil end
    local done,value
    repeat done,value=job:Step(1024) until done
    return value
end

function RaidResService.SyncHistory(attendance)
    -- Explicit calls retain the public copy-return contract, including draft
    -- and transient attendance. Only durable attendance is stored in history.
    local snapshot = RaidResService.BuildSnapshot(attendance)
    if snapshot and not attendance._transient and not attendance._sessionDraft then Raider.Database.StoreSoftReserveSnapshot(snapshot) end
    return snapshot
end

-- Stage only SR-owned state. Loot/roster observations retain their references;
-- a rejected journal operation must not leave half of an officer edit applied.
local function CopyReserveData(value)
    if type(value)~="table" then return value end
    local copy={}
    for key,item in pairs(value) do copy[key]=CopyReserveData(item) end
    return copy
end
local reserveFields={"sr","srItemIds","srSourceName","srException","srOptOut"}
local function AuditedReserveMutation(name,kind)
    local mutate=RaidResService[name]
    if name=="Import" then
        local import=mutate
        mutate=function(attendance,encoded,url) return import(encoded,attendance,url) end
    end
    local function Wrapped(attendance,a,b,c)
        local audit=Raider.Services.RaidAudit
        if not audit or not attendance or type(attendance.members)~="table" then return mutate(attendance,a,b,c) end
        if name=="ReapplyCustomChanges" and attendance.softReserveImport~=a then
            return false,"The import changed. Reopen the review for the current import."
        end
        local staged={}
        for key,value in pairs(attendance) do staged[key]=value end
        staged._auditStaged=true
        staged.softReserveImport=CopyReserveData(attendance.softReserveImport)
        staged.srCustomChanges=CopyReserveData(attendance.srCustomChanges)
        for _,field in ipairs(participantFields) do
            staged[field]={}
            for index,member in ipairs(attendance[field] or {}) do
                local copy={}
                for key,value in pairs(member) do copy[key]=value end
                copy.srItemIds=CopyReserveData(member.srItemIds)
                staged[field][index]=copy
            end
        end
        local first=a
        if name=="ReapplyCustomChanges" then first=staged.softReserveImport end
        local result,reason=mutate(staged,first,b,c)
        if result==false or result==nil or result==0 then return result,reason end
        local changed,changedMembers=0,{}
        for _,field in ipairs(participantFields) do
            for index,member in ipairs(staged[field]) do
                if not Raider.Services.RaidJournal.Equal(audit.SRValue(member,staged),audit.SRValue(attendance[field][index],attendance)) then
                    changed=changed+1;changedMembers[changed]=member
                end
            end
        end
        local oldSource=attendance.softReserveImport or {}
        local newSource=staged.softReserveImport or {}
        local sourceChanged=not Raider.Services.RaidJournal.Equal(audit.ImportValue(oldSource),audit.ImportValue(newSource))
        if changed>0 or sourceChanged then
            local subject=type(a)=="string" and (name=="SetMemberReservations" or name=="SetMemberException" or name=="RemoveMemberReservation") and a or nil
            local ok,failure=audit.Reserves(staged,kind,changedMembers,{subject=subject,count=changed},sourceChanged and newSource or nil)
            if not ok then return false,failure end
        end
        attendance.syncRaidId=staged.syncRaidId
        for _,collection in ipairs(participantFields) do
            for index,member in ipairs(attendance[collection] or {}) do
                for _,field in ipairs(reserveFields) do member[field]=staged[collection][index][field] end
            end
        end
        if attendance.softReserveImport and staged.softReserveImport then
            for key in pairs(attendance.softReserveImport) do attendance.softReserveImport[key]=nil end
            for key,value in pairs(staged.softReserveImport) do attendance.softReserveImport[key]=value end
        else attendance.softReserveImport=staged.softReserveImport end
        attendance.srCustomChanges=staged.srCustomChanges
        SyncMutation(attendance)
        return result,reason
    end
    if name=="Import" then
        RaidResService[name]=function(encoded,attendance,url) return Wrapped(attendance,encoded,url) end
    else RaidResService[name]=Wrapped end
end
AuditedReserveMutation("SetMemberReservations","sr.edit")
AuditedReserveMutation("SetMemberException","sr.edit")
AuditedReserveMutation("AllowInvalidMemberReservations","sr.edit")
AuditedReserveMutation("ReapplyCustomChanges","sr.reapply")
AuditedReserveMutation("Import","sr.import")
AuditedReserveMutation("ApplyAssignments","sr.assign")
AuditedReserveMutation("ClearUnmatched","sr.clear")
AuditedReserveMutation("RemoveMemberReservation","sr.edit")
AuditedReserveMutation("ClearInvalidMemberReservations","sr.clear")
AuditedReserveMutation("SetUrl","sr.link")
