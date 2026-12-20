local Raider = BootyRaider
local BossLoot = {}
Raider.Modules.BossLoot = BossLoot

local events = {"PLAYER_TARGET_CHANGED", "UNIT_DYNAMIC_FLAGS", "UNIT_COMBAT", "PLAYER_REGEN_DISABLED",
    "PLAYER_REGEN_ENABLED", "CHAT_MSG_COMBAT_HOSTILE_DEATH", "LOOT_SLOT_CLEARED"}

function BossLoot.Create()
    local controller = {}
    local raid = Raider.Services.Raid
    local frame, listening
    local engaged, pending, slots = {}, {}, {}
    local lootingBoss, settleRemaining, selectedBoss

    local function Clear(values)
        for key in pairs(values) do values[key] = nil end
    end

    local function CancelSettle()
        if settleRemaining then
            settleRemaining = nil
            frame:SetScript("OnUpdate", nil)
        end
    end

    local function Reset()
        CancelSettle()
        Clear(engaged); Clear(pending); Clear(slots)
        lootingBoss, selectedBoss = nil, nil
    end

    local function Apply()
        raid.ApplyBossLootMethod(next(engaged) ~= nil or next(pending) ~= nil)
    end

    local function MarkDead(name)
        pending[name], engaged[name] = engaged[name], nil
        if not next(engaged) then CancelSettle() end
    end

    local function ObserveFight(name, guid)
        engaged[name] = guid or engaged[name] or true
        CancelSettle()
    end

    local function SettleCombat()
        settleRemaining = settleRemaining - (arg1 or 0)
        if settleRemaining > 0 then return end
        CancelSettle()
        if not raid.CanControlBossLoot() then controller.Refresh(false); return end
        local boss, dead = raid.GetBossLootTarget()
        if boss and dead and engaged[boss] then MarkDead(boss) end
        Clear(engaged)
        Apply()
    end

    local function FinishLoot()
        pending[lootingBoss], lootingBoss = nil, nil
        Apply()
    end

    local function FindLootBoss(corpse, guid)
        if guid then
            for name, source in pairs(pending) do if source == guid then return name end end
            for name, source in pairs(engaged) do if source == guid then return name end end
        end
        local source = corpse and (pending[corpse] or engaged[corpse])
        if source and (not guid or source == true or source == guid) then return corpse end
    end

    function controller.OnLootOpened()
        if not listening or not (next(engaged) or next(pending)) then return end
        if not raid.CanControlBossLoot() then controller.Refresh(false); return end
        Clear(slots)
        local read, corpse, guid = raid.ReadBossLootSlots(slots)
        lootingBoss = read and FindLootBoss(corpse, guid) or nil
        if not lootingBoss then return end
        if engaged[lootingBoss] then MarkDead(lootingBoss) end
        if not next(slots) then FinishLoot() end
    end

    local function Update(lootEvent, message)
        if (lootEvent == "UNIT_DYNAMIC_FLAGS" or lootEvent == "UNIT_COMBAT") and message ~= "target" then return end
        if lootEvent == "UNIT_COMBAT" and (not selectedBoss or next(engaged)) then return end
        if lootEvent == "LOOT_SLOT_CLEARED" and not lootingBoss then return end
        if not raid.CanControlBossLoot() then controller.Refresh(false); return end
        if lootEvent == "LOOT_SLOT_CLEARED" then
            local slot = tonumber(message)
            if slot and slots[slot] then
                slots[slot] = nil
                if not next(slots) then FinishLoot() end
            end
            return
        end

        if lootEvent == "CHAT_MSG_COMBAT_HOSTILE_DEATH" then
            if UNITDIESOTHER then
                for name in pairs(engaged) do
                    if message == string.format(UNITDIESOTHER, name) then MarkDead(name); break end
                end
            end
            return
        end

        local targetBoss, dead, targetInCombat, guid, playerInCombat = raid.GetBossLootTarget()
        selectedBoss = targetBoss and not dead
        if targetBoss and dead and engaged[targetBoss] then MarkDead(targetBoss) end
        local playerEngaged = lootEvent == "PLAYER_REGEN_DISABLED" or (lootEvent ~= "PLAYER_REGEN_ENABLED" and playerInCombat)
        if targetBoss and targetInCombat and playerEngaged then
            ObserveFight(targetBoss, guid)
        elseif lootEvent == "PLAYER_REGEN_DISABLED" or lootEvent == "PLAYER_REGEN_ENABLED" or (targetInCombat and not next(engaged)) then
            -- Stock 1.12 has no raid boss event. Check shared targets only at
            -- combat boundaries and allow a late death notice before a wipe.
            local boss, source = raid.FindEngagedLootBoss()
            if boss then ObserveFight(boss, source)
            elseif lootEvent == "PLAYER_REGEN_ENABLED" and next(engaged) and not settleRemaining then
                settleRemaining = 0.5
                frame:SetScript("OnUpdate", SettleCombat)
            end
        end
        Apply()
    end

    function controller.Refresh(enabled, reset)
        local shouldListen = enabled and raid.CanControlBossLoot() and true or false
        if reset or not shouldListen then Reset() end
        if shouldListen ~= listening then
            listening = shouldListen
            if shouldListen then
                if not frame then
                    frame = Raider.UI.ComponentsAPI.CreateContainer(nil, UIParent)
                    frame:SetScript("OnEvent", function() Update(event, arg1) end)
                end
                for _, name in ipairs(events) do frame:RegisterEvent(name) end
            elseif frame then
                for _, name in ipairs(events) do frame:UnregisterEvent(name) end
            end
            if shouldListen then Update() end
        elseif shouldListen and reset then Update() end
    end
    return controller
end
