local Reference = {}
BootyRaider.Services.ItemReference = Reference

function Reference.NormalizeName(value) return BootyRaider.Services.CSR.NormalizeName(value) end
function Reference.Id(value) return BootyRaider.Services.CSR.Id(value) end

function Reference.LinkItemId(value)
    if type(value) ~= "string" then return end
    local _, _, id = string.find(value, "^|Hitem:(%d+)[:%d%-]*|h%[[^|%]%c]+%]|h$")
    if not id then
        _, _, id = string.find(value, "^|c%x%x%x%x%x%x%x%x|Hitem:(%d+)[:%d%-]*|h%[[^|%]%c]+%]|h|r$")
    end
    id = tonumber(id)
    if id and id > 0 and id <= 2147483647 then return id end
end

function Reference.Name(value)
    if type(value) == "string" then
        local _, _, name = string.find(value, "|h%[([^%]]+)%]|h")
        if name then return Reference.NormalizeName(name) end
        if not Reference.Id(value) then return Reference.NormalizeName(value) end
    end
    local id = Reference.Id(value)
    if id and type(GetItemInfo) == "function" then return Reference.NormalizeName(GetItemInfo(id)) end
end

function Reference.NameKey(value)
    local name = Reference.Name(value)
    return name and ("name:" .. string.lower(name)) or nil
end

function Reference.Key(value)
    return Reference.Id(value) or Reference.NameKey(value)
end

-- IDs take precedence when both sides have one. Names bridge an uncatalogued
-- manual reservation to the actual item link without fabricating an item ID.
function Reference.Matches(left, right)
    local leftId, rightId = Reference.Id(left), Reference.Id(right)
    if leftId and rightId then return leftId == rightId end
    local leftName, rightName = Reference.NameKey(left), Reference.NameKey(right)
    return leftName ~= nil and leftName == rightName
end
