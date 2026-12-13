-- WeaponAnvil: which sounds the slot machine reveal plays, and when.
-- Copyright (C) 2026 AutoComput
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- Pure Lua: no game calls, so it can be read and tested on its own. main.lua plays the
-- sounds (playSound, through UGameplayStatics::PlaySound2D) and skips any that are not
-- loaded.
--
-- Events, all taken from the reveal's timeline (reveal.lua):
--   reelStop    a soft tick when a reel stops (every reel but POWER), a little higher
--               for each later reel
--   powerStop   when the POWER reel stops: a sound by the rolled power tier
--   equip       when the weapon is equipped (as PATTERN, the last reel, stops): by tier
--   forgeFailed in place of equip when the forge failed
-- sounds.getDueEvents says which events fall between the previous tick and this one, so
-- each fires exactly once per reveal, however late or far apart the ticks are.
local reveal = require("reveal")

local sounds = {}

-- Object path of a sound asset under Content/Audio, from its folder and asset name:
-- "UI/Navigation/A_X" -> "/Game/Audio/UI/Navigation/A_X.A_X".
local function audio(folderAndName)
    local name = folderAndName:match("([^/]+)$")
    return "/Game/Audio/" .. folderAndName .. "." .. name
end

------------------------------------------------------------------------------
-- The sound table: retune here.
------------------------------------------------------------------------------
-- Each entry: candidates (object paths, best first: the first one the game has loaded
-- plays, the rest are fallbacks), volume (times the setting soundVolume) and pitch
-- (1 = as recorded). Assets named A_X with numbered A_X_01... beside them are SoundCues
-- that pick one of those waves; SoundCues and SoundWaves both work. Chosen by name from
-- the game's files; every one of them was loaded in a UE4SS object dump of 2026-12-12.
-- None has been heard through this mod yet.
local tickCandidates = {
    audio("UI/Navigation/A_UI_Navigation_Press_02_Cue"), -- the menu's button press: a short click
    audio("UI/Navigation/A_UI_Navigation_Hover_01_Cue"), -- the menu's hover tick
    audio("UI/Navigation/A_UI_Navigation_Tiny_01"), -- a tiny navigation wave
}
local pickupCommon = audio("Pickup/Old/A_Crab_Pickup_Common")
local pickupEpic = audio("Pickup/Old/A_Crab_Pickup_Epic")
local pickupLegendary = audio("Pickup/Old/A_Crab_Pickup_Legendary")
local comboSmall = audio("UI/Gameplay/Old/Combo/A_ComboUp_Small")
local comboLarge = audio("UI/Gameplay/Old/Combo/A_ComboUp_Large_Cue")
local levelUp = audio("UI/Gameplay/Old/Combo/A_LevelUp_Cue")
local purchase = audio("UI/Gameplay/Purchase/A_Purchase")
local unlock = audio("UI/Notification/Unlock/A_UI_Notification_Unlock_Cue")

sounds.events = {
    -- pitchStep: added to the pitch for each reel that stopped before (1.00, 1.03, ...).
    reelStop = { candidates = tickCandidates, volume = 0.5, pitch = 1.0, pitchStep = 0.03 },
    -- The game's own pickup sounds by rarity (common, epic, legendary; there is no
    -- uncommon or rare one): uncommon is the common one higher, rare the epic one lower.
    powerStop = {
        common = { candidates = { pickupCommon, comboSmall }, volume = 0.8, pitch = 0.95 },
        uncommon = { candidates = { pickupCommon, comboSmall }, volume = 0.9, pitch = 1.1 },
        rare = { candidates = { pickupEpic, comboSmall }, volume = 0.9, pitch = 0.9 },
        epic = { candidates = { pickupEpic, comboLarge }, volume = 1.0, pitch = 1.0 },
        legendary = { candidates = { pickupLegendary, levelUp, comboLarge }, volume = 1.1, pitch = 1.0 },
    },
    -- Grander for higher tiers: the shop's purchase, the unlock notification, the combo
    -- level up, and the level up for legendary.
    equip = {
        common = { candidates = { purchase, unlock }, volume = 0.8, pitch = 0.95 },
        uncommon = { candidates = { purchase, unlock }, volume = 0.9, pitch = 1.08 },
        rare = { candidates = { unlock, purchase }, volume = 1.0, pitch = 1.0 },
        epic = { candidates = { comboLarge, levelUp, unlock }, volume = 1.0, pitch = 1.0 },
        legendary = { candidates = { levelUp, comboLarge, unlock }, volume = 1.2, pitch = 1.0 },
    },
    forgeFailed = { candidates = { audio("Prop/OLD/Spawner/A_InteractFailure") }, volume = 0.8, pitch = 1.0 },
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

-- What to play for an event: { candidates, volume, pitch } (a new table), or nil when the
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
    return tostring(soundPath):match("([^%./]+)$") or ""
end

return sounds
