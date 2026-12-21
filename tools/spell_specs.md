# Rogue spell specs (WoW Forever)

Reference for the numbers Nightblade's damage model rests on. Kept current by
`tools/spell_specs.py` (snapshot: `tools/spell_specs.json`).

- **Client build read:** 1.60.1.71542 (listed 2026-12-18), product `wowf`.
- **Sheet written:** 2026-12-22.
- **Primary source:** the client's own DB2 tables, as published by
  [wago.tools](https://wago.tools/db2) (`Spell`, `SpellEffect`, `SpellDuration`,
  `SpellDescriptionVariables`). These hold the raw tooltip formulas.
- **Cross-checks:** [foreverdb.net](https://foreverdb.net/buffs-and-nerfs/rogue)
  (per-build change log, `/spell/<id>`), [Wowhead Forever](https://www.wowhead.com/forever/spell=11275)
  (effect rows and flags), [metabot.gg](https://metabot.gg/en/wow-forever/abilities/rogue-rupture),
  [wowforevertalents.com](https://wowforevertalents.com/abilities/rogue/).
- **Not a source:** anything about WoW Classic, TBC or retail. Forever has its
  own values.

## What the client data cannot tell

Rupture's and Garrote's tooltips say "increased by your Attack Power", but the
client holds **no coefficient**: `BonusCoefficientFromAP` is 0 for both and
neither description has an attack power term. Wowhead marks Rupture's two
dummy effects "Server-side script". The attack power part is applied by the
server and published nowhere found (four sites and the client tables checked).
It can only be measured in game: see "Measured" below.

## Rupture, rank 6 (spell 11275)

| | Value | Where |
|---|---|---|
| Tick | every 2 s | `SpellEffect.EffectAuraPeriod` 2000 |
| Damage per tick | 41 + 5.58 per combo point | `EffectBasePointsF` 41, `EffectPointsPerResource` 5.58 |
| Duration | 6 s + 2 s per combo point (8 to 16 s) | `SpellDuration` 6000 / 2000 per resource / max 16000 |
| Attack power | none in the client (server side) | `BonusCoefficientFromAP` 0 |
| Crit | ticks can crit | Wowhead flag "Periodic Can Crit" |
| School, mechanic | Physical, Bleeding | Wowhead |

Raw tooltip, n points: `($m1 + $b1*n) * (3 + n + $<bloodS>/2)` damage over
`6 + 2n + $<bloodS>` s, with `$bloodS = Blood Splatter's $m1 / 1000`.

Plain totals without talents: 186 / 261 / 346 / 443 / 551 over 8 / 10 / 12 / 14 / 16 s.

**Tooltip traps (checked against a real in-game tooltip, 812 over 20 s at 5 points):**

- Serrated Blades shows on the base value only: 812 = (41 x 1.3 + 5 x 5.58) x 10.
  The talent's effect is a percent modifier of the periodic damage
  (`EffectAura` 108, misc 22), so the tick the data describes is
  (41 + 5.58 n) x 1.3 = 89.6 at 5 points, not the 81.2 the tooltip implies.
- Blood Splatter shows +4 s (the effect's base value, 4000) while the same
  talent gives Garrote its trait value (+9 s, effect base 6000). The real
  Rupture duration is therefore probably 6 + 2n + 6 s (22 s at 5 points),
  not the 20 s shown. **Not verified in game.**

## Garrote, rank 6 (spell 11290)

| | Value | Where |
|---|---|---|
| Tick | every 3 s | `EffectAuraPeriod` 3000 |
| Damage per tick | 109 | `EffectBasePointsF` 109 |
| Duration | 18 s (6 ticks, 654) | `SpellDuration` 18000 |
| Attack power | none in the client (server side) | `BonusCoefficientFromAP` 0 |
| Crit | ticks can crit | Wowhead flag "Periodic Can Crit" |
| Other | cannot be dodged, parried or blocked; awards 1 combo point | Wowhead |

Raw tooltip: `$o1 damage over $d` (tick x number of ticks over the real
duration, talents included). In-game check: 1177 over 27 s = 109 x 1.2
(Opportunity 5/5) x 9 ticks (18 s + 9 s of Blood Splatter).

## Death Mark, rank 4 (spell 1325758)

Ranks: 1316709 (level 40), 1325756, 1325757, 1325758 (level 60).

| | Value | Where |
|---|---|---|
| Duration | 6 s, then one burst | `SpellDuration` 6000, periodic 6000 |
| Stored | 12 % of the damage of your attacks per combo point | `$ratio = 12` |
| Garrote, Rupture | stored at twice the rate | description |
| Coup de Grace | damage and storage rate +7 / 13 / 20 % | spell 14162 |
| Burst | cannot crit, cannot miss, ignores the caster's and the target's damage modifiers | Wowhead flags |
| Cooldown, cost | 10 s, 25 energy, 20 yd | foreverdb, Wowhead |

**Cap of the burst at n points (raw tooltip):**

```
cap(n) = (B0 + B1*n + n * 0.04 * AP) * (1 + crit/100) * coup
coup   = 1.5 * (1 + Coup de Grace %/100)        -- 1.5 without the talent, 1.8 at 3/3
```

| Rank | B0 | B1 |
|---|---|---|
| 1 | 63 | 102 |
| 2 | 98 | 158 |
| 3 | 138 | 217 |
| 4 | 156 | 245 |

So at rank 4 without the talent: (234 + 367.5 n + 0.06 n AP) x (1 + crit), the
"602 / 969 / 1337 / 1704 / 2072 + 6 % of attack power per point" the sites show.

In-game check (2026-12-21): the tooltip read 928 / 1522 / 2117 / 2711 / 3306.
With Coup de Grace 3/3 the formula gives all five within 1 for attack power
797 to 859 and crit 18.3 to 19.2 % (best fit 831 and 18.7 %).

The stored share shown in the tooltip (12 n %) does not include Coup de Grace.
Whether the server applies anything else to the storage is not in the data.

## Hemorrhage (spell 16511)

145 % weapon damage (210 % with a dagger). For 15 s the target takes **40 %**
more Rupture and Garrote damage from the rogue (`EffectAura` 271, value 40,
class mask covering both). Raised from 15 % in build 1.60.1.71309 (2026-12-08).

## Talents that change these spells

| Talent | Spell | Effect | Note |
|---|---|---|---|
| Blood Splatter | 1329256 | Rupture and Garrote last longer | tooltip "+6 s and +9 s"; effect bases 4000 and 6000; in game Garrote 27 s |
| Serrated Blades | 14171 | Rupture damage +10 / 20 / 30 %, armor ignored | modifier of periodic damage |
| Opportunity | 14057 | Backstab, Garrote, Ambush, Mutilate +4 % per rank (5 ranks) | in the Garrote tooltip |
| Coup de Grace | 14162 | Eviscerate +7 / 13 / 20 %; Death Mark damage and storage rate the same | in the Death Mark cap |

Talent values per rank live in the trait data; the effect row shows one
rank's value. Trust the in-game tooltip for the rank held.

## Measured in game (not in any source)

From the damage meter, evening of 2026-12-21 (a dungeon group, so read with
care), ticks without a critical hit, Hemorrhage on the target:

| | Measured | Tooltip-based | Ratio |
|---|---|---|---|
| Garrote tick | 232 (166 before Hemorrhage's 1.4) | 130.8 x 1.4 = 183 | 1.27 |
| Rupture tick, 5 points | about 144 (103 before Hemorrhage) | 81.2 x 1.4 = 114 | 1.26 |

Hemorrhage's 1.4 is confirmed (Rupture ticks before and after it differ by
exactly that). What is left over, about +35 per Garrote tick and +13 per
Rupture tick above the talents, is the server's attack power part. With the
attack power the cap formula gives (about 830) that is roughly 0.04 x AP per
Garrote tick and 0.015 x AP per Rupture tick: **a hypothesis**, to be settled
with the journal below.

How to measure: Nightblade keeps every fight with a Death Mark in
`NightbladeDB.killModel.dmlog` (saved variables, written at logout or
`/reload`). Each fight has the attack power and crit read after it (`ap`,
`crit`), the five caps read at the cast (`caps`), the bleeds' ticks seen and
their meter totals (`bleeds`), and the meter's rows. A solo fight on a target
that lasts, Garrote and Rupture left to run, gives tick = meter total / ticks.

## Where Nightblade uses these

| Fact | In the addon |
|---|---|
| Bleed totals and durations | read from the in-game description at each cast (`K.RuptureTotal`, `M.ParseDot`) |
| Tick intervals 2 s and 3 s | `M.INTERVAL` in `Nightblade/KillModel.lua` |
| Hemorrhage +40 % for 15 s | `M.HEMO` |
| Death Mark 6 s, bleeds doubled | `M.DM` |
| Death Mark share and cap | read from the in-game description (`M.ParseDeathMark`); Coup de Grace by `M.CdGFactor` |
| Burst against the estimate | learned ratio `M.DMRatio()`, history `killModel.dmlog` |

Known gaps of the model against this sheet: bleed ticks have no critical
hits and no attack power part; Rupture's tick follows the tooltip (Serrated
Blades on the base value only); poisons and procs are not stored.
