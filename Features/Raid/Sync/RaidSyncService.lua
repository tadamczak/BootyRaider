local Raider=BootyRaider
Raider.Services=Raider.Services or {}
local Sync={PREFIX="BRSYNC1",TURBO_PREFIX=Raider.Services.RaidSyncTurbo.PREFIX,NOTICE_PREFIX="BRSYNCCTL1",protocol=7,policy=4}
Raider.Services.RaidSync=Sync
-- Accommodate one incoming stream per supported peer while retaining the
-- aggregate byte cap and incremental single-job codec budget.
Sync.limits={packet=240,rate=1024,burst=2048,packetsPerTick=8,codecNodes=128,
    peers=12,outbox=4,controlOutbox=1,incoming=48,bufferBytes=2097152,window=4,summary=8,range=16,retry=3,timeout=15,progressRaids=512,progressRanges=2048}

-- The installed 1.12 addons use SendAddonMessage(prefix,text,"GUILD") and
-- CHAT_MSG_ADDON(prefix,text,channel,sender). GUILD + recipient routing avoids
-- assuming the later WHISPER API. Routing is not encryption or authentication.
local emptyValues={} -- Read-only fallback for inactive queues/maps in hot worker paths.
local decodeOwned=Raider.Services.RaidSyncCodec and Raider.Services.RaidSyncCodec.BeginDecode
local maxCachedMissingPages=512
local requestFields={"request","backgroundRequest"}
local streamFields={"outgoing","backgroundOutgoing","encoding","backgroundEncoding"}
local function Count(values) return table.getn(values) end
local function Text(value,maximum)
    return type(value)=="string" and string.len(value)>0 and string.len(value)<=maximum and not string.find(value,"[%c|~]")
end
local function DisplayRaidLabel(value,id)
    if Text(value,96) and value~=id and not string.find(value,"^%s*r:%d+:") and string.find(value,"%S") then return value end
end
local function InventoryRaidLabel(peer,id)
    local entry=id and peer and peer.inventory and peer.inventory.raids[id]
    return entry and entry.raidName
end
local function Session(value) return Text(value,32) and not string.find(value,":",1,true) end
local function Integer(value,maximum)
    return type(value)=="number" and value==value and value>=0 and value<=maximum and value==math.floor(value)
end
local function Value(value) if type(value)=="function" then return value() end;return value end
local function Fields(text)
    local result,start={},1
    while true do
        local ending=string.find(text,"~",start,true)
        if not ending then table.insert(result,string.sub(text,start));return result end
        table.insert(result,string.sub(text,start,ending-1));start=ending+1
        if Count(result)>8 then return nil end
    end
end
local function CountMap(values) local count=0;for _ in pairs(values) do count=count+1 end;return count end
local function RangeKey(origin,first,last) return origin.."\031"..first..":"..last end
-- A live inventory repeatedly advertises the same growing prefix. Preserve
-- exact coverage, including holes where this author recorded another raid.
local function ExtendRanges(ranges,entry,full)
    local origin,first,last=entry.origin,entry.first,entry.last
    local key=RangeKey(origin,first,last)
    if ranges[key] then return 0 end
    local added=1
    for prior,range in pairs(ranges) do
        if range.origin==origin and range.first<=last+1 and range.last>=first-1 then
            if range.first<=first and range.last>=last then return 0 end
            first=math.min(first,range.first);last=math.max(last,range.last)
            ranges[prior]=nil;added=added-1
        end
    end
    if full and added>0 then return nil end
    ranges[RangeKey(origin,first,last)]={raidId=entry.raidId,origin=origin,first=first,last=last}
    return added
end
local function RangeOrder(a,b)
    if a.origin~=b.origin then return a.origin<b.origin end
    return a.first<b.first
end
local function CompactFrontiers(ranges)
    local entries={}
    for _,range in pairs(ranges) do table.insert(entries,range) end
    if not entries[2] then return 0 end
    table.sort(entries,RangeOrder)
    local held,removed=entries[1],0
    for index=2,Count(entries) do
        local entry=entries[index]
        if entry.origin==held.origin and entry.first<=held.last+1 then
            ranges[RangeKey(held.origin,held.first,held.last)]=nil
            ranges[RangeKey(entry.origin,entry.first,entry.last)]=nil
            held.last=math.max(held.last,entry.last)
            ranges[RangeKey(held.origin,held.first,held.last)]=held
            removed=removed+1
        else held=entry end
    end
    return removed
end
local function Scope(value)
    return type(value)=="string" and string.len(value)>0 and string.len(value)<=100 and not string.find(value,"%c")
end
-- Raw pipes are chat escapes in the native client. Scope values escape reserved bytes.
local function EncodeScope(value)
    local encoded=string.gsub(value,"%%","%%25")
    encoded=string.gsub(encoded,"|","%%7c")
    encoded=string.gsub(encoded,"~","%%7e");return encoded
end
local function DecodeScope(value)
    if type(value)~="string" then return nil end
    local remainder=string.gsub(string.gsub(string.gsub(value,"%%25",""),"%%7c",""),"%%7e","")
    if string.find(remainder,"%%") then return nil end
    return string.gsub(string.gsub(string.gsub(value,"%%7e","~"),"%%7c","|"),"%%25","%%")
end
-- Bound the page planning walk as well as the estimated encoded payload. Even
-- the cheapest node costs budget, and oversized entries still travel alone.
local statePageBudget=8192
local statePageEntries=8
local function StateEntryBudget(value,budget)
    if budget<=0 then return budget end
    local kind=type(value)
    if kind=="string" then return budget-16-2*string.len(value) end
    if kind=="number" then return budget-32 end
    budget=budget-16
    if kind=="table" then
        for key,child in pairs(value) do
            budget=StateEntryBudget(child,StateEntryBudget(key,budget))
            if budget<=0 then break end
        end
    end
    return budget
end
local function EstimatedChunkCost(bytes)
    -- Include routing fields and cumulative receipts for the usual chunk size.
    return bytes+math.ceil(bytes/160)*46
end
local function EstimatedRangeCost(bytes,count)
    if count==0 then return 0 end
    return count*(EstimatedChunkCost(bytes/count+100)+25)+math.ceil(count/Sync.limits.range)*220
end
local function PreferSnapshot(updates,count,projection,history,historyCount)
    local snapshot=EstimatedChunkCost(projection)+math.ceil(projection/1400)*210+EstimatedRangeCost(history,historyCount)
    -- Require a clear saving before preferring a full transfer over a replay.
    return snapshot*1.15<EstimatedRangeCost(updates,count)
end
local messages={
    ["disabled"]="Synchronization is off.",
    ["unavailable"]="Synchronization is waiting for the guild directory and client messaging.",
    ["directory-not-ready"]="Checking current guild officer access. Synchronization will resume when the guild list is ready.",
    ["guild-scope-changed"]="Guild changed. Previous guild data will not be sent.",
    ["guild-scope-mismatch"]="Saved data belongs to another guild. Synchronization is stopped.",
    ["officer-authority-required"]="Current guild officer access is required.",
    ["officer-authority-or-messaging-unavailable"]="Officer access or client messaging is unavailable.",
    ["unauthorized-original-author"]="A received change has no current officer author. Review the blocked officer.",
    ["source-timeout"]="No response to the synchronization request.",
    ["transfer-timeout"]="Data transfer timed out.",
    ["send-failed"]="The client could not send a synchronization message.",
    ["incompatible-peer"]="An officer uses an incompatible version or guild scope.",
    ["peer-limit"]="The officer connection limit has been reached.",
    ["peer-authority-lost"]="An officer no longer has access; their transfer was stopped.",
    ["peer-session-changed"]="An officer reconnected. Missing changes are being checked."
}
local failureReasons={
    ["unauthorized-peer"]="The sender is not a current guild officer or used an unsupported channel.",
    ["unauthorized-original-author"]="The change's author does not have current officer access.",
    ["incompatible-peer"]="The addon protocol, data schema, or guild does not match.",
    ["peer-authority-lost"]="The officer no longer has synchronization access.",
    ["peer-session-changed"]="The officer reloaded or reconnected; checking missing data.",
    ["invalid-domain-operation"]="The received raid change failed validation.",
    ["invalid-message-scope"]="The received data belongs to a different guild.",
    ["handshake-required"]="Data arrived before the officer connection was established.",
    ["buffer-limit"]="The incoming data exceeds the memory limit.",
    ["incoming-backpressure"]="Too many incoming transfers are already in progress.",
    ["chunk-collision"]="Conflicting parts were received for the same transfer.",
    ["invalid-ack"]="The officer acknowledged data that was not sent.",
    ["operation-outside-range"]="The received change is outside the requested range."
}
local interruptionLabels={
    offline="Went offline",request="No response",receive="Transfer stalled",acknowledgement="No acknowledgement"
}
local requestLabels={snapshot="the raid snapshot request",history="the raid history request",updates="the raid updates request"}
local function LogText(value)
    -- Error details may include remote labels; never interpret chat escapes.
    return string.gsub(string.sub(tostring(value),1,120),"[%c|]","?")
end

function Sync.New(options)
    options=options or {}
    local self={options=options,journal=options.journal or Raider.Services.RaidJournal,
        codec=options.codec or Raider.Services.RaidSyncCodec,ownedDecoder=decodeOwned,db=options.db,enabled=false,
        peers={},incompatiblePeers={},retiredSessions={},outbox={},controls={},incoming={},completed={},decodes={},exports={},dependencies={},sentOperations={},receipts={},receiptRanges=0,
        sequence=0,generation=0,revision=0,tokens=Sync.limits.burst,bufferBytes=0,catchup={},catchupCandidates={},catchupTargets={},
        stats={sentBytes=0,receivedBytes=0,applied=0,duplicates=0,conflicts=0,retries=0,rejected=0}}
    local missingBySummary=setmetatable({}, {__mode="k"})
    local coverageJournal,coverageState,coverageOperations,coverageAnchors
    local cachedMissingPages=0
    local operations=Raider.Services.RaidOperations.CreateReceiver(self.journal,self.db,options)
    local function Now() return options.now and options.now() or 0 end
    local rttClock=options.rttClock
    local rttWindow=32
    local function Latency(peer)
        if not peer.rtt then peer.rtt={values={},nextIndex=1,retries=0,sum=0} end
        return peer.rtt
    end
    local function RoundTripSummary(peer)
        local rtt=peer.rtt
        if not rtt then return end
        if rtt.summary then return rtt.summary end
        local count=Count(rtt.values)
        local summary={samples=count,retries=rtt.retries}
        if count>0 then summary.meanMs=math.floor(rtt.sum/count+0.5) end
        rtt.summary=summary
        return summary
    end
    local function ConfirmingPeer(outgoing)
        local name=outgoing.ackPeer or outgoing.target
        local peer=self.peers[name]
        if peer and (not outgoing.audience or outgoing.audience[name]==peer.session) then return peer end
    end
    function self:MarkRoundTrip(outgoing,index)
        if not rttClock then return end
        local peer=ConfirmingPeer(outgoing)
        if not peer then return end
        outgoing.rttIndex=index
        outgoing.rttPeerSession=peer.session
        outgoing.rttSentAt=rttClock()
    end
    function self:RecordRoundTrip(outgoing,peer,acknowledged)
        local sentAt=outgoing.rttSentAt
        if not sentAt or acknowledged<outgoing.rttIndex then return end
        outgoing.rttSentAt=nil
        if outgoing.rttPeerSession~=peer.session or acknowledged~=outgoing.rttIndex then return end
        local elapsed=rttClock()-sentAt
        -- A peer can replay its ACK after the retry interval, even before our next tick.
        if elapsed<0 or elapsed>=Sync.limits.retry then return end
        local rtt=Latency(peer)
        local sample=math.floor(elapsed*1000+0.5)
        rtt.sum=rtt.sum-(rtt.values[rtt.nextIndex] or 0)+sample
        rtt.values[rtt.nextIndex]=sample
        rtt.nextIndex=math.mod(rtt.nextIndex,rttWindow)+1
        rtt.summary=nil
    end
    function self:TrackRoundTripRetry(outgoing)
        local peer=rttClock and ConfirmingPeer(outgoing)
        if not peer then return end
        local rtt=Latency(peer)
        rtt.retries=rtt.retries+1
        rtt.summary=nil
        self.statusDirty=true
    end
    function self:TrackPayload(direction,bytes)
        if bytes<=0 then return end
        if not self.throughputAt then
            self.throughputSince=Now();self.throughputAt=self.throughputSince+1
        end
        self[direction]=(self[direction] or 0)+bytes
    end
    function self:ClearThroughput()
        if self.throughput then self.statusDirty=true end
        self.throughput=nil;self.throughputAt=nil;self.throughputSince=nil;self.payloadSent=nil;self.payloadReceived=nil
    end
    function self:UpdateThroughput(now)
        if not self.throughputAt or now<self.throughputAt then return end
        local sent,received=self.payloadSent or 0,self.payloadReceived or 0
        local duration=now-self.throughputSince
        if sent>0 or received>0 then
            self.throughput={sent=math.floor(sent/duration+0.5),received=math.floor(received/duration+0.5)}
            self.throughputSince=now;self.throughputAt=now+1
        else self:ClearThroughput() end
        self.payloadSent=nil;self.payloadReceived=nil;self.statusDirty=true
    end
    local function Status(reason)
        self.reason=reason;self.revision=self.revision+1;self.statusDirty=nil
        if options.onStatus then options.onStatus(self:GetStatus()) end
    end
    local function DirectoryReady()
        return not options.isDirectoryReady or Value(options.isDirectoryReady)==true
    end
    local function Authority(name)
        if not DirectoryReady() then return false end
        return type(options.authorize)=="function" and options.authorize(name,self.scope)==true
    end
    self.turbo=Raider.Services.RaidSyncTurbo.Create({
        now=Now,
        baseRate=function() return Sync.limits.rate end,
        actor=function() return self.actor end,
        session=function() return self.session end,
        peers=function() return self.peers end,
        eligible=function(peer)
            return peer.connected and not peer.unavailable and not peer.blocked and Authority(peer.name)
        end,
        changed=function()
            if self.enabled then self:RefillTokens(Now()) end
            self.statusDirty=true
        end})
    function self:SetTurboMode(mode)
        if mode~=0 and not self:RefreshReadiness() then return false,"Enable Raid Sync before choosing Turbo." end
        return self.turbo:SetMode(mode)
    end
    function self:SendRate()
        return self.turbo:MaxRate() or Sync.limits.rate
    end
    local function Credits(tokens,from,rate,now)
        return math.min(Sync.limits.burst,tokens+math.max(0,now-from)*rate)
    end
    function self:RefillTokens(now)
        local rate=self:SendRate()
        local base=Sync.limits.rate
        self.tokens=Credits(self.tokens,self.lastTick,self.budgetRate or base,now)
        if self.budgetRate or rate>base then
            self.normalTokens=Credits(self.normalTokens,self.lastTick,base,now)
            if rate<=base then self.tokens=math.min(self.tokens,self.normalTokens) end
        else self.normalTokens=self.tokens end
        self.budgetRate=rate>base and rate or nil
        self.lastTick=now
    end
    local function BudgetAudience(outgoing)
        -- A cancellation can change the ACK audience after the payload is encoded.
        return outgoing.wireAudience or outgoing.audience or outgoing.payload and outgoing.payload.audience
    end
    function self:TurboRateFor(outgoing)
        if not outgoing or not self.budgetRate then return end
        local audience=BudgetAudience(outgoing)
        if not audience then return self.turbo:RateFor(outgoing.target) end
        local rate
        for name,session in pairs(audience) do
            local agreed=self.turbo:RateFor(name,session)
            if not agreed then return end
            rate=rate and math.min(rate,agreed) or agreed
        end
        return rate
    end
    local function PeerCredit(peer,rate,now)
        local budget=peer.turboCredit
        if not budget then return Sync.limits.burst end
        return Credits(budget.tokens,budget.at,budget.rate or rate,now)
    end
    local function PeerDelay(name,session,cost,now)
        local rate=self.turbo:RateFor(name,session)
        if not rate then return 0 end
        return math.max(0,cost-PeerCredit(self.peers[name],rate,now))/rate
    end
    function self:BandwidthDelay(cost,now,outgoing,flowRate)
        local rate=self.budgetRate or Sync.limits.rate
        local delay=math.max(0,cost-Credits(self.tokens,self.lastTick,rate,now))/rate
        if not self.budgetRate then return delay end
        local base=Sync.limits.rate
        if (flowRate or self:TurboRateFor(outgoing) or base)<=base then
            delay=math.max(delay,math.max(0,cost-Credits(self.normalTokens,self.lastTick,base,now))/base)
        end
        local audience=outgoing and BudgetAudience(outgoing)
        if audience then
            for name,session in pairs(audience) do delay=math.max(delay,PeerDelay(name,session,cost,now)) end
        elseif outgoing then delay=math.max(delay,PeerDelay(outgoing.target,nil,cost,now)) end
        return delay
    end
    local function SpendPeer(name,session,cost,now)
        local rate=self.turbo:RateFor(name,session)
        if not rate then return end
        local peer=self.peers[name]
        local credit=PeerCredit(peer,rate,now)
        local budget=peer.turboCredit or {}
        budget.tokens=credit-cost;budget.at=now;budget.rate=rate
        peer.turboCredit=budget
    end
    function self:SpendBandwidth(cost,outgoing,flowRate)
        if not self.budgetRate then
            self.tokens=self.tokens-cost;self.normalTokens=self.tokens
            return
        end
        self.tokens=self.tokens-cost
        if flowRate<=Sync.limits.rate then self.normalTokens=self.normalTokens-cost end
        local audience=outgoing and BudgetAudience(outgoing)
        if audience then
            for name,session in pairs(audience) do SpendPeer(name,session,cost,self.lastTick) end
        elseif outgoing then SpendPeer(outgoing.target,nil,cost,self.lastTick) end
    end
    function self:ReceiveTurbo(text,channel,sender)
        if channel~="GUILD" or sender==self.actor or not Text(sender,96) or not Authority(sender)
            or type(text)~="string" or string.len(text)>Sync.limits.packet or not self:RefreshReadiness() then return false end
        if not self.turbo:Receive(text,sender) then return false end
        self.stats.receivedBytes=self.stats.receivedBytes+string.len(text)+string.len(Sync.TURBO_PREFIX)
        return true
    end
    local function Allowed(raidId)
        return not raidId or (not options.isRaidEnabled or options.isRaidEnabled(raidId)) and not (self.db.raidSyncDisabled and self.db.raidSyncDisabled[raidId])
    end
    function self:ReadLocalRaidLabel(id)
        local record=self.journal.GetRecord(self.db,id,"raid:metadata")
        return type(record and record.value)=="table" and DisplayRaidLabel(record.value.id,id) or nil
    end
    function self:AttachSummaryLabels(summary,previousId)
        local seen,labels={},nil
        if previousId then seen[previousId]=true end
        for index,entry in ipairs(summary.entries) do
            local id=entry.raidId
            if not seen[id] and Allowed(id) then
                local label=self:ReadLocalRaidLabel(id)
                if label then labels=labels or {};labels[index]=label end
                seen[id]=true
            end
        end
        summary.raidLabels=labels
    end
    function self:ReadSummaryLabels(summary)
        local wire=summary.raidLabels
        summary.raidLabels=nil
        if type(wire)~="table" then return nil end
        local labels
        -- Use only positions in the validated page and never retain the wire map.
        for index,entry in ipairs(summary.entries) do
            local id=entry.raidId
            local label=Allowed(id) and DisplayRaidLabel(wire[index],id)
            if label then labels=labels or {};labels[id]=label end
        end
        return labels
    end
    local function ActiveRaid() local id=Value(options.activeRaidId);return Allowed(id) and id or nil end
    local function IsGroupPeer(peer)
        return peer.connected and not peer.unavailable and not peer.blocked and options.isGroupMember and options.isGroupMember(peer.name)
    end
    local function DrainingRaid(owner)
        local id=owner.drainingRaidId
        if id and Now()<owner.drainUntil and Allowed(id) and not (options.isSessionDeleted and options.isSessionDeleted(id)) then return id end
    end
    function self:LocalDrainingRaid()
        if not ActiveRaid() then return DrainingRaid(self) end
    end
    function self:ReadActiveAdvertisement(peer,payload)
        local generation=payload.activeGeneration or payload.generation
        if peer.activeGeneration and generation<peer.activeGeneration then return end
        local id=Allowed(payload.activeRaidId) and payload.activeRaidId or nil
        local draining=not id and payload.drainingRaidId or nil
        if peer.activeRaidId~=id or peer.drainingRaidId~=draining or peer.activeSessionCheckUntil then
            self.statusDirty=true
            if peer.deferredRaids and (id or draining) then peer.deferredRaids[id or draining]=nil end
        end
        if draining and peer.drainingRaidId~=draining then peer.drainUntil=Now()+4*Sync.limits.timeout end
        peer.activeGeneration=generation;peer.activeRaidId=id;peer.drainingRaidId=draining;peer.activeSessionCheckUntil=nil
    end
    local function Summary(offset,limit,priority)
        return self.journal.GetSyncSummary(self.db,offset,limit,priority,Allowed,self.db.raidSyncPolicyRevision or 0)
    end
    function self:CSRRulesId()
        return Raider.Services.CSR and Raider.Services.CSR.RULES_RAID_ID
    end
    function self:IsCSROperation(operation)
        local csr=Raider.Services.CSR
        return csr and csr.IsTrackedOperation and csr.IsTrackedOperation(operation)
    end
    function self:AdvertisedInventory(entries,peer)
        if self.journal.GetAdvertisedInventory then entries=self.journal.GetAdvertisedInventory(self.db,entries) end
        local rulesId=self:CSRRulesId()
        if not rulesId then return entries end
        local containsRules
        for _,entry in ipairs(entries) do if entry.raidId==rulesId then containsRules=true;break end end
        if not containsRules then return entries end
        local rules,other={},{}
        for _,entry in ipairs(entries) do
            if entry.raidId==rulesId then
                if peer.csrRules then
                    table.insert(rules,{raidId=entry.raidId,origin=entry.origin,first=entry.first,last=entry.last,
                        high=entry.high,state=false,historyComplete=false})
                end
            else table.insert(other,entry) end
        end
        for _,entry in ipairs(other) do table.insert(rules,entry) end
        return rules
    end
    local function Priority(raidId)
        if raidId and (raidId==self:CSRRulesId() or raidId==ActiveRaid() or raidId==self:LocalDrainingRaid()) then return 1 end
        local shared
        for _,peer in pairs(self.peers) do
            if raidId and peer.activeRaidId==raidId and peer.connected and not peer.unavailable and not peer.blocked then
                -- A group officer may need to download the session before they can join it.
                if options.isGroupMember and options.isGroupMember(peer.name) then return 1 end
                shared=true
            end
            if raidId and IsGroupPeer(peer) and DrainingRaid(peer)==raidId then return 1 end
        end
        if shared then return 2 end
        local priority=options.priority and options.priority(raidId) or 3
        return priority==1 and 1 or priority==2 and 2 or 3
    end
    local function Dirty(peer,id)
        if id==self:CSRRulesId() and not peer.csrRules then return end
        peer.dirtyRaids=peer.dirtyRaids or {}
        if peer.dirtyRaids[id]==nil then peer.dirtyRaids[id]=0 end
        if peer.deltaSnapshots and peer.deltaSnapshots[id] then peer.redirty=peer.redirty or {};peer.redirty[id]=true end
        self.deltaAt=self.deltaAt or Now()+0.2
    end
    local function GroupAllows(raidId)
        if not raidId or not options.backgroundAllowed or Value(options.backgroundAllowed)==true or raidId==self:CSRRulesId() then return true end
        local active=ActiveRaid()
        if active then return active==raidId end
        local groupActive,draining
        for _,peer in pairs(self.peers) do
            if IsGroupPeer(peer) then
                if peer.activeRaidId==raidId then return true end
                if peer.activeRaidId then groupActive=true
                elseif DrainingRaid(peer)==raidId then draining=true end
            end
        end
        return not groupActive and (draining or self:LocalDrainingRaid()==raidId)
    end
    local function Runnable(priority,raidId)
        if not GroupAllows(raidId) then return false,"raid-group" end
        local importing=self.stateImport
        if importing and priority>importing.priority and raidId~=importing.raidId and GroupAllows(importing.raidId) then return false,"higher-priority" end
        if priority<=1 then return true end
        if Value(options.inCombat)==true then return false,"combat" end
        if not options.backgroundAllowed or Value(options.backgroundAllowed)==true then return true end
        if priority==2 and raidId then return true end -- a previously queued transfer for this group
        return false,"raid-group"
    end
    function self:RequestRunnable(peer,priority,raidId)
        if peer and peer.deferredRaids and peer.deferredRaids[raidId] then return false,"remote-policy" end
        return Runnable(priority,raidId)
    end
    local function FindRequest(peer,id)
        if self.request and self.request.peer==peer and self.request.id==id then return self.request end
        if self.backgroundRequest and self.backgroundRequest.peer==peer and self.backgroundRequest.id==id then return self.backgroundRequest end
    end
    local function DropRequest(request)
        for index=Count(self.outbox),1,-1 do if self.outbox[index].payload==request.payload then table.remove(self.outbox,index) end end
        if self.request==request then self.request=nil end
        if self.backgroundRequest==request then self.backgroundRequest=nil end
    end
    local function WorkRaid(work)
        local payload=work and (work.payload or work)
        return payload and (payload.raidId or payload.operation and payload.operation.raidId or payload.receipt and payload.receipt.raidId)
    end
    local controlMessages={["raid-summary"]=true,["caught-up"]=true,deferred=true,["state-reset"]=true,["state-cancel"]=true}
    function self:IsEmptySessionDeletion(operation)
        if type(operation)~="table" or operation.kind~="raid.session.delete" or type(operation.changes)~="table" or Count(operation.changes)~=1 then return false end
        local change=operation.changes[1]
        local value=type(change)=="table" and change.value
        return type(value)=="table" and type(change.key)=="string" and string.find(change.key,"^raid:session%-deleted:")
            and value.snapshot==false and value.statistic==false
    end
    function self:DataRaid(work)
        local kind=work.messageKind or work.payload and work.payload.type
        if not work.sessionDeletion and not controlMessages[kind] and not (work.payload and self:IsEmptySessionDeletion(work.payload.operation)) then return WorkRaid(work) end
    end
    local function PauseClock(work,allowed)
        if not work or not work.activity then return end
        if not allowed then
            if not work.policyPausedAt then work.policyPausedAt=Now();work.rttSentAt=nil end
        elseif work.policyPausedAt then
            work.activity=work.activity+math.max(0,Now()-work.policyPausedAt);work.policyPausedAt=nil
        end
    end
    local function RefreshPauses()
        PauseClock(self.request,self.request and Runnable(self.request.priority,self.request.payload.raidId))
        PauseClock(self.outgoing,self.outgoing and Runnable(self.outgoing.priority,self:DataRaid(self.outgoing)))
        PauseClock(self.backgroundRequest,false);PauseClock(self.backgroundOutgoing,false)
        for _,transfer in pairs(self.incoming) do PauseClock(transfer,Runnable(transfer.priority,transfer.raidId)) end
        for _,peer in pairs(self.peers) do for id,progress in pairs(peer.advertised or emptyValues) do PauseClock(progress,Runnable(Priority(id),id)) end end
    end
    local function Ready()
        if not self.enabled then return false,"disabled" end
        if Value(options.scope)~=self.scope then self:Stop("guild-scope-changed");return false,"guild-scope-changed" end
        if not DirectoryReady() then
            if not self.pausedAt then
                if self.outgoing then self.outgoing.rttSentAt=nil end
                if self.backgroundOutgoing then self.backgroundOutgoing.rttSentAt=nil end
                self.pausedAt=Now();self.pauseReason=self.reason;Status("directory-not-ready")
            end
            return false,"directory-not-ready"
        end
        if not Authority(self.actor) then self:Stop("officer-authority-required");return false,"officer-authority-required" end
        if self.pausedAt then
            -- Directory captures are incremental. They cannot authorize work,
            -- but their duration is not evidence that a peer stopped responding.
            local duration=math.max(0,Now()-self.pausedAt)
            if duration>=Sync.limits.retry*4 then
                -- Another officer may already have discarded partial chunks.
                -- Recheck missing durable operations with one fresh handshake.
                -- Clear the pause first: Retry also checks Ready.
                self.pausedAt=nil;self.pauseReason=nil
                return self:Retry()
            end
            if self.request then self.request.activity=self.request.activity+duration;self.request.started=self.request.started+duration end
            if self.outgoing then self.outgoing.activity=self.outgoing.activity+duration end
            if self.backgroundRequest then self.backgroundRequest.activity=self.backgroundRequest.activity+duration end
            if self.backgroundOutgoing then self.backgroundOutgoing.activity=self.backgroundOutgoing.activity+duration end
            for _,transfer in pairs(self.incoming) do transfer.activity=transfer.activity+duration end
            for _,receipt in pairs(self.completed) do receipt.time=receipt.time+duration end
            for _,peer in pairs(self.peers) do
                if peer.cooldown then peer.cooldown=peer.cooldown+duration end
                for _,progress in pairs(peer.advertised or emptyValues) do progress.activity=progress.activity+duration end
            end
            if self.discoveryAt then self.discoveryAt=self.discoveryAt+duration end
            self.lastTick=self.lastTick+duration;self.pausedAt=nil
            local reason=self.pauseReason;self.pauseReason=nil;Status(reason or "discovering")
        end
        return true
    end
    function self:RefreshReadiness() return Ready() end
    local function WorkKind(work)
        if not work then return nil end
        local payload=work.payload or work
        local message=work.messageKind or payload.type
        if work.transferKind then return work.transferKind end
        if message=="state-request" or message=="state-page" then return "snapshot" end
        if payload.history==true then return "history" end
        if message=="range-request" or message=="operation-request" or message=="operation" or work.operation or work.origin then return "updates" end
    end
    local function PeerRaids(name)
        local ids={}
        local function Add(work,owner) local id=WorkRaid(work);if id and (not name or owner==name) then ids[id]=true end end
        Add(self.request,self.request and self.request.peer);Add(self.backgroundRequest,self.backgroundRequest and self.backgroundRequest.peer)
        Add(self.outgoing,self.outgoing and self.outgoing.target);Add(self.backgroundOutgoing,self.backgroundOutgoing and self.backgroundOutgoing.target)
        Add(self.encoding,self.encoding and self.encoding.target);Add(self.backgroundEncoding,self.backgroundEncoding and self.backgroundEncoding.target)
        for _,work in ipairs(self.outbox) do Add(work,work.target) end
        for _,work in ipairs(self.exports) do Add(work,work.peer) end
        local peer=self.peers[name or ""]
        for id,progress in pairs(peer and peer.advertised or emptyValues) do if progress.transferring then ids[id]=true end end
        return ids
    end
    local function Failure(reason,name,stage,detail,raidId,kind)
        local incompatible=reason=="incompatible-peer"
        local owner=incompatible and self.incompatiblePeers[name] or self.peers[name or ""] or self
        local key=tostring(reason)..":"..tostring(stage)
        if owner==self then key=key..":"..tostring(name) end
        if raidId then key=key..":"..raidId..":"..tostring(kind) end
        if not incompatible then
            self.lastError=reason;self.lastErrorRaids=PeerRaids(name);self.lastErrorGlobal=not name
            self.lastFailurePeer=name
            owner.failureRaids=self.lastErrorRaids
        end
        self.revision=self.revision+1;self.statusDirty=true
        if owner.failureKey==key then
            if not incompatible then self.lastErrorMessage=owner.failureMessage end
            return
        end
        owner.failureKey=key
        local who=name and LogText(name) or "client"
        local scope=raidId and options.describeTransfer and options.describeTransfer(raidId,kind)
        local inventoryLabel=raidId and InventoryRaidLabel(self.peers[name or ""],raidId)
        if inventoryLabel and requestLabels[kind] and (not scope or scope=="raid "..kind) then
            scope="raid "..inventoryLabel.." ("..kind..")"
        end
        local message
        if stage=="offline" then message="Sync paused: "..who.." went offline."
        elseif stage=="request" then message="No reply from "..who.." to "..(scope and requestLabels[kind] or detail).."."
        elseif stage=="receive" then message="Stopped receiving data from "..who.." ("..detail.." parts received)."
        elseif stage=="acknowledgement" then message=who.." did not acknowledge sent data after 3 retries ("..detail.." parts confirmed)."
        elseif stage=="completion" then message=who.." did not confirm synchronization of raid "..detail.."."
        elseif stage=="decode" then message="Could not read data from "..who.."."
        elseif stage=="encode" then message="Could not prepare data for "..who.."."
        elseif stage=="send" then message="Client could not send a synchronization message: "..detail.."."
        else message="Sync with "..who..": "..(failureReasons[reason] or messages[reason] or "Data was rejected during validation.") end
        if scope then message=string.gsub(LogText(scope),"^%l",string.upper).." · "..message end
        message=message.." ["..LogText(reason).."]"
        owner.failureMessage=message
        if not incompatible then self.lastErrorMessage=message end
        if options.onFailure then options.onFailure(message,reason,name) end
    end
    local function RaidLabel(id)
        local label=options.raidLabel and options.raidLabel(id)
        if label then return LogText(label) end
        local record=id and self.journal.GetRecord(self.db,id,"raid:metadata")
        return LogText(record and record.value and record.value.id or "unknown raid")
    end
    local function Reject(reason,name,stage)
        self.stats.rejected=self.stats.rejected+1;Failure(reason,name,stage);return false,reason
    end
    local function Control(text)
        if string.len(text)>Sync.limits.packet then return false,"packet-limit" end
        if Count(self.controls)>=64 then return false,"control-backpressure" end
        -- ACKs and coalesced discovery have no durable side effects.
        for _,queued in ipairs(self.controls) do if queued==text then return true end end
        table.insert(self.controls,text);return true
    end
    function self:QueueReceivedAck(transfer)
        if transfer.multicast and transfer.ackPeer~=self.actor then return end
        Control(table.concat({"A",transfer.sender,transfer.session,transfer.id,tostring(transfer.contiguous)},"~"))
    end
    local function Hello(target)
        return Control(table.concat({"H",target or "*",self.session,tostring(Sync.protocol),tostring(self.journal.schema),tostring(Sync.policy),tostring(self.generation),EncodeScope(self.scope)},"~"))
    end
    local function Queue(target,payload,priority,transferKind)
        local maximum=Sync.limits.outbox+(payload.type=="state-cancel" and Sync.limits.controlOutbox or 0)
        if Count(self.outbox)>=maximum then return false,"outbox-backpressure" end
        local peer=self.peers[target]
        if not peer or peer.unavailable or peer.blocked then return false,"handshake-pending" end
        payload.scope=self.scope
        payload.recipientSession=peer.session
        if payload.type=="summary-request" and payload.offset==0 then
            payload.raiderVersion,payload.libVersion=options.raiderVersion,options.libVersion
        end
        table.insert(self.outbox,{target=target,payload=payload,priority=priority or 1,transferKind=transferKind})
        return true
    end
    function self:ReplyBusy(peer,request)
        Control(table.concat({"B",peer.name,peer.session,tostring(request)},"~"))
        return true,"source-busy"
    end
    function self:ReplyDeferred(peer,payload)
        self.deferredOffers=payload.history==true and "history" or "current"
        if not Queue(peer.name,{type="deferred",request=payload.request,raidId=payload.raidId},1) then return self:ReplyBusy(peer,payload.request) end
        return true,"source-deferred"
    end
    function self:ReplyRemovedRange(peer,payload)
        Dirty(peer,payload.raidId)
        Hello(peer.name)
        if not Queue(peer.name,{type="done",request=payload.request,raidId=payload.raidId,missing=true},1) then return self:ReplyBusy(peer,payload.request) end
        return true,"raid-history-removed"
    end
    local function QueueShared(payload,priority,recipients,allowSingle)
        local limit=Sync.limits.outbox+(self:IsEmptySessionDeletion(payload.operation) and Sync.limits.controlOutbox or 0)
        if Count(self.outbox)>=limit then return false,"outbox-backpressure" end
        local audience,count={},0
        for name,peer in pairs(self.peers) do if peer.connected and not peer.unavailable and not peer.blocked and (not recipients or recipients[name]==peer.session) then audience[name]=peer.session;count=count+1 end end
        if count<(allowSingle and 1 or 2) then return false,"single-recipient" end
        payload.scope=self.scope;payload.recipientSession="*";payload.audience=audience;payload.broadcast=true
        self.sequence=self.sequence+1;payload.request=self.sequence
        table.insert(self.outbox,{target="*",payload=payload,priority=priority or 1})
        self.stats.shared=(self.stats.shared or 0)+1
        return true
    end
    local function CopyAudience(audience) local copy={};for name,session in pairs(audience) do copy[name]=session end;return copy end
    local function Primary(audience,exclude,groupPreferred)
        local chosen,chosenInGroup
        for name,session in pairs(audience or emptyValues) do local peer=self.peers[name]
            if name~=exclude and peer and peer.connected and not peer.unavailable and not peer.blocked and peer.session==session then
                local inGroup=groupPreferred and IsGroupPeer(peer) and true or false
                if not chosen or inGroup and not chosenInGroup or inGroup==chosenInGroup and name<chosen then
                    chosen=name;chosenInGroup=inGroup
                end
            end
        end
        return chosen
    end
    local function CancelStateImport(importing)
        if not importing then return end
        self.sequence=self.sequence+1
        local payload={type="state-cancel",request=self.sequence,raidId=importing.raidId,token=importing.token}
        local queued,reason=Queue(importing.peer,payload,1)
        if not queued and reason=="outbox-backpressure" then
            self.stateCancels=self.stateCancels or {}
            if CountMap(self.stateCancels)<4 then self.stateCancels[importing.token]={peer=importing.peer,session=importing.session,payload=payload} end
        end
    end
    local function StateEnabled()
        return options.onStateAvailable and self.journal.BeginStateExport and self.journal.BeginStateImport
    end
    self.transferPlanning=StateEnabled() and self.journal.BeginRangeTransferPlan and self.journal.GetReplayOperation
        and self.journal.HasRaidMetadata and true or nil
    local function RequestedSnapshot(peer, id)
        local inventory=peer.inventory and peer.inventory.raids[id]
        return inventory and inventory.transferSnapshot==tostring(inventory.generation or peer.generation)
    end
    local function NeedsState(peer, range)
        if range.state==false then return false end
        if peer.transferPlan and self.transferPlanning then
            return RequestedSnapshot(peer,range.raidId) or not self.journal.HasRaidMetadata(self.db,range.raidId)
        end
        return self.journal.ShouldRequestState(self.db,range.raidId,range)
    end
    local function StateDeclined(peer,id)
        local rejected=peer.stateDeclined and peer.stateDeclined[id]
        return rejected and rejected.declined and rejected.generation==peer.generation
    end
    local function StaleState(peer,id,token)
        peer.stateDeclined=peer.stateDeclined or {}
        local previous=peer.stateDeclined[id]
        -- Retry an obsolete cached capture once without its token. A repeated
        -- stale capture falls back to deltas until this source advertises change.
        peer.stateDeclined[id]={token=token,generation=peer.generation,declined=previous and previous.token==token or false}
        peer.cooldown=Now()+0.5
    end
    local function StateTokenBusy(token)
        for _,field in ipairs(streamFields) do local work=self[field];if work and work.stateToken==token then return true end end
        for _,work in ipairs(self.outbox) do if work.payload.type=="state-page" and work.payload.token==token then return true end end
        return false
    end
    local function RaidTransfer(name,id,direction,kind)
        local peer=self.peers[name]
        local advertised=direction=="send" and peer and peer.advertised and peer.advertised[id]
        if advertised then advertised.transferKind=kind end
        self.overallWork=self.overallWork or {}
        self.overallWork.direction=direction;self.overallWork.kind=kind=="history" and "history" or "current";self.overallWork.peer=name
        if id and options.onRaidTransfer then options.onRaidTransfer(name,id,direction,"start",kind) end
    end
    function self:TrackReceivedRaid(id,complete)
        local run=self.syncRun
        if complete then
            if run and run.raids[id]==false then run.raids[id]=true;run.done=run.done+1 end
            return
        end
        if not run or run.finished then
            self.receiveRunSerial=(self.receiveRunSerial or 0)+1
            run={serial=self.receiveRunSerial,raids={},done=0,total=0};self.syncRun=run
        end
        if run.raids[id]~=nil then return end
        if run.total>=Sync.limits.progressRaids then run.capped=true;return end
        run.raids[id]=false;run.total=run.total+1
    end
    function self:QueueWithReceiveProgress(peer,payload,priority)
        local run=self.syncRun
        local previous=peer.reportedReceiveProgress
        local report
        if run and run.raids[payload.raidId]~=nil and not run.capped then
            local soleSource=true
            local presenceRevision=options.presenceRevision and options.presenceRevision()
            for name,other in pairs(self.peers) do
                if name~=peer.name and other.connected and not other.unavailable and not other.blocked
                    and (not options.isOnline or options.isOnline(name) or presenceRevision~=nil and other.presenceRevision==presenceRevision) then
                    soleSource=false;break
                end
            end
            if payload.type~="caught-up" then
                if not soleSource or run.source and run.source~=peer.name then run.source=false
                elseif run.source==nil then run.source=peer.name end
            end
            if soleSource and run.source==peer.name and peer.inventory and peer.inventory.complete then
                if payload.type=="caught-up" then
                    run.receiptRaids=run.receiptRaids or {}
                    if not run.receiptRaids[payload.raidId] then
                        run.receiptRaids[payload.raidId]=true;run.receiptCount=(run.receiptCount or 0)+1
                    end
                end
                local done=math.max(run.done,run.receiptCount or 0)
                if not previous or previous[1]~=run.serial or previous[2]~=done or previous[3]~=run.total then
                    report={run.serial,done,run.total}
                end
            elseif previous and payload.type~="caught-up" then report=false end
        elseif previous and payload.type~="caught-up" then report=false end
        -- Optional presentation metadata shares existing request and receipt
        -- envelopes. It is never consulted by inventory or range scheduling.
        payload.receiveProgress=report
        local queued,why=Queue(peer.name,payload,priority)
        if queued and report~=nil then peer.reportedReceiveProgress=report or nil end
        return queued,why
    end
    function self:AcceptReceiveProgress(peer,payload)
        local report=payload.receiveProgress
        if report==nil or peer.receiveProgressPacket and payload.request<=peer.receiveProgressPacket then return end
        if report==false then
            peer.receiveProgress=nil;peer.receiveProgressPacket=payload.request
            return
        end
        if type(report)~="table" or not Integer(report[1],9007199254740991) or report[1]<1
            or not Integer(report[3],Sync.limits.progressRaids) or report[3]<1 or not Integer(report[2],report[3]) then return end
        local previous=peer.receiveProgress
        if previous and (report[1]<previous.serial or report[1]==previous.serial and (report[2]<previous.done or report[3]<previous.total)) then return end
        peer.receiveProgress={serial=report[1],done=report[2],total=report[3]}
        peer.receiveProgressPacket=payload.request
    end
    function self:AcceptHistoryProgress(peer,payload)
        local report=payload.historyProgress
        if type(report)~="table" or not Integer(report[1],9007199254740991) or report[1]<1
            or not Integer(report[3],Sync.limits.progressRaids) or report[3]<1 or not Integer(report[2],report[3])
            or payload.historyCancelled~=true and (payload.type=="caught-up")~=(report[2]==report[3])
            or peer.historyProgressRequest and payload.request<=peer.historyProgressRequest then return end
        local previous=peer.historySent
        if payload.type=="caught-up" and (not previous or previous.serial~=report[1]) or previous and report[1]<previous.serial then return end
        if payload.historyCancelled==true then
            if payload.type~="caught-up" then return end
            peer.historySent=nil
        else peer.historySent={serial=report[1],done=report[2],total=report[3],raidId=payload.raidId} end
        peer.historyProgressRequest=payload.request
        self.statusDirty=true
    end
    function self:SingleHistorySource(peer)
        for name,other in pairs(self.peers) do
            if name~=peer.name and other.connected and not other.unavailable and not other.blocked then return false end
        end
        return true
    end
    local function HistoryReport(peer,payload)
        local plan=peer.historyPlan
        if plan and plan.measured and not plan.capped and plan.total>0 and peer.inventory and peer.inventory.complete
            and not peer.needsSummary and self:SingleHistorySource(peer)
            and (plan.reportedRaid~=payload.raidId or plan.reportedDone~=plan.done or plan.reportedTotal~=plan.total) then
            payload.historyProgress={plan.serial,plan.done,plan.total}
        end
    end
    local function Request(peer,payload,priority)
        self.sequence=self.sequence+1;payload.request=self.sequence
        if payload.type=="summary-request" and self:CSRRulesId() then payload.csrRules=true end
        local queued,failure
        if payload.type=="state-request" or payload.type=="range-request" and not payload.history then
            queued,failure=self:QueueWithReceiveProgress(peer,payload,priority)
        else
            if payload.history and peer.historyProgressVersion==1 then HistoryReport(peer,payload) end
            queued,failure=Queue(peer.name,payload,priority)
        end
        if not queued then return false,failure end
        if payload.historyProgress then
            local plan=peer.historyPlan
            plan.reportedRaid=payload.raidId;plan.reportedDone=plan.done;plan.reportedTotal=plan.total
        end
        peer.scheduledAt=Now()
        self.request={peer=peer.name,id=payload.request,payload=payload,priority=priority,started=Now(),activity=Now(),generation=peer.generation}
        if payload.planLast then
            local inventory=peer.inventory and peer.inventory.raids[payload.raidId]
            self.request.raidInventory=inventory
            self.request.raidGeneration=tostring(inventory and inventory.generation or peer.generation)
        end
        local kind=payload.type
        if kind=="state-request" and payload.offset==0 then RaidTransfer(peer.name,payload.raidId,"receive","snapshot")
        elseif kind=="range-request" then
            local transferKind=WorkKind(payload)
            RaidTransfer(peer.name,payload.raidId,"receive",transferKind)
        end
        return true
    end
    function self:IsRaidCatchingUp(raidId) return self.catchup[raidId]==true end
    local function QueueCompletion(peer,id)
        local inventory=peer.inventory
        local entry=inventory and inventory.raids[id]
        if entry and entry.closed and not entry.sent and peer.connected and not peer.blocked and not peer.unavailable then
            local inspected,missingFound=0,false
            for key,range in pairs(entry.ranges) do
                local missing=self.journal.GetMissingRanges(self.db,{schema=1,entries={range}},1)
                if missing and not missing[1] then entry.ranges[key]=nil else missingFound=true end
                inspected=inspected+1;if inspected>=8 then break end
            end
            if next(entry.ranges) then
                if not missingFound then self.catchupCandidates[id]=true end
                return
            end
            peer.completionPending=peer.completionPending or {};peer.completionPending[id]=entry.generation or inventory.generation;entry.sent=true
        end
    end
    local function ObserveInventory(peer,summary,offset,delta,labels)
        if not peer.inventory or offset==0 and not delta then peer.inventory={raids={},generation=tonumber(peer.generation)} end
        local inventory=peer.inventory
        for _,entry in ipairs(summary.entries) do
            local id=entry.raidId
            if not self.catchupTargets[id] and CountMap(self.catchupTargets)>=Sync.limits.progressRaids then return false,"progress-raid-limit" end
            local targets=self.catchupTargets[id] or {};self.catchupTargets[id]=targets
            local added=ExtendRanges(targets,entry,self.progressRanges>=Sync.limits.progressRanges)
            if not added then return false,"progress-range-limit" end
            self.progressRanges=self.progressRanges+added
            if not inventory.raids[id] and CountMap(inventory.raids)>=Sync.limits.progressRaids then return false,"progress-raid-limit" end
            if not delta and inventory.openRaid and inventory.openRaid~=id then
                inventory.raids[inventory.openRaid].closed=true;self.catchupCandidates[inventory.openRaid]=true
            end
            if not delta then inventory.openRaid=id end;inventory.raids[id]=inventory.raids[id] or {ranges={}}
            local advertised=inventory.raids[id]
            if labels and labels[id] then advertised.raidName=labels[id] end
            if delta then
                if advertised.generation~=summary.generation then advertised.sent=nil end
                advertised.delta=true;advertised.generation=summary.generation;advertised.closed=not summary.nextOffset
            end
            local missing=self.journal.GetMissingRanges(self.db,{schema=1,entries={entry}},1)
            if missing and missing[1] then
                self.catchup[id]=true
                -- A peer can only complete its own advertised coverage.
                ExtendRanges(advertised.ranges,entry)
                self:TrackReceivedRaid(id)
            end
            if StateEnabled() and entry.historyComplete~=false then
                -- Audit downloads may be deferred for the entire raid. Keep
                -- the plan's existing entry while the advertised prefix grows.
                local key=id.."\031"..entry.origin.."\031"..entry.first
                peer.historyRanges=peer.historyRanges or {}
                local history=peer.historyRanges[key]
                if history then history.last=math.max(history.last,entry.last)
                else peer.historyRanges[key]={raidId=id,origin=entry.origin,first=entry.first,last=entry.last} end
                if not peer.historyActive and not self.journal.GetStateStatus(self.db,id).historyComplete then
                    peer.historyActive=peer.historyRanges[key]
                end
            end
            self.catchupCandidates[id]=true
        end
        if not summary.nextOffset and not delta then
            inventory.complete=true
            if inventory.openRaid then inventory.raids[inventory.openRaid].closed=true;self.catchupCandidates[inventory.openRaid]=true end
        end
        return true
    end
    local function FinishCatchup()
        local processed=0
        for id in pairs(self.catchupCandidates) do
            self.catchupCandidates[id]=nil;processed=processed+1
            for _,peer in pairs(self.peers) do QueueCompletion(peer,id) end
            if self.catchup[id] then
                local known,complete=false,true
                for _,peer in pairs(self.peers) do
                    local entry=peer.inventory and peer.inventory.raids[id]
                    if entry then
                        if peer.connected and not peer.blocked and not peer.unavailable then
                            if entry.closed and (entry.delta or not peer.needsSummary) then known=true else complete=false end
                        end
                    end
                end
                -- Keep advertised ranges independent of the current peer/page.
                -- A disconnected source cannot erase missing evidence, nor veto
                -- completion after another officer supplied those same ranges.
                local targets=self.catchupTargets[id] or {};local inspected=0
                for key,entry in pairs(targets) do
                    local missing=self.journal.GetMissingRanges(self.db,{schema=1,entries={entry}},1)
                    if missing and not missing[1] then targets[key]=nil;self.progressRanges=self.progressRanges-1 else complete=false end
                    inspected=inspected+1
                    if inspected>=8 then
                        if next(targets) and complete then self.catchupCandidates[id]=true end
                        break
                    end
                end
                if next(targets) then complete=false end
                if self.request and self.request.payload.raidId==id then complete=false end
                for _,dependency in pairs(self.dependencies) do if dependency.raidId==id then complete=false;break end end
                if known and complete then
                    self.catchup[id]=nil;self.catchupTargets[id]=nil;self.statusDirty=true
                    self:TrackReceivedRaid(id,true)
                    for _,peer in pairs(self.peers) do
                        QueueCompletion(peer,id)
                        if peer.receivedDuringRecovery==id then self:MarkRecoveryProgress(peer) end
                    end
                    if self.importCounts and (self.importCounts[id] or 0)>4 then
                        for _,other in pairs(self.peers) do if other.connected and not other.unavailable and not other.blocked then
                            Dirty(other,id)
                        end end
                    end
                    if self.importCounts then self.importCounts[id]=nil end
                    if options.onRaidCaughtUp then options.onRaidCaughtUp(id) end
                end
            else
                self.progressRanges=self.progressRanges-CountMap(self.catchupTargets[id] or {});self.catchupTargets[id]=nil
                for _,peer in pairs(self.peers) do QueueCompletion(peer,id) end
            end
            if processed>=8 then break end
        end
    end
    local function ReleaseIncoming(key)
        local transfer=self.incoming[key]
        if transfer then self.bufferBytes=self.bufferBytes-transfer.bytes;self.incoming[key]=nil end
    end
    function self:RememberReceivedTransfer(key,total)
        if CountMap(self.completed)>=64 and not self.completed[key] then
            local oldestKey,oldest
            for candidate,cached in pairs(self.completed) do
                if not oldest or cached.time<oldest then oldestKey=candidate;oldest=cached.time end
            end
            self.completed[oldestKey]=nil
        end
        self.completed[key]={total=total,cancelledLocally=total==nil or nil,time=Now()}
    end
    local function ClearPeerWork(name)
        local peer=self.peers[name]
        for id,source in pairs(self.stateSources or emptyValues) do if source.peer==name then self.stateSources[id]=nil end end
        if self.stateImport and self.stateImport.peer==name then self.stateImport=nil;self.stateDelivery=nil end
        for _,export in pairs(self.stateExports or emptyValues) do export.waiters[name]=nil;if export.subscribers then export.subscribers[name]=nil end end
        for _,export in pairs(self.stateCache or emptyValues) do export.waiters[name]=nil;if export.subscribers then export.subscribers[name]=nil end end
        for token,cancel in pairs(self.stateCancels or emptyValues) do if cancel.peer==name then self.stateCancels[token]=nil end end
        for id,export in pairs(self.stateExports or emptyValues) do if export.job and not next(export.waiters) then self.stateExports[id]=nil end end
        for index=Count(self.pendingApplications or emptyValues),1,-1 do local pending=self.pendingApplications[index]
            if pending.peer==name then self.pendingBytes=self.pendingBytes-pending.bytes;table.remove(self.pendingApplications,index) end
        end
        if peer then
            peer.advertised=nil;peer.completionPending=nil;peer.liveSummaries=nil;peer.deltaCursors=nil;peer.urgentRanges=nil
            peer.deltaSnapshots=nil;peer.redirty=nil;peer.dirtyRaids=nil;peer.snapshot=nil
            peer.receiveProgress=nil;peer.receiveProgressPacket=nil;peer.reportedReceiveProgress=nil
            peer.snapshotProgress=nil
            peer.historySent=nil;peer.historyActive=nil
            if peer.historyPlan then peer.historyPlan.reportedDone=nil;peer.historyPlan.measured=nil end
        end
        if self.request and self.request.peer==name then self.request=nil end
        if self.backgroundRequest and self.backgroundRequest.peer==name then self.backgroundRequest=nil end
        if self.backgroundOutgoing and self.backgroundOutgoing.target==name then self.backgroundOutgoing=nil end
        if self.backgroundEncoding and self.backgroundEncoding.target==name then self.backgroundEncoding=nil end
        if self.outgoing and self.outgoing.target==name then self.outgoing=nil end
        if self.encoding and self.encoding.target==name then self.encoding=nil end
        for index=Count(self.outbox),1,-1 do if self.outbox[index].target==name then table.remove(self.outbox,index) end end
        for index=Count(self.exports),1,-1 do if self.exports[index].peer==name then table.remove(self.exports,index) end end
        for index=Count(self.decodes),1,-1 do
            local decode=self.decodes[index]
            if decode.sender==name then self.bufferBytes=self.bufferBytes-decode.bytes;table.remove(self.decodes,index) end
        end
        for key,transfer in pairs(self.incoming) do if transfer.sender==name then ReleaseIncoming(key) end end
        for key in pairs(self.completed) do if string.sub(key,1,string.len(name)+1)==name..":" then self.completed[key]=nil end end
        for id,sent in pairs(self.sentOperations) do if sent.peer==name then self.sentOperations[id]=nil end end
        for _,dependency in pairs(self.dependencies) do if dependency.peer==name then dependency.peer=nil end end
        for index=Count(self.controls),1,-1 do
            local fields=Fields(self.controls[index]);if fields and fields[2]==name then table.remove(self.controls,index) end
        end
    end
    local function Disconnect(peer,reason,reported)
        local established=peer.connected and not (peer.recovery and peer.recovery.probing)
        if established then
            for name,other in pairs(self.peers) do if name~=peer.name and other.connected and not other.blocked and not other.unavailable then
                for id in pairs(peer.relayRaids or emptyValues) do other.dirtyRaids=other.dirtyRaids or {};other.dirtyRaids[id]=0;self.deltaAt=self.deltaAt or Now()+0.2 end
            end end
        end
        if established and options.onDisconnected then options.onDisconnected(peer.name,reason,reported) end
        peer.connected=false
    end
    function self:ReceiveStopNotice(text,channel,sender)
        if channel~="GUILD" or sender==self.actor or not Text(sender,96) or not Ready() or not Authority(sender)
            or type(text)~="string" or string.len(text)>38 then return false,"invalid-stop-notice" end
        local _,_,session=string.find(text,"^STOP~([^~]+)$")
        local peer=self.peers[sender]
        if not peer or peer.stopped or not Session(session) or peer.session~=session then return false,"stale-stop-notice" end
        ClearPeerWork(sender)
        Disconnect(peer,"peer-stopped",true)
        peer.stopped=true;peer.unavailable=true;peer.recovery=nil
        peer.interrupted=nil;peer.interruptedRaids=nil;peer.needsSummary=nil;peer.summary=nil
        if self.recoveryPeer==sender then self.recoveryPeer=nil end
        if self.lastFailurePeer==sender then
            self.lastError=nil;self.lastErrorMessage=nil;self.lastFailurePeer=nil;self.lastErrorRaids=nil;self.lastErrorGlobal=nil
        end
        self.revision=self.revision+1;self.statusDirty=true
        if options.onPeerStopped then options.onPeerStopped(sender) end
        return true
    end
    local function RecoveryOnline(peer)
        if not Authority(peer.name) or not options.isOnline then return false end
        if options.isOnline(peer.name) then return true end
        local revision=options.presenceRevision and options.presenceRevision()
        return revision~=nil and peer.presenceRevision==revision
    end
    local function RecoveryRunnable(peer,recovery)
        if peer.blocked or not peer.unavailable or not RecoveryOnline(peer) then return false end
        if recovery.checking then return true end
        for id,direction in pairs(recovery.raids) do
            if Allowed(id) and Runnable(Priority(id),id) then
                if direction=="send" or self.catchup[id] then return true end
                local state=self.journal.GetStateStatus and self.journal.GetStateStatus(self.db,id)
                if state and not state.historyComplete then return true end
            end
        end
        return false
    end
    function self:GetRecoveryWake()
        if self.recoveryPeer or self.request or self.backgroundRequest then return end
        local soonest,target
        for _,peer in pairs(self.peers) do
            local recovery=peer.recovery
            if recovery and recovery.due and (not soonest or recovery.due<soonest)
                and RecoveryRunnable(peer,recovery) then soonest=recovery.due;target=peer end
        end
        return soonest,target
    end
    function self:RunPeerRecovery(now)
        local due,peer=self:GetRecoveryWake()
        if not due or due>now or Count(self.outbox)>=Sync.limits.outbox or not Hello(peer.name) then return end
        local recovery=peer.recovery
        recovery.due=nil;peer.recoveryUsed=true;recovery.probing=true
        self.recoveryPeer=peer.name
        -- Use the previous authorized session provisionally to request its
        -- inventory. An accepted reply or new HELLO proves reconnection.
        peer.unavailable=nil;peer.offset=0;peer.inventory=nil
        Request(peer,{type="summary-request",offset=0},1)
        self.statusDirty=true
    end
    function self:MarkRecoveryProgress(peer)
        if not peer then return end
        peer.recoveryUsed=nil;peer.recoveryWorldUsed=nil;peer.receivedDuringRecovery=nil
    end
    function self:CompletePeerRecovery(peer)
        local recovery=peer.recovery
        if not recovery then return false end
        if self.recoveryPeer==peer.name then self.recoveryPeer=nil end
        peer.recovery=nil;peer.unavailable=nil;peer.interrupted=nil;peer.interruptedRaids=nil
        peer.failureKey=nil
        if self.lastFailurePeer==peer.name and (self.lastError=="source-timeout" or self.lastError=="transfer-timeout") then
            self.lastError=nil;self.lastErrorMessage=nil
        end
        for id,direction in pairs(recovery.raids) do
            if direction=="send" and Allowed(id) then Dirty(peer,id) end
        end
        self.statusDirty=true
        if recovery.probing then
            peer.connected=true
            if options.onConnected then options.onConnected(peer.name) end
        end
        return recovery.probing==true
    end
    function self:ReportHistoryReceived(request)
        local count=request.historyReceived
        if count and options.onRaidTransfer then
            request.historyReceived=nil
            local id=request.payload.raidId
            local history=self.journal.GetStateStatus(self.db,id)
            options.onRaidTransfer(request.peer,id,"receive","history-progress","history",count,history and history.ready and history.historyComplete)
        end
    end
    local function InterruptPeer(name,reason,stage,detail,raidId,kind)
        local peer=self.peers[name]
        if not peer then return end
        for _,field in ipairs(requestFields) do
            local request=self[field]
            if request and request.peer==name then self:ReportHistoryReceived(request) end
        end
        Failure(reason,name,stage,detail,raidId,kind)
        peer.interruptedRaids=peer.failureRaids
        peer.interruptedLabel=interruptionLabels[stage]
        peer.interruptedMessage=peer.failureMessage
        peer.interruptedRevision=self.revision
        local recovery=peer.recovery or {raids={}}
        for id in pairs(peer.failureRaids or emptyValues) do
            if recovery.raids[id]==nil then
                recovery.raids[id]=stage~="acknowledgement" and (stage=="request" or stage=="receive" or self.catchup[id]) and "receive" or "send"
            end
        end
        if raidId and not recovery.raids[raidId] then recovery.raids[raidId]=stage=="acknowledgement" and "send" or "receive" end
        if not next(recovery.raids) then recovery.checking=true end
        if self.recoveryPeer==name then self.recoveryPeer=nil end
        if stage=="offline" then recovery.online=false;recovery.due=nil
        else
            recovery.online=RecoveryOnline(peer)
            if recovery.online and not peer.recoveryUsed then recovery.due=Now()+Sync.limits.timeout end
        end
        ClearPeerWork(name);Disconnect(peer,reason,true)
        recovery.probing=nil;peer.recovery=recovery
        peer.unavailable=true;peer.interrupted=reason;peer.needsSummary=nil;peer.summary=nil;peer.offset=0;peer.contactConfirmed=nil
    end
    local function RemovePeer(name,reason)
        local peer=self.peers[name]
        reason=reason or "peer-authority-lost"
        if reason~="incompatible-peer" and not (reason=="peer-session-changed" and peer and peer.stopped) then Failure(reason,name) end
        if peer then Disconnect(peer,reason,true) end
        ClearPeerWork(name);self.peers[name]=nil
        if options.connections then options.connections.Forget(name) end
        if self.recoveryPeer==name then self.recoveryPeer=nil end
        local receipts=self.receipts[name]
        for _,raid in pairs(receipts or emptyValues) do for _,ranges in pairs(raid) do self.receiptRanges=self.receiptRanges-Count(ranges) end end
        self.receipts[name]=nil
    end
    local function RetireSession(name,session)
        if not self.retiredSessions[name] and CountMap(self.retiredSessions)>=Sync.limits.peers then
            for old in pairs(self.retiredSessions) do if not self.peers[old] then self.retiredSessions[old]=nil;break end end
        end
        local retired=self.retiredSessions[name] or {};self.retiredSessions[name]=retired
        if Count(retired)>=8 then table.remove(retired,1) end
        table.insert(retired,session)
    end
    local function HasPendingDelivery(peer)
        -- Inventory alone may be filtered by the receiver's per-raid opt out.
        -- Only a requested delivery can stall or keep the transport awake.
        for _,progress in pairs(peer.advertised or emptyValues) do if progress.transferring then return true end end
        return false
    end
    local function PeerBusy(peer)
        local name=peer.name
        if HasPendingDelivery(peer) or peer.completionPending and next(peer.completionPending)
            or peer.historySent and peer.historySent.done<peer.historySent.total
            or peer.historyPlan and peer.historyPlan.done<peer.historyPlan.total
            or peer.needsSummary or self.request and self.request.peer==name or self.outgoing and self.outgoing.target==name
            or self.encoding and self.encoding.target==name then return true end
        for _,queued in ipairs(self.outbox) do if queued.target==name then return true end end
        for _,queued in ipairs(self.exports) do if queued.peer==name then return true end end
        for _,queued in ipairs(self.decodes) do if queued.sender==name then return true end end
        for _,queued in pairs(self.incoming) do if queued.sender==name then return true end end
        if peer.summary then
            local missing=self.journal.GetMissingRanges(self.db,peer.summary,1)
            if missing and (missing[1] or peer.summary.nextOffset) then return true end
        end
        return false
    end
    local function Confirm(sender,sent)
        local peers=self.receipts[sender] or {};self.receipts[sender]=peers
        local raid=peers[sent.raidId] or {};peers[sent.raidId]=raid
        local ranges=raid[sent.origin] or {};raid[sent.origin]=ranges
        local value=sent.sequence;local position=1
        while ranges[position] and ranges[position][2]<value-1 do position=position+1 end
        local range=ranges[position]
        local already=range and range[1]<=value and range[2]>=value
        if range and range[1]<=value+1 then
            range[1]=math.min(range[1],value);range[2]=math.max(range[2],value)
            local following=ranges[position+1]
            if following and following[1]<=range[2]+1 then range[2]=following[2];table.remove(ranges,position+1);self.receiptRanges=self.receiptRanges-1 end
        elseif self.receiptRanges<512 then table.insert(ranges,position,{value,value});self.receiptRanges=self.receiptRanges+1 end
        self.statusDirty=true
        return not already
    end
    local function ValidateSummary(summary)
        if type(summary)~="table" or summary.schema~=self.journal.schema or type(summary.entries)~="table"
            or Count(summary.entries)>Sync.limits.summary or not Integer(summary.total,9007199254740991)
            or (summary.nextOffset~=nil and not Integer(summary.nextOffset,9007199254740991)) then return false end
        for key,entry in pairs(summary.entries) do
            if not Integer(key,Count(summary.entries)) or key<1 or type(entry)~="table" or not Text(entry.raidId,300)
                or not Text(entry.origin,256) or not Integer(entry.first,9007199254740991) or entry.first<1
                or not Integer(entry.last,9007199254740991) or entry.last<entry.first
                or not Integer(entry.high,9007199254740991) or entry.high<entry.last
                or entry.state~=nil and type(entry.state)~="boolean" then return false end
        end
        return true
    end
    local function Dependency(operation,peer,restore,priority)
        local owner=self.dependencies[operation.id]
        if owner then owner.waitingFor={} end
        for _,change in ipairs(operation.changes or emptyValues) do
            for _,id in ipairs(change.bases or (change.base and {change.base} or emptyValues)) do
                local known=self.journal.GetOperation(self.db,id)
                if not known or (restore and known.compacted) then
                    if CountMap(self.dependencies)>=128 and not self.dependencies[id] then return false,"dependency-limit" end
                    local previous=self.dependencies[id]
                    self.dependencies[id]={peer=peer,raidId=operation.raidId,priority=priority or previous and previous.priority,waitingFor=previous and previous.waitingFor}
                    if owner then owner.waitingFor[id]=true end
                end
            end
        end
        if self.journal.GetMissingDependencies then
            local missing,reason=self.journal.GetMissingDependencies(self.db,operation)
            if not missing then return false,reason end
            for _,id in ipairs(missing) do
                if CountMap(self.dependencies)>=128 and not self.dependencies[id] then return false,"dependency-limit" end
                self.dependencies[id]=self.dependencies[id] or {peer=peer,raidId=operation.raidId,priority=priority}
                if owner then owner.waitingFor[id]=true end
            end
        end
        return true
    end
    local function CancelWire(target,request,transfer)
        if request then Control(table.concat({"X",target,self.session,tostring(transfer or 0),tostring(request)},"~")) end
    end
    local function CancelExports(name,request,raidId)
        for id,export in pairs(self.stateExports or emptyValues) do
            local waiter=export.waiters[name]
            if waiter and (not request or waiter.request==request) and (not raidId or export.raidId==raidId) then export.waiters[name]=nil end
            if export.job and not next(export.waiters) then self.stateExports[id]=nil end
        end
        for _,export in pairs(self.stateCache or emptyValues) do
            local waiter=export.waiters[name]
            if waiter and (not request or waiter.request==request) and (not raidId or export.raidId==raidId) then export.waiters[name]=nil end
        end
        for _,field in ipairs(streamFields) do
            local work=self[field]
            if work and work.target==name and (not request or work.responseRequest==request) and (not raidId or WorkRaid(work)==raidId) then
                if work.id then self.sentOperations[work.id]=nil end
                CancelWire(name,work.responseRequest,work.id);self[field]=nil
            end
        end
        for index=Count(self.exports),1,-1 do local work=self.exports[index]
            if work.peer==name and (not request or work.request==request) and (not raidId or WorkRaid(work)==raidId) then
                CancelWire(name,work.request);table.remove(self.exports,index)
            end
        end
        for index=Count(self.outbox),1,-1 do local work=self.outbox[index]
            if work.target==name and (not request or work.payload.request==request) and (not raidId or WorkRaid(work)==raidId) then
                CancelWire(name,work.payload.request);table.remove(self.outbox,index)
            end
        end
    end
    local function ForgetAdvertisement(peer,id)
        for key,summary in pairs(peer.liveSummaries or emptyValues) do
            local remove=key==id
            for _,entry in ipairs(summary.entries or emptyValues) do if entry.raidId==id then remove=true;break end end
            if remove then peer.liveSummaries[key]=nil end
        end
        if peer.summary then
            for index=Count(peer.summary.entries),1,-1 do
                if peer.summary.entries[index].raidId==id then
                    table.remove(peer.summary.entries,index)
                    missingBySummary[peer.summary]=nil
                end
            end
        end
        if peer.inventory and peer.inventory.raids then peer.inventory.raids[id]=nil end
        if peer.advertised then peer.advertised[id]=nil end
        if peer.snapshotProgress and peer.snapshotProgress.raidId==id then peer.snapshotProgress=nil end
        if peer.completionPending then peer.completionPending[id]=nil end
        if peer.dirtyRaids then peer.dirtyRaids[id]=nil end
        if peer.csrTips then peer.csrTips[id]=nil end
        if peer.urgentRanges then for key,range in pairs(peer.urgentRanges) do if range.raidId==id then peer.urgentRanges[key]=nil end end end
        if peer.deltaCursors then peer.deltaCursors[id]=nil end
        if peer.deltaSnapshots then peer.deltaSnapshots[id]=nil end
        if peer.redirty then peer.redirty[id]=nil end
    end
    local function ApplyIncomingOperation(peer,payload,receiptId,receiptSession,request,validated)
            local operation=payload.operation
            if type(operation)~="table" or not Authority(operation.author) then return Reject("unauthorized-original-author",peer.name) end
            if request.payload.type=="operation-request" then
                if request.payload.id~=operation.id then return Reject("unexpected-operation",peer.name) end
            elseif request.payload.type=="range-request" then
                local wanted=request.payload
                if operation.raidId~=wanted.raidId or operation.origin~=wanted.origin or not Integer(operation.sequence,9007199254740991)
                    or operation.sequence<wanted.first or operation.sequence>wanted.last then return Reject("operation-outside-range",peer.name) end
            elseif request.payload.type~="broadcast" then return Reject("unexpected-operation",peer.name) end
            if not Allowed(operation.raidId) then return true,"raid-sync-disabled" end
            if not validated then
                local prepared,failure,needsDependencies=operations.Prepare(operation,payload.checkpoint,self.scope,peer.name)
                if needsDependencies then
                    local ok,reason=Dependency(operation,peer.name,failure=="checkpoint-required",request.priority)
                    if not ok then return Reject(reason,peer.name) end
                    return true,"dependency-pending"
                end
                if not prepared then return Reject(failure,peer.name) end
                operation=prepared
            end
            local applied,reason=operations.Apply(operation,payload.checkpoint)
            if not applied then
                if reason=="reconciliation-pending" then
                    self.pendingApplications=self.pendingApplications or {}
                    for _,pending in ipairs(self.pendingApplications) do if pending.payload.operation.id==operation.id then return true,"reconciliation-pending" end end
                    local bytes=self.dispatchBytes or 262144
                    local maximum=Sync.limits.bufferBytes-(request.priority>1 and self.codec.limits.bytes or 0)
                    if Count(self.pendingApplications)>=16 or (self.pendingBytes or 0)+bytes>maximum then peer.needsSummary=true;peer.offset=0;self.statusDirty=true;return true,"apply-backpressure" end
                    table.insert(self.pendingApplications,{peer=peer.name,session=peer.session,payload={operation=operation,checkpoint=payload.checkpoint},receiptId=receiptId,receiptSession=receiptSession,request=request,bytes=bytes})
                    self.pendingBytes=(self.pendingBytes or 0)+bytes;return true,"reconciliation-pending"
                end
                if reason=="missing-dependency" or reason=="checkpoint-required" then
                    local ok,failure=Dependency(operation,peer.name,reason=="checkpoint-required",request.priority)
                    if not ok then return Reject(failure,peer.name) end
                    return true,"dependency-pending"
                end
                return Reject(reason,peer.name)
            end
            self.dependencies[operation.id]=nil
            self.catchupCandidates[operation.raidId]=true
            self.lastError=nil;self.lastErrorMessage=nil
            -- A validated complete export also proves that this source held the
            -- same operation in RAM when it sent it; no disk claim is inferred.
            Confirm(peer.name,{raidId=operation.raidId,origin=operation.origin,sequence=operation.sequence})
            if receiptId then Control(table.concat({"R",peer.name,receiptSession,receiptId},"~")) end
            if reason=="duplicate" then self.stats.duplicates=self.stats.duplicates+1
            else
                self.stats.applied=self.stats.applied+1
                self.importCounts=self.importCounts or {};self.importCounts[operation.raidId]=(self.importCounts[operation.raidId] or 0)+1
                if peer.recoveryUsed and self.catchup[operation.raidId] then peer.receivedDuringRecovery=operation.raidId end
                if reason=="conflict" then self.stats.conflicts=self.stats.conflicts+1 end
                local source=self.stateSources and self.stateSources[operation.raidId]
                if source and source.historyPending and self.journal.GetStateStatus(self.db,operation.raidId).historyComplete then
                    source.historyPending=nil
                end
                operations.Publish(operation,reason,peer.name,self.scope)
                if request.payload.history and options.onRaidTransfer then
                    request.historyReceived=(request.historyReceived or 0)+1
                    if not request.historyReported or request.historyDone then
                        request.historyReported=true;self:ReportHistoryReceived(request)
                    end
                end
                -- The supplying officer already has this operation. Advertise
                -- the received range once to other peers, not back to its source
                -- after every operation (which would trigger inventory echoes).
                self.generation=self.generation+1
                for name,other in pairs(self.peers) do if name~=peer.name then
                    peer.relayRaids=peer.relayRaids or {};peer.relayRaids[operation.raidId]=true
                    local advertised=other.advertised and other.advertised[operation.raidId]
                    if advertised then advertised.activity=Now() end
                end end
            end
            return true,reason
    end
    local function StateRequest(peer,payload)
        if not StateEnabled() or not Text(payload.raidId,300) or not Integer(payload.offset,131072) then return Reject("invalid-state-request",peer.name) end
        if payload.token~=nil and not Text(payload.token,300) then return Reject("invalid-state-token",peer.name) end
        if not Allowed(payload.raidId) then Queue(peer.name,{type="done",request=payload.request,missing=true},1);return true end
        if self.journal.GetEndedRemovalInventory and self.journal.GetEndedRemovalInventory(self.db,payload.raidId) then
            Dirty(peer,payload.raidId)
            Hello(peer.name)
            if not Queue(peer.name,{type="state-reset",request=payload.request,raidId=payload.raidId},1) then return self:ReplyBusy(peer,payload.request) end
            return true,"snapshot-removed"
        end
        self:AcceptReceiveProgress(peer,payload)
        local priority=Priority(payload.raidId)
        if not Runnable(priority,payload.raidId) then return self:ReplyDeferred(peer,payload) end
        self.stateExports=self.stateExports or {};self.stateCache=self.stateCache or {}
        local export=payload.token and self.stateCache[payload.token] or self.stateExports[payload.raidId]
        local status=self.journal.GetStateStatus(self.db,payload.raidId)
        if export and not payload.token and export.revision~=status.revision then export=nil;self.stateExports[payload.raidId]=nil end
        if payload.token and (not export or export.raidId~=payload.raidId) then
            Queue(peer.name,{type="state-reset",request=payload.request,raidId=payload.raidId},1);return true,"state-expired"
        end
        if not export then
            if CountMap(self.stateExports)>=2 then
                local oldest
                for id,held in pairs(self.stateExports) do if held.result and not next(held.waiters) and (not oldest or held.activity<self.stateExports[oldest].activity) then oldest=id end end
                if not oldest and priority<=1 then
                    for id,held in pairs(self.stateExports) do if held.priority>priority then oldest=id;break end end
                end
                if oldest then
                    for name,waiter in pairs(self.stateExports[oldest].waiters) do Queue(name,{type="state-reset",request=waiter.request,raidId=oldest},1) end
                    self.stateExports[oldest]=nil
                else return self:ReplyBusy(peer,payload.request) end
            end
            local job,reason=self.journal.BeginStateExport(self.db,payload.raidId,{dependencies=options.stateDependencies})
            if not job then
                if reason=="state-source-incomplete" or reason=="reconciliation-pending" then return self:ReplyBusy(peer,payload.request) end
                return Reject(reason,peer.name)
            end
            export={raidId=payload.raidId,raidName=self:ReadLocalRaidLabel(payload.raidId),priority=priority,job=job,revision=status.revision,waiters={},subscribers={},activity=Now()};self.stateExports[payload.raidId]=export
        end
        export.subscribers=export.subscribers or {};export.subscribers[peer.name]=peer.session
        export.waiters[peer.name]={request=payload.request,offset=payload.offset,token=payload.token,session=peer.session}
        export.activity=Now()
        local advertised=peer.advertised and peer.advertised[payload.raidId]
        if advertised then
            -- The same snapshot remains active while the receiver stages a page
            -- and prepares its request for the next one. Its request proves
            -- the raid is known even if a newer inventory is still queued.
            advertised.transferring=true;advertised.sent=true;advertised.transferKind="snapshot";advertised.activity=export.activity
            advertised.snapshotToken=export.result and export.result.manifest.token
        end
        if payload.offset==0 then RaidTransfer(peer.name,payload.raidId,"send","snapshot") end
        return true
    end
    local function StatePage(peer,payload,request,owned)
        if not StateEnabled() or request.payload.type~="state-request" or payload.raidId~=request.payload.raidId
            or not Text(payload.token,300) or not Integer(payload.offset,131072) or payload.offset~=request.payload.offset
            or type(payload.entries)~="table" or Count(payload.entries)>statePageEntries or type(payload.last)~="boolean" then return Reject("invalid-state-page",peer.name) end
        if not Allowed(payload.raidId) then DropRequest(request);return true,"raid-sync-disabled" end
        local current=self.stateImport
        if current and current.peer==peer.name and current.session==peer.session and current.token==payload.token then
            if payload.offset<current.offset or self.stateDelivery and payload.offset==current.offset then
                DropRequest(request);return true,"duplicate-state-page"
            end
        end
        if payload.offset==0 then
            if current and current.raidId~=payload.raidId then DropRequest(request);return true,"state-import-busy" end
            if type(payload.manifest)~="table" or payload.manifest.raidId~=payload.raidId or payload.manifest.token~=payload.token then return Reject("invalid-state-manifest",peer.name) end
            local job,reason=operations.BeginStateImport(payload.manifest,Authority,self.scope,peer.name)
            if not job then
                if reason=="state-frontier-stale" then
                    DropRequest(request);CancelStateImport({peer=peer.name,raidId=payload.raidId,token=payload.token})
                    StaleState(peer,payload.raidId,payload.token);return true,"state-retry"
                end
                return Reject(reason,peer.name)
            end
            current={job=job,raidId=payload.raidId,token=payload.token,peer=peer.name,session=peer.session,offset=0,priority=request.priority};self.stateImport=current
            self.stateSources=self.stateSources or {};self.stateSources[payload.raidId]={peer=peer.name,session=peer.session}
        end
        if not current or current.peer~=peer.name or current.session~=peer.session or current.token~=payload.token or current.offset~=payload.offset then return Reject("state-page-order",peer.name) end
        local count=Count(payload.entries)
        for index in pairs(payload.entries) do if not Integer(index,count) or index<1 then return Reject("invalid-state-page",peer.name) end end
        if payload.offset+count>current.job.expected or payload.last~=(payload.offset+count==current.job.expected) or count==0 and not payload.last then return Reject("invalid-state-page",peer.name) end
        if self.stateDelivery then return Reject("state-page-backpressure",peer.name) end
        if payload.leader~=nil and (not Text(payload.leader,96) or payload.broadcast and not payload.audience[payload.leader]) then return Reject("invalid-state-leader",peer.name) end
        if payload.offset==0 then current.raidName=InventoryRaidLabel(peer,payload.raidId) end
        current.leader=payload.leader;current.activity=Now();current.repair=nil
        self.stateDelivery={entries=payload.entries,count=count,last=payload.last,index=1,request=request,owned=owned};return true
    end
    local function Dispatch(peer,payload,receiptId,receiptSession,owned)
        if peer.blocked then return true,"blocked-peer" end
        if type(payload)~="table" or payload.scope~=self.scope then return Reject("invalid-message-scope",peer.name) end
        -- A surviving sender can still have chunks addressed to our previous
        -- client process. Request numbers alone restart at one after login.
        if not Text(payload.recipientSession,32) then return Reject("invalid-recipient-session",peer.name) end
        if payload.recipientSession=="*" then
            if payload.broadcast~=true or type(payload.audience)~="table" or CountMap(payload.audience)>Sync.limits.peers then return Reject("invalid-audience",peer.name) end
            for name,session in pairs(payload.audience) do if not Text(name,96) or not Session(session) then return Reject("invalid-audience",peer.name) end end
            if payload.audience[self.actor]~=self.session then return true,"other-recipient-session" end
        elseif payload.recipientSession~=self.session then return true,"stale-recipient-session" end
        if not Integer(payload.request,9007199254740991) or payload.request<1 then return Reject("invalid-request",peer.name) end
        local kind=payload.type
        local function Busy()
            return self:ReplyBusy(peer,payload.request)
        end
        if kind=="state-cancel" then
            if not Text(payload.raidId,300) or not Text(payload.token,300) then return Reject("invalid-state-cancel",peer.name) end
            local export=self.stateCache and self.stateCache[payload.token] or self.stateExports and self.stateExports[payload.raidId]
            if export and export.raidId==payload.raidId and (not export.result or export.result.manifest.token==payload.token) then
                export.waiters[peer.name]=nil;if export.subscribers then export.subscribers[peer.name]=nil end
                if export.job and not next(export.waiters) then self.stateExports[payload.raidId]=nil end
            end
            local progress=peer.snapshotProgress
            if progress and progress.token==payload.token and progress.raidId==payload.raidId then
                peer.snapshotProgress=nil;self.statusDirty=true
            end
            local advertised=peer.advertised and peer.advertised[payload.raidId]
            if advertised and advertised.transferKind=="snapshot" and advertised.snapshotToken==payload.token then
                advertised.transferring=nil;advertised.snapshotToken=nil;self.statusDirty=true
            end
            for _,queued in ipairs(self.outbox) do local body=queued.payload
                if body.type=="state-page" and body.token==payload.token and body.audience then
                    body.audience[peer.name]=nil;if body.requests then body.requests[peer.name]=nil end
                    local leaders={};for name in pairs(body.requests or emptyValues) do leaders[name]=body.audience[name] end
                    body.leader=Primary(leaders)
                end
            end
            for _,field in ipairs(streamFields) do local stream=self[field]
                if stream and stream.stateToken==payload.token and stream.audience and stream.audience[peer.name] and WorkRaid(stream)==payload.raidId then
                    if stream.id then CancelWire(peer.name,0,stream.id) end
                    local audience=CopyAudience(stream.audience);audience[peer.name]=nil;stream.audience=audience
                    if stream.ackPeer==peer.name then stream.ackPeer=Primary(audience);stream.ack=0;stream.sent=0;stream.activity=Now();stream.attempts=0;stream.rttSentAt=nil end
                    if not next(audience) then self[field]=nil end
                end
            end
            return true
        elseif kind=="state-request" then return StateRequest(peer,payload)
        elseif kind=="summary-request" then
            if not Integer(payload.offset,9007199254740991) then return Reject("invalid-summary-offset",peer.name) end
            if payload.offset==0 or not peer.snapshot then
                peer.csrRules=payload.csrRules==true
                local entries,failure=self.journal.GetSyncInventory(self.db,ActiveRaid(),Allowed,self.db.raidSyncPolicyRevision or 0)
                if not entries then return Reject(failure,peer.name) end
                peer.snapshot={entries=self:AdvertisedInventory(entries,peer),generation=self.generation}
            end
            local snapshot=peer.snapshot
            local summary={schema=self.journal.schema,entries={},total=Count(snapshot.entries)}
            for index=payload.offset+1,math.min(Count(snapshot.entries),payload.offset+Sync.limits.summary) do table.insert(summary.entries,snapshot.entries[index]) end
            if payload.offset+Count(summary.entries)<summary.total then summary.nextOffset=payload.offset+Count(summary.entries) end
            local failure
            if not summary then return Reject(failure,peer.name) end
            local previous=snapshot.entries[payload.offset]
            self:AttachSummaryLabels(summary,previous and previous.raidId)
            local queued=Queue(peer.name,{type="summary",request=payload.request,summary=summary,activeRaidId=ActiveRaid(),
                activeGeneration=snapshot.generation~=self.generation and self.generation or nil,
                drainingRaidId=self:LocalDrainingRaid(),generation=snapshot.generation,
                transferPlan=self.transferPlanning,historyProgressVersion=StateEnabled() and 1 or nil,
                csrRules=self:CSRRulesId() and true or nil,
                raiderVersion=payload.offset==0 and options.raiderVersion or nil,
                libVersion=payload.offset==0 and options.libVersion or nil},1)
            if not queued then return Busy() end
            if payload.offset==0 and options.connections then options.connections.Remember(self.scope,peer.name,payload) end
            peer.advertised=peer.advertised or {}
            for _,entry in ipairs(summary.entries) do
                if not peer.advertised[entry.raidId] and CountMap(peer.advertised)>=Sync.limits.progressRaids then return Reject("progress-raid-limit",peer.name) end
                local progress=peer.advertised[entry.raidId] or {confirmed=0};peer.advertised[entry.raidId]=progress
                if progress.generation~=snapshot.generation then progress.sent=nil end
                progress.generation=snapshot.generation;progress.activity=Now()
            end
            if not summary.nextOffset then peer.snapshot=nil end
            return true
        elseif kind=="caught-up" then
            if not Text(payload.raidId,300) or not Integer(payload.generation,9007199254740991) then return Reject("invalid-completion",peer.name) end
            if payload.history==true then self:AcceptHistoryProgress(peer,payload);return true end
            local progress=peer.advertised and peer.advertised[payload.raidId]
            if not progress or progress.generation~=payload.generation then return true,"stale-completion" end
            self:AcceptReceiveProgress(peer,payload)
            if progress.confirmed>0 or progress.transferKind=="snapshot" then self:MarkRecoveryProgress(peer) end
            if peer.snapshotProgress and peer.snapshotProgress.raidId==payload.raidId then peer.snapshotProgress=nil end
            peer.advertised[payload.raidId]=nil;self.statusDirty=true
            if options.onRaidDelivered then options.onRaidDelivered(peer.name,payload.raidId,progress.confirmed,progress.lastOperationId) end
            return true
        elseif kind=="range-request" then
            if not Text(payload.raidId,300) or not Text(payload.origin,256) or not Integer(payload.first,9007199254740991)
                or payload.first<1 or not Integer(payload.last,9007199254740991) or payload.last<payload.first
                or payload.last-payload.first>=Sync.limits.range then return Reject("invalid-range",peer.name) end
            if payload.planLast~=nil and (not Integer(payload.planLast,9007199254740991) or payload.planLast<payload.last
                or payload.urgent==true or payload.history==true) then return Reject("invalid-transfer-plan",peer.name) end
            if not Allowed(payload.raidId) then Queue(peer.name,{type="done",request=payload.request,missing=true},1);return true,"raid-sync-disabled" end
            local removals=self.journal.GetEndedRemovalInventory and self.journal.GetEndedRemovalInventory(self.db,payload.raidId)
            if removals then
                local matched
                for _,removal in ipairs(removals) do
                    if removal.origin==payload.origin and payload.first==removal.first and payload.last==removal.last then matched=true;break end
                end
                if not matched or payload.history or payload.planLast then return self:ReplyRemovedRange(peer,payload) end
            end
            if not payload.history then self:AcceptReceiveProgress(peer,payload) end
            if not Runnable(payload.history==true and 3 or payload.urgent==true and 0 or Priority(payload.raidId),payload.history==true and nil or payload.raidId) then
                return self:ReplyDeferred(peer,payload)
            end
            if Count(self.exports)>=(payload.urgent==true and Sync.limits.peers+8 or 8) then return Busy() end
            if payload.history then self:AcceptHistoryProgress(peer,payload) end
            local progress=not payload.history and peer.advertised and peer.advertised[payload.raidId];if progress then progress.transferring=true end
            local task={peer=peer.name,request=payload.request,raidId=payload.raidId,origin=payload.origin,
                cursor=payload.first,last=payload.last,history=payload.history,priority=payload.history==true and 3 or payload.urgent==true and 0 or Priority(payload.raidId)}
            if payload.planLast and self.transferPlanning then
                local previous=peer.replayPlan
                task.planLast=payload.planLast;task.generation=self.generation
                if previous and previous.generation==self.generation and previous.raidId==payload.raidId and previous.origin==payload.origin
                    and previous.last==payload.planLast and previous.first<=payload.first then
                    task.replay=true
                else
                    task.plan=self.journal.BeginRangeTransferPlan(self.db,payload.raidId,payload.origin,payload.first,payload.planLast,PreferSnapshot,payload.last)
                    task.snapshot=not task.plan
                end
            end
            table.insert(self.exports,task)
            if not task.plan and not task.snapshot then RaidTransfer(peer.name,payload.raidId,"send",payload.history and "history" or "updates") end
            return true
        elseif kind=="operation-request" then
            if not Text(payload.id,300) then return Reject("invalid-operation-request",peer.name) end
            local operation=self.journal.GetOperation(self.db,payload.id)
            if operation and Allowed(operation.raidId) then
                if Count(self.exports)>=(payload.urgent==true and Sync.limits.peers+8 or 8) then return Busy() end
                local progress=peer.advertised and peer.advertised[operation.raidId];if progress then progress.transferring=true end
                table.insert(self.exports,{peer=peer.name,request=payload.request,operation=operation,restore=true,priority=payload.urgent==true and 0 or Priority(operation.raidId)})
                RaidTransfer(peer.name,operation.raidId,"send","updates")
            else if not Queue(peer.name,{type="done",request=payload.request,missing=true},1) then return Busy() end end
            return true
        end
        if kind=="raid-summary" then
            if not Text(payload.raidId,300) or not ValidateSummary(payload.summary) or not Integer(payload.offset,9007199254740991) or not Integer(payload.generation,9007199254740991) then return Reject("invalid-summary",peer.name) end
            if payload.activeRaidId~=nil and not Text(payload.activeRaidId,300)
                or payload.drainingRaidId~=nil and not Text(payload.drainingRaidId,300)
                or payload.activeGeneration~=nil and not Integer(payload.activeGeneration,9007199254740991) then return Reject("invalid-active-raid",peer.name) end
            if not Allowed(payload.raidId) then return true,"raid-sync-disabled" end
            for _,entry in ipairs(payload.summary.entries) do if entry.raidId~=payload.raidId then return Reject("invalid-summary",peer.name) end end
            if payload.csrSequence~=nil or payload.csrOrigin~=nil then
                if not Integer(payload.csrSequence,9007199254740991) or not Text(payload.csrOrigin,256) then return Reject("invalid-summary",peer.name) end
                local covers
                for _,entry in ipairs(payload.summary.entries) do
                    if entry.origin==payload.csrOrigin and entry.first<=payload.csrSequence and entry.last>=payload.csrSequence then covers=true;break end
                end
                if not covers then return Reject("invalid-summary",peer.name) end
            end
            peer.liveSummaries=peer.liveSummaries or {}
            if not peer.liveSummaries[payload.raidId..":"..payload.offset] and CountMap(peer.liveSummaries)>=Sync.limits.progressRanges then return Reject("progress-raid-limit",peer.name) end
            peer.deltaCursors=peer.deltaCursors or {}
            if not peer.deltaCursors[payload.raidId] and CountMap(peer.deltaCursors)>=Sync.limits.progressRaids then return Reject("progress-raid-limit",peer.name) end
            local cursor=peer.deltaCursors[payload.raidId]
            if payload.offset==0 then
                if cursor and cursor.generation>payload.generation then return true,"stale-summary-page" end
                cursor={generation=payload.generation,offset=0,total=payload.summary.total};peer.deltaCursors[payload.raidId]=cursor
                for key,summary in pairs(peer.liveSummaries) do if summary.raidId==payload.raidId then peer.liveSummaries[key]=nil end end
            end
            if not cursor or cursor.generation~=payload.generation or cursor.offset~=payload.offset or cursor.total~=payload.summary.total then return true,"stale-summary-page" end
            if payload.summary.total>Sync.limits.progressRanges or payload.offset+Count(payload.summary.entries)>payload.summary.total
                or payload.summary.nextOffset and payload.summary.nextOffset~=payload.offset+Count(payload.summary.entries) then return Reject("invalid-summary-cursor",peer.name) end
            if payload.transferPlan==true then peer.transferPlan=true end
            local summary={schema=self.journal.schema,entries={},raidId=payload.raidId};peer.liveSummaries[payload.raidId..":"..payload.offset]=summary
            cursor.offset=cursor.offset+Count(payload.summary.entries)
            self:ReadActiveAdvertisement(peer,payload)

            payload.summary.generation=payload.generation
            peer.urgentRanges=peer.urgentRanges or {}
            for _,entry in ipairs(payload.summary.entries) do
                table.insert(summary.entries,entry)
                if Priority(entry.raidId)==1 then peer.urgentRanges[entry.raidId.."\031"..entry.origin]={raidId=entry.raidId,origin=entry.origin,first=entry.high,last=entry.high} end
            end
            if payload.csrSequence then
                peer.urgentRanges["csr:"..payload.raidId]={raidId=payload.raidId,origin=payload.csrOrigin,first=payload.csrSequence,last=payload.csrSequence}
            end
            summary.total=Count(summary.entries)
            local observed,failure=ObserveInventory(peer,payload.summary,payload.offset,true,self:ReadSummaryLabels(payload.summary))
            if not observed then return Reject(failure,peer.name) end
            peer.activeSessionCheckUntil=nil
            self.statusDirty=true;return true
        end
        if payload.broadcast and payload.requests then
            if type(payload.requests)~="table" or CountMap(payload.requests)>Sync.limits.peers then return Reject("invalid-state-requests",peer.name) end
            for name,id in pairs(payload.requests) do if not payload.audience[name] or not Integer(id,9007199254740991) or id<1 then return Reject("invalid-state-requests",peer.name) end end
            payload.request=payload.requests[self.actor]
        end
        local request=FindRequest(peer.name,payload.request)
        if kind=="state-page" and payload.broadcast then
            if not payload.requests or not payload.requests[self.actor] then request=nil end
            if not request then
                local current=self.stateImport
                if not current or current.peer~=peer.name or current.session~=peer.session or current.token~=payload.token or current.raidId~=payload.raidId then return true,"other-state-page" end
                if payload.offset~=current.offset or self.stateDelivery then
                    if type(payload.offset)=="number" and payload.offset>current.offset and not self.stateDelivery then current.repair=true end
                    return true,"other-state-page"
                end
                for _,field in ipairs(requestFields) do local held=self[field]
                    if held and held.peer==peer.name and held.payload.type=="state-request" and held.payload.raidId==payload.raidId and held.payload.offset==payload.offset then request=held;break end
                end
                request=request or {peer=peer.name,payload={type="state-request",raidId=payload.raidId,offset=payload.offset},priority=current.priority}
            end
        end
        if payload.broadcast==true and payload.type=="operation" then
            local id=type(payload.operation)=="table" and payload.operation.raidId
            request={payload={type="broadcast"},priority=(self:IsCSROperation(payload.operation) or Priority(id)==1) and 0 or Priority(id)}
        end
        if not request then return true,"stale-response" end
        request.activity=Now()
        if kind=="state-page" then return StatePage(peer,payload,request,owned)
        elseif kind=="state-reset" then
            if request.payload.type~="state-request" or payload.raidId~=request.payload.raidId then return Reject("invalid-state-reset",peer.name) end
            self.stateImport=nil;self.stateDelivery=nil;DropRequest(request);peer.cooldown=Now()+0.5;return true
        elseif kind=="deferred" then
            if payload.raidId~=request.payload.raidId then return Reject("invalid-deferred-raid",peer.name) end
            peer.deferredRaids=peer.deferredRaids or {};peer.deferredRaids[payload.raidId]=true;DropRequest(request);self.statusDirty=true;return true
        elseif kind=="summary" then
            if request.payload.type~="summary-request" or not ValidateSummary(payload.summary) then return Reject("invalid-summary",peer.name) end
            if payload.summary.nextOffset and (payload.summary.nextOffset<=request.payload.offset
                or payload.summary.nextOffset>payload.summary.total or Count(payload.summary.entries)==0) then return Reject("invalid-summary-cursor",peer.name) end
            if payload.activeRaidId~=nil and not Text(payload.activeRaidId,300)
                or payload.drainingRaidId~=nil and not Text(payload.drainingRaidId,300)
                or payload.activeGeneration~=nil and not Integer(payload.activeGeneration,9007199254740991) then return Reject("invalid-active-raid",peer.name) end
            if not Integer(payload.generation,9007199254740991) then return Reject("invalid-summary-generation",peer.name) end
            if request.payload.offset>0 and tostring(payload.generation)~=request.generation then
                peer.needsSummary=true;peer.offset=0;peer.inventory=nil;peer.summary=nil;DropRequest(request)
                if payload.generation>(tonumber(peer.generation) or 0) then peer.generation=tostring(payload.generation) end
                return true,"inventory-changed"
            end
            peer.generation=tostring(payload.generation)
            if payload.csrRules==true then peer.csrRules=true end
            if payload.transferPlan==true then peer.transferPlan=true end
            if payload.historyProgressVersion==1 then peer.historyProgressVersion=1 end
            local labels=self:ReadSummaryLabels(payload.summary)
            for index=Count(payload.summary.entries),1,-1 do if not Allowed(payload.summary.entries[index].raidId) then table.remove(payload.summary.entries,index) end end
            peer.summary=payload.summary;peer.needsSummary=false;DropRequest(request)
            local observed,failure=ObserveInventory(peer,payload.summary,request.payload.offset,nil,labels)
            if not observed then return Reject(failure,peer.name) end
            if request.payload.offset==0 and options.connections then options.connections.Remember(self.scope,peer.name,payload) end
            self:ReadActiveAdvertisement(peer,payload)
            self:CompletePeerRecovery(peer)
            return true
        elseif kind=="operation" then
            return ApplyIncomingOperation(peer,payload,receiptId,receiptSession,request)
        elseif kind=="done" then
            if request.payload.type=="summary-request" then return Reject("unexpected-done",peer.name) end
            if payload.snapshot~=nil then
                local id=request.payload.raidId
                if payload.snapshot~=true or payload.missing or not request.payload.planLast or id~=payload.raidId then
                    return Reject("unexpected-transfer-plan",peer.name)
                end
                local inventory=peer.inventory and peer.inventory.raids[id]
                if inventory and request.raidInventory==inventory
                    and request.raidGeneration==tostring(inventory.generation or peer.generation) then
                    inventory.transferSnapshot=request.raidGeneration
                end
                self.catchupCandidates[id]=true;DropRequest(request);return true
            end
            if payload.missing then
                peer.cooldown=Now()+Sync.limits.timeout
                if request.payload.id and self.dependencies[request.payload.id] then self.dependencies[request.payload.id].peer=nil end
            end
            if request.payload.raidId then self.catchupCandidates[request.payload.raidId]=true end
            if request.payload.history then request.historyDone=true;self:ReportHistoryReceived(request) end
            DropRequest(request);return true
        end
        return Reject("unknown-message",peer.name)
    end

    local activityOrder={paused=1,checking=2,queued=3,waiting=4,applying=5,sending=6,receiving=6,retrying=7}
    local function MarkOverallWork(work,direction,kind,pauseReason,name,phase)
        if pauseReason then
            if not work.pauseReason or pauseReason<work.pauseReason then work.pauseReason=pauseReason end
            work.pausedWork=work.pausedWork or {available=work.available}
            work=work.pausedWork
        end
        if direction=="receive" then work.receiving=true
        elseif direction=="send" then
            work.sending=true
            if kind~="history" and name then
                if work.sendPeer==nil then work.sendPeer=name elseif work.sendPeer~=name then work.sendPeer=false end
            end
        end
        if kind=="history" then work.history=true else work.current=true end
        if not pauseReason then
            work.moving=true
            if direction=="send" and (phase=="sending" or phase=="retrying") then
                work.sendingData=true
                if kind=="history" then work.sendingHistory=true else work.sendingCurrent=true end
            elseif direction=="receive" and phase=="receiving" then work.receivingData=true
            elseif direction=="receive" and phase=="applying" then work.applyingData=true end
        end
    end
    local function StatusActivities(raidId,overall)
        if not self.enabled or not next(self.peers) then return emptyValues end
        local activities={}
        local function Offer(name,id,phase,direction,priority,done,total,unit,retries,kind,overallPhase)
            if not name or (raidId and id~=raidId) then return end
            -- Incoming parts may arrive before the envelope identifies the contents.
            if not kind and direction=="receive" and priority==0 then kind="updates" end
            local pauseReason
            if priority then
                local runnable,reason
                if id and direction=="receive" and phase=="queued" then runnable,reason=self:RequestRunnable(self.peers[name],priority,id)
                else runnable,reason=Runnable(priority,id) end
                if not runnable then phase="paused";pauseReason=reason end
            end
            if overall and overall.available[name] then
                if phase=="checking" then overall.checking=true
                elseif direction and kind then MarkOverallWork(overall,direction,kind,pauseReason,name,overallPhase or phase)
                elseif direction=="receive" and (phase=="receiving" or phase=="applying") then
                    overall.unidentifiedReceive=overallPhase or phase
                end
            end
            local current=activities[name]
            if current and (activityOrder[current.phase]>activityOrder[phase] or current.phase==phase and (current.priority or 4)<=(priority or 4)) then return end
            local label=direction=="receive" and InventoryRaidLabel(self.peers[name],id) or nil
            activities[name]={phase=phase,raidId=id,raidName=label,direction=direction,priority=priority,done=done,total=total,unit=total and unit or nil,retries=retries,pauseReason=pauseReason,kind=kind}
        end
        local function SendActivity(target,work,phase)
            local kind=work.messageKind
            if kind=="summary" or kind=="summary-request" or kind=="raid-summary" then
                Offer(target,WorkRaid(work),"checking",nil,work.priority);return
            end
            if kind=="caught-up" or kind=="deferred" or kind=="state-reset" or (kind=="done" and work.transferKind~="history") or kind=="state-cancel"
                or kind=="state-request" or kind=="range-request" or kind=="operation-request" then return end
            local primary=not work.audience or target==work.ackPeer
            local confirmed=primary and (work.ack or 0) or (work.everSent or 0)
            local waiting=primary and work.total and work.everSent==work.total and confirmed<work.total
            if waiting and phase=="sending" then phase="waiting" end
            if (work.attempts or 0)>0 then phase="retrying" end
            Offer(target,WorkRaid(work),phase,"send",work.priority,work.total and confirmed,work.total,primary and "parts confirmed" or "parts sent",work.attempts,WorkKind(work),
                waiting and "sending" or phase)
        end
        for _,field in ipairs(streamFields) do
            local work=self[field]
            if work then
                local phase=work.total and work.everSent and "sending" or "queued"
                if work.audience then for name in pairs(work.audience) do SendActivity(name,work,phase) end
                else SendActivity(work.target,work,phase) end
            end
        end
        local importing=self.stateImport
        if importing then
            local delivery=self.stateDelivery
            Offer(importing.peer,importing.raidId,(delivery or importing.last) and "applying" or "queued",
                "receive",importing.priority,importing.offset+(delivery and math.min(delivery.index-1,delivery.count) or 0),importing.job.expected,"records staged",nil,"snapshot",
                importing.last and "applying" or "receiving")
        end
        for _,work in pairs(self.incoming) do
            if work.checking then Offer(work.sender,nil,"checking",nil,work.priority)
            else Offer(work.sender,work.statusRaidId,"receiving","receive",work.priority,work.received,work.total,"parts received",nil,work.transferKind) end
        end
        for _,work in ipairs(self.decodes) do
            if work.checking then Offer(work.sender,nil,"checking",nil,work.priority)
            else Offer(work.sender,work.statusRaidId or work.raidId,"applying","receive",work.priority,nil,nil,nil,nil,work.transferKind,"receiving") end
        end
        for _,work in ipairs(self.pendingApplications or emptyValues) do
            Offer(work.peer or work.sender,WorkRaid(work),"applying","receive",work.request.priority,nil,nil,nil,nil,WorkKind(work.request) or "updates")
        end
        for _,field in ipairs(requestFields) do
            local work=self[field]
            if work then
                local checking=work.payload.type=="summary-request"
                Offer(work.peer,WorkRaid(work),checking and "checking" or work.sent and "waiting" or "queued",not checking and "receive" or nil,work.priority,nil,nil,nil,nil,WorkKind(work))
            end
        end
        for _,work in ipairs(self.exports) do Offer(work.peer,WorkRaid(work),"queued","send",work.priority,nil,nil,nil,nil,WorkKind(work)) end
        for _,work in ipairs(self.outbox) do
            local body=work.payload
            local checking=body.type=="summary" or body.type=="summary-request" or body.type=="raid-summary"
            local id=WorkRaid(work)
            if checking then Offer(work.target,id,"checking",nil,work.priority)
            elseif id and body.type~="caught-up" and body.type~="deferred" and body.type~="state-reset" and body.type~="state-cancel"
                and body.type~="state-request" and body.type~="range-request" and body.type~="operation-request"
                and (body.type~="done" or work.transferKind=="history") then
                if body.audience then for name in pairs(body.audience) do Offer(name,id,"queued","send",work.priority,nil,nil,nil,nil,WorkKind(work)) end
                else Offer(work.target,id,"queued","send",work.priority,nil,nil,nil,nil,WorkKind(work)) end
            end
        end
        local function StateWaiters(exports)
            for _,work in pairs(exports or emptyValues) do
                for name in pairs(work.waiters) do Offer(name,work.raidId,"queued","send",work.priority,nil,nil,nil,nil,"snapshot") end
            end
        end
        StateWaiters(self.stateExports);StateWaiters(self.stateCache)
        for name,peer in pairs(self.peers) do
            local history=peer.historySent
            if history and history.done<history.total and Allowed(history.raidId) then
                Offer(name,history.raidId,"waiting","send",3,nil,nil,nil,nil,"history")
            end
            if overall or not activities[name] or activities[name].phase=="checking" or activities[name].phase=="paused" then
                for id,progress in pairs(peer.advertised or emptyValues) do
                    if progress.transferring then Offer(name,id,"waiting","send",Priority(id),nil,nil,nil,nil,progress.transferKind) end
                end
            end
        end
        for name,activity in pairs(activities) do
            if activity.direction=="receive" and not activity.raidId then
                -- Multicast parts can arrive before their envelope is decoded.
                -- Name the outstanding raid only when all sent requests agree.
                local requested
                for _,field in ipairs(requestFields) do
                    local request=self[field]
                    if request and request.sent and request.peer==name then
                        local id=WorkRaid(request)
                        if not id or requested and requested~=id then requested=nil;break end
                        requested=id
                    end
                end
                if requested then
                    activity.raidId=requested
                    activity.raidName=InventoryRaidLabel(self.peers[name],requested)
                end
            end
        end
        return activities
    end
    local function PeerAvailable(name,peer,now,presenceRevision)
        if not peer.connected or peer.blocked or peer.unavailable or peer.recovery and peer.recovery.probing or not Authority(name) then return false end
        if options.isOnline then return options.isOnline(name) or presenceRevision~=nil and peer.presenceRevision==presenceRevision end
        return now-(peer.seen or 0)<=120
    end
    function self:ResolveOverallPhase(status,work)
        if status.state~="syncing" then return end
        local phase
        if work.sendingData and (work.receivingData or work.applyingData) then phase="exchanging"
        elseif work.sendingData then phase="sending"
        elseif work.applyingData then phase="applying"
        elseif work.receivingData then phase="receiving"
        else
            local previous=self.overallPhase
            if previous and previous.direction==status.direction and previous.kind==status.kind then
                phase=previous.value=="applying" and "receiving" or previous.value
            else phase="preparing" end
        end
        status.phase=phase
        self.overallPhase=self.overallPhase or {}
        self.overallPhase.value=phase;self.overallPhase.direction=status.direction;self.overallPhase.kind=status.kind
    end
    function self:ResolveOverallProgress(status,work,run,pendingReceive)
        local direction=status.direction
        if status.phase=="sending" then direction="send"
        elseif status.phase=="receiving" or status.phase=="applying" then direction="receive"
        elseif status.phase=="exchanging" then direction="both" end
        if status.state=="syncing" then
            self.lastOverallDirection=direction
            self.lastOverallKind=work.sendingHistory and not work.sendingCurrent and direction=="send" and "history" or status.kind
            self.lastOverallPeer=work.sendPeer
        end
        local kind=status.kind
        local target=work.sendPeer
        if direction=="send" and target==nil and self.overallWork and self.overallWork.direction=="send" then target=self.overallWork.peer end
        if status.state=="up-to-date" then
            direction=self.lastOverallDirection;kind=self.lastOverallKind;target=self.lastOverallPeer
        end
        if kind=="history" or status.kind=="history" then
            local name,count
            for candidate in pairs(work.available) do name=candidate;count=(count or 0)+1 end
            if count==1 then
                local peer=self.peers[name]
                local history=direction=="send" and peer.historySent or direction=="receive" and peer.historyPlan
                if history and history.total>0 and (direction=="send" or history.measured and not history.capped) then
                    status.done=history.done;status.total=history.total;status.unit="raids"
                    return
                end
            end
            if status.state~="up-to-date" then return end
        elseif kind=="mixed" and status.state~="up-to-date" then return end
        if direction==nil and status.state=="interrupted" then return end
        if direction==nil and self.lastOverallDirection~="send" and run and run.done<run.total and pendingReceive then direction="receive" end
        if direction=="send" and kind~="history" and not (work.sendingHistory and not work.sendingCurrent) then
            local peer=target and self.peers[target]
            local report=peer and peer.receiveProgress
            if report then status.done=report.done;status.total=report.total;status.unit="raids" end
        elseif (direction=="receive" or direction==nil and status.state=="up-to-date") and run and run.total>0 and not run.capped
            and (kind~="history" or not run.finished or status.state=="up-to-date") then
            if not work.inventoryOpen then run.inventoryMeasured=true end
            if direction=="receive" or not pendingReceive then
                status.done=run.done;status.unit="raids"
                if run.inventoryMeasured then status.total=run.total end
            end
        end
    end
    function self:ResolveSnapshotProgress(status,work,activities)
        if status.state~="syncing" and status.state~="paused" then return end
        local running=status.state=="syncing"
        local direction=status.direction
        if status.phase=="sending" then direction="send"
        elseif status.phase=="receiving" or status.phase=="applying" then direction="receive" end
        local importing=self.stateImport
        if direction=="receive" and importing and work.available[importing.peer] then
            if running and not self:RequestRunnable(self.peers[importing.peer],importing.priority,importing.raidId) then return end
            local activity=activities[importing.peer]
            if activity and (running and activity.phase=="paused" or activity.raidId and activity.raidId~=importing.raidId
                or activity.kind and activity.kind~="snapshot") then return end
            local delivery=self.stateDelivery
            local done=importing.offset+(delivery and math.min(delivery.index-1,delivery.count) or 0)
            if importing.job.expected>0 then
                status.transfer={kind="snapshot",direction="receive",raidId=importing.raidId,peer=importing.peer,
                    raidName=importing.raidName or activity and activity.raidName,done=done,total=importing.job.expected,unit="entries"}
            end
        elseif direction=="send" and work.sendPeer then
            local peer=self.peers[work.sendPeer]
            local progress=peer and peer.snapshotProgress
            local activity=activities[work.sendPeer]
            local export=progress and self.stateCache and self.stateCache[progress.token]
            if export and export.subscribers[work.sendPeer]==peer.session and export.result.manifest.entries>0
                and (not running or Runnable(export.priority,export.raidId))
                and (not activity or (not running or activity.phase~="paused") and
                    (not activity.raidId or activity.raidId==export.raidId) and (not activity.kind or activity.kind=="snapshot")) then
                status.transfer={kind="snapshot",direction="send",raidId=export.raidId,peer=work.sendPeer,
                    raidName=export.raidName,done=progress.offset,total=export.result.manifest.entries,unit="entries"}
            end
        end
    end
    function self:ResolveSendRecipients(status,available)
        if status.state~="syncing" or status.phase~="sending" and status.phase~="exchanging" then return end
        local stream=self.outgoing
        if stream and stream.everSent and WorkKind(stream) and Runnable(stream.priority,self:DataRaid(stream)) then
            if stream.audience then
                local names={}
                for name,session in pairs(stream.audience) do
                    if available[name] and self.peers[name].session==session then table.insert(names,name) end
                end
                if names[1] then
                    table.sort(names)
                    status.sendRecipient=names[1]
                    status.sendRecipientCount=Count(names)
                    status.sendRecipients=table.concat(names,", ")
                end
            elseif available[stream.target] then status.sendRecipient=stream.target end
        elseif status.transfer and status.transfer.direction=="send" then status.sendRecipient=status.transfer.peer end
    end
    function self:GetOverallStatus()
        local now=Now()
        local directory=DirectoryReady()
        local combat=Value(options.inCombat)==true
        local background=not options.backgroundAllowed or Value(options.backgroundAllowed)==true
        local presenceRevision=options.presenceRevision and options.presenceRevision()
        local cache=self.overallCache
        if cache and cache.revision==self.revision and cache.directory==directory and cache.combat==combat
            and cache.background==background and cache.presenceRevision==presenceRevision and now<cache.expires then
            return cache.status,cache.activities
        end
        local status,activities={},emptyValues
        local expires=now+1
        if not self.enabled then status.state=self.reason=="send-failed" and "error" or "disabled"
        elseif self.lastErrorGlobal and self.lastError then status.state="error"
        elseif not directory or self.pausedAt then status.state="paused";status.pauseReason="directory-not-ready"
        else
            local work={available={}}
            local available,interrupted=0,nil
            for name,peer in pairs(self.peers) do
                if PeerAvailable(name,peer,now,presenceRevision) then
                    available=available+1;work.available[name]=true
                    if peer.needsSummary or peer.inventory and peer.inventory.openRaid and not peer.inventory.complete then work.inventoryOpen=true end
                    if work.inventoryOpen or peer.snapshot then work.checking=true end
                    if not options.isOnline then
                        expires=math.min(expires,(peer.seen or 0)+120.001)
                    end
                elseif peer.recovery and peer.recovery.probing then work.checking=true
                elseif peer.interrupted and (not interrupted
                    or (peer.interruptedRevision or 0)>(interrupted.interruptedRevision or 0)) then interrupted=peer end
            end
            activities=StatusActivities(nil,work)
            for name in pairs(work.available) do
                local peer=self.peers[name]
                local inventory=peer.inventory and peer.inventory.raids or emptyValues
                if next(self.catchup) then
                    for id,entry in pairs(inventory) do
                        if self.catchup[id] and Allowed(id) and next(entry.ranges) then
                            local _,reason=self:RequestRunnable(peer,Priority(id),id)
                            MarkOverallWork(work,"receive","current",reason)
                        end
                    end
                end
                local history=peer.historyActive
                if history and Allowed(history.raidId) then
                    local _,reason=self:RequestRunnable(peer,3,history.raidId)
                    MarkOverallWork(work,"receive","history",reason)
                elseif peer.historyPlan and peer.historyPlan.done<peer.historyPlan.total then
                    local _,reason=Runnable(3,nil)
                    MarkOverallWork(work,"receive","history",reason)
                end
            end
            for id,source in pairs(self.stateSources or emptyValues) do
                if source.historyPending and work.available[source.peer] and Allowed(id) then
                    local _,reason=self:RequestRunnable(self.peers[source.peer],3,id)
                    MarkOverallWork(work,"receive","history",reason)
                end
            end
            if self.deferredOffers and available>0 then
                local _,reason=Runnable(3,nil)
                if reason then MarkOverallWork(work,"send",self.deferredOffers,reason) end
            end
            if work.unidentifiedReceive and work.pauseReason and not (work.sendingData or work.receivingData or work.applyingData) then
                MarkOverallWork(work,"receive","current",nil,nil,work.unidentifiedReceive)
            end
            local pendingReceive=next(self.catchup)~=nil
            local run=self.syncRun
            if work.moving then status.state="syncing"
            elseif work.pauseReason then status.state="paused";status.pauseReason=work.pauseReason
            elseif work.checking then
                if self.overallWork or run and not run.finished then status.state="syncing"
                else status.state="checking" end
            elseif interrupted then
                status.state="interrupted";status.reasonLabel=interrupted.interruptedLabel;status.message=interrupted.interruptedMessage
            elseif pendingReceive or available==0 then
                status.state="waiting";status.pauseReason=pendingReceive and "officer-unavailable" or "no-officer"
            else status.state="up-to-date" end
            if status.state=="paused" then
                work.pausedWork.inventoryOpen=work.inventoryOpen
                work=work.pausedWork
            end
            status.kind=work.history and (work.current and "mixed" or "history") or work.current and "current" or nil
            status.direction=work.receiving and (work.sending and "both" or "receive") or work.sending and "send" or nil
            if status.state=="syncing" and not status.kind and self.overallWork then
                status.kind=self.overallWork.kind;status.direction=self.overallWork.direction
            end
            self:ResolveOverallPhase(status,work)
            self:ResolveOverallProgress(status,work,run,pendingReceive)
            self:ResolveSnapshotProgress(status,work,activities)
            self:ResolveSendRecipients(status,work.available)
        end
        self.overallCache={revision=self.revision,directory=directory,combat=combat,background=background,
            presenceRevision=presenceRevision,expires=expires,status=status,activities=activities}
        return status,activities
    end

    function self:GetStatus(raidId)
        local peers,available,confirmed,interrupted={},0,0,false
        local overall,globalActivities=self:GetOverallStatus()
        local activities=raidId and StatusActivities(raidId) or globalActivities
        local connectingCount,phase,phaseRank=0,"idle",0
        local interruptedPeer
        local paused=self.pausedAt~=nil or self.enabled and not DirectoryReady()
        local lastError
        if not raidId or self.lastErrorGlobal or self.lastErrorRaids and self.lastErrorRaids[raidId] then lastError=self.lastError end
        local hasError=lastError and lastError~="source-timeout" and lastError~="transfer-timeout" and lastError~="peer-session-changed" or false
        local confirmedNames={}
        for name,peer in pairs(self.peers) do
            -- A validated message is newer evidence than the cached roster it
            -- arrived against. Only a subsequent roster revision can override it.
            local witnessed=options.presenceRevision and peer.presenceRevision==options.presenceRevision()
            local stale=options.isOnline and not options.isOnline(name) and not witnessed
                or not options.isOnline and Now()-(peer.seen or 0)>120
            local authorized=Authority(name)
            local activity=activities[name]
            local reconnecting=peer.recovery and peer.recovery.probing
            local connecting=not raidId and not peer.blocked and not peer.unavailable and not stale and authorized
                and (reconnecting or not peer.connected and (activity~=nil or peer.needsSummary==true))
            local fresh=peer.connected and not reconnecting and not peer.blocked and not peer.unavailable and not stale and authorized
            local receipts=self.receipts[name]
            local received=fresh and receipts and (raidId and receipts[raidId] and next(receipts[raidId])~=nil or not raidId and next(receipts)~=nil) and true or false
            local requestedRaidCount=0
            if fresh then
                available=available+1
                local nextRaid,nextPause
                if self.enabled and not paused then
                    local inventory=peer.inventory and peer.inventory.raids or emptyValues
                    local id,entry
                    if raidId then id,entry=raidId,inventory[raidId] else id,entry=next(inventory) end
                    while entry do
                        if self.catchup[id] and next(entry.ranges) then
                            requestedRaidCount=requestedRaidCount+1
                            local _,reason=self:RequestRunnable(peer,Priority(id),id)
                            if not nextRaid or nextPause and not reason or (not nextPause)==(not reason) and id<nextRaid then nextRaid=id;nextPause=reason end
                        end
                        if raidId then break end
                        id,entry=next(inventory,id)
                    end
                    if not activity and nextRaid then
                        activity={phase=nextPause and "paused" or "queued",raidId=nextRaid,raidName=InventoryRaidLabel(peer,nextRaid),direction="receive",pauseReason=nextPause}
                    end
                    if not activity and not raidId and peer.needsSummary then activity={phase="checking"} end
                end
                local rank=activity and activityOrder[activity.phase] or 0
                if rank>phaseRank then phase=activity.phase;phaseRank=rank
                elseif rank==phaseRank and (phase=="sending" and activity.phase=="receiving" or phase=="receiving" and activity.phase=="sending") then phase="transferring" end
            else activity=nil end
            if connecting then connectingCount=connectingCount+1 end
            if received then confirmed=confirmed+1;table.insert(confirmedNames,name) end
            local failedHere=not raidId or peer.failureRaids and peer.failureRaids[raidId]
            local interruptedHere=not reconnecting and peer.interrupted and (not raidId or peer.interruptedRaids and peer.interruptedRaids[raidId])
            local blockedHere=peer.blocked and failedHere
            if interruptedHere then
                interrupted=true
                if authorized and not paused and (not interruptedPeer
                    or (peer.interruptedRevision or 0)>(interruptedPeer.interruptedRevision or 0)) then interruptedPeer=peer end
            end
            if blockedHere then hasError=true end
            local stoppedHere=peer.stopped and authorized and not paused
            local status=paused and "Checking officer access" or not authorized and "No officer access" or stoppedHere and "Sync turned off" or blockedHere and "Blocked" or interruptedHere and "Sync interrupted" or connecting and "Connecting" or peer.unavailable and "Unavailable" or stale and "Possibly stale"
                or activity and "Synchronizing" or received and "Received changes" or "Available"
            local syncState=stoppedHere and "stopped" or blockedHere and "error" or interruptedHere and "interrupted" or paused and "pending" or connecting and "pending" or not fresh and "offline" or activity and "pending" or "synced"
            local drainingId=not raidId and not peer.activeRaidId and DrainingRaid(peer) or nil
            table.insert(peers,{name=name,status=status,syncState=syncState,activeRaidId=peer.activeRaidId,drainingRaidId=drainingId,available=fresh,compatible=true,lastSeen=peer.seen,confirmed=received,activity=activity,requestedRaidCount=requestedRaidCount,
                 activeRaidName=InventoryRaidLabel(peer,peer.activeRaidId or drainingId),
                 inCurrentGroup=not raidId and fresh and not paused and options.isGroupMember and options.isGroupMember(name) or nil,
                 activeSessionPending=fresh and not paused and peer.activeSessionCheckUntil and Now()<peer.activeSessionCheckUntil and true or nil,
                 rtt=authorized and RoundTripSummary(peer) or nil,reasonLabel=stoppedHere and "Sync turned off" or interruptedHere and authorized and not paused and peer.interruptedLabel or nil,
                 message=stoppedHere and "This officer turned off raid synchronization."
                    or interruptedHere and (peer.interruptedMessage or "Sync interrupted. Stored changes are safe; retry when the officer is available.")
                    or received and "This officer holds some raid data. Check Synchro Log for individual deliveries." or blockedHere and "Received data was rejected. Retry after reviewing the cause." or nil})
        end
        for name,peer in pairs(self.incompatiblePeers) do
            if not self.peers[name] then table.insert(peers,{name=name,status="Incompatible",compatible=false,lastSeen=peer.seen,message="Version, data schema or guild scope differs."}) end
        end
        table.sort(peers,function(left,right) return left.name<right.name end)
        local historyPending=0
        for _,peer in pairs(self.peers) do for _,range in pairs(peer.historyRanges or emptyValues) do if not raidId or range.raidId==raidId then historyPending=historyPending+1 end end end
        local pending=Count(self.pendingApplications or emptyValues)+Count(self.outbox)+Count(self.exports)+Count(self.decodes)+Count(self.controls)+CountMap(self.incoming)
            +(self.request and 1 or 0)+(self.outgoing and 1 or 0)+(self.encoding and 1 or 0)+(self.announce and 1 or 0)
            +(self.backgroundRequest and 1 or 0)+(self.backgroundOutgoing and 1 or 0)+(self.backgroundEncoding and 1 or 0)
        if raidId then
            -- Unidentified chunks or an inventory check for another raid do not
            -- invalidate an already verified raid. Known frontiers own its state.
            pending=0
            for _,work in ipairs(self.pendingApplications or emptyValues) do if WorkRaid(work)==raidId then pending=pending+1 end end
            for _,message in ipairs(self.outbox) do local p=message.payload;if p.raidId==raidId or p.operation and p.operation.raidId==raidId then pending=pending+1 end end
            for _,task in ipairs(self.exports) do if task.raidId==raidId or task.operation and task.operation.raidId==raidId then pending=pending+1 end end
            if self.encoding and self.encoding.receipt and self.encoding.receipt.raidId==raidId then pending=pending+1 end
            local sent=self.outgoing and self.sentOperations[self.outgoing.id];if sent and sent.raidId==raidId then pending=pending+1 end
            if self.request and self.request.payload.raidId==raidId then pending=pending+1 end
            for _,field in ipairs({"backgroundRequest","backgroundOutgoing","backgroundEncoding"}) do if WorkRaid(self[field])==raidId then pending=pending+1 end end
        end
        local catching=0;for id in pairs(self.catchup) do if Allowed(id) and (not raidId or id==raidId) then catching=catching+1 end end
        pending=pending+catching
        for _,peer in pairs(self.peers) do
            for id,progress in pairs(peer.advertised or emptyValues) do if progress.transferring and (not raidId or id==raidId) then pending=pending+1 end end
            if peer.connected and not peer.unavailable and not peer.blocked then
                for id in pairs(peer.dirtyRaids or emptyValues) do if Allowed(id) and (not raidId or id==raidId) then pending=pending+1 end end
            end
        end
        local message,reasonLabel
        if raidId then reasonLabel=interruptedPeer and interruptedPeer.interruptedLabel
        elseif overall.state=="interrupted" then reasonLabel=overall.reasonLabel end
        if not self.enabled then message=messages[self.reason] or "Synchronization is stopped."
        elseif paused then message=messages["directory-not-ready"]
        elseif reasonLabel then message=raidId and interruptedPeer.interruptedMessage or overall.message
        elseif lastError and self.lastErrorMessage then message=self.lastErrorMessage
        elseif lastError and messages[lastError] then message=messages[lastError]
        elseif lastError then message="Received data was rejected. Review the blocked officer and retry."
        elseif available==0 then message=connectingCount>0 and "Connecting to another officer." or "Waiting for officers. Your raid is kept on this character."
        elseif phase=="checking" then message="Comparing available raid data."
        elseif phase=="paused" then message="Background synchronization is paused during raid activity."
        elseif phase=="queued" or phase=="waiting" then message="Waiting for the next transfer or officer confirmation."
        elseif phase~="idle" then message="Transferring raid updates."
        elseif confirmed>0 then table.sort(confirmedNames);message="Raid updates checked with "..table.concat(confirmedNames,", ")..". See Sync log for received changes."
        else message="No transfer is in progress." end
        return {enabled=self.enabled,localOnly=confirmed==0,compatible=available>0 or CountMap(self.incompatiblePeers)==0,reason=self.reason,reasonLabel=reasonLabel,message=message,
            historyPending=historyPending,stateReceiving=self.stateImport and self.stateImport.raidId or nil,lastError=lastError,interrupted=interrupted,hasError=hasError,paused=paused or nil,scope=self.scope,revision=self.revision,
            raidGroupPaused=raidId and self.enabled and not GroupAllows(raidId) or nil,
            peers=peers,peerCount=Count(peers),availableCount=available,connectingCount=connectingCount,phase=phase,overall=overall,confirmedCount=confirmed,pending=pending,queued=Count(self.outbox),receiving=CountMap(self.incoming),
             bufferBytes=self.bufferBytes,request=self.request and self.request.payload.type or nil,turbo=self.turbo:GetStatus(paused,available),
             throughput=self.throughput,
            sentBytes=self.stats.sentBytes,receivedBytes=self.stats.receivedBytes,applied=self.stats.applied,
            duplicates=self.stats.duplicates,conflicts=self.stats.conflicts,retries=self.stats.retries,rejected=self.stats.rejected}
    end
    function self:Start()
        if self.enabled then return Ready() end
        self.actor=Value(options.actor);self.scope=Value(options.scope)
        if type(self.db)~="table" or not self.journal or not self.codec or type(options.send)~="function" or type(options.now)~="function"
            or not Text(self.actor,96) or not Scope(self.scope) then Status("unavailable");return false,"unavailable" end
        if not DirectoryReady() then Status("directory-not-ready");return false,self.reason end
        if not Authority(self.actor) then Status("officer-authority-required");return false,self.reason end
        if self.db.raidSyncScope and self.db.raidSyncScope~=self.scope then Status("guild-scope-mismatch");return false,self.reason end
        local state,failure=self.journal.Ensure(self.db)
        if not state then Status(failure);return false,failure end
        self.db.raidSyncScope=self.scope
        self.db.raidSyncPendingFrontiers=self.db.raidSyncPendingFrontiers or {}
        if type(self.db.raidSyncPendingFrontiers)~="table" then Status("invalid-progress-state");return false,self.reason end
        self.catchupTargets=self.db.raidSyncPendingFrontiers;self.progressRanges=0;self.catchup={}
        if CountMap(self.catchupTargets)>Sync.limits.progressRaids then Status("progress-raid-limit");return false,self.reason end
        local retired={}
        for id,targets in pairs(self.catchupTargets) do
            if not Text(id,300) or type(targets)~="table" then Status("invalid-progress-state");return false,self.reason end
            for key,entry in pairs(targets) do
                if type(entry)~="table" or entry.raidId~=id or not Text(entry.origin,256) or not Integer(entry.first,9007199254740991)
                    or entry.first<1 or not Integer(entry.last,9007199254740991) or entry.last<entry.first
                    or key~=entry.origin.."\031"..entry.first..":"..entry.last then Status("invalid-progress-state");return false,self.reason end
            end
            if state.raids[id] and state.raids[id].tombstone then retired[id]=true
            else
                self.progressRanges=self.progressRanges+CountMap(targets)
                if Allowed(id) then self.catchup[id]=true end
            end
        end
        if self.progressRanges>Sync.limits.progressRanges then Status("progress-range-limit");return false,self.reason end
        for id,targets in pairs(self.catchupTargets) do
            if not retired[id] then self.progressRanges=self.progressRanges-CompactFrontiers(targets) end
        end
        local held=options.getPendingRaidIds and options.getPendingRaidIds() or {}
        for id,pending in pairs(held) do
            if pending then
                if state.raids[id] and state.raids[id].tombstone then retired[id]=true
                elseif Allowed(id) then self.catchup[id]=true end
            end
        end
        self.session=tostring(Value(options.session) or (math.floor(Now()*1000).."-"..math.random(1,999999)))
        self.starts=(self.starts or 0)+1
        if self.starts>1 then self.session=string.sub(self.session,1,20).."-r"..self.starts end
        if not Session(self.session) then Status("invalid-session");return false,self.reason end
        self.enabled=true;self.failureKey=nil;self.lastError=nil;self.lastErrorMessage=nil;self.lastTick=Now();self.tokens=Sync.limits.burst;self.discoveryRemaining=2;self.discoveryAt=Now()+3
        self.budgetRate=nil;self.normalTokens=self.tokens;self.lastServedNormal=nil
        local queued,reason=Hello()
        if not queued then self:Stop(reason);return false,reason end
        for id in pairs(retired) do
            self.catchupTargets[id]=nil
            if held[id] and options.onRetiredRaidPendingCleared then options.onRetiredRaidPendingCleared(id) end
        end
        Status("discovering");return true
    end
    function self:Stop(reason)
        if options.connections then options.connections.Reset() end
        self.enabled=false;self.peers={};self.incompatiblePeers={};self.outbox={};self.controls={};self.incoming={};self.completed={};self.decodes={};self.exports={}
        self.turbo:Reset();self.budgetRate=nil;self.lastServedNormal=nil
        self.dependencies={};self.sentOperations={};self.receipts={};self.receiptRanges=0;self.outgoing=nil;self.encoding=nil;self.request=nil;self.backgroundRequest=nil;self.backgroundOutgoing=nil;self.backgroundEncoding=nil;self.bufferBytes=0;self.discoveryAt=nil;self.announce=nil;self.deltaAt=nil;self.pausedAt=nil;self.pauseReason=nil;self.catchupCandidates={};self.importCounts=nil
        self.stateImport=nil;self.stateDelivery=nil;self.stateExports=nil;self.stateCache=nil;self.pendingApplications=nil;self.pendingBytes=0;self.stateCancels=nil;self.stateSources=nil
        self.syncRun=nil;self.overallCache=nil;self.overallWork=nil;self.overallPhase=nil
        self.lastOverallDirection=nil;self.lastOverallKind=nil;self.lastOverallPeer=nil
        self.recoveryPeer=nil;self.pathAnnouncementAt=nil
        missingBySummary=setmetatable({}, {__mode="k"})
        coverageJournal,coverageState,coverageOperations,coverageAnchors=nil,nil,nil,nil
        cachedMissingPages=0
        self:ClearThroughput()
        Status(reason or "disabled")
    end
    function self:StopByChoice()
        local authorize=options.authorizeNotice or options.authorize
        if self.enabled and next(self.peers) and DirectoryReady() and Value(options.scope)==self.scope
            and authorize and authorize(self.actor,self.scope) then
            -- One best-effort notice. Stopping never depends on the send budget, a reply or recovery.
            pcall(options.send,Sync.NOTICE_PREFIX,"STOP~"..self.session,"GUILD")
        end
        self:Stop("disabled")
    end
    function self:RefreshRaidPolicy(changedId)
        if not self.enabled then return true end
        self.overallCache=nil
        local disabled={};local cancelledImport
        for id in pairs(self.db.raidSyncDisabled or emptyValues) do if not Allowed(id) then disabled[id]=true end end
        if changedId and not Allowed(changedId) then disabled[changedId]=true end
        for id in pairs(disabled) do
            if self.stateImport and self.stateImport.raidId==id then cancelledImport=self.stateImport;self.stateImport=nil;self.stateDelivery=nil end
            if self.stateSources then self.stateSources[id]=nil end
            if self.stateExports then self.stateExports[id]=nil end
            for token,export in pairs(self.stateCache or emptyValues) do if export.raidId==id then self.stateCache[token]=nil end end
            for _,field in ipairs(streamFields) do local stream=self[field]
                if stream and stream.audience and WorkRaid(stream)==id then
                    for name in pairs(stream.audience) do if self.peers[name] then Control(table.concat({"X",name,self.session,stream.id or "0","0"},"~")) end end
                    self[field]=nil
                end
            end
            for index=Count(self.outbox),1,-1 do if self.outbox[index].target=="*" and WorkRaid(self.outbox[index])==id then table.remove(self.outbox,index) end end
            for _,field in ipairs(requestFields) do
                local request=self[field]
                if WorkRaid(request)==id then
                    local queued,failure=Control(table.concat({"C",request.peer,self.session,tostring(request.id)},"~"))
                    if not queued then return false,failure end
                    self[field]=nil
                end
            end
            for name,peer in pairs(self.peers) do
                CancelExports(name,nil,id);ForgetAdvertisement(peer,id);peer.snapshot=nil
                if peer.historyPlan and peer.historyPlan.raids[id] and not peer.historyPlan.finished then
                    peer.historyPlan.cancelled=true
                end
            end
            for index=Count(self.decodes),1,-1 do
                local decode=self.decodes[index]
                if WorkRaid(decode)==id then self.bufferBytes=self.bufferBytes-decode.bytes;table.remove(self.decodes,index) end
            end
            for key,transfer in pairs(self.incoming) do
                if transfer.statusRaidId==id then
                    -- Keep this transfer's identity while its cancellation
                    -- crosses the wire, so delayed fragments cannot reopen it.
                    self:RememberReceivedTransfer(key)
                    ReleaseIncoming(key)
                elseif not transfer.statusRaidId and WorkRaid(transfer)==id then ReleaseIncoming(key) end
            end
            for operation,dependency in pairs(self.dependencies) do if dependency.raidId==id then self.dependencies[operation]=nil end end
            self.catchup[id]=nil;self.catchupCandidates[id]=nil
            self.progressRanges=self.progressRanges-CountMap(self.catchupTargets[id] or {});self.catchupTargets[id]=nil
            for operation,sent in pairs(self.sentOperations) do if sent.raidId==id then self.sentOperations[operation]=nil end end
        end
        CancelStateImport(cancelledImport)
        if next(disabled) then self.syncRun=nil end
        -- Existing mixed inventory pages may reveal metadata, never private
        -- operation values. New requests rebuild their filtered inventory.
        for _,peer in pairs(self.peers) do peer.needsSummary=true;peer.offset=0;peer.inventory=nil;peer.summary=nil;peer.snapshot=nil end
        self.generation=self.generation+1;self.announce=true;self.statusDirty=true
        return true
    end
    function self:NotifyChanged(raidId,leaving)
        local ready,reason=Ready()
        if not ready and reason~="directory-not-ready" then return false end
        if raidId and not Allowed(raidId) then return true end
        self.overallCache=nil
        if leaving and options.backgroundAllowed and not Value(options.backgroundAllowed) then
            -- The editor closes before the next network tick. Keep the last
            -- group session eligible long enough to finish its publication.
            self.drainingRaidId=raidId;self.drainUntil=Now()+4*Sync.limits.timeout
        elseif ActiveRaid() and ActiveRaid()~=self.drainingRaidId then self.drainingRaidId=nil end
        local csrOperation
        if raidId and self.journal.GetLatestOperation then
            local operation=self.journal.GetLatestOperation(self.db,raidId)
            if operation and raidId~=self:CSRRulesId() and operation.author==self.actor and self.lastSharedOperation~=operation.id then
                local csr=self:IsCSROperation(operation)
                if csr then csrOperation=operation end
                local deletion=self:IsEmptySessionDeletion(operation)
                local queued=(deletion or GroupAllows(raidId)) and QueueShared({type="operation",operation=operation,raidId=raidId},
                    (deletion or csr or Priority(raidId)==1) and 0 or Priority(raidId),nil,deletion or csr)
                if queued then self.lastSharedOperation=operation.id end
            end
        end
        self.generation=self.generation+1
        -- New loot is not a reason to rediscover absent officers three times.
        -- A returning client announces itself; connected peers get one update.
        for _,peer in pairs(self.peers) do
            if peer.connected and not peer.unavailable and not peer.blocked then
                if raidId then
                    if raidId~=self:CSRRulesId() or peer.csrRules then
                        Dirty(peer,raidId)
                        if csrOperation then
                            peer.csrTips=peer.csrTips or {}
                            peer.csrTips[raidId]={origin=csrOperation.origin,sequence=csrOperation.sequence}
                        end
                    end
                else self.announce=true end
            end
        end
        for _,peer in pairs(self.peers) do for id,progress in pairs(peer.advertised or emptyValues) do if not raidId or id==raidId then progress.activity=Now() end end end
        return true
    end
    function self:RefreshSchedulingPolicy()
        self.overallCache=nil
        if options.backgroundAllowed and Value(options.backgroundAllowed) then self.drainingRaidId=nil end
        if self.deferredOffers then self.deferredOffers=nil;self.generation=self.generation+1;self.announce=true end
        return true
    end
    function self:Discover()
        if not Ready() then return false end
        self.overallCache=nil
        self.recoveryPeer=nil
        for _,peer in pairs(self.peers) do
            peer.failureKey=nil;peer.needsSummary=not peer.stopped;peer.offset=0;peer.cooldown=nil
            peer.unavailable=peer.stopped or nil;peer.blocked=nil;peer.interrupted=nil;peer.recovery=nil
            self:MarkRecoveryProgress(peer)
        end
        self.lastError=nil;self.lastErrorMessage=nil;self.statusDirty=true
        self.announce=true;self.discoveryRemaining=2;self.discoveryAt=Now()+3;return true
    end
    function self:Retry()
        if not self.enabled and self.reason=="send-failed" then return self:Start() end
        if not Ready() then return false,self.reason end
        local peers,run=self.peers,self.syncRun
        self:Stop("retrying")
        self.peers=peers;self.syncRun=run
        for _,peer in pairs(peers) do
            peer.summary=nil;peer.offset=0;peer.cooldown=nil;peer.unavailable=peer.stopped or nil;peer.blocked=nil;peer.interrupted=nil
            peer.failureKey=nil;peer.contactConfirmed=nil;peer.connected=false;peer.needsSummary=not peer.stopped
            peer.advertised=nil;peer.completionPending=nil;peer.inventory=nil;peer.liveSummaries=nil;peer.deltaCursors=nil;peer.urgentRanges=nil;peer.deltaSnapshots=nil;peer.dirtyRaids=nil;peer.redirty=nil;peer.historyActive=nil
            peer.receiveProgress=nil;peer.receiveProgressPacket=nil;peer.reportedReceiveProgress=nil
            peer.snapshotProgress=nil
            peer.historyPlan=nil;peer.historySent=nil
            peer.recovery=nil
            self:MarkRecoveryProgress(peer)
        end
        return self:Start()
    end
    local function ReceivePacket(prefix,text,channel,sender)
        if prefix~=Sync.PREFIX then return false,"other-prefix" end
        if not Ready() then return false,self.reason end
        -- Guild addon messages also return to their sender. This is not peer input.
        if channel=="GUILD" and sender==self.actor then return false,"self-echo" end
        if channel~="GUILD" or not Text(sender,96) or not Authority(sender) then return Reject("unauthorized-peer",sender) end
        if type(text)~="string" or string.len(text)>Sync.limits.packet then return Reject("packet-limit",sender) end
        local fields=Fields(text)
        if not fields then return Reject("invalid-packet",sender) end
        if fields[2]~=self.actor and fields[2]~="*" then
            -- GUILD transports share a single sender budget. Valid chunks to
            -- another recipient prove a selected source is working, not offline.
            local peer=self.peers[sender]
            local index,total=tonumber(fields[5]),tonumber(fields[6])
            if peer and fields[1]=="D" and Count(fields)==8 and string.sub(fields[3],1,string.len(peer.session)+1)==peer.session..":"
                and Integer(index,16384) and Integer(total,16384) then
                peer.seen=Now()
                for _,progress in pairs(peer.advertised or emptyValues) do progress.activity=Now() end
                if self.request and self.request.peer==sender then self.request.activity=Now() end
                if self.backgroundRequest and self.backgroundRequest.peer==sender then self.backgroundRequest.activity=Now() end
                local other=options.connections and self.peers[fields[2]]
                if peer.connected and not peer.unavailable and not peer.blocked and other and other.connected and not other.unavailable and not other.blocked
                    and string.sub(fields[3],string.len(peer.session)+2)==other.session and index>=1 and index<=total
                    and Text(fields[4],20) and Integer(tonumber(fields[7]),3) and string.len(fields[8])>0 and Authority(other.name) then
                    options.connections.Observe(sender,other.name,fields[4],total)
                end
            elseif options.connections and fields[1]=="A" and Count(fields)==5 then
                local other=self.peers[fields[2]]
                if other and fields[3]==other.session then
                    options.connections.Acknowledge(other.name,sender,fields[4],index)
                end
            end
            return false,"other-recipient"
        end
        self.stats.receivedBytes=self.stats.receivedBytes+string.len(text)+string.len(Sync.PREFIX);self.revision=self.revision+1
        if fields[1]=="H" then
            local scope=DecodeScope(fields[8])
            if Count(fields)~=8 or not Session(fields[3]) or tonumber(fields[4])~=Sync.protocol
                or tonumber(fields[5])~=self.journal.schema or tonumber(fields[6])~=Sync.policy
                or not Integer(tonumber(fields[7]),9007199254740991) or scope~=self.scope then
                if options.connections and scope==self.scope and Count(fields)==8 and Session(fields[3]) then
                    options.connections.Remember(self.scope,sender)
                end
                if self.peers[sender] then RemovePeer(sender,"incompatible-peer") end
                local incompatible=self.incompatiblePeers[sender]
                if incompatible then incompatible.seen=Now()
                elseif CountMap(self.incompatiblePeers)<Sync.limits.peers then self.incompatiblePeers[sender]={seen=Now()} end
                return Reject("incompatible-peer",sender)
            end
            self.incompatiblePeers[sender]=nil
            for _,session in ipairs(self.retiredSessions[sender] or emptyValues) do if session==fields[3] then return false,"stale-session" end end
            local peer=self.peers[sender]
            if peer and peer.stopped and peer.session==fields[3] then return false,"peer-stopped" end
            if peer and peer.session==fields[3] and (tonumber(peer.generation) or 0)>tonumber(fields[7]) then return false,"stale-generation" end
            if peer and peer.session and peer.session~=fields[3] then
                RetireSession(sender,peer.session)
                RemovePeer(sender,"peer-session-changed");peer=nil
            end
            local connected=not peer
            if not peer then
                if CountMap(self.peers)>=Sync.limits.peers then
                    local oldest
                    for name,candidate in pairs(self.peers) do
                        if (not candidate.connected or candidate.unavailable) and (not oldest or (candidate.seen or 0)<(self.peers[oldest].seen or 0)) then oldest=name end
                    end
                    if oldest then
                        ClearPeerWork(oldest)
                        for _,raid in pairs(self.receipts[oldest] or emptyValues) do for _,ranges in pairs(raid) do self.receiptRanges=self.receiptRanges-Count(ranges) end end
                        self.peers[oldest]=nil;self.receipts[oldest]=nil
                        if options.connections then options.connections.Forget(oldest) end
                    else return Reject("peer-limit",sender) end
                end
                peer={name=sender,offset=0};self.peers[sender]=peer
            end
            if peer.session~=fields[3] then
                for _,raid in pairs(self.receipts[sender] or emptyValues) do for _,ranges in pairs(raid) do self.receiptRanges=self.receiptRanges-Count(ranges) end end
                self.receipts[sender]=nil
                peer.transferPlan=nil;peer.replayPlan=nil
            end
            if peer.session~=fields[3] or peer.generation~=fields[7] or peer.unavailable or not peer.connected then
                peer.needsSummary=true;peer.offset=0;peer.inventory=nil;peer.deferredRaids=nil
            end
            local returning=peer.unavailable or not peer.connected
            if returning then
                peer.failureKey=nil;peer.activeRaidId=nil;peer.drainingRaidId=nil;peer.activeGeneration=nil
                peer.activeSessionCheckUntil=Now()+Sync.limits.timeout
                self.statusDirty=true
            end
            peer.session=fields[3];peer.generation=fields[7];peer.seen=Now();peer.cooldown=nil;peer.unavailable=nil;peer.interrupted=nil
            peer.presenceRevision=options.presenceRevision and options.presenceRevision() or nil
            if self.lastFailurePeer==sender and (self.lastError=="peer-session-changed" or self.lastError=="source-timeout" or self.lastError=="transfer-timeout") then self.lastError=nil;self.lastErrorMessage=nil end
            local completedRecovery=self:CompletePeerRecovery(peer)
            if not completedRecovery and (connected or not peer.connected) and options.onConnected then options.onConnected(sender) end
            peer.connected=true
            if options.connections then options.connections.Remember(self.scope,sender) end
            -- Suppress echo bursts only after addressed traffic proves the
            -- peer knows us. Retry the greeting if our first reply was lost.
            if fields[2]=="*" and (connected or returning or not peer.contactConfirmed) then Hello(sender) end
            return true
        end
        local peer=self.peers[sender]
        if not peer or fields[2]~=self.actor and not (fields[2]=="*" and fields[1]=="D") then
            if self.incompatiblePeers[sender] then return false,"handshake-required" end
            if fields[1]=="D" or fields[1]=="A" or fields[1]=="R" or fields[1]=="B" then return false,"handshake-pending" end
            return Reject("handshake-required",sender)
        end
        if peer.blocked then return false,"blocked-peer" end
        if peer.unavailable then return false,"handshake-pending" end
        if fields[1]=="C" then
            local requestId=tonumber(fields[4])
            if Count(fields)~=4 or fields[3]~=peer.session or not Integer(requestId,9007199254740991) or requestId<1 then return false,"stale-cancellation" end
            local ids={}
            for _,field in ipairs(streamFields) do local work=self[field]
                if work and work.target==sender and work.responseRequest==requestId then local id=WorkRaid(work);if id then ids[id]=true end end
            end
            for _,work in ipairs(self.exports) do if work.peer==sender and work.request==requestId then local id=WorkRaid(work);if id then ids[id]=true end end end
            for _,work in ipairs(self.outbox) do if work.target==sender and work.payload.request==requestId then local id=WorkRaid(work);if id then ids[id]=true end end end
            CancelExports(sender,requestId)
            for id in pairs(ids) do if peer.advertised then peer.advertised[id]=nil end end
            self.statusDirty=true;return true
        elseif fields[1]=="X" then
            local requestId=tonumber(fields[5])
            if Count(fields)~=5 or fields[3]~=peer.session or not Text(fields[4],20) or not Integer(requestId,9007199254740991) then return false,"stale-cancellation" end
            for key,transfer in pairs(self.incoming) do if transfer.sender==sender and transfer.session==peer.session and transfer.id==fields[4] then ReleaseIncoming(key) end end
            for index=Count(self.decodes),1,-1 do local decode=self.decodes[index]
                if decode.sender==sender and decode.receiptSession==peer.session and decode.receiptId==fields[4] then
                    self.bufferBytes=self.bufferBytes-decode.bytes;table.remove(self.decodes,index)
                end
            end
            if fields[4]~="0" then
                local key=sender..":"..peer.session..":"..self.session..":"..fields[4]
                if CountMap(self.completed)>=64 and not self.completed[key] then
                    local oldestKey,oldest
                    for candidate,cached in pairs(self.completed) do if not oldest or cached.time<oldest then oldestKey=candidate;oldest=cached.time end end
                    self.completed[oldestKey]=nil
                end
                self.completed[key]={cancelled=true,time=Now()}
                local sharedKey=sender..":"..peer.session..":*:"..fields[4]
                if CountMap(self.completed)>=64 then for old in pairs(self.completed) do if old~=key then self.completed[old]=nil;break end end end
                self.completed[sharedKey]={cancelled=true,time=Now()}
            end
            local request=FindRequest(sender,requestId)
            if request then
                local id=WorkRaid(request)
                if id then ForgetAdvertisement(peer,id) else peer.needsSummary=true;peer.offset=0 end
                DropRequest(request)
            end
            self.statusDirty=true;return true
        elseif fields[1]=="W" then
            local request=FindRequest(sender,tonumber(fields[4]))
            if Count(fields)~=4 or fields[3]~=self.session or not request or
                (request.payload.type~="state-request" and not (request.payload.type=="range-request" and request.payload.planLast)) then return false,"stale-state-progress" end
            request.activity=Now();return true
        elseif fields[1]=="B" then
            local request=FindRequest(sender,tonumber(fields[4]))
            if Count(fields)~=4 or fields[3]~=self.session or not request or request.peer~=sender or tostring(request.id)~=fields[4] then return false,"stale-busy" end
            peer.cooldown=Now()+3;DropRequest(request);return true
        elseif fields[1]=="R" then
            local sent=self.sentOperations[fields[4]]
            if Count(fields)~=4 or fields[3]~=self.session or not sent or (sent.audience and sent.audience[sender]~=peer.session or not sent.audience and (sent.peer~=sender or sent.peerSession~=peer.session)) then return false,"stale-receipt" end
            -- A matching applied receipt is stronger than the last chunk ACK.
            -- Only the actual flow-control recipient can retire this stream.
            local stream=self.outgoing
            if not stream or stream.id~=fields[4] then stream=self.backgroundOutgoing end
            if stream and stream.id==fields[4] then
                if stream.everSent~=stream.total then return false,"premature-receipt" end
                if (stream.ackPeer or stream.target)==sender then
                    if stream.text then self:TrackPayload("payloadSent",string.len(stream.text)-(stream.measuredAck or 0)*stream.size) end
                    if self.outgoing==stream then self.outgoing=nil else self.backgroundOutgoing=nil end
                    self.overallCache=nil;self.statusDirty=true
                end
            end
            local newlyConfirmed=Confirm(sender,sent)
            if sent.audience then
                sent.audience[sender]=nil
                if not next(sent.audience) then self.sentOperations[fields[4]]=nil end
            else self.sentOperations[fields[4]]=nil end
            local progress=peer.advertised and peer.advertised[sent.raidId]
            if newlyConfirmed and progress then progress.confirmed=progress.confirmed+1;progress.lastOperationId=sent.operationId end
            if newlyConfirmed and options.onDelivered then options.onDelivered(sender,sent.operationId) end
            return true
        elseif fields[1]=="A" then
            local outgoing=self.outgoing
            if not outgoing or outgoing.id~=fields[4] then outgoing=self.backgroundOutgoing end
            local acknowledged=tonumber(fields[5])
            if Count(fields)~=5 or not outgoing or ConfirmingPeer(outgoing)~=peer or fields[3]~=self.session or fields[4]~=outgoing.id
                or not Integer(acknowledged,outgoing.total) then return false,"stale-ack" end
            -- A retry can rewind the send cursor before a valid ACK arrives.
            if acknowledged>(outgoing.everSent or 0) then return Reject("invalid-ack",sender) end
            if acknowledged>outgoing.ack then
                self:RecordRoundTrip(outgoing,peer,acknowledged)
                local measured=outgoing.measuredAck or 0
                if acknowledged>measured and outgoing.size and outgoing.text then
                    local totalBytes=string.len(outgoing.text)
                    self:TrackPayload("payloadSent",math.min(acknowledged*outgoing.size,totalBytes)-math.min(measured*outgoing.size,totalBytes))
                    outgoing.measuredAck=acknowledged
                end
                outgoing.ack=acknowledged
                if outgoing.sent<acknowledged then outgoing.sent=acknowledged end
                outgoing.activity=Now();outgoing.attempts=0
            end
            if outgoing.ack==outgoing.total then
                if outgoing.messageKind=="done" and outgoing.transferKind=="history" and options.onRaidTransfer then
                    options.onRaidTransfer(sender,outgoing.raidId,"send","history-progress","history")
                end
                if self.outgoing==outgoing then self.outgoing=nil else self.backgroundOutgoing=nil end
                if WorkKind(outgoing) then self.overallCache=nil;self.statusDirty=true end
            end
            return true
        elseif fields[1]=="P" then
            local stream=self.outgoing
            if not stream or stream.id~=fields[4] then stream=self.backgroundOutgoing end
            if Count(fields)~=4 or fields[3]~=self.session or not stream or stream.id~=fields[4] or ConfirmingPeer(stream)~=peer then return false,"stale-pressure" end
            stream.pressureUntil=Now()+Sync.limits.retry;stream.activity=Now();stream.attempts=0;stream.sent=stream.ack;stream.rttSentAt=nil
            return true
        elseif fields[1]=="D" then
            -- Both endpoints identify their client process. Old addressed
            -- chunks must not refresh activity or keep a new request alive.
            local separator=string.find(fields[3] or "",":",1,true)
            local sourceSession=separator and string.sub(fields[3],1,separator-1) or fields[3]
            local targetSession=separator and string.sub(fields[3],separator+1)
            if sourceSession~=peer.session then return false,"stale-session" end
            local multicast=fields[2]=="*" and targetSession=="*"
            if targetSession~=self.session and not multicast then return false,"stale-recipient-session" end
            local _,_,wirePriority,ackPeer=string.find(fields[7] or "","^(%d),([^,]+)$")
            local priority=tonumber(multicast and wirePriority or fields[7])
            if multicast and (not Text(ackPeer,96) or string.find(ackPeer,",",1,true)) then return Reject("invalid-primary",sender) end
            local index,total=tonumber(fields[5]),tonumber(fields[6])
            if Count(fields)~=8 or not Text(fields[4],20) or not Integer(index,16384) or index<1
                or not Integer(total,16384) or total<index or not Integer(priority,3) or priority<0
                or string.len(fields[8])==0 then return Reject("invalid-chunk",sender) end
            if options.connections and multicast and ackPeer~=self.actor then
                local primary=self.peers[ackPeer]
                if primary and primary.connected and not primary.unavailable and not primary.blocked and Authority(ackPeer) then
                    options.connections.Observe(sender,ackPeer,fields[4],total)
                end
            end
            local key=sender..":"..fields[3]..":"..fields[4]
            local completed=self.completed[key]
            if completed and completed.cancelledLocally then return true,"cancelled-local-transfer" end
            if self.stateImport and self.stateImport.peer==sender and self.stateImport.session==sourceSession then self.stateImport.activity=Now() end
            if completed then
                if completed.cancelled then return true,"cancelled-transfer" end
                if completed.total~=total then return Reject("chunk-collision",sender) end
                if not multicast or ackPeer==self.actor then Control(table.concat({"A",sender,sourceSession,fields[4],tostring(total)},"~")) end;return true,"duplicate-chunk"
            end
            local function Pressure()
                if not multicast or ackPeer==self.actor then Control(table.concat({"P",sender,sourceSession,fields[4]},"~")) end
                local request=self.request and self.request.peer==sender and self.request or self.backgroundRequest and self.backgroundRequest.peer==sender and self.backgroundRequest
                if request then request.activity=Now() end
                return true,"receive-backpressure"
            end
            local transfer=self.incoming[key]
            if not transfer then
                local reserved=priority<=1 and 0 or Sync.limits.peers
                if CountMap(self.incoming)+Count(self.decodes)>=Sync.limits.incoming-reserved then return Pressure() end
                -- Raid identity is tentative until a complete payload is decoded.
                local matching
                for _,field in ipairs(requestFields) do
                    local request=self[field]
                    if request and request.peer==sender and request.priority==priority then
                        if matching then matching=nil;break end
                        matching=request
                    end
                end
                local raidId=not multicast and matching and matching.payload.raidId or nil
                transfer={multicast=multicast,ackPeer=ackPeer,raidId=raidId,statusRaidId=raidId,
                    transferKind=not multicast and WorkKind(matching) or nil,
                    checking=not multicast and matching and matching.payload.type=="summary-request",sender=sender,id=fields[4],session=sourceSession,total=total,priority=priority,chunks={},received=0,contiguous=0,bytes=0,activity=Now()}
                self.incoming[key]=transfer
            end
            if transfer.total~=total or transfer.priority~=priority then ReleaseIncoming(key);return Reject("chunk-collision",sender) end
            if index>transfer.contiguous+Sync.limits.window*2 then
                if multicast and ackPeer~=self.actor then
                    ReleaseIncoming(key)
                    if CountMap(self.completed)>=64 then for old in pairs(self.completed) do self.completed[old]=nil;break end end
                    self.completed[key]={cancelled=true,time=Now()};peer.needsSummary=true;peer.offset=0;self.statusDirty=true
                    return true,"passive-repair-required"
                end
                return Reject("chunk-window",sender)
            end
            local existing=transfer.chunks[index]
            if existing and existing~=fields[8] then ReleaseIncoming(key);return Reject("chunk-collision",sender) end
            if not existing then
                local bytes=string.len(fields[8])
                if transfer.bytes+bytes>self.codec.limits.bytes then ReleaseIncoming(key);return Reject("buffer-limit",sender) end
                local reserved=priority<=1 and 0 or self.codec.limits.bytes
                if self.bufferBytes+(self.pendingBytes or 0)+bytes>Sync.limits.bufferBytes-reserved then transfer.activity=Now();return Pressure() end
                transfer.chunks[index]=fields[8];transfer.bytes=transfer.bytes+bytes;self.bufferBytes=self.bufferBytes+bytes;transfer.received=transfer.received+1
                self:TrackPayload("payloadReceived",bytes)
                if not transfer.checking and transfer.received==1 then self.overallCache=nil;self.statusDirty=true end
            end
            local previous,previousPrimary=transfer.contiguous,transfer.ackPeer
            transfer.activity=Now();transfer.ackPeer=ackPeer
            while transfer.chunks[transfer.contiguous+1] do transfer.contiguous=transfer.contiguous+1 end
            if (not multicast or ackPeer==self.actor) and (math.mod(transfer.contiguous,Sync.limits.window)==0 or transfer.contiguous==total or existing) then
                self:QueueReceivedAck(transfer)
                if transfer.contiguous>0 and transfer.contiguous<total and (transfer.contiguous>previous or ackPeer~=previousPrimary) then
                    transfer.ackRetryAt=transfer.activity+Sync.limits.retry
                end
            end
            if transfer.contiguous==total then
                table.insert(self.decodes,{sender=sender,bytes=transfer.bytes,priority=priority,raidId=transfer.raidId,statusRaidId=transfer.statusRaidId,transferKind=transfer.transferKind,checking=transfer.checking,chunks=transfer.chunks,receiptId=transfer.id,receiptSession=transfer.session})
                self.incoming[key]=nil
                self:RememberReceivedTransfer(key,total)
            end
            return true
        end
        return Reject("unknown-packet",sender)
    end

    function self:Receive(prefix,text,channel,sender)
        if prefix==Sync.TURBO_PREFIX then return self:ReceiveTurbo(text,channel,sender) end
        if prefix==Sync.NOTICE_PREFIX then return self:ReceiveStopNotice(text,channel,sender) end
        local accepted,reason=ReceivePacket(prefix,text,channel,sender)
        if reason=="cancelled-local-transfer" then return accepted,reason end
        local peer=self.peers[sender]
        if accepted and peer then
            peer.seen=Now()
            if string.sub(text,1,2)=="D~" then
                local _,_,wirePriority=string.find(text,"^D~[^~]+~[^~]+~[^~]+~[^~]+~[^~]+~(%d)")
                local priority=tonumber(wirePriority)
                if priority then for _,transfer in pairs(self.incoming) do
                    if transfer.sender==sender and transfer.priority>priority then transfer.activity=Now() end
                end end
            end
            for _,progress in pairs(peer.advertised or emptyValues) do progress.activity=Now() end
            if self.request and self.request.peer==sender then self.request.activity=Now() end
                if self.backgroundRequest and self.backgroundRequest.peer==sender then self.backgroundRequest.activity=Now() end
        end
        if accepted and peer and string.sub(text,1,4)~="H~*~" then peer.contactConfirmed=true end
        if accepted and peer and options.presenceRevision then peer.presenceRevision=options.presenceRevision() end
        if accepted and peer and not peer.connected and not (peer.recovery and peer.recovery.probing) then
            peer.connected=true
            if options.onConnected then options.onConnected(sender) end
        end
        return accepted,reason
    end

    function self:GetConnectionTraffic()
        if options.connections then return options.connections.Traffic() end
    end

    function self:RefreshPresence()
        if not Ready() then return false end
        for name,peer in pairs(self.peers) do
            local witnessed=options.presenceRevision and peer.presenceRevision==options.presenceRevision()
            local offline=options.isOnline and not options.isOnline(name) and not witnessed
            if (peer.connected or peer.recovery and peer.recovery.probing) and offline and PeerBusy(peer) then InterruptPeer(name,"source-timeout","offline")
            elseif peer.connected and (offline or peer.unavailable or not Authority(name)) then
                peer.connected=false;self.revision=self.revision+1;self.statusDirty=true
                if options.onDisconnected then options.onDisconnected(name,peer.unavailable and "no response" or "offline") end
            end
            local recovery=peer.recovery
            if recovery and peer.unavailable then
                local online=RecoveryOnline(peer)
                if online and not recovery.online then
                    recovery.due=Now()+1;self:MarkRecoveryProgress(peer);self.statusDirty=true
                elseif not online then recovery.due=nil end
                recovery.online=online
            end
        end
    end
    function self:HasKnownPeer(name)
        return self.peers[name]~=nil or self.incompatiblePeers[name]~=nil
    end
    function self:RefreshPeerPath()
        if not Ready() then return false end
        self:RefreshPresence()
        for _,peer in pairs(self.peers) do
            local recovery=peer.recovery
            if recovery and peer.unavailable and not peer.recoveryWorldUsed and RecoveryOnline(peer) then
                peer.recoveryWorldUsed=true;peer.recoveryUsed=nil;recovery.due=Now()+1
                self.statusDirty=true
            elseif peer.connected and not peer.blocked and RecoveryOnline(peer) then
                -- The other officer may be the only endpoint that saw a
                -- disconnect. An unchanged HELLO leaves healthy links alone.
                self.pathAnnouncementAt=self.pathAnnouncementAt or Now()+0.5
                if not recovery then self:MarkRecoveryProgress(peer) end
            end
        end
        return true
    end

    local function RunnableDependency()
        for _,dependency in pairs(self.dependencies) do if Runnable(dependency.priority or Priority(dependency.raidId),dependency.raidId) then return true end end
        return false
    end
    local function MissingForSummary(summary)
        local journal=self.journal
        local state,operations,anchors
        if journal.GetSyncCoverageRevision then state,operations,anchors=journal.GetSyncCoverageRevision(self.db) end
        if coverageJournal~=journal or coverageState~=state or coverageOperations~=operations or coverageAnchors~=anchors then
            missingBySummary=setmetatable({}, {__mode="k"})
            coverageJournal,coverageState,coverageOperations,coverageAnchors=journal,state,operations,anchors
            cachedMissingPages=0
        end
        local cached=state and missingBySummary[summary]
        if cached then return cached end
        local ranges,reason=journal.GetMissingRanges(self.db,summary,Sync.limits.range)
        if state and ranges then
            -- Satisfied pages share an immutable empty result. Bound the number
            -- of nonempty arrays retained per revision even with many peers.
            if not ranges[1] then
                missingBySummary[summary]=emptyValues
            elseif cachedMissingPages<maxCachedMissingPages then
                missingBySummary[summary]=ranges
                cachedMissingPages=cachedMissingPages+1
            end
        end
        return ranges,reason
    end
    local function RunnableSummary(peer,summary)
        -- Eligibility and reservations are live even when coverage is unchanged.
        local missing=MissingForSummary(summary)
        if not missing then return false end
        for _,range in ipairs(missing) do
            if (not self.stateImport or self.stateImport.raidId~=range.raidId) and self:RequestRunnable(peer,Priority(range.raidId),range.raidId) then return true end
        end
        return summary==peer.summary and not missing[1] and summary.nextOffset~=nil
    end
    local function RunnableHistory(peer)
        if not Runnable(3,nil) then return false end
        for _,range in pairs(peer.historyRanges or emptyValues) do
            if not (peer.deferredRaids and peer.deferredRaids[range.raidId]) then return true end
        end
        return false
    end
    local function Unreserved(candidate)
        local first,last=candidate.first,candidate.last
        for _,field in ipairs(requestFields) do
            local request=self[field];local held=request and request.payload
            if held and held.type=="range-request" and held.raidId==candidate.raidId and held.origin==candidate.origin
                and first<=held.last and last>=held.first then
                if first<held.first then last=held.first-1 else first=held.last+1 end
            end
        end
        for _,pending in ipairs(self.pendingApplications or emptyValues) do
            local operation=pending.payload.operation
            if operation.raidId==candidate.raidId and operation.origin==candidate.origin and first<=operation.sequence and last>=operation.sequence then
                if first<operation.sequence then last=operation.sequence-1 else first=operation.sequence+1 end
            end
        end
        if first>last then return nil end
        if first==candidate.first and last==candidate.last then return candidate end
        return {raidId=candidate.raidId,origin=candidate.origin,first=first,last=last,state=candidate.state}
    end
    local function Eligible(peer,now)
        return peer and peer.connected and not peer.blocked and not peer.unavailable and (not peer.cooldown or peer.cooldown<=now)
    end
    local function Better(peer,rank,chosen,priority)
        return not priority or rank<priority or rank==priority and (peer.scheduledAt or -1)<(chosen.scheduledAt or -1)
    end
    local function MeasureHistoryRange(peer,range,missing)
        local plan=peer.historyPlan
        if missing and (not plan or range.historyProgress~=plan) then
            if not plan or plan.finished then
                self.historyRunSerial=(self.historyRunSerial or 0)+1
                plan={serial=self.historyRunSerial,raids={},done=0,total=0};peer.historyPlan=plan
            end
            local pending=plan.raids[range.raidId]
            if pending==nil then
                if plan.total>=Sync.limits.progressRaids then plan.capped=true;return end
                plan.total=plan.total+1
            elseif pending==0 then plan.done=plan.done-1 end
            plan.raids[range.raidId]=(pending or 0)+1;range.historyProgress=plan
            self.statusDirty=true
        elseif not missing and range.historyProgress==plan and plan then
            local pending=plan.raids[range.raidId]-1
            plan.raids[range.raidId]=pending
            if pending==0 then plan.done=plan.done+1 end
            range.historyProgress=nil
            self.statusDirty=true
        end
    end
    function self:ReportHistoryCompletion(peer,withdraw)
        local plan=peer.historyPlan
        if not plan or plan.finished then return end
        local cancelled=plan.cancelled or withdraw
        if not cancelled and (plan.done~=plan.total or peer.needsSummary or not peer.inventory or not peer.inventory.complete) then return end
        if plan.reportedRaid then
            self.sequence=self.sequence+1
            local generation=peer.inventory and peer.inventory.generation or 0
            local payload={type="caught-up",request=self.sequence,history=true,raidId=plan.reportedRaid,generation=generation,
                historyProgress={plan.serial,plan.done,plan.total},historyCancelled=cancelled or nil}
            if not Queue(peer.name,payload,1) then return end
        end
        if plan.cancelled then peer.historyPlan=nil;self.statusDirty=true
        elseif withdraw then plan.reportedRaid=nil
        else plan.finished=true end
    end
    local function PendingReady()
        local selected
        for index,pending in ipairs(self.pendingApplications or emptyValues) do
            if Runnable(pending.request.priority,pending.payload.operation.raidId) and (not selected or pending.request.priority<self.pendingApplications[selected].request.priority) then selected=index end
        end
        return selected
    end
    local function StateWorkPending()
        if self.stateImport and (self.stateDelivery or self.stateImport.last) and Runnable(self.stateImport.priority,self.stateImport.raidId) then return true end
        for _,export in pairs(self.stateExports or emptyValues) do if (export.job or next(export.waiters)) and Runnable(export.priority,export.raidId) then return true end end
        for _,export in pairs(self.stateCache or emptyValues) do if next(export.waiters) and Runnable(export.priority,export.raidId) then return true end end
        return false
    end
    local function AwaitingStatePage()
        local importing=self.stateImport
        if not importing or self.stateDelivery or importing.last then return end
        local peer=self.peers[importing.peer]
        if peer and peer.connected and not peer.unavailable and not peer.blocked
            and self:RequestRunnable(peer,importing.priority,importing.raidId) then return importing,peer end
    end
    -- Retain an early shared page in the existing byte-capped decode queue.
    -- Slower staging must not force a separate retransmission for every officer.
    local function StatePageWaiting(payload,sender)
        local current=self.stateImport
        if type(payload)~="table" or payload.type~="state-page" or not payload.broadcast or not current
            or current.peer~=sender or current.token~=payload.token or current.raidId~=payload.raidId
            or payload.scope~=self.scope or payload.recipientSession~="*" or type(payload.audience)~="table" or payload.audience[self.actor]~=self.session
            or not self.peers[sender] or self.peers[sender].session~=current.session
            or not Integer(payload.offset,current.job.expected) or payload.offset<current.offset then return false end
        if self.stateDelivery then return true end
        if payload.offset>current.offset then current.repair=true;return true end
        return false
    end
    function self:DecodeReady(decode,payload)
        payload=payload or decode.payload
        return not payload or not StatePageWaiting(payload,decode.sender)
    end
    local function StateWorkers()
        local importing=self.stateImport
        if importing and importing.job.IsCurrent and not importing.job:IsCurrent() then
            local delivery=self.stateDelivery;if delivery then DropRequest(delivery.request) end
            for _,field in ipairs(requestFields) do local request=self[field]
                if request and request.payload.type=="state-request" and request.payload.raidId==importing.raidId then DropRequest(request) end
            end
            CancelStateImport(importing);self.stateImport=nil;self.stateDelivery=nil
            local peer=self.peers[importing.peer];if peer then peer.cooldown=Now()+0.5 end
            importing=nil
        end
        if importing and Runnable(importing.priority,importing.raidId) then
            local delivery=self.stateDelivery
            if delivery then
                if delivery.index<=delivery.count then
                    local entry=delivery.entries[delivery.index]
                    if delivery.owned then delivery.entries[delivery.index]=nil end
                    local ok,reason=operations.PushStateEntry(importing.job,entry,delivery.owned)
                    if not ok then self.stateImport=nil;self.stateDelivery=nil;DropRequest(delivery.request);Reject(reason,importing.peer,"state import");return end
                    delivery.index=delivery.index+1
                else
                    importing.offset=importing.offset+delivery.count;importing.last=delivery.last
                    DropRequest(delivery.request);self.stateDelivery=nil
                end
            elseif importing.last then
                local done,result,reason=importing.job:Step(Sync.limits.codecNodes)
                if done then
                    CancelStateImport(importing);self.stateImport=nil
                    if reason=="state-local-changed" then local peer=self.peers[importing.peer];if peer then peer.cooldown=Now()+0.5 end
                    elseif reason=="state-frontier-diverged" then local peer=self.peers[importing.peer];if peer then StaleState(peer,importing.raidId,importing.token) end
                    elseif reason then Reject(reason,importing.peer,"state import")
                    else
                        self.stats.stateSnapshots=(self.stats.stateSnapshots or 0)+1
                        self.catchupCandidates[importing.raidId]=true;self.statusDirty=true
                        self:MarkRecoveryProgress(self.peers[importing.peer])
                        local source=self.stateSources and self.stateSources[importing.raidId]
                        if source and not self.journal.GetStateStatus(self.db,importing.raidId).historyComplete then source.historyPending=true end
                        options.onStateAvailable(importing.raidId,result.token,importing.peer)
                    end
                end
            end
        end
        local selected
        local function Consider(export)
            if (export.job or next(export.waiters)) and Runnable(export.priority,export.raidId)
                and (not selected or export.priority<selected.priority) then selected=export end
        end
        for _,export in pairs(self.stateExports or emptyValues) do export.priority=Priority(export.raidId);Consider(export) end
        for _,export in pairs(self.stateCache or emptyValues) do Consider(export) end
        if not selected then return end
        local export=selected
        if export.job then
            local done,result,reason=export.job:Step(Sync.limits.codecNodes)
            if done then
                export.job=nil
                if reason then
                    for name,waiter in pairs(export.waiters) do Queue(name,{type="state-reset",request=waiter.request,raidId=export.raidId},1) end
                    self.stateExports[export.raidId]=nil;return
                end
                export.result=result;export.activity=Now();self.stateCache=self.stateCache or {}
                if CountMap(self.stateCache)>=4 then
                    local oldest
                    for token,held in pairs(self.stateCache) do if not oldest or held.activity<self.stateCache[oldest].activity then oldest=token end end
                    if oldest then
                        for name,waiter in pairs(self.stateCache[oldest].waiters) do Queue(name,{type="state-reset",request=waiter.request,raidId=self.stateCache[oldest].raidId},1) end
                        self.stateCache[oldest]=nil
                    end
                end
                self.stateCache[result.manifest.token]=export
            else
                if not export.keepalive or Now()-export.keepalive>=1 then
                    for name,waiter in pairs(export.waiters) do Control(table.concat({"W",name,waiter.session,tostring(waiter.request)},"~")) end
                    export.keepalive=Now()
                end
                return
            end
        end
        if Count(self.outbox)>=Sync.limits.outbox-1 then return end
        local first
        for name,waiter in pairs(export.waiters) do
            local peer=self.peers[name]
            if not peer or peer.session~=waiter.session or peer.unavailable or peer.blocked then export.waiters[name]=nil
            elseif not first or waiter.offset<first.offset then first=waiter end
        end
        if not first then return end
        local result=export.result
        if first.offset>Count(result.entries) then Reject("state-page-offset",nil);return end
        local entries={};local ending=first.offset
        local budget=first.offset==0 and StateEntryBudget(result.manifest,statePageBudget) or statePageBudget
        for index=first.offset+1,math.min(Count(result.entries),first.offset+statePageEntries) do
            local entry=result.entries[index]
            budget=StateEntryBudget(entry,budget)
            if budget<=0 and ending>first.offset then break end
            table.insert(entries,entry);ending=index
            if budget<=0 then break end
        end
        local audience,requests,count={}, {},0
        for name,session in pairs(export.subscribers or emptyValues) do local peer=self.peers[name]
            if peer and peer.connected and not peer.unavailable and not peer.blocked and peer.session==session then audience[name]=session;count=count+1 end
        end
        for name,waiter in pairs(export.waiters) do if waiter.offset==first.offset then requests[name]=waiter.request end end
        local leaders={};for name in pairs(requests) do leaders[name]=audience[name] end
        local payload={type="state-page",raidId=export.raidId,token=result.manifest.token,offset=first.offset,
            manifest=first.offset==0 and result.manifest or nil,entries=entries,last=ending==Count(result.entries),leader=Primary(leaders)}
        local queued
        if count>1 then payload.requests=requests;queued=QueueShared(payload,export.priority,audience)
        else for name,id in pairs(requests) do payload.request=id;queued=Queue(name,payload,export.priority) end end
        if queued then
            export.activity=Now()
            for name in pairs(requests) do
                local peer=self.peers[name]
                local progress=peer.snapshotProgress
                -- A request for this offset proves the previous entries reached
                -- staging. ACKs only prove receipt of transport parts.
                if not progress or progress.token~=result.manifest.token or progress.offset~=first.offset then
                    peer.snapshotProgress={token=result.manifest.token,raidId=export.raidId,offset=first.offset}
                    self.statusDirty=true
                end
                local advertised=peer.advertised and peer.advertised[export.raidId]
                if advertised and advertised.transferKind=="snapshot" then
                    advertised.transferring=true;advertised.snapshotToken=result.manifest.token;advertised.activity=export.activity
                end
                export.waiters[name]=nil
            end
        end
    end
    local function Schedule()
        local importing=self.stateImport
        if importing then importing.priority=Priority(importing.raidId) end
        if self.request and not GroupAllows(WorkRaid(self.request)) then
            local request=self.request
            Control(table.concat({"C",request.peer,self.session,tostring(request.id)},"~"));DropRequest(request)
        end
        if self.request and self.request.priority==0 then return end
        local now=Now()
        local chosen,range,priority,dependencyId
        for id,dependency in pairs(self.dependencies) do
            local rank=dependency.priority or Priority(dependency.raidId)
            local ready=true
            for id in pairs(dependency.waitingFor or emptyValues) do if not self.journal.GetOperation(self.db,id) then ready=false;break end end
            if ready and Runnable(rank,dependency.raidId) then
                for _,peer in pairs(self.peers) do if Eligible(peer,now) and Better(peer,rank,chosen,priority) then
                    chosen=peer;priority=rank;dependencyId=id;range=nil
                end end
            end
        end
        for _,peer in pairs(self.peers) do
            if Eligible(peer,now) then
                for key,tail in pairs(peer.urgentRanges or emptyValues) do
                    local missing=self.journal.GetMissingRanges(self.db,{schema=self.journal.schema,entries={tail}},1)
                    if missing and missing[1] then missing[1]=Unreserved(missing[1]) end
                    if missing and missing[1] and self:RequestRunnable(peer,0,tail.raidId) then
                        local lease=self.backgroundRequest and self.backgroundRequest.payload
                        if not (self.stateImport and self.stateImport.raidId==tail.raidId) and (not lease or lease.raidId~=tail.raidId or lease.origin~=tail.origin or self.backgroundRequest.peer==peer.name)
                            and not (dependencyId and priority==0) and Better(peer,0,chosen,priority) then chosen=peer;range=missing[1];priority=0;dependencyId=nil end
                    elseif not missing or not missing[1] then peer.urgentRanges[key]=nil end
                end
                local summaries={}
                for _,summary in pairs(peer.liveSummaries or emptyValues) do table.insert(summaries,summary) end
                if peer.summary then table.insert(summaries,peer.summary) end
                for _,summary in ipairs(summaries) do
                local missing,failure=MissingForSummary(summary)
                if not missing then Reject(failure,peer.name);peer.summary=nil
                else
                    for _,candidate in ipairs(missing) do
                        candidate=Unreserved(candidate)
                        if candidate then
                        local rank=Priority(candidate.raidId)
                        local parked=self.backgroundRequest and self.backgroundRequest.payload
                        local duplicate=parked and parked.raidId==candidate.raidId and parked.origin==candidate.origin and parked.first==candidate.first
                        local activePreempts=importing and rank==1 and importing.priority>1
                        if not duplicate and not (importing and importing.raidId==candidate.raidId)
                            and (activePreempts or not (StateEnabled() and importing and NeedsState(peer,candidate)))
                            and self:RequestRunnable(peer,rank,candidate.raidId) and not (dependencyId and priority<=rank) and Better(peer,rank,chosen,priority) then
                            chosen=peer;range=candidate;priority=rank;dependencyId=nil
                        end
                        end
                    end
                    if Count(missing)==0 and summary==peer.summary and summary.nextOffset then peer.offset=summary.nextOffset;peer.needsSummary=true end
                end
                end
            end
        end
        if StateEnabled() and not chosen and not self.stateImport and not self.request and not self.backgroundRequest and Runnable(3,nil) then
            for _,peer in pairs(self.peers) do if Eligible(peer,now) then
                for key,candidate in pairs(peer.historyRanges or emptyValues) do
                    if not Allowed(candidate.raidId) then
                        peer.historyRanges[key]=nil
                        if peer.historyActive==candidate then peer.historyActive=nil end
                        if peer.historyPlan and candidate.historyProgress==peer.historyPlan then peer.historyPlan.cancelled=true end
                    elseif not (peer.historyPlan and peer.historyPlan.cancelled) then
                        local missing=self.journal.GetHistoryMissingRanges(self.db,{schema=self.journal.schema,entries={candidate}},1)
                        if missing then MeasureHistoryRange(peer,candidate,missing[1]) end
                        if not missing or not missing[1] then
                            peer.historyRanges[key]=nil
                            if peer.historyActive==candidate then peer.historyActive=nil end
                        elseif not (peer.deferredRaids and peer.deferredRaids[candidate.raidId]) and Better(peer,3,chosen,priority) then
                            chosen=peer;range=Unreserved(missing[1]);priority=3
                            if range then range.history=true;peer.historyActive=candidate end
                            dependencyId=nil
                        end
                    end
                end
                if peer.historyPlan and peer.inventory and peer.inventory.complete then
                    if not peer.historyPlan.measured then self.statusDirty=true end
                    peer.historyPlan.measured=true
                end
                self:ReportHistoryCompletion(peer)
            end end
        end
        if not self.request then
            local importing,peer=AwaitingStatePage()
            if importing and Eligible(peer,now) and (not priority or priority>=importing.priority) then
                if not importing.leader or importing.leader==self.actor or importing.repair or now-(importing.activity or 0)>=Sync.limits.timeout then
                    Request(peer,{type="state-request",raidId=importing.raidId,offset=importing.offset,token=importing.token},importing.priority);return
                end
            end
        end
        local inventory
        for _,peer in pairs(self.peers) do if Eligible(peer,now) and peer.needsSummary and
            (not inventory or (peer.scheduledAt or -1)<(inventory.scheduledAt or -1)) then inventory=peer end end
        if self.request then
            if self.backgroundRequest or self.request.priority==0 or not (priority and priority<self.request.priority or inventory and self.request.priority>1) then return end
            self.backgroundRequest=self.request;self.request=nil
        end
        if chosen and priority<=1 or not inventory and chosen and not self.backgroundRequest then
            if dependencyId then Request(chosen,{type="operation-request",id=dependencyId,urgent=priority==0 or nil},priority)
            else
                local activePreempts=importing and priority==1 and importing.priority>1
                local canRequestState=priority~=0 and range.state~=false and not range.history and StateEnabled()
                    and (not importing or activePreempts) and not StateDeclined(chosen,range.raidId)
                local stateWanted=canRequestState and NeedsState(chosen,range)
                if stateWanted then
                    if activePreempts then
                        -- A current raid can take the staging slot from paused
                        -- background work. A live delta can use its own request.
                        for _,field in ipairs(requestFields) do local request=self[field]
                            if request and request.payload.type=="state-request" and request.payload.raidId==importing.raidId then
                                Control(table.concat({"C",request.peer,self.session,tostring(request.id)},"~"));DropRequest(request)
                            end
                        end
                        CancelStateImport(importing);self.stateImport=nil;self.stateDelivery=nil;self.statusDirty=true
                    end
                    -- A local edit invalidates staging, not the source's ability
                    -- to supply it. Reuse that source while it still advertises
                    -- the needed range; rotate only after loss/incomplete coverage.
                    local source=self.stateSources and self.stateSources[range.raidId]
                    local best,score
                    for _,candidate in pairs(RequestedSnapshot(chosen,range.raidId) and emptyValues or self.peers) do
                        if Eligible(candidate,now) and not StateDeclined(candidate,range.raidId) and not (candidate.deferredRaids and candidate.deferredRaids[range.raidId]) then
                            local entry=candidate.inventory and candidate.inventory.raids[range.raidId]
                            local covers,total,origins=false,0,{}
                            for _,held in pairs(entry and entry.ranges or emptyValues) do
                                if held.origin==range.origin and held.first<=range.first and held.last>=range.last then covers=true end
                                local size=held.last-held.first+1;local previous=origins[held.origin] or 0
                                if size>previous then origins[held.origin]=size;total=total+size-previous end
                            end
                            if covers then
                                if source and candidate.name==source.peer and candidate.session==source.session then best=candidate;break end
                                if not score or total>score or total==score and candidate.name<best.name then best=candidate;score=total end
                            end
                        end
                    end
                    chosen=best or chosen
                    self.stateSources=self.stateSources or {};self.stateSources[range.raidId]={peer=chosen.name,session=chosen.session}
                    Request(chosen,{type="state-request",raidId=range.raidId,offset=0},priority)
                else
                    local inventory=chosen.inventory and chosen.inventory.raids[range.raidId]
                    local planLast=canRequestState and inventory and chosen.transferPlan and self.transferPlanning and range.last or nil
                    Request(chosen,{type="range-request",raidId=range.raidId,origin=range.origin,first=range.first,
                        last=math.min(range.last,range.first+Sync.limits.range-1),history=range.history,urgent=priority==0 or nil,planLast=planLast},priority)
                end
            end
        elseif inventory then Request(inventory,{type="summary-request",offset=inventory.offset or 0},1)
        elseif self.backgroundRequest then self.request=self.backgroundRequest;self.backgroundRequest=nil end
    end
    local function Export()
        if Count(self.exports)==0 or Count(self.outbox)>=Sync.limits.outbox then return end
        local index
        for candidate,task in ipairs(self.exports) do
            if Runnable(task.priority,task.raidId or task.operation and task.operation.raidId) and (not index or task.priority<self.exports[index].priority) then index=candidate end
        end
        if not index then return end
        local task=self.exports[index]
        if task.priority>0 and Count(self.outbox)>=Sync.limits.outbox-1 then return end
        if not Allowed(task.raidId or task.operation and task.operation.raidId) then
            task.operation=nil;task.plan=nil;task.snapshot=nil;task.done=true
        end
        if task.plan then
            local done,decision=task.plan:Step(32)
            if not done then
                local now=Now()
                if not task.keepalive or now-task.keepalive>=1 then
                    local peer=self.peers[task.peer]
                    if peer and Control(table.concat({"W",task.peer,peer.session,tostring(task.request)},"~")) then task.keepalive=now end
                end
                table.remove(self.exports,index);table.insert(self.exports,task)
                return
            end
            task.plan=nil;task.snapshot=decision=="state";task.replay=not task.snapshot
            if task.replay then
                local peer=self.peers[task.peer]
                if peer and decision=="updates" and task.generation==self.generation then
                    peer.replayPlan={raidId=task.raidId,origin=task.origin,first=task.cursor,last=task.planLast,generation=task.generation}
                end
                RaidTransfer(task.peer,task.raidId,"send","updates")
            end
        end
        if task.replay and not task.done then
            task.operation=self.journal.GetReplayOperation(self.db,task.raidId,task.origin,task.cursor)
            task.snapshot=not task.operation
        end
        if task.snapshot then
            if Queue(task.peer,{type="done",request=task.request,raidId=task.raidId,snapshot=true},task.priority) then table.remove(self.exports,index) end
            return
        end
        if task.done then
            Queue(task.peer,{type="done",request=task.request,raidId=task.raidId},task.priority,task.historyCount and "history" or nil)
            table.remove(self.exports,index);return
        end
        local operation=task.operation
        local transferCheckpoint
        if task.replay then task.operation=nil;task.cursor=task.cursor+1;task.done=task.cursor>task.last
        elseif operation then operation,transferCheckpoint=self.journal.GetTransferOperation(self.db,operation.id,true);task.operation=nil;task.done=true
        else
            local operations,nextSequence=self.journal.GetTransferRange(self.db,task.raidId,task.origin,task.cursor,1,task.last)
            if not operations then Reject(nextSequence,task.peer);task.done=true;return end
            operation=operations[1] and operations[1].operation;transferCheckpoint=operations[1] and operations[1].checkpoint;task.cursor=nextSequence or task.last+1
            task.done=not operation or task.cursor>task.last
        end
        if operation and not task.restore then
            local received=self.receipts[task.peer] and self.receipts[task.peer][operation.raidId]
            for _,range in ipairs(received and received[operation.origin] or emptyValues) do
                if range[1]<=operation.sequence and range[2]>=operation.sequence then operation=nil;break end
            end
        end
        if operation then
            local checkpoint=transferCheckpoint or self.journal.IsCheckpointOperation and self.journal.IsCheckpointOperation(self.db,operation) or operation.compacted==true
            local queued=Queue(task.peer,{type="operation",request=task.request,operation=operation,checkpoint=checkpoint or nil},task.priority,WorkKind(task))
            if queued and task.history then task.historyCount=true end
            -- Rotate after each operation so one long range cannot monopolize
            -- another officer's pending recovery request.
            table.remove(self.exports,index);table.insert(self.exports,task)
        end
    end
    local function Encode()
        local urgent
        for _,message in ipairs(self.outbox) do
            if Runnable(message.priority,self:DataRaid(message)) and (not urgent or message.priority<urgent) then urgent=message.priority end
        end
        if urgent and urgent<=1 then
            if self.outgoing and (self.outgoing.priority>urgent or not GroupAllows(self:DataRaid(self.outgoing))) and not self.backgroundOutgoing then self.backgroundOutgoing=self.outgoing;self.outgoing=nil end
            if self.encoding and (self.encoding.priority>urgent or not GroupAllows(self:DataRaid(self.encoding))) and not self.backgroundEncoding then self.backgroundEncoding=self.encoding;self.encoding=nil end
        end
        if not self.outgoing and not self.encoding and (not urgent or not self.backgroundOutgoing or urgent>=self.backgroundOutgoing.priority) then
            if self.backgroundOutgoing and Runnable(self.backgroundOutgoing.priority,self:DataRaid(self.backgroundOutgoing)) then self.outgoing=self.backgroundOutgoing;self.backgroundOutgoing=nil
            elseif self.backgroundEncoding and Runnable(self.backgroundEncoding.priority,self:DataRaid(self.backgroundEncoding)) then self.encoding=self.backgroundEncoding;self.backgroundEncoding=nil end
        end
        if self.outgoing then return end
        if not self.encoding then
            local index
            for candidate,message in ipairs(self.outbox) do
                if (not self.backgroundOutgoing or message.priority<self.backgroundOutgoing.priority or not GroupAllows(self:DataRaid(self.backgroundOutgoing)))
                    and Runnable(message.priority,self:DataRaid(message)) then
                    local selected=index and self.outbox[index]
                    -- Existing urgent/raid priority wins. At equal priority alternate
                    -- budget classes at message boundaries and retain FIFO within each.
                    if not selected or message.priority<selected.priority or self.budgetRate and message.priority==selected.priority
                        and self.lastServedNormal==(self:TurboRateFor(selected)==nil)
                        and self.lastServedNormal~=(self:TurboRateFor(message)==nil) then index=candidate end
                end
            end
            if not index then return end
            local message=table.remove(self.outbox,index)
            if self.budgetRate then self.lastServedNormal=self:TurboRateFor(message)==nil else self.lastServedNormal=nil end
            local operation=message.payload.type=="operation" and message.payload.operation
            if operation and not Allowed(operation.raidId) then return end
            self.encoding={messageKind=message.payload.type,transferKind=message.transferKind,stateToken=message.payload.type=="state-page" and message.payload.token or nil,audience=message.payload.audience,wireAudience=message.payload.audience,target=message.target,priority=message.priority,raidId=message.payload.raidId or operation and operation.raidId,responseRequest=message.payload.request,job=self.codec.BeginEncode(message.payload),
                sessionDeletion=self:IsEmptySessionDeletion(operation),
                requestId=FindRequest(message.target,message.payload.request) and message.payload==FindRequest(message.target,message.payload.request).payload and message.payload.request or nil,
                advertisement=(message.payload.type=="summary" or message.payload.type=="raid-summary") and {generation=message.payload.generation,entries=message.payload.summary.entries} or nil,
                receipt=operation and {audience=message.payload.audience and CopyAudience(message.payload.audience) or nil,peer=message.target,peerSession=self.peers[message.target] and self.peers[message.target].session,
                    raidId=operation.raidId,origin=operation.origin,sequence=operation.sequence,operationId=operation.id} or nil}
        end
        local encoding=self.encoding
        if not Runnable(encoding.priority,self:DataRaid(encoding)) then return end
        local done,text,failure=encoding.job:Step(Sync.limits.codecNodes)
        if not done then return end
        self.encoding=nil
        if failure then Reject(failure,encoding.target,"encode");return end
        self.sequence=self.sequence+1
        local recipient=self.peers[encoding.target]
        local preferGroup=encoding.priority==0 and options.backgroundAllowed and not Value(options.backgroundAllowed)
        local ackPeer=encoding.audience and Primary(encoding.audience,nil,preferGroup)
        if encoding.audience and not ackPeer or not encoding.audience and (not recipient or recipient.unavailable or recipient.blocked) then return end
        local session=self.session..":"..(encoding.audience and "*" or recipient.session)
        local size=math.min(160,Sync.limits.packet-string.len(encoding.target)-string.len(session)-44-(ackPeer and string.len(ackPeer)+1 or 0))
        if size<32 then Reject("chunk-envelope-limit",encoding.target,"encode");return end
        local total=math.ceil(string.len(text)/size)
        if total>16384 then Reject("chunk-count-limit",encoding.target,"encode");return end
        self.outgoing={messageKind=encoding.messageKind,transferKind=encoding.transferKind,stateToken=encoding.stateToken,audience=encoding.audience,wireAudience=encoding.wireAudience,ackPeer=ackPeer,raidId=encoding.raidId,target=encoding.target,session=session,id=tostring(self.sequence),priority=encoding.priority,text=text,size=size,total=total,ack=0,sent=0,activity=Now(),attempts=0,requestId=encoding.requestId,responseRequest=encoding.responseRequest,advertisement=encoding.advertisement,sessionDeletion=encoding.sessionDeletion}
        if encoding.receipt then
            if CountMap(self.sentOperations)>=128 then
                local oldest
                for id in pairs(self.sentOperations) do if not oldest or tonumber(id)<tonumber(oldest) then oldest=id end end
                self.sentOperations[oldest]=nil
            end
            self.sentOperations[self.outgoing.id]=encoding.receipt
        end
    end
    local function Send(text,prefix,outgoing)
        prefix=prefix or Sync.PREFIX
        local cost=string.len(text)+string.len(prefix)
        if self.tokens<cost then return false end
        local flowRate=self.budgetRate and (self:TurboRateFor(outgoing) or Sync.limits.rate)
        if flowRate and self:BandwidthDelay(cost,self.lastTick,outgoing,flowRate)>0 then return false end
        if string.len(text)>Sync.limits.packet then Reject("packet-limit");return false end
        local ok,result=pcall(options.send,prefix,text,"GUILD")
        if not ok or result==false then
            -- A client API failure is not token backpressure. Stop queued work
            -- and keep an actionable error instead of retrying every frame.
            Failure("send-failed",nil,"send",ok and "messaging API returned false" or LogText(result));self:Stop("send-failed");return false
        end
        self:SpendBandwidth(cost,outgoing,flowRate)
        self.stats.sentBytes=self.stats.sentBytes+cost;self.revision=self.revision+1;return true
    end
    local function Serving(name,id)
        for _,task in ipairs(self.exports) do if task.peer==name and (not id or task.raidId==id or task.operation and task.operation.raidId==id) then return true end end
        for _,task in ipairs(self.outbox) do if task.target==name and (not id or WorkRaid(task)==id) then return true end end
        for _,field in ipairs(streamFields) do local task=self[field];if task and task.target==name and (not id or task.raidId==id) then return true end end
        return false
    end
    function self:Tick()
        if not Ready() then return false end
        self:RefreshPresence()
        for token,cancel in pairs(self.stateCancels or emptyValues) do
            local peer=self.peers[cancel.peer]
            if not peer or not peer.connected or peer.session~=cancel.session or peer.unavailable or peer.blocked or Queue(cancel.peer,cancel.payload,1) then self.stateCancels[token]=nil end
            break
        end
        local now=Now()
        self:UpdateThroughput(now)
        if self.drainingRaidId and now>=self.drainUntil then self.drainingRaidId=nil;self.statusDirty=true end
        RefreshPauses()
        self.turbo:Tick(now)
        self:RefillTokens(now)
        for name in pairs(self.peers) do if not Authority(name) then RemovePeer(name) end end
        for name,peer in pairs(self.peers) do
            if peer.activeSessionCheckUntil and now>=peer.activeSessionCheckUntil then
                peer.activeSessionCheckUntil=nil;self.statusDirty=true
            end
            if peer.drainingRaidId and now>=peer.drainUntil then peer.drainingRaidId=nil;self.statusDirty=true end
            for id,progress in pairs(peer.advertised or emptyValues) do
                if progress.transferring and Serving(name,id) then progress.activity=now end
                local snapshotExpired=progress.transferKind=="snapshot" and progress.snapshotToken and not (self.stateCache and self.stateCache[progress.snapshotToken])
                if progress.transferring and (snapshotExpired or progress.sent and Runnable(Priority(id),id) and now-progress.activity>Sync.limits.timeout) then
                    -- Final raid completion can wait on a different source. It
                    -- is not proof this officer lost a confirmed operation.
                    progress.transferring=nil;progress.sent=nil;progress.snapshotToken=nil;self.statusDirty=true
                end
            end
        end
        for key,transfer in pairs(self.incoming) do
            if Runnable(transfer.priority,transfer.raidId) then
                if now-transfer.activity>Sync.limits.timeout then
                    if transfer.multicast and transfer.ackPeer~=self.actor then
                        ReleaseIncoming(key);local peer=self.peers[transfer.sender];if peer then peer.needsSummary=true;peer.offset=0 end;self.statusDirty=true
                    else InterruptPeer(transfer.sender,"transfer-timeout","receive",tostring(transfer.received).." of "..tostring(transfer.total),transfer.statusRaidId,transfer.transferKind) end
                elseif transfer.ackRetryAt and now>=transfer.ackRetryAt then
                    -- A lost ACK can stall both directions at this window. One
                    -- bounded repeat can recover it without another data part.
                    transfer.ackRetryAt=nil;self:QueueReceivedAck(transfer)
                end
            end
        end
        for key,cached in pairs(self.completed) do if now-cached.time>60 then self.completed[key]=nil end end
        for token,export in pairs(self.stateCache or emptyValues) do
            if StateTokenBusy(token) then export.activity=now end
            if not next(export.waiters) and now-export.activity>60 then
            self.stateCache[token]=nil
            if self.stateExports and self.stateExports[export.raidId]==export then self.stateExports[export.raidId]=nil end
        end end
        if self.request and self.request.sent and Runnable(self.request.priority,self.request.payload.raidId) and now-self.request.activity>Sync.limits.timeout then
            local request=self.request.payload
            local description=request.type=="summary-request" and "the raid list request"
                or request.raidId and "the request for raid "..RaidLabel(request.raidId) or "the request for a missing raid change"
            local kind=request.type=="state-request" and "snapshot" or request.history==true and "history" or "updates"
            InterruptPeer(self.request.peer,"source-timeout","request",description,request.raidId,kind)
            self.stats.retries=self.stats.retries+1
        end
        if self.deltaAt and now>=self.deltaAt then
            local remaining=false
            for name,peer in pairs(self.peers) do
                for id,offset in pairs(peer.dirtyRaids or emptyValues) do
                    if peer.connected and not peer.blocked and not peer.unavailable and Allowed(id) and Count(self.outbox)<Sync.limits.outbox then
                        peer.deltaSnapshots=peer.deltaSnapshots or {}
                        local snapshot=peer.deltaSnapshots[id]
                        if not snapshot then
                            local entries=self.journal.GetRaidSyncInventory(self.db,id)
                            if entries then snapshot={entries=self:AdvertisedInventory(entries,peer),generation=self.generation};peer.deltaSnapshots[id]=snapshot end
                        end
                        local summary=snapshot and {schema=self.journal.schema,entries={},total=Count(snapshot.entries)}
                        if summary then
                            for index=offset+1,math.min(summary.total,offset+Sync.limits.summary) do table.insert(summary.entries,snapshot.entries[index]) end
                            if offset+Count(summary.entries)<summary.total then summary.nextOffset=offset+Count(summary.entries) end
                            if offset==0 and not (peer.inventory and peer.inventory.raids[id]) then self:AttachSummaryLabels(summary) end
                            self.sequence=self.sequence+1
                            local delta={type="raid-summary",request=self.sequence,raidId=id,offset=offset,summary=summary,generation=snapshot.generation,
                                activeRaidId=ActiveRaid(),activeGeneration=snapshot.generation~=self.generation and self.generation or nil,
                                drainingRaidId=self:LocalDrainingRaid(),transferPlan=self.transferPlanning}
                            local tip=peer.csrTips and peer.csrTips[id]
                            if tip then
                                for _,entry in ipairs(summary.entries) do
                                    if entry.origin==tip.origin and entry.first<=tip.sequence and entry.last>=tip.sequence then
                                        delta.csrOrigin,delta.csrSequence=tip.origin,tip.sequence;break
                                    end
                                end
                            end
                            if Queue(name,delta,Priority(id)==1 and 0 or 1) then
                                if delta.csrSequence then peer.csrTips[id]=nil end
                                peer.dirtyRaids[id]=summary.nextOffset
                                if not summary.nextOffset then
                                    peer.deltaSnapshots[id]=nil
                                    if peer.redirty and peer.redirty[id] then peer.redirty[id]=nil;peer.dirtyRaids[id]=0 end
                                end
                                peer.advertised=peer.advertised or {}
                                local progress=peer.advertised[id] or {confirmed=0};peer.advertised[id]=progress
                                progress.generation=snapshot.generation;progress.activity=now
                            end
                        end
                    elseif not Allowed(id) then peer.dirtyRaids[id]=nil end
                end
                if peer.connected and not peer.unavailable and not peer.blocked and next(peer.dirtyRaids or emptyValues) then remaining=true end
            end
            self.deltaAt=remaining and now+0.2 or nil
        end
        if self.announce then
            Hello();self.announce=nil
        end
        if self.discoveryAt and now>=self.discoveryAt then
            Hello();self.discoveryRemaining=self.discoveryRemaining-1
            self.discoveryAt=self.discoveryRemaining>0 and now+3 or nil
        end
        if self.pathAnnouncementAt and now>=self.pathAnnouncementAt and Hello() then self.pathAnnouncementAt=nil end
        self:RunPeerRecovery(now)
        for index,decode in ipairs(self.decodes) do
            if Runnable(decode.priority,decode.raidId) and self:DecodeReady(decode) then
                local held=false
                local done,payload,failure
                if decode.payload then done=true;payload=decode.payload
                else
                    if not decode.job then
                        decode.owned=self.codec.BeginDecode==self.ownedDecoder
                        decode.job=self.codec.BeginDecode(table.concat(decode.chunks));decode.chunks=nil
                    end
                    done,payload,failure=decode.job:Step(Sync.limits.codecNodes)
                end
                if done then
                    local id=type(payload)=="table" and (payload.raidId or type(payload.operation)=="table" and payload.operation.raidId)
                    local rank=id and (self:IsCSROperation(payload.operation) and 0 or Priority(id))
                    if not failure and type(payload)=="table" and (payload.type=="operation" or payload.type=="state-page") and rank
                        and not self:IsEmptySessionDeletion(payload.operation) and not Runnable(rank,id) then
                        decode.payload=payload;decode.job=nil;decode.priority=rank;decode.raidId=id;break
                    end
                    held=not failure and not self:DecodeReady(decode,payload)
                    if held then decode.payload=payload;decode.job=nil
                    else
                        table.remove(self.decodes,index);self.bufferBytes=self.bufferBytes-decode.bytes
                        if failure then
                            Reject(failure,decode.sender,"decode")
                            local peer=self.peers[decode.sender]
                            if peer then peer.blocked=true;peer.blockReason=failure end
                            if self.request and self.request.peer==decode.sender then self.request=nil end
                        elseif self.peers[decode.sender] and Authority(decode.sender) then
                            self.dispatchBytes=decode.bytes
                            local accepted=Dispatch(self.peers[decode.sender],payload,decode.receiptId,decode.receiptSession,decode.owned)
                            self.dispatchBytes=nil
                            if not accepted then
                                self.peers[decode.sender].blocked=true;self.peers[decode.sender].blockReason=self.lastError
                                if self.request and self.request.peer==decode.sender then self.request=nil end
                            end
                        end
                    end
                end
                if not held then break end
            end
        end
        local pendingIndex=PendingReady()
        if pendingIndex then
            local pending=table.remove(self.pendingApplications,pendingIndex);self.pendingBytes=self.pendingBytes-pending.bytes
            local peer=self.peers[pending.peer]
            if peer and peer.session==pending.session and not peer.unavailable and not peer.blocked and Allowed(pending.payload.operation.raidId) then
                self.dispatchBytes=pending.bytes;ApplyIncomingOperation(peer,pending.payload,pending.receiptId,pending.receiptSession,pending.request,true);self.dispatchBytes=nil
            end
        end
        StateWorkers()
        FinishCatchup()
        for name,peer in pairs(self.peers) do
            if peer.connected and not peer.blocked and not peer.unavailable then
                local plan=peer.historyPlan
                if plan and (plan.cancelled or plan.reportedRaid and not self:SingleHistorySource(peer)) then
                    self:ReportHistoryCompletion(peer,true)
                end
                for id,generation in pairs(peer.completionPending or emptyValues) do
                    if Count(self.outbox)>=Sync.limits.outbox then break end
                    self.sequence=self.sequence+1
                    if self:QueueWithReceiveProgress(peer,{type="caught-up",request=self.sequence,raidId=id,generation=generation},1) then peer.completionPending[id]=nil end
                end
            end
        end
        Schedule();Export();Encode()
        local outgoing=self.outgoing
        if outgoing and outgoing.audience then
            -- A fresh login with the same name lacks the old multicast prefix.
            local primary=self.peers[outgoing.ackPeer]
            if not primary or outgoing.audience[outgoing.ackPeer]~=primary.session or not primary.connected or primary.unavailable or primary.blocked then
                local replacement=Primary(outgoing.audience,outgoing.ackPeer)
                if replacement then outgoing.ackPeer=replacement;outgoing.ack=0;outgoing.sent=0;outgoing.activity=now;outgoing.attempts=0;outgoing.rttSentAt=nil;outgoing.pressureUntil=nil
                else self.outgoing=nil;outgoing=nil end
            end
        end
        if outgoing and outgoing.sent>outgoing.ack and Runnable(outgoing.priority,self:DataRaid(outgoing)) and now-outgoing.activity>Sync.limits.retry then
            if outgoing.attempts<3 then
                self:TrackRoundTripRetry(outgoing)
                if self:TurboRateFor(outgoing) then self.turbo:NoteRetry(outgoing.ackPeer or outgoing.target) end
            end
            outgoing.rttSentAt=nil
            outgoing.sent=outgoing.ack;outgoing.activity=now;outgoing.attempts=outgoing.attempts+1;self.stats.retries=self.stats.retries+1
            if outgoing.attempts>3 then
                InterruptPeer(outgoing.ackPeer or outgoing.target,"transfer-timeout","acknowledgement",tostring(outgoing.ack).." of "..tostring(outgoing.total),outgoing.raidId,outgoing.transferKind)
                local replacement=outgoing.audience and Primary(outgoing.audience,outgoing.ackPeer)
                if replacement then outgoing.ackPeer=replacement;outgoing.ack=0;outgoing.sent=0;outgoing.activity=now;outgoing.attempts=0
                else if self.outgoing==outgoing then self.outgoing=nil end;outgoing=nil end
            end
        end
        for packet=1,Sync.limits.packetsPerTick do
            local text,turboPeer=self.controls[1]
            if not text then
                text,turboPeer=self.turbo:GetPacket(now)
            end
            if text then
                if not Send(text,turboPeer and Sync.TURBO_PREFIX or nil) then break end
                if turboPeer then self.turbo:OnPacketSent(now,turboPeer) else table.remove(self.controls,1) end
            elseif outgoing and (not outgoing.pressureUntil or now>=outgoing.pressureUntil) and Runnable(outgoing.priority,self:DataRaid(outgoing)) and outgoing.sent<outgoing.total and outgoing.sent<outgoing.ack+Sync.limits.window then
                local index=outgoing.sent+1
                -- A request follows local scheduling but the source must be able
                -- to decode it even when its policy defers the requested data.
                local wirePriority=outgoing.requestId and math.min(1,outgoing.priority) or outgoing.priority
                text=table.concat({"D",outgoing.target,outgoing.session,outgoing.id,tostring(index),tostring(outgoing.total),tostring(wirePriority)..(outgoing.ackPeer and ","..outgoing.ackPeer or ""),string.sub(outgoing.text,(index-1)*outgoing.size+1,index*outgoing.size)},"~")
                if not Send(text,nil,outgoing) then break end
                -- Match only a first transmission at a cumulative ACK boundary.
                if index>(outgoing.everSent or 0) and outgoing.attempts==0 and (index==outgoing.total or math.mod(index,Sync.limits.window)==0) then
                    self:MarkRoundTrip(outgoing,index)
                end
                outgoing.sent=index;outgoing.everSent=math.max(outgoing.everSent or 0,index);outgoing.activity=now
                if outgoing.advertisement then
                    -- A queued inventory may wait behind a large transfer to
                    -- another officer. Its recipient cannot complete it yet.
                    local peer=self.peers[outgoing.target]
                    for _,entry in ipairs(outgoing.advertisement.entries) do
                        local progress=peer and peer.advertised and peer.advertised[entry.raidId]
                        if progress and progress.generation==outgoing.advertisement.generation then progress.sent=true;progress.activity=now end
                    end
                end
                local sentRequest=outgoing.requestId and FindRequest(outgoing.target,outgoing.requestId)
                if sentRequest then
                    -- Queueing behind another officer's transfer is local work,
                    -- not time spent waiting for this recipient to respond.
                    sentRequest.sent=true;sentRequest.activity=now
                end
            else break end
        end
        if self.statusDirty then Status(self.reason) end
        local working=self:HasWork()
        local run=self.syncRun
        if not working and (self.overallWork or run and not run.finished and run.done==run.total) then
            self.overallCache=nil
            if self:GetOverallStatus().state=="up-to-date" then
                self.overallWork=nil;self.overallPhase=nil
                if run and run.done==run.total then run.finished=true end
            end
        end
        return working
    end
    function self:HasWork()
        if not self.enabled or self.pausedAt then return false end
        if self.turbo:NextWake(Now()) then return true end
        RefreshPauses()
        if StateWorkPending() or PendingReady() or next(self.stateCancels or emptyValues) then return true end
        if AwaitingStatePage() then return true end
        if next(self.catchupCandidates) then return true end
        if self.statusDirty then return true end
        if self.backgroundOutgoing and Runnable(self.backgroundOutgoing.priority,self:DataRaid(self.backgroundOutgoing)) then return true end
        if self.backgroundEncoding and Runnable(self.backgroundEncoding.priority,self:DataRaid(self.backgroundEncoding)) then return true end
        if self.backgroundRequest and Runnable(self.backgroundRequest.priority,self.backgroundRequest.payload.raidId) then return true end
        if Count(self.controls)>0 or self.announce or self.discoveryAt or self.pathAnnouncementAt or self.deltaAt or self.drainingRaidId or self:GetRecoveryWake() then return true end
        if self.request and Runnable(self.request.priority,self.request.payload.raidId) then return true end
        for _,transfer in pairs(self.incoming) do if Runnable(transfer.priority,transfer.raidId) then return true end end
        if self.outgoing and Runnable(self.outgoing.priority,self:DataRaid(self.outgoing)) then return true end
        if self.encoding and Runnable(self.encoding.priority,self:DataRaid(self.encoding)) then return true end
        for _,entry in ipairs(self.decodes) do if self:DecodeReady(entry) and Runnable(entry.priority,entry.raidId or self:DataRaid(entry)) then return true end end
        for _,entry in ipairs(self.outbox) do if Runnable(entry.priority,entry.raidId or self:DataRaid(entry)) then return true end end
        for _,entry in ipairs(self.exports) do if Runnable(entry.priority,entry.raidId or self:DataRaid(entry)) then return true end end
        if RunnableDependency() then
            for _,peer in pairs(self.peers) do if peer.connected and not peer.blocked and not peer.unavailable then return true end end
        end
        for _,peer in pairs(self.peers) do
            if peer.connected and not peer.blocked and not peer.unavailable then
                if peer.activeSessionCheckUntil or peer.drainingRaidId then return true end
                if next(peer.completionPending or emptyValues) then return true end
                for id,progress in pairs(peer.advertised or emptyValues) do if progress.transferring and progress.sent and Runnable(Priority(id),id) then return true end end
            end
            if peer.connected and not peer.blocked and not peer.unavailable and peer.needsSummary then return true end
            if peer.connected and not peer.blocked and not peer.unavailable then
                if RunnableHistory(peer) then return true end
                for _,summary in pairs(peer.liveSummaries or emptyValues) do
                    if RunnableSummary(peer,summary) then return true end
                end
                if peer.summary and RunnableSummary(peer,peer.summary) then return true end
            end
        end
        -- Publish a cleared rate once when there is no runnable transfer work.
        self:ClearThroughput()
        return self.statusDirty==true
    end
    local function LocalConfirmationRanges(raidId)
        local localRanges,offset,seen={},0,0
        while true do
            local summary=Summary(offset,8,raidId)
            if not summary then return nil end
            local complete=false
            for _,entry in ipairs(summary.entries) do
                if entry.raidId~=raidId then complete=true;break end
                seen=seen+1;if seen>128 then return nil,"confirmation-budget" end
                local ranges=localRanges[entry.origin] or {};localRanges[entry.origin]=ranges
                table.insert(ranges,{entry.first,entry.last})
            end
            if complete or not summary.nextOffset then break end
            offset=summary.nextOffset
        end
        return localRanges
    end
    function self:GetConfirmedFrontiers(raidId)
        if not Ready() or not Text(raidId,300) then return {} end
        local confirmed={}
        local localRanges
        local now=Now()
        for name,peer in pairs(self.peers) do
            local received=self.receipts[name] and self.receipts[name][raidId]
            if received and next(received) and not peer.unavailable and not peer.blocked and now-(peer.seen or 0)<=120 and Authority(name) then
                if not localRanges then
                    local reason
                    localRanges,reason=LocalConfirmationRanges(raidId)
                    if not localRanges then return confirmed,reason end
                end
                for origin,localList in pairs(localRanges) do
                    local ranges=received[origin] or emptyValues;local position,frontier=1,0
                    for _,required in ipairs(localList) do
                        local cursor=required[1]
                        while ranges[position] and ranges[position][2]<cursor do position=position+1 end
                        while ranges[position] and ranges[position][1]<=cursor do
                            frontier=math.min(required[2],ranges[position][2]);cursor=frontier+1
                            if cursor>required[2] then break end
                            position=position+1
                        end
                        if cursor<=required[2] then break end
                    end
                    if frontier>0 then confirmed[origin]=math.max(confirmed[origin] or 0,frontier) end
                end
            end
        end
        return confirmed
    end
    function self:NextWake()
        if not self:HasWork() then return nil end
        local now=Now()
        if self.statusDirty or StateWorkPending() or PendingReady() or next(self.stateCancels or emptyValues) and Count(self.outbox)<Sync.limits.outbox then return now end
        if not self.outgoing and not self.encoding and (self.backgroundOutgoing and Runnable(self.backgroundOutgoing.priority,self:DataRaid(self.backgroundOutgoing))
            or self.backgroundEncoding and Runnable(self.backgroundEncoding.priority,self:DataRaid(self.backgroundEncoding))) then return now end
        if not self.request and self.backgroundRequest and Runnable(self.backgroundRequest.priority,self.backgroundRequest.payload.raidId) then return now end
        if next(self.catchupCandidates) then return now end
        if self.announce or (self.encoding and Runnable(self.encoding.priority,self:DataRaid(self.encoding))) then return now end
        for _,entry in ipairs(self.decodes) do if self:DecodeReady(entry) and Runnable(entry.priority,entry.raidId or self:DataRaid(entry)) then return now end end
        for _,entry in ipairs(self.exports) do if Runnable(entry.priority,entry.raidId or entry.operation and entry.operation.raidId) and Count(self.outbox)<Sync.limits.outbox then return now end end
        if not self.outgoing then for _,entry in ipairs(self.outbox) do if Runnable(entry.priority,entry.raidId or self:DataRaid(entry)) then return now end end end
        local wake=self.discoveryAt
        if self.drainingRaidId and (not wake or self.drainUntil<wake) then wake=self.drainUntil end
        if self.throughputAt and (not wake or self.throughputAt<wake) then wake=self.throughputAt end
        local turboWake=self.turbo:NextWake(now)
        local turboReady=self.turbo:PacketReady(now)
        if turboWake and (not turboReady or turboWake>now) and (not wake or turboWake<wake) then wake=turboWake end
        if self.pathAnnouncementAt and (not wake or self.pathAnnouncementAt<wake) then wake=self.pathAnnouncementAt end
        local recover=self:GetRecoveryWake()
        if recover and (not wake or recover<wake) then wake=recover end
        local importing,source=AwaitingStatePage()
        if importing and not self.request then
            local deadline=not importing.leader or importing.leader==self.actor or importing.repair and now or (importing.activity or now)+Sync.limits.timeout
            if type(deadline)~="number" then deadline=now end
            deadline=math.max(deadline,source.cooldown or now)
            if not wake or deadline<wake then wake=deadline end
        end
        if self.deltaAt and (not wake or self.deltaAt<wake) then wake=self.deltaAt end
        local outgoing=self.outgoing
        if Count(self.controls)>0 or turboReady or (outgoing and Runnable(outgoing.priority,self:DataRaid(outgoing))
            and outgoing.sent<math.min(outgoing.total,outgoing.ack+Sync.limits.window)) then
            local control=Count(self.controls)>0 or turboReady
            local prefix=turboReady and Count(self.controls)==0 and Sync.TURBO_PREFIX or Sync.PREFIX
            local ready=now+self:BandwidthDelay(Sync.limits.packet+string.len(prefix),now,not control and outgoing or nil)
            if outgoing and outgoing.pressureUntil and not control then ready=math.max(ready,outgoing.pressureUntil) end
            if not wake or ready<wake then wake=ready end
        elseif outgoing and Runnable(outgoing.priority,self:DataRaid(outgoing)) then
            local retry=outgoing.activity+Sync.limits.retry;if not wake or retry<wake then wake=retry end
        end
        if self.request and self.request.sent and Runnable(self.request.priority,self.request.payload.raidId) then
            local timeout=self.request.activity+Sync.limits.timeout;if not wake or timeout<wake then wake=timeout end
        end
        for _,transfer in pairs(self.incoming) do
            if Runnable(transfer.priority,transfer.raidId) then
                local timeout=transfer.activity+Sync.limits.timeout
                if transfer.ackRetryAt then timeout=math.min(timeout,transfer.ackRetryAt) end
                if not wake or timeout<wake then wake=timeout end
            end
        end
        for _,peer in pairs(self.peers) do
            if peer.connected and not peer.blocked and not peer.unavailable then
                local checkUntil=peer.activeSessionCheckUntil
                if checkUntil and (not wake or checkUntil<wake) then wake=checkUntil end
                if peer.drainingRaidId and (not wake or peer.drainUntil<wake) then wake=peer.drainUntil end
                if next(peer.completionPending or emptyValues) and Count(self.outbox)<Sync.limits.outbox then return now end
                for id,progress in pairs(peer.advertised or emptyValues) do
                    if progress.transferring and progress.sent and Runnable(Priority(id),id) then local deadline=progress.activity+Sync.limits.timeout;if not wake or deadline<wake then wake=deadline end end
                end
            end
            if not self.request and peer.connected and not peer.blocked and not peer.unavailable then
                if peer.cooldown and peer.cooldown>now then
                    if not wake or peer.cooldown<wake then wake=peer.cooldown end
                elseif peer.needsSummary or RunnableDependency() or RunnableHistory(peer) then return now
                else
                    for _,summary in pairs(peer.liveSummaries or emptyValues) do
                        if RunnableSummary(peer,summary) then return now end
                    end
                    if peer.summary and RunnableSummary(peer,peer.summary) then return now end
                end
            end
        end
        return wake and math.max(now,wake) or nil
    end
    return self
end
Sync.Create=Sync.New
