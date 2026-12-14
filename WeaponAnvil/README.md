# WeaponAnvil

A [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS/releases) Lua mod for **Crab Champions**.

Experimental. Puts an anvil in the lobby. Stand next to it and press the interact key (**E**) to forge a
random weapon: a random stock weapon as the body (model, sounds, animations), a random projectile from
the whole game, a random shot formation and fire mode, and stats within the range of the stock weapons.
Fire rate, clip size and reload are tuned so the weapon is about as strong as a stock weapon (see
[Balance](#balance)). Press again for a new one. The forged weapon stays with you when you start a run.

## The reveal

- Near the anvil a card at the bottom of the screen reads **WEAPON ANVIL - E FORGE A RANDOM WEAPON**.
- Press **E** and three coloured reels fill most of the screen, like a slot machine. Each reel is a drum of
  cards rolling downwards: the card in the middle row is full size and bright, the three rows above and below
  are flatter and dimmer as they wrap around the drum. The roll is shown in two phases of three reels.
- Phase 1:
  - **BODY** (red): the stock weapon whose model, sounds and animations you get, with its icon when one really depicts it (the game reuses a few generic icons across weapons, so a body without a fitting icon shows none).
  - **SHOT** (blue): the projectile, with its damage and speed, and tags such as homing, bounces, pierces or explodes.
  - **SPEED** (orange): shots per second and the fire mode (Auto, or Burst xN with bursts per second).
- The reels slow down and stop left to right; the middle row of a stopped reel reads LOCKED and pops briefly.
  They stay a moment, fade, and three new reels spin in their place.
- Phase 2:
  - **MAGAZINE** (teal): clip size and reload time.
  - **POWER** (pink while it spins): the power tier and the weapon's strength as a multiple of a typical stock
    weapon, for example "RARE x1.0". When it stops it takes the tier's colour.
  - **PATTERN** (green): the shot formation (Single, Triple Arc, Large Ring...) and how many projectiles it fires.
    It changes the weapon the most, so it stops last, after a slightly longer wait.
- When PATTERN stops (about 6 seconds after the key press), the anvil slams and the weapon goes into your
  hands. A card at the bottom of the screen then shows the weapon: its name, body / shot / pattern, and fire rate,
  clip size, reload time and power. Its colour is the power tier: common grey, uncommon green, rare blue, epic
  purple, legendary gold.
- Sounds, all the game's own: quiet ticks while the reels spin (like a slot machine, slowing as the reels stop), a short sound as each reel stops, a sound by power tier when POWER stops (the
  game's common, epic and legendary pickup sounds), and a bigger one at the equip, grander for higher tiers.
  `sounds = false` in the settings turns them all off, `spinTicks = false` only the spin ticks; `soundVolume` (0 to 2) sets their volume. A sound the game
  has not loaded at that moment is skipped.
- The reels stay a second so you can read them, then fade away. The weapon card stays for about 12 seconds,
  then fades too.
- Pressing E while the reels spin does nothing; pressing it after the last reel stopped (also while only the
  weapon card shows) starts a new roll straight away. Leaving the lobby cancels the reveal; during the spin that
  means no new weapon.
- The weapon's name is short enough for the HUD, for example "Grub Auto Rifle" or "Fireball Rifle": the last word
  of the projectile plus the body. Filler words such as "Shot" are skipped, and a forged weapon is never named like
  a stock weapon (it becomes, say, "Forged Auto Rifle" when nothing else fits). A name that is still too long is shortened and ends in a period.
- A new roll never gives you the same body, projectile or formation you are holding, and parts of your last three
  forged weapons come up much less often.

## Balance

Each forged weapon is built to a target strength, so it is neither useless nor a screen-clearer:

- The mod estimates a weapon's damage per second: projectile damage, raised for explosions (bigger radius,
  more enemies hit), piercing, bounces, homing, proximity damage, lingering damage areas and child projectiles,
  times the projectiles per shot of the formation, times shots per second, with time lost to reloading.
- The stock weapons, estimated the same way, set the scale: 1.0 is the median stock weapon.
- Each forge picks a target between 0.7 and 1.3 (`powerBand` in the settings), a formation (big patterns are as
  welcome as single shots) and a fire rate near the body's own, so a Minigun body stays fast. It then picks a
  projectile that suits both: light projectiles for a sixteen-shot ring, heavy ones for a single shot, and sets the
  fire rate to reach the target, within the stock weapons' fire rates. If that misses, it picks another
  projectile; the formation changes only as a last resort.
- The clip holds a few seconds of fire, as stock weapons do (no more 190-round magazines on a rocket): at least 4
  shots and 2.5 seconds, and otherwise no more than 1.5 times the damage of a typical stock magazine. Bigger
  magazines reload a little longer.
- The power tier is the weapon's place within that band: the bottom fifth is common, the top fifth legendary.
- It is an estimate: weapon mods, elements and critical hits are left out, and the projectiles per formation
  are partly guessed.

## Good to know

- Host only. The anvil works alone and with friends in your lobby, but never in someone else's lobby.
  Friends do not see the anvil: only your game has it.
  What a friend sees of your forged weapon is not tested yet. `allowWithGuests = false` in `config.lua`
  makes the mod work only while you are alone.
- A forged weapon exists until you pick another weapon or close the game. Continuing a saved run after a
  restart does not bring it back.
- Stock weapons are never changed. Every forged weapon is a new copy.
- A forged weapon has no built-in weapon mod, even on a Minigun or Ice Staff body. Forging removes the built-in
  mod of the weapon you held, as picking up a weapon from a pedestal does.
- Dual wield weapons are not used as bodies yet.
- The forge key is a keyboard key (see `interactKey` in the settings). Controllers are not supported yet.
- Each forged weapon is written to `WeaponAnvil.log` with its body, projectile, stats and estimated damage per
  second and power.

## Requirements

- Crab Champions (Steam)
- UE4SS 3.0.1

## Install

Extract the release zip into:

```
Crab Champions\CrabChampions\Binaries\Win64\ue4ss\Mods\
```

so that you get `Mods\WeaponAnvil\enabled.txt`. The mod turns itself on; no need to edit `mods.txt`.

## Settings

Copy `scripts\config.example.lua` to `scripts\config.lua` and edit it. Updates never overwrite `config.lua`.

## Troubleshooting

The mod writes `WeaponAnvil.log` in its own folder. To report a problem, run `tools\CollectDiagnostics.bat` and attach the zip it puts on your desktop.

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
