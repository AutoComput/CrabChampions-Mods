-- ModMenu
-- Crab Champions UE4SS Lua mod.
-- Copyright (C) 2026 AutoComput
-- SPDX-License-Identifier: GPL-3.0-or-later
-- This program is free software: you can redistribute it and/or modify it under
-- the terms of the GNU General Public License, version 3 or (at your option) any
-- later version. It comes WITHOUT ANY WARRANTY. See LICENSE for details.
--
-- Switches AutoComput's other mods off and on in game. The menu key (F8) shows a card
-- listing the mods that support it, numbered, with ON or OFF; while it is open the
-- number keys 1-9 switch the matching mod. The menu key again, or a few seconds
-- without a key, closes it. Choices are saved in ModMenu.state in this folder and
-- applied again at the next start.
--
-- How it talks to the other mods: UE4SS shared variables (ModRef:SetSharedVariable /
-- GetSharedVariable, documented for UE4SS 3.0.1; values may only be nil, string,
-- number, boolean, UObject or lightuserdata, so the registry is one comma-separated
-- string). The protocol, and the block each mod carries, are in docs\mod-toggle.md:
--   ModToggle.Registry           string  ",ModA,ModB,"  each mod adds itself at load
--   ModToggle.Version.<Mod>      string  that mod's version
--   ModToggle.Enabled.<Mod>      boolean written only by ModMenu; missing = enabled
--   ModToggle.MenuOpenUntil      number  os.time() until which the menu owns keys 1-9
-- Shared variables survive a UE4SS mod reload (per the docs), so the flags stay set.
--
-- The card is the game's pickup card widget (UI_Interact_C), as in WeaponAnvil.
-- It carries a marker text in
-- its hidden LootPoolText and is found again by that marker whenever it is needed;
-- no widget is kept between ticks. Marked cards left by an earlier session are removed
-- at load.
--
-- Not yet confirmed live: everything about the shared variables in this game, a
-- multi-line description on the card, and two mods binding the same number key.
--
-- Settings: copy config.example.lua to config.lua in this folder and edit it.
-- config.lua is never included in release zips, so updates keep your settings.
--
-- Log: ModMenu.log in this mod's folder. The previous session is kept
-- as ModMenu.previous.log, so a crash session survives a relaunch.
-- Bug reports: run tools\CollectDiagnostics.bat.
local modName = "ModMenu"
local modVersion = "0.1.0"

local toggles = require("toggles")

------------------------------------------------------------------------------
-- Configuration
------------------------------------------------------------------------------

local defaultConfig = {
    -- false: the mod loads but stays idle, and saved choices are not applied (every mod runs).
    enabled = true,
    -- Key name from UE4SS's Key table (F1..F12, INS, HOME, ...). Opens and closes the menu.
    menuKey = "F8",
    -- Keys to hold with menuKey: any of "CONTROL", "ALT", "SHIFT". {} = none.
    menuModifierKeys = {},
    -- true: the numpad's 1-9 switch mods instead of the number row.
    useNumpadKeys = false,
    -- The menu closes by itself this many seconds after the last key press.
    menuTimeoutSeconds = 10,
    pollIntervalMs = 500,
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
    -- Plain data only. The card itself is looked up again by its marker each time.
    isMenuOpen = false,
    menuClosesAt = 0,
    -- The saved switches, { [modName] = boolean }, mirrored to ModMenu.state.
    savedState = {},
}

-- Shared variable names; docs\mod-toggle.md is the reference for all of them.
local sharedNames = {
    registry = "ModToggle.Registry",
    versionPrefix = "ModToggle.Version.",
    enabledPrefix = "ModToggle.Enabled.",
    menuOpenUntil = "ModToggle.MenuOpenUntil",
}

local stateFileName = "ModMenu.state"
local keyPressCooldownSeconds = 0.25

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

-- Resets a key setting to its default when it names no key UE4SS knows.
local function validateKeySettings()
    if Key[config.menuKey] == nil then
        logMessage("WARN", string.format("Setting 'menuKey' is not a known key name, using default %s", defaultConfig.menuKey))
        config.menuKey = defaultConfig.menuKey
    end
    for _, modifierName in ipairs(config.menuModifierKeys) do
        if type(modifierName) ~= "string" or ModifierKey[modifierName] == nil then
            logMessage("WARN", "Setting 'menuModifierKeys' may only hold CONTROL, ALT and SHIFT, using none")
            config.menuModifierKeys = {}
            break
        end
    end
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

    for _, key in ipairs({ "menuTimeoutSeconds", "pollIntervalMs", "maxConsecutiveErrors", "errorLogIntervalSeconds" }) do
        if not isPositiveNumber(config[key]) then
            logMessage("WARN", string.format("Setting '%s' must be a positive number, using default %s", key, tostring(defaultConfig[key])))
            config[key] = defaultConfig[key]
        end
    end
    if logLevels[config.minLogLevel] == nil then
        logMessage("WARN", "Setting 'minLogLevel' must be DEBUG, INFO, WARN or ERROR, using INFO")
        config.minLogLevel = "INFO"
    end
    validateKeySettings()
end

-- ModMenu needs nothing from the game at startup: the card class is looked up when
-- the menu opens, since it may not be loaded yet this early.
local function initialize()
    loadConfig()
    return true
end

------------------------------------------------------------------------------
-- Shared variables (the protocol in docs\mod-toggle.md)
------------------------------------------------------------------------------

local function getShared(name)
    if ModRef == nil then return nil end
    local ok, value = pcall(ModRef.GetSharedVariable, ModRef, name)
    if ok then return value end
    logRateLimited("getShared", "WARN", "Reading a shared variable failed: " .. tostring(value))
    return nil
end

local function setShared(name, value)
    if ModRef == nil then
        logRateLimited("noModRef", "WARN", "UE4SS gave this mod no ModRef, so it cannot switch other mods")
        return false
    end
    local ok, problem = pcall(ModRef.SetSharedVariable, ModRef, name, value)
    if not ok then logRateLimited("setShared", "WARN", "Writing a shared variable failed: " .. tostring(problem)) end
    return ok
end

-- A mod is on unless ModMenu set its flag to false (the same rule the mods apply).
local function isModEnabled(name)
    return getShared(sharedNames.enabledPrefix .. name) ~= false
end

local function getModVersion(name)
    return getShared(sharedNames.versionPrefix .. name)
end

-- The menu rows from what the running mods announced, read fresh every time.
local function buildCurrentRows()
    local names = toggles.parseRegistry(getShared(sharedNames.registry))
    return toggles.buildRows(names, getModVersion, isModEnabled)
end

-- Tells the other mods that keys 1-9 belong to the menu until this time (0 = closed).
local function publishMenuDeadline(openUntil)
    setShared(sharedNames.menuOpenUntil, openUntil)
end

------------------------------------------------------------------------------
-- Saved switches (ModMenu.state in this mod's folder)
------------------------------------------------------------------------------
-- io errors are never logged as given: their text contains the file path, and with it
-- the Windows username.

local function getStatePath()
    local modDirectory = getModDirectory()
    return modDirectory and (modDirectory .. "/" .. stateFileName) or nil
end

-- Returns the saved switches, or {} on the first run.
local function loadSavedState()
    local path = getStatePath()
    if path == nil then
        logMessage("WARN", "Could not determine the mod folder: switches will not be saved")
        return {}
    end
    local handle = io.open(path, "r")
    if handle == nil then return {} end
    local readOk, text = pcall(function() return handle:read("a") end)
    handle:close()
    if not readOk then
        logMessage("WARN", stateFileName .. " could not be read, starting with every mod on")
        return {}
    end
    local state, skippedCount = toggles.parseState(text)
    if skippedCount > 0 then
        logMessage("WARN", string.format("%s: %d line(s) not understood and ignored", stateFileName, skippedCount))
    end
    return state
end

local function saveState()
    local path = getStatePath()
    if path == nil then return end
    local handle = io.open(path, "w")
    if handle == nil then
        logRateLimited("saveState", "WARN", "Could not write " .. stateFileName .. ": the switch holds until the game closes")
        return
    end
    local writeOk = pcall(function() handle:write(toggles.serializeState(runState.savedState)) end)
    handle:close()
    if not writeOk then logRateLimited("saveState", "WARN", "Could not write " .. stateFileName) end
end

-- Sets every saved flag, also for mods that have not loaded yet: they read it on their
-- first poll. A mod saved as on gets true, which reads the same as a missing flag.
local function applySavedState()
    local offNames = {}
    for name, isEnabled in pairs(runState.savedState) do
        setShared(sharedNames.enabledPrefix .. name, isEnabled)
        if not isEnabled then offNames[#offNames + 1] = name end
    end
    table.sort(offNames)
    if #offNames > 0 then
        logMessage("INFO", "Saved as switched off: " .. table.concat(offNames, ", "))
    end
end

------------------------------------------------------------------------------
-- The menu card
------------------------------------------------------------------------------

local cardWidgetClassPath = "/Game/UI/Interact/UI_Interact.UI_Interact_C"
local widgetLibraryPath = "/Script/UMG.Default__WidgetBlueprintLibrary"
local layoutLibraryPath = "/Script/UMG.Default__WidgetLayoutLibrary"
-- Written into the card's hidden LootPoolText: the game's own cards say "TYPE" there,
-- so only cards with this text are ever touched.
local cardMarkerText = "ModMenu card"
-- Above WeaponAnvil's cards (50), so the menu stays readable over its reveal.
local cardZOrder = 60
-- The card's top edge, as a share of the viewport height: clear of the HUD row.
local cardTopShare = 0.12
-- ESlateVisibility
local collapsed, hidden = 1, 2

local function setText(textBlock, text)
    if isValidObject(textBlock) and textBlock:GetText():ToString() ~= text then
        textBlock:SetText(FText(text))
    end
end

local function setVisibility(widget, visibility)
    if isValidObject(widget) and widget:GetVisibility() ~= visibility then widget:SetVisibility(visibility) end
end

local function isMenuCard(widget)
    if not isValidObject(widget) then return false end
    local marker = widget.LootPoolText
    return isValidObject(marker) and marker:GetText():ToString() == cardMarkerText
end

-- Returns this mod's cards on screen, including any an earlier session left behind.
local function findMenuCards()
    local menuCards = {}
    for _, widget in ipairs(FindAllOf("UI_Interact_C") or {}) do
        if isMenuCard(widget) and widget:IsInViewport() then menuCards[#menuCards + 1] = widget end
    end
    return menuCards
end

local function removeMenuCards()
    local menuCards = findMenuCards()
    for _, widget in ipairs(menuCards) do widget:RemoveFromParent() end
    return #menuCards
end

-- Viewport size in slate units, or 1920 x 1080 when it cannot be read.
local function getViewportSize(playerController)
    local layoutLibrary = StaticFindObject(layoutLibraryPath)
    if not isValidObject(layoutLibrary) then return 1920, 1080 end
    local size = layoutLibrary:GetViewportSize(playerController)
    local scale = layoutLibrary:GetViewportScale(playerController)
    if not (size and size.X > 0 and size.Y > 0) then return 1920, 1080 end
    if not isPositiveNumber(scale) then scale = 1 end
    return size.X / scale, size.Y / scale
end

-- Creates the marked card, top-centre. Returns it, or nil and a reason.
local function createMenuCard()
    local playerController = FindFirstOf("CrabPC")
    if not isValidObject(playerController) then return nil, "no player yet" end
    local widgetLibrary = StaticFindObject(widgetLibraryPath)
    local widgetClass = StaticFindObject(cardWidgetClassPath)
    if not isValidObject(widgetLibrary) or not isValidObject(widgetClass) then return nil, "the card widget is not loaded yet" end
    local card = widgetLibrary:Create(playerController, widgetClass, playerController)
    if not isValidObject(card) then return nil, "the game refused to create the card" end
    -- Marked first, so the card can always be found and removed again.
    card.LootPoolText:SetText(FText(cardMarkerText))
    setVisibility(card.LootPoolText, hidden)
    for _, name in ipairs({ "CostHorizontalBox", "SalvageHorizontalBox", "IconImage", "InteractKeyText", "InteractControllerIcon" }) do
        setVisibility(card[name], collapsed)
    end
    local width, height = getViewportSize(playerController)
    card:AddToViewport(cardZOrder)
    -- Anchored at its top edge, so more rows make it grow downwards only.
    card:SetAlignmentInViewport({ X = 0.5, Y = 0 })
    card:SetPositionInViewport({ X = width / 2, Y = height * cardTopShare }, false)
    return card, nil
end

local function getMenuKeyLabel()
    local parts = {}
    for _, modifierName in ipairs(config.menuModifierKeys) do parts[#parts + 1] = modifierName end
    parts[#parts + 1] = config.menuKey
    return table.concat(parts, "+")
end

local function writeMenuTexts(card)
    local rows, hiddenCount = buildCurrentRows()
    setText(card.TypeText, "MOD MENU")
    setText(card.NameText, "Switch mods on and off")
    setText(card.DescriptionText, toggles.formatRows(rows, hiddenCount))
    setText(card.InteractMessageText, toggles.formatHint(#rows, getMenuKeyLabel()))
end

------------------------------------------------------------------------------
-- Menu actions (game thread)
------------------------------------------------------------------------------

local function extendMenuDeadline()
    runState.menuClosesAt = os.time() + config.menuTimeoutSeconds
    publishMenuDeadline(runState.menuClosesAt)
end

local function closeMenu()
    runState.isMenuOpen = false
    publishMenuDeadline(0)
    removeMenuCards()
end

local function openMenu()
    removeMenuCards()
    local card, problem = createMenuCard()
    if card == nil then
        logMessage("INFO", "Menu not shown: " .. problem)
        return
    end
    writeMenuTexts(card)
    runState.isMenuOpen = true
    extendMenuDeadline()
end

local function toggleMenu()
    if runState.isMenuOpen then closeMenu() else openMenu() end
end

-- Flips the mod on row rowIndex, saves the choice and redraws the card.
local function switchModAt(rowIndex)
    if not runState.isMenuOpen then return end
    local row = buildCurrentRows()[rowIndex]
    if row == nil then return end
    local isEnabled = not row.isEnabled
    if not setShared(sharedNames.enabledPrefix .. row.name, isEnabled) then return end
    runState.savedState[row.name] = isEnabled
    saveState()
    logMessage("INFO", string.format("%s switched %s", row.name, isEnabled and "on" or "off"))
    extendMenuDeadline()
    local card = findMenuCards()[1]
    if card then writeMenuTexts(card) end
end

-- While the menu is open: closes it on timeout, notices when the game removed the card
-- (a level change), and redraws it so a mod that loads late still shows up.
local function onPollTick()
    if not runState.isMenuOpen then return end
    if os.time() >= runState.menuClosesAt then
        closeMenu()
        return
    end
    local menuCards = findMenuCards()
    if #menuCards == 0 then
        runState.isMenuOpen = false
        publishMenuDeadline(0)
        return
    end
    for index = 2, #menuCards do menuCards[index]:RemoveFromParent() end
    writeMenuTexts(menuCards[1])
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
        -- Leave nothing behind: no card on screen, and the number keys back to the other mods.
        runState.isMenuOpen = false
        publishMenuDeadline(0)
        pcall(removeMenuCards)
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

-- One physical press can arrive more than once; accept one per keyPressCooldownSeconds.
local function onKeyPressed(label, callback)
    if runState.isDisabled then return end
    local now = os.clock()
    local lastPress = runState.lastKeyPressClock[label]
    if lastPress and now - lastPress < keyPressCooldownSeconds then return end
    runState.lastKeyPressClock[label] = now
    runGuardedOnGameThread(label, callback)
end

local digitKeyNames = { "ONE", "TWO", "THREE", "FOUR", "FIVE", "SIX", "SEVEN", "EIGHT", "NINE" }

-- RegisterKeyBind cannot be undone, so the number keys stay bound and do nothing
-- while the menu is closed (checked before anything is queued for the game thread).
local function registerKeys()
    local function onMenuKey() onKeyPressed("toggleMenu", toggleMenu) end
    local modifiers = {}
    for _, modifierName in ipairs(config.menuModifierKeys) do modifiers[#modifiers + 1] = ModifierKey[modifierName] end
    if #modifiers > 0 then
        RegisterKeyBind(Key[config.menuKey], modifiers, onMenuKey)
    else
        RegisterKeyBind(Key[config.menuKey], onMenuKey)
    end

    local keyPrefix = config.useNumpadKeys and "NUM_" or ""
    for rowIndex, digitName in ipairs(digitKeyNames) do
        RegisterKeyBind(Key[keyPrefix .. digitName], function()
            if not runState.isMenuOpen then return end
            onKeyPressed("switchModAt" .. rowIndex, function() switchModAt(rowIndex) end)
        end)
    end
end

local logOk, logProblem = pcall(openLogFile)
if not logOk then
    print(string.format("[%s] [WARN] Mod log file unavailable, logging to UE4SS.log only: %s\n", modName, tostring(logProblem)))
end

-- A card left on screen by an earlier session (before a mod reload) is removed, and the
-- number keys handed back, even when the mod is set to stay idle.
ExecuteInGameThread(function()
    local ok, result = pcall(removeMenuCards)
    if not ok then
        logMessage("WARN", "Could not clear an old menu card: " .. tostring(result))
    elseif result > 0 then
        logMessage("INFO", string.format("Removed %d menu card(s) left by an earlier session", result))
    end
    pcall(publishMenuDeadline, 0)
end)

local initOk, initResult, initProblem = pcall(initialize)
if not initOk then
    logMessage("ERROR", "Startup crashed, mod not started: " .. tostring(initResult))
elseif not initResult then
    logMessage("ERROR", "Startup check failed, mod not started: " .. tostring(initProblem))
elseif not config.enabled then
    logMessage("INFO", "enabled is false in config.lua. Mod idle; saved switches not applied.")
else
    local stateOk, stateResult = pcall(loadSavedState)
    runState.savedState = stateOk and stateResult or {}
    if not stateOk then logMessage("WARN", "Saved switches could not be loaded: " .. tostring(stateResult)) end
    applySavedState()

    LoopAsync(config.pollIntervalMs, function()
        if runState.isDisabled then return true end
        -- Nothing to do while the menu is closed, so nothing is queued for the game thread.
        if runState.isMenuOpen then runGuardedOnGameThread("pollTick", onPollTick) end
        return false
    end)
    registerKeys()
    logMessage("OK", string.format("Loaded v%s (%s: mod menu, %s1-9: switch a mod while it is open)",
        modVersion, getMenuKeyLabel(), config.useNumpadKeys and "numpad " or ""))
end
