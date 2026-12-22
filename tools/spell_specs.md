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

Solo fights of 2026-12-22 (Nightblade 1.4.8 journal, 15 fights, attack power
714 and crit 18.75 % read after each fight). The damage meter gives a total
per spell and per fight; a tick's value is the one that makes every total a
whole number of ticks, a critical tick counting for two.

| | Meter totals | Tick under Hemorrhage | Tick alone | Tooltip-based tick |
|---|---|---|---|---|
| Garrote | 450, 451, 451, 452, 452 (2 ticks), 678 (3), 903 (4), 387 (one with, one without) | 225.75 | 161.25 | 130.8 |
| Rupture, 5 points | 684, 685, 686 (4 ticks), 856 (5), 1029 three times (6), 1201 (7) | 171.4 | 122.4 | 81.2 |
| Rupture, 4 points | 599 (one alone, three under Hemorrhage), 760, 828, 829, 877 | 161.3 | 115.2 | 75.6 |

Read with the client's values, both bleeds take the same attack power part,
and the talents multiply the whole tick:

```
Garrote tick           = (109 + 0.0355 * AP) * Opportunity          -- 1.2 at 5/5
Rupture tick, n points = (41 + 5.58*n + 0.0354 * AP) * Serrated Blades      -- 1.3 at 3/3
```

That is 3.55 % of attack power per tick for both, whatever Rupture's points
(corrected on 2026-12-22 from fights recorded hit by hit: the 4-point tick is
115.2, not the 108.6 a part scaling with the points would give).
Hemorrhage multiplies both by 1.4 (confirmed: 387 = 225.75 + 161.25).

Limits: one attack power value only in solo. Garrote has a second point from
a dungeon group on 2026-12-21 (tick 232 under Hemorrhage, attack power about
831 deduced from the cap: coefficient 0.0352). Both have a second solo point
since 2026-12-22 (13 fights at attack power 742): Rupture at 5 points 173.2
a tick under Hemorrhage (1038 = 6, 1213 = 7, 1560 = 9, 1731 = 10, 1906 = 11,
2079 = 12 ticks), Garrote 227.3 (909 = 4, 1364 = 6, 1591 = 7), as the formulas
give. Rupture was measured at 4 and 5 points only. The Rupture figures of the group
evening (about 144 per tick) were a rough fit and are withdrawn. Critical
ticks at twice the damage fit every total.

Death Mark's cap formula gives the five caps read in game exactly, rounded
down (918 / 1502 / 2087 / 2672 / 3257 with 714 and 18.75 %). One burst on an
elite hit the cap to the point (3257).

Stored share: bursts with no bleed running return about 0.92 of what the
model expects with the share at 12 % x points x Coup de Grace (three fights,
0.81 to 1.10), so Coup de Grace does raise the storage.

### Hits recorded one by one (2026-12-22, six solo fights)

Since 1.5.3 each fight kept in `dmlog` holds every hit the target took
(`events`) and every cast (`casts`), with their times. What they show:

- A strike's hit is in the frame of its cast. Its critical flag is its own.
- A bleed's tick lands within 100 ms of its schedule (cast + k x interval;
  29 ticks: -99 to +92 ms). One tick of 30 left no hit at all.
- A tick in the frame of a Hemorrhage cast takes the Hemorrhage bonus.
- Told by their time, the ticks' critical flags give back the meter's total
  of a bleed in 8 cases of 11. Two misses are one event: a Garrote tick and
  a Rupture tick in the same frame, one of them critical (the time cannot
  tell which). The third is the tick that left no hit. A swing in a tick's
  window, one of the two critical, happened once more without changing a
  total.
- A tick dealt before a Hemorrhage is cast does not take its bonus. In all
  six fights the Hemorrhage came about a second after the mark: up to 1.5.4
  the model counted the ticks before it with the bonus once it was cast, and
  the learned burst ratio (0.92 to 0.98) made up for it.

Built into the addon in 1.6.0 (`KillModel.lua`, `M.Settle`), alone only (in a
group the hits on the target are everybody's and the averages are kept): a
strike in the mark counts its plain hit, twice when critical, nothing when
avoided; a tick already dealt counts as it was dealt, the share of critical
hits in its window when several hits fall there; the burst is told apart;
Eviscerate's ratio and each strike's plain hit are learned on the hits seen.
White swings stay at their damage per second (main and off hand cannot be
told apart). The six fights replayed in the test bench one after the other,
each learning from those before (`Nightblade_tests/fights_2026_12_22.json`):
-1, -3, 0, +9, -21, +9 % (7 % on average) where the game's estimates had
been -5, +1, -19, +5, -39, +15 % (14 %). The +9 % of the fourth is the
replay's own (the auto attack stopped for a while in game, which the record
does not hold); the -21 % of the fifth is an Eviscerate ratio learned too low
before, which that fight sets right.

In game with 1.6.0 (13 solo fights of 2026-12-22, attack power 742): the
final estimate is off by 5.3 % on average, +0.7 % in the mean; 11 of 13
within 10 %, one at +12 %, one at -18 % (2925 dealt for 2409). In that one
every tick and strike of the window was told and fits the meter; what is
left is the white swings, kept at their damage per second (a main hand hit
is about three times an off hand one, and which hand a swing came from is
not known). Counting the swings seen instead does no better on these
fights (6.9 % for 5.6 %).

Where it stops (30 recorded fights, 2026-12-22). With 17 fights of 1.6.0
the estimate is off by 5.7 % on average (+1.9 % in the mean), 13 within
10 %, two beyond 15 %: -18 % (above) and +21 % (2766 for 2281). In that
last one two critical white swings fell in the windows of two Garrote ticks
(one in the tick's own frame), and the ticks took their share: the meter
says Garrote had no critical tick in the fight. Tried against the meter's
bleed totals of the 30 fights, per bleed and per fight: no recognition at
all (the average) is off by 0.85 tick, the share rule in place by 0.50;
taking the closest hit, or the closest to the offset the bleed's earlier
ticks showed, does no better (0.52 to 0.54), and neither does a narrower
or wider window (ticks land from -108 to +100 ms of their schedule, and a
bleed's own ticks do not keep one offset). A critical swing in a tick's
window cannot be told from a critical tick with what the client gives.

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
| Attack power part of the bleeds, talents on the whole tick | `M.BLEED`, `M.RealTick` (measured, see above) |
| Tick intervals 2 s and 3 s | `M.INTERVAL` in `Nightblade/KillModel.lua` |
| Hemorrhage +40 % for 15 s | `M.HEMO` |
| Death Mark 6 s, bleeds doubled | `M.DM` |
| Death Mark share and cap | read from the in-game description (`M.ParseDeathMark`); Coup de Grace by `M.CdGFactor` |
| Burst against the estimate | learned ratio `M.DMRatio()`, history `killModel.dmlog` |

Since Nightblade 1.5.0 the bleed ticks are the real ones: the description's
tick plus what it leaves out (`M.BLEED`, `M.RealTick`): the attack power part,
and for Rupture Serrated Blades on the points too. Attack power and crit are
hidden in combat, so the last values read out of combat are used
(`M.KnownStats`). Bursts and expected damage count critical ticks at their
average worth; the kill estimate keeps the plain tick. The learned ratio
started again from 1.

Before 1.5.0 the ticks were the description's and the one learned ratio
(about 1.2) made up for it: bursts fed by bleeds came out 8 to 25 % low,
bursts without bleeds 10 to 50 % high (mean error 19 % over the 15 solo
fights; 10 % when replayed with the real ticks and no ratio).

Still open: Rupture's real duration with Blood Splatter (20 or 22 s at 5
points), Rupture's attack power part at another attack power, poisons and
procs (not stored, by the description).
