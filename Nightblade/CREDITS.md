# Nightblade — credits

Nightblade is free software, licensed under the GNU General Public License,
version 3 or (at your option) any later version (GPL-3.0-or-later). The full
text is in `LICENSE`.

## Code adapted from other addons

### UsefulPlatesAndTooltips / DoesItDiePlus — Ironship (GPL-3.0-or-later)

Copyright (c) 2026 Ironship. Version used as the source: 0.9.155.

`KillModel.lua` adapts its method for the remaining damage of the rogue's
bleeds (Rupture, Garrote, Death Mark, Hemorrhage and Improved Kidney Shot as
amplifiers) and its Eviscerate estimate with damage-meter learning. Its header
lists the source files and functions:

- `Modules/DoTInfo/Core.lua`
- `Modules/DoTInfo/Locale_frFR.lua`
- `Modules/DoTInfo/Modifiers.lua`
- `Modules/DoTInfo/DeathMark.lua`
- `Modules/DoTInfo/Execute.lua`
- `Core/Meter.lua`
- `Modules/CastPrediction/Talents.lua`

`Shields.lua` follows ShieldsInfo (`Modules/ShieldsInfo/ShieldsInfo.lua`): the
client's `UnitGetTotalAbsorbs` passed straight to a status bar on the health
bar, and the number through `C_StringUtil.TruncateWhenZero`.

`HealOverlay.lua` follows HealPrediction (`Modules/HealPrediction/Core.lua`):
the client's `UnitGetIncomingHeals` (own heals, and the total drawn behind them
so that only the other healers' share shows).

### Does It Die — Joe Greive (MIT)

UsefulPlatesAndTooltips' DoTInfo module is based on Does It Die, so the logic
adapted from it in `KillModel.lua` partly descends from that addon. Its
notice:

```

MIT License

Copyright (c) 2026 Joe Greive

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### SmoothAnimatedBars — Jordan (MIT)

`HealOverlay.lua`'s own bandage / food watermark follows the approach of its
`Heals.lua` (channel events for bandages, the eating spell for food, one share
per tick); the code is Nightblade's own. Its notice:

```
MIT License

Copyright (c) 2026 Jordan

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

--------------------------------------------------------------------------------

Third-party notices

SmoothAnimatedBars/Dots.lua contains code ported from DoesItDie,
Copyright (c) 2026 Joe Greive, under the MIT License. Its copyright and
permission notice are kept at the top of that file.

World of Warcraft, its game art and its icons (the addon's icon, the kill
icon's skull, and the unit frame art in branding/) belong to Blizzard
Entertainment and are not covered by this license.
```

### Backhand — SillyNameRandomNumber (MIT)

Upstream: https://github.com/snrn-Pontus/Backhand. Version embedded: 0.9.1
with upstream pull requests #23 and #26 ("0.9.1-stance").

`Backhand/` holds Backhand's Lua files and its `Media/` textures, embedded so
the paddle slots can run without the separate addon (see `Backhand/_Guard.lua`,
Nightblade's own loader, GPL-3.0-or-later). The files stay under the MIT
licence; its notice is kept in `Backhand/LICENSE` and below. Each file starts
with a short origin header; every changed line ends with `-- NB`: the file
body is handed to the loader (first and last line), the texture folder
(`Core.lua`) and the version shown by `/backhand diag` (`Diagnostics.lua`).

```
MIT License

Copyright (c) 2026 SillyNameRandomNumber

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Facts only (no code)

RoguecraftForever and RogueResources are all rights reserved: Nightblade uses
only facts about the game's API learned from them, never their code.
