# Mod toggle protocol (ModMenu)

ModMenu switches the other mods in this repo off and on in game. Each UE4SS Lua mod
runs in its own Lua state, so they talk through UE4SS **shared variables**:
`ModRef:SetSharedVariable(name, value)` and `ModRef:GetSharedVariable(name)`
(UE4SS 3.0.1 docs, `Docs/lua-api/classes/mod.md`). A shared value may only be `nil`,
a string, a number, a boolean, a UObject or lightuserdata (no tables), and shared
variables are **not** reset by a mod hot reload.

## Variables

| Name | Type | Written by | Meaning |
|---|---|---|---|
| `ModToggle.Registry` | string | each mod | Comma-separated mod names with a comma at both ends: `,CancelLockedSlots,CustomWeapons,`. A mod adds its name if missing. |
| `ModToggle.Version.<Mod>` | string | that mod | The mod's `modVersion`, shown in the menu. |
| `ModToggle.Enabled.<Mod>` | boolean | ModMenu only | `false`: the mod is switched off. Missing (`nil`) or `true`: on. |
| `ModToggle.MenuOpenUntil` | number | ModMenu only | `os.time()` until which the menu owns the number keys 1-9; `0` when closed. A deadline rather than a flag, so the keys come back by themselves if ModMenu stops. |

`<Mod>` is the mod's folder name (`modName`), letters, digits and underscores only.

## Rules

- **Without ModMenu nothing changes.** Nobody else writes `Enabled`, and a missing flag
  means on.
- **`config.lua` wins.** A mod announces itself only once it has actually started, so a
  mod idled by its own `enabled = false` (or equivalent) is never listed.
- **The circuit breaker stays separate.** A mod stopped by too many errors stays stopped
  until restart, whatever the flag says.
- A mod reads its flag on the game thread, on its own poll tick (or before handling a
  key if it has no tick), logs one line when it changes, stops its game work while off,
  undoes what is safe to undo (cards and actors it placed), and resumes when switched on.
  It never forces game state back (no weapon swaps).
- While `MenuOpenUntil` is in the future, a mod ignores its own key binds (the menu uses
  the number keys, and CustomWeapons binds 1 and 3).
- ModMenu saves its choices to `ModMenu.state` in its own folder (gitignored, never
  shipped) and writes all saved flags at load, also for mods that load after it.

## The block each mod carries

Copy it unchanged, after the Logging section (it uses `modName`, `modVersion` and
`logMessage`). `templates\NewMod\scripts\main.lua`, CancelLockedSlots and CustomWeapons carry the
same text; keep all copies identical to this one.

```lua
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
```

Then, in the mod:

1. **At load**, in the branch that starts the mod (after `LoopAsync`/`RegisterKeyBind`):
   `modToggle.announce()`
2. **In the poll tick**, first thing:
   ```lua
   local isEnabled, hasChanged = modToggle.poll()
   if not isEnabled then
       if hasChanged then --[[ remove cards/actors this mod placed ]] end
       return
   end
   ```
   (`if not modToggle.poll() then return end` when there is nothing to undo.)
3. **Key handlers**, inside the game-thread callback:
   `if modToggle.isMenuOpen() or not modToggle.isEnabled() then return end`
   (`isEnabled()` only reads, so the tick still sees the change and does the undo.
   A mod with no poll tick, like CustomWeapons, calls `modToggle.poll()` here instead,
   so the change is still logged once; `poll()` must have exactly one caller.)

`hasChanged` is also true on the first poll of a session when the mod starts switched
off (the flag was saved, or survived a hot reload), so the undo step also cleans up
after a reload.

## Known limits

- The registry is a read-modify-write of one string. Mods load one after another, and
  every `poll()` re-announces, so a lost write repairs itself on the next tick. A mod with
  no tick (CustomWeapons) re-announces on its next key press.
- A mod removed from the Mods folder stays in the registry until the game restarts
  (shared variables survive a hot reload), and is still listed.
- Removing ModMenu and hot reloading leaves the last flags set until the game restarts.
