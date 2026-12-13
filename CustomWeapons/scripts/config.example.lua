-- CustomWeapons settings
-- To use: copy this file to config.lua in the same folder, then edit config.lua.
-- Any setting you leave out uses its default. Updates never overwrite config.lua.

return {
    -- false: the mod loads but stays idle.
    enabled = true,

    -- Key that equips the next custom weapon. Key names come from UE4SS's Key
    -- table: ONE..NINE for the number row, F1..F12, UP_ARROW and so on.
    cycleKey = "ONE",

    -- Key that puts back the weapon you held before.
    restoreKey = "THREE",

    -- How much the mod writes to its log: DEBUG, INFO, WARN or ERROR.
    minLogLevel = "INFO",
}
