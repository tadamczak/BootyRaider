local Raider = BootyRaider
local Turbo = { PREFIX = "BRTURBO2" }
Raider.Services.RaidSyncTurbo = Turbo

local rates = { [1] = 1536, [2] = 2048 }
local choiceDuration, linkTimeout, pulseInterval = 300, 12, 4
local maxRevision = 9007199254740991
local emptyPeers = {} -- Status reports and their shared empty list are read-only.

local function WireToken(value, maximum)
    return type(value) == "string" and string.len(value) > 0 and string.len(value) <= maximum
        and not string.find(value, "[%c|~]")
end

local function ValidRevision(value, minimum)
    return value and value >= minimum and value <= maxRevision and value == math.floor(value)
end

function Turbo.Create(options)
    local self = { mode = 0, sequence = 0, links = {} }
    local baseRate = options.baseRate or 1024
    local idleStatuses = {}
    local function BaseRate()
        return type(baseRate) == "function" and baseRate() or baseRate
    end
    local function Notify()
        if options.changed then options.changed() end
    end

    local function SetLinkMode(link, mode, now)
        self.sequence = self.sequence + 1
        link.localMode, link.localRevision = mode, self.sequence
        link.activeMode, link.retries = nil, 0
        link.reason, link.quiet = nil, nil
        link.waitUntil = mode > 0 and now + linkTimeout or nil
        link.sendAt, link.revokeUntil = now, nil
    end

    local function NewLink(name, peer, session, mode, now)
        local link = { name = name, session = peer.session, ownSession = session, remoteSeen = 0 }
        SetLinkMode(link, mode, now)
        self.links[name] = link
        return link
    end

    local function UsableLink(link, peer, session)
        return peer and peer.session == link.session and link.ownSession == session and options.eligible(peer)
    end

    local function IsOffered(mode, now)
        return mode > 0 and self.expiresAt and now < self.expiresAt
    end

    local function ConfirmedMode(link, now)
        if not link.quiet and IsOffered(link.localMode, now) and link.remoteMode and link.remoteMode > 0
            and link.remoteSeen == link.localRevision and link.sentRevision == link.localRevision
            and link.sentSeen == link.remoteRevision and link.receivedAt and now < link.receivedAt + linkTimeout then
            return math.min(link.localMode, link.remoteMode)
        end
    end

    local function RefreshLinkMode(link, now)
        local mode = ConfirmedMode(link, now)
        if mode then link.waitUntil = nil end
        if mode == link.activeMode then return false end
        link.activeMode = mode
        return true
    end

    local function RevokeLink(link, now, reason)
        local hadResponse = link.remoteRevision ~= nil
        SetLinkMode(link, 0, now)
        link.blocked = true
        link.reason = reason
        -- An old addon or a peer that never replied has nothing to revoke.
        if hadResponse then link.revokeUntil = now + linkTimeout else link.sendAt = nil end
    end

    function self:SetMode(mode)
        if mode ~= 0 and not rates[mode] then return false, "invalid-turbo-mode" end
        if mode == 0 and self.mode == 0 then return true end
        local now, session, peers = options.now(), options.session(), options.peers()
        self.mode = mode
        self.expiresAt = mode > 0 and now + choiceDuration or nil
        for name, link in pairs(self.links) do
            if not UsableLink(link, peers[name], session) then
                self.links[name] = nil
            elseif mode == 0 then
                if link.localMode > 0 then RevokeLink(link, now) end
            else
                SetLinkMode(link, mode, now)
                link.blocked = nil
            end
        end
        if mode > 0 then
            for name, peer in pairs(peers) do
                if not self.links[name] and options.eligible(peer) then NewLink(name, peer, session, mode, now) end
            end
        end
        Notify()
        return true
    end

    function self:Tick(now)
        now = now or options.now()
        if self.expiresAt and now >= self.expiresAt then self:SetMode(0) end
        if self.mode == 0 and not next(self.links) then return end
        local session, peers = options.session(), options.peers()
        local changed = false
        for name, link in pairs(self.links) do
            local peer = peers[name]
            if link.ownSession ~= session or peer and peer.session ~= link.session or not peer and self.mode == 0 then
                self.links[name] = nil
                changed = changed or link.localMode > 0
            elseif not peer or not options.eligible(peer) then
                if link.localMode > 0 then RevokeLink(link, now, "connection"); changed = true end
                link.revokeUntil, link.sendAt = nil, nil
            elseif link.activeMode and now >= link.receivedAt + linkTimeout then
                RevokeLink(link, now, "expired")
                changed = true
            elseif link.waitUntil and now >= link.waitUntil then
                -- A first offer can run out of retries before a compatible
                -- officer makes their choice. Stop probing without withdrawing
                -- the user's still-valid choice or giving this link a grant.
                link.waitUntil, link.sendAt, link.quiet, link.reason = nil, nil, true, "no-reply"
                changed = true
            elseif link.revokeUntil and now >= link.revokeUntil then
                link.revokeUntil, link.sendAt = nil, nil
            end
        end
        if self.mode > 0 then
            for name, peer in pairs(peers) do
                if not self.links[name] and options.eligible(peer) then
                    NewLink(name, peer, session, self.mode, now)
                    changed = true
                end
            end
        end
        if changed then Notify() end
    end

    function self:Receive(text, sender)
        if type(text) ~= "string" or string.len(text) > 240 then return false, "invalid-turbo-packet" end
        local _, _, target, fromSession, toSession, revision, mode, seen = string.find(text,
            "^P~([^~]+)~([^~]+)~([^~]+)~(%d+)~([012])~(%d+)$")
        if not target then return false, "invalid-turbo-packet" end
        local session = options.session()
        if target ~= options.actor() or toSession ~= session then return false, "other-turbo-session" end
        if not WireToken(target, 96) or not WireToken(toSession, 32) or not WireToken(fromSession, 32) then
            return false, "invalid-turbo-packet"
        end
        local peer = options.peers()[sender]
        if not peer or peer.session ~= fromSession or not options.eligible(peer) then return false, "unknown-turbo-peer" end
        revision, mode, seen = tonumber(revision), tonumber(mode), tonumber(seen)
        if not ValidRevision(revision, 1) or not ValidRevision(seen, 0) then return false, "invalid-turbo-revision" end
        local now = options.now()
        self:Tick(now)
        local link = self.links[sender]
        if not link then
            if seen ~= 0 and seen > self.sequence then return false, "unknown-turbo-revision" end
            if mode == 0 then return false, "idle-turbo-peer" end
            link = NewLink(sender, peer, session, 0, now)
        end
        if seen > link.localRevision or link.remoteRevision and revision < link.remoteRevision then return false, "stale-turbo-packet" end
        local newChoice = revision ~= link.remoteRevision
        if not newChoice and link.remoteMode ~= mode then return false, "invalid-turbo-choice" end
        local resumed = false
        if link.quiet then
            if mode > 0 then
                -- The other officer is now asking for Turbo. A fresh local
                -- revision requires fresh acknowledgement after the gap.
                SetLinkMode(link, link.localMode, now)
                resumed = true
            elseif seen == link.localRevision then
                link.quiet, link.reason = nil, nil
                resumed = true
            end
        end
        link.remoteRevision, link.remoteMode, link.receivedAt = revision, mode, now
        link.remoteSeen = newChoice and seen or math.max(seen, link.remoteSeen)
        if link.revokeUntil and link.remoteSeen == link.localRevision then
            link.revokeUntil, link.sendAt = nil, nil
        end
        if newChoice and not link.quiet then
            link.sendAt = now
            if link.localMode > 0 then link.waitUntil = now + linkTimeout end
        elseif link.localMode == 0 and mode > 0 and link.remoteSeen ~= link.localRevision
            and (not link.sentAt or now >= link.sentAt + pulseInterval) then
            link.sendAt = now
        end
        if link.localMode > 0 and mode == 0 and link.remoteSeen == link.localRevision then
            -- An explicit Normal reply ends active negotiation. A later
            -- positive choice from that officer will start it again.
            link.waitUntil = nil
            if link.sentRevision == link.localRevision and link.sentSeen == revision then link.sendAt = nil end
        end
        if RefreshLinkMode(link, now) or resumed or newChoice and link.localMode > 0 then Notify() end
        return true
    end

    local function DueLink(now)
        if not next(self.links) then return end
        local session, peers = options.session(), options.peers()
        local chosen
        for name, link in pairs(self.links) do
            if link.sendAt and link.sendAt <= now and UsableLink(link, peers[name], session)
                and (link.localMode == 0 or IsOffered(link.localMode, now))
                and (not chosen or link.sendAt < chosen.sendAt or link.sendAt == chosen.sendAt and name < chosen.name) then
                chosen = link
            end
        end
        return chosen, session
    end

    function self:PacketReady(now)
        return DueLink(now or options.now()) ~= nil
    end

    function self:GetPacket(now)
        local chosen, session = DueLink(now or options.now())
        self.packetLink = nil
        if not chosen or not WireToken(chosen.name, 96) or not WireToken(session, 32) or not WireToken(chosen.session, 32) then return end
        self.packetLink, self.packetRevision, self.packetSeen = chosen, chosen.localRevision, chosen.remoteRevision or 0
        return table.concat({"P", chosen.name, session, chosen.session, tostring(self.packetRevision),
            tostring(chosen.localMode), tostring(self.packetSeen)}, "~"), chosen.name
    end

    function self:OnPacketSent(now, name)
        local link = self.packetLink
        self.packetLink = nil
        if not link or link.name ~= name or self.links[name] ~= link or self.packetRevision ~= link.localRevision then return end
        now = now or options.now()
        link.sentRevision, link.sentSeen, link.sentAt = self.packetRevision, self.packetSeen, now
        if link.revokeUntil or link.localMode > 0 and (link.remoteMode ~= 0 or link.remoteSeen ~= link.localRevision) then
            link.sendAt = now + pulseInterval
        elseif link.sentSeen ~= (link.remoteRevision or 0) then
            link.sendAt = now
        else
            link.sendAt = nil
        end
        if RefreshLinkMode(link, now) then Notify() end
    end

    function self:NextWake(now)
        local nextAt = self.expiresAt
        for _, link in pairs(self.links) do
            local expires = link.activeMode and link.receivedAt + linkTimeout or link.waitUntil or link.revokeUntil
            if expires and (not nextAt or expires < nextAt) then nextAt = expires end
            if link.sendAt and (not nextAt or link.sendAt < nextAt) then nextAt = link.sendAt end
        end
        return nextAt
    end

    function self:RateFor(name, session)
        local link = self.links[name]
        if not link or not link.activeMode or session and session ~= link.session then return end
        if not UsableLink(link, options.peers()[name], options.session()) then return end
        return rates[ConfirmedMode(link, options.now())]
    end

    function self:MaxRate()
        if self.mode == 0 then return end
        local now, session, peers = options.now(), options.session(), options.peers()
        local maximum
        for name, link in pairs(self.links) do
            if link.activeMode and UsableLink(link, peers[name], session) then
                local mode = ConfirmedMode(link, now)
                if mode and (not maximum or mode > maximum) then maximum = mode end
            end
        end
        return rates[maximum]
    end

    function self:NoteRetry(name)
        if not self:RateFor(name) then return end
        local link = self.links[name]
        link.retries = link.retries + 1
        if link.retries < 3 then return end
        RevokeLink(link, options.now(), "retry")
        Notify()
    end

    function self:GetStatus(paused, availableCount)
        local now = self.mode > 0 and options.now()
        if not now or not IsOffered(self.mode, now) then
            local reason = paused and "paused" or availableCount == 0 and "no-peer" or nil
            local key, rate = reason or "normal", BaseRate()
            local status = idleStatuses[key]
            if not status or status.rate ~= rate then
                status = { requested = 0, mode = 0, activeCount = 0, state = reason and "unavailable" or "normal",
                    reason = reason, peers = emptyPeers, rate = rate }
                idleStatuses[key] = status
            end
            return status
        end
        local status = { requested = self.mode, mode = 0, activeCount = 0, peers = {} }
        local session, peers = options.session(), options.peers()
        local pendingReason, pendingPeer, fallback, fallbackPeer
        for name, link in pairs(self.links) do
            if UsableLink(link, peers[name], session) then
                local mode = not paused and ConfirmedMode(link, now) or 0
                local peerState = "unavailable"
                local reason
                if mode > 0 then
                    status.mode = math.max(status.mode, mode)
                    status.activeCount = status.activeCount + 1
                    peerState = "active"
                elseif not paused and not link.blocked and not link.quiet then
                    peerState = "pending"
                    reason = link.remoteMode == nil and "awaiting-response"
                        or link.remoteMode == 0 and "awaiting-peer-opt-in" or "awaiting-ack"
                    if not pendingPeer or name < pendingPeer then pendingReason, pendingPeer = reason, name end
                else
                    reason = paused and "paused" or link.reason
                    if reason and (not fallbackPeer or name < fallbackPeer) then fallback, fallbackPeer = reason, name end
                end
                table.insert(status.peers, { name = name, mode = mode, state = peerState, reason = reason })
            end
        end
        table.sort(status.peers, function(left, right) return left.name < right.name end)
        status.state = status.activeCount > 0 and "active" or pendingPeer and "pending" or "unavailable"
        if status.state == "pending" then status.reason = pendingReason end
        if status.state == "unavailable" then
            status.reason = paused and "paused" or availableCount == 0 and "no-peer" or fallback
        end
        status.rate = rates[status.mode] or BaseRate()
        return status
    end

    function self:Reset()
        local changed = self.mode ~= 0
        self.mode, self.expiresAt, self.packetLink = 0, nil, nil
        self.links = {}
        if changed then Notify() end
    end

    return self
end
