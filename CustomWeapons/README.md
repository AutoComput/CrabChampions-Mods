# CustomWeapons

A [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS/releases) Lua mod for **Crab Champions**.

Adds new weapons built from the game's existing ones: pick a weapon to copy, optionally give it another weapon's
projectile, a new name and different stats. Press **1** to equip the next custom weapon and **3** to get your
previous weapon back.

Ships with two examples: the **Rocket Sniper** (a Sniper that fires rockets) and the **Scatter Rifle** (an Auto Rifle
that fires shotgun shells).

**Status: experimental.** Tested only when playing solo as host. Not tested as a client in multiplayer, or with
save and continue while holding a custom weapon. Custom weapons do not drop as loot.

## Adding weapons

Edit `scripts\weapons.lua`. Each entry names a `template` weapon and may set `name`, `description`, `projectile`
and `stats`. The comments at the top of that file list the fields.

## Requirements

- Crab Champions (Steam)
- UE4SS 3.0.1

## Install

Extract the release zip into:

```
Crab Champions\CrabChampions\Binaries\Win64\ue4ss\Mods\
```

so that you get `Mods\CustomWeapons\enabled.txt`. The mod turns itself on; no need to edit `mods.txt`.

## Settings

Copy `scripts\config.example.lua` to `scripts\config.lua` and edit it. Updates never overwrite `config.lua`.

With the optional [ModMenu](../ModMenu/README.md) mod installed, press F8 to switch CustomWeapons off and on without restarting. While it is off its keys do nothing; a custom weapon you hold stays equipped. While ModMenu's list is open, the number keys belong to the menu. `enabled = false` in `config.lua` still turns the mod off completely (it is then not listed in ModMenu).

## Troubleshooting

The mod writes `CustomWeapons.log` in its own folder. To report a problem, run `tools\CollectDiagnostics.bat` and attach the zip it puts on your desktop.

## Disclaimer

This is an unofficial, fan-made modification. It is not affiliated with,
endorsed by, sponsored by, or associated with Crab Champions or its creator,
Noisestorm.

Crab Champions, and all related names, artwork, assets and trademarks, are the
property of their respective owners. All rights reserved by those owners. This
mod contains no game assets; it only changes behaviour at runtime on the
player's own machine.

This mod is provided free of charge, as is and without warranty of any kind.
Use it at your own risk.

## License

Copyright (C) 2026 AutoComput. Licensed under the GNU General Public License v3.0 or later (`GPL-3.0-or-later`). See `LICENSE`.
