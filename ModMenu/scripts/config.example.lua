-- ModMenu settings
-- To use: copy this file to config.lua in the same folder, then edit config.lua.
-- Any setting you leave out uses its default. Updates never overwrite config.lua.

return {
    -- false: the mod loads but stays idle, and saved switches are not applied (every mod runs).
    enabled = true,

    -- Opens and closes the menu. Key names from UE4SS's Key table: F1..F12, INS, HOME, ...
    menuKey = "F8",

    -- Keys to hold together with menuKey: any of "CONTROL", "ALT", "SHIFT".
    -- Example: { "CONTROL" } makes the menu key Ctrl+F8.
    menuModifierKeys = {},

    -- true: the numpad's 1-9 switch mods instead of the number row.
    useNumpadKeys = false,

    -- The menu closes by itself this many seconds after the last key press.
    menuTimeoutSeconds = 10,

    -- How much the mod writes to its log: DEBUG, INFO, WARN or ERROR.
    minLogLevel = "INFO",
}
