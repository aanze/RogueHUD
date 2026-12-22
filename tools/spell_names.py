#!/usr/bin/env python3
"""English and French names of the spells a rogue can hold, for Nightblade.

The game gives a spell's name in the client's language only. When the addon
is set to another language, Nightblade shows its own name instead: this
script writes them all to Nightblade/SpellNames.lua, read from the client's
own data tables (wago.tools, product "wowf"), the same source as
tools/spell_specs.py.

    python tools/spell_names.py                        # latest build
    python tools/spell_names.py --build 1.60.1.71542

Which spells: the rogue's three trees, poisons and lockpicking; weapon,
armor and general abilities a rogue has (Attack, Throw, Shoot Bow...); every
race's abilities; the spell that opens each profession, with Find Herbs,
Find Minerals, Smelting, Disenchant and Basic Campfire. A spell outside
this list keeps the game's name.

Run it again after a patch that adds or renames spells.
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
OUT = os.path.join(HERE, "..", "Nightblade", "SpellNames.lua")

ROGUE = 8                               # class mask: 1 << (class id 4 - 1)
ROGUE_LINES = (38, 39, 253, 40, 633)    # Combat, Subtlety, Assassination, Poisons, Lockpicking
# Skill line categories (SkillLine.CategoryID).
WEAPON, CLASS, ARMOR, SECONDARY, PROFESSION, GENERIC = 6, 7, 8, 9, 11, 12
PROFESSION_EXTRAS = ("Find Herbs", "Find Minerals", "Smelting", "Disenchant", "Basic Campfire")
LANGS = (("en", None), ("fr", "frFR"))  # addon language, client locale of the table


def fetch(path, tries=3):
    last = None
    for attempt in range(tries):
        try:
            req = urllib.request.Request(BASE + path, headers={"User-Agent": "spell-names-reader"})
            with urllib.request.urlopen(req, timeout=120) as r:
                return r.read().decode("utf-8")
        except Exception as e:  # network hiccup or rate limit: wait and try again
            last = e
            time.sleep(2 + 3 * attempt)
    raise SystemExit(f"could not read {BASE + path}: {last}")


def table(name, build, locale=None):
    q = {"build": build}
    if locale:
        q["locale"] = locale
    text = fetch(f"/db2/{name}/csv?{urllib.parse.urlencode(q)}")
    time.sleep(1)                       # be gentle with the site
    return list(csv.DictReader(io.StringIO(text)))


def latest_build():
    builds = json.loads(fetch("/api/builds"))
    rows = builds.get(PRODUCT) or []
    if not rows:
        raise SystemExit(f"no build listed for product {PRODUCT}")
    return rows[0]["version"]


def wanted(lines, abilities, english):
    """Spell ids a rogue can hold, from SkillLineAbility."""
    ids = set()
    for r in abilities:
        line, spell, mask = int(r["SkillLine"]), int(r["Spell"]), int(r["ClassMask"])
        s = lines.get(line)
        if not s:
            continue
        cat, name = int(s["CategoryID"]), s["DisplayName_lang"]
        anyone = mask in (0, -1) or mask & ROGUE
        if line in ROGUE_LINES:
            ok = True
        elif cat in (WEAPON, ARMOR, GENERIC):
            ok = anyone
        elif cat == SECONDARY and "Racial" in name:
            ok = anyone
        elif cat in (SECONDARY, PROFESSION):
            ok = english.get(spell) == name or english.get(spell) in PROFESSION_EXTRAS
        else:
            ok = False
        if ok:
            ids.add(spell)
    return ids


def lua_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--build", help="client build (default: the latest)")
    args = ap.parse_args()
    build = args.build or latest_build()

    lines = {int(r["ID"]): r for r in table("SkillLine", build)}
    abilities = table("SkillLineAbility", build)
    names = {}
    for lang, locale in LANGS:
        names[lang] = {int(r["ID"]): r["Name_lang"] for r in table("SpellName", build, locale)}

    ids = sorted(i for i in wanted(lines, abilities, names["en"])
                 if all(names[lang].get(i) for lang, _ in LANGS))
    # One row per distinct set of names, in English order; the ranks of a spell share it.
    rows = sorted({tuple(names[lang][i] for lang, _ in LANGS) for i in ids})
    index = {row: n + 1 for n, row in enumerate(rows)}

    out = [
        "-- Spell names in the addon's languages, for a client that speaks another",
        "-- one (ns.SpellName in Core.lua). Written by tools/spell_names.py from the",
        f"-- client's data tables, build {build}: do not edit, run the script again.",
        "local _, ns = ...",
        "",
        "ns.SPELL_NAMES = {",
    ]
    for col, (lang, _) in enumerate(LANGS):
        out.append(f"    {lang} = {{")
        for row in rows:
            out.append(f"        {lua_string(row[col])},")
        out.append("    },")
    out.append("    -- spell id (every rank) -> row in the lists above")
    out.append("    id = {")
    line = "       "
    for i in ids:
        cell = f" [{i}]={index[tuple(names[lang][i] for lang, _ in LANGS)]},"
        if len(line) + len(cell) > 110:
            out.append(line)
            line = "       "
        line += cell
    out.append(line)
    out.append("    },")
    out.append("}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    print(f"build {build}: {len(ids)} spell ids, {len(rows)} names -> {os.path.normpath(OUT)}")


if __name__ == "__main__":
    sys.exit(main())
