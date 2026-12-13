# ModMenu

A [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS/releases) Lua mod for **Crab Champions**.

Switch AutoComput's other Crab Champions mods off and on in game, without restarting. Press **F8** to show a card listing the mods that support it, each with **ON** or **OFF**; while the card is open, press **1-9** to switch the matching mod. Press F8 again, or wait 10 seconds, to close it. Your choices are saved and applied again the next time you start the game.

Supported mods (from version): CancelLockedSlots 1.1.0, CustomWeapons 0.2.0. A mod only shows up once it is installed and running; a mod you turned off with `enabled = false` (or the mod's own on/off setting) in its `config.lua` stays off and is not listed.

What "off" means: the mod stops doing anything until you switch it back on. It does not undo what it already did: a weapon CustomWeapons equipped stays in your hands, and slots CancelLockedSlots already restored stay restored.

Without ModMenu installed, every mod simply runs as usual.

## Requirements

- Crab Champions (Steam)
- UE4SS 3.0.1

## Install

Extract the release zip into:

```
Crab Champions\CrabChampions\Binaries\Win64\ue4ss\Mods\
```

so that you get `Mods\ModMenu\enabled.txt`. The mod turns itself on; no need to edit `mods.txt`.

## Settings

Copy `scripts\config.example.lua` to `scripts\config.lua` and edit it. Updates never overwrite `config.lua`.

| Setting | Default | What it does |
|---|---|---|
| `enabled` | `true` | `false`: ModMenu stays idle and saved choices are not applied, so every mod runs. |
| `menuKey` | `"F8"` | Opens and closes the menu. |
| `menuModifierKeys` | `{}` | Keys to hold with `menuKey`: `"CONTROL"`, `"ALT"`, `"SHIFT"`. `{ "CONTROL" }` makes it Ctrl+F8. |
| `useNumpadKeys` | `false` | `true`: the numpad's 1-9 switch mods instead of the number row. |
| `menuTimeoutSeconds` | `10` | The menu closes by itself this long after the last key press. |

While the menu is open, the number keys belong to it: supported mods that use number keys themselves (CustomWeapons uses 1 and 3) ignore them until it closes.

Your choices are kept in `ModMenu.state` in the mod folder, one `ModName=on` or `ModName=off` per line. Delete it to turn every mod back on at the next start.

## For mod authors

The protocol (UE4SS shared variables) and the block a mod adds to support it are described in [`docs/mod-toggle.md`](https://github.com/AutoComput/CrabChampions-Mods/blob/main/docs/mod-toggle.md).

## Troubleshooting

The mod writes `ModMenu.log` in its own folder. If the menu shows no mods, check that the mods are updated to a version that supports ModMenu (see above). To report a problem, run `tools\CollectDiagnostics.bat` and attach the zip it puts on your desktop.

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
