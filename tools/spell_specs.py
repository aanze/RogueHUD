#!/usr/bin/env python3
"""Rogue spell specs of WoW Forever, read from the client's own data tables.

Source: wago.tools, which publishes the DB2 tables of every client build
(product "wowf"). For each spell watched this prints, and keeps in
tools/spell_specs.json, what the client knows: the raw description (the
formula behind the tooltip), its description variables, the duration and
every effect (base value, value per combo point, tick period, attack power
coefficient).

    python tools/spell_specs.py            # latest build, compared with the snapshot
    python tools/spell_specs.py --save     # same, and the snapshot is replaced
    python tools/spell_specs.py --build 1.60.1.71542

What is NOT in these tables: anything the server does in a script (the
"increased by your Attack Power" of Rupture and Garrote has no coefficient
here: BonusCoefficientFromAP is 0 and the description has no AP term).
That part can only be measured in game.
"""
import argparse
import csv
import io
import json
import os
import sys
import time
import urllib.parse
import urllib.request

BASE = "https://wago.tools"
PRODUCT = "wowf"
HERE = os.path.dirname(os.path.abspath(__file__))
SNAPSHOT = os.path.join(HERE, "spell_specs.json")

# Spells read by id (the ranks the addon meets at level 60, and Death Mark's ranks).
SPELLS = {
    11275: "Rupture (rank 6)",
    11290: "Garrote (rank 6)",
    1316709: "Death Mark (rank 1)",
    1325756: "Death Mark (rank 2)",
    1325757: "Death Mark (rank 3)",
    1325758: "Death Mark (rank 4)",
    16511: "Hemorrhage",
    11300: "Eviscerate (rank 8)",
    # Talents (one spell each; the value per rank lives in the trait data, the
    # effect shows one rank's value: read the in-game tooltip for the rank held).
    1329256: "Blood Splatter (talent)",
    14171: "Serrated Blades (talent)",
    14057: "Opportunity (talent)",
    14162: "Coup de Grace (talent)",
}

EFFECT_FIELDS = [
    "EffectIndex", "Effect", "EffectAura", "EffectAuraPeriod", "EffectBasePointsF",
    "EffectPointsPerResource", "BonusCoefficientFromAP", "EffectBonusCoefficient",
    "EffectMiscValue_0", "EffectMiscValue_1", "EffectTriggerSpell",
    "EffectSpellClassMask_0", "EffectSpellClassMask_1", "EffectSpellClassMask_2", "EffectSpellClassMask_3",
]


def fetch(path, tries=3):
    last = None
    for attempt in range(tries):
        try:
            req = urllib.request.Request(BASE + path, headers={"User-Agent": "spell-specs-reader"})
            with urllib.request.urlopen(req, timeout=40) as r:
                return r.read().decode("utf-8")
        except Exception as e:  # network hiccup or rate limit: wait and try again
            last = e
            time.sleep(2 + 3 * attempt)
    raise SystemExit(f"could not read {BASE + path}: {last}")


def table(name, build, field, value):
    q = urllib.parse.urlencode({"build": build, f"filter[{field}]": f"exact:{value}"})
    text = fetch(f"/db2/{name}/csv?{q}")
    time.sleep(0.4)                      # be gentle with the site
    return list(csv.DictReader(io.StringIO(text)))


def number(v):
    try:
        f = float(v)
    except (TypeError, ValueError):
        return v
    f = round(f, 4)
    return int(f) if f == int(f) else f


def latest_build():
    builds = json.loads(fetch("/api/builds"))
    rows = builds.get(PRODUCT) or []
    if not rows:
        raise SystemExit(f"no build listed for product {PRODUCT!r} (products: {sorted(builds)})")
    return rows[0]["version"], rows[0].get("created_at", "?"), [r["version"] for r in rows[:6]]


def read_spell(build, spell_id):
    out = {}
    names = table("SpellName", build, "ID", spell_id)
    out["name"] = names[0]["Name_lang"] if names else None
    spell = table("Spell", build, "ID", spell_id)
    if spell:
        out["rank"] = spell[0].get("NameSubtext_lang") or None
        out["description"] = spell[0].get("Description_lang") or None
        out["aura"] = spell[0].get("AuraDescription_lang") or None
    variables = []
    for link in table("SpellXDescriptionVariables", build, "SpellID", spell_id):
        for row in table("SpellDescriptionVariables", build, "ID", link["SpellDescriptionVariablesID"]):
            variables.append(row["Variables"])
    if variables:
        out["variables"] = variables
    misc = table("SpellMisc", build, "SpellID", spell_id)
    if misc and misc[0].get("DurationIndex") not in (None, "", "0"):
        dur = table("SpellDuration", build, "ID", misc[0]["DurationIndex"])
        if dur:
            out["duration_ms"] = {k: number(v) for k, v in dur[0].items() if k != "ID"}
    effects = []
    for row in table("SpellEffect", build, "SpellID", spell_id):
        e = {k: number(row.get(k)) for k in EFFECT_FIELDS}
        effects.append({k: v for k, v in e.items() if v not in (0, "0", None, "")} | {"EffectIndex": e["EffectIndex"]})
    out["effects"] = sorted(effects, key=lambda e: e["EffectIndex"])
    return out


def collect(build):
    specs = {}
    for spell_id, label in SPELLS.items():
        print(f"  reading {label} ({spell_id})", file=sys.stderr)
        specs[str(spell_id)] = read_spell(build, spell_id) | {"label": label}
    return specs


def flatten(node, prefix=""):
    if isinstance(node, dict):
        for k, v in node.items():
            yield from flatten(v, f"{prefix}.{k}" if prefix else str(k))
    elif isinstance(node, list):
        for i, v in enumerate(node):
            yield from flatten(v, f"{prefix}[{i}]")
    else:
        yield prefix, node


def compare(old, new):
    a, b = dict(flatten(old)), dict(flatten(new))
    lines = []
    for key in sorted(set(a) | set(b)):
        if a.get(key) != b.get(key):
            lines.append(f"  {key}\n      was: {a.get(key)!r}\n      now: {b.get(key)!r}")
    return lines


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--build", help="client build to read (default: the latest of the product)")
    ap.add_argument("--save", action="store_true", help="replace the snapshot with what was read")
    args = ap.parse_args()

    if args.build:
        build, when, recent = args.build, "?", []
    else:
        build, when, recent = latest_build()
    print(f"build read: {build} (listed {when}); recent builds: {', '.join(recent) or '?'}")
    specs = {"build": build, "source": f"{BASE}/db2 (product {PRODUCT})", "spells": collect(build)}

    old = None
    if os.path.exists(SNAPSHOT):
        with open(SNAPSHOT, encoding="utf-8") as f:
            old = json.load(f)
    if old is None:
        print("no snapshot yet")
    else:
        print(f"snapshot build: {old.get('build')}")
        changes = compare(old.get("spells", {}), specs["spells"])
        if changes:
            print(f"{len(changes)} difference(s) with the snapshot:")
            print("\n".join(changes))
        else:
            print("no difference with the snapshot")
    if args.save or old is None:
        with open(SNAPSHOT, "w", encoding="utf-8", newline="\n") as f:
            json.dump(specs, f, ensure_ascii=False, indent=1, sort_keys=True)
            f.write("\n")
        print(f"snapshot written: {SNAPSHOT}")


if __name__ == "__main__":
    main()
