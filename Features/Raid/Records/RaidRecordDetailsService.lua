local Details = {}
BootyRaider.Services.RaidRecordDetails = Details

local captions = {
    sr="SR", csr="CSR", srConsumedAt="SR consumed at", reyCoin="Reycoin", reycoin="Reycoin",
    reyCoinItemLink="Reycoin item", reyCoinUsedAt="Reycoin used at",
    highlyContested="Highly Contested Item", highlyContestedItems="Highly Contested Items",
    srException="SR loot rights exception", srSourceName="SR source name", srOptOut="SR opt-out",
    id="ID", itemId="Item ID", raidId="Raid ID", srUrl="SR URL",
}

function Details.Caption(key, overrides)
    if overrides and overrides[key] then return overrides[key] end
    if captions[key] then return captions[key] end
    local caption=string.gsub(tostring(key),"(%u)(%u%l)","%1 %2")
    caption=string.gsub(caption,"(%l)(%u)","%1 %2")
    return string.upper(string.sub(caption,1,1))..string.sub(caption,2)
end

local timestamps = {
    timestamp=true, startedAt=true, savedAt=true, endedAt=true, joinedAt=true, leftAt=true,
    createdAt=true, updatedAt=true, importedAt=true, srConsumedAt=true, reyCoinUsedAt=true,
}

function Details.Time(value,key)
    if not timestamps[key] then return nil end
    local stamp=tonumber(value)
    if stamp and stamp>0 then
        local ok,result=pcall(date,"%Y-%m-%d %H:%M:%S",stamp)
        if ok and result then return result end
    end
    return "Unknown time"
end
