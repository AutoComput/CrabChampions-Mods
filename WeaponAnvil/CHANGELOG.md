# Changelog

## 0.1.0

- First version: a lobby anvil that forges a random weapon (random body, projectile, formation, fire mode and stats) and keeps it into the run.
- Slot machine reveal in two phases: three coloured reels (body, shot, speed) roll like drums and stop one by one on the roll, fade, and three more (pattern, magazine, power) follow in their place; then the weapon is equipped and the reels fade away while a card at the bottom shows the forged weapon's name, parts and stats for 12 seconds, coloured by its power tier.
- Balanced rolls: a power model estimates each weapon's damage per second (projectile damage with explosions, piercing, bounces, homing, proximity damage, damage areas and child projectiles, times projectiles per formation, times fire rate, with reloads), scaled to the median stock weapon. Each forge aims at a power between 0.7 and 1.3 (setting `powerBand`) and sets fire rate, clip size and reload to match, re-picking the formation or projectile when needed. Clips hold a few seconds of fire instead of up to 200 rounds, and the power tier on the result card comes from the same model.
- The anvil shows its own hint card instead of the game's prompt, which flickered with "You can't enhance anything in your inventory!".
- Forged weapon names fit the HUD (for example "Grub Auto Rifle"); the cards carry the full names. Names skip filler words such as "Shot" or "Weapon" ("Tornado Rifle", not "Shot Rifle") and never repeat a stock weapon's name.
- A new roll never repeats the body, projectile or formation you hold, and the parts of your last three forged weapons come up much less often.
- Forging on a body with a built-in weapon mod (Minigun, Flamethrower, Arcane Wand, Ice Staff, Lightning Scepter, Poison Cannon) no longer adds that mod again on every forge; like a pedestal pickup, the old weapon's built-in mod is removed.
