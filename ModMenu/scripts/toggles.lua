-- ModMenu: plain-data helpers (registry, state file, menu text). No game calls here,
-- so this file can be tested outside the game.
-- Copyright (C) 2026 AutoComput
-- SPDX-License-Identifier: GPL-3.0-or-later
local toggles = {}

-- Number keys 1-9 pick a row, so at most nine mods can be switched from the menu.
toggles.maxRows = 9

-- Mod names are folder names; anything else in the registry or state file is ignored.
local function isModName(value)
    return type(value) == "string" and value:match("^[%w_]+$") ~= nil
end

-- ",CancelLockedSlots,CustomWeapons," -> { "CancelLockedSlots", "CustomWeapons" },
-- sorted so a mod keeps its number whatever order the mods loaded in. Duplicates dropped.
function toggles.parseRegistry(registry)
    local names, seen = {}, {}
    if type(registry) ~= "string" then return names end
    for name in registry:gmatch("[^,]+") do
        if isModName(name) and not seen[name] then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    table.sort(names)
    return names
end

-- State file text -> { [modName] = true (on) or false (off) }. Unknown lines are skipped
-- and counted, so a hand edit gone wrong costs one line, not the whole file.
function toggles.parseState(text)
    local state, skippedCount = {}, 0
    if type(text) ~= "string" then return state, skippedCount end
    for line in text:gmatch("[^\r\n]+") do
        local trimmed = line:match("^%s*(.-)%s*$")
        if trimmed ~= "" and trimmed:sub(1, 1) ~= "#" then
            local name, value = trimmed:match("^([%w_]+)%s*=%s*(%a+)$")
            value = value and value:lower()
            if name and (value == "on" or value == "off") then
                state[name] = value == "on"
            else
                skippedCount = skippedCount + 1
            end
        end
    end
    return state, skippedCount
end

-- { [modName] = boolean } -> state file text, sorted so the file only changes when a switch does.
function toggles.serializeState(state)
    local names = {}
    for name, isEnabled in pairs(state) do
        if isModName(name) and type(isEnabled) == "boolean" then names[#names + 1] = name end
    end
    table.sort(names)
    local lines = { "# ModMenu: which mods are switched on. Written by ModMenu; edit only while the game is closed." }
    for _, name in ipairs(names) do
        lines[#lines + 1] = name .. "=" .. (state[name] and "on" or "off")
    end
    return table.concat(lines, "\n") .. "\n"
end

-- One row per announced mod, numbered for its key. getVersion(name) and isEnabled(name)
-- read the shared variables; they are passed in so this stays testable.
function toggles.buildRows(names, getVersion, isEnabled)
    local rows = {}
    for index, name in ipairs(names) do
        if index > toggles.maxRows then break end
        local version = getVersion(name)
        rows[index] = {
            key = index,
            name = name,
            version = type(version) == "string" and version or nil,
            isEnabled = isEnabled(name),
        }
    end
    return rows, math.max(0, #names - toggles.maxRows)
end

-- The menu card's description: one line per row, plus a note for mods past row nine.
function toggles.formatRows(rows, hiddenCount)
    if #rows == 0 then return "No mods with ModMenu support are running." end
    local lines = {}
    for _, row in ipairs(rows) do
        lines[#lines + 1] = string.format("%d.  %s%s:  %s", row.key, row.name,
            row.version and (" v" .. row.version) or "", row.isEnabled and "ON" or "OFF")
    end
    if hiddenCount > 0 then
        lines[#lines + 1] = string.format("(%d more not shown: only keys 1-%d)", hiddenCount, toggles.maxRows)
    end
    return table.concat(lines, "\n")
end

-- The line under the card: which keys do what.
function toggles.formatHint(rowCount, menuKeyName)
    if rowCount == 0 then return string.format("%s TO CLOSE", menuKeyName) end
    local range = rowCount == 1 and "1" or ("1-" .. rowCount)
    return string.format("%s TO SWITCH, %s TO CLOSE", range, menuKeyName)
end

return toggles
