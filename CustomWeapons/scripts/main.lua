-- CustomWeapons
-- Crab Champions UE4SS Lua mod.
-- Copyright (C) 2026 AutoComput
-- SPDX-License-Identifier: GPL-3.0-or-later
-- This program is free software: you can redistribute it and/or modify it under
-- the terms of the GNU General Public License, version 3 or (at your option) any
-- later version. It comes WITHOUT ANY WARRANTY. See LICENSE for details.
--
-- Adds new weapons built from existing ones. Each definition in weapons.lua names a
-- template weapon, optionally a different projectile, a display name and stat
-- overrides. A hotkey equips the next custom weapon; another restores the weapon you
-- had before.
--
-- ModMenu (optional, separate mod) can switch this mod off and on in game; while it is
-- off, its keys do nothing. See the mod-toggle block and docs\mod-toggle.md.
--
-- Confirmed live on 2026-12-12 (game build of 2026-11-14, solo host):
--   * StaticConstructObject(class, outer, FName, 0, 0, false, false, template) returns a
--     CrabWeaponDA with every property copied from the template.
--   * CrabPickupDA.Name and Description accept plain Lua strings.
--   * As host, CrabPS:ServerSetWeaponDA only updates CrabPS.WeaponDA. The held CrabWeapon
--     actors (CrabPlayerC.Weapons) keep their old asset until WeaponInfo.WeaponDA and
--     WeaponDA are set on them and OnRep_WeaponInfo() is called.
--   * CrabPS:OnRep_Inventory() makes the weapon rebuild clip size and reload time.
--   * The HUD (CrabGameplayUI.WeaponNameText, CurrentAmmoText) only catches up about
--     0.3 seconds after an equip, when the game also refills the clip.
--   * An equipped clone survives a portal to the next island and keeps weapon mods.
-- Not tested: clients in multiplayer, save and continue with a clone equipped, clones
-- in the loot pool. A clone that nothing references may be garbage collected, so
-- clones are looked up again, and rebuilt if missing, every time one is equipped.
--
-- Settings: copy config.example.lua to config.lua in this folder and edit it.
-- config.lua is never included in release zips, so updates keep your settings.
--
-- Log: CustomWeapons.log in this mod's folder. The previous session is kept
-- as CustomWeapons.previous.log, so a crash session survives a relaunch.
-- Bug reports: run tools\CollectDiagnostics.bat.
local modName = "CustomWeapons"
local modVersion = "0.2.0"

------------------------------------------------------------------------------
-- Configuration
------------------------------------------------------------------------------

local defaultConfig = {
    -- false: the mod loads but stays idle.
    enabled = true,
    -- Key names from UE4SS's Key table (F1..F12, UP_ARROW, PAGE_UP, ...).
    -- Equips the next custom weapon from weapons.lua.
    cycleKey = "ONE",
    -- Puts back the weapon held before the first custom weapon was equipped.
    restoreKey = "THREE",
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
    -- os.clock() of the last accepted key press, to drop repeats from one press.
    lastKeyPressClock = {},
    -- The CrabWeaponDA held before the first custom weapon was equipped.
    originalWeaponAsset = nil,
}

-- Validated entries from weapons.lua, filled by initialize().
local weaponDefinitions = {}

-- Properties of CrabWeaponDA that a definition's stats table may set, with the Lua
-- type each needs. Taken from the object dump of 2026-12-12.
local allowedStatTypes = {
    MinDistanceDamageFalloff = "number", MaxDistanceDamageFalloff = "number", bFireFromRoot = "boolean",
    FormationSpacing = "number", FormationExpansionDampening = "number", ShotsPerBurst = "number",
    TimeBetweenBurstShots = "number", BaseFireRate = "number", WeaponModTriggerRollMultiplier = "number",
    BaseSpread = "number", FiringSpreadIncrement = "number", MaxSpread = "number", SpreadRecovery = "number",
    SlidingSpreadMultiplier = "number", AimingSpreadMultiplier = "number", VerticalRecoil = "number",
    HorizontalRecoil = "number", RecoilInterpSpeed = "number", RecoilRecoveryInterpSpeed = "number",
    SelfKnockbackStrength = "number", BaseClipSize = "number", bInfiniteClipSize = "boolean",
    ReloadDuration = "number", PostFireClearChamberDelay = "number", bDualWield = "boolean",
    AimingFOVMultiplier = "number",
}

local clonePrefix = "DA_Weapon_Custom_"
local keyPressCooldownSeconds = 0.15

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

local function isNonEmptyString(value)
    return type(value) == "string" and value ~= ""
end

-- Returns the last part of an object's full name, such as "DA_Weapon_Sniper".
local function getShortName(object)
    return object:GetFullName():match("([^%.:/]+)$") or ""
end

-- Returns the live object of the class with that short name, or nil.
local function findAssetByShortName(className, shortName)
    for _, object in ipairs(FindAllOf(className) or {}) do
        if isValidObject(object) and getShortName(object) == shortName then
            return object
        end
    end
    return nil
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
            logMessage("WARN", string.format("Setting '%s' must be a %s, using default %s", key, type(defaultValue), tostring(defaultValue)))
        else
            config[key] = value
        end
    end

    for _, key in ipairs({ "maxConsecutiveErrors", "errorLogIntervalSeconds" }) do
        if not isPositiveNumber(config[key]) then
            logMessage("WARN", string.format("Setting '%s' must be a positive number, using default %s", key, tostring(defaultConfig[key])))
            config[key] = defaultConfig[key]
        end
    end

    for _, key in ipairs({ "cycleKey", "restoreKey" }) do
        if Key[config[key]] == nil then
            logMessage("WARN", string.format("Setting '%s' is not a known key name, using default %s", key, defaultConfig[key]))
            config[key] = defaultConfig[key]
        end
    end
end

-- Returns nil when the definition is usable, or the reason it is not.
local function getDefinitionProblem(definition)
    if type(definition) ~= "table" then return "not a table" end
    if not isNonEmptyString(definition.id) or definition.id:find("[^%w_]") then
        return "id must be letters, digits or underscores"
    end
    if not isNonEmptyString(definition.template) then return "template is missing" end
    if definition.name ~= nil and not isNonEmptyString(definition.name) then return "name must be text" end
    if definition.description ~= nil and not isNonEmptyString(definition.description) then return "description must be text" end
    if definition.projectile ~= nil and not isNonEmptyString(definition.projectile) then return "projectile must be text" end
    if definition.stats ~= nil and type(definition.stats) ~= "table" then return "stats must be a table" end
    for statName, statValue in pairs(definition.stats or {}) do
        local expectedType = allowedStatTypes[statName]
        if expectedType == nil then return string.format("unknown stat '%s'", tostring(statName)) end
        if type(statValue) ~= expectedType then return string.format("stat '%s' must be a %s", statName, expectedType) end
    end
    return nil
end

-- Loads weapons.lua and keeps the entries that pass validation.
local function loadWeaponDefinitions()
    local ok, result = pcall(require, "weapons")
    if not ok then return false, "weapons.lua failed to load: " .. tostring(result) end
    if type(result) ~= "table" then return false, "weapons.lua must return a list of weapon definitions" end

    local seenIds = {}
    for index, definition in ipairs(result) do
        local problem = getDefinitionProblem(definition)
        if problem == nil and seenIds[definition.id] then problem = "duplicate id" end
        if problem then
            logMessage("WARN", string.format("Weapon %d in weapons.lua skipped: %s", index, problem))
        else
            seenIds[definition.id] = true
            weaponDefinitions[#weaponDefinitions + 1] = definition
        end
    end
    if #weaponDefinitions == 0 then return false, "weapons.lua has no usable weapon definitions" end
    return true
end

-- Resolves everything the mod needs. Returns true, or false and a reason.
local function initialize()
    loadConfig()
    return loadWeaponDefinitions()
end

------------------------------------------------------------------------------
-- Mod logic
------------------------------------------------------------------------------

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

-- Builds the weapon asset for a definition from its template. Returns it, or nil and a reason.
local function createWeaponAsset(definition)
    local templateAsset = findAssetByShortName("CrabWeaponDA", definition.template)
    if templateAsset == nil then return nil, "template weapon not found: " .. definition.template end

    local projectileAsset = nil
    if definition.projectile then
        projectileAsset = findAssetByShortName("CrabProjectileDA", definition.projectile)
        if projectileAsset == nil then return nil, "projectile not found: " .. definition.projectile end
    end

    local weaponAsset = StaticConstructObject(templateAsset:GetClass(), templateAsset:GetOuter(),
        FName(clonePrefix .. definition.id), 0, 0, false, false, templateAsset)
    if not isValidObject(weaponAsset) then return nil, "the game refused to construct the weapon" end

    if definition.name then weaponAsset.Name = definition.name end
    if definition.description then weaponAsset.Description = definition.description end
    if projectileAsset then weaponAsset.ProjectileDA = projectileAsset end
    for statName, statValue in pairs(definition.stats or {}) do
        weaponAsset[statName] = statValue
    end
    return weaponAsset, nil
end

-- Returns the existing weapon asset for a definition, or builds it.
local function getOrCreateWeaponAsset(definition)
    local existingAsset = findAssetByShortName("CrabWeaponDA", clonePrefix .. definition.id)
    if existingAsset then return existingAsset, nil end
    local weaponAsset, problem = createWeaponAsset(definition)
    if weaponAsset then logMessage("INFO", string.format("Built weapon '%s' from %s", definition.id, definition.template)) end
    return weaponAsset, problem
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

-- Puts a weapon asset in the player's hands. See the header for why each step is needed.
local function equipWeaponAsset(playerState, playerCharacter, weaponAsset)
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

local function equipNextCustomWeapon()
    local playerState, playerCharacter, problem = getLocalPlayer()
    if problem then
        logMessage("WARN", "Cannot equip a custom weapon: " .. problem)
        return
    end

    -- Continue from the weapon actually held, so a mod reload or a manual change does not repeat one.
    local currentAsset = playerState.WeaponDA
    local currentName = isValidObject(currentAsset) and getShortName(currentAsset) or ""
    local heldIndex = 0
    for index, heldDefinition in ipairs(weaponDefinitions) do
        if currentName == clonePrefix .. heldDefinition.id then heldIndex = index end
    end

    local nextIndex = heldIndex % #weaponDefinitions + 1
    local definition = weaponDefinitions[nextIndex]
    local weaponAsset, buildProblem = getOrCreateWeaponAsset(definition)
    if weaponAsset == nil then
        logMessage("WARN", string.format("Cannot equip '%s': %s", definition.id, buildProblem))
        return
    end

    if currentName ~= "" and currentName:sub(1, #clonePrefix) ~= clonePrefix then
        runState.originalWeaponAsset = currentAsset
    end

    equipWeaponAsset(playerState, playerCharacter, weaponAsset)
    logMessage("OK", string.format("Equipped '%s' (%d of %d)", definition.id, nextIndex, #weaponDefinitions))
end

local function restoreOriginalWeapon()
    local playerState, playerCharacter, problem = getLocalPlayer()
    if problem then
        logMessage("WARN", "Cannot restore the weapon: " .. problem)
        return
    end
    local restoreAsset = runState.originalWeaponAsset
    if not isValidObject(restoreAsset) then
        -- The original is forgotten after a mod reload: fall back to the weapon the held one was built from.
        local currentAsset = playerState.WeaponDA
        local currentName = isValidObject(currentAsset) and getShortName(currentAsset) or ""
        for _, definition in ipairs(weaponDefinitions) do
            if currentName == clonePrefix .. definition.id then
                restoreAsset = findAssetByShortName("CrabWeaponDA", definition.template)
            end
        end
    end
    if not isValidObject(restoreAsset) then
        logMessage("INFO", "No original weapon to restore")
        return
    end
    equipWeaponAsset(playerState, playerCharacter, restoreAsset)
    logMessage("OK", "Restored " .. getShortName(restoreAsset))
end

------------------------------------------------------------------------------
-- Scheduling and circuit breaker
------------------------------------------------------------------------------

local function handleCallbackError(label, errorMessage)
    runState.consecutiveErrors = runState.consecutiveErrors + 1
    logRateLimited(label .. ":" .. tostring(errorMessage), "ERROR", string.format("%s failed (%d/%d): %s",
        label, runState.consecutiveErrors, config.maxConsecutiveErrors, tostring(errorMessage)))
    if runState.consecutiveErrors >= config.maxConsecutiveErrors then
        runState.isDisabled = true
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

local logOk, logProblem = pcall(openLogFile)
if not logOk then
    print(string.format("[%s] [WARN] Mod log file unavailable, logging to UE4SS.log only: %s\n", modName, tostring(logProblem)))
end

local initOk, initResult, initProblem = pcall(initialize)
if not initOk then
    logMessage("ERROR", "Startup crashed, mod not started: " .. tostring(initResult))
elseif not initResult then
    logMessage("ERROR", "Startup check failed, mod not started: " .. tostring(initProblem))
elseif not config.enabled then
    logMessage("INFO", "enabled is false in config.lua. Mod idle.")
else
    -- One physical press can arrive more than once; accept one per keyPressCooldownSeconds.
    local function onKeyPressed(label, callback)
        local now = os.clock()
        if now - (runState.lastKeyPressClock[label] or 0) < keyPressCooldownSeconds then return end
        runState.lastKeyPressClock[label] = now
        runGuardedOnGameThread(label, function()
            -- ModMenu: its number keys win while its list is open, and a mod switched off
            -- there ignores its keys. A held custom weapon is left in the player's hands.
            if modToggle.isMenuOpen() or not modToggle.poll() then return end
            callback()
        end)
    end
    RegisterKeyBind(Key[config.cycleKey], function()
        onKeyPressed("equipNextCustomWeapon", equipNextCustomWeapon)
    end)
    RegisterKeyBind(Key[config.restoreKey], function()
        onKeyPressed("restoreOriginalWeapon", restoreOriginalWeapon)
    end)
    -- Only a mod that actually runs is offered in ModMenu: config.lua's enabled = false wins.
    modToggle.announce()
    logMessage("OK", string.format("Loaded v%s with %d custom weapons (%s: next weapon, %s: restore)",
        modVersion, #weaponDefinitions, config.cycleKey, config.restoreKey))
end
