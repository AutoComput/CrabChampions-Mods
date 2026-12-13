-- CustomWeapons weapon definitions.
-- Each entry builds a new weapon from an existing one.
--   id           unique, letters, digits and underscores only
--   template     the weapon to copy (model, sounds, animations and every stat)
--   name         optional display name
--   description  optional description
--   projectile   optional projectile to fire instead of the template's
--   stats        optional overrides: any number or true/false property of CrabWeaponDA,
--                such as BaseFireRate, BaseClipSize, ReloadDuration, BaseSpread,
--                ShotsPerBurst, bDualWield
-- Asset names are listed in the repository under docs/game/values/ (CrabWeaponDA.tsv,
-- CrabProjectileDA.tsv).

return {
    {
        id = "RocketSniper",
        template = "DA_Weapon_Sniper",
        name = "Rocket Sniper",
        description = "A Sniper that fires rockets.",
        projectile = "DA_Projectile_RocketLauncher",
        stats = { BaseClipSize = 12, ReloadDuration = 0.5 },
    },
    {
        id = "ScatterRifle",
        template = "DA_Weapon_AutoRifle",
        name = "Scatter Rifle",
        description = "An Auto Rifle that fires shotgun shells.",
        projectile = "DA_Projectile_AutoShotgun",
        stats = { BaseFireRate = 6, BaseClipSize = 30 },
    },
}
