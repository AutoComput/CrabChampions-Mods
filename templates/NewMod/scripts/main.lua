-- __MOD_NAME__
-- Crab Champions UE4SS Lua mod.
-- Copyright (C) __YEAR__ AutoComput
-- SPDX-License-Identifier: GPL-3.0-or-later
-- This program is free software: you can redistribute it and/or modify it under
-- the terms of the GNU General Public License, version 3 or (at your option) any
-- later version. It comes WITHOUT ANY WARRANTY. See LICENSE for details.
--
-- TODO: describe what this mod does.
--
-- ModMenu (optional, separate mod) can switch this mod off and on in game; see the
-- mod-toggle block and docs\mod-toggle.md.
--
-- Settings: copy config.example.lua to config.lua in this folder and edit it.
-- config.lua is never included in release zips, so updates keep your settings.
--
-- Log: __MOD_NAME__.log in this mod's folder. The previous session is kept
-- as __MOD_NAME__.previous.log, so a crash session survives a relaunch.
-- Bug reports: run tools\CollectDiagnostics.bat.
local modName = "__MOD_NAME__"
local modVersion = "0.1.0"

------------------------------------------------------------------------------
-- Configuration
------------------------------------------------------------------------------

local defaultConfig = {
    -- false: the mod loads but stays idle.
    enabled = true,
    pollIntervalMs = 1000,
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

    for _, key in ipairs({ "pollIntervalMs", "maxConsecutiveErrors", "errorLogIntervalSeconds" }) do
        if not isPositiveNumber(config[key]) then
            logMessage("WARN", string.format("Setting '%s' must be a positive number, using default %s", key, tostring(defaultConfig[key])))
            config[key] = defaultConfig[key]
        end
    end
end

-- Resolves everything the mod needs from the game. Returns true, or false and a reason.
local function initialize()
    loadConfig()
    -- TODO: resolve enums, default objects and classes here, and return false with
    -- a clear reason if anything is missing, so a game update fails loudly at startup.
    return true
end

------------------------------------------------------------------------------
-- Mod logic
------------------------------------------------------------------------------

local function onPollTick()
    -- Switched off in ModMenu: do nothing (undo anything visible when hasChanged is true).
    if not modToggle.poll() then return end
    -- TODO: the mod's work. Runs on the game thread every pollIntervalMs.
    -- Example: local gameState = FindFirstOf("CrabGS"); if not isValidObject(gameState) then return end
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
    LoopAsync(config.pollIntervalMs, function()
        if runState.isDisabled then return true end
        runGuardedOnGameThread("pollTick", onPollTick)
        return false
    end)
    -- Only a mod that actually runs is offered in ModMenu: config.lua's enabled = false wins.
    modToggle.announce()
    logMessage("OK", "Loaded v" .. modVersion)
end
