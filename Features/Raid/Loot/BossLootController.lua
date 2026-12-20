local Raider = BootyRaider
local BossLoot = {}
Raider.Modules.BossLoot = BossLoot

local events = {"PLAYER_TARGET_CHANGED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
    "CHAT_MSG_COMBAT_HOSTILE_DEATH", "LOOT_OPENED", "LOOT_CLOSED"}

function BossLoot.Create()
    local controller = {}
    local raid = Raider.Services.Raid
    local frame, listening
    local boss, inFight, awaitingLoot, lootingBoss

    local function Reset()
        boss, inFight, awaitingLoot, lootingBoss = nil, nil, nil, nil
    end

    local function Update(lootEvent, message)
        if not raid.CanControlBossLoot() then controller.Refresh(false); return end
        if lootEvent == "CHAT_MSG_COMBAT_HOSTILE_DEATH" and
            (not boss or not UNITDIESOTHER or message ~= string.format(UNITDIESOTHER, boss)) then return end
        local targetBoss, dead, targetInCombat, playerInCombat = raid.GetBossLootTarget()
        local combat = lootEvent == "PLAYER_REGEN_DISABLED"
            or (lootEvent ~= "PLAYER_REGEN_ENABLED" and playerInCombat)

        if lootEvent == "CHAT_MSG_COMBAT_HOSTILE_DEATH" or (boss and targetBoss == boss and dead) then
            awaitingLoot = boss
            boss, inFight = nil, nil
        end
        if targetBoss and not dead then
            boss = targetBoss
            if combat or targetInCombat then inFight = true end
        elseif lootEvent == "PLAYER_REGEN_DISABLED" or lootEvent == "PLAYER_REGEN_ENABLED" then
            -- Stock 1.12 has no raid boss event. Check shared targets at
            -- combat boundaries without polling the roster between pulls.
            boss = raid.FindEngagedLootBoss()
            inFight = boss ~= nil
            if lootEvent == "PLAYER_REGEN_DISABLED" and not lootingBoss then awaitingLoot = nil end
        end

        if lootEvent == "LOOT_OPENED" then
            lootingBoss = awaitingLoot and raid.GetLootMasterInfo() == "master"
            return
        elseif lootEvent == "LOOT_CLOSED" and lootingBoss then
            awaitingLoot, lootingBoss = nil, nil
        end

        local atBoss = targetBoss and not dead or inFight or awaitingLoot
        if not atBoss then boss = nil end
        raid.ApplyBossLootMethod(atBoss)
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
