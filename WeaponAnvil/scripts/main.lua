-- WeaponAnvil
-- Crab Champions UE4SS Lua mod.
-- Copyright (C) 2026 AutoComput
-- SPDX-License-Identifier: GPL-3.0-or-later
-- This program is free software: you can redistribute it and/or modify it under
-- the terms of the GNU General Public License, version 3 or (at your option) any
-- later version. It comes WITHOUT ANY WARRANTY. See LICENSE for details.
--
-- Puts an anvil in the lobby. Pressing the interact key next to it forges a random
-- weapon: a random stock weapon as the body (model, sounds, animations), a random
-- projectile, a random shot formation and fire mode, and stats rolled between the
-- lowest and highest value of the stock weapons. The weapon stays equipped when a run
-- starts. Stock weapons are never changed: every roll is a new copy.
--
-- Balance (roll.lua): fire rate, clip size and reload are not rolled freely. A power
-- model gives every weapon a modelled damage per second (hit damage with an
-- effectiveness multiplier for area, piercing, bounces, homing, proximity damage, damage
-- areas and child projectiles, times projectiles per formation, times shots per second,
-- with reloads). The stock weapons through the same model give the baseline (medians,
-- read from the game at every forge). A forge rolls a target within powerBand (multiples
-- of the stock median), a formation (small, medium and big patterns about 38/35/27%) and
-- a preferred fire rate near the body's own (0.4x to 2.5x its stock rate), then picks a
-- projectile whose hit damage suits both (light projectiles for big patterns), solves
-- the fire rate, takes the clip from a rolled number of seconds of fire (at least 4
-- shots and 2.5 s; capped at 1.5x the stock median damage per magazine unless that floor
-- needs more) and a reload that grows with the magazine, and re-picks the projectile
-- (the formation only as a last resort) when the target is out of reach.
--
-- The roll is revealed like a slot machine in two phases (reveal.lua): three coloured
-- reels (BODY, SHOT, SPEED), each a drum of cards rolling downwards, slow down and stop
-- left to right on the rolled values, hold and fade; then three more in the same places
-- (MAGAZINE, POWER, PATTERN) do the same, PATTERN last and after a longer wait. When it
-- stops (5.8 s in), the weapon is equipped and the anvil slams; the reels fade away,
-- while a card at the bottom keeps showing the weapon's name, parts and main stats for
-- 12 seconds, coloured by its power tier (cards.lua). Sounds (sounds.lua): a tick per
-- card crossing a spinning reel's centre row (a rattle), a tick per stopping reel, a sound
-- by power tier when POWER stops and another at the equip.
--
-- Confirmed live on 2026-12-12 (game build of 2026-11-14, solo host, lobby):
--   * CrabGS.CurrentIslandType is 1 in the lobby.
--   * World:SpawnActor(BP_Anvil_C, location, rotation) works. The anvil lands in the
--     Persistent level, not the Lobby level, so it must be destroyed outside the lobby.
--   * The game refuses to interact with such an anvil: its prompt reads "You can't
--     enhance anything in your inventory!" and CrabPlayerC:ServerInteract never fires.
--     So this mod listens for the interact key itself and checks the distance.
--   * The game rewrites that prompt's text every frame. With the anvil's
--     InteractableCollision set to NoCollision (SetCollisionEnabled(0)) the prompt never
--     shows; the mod shows its own hint card instead.
--   * CrabInteractable.InteractMessage is a StrProperty, which this UE4SS cannot read.
--   * Enum properties of CrabWeaponDA (FormationType, FireMode) accept plain numbers.
--   * CrabGI.SG.WeaponDA (the saved loadout weapon) follows the equipped weapon, also
--     when it is a copy. A copy no longer exists after a restart, so the mod points
--     the saved weapon back at the stock body.
--   * DA_Spawnables.Weapons lists the 21 stock player weapons. Three are dual wield.
--   * Cloning and equipping: see the header of CustomWeapons\scripts\main.lua.
--   * CrabPS:ServerSetWeaponDA(x) grants x's StartingWeaponMod (a CrabWeaponMod struct;
--     its WeaponModDA has the enum WeaponModType) with a "Weapon Mod" popup. Six stock
--     bodies have one (Minigun, Flamethrower, ArcaneWand, IceStaff, LightningScepter,
--     PoisonCannon), so every forge on them added the mod again. A pedestal pickup
--     removes the old weapon's starting mod. Fix: StartingWeaponMod.WeaponModDA = nil on
--     the copy (a nil write works), and before equipping a forged weapon
--     CrabPS:ServerRemoveWeaponMod(<held weapon's WeaponModType>), which removes the whole entry.
-- Confirmed live on 2026-12-12 for the cards (1920 x 1080, viewport scale 1.0):
--   * WidgetBlueprintLibrary:Create(pc, UI_Interact_C, pc) plus AddToViewport works; the
--     card is 540 x 142 slate units (one-line description, 64-unit icon) and keeps the
--     texts it is given. FindAllOf("UI_Interact_C") also lists about 36 of the game's
--     own (not in the viewport), so the mod marks its cards in the hidden LootPoolText.
--   * A mod reload leaves the cards on screen; the new session finds and removes them.
--   * The real interact key reaches RegisterKeyBind; the HUD weapon name has room for
--     about 16.5 capital A's (roll.lua keeps names within that).
--   * BaseFireRate is shots (or bursts) per second: AutoRifle 10, Minigun copy 0.54.
--   * Widget:SetRenderTranslation(FVector2D), SetRenderScale(FVector2D) and
--     SetRenderOpacity(float), and Border:SetBrushColor(FLinearColor) on RarityBorder
--     (tints the card panel) work from Lua (signatures checked on the UFunctions).
--   * With 24 reel cards plus the result card, the 30 ms spin loop ran 83 frames in
--     2.81 s (about 34 ms each, longest gap 41 ms).
-- Seen live on 2026-12-13: when a friend joined the lobby, the anvil went away. That was
-- this mod's own rule (lone host only), not the game. The rule is now: the host, with or
-- without guests (setting allowWithGuests). A copy from CustomWeapons was held by the
-- host with a guest in the session at that moment, without trouble on the host's side.
-- Reported on 2026-12-13 with a guest in the lobby: the anvil showed the game's prompt
-- ("Pickup Name / You can't enhance anything in your inventory!"). On the host the
-- interaction sphere was off and forging worked, so it was the guest's copy (BP_Anvil_C
-- has bReplicates = true, and a component's collision setting is not sent). The anvil is
-- now host-only: Actor:SetReplicates(false) right after the spawn. Not confirmed on a
-- guest's screen.
-- Not tested: what a guest sees of a forged weapon (the copy exists only on the host, so
-- the guest's game probably gets no weapon asset for it), the mod on a guest's own game
-- (it stays idle unless you are the host), continuing a saved run after a restart with a forged weapon, switching
-- between single and dual wield bodies (dual wield bodies are left out for now),
-- controllers (the interact key is a keyboard key), a forged weapon held during a mod
-- reload (it is no longer re-equipped at the start of a run), and projectilePool "all"
-- (only projectiles the game has loaded at that moment can roll).
-- Not yet confirmed live (written offline on 2026-12-13): the projectile counts per
-- formation in roll.lua (all but Single to Quad are guesses), the power model's property
-- names (ProximityDamageRadius, ProximityDamageMultiplier, NumExplosionProjectilesToSpawn,
-- ExplosionProjectileToSpawn, ExplosionDamageAreaToSpawn, ExplosionDamageAreaSpawnChance:
-- from the value dump; reads fall back to defaults), that FormationType and FireMode read
-- back as numbers, that one round fires a whole formation and each shot of a burst takes
-- a round, and the two-phase reveal (24 new reel cards are created at the phase change).
-- Not yet confirmed live: the reveal's sounds. playSound calls
-- GameplayStatics:PlaySound2D on the class default object (parameters checked in the
-- object dump: WorldContextObject, Sound, VolumeMultiplier, PitchMultiplier, StartTime,
-- ConcurrencySettings, OwningActor, bIsUISound), with nil for the two optional objects;
-- the sound assets are only found when the game has them loaded. sounds = false in
-- config.lua turns every sound call off.
--
-- Nothing from the game is kept between ticks. The anvil is found again by its
-- position, and the forged weapon by its name; the roll itself is plain Lua data. The
-- only exception is the card widgets in cards.lua: before each use a card must still be
-- valid, still the same object (full name) and still on screen, or it is dropped.
-- Seen live on 2026-12-13: reel cards the mod had not removed went stale within 1-3 s
-- (a call on one found another object's methods), once before the equip and once 1 s
-- into phase 1 of a fresh forge. Not yet known what takes them off the screen; the mod
-- logs "Cards of the reveal were lost" with the count per condition when it happens.
--
-- Settings: copy config.example.lua to config.lua in this folder and edit it.
-- config.lua is never included in release zips, so updates keep your settings.
--
-- Log: WeaponAnvil.log in this mod's folder. The previous session is kept
-- as WeaponAnvil.previous.log, so a crash session survives a relaunch.
-- Bug reports: run tools\CollectDiagnostics.bat.
local modName = "WeaponAnvil"
local modVersion = "0.1.0"

local roll = require("roll")
local cards = require("cards")
local reveal = require("reveal")
local sounds = require("sounds")

------------------------------------------------------------------------------
-- Configuration
------------------------------------------------------------------------------

local defaultConfig = {
    -- false: the mod loads but stays idle.
    enabled = true,
    -- Where the anvil stands in the lobby (world units; Z is ground height).
    anvilLocation = { X = 1612, Y = 1209, Z = 117 },
    -- Key name from UE4SS's Key table. Should match the game's interact key.
    interactKey = "E",
    -- How close (world units) the player must be to the anvil for the key to work.
    interactRange = 250,
    -- "all": every projectile in the game that can work on a player weapon.
    -- "player": only the projectiles of the stock player weapons.
    projectilePool = "all",
    -- Short names (such as "DA_Projectile_BlackHole") to leave out of the rolls.
    extraDeniedProjectiles = {},
    -- Key that swaps a forged weapon for the stock weapon it was built on. "" = no key.
    restoreKey = "",
    -- true: the anvil also works while other players are in your lobby (you must be the
    -- host). false: only while you are alone; a forged weapon is then swapped for its
    -- stock body when someone joins.
    allowWithGuests = true,
    -- How strong a forged weapon is, as multiples of the median stock weapon's modelled
    -- sustained damage per second. Each forge rolls a target evenly between min and max.
    powerBand = { min = 0.7, max = 1.3 },
    -- false: the reveal plays no sounds.
    sounds = true,
    -- false: no ticks while the reels spin (the other sounds stay). Needs sounds = true.
    spinTicks = true,
    -- Volume of the reveal's sounds: 0 (silent) to 2. 1 is the volume set in sounds.lua.
    soundVolume = 1.0,
    pollIntervalMs = 250,
    -- Circuit breaker: stop the mod after this many failed ticks in a row.
    maxConsecutiveErrors = 20,
    -- Identical errors are logged at most once per this many seconds.
    errorLogIntervalSeconds = 10,
    -- DEBUG, INFO, WARN or ERROR.
    minLogLevel = "INFO",
}

local logLevels = { DEBUG = 1, INFO = 2, OK = 2, WARN = 3, ERROR = 4 }

local config = {}

local runState = {
    isDisabled = false,
    consecutiveErrors = 0,
    lastErrorLogTimes = {},
    -- os.clock() of the last accepted key press per action, to drop repeats from one press.
    lastKeyPressClock = {},
    -- The current roll as plain data (see roll.lua), or nil. Never a game object.
    rollRecipe = nil,
    rollCount = 0,
    -- Body short names, projectile keys and formation numbers of the last few forges
    -- that were equipped (roll.addToHistory), so new rolls avoid them. Plain data; a mod
    -- reload starts it empty.
    forgeHistory = roll.createHistory(),
    -- Whether the previous tick was in the lobby, to notice the start of a run.
    wasLobby = false,
    -- os.time() until which a weapon reset at the start of a run is undone.
    runStartEquipDeadline = 0,
    -- The slot machine reveal in progress, as plain data, or nil:
    -- { recipe, pools, facesByKind, reels, shownPhaseIndex, startClock, isForged, ... }
    -- Its step (phase1Spin ... done) is worked out from the elapsed time (reveal.getState).
    spin = nil,
    -- Whether the fast spin loop is running, so two never run at once.
    isSpinLoopRunning = false,
    -- Whether the power baseline was logged this session.
    isBaselineLogged = false,
}

------------------------------------------------------------------------------
-- Logging
------------------------------------------------------------------------------

-- Mod-specific log file, opened by openLogFile(). Flushed on every line so a crash keeps it.
local logFileState = { handle = nil }

local function writeToLogFile(line)
    local handle = logFileState.handle
    if handle == nil then return end
    local ok, problem = pcall(function()
        handle:write(line, "\n")
        handle:flush()
    end)
    if not ok then
        logFileState.handle = nil
        print(string.format("[%s] [WARN] Log file write failed, file logging stopped: %s\n", modName, tostring(problem)))
    end
end

local function logMessage(level, message)
    local minLevel = logLevels[config.minLogLevel] or logLevels.INFO
    if (logLevels[level] or logLevels.INFO) < minLevel then return end
    print(string.format("[%s] [%s] %s\n", modName, level, message))
    writeToLogFile(string.format("[%s] [%s] %s", os.date("%Y-%m-%d %H:%M:%S"), level, message))
end

-- Returns this mod's folder (the parent of scripts) from this file's own path, or nil.
local function getModDirectory()
    if debug == nil or debug.getinfo == nil then return nil end
    local info = debug.getinfo(1, "S")
    local source = info and info.source or ""
    if source:sub(1, 1) ~= "@" then return nil end
    local scriptsDirectory = source:sub(2):match("^(.*)[/\\][^/\\]+$")
    return scriptsDirectory and scriptsDirectory:match("^(.*)[/\\][^/\\]+$") or nil
end

-- Keeps the previous session's log (the crash session, after a crash) and starts a new one.
-- Paths are never written to the log, since they contain the Windows username.
local function openLogFile()
    local modDirectory = getModDirectory()
    if modDirectory == nil then
        logMessage("WARN", "Could not determine the mod folder, logging to UE4SS.log only")
        return
    end
    local currentPath = modDirectory .. "/" .. modName .. ".log"
    local previousPath = modDirectory .. "/" .. modName .. ".previous.log"
    os.remove(previousPath)
    local isRotated = os.rename(currentPath, previousPath)

    -- A failed rename with the file still present means an earlier session in this
    -- process still has it open (a mod reload). Append instead of wiping it.
    local existingHandle = (not isRotated) and io.open(currentPath, "r") or nil
    if existingHandle then existingHandle:close() end
    local openMode = existingHandle and "a" or "w"

    local handle, problem = io.open(currentPath, openMode)
    if handle == nil then
        logMessage("WARN", "Could not open the mod log file, logging to UE4SS.log only: " .. tostring(problem))
        return
    end
    logFileState.handle = handle
    writeToLogFile(string.format("==== %s v%s session started %s (%s)%s ====",
        modName, modVersion, os.date("%Y-%m-%d %H:%M:%S"), _VERSION,
        openMode == "a" and ", appended after a mod reload" or ""))
end

-- Logs a repeated message at most once per interval and reports how many were suppressed.
local function logRateLimited(key, level, message)
    local now = os.time()
    local entry = runState.lastErrorLogTimes[key]
    if entry and now - entry.time < config.errorLogIntervalSeconds then
        entry.suppressed = entry.suppressed + 1
        return
    end
    local suffix = (entry and entry.suppressed > 0) and string.format(" (repeated %d more times)", entry.suppressed) or ""
    runState.lastErrorLogTimes[key] = { time = now, suppressed = 0 }
    logMessage(level, message .. suffix)
end

------------------------------------------------------------------------------
-- Generic helpers
------------------------------------------------------------------------------

local function isValidObject(object)
    return object ~= nil and object:IsValid()
end

local function isPositiveNumber(value)
    return type(value) == "number" and value > 0
end

------------------------------------------------------------------------------
-- ModMenu switch (mod-toggle block v1). Keep identical in every mod: docs\mod-toggle.md.
------------------------------------------------------------------------------
-- ModMenu switches mods off and on in game through UE4SS shared variables (each mod
-- has its own Lua state; these are the one place they meet). Without ModMenu nothing
-- sets the flag, and a missing flag means enabled, so the mod behaves as before.
local modToggle = { wasEnabled = true }

-- Returns a shared variable, or nil. Never throws, so a missing API cannot stop the mod.
function modToggle.get(name)
    if ModRef == nil then return nil end
    local ok, value = pcall(ModRef.GetSharedVariable, ModRef, name)
    if ok then return value end
    return nil
end

-- Lists this mod in ModMenu's registry and publishes its version. Safe to repeat: it
-- runs at load and again on every poll, which also repairs a registry write that lost a race.
function modToggle.announce()
    pcall(function()
        local registry = modToggle.get("ModToggle.Registry")
        if type(registry) ~= "string" or registry == "" then registry = "," end
        if not registry:find("," .. modName .. ",", 1, true) then
            ModRef:SetSharedVariable("ModToggle.Registry", registry .. modName .. ",")
        end
        ModRef:SetSharedVariable("ModToggle.Version." .. modName, modVersion)
    end)
end

-- True while ModMenu's list is open: the number keys then belong to the menu. A deadline,
-- not a flag, so a menu that crashed or was unloaded frees the keys by itself.
function modToggle.isMenuOpen()
    local openUntil = modToggle.get("ModToggle.MenuOpenUntil")
    return type(openUntil) == "number" and os.time() <= openUntil
end

-- True unless ModMenu switched this mod off. Read-only: use it anywhere besides poll().
function modToggle.isEnabled()
    return modToggle.get("ModToggle.Enabled." .. modName) ~= false
end

-- Call from one place only, on the game thread: the poll tick, or the key handler in a
-- mod with no tick. Returns whether the mod may work, and whether that changed since
-- the last call (to undo things once).
function modToggle.poll()
    modToggle.announce()
    local isEnabled = modToggle.isEnabled()
    local hasChanged = isEnabled ~= modToggle.wasEnabled
    modToggle.wasEnabled = isEnabled
    if hasChanged then
        logMessage("INFO", isEnabled and "Switched on in ModMenu, resuming" or "Switched off in ModMenu, idle until switched on")
    end
    return isEnabled, hasChanged
end
-- End of the mod-toggle block.

------------------------------------------------------------------------------
-- Startup
------------------------------------------------------------------------------

-- Returns the table from config.lua, or {} when there is none. Never throws.
local function loadUserConfig()
    local ok, result = pcall(require, "config")
    if not ok then
        if tostring(result):find("module 'config' not found", 1, true) then
            return {}, nil
        end
        return {}, "config.lua failed to load, using defaults: " .. tostring(result)
    end
    if type(result) ~= "table" then
        return {}, "config.lua must return a table (see config.example.lua), using defaults"
    end
    return result, nil
end

local function isNumber(value)
    return type(value) == "number" and value == value
end

-- powerBand limits: below the low one weapons barely hurt, above the high one the solver
-- runs out of fire rate for most parts.
local minAllowedPower, maxAllowedPower = 0.2, 3

-- Fills in a missing min or max, clamps both to the allowed limits and puts them in order.
local function validatePowerBand()
    local band = config.powerBand
    local defaultBand = defaultConfig.powerBand
    local minPower = isNumber(band.min) and band.min or defaultBand.min
    local maxPower = isNumber(band.max) and band.max or defaultBand.max
    if not (isNumber(band.min) and isNumber(band.max)) then
        logMessage("WARN", "Setting 'powerBand' needs numbers min and max, missing ones use the default")
    end
    local clampedMin = math.max(minAllowedPower, math.min(maxAllowedPower, minPower))
    local clampedMax = math.max(minAllowedPower, math.min(maxAllowedPower, maxPower))
    if clampedMin ~= minPower or clampedMax ~= maxPower then
        logMessage("WARN", string.format("Setting 'powerBand' clamped to %.2f..%.2f", minAllowedPower, maxAllowedPower))
    end
    if clampedMin > clampedMax then
        logMessage("WARN", "Setting 'powerBand' has min above max, swapped")
        clampedMin, clampedMax = clampedMax, clampedMin
    end
    -- A new table: the default must never be changed through config.
    config.powerBand = { min = clampedMin, max = clampedMax }
end

local minSoundVolume, maxSoundVolume = 0, 2

-- Applies defaults, then known keys from config.lua.
local function loadConfig()
    for key, defaultValue in pairs(defaultConfig) do
        config[key] = defaultValue
    end

    local userConfig, loadProblem = loadUserConfig()
    if loadProblem then logMessage("WARN", loadProblem) end

    for key, value in pairs(userConfig) do
        local defaultValue = defaultConfig[key]
        if defaultValue == nil then
            logMessage("WARN", string.format("Unknown setting '%s' in config.lua ignored (check spelling)", tostring(key)))
        elseif type(value) ~= type(defaultValue) then
            logMessage("WARN", string.format("Setting '%s' must be a %s, using default", key, type(defaultValue)))
        else
            config[key] = value
        end
    end

    local function useDefault(key, requirement)
        logMessage("WARN", string.format("Setting '%s' %s, using default", key, requirement))
        config[key] = defaultConfig[key]
    end

    for _, key in ipairs({ "pollIntervalMs", "maxConsecutiveErrors", "errorLogIntervalSeconds", "interactRange" }) do
        if not isPositiveNumber(config[key]) then useDefault(key, "must be a positive number") end
    end
    local location = config.anvilLocation
    if not (isNumber(location.X) and isNumber(location.Y) and isNumber(location.Z)) then
        useDefault("anvilLocation", "must have numbers X, Y and Z")
    end
    if Key[config.interactKey] == nil then useDefault("interactKey", "is not a known key name") end
    if config.restoreKey ~= "" and Key[config.restoreKey] == nil then useDefault("restoreKey", "is not a known key name") end
    if config.projectilePool ~= "all" and config.projectilePool ~= "player" then
        useDefault("projectilePool", "must be \"all\" or \"player\"")
    end
    for _, entry in pairs(config.extraDeniedProjectiles) do
        if type(entry) ~= "string" then
            useDefault("extraDeniedProjectiles", "must be a list of names")
            break
        end
    end
    validatePowerBand()
    if not isNumber(config.soundVolume) then
        useDefault("soundVolume", "must be a number")
    elseif config.soundVolume < minSoundVolume or config.soundVolume > maxSoundVolume then
        logMessage("WARN", string.format("Setting 'soundVolume' clamped to %.1f..%.1f", minSoundVolume, maxSoundVolume))
        config.soundVolume = math.max(minSoundVolume, math.min(maxSoundVolume, config.soundVolume))
    end
end

-- Resolves everything the mod needs from the game. Returns true, or false and a reason.
local function initialize()
    loadConfig()
    return true
end

------------------------------------------------------------------------------
-- Game lookups
------------------------------------------------------------------------------

local lobbyIslandType = 1 -- ECrabIslandType::Lobby
local anvilClassPath = "/Game/Blueprint/Other/BP_Anvil.BP_Anvil_C"
local spawnablesPath = "/Game/Blueprint/DataAsset/DA_Spawnables.DA_Spawnables"
local stockWeaponPrefix = "DA_Weapon_"

-- Forged weapons are named <clonePrefix><session>_<roll number>_<body>, for example
-- DA_Weapon_AnvilRoll_17655000004821_3_Sniper. The session part keeps a mod reload from
-- building over a weapon of an earlier session (a random number follows the time, so
-- two reloads in one second differ); the body part lets the mod find the stock weapon
-- again without remembering anything. Digits only, so the name pattern still matches.
local clonePrefix = "DA_Weapon_AnvilRoll_"
-- Lua 5.4 seeds its random generator itself; older versions always start the same.
if _VERSION ~= "Lua 5.4" then math.randomseed(os.time()) end
local sessionToken = tostring(os.time()) .. tostring(math.random(1000, 9999))

-- Returns the last part of an object's full name, such as "DA_Weapon_Sniper".
local function getShortName(object)
    return object:GetFullName():match("([^%.:/]+)$") or ""
end

local function getShortNameOrEmpty(object)
    return isValidObject(object) and getShortName(object) or ""
end

-- Returns the stock weapon name a forged weapon was built on, or nil for any other name.
local function getBodyNameFromCloneName(weaponName)
    local bodyWord = weaponName:match("^" .. clonePrefix .. "%d+_%d+_(.+)$")
    return bodyWord and (stockWeaponPrefix .. bodyWord) or nil
end

-- Returns the local player's CrabPS and CrabPlayerC, or nil and a reason.
local function getLocalPlayer()
    local playerController = FindFirstOf("CrabPC")
    if not isValidObject(playerController) then return nil, nil, "no player controller yet" end
    local playerState = playerController.PlayerState
    local playerCharacter = playerController.Pawn
    if not isValidObject(playerState) or not isValidObject(playerCharacter) then
        return nil, nil, "the player is not spawned yet"
    end
    if not playerCharacter:IsA("/Script/CrabChampions.CrabPlayerC") then
        return nil, nil, "the player is not controlling a crab (spectating?)"
    end
    return playerState, playerCharacter, nil
end

-- The mod only acts for the host: a guest cannot spawn the anvil or set a weapon. A forged
-- weapon exists only on the host, so with allowWithGuests off it also needs a lone host.
local function isAllowedHost(playerCharacter)
    if not playerCharacter:HasAuthority() then return false end
    if config.allowWithGuests then return true end
    local playerCount = 0
    for _, playerState in ipairs(FindAllOf("CrabPS") or {}) do
        if isValidObject(playerState) then playerCount = playerCount + 1 end
    end
    return playerCount == 1
end

local function isInLobby()
    local gameState = FindFirstOf("CrabGS")
    return isValidObject(gameState) and gameState.CurrentIslandType == lobbyIslandType
end

-- Returns the game's own list of stock player weapons (CrabWeaponDA objects).
local function getStockWeapons()
    local stockWeapons = {}
    local spawnables = StaticFindObject(spawnablesPath)
    if not isValidObject(spawnables) then return stockWeapons end
    spawnables.Weapons:ForEach(function(_, element)
        local weaponAsset = element:get()
        if isValidObject(weaponAsset) then stockWeapons[#stockWeapons + 1] = weaponAsset end
    end)
    return stockWeapons
end

local function findStockWeapon(shortName)
    for _, weaponAsset in ipairs(getStockWeapons()) do
        if getShortName(weaponAsset) == shortName then return weaponAsset end
    end
    return nil
end

-- Returns the live weapon asset with that short name (stock or forged), or nil.
local function findWeaponAsset(shortName)
    for _, weaponAsset in ipairs(FindAllOf("CrabWeaponDA") or {}) do
        if isValidObject(weaponAsset) and getShortName(weaponAsset) == shortName then return weaponAsset end
    end
    return nil
end

------------------------------------------------------------------------------
-- Roll pools
------------------------------------------------------------------------------

-- The CrabWeaponDA numbers that a roll replaces; true marks whole numbers. Everything
-- else (model, sounds, animations, aim and spawn type, chamber delay) stays with the body.
local rolledStats = {
    AimingFOVMultiplier = false, MinDistanceDamageFalloff = false, MaxDistanceDamageFalloff = false,
    FormationSpacing = false, FormationExpansionDampening = false, ShotsPerBurst = true,
    TimeBetweenBurstShots = false, BaseFireRate = false, WeaponModTriggerRollMultiplier = false,
    BaseSpread = false, FiringSpreadIncrement = false, MaxSpread = false, SpreadRecovery = false,
    SlidingSpreadMultiplier = false, AimingSpreadMultiplier = false, VerticalRecoil = false,
    HorizontalRecoil = false, RecoilInterpSpeed = false, RecoilRecoveryInterpSpeed = false,
    SelfKnockbackStrength = false, BaseClipSize = true, ReloadDuration = false,
}

-- Projectiles that are not shots: they place crystals, barrels or mushrooms, are enemy
-- beams, heal, pull the player, or deal no damage (ExplosionDamage is the hit damage).
local function isUsableProjectile(projectileAsset, deniedNames)
    if deniedNames[getShortName(projectileAsset)] then return false end
    if isValidObject(projectileAsset.ExplosionDestructibleToSpawn) then return false end
    if isValidObject(projectileAsset.AttachedBeamToSpawn) then return false end
    if isValidObject(projectileAsset.ExplosionBeamToSpawn) then return false end
    if projectileAsset.GrapplingScale > 0 then return false end
    return projectileAsset.ExplosionDamage > 0
end

-- Reads a property, or nil when the read fails. For the power model's inputs: a name that
-- is wrong in this game build costs a little accuracy, never the forge.
local function readProperty(object, propertyName)
    local ok, value = pcall(function() return object[propertyName] end)
    if ok then return value end
    return nil
end

local function readNumber(object, propertyName, fallback)
    local value = readProperty(object, propertyName)
    if isNumber(value) then return value end
    return fallback
end

-- The child projectile an explosion spawns (popcorn from a kernel), as numbers.
local function describeChildProjectile(projectileAsset)
    local childCount = readNumber(projectileAsset, "NumExplosionProjectilesToSpawn", 0)
    local childAsset = readProperty(projectileAsset, "ExplosionProjectileToSpawn")
    if childCount <= 0 or not isValidObject(childAsset) then return 0, 0, 0 end
    return childCount, readNumber(childAsset, "ExplosionDamage", 0), readNumber(childAsset, "ExplosionRadius", 0)
end

-- A projectile as plain data for roll.lua (pools.projectiles entry, see roll.createRecipe).
local function describeProjectile(projectileAsset)
    local damageArea = readProperty(projectileAsset, "ExplosionDamageAreaToSpawn")
    -- ExplosionDamageAreaSpawnChance is a percentage (100, 25, 15 in the stock data).
    local damageAreaChance = isValidObject(damageArea)
        and readNumber(projectileAsset, "ExplosionDamageAreaSpawnChance", 100) / 100 or 0
    local childCount, childDamage, childExplosionRadius = describeChildProjectile(projectileAsset)
    return {
        key = projectileAsset:GetFullName(),
        shortName = getShortName(projectileAsset),
        damage = projectileAsset.ExplosionDamage,
        speed = projectileAsset.Speed,
        explosionRadius = projectileAsset.ExplosionRadius,
        homingScale = projectileAsset.HomingScale,
        maxBounces = projectileAsset.MaxBounces,
        maxPiercings = projectileAsset.MaxPiercings,
        proximityRadius = readNumber(projectileAsset, "ProximityDamageRadius", 0),
        proximityMultiplier = readNumber(projectileAsset, "ProximityDamageMultiplier", 1),
        damageAreaChance = damageAreaChance,
        childCount = childCount,
        childDamage = childDamage,
        childExplosionRadius = childExplosionRadius,
    }
end

-- The stats of a stock weapon the power model needs (see roll.computeBaseline), or nil
-- when it has no projectile.
local function describeStockWeapon(weaponAsset)
    if not isValidObject(weaponAsset.ProjectileDA) then return nil end
    return {
        shortName = getShortName(weaponAsset),
        displayName = weaponAsset.Name:ToString(),
        projectile = describeProjectile(weaponAsset.ProjectileDA),
        -- Enum properties; a read that gives no number counts as Single / Automatic.
        formationType = readNumber(weaponAsset, "FormationType", 0),
        fireMode = readNumber(weaponAsset, "FireMode", 0),
        stats = {
            BaseFireRate = weaponAsset.BaseFireRate,
            ShotsPerBurst = weaponAsset.ShotsPerBurst,
            TimeBetweenBurstShots = weaponAsset.TimeBetweenBurstShots,
            BaseClipSize = weaponAsset.BaseClipSize,
            ReloadDuration = weaponAsset.ReloadDuration,
        },
    }
end

-- Logs the power baseline once per session, so a wrong model input shows in the log.
local function logBaselineOnce(baseline)
    if runState.isBaselineLogged then return end
    runState.isBaselineLogged = true
    logMessage("INFO", string.format("Power baseline from %d stock weapons: sustained %.0f DPS, burst %.0f DPS, "
        .. "magazine damage %.0f, seconds per magazine %.1f-%.1f, reload %.2f-%.2f s",
        baseline.weaponCount, baseline.sustainedDps, baseline.burstDps, baseline.magazineDamage,
        baseline.magazineSecondsMin, baseline.magazineSecondsMax, baseline.reloadMin, baseline.reloadMax))
    for _, row in ipairs(baseline.rows) do
        logMessage("DEBUG", string.format("  %s: %d projectile(s), burst %.0f, sustained %.0f DPS (x%.2f)",
            row.name, row.model.projectileCount, row.model.burstDps, row.model.sustainedDps,
            row.model.sustainedDps / baseline.sustainedDps))
    end
end

-- Icons of the BODY cards by weapon (short name without the DA_Weapon_ prefix). The game's
-- weapon assets share five generic silhouette icons, so the icon on the asset is often a
-- different weapon (the Arcane Wand has the crossbow one, the Minigun, Sniper, Seagle,
-- Burst Pistol and Auto Shotgun the rifle one, the Blade Launcher the shotgun one, staffs and
-- cannons the orb launcher one). A misleading icon is worse than none, so only a texture
-- that really depicts the weapon is used, and any other body gets no icon (cards.lua then
-- hides the icon box; the card keeps its height). Textures that are not loaded show none too.
local iconFolder = "/Game/UI/Icon/Old/Weapon/"
local bodyIconNames = {
    AutoRifle = "Rifle", MarksmanRifle = "Rifle",
    AutoShotgun = "Shotgun", PopcornShotgun = "Shotgun",
    Crossbow = "Crossbow",
    OrbLauncher = "OrbLauncher", ClusterLauncher = "OrbLauncher",
    RocketLauncher = "CoconutLauncher",
    Flamethrower = "Flamethrower",
    BurstPistol = "BananaPistol", Seagle = "BananaPistol",
}

-- The icon texture path for a body's short name ("DA_Weapon_Crossbow"), or nil for none.
local function getBodyIconPath(bodyShortName)
    local iconName = bodyIconNames[tostring(bodyShortName):gsub("^" .. stockWeaponPrefix, "")]
    if iconName == nil then return nil end
    local textureName = "T_UI_Icon_" .. iconName .. "_Silhouette"
    return iconFolder .. textureName .. "." .. textureName
end

-- Reads the bodies, projectiles, stat ranges and the stock weapons' power baseline from
-- the game as plain data for roll.createRecipe. Returns the pools, or nil and a reason.
local function collectPools()
    local pools = {
        bodies = {}, projectiles = {}, ranges = {}, stockDisplayNames = {}, stockWeapons = {},
        powerBand = { min = config.powerBand.min, max = config.powerBand.max },
    }
    local playerProjectileKeys = {}

    for _, weaponAsset in ipairs(getStockWeapons()) do
        -- Every stock name, dual wield ones too: a forged weapon must never be named like one.
        pools.stockDisplayNames[#pools.stockDisplayNames + 1] = weaponAsset.Name:ToString()
        -- Dual wield bodies are left out until switching to and from them is tested.
        if not weaponAsset.bDualWield then
            pools.bodies[#pools.bodies + 1] = {
                shortName = getShortName(weaponAsset),
                displayName = weaponAsset.Name:ToString(),
                iconPath = getBodyIconPath(getShortName(weaponAsset)),
            }
            if isValidObject(weaponAsset.ProjectileDA) then
                playerProjectileKeys[weaponAsset.ProjectileDA:GetFullName()] = true
            end
            -- The same bodies set the power baseline (dual wield ones fire twice, unmodelled).
            pools.stockWeapons[#pools.stockWeapons + 1] = describeStockWeapon(weaponAsset)
            for statName, isInteger in pairs(rolledStats) do
                local value = weaponAsset[statName]
                local range = pools.ranges[statName]
                if range == nil then
                    pools.ranges[statName] = { min = value, max = value, isInteger = isInteger }
                else
                    range.min = math.min(range.min, value)
                    range.max = math.max(range.max, value)
                end
            end
        end
    end
    if #pools.bodies == 0 then return nil, "the game's weapon list is empty" end

    local deniedNames = {}
    for _, name in pairs(config.extraDeniedProjectiles) do deniedNames[name] = true end
    for _, projectileAsset in ipairs(FindAllOf("CrabProjectileDA") or {}) do
        if isValidObject(projectileAsset) then
            local key = projectileAsset:GetFullName()
            local isInPool = config.projectilePool == "all" or playerProjectileKeys[key]
            if isInPool and not key:find("Default__", 1, true) and isUsableProjectile(projectileAsset, deniedNames) then
                pools.projectiles[#pools.projectiles + 1] = describeProjectile(projectileAsset)
            end
        end
    end
    if #pools.projectiles == 0 then return nil, "no usable projectiles found" end
    pools.baseline = roll.computeBaseline(pools.stockWeapons)
    if pools.baseline == nil then return nil, "no stock weapon could be modelled for the power baseline" end
    logBaselineOnce(pools.baseline)
    return pools, nil
end

------------------------------------------------------------------------------
-- Building and equipping a forged weapon
------------------------------------------------------------------------------

-- Two projectiles share a short name, so they are looked up by full name.
local function findProjectileByKey(key)
    for _, projectileAsset in ipairs(FindAllOf("CrabProjectileDA") or {}) do
        if isValidObject(projectileAsset) and projectileAsset:GetFullName() == key then return projectileAsset end
    end
    return nil
end

-- Returns the weapon mod asset a weapon asset grants on equip (StartingWeaponMod.WeaponModDA),
-- or nil when it grants none.
local function getStartingWeaponModAsset(weaponAsset)
    if not isValidObject(weaponAsset) then return nil end
    local startingMod = weaponAsset.StartingWeaponMod
    if startingMod == nil then return nil end
    local modAsset = startingMod.WeaponModDA
    return isValidObject(modAsset) and modAsset or nil
end

local function isForgedWeaponAsset(weaponAsset)
    return getShortNameOrEmpty(weaponAsset):sub(1, #clonePrefix) == clonePrefix
end

-- ServerSetWeaponDA grants the weapon's StartingWeaponMod (with a "Weapon Mod" popup),
-- so a copy of the Minigun, Flamethrower, Arcane Wand, Ice Staff, Lightning Scepter or
-- Poison Cannon added that mod again on every forge and the mods piled up. The copy
-- grants none. Only ever done on a forged copy: a stock asset must never change.
local function clearStartingWeaponMod(weaponAsset)
    if not isForgedWeaponAsset(weaponAsset) or getStartingWeaponModAsset(weaponAsset) == nil then return end
    weaponAsset.StartingWeaponMod.WeaponModDA = nil
end

-- A pedestal pickup in the game removes the old weapon's starting mod before the new
-- weapon arrives; this does the same before a forged weapon is equipped. It removes the
-- whole entry of that mod type, as the game does.
local function removeHeldStartingWeaponMod(playerState)
    local modAsset = getStartingWeaponModAsset(playerState.WeaponDA)
    if modAsset == nil then return end
    local modType = modAsset.WeaponModType
    if modType == nil then return end
    playerState:ServerRemoveWeaponMod(modType)
    logMessage("DEBUG", "Removed the held weapon's starting mod (type " .. tostring(modType) .. ")")
end

-- Builds the weapon a recipe describes as a copy of its body. Returns it, or nil and a reason.
local function buildWeaponFromRecipe(recipe)
    local bodyAsset = findStockWeapon(recipe.bodyName)
    if bodyAsset == nil then return nil, "body weapon not found: " .. recipe.bodyName end
    local projectileAsset = findProjectileByKey(recipe.projectileKey)
    if projectileAsset == nil then return nil, "projectile not found: " .. recipe.projectileName end

    local weaponAsset = StaticConstructObject(bodyAsset:GetClass(), bodyAsset:GetOuter(),
        FName(recipe.cloneName), 0, 0, false, false, bodyAsset)
    if not isValidObject(weaponAsset) then return nil, "the game refused to construct the weapon" end

    weaponAsset.Name = recipe.displayName
    weaponAsset.Description = recipe.description
    weaponAsset.ProjectileDA = projectileAsset
    weaponAsset.FormationType = recipe.formationType
    weaponAsset.FireMode = recipe.fireMode
    for statName, statValue in pairs(recipe.stats) do
        weaponAsset[statName] = statValue
    end
    -- A failure here means a mod too many, not a broken weapon, so the forge goes on.
    local isCleared, clearProblem = pcall(clearStartingWeaponMod, weaponAsset)
    if not isCleared then
        logRateLimited("clearStartingWeaponMod", "WARN", "Starting weapon mod not cleared on the copy: " .. tostring(clearProblem))
    end
    return weaponAsset, nil
end

-- The game may garbage collect a forged weapon that nothing holds, so it is rebuilt when missing.
local function getOrBuildWeapon(recipe)
    local existingAsset = findWeaponAsset(recipe.cloneName)
    if existingAsset then return existingAsset, nil end
    return buildWeaponFromRecipe(recipe)
end

-- The game refreshes the weapon name and refills the clip about 0.3 seconds after an
-- equip. This writes both texts straight away so they change together with the model.
-- The ammo shown is the base clip size; the game replaces it with the real value.
local function showWeaponOnHud(weaponAsset)
    local gameplayUI = FindFirstOf("CrabGameplayUI")
    if not isValidObject(gameplayUI) then return end
    if isValidObject(gameplayUI.WeaponNameText) then
        gameplayUI.WeaponNameText:SetText(FText(weaponAsset.Name:ToString()))
    end
    if isValidObject(gameplayUI.CurrentAmmoText) and not weaponAsset.bInfiniteClipSize then
        gameplayUI.CurrentAmmoText:SetText(FText(tostring(weaponAsset.BaseClipSize)))
    end
end

-- Puts a weapon asset in the player's hands (recipe confirmed in CustomWeapons).
-- Equipping a stock weapon (the restore path) grants its starting mod again, which is
-- the game's normal behaviour for holding that weapon, so that is left alone.
local function equipWeaponAsset(playerState, playerCharacter, weaponAsset)
    if isForgedWeaponAsset(weaponAsset) then
        -- As with the copy's own mod: a failure leaves a mod too many, so the equip goes on.
        local isRemoved, removeProblem = pcall(removeHeldStartingWeaponMod, playerState)
        if not isRemoved then
            logRateLimited("removeHeldStartingWeaponMod", "WARN", "Held weapon's starting mod not removed: " .. tostring(removeProblem))
        end
    end
    playerState:ServerSetWeaponDA(weaponAsset)
    -- The host gets no replication callback of its own.
    playerState:OnRep_WeaponDA()
    playerCharacter.Weapons:ForEach(function(_, element)
        local heldWeapon = element:get()
        if isValidObject(heldWeapon) then
            heldWeapon.WeaponInfo.WeaponDA = weaponAsset
            heldWeapon.WeaponDA = weaponAsset
            heldWeapon:OnRep_WeaponInfo()
        end
    end)
    playerState:OnRep_Inventory()
    local shownImmediately, problem = pcall(showWeaponOnHud, weaponAsset)
    if not shownImmediately then logRateLimited("showWeaponOnHud", "WARN", "HUD text not updated early: " .. tostring(problem)) end
end

-- A forged weapon is gone after a restart, so the save must never point at one.
local function pointSavedWeaponAtStock()
    local gameInstance = FindFirstOf("CrabGI")
    if not isValidObject(gameInstance) or not isValidObject(gameInstance.SG) then return end
    local bodyName = getBodyNameFromCloneName(getShortNameOrEmpty(gameInstance.SG.WeaponDA))
    if bodyName == nil then return end
    local bodyAsset = findStockWeapon(bodyName)
    if bodyAsset == nil then return end
    gameInstance.SG.WeaponDA = bodyAsset
    logMessage("DEBUG", "Saved loadout weapon set to " .. bodyName)
end

local function describeRecipe(recipe)
    local statNames = {}
    for statName in pairs(recipe.stats) do statNames[#statNames + 1] = statName end
    table.sort(statNames)
    local parts = {}
    for _, statName in ipairs(statNames) do
        parts[#parts + 1] = string.format("%s=%.3g", statName, recipe.stats[statName])
    end
    local model = recipe.model
    return string.format("body=%s projectile=%s formation=%d (x%d) fireMode=%d burstDps=%.0f sustainedDps=%.0f "
        .. "power=x%.2f (target x%.2f, %s) attempts=%d %s",
        recipe.bodyName, recipe.projectileName, recipe.formationType, model.projectileCount, recipe.fireMode,
        model.burstDps, model.sustainedDps, model.power, model.targetPower, recipe.tier, model.attempts,
        table.concat(parts, " "))
end

------------------------------------------------------------------------------
-- The anvil
------------------------------------------------------------------------------

local promptTitle = "WEAPON ANVIL"
local promptMessage = "FORGE A RANDOM WEAPON"
-- An anvil this close (world units) to the configured spot is the mod's own.
local anvilMatchDistance = 5
-- A failed spawn is retried every 5 seconds, so a missing class cannot trip the circuit breaker.
local nextAnvilSpawnAttemptTime = 0

local function getDistance(a, b)
    return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2)
end

-- Returns the anvils standing on the configured spot. Found by position on every call,
-- so an anvil from before a mod reload is adopted and never doubled.
local function findModAnvils()
    local modAnvils = {}
    for _, anvil in ipairs(FindAllOf("CrabAnvil") or {}) do
        if isValidObject(anvil) and getDistance(anvil:K2_GetActorLocation(), config.anvilLocation) <= anvilMatchDistance then
            modAnvils[#modAnvils + 1] = anvil
        end
    end
    return modAnvils
end

local function spawnAnvil(playerCharacter)
    if os.time() < nextAnvilSpawnAttemptTime then return end
    local anvilClass = StaticFindObject(anvilClassPath)
    if not isValidObject(anvilClass) then
        nextAnvilSpawnAttemptTime = os.time() + 5
        logRateLimited("anvilClass", "WARN", "Anvil class not loaded yet, will retry")
        return
    end
    local location = config.anvilLocation
    local anvil = playerCharacter:GetWorld():SpawnActor(anvilClass,
        { X = location.X, Y = location.Y, Z = location.Z }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not isValidObject(anvil) then
        nextAnvilSpawnAttemptTime = os.time() + 5
        logRateLimited("anvilSpawn", "WARN", "The game refused to spawn the anvil, will retry")
        return
    end
    -- Before the game's next network update, so guests never receive this anvil: their
    -- copy would keep the game's own prompt ("Pickup Name / You can't enhance anything in
    -- your inventory!"), which only the host's game can turn off, and they cannot forge.
    local isLocalOnly = pcall(function() anvil:SetReplicates(false) end)
    logMessage("INFO", "Anvil placed in the lobby" .. (isLocalOnly and "" or " (guests will see it too, with the game's prompt)"))
end

-- An anvil that is still sent to guests (placed by an earlier version of the mod).
local function isSentToGuests(anvil)
    local ok, isReplicated = pcall(function() return anvil.bReplicates end)
    return ok and isReplicated == true
end

-- The game's own prompt on this anvil only ever says "You can't enhance anything", and
-- it rewrites the text every frame. With the interaction sphere off it never shows.
local function turnOffGamePrompt(anvil)
    local collision = anvil.InteractableCollision
    if isValidObject(collision) and collision:GetCollisionEnabled() ~= 0 then -- ECollisionEnabled::NoCollision
        collision:SetCollisionEnabled(0)
    end
end

-- Keeps exactly one anvil while it is wanted, and none otherwise. Returns the anvil or nil.
local function maintainAnvil(playerCharacter, isWanted)
    local modAnvils = findModAnvils()
    for index, anvil in ipairs(modAnvils) do
        if not isWanted or index > 1 then anvil:K2_DestroyActor() end
    end
    -- Destroying it also removes the guests' copy; the next tick places a host-only one.
    if isWanted and #modAnvils > 0 and isSentToGuests(modAnvils[1]) then
        modAnvils[1]:K2_DestroyActor()
        logMessage("INFO", "Anvil replaced by one that only the host has")
        return nil
    end
    if not isWanted then
        -- Logged, so an anvil that goes away is never a mystery.
        if #modAnvils > 0 then
            logMessage("INFO", "Anvil removed: " .. (isInLobby() and "not the host, or guests are not allowed" or "left the lobby"))
        end
        return nil
    end
    if #modAnvils == 0 then
        spawnAnvil(playerCharacter)
        return nil
    end
    turnOffGamePrompt(modAnvils[1])
    return modAnvils[1]
end

-- Cosmetic only, so a failure is not an error.
local function playHammerSlam(anvil)
    pcall(function()
        if isValidObject(anvil.HammerSlamNC) then anvil.HammerSlamNC:Activate(true) end
    end)
end

------------------------------------------------------------------------------
-- Mod logic
------------------------------------------------------------------------------

-- Seconds after the start of a run in which a weapon reset by the game is undone.
local runStartEquipWindowSeconds = 5

-- Slot machine timing lives in reveal.lua (reveal.phases, reveal.equipSeconds and the
-- hold, fade, result and pop seconds), beside the pure function that turns the seconds
-- since the key press into the reveal's step. Each reel is a drum of cards (cards.lua)
-- that rolls downwards reveal.reelTurns[reel] full turns, fast at first and slowing down,
-- and stops with the rolled value in the centre row. The fast loop runs only while
-- something moves; the poll restarts it for the result card's fade.
local spinningMessage = "ROLLING..."
local lockedMessage = "LOCKED"

-- Starts the fast spin loop (defined with the scheduling code below) unless it runs already.
local ensureSpinLoop

-- Card and sound code is cosmetic: a failure is logged (rate limited) and never stops
-- the mod. Returns true when the call worked.
local function runCosmetic(label, callback, ...)
    local ok, problem = pcall(callback, ...)
    if not ok then
        logRateLimited("cards:" .. label, "WARN", string.format("Display failed (%s): %s", label, tostring(problem)))
    end
    return ok
end

------------------------------------------------------------------------------
-- Sounds (cosmetic; which sound when is in sounds.lua)
------------------------------------------------------------------------------

local gameplayStaticsPath = "/Script/Engine.Default__GameplayStatics"
local soundBaseClassPath = "/Script/Engine.SoundBase"
-- Short asset names already logged as not loaded (plain strings), one line each per session.
local reportedMissingSounds = {}

-- Plays the sound asset at soundPath (an object path) once, as a 2D UI sound. Returns
-- true when it was played, or false and "missing" (not loaded or not a sound) or another
-- reason. Every argument of PlaySound2D is passed with its exact type: a wrong type in a
-- game function call can crash the game outside of pcall's reach.
local function playSound(soundPath, volume, pitch)
    if type(soundPath) ~= "string" or not isNumber(volume) or not isNumber(pitch) then return false, "bad arguments" end
    -- StaticFindObject only finds assets the game has loaded; nothing is loaded here.
    local sound = StaticFindObject(soundPath)
    if not isValidObject(sound) or not sound:IsA(soundBaseClassPath) then return false, "missing" end
    local playerController = FindFirstOf("CrabPC")
    if not isValidObject(playerController) then return false, "no player controller" end
    local gameplayStatics = StaticFindObject(gameplayStaticsPath)
    if not isValidObject(gameplayStatics) then return false, "GameplayStatics not found" end
    -- WorldContextObject, Sound, VolumeMultiplier, PitchMultiplier, StartTime,
    -- ConcurrencySettings (none), OwningActor (none), bIsUISound. "+ 0.0" makes floats.
    gameplayStatics:PlaySound2D(playerController, sound, volume + 0.0, pitch + 0.0, 0.0, nil, nil, true)
    return true, nil
end

-- Plays the first loaded candidate of a sound (see sounds.getSound), at its effective
-- loudness times the configured volume (multiplier clamped to 0..sounds.maxMultiplier). A candidate that is not loaded is logged once per session (DEBUG).
local function playFirstAvailableSound(spec)
    if config.soundVolume <= 0 then return end
    for _, candidate in ipairs(spec.candidates) do
        local soundPath = candidate.path
        -- Each cue has its own volume, so the multiplier makes up the difference.
        local volume = sounds.getMultiplier(spec.volume, candidate.cueVolume, config.soundVolume)
        local isPlayed, problem = playSound(soundPath, volume, spec.pitch)
        if isPlayed then return end
        if problem ~= "missing" then
            logRateLimited("sound:" .. tostring(problem), "DEBUG", "Sound skipped: " .. tostring(problem))
            return
        end
        local shortName = sounds.getShortName(soundPath)
        if not reportedMissingSounds[shortName] then
            reportedMissingSounds[shortName] = true
            logMessage("DEBUG", "Sound not loaded, trying the next one: " .. shortName)
        end
    end
end

-- Plays the sounds whose moment came since the last tick of this reveal (each exactly
-- once, see sounds.getDueEvents). Call after the forge, so the equip sound knows whether
-- it worked.
local function playDueSounds(spin, elapsed)
    local previousElapsed = spin.soundElapsed
    -- Marked first, so a failure below is never repeated on the next tick.
    spin.soundElapsed = elapsed
    if not config.sounds or config.soundVolume <= 0 then return end
    for _, event in ipairs(sounds.getDueEvents(previousElapsed, elapsed)) do
        local spec = sounds.getSound(event, spin.recipe.tier, spin.isEquipped)
        if spec then runCosmetic("sound:" .. event.name, playFirstAvailableSound, spec) end
    end
    if config.spinTicks then
        local isTick, lastTickElapsed = sounds.getSpinTick(elapsed, spin.tickElapsed, cards.cardsPerReel)
        spin.tickElapsed = lastTickElapsed
        if isTick then
            local spec = sounds.getSound({ name = "spinTick" })
            if spec then runCosmetic("sound:spinTick", playFirstAvailableSound, spec) end
        end
    end
end

-- Whether the mod may act right now: in the lobby, as the host, with a crab spawned.
-- Returns playerState and playerCharacter when it may.
local function getPlayerIfAllowed()
    if not isInLobby() then return nil, nil end
    local playerState, playerCharacter = getLocalPlayer()
    if playerState == nil or not isAllowedHost(playerCharacter) then return nil, nil end
    return playerState, playerCharacter
end

-- Going from two held weapons to one is untested, so it is refused for now.
local function isHoldingDualWield(playerState)
    local heldAsset = playerState.WeaponDA
    return isValidObject(heldAsset) and heldAsset.bDualWield
end

-- The parts of the weapon in the player's hands, for roll.createRecipe, which never rolls
-- them again: all three for the tracked forged weapon, only the body for any other
-- (a stock weapon, or a forged one from before a mod reload, named after its body).
local function getHeldParts(playerState)
    local heldName = getShortNameOrEmpty(playerState.WeaponDA)
    local recipe = runState.rollRecipe
    if recipe and heldName == recipe.cloneName then
        return { body = recipe.bodyName, projectile = recipe.projectileKey, formation = recipe.formationType }
    end
    if heldName == "" then return {} end
    return { body = getBodyNameFromCloneName(heldName) or heldName }
end

-- Builds and equips the weapon of a recipe. Returns true, or false and a reason.
local function forgeRecipe(recipe)
    local playerState, playerCharacter = getPlayerIfAllowed()
    if playerState == nil then return false, "no longer allowed to forge" end
    if isHoldingDualWield(playerState) then return false, "holding a dual wield weapon" end
    local weaponAsset, buildProblem = buildWeaponFromRecipe(recipe)
    if weaponAsset == nil then return false, buildProblem end
    -- Set before equipping: a failure halfway through the equip must still leave the weapon tracked.
    runState.rollRecipe = recipe
    equipWeaponAsset(playerState, playerCharacter, weaponAsset)
    -- Only an equipped forge counts as recent: a cancelled or failed spin leaves no trace.
    roll.addToHistory(runState.forgeHistory, recipe)
    pointSavedWeaponAtStock()
    local anvil = findModAnvils()[1]
    if anvil then playHammerSlam(anvil) end
    logMessage("OK", string.format("Forged '%s': %s", recipe.displayName, describeRecipe(recipe)))
    return true, nil
end

-- Logs cards that went missing without the mod removing them (see cards.lua): "offScreen"
-- means something else took them out of the viewport, "replaced" that the game had
-- already collected them and reused the address.
local function reportLostCards(where)
    local ok, report = pcall(cards.takeLostReport)
    if ok and report then
        logRateLimited("lostCards", "INFO", string.format("Cards of the reveal were lost (%s) during %s", report, where))
    end
end

local function endSpin(reason)
    runState.spin = nil
    runCosmetic("removeSpinCards", cards.removeSpinCards)
    if reason then logMessage("INFO", "Weapon reveal stopped: " .. reason) end
end

-- First faces of every card of three reels of these kinds, random but plausible.
local function getStartFaces(pools, kinds)
    local reelFaces = {}
    for reelIndex, kind in ipairs(kinds) do
        reelFaces[reelIndex] = {}
        for position = 1, cards.cardsPerReel do
            reelFaces[reelIndex][position] = roll.getRandomFace(pools, kind)
        end
    end
    return reelFaces
end

-- Plain per-reel bookkeeping for one phase: whether it showed as locked, and each card's
-- last row offset (to notice when it wraps).
local function createReelStates(reelCount)
    local reels = {}
    for reelIndex = 1, reelCount do
        reels[reelIndex] = { isLocked = false, rowOffsets = {} }
    end
    return reels
end

-- The recipe's faces by reel kind ("body" ... "pattern").
local function getFacesByKind(recipe)
    local facesByKind = {}
    for _, face in ipairs(recipe.faces) do facesByKind[face.kind] = face end
    return facesByKind
end

-- Rolls every reel of the shown phase to where it should be at this moment. Card 1 of
-- each drum ends in the centre row; a card gets its next face when it wraps from the
-- bottom to the top (out of sight), and card 1 gets the rolled face on its last wrap.
-- The same code serves both phases: only the kinds and faces differ.
local function renderReels(spin, state)
    local phase = reveal.phases[state.phaseIndex]
    local cardCount = cards.cardsPerReel
    local halfCount = cardCount / 2
    for reelIndex, kind in ipairs(phase.kinds) do
        local reel = spin.reels[reelIndex]
        local rolledFace = spin.facesByKind[kind]
        local rolledRows, finalRows, isLocked, secondsSinceLock =
            reveal.getReelMotion(phase, reelIndex, state.phaseElapsed, cardCount)
        if isLocked and not reel.isLocked then
            reel.isLocked = true
            cards.lockReel(reelIndex, 1, rolledFace, lockedMessage)
        end
        local popScale = reveal.getPopScale(secondsSinceLock)
        for position = 1, cardCount do
            local rowOffset = (position - 1 + rolledRows + halfCount) % cardCount - halfCount
            local lastOffset = reel.rowOffsets[position]
            if lastOffset and rowOffset < lastOffset - halfCount then
                local isLastWrap = position == 1 and finalRows - rolledRows < cardCount
                local face = isLastWrap and rolledFace or roll.getRandomFace(spin.pools, kind)
                cards.setReelFace(reelIndex, position, face, "")
            end
            reel.rowOffsets[position] = rowOffset
            cards.placeReelCard(reelIndex, position, rowOffset, position == 1 and popScale or 1, spinningMessage)
        end
    end
end

-- Shows the reels of the current step: new reels when the phase changes, none once both
-- phases are over. A card failure is logged and skipped; it never stops the forge.
local function updateReels(spin, state)
    if state.phaseIndex == nil then
        if not spin.areReelsRemoved then
            spin.areReelsRemoved = true
            runCosmetic("removeReels", cards.removeReels)
        end
        return
    end
    if spin.shownPhaseIndex ~= state.phaseIndex then
        -- Marked first, so a failure below is not retried on every tick.
        spin.shownPhaseIndex = state.phaseIndex
        local kinds = reveal.phases[state.phaseIndex].kinds
        spin.reels = createReelStates(#kinds)
        runCosmetic("showReels", cards.showReels, getStartFaces(spin.pools, kinds), kinds)
    end
    runCosmetic("renderReels", function()
        cards.setReelFade(state.reelFade)
        renderReels(spin, state)
    end)
end

-- Builds and equips the weapon, then shows the result card (or a failure card).
local function forgeAndShowResult(spin, now)
    -- Marked first, so a failure below is not retried on every tick.
    spin.isForged = true
    logMessage("DEBUG", string.format("Reels ran %d frames in %.2f s, longest gap %d ms",
        spin.tickCount, now - spin.startClock, math.floor(spin.longestTickGap * 1000 + 0.5)))
    local isForged, problem = forgeRecipe(spin.recipe)
    spin.isEquipped = isForged
    if isForged then
        runCosmetic("showResult", cards.showResult, spin.recipe.resultFace, "EQUIPPED")
    else
        logMessage("WARN", "Cannot forge a weapon: " .. tostring(problem))
        runCosmetic("showResult", cards.showResult,
            { label = "FORGED WEAPON", title = "Forge failed", detail = "See WeaponAnvil.log" }, "NOTHING EQUIPPED")
    end
end

-- After the equip: the result card pops, waits, fades and goes.
local function updateResultCard(spin, state)
    if state.resultElapsed == nil then return end
    if not spin.isResultPopDone then
        local popScale = reveal.getPopScale(state.resultElapsed)
        spin.isResultPopDone = popScale == 1
        runCosmetic("popResult", cards.popResult, popScale)
    end
    if state.name == "resultFade" then
        runCosmetic("fadeResult", cards.setResultOpacity, state.resultOpacity)
    end
end

-- Whether the reveal needs the fast loop right now: always but while the result card
-- only waits (and never before the weapon is forged).
local function spinNeedsFastTicks(spin, now)
    if spin == nil then return false end
    return not spin.isForged or reveal.needsFastTicks(now - spin.startClock)
end

local function noteTickTiming(spin, now)
    spin.tickCount = spin.tickCount + 1
    spin.longestTickGap = math.max(spin.longestTickGap, now - spin.lastTickClock)
    spin.lastTickClock = now
end

-- Runs about every 30 ms while something moves, and on the poll otherwise. The step of
-- the reveal comes from the elapsed time alone (reveal.getState), so a late tick simply
-- catches up.
local function onSpinTick()
    local spin = runState.spin
    if spin == nil then return end
    if getPlayerIfAllowed() == nil then
        endSpin(spin.isForged and nil or "left the lobby or not allowed to act, nothing equipped")
        return
    end
    local now = os.clock()
    local state = reveal.getState(now - spin.startClock)
    if not spin.isForged then noteTickTiming(spin, now) end
    if state.name == "done" then
        endSpin(nil)
        return
    end
    updateReels(spin, state)
    if state.isEquipDue and not spin.isForged then forgeAndShowResult(spin, now) end
    playDueSounds(spin, now - spin.startClock)
    updateResultCard(spin, state)
    reportLostCards(state.name)
end

-- Runs when the interact key is pressed.
local function forgeAtAnvil()
    -- A reveal in progress is never interrupted; one showing its result is replaced.
    if runState.spin and not runState.spin.isForged then return end
    local playerState, playerCharacter = getPlayerIfAllowed()
    if playerState == nil then return end
    local anvil = findModAnvils()[1]
    if anvil == nil then return end
    if getDistance(playerCharacter:K2_GetActorLocation(), anvil:K2_GetActorLocation()) > config.interactRange then return end
    if isHoldingDualWield(playerState) then
        logMessage("INFO", "Holding a dual wield weapon: pick a single weapon before forging")
        return
    end

    local pools, poolProblem = collectPools()
    if pools == nil then
        logMessage("WARN", "Cannot forge a weapon: " .. poolProblem)
        return
    end
    -- The weapon is decided now; the cards only reveal it.
    local recipe = roll.createRecipe(pools, runState.forgeHistory, getHeldParts(playerState))
    runState.rollCount = runState.rollCount + 1
    recipe.cloneName = string.format("%s%s_%d_%s", clonePrefix, sessionToken, runState.rollCount,
        (recipe.bodyName:gsub("^" .. stockWeaponPrefix, "")))

    runCosmetic("hideHint", cards.hideHint)
    local firstKinds = reveal.phases[1].kinds
    if not runCosmetic("showReels", cards.showReels, getStartFaces(pools, firstKinds), firstKinds) then
        -- No cards: forge straight away, as before the reveal existed.
        runState.spin = nil
        runCosmetic("removeSpinCards", cards.removeSpinCards)
        local isForged, problem = forgeRecipe(recipe)
        if not isForged then logMessage("WARN", "Cannot forge a weapon: " .. tostring(problem)) end
        return
    end
    local now = os.clock()
    runState.spin = {
        recipe = recipe,
        pools = pools,
        facesByKind = getFacesByKind(recipe),
        reels = createReelStates(#firstKinds),
        shownPhaseIndex = 1,
        startClock = now,
        lastTickClock = now,
        tickCount = 0,
        longestTickGap = 0,
        isForged = false,
        -- Whether the forge worked (set at the equip), for the equip sound.
        isEquipped = false,
        -- Seconds since the key press at the last tick that played sounds (nil: none yet).
        soundElapsed = nil,
        -- Seconds since the key press at which the last spin tick played (nil: none yet).
        tickElapsed = nil,
        isResultPopDone = false,
        areReelsRemoved = false,
    }
    ensureSpinLoop()
end

-- Shows the hint card while the player stands at the anvil and no reveal is on screen.
local function updateHintCard(anvil, playerCharacter, isAllowed)
    local isNear = isAllowed and anvil ~= nil and runState.spin == nil
        and getDistance(playerCharacter:K2_GetActorLocation(), anvil:K2_GetActorLocation()) <= config.interactRange
    if isNear then
        runCosmetic("showHint", cards.showHint, promptTitle, promptMessage, config.interactKey)
    else
        runCosmetic("hideHint", cards.hideHint)
    end
    reportLostCards("the hint")
end

-- With allowWithGuests off, a forged weapon is swapped for its stock body when someone
-- joins (it exists only on the host). Returns true when a swap happened.
local function swapForgedWeaponForStock(playerState, playerCharacter, reason)
    if not playerCharacter:HasAuthority() then return false end
    local bodyName = getBodyNameFromCloneName(getShortNameOrEmpty(playerState.WeaponDA))
    local bodyAsset = bodyName and findStockWeapon(bodyName) or nil
    if bodyAsset == nil then return false end
    runState.rollRecipe = nil
    -- This grants the stock body's starting mod again (Minigun and the like), as holding
    -- that weapon normally does; the forged copy had none to remove.
    equipWeaponAsset(playerState, playerCharacter, bodyAsset)
    logMessage("OK", string.format("Forged weapon swapped for %s (%s)", bodyName, reason))
    return true
end

-- Runs when the restore key is pressed: swaps a forged weapon for its stock body.
local function restoreStockWeapon()
    local playerState, playerCharacter = getLocalPlayer()
    if playerState == nil then return end
    if not swapForgedWeaponForStock(playerState, playerCharacter, "restore key") then
        logMessage("INFO", "Not holding a forged weapon, nothing to restore")
    end
end

-- Keeps the forged weapon through the start of a run, and forgets it as soon as the
-- player holds anything else, so the mod never overrides a weapon the player chose.
local function trackForgedWeapon(playerState, playerCharacter, isLobby)
    local recipe = runState.rollRecipe
    if recipe == nil then return end
    local heldName = getShortNameOrEmpty(playerState.WeaponDA)
    if heldName == recipe.cloneName then return end
    -- No weapon assigned yet (just spawned): wait instead of judging.
    if heldName == "" then return end

    if not isLobby and os.time() <= runState.runStartEquipDeadline then
        local heldActorCount = 0
        playerCharacter.Weapons:ForEach(function() heldActorCount = heldActorCount + 1 end)
        -- The weapon actors are not spawned yet: equipping now would set nothing on them.
        if heldActorCount == 0 then return end
        -- The window stays open after this, in case the game resets the weapon a second time.
        local weaponAsset, problem = getOrBuildWeapon(recipe)
        if weaponAsset then
            equipWeaponAsset(playerState, playerCharacter, weaponAsset)
            logMessage("INFO", string.format("The run started with %s, re-equipped '%s'", heldName, recipe.displayName))
            return
        end
        logMessage("WARN", "Could not re-equip the forged weapon: " .. tostring(problem))
    end

    runState.rollRecipe = nil
    runState.runStartEquipDeadline = 0
    logMessage("INFO", string.format("Now holding %s, forged weapon '%s' forgotten", heldName, recipe.displayName))
end

local function onPollTick()
    -- Switched off in ModMenu: take the anvil and every card away once, then do nothing.
    local isEnabled, hasChanged = modToggle.poll()
    if not isEnabled then
        if hasChanged then
            runState.spin = nil
            runCosmetic("removeAll", cards.removeAll)
            for _, anvil in ipairs(findModAnvils()) do
                if isValidObject(anvil) then anvil:K2_DestroyActor() end
            end
        end
        -- A forged weapon may still be held: keep the save pointing at a stock weapon.
        pointSavedWeaponAtStock()
        return
    end
    local playerState, playerCharacter = getLocalPlayer()
    if playerState == nil then
        runCosmetic("hideHint", cards.hideHint)
        return
    end
    local isLobby = isInLobby()
    if runState.wasLobby and not isLobby and runState.rollRecipe then
        runState.runStartEquipDeadline = os.time() + runStartEquipWindowSeconds
    end
    runState.wasLobby = isLobby

    local isAllowed = isAllowedHost(playerCharacter)
    local anvil = maintainAnvil(playerCharacter, isLobby and isAllowed)
    updateHintCard(anvil, playerCharacter, isLobby and isAllowed)
    -- While the result card only waits, the fast loop is off: the poll checks on it and
    -- restarts the loop for its fade (or ends the reveal when the player left the lobby).
    if runState.spin and not runState.isSpinLoopRunning then
        onSpinTick()
        if spinNeedsFastTicks(runState.spin, os.clock()) then ensureSpinLoop() end
    end
    if isAllowed then
        trackForgedWeapon(playerState, playerCharacter, isLobby)
    else
        swapForgedWeaponForStock(playerState, playerCharacter, "another player is in the session")
    end
    pointSavedWeaponAtStock()
end

------------------------------------------------------------------------------
-- Scheduling and circuit breaker
------------------------------------------------------------------------------

local keyPressCooldownSeconds = 0.5

local function handleCallbackError(label, errorMessage)
    runState.consecutiveErrors = runState.consecutiveErrors + 1
    logRateLimited(label .. ":" .. tostring(errorMessage), "ERROR", string.format("%s failed (%d/%d): %s",
        label, runState.consecutiveErrors, config.maxConsecutiveErrors, tostring(errorMessage)))
    if runState.consecutiveErrors >= config.maxConsecutiveErrors then
        runState.isDisabled = true
        runState.spin = nil
        pcall(cards.removeAll)
        logMessage("ERROR", "Too many consecutive errors, mod disabled until restart. Check the errors above.")
    end
end

local function runGuardedOnGameThread(label, callback)
    ExecuteInGameThread(function()
        if runState.isDisabled then return end
        local ok, errorMessage = pcall(callback)
        if ok then
            runState.consecutiveErrors = 0
        else
            handleCallbackError(label, errorMessage)
        end
    end)
end

-- The spin needs faster updates than the poll. This loop runs only while runState.spin
-- is set, and stops itself afterwards; the flag keeps a second one from starting.
local spinTickIntervalMs = 30

ensureSpinLoop = function()
    if runState.isSpinLoopRunning then return end
    runState.isSpinLoopRunning = true
    LoopAsync(spinTickIntervalMs, function()
        if runState.isDisabled or not spinNeedsFastTicks(runState.spin, os.clock()) then
            runState.isSpinLoopRunning = false
            return true
        end
        runGuardedOnGameThread("spinTick", onSpinTick)
        return false
    end)
end

-- One physical press can arrive more than once; accept one per keyPressCooldownSeconds.
local function onKeyPressed(label, callback)
    local now = os.clock()
    if now - (runState.lastKeyPressClock[label] or 0) < keyPressCooldownSeconds then return end
    runState.lastKeyPressClock[label] = now
    runGuardedOnGameThread(label, function()
        -- isEnabled(), not poll(): the poll tick must be the one to see the change, so it
        -- can remove the anvil and cards.
        if modToggle.isMenuOpen() or not modToggle.isEnabled() then return end
        callback()
    end)
end

local logOk, logProblem = pcall(openLogFile)
if not logOk then
    print(string.format("[%s] [WARN] Mod log file unavailable, logging to UE4SS.log only: %s\n", modName, tostring(logProblem)))
end

-- Cards left on screen by an earlier session (before a mod reload) are removed once,
-- even when the mod is set to stay idle.
ExecuteInGameThread(function()
    local ok, result = pcall(cards.removeAll)
    if not ok then
        logMessage("WARN", "Could not clear old cards: " .. tostring(result))
    elseif result > 0 then
        logMessage("INFO", string.format("Removed %d card(s) left by an earlier session", result))
    end
end)

local initOk, initResult, initProblem = pcall(initialize)
if not initOk then
    logMessage("ERROR", "Startup crashed, mod not started: " .. tostring(initResult))
elseif not initResult then
    logMessage("ERROR", "Startup check failed, mod not started: " .. tostring(initProblem))
elseif not config.enabled then
    logMessage("INFO", "enabled is false in config.lua. Mod idle.")
else
    LoopAsync(config.pollIntervalMs, function()
        if runState.isDisabled then return true end
        runGuardedOnGameThread("pollTick", onPollTick)
        return false
    end)
    RegisterKeyBind(Key[config.interactKey], function() onKeyPressed("forgeAtAnvil", forgeAtAnvil) end)
    if config.restoreKey ~= "" then
        RegisterKeyBind(Key[config.restoreKey], function() onKeyPressed("restoreStockWeapon", restoreStockWeapon) end)
    end
    modToggle.announce()
    logMessage("OK", string.format("Loaded v%s (forge key at the anvil: %s)", modVersion, config.interactKey))
end
