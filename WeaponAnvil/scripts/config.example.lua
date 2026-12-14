-- WeaponAnvil settings
-- To use: copy this file to config.lua in the same folder, then edit config.lua.
-- Any setting you leave out uses its default. Updates never overwrite config.lua.

return {
    -- false: the mod loads but stays idle.
    enabled = true,

    -- Where the anvil stands in the lobby, in world units. Z is the ground height.
    anvilLocation = { X = 1612, Y = 1209, Z = 117 },

    -- The key that forges a weapon when you stand at the anvil. Use the key the game
    -- has for "interact". Names come from UE4SS's Key table: letters, ONE..NINE for
    -- the number row, F1..F12 and so on.
    interactKey = "E",

    -- How close you must be to the anvil for the key to work, in world units.
    interactRange = 250,

    -- "all": any projectile in the game that works as a shot, enemy ones included.
    -- "player": only the projectiles of the stock player weapons.
    projectilePool = "all",

    -- Projectiles you never want to roll, by asset name.
    -- Example: { "DA_Projectile_BlackHole", "DA_Projectile_AirStrike" }
    extraDeniedProjectiles = {},

    -- A key that swaps a forged weapon for the stock weapon it was built on.
    -- "" means no key.
    restoreKey = "",

    -- true: the anvil also works while friends are in your lobby. You must be the host;
    -- the anvil never works in someone else's lobby. false: only while you are alone,
    -- and a forged weapon is swapped for its stock weapon when someone joins.
    allowWithGuests = true,

    -- How strong a forged weapon is. 1.0 is the median stock weapon's modelled damage per
    -- second (with reloads); each forge picks a target evenly between min and max and sets
    -- fire rate, clip size and reload to match. The power tier on the result card is the
    -- weapon's place in this band: the bottom fifth is common, the top fifth legendary.
    -- Allowed values: 0.2 to 3. Example for stronger weapons: { min = 1.0, max = 1.8 }
    powerBand = { min = 0.7, max = 1.3 },

    -- Sounds of the slot machine (the game's own): a tick per stopping reel, a sound by
    -- power tier when POWER stops, and one at the equip. false turns them all off.
    sounds = true,

    -- Quiet ticks while the reels spin, like a slot machine: one each time a card passes
    -- a reel's middle row, slowing down as the reels stop. false keeps the other sounds.
    -- Has no effect when sounds is false.
    spinTicks = true,

    -- Volume of those sounds: 0 (silent) to 2. 1 is the normal volume.
    soundVolume = 1.0,

    -- How much the mod writes to its log: DEBUG, INFO, WARN or ERROR.
    minLogLevel = "INFO",
}
