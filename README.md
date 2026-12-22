# Nightblade

A single player / target block for the **rogue** on **WoW Forever** (interface 16001), designed for gamepad play: everything worth watching in combat, in one place.

> Personal project under active development, shared with a few friends. Formerly named RogueHUD (renamed in 1.2.0).

## What the addon does

- **Health and energy bars** for the player and the target, animated, with the hit points inside the bar and several bar dressings to choose from. The target's own resource (mana, rage, energy, focus) sits under its health.
- **Combo points**, styled, colour-coded at 4 and 5 points.
- **Bleeds and effects** applied to the target, as icons with a clockwise sweep.
- **Suggestions**: interrupt (Kick, Gouge, Kidney Shot), Slice and Dice, Garrote after Ghostly Strike.
- **Rotation mode**: editable sequences (built from templates), automatic choice by target, quick switching.
- **Instinct**: a rotation with no script, only priorities; its finisher is chosen for you (Rupture if missing, Death Mark on a bleed, else Eviscerate), with Eviscerate shown instead when the target will not live long enough. It can also take over a scripted rotation you stop following.
- **Kill estimate**: the share of health the bleeds will still take (hatched area), a "will die from the bleeds" mark, an execute marker based on combo points and Eviscerate damage.
- **Death Mark gauge**: while your mark is on the target, a gauge fills with what it has stored so far (an estimate), with the part still to come hatched, up to the burst.
- **Incoming heals and shields** on the bars, bandages and food included.
- **Utilities**: weapon poisons in one click, quick lockpicking of boxes (unlock, open and loot in one click).
- **Gamepad**: the game's gamepad bars drawn in the same style, and an embedded copy of Backhand for the paddle slots when the standalone addon is not enabled.
- **Edit mode** to move each element, and a settings window organised in tabs (`/nb`).
- **Languages**: English by default; French is available through the Language setting or `/nb lang fr` (then `/reload`).

## Installation

Copy the `Nightblade` folder into `World of Warcraft/_forever_/Interface/AddOns/`, then `/reload`.

Commands: `/nb` (settings), `/nb test` (preview), `/nb rotation on|off|next|auto on|off`, `/nb lang en|fr`.

## Client constraints

In combat, WoW Forever "seals" most values (health, energy, auras, damage amounts): an addon may display them, but not read or compare them. The whole addon is written around this rule; comparisons such as "does this damage kill the target?" are made by the display itself (status bars), never by the code.

## Repository

| Folder | Contents |
|---|---|
| `Nightblade/` | the addon |
| `Nightblade_tests/` | offline test bench (`python Nightblade_tests/run_test.py`, requires `lupa`) |
| `RogueProbe/` | small probe addon used to measure what the client lets addons read |
| `tools/spell_specs.py` | reads the rogue spells' formulas from the client's data tables; reference sheet in `tools/spell_specs.md` |
| `tools/textures/` | scripts that generate the textures (`Media/*.tga`) |
| `mockups/` | HTML mockups of the screens |

## Licence and credits

GPL-3.0-or-later, see [Nightblade/LICENSE](Nightblade/LICENSE).

The bleed and execute calculations are adapted from **UsefulPlatesAndTooltips / DoesItDiePlus** by Ironship (GPL-3.0-or-later), itself derived from **Does It Die** by Joe Greive (MIT). The shields and incoming-heals display follow the same addon's ShieldsInfo and HealPrediction modules. The bar animation is inspired by **SmoothAnimatedBars** by Jordan (MIT), whose approach the bandage / food heal watermark also follows. The paddle slots run an embedded copy of **Backhand** by SillyNameRandomNumber (MIT, notice kept in `Nightblade/Backhand/LICENSE`). Details in [Nightblade/CREDITS.md](Nightblade/CREDITS.md).
