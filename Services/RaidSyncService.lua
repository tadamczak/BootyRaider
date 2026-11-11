local Raider=BootyRaider
Raider.Services=Raider.Services or {}
local Sync={PREFIX="BRSYNC1",protocol=5,policy=4}
Raider.Services.RaidSync=Sync
-- Accommodate one incoming stream per supported peer while retaining the
-- aggregate byte cap and incremental single-job codec budget.
Sync.limits={packet=240,rate=1024,burst=2048,packetsPerTick=8,codecNodes=128,
    peers=12,outbox=4,incoming=12,bufferBytes=2097152,window=4,summary=8,range=16,retry=3,timeout=15,progressRaids=512,progressRanges=2048}

-- The installed 1.12 addons use SendAddonMessage(prefix,text,"GUILD") and
-- CHAT_MSG_ADDON(prefix,text,channel,sender). GUILD + recipient routing avoids
-- assuming the later WHISPER API. Routing is not encryption or authentication.
local requestFields={"request","backgroundRequest"}
local streamFields={"outgoing","backgroundOutgoing","encoding","backgroundEncoding"}
local function Count(values) return table.getn(values) end
local function Text(value,maximum)
    return type(value)=="string" and string.len(value)>0 and string.len(value)<=maximum and not string.find(value,"[%c|~]")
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
local function LogText(value)
    -- Error details may include remote labels; never interpret chat escapes.
    return string.gsub(string.sub(tostring(value),1,120),"[%c|]","?")
end

function Sync.New(options)
    options=options or {}
    local self={options=options,journal=options.journal or Raider.Services.RaidJournal,
        codec=options.codec or Raider.Services.RaidSyncCodec,db=options.db,enabled=false,
        peers={},incompatiblePeers={},retiredSessions={},outbox={},controls={},incoming={},completed={},decodes={},exports={},dependencies={},sentOperations={},receipts={},receiptRanges=0,
        sequence=0,generation=0,revision=0,tokens=Sync.limits.burst,bufferBytes=0,catchup={},catchupCandidates={},catchupTargets={},
        stats={sentBytes=0,receivedBytes=0,applied=0,duplicates=0,conflicts=0,retries=0,rejected=0}}
    local function Now() return options.now and options.now() or 0 end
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
    local function Allowed(raidId)
        return not raidId or (not options.isRaidEnabled or options.isRaidEnabled(raidId)) and not (self.db.raidSyncDisabled and self.db.raidSyncDisabled[raidId])
    end
    local function ActiveRaid() local id=Value(options.activeRaidId);return Allowed(id) and id or nil end
    local function Summary(offset,limit,priority)
        return self.journal.GetSyncSummary(self.db,offset,limit,priority,Allowed,self.db.raidSyncPolicyRevision or 0)
    end
    local function Priority(raidId)
        if raidId and raidId==ActiveRaid() then return 1 end
        for _,peer in pairs(self.peers) do if peer.connected and peer.activeRaidId==raidId then return 2 end end
        local priority=options.priority and options.priority(raidId) or 3
        return priority==1 and 1 or priority==2 and 2 or 3
    end
    local function Dirty(peer,id)
        peer.dirtyRaids=peer.dirtyRaids or {}
        if peer.dirtyRaids[id]==nil then peer.dirtyRaids[id]=0 end
        if peer.deltaSnapshots and peer.deltaSnapshots[id] then peer.redirty=peer.redirty or {};peer.redirty[id]=true end
        self.deltaAt=self.deltaAt or Now()+0.2
    end
    local function Runnable(priority,raidId)
        if priority<=1 then return true end
        if Value(options.inCombat)==true then return false end
        if not options.backgroundAllowed or Value(options.backgroundAllowed)==true then return true end
        for _,peer in pairs(self.peers) do if peer.connected and peer.activeRaidId==raidId then return true end end
        return false
    end
    local function FindRequest(peer,id)
        if self.request and self.request.peer==peer and self.request.id==id then return self.request end
        if self.backgroundRequest and self.backgroundRequest.peer==peer and self.backgroundRequest.id==id then return self.backgroundRequest end
    end
    local function DropRequest(request)
        if self.request==request then self.request=nil end
        if self.backgroundRequest==request then self.backgroundRequest=nil end
    end
    local function PauseClock(work,allowed)
        if not work or not work.activity then return end
        if not allowed then work.policyPausedAt=work.policyPausedAt or Now()
        elseif work.policyPausedAt then
            work.activity=work.activity+math.max(0,Now()-work.policyPausedAt);work.policyPausedAt=nil
        end
    end
    local function RefreshPauses()
        PauseClock(self.request,self.request and Runnable(self.request.priority,self.request.payload.raidId))
        PauseClock(self.outgoing,self.outgoing and Runnable(self.outgoing.priority,self.outgoing.raidId))
        PauseClock(self.backgroundRequest,false);PauseClock(self.backgroundOutgoing,false)
        for _,transfer in pairs(self.incoming) do PauseClock(transfer,Runnable(transfer.priority,transfer.raidId)) end
        for _,peer in pairs(self.peers) do for id,progress in pairs(peer.advertised or {}) do PauseClock(progress,Runnable(Priority(id),id)) end end
    end
    local function Ready()
        if not self.enabled then return false,"disabled" end
        if Value(options.scope)~=self.scope then self:Stop("guild-scope-changed");return false,"guild-scope-changed" end
        if not DirectoryReady() then
            if not self.pausedAt then self.pausedAt=Now();self.pauseReason=self.reason;Status("directory-not-ready") end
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
                for _,progress in pairs(peer.advertised or {}) do progress.activity=progress.activity+duration end
            end
            if self.discoveryAt then self.discoveryAt=self.discoveryAt+duration end
            self.lastTick=self.lastTick+duration;self.pausedAt=nil
            local reason=self.pauseReason;self.pauseReason=nil;Status(reason or "discovering")
        end
        return true
    end
    function self:RefreshReadiness() return Ready() end
    local function WorkRaid(work)
        local payload=work and (work.payload or work)
        return payload and (payload.raidId or payload.operation and payload.operation.raidId or payload.receipt and payload.receipt.raidId)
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
        for id,progress in pairs(peer and peer.advertised or {}) do if progress.transferring then ids[id]=true end end
        return ids
    end
    local function Failure(reason,name,stage,detail)
        local owner=self.peers[name or ""] or self
        local key=tostring(reason)..":"..tostring(stage)
        if owner==self then key=key..":"..tostring(name) end
        self.lastError=reason;self.lastErrorRaids=PeerRaids(name);self.lastErrorGlobal=not name
        owner.failureRaids=self.lastErrorRaids
        self.revision=self.revision+1;self.statusDirty=true
        if owner.failureKey==key then self.lastErrorMessage=owner.failureMessage;return end
        owner.failureKey=key
        local who=name and LogText(name) or "client"
        local message
        if stage=="offline" then message="Sync paused: "..who.." went offline."
        elseif stage=="request" then message="No reply from "..who.." to "..detail.."."
        elseif stage=="receive" then message="Stopped receiving data from "..who.." ("..detail.." parts received)."
        elseif stage=="acknowledgement" then message=who.." did not acknowledge sent data after 3 retries ("..detail.." parts confirmed)."
        elseif stage=="completion" then message=who.." did not confirm synchronization of raid "..detail.."."
        elseif stage=="decode" then message="Could not read data from "..who.."."
        elseif stage=="encode" then message="Could not prepare data for "..who.."."
        elseif stage=="send" then message="Client could not send a synchronization message: "..detail.."."
        else message="Sync with "..who..": "..(failureReasons[reason] or messages[reason] or "Data was rejected during validation.") end
        message=message.." ["..LogText(reason).."]"
        owner.failureMessage=message;self.lastErrorMessage=message
        if options.onFailure then options.onFailure(message,reason,name) end
    end
    local function RaidLabel(id)
        local record=id and self.journal.GetRecord(self.db,id,"raid:metadata")
        return LogText(record and record.value and record.value.id or id or "unknown")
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
    local function Hello(target)
        return Control(table.concat({"H",target or "*",self.session,tostring(Sync.protocol),tostring(self.journal.schema),tostring(Sync.policy),tostring(self.generation),EncodeScope(self.scope)},"~"))
    end
    local function Queue(target,payload,priority)
        if Count(self.outbox)>=Sync.limits.outbox then return false,"outbox-backpressure" end
        local peer=self.peers[target]
        if not peer or peer.unavailable or peer.blocked then return false,"handshake-pending" end
        payload.scope=self.scope
        payload.recipientSession=peer.session
        table.insert(self.outbox,{target=target,payload=payload,priority=priority or 1})
        return true
    end
    local function Request(peer,payload,priority)
        self.sequence=self.sequence+1;payload.request=self.sequence
        local queued,failure=Queue(peer.name,payload,priority)
        if not queued then return false,failure end
        peer.scheduledAt=Now()
        self.request={peer=peer.name,id=payload.request,payload=payload,priority=priority,started=Now(),activity=Now(),generation=peer.generation}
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
    local function ObserveInventory(peer,summary,offset,delta)
        if not peer.inventory or offset==0 and not delta then peer.inventory={raids={},generation=tonumber(peer.generation)} end
        local inventory=peer.inventory
        for _,entry in ipairs(summary.entries) do
            local id=entry.raidId
            if not self.catchupTargets[id] and CountMap(self.catchupTargets)>=Sync.limits.progressRaids then return false,"progress-raid-limit" end
            local targets=self.catchupTargets[id] or {};self.catchupTargets[id]=targets
            local key=entry.origin.."\031"..entry.first..":"..entry.last
            if not targets[key] then
                if self.progressRanges>=Sync.limits.progressRanges then return false,"progress-range-limit" end
                targets[key]={raidId=id,origin=entry.origin,first=entry.first,last=entry.last};self.progressRanges=self.progressRanges+1
            end
            if not inventory.raids[id] and CountMap(inventory.raids)>=Sync.limits.progressRaids then return false,"progress-raid-limit" end
            if not delta and inventory.openRaid and inventory.openRaid~=id then
                inventory.raids[inventory.openRaid].closed=true;self.catchupCandidates[inventory.openRaid]=true
            end
            if not delta then inventory.openRaid=id end;inventory.raids[id]=inventory.raids[id] or {ranges={}}
            if delta then
                if inventory.raids[id].generation~=summary.generation then inventory.raids[id].sent=nil end
                inventory.raids[id].delta=true;inventory.raids[id].generation=summary.generation;inventory.raids[id].closed=not summary.nextOffset end
            local missing=self.journal.GetMissingRanges(self.db,{schema=1,entries={entry}},1)
            if missing and missing[1] then self.catchup[id]=true;inventory.raids[id].ranges[key]=targets[key] end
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
                    for _,peer in pairs(self.peers) do QueueCompletion(peer,id) end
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
    local function ClearPeerWork(name)
        local peer=self.peers[name]
        if peer then
            peer.advertised=nil;peer.completionPending=nil;peer.liveSummaries=nil;peer.deltaCursors=nil;peer.urgentRanges=nil
            peer.deltaSnapshots=nil;peer.redirty=nil;peer.dirtyRaids=nil;peer.snapshot=nil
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
        if peer.connected then
            for name,other in pairs(self.peers) do if name~=peer.name and other.connected and not other.blocked and not other.unavailable then
                for id in pairs(peer.relayRaids or {}) do other.dirtyRaids=other.dirtyRaids or {};other.dirtyRaids[id]=0;self.deltaAt=self.deltaAt or Now()+0.2 end
            end end
        end
        if peer.connected and options.onDisconnected then options.onDisconnected(peer.name,reason,reported) end
        peer.connected=false
    end
    local function InterruptPeer(name,reason,stage,detail)
        local peer=self.peers[name]
        if not peer then return end
        Failure(reason,name,stage,detail)
        peer.interruptedRaids=peer.failureRaids
        ClearPeerWork(name);Disconnect(peer,reason,true)
        peer.unavailable=true;peer.interrupted=reason;peer.needsSummary=nil;peer.summary=nil;peer.offset=0;peer.contactConfirmed=nil
    end
    local function RemovePeer(name,reason)
        local peer=self.peers[name]
        reason=reason or "peer-authority-lost"
        if reason~="incompatible-peer" then Failure(reason,name) end
        if peer then Disconnect(peer,reason,true) end
        ClearPeerWork(name);self.peers[name]=nil
        local receipts=self.receipts[name]
        for _,raid in pairs(receipts or {}) do for _,ranges in pairs(raid) do self.receiptRanges=self.receiptRanges-Count(ranges) end end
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
        for _,progress in pairs(peer.advertised or {}) do if progress.transferring then return true end end
        return false
    end
    local function PeerBusy(peer)
        local name=peer.name
        if HasPendingDelivery(peer) or peer.completionPending and next(peer.completionPending)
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
                or not Integer(entry.high,9007199254740991) or entry.high<entry.last then return false end
        end
        return true
    end
    local function Dependency(operation,peer,restore,priority)
        local owner=self.dependencies[operation.id]
        if owner then owner.waitingFor={} end
        for _,change in ipairs(operation.changes or {}) do
            for _,id in ipairs(change.bases or (change.base and {change.base} or {})) do
                local known=self.journal.GetOperation(self.db,id)
                if not known or (restore and known.compacted) then
                    if CountMap(self.dependencies)>=128 and not self.dependencies[id] then return false,"dependency-limit" end
                    local previous=self.dependencies[id]
                    self.dependencies[id]={peer=peer,raidId=operation.raidId,priority=priority or previous and previous.priority,waitingFor=previous and previous.waitingFor}
                    if owner then owner.waitingFor[id]=true end
                end
            end
        end
        return true
    end
    local function CancelWire(target,request,transfer)
        if request then Control(table.concat({"X",target,self.session,tostring(transfer or 0),tostring(request)},"~")) end
    end
    local function CancelExports(name,request,raidId)
        for _,field in ipairs(streamFields) do
            local work=self[field]
            if work and work.target==name and (not request or work.responseRequest==request) and (not raidId or WorkRaid(work)==raidId) then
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
        for key,summary in pairs(peer.liveSummaries or {}) do
            local remove=key==id
            for _,entry in ipairs(summary.entries or {}) do if entry.raidId==id then remove=true;break end end
            if remove then peer.liveSummaries[key]=nil end
        end
        if peer.summary then for index=Count(peer.summary.entries),1,-1 do if peer.summary.entries[index].raidId==id then table.remove(peer.summary.entries,index) end end end
        if peer.inventory and peer.inventory.raids then peer.inventory.raids[id]=nil end
        if peer.advertised then peer.advertised[id]=nil end
        if peer.completionPending then peer.completionPending[id]=nil end
        if peer.dirtyRaids then peer.dirtyRaids[id]=nil end
        if peer.urgentRanges then for key,range in pairs(peer.urgentRanges) do if range.raidId==id then peer.urgentRanges[key]=nil end end end
        if peer.deltaCursors then peer.deltaCursors[id]=nil end
        if peer.deltaSnapshots then peer.deltaSnapshots[id]=nil end
        if peer.redirty then peer.redirty[id]=nil end
    end
    local function Dispatch(peer,payload,receiptId,receiptSession)
        if peer.blocked then return true,"blocked-peer" end
        if type(payload)~="table" or payload.scope~=self.scope then return Reject("invalid-message-scope",peer.name) end
        -- A surviving sender can still have chunks addressed to our previous
        -- client process. Request numbers alone restart at one after login.
        if not Text(payload.recipientSession,32) then return Reject("invalid-recipient-session",peer.name) end
        if payload.recipientSession~=self.session then return true,"stale-recipient-session" end
        if not Integer(payload.request,9007199254740991) or payload.request<1 then return Reject("invalid-request",peer.name) end
        local kind=payload.type
        local function Busy()
            Control(table.concat({"B",peer.name,peer.session,tostring(payload.request)},"~"));return true,"source-busy"
        end
        if kind=="summary-request" then
            if not Integer(payload.offset,9007199254740991) then return Reject("invalid-summary-offset",peer.name) end
            if payload.offset==0 or not peer.snapshot then
                local entries,failure=self.journal.GetSyncInventory(self.db,ActiveRaid(),Allowed,self.db.raidSyncPolicyRevision or 0)
                if not entries then return Reject(failure,peer.name) end
                peer.snapshot={entries=entries,generation=self.generation}
            end
            local snapshot=peer.snapshot
            local summary={schema=self.journal.schema,entries={},total=Count(snapshot.entries)}
            for index=payload.offset+1,math.min(Count(snapshot.entries),payload.offset+Sync.limits.summary) do table.insert(summary.entries,snapshot.entries[index]) end
            if payload.offset+Count(summary.entries)<summary.total then summary.nextOffset=payload.offset+Count(summary.entries) end
            local failure
            if not summary then return Reject(failure,peer.name) end
            local queued=Queue(peer.name,{type="summary",request=payload.request,summary=summary,activeRaidId=ActiveRaid(),generation=snapshot.generation},1)
            if not queued then return Busy() end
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
            local progress=peer.advertised and peer.advertised[payload.raidId]
            if not progress or progress.generation~=payload.generation then return true,"stale-completion" end
            peer.advertised[payload.raidId]=nil;self.statusDirty=true
            if options.onRaidDelivered then options.onRaidDelivered(peer.name,payload.raidId,progress.confirmed,progress.lastOperationId) end
            return true
        elseif kind=="range-request" then
            if not Text(payload.raidId,300) or not Text(payload.origin,256) or not Integer(payload.first,9007199254740991)
                or payload.first<1 or not Integer(payload.last,9007199254740991) or payload.last<payload.first
                or payload.last-payload.first>=Sync.limits.range then return Reject("invalid-range",peer.name) end
            if not Allowed(payload.raidId) then Queue(peer.name,{type="done",request=payload.request,missing=true},1);return true,"raid-sync-disabled" end
            if Count(self.exports)>=(payload.urgent==true and Sync.limits.peers+8 or 8) then return Busy() end
            local progress=peer.advertised and peer.advertised[payload.raidId];if progress then progress.transferring=true end
            table.insert(self.exports,{peer=peer.name,request=payload.request,raidId=payload.raidId,origin=payload.origin,
                cursor=payload.first,last=payload.last,priority=payload.urgent==true and 0 or Priority(payload.raidId)})
            return true
        elseif kind=="operation-request" then
            if not Text(payload.id,300) then return Reject("invalid-operation-request",peer.name) end
            local operation=self.journal.GetOperation(self.db,payload.id)
            if operation and Allowed(operation.raidId) then
                if Count(self.exports)>=(payload.urgent==true and Sync.limits.peers+8 or 8) then return Busy() end
                local progress=peer.advertised and peer.advertised[operation.raidId];if progress then progress.transferring=true end
                table.insert(self.exports,{peer=peer.name,request=payload.request,operation=operation,restore=true,priority=payload.urgent==true and 0 or Priority(operation.raidId)})
            else if not Queue(peer.name,{type="done",request=payload.request,missing=true},1) then return Busy() end end
            return true
        end
        if kind=="raid-summary" then
            if not Text(payload.raidId,300) or not ValidateSummary(payload.summary) or not Integer(payload.offset,9007199254740991) or not Integer(payload.generation,9007199254740991) then return Reject("invalid-summary",peer.name) end
            if payload.activeRaidId~=nil and not Text(payload.activeRaidId,300) then return Reject("invalid-active-raid",peer.name) end
            if not Allowed(payload.raidId) then return true,"raid-sync-disabled" end
            for _,entry in ipairs(payload.summary.entries) do if entry.raidId~=payload.raidId then return Reject("invalid-summary",peer.name) end end
            peer.activeRaidId=payload.activeRaidId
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
            local summary={schema=self.journal.schema,entries={},raidId=payload.raidId};peer.liveSummaries[payload.raidId..":"..payload.offset]=summary
            cursor.offset=cursor.offset+Count(payload.summary.entries)

            payload.summary.generation=payload.generation
            peer.urgentRanges=peer.urgentRanges or {}
            for _,entry in ipairs(payload.summary.entries) do
                table.insert(summary.entries,entry)
                if Priority(entry.raidId)==1 then peer.urgentRanges[entry.raidId.."\031"..entry.origin]={raidId=entry.raidId,origin=entry.origin,first=entry.high,last=entry.high} end
            end
            summary.total=Count(summary.entries)
            local observed,failure=ObserveInventory(peer,payload.summary,payload.offset,true)
            if not observed then return Reject(failure,peer.name) end
            self.statusDirty=true;return true
        end
        local request=FindRequest(peer.name,payload.request)
        if not request then return true,"stale-response" end
        request.activity=Now()
        if kind=="summary" then
            if request.payload.type~="summary-request" or not ValidateSummary(payload.summary) then return Reject("invalid-summary",peer.name) end
            if payload.summary.nextOffset and (payload.summary.nextOffset<=request.payload.offset
                or payload.summary.nextOffset>payload.summary.total or Count(payload.summary.entries)==0) then return Reject("invalid-summary-cursor",peer.name) end
            if payload.activeRaidId~=nil and not Text(payload.activeRaidId,300) then return Reject("invalid-active-raid",peer.name) end
            if not Integer(payload.generation,9007199254740991) then return Reject("invalid-summary-generation",peer.name) end
            if request.payload.offset>0 and tostring(payload.generation)~=request.generation then
                peer.needsSummary=true;peer.offset=0;peer.inventory=nil;peer.summary=nil;DropRequest(request)
                if payload.generation>(tonumber(peer.generation) or 0) then peer.generation=tostring(payload.generation) end
                return true,"inventory-changed"
            end
            peer.generation=tostring(payload.generation)
            for index=Count(payload.summary.entries),1,-1 do if not Allowed(payload.summary.entries[index].raidId) then table.remove(payload.summary.entries,index) end end
            peer.activeRaidId=Allowed(payload.activeRaidId) and payload.activeRaidId or nil
            peer.summary=payload.summary;peer.needsSummary=false;DropRequest(request)
            local observed,failure=ObserveInventory(peer,payload.summary,request.payload.offset)
            if not observed then return Reject(failure,peer.name) end
            return true
        elseif kind=="operation" then
            local operation=payload.operation
            if type(operation)~="table" or not Authority(operation.author) then return Reject("unauthorized-original-author",peer.name) end
            if request.payload.type=="operation-request" then
                if request.payload.id~=operation.id then return Reject("unexpected-operation",peer.name) end
            elseif request.payload.type=="range-request" then
                local wanted=request.payload
                if operation.raidId~=wanted.raidId or operation.origin~=wanted.origin or not Integer(operation.sequence,9007199254740991)
                    or operation.sequence<wanted.first or operation.sequence>wanted.last then return Reject("operation-outside-range",peer.name) end
            else return Reject("unexpected-operation",peer.name) end
            if not Allowed(operation.raidId) then return true,"raid-sync-disabled" end
            if not payload.checkpoint and self.journal.ExpandTransferOperation then
                local expanded,failure=self.journal.ExpandTransferOperation(self.db,operation)
                if not expanded then
                    if failure=="missing-dependency" or failure=="checkpoint-required" then
                        local ok,reason=Dependency(operation,peer.name,failure=="checkpoint-required",request.priority)
                        if not ok then return Reject(reason,peer.name) end
                        return true,"dependency-pending"
                    end
                    return Reject(failure,peer.name)
                end
                operation=expanded
            end
            local validator=payload.checkpoint and options.validateCheckpoint or options.validateOperation
            if validator then
                local valid,failure=validator(operation,self.scope,peer.name)
                if not valid then return Reject(failure or "invalid-domain-operation",peer.name) end
            end
            if operation.compacted and payload.checkpoint~=true then return Reject("checkpoint-envelope-required",peer.name) end
            if payload.checkpoint and type(self.journal.ApplyCheckpointEntry)~="function" then return Reject("checkpoint-unsupported",peer.name) end
            local apply=payload.checkpoint and self.journal.ApplyCheckpointEntry or self.journal.Apply
            local applied,reason=apply(self.db,operation)
            if not applied then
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
                if reason=="conflict" then self.stats.conflicts=self.stats.conflicts+1 end
                if options.onApply and reason~="checkpoint-marker" then options.onApply(operation,reason,peer.name,self.scope) end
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
        elseif kind=="done" then
            if request.payload.type=="summary-request" then return Reject("unexpected-done",peer.name) end
            if payload.missing then
                peer.cooldown=Now()+Sync.limits.timeout
                if request.payload.id and self.dependencies[request.payload.id] then self.dependencies[request.payload.id].peer=nil end
            end
            if request.payload.raidId then self.catchupCandidates[request.payload.raidId]=true end
            DropRequest(request);return true
        end
        return Reject("unknown-message",peer.name)
    end

    function self:GetStatus(raidId)
        local peers,available,confirmed,interrupted={},0,0,false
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
            local busy=PeerBusy(peer)
            local connecting=not peer.connected and not peer.blocked and not peer.unavailable and authorized and busy
            local fresh=peer.connected and not peer.blocked and not peer.unavailable and not stale and authorized
            local receipts=self.receipts[name]
            local received=fresh and receipts and (raidId and receipts[raidId] and next(receipts[raidId])~=nil or not raidId and next(receipts)~=nil) and true or false
            if fresh then available=available+1 end
            if received then confirmed=confirmed+1;table.insert(confirmedNames,name) end
            local failedHere=not raidId or peer.failureRaids and peer.failureRaids[raidId]
            local interruptedHere=peer.interrupted and (not raidId or peer.interruptedRaids and peer.interruptedRaids[raidId])
            local blockedHere=peer.blocked and failedHere
            if interruptedHere then interrupted=true end
            if blockedHere then hasError=true end
            local status=paused and "Checking officer access" or not authorized and "No officer access" or blockedHere and "Blocked" or interruptedHere and "Sync interrupted" or connecting and "Connecting" or peer.unavailable and "Unavailable" or stale and "Possibly stale"
                or self.request and self.request.peer==name and "Synchronizing" or received and "Received changes" or "Available"
            local syncState=blockedHere and "error" or interruptedHere and "interrupted" or paused and "pending" or connecting and "pending" or not fresh and "offline" or busy and "pending" or "synced"
            table.insert(peers,{name=name,status=status,syncState=syncState,activeRaidId=peer.activeRaidId,available=fresh,compatible=true,lastSeen=peer.seen,confirmed=received,
                message=interruptedHere and "Sync interrupted. Stored changes are safe; retry when the officer is available."
                    or received and "This officer holds some raid data. Check Synchro Log for individual deliveries." or blockedHere and "Received data was rejected. Retry after reviewing the cause." or nil})
        end
        for name,peer in pairs(self.incompatiblePeers) do
            if not self.peers[name] then table.insert(peers,{name=name,status="Incompatible",compatible=false,lastSeen=peer.seen,message="Version, data schema or guild scope differs."}) end
        end
        table.sort(peers,function(left,right) return left.name<right.name end)
        local pending=Count(self.outbox)+Count(self.exports)+Count(self.decodes)+Count(self.controls)+CountMap(self.incoming)
            +(self.request and 1 or 0)+(self.outgoing and 1 or 0)+(self.encoding and 1 or 0)+(self.announce and 1 or 0)
            +(self.backgroundRequest and 1 or 0)+(self.backgroundOutgoing and 1 or 0)+(self.backgroundEncoding and 1 or 0)
        if raidId then
            -- Unidentified chunks or an inventory check for another raid do not
            -- invalidate an already verified raid. Known frontiers own its state.
            pending=0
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
            for id,progress in pairs(peer.advertised or {}) do if progress.transferring and (not raidId or id==raidId) then pending=pending+1 end end
            if peer.connected and not peer.unavailable and not peer.blocked then
                for id in pairs(peer.dirtyRaids or {}) do if Allowed(id) and (not raidId or id==raidId) then pending=pending+1 end end
            end
        end
        local message
        if not self.enabled then message=messages[self.reason] or "Synchronization is stopped."
        elseif paused then message=messages["directory-not-ready"]
        elseif lastError and self.lastErrorMessage then message=self.lastErrorMessage
        elseif lastError and messages[lastError] then message=messages[lastError]
        elseif lastError then message="Received data was rejected. Review the blocked officer and retry."
        elseif available==0 then message="Waiting for another officer to come online. Your raid is kept on this character."
        elseif confirmed==0 then message="Checking raid updates with online officers."
        elseif pending>0 then message="Sending and receiving raid updates."
        else table.sort(confirmedNames);message="Raid updates checked with "..table.concat(confirmedNames,", ")..". See Synchro Log for received changes." end
        return {enabled=self.enabled,localOnly=confirmed==0,compatible=available>0 or CountMap(self.incompatiblePeers)==0,reason=self.reason,message=message,
            lastError=lastError,interrupted=interrupted,hasError=hasError,paused=paused or nil,scope=self.scope,revision=self.revision,
            peers=peers,peerCount=Count(peers),availableCount=available,confirmedCount=confirmed,pending=pending,queued=Count(self.outbox),receiving=CountMap(self.incoming),
            bufferBytes=self.bufferBytes,request=self.request and self.request.payload.type or nil,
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
        for id,targets in pairs(self.catchupTargets) do
            if not Text(id,300) or type(targets)~="table" then Status("invalid-progress-state");return false,self.reason end
            for key,entry in pairs(targets) do
                if type(entry)~="table" or entry.raidId~=id or not Text(entry.origin,256) or not Integer(entry.first,9007199254740991)
                    or entry.first<1 or not Integer(entry.last,9007199254740991) or entry.last<entry.first
                    or key~=entry.origin.."\031"..entry.first..":"..entry.last then Status("invalid-progress-state");return false,self.reason end
            end
            self.progressRanges=self.progressRanges+CountMap(targets);if Allowed(id) then self.catchup[id]=true end
        end
        if self.progressRanges>Sync.limits.progressRanges then Status("progress-range-limit");return false,self.reason end
        local held=options.getPendingRaidIds and options.getPendingRaidIds() or {}
        for id,pending in pairs(held) do if pending and Allowed(id) then self.catchup[id]=true end end
        self.session=tostring(Value(options.session) or (math.floor(Now()*1000).."-"..math.random(1,999999)))
        self.starts=(self.starts or 0)+1
        if self.starts>1 then self.session=string.sub(self.session,1,20).."-r"..self.starts end
        if not Session(self.session) then Status("invalid-session");return false,self.reason end
        self.enabled=true;self.failureKey=nil;self.lastError=nil;self.lastErrorMessage=nil;self.lastTick=Now();self.tokens=Sync.limits.burst;self.discoveryRemaining=2;self.discoveryAt=Now()+3
        local queued,reason=Hello()
        if not queued then self:Stop(reason);return false,reason end
        Status("discovering");return true
    end
    function self:Stop(reason)
        self.enabled=false;self.peers={};self.incompatiblePeers={};self.outbox={};self.controls={};self.incoming={};self.completed={};self.decodes={};self.exports={}
        self.dependencies={};self.sentOperations={};self.receipts={};self.receiptRanges=0;self.outgoing=nil;self.encoding=nil;self.request=nil;self.backgroundRequest=nil;self.backgroundOutgoing=nil;self.backgroundEncoding=nil;self.bufferBytes=0;self.discoveryAt=nil;self.announce=nil;self.deltaAt=nil;self.pausedAt=nil;self.pauseReason=nil;self.catchupCandidates={};self.importCounts=nil
        Status(reason or "disabled")
    end
    function self:RefreshRaidPolicy(changedId)
        if not self.enabled then return true end
        local disabled={}
        for id in pairs(self.db.raidSyncDisabled or {}) do if not Allowed(id) then disabled[id]=true end end
        if changedId and not Allowed(changedId) then disabled[changedId]=true end
        for id in pairs(disabled) do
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
            end
            for index=Count(self.decodes),1,-1 do
                local decode=self.decodes[index]
                if WorkRaid(decode)==id then self.bufferBytes=self.bufferBytes-decode.bytes;table.remove(self.decodes,index) end
            end
            for key,transfer in pairs(self.incoming) do if WorkRaid(transfer)==id then ReleaseIncoming(key) end end
            for operation,dependency in pairs(self.dependencies) do if dependency.raidId==id then self.dependencies[operation]=nil end end
            self.catchup[id]=nil;self.catchupCandidates[id]=nil
            self.progressRanges=self.progressRanges-CountMap(self.catchupTargets[id] or {});self.catchupTargets[id]=nil
            for operation,sent in pairs(self.sentOperations) do if sent.raidId==id then self.sentOperations[operation]=nil end end
        end
        -- Existing mixed inventory pages may reveal metadata, never private
        -- operation values. New requests rebuild their filtered inventory.
        for _,peer in pairs(self.peers) do peer.needsSummary=true;peer.offset=0;peer.inventory=nil;peer.summary=nil;peer.snapshot=nil end
        self.generation=self.generation+1;self.announce=true;self.statusDirty=true
        return true
    end
    function self:NotifyChanged(raidId)
        local ready,reason=Ready()
        if not ready and reason~="directory-not-ready" then return false end
        if raidId and not Allowed(raidId) then return true end
        self.generation=self.generation+1
        -- New loot is not a reason to rediscover absent officers three times.
        -- A returning client announces itself; connected peers get one update.
        for _,peer in pairs(self.peers) do
            if peer.connected and not peer.unavailable and not peer.blocked then
                if raidId then Dirty(peer,raidId)
                else self.announce=true end
            end
        end
        for _,peer in pairs(self.peers) do for id,progress in pairs(peer.advertised or {}) do if not raidId or id==raidId then progress.activity=Now() end end end
        return true
    end
    function self:Discover()
        if not Ready() then return false end
        for _,peer in pairs(self.peers) do peer.failureKey=nil;peer.needsSummary=true;peer.offset=0;peer.cooldown=nil;peer.unavailable=nil;peer.blocked=nil;peer.interrupted=nil end
        self.lastError=nil;self.lastErrorMessage=nil;self.statusDirty=true
        self.announce=true;self.discoveryRemaining=2;self.discoveryAt=Now()+3;return true
    end
    function self:Retry()
        if not self.enabled and self.reason=="send-failed" then return self:Start() end
        if not Ready() then return false,self.reason end
        local peers=self.peers
        self:Stop("retrying")
        self.peers=peers
        for _,peer in pairs(peers) do
            peer.summary=nil;peer.offset=0;peer.cooldown=nil;peer.unavailable=nil;peer.blocked=nil;peer.interrupted=nil
            peer.failureKey=nil;peer.contactConfirmed=nil;peer.connected=false;peer.needsSummary=true
            peer.advertised=nil;peer.completionPending=nil;peer.inventory=nil;peer.liveSummaries=nil;peer.deltaCursors=nil;peer.urgentRanges=nil;peer.deltaSnapshots=nil;peer.dirtyRaids=nil;peer.redirty=nil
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
            if peer and fields[1]=="D" and Count(fields)==8 and string.sub(fields[3],1,string.len(peer.session)+1)==peer.session..":"
                and Integer(tonumber(fields[5]),16384) and Integer(tonumber(fields[6]),16384) then
                peer.seen=Now()
                for _,progress in pairs(peer.advertised or {}) do progress.activity=Now() end
                if self.request and self.request.peer==sender then self.request.activity=Now() end
                if self.backgroundRequest and self.backgroundRequest.peer==sender then self.backgroundRequest.activity=Now() end
            end
            return false,"other-recipient"
        end
        self.stats.receivedBytes=self.stats.receivedBytes+string.len(text)+string.len(Sync.PREFIX);self.revision=self.revision+1
        if fields[1]=="H" then
            if Count(fields)~=8 or not Session(fields[3]) or tonumber(fields[4])~=Sync.protocol
                or tonumber(fields[5])~=self.journal.schema or tonumber(fields[6])~=Sync.policy
                or not Integer(tonumber(fields[7]),9007199254740991) or DecodeScope(fields[8])~=self.scope then
                if self.peers[sender] then RemovePeer(sender,"incompatible-peer") end
                if CountMap(self.incompatiblePeers)<Sync.limits.peers or self.incompatiblePeers[sender] then self.incompatiblePeers[sender]={seen=Now()} end
                return Reject("incompatible-peer",sender)
            end
            self.incompatiblePeers[sender]=nil
            for _,session in ipairs(self.retiredSessions[sender] or {}) do if session==fields[3] then return false,"stale-session" end end
            local peer=self.peers[sender]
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
                        for _,raid in pairs(self.receipts[oldest] or {}) do for _,ranges in pairs(raid) do self.receiptRanges=self.receiptRanges-Count(ranges) end end
                        self.peers[oldest]=nil;self.receipts[oldest]=nil
                    else return Reject("peer-limit",sender) end
                end
                peer={name=sender,offset=0};self.peers[sender]=peer
            end
            if peer.session~=fields[3] then
                for _,raid in pairs(self.receipts[sender] or {}) do for _,ranges in pairs(raid) do self.receiptRanges=self.receiptRanges-Count(ranges) end end
                self.receipts[sender]=nil
            end
            if peer.session~=fields[3] or peer.generation~=fields[7] or peer.unavailable or not peer.connected then peer.needsSummary=true;peer.offset=0;peer.inventory=nil end
            local returning=peer.unavailable or not peer.connected
            if returning then peer.failureKey=nil end
            peer.session=fields[3];peer.generation=fields[7];peer.seen=Now();peer.cooldown=nil;peer.unavailable=nil;peer.interrupted=nil
            peer.presenceRevision=options.presenceRevision and options.presenceRevision() or nil
            if self.lastError=="peer-session-changed" or self.lastError=="source-timeout" or self.lastError=="transfer-timeout" then self.lastError=nil;self.lastErrorMessage=nil end
            if (connected or not peer.connected) and options.onConnected then options.onConnected(sender) end
            peer.connected=true
            -- Suppress echo bursts only after addressed traffic proves the
            -- peer knows us. Retry the greeting if our first reply was lost.
            if fields[2]=="*" and (connected or returning or not peer.contactConfirmed) then Hello(sender) end
            return true
        end
        local peer=self.peers[sender]
        if not peer or fields[2]~=self.actor then
            if not self.incompatiblePeers[sender] and (fields[1]=="D" or fields[1]=="A" or fields[1]=="R" or fields[1]=="B") then return false,"handshake-pending" end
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
            end
            local request=FindRequest(sender,requestId)
            if request then
                local id=WorkRaid(request)
                if id then ForgetAdvertisement(peer,id) else peer.needsSummary=true;peer.offset=0 end
                DropRequest(request)
            end
            self.statusDirty=true;return true
        elseif fields[1]=="B" then
            local request=FindRequest(sender,tonumber(fields[4]))
            if Count(fields)~=4 or fields[3]~=self.session or not request or request.peer~=sender or tostring(request.id)~=fields[4] then return false,"stale-busy" end
            peer.cooldown=Now()+3;DropRequest(request);return true
        elseif fields[1]=="R" then
            local sent=self.sentOperations[fields[4]]
            if Count(fields)~=4 or fields[3]~=self.session or not sent or sent.peer~=sender or sent.peerSession~=peer.session then return false,"stale-receipt" end
            local newlyConfirmed=Confirm(sender,sent);self.sentOperations[fields[4]]=nil
            local progress=peer.advertised and peer.advertised[sent.raidId]
            if newlyConfirmed and progress then progress.confirmed=progress.confirmed+1;progress.lastOperationId=sent.operationId end
            if newlyConfirmed and options.onDelivered then options.onDelivered(sender,sent.operationId) end
            return true
        elseif fields[1]=="A" then
            local outgoing=self.outgoing
            if not outgoing or outgoing.id~=fields[4] then outgoing=self.backgroundOutgoing end
            local acknowledged=tonumber(fields[5])
            if Count(fields)~=5 or not outgoing or outgoing.target~=sender or fields[3]~=self.session or fields[4]~=outgoing.id
                or not Integer(acknowledged,outgoing.total) then return false,"stale-ack" end
            if acknowledged>outgoing.sent then return Reject("invalid-ack",sender) end
            if acknowledged>outgoing.ack then outgoing.ack=acknowledged;outgoing.activity=Now();outgoing.attempts=0 end
            if outgoing.ack==outgoing.total then
                if self.outgoing==outgoing then self.outgoing=nil else self.backgroundOutgoing=nil end
            end
            return true
        elseif fields[1]=="D" then
            -- Both endpoints identify their client process. Old addressed
            -- chunks must not refresh activity or keep a new request alive.
            local separator=string.find(fields[3] or "",":",1,true)
            local sourceSession=separator and string.sub(fields[3],1,separator-1) or fields[3]
            local targetSession=separator and string.sub(fields[3],separator+1)
            if sourceSession~=peer.session then return false,"stale-session" end
            if targetSession~=self.session then return false,"stale-recipient-session" end
            local index,total,priority=tonumber(fields[5]),tonumber(fields[6]),tonumber(fields[7])
            if Count(fields)~=8 or not Text(fields[4],20) or not Integer(index,16384) or index<1
                or not Integer(total,16384) or total<index or not Integer(priority,3) or priority<0
                or string.len(fields[8])==0 then return Reject("invalid-chunk",sender) end
            local key=sender..":"..fields[3]..":"..fields[4]
            local completed=self.completed[key]
            if completed then
                if completed.cancelled then return true,"cancelled-transfer" end
                if completed.cancelled then return true,"cancelled-transfer" end
                if completed.total~=total then return Reject("chunk-collision",sender) end
                Control(table.concat({"A",sender,sourceSession,fields[4],tostring(total)},"~"));return true,"duplicate-chunk"
            end
            local transfer=self.incoming[key]
            if not transfer then
                if CountMap(self.incoming)+Count(self.decodes)>=Sync.limits.incoming then return Reject("incoming-backpressure",sender) end
                local wanted=self.request and self.request.peer==sender and self.request or self.backgroundRequest and self.backgroundRequest.peer==sender and self.backgroundRequest
                transfer={raidId=wanted and wanted.payload.raidId,sender=sender,id=fields[4],session=sourceSession,total=total,priority=priority,chunks={},received=0,contiguous=0,bytes=0,activity=Now()}
                self.incoming[key]=transfer
            end
            if transfer.total~=total or transfer.priority~=priority then ReleaseIncoming(key);return Reject("chunk-collision",sender) end
            if index>transfer.contiguous+Sync.limits.window*2 then return Reject("chunk-window",sender) end
            local existing=transfer.chunks[index]
            if existing and existing~=fields[8] then ReleaseIncoming(key);return Reject("chunk-collision",sender) end
            if not existing then
                local bytes=string.len(fields[8])
                if transfer.bytes+bytes>self.codec.limits.bytes or self.bufferBytes+bytes>Sync.limits.bufferBytes then ReleaseIncoming(key);return Reject("buffer-limit",sender) end
                transfer.chunks[index]=fields[8];transfer.bytes=transfer.bytes+bytes;self.bufferBytes=self.bufferBytes+bytes;transfer.received=transfer.received+1
            end
            transfer.activity=Now()
            while transfer.chunks[transfer.contiguous+1] do transfer.contiguous=transfer.contiguous+1 end
            if math.mod(transfer.contiguous,Sync.limits.window)==0 or transfer.contiguous==total or existing then
                Control(table.concat({"A",sender,sourceSession,fields[4],tostring(transfer.contiguous)},"~"))
            end
            if transfer.contiguous==total then
                table.insert(self.decodes,{sender=sender,bytes=transfer.bytes,priority=priority,raidId=transfer.raidId,chunks=transfer.chunks,receiptId=transfer.id,receiptSession=transfer.session})
                self.incoming[key]=nil
                if CountMap(self.completed)>=64 then
                    local oldestKey,oldest
                    for cachedKey,cached in pairs(self.completed) do if not oldest or cached.time<oldest then oldestKey=cachedKey;oldest=cached.time end end
                    self.completed[oldestKey]=nil
                end
                self.completed[key]={total=total,time=Now()}
            end
            return true
        end
        return Reject("unknown-packet",sender)
    end

    function self:Receive(prefix,text,channel,sender)
        local accepted,reason=ReceivePacket(prefix,text,channel,sender)
        local peer=self.peers[sender]
        if accepted and peer then
            peer.seen=Now()
            for _,transfer in pairs(self.incoming) do if transfer.sender==sender then transfer.activity=Now() end end
            for _,progress in pairs(peer.advertised or {}) do progress.activity=Now() end
            if self.request and self.request.peer==sender then self.request.activity=Now() end
                if self.backgroundRequest and self.backgroundRequest.peer==sender then self.backgroundRequest.activity=Now() end
        end
        if accepted and peer and string.sub(text,1,4)~="H~*~" then peer.contactConfirmed=true end
        if accepted and peer and options.presenceRevision then peer.presenceRevision=options.presenceRevision() end
        if accepted and peer and not peer.connected then
            peer.connected=true
            if options.onConnected then options.onConnected(sender) end
        end
        return accepted,reason
    end

    function self:RefreshPresence()
        if not Ready() then return false end
        for name,peer in pairs(self.peers) do
            local witnessed=options.presenceRevision and peer.presenceRevision==options.presenceRevision()
            local offline=options.isOnline and not options.isOnline(name) and not witnessed
            if peer.connected and offline and PeerBusy(peer) then InterruptPeer(name,"source-timeout","offline")
            elseif peer.connected and (offline or peer.unavailable or not Authority(name)) then
                peer.connected=false;self.revision=self.revision+1;self.statusDirty=true
                if options.onDisconnected then options.onDisconnected(name,peer.unavailable and "no response" or "offline") end
            end
        end
    end

    local function RunnableDependency()
        for _,dependency in pairs(self.dependencies) do if Runnable(Priority(dependency.raidId),dependency.raidId) then return true end end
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
        if first>last then return nil end
        if first==candidate.first and last==candidate.last then return candidate end
        return {raidId=candidate.raidId,origin=candidate.origin,first=first,last=last}
    end
    local function Eligible(peer,now)
        return peer and peer.connected and not peer.blocked and not peer.unavailable and (not peer.cooldown or peer.cooldown<=now)
    end
    local function Better(peer,rank,chosen,priority)
        return not priority or rank<priority or rank==priority and (peer.scheduledAt or -1)<(chosen.scheduledAt or -1)
    end
    local function Schedule()
        if self.request and self.request.priority==0 then return end
        local now=Now()
        local chosen,range,priority,dependencyId
        for id,dependency in pairs(self.dependencies) do
            local rank=dependency.priority or Priority(dependency.raidId)
            local ready=true
            for id in pairs(dependency.waitingFor or {}) do if not self.journal.GetOperation(self.db,id) then ready=false;break end end
            if ready and Runnable(rank,dependency.raidId) then
                for _,peer in pairs(self.peers) do if Eligible(peer,now) and Better(peer,rank,chosen,priority) then
                    chosen=peer;priority=rank;dependencyId=id;range=nil
                end end
            end
        end
        for _,peer in pairs(self.peers) do
            if Eligible(peer,now) then
                for key,tail in pairs(peer.urgentRanges or {}) do
                    local missing=self.journal.GetMissingRanges(self.db,{schema=self.journal.schema,entries={tail}},1)
                    if missing and missing[1] then missing[1]=Unreserved(missing[1]) end
                    if missing and missing[1] then
                        local lease=self.backgroundRequest and self.backgroundRequest.payload
                        if (not lease or lease.raidId~=tail.raidId or lease.origin~=tail.origin or self.backgroundRequest.peer==peer.name)
                            and not (dependencyId and priority==0) and Better(peer,0,chosen,priority) then chosen=peer;range=missing[1];priority=0;dependencyId=nil end
                    else peer.urgentRanges[key]=nil end
                end
                local summaries={}
                for _,summary in pairs(peer.liveSummaries or {}) do table.insert(summaries,summary) end
                if peer.summary then table.insert(summaries,peer.summary) end
                for _,summary in ipairs(summaries) do
                local missing,failure=self.journal.GetMissingRanges(self.db,summary,Sync.limits.range)
                if not missing then Reject(failure,peer.name);peer.summary=nil
                else
                    for _,candidate in ipairs(missing) do
                        candidate=Unreserved(candidate)
                        if candidate then
                        local rank=Priority(candidate.raidId)
                        local parked=self.backgroundRequest and self.backgroundRequest.payload
                        local duplicate=parked and parked.raidId==candidate.raidId and parked.origin==candidate.origin and parked.first==candidate.first
                        if not duplicate and Runnable(rank,candidate.raidId) and not (dependencyId and priority<=rank) and Better(peer,rank,chosen,priority) then
                            chosen=peer;range=candidate;priority=rank;dependencyId=nil
                        end
                        end
                    end
                    if Count(missing)==0 and summary==peer.summary and summary.nextOffset then peer.offset=summary.nextOffset;peer.needsSummary=true end
                end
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
            else Request(chosen,{type="range-request",raidId=range.raidId,origin=range.origin,first=range.first,last=math.min(range.last,range.first+Sync.limits.range-1),urgent=priority==0 or nil},priority) end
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
        if not Allowed(task.raidId or task.operation and task.operation.raidId) then task.operation=nil;task.done=true end
        if task.done then
            Queue(task.peer,{type="done",request=task.request,raidId=task.raidId},task.priority);table.remove(self.exports,index);return
        end
        local operation=task.operation
        local transferCheckpoint
        if operation then operation,transferCheckpoint=self.journal.GetTransferOperation(self.db,operation.id,true);task.operation=nil;task.done=true
        else
            local operations,nextSequence=self.journal.GetTransferRange(self.db,task.raidId,task.origin,task.cursor,1,task.last)
            if not operations then Reject(nextSequence,task.peer);task.done=true;return end
            operation=operations[1] and operations[1].operation;transferCheckpoint=operations[1] and operations[1].checkpoint;task.cursor=nextSequence or task.last+1
            task.done=not operation or task.cursor>task.last
        end
        if operation and not task.restore then
            local received=self.receipts[task.peer] and self.receipts[task.peer][operation.raidId]
            for _,range in ipairs(received and received[operation.origin] or {}) do
                if range[1]<=operation.sequence and range[2]>=operation.sequence then operation=nil;break end
            end
        end
        if operation then
            local checkpoint=transferCheckpoint or self.journal.IsCheckpointOperation and self.journal.IsCheckpointOperation(self.db,operation) or operation.compacted==true
            Queue(task.peer,{type="operation",request=task.request,operation=operation,checkpoint=checkpoint or nil},task.priority)
            -- Rotate after each operation so one long range cannot monopolize
            -- another officer's pending recovery request.
            table.remove(self.exports,index);table.insert(self.exports,task)
        end
    end
    local function Encode()
        local urgent
        for _,message in ipairs(self.outbox) do if not urgent or message.priority<urgent then urgent=message.priority end end
        if urgent and urgent<=1 and (self.outgoing and self.outgoing.priority>urgent or self.encoding and self.encoding.priority>urgent) then
            if self.outgoing and self.outgoing.priority>urgent and not self.backgroundOutgoing then self.backgroundOutgoing=self.outgoing;self.outgoing=nil end
            if self.encoding and self.encoding.priority>urgent and not self.backgroundEncoding then self.backgroundEncoding=self.encoding;self.encoding=nil end
        elseif not self.outgoing and not self.encoding and (not urgent or not self.backgroundOutgoing or urgent>=self.backgroundOutgoing.priority) then
            if self.backgroundOutgoing and Runnable(self.backgroundOutgoing.priority,self.backgroundOutgoing.raidId) then self.outgoing=self.backgroundOutgoing;self.backgroundOutgoing=nil
            elseif self.backgroundEncoding and Runnable(self.backgroundEncoding.priority,self.backgroundEncoding.raidId) then self.encoding=self.backgroundEncoding;self.backgroundEncoding=nil end
        end
        if self.outgoing then return end
        if not self.encoding then
            local index
            for candidate,message in ipairs(self.outbox) do
                if (not self.backgroundOutgoing or message.priority<self.backgroundOutgoing.priority) and Runnable(message.priority,message.payload.raidId or message.payload.operation and message.payload.operation.raidId) and (not index or message.priority<self.outbox[index].priority) then index=candidate end
            end
            if not index then return end
            local message=table.remove(self.outbox,index)
            local operation=message.payload.type=="operation" and message.payload.operation
            if operation and not Allowed(operation.raidId) then return end
            self.encoding={target=message.target,priority=message.priority,raidId=message.payload.raidId or operation and operation.raidId,responseRequest=message.payload.request,job=self.codec.BeginEncode(message.payload),
                requestId=FindRequest(message.target,message.payload.request) and message.payload==FindRequest(message.target,message.payload.request).payload and message.payload.request or nil,
                advertisement=(message.payload.type=="summary" or message.payload.type=="raid-summary") and {generation=message.payload.generation,entries=message.payload.summary.entries} or nil,
                receipt=operation and {peer=message.target,peerSession=self.peers[message.target] and self.peers[message.target].session,
                    raidId=operation.raidId,origin=operation.origin,sequence=operation.sequence,operationId=operation.id} or nil}
        end
        local encoding=self.encoding
        if not Runnable(encoding.priority,encoding.raidId) then return end
        local done,text,failure=encoding.job:Step(Sync.limits.codecNodes)
        if not done then return end
        self.encoding=nil
        if failure then Reject(failure,encoding.target,"encode");return end
        self.sequence=self.sequence+1
        local recipient=self.peers[encoding.target]
        if not recipient or recipient.unavailable or recipient.blocked then return end
        local session=self.session..":"..recipient.session
        local size=math.min(160,Sync.limits.packet-string.len(encoding.target)-string.len(session)-44)
        if size<32 then Reject("chunk-envelope-limit",encoding.target,"encode");return end
        local total=math.ceil(string.len(text)/size)
        if total>16384 then Reject("chunk-count-limit",encoding.target,"encode");return end
        self.outgoing={raidId=encoding.raidId,target=encoding.target,session=session,id=tostring(self.sequence),priority=encoding.priority,text=text,size=size,total=total,ack=0,sent=0,activity=Now(),attempts=0,requestId=encoding.requestId,responseRequest=encoding.responseRequest,advertisement=encoding.advertisement}
        if encoding.receipt then
            if CountMap(self.sentOperations)>=128 then
                local oldest
                for id in pairs(self.sentOperations) do if not oldest or tonumber(id)<tonumber(oldest) then oldest=id end end
                self.sentOperations[oldest]=nil
            end
            self.sentOperations[self.outgoing.id]=encoding.receipt
        end
    end
    local function Send(text)
        local cost=string.len(text)+string.len(Sync.PREFIX)
        if self.tokens<cost then return false end
        if string.len(text)>Sync.limits.packet then Reject("packet-limit");return false end
        local ok,result=pcall(options.send,Sync.PREFIX,text,"GUILD")
        if not ok or result==false then
            -- A client API failure is not token backpressure. Stop queued work
            -- and keep an actionable error instead of retrying every frame.
            Failure("send-failed",nil,"send",ok and "messaging API returned false" or LogText(result));self:Stop("send-failed");return false
        end
        self.tokens=self.tokens-cost;self.stats.sentBytes=self.stats.sentBytes+cost;self.revision=self.revision+1;return true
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
        local now=Now()
        RefreshPauses()
        self.tokens=math.min(Sync.limits.burst,self.tokens+math.max(0,now-self.lastTick)*Sync.limits.rate);self.lastTick=now
        for name in pairs(self.peers) do if not Authority(name) then RemovePeer(name) end end
        for name,peer in pairs(self.peers) do
            for id,progress in pairs(peer.advertised or {}) do
                if progress.transferring and Serving(name,id) then progress.activity=now end
                if progress.transferring and progress.sent and Runnable(Priority(id),id) and now-progress.activity>Sync.limits.timeout then
                    -- Final raid completion can wait on a different source. It
                    -- is not proof this officer lost a confirmed operation.
                    progress.transferring=nil;progress.sent=nil;self.statusDirty=true
                end
            end
        end
        for key,transfer in pairs(self.incoming) do
            if Runnable(transfer.priority,transfer.raidId) and now-transfer.activity>Sync.limits.timeout then InterruptPeer(transfer.sender,"transfer-timeout","receive",tostring(transfer.received).." of "..tostring(transfer.total)) end
        end
        for key,cached in pairs(self.completed) do if now-cached.time>60 then self.completed[key]=nil end end
        if self.request and self.request.sent and Runnable(self.request.priority,self.request.payload.raidId) and now-self.request.activity>Sync.limits.timeout then
            local request=self.request.payload
            local description=request.type=="summary-request" and "the raid list request"
                or request.raidId and "the request for raid "..RaidLabel(request.raidId) or "the request for a missing raid change"
            InterruptPeer(self.request.peer,"source-timeout","request",description)
            self.stats.retries=self.stats.retries+1
        end
        if self.deltaAt and now>=self.deltaAt then
            local remaining=false
            for name,peer in pairs(self.peers) do
                for id,offset in pairs(peer.dirtyRaids or {}) do
                    if peer.connected and not peer.blocked and not peer.unavailable and Allowed(id) and Count(self.outbox)<Sync.limits.outbox then
                        peer.deltaSnapshots=peer.deltaSnapshots or {}
                        local snapshot=peer.deltaSnapshots[id]
                        if not snapshot then
                            local entries=self.journal.GetRaidSyncInventory(self.db,id)
                            if entries then snapshot={entries=entries,generation=self.generation};peer.deltaSnapshots[id]=snapshot end
                        end
                        local summary=snapshot and {schema=self.journal.schema,entries={},total=Count(snapshot.entries)}
                        if summary then
                            for index=offset+1,math.min(summary.total,offset+Sync.limits.summary) do table.insert(summary.entries,snapshot.entries[index]) end
                            if offset+Count(summary.entries)<summary.total then summary.nextOffset=offset+Count(summary.entries) end
                            self.sequence=self.sequence+1
                            if Queue(name,{type="raid-summary",request=self.sequence,raidId=id,offset=offset,summary=summary,generation=snapshot.generation,activeRaidId=ActiveRaid()},Priority(id)==1 and 0 or 1) then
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
                if peer.connected and not peer.unavailable and not peer.blocked and next(peer.dirtyRaids or {}) then remaining=true end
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
        for index,decode in ipairs(self.decodes) do
            if Runnable(decode.priority,decode.raidId) then
                if not decode.job then decode.job=self.codec.BeginDecode(table.concat(decode.chunks));decode.chunks=nil end
                local done,payload,failure=decode.job:Step(Sync.limits.codecNodes)
                if done then
                    table.remove(self.decodes,index);self.bufferBytes=self.bufferBytes-decode.bytes
                    if failure then
                        Reject(failure,decode.sender,"decode")
                        local peer=self.peers[decode.sender]
                        if peer then peer.blocked=true;peer.blockReason=failure end
                        if self.request and self.request.peer==decode.sender then self.request=nil end
                    elseif self.peers[decode.sender] and Authority(decode.sender) then
                        local accepted=Dispatch(self.peers[decode.sender],payload,decode.receiptId,decode.receiptSession)
                        if not accepted then
                            self.peers[decode.sender].blocked=true;self.peers[decode.sender].blockReason=self.lastError
                            if self.request and self.request.peer==decode.sender then self.request=nil end
                        end
                    end
                end
                break
            end
        end
        FinishCatchup()
        for name,peer in pairs(self.peers) do
            if peer.connected and not peer.blocked and not peer.unavailable then
                for id,generation in pairs(peer.completionPending or {}) do
                    if Count(self.outbox)>=Sync.limits.outbox then break end
                    self.sequence=self.sequence+1
                    if Queue(name,{type="caught-up",request=self.sequence,raidId=id,generation=generation},1) then peer.completionPending[id]=nil end
                end
            end
        end
        Schedule();Export();Encode()
        local outgoing=self.outgoing
        if outgoing and Runnable(outgoing.priority,outgoing.raidId) and now-outgoing.activity>Sync.limits.retry then
            outgoing.sent=outgoing.ack;outgoing.activity=now;outgoing.attempts=outgoing.attempts+1;self.stats.retries=self.stats.retries+1
            if outgoing.attempts>3 then
                InterruptPeer(outgoing.target,"transfer-timeout","acknowledgement",tostring(outgoing.ack).." of "..tostring(outgoing.total));outgoing=nil
            end
        end
        for packet=1,Sync.limits.packetsPerTick do
            local text=self.controls[1]
            if text then
                if not Send(text) then break end
                table.remove(self.controls,1)
            elseif outgoing and Runnable(outgoing.priority,outgoing.raidId) and outgoing.sent<outgoing.total and outgoing.sent<outgoing.ack+Sync.limits.window then
                local index=outgoing.sent+1
                text=table.concat({"D",outgoing.target,outgoing.session,outgoing.id,tostring(index),tostring(outgoing.total),tostring(outgoing.priority),string.sub(outgoing.text,(index-1)*outgoing.size+1,index*outgoing.size)},"~")
                if not Send(text) then break end
                outgoing.sent=index;outgoing.activity=now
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
        return self:HasWork()
    end
    function self:HasWork()
        if not self.enabled or self.pausedAt then return false end
        RefreshPauses()
        if next(self.catchupCandidates) then return true end
        if self.statusDirty then return true end
        if self.backgroundOutgoing and Runnable(self.backgroundOutgoing.priority,self.backgroundOutgoing.raidId) then return true end
        if self.backgroundEncoding and Runnable(self.backgroundEncoding.priority,self.backgroundEncoding.raidId) then return true end
        if self.backgroundRequest and Runnable(self.backgroundRequest.priority,self.backgroundRequest.payload.raidId) then return true end
        if Count(self.controls)>0 or self.announce or self.discoveryAt or self.deltaAt then return true end
        if self.request and Runnable(self.request.priority,self.request.payload.raidId) then return true end
        for _,transfer in pairs(self.incoming) do if Runnable(transfer.priority,transfer.raidId) then return true end end
        if self.outgoing and Runnable(self.outgoing.priority,self.outgoing.raidId) then return true end
        if self.encoding and Runnable(self.encoding.priority,self.encoding.raidId) then return true end
        for _,entry in ipairs(self.decodes) do if Runnable(entry.priority,entry.raidId or entry.payload and (entry.payload.raidId or entry.payload.operation and entry.payload.operation.raidId)) then return true end end
        for _,entry in ipairs(self.outbox) do if Runnable(entry.priority,entry.raidId or entry.payload and (entry.payload.raidId or entry.payload.operation and entry.payload.operation.raidId)) then return true end end
        for _,entry in ipairs(self.exports) do if Runnable(entry.priority,entry.raidId or entry.payload and (entry.payload.raidId or entry.payload.operation and entry.payload.operation.raidId)) then return true end end
        if RunnableDependency() then
            for _,peer in pairs(self.peers) do if peer.connected and not peer.blocked and not peer.unavailable then return true end end
        end
        for _,peer in pairs(self.peers) do
            if peer.connected and not peer.blocked and not peer.unavailable then
                if next(peer.completionPending or {}) then return true end
                for id,progress in pairs(peer.advertised or {}) do if progress.transferring and progress.sent and Runnable(Priority(id),id) then return true end end
            end
            if peer.connected and not peer.blocked and not peer.unavailable and peer.needsSummary then return true end
            if peer.connected and not peer.blocked and not peer.unavailable then
                for _,summary in pairs(peer.liveSummaries or {}) do
                    local missing=self.journal.GetMissingRanges(self.db,summary,1)
                    if missing and missing[1] and Runnable(Priority(missing[1].raidId),missing[1].raidId) then return true end
                end
            end
            if peer.connected and not peer.blocked and not peer.unavailable and peer.summary then
                local missing=self.journal.GetMissingRanges(self.db,peer.summary,1)
                if missing and missing[1] and Runnable(Priority(missing[1].raidId),missing[1].raidId) then return true end
                if missing and not missing[1] and peer.summary.nextOffset then return true end
            end
        end
        return false
    end
    function self:GetConfirmedFrontiers(raidId)
        if not Ready() or not Text(raidId,300) then return {} end
        local localRanges,offset,seen={},0,0
        while true do
            local summary=Summary(offset,8,raidId)
            if not summary then return {} end
            local complete=false
            for _,entry in ipairs(summary.entries) do
                if entry.raidId~=raidId then complete=true;break end
                seen=seen+1;if seen>128 then return {},"confirmation-budget" end
                local ranges=localRanges[entry.origin] or {};localRanges[entry.origin]=ranges
                table.insert(ranges,{entry.first,entry.last})
            end
            if complete or not summary.nextOffset then break end
            offset=summary.nextOffset
        end
        local confirmed={}
        for name,peer in pairs(self.peers) do
            if not peer.unavailable and not peer.blocked and Authority(name) and Now()-(peer.seen or 0)<=120 then
                local received=self.receipts[name] and self.receipts[name][raidId] or {}
                for origin,localList in pairs(localRanges) do
                    local ranges=received[origin] or {};local position,frontier=1,0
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
        if self.statusDirty then return now end
        if not self.outgoing and not self.encoding and (self.backgroundOutgoing and Runnable(self.backgroundOutgoing.priority,self.backgroundOutgoing.raidId)
            or self.backgroundEncoding and Runnable(self.backgroundEncoding.priority,self.backgroundEncoding.raidId)) then return now end
        if not self.request and self.backgroundRequest and Runnable(self.backgroundRequest.priority,self.backgroundRequest.payload.raidId) then return now end
        if next(self.catchupCandidates) then return now end
        if self.announce or (self.encoding and Runnable(self.encoding.priority,self.encoding.raidId)) then return now end
        for _,entry in ipairs(self.decodes) do if Runnable(entry.priority,entry.raidId or entry.payload and (entry.payload.raidId or entry.payload.operation and entry.payload.operation.raidId)) then return now end end
        for _,entry in ipairs(self.exports) do if Runnable(entry.priority,entry.raidId or entry.operation and entry.operation.raidId) and Count(self.outbox)<Sync.limits.outbox then return now end end
        if not self.outgoing then for _,entry in ipairs(self.outbox) do if Runnable(entry.priority,entry.raidId or entry.payload and (entry.payload.raidId or entry.payload.operation and entry.payload.operation.raidId)) then return now end end end
        local wake=self.discoveryAt
        if self.deltaAt and (not wake or self.deltaAt<wake) then wake=self.deltaAt end
        local outgoing=self.outgoing
        if Count(self.controls)>0 or (outgoing and Runnable(outgoing.priority,outgoing.raidId)
            and outgoing.sent<math.min(outgoing.total,outgoing.ack+Sync.limits.window)) then
            local available=math.min(Sync.limits.burst,self.tokens+math.max(0,now-self.lastTick)*Sync.limits.rate)
            local ready=now+math.max(0,Sync.limits.packet+string.len(Sync.PREFIX)-available)/Sync.limits.rate
            if not wake or ready<wake then wake=ready end
        elseif outgoing and Runnable(outgoing.priority,outgoing.raidId) then
            local retry=outgoing.activity+Sync.limits.retry;if not wake or retry<wake then wake=retry end
        end
        if self.request and self.request.sent and Runnable(self.request.priority,self.request.payload.raidId) then
            local timeout=self.request.activity+Sync.limits.timeout;if not wake or timeout<wake then wake=timeout end
        end
        for _,transfer in pairs(self.incoming) do
            if Runnable(transfer.priority,transfer.raidId) then
                local timeout=transfer.activity+Sync.limits.timeout;if not wake or timeout<wake then wake=timeout end
            end
        end
        for _,peer in pairs(self.peers) do
            if peer.connected and not peer.blocked and not peer.unavailable then
                if next(peer.completionPending or {}) and Count(self.outbox)<Sync.limits.outbox then return now end
                for id,progress in pairs(peer.advertised or {}) do
                    if progress.transferring and progress.sent and Runnable(Priority(id),id) then local deadline=progress.activity+Sync.limits.timeout;if not wake or deadline<wake then wake=deadline end end
                end
            end
            if not self.request and peer.connected and not peer.blocked and not peer.unavailable then
                if peer.cooldown and peer.cooldown>now then
                    if not wake or peer.cooldown<wake then wake=peer.cooldown end
                elseif peer.needsSummary or RunnableDependency() then return now
                else
                    for _,summary in pairs(peer.liveSummaries or {}) do
                        local missing=self.journal.GetMissingRanges(self.db,summary,1)
                        if missing and missing[1] and Runnable(Priority(missing[1].raidId),missing[1].raidId) then return now end
                    end
                    if peer.summary then
                    local missing=self.journal.GetMissingRanges(self.db,peer.summary,1)
                    if missing and ((missing[1] and Runnable(Priority(missing[1].raidId),missing[1].raidId)) or (not missing[1] and peer.summary.nextOffset)) then return now end
                    end
                end
            end
        end
        return wake and math.max(now,wake) or nil
    end
    return self
end
Sync.Create=Sync.New
