-- WeaponAnvil: which sounds the slot machine reveal plays, and when.
-- Copyright (C) 2026 AutoComput
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- Pure Lua: no game calls, so it can be read and tested on its own. main.lua plays the
-- sounds (playSound, through UGameplayStatics::PlaySound2D) and skips any that are not
-- loaded.
--
-- Events, all taken from the reveal's timeline (reveal.lua):
--   spinTick    a short quiet tick each time a card crosses the centre row of a spinning
--               reel (a slot machine's rattle), at most one per tickMinGapSeconds overall
--   reelStop    a short punchy sound when a reel stops (every reel but POWER), a little
--               higher for each later reel
--   powerStop   when the POWER reel stops: a sound by the rolled power tier
--   equip       when the weapon is equipped (as PATTERN, the last reel, stops): by tier
--   forgeFailed in place of equip when the forge failed
-- sounds.getDueEvents says which events fall between the previous tick and this one, so
-- each fires exactly once per reveal, however late or far apart the ticks are.
local reveal = require("reveal")

local sounds = {}

-- The most a sound may be amplified by (the multiplier passed to the game).
sounds.maxMultiplier = 8
-- Minimum reveal seconds between two spin ticks, all reels together.
sounds.tickMinGapSeconds = 0.07

-- A sound candidate from its folder and asset name and the asset's own volume:
-- ("UI/Navigation/A_X", 0.1) -> { path = "/Game/Audio/UI/Navigation/A_X.A_X", cueVolume = 0.1 }.
-- Some assets live outside Content/Audio's usual folders; those pass a full object path.
local function audio(folderAndName, cueVolume)
    local name = folderAndName:match("([^/]+)$")
    return { path = "/Game/Audio/" .. folderAndName .. "." .. name, cueVolume = cueVolume }
end

-- The multiplier to pass to PlaySound2D so a sound is heard at the loudness the event
-- wants: effective / cueVolume, times the player's setting, clamped to 0..maxMultiplier.
function sounds.getMultiplier(effectiveVolume, cueVolume, settingVolume)
    local multiplier = effectiveVolume / cueVolume * settingVolume
    return math.max(0, math.min(sounds.maxMultiplier, multiplier))
end

------------------------------------------------------------------------------
-- The sound table: retune here.
------------------------------------------------------------------------------
-- Each SoundCue has its own VolumeMultiplier (measured live in the lobby), and it differs a
-- lot between cues: A_Purchase 0.40, A_Crab_Pickup_Common 0.08. A bare multiplier would make
-- some sounds inaudible and others loud (only the equip sound was heard at first). So every
-- candidate carries its measured cueVolume, and every event states the EFFECTIVE loudness it
-- wants (cue volume x multiplier, 1 = full): the multiplier passed to the game is
-- effective / cueVolume x the setting soundVolume (sounds.getMultiplier).
--
-- Each entry: candidates (best first: the first one the game has loaded plays, the rest are
-- fallbacks), volume (the effective loudness), pitch (1 = as recorded). Chosen by name from
-- the game's files; the sounds the game itself plays today are preferred. Retune by ear:
-- raise volume where a sound is too quiet.
local crabInteract = audio("Character/Crab/Interact/A_Crab_Interact", 0.33) -- the weapon mod pickup, 0.44 s
local uiPing = audio("UI/Navigation/A_UI_Ping", 0.40)
local navigationHover = audio("UI/Navigation/A_UI_Navigation_Hover_01_Cue", 0.10)
local perkPickup = audio("Prop/OLD/Loot/Chest/Interact_Cue", 0.15) -- the perk and relic pickup
local pickupCommon = audio("Pickup/Old/A_Crab_Pickup_Common", 0.08)
local pickupEpic = audio("Pickup/Old/A_Crab_Pickup_Epic", 0.12)
local pickupLegendary = audio("Pickup/Old/A_Crab_Pickup_Legendary", 0.17)
local secretChest = audio("UI/Gameplay/Old/Combo/A_SecretChest", 0.65)
local comboSmall = audio("UI/Gameplay/Old/Combo/A_ComboUp_Small", 0.33)
local comboLarge = audio("UI/Gameplay/Old/Combo/A_ComboUp_Large_Cue", 0.10)
local levelUp = audio("UI/Gameplay/Old/Combo/A_LevelUp_Cue", 0.10) -- 2 s
local purchase = audio("UI/Gameplay/Purchase/A_Purchase", 0.40) -- 1.5 s
local unlock = audio("UI/Notification/Unlock/A_UI_Notification_Unlock_Cue", 0.25)
-- Not measured: assumed 1, so volume is the multiplier here.
local interactFailure = audio("Prop/OLD/Spawner/A_InteractFailure", 1.0)

sounds.events = {
    -- A quiet high-pitched tick per card passing the centre row.
    spinTick = { candidates = { crabInteract, navigationHover }, volume = 0.12, pitch = 1.6 },
    -- pitchStep: added to the pitch for each reel that stopped before (1.00, 1.03, ...).
    reelStop = { candidates = { crabInteract, uiPing }, volume = 0.30, pitch = 1.0, pitchStep = 0.03 },
    -- The game's own pickup sounds: the perk and relic one for common and uncommon (a
    -- little lower or higher), the epic and legendary pickup sounds above them.
    powerStop = {
        common = { candidates = { perkPickup, pickupCommon }, volume = 0.30, pitch = 0.95 },
        uncommon = { candidates = { perkPickup, pickupCommon }, volume = 0.34, pitch = 1.1 },
        rare = { candidates = { pickupEpic, comboSmall }, volume = 0.38, pitch = 0.9 },
        epic = { candidates = { pickupEpic, comboLarge }, volume = 0.42, pitch = 1.15 },
        legendary = { candidates = { pickupLegendary, secretChest, comboLarge }, volume = 0.45, pitch = 1.0 },
    },
    -- Grander for higher tiers: the shop's purchase, the unlock notification, the combo
    -- level up, and the level up for legendary.
    equip = {
        common = { candidates = { purchase, unlock }, volume = 0.35, pitch = 0.95 },
        uncommon = { candidates = { purchase, unlock }, volume = 0.40, pitch = 1.08 },
        rare = { candidates = { unlock, purchase }, volume = 0.45, pitch = 1.0 },
        epic = { candidates = { comboLarge, levelUp, unlock }, volume = 0.50, pitch = 1.0 },
        legendary = { candidates = { levelUp, comboLarge, unlock }, volume = 0.55, pitch = 1.0 },
    },
    forgeFailed = { candidates = { interactFailure }, volume = 0.5, pitch = 1.0 },
}

------------------------------------------------------------------------------
-- Timing
------------------------------------------------------------------------------

-- The reveal's sound events in time order: { name, dueSeconds (for ordering), kind,
-- stopIndex (1..6 in stop order), phaseIndex, reelIndex (reels only) }.
local function buildSchedule()
    local schedule = {}
    local stopIndex = 0
    for phaseIndex, phase in ipairs(reveal.phases) do
        for reelIndex, kind in ipairs(phase.kinds) do
            stopIndex = stopIndex + 1
            schedule[#schedule + 1] = {
                name = kind == "power" and "powerStop" or "reelStop",
                dueSeconds = phase.startSeconds + phase.lockSeconds[reelIndex] - reveal.lockToleranceSeconds,
                kind = kind,
                stopIndex = stopIndex,
                phaseIndex = phaseIndex,
                reelIndex = reelIndex,
            }
        end
    end
    schedule[#schedule + 1] = { name = "equip", dueSeconds = reveal.equipSeconds }
    -- Stable: events due at the same moment keep the order above (a reel stop before the equip).
    for index, event in ipairs(schedule) do event.order = index end
    table.sort(schedule, function(a, b)
        if a.dueSeconds ~= b.dueSeconds then return a.dueSeconds < b.dueSeconds end
        return a.order < b.order
    end)
    return schedule
end

sounds.schedule = buildSchedule()

-- Whether an event's moment has come elapsed seconds after the key press. Asks reveal.lua
-- the same question the cards do (reel stopped, equip due), so a sound fires on the very
-- tick that shows its reel stopped.
local function isDue(event, elapsed)
    if event.name == "equip" then return elapsed >= reveal.equipSeconds end
    local phase = reveal.phases[event.phaseIndex]
    local _, _, isLocked = reveal.getReelMotion(phase, event.reelIndex, elapsed - phase.startSeconds, 1)
    return isLocked
end

-- The events that became due after previousElapsed and up to elapsed (seconds since the
-- key press), in time order. previousElapsed nil means the reveal just started (every
-- event up to elapsed). An event is due from the first tick at or after its moment, so
-- it fires on that tick and never again, however the ticks fall.
function sounds.getDueEvents(previousElapsed, elapsed)
    local due = {}
    for _, event in ipairs(sounds.schedule) do
        local wasDue = previousElapsed ~= nil and isDue(event, previousElapsed)
        if not wasDue and isDue(event, elapsed) then due[#due + 1] = event end
    end
    return due
end

------------------------------------------------------------------------------
-- Spin ticks
------------------------------------------------------------------------------

-- Rows a reel's drum has rolled whole by phaseElapsed, for ticking: every row passes one
-- card through the centre. The final row is not counted (it is the stop, reelStop's sound),
-- so a reel never ticks once it has stopped.
local function countCentreCrossings(phase, reelIndex, phaseElapsed, cardCount)
    local rolledRows, finalRows, isLocked = reveal.getReelMotion(phase, reelIndex, phaseElapsed, cardCount)
    local crossings = isLocked and finalRows - 1 or math.floor(rolledRows)
    return math.max(0, math.min(finalRows - 1, crossings))
end

-- How many cards crossed the centre row of a reel that was still spinning between
-- previousElapsed (nil: the start) and elapsed, seconds since the key press, all reels of
-- both phases together. cardCount: cards per reel (a reel rolls cardCount rows per turn).
function sounds.countSpinCrossings(previousElapsed, elapsed, cardCount)
    previousElapsed = math.max(0, previousElapsed or 0)
    local total = 0
    for _, phase in ipairs(reveal.phases) do
        for reelIndex = 1, #phase.kinds do
            local before = countCentreCrossings(phase, reelIndex, previousElapsed - phase.startSeconds, cardCount)
            local after = countCentreCrossings(phase, reelIndex, elapsed - phase.startSeconds, cardCount)
            total = total + math.max(0, after - before)
        end
    end
    return total
end

-- Whether to play a spin tick at this reveal tick (elapsed seconds since the key press),
-- given when the last one played (nil: none yet): returns shouldPlay, newLastTickElapsed.
-- Several reels spin at once, so ticks are limited to one per tickMinGapSeconds: a rattle
-- that slows as the reels slow down and stop. Crossings are counted since the last tick
-- that played, not since the last call, so one that fell in the quiet gap is not lost.
function sounds.getSpinTick(elapsed, lastTickElapsed, cardCount)
    if lastTickElapsed ~= nil and elapsed - lastTickElapsed < sounds.tickMinGapSeconds then
        return false, lastTickElapsed
    end
    if sounds.countSpinCrossings(lastTickElapsed, elapsed, cardCount) <= 0 then return false, lastTickElapsed end
    return true, elapsed
end

-- What to play for an event: { candidates (each { path, cueVolume }), volume (effective), pitch } (a new table), or nil when the
-- table has nothing for it. tier: the recipe's power tier; isEquipped: whether the forge
-- worked (only read for the equip event).
function sounds.getSound(event, tier, isEquipped)
    local entry
    if event.name == "reelStop" then
        local spec = sounds.events.reelStop
        return {
            candidates = spec.candidates,
            volume = spec.volume,
            pitch = spec.pitch + spec.pitchStep * ((event.stopIndex or 1) - 1),
        }
    elseif event.name == "spinTick" then
        entry = sounds.events.spinTick
    elseif event.name == "powerStop" then
        entry = sounds.events.powerStop[tier]
    elseif event.name == "equip" then
        entry = isEquipped and sounds.events.equip[tier] or sounds.events.forgeFailed
    end
    if entry == nil then return nil end
    return { candidates = entry.candidates, volume = entry.volume, pitch = entry.pitch }
end

-- The asset name of an object path, for the log: "/Game/Audio/X/A_Y.A_Y" -> "A_Y".
function sounds.getShortName(soundPath)
    if type(soundPath) == "table" then soundPath = soundPath.path end
    return tostring(soundPath):match("([^%./]+)$") or ""
end

return sounds
