local Connections = {}
BootyRaider.Services.RaidSyncConnections = Connections

local historyLimit, trafficLifetime = 128, 4
local activityLabels = {
    checking="Checking", queued="Queued", sending="Sending", receiving="Receiving",
    applying="Applying", transferring="Syncing", retrying="Retrying", waiting="Waiting", paused="Paused",
}

function Connections.Version(value)
    if type(value) == "string" and string.len(value) <= 48
        and string.find(value, "^%d+%.%d+%.%d+[%w%.%+%-]*$") then return value end
end

local function Key(scope, name) return scope .. "\031" .. string.lower(name) end

function Connections.Track(store, now, clock, changed)
    local tracker, traffic = {}, {}

    function tracker.Remember(scope, name, payload)
        if not scope then return end
        local history = store.raidSyncConnections
        if type(history) ~= "table" then history = {}; store.raidSyncConnections = history end
        local key = Key(scope, name)
        local entry = history[key]
        if type(entry) ~= "table" then
            local count, oldest = 0, nil
            for other, record in pairs(history) do
                if type(record) ~= "table" then history[other] = nil
                else
                    count = count + 1
                    if not oldest or (tonumber(record.seen) or 0) < (tonumber(history[oldest].seen) or 0) then oldest = other end
                end
            end
            if count >= historyLimit then history[oldest] = nil end
            entry = {scope=scope, name=name}
            history[key] = entry
        end
        entry.name, entry.seen = name, clock()
        if payload then
            entry.raider = Connections.Version(payload.raiderVersion) or entry.raider
            entry.lib = Connections.Version(payload.libVersion) or entry.lib
        end
    end

    function tracker.Observe(sender, recipient, id, total)
        local stamp = now()
        local transfers = traffic[sender]
        if not transfers then transfers = {}; traffic[sender] = transfers end
        local entry = transfers[recipient]
        local different = not entry or entry.expires <= stamp
        if not entry then entry = {}; transfers[recipient] = entry end
        entry.id, entry.total, entry.expires = id, total, stamp + trafficLifetime
        if different and changed then changed() end
    end

    function tracker.Acknowledge(sender, recipient, id, count)
        local transfers = traffic[sender]
        local entry = transfers and transfers[recipient]
        if entry and entry.id == id and entry.total == count then
            transfers[recipient] = nil
            if not next(transfers) then traffic[sender] = nil end
            if changed then changed() end
        end
    end

    function tracker.Forget(name)
        traffic[name] = nil
        for sender, transfers in pairs(traffic) do
            transfers[name] = nil
            if not next(transfers) then traffic[sender] = nil end
        end
    end

    function tracker.Traffic() return traffic, now() end
    function tracker.Reset() traffic = {} end
    return tracker
end

function Connections.List(store, scope, peers, presence, player, traffic, now)
    local rows, byName, expiry = {}, {}, nil
    if not scope then return rows end
    local function Add(name, record)
        local key = string.lower(name)
        local row = {name=name, raider=record and Connections.Version(record.raider), lib=record and Connections.Version(record.lib)}
        local online = presence and presence(name)
        row.offline = online == false
        row.status = row.offline and "Offline" or "Not connected"
        byName[key] = row
        table.insert(rows, row)
        return row
    end
    local history = store.raidSyncConnections
    for _, record in pairs(type(history) == "table" and history or {}) do
        if type(record) == "table" and record.scope == scope and type(record.name) == "string"
            and string.len(record.name) <= 96 and not string.find(record.name, "[%c|~]")
            and not byName[string.lower(record.name)] then Add(record.name, record) end
    end
    for _, peer in ipairs(peers or {}) do
        local row = byName[string.lower(peer.name)] or Add(peer.name)
        if peer.available then
            row.offline, row.connected, row.status = false, true, "Connected"
            if peer.activity then
                local phase = peer.activity.phase
                if phase == "sending" then phase = "receiving"
                elseif phase == "receiving" then phase = "sending" end
                row.activity = activityLabels[phase]
                row.partner = row.activity and player or nil
                row.liveActivity = phase=="sending" or phase=="receiving" or phase=="applying" or phase=="transferring" or phase=="retrying"
            end
        elseif not row.offline then
            if peer.compatible == false then row.status = "Incompatible"
            elseif peer.syncState == "stopped" then row.status = "Sync off"
            elseif peer.status == "Connecting" then row.status = "Connecting" end
        end
    end
    local function AddActivity(row, partner, activity)
        if not row.partners then
            row.partners = {}
            if row.liveActivity and row.partner then row.partners[row.partner] = true end
        end
        if not row.liveActivity then row.activity = activity
        elseif row.activity ~= activity then row.activity = "Syncing" end
        row.liveActivity = true
        row.partners[partner] = true
    end
    for sender, transfers in pairs(traffic or {}) do
        local from = byName[string.lower(sender)]
        if from and from.connected then
            for recipient, entry in pairs(transfers) do
                local to = byName[string.lower(recipient)]
                if entry.expires > now and to and to.connected then
                    if not expiry or entry.expires < expiry then expiry = entry.expires end
                    AddActivity(from,to.name,"Sending")
                    AddActivity(to,from.name,"Receiving")
                end
            end
        end
    end
    for _, row in ipairs(rows) do
        if row.partners then
            local partners = {}
            for name in pairs(row.partners) do table.insert(partners,name) end
            table.sort(partners)
            row.partner = table.concat(partners,", ")
        end
    end
    table.sort(rows, function(a,b)
        if a.connected ~= b.connected then return a.connected == true end
        if a.offline ~= b.offline then return not a.offline end
        return string.lower(a.name) < string.lower(b.name)
    end)
    return rows, expiry
end
