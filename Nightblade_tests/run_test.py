"""Offline smoke test for Nightblade: loads the addon in TOC order into Lua 5.1
(lupa) against mock.lua and drives scenarios. Fails loudly on any Lua error,
any error routed to the error handler, and any forbidden use of a secret."""
import os
import re
import sys
from lupa import lua51

HERE = os.path.dirname(os.path.abspath(__file__))
ADDON = os.path.join(HERE, "..", "Nightblade")


# Descriptions as the game shows them (2026-12-22).
RUP_REAL = "Finisseur. 1 point : 353 en 12 s 2 points : 451 en 14 s 3 points : 560 en 16 s 4 points : 681 en 18 s 5 points : 812 en 20 s"
GAR_REAL = "Garrotte la cible, infligeant 1177 points de dégâts en 27 s. Vous gagnez 1 point de combo."
DM_REAL = ("Finisseur. Marque la cible pendant 6 s. 1 point : 12 % stockés, 918 au plus 2 points : 24 % stockés, 1502 au plus "
           "3 points : 36 % stockés, 2087 au plus 4 points : 48 % stockés, 2672 au plus 5 points : 60 % stockés, 3257 au plus")


def toc_files():
    files = []
    for line in open(os.path.join(ADDON, "Nightblade.toc"), encoding="utf-8"):
        line = line.strip()
        if line and not line.startswith("#"):
            files.append(line.replace("\\", os.sep))
    return files


class Run:
    def __init__(self, name, **config):
        self.name = name
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        cfg = self.lua.table()
        for k, v in config.items():
            cfg[k] = v
        self.lua.globals().CONFIG = cfg
        self.lua.execute(open(os.path.join(HERE, "mock.lua"), encoding="utf-8").read())
        self.ns = self.lua.table()
        loader = self.lua.eval(
            "function(src, name) local f, err = loadstring(src, '@' .. name) if not f then error(err) end return f end")
        for f in toc_files():
            src = open(os.path.join(ADDON, f), encoding="utf-8").read()
            loader(src, f)("Nightblade", self.ns)
        # Language: the scenarios written before English became the default
        # check French texts; lang="en" runs the addon as shipped.
        lang = config.get("lang", "fr")
        if lang != "en":
            self.ns.langOverride = lang

    def do(self, code):
        self.lua.execute(code)
        self.check()

    def eval(self, expr):
        return self.lua.eval(expr)

    def check(self):
        g = self.lua.globals()
        v = list(g.VIOLATIONS.values())
        e = list(g.ERRORS.values())
        if v or e:
            print(f"[{self.name}] FAILED")
            for x in v:
                print("  VIOLATION:", x)
            for x in e:
                print("  ERROR:", x)
            sys.exit(1)

    def expect(self, expr, label):
        val = self.lua.eval(expr)
        if not val:
            print(f"[{self.name}] FAILED expectation: {label}  ({expr} -> {val})")
            sys.exit(1)

    def chat(self):
        return list(self.lua.globals().CHAT.values())


LOGIN = """
Fire("ADDON_LOADED", "Nightblade")
Fire("PLAYER_LOGIN")
Fire("PLAYER_ENTERING_WORLD")
Fire("SPELLS_CHANGED")
Advance(0.3)
"""


def main_run():
    r = Run("principal", diApi=True)
    r.do(LOGIN)
    C = "RH.modules.Console"
    r.lua.globals().RH = r.ns
    r.expect("RH.built == true", "console built")
    r.expect("RH.modules.Auras.status.bleeds == 'natif' and RH.modules.Auras.status.snd == 'natif'",
             "aura containers made after loading Blizzard_AuraContainer")
    r.expect("PlayerFrame:GetParent() ~= UIParent and TargetFrame:GetParent() ~= UIParent", "Blizzard frames hidden")
    r.expect(f"{C}.foe.alpha == 0", "no target: target side transparent")
    r.expect("NightbladeTargetHealthBar ~= nil and NightbladePlayerHealthBar ~= nil", "named health bars")
    r.expect("NightbladePlayerHealthBar.flash.alpha == 0 and NightbladeTargetHealthBar.flash.alpha == 0 "
             "and NightbladePlayerHealthBar.lowGlow.alpha == 0", "additive layers start invisible (no white bars)")
    r.expect("DI_SOURCES.Nightblade ~= nil", "DoesItDie source registered")
    r.expect(f"select(3, DI_SOURCES.Nightblade('target', 'Target')) == {C}.foe.killSlot",
             "DoesItDie: kill icon slot given, target or not")
    # Health percent is secret even out of combat (measured): the game formats it.
    r.expect(f"{C}.me.hp.pct.text == '<secret>' and {C}.me.hp.pts.text == '<secret>'",
             "player percent and points inside the bar, from hidden values")
    r.expect(f"{C}.me.hp.pct.parent == {C}.me.hp.text and {C}.me.hp.text._level > {C}.me.hp._level",
             "bar texts on a layer above the fill")
    r.expect(f"{C}.me.energy.val.text == '<secret>'", "energy value inside the energy bar")
    r.expect(f"{C}.foe.caps == nil and {C}.foe.ornament.shown == false", "no elite strips; ornament hook hidden")
    r.expect(f"{C}.core.meHp == nil and {C}.core.tgHp == nil", "no numbers beside the bars")
    r.expect(f"{C}.core.slot.alpha == 0", "no suggestion: slot invisible")
    r.do('SlashCmdList.NIGHTBLADE("test")')
    r.expect(f"{C}.foe.rank.text == '' and {C}.foe.emblem.shown == false", "preview: normal mob by default")
    r.do('SlashCmdList.NIGHTBLADE("test rare")')
    r.expect(f"{C}.foe.rank.text == 'RARE' and {C}.foe.emblem.shown == false and {C}.foe.ornament.shown and {C}.foe.ornament.texture:find('orn%-rare$') ~= nil", "preview: rare (ornament, no emblem)")
    r.do('SlashCmdList.NIGHTBLADE("test elite")')
    r.expect(f"{C}.foe.rank.text == 'ÉLITE' and {C}.foe.emblem.shown == false and {C}.foe.ornament.texture:find('orn%-elite$') ~= nil", "preview: elite (ornament)")
    r.expect(f"{C}.core.slot.alpha == 1", "preview shows the slot")
    r.do('Advance(11)')
    r.expect(f"{C}.foe.alpha == 0", "preview ends clean")
    r.expect(f"{C}.core.slot.alpha == 0", "after preview, no suggestion: slot invisible")

    # Target acquired, out of combat.
    r.do('STATE.target = true; Fire("PLAYER_TARGET_CHANGED"); Advance(0.3)')
    r.expect(f"{C}.foe.alpha == 1", "target side shown")
    r.expect(f"{C}.foe.rank.text == 'ÉLITE'", "elite label")
    r.expect(f"{C}.core.slot.alpha == 0 and not RH.modules.Reminders.layers.shank.shown",
             "no opener suggestion out of combat with a hostile target")
    r.expect("select(2, DI_SOURCES.Nightblade('target', 'Target')) == NightbladeTargetHealthBar", "DoesItDie gets target bar")
    r.expect("RH.modules.Reminders and true", "reminders module")

    # Rare classification.
    r.do('STATE.classification = "rare"; Fire("UNIT_CLASSIFICATION_CHANGED", "target")')
    r.expect(f"{C}.foe.rank.text == 'RARE'", "rare label")
    r.do('STATE.classification = "elite"; Fire("UNIT_CLASSIFICATION_CHANGED", "target")')

    # Enter combat: everything believed secret becomes secret.
    r.do("""
inCombat = true
STATE.secretClass = true
Fire("PLAYER_REGEN_DISABLED")
Fire("UNIT_HEALTH", "player"); Fire("UNIT_HEALTH", "target"); Fire("UNIT_MAXHEALTH", "target")
Fire("UNIT_POWER_FREQUENT", "player", "ENERGY")
Fire("UNIT_AURA", "player")
Fire("PLAYER_TARGET_CHANGED")
Fire("UNIT_CLASSIFICATION_CHANGED", "target")
Advance(0.5)
""")
    r.expect(f"{C}.me.state.text == 'EN COMBAT'", "state in combat")
    r.expect(f"{C}.foe.rank.text == ''", "secret classification: no ornament")
    r.expect(f"{C}.core.pips[3].value == 3", "combo pips: readable target count in combat")
    r.expect(f"{C}.foe.name.text == 'Sanglier' and {C}.foe.level.text == '61'", "name and level readable in combat")
    r.expect("RH.modules.Reminders and true", "ok")
    # Shank ready + hostile target -> slot shows Shank.
    r.expect("RH.cd.shank.cooling == false", "shank ready")
    r.expect("RH.modules.Reminders.layers.shank.shown and RH.modules.Reminders.layers.shank.name.shown", "Shank fills the slot")
    r.expect(f"{C}.core.slot.alpha == 1", "slot visible while a suggestion is shown")
    r.expect("not RH.modules.Reminders.bubble.shown", "Kick not in slot without a cast")

    # Casts: Kidney Shot goes on cooldown, then comes back -> pop.
    r.do("""
PlayerCast(8643, true)
Advance(0.3)
""")
    r.expect("RH.cd.kidney.cooling == true", "kidney cooling")
    # Within 1.6 s of the cast an empty cooldown is not trusted (the record wins); after it, ready.
    r.do('STATE.cooldowns[8643] = nil; Advance(1.5)')
    r.expect("RH.cd.kidney.cooling == false", "kidney back")
    r.expect("RH.cd.kidney.why == 'isActive'", "kidney decided by isActive")
    r.expect(f"{C}.core.pops:IsShown() and #RH.modules.Console.core.pops.children > 0", "pops row")
    r.do("Advance(3.5)")

    # Target casting, interruptible flag secret -> Kick tag driven by the game.
    r.do("""
STATE.casting = true
Fire("UNIT_SPELLCAST_START", "target")
Advance(0.3)
""")
    r.expect("RH.cast.active == true", "cast seen")
    r.expect("RH.modules.CastBar.Timing() == 'duration'", "cast timing via duration object")
    r.expect("RH.modules.CastBar.tag.shown and RH.modules.CastBar.tag.alpha == 'fromBoolean'", "kick tag alpha from boolean")
    r.expect("RH.modules.Reminders.bubble.shown and RH.modules.Reminders.bubble.key == 'kick' and RH.modules.Reminders.bubble.alpha == 'fromBoolean'", "Kick bubble above the slot")
    r.expect("RH.modules.Reminders.layers.shank.shown and not RH.modules.Reminders.layers.shank.name.shown", "the slot keeps the attack suggestion (its name gives way to the bubble's)")
    r.expect("RH.modules.Console.core.pops.points[1][2] == RH.modules.Console.core.intr", "pops step aside while the bubble is shown")
    r.do('STATE.cooldowns[1769] = true; Advance(0.3)')
    r.expect("RH.modules.CastBar.tag.shown and RH.modules.CastBar.tag.text.text == 'SORT11286'",
             "kick cooling: the tag names Gouge instead")
    r.do('STATE.cooldowns[1769] = nil; STATE.casting = false; Fire("UNIT_SPELLCAST_STOP", "target"); Advance(0.3)')
    r.expect("RH.cast.active == false and not RH.modules.CastBar.bar.shown", "cast bar hidden")

    # Secret cooldown flags: no crash, state just unknown.
    r.do('STATE.secretFlags = true; Fire("SPELL_UPDATE_COOLDOWN"); Advance(0.3); STATE.secretFlags = false')

    # Slash commands in combat (layout deferred).
    r.do('Slash("largeur 340"); Slash("conseils aucun"); Slash("echelle 1.2"); Slash("position 10 200"); Slash("style ombre"); Slash("test")')
    r.expect("RH.db.width == 340 and RH.db.advice == 'aucun'", "settings stored")

    # Target lost.
    r.do('STATE.target = false; Fire("PLAYER_TARGET_CHANGED"); Advance(0.3)')
    r.expect(f"{C}.foe.alpha == 0", "target side transparent again")

    # Leave combat: deferred layout applies.
    r.do('inCombat = false; STATE.secretClass = false; Fire("PLAYER_REGEN_ENABLED"); Advance(0.3)')
    r.expect(f"{C}.root.width == 340 * 2 + 84 and {C}.core.pips[1].width == 12", "centre after combat (pips keep their size)")
    r.expect(f"not {C}.core.slot.shown", "slot hidden in aucun")

    for cmd in ["", "help", "style", "style lame", "largeur 250", "largeur 999", "conseils rotation", "conseils rappels",
                "echelle 0,8", "echelle 9", "position reset", "position", "reset", "blizzard", "blizzard",
                "rappel", "rappel kidney lancer", "rappel aiguillon off", "rappel inconnu savoir", "rappel kick nimporte",
                "test", "foo"]:
        r.do(f'Slash({cmd!r})')
    r.do("Advance(11)")
    r.expect("RH.db.advice == 'rappels' and RH.db.width == 250", "slash round trip")
    out = "\n".join(r.chat())
    for needed in ["rotation n'existe pas", "/reload", "aperçu pendant 10 secondes"]:
        if needed not in out:
            print("[principal] FAILED: chat lacks", needed)
            sys.exit(1)
    return r


def self_test():
    """The harness itself must catch a forbidden operation even inside pcall."""
    r = Run("auto-test du harnais")
    # Note: Lua 5.1 raises on `secret < 2` without calling __lt (mixed types), so such a
    # comparison errors but is only caught if it is not inside a pcall; == / ~= / truth
    # tests cannot be trapped at all. Those are covered by hand review.
    r.lua.execute("local s = MakeSecret(5); pcall(function() return s + 1 end); pcall(function() return s .. 'x' end)")
    n = len(list(r.lua.globals().VIOLATIONS.values()))
    if n != 2:
        print("[harness] FAILED: secret misuse not recorded", n)
        sys.exit(1)
    r.lua.execute("VIOLATIONS = {}; local f = CreateFrame('Cooldown'); pcall(f.SetCooldown, f, MakeSecret(1), 2)")
    if len(list(r.lua.globals().VIOLATIONS.values())) != 1:
        print("[harness] FAILED: SetCooldown with secret not caught")
        sys.exit(1)


def other_runs():
    # Non-rogue: nothing built, nothing hidden, slash says so.
    r = Run("non-voleur", diApi=True)
    r.do('STATE.class = "MAGE"' + LOGIN + 'Slash("test")')
    r.lua.globals().RH = r.ns
    r.expect("RH.built ~= true and NightbladeConsole == nil", "no console for a mage")
    r.expect("PlayerFrame:GetParent() == UIParent", "Blizzard frames untouched")
    r.expect("DI_SOURCES.Nightblade == nil", "no DoesItDie registration")

    # Missing APIs.
    r = Run("API absentes", noAuraContainer=True, noHealthPercent=True, noCurve=True, noCooldownDuration=True,
            noCastDuration=True)
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.built == true", "built without optional APIs")
    r.expect("RH.modules.Auras.status.bleeds == 'absent' and RH.modules.Auras.status.snd == 'lecture'", "aura fallbacks")
    r.do("""
STATE.target = true; STATE.snd = true
Fire("PLAYER_TARGET_CHANGED"); Fire("UNIT_AURA", "player")
SND_ALPHA_OOC = RH.modules.Auras.sndHolder.icon.alpha
STATE.casting = true; Fire("UNIT_SPELLCAST_START", "target")
inCombat = true; Fire("PLAYER_REGEN_DISABLED")
-- In combat GetPlayerAuraBySpellID returns nothing: the slot must not go dim.
Fire("UNIT_AURA", "player")
SND_ALPHA_COMBAT = RH.modules.Auras.sndHolder.icon.alpha
Fire("UNIT_HEALTH", "target"); Fire("UNIT_HEALTH", "player")
STATE.cooldowns[8643] = true; Advance(0.5); STATE.cooldowns[8643] = nil; Advance(0.5)
STATE.casting = false; Fire("UNIT_SPELLCAST_STOP", "target")
STATE.casting = true; Fire("UNIT_SPELLCAST_START", "target")
Advance(0.3)
TIMING_IN_COMBAT = RH.modules.CastBar.Timing()
inCombat = false; Fire("PLAYER_REGEN_ENABLED"); Slash("test"); Advance(11)
""")
    r.expect("TIMING_IN_COMBAT == 'name'", "cast falls back to name only when timings are secret")
    r.expect("SND_ALPHA_OOC == 1 and SND_ALPHA_COMBAT == 1", "Slice and Dice fallback: no answer in combat leaves the icon lit")
    # Health is secret even out of combat: without UnitHealthPercent nothing can be computed.
    r.expect("RH.modules.Console.foe.hp.pct.text == ''", "no percent invented from hidden health")

    # Login while in combat: build deferred until combat ends, no protected frame in combat.
    r = Run("chargement en combat")
    r.do('inCombat = true' + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.built ~= true", "not built in combat")
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED"); Advance(0.3)')
    r.expect("RH.built == true", "built after combat")

    # A builder fails: the half-built block is hidden, Blizzard frames stay, no "in combat" message.
    r = Run("échec de construction", failFrameType="StatusBar")
    r.lua.execute(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.built ~= true and RH.buildFailed == true", "build failure recorded")
    r.expect("NightbladeConsole ~= nil and NightbladeConsole.shown == false", "partial block hidden")
    r.expect("PlayerFrame:GetParent() == UIParent", "Blizzard frames kept")
    out = "\n".join(r.chat())
    if "en combat au chargement" in out or "erreur à la construction" not in out:
        print("[échec de construction] FAILED: wrong chat message:", out)
        sys.exit(1)
    if not list(r.lua.globals().ERRORS.values()):
        print("[échec de construction] FAILED: build error not reported")
        sys.exit(1)
    if list(r.lua.globals().VIOLATIONS.values()):
        r.check()

    # No target after a kill: GetComboPoints 0 wins over UnitPower's leftover 5 (measured).
    r = Run("points sans cible")
    r.do(LOGIN + 'STATE.powerCP = 5; STATE.target = false; Fire("PLAYER_TARGET_CHANGED"); Advance(0.2)')
    r.lua.globals().RH = r.ns
    r.expect("RH.modules.Console.core.pips[5].value == 0", "no target: 0 combo points shown")

    # GetComboPoints missing: UnitPower carries the count.
    r = Run("sans GetComboPoints")
    r.lua.execute("GetComboPoints = nil; STATE.powerCP = 4")
    r.do(LOGIN + 'inCombat = true; Fire("UNIT_POWER_UPDATE", "player", "COMBO_POINTS")')
    r.lua.globals().RH = r.ns
    r.expect("PlainOf(RH.modules.Console.core.pips[5].value) == 4", "UnitPower fallback")

    # DoesItDie absent: no change.
    r = Run("sans DoesItDie")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.built == true and UsefulPlatesAndTooltips_API == nil", "fine without DoesItDie")


def cooldown_and_aura_runs():
    """Readiness with and without isActive, the cast record, aura buttons and the diagnostics."""
    AUR = "RH.modules.Auras"
    # isActive present (documented 1.60.1 shape), in combat: numbers hidden, flags readable.
    r = Run("recharge avec isActive")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("NightbladeDB.diag and NightbladeDB.diag.apis.GetSpellCooldown == true", "diag: API table recorded")
    r.expect("NightbladeDB.diag.apis.AuraContainerSortMethod == true and NightbladeDB.diag.containers.bleeds.created == true",
             "diag: container status recorded")
    r.expect(f"{AUR}.initCount.bleed == 4 and next({AUR}.initFailed) == nil", "aura buttons styled, sized, icon bound")
    r.expect("RH.BLEED_IDS[1325758] and RH.BLEED_IDS[1316709] and RH.BLEED_IDS[11275] and RH.BLEED_IDS[11290] and RH.BLEED_IDS[16511]",
             "Death Mark (all ranks) with Rupture, Garrote, Hemorrhage")
    r.expect(f"{AUR}.containers.bleeds.frame.groups.nbbleeds.opts.candidateFilters.includeSpellIDs[1325758]",
             "Death Mark id handed to the native bleed group")
    r.expect(f"{AUR}.targetIconSize == 44 and {AUR}.TargetIconSize(250) == 37 and {AUR}.TargetIconSize(340) == 44",
             "4 bleeds + 2 controls fit the column")
    r.expect(f"{AUR}.containers.bleeds.frame.unit == 'target' and {AUR}.containers.bleeds.frame.enabled == true",
             "bleed container watches the target")
    O = f"{AUR}.containers.others.frame"
    r.expect(f"{O}.unit == 'target' and {O}.enabled == true and {O}.points[1][2] == RH.modules.Console.foe.icons"
             f" and {O}.points[1][3] == 'BOTTOMLEFT'", "1.1.0: second row under the target's icons, on the target")
    r.expect(f"{O}.groups.nbmypoisons.filter == 'HARMFUL|PLAYER' and {O}.groups.nbmypoisons.opts.candidateFilters.excludeSpellIDs[1943]"
             f" and {O}.groups.nbmypoisons.opts.candidateFilters.excludeSpellIDs[408]"
             f" and {O}.groups.nbmypoisons.opts.layout.layoutIndex == 1",
             "1.1.0: my poisons first: my debuffs minus bleeds and crowd control")
    r.expect(f"{O}.groups.nbothers.filter == 'HARMFUL' and {O}.groups.nbothers.opts.candidateFilters.isFromPlayerOrPlayerPet == nil"
             f" and {O}.groups.nbothers.opts.candidateFilters.excludeSpellIDs[1943] and {O}.groups.nbothers.opts.candidateFilters.excludeSpellIDs[408]"
             f" and {O}.groups.nbothers.opts.candidateFilters.excludeSpellIDs[2818] and {O}.groups.nbothers.opts.candidateFilters.excludeSpellIDs[11198]"
             f" and not {O}.groups.nbothers.opts.candidateFilters.excludeSpellIDs[7386]"
             f" and {O}.groups.nbothers.opts.layout.layoutIndex == 2",
             "1.1.3: then every other debuff: all harmful minus my bleeds, controls, poisons, Expose Armor (no source filter)")
    r.expect(f"{AUR}.otherIconSize == 26 and {AUR}.OtherIconSize(250) == 22 and {O}.groups.nbothers.buttons[1].width == 26"
             f" and {AUR}.initCount.poison == 3 and {AUR}.initCount.other == 7 and next({AUR}.initFailed) == nil",
             "1.1.0: ten small icons across the column, styled")
    r.do("NightbladeDB.foePoisons = false; RH.Apply.targetDebuffs()")
    r.expect(f"{O}.groups.nbmypoisons.enabled == false and {O}.groups.nbothers.enabled == true and {O}.enabled == true",
             "1.1.0: poisons can be turned off")
    r.do("NightbladeDB.foeOthers = false; RH.Apply.targetDebuffs()")
    r.expect(f"{O}.enabled == false and {O}.shown == false", "1.1.0: both off: the row is gone")
    r.do("NightbladeDB.foeOthers = true; NightbladeDB.foePoisons = true; RH.Apply.targetDebuffs()")
    r.do("""STATE.target = true; STATE.targetAuras = { { spellId = 7386, isFromPlayerOrPlayerPet = false, sourceUnit = "party1" },
        { spellId = 2818, isFromPlayerOrPlayerPet = true, sourceUnit = "player" } }; Fire("PLAYER_TARGET_CHANGED"); Advance(0.5)""")
    TD = "NightbladeDB.diag.targetDebuffs[#NightbladeDB.diag.targetDebuffs]"
    r.expect(f"{TD}.reason == 'target' and #{TD}.auras == 2 and {TD}.auras[1].id == 7386 and {TD}.auras[1].mine == false"
             f" and {TD}.auras[1].src == 'party1' and {TD}.rows.nbothers.on == true and {TD}.rows.container.enabled == true",
             "1.1.2: out of combat, the target's debuffs and the second row are journaled")
    r.do("STATE.target = nil; STATE.targetAuras = nil; Fire('PLAYER_TARGET_CHANGED'); Advance(0.5)")
    r.do("""
STATE.target = true; Fire("PLAYER_TARGET_CHANGED")
inCombat = true; Fire("PLAYER_REGEN_DISABLED"); Advance(0.3)
local f = RH.modules.Auras.containers.bleeds.frame
REF0 = f.refreshes
Fire("UNIT_AURA", "target"); Advance(2); Fire("UNIT_AURA", "target")
""")
    r.expect("RH.modules.Auras.containers.bleeds.frame.refreshes >= REF0 + 2", "target UNIT_AURA refreshes the container")
    r.expect("RH.modules.Auras.containers.others.frame.refreshes >= 3", "1.1.0: the second row refreshes with the target")
    r.expect("#NightbladeDB.diag.aura > 0", "diag: aura snapshot on target UNIT_AURA")
    r.expect("RH.cd.shank.cooling == false and RH.modules.Reminders.layers.shank.shown", "shank suggested")
    r.do("""
PlayerCast(1329549, true)
Advance(0.3)
""")
    r.expect("RH.cd.shank.cooling == true and not RH.modules.Reminders.layers.shank.shown and RH.modules.Reminders.layers.ghostly.shown",
             "shank used: Ghostly Strike, next in the order, takes the slot")
    r.do("RH.db.reminders.ghostly = 'savoir'; RH.modules.Reminders.UpdateSlot()")
    r.expect("RH.modules.Console.core.slot.alpha == 0", "nothing suggested: slot invisible in combat")
    r.do("Advance(5)")
    r.expect("RH.cd.shank.cooling == true and RH.cd.shank.why == 'isActive'", "still cooling while isActive (no isOnGCD field)")
    # Another spell starts the global cooldown: Kick (ready) reads isOnGCD = true and stays
    # ready, Shank (own cooldown, no isOnGCD field) stays cooling.
    r.do("PlayerCast(11286, false); Advance(0.3)")
    r.expect("RH.cd.kick.cooling == false and RH.cd.kick.why == 'isOnGCD'", "GCD-only reading counts as ready")
    r.expect("RH.cd.shank.cooling == true", "own cooldown not mistaken for the GCD")
    r.do("Advance(1.5)")
    r.do("STATE.cooldowns[1329549] = nil; Advance(0.3)")
    r.expect("RH.cd.shank.cooling == false and RH.cd.shank.why == 'isActive'", "shank ready again from isActive")
    r.expect("RH.modules.Reminders.layers.shank.shown and RH.modules.Console.core.slot.alpha == 1", "shank suggested again")
    r.expect("RH.cd.shank.learned ~= nil and RH.cd.shank.learned < 10", "shorter cooldown learned")
    # Diagnostics: cast followed with snapshots, secret fields stored as 'secret'-tagged strings.
    r.expect("""(function()
        local cast, snaps, flips = false, 0, 0
        for _, e in ipairs(NightbladeDB.diag.cd) do
            if e.ev == 'cast' and e.key == 'shank' then cast = true end
            if e.ev == 'cd' and e.key == 'shank' and e.phase ~= 'build' then
                snaps = snaps + 1
                if type(e.byId) ~= 'table' or e.byId.startTime ~= 'number secret' or e.byId.isActive == nil then return false end
            end
            if e.ev == 'flip' and e.key == 'shank' then flips = flips + 1 end
        end
        return cast and snaps >= 3 and flips >= 2
    end)()""", "diag: shank cast, timed snapshots, flips")
    r.expect("""(function()
        local function clean(t)
            for k, v in pairs(t) do
                if issecretvalue(v) or issecretvalue(k) then return false end
                if type(v) == 'table' and not clean(v) then return false end
            end
            return true
        end
        return clean(NightbladeDB.diag)
    end)()""", "diag holds no secret value")
    r.do('Slash("diag")')
    out = "\n".join(r.chat())
    if "diagnostic :" not in out:
        print("[recharge avec isActive] FAILED: /nb diag printed nothing")
        sys.exit(1)

    # isActive absent: hidden numbers in combat, only our cast record can tell.
    r = Run("recharge sans isActive")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.do("""
STATE.noFlags = true
STATE.target = true; Fire("PLAYER_TARGET_CHANGED")
inCombat = true; Fire("PLAYER_REGEN_DISABLED"); Advance(0.3)
""")
    r.expect("RH.cd.shank.cooling == false", "ready without any readable signal")
    r.do("""
PlayerCast(8643, true)
Advance(0.3)
""")
    r.expect("RH.cd.kidney.cooling == true and RH.cd.kidney.why == 'cast'", "kidney cooling from the cast record")
    r.do("Advance(10)")
    r.expect("RH.cd.kidney.cooling == true", "record still running at 10 s")
    r.do("STATE.cooldowns[8643] = nil; Advance(10.5)")
    r.expect("RH.cd.kidney.cooling == false", "kidney ready when the record ends")
    r.expect("RH.modules.Console.core.pops:IsShown()", "ready pop shown")
    # Out of combat the numbers decide (readable), and a GCD-only duration counts as ready.
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED"); STATE.cooldowns[1857] = true; Advance(0.3)')
    r.expect("RH.cd.vanish.cooling == true and RH.cd.vanish.why == 'numbers'", "readable numbers out of combat")
    r.do("STATE.cooldowns[1857] = nil; Advance(0.3)")
    r.expect("RH.cd.vanish.cooling == false", "vanish back")


def cast_runs():
    """Kick suggestion on enemy casts, interrupt animation, preview, cast diagnostics."""
    CB = "RH.modules.CastBar"
    R = "RH.modules.Reminders"
    r = Run("incantations ennemies")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    # Target already casting when it gets targeted, in combat (cast info secret).
    r.do("""
inCombat = true; Fire("PLAYER_REGEN_DISABLED")
STATE.casting = true
STATE.target = true; Fire("PLAYER_TARGET_CHANGED"); Advance(0.3)
""")
    r.expect("RH.cast.active == true", "cast seen on target change")
    r.expect(f"{R}.bubble.shown and {R}.bubble.key == 'kick'", "Kick suggested for a cast already running")
    r.expect(f"{CB}.tag.shown", "Coup de pied tag shown")
    # Kick state unknown (hidden readings): still suggested.
    r.do("RH.cd.kick.cooling = nil; RH.modules.Reminders.UpdateSlot(); RH.modules.CastBar.UpdateKick()")
    r.expect(f"{R}.bubble.key == 'kick' and {CB}.tag.shown", "unknown Kick state counts as ready")
    r.do("Advance(0.3)")
    # Interrupted: frozen, blood colour, text, fades out.
    r.do("""
STATE.casting = false
Fire("UNIT_SPELLCAST_INTERRUPTED", "target")
Fire("UNIT_SPELLCAST_STOP", "target")
Advance(0.1)
""")
    r.expect(f"{CB}.interrupted == true and {CB}.bar.shown and RH.modules.CastBar.bar.alpha < 1", "interrupt: bar fading")
    r.expect(f"(function() for _, c in ipairs({CB}.bar.children) do if c.text == 'INTERROMPU' then return true end end end)()",
             "interrupt: INTERROMPU text")
    r.expect(f"not {R}.bubble.shown and not {CB}.tag.shown", "no Kick suggestion after the interrupt")
    r.do("Advance(0.7)")
    r.expect(f"not {CB}.bar.shown and {CB}.interrupted == false and {CB}.bar.alpha == 1", "interrupt fade done")
    # A cast that ends normally just disappears.
    r.do("""
STATE.casting = true; Fire("UNIT_SPELLCAST_START", "target"); Advance(0.2)
STATE.casting = false; Fire("UNIT_SPELLCAST_STOP", "target")
""")
    r.expect(f"not {CB}.bar.shown and {CB}.interrupted == false", "normal end: no effect")
    r.expect("#NightbladeDB.diag.cast > 0 and NightbladeDB.diag.cast[1].casting ~= nil", "diag: cast returns recorded")
    r.expect("""(function()
        for _, e in ipairs(NightbladeDB.diag.cast) do
            if type(e.casting) == 'table' and e.casting['8 notInterruptible'] == 'boolean secret' then return true end
        end
    end)()""", "diag: notInterruptible recorded as secret in combat")
    # Preview: cast with tag, interrupted after 4 s, then clean.
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED"); Slash("test")')
    r.expect(f"{CB}.bar.shown and {CB}.tag.shown", "preview: cast bar with tag")
    r.do("Advance(4.2)")
    r.expect(f"{CB}.interrupted == true", "preview: interrupt effect")
    r.do("Advance(7)")
    r.expect(f"not {CB}.bar.shown and {CB}.interrupted == false", "preview ends clean")


def target_power_runs():
    """1.11.0: the target's resource under its health bar."""
    C = "RH.modules.Console"
    P = f"{C}.foe.power"
    r = Run("ressource de la cible")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"RH.db.targetPower == true and {P}.shown == false and {P}.ghost.shown == false", "on by default; nothing without a target")
    r.expect("RH.LOCALES.fr[\"Target's mana, rage or energy under its health\"] == 'Mana, rage ou énergie de la cible sous sa vie' "
             "and RH.modules.Options ~= nil", "the option's French text")
    # A caster: mana, amount and maximum hidden. The bar gets both as they come.
    r.do("STATE.tPower = 0; STATE.tPowerValue = 40; STATE.target = true; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect(f"{P}.shown and {P}.ghost.shown and {P}.kind == 'mana' and PlainOf({P}.value) == 40 and PlainOf({P}.max) == 100",
             "mana target: bar shown in the mana colours, raw amount and maximum handed to the bar")
    r.expect(f"issecretvalue({P}.value) and {P}.val.text == '<secret>'", "mana reads as the game's percent (hidden value to the text)")
    r.expect("NightbladeDB.diag.targetPower[1].type == 'number=0' and NightbladeDB.diag.targetPower[1].value == 'secret' "
             "and NightbladeDB.diag.targetPower[1].max == 'secret' and NightbladeDB.diag.targetPower[1].percent == 'secret' "
             "and NightbladeDB.diag.targetPower[1].state == 'rest' and NightbladeDB.diag.targetPower[1].shown == true",
             "journal: what the game answered for the target's resource")
    # In combat: the event moves the bar; so does the 10 Hz refresh when no event comes.
    r.do("inCombat = true; Fire('PLAYER_REGEN_DISABLED'); STATE.tPowerValue = 30; Fire('UNIT_POWER_UPDATE', 'target'); N1 = #NightbladeDB.diag.targetPower")
    r.expect(f"PlainOf({P}.value) == 30 and NightbladeDB.diag.targetPowerEvents.UNIT_POWER_UPDATE == 1 and N1 == 2",
             "in combat: the event moves the bar; counted; one more journal line (combat)")
    r.do("STATE.tPowerValue = 20; Advance(0.3)")
    r.expect(f"PlainOf({P}.value) == 20 and #NightbladeDB.diag.targetPower == 2", "no event: the periodic refresh moves the bar, nothing more in the journal")
    r.do("MM = RH.modules.Console.foe.power.mmCount; STATE.tPowerValue = 10; Fire('UNIT_POWER_UPDATE', 'target')")
    r.expect(f"{P}.mmCount == MM", "same target, hidden maximum: the range is not laid again on every event (smooth movement)")
    r.do("STATE.tPowerMax = 200; Fire('UNIT_MAXPOWER', 'target')")
    r.expect(f"PlainOf({P}.max) == 200", "a new maximum is taken")
    # A druid shifting: rage, points instead of a percent.
    r.do("STATE.tPower = 1; STATE.tPowerValue = 35; Fire('UNIT_DISPLAYPOWER', 'target')")
    r.expect(f"{P}.kind == 'rage' and PlainOf({P}.value) == 35 and {P}.val.text == '<secret>'", "another kind: rage colours, points")
    r.do("inCombat = false; Fire('PLAYER_REGEN_ENABLED')")
    # A target with no resource, where the game shows the maximum: no bar.
    r.do("STATE.plainTargetPowerMax = true; STATE.tPowerMax = 0; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect(f"{P}.shown == false and {P}.ghost.shown == false and {P}.val.text == ''", "readable maximum of 0: the bar goes")
    # Readable amount and maximum, no percent function: computed here.
    r.do("STATE.tPower = 0; STATE.tPowerMax = 80; STATE.tPowerValue = 20; STATE.plainTargetPower = true; UnitPowerPercent = nil; "
         "Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect(f"{P}.shown and {P}.kind == 'mana' and {P}.val.text == '25%'", "readable values without the percent function: computed")
    # A kind we do not know: a neutral bar with points.
    r.do("STATE.tPower = 6; STATE.tPowerValue = 12; Fire('UNIT_DISPLAYPOWER', 'target')")
    r.expect(f"{P}.kind == 'power' and {P}.val.text == '12'", "unknown kind: neutral colours, points")
    # Kind not readable at all: still a bar.
    r.do("STATE.tPower = 'secret'; STATE.plainTargetPower = false; STATE.plainTargetPowerMax = false; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect(f"{P}.shown and {P}.kind == 'power' and issecretvalue({P}.value)", "hidden kind: neutral bar filled all the same")
    # No target.
    r.do("STATE.target = false; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect(f"{P}.shown == false and {P}.ghost.shown == false", "no target: no bar")
    # Preview.
    r.do('Slash("test")')
    r.expect(f"{P}.shown and {P}.kind == 'mana' and {P}.val.text == '48%' and {P}.value == 48", "preview: a sample mana bar")
    r.do("Advance(11)")
    r.expect(f"{P}.shown == false", "preview over: back to the real state")
    # Turned off in the options.
    r.do("STATE.tPower = 0; STATE.target = true; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect(f"{P}.shown", "a target again")
    r.do("RH.db.targetPower = false; RH.Apply.layout(); Advance(0.3)")
    r.expect(f"{P}.shown == false and {P}.ghost.shown == false", "option off: no bar, and the refresh does not bring it back")

    # Ember skin: the resource keeps its own colours (no fall back to the energy gold).
    r = Run("ressource de la cible, braise")
    r.do("NightbladeDB = { skin = 'braise' }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.do("STATE.tPower = 0; STATE.target = true; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect(f"{P}.shown and math.abs({P}.color[3] - 0xd9 / 255) < 0.001", "ember skin: mana stays blue")


def friendly_target_runs():
    """1.12.0: the health bar of a target we cannot attack is green, as our own."""
    C = "RH.modules.Console"
    F, ME = f"{C}.foe.hp", f"{C}.me.hp"
    same = f"{F}.color[1] == {ME}.color[1] and {F}.color[2] == {ME}.color[2] and {F}.color[3] == {ME}.color[3]"
    for skin in ("satin", "braise"):
        r = Run(f"cible alliée, {skin}")
        r.do(f"NightbladeDB = {{ skin = '{skin}' }}" + LOGIN)
        r.lua.globals().RH = r.ns
        r.expect(f"{F}.kind == 'foeHp' and not ({same})", "no target yet: the bar is the foe's red")
        r.do("STATE.hostile = false; STATE.target = true; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
        r.expect(f"{F}.kind == 'friendHp' and {same}", "a target we cannot attack: the green of our own bar")
        r.expect("RH.HostileTarget() == false", "and it is not a hostile target for the rest of the addon")
        r.do("STATE.hostile = true; Fire('UNIT_FACTION', 'target')")
        r.expect(f"{F}.kind == 'foeHp' and not ({same})", "a duel starts: the same target turns red")
        r.do("inCombat = true; Fire('PLAYER_REGEN_DISABLED'); STATE.hostile = false; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
        r.expect(f"{F}.kind == 'friendHp' and {same}", "in combat, an ally targeted: green, nothing refused by the game")
        r.do("STATE.hostile = 'secret'; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
        r.expect(f"{F}.kind == 'foeHp'", "the game hides whether we can attack: red is kept")
        r.do("inCombat = false; Fire('PLAYER_REGEN_ENABLED'); STATE.hostile = false; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
        r.do('Slash("test")')
        r.expect(f"{F}.kind == 'foeHp'", "preview: the sample target is a foe")
        r.do("Advance(11)")
        r.expect(f"{F}.kind == 'friendHp' and {same}", "preview over: the ally's green is back")
        r.do("STATE.target = false; Fire('PLAYER_TARGET_CHANGED'); STATE.hostile = true; STATE.target = true; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
        r.expect(f"{F}.kind == 'foeHp' and not ({same})", "a foe next: red again")


def batch2_runs():
    """0.2: bar heights and rows, texts inside bars, dressings, trailing slice,
    heal flash, player cast bar, interrupt choice, no opener suggestion."""
    C = "RH.modules.Console"
    # Rows for 20 / 28 / 40, with and without the player cast row.
    for h in (20, 28, 40):
        r = Run(f"hauteur {h}")
        r.do(LOGIN + f'Slash("hauteur {h}")')
        r.lua.globals().RH = r.ns
        sub = -(22 + h + 6)
        pc = sub - 16 - 4
        icons = pc - 12 - 6
        r.expect(f"{C}.me.hp.height == {h} and {C}.foe.hp.height == {h}", f"health bars {h} px")
        r.expect(f"PointY({C}.me.hp) == -22 and PointY({C}.me.energy) == {sub} and {C}.me.energy.height == 16",
                 f"energy row under a {h} px bar")
        r.expect(f"PointY({C}.foe.power) == {sub} and {C}.foe.power.height == 16", "1.11.0 target resource row level with energy")
        r.expect(f"PointY({C}.foe.castRow) == {pc} and {C}.foe.castRow.height == 12 and RH.modules.CastBar.fontSize == 11",
                 "1.11.0 target cast row one row down, level with the player's, 12 high, smaller text")
        r.expect(f"PointY({C}.me.castRow) == {pc} and {C}.me.castRow.height == 12", "player cast row under energy")
        r.expect(f"PointY({C}.me.icons) == {icons} and PointY({C}.foe.icons) == {icons}", "icon rows moved down")
        r.expect(f"{C}.root.height == {-icons + 44}", "block height follows the rows")
        r.do('Slash("incantation")')
        r.expect(f"PointY({C}.me.icons) == {icons} and PointY({C}.foe.castRow) == {pc} and {C}.me.castRow.shown == false",
                 "1.11.0 player cast bar off: the low row stays for the target's cast bar")
        r.do('RH.db.targetPower = false; RH.Apply.layout()')
        r.expect(f"PointY({C}.me.icons) == {sub - 16 - 6} and PointY({C}.foe.icons) == {sub - 16 - 6}", "no low row when both are turned off")
        r.expect(f"PointY({C}.foe.castRow) == {sub} and {C}.foe.castRow.height == 16 and RH.modules.CastBar.fontSize == 12 "
                 f"and {C}.foe.power.shown == false and {C}.foe.power.ghost.shown == false",
                 "target resource off: its cast bar back under the health bar, 16 high, no resource bar")
        r.expect("PlayerCastingBarFrame.showCastbar == true and RH.modules.PlayerCast.blizzard == 'untouched'",
                 "Blizzard player cast bar given back")
    r.expect(f"{C}.root.width == 300 * 2 + 84", "tight centre column: slot 68 + margins")

    r = Run("barres 0.2")
    r.do("NightbladeDB = { style = 'lame', width = 300 }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.db.skin == 'satin' and RH.db.style == nil and RH.db.barHeight == 28 and RH.db.playerCast == true",
             "old style migrated to satin, new defaults")
    # 0.11.8: clicks on our health bars (the game's player frame is hidden): target / unit menu.
    r.expect("NightbladePlayerClick.attrs.unit == 'player' and NightbladePlayerClick.attrs['*type2'] == 'togglemenu' "
             "and NightbladePlayerClick.attrs['*type1'] == 'target' and NightbladeTargetClick.attrs.unit == 'target' "
             "and UNITWATCH[1] == NightbladeTargetClick and NightbladePlayerClick.allPoints == RH.modules.Console.me.hp and NightbladeTargetClick.allPoints == RH.modules.Console.foe.hp",
             "secure unit buttons over our health bars, target one shown by the game while a target exists")
    r.expect("RH.modules.Console.me.hp.height == 28", "default 28 px")
    r.expect("PlayerCastingBarFrame.showCastbar == false and RH.modules.PlayerCast.blizzard == 'off'",
             "Blizzard player cast bar switched off out of combat")
    # The game turns it back on (a profession window closing): off again next frame, journaled.
    r.do("PlayerCastingBarFrame:SetAndUpdateShowCastbar(true); Advance(0.1)")
    r.expect("PlayerCastingBarFrame.showCastbar == false and RH.modules.PlayerCast.blizzard == 'off' "
             "and RH.modules.PlayerCast.reenabled == 1 and #NightbladeDB.diag.castBar == 1",
             "game's own re-enable undone on the next frame")
    r.expect(f"{C}.me.hp.fill.gradient == 'VERTICAL' and {C}.me.hp.hiLine.shown and not {C}.me.hp.spark.shown",
             "satin: vertical gradient, highlight line, no white edge glow")
    r.expect(f"{C}.me.hp.pct.width == nil and {C}.me.hp.pts.width == nil", "no fixed-width text boxes")
    r.do('Slash("habillage lame")')
    r.expect(f"{C}.me.hp.skin == 'lame' and {C}.me.hp.fill.gradient == 'HORIZONTAL' and {C}.me.hp.spark.width == 26 and {C}.me.hp.sparkCore.shown",
             "lame applied live out of combat")
    r.do('Slash("habillage aplat")')
    r.expect(f"{C}.me.hp.skin == 'aplat' and {C}.me.hp.fill.gradient == nil and not {C}.me.hp.spark.shown", "hidden flat look")
    r.do('Slash("habillage satin")')
    r.do("""
STATE.target = true; Fire("PLAYER_TARGET_CHANGED"); Advance(0.2)
SNAP_INTERP = RH.modules.Console.foe.hp.interp
inCombat = true; Fire("PLAYER_REGEN_DISABLED"); Advance(0.2)
Slash("habillage braise")
SKIN_IN_COMBAT = RH.modules.Console.me.hp.skin
""")
    r.expect("SNAP_INTERP == nil", "new target: bar set without glide")
    r.expect("SKIN_IN_COMBAT == 'satin'", "skin change deferred in combat")
    # Damage: the bar glides, the trailing slice follows later with the same raw value.
    r.do("""
Fire("UNIT_HEALTH", "target")
local bar = RH.modules.Console.foe.hp
V1 = bar.value
GHOST_EARLY = rawequal(bar.ghost.value, V1)
Advance(0.6)
GHOST_LATE = rawequal(bar.ghost.value, V1)
""")
    r.expect(f"issecretvalue(V1) and {C}.foe.hp.interp == 1", "health set with ExponentialEaseOut")
    r.expect("GHOST_EARLY == false and GHOST_LATE == true", "trailing slice gets the delayed value")
    r.expect(f"{C}.foe.hp.pct.text == '<secret>' and {C}.foe.hp.pts.text == '<secret>'", "target texts in combat")
    # Healing flash from UNIT_COMBAT's readable action.
    r.do('Fire("UNIT_COMBAT", "player", "HEAL", "", MakeSecret(120), 1); Advance(0.05)')
    r.expect(f"{C}.me.hp.flash.alpha > 0", "heal flash")
    r.do("Advance(0.5)")
    r.expect(f"{C}.me.hp.flash.alpha == 0", "heal flash over")
    r.do('Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(120), 1)')
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED"); Advance(0.2)')
    r.expect(f"{C}.me.hp.skin == 'braise' and {C}.me.hp.lowFrame.shown and issecretvalue({C}.me.hp.lowGlow.alpha)",
             "braise after combat; low glow alpha straight from the game")
    # Player cast bar.
    r.do('STATE.playerChannel = true; Fire("UNIT_SPELLCAST_CHANNEL_START", "player"); Advance(0.2)')
    r.expect(f"{C}.me.castRow.alpha == 1 and RH.modules.PlayerCast.label.text == 'Cannibalisme' and RH.modules.PlayerCast.timing == 'duration'",
             "own channel shown in the block")
    r.do('inCombat = true; Fire("PLAYER_REGEN_DISABLED"); STATE.playerChannel = false; STATE.playerCasting = true; Fire("UNIT_SPELLCAST_START", "player"); Advance(0.2)')
    r.expect("issecretvalue(RH.modules.PlayerCast.label.text)", "cast name handed over hidden in combat")
    r.do('STATE.playerCasting = false; Fire("UNIT_SPELLCAST_STOP", "player"); Advance(0.1)')
    r.expect(f"{C}.me.castRow.alpha == 0", "cast bar gone when the cast ends")
    r.do('Slash("incantation")')       # in combat: deferred, no protected call
    r.expect("PlayerCastingBarFrame.showCastbar == false", "Blizzard bar untouched in combat")
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED"); Advance(0.1)')
    r.expect("PlayerCastingBarFrame.showCastbar == true", "Blizzard bar back after combat")
    # Crafting several in a row (0.11.2): "60 restants" and the whole series' time left.
    r.do('Slash("incantation"); Advance(0.1)')
    r.do('C_TradeSkillUI = C_TradeSkillUI or {}; C_TradeSkillUI.GetRemainingRecasts = function() return 60 end; '
         'STATE.playerCasting = true; Fire("UNIT_SPELLCAST_START", "player"); Advance(1)')
    r.expect("RH.modules.PlayerCast.count.text == '60 restants' and RH.modules.PlayerCast.time.text == '2:59'",
             "craft series: count and time left for all of them")
    r.do('STATE.playerCasting = false; Fire("UNIT_SPELLCAST_STOP", "player"); Advance(0.1)')
    r.expect("RH.modules.PlayerCast.count.text == '' and RH.modules.PlayerCast.series == nil", "series cleared when the cast ends")
    r.do('C_TradeSkillUI.GetRemainingRecasts = function() return 1 end; STATE.playerCasting = true; '
         'Fire("UNIT_SPELLCAST_START", "player"); Advance(0.2)')
    r.expect("RH.modules.PlayerCast.count.text == '' and RH.modules.PlayerCast.series == nil", "a single craft: no count")
    r.do('C_TradeSkillUI.GetRemainingRecasts = nil; STATE.playerCasting = false; Fire("UNIT_SPELLCAST_STOP", "player"); Advance(0.1)')

    # Interrupt choice.
    R = "RH.modules.Reminders"
    r = Run("interruptions")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.do("""
STATE.target = true; Fire("PLAYER_TARGET_CHANGED")
inCombat = true; Fire("PLAYER_REGEN_DISABLED")
STATE.casting = true; Fire("UNIT_SPELLCAST_START", "target"); Advance(0.3)
""")
    r.expect(f"{R}.interrupt == 'kick' and {R}.bubble.key == 'kick' and {R}.bubble.urgent", "Kick ready: Kick")
    r.expect("RH.modules.CastBar.tag.shown and RH.modules.CastBar.tag.text.text == 'SORT1769'", "tag names Kick")
    r.do("STATE.cooldowns[1769] = true; Advance(0.3)")
    r.expect(f"{R}.interrupt == 'gouge' and {R}.bubble.key == 'gouge'", "Kick cooling: Gouge")
    r.do("STATE.unusable = { [11286] = true }; Advance(0.2)")
    r.expect(f"{R}.interrupt == 'kidney'", "Gouge unusable (energy): Kidney Shot")
    r.do("STATE.unusable = nil; STATE.cooldowns[11286] = true; STATE.targetCP = 2; Advance(0.3)")
    r.expect(f"{R}.interrupt == 'kidney' and {R}.bubble.key == 'kidney'", "Kick and Gouge cooling, combo points: Kidney Shot")
    r.do("STATE.targetCP = 0; Advance(0.2)")
    r.expect(f"{R}.interrupt == 'none' and {R}.bubble.key == 'none' and {R}.bubble.trio.shown and {R}.bubble.trio.count == 3 and not {R}.bubble.urgent", "nothing ready: triple icon")
    r.expect(f"{R}.bubble.trio.icons[1].alpha == 0.45 and not RH.modules.CastBar.tag.shown", "triple dimmed, tag hidden")
    r.expect(f"{R}.layers.shank.shown", "Shank stays in the slot during the trio state")
    r.do("STATE.cooldowns[1769] = nil; Advance(0.3)")
    r.expect(f"{R}.interrupt == 'kick' and {R}.bubble.key == 'kick' and not {R}.bubble.trio.shown", "Kick back mid-cast: Kick")
    r.do('STATE.casting = false; Fire("UNIT_SPELLCAST_STOP", "target"); Advance(0.2)')
    r.expect(f"{R}.interrupt == nil and not {R}.bubble.shown", "cast end clears")
    r.expect(f"{R}.layers.shank.shown", "Shank suggested in combat")
    r.do("STATE.stealthed = true; Advance(0.2)")
    r.expect(f"not {R}.layers.shank.shown", "nothing while stealthed")
    r.do('STATE.stealthed = false; STATE.casting = true; STATE.notInt = true; Fire("UNIT_SPELLCAST_START", "target"); Advance(0.2)')
    r.expect(f"{R}.bubble.alpha == 'fromBoolean'", "hidden notInterruptible: the game sets the opacity")
    # Diagnostics added in 0.2.
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED"); Advance(0.5)')
    r.expect("NightbladeDB.diag.castEventCounts['UNIT_SPELLCAST_START:combat'] ~= nil", "diag: target cast events counted")
    r.do("""Fire("UNIT_AURA", "target", { isFullUpdate = false, addedAuras = { { spellId = 1325758, isFromPlayerOrPlayerPet = true, isHarmful = true } } })""")
    r.expect("NightbladeDB.diag.debuffIds[1325758] and NightbladeDB.diag.debuffIds[1325758].bleedGroup == true",
             "diag: debuff id read from the readable UNIT_AURA payload")


def combo_runs():
    """Combo point colour code and the flash on reaching 5."""
    C = "RH.modules.Console"
    r = Run("points de combo")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.do('STATE.target = true; inCombat = true; Fire("PLAYER_REGEN_DISABLED"); Fire("PLAYER_TARGET_CHANGED")')
    def cp(n):
        r.do(f'STATE.targetCP = {n}; Fire("UNIT_POWER_UPDATE", "player", "COMBO_POINTS"); Advance(0.1)')
    cp(3)
    r.expect(f"{C}.core.comboColor == {C}.COMBO_COLORS.base", "3 points: gold")
    cp(4)
    r.expect(f"{C}.core.comboColor == {C}.COMBO_COLORS.four", "4 points: amber")
    r.expect(f"({C}.core.ding.count or 0) == 0", "no flash at 4")
    cp(5)
    r.expect(f"{C}.core.comboColor == {C}.COMBO_COLORS.five and {C}.core.ding.count == 1 and {C}.core.ding.shown",
             "5 points: red and one flash")
    r.do("Advance(0.4)")
    r.expect(f"not {C}.core.ding.shown and {C}.core.ding.alpha == 0", "flash fades in about 0.35 s")
    cp(5)
    r.do("Advance(1)")
    r.expect(f"{C}.core.ding.count == 1", "no replay while staying at 5")
    cp(2)
    r.expect(f"{C}.core.comboColor == {C}.COMBO_COLORS.base", "back to gold")
    cp(5)
    r.expect(f"{C}.core.ding.count == 2", "flash again when 5 is reached again")
    # Hidden count: fill only, colours unchanged.
    r.do("""GetComboPoints = function() return MakeSecret(1) end
Fire("UNIT_POWER_UPDATE", "player", "COMBO_POINTS"); Advance(0.1)""")
    r.expect(f"{C}.core.comboColor == {C}.COMBO_COLORS.five and issecretvalue({C}.core.pips[1].value)",
             "secret count: colours left as they are")
    # Turned off: gold only, no flash.
    r.do("""GetComboPoints = function() return STATE.target and STATE.targetCP or 0 end
RH.db.comboColors = false""")
    cp(1)
    cp(5)
    r.expect(f"{C}.core.comboColor == {C}.COMBO_COLORS.base and {C}.core.ding.count == 2", "comboColors off: no code, no flash")


def batch3_runs():
    """0.3: offsets and edit mode, settings window, DoesItDie helper, minimap button."""
    C = "RH.modules.Console"
    E = "RH.modules.Edit"
    r = Run("positions", settingsApi=True)
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("SETTINGS_REG and SETTINGS_REG.name == 'Nightblade'", "category registered in the game's options")
    # Offsets: saved, applied, children follow their parent.
    r.do(f'{E}.SetOffset("pops", 10, -5); {E}.SetOffset("player", 15, 0); {E}.SetOffset("block", 20, 4)')
    r.expect("RH.db.offsets.pops[1] == 10 and RH.db.offsets.pops[2] == -5", "offset saved")
    r.expect(f"{C}.core.pops.points[1][4] == 10 and {C}.core.pops.points[1][5] == 33", "offset applied from the default anchor")
    r.expect(f"{C}.me.points[1][4] == 15 and {C}.me.icons.points[1][2] == {C}.me and {C}.me.icons.points[1][4] == 0",
             "child row stays anchored to its moved parent")
    r.expect(f"{C}.root.points[1][4] == 20 and {C}.root.points[1][5] == 194", "block offset on top of x / y")
    r.do(f'{E}.SetOffset("meIcons", 5, -3)')
    r.expect(f"{C}.me.icons.points[1][4] == 5", "child's own offset added")
    r.do('Slash("largeur 340")')
    r.expect(f"{C}.me.icons.points[1][4] == 5 and {C}.core.pops.points[1][4] == 10", "offsets re-applied after a layout")
    r.do(f'{E}.SetOffset("killSlot", 4, 6)')
    r.expect(f"{C}.foe.killSlot.points[1][4] == 20 and {C}.foe.killSlot.points[1][5] == 6", "DoesItDie slot movable")
    r.do(f'inCombat = true; OK_IN_COMBAT = {E}.SetOffset("pops", 99, 99); inCombat = false')
    r.expect("OK_IN_COMBAT == false and RH.db.offsets.pops[1] == 10", "offsets refused in combat")
    # Edit mode.
    r.do('Slash("edition")')
    r.expect(f"{E}.active and {E}.handles.centre.shown and {E}.handles.foeIcons.shown and {E}.panel.shown", "edit mode: handles and panel")
    r.expect(f"{C}.foe.alpha == 1 and {C}.foe.rank.text == 'ÉLITE' and RH.modules.CastBar.bar.shown and {C}.me.castRow.alpha == 1",
             "edit mode: sample content")
    r.do(f'CURSOR = {{ 100, 100 }}; {E}.StartDrag("centre"); CURSOR = {{ 130, 90 }}; Advance(0.1); {E}.StopDrag("centre")')
    r.expect("RH.db.offsets.centre[1] == 30 and RH.db.offsets.centre[2] == -10", "drag moves the component")
    r.expect(f"{E}.panel.name.text == 'Centre (case, points)' and {E}.panel.xy.text == 'x 30   y -10'", "panel shows name and x / y")
    r.do(f'{E}.Nudge(1, 0); SHIFT = true; {E}.Nudge(0, 1); SHIFT = false')
    r.expect("RH.db.offsets.centre[1] == 31 and RH.db.offsets.centre[2] == 0", "nudges 1 px / 10 px")
    r.do(f'{E}.handles.pops.scripts.OnClick({E}.handles.pops, "RightButton")')
    r.expect("RH.db.offsets.pops == nil", "right click resets one component")
    r.do(f'Advance(30)')
    r.expect(f"{C}.testUntil ~= nil and {C}.foe.alpha == 1", "samples stay while editing")
    r.do('inCombat = true; Fire("PLAYER_REGEN_DISABLED")')
    r.expect(f"not {E}.active and not {E}.handles.centre.shown and not {E}.panel.shown", "combat closes the edit mode")
    r.expect("RH.db.offsets.centre[1] == 31", "moves kept")
    if "mode édition fermé" not in "\n".join(r.chat()):
        print("[positions] FAILED: no chat message on combat close"); sys.exit(1)
    r.do('Slash("edition")')
    r.expect(f"not {E}.active", "edit mode refused in combat")
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED"); Advance(0.2); Slash("position reset")')
    r.expect("next(RH.db.offsets) == nil and RH.db.x == 0 and RH.db.y == 190", "position reset clears everything")
    r.expect(f"{C}.me.points[1][4] == 0 and {C}.root.points[1][4] == 0", "defaults applied")

    # Settings window.
    O = "RH.modules.Options"
    r = Run("réglages")
    r.do("STATE.known[2094] = nil" + LOGIN)
    r.lua.globals().RH = r.ns
    r.do('Slash("")')
    r.expect("NightbladeOptionsWindow and NightbladeOptionsWindow.shown", "/nb opens the window")
    r.expect(f"{O}.spellRows.shank.shown and not {O}.spellRows.blind.shown", "only known spells listed")
    r.expect(f"not {O}.did.shown", "no DoesItDie section without the addon")
    r.do(f'{O}.ctl.skin.buttons[2].scripts.OnClick()')
    r.expect(f"RH.db.skin == 'lame' and {C}.me.hp.skin == 'lame' and {O}.status.text == 'Appliqué.'", "skin control applies live")
    r.do(f'{O}.ctl.height.plus.scripts.OnClick()')
    r.expect(f"RH.db.barHeight == 29 and {C}.me.hp.height == 29", "height stepper")
    r.do(f'{O}.spellRows.shank.choice.buttons[3].scripts.OnClick()')
    r.expect("RH.db.reminders.shank == 'off'", "reminder level")
    r.do(f'inCombat = true; Fire("PLAYER_REGEN_DISABLED"); {O}.ctl.skin.buttons[3].scripts.OnClick()')
    r.expect(f"RH.db.skin == 'braise' and {C}.me.hp.skin == 'lame'", "skin stored, not applied in combat")
    r.expect(f"{O}.status.text:find('fin du combat') ~= nil", "status says it waits for the end of combat")
    r.do(f'{O}.ctl.width.buttons[1].scripts.OnClick()')
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED"); Advance(0.2)')
    r.expect(f"{C}.me.hp.skin == 'braise' and {C}.root.width == 250 * 2 + 84 and {O}.status.text == 'Appliqué.'",
             "deferred changes applied after combat")
    r.do(f'{O}.castCheck.scripts.OnClick()')
    r.expect("RH.db.playerCast == false and PlayerCastingBarFrame.showCastbar == true", "player cast checkbox")
    r.do(f'{O}.minimapCheck.scripts.OnClick()')
    r.expect("RH.db.minimap.hide == true and NightbladeMinimapButton.shown == false", "minimap checkbox hides the button")
    r.do(f'{O}.minimapCheck.scripts.OnClick()')
    r.expect("NightbladeMinimapButton.shown == true", "and shows it again")
    r.do(f'{O}.editButton.scripts.OnClick()')
    r.expect("RH.modules.Edit.active and not NightbladeOptionsWindow.shown", "Mode édition button")
    r.do('RH.modules.Edit.Toggle(false)')
    r.expect("RH.modules.Options.DoesItDie.Hide() == false", "DoesItDie absent: nothing touched")

    # DoesItDie's own marks: hide / restore, default profile then named profile, only on click.
    r = Run("DoesItDie", upt=True)
    r.do("""UsefulPlatesAndTooltipsDB = { modules = { CastPrediction = { killIconSize = 40, showKillIcon = true } }, profileKeys = {}, profiles = {} }
UsefulPlatesAndTooltips_DoTInfoDB = { skullSize = 72, execSize = 32, showSkull = true, execShow = true }""" + LOGIN + 'Slash("")')
    r.lua.globals().RH = r.ns
    r.expect(f"{O}.did.shown and UsefulPlatesAndTooltips_DoTInfoDB.showSkull == true", "section shown; nothing touched before a click")
    r.expect(f"{O}.did.text.text == 'Marques de DoesItDie : tête de mort : affichée, exécution : affichée, mise à mort (incantation) : affichée.'", "status line")
    r.do(f'{O}.did.hide.scripts.OnClick()')
    r.expect("UsefulPlatesAndTooltips_DoTInfoDB.showSkull == false and UsefulPlatesAndTooltips_DoTInfoDB.execShow == false and UsefulPlatesAndTooltipsDB.modules.CastPrediction.showKillIcon == false",
             "its skull, execute icon and kill icon switched off")
    r.expect(f"NightbladeDB.doesItDieMarks.showSkull == true and {O}.did.reload.shown and {O}.did.text.text:find('tête de mort : masquée')", "previous values kept, reload offered")
    r.do(f'{O}.did.hide.scripts.OnClick()')
    r.expect("NightbladeDB.doesItDieMarks.showSkull == true", "second click keeps the first backup")
    r.do(f'{O}.did.restore.scripts.OnClick()')
    r.expect("UsefulPlatesAndTooltips_DoTInfoDB.showSkull == true and UsefulPlatesAndTooltips_DoTInfoDB.execShow == true and UsefulPlatesAndTooltipsDB.modules.CastPrediction.showKillIcon == true and NightbladeDB.doesItDieMarks == nil",
             "restored")
    r.do(f'{O}.did.reload.scripts.OnClick()')
    r.expect("RELOADED == true", "reload button")
    r.do("""UsefulPlatesAndTooltipsDB.profileKeys["Voleuse - Royaume"] = "Perso"
UsefulPlatesAndTooltipsDB.profiles.Perso = { modules = { CastPrediction = { showKillIcon = true } }, ported = { DoTInfo = { showSkull = true, execShow = true } } }
RH.modules.Options.DoesItDie.Hide()""")
    r.expect("UsefulPlatesAndTooltipsDB.profiles.Perso.ported.DoTInfo.showSkull == false and UsefulPlatesAndTooltipsDB.profiles.Perso.modules.CastPrediction.showKillIcon == false and UsefulPlatesAndTooltips_DoTInfoDB.showSkull == true",
             "named profile hidden, Default untouched")

    # Minimap button: own, then through LibDBIcon.
    r = Run("minicarte")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("NightbladeMinimapButton and NightbladeMinimapButton.parent == Minimap and NightbladeMinimapButton.width == 31 and NightbladeMinimapButton.objectType == 'Button'",
             "own button: named Button on the minimap, 31 px (OneForAll-collectable)")
    r.do('NightbladeMinimapButton.scripts.OnClick(NightbladeMinimapButton, "LeftButton")')
    r.expect("NightbladeOptionsWindow.shown", "left click: settings")
    r.do('NightbladeMinimapButton.scripts.OnClick(NightbladeMinimapButton, "RightButton")')
    r.expect("RH.modules.Edit.active", "right click: edit mode")
    r.do('NightbladeMinimapButton.scripts.OnEnter(NightbladeMinimapButton)')
    r = Run("minicarte LibDBIcon", libs=True)
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.modules.Minimap.kind == 'libdbicon' and LDBI_REG.name == 'Nightblade' and NightbladeMinimapButton == nil",
             "registered through LibDBIcon when present")
    r.do('LDBI_REG.obj.OnClick(nil, "LeftButton"); RH.db.minimap.hide = true; RH.Apply.minimap()')
    r.expect("NightbladeOptionsWindow.shown and LDBI_HIDDEN == true", "LibDBIcon click and hide")


def batch4_runs():
    """0.4: ornament, interrupt bubble glow, Ghostly Strike and Gouge migration, poisons, lockpick."""
    C = "RH.modules.Console"
    R = "RH.modules.Reminders"
    # Ornament per classification and bar height.
    r = Run("ornement")
    r.do("NightbladeDB = { reminders = { gouge = 'off' } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.db.reminders.gouge == 'savoir' and RH.db.migrated.gouge04 == true and RH.db.reminders.ghostly == 'lancer'",
             "Gouge 'off' migrated once to 'savoir'; Ghostly Strike default")
    r.do("RH.db.reminders.gouge = 'off'; RH.Migrate(RH.db)")
    r.expect("RH.db.reminders.gouge == 'off'", "migration not repeated")
    r.expect("RH.SPELLS.ghostly.known == 14278 and RH.cd.ghostly ~= nil", "Ghostly Strike tracked")
    r.do('STATE.target = true; STATE.classification = "elite"; Fire("PLAYER_TARGET_CHANGED"); Advance(0.2)')
    o = f"{C}.foe.ornament"
    r.expect(f"{o}.shown and {o}.texture:find('orn%-elite$') and {o}.width == 64 and {o}.points[1][4] == -16 and {o}.points[1][5] == 16",
             "elite ornament at 28 px: 64 px, (-16, +16)")
    r.expect(f"not {C}.foe.emblem.shown and {C}.foe.rank.text == 'ÉLITE' and {C}.foe.hp.pct.points[1][4] == 15",
             "emblem dropped, label kept, percent shifted right")
    r.expect(f"{C}.foe.ornFrame._level < {C}.foe.hp.text._level and {C}.foe.ornFrame._level > {C}.foe.hp._level",
             "ornament above the bar, below the text")
    r.do('Slash("hauteur 40")')
    r.expect(f"math.abs({o}.width - 64 * 40 / 28) < 0.01 and math.abs({o}.points[1][4] + 16 * 40 / 28) < 0.01", "ornament scales with the bar")
    for cls, f in (("worldboss", "orn%-elite"), ("rare", "orn%-rare"), ("rareelite", "orn%-rareelite")):
        r.do(f'STATE.classification = "{cls}"; Fire("UNIT_CLASSIFICATION_CHANGED", "target")')
        r.expect(f"{o}.shown and {o}.texture:find('{f}$') ~= nil", f"{cls} ornament")
    r.expect(f"{C}.foe.rank.text == 'RARE ÉLITE'", "rare elite label")
    r.do('STATE.classification = "normal"; Fire("UNIT_CLASSIFICATION_CHANGED", "target")')
    r.expect(f"not {o}.shown and {C}.foe.hp.pct.points[1][4] == 8", "normal: no ornament")
    r.do('STATE.classification = "elite"; Slash(""); RH.modules.Options.ctl.ornament.scripts.OnClick()')
    r.do('Fire("UNIT_CLASSIFICATION_CHANGED", "target")')
    r.expect(f"RH.db.ornament == false and not {o}.shown and {C}.foe.emblem.shown", "ornament off: small emblem back")

    # Interrupt bubble: urgency pulse in colour only.
    r.do("""inCombat = true; Fire("PLAYER_REGEN_DISABLED")
STATE.casting = true; STATE.notInt = false; Fire("UNIT_SPELLCAST_START", "target"); Advance(0.1)
P1 = RH.modules.Reminders.bubble.phase; Advance(0.12); P2 = RH.modules.Reminders.bubble.phase""")
    r.expect(f"{R}.bubble.urgent and P1 ~= P2 and {R}.bubble.halo.shown", "urgency glow pulses")
    r.do('STATE.casting = false; Fire("UNIT_SPELLCAST_STOP", "target"); Advance(0.1)')
    r.expect(f"not {R}.bubble.shown and {C}.core.pops.points[1][2] == {C}.core", "bubble gone, pops back in place")
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED")')

    # Poisons.
    PZ = "RH.modules.Poisons"
    r = Run("poisons")
    r.do("STATE.items = { [2892] = 5, [8928] = 3 }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"{PZ}.slots.mh.state == 'empty' and {PZ}.slots.oh.state == 'empty' and NightbladePoisons.shown", "no poison: empty slots")
    r.expect(f"{PZ}.slots.mh.attrs.macrotext1 == '' and NightbladePoisonNext.attrs.macrotext1 == ''", "no history: nothing to apply yet")
    r.do("NightbladePoisonMH.scripts.PreClick(NightbladePoisonMH)")
    r.expect("NightbladePoisonPicker.shown and NightbladePoisonPick1.item == 8928 and NightbladePoisonPick2.item == 2892",
             "first use: picker lists the poisons carried")
    r.expect("NightbladePoisonPick1.attrs.macrotext1 == '/use [nocombat] item:8928\\n/use [nocombat] 16'", "picker buttons apply to the hand")
    r.do("NightbladePoisonPick2.scripts.PostClick(NightbladePoisonPick2)")
    r.expect("NightbladeDB.poisons.mh == 2892 and not NightbladePoisonPicker.shown", "choice remembered")
    # The poison is applied: count drops, enchant appears -> learned.
    r.do('STATE.items[2892] = 4; STATE.enchant.mh = { left = 3600000, id = 7 }; Fire("UNIT_INVENTORY_CHANGED", "player"); Fire("BAG_UPDATE_DELAYED")')
    r.expect(f"NightbladeDB.poisons.known[7] == 2892 and NightbladeDB.poisons.dur.mh == 3600 and {PZ}.slots.mh.state == 'on'",
             "learned: enchant 7 = item 2892, full length")
    r.expect(f"{PZ}.slots.mh.time.text == '1 h' and {PZ}.slots.mh.attrs.macrotext1 == '' and {PZ}.slots.mh.attrs['shift-macrotext1']:find('item:2892')",
             "on: no plain re-apply (no replace question), shift forces")
    r.do('STATE.enchant.mh.left = 200000; Advance(1.1)')
    r.expect(f"{PZ}.slots.mh.state == 'soon' and {PZ}.slots.mh.attrs.macrotext1 == '/use [nocombat] item:2892\\n/use [nocombat] 16'",
             "ending soon: plain click re-applies")
    # Learning by watching (manual application on the off hand).
    r.do('STATE.items[8928] = 2; STATE.enchant.oh = { left = 1800000, id = 9 }; Fire("UNIT_INVENTORY_CHANGED", "player")')
    r.expect("NightbladeDB.poisons.oh == 8928 and NightbladeDB.poisons.known[9] == 8928", "off hand learned from bags + enchant")
    r.do('STATE.enchant.mh = nil; Fire("UNIT_INVENTORY_CHANGED", "player")')
    r.expect(f"{PZ}.slots.mh.state == 'empty' and NightbladePoisonNext.attrs.macrotext1 == '/use [nocombat] item:2892\\n/use [nocombat] 16'",
             "missing main hand: the binding button targets it")
    r.do('STATE.items[2892] = 0; STATE.items[20844] = 2; Fire("BAG_UPDATE_DELAYED")')
    r.expect(f"{PZ}.ItemFor('mh') == 20844 and {PZ}.slots.mh.attrs.macrotext1:find('item:20844')", "highest rank of the family when the exact one is gone")
    r.do('STATE.items[20844] = 0; STATE.items[8928] = 0; STATE.items = {}; Fire("BAG_UPDATE_DELAYED")')
    r.expect(f"{PZ}.slots.mh.state == 'nobag' and {PZ}.slots.mh.attrs.macrotext1 == ''", "no poison in the bags: nothing to click")
    r.do('inCombat = true; Fire("PLAYER_REGEN_DISABLED"); STATE.items[2892] = 3; Fire("BAG_UPDATE_DELAYED"); Advance(1.1)')
    r.expect(f"{PZ}.slots.mh.attrs.macrotext1 == '' and NightbladePoisons.alpha == 0.45", "combat: attributes untouched, dimmed")
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED")')
    r.expect(f"{PZ}.slots.mh.attrs.macrotext1:find('item:2892') ~= nil", "after combat: attributes updated")
    r.expect("_G['BINDING_NAME_CLICK NightbladePoisonNext:LeftButton'] == 'Appliquer le poison manquant' and BINDING_HEADER_NIGHTBLADE == 'Nightblade'",
             "key binding names")

    # 1.4.4, from a real journal: Deadly Poison IV on the weapon (enchant 627), linked to Wound Poison IV by a wrong pairing.
    r = Run("poison lu sur l'arme", lang="en")
    r.do("STATE.items = { [8985] = 5, [10922] = 3, [8928] = 2 }; STATE.enchant.mh = { left = 661352, id = 627 }; "
         "STATE.weaponTip = { [16] = 'Deadly Poison IV (12 min) (163 charges)' }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.do('NightbladeDB.poisons.mh = 10922; NightbladeDB.poisons.known[627] = 10922; NightbladeDB.poisons.known[706] = 10922; Fire("UNIT_INVENTORY_CHANGED", "player")')
    r.expect(f"{PZ}.OnWeapon(16) == 8985 and {PZ}.slots.mh.state == 'on' and {PZ}.slots.mh.icon.texture == 200000 + 8985",
             "the slot shows the poison read on the weapon, not the one linked by mistake")
    r.expect("NightbladeDB.poisons.known[627] == 8985 and NightbladeDB.poisons.known[706] == 10922", "the wrong link is set right; the others are kept")
    r.expect("NightbladeDB.poisons.mh == 10922", "the poison remembered for a click is the player's: not changed without an application")
    r.do("STATE.weaponTip = { [16] = 'Instant Poison VI (29 min) (98 charges)' }")
    r.expect(f"{PZ}.OnWeapon(16) == 8928", "a rank is not taken for a lower one whose name it holds")
    r.do("STATE.weaponTip = { [16] = 'Instant Poison (29 min)' }")
    r.expect(f"{PZ}.OnWeapon(16) == 6947", "rank I: the bare name")
    r.do("STATE.weaponTip = { [16] = 'Objet10922 (29 min)' }")
    r.expect(f"{PZ}.OnWeapon(16) == 10922", "the game's own item name")
    r.do("STATE.weaponTip = { [16] = 'Sharpened (29 min)' }")
    r.expect(f"{PZ}.OnWeapon(16) == nil", "another enchant: no poison")
    # Tooltip hidden (combat): the link kept is used.
    r.do('STATE.weaponTip = nil; Fire("UNIT_INVENTORY_CHANGED", "player")')
    r.expect(f"{PZ}.slots.mh.icon.texture == 200000 + 8985", "tooltip unreadable: the link enchant -> item, now right")
    # A poison chosen in the picker but not applied, then the enchant id hidden for a moment: nothing learned.
    r.do("NightbladePoisonMH.scripts.PreClick(NightbladePoisonMH, 'RightButton')")
    r.do("for i = 1, 3 do local b = _G['NightbladePoisonPick' .. i] if b and b.item == 10922 then b.scripts.PostClick(b) end end")
    r.expect("NightbladeDB.poisons.mh == 10922", "picker: Wound Poison chosen for the main hand")
    r.do('STATE.enchant.mh.id = nil; Fire("UNIT_INVENTORY_CHANGED", "player"); Advance(0.2); STATE.enchant.mh.id = 627; Fire("UNIT_INVENTORY_CHANGED", "player")')
    r.expect("NightbladeDB.poisons.known[627] == 8985", "an id hidden then back is not an application: the link is not rewritten (it was, until 1.4.3)")
    # A real application of another poison, read on the weapon: the hand follows.
    r.do("STATE.items[8928] = 1; STATE.enchant.mh = { left = 1800000, id = 625 }; STATE.weaponTip = { [16] = 'Instant Poison VI (30 min)' }; "
         'Fire("UNIT_INVENTORY_CHANGED", "player"); Fire("BAG_UPDATE_DELAYED")')
    r.expect(f"NightbladeDB.poisons.mh == 8928 and NightbladeDB.poisons.known[625] == 8928 and {PZ}.slots.mh.icon.texture == 200000 + 8928",
             "applied by hand: read on the weapon, the hand's poison follows")
    # French client names.
    r = Run("poison lu sur l'arme (français)")
    r.do("STATE.items = { [8985] = 5 }; STATE.enchant.mh = { left = 661352, id = 627 }; STATE.weaponTip = { [16] = 'Poison mortel IV (12 min)' }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"{PZ}.OnWeapon(16) == 8985 and {PZ}.slots.mh.icon.texture == 200000 + 8985 and NightbladeDB.poisons.known[627] == 8985",
             "French name on the tooltip: read too")

    # Lockpick.
    LK = "RH.modules.Lockpick"
    r = Run("crochetage")
    r.do("STATE.lockSkill = 150; STATE.bags = { [0] = { [3] = { id = 4633, locked = true, need = 75 }, [5] = { id = 4636, locked = true, need = 225 } } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.do("RH.db.lockpickAutoOpen = false")          # two-press flow here; one-click flow in batch51_runs
    LB = "NightbladeLockpick"
    r.expect(f"{LB}.shown and {LB}.state == 'locked' and {LB}.count.text == '1'", "locked box: shown; the box above the skill is not counted")
    r.expect(f"{LB}.attrs.type1 == 'spell' and {LB}.attrs.spell1 == 1804 and {LB}.attrs['target-bag'] == 0 and {LB}.attrs['target-slot'] == 3 and {LB}.attrs.macrotext1 == nil",
             "pick: the game's own secure spell + target-bag / target-slot path, no macro")
    r.expect(f"{LK}.boxes[2].tooFar == true", "box above the skill skipped")
    # 0.11.9: a Pick Lock not started by our button (a chest, a door) does not count.
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1804)')
    r.expect(f"{LB}.state == 'locked' and next({LK}.unlocked) == nil", "someone else's Pick Lock: the box stays locked")
    # Pick Lock succeeds: the tooltip still says locked, our own record says open.
    r.do(f'{LB}.scripts.PreClick({LB}); Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1804)')
    r.expect(f"{LB}.state == 'open' and {LB}.attrs.type1 == 'item' and {LB}.attrs.item1 == '0 3' and {LB}.glyph.texture:find('lockbox%-open') and {LB}.count.text == '1'",
             "unlocked: next click opens it, count unchanged until it is looted")
    r.expect("NightbladeDB.diag.lockpick and #NightbladeDB.diag.lockpick >= 2", "diag: click and unlock recorded")
    # Still LOCKED for the tooltip after a few seconds: our unlock was wrong, back to "pick".
    r.do('Advance(3.5); Fire("BAG_UPDATE_DELAYED")')
    r.expect(f"{LB}.state == 'locked' and {LB}.attrs.type1 == 'spell' and next({LK}.unlocked) == nil",
             "unlock not confirmed by the bag: the button picks again (no stuck 'open')")
    r.do(f'{LB}.scripts.PreClick({LB}); Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1804)')
    r.do('STATE.bags[0][3] = nil; STATE.lockSkill = 300; Fire("BAG_UPDATE_DELAYED")')
    r.expect(f"{LB}.state == 'locked' and {LB}.attrs['target-slot'] == 5 and {LB}.count.text == '1'", "looted: next box, count dropped")
    # The game refuses (skill too low on a client where it cannot be read): skipped.
    r.do(f'STATE.lockSkill = nil; {LB}.scripts.PreClick({LB}); Fire("UNIT_SPELLCAST_FAILED", "player", "c", 1804)')
    r.expect(f"not {LB}.shown", "refused box skipped: nothing left to do")
    r.do('STATE.bags[0][6] = { id = 4632, locked = true }; Fire("BAG_UPDATE_DELAYED")')
    r.do('inCombat = true; Fire("PLAYER_REGEN_DISABLED"); STATE.bags[0][6] = nil; Fire("BAG_UPDATE_DELAYED")')
    r.expect(f"{LB}.attrs['target-slot'] == 6 and {LB}.alpha == 0.42", "combat: untouched, dimmed")
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED")')
    r.expect(f"not {LB}.shown and {LB}.attrs.type1 == nil", "none left: hidden")
    # Preview, edit mode, settings.
    r.do('Slash("test")')
    r.expect("NightbladeLockpick.shown and RH.modules.Poisons.slots.mh.state == 'on' and RH.modules.Reminders.bubble.shown",
             "preview: utilities and interrupt bubble")
    r.do("Advance(11)")
    r.expect("not NightbladeLockpick.shown and not RH.modules.Reminders.bubble.shown", "preview ends")
    r.do('Slash("edition")')
    r.expect("RH.modules.Edit.handles.poisons.shown and RH.modules.Edit.handles.lockpick.shown and RH.modules.Edit.handles.intr.shown",
             "edit mode: Poisons, Crochetage, Interruption")
    r.do('RH.modules.Edit.SetOffset("poisons", -10, 5); RH.modules.Edit.Toggle(false)')
    r.expect("NightbladePoisons.points[1][4] == -22 and NightbladePoisons.points[1][5] == -23", "poisons moved")
    r.do('Slash(""); RH.modules.Options.ctl.poisons.scripts.OnClick(); RH.modules.Options.ctl.lockpick.scripts.OnClick()')
    r.expect("RH.db.poisonsWidget == false and not NightbladePoisons.shown and RH.db.lockpick == false", "utility checkboxes")
    r.expect("NightbladeDB.diag.utils and #NightbladeDB.diag.utils > 0 and NightbladeDB.diag.utils[1].weapon.mhHas ~= nil",
             "diag: weapon enchant and container returns recorded")


def colour_runs():
    """The visible colour of each bar in each dressing is the palette colour (never white)."""
    C = "RH.modules.Console"
    r = Run("couleurs des barres")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    for skin in ("satin", "lame", "braise", "aplat"):
        r.do(f'Slash("habillage {skin}")')
        for bar, kind in (("me.hp", "meHp"), ("foe.hp", "foeHp"), ("me.energy", "energy")):
            pal = "BRAISE" if skin == "braise" else "PALETTE"
            r.expect(f"""(function()
                local b, P = {C}.{bar}, RH.modules.Bars.{pal}.{kind}
                if not (b.color and math.abs(b.color[1] - P.c[1]) < 1e-6 and math.abs(b.color[2] - P.c[2]) < 1e-6
                        and math.abs(b.color[3] - P.c[3]) < 1e-6) then return false end
                if b.color[1] == 1 and b.color[2] == 1 and b.color[3] == 1 then return false end
                if '{skin}' == 'aplat' then return not b.paint.shown end
                return b.paint.shown and b.paint.gradient ~= nil
            end)()""", f"{skin}: {bar} shows its palette colour")
    r.expect(f"{C}.me.hp.ghost.color ~= nil and {C}.core.pips[1].color ~= nil and RH.modules.CastBar.bar.color ~= nil and RH.modules.PlayerCast.bar.color ~= nil",
             "ghost, pips and cast bars coloured through SetStatusBarColor")
    # Spark kept inside the fill; points text inward on a backing.
    r.expect(f"{C}.me.hp.spark.points[1][1] == 'TOPLEFT' and {C}.me.hp.spark.points[1][3] == 'TOPLEFT' and {C}.foe.hp.spark.points[1][1] == 'TOPRIGHT'",
             "spark inside the fill, at its leading edge")
    r.expect(f"{C}.me.hp.pts.points[1][4] == 10 and {C}.foe.hp.pts.points[1][4] == -10 and {C}.me.hp.ptsBack == nil",
             "health points set inward, no backing box")


def batch5_runs():
    """0.5: dressed pips and elements, SnD size, alpha audit, heal watermark, poison time, picker, lockpick badge."""
    C = "RH.modules.Console"
    r = Run("habillage 0.5")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    pip = f"{C}.core.pips[1]"
    shapes = {"satin": "pill", "lame": "slant", "braise": "round", "aplat": "pill"}
    for skin in ("satin", "lame", "braise", "aplat"):
        r.do(f'Slash("habillage {skin}")')
        shape = shapes[skin]
        fill = "flat" if skin == "aplat" else "fill"
        r.expect(f"{pip}.bg.texture:find('pip%-{shape}%-track$') and {pip}.barTexture.texture:find('pip%-{shape}%-{fill}$') and {pip}.shape == '{shape}'",
                 f"{skin} pips: {shape} textures")
        r.expect(f"(not {pip}.border or not {pip}.border[1].shown) and not ({pip}.sheen and {pip}.sheen.shown)", f"{skin} pips: no square border, no overlay")
        if skin == "braise":
            r.expect(f"{C}.core.slot.glow.alpha == 0.15", "braise slot warm glow")
        # Alpha audit: no additive layer left visible by a skin apply.
        r.expect(f"{C}.me.hp.flash.alpha == 0 and {C}.foe.hp.flash.alpha == 0 and {C}.core.ding.alpha == 0 and not {C}.core.ding.shown",
                 f"{skin}: heal flash and combo ding stay invisible")
        if skin != "braise":
            r.expect(f"{C}.me.hp.lowGlow.alpha == 0", f"{skin}: low-health glow invisible")
        r.expect("not RH.modules.Reminders.bubble.shown and RH.modules.Poisons.slots.mh.glow.alpha == 0", f"{skin}: bubble and poison glow hidden")
        r.expect(f"RH.modules.CastBar.bar.sheen ~= nil and RH.modules.PlayerCast.bar.sheen ~= nil and {C}.core.slot.topLine ~= nil",
                 f"{skin}: cast bars and slot dressed")
        r.expect(f"(function() for _, f in ipairs({C}.allIcons) do if not f.topLine then return false end end return #{C}.allIcons > 10 end)()",
                 f"{skin}: every icon dressed")
    r.do('Slash("habillage satin")')
    # Colour code intact on dressed pips.
    r.do('STATE.target = true; STATE.targetCP = 4; Fire("PLAYER_TARGET_CHANGED"); Fire("UNIT_POWER_UPDATE", "player", "COMBO_POINTS"); Advance(0.1)')
    r.expect(f"{pip}.color[1] == {C}.COMBO_COLORS.four[1] and {pip}.barTexture.texture:find('pip%-pill%-fill$')", "4 points: amber tint on the satin pill")
    # Slice and Dice at the row's icon size.
    A, CD = "RH.modules.Auras", "RH.modules.Cooldowns"
    r.expect(f"{A}.sndHolder.width == {CD}.size and {CD}.size == {CD}.IconSize() and RH.modules.Auras.containers.snd.frame.height == {CD}.size",
             "SnD holder and container at the cooldown icon size")
    r.expect(f"{A}.containers.snd.frame.groups.nbsnd.buttons[1].width == {CD}.size", "SnD aura button sized like the cooldown icons")
    r.do('Slash("largeur 250")')
    r.expect(f"{A}.sndHolder.width == {CD}.size and {A}.containers.snd.frame.groups.nbsnd.buttons[1].width == {CD}.size",
             "still equal after a width change")
    r.expect(f"{A}.containers.snd.frame.groups.nbsnd.buttons[1].topLine ~= nil", "SnD button: top highlight like its neighbours")
    # Heal watermark: levels and geometry on the reverse-filled player bar.
    H = "RH.modules.HealOverlay"
    r.expect(f"{C}.me.hp.text._level >= {C}.me.hp._level + 10", "text layer well above any overlay")
    r.expect(f"{H}.clip._level > {C}.me.hp._level and {H}.clip._level < {C}.me.hp.text._level", "watermark above the fill, below the text")
    r.expect(f"{H}.clip.allPoints == {C}.me.hp",
             "window = the health bar itself (fixed rectangle; a window ending on the hidden fill drew nothing in combat)")
    r.expect(f"{H}.direct.points[1][1] == 'TOPRIGHT' and {H}.direct.points[1][2] == {C}.me.hp.fill and {H}.direct.reverse and {H}.direct.width == 250",
             "direct layer: full bar wide, at the free edge, filling outward")
    r.expect(f"{H}.othersClip.allPoints == {H}.clip and {H}.others.points[1][2] == {C}.me.hp.fill and {H}.others.reverse and {H}.direct._level > {H}.others._level",
             "others layer: everyone's heals from the same edge, our own drawn over their first part")
    r.expect(f"{H}.hot.points[1][2] == {H}.others.barTexture", "hot layer continues after everyone's heals")
    r.expect(f"issecretvalue({H}.direct.value) and {H}.direct.max == 1000 and issecretvalue({H}.others.value) and {H}.hot.value == 0 and {H}.source == 'UnitGetIncomingHeals'",
             "native incoming heals (hidden) passed straight to the widgets")
    r.expect("NightbladeDB.diag.heal and NightbladeDB.diag.heal[1].source == 'UnitGetIncomingHeals'", "diag: heal source recorded")
    r.do('RH.modules.Options.Open(); RH.modules.Options.ctl.heal.scripts.OnClick()')
    r.expect(f"RH.db.healOverlay == false and not {H}.clip.shown", "checkbox turns it off")
    r.do('RH.modules.Options.ctl.heal.scripts.OnClick()')
    r.do('Slash("test")')
    r.expect(f"{H}.hot.value == 18 and {H}.direct.value == 12", "sample in the preview")
    r.do("Advance(11)")

    r = Run("soins DoesItDie", healApi=True)
    r.do("HEAL.own = 40" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"{H}.source == 'UnitGetIncomingHeals' and PlainOf({H}.direct.value) == 40 and PlainOf({H}.others.value) == 100 and {H}.hot.value == 0 and HEAL_CB.Nightblade == nil",
             "HealPrediction API loaded: no longer a source (own 40, everyone 100, its hot 250 unused)")
    r.expect("NightbladeDB.diag.heal[1].api == 'HealPrediction found' and NightbladeDB.diag.heal[1].getIncoming.direct == 'number secret' and NightbladeDB.diag.heal[1].incomingOwn == 'number secret'",
             "diag: its numbers kept as a cross-check, beside ours")

    # Poison time units and the picker.
    PZ = "RH.modules.Poisons"
    r = Run("poisons 0.5")
    r.do("STATE.items = { [2892] = 5, [8928] = 3, [6947] = 1 }; STATE.bags = { [0] = { [2] = { id = 4633, locked = true } } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.do('STATE.enchant.mh = { left = 58000, id = 99 }; Fire("UNIT_INVENTORY_CHANGED", "player")')
    r.expect(f"{PZ}.slots.mh.state == 'other' and {PZ}.slots.mh.time.text == '' and NightbladeDB.poisons.dur.mh == nil",
             "unknown 58 s enchant: no poison look, no time, no learned length")
    r.do('NightbladeDB.poisons.mh = 2892; NightbladeDB.poisons.known[7] = 2892; STATE.enchant.mh = { left = 3180000, id = 7 }; Fire("UNIT_INVENTORY_CHANGED", "player")')
    r.expect(f"{PZ}.slots.mh.state == 'on' and {PZ}.slots.mh.time.text == '53 m'", "3 180 000 ms: '53 m', not ending soon")
    # Measured in game: the raw time is milliseconds and is the reference; it reads 0 for a moment
    # right after applying, and only then the tooltip is used, if plausible.
    r.do('STATE.enchant.mh.left = 0; STATE.weaponTip = { [16] = "Poison mortel (53 min)" }; Fire("UNIT_INVENTORY_CHANGED", "player")')
    r.expect(f"{PZ}.slots.mh.state == 'on' and {PZ}.slots.mh.time.text == '53 m' and {PZ}.lastRead.mh.raw == 0",
             "raw time 0 just after applying: the tooltip's time is shown")
    r.do('STATE.enchant.mh.left = 1789478; STATE.weaponTip = { [16] = "Poison mortel (250 h)" }; Fire("UNIT_INVENTORY_CHANGED", "player")')
    r.expect(f"{PZ}.slots.mh.time.text == '29 m' and NightbladeDB.poisons.dur.mh <= 7200",
             "a wild tooltip read never replaces the game's own time nor the learned length")
    r.do('STATE.enchant.mh.left = 3180000; STATE.weaponTip = nil; Fire("UNIT_INVENTORY_CHANGED", "player")')
    # Picker buttons act on the click (one click applies) and a right click on a slot opens the picker.
    r.do('STATE.enchant.oh = nil; RH.modules.Poisons.PreClick(RH.modules.Poisons.slots.mh, "RightButton")')
    r.expect("NightbladePoisonPicker.shown and NightbladePoisonPick1.attrs.useOnKeyDown == false and NightbladePoisonPick1.attrs.macrotext1:find('16', 1, true)",
             "right click: picker for that hand, its buttons apply on the click itself")
    r.do('RH.modules.Poisons.PreClick(RH.modules.Poisons.slots.mh, "RightButton")')
    r.expect("not NightbladePoisonPicker.shown", "right click again closes it")
    r.do('STATE.weaponTip = nil; STATE.enchant.mh.left = 240000; Advance(1.1)')
    r.expect(f"{PZ}.slots.mh.state == 'soon' and {PZ}.slots.mh.time.text == '4 m'", "under 5 minutes: soon")
    r.do('STATE.enchant.mh = nil; STATE.enchant.oh = nil; Fire("UNIT_INVENTORY_CHANGED", "player")')
    # Picker for the off hand (no history).
    r.do("NightbladePoisonOH.scripts.PreClick(NightbladePoisonOH)")
    pk = "NightbladePoisonPicker"
    r.expect(f"{pk}.shown and {pk}.alpha == 1 and {pk}.bg.alpha == 1 and NightbladePoisonPickerCatcher.shown", "picker: opaque, with an outside-click catcher")
    r.expect(f"{pk}.points[1][1] == 'TOPRIGHT' and {pk}.points[1][2] == NightbladeLockpick and {pk}.points[1][3] == 'TOPLEFT' and {pk}.points[1][4] == -8 and {pk}.points[1][5] == -38",
             "opens left of the lockpick button, aligned with slot II, 8 px gap")
    r.do("NightbladePoisonOH.scripts.PreClick(NightbladePoisonOH)")
    r.expect(f"not {pk}.shown and not NightbladePoisonPickerCatcher.shown", "same slot again: closed")
    def reopen():
        r.do("NightbladePoisonOH.scripts.PreClick(NightbladePoisonOH)")
    reopen()
    r.do(f'{pk}.scripts.OnMouseUp({pk}, "RightButton")')
    r.expect(f"not {pk}.shown", "right click closes")
    reopen()
    r.do("NightbladePoisonPickerCatcher.scripts.OnClick(NightbladePoisonPickerCatcher)")
    r.expect(f"not {pk}.shown", "click outside closes")
    reopen()
    r.expect("(function() for _, n in ipairs(UISpecialFrames) do if n == 'NightbladePoisonPicker' then return true end end end)()",
             "Escape closes it (special frame)")
    r.do(f"{pk}.close.scripts.OnClick()")
    r.expect(f"not {pk}.shown", "× closes")
    reopen()
    r.do('NightbladeDB.poisons.mh = nil; NightbladePoisonMH.attrs = nil; RH.modules.Poisons.OpenPicker(RH.modules.Poisons.HANDS[1])')
    r.expect(f"{pk}.shown and {pk}.hand.key == 'mh' and {pk}.points[1][5] == 0", "the other slot's picker replaces it")
    r.do("Advance(9)")
    r.expect(f"not {pk}.shown", "closes after 8 s without interaction")
    reopen()
    r.do('inCombat = true; Fire("PLAYER_REGEN_DISABLED")')
    r.expect(f"{pk}.alpha == 0", "combat start: hidden (alpha, secure children)")
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED")')
    # Lockpick badge inside its own button, gap to the poison slots.
    r.expect("NightbladeLockpick.badge.points[1][1] == 'TOPLEFT' and NightbladeLockpick.badge.points[1][2] == NightbladeLockpick and NightbladeLockpick.badge.width <= 30",
             "badge inside the button's bounds")
    r.expect(f"""(function()
        -- default layout, x relative to the player column's left edge
        local lockRight = NightbladeLockpick.points[1][4]          -- TOPRIGHT at me.TOPLEFT + x
        local boxLeft = NightbladePoisons.points[1][4] - 32         -- box TOPRIGHT at me.TOPLEFT + x, 32 wide
        local badgeLeft, badgeRight = lockRight - 32 + 1, lockRight - 32 + 1 + NightbladeLockpick.badge.width
        return badgeRight < boxLeft and boxLeft - lockRight >= 8
    end)()""", "badge never touches the poison slots; gap >= 8 px")


def batch51_runs():
    """0.5.1: pip visibility, own heals (bandage, food) and the leading piece, smooth range, one-click lockpick."""
    C = "RH.modules.Console"
    pip = f"{C}.core.pips[1]"
    r = Run("points 0.5.1")
    r.do(LOGIN + "Advance(0.5)")
    r.lua.globals().RH = r.ns
    r.expect(f"{pip}.alpha == 0", "out of combat, no point: pips hidden")
    r.expect(f"{pip}.width == 12 and {pip}.height == 9", "pips 12 x 9")
    r.do('STATE.target = true; STATE.targetCP = 2; Fire("PLAYER_TARGET_CHANGED"); Advance(0.4)')
    r.expect(f"{pip}.alpha == 1", "a point: pips shown (faded in)")
    r.do('STATE.targetCP = 0; Fire("UNIT_POWER_UPDATE", "player", "COMBO_POINTS"); Advance(0.1)')
    r.expect(f"{pip}.alpha < 1 and {pip}.alpha > 0", "fading out")
    r.do("Advance(0.4)")
    r.expect(f"{pip}.alpha == 0", "faded out")
    r.do('inCombat = true; Fire("PLAYER_REGEN_DISABLED"); Advance(0.5)')
    r.expect(f"{pip}.alpha == {C}.PIP_IDLE_ALPHA", "in combat at 0: discreet empty tracks")
    r.do('GetComboPoints = function() return MakeSecret(2) end; Fire("UNIT_POWER_UPDATE", "player", "COMBO_POINTS"); Advance(0.5)')
    r.expect(f"{pip}.alpha == 1", "hidden count: shown")
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED"); GetComboPoints = function() return 0 end; Slash("conseils aucun"); Advance(0.5)')
    r.expect(f"{pip}.width == 12 and {pip}.height == 9 and {pip}.alpha == 0", "advice off: same pip size; hidden at 0")
    r.do('Slash("test"); Advance(0.5)')
    r.expect(f"{pip}.alpha == 1", "preview: pips shown")
    r.do("Advance(11)")
    r.do('Slash("conseils rappels"); Slash("edition"); Advance(0.5)')
    r.expect(f"{pip}.alpha == 1", "edit mode: pips shown")
    r.do("RH.modules.Edit.Toggle(false)")

    # Own heals.
    H = "RH.modules.HealOverlay"
    r = Run("soins propres", healApi=True)
    r.do("""STATE.spellNames = { [746] = 'Premiers soins', [18610] = 'Premiers soins', [433] = 'Nourriture', [10256] = 'Nourriture' }
STATE.desc = { [18610] = 'Rend 2 000 points de vie en 8 s.', [10256] = 'Restaure 61 points de vie en 18 s. Vous devez rester assis.' }""" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"{H}.Numbers(18610)[1] == 2000 and {H}.Numbers(18610)[2] == 8", "description read without words: 2 000 and 8")
    r.do('MM0 = RH.modules.Console.me.hp.mmCount; Fire("UNIT_HEALTH", "player"); Fire("UNIT_HEALTH", "player")')
    r.expect(f"{C}.me.hp.mmCount == MM0", "health updates no longer reset the range (smooth easing kept)")
    r.do('STATE.playerChannel = true; Fire("UNIT_SPELLCAST_CHANNEL_START", "player", "c", 18610)')
    r.expect(f"{H}.Own().kind == 'bandage' and {H}.Own().total == 2000 and {H}.Own().ticks == 10 and {H}.hot.value == 2000",
             "bandage: total from the description, duration from the channel (10 s), 1 s ticks")
    r.expect(f"{H}.source:find('own') and {C}.me.hp.noFlash == true and {C}.me.hp.noEase == nil and {H}.hot.interp ~= nil",
             "own bandage in the hot layer; the bar stays eased, the layer too")
    # Ticks are counted on the real health change, on the heal's own rhythm.
    r.do('Advance(0.6); Fire("UNIT_HEALTH", "player")')
    r.expect(f"{H}.hot.value == 2000 and not {H}.lead.shown and {C}.me.hp.interp ~= nil",
             "health moving between two ticks (natural regeneration): not a tick; the bar is eased, nothing predicted in front of it")
    r.do('Advance(0.4); Fire("UNIT_HEALTH", "player")')
    r.expect(f"{H}.hot.value == 1800 and {H}.hot.interp ~= nil and {C}.me.hp.interp ~= nil",
             "the tick's own health change: 1 800 left; fill and watermark eased together (far end steady)")
    r.do("Advance(0.5)")
    r.expect(f"not {H}.lead.shown and {H}.leadWidth == 0", "between two ticks: no predicted piece")
    r.do('Fire("UNIT_HEALTH", "player")')
    r.expect(f"{H}.hot.value == 1800", "an off-rhythm health change is ignored")
    r.do("Advance(0.7)")
    r.expect(f"{H}.hot.value == 1800", "second tick 0.2 s late and not seen yet: still waiting for it")
    r.do("Advance(0.25)")
    r.expect(f"{H}.hot.value == 1800", "1.0.4: a tick whose health change never came is not counted by a timer (beyond full health the bar's end cuts the watermark)")
    r.do('STATE.playerChannel = false; Fire("UNIT_SPELLCAST_CHANNEL_STOP", "player"); Advance(0.1)')
    r.expect(f"{H}.Own() == nil and {H}.hot.value == 0 and not {H}.lead.shown and {C}.me.hp.noFlash == nil",
             "channel stopped (or broken): own heal dropped")
    r.expect("""(function() local s, t, e = false, false, false
        for _, x in ipairs(NightbladeDB.diag.healEvents) do
            if x.what == 'start bandage' then s = true end
            if x.what == 'tick bandage' then t = true end
            if x.what:find('^stop bandage') then e = true end
        end return s and t and e end)()""", "diag: start, tick and stop recorded with amounts")
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 10256)')
    r.expect(f"{H}.Own().kind == 'food' and {H}.Own().total == 61 and {H}.Own().ticks == 9", "food: 61 over 18 s, a beat every 2 s")
    # 0.11.7: health readable while eating: the watermark ends at a fixed point (start + total).
    r.do('STATE.plainHealth = true; STATE.pHealth = 500; ' + f'{H}.Stop("test"); ' + 'Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 10256)')
    r.expect(f"{H}.Own().target == 561 and {H}.OwnRemaining() == 61", "food: target = health at start + total")
    r.do("STATE.pHealth = 507")      # natural regeneration, off the food's rhythm
    r.expect(f"{H}.OwnRemaining() == 54", "regeneration: the far end does not move")
    r.do("STATE.pHealth = 520")      # a food tick
    r.expect(f"{H}.OwnRemaining() == 41", "food tick: still the same far end")
    # 0.11.16: the range set once (re-setting it cut the easing at each tick),
    # the client's own prediction of the food not drawn under ours.
    r.do(f"HEAL.own = 40; HEAL.direct = 40; {H}.Update(); RS = {H}.hot.mmCount")
    r.do('STATE.pHealth = 530; Fire("UNIT_HEALTH", "player"); Advance(0.1); STATE.pHealth = 540; Fire("UNIT_HEALTH", "player"); Advance(0.1)')
    r.expect(f"{H}.hot.mmCount == RS", "food ticks: the watermark's range is not set again (its easing goes on)")
    r.expect(f"{H}.direct.value == 0 and {H}.others.value == 0 and {H}.hot.value == 21",
             "while eating: only our estimate (561 - 540), the client's food prediction not doubled under it")
    r.do("HEAL.own = 0; HEAL.direct = 0")
    r.do("STATE.pHealth = 600")
    r.expect(f"{H}.OwnRemaining() == 0", "past the target: nothing left to draw")
    r.do("STATE.plainHealth = nil; STATE.pHealth = nil")
    r.do("Advance(0.8)")
    r.expect(f"{H}.Own() == nil", "food aura gone (readable out of combat): dropped")

    # Lockpick, one click per box.
    LB = "NightbladeLockpick"
    r = Run("crochetage en un clic")
    r.do("STATE.bags = { [0] = { [3] = { id = 4633, locked = true }, [7] = { id = 4634, locked = true } } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"{LB}.count.text == '2' and {LB}.state == 'locked'", "two boxes to process")
    r.do(f'{LB}.scripts.PreClick({LB}); Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1804); Advance(0.2)')
    r.expect("#USED == 0", "tooltip still reads locked: waiting (bag data lags the cast)")
    r.do('STATE.bags[0][3].locked = false; Advance(0.3)')
    r.expect("USED[1] == '0 3'", "unlocked: the addon opens that exact bag slot itself")
    r.do('LOOT_ITEMS = 2; Fire("LOOT_READY")')
    r.expect("#LOOTED == 2", "the loot window it caused is emptied")
    r.do('STATE.bags[0][3] = nil; Fire("BAG_UPDATE_DELAYED")')
    r.expect(f"{LB}.count.text == '1' and {LB}.attrs['target-slot'] == 7", "count drops; next box")
    r.do('LOOT_ITEMS = 3; LOOTED = {}; Fire("LOOT_READY")')
    r.expect("#LOOTED == 0", "someone else's loot window is left alone")
    # Guards.
    r.do(f'MerchantFrame:Show(); USED = {{}}; {LB}.scripts.PreClick({LB}); STATE.bags[0][7].locked = false; Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1804); Advance(1.2)')
    r.expect(f"#USED == 0 and {LB}.state == 'open'", "merchant open: never auto-used (it would be sold); button offers 'ouvrir'")
    r.do(f'MerchantFrame:Hide(); {LB}.scripts.PreClick({LB}); LOOT_ITEMS = 1; LOOTED = {{}}; Fire("LOOT_READY")')
    r.expect("#LOOTED == 1", "a click on an unlocked box: its loot taken too")
    r.do('STATE.bags[0][7] = nil; STATE.bags[0][8] = { id = 4636, locked = true }; Fire("BAG_UPDATE_DELAYED")')
    r.do(f'{LB}.scripts.PreClick({LB}); STATE.bags[0][8] = {{ id = 2589 }}; Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1804); Advance(1.2)')
    r.expect("#USED == 0", "slot content changed: not used")
    r.do('STATE.bags[0][8] = { id = 4636, locked = true }; Fire("BAG_UPDATE_DELAYED")')
    r.do(f'{LB}.scripts.PreClick({LB}); Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1804); STATE.bags[0][8].locked = false; inCombat = true; Advance(1.2)')
    r.expect("#USED == 0", "combat: not used")
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED"); RH.db.lockpickAutoOpen = false')
    r.do('STATE.bags[0][9] = { id = 4637, locked = true }; Fire("BAG_UPDATE_DELAYED")')
    r.expect("(function() for _, x in ipairs(NightbladeDB.diag.lockpick) do if x.why == 'MerchantFrame' then return true end end end)()",
             "diag: why an auto-open was skipped")


def garrote_runs():
    """0.5.2: Garrote suggested in the window opened by Ghostly Strike."""
    R = "RH.modules.Reminders"
    G = "RH.modules.Garrote"
    r = Run("garrot")
    r.do("STATE.desc = { [14278] = 'Une attaque qui inflige 125% des dégâts de l\\'arme et augmente l\\'esquive de 15 % pendant 7 s. Rapporte 1 point de combo.' }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"RH.SPELLS.garrote.known == 11290 and RH.db.reminders.garrote == 'lancer' and {G}.WindowFromDescription() == 7",
             "Garrote resolved; one plausible number of seconds in the description: 7")
    r.do('STATE.target = true; Fire("PLAYER_TARGET_CHANGED"); Advance(0.2)')
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 14278); Advance(0.2)')
    r.expect(f"not {R}.garrote.shown", "out of combat: no suggestion")
    r.do('Advance(7.2); inCombat = true; Fire("PLAYER_REGEN_DISABLED"); Advance(0.2)')
    r.expect(f"{R}.layers.shank.shown and not {R}.garrote.shown", "in combat, no Ghostly Strike yet: Shank")
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 14278); Advance(0.3)')
    r.expect(f"{R}.garrote.shown and not {R}.layers.shank.shown and {R}.garrote.name.text == 'Sort11290'", "after Ghostly Strike: Garrote, ahead of Shank")
    r.expect(f"{R}.garrote.drainLeft > 0.9 and {R}.garrote.drainLeft < 1", "draining line running")
    r.do("Advance(3)")
    r.expect(f"{R}.garrote.drainLeft < 0.6 and {R}.garrote.drainLeft > 0.4", "line about half way after ~3.5 s of 7")
    r.do("STATE.stealthed = true; Advance(0.2)")
    r.expect(f"not {R}.garrote.shown", "never while stealthed")
    r.do("STATE.stealthed = false; Advance(0.2)")
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 11290); Advance(0.2)')
    r.expect(f"not {R}.garrote.shown and {G}.endReason == 'garrote cast' and {R}.layers.shank.shown", "ends on our Garrote cast")
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 14278); Advance(7.2)')
    r.expect(f"not {R}.garrote.shown and {G}.endReason == 'window end'", "ends when the window ends")
    r.do('RH.db.garroteWindow = 4; Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 14278)')
    r.expect(f"{G}.endAt - {G}.startAt == 4", "window setting honoured")
    r.do('STATE.unusable = { [11290] = true }; Advance(0.6)')
    r.expect(f"{R}.garrote.shown", "unusable for lack of energy: kept")
    r.do('STATE.unusable = nil; STATE.blocked = { [11290] = true }; Advance(0.3)')
    r.expect(f"not {R}.garrote.shown and {G}.endReason == 'not usable'", "usable flag off for another reason: ended")
    r.do('STATE.blocked = nil; Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 14278); STATE.target = false; Fire("PLAYER_TARGET_CHANGED"); Advance(0.2)')
    r.expect(f"{G}.endReason == 'target lost' and not {R}.garrote.shown", "ends when the target is lost")
    r.do('STATE.target = true; Fire("PLAYER_TARGET_CHANGED"); Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 14278); inCombat = false; Fire("PLAYER_REGEN_ENABLED")')
    r.expect(f"{G}.endReason == 'combat end'", "ends with combat")
    r.do('inCombat = true; Fire("PLAYER_REGEN_DISABLED"); RH.db.reminders.garrote = "off"; Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 14278); Advance(0.2)')
    r.expect(f"not {R}.garrote.shown", "level off: hidden")
    r.do('RH.db.reminders.garrote = "savoir"; Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 14278); Advance(0.1)')
    r.expect(f"not {R}.garrote.shown and RH.modules.Console.core.pops:IsShown()", "level 'savoir': a pop, no slot")
    r.expect("""(function() local g, u0, u05, u1, c = false, false, false, false, false
        for _, x in ipairs(NightbladeDB.diag.garrote) do
            if x.ev == 'ghostly' then g = true end
            if x.ev == 'usable' and x.at == 0 then u0 = true end
            if x.ev == 'usable' and x.at == 0.5 then u05 = true end
            if x.ev == 'usable' and x.at == 1 then u1 = true end
            if x.ev == 'garrote cast' then c = true end
        end return g and u0 and u05 and u1 and c end)()""", "diag: cast, usable flag at 0 / 0.5 / 1 s, Garrote cast")
    r.expect("(function() for _, x in ipairs(NightbladeDB.diag.garrote) do if x.ev == 'description' and x.numbers == '125 15 7 1' then return true end end end)()",
             "diag: description numbers (percentages left out of the window choice)")
    r.do("STATE.desc[14278] = 'Pendant 10 s, puis 7 s.'")
    r.expect(f"{G}.WindowFromDescription() == nil", "two plausible numbers: ambiguous, not used")
    r.do('Slash(""); RH.modules.Options.ctl.garroteWindow.plus.scripts.OnClick()')
    r.expect("RH.db.garroteWindow == 5 and RH.db.garroteWindowSet == true and RH.modules.Options.spellRows.garrote.shown and RH.modules.Options.garroteWindow.shown",
             "settings: Garrote row and its window stepper")


def rotation_runs():
    """0.6.0: rotation mode."""
    R = "RH.modules.Reminders"
    RO = "RH.modules.Rotation"
    U = "RH.modules.RotationUI"
    r = Run("rotation faire fondre")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"{RO}.db.enabled == false and #{RO}.db.list == 3 and {RO}.db.list[1].name == 'Faire fondre' and {RO}.db.list[3].name == 'Instinct' and {RO}.db.active == 1",
             "new install: the three templates (1.4.0: Instinct), « Faire fondre » active, rotations off")
    r.expect("NightbladeRotationLabel.shown and NightbladeRotationLabel.text.text == 'ROTATION COUPÉE' and NightbladeRotationLabel.hole.shown",
             "label: hollow diamond, rotation coupée")
    def cast(i):
        r.do(f'Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", {i}); Advance(0.45)')
    def cur():
        return f"{U}.cur and {U}.layer.shown and {U}.cur.key"
    # Enable with a click on the label.
    r.do("NightbladeRotationLabel.scripts.OnClick(NightbladeRotationLabel, 'LeftButton'); Advance(0.1)")
    r.expect(f"{RO}.db.enabled and NightbladeRotationLabel.text.text == 'FAIRE FONDRE' and {U}.toastText == 'Rotation : Faire fondre'",
             "left click: on, toast")
    # Before the pull: stealthed with a hostile target -> opener.
    r.do('STATE.stealthed = true; STATE.target = true; STATE.targetCP = 0; Fire("PLAYER_TARGET_CHANGED"); Advance(0.2)')
    r.expect(f"{cur()} == 'cheap' and {U}.cur.state == 'ready'", "pre-pull, stealthed: Coup bas")
    r.do('STATE.stealthed = false; Advance(0.2)')
    r.expect(f"not {U}.layer.shown and RH.modules.Console.core.slot.alpha == 0", "not stealthed, out of combat: nothing")
    r.do('STATE.stealthed = true; Advance(0.2)')
    cast(1833)
    r.do('STATE.stealthed = false; STATE.targetCP = 2; inCombat = true; Fire("PLAYER_REGEN_DISABLED"); Advance(0.2)')
    r.expect(f"{cur()} == 'hemo' and {RO}.TimerLeft('stun') > 3", "Coup bas cast: Hémorragie next; stun timer 4 s")
    r.expect(f"{U}.state.ringAt ~= nil", "transition ring fired")
    # 0.5.2's Garrote suggestion must not take the slot out of turn.
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 14278); Advance(0.45)')
    r.expect(f"not {R}.garrote.shown and {cur()} == 'shank' and RH.modules.Garrote.Active()",
             "Ghostly Strike cast out of order jumps after it (Rupture skipped: 2 points); the 0.5.2 Garrote window does not take the slot")
    r.do("RH.modules.Rotation.Restart('test'); Advance(0.15)")
    r.expect(f"{cur()} == 'hemo'", "restart: first step whose condition holds (no stealth: Hémorragie)")
    cast(17348)
    r.expect(f"{cur()} == 'ghostly'", "Frappe fantomatique next")
    r.do("STATE.cooldowns[14278] = true; Advance(0.15)")
    r.expect(f"{cur()} == 'shank'", "Frappe en recharge: passée ; Rupture passée (condition 5 points fausse) ; Surin")
    r.do("STATE.cooldowns[1329549] = true; STATE.blocked = { [11290] = true }; RH.modules.Rotation.state.idx = 4; STATE.targetCP = 5; STATE.blocked[11275] = true; Advance(0.15)")
    r.expect(f"{cur()} == 'rupture' and {U}.cur.state == 'energy'", "Rupture (attendre) not usable: waits, dimmed")
    r.do("STATE.blocked = nil; STATE.cooldowns[1329549] = nil; STATE.targetCP = 3")
    r.do("STATE.cooldowns[14278] = nil; RH.modules.Rotation.Restart('test'); Advance(0.15)")
    cast(17348)
    r.do("STATE.targetCP = 4"); cast(14278)
    r.do("STATE.targetCP = 5; Advance(0.15)")
    r.expect(f"{cur()} == 'rupture' and {U}.cur.state == 'ready'", "5 points: Rupture")
    cast(11275)
    r.do("STATE.targetCP = 0; Advance(0.15)")
    r.expect(f"{RO}.TimerLeft('rupture') > 15 and {cur()} == 'shank'", "Rupture timer 16 s (5 points); Surin next")
    # The user's case: no energy for Garrote right now -> Surin first (its place), then Garrot.
    r.do("STATE.unusable = { [11290] = true }; Advance(0.15)")
    r.expect(f"{cur()} == 'shank' and not {R}.garrote.shown", "Surin keeps its place before Garrot")
    cast(1329549)
    r.expect(f"{cur()} == 'garrote' and {U}.cur.state == 'energy' and {U}.layer.inner.alpha == 0.42", "Garrot inside the window, dimmed while energy is short")
    r.expect(f"{U}.deadline and {U}.deadline.kind == 'gswin' and {U}.layer.dl.shown and {U}.layer.secs.text ~= ''", "deadline line + seconds (Ghostly window)")
    r.do("STATE.unusable = nil; Advance(0.15)")
    r.expect(f"{cur()} == 'garrote' and {U}.cur.state == 'ready'", "energy back: Garrot lit")
    r.do("STATE.targetCP = 2"); cast(11290)
    r.expect(f"{cur()} == 'hemo' and {RO}.state.idx == 7", "branch: under 5 points -> Hémorragie")
    cast(17348)
    r.expect(f"{RO}.state.idx == 7 and {cur()} == 'hemo'", "casting branch B keeps the branch")
    r.do("STATE.targetCP = 5; Advance(0.15)")
    r.expect(f"{cur()} == 'deathmark'", "5 points: Marque de la mort")
    cast(1325758)
    r.do("STATE.targetCP = 0; Advance(0.15)")
    r.expect(f"{RO}.state.idx == 2 and {cur()} == 'hemo' and {RO}.TimerLeft('deathmark') > 0", "Ensuite: reprendre à l'étape 2")
    # Timer expiry: Ghostly window gone -> Garrot skipped.
    r.do("RH.modules.Rotation.state.idx = 6; Advance(0.15)")
    r.expect(f"{RO}.state.idx == 7", "Garrot passé (fenêtre fermée)")
    # Resets.
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED"); Advance(0.15)')
    r.expect(f"{RO}.state.idx == 1", "combat end: back to step 1")
    r.do('inCombat = true; Fire("PLAYER_REGEN_DISABLED"); RH.modules.Rotation.state.idx = 4; STATE.targetGuid = 2; Fire("PLAYER_TARGET_CHANGED"); Advance(0.15)')
    r.expect(f"{RO}.state.idx == 2 and {cur()} == 'hemo'", "target changed: restart, no stealth opener")
    r.do("RH.modules.Rotation.state.idx = 5; STATE.stealthed = true; Advance(0.25)")
    r.expect(f"{cur()} == 'cheap'", "Vanish (stealth regained in combat): opener offered again")
    r.do("STATE.stealthed = false; Advance(0.15)")
    # Toggle / next by click, binding and slash, in combat.
    r.do("NightbladeRotationLabel.scripts.OnClick(NightbladeRotationLabel, 'RightButton')")
    r.expect(f"{RO}.db.active == 2 and {U}.toastText == 'Rotation : Stun lock' and NightbladeRotationLabel.text.text == 'STUN LOCK'",
             "right click in combat: next rotation")
    r.do("NightbladeRotationLabel.scripts.OnMouseWheel(NightbladeRotationLabel, -1)")
    r.expect(f"{RO}.db.active == 3", "mouse wheel: next (1.4.0: Instinct third)")
    r.do("NightbladeRotationLabel.scripts.OnMouseWheel(NightbladeRotationLabel, -1)")
    r.expect(f"{RO}.db.active == 1", "mouse wheel: wraps to the first")
    r.do("Nightblade_RotationToggle(); Advance(0.15)")
    r.expect(f"not {RO}.db.enabled and {U}.toastText == 'Rotation coupée' and not {U}.layer.shown and {R}.layers.shank.shown",
             "binding: off; 0.5.2 behaviour back (Surin suggested)")
    r.do("Nightblade_RotationNext()")
    r.expect(f"{RO}.db.active == 2", "binding: next")
    r.do('Slash("rotation on"); Slash("rotation faire fondre")')
    r.expect(f"{RO}.db.enabled and {RO}.db.active == 1", "slash: on, by name")
    r.do('Slash("rotation suivante"); Slash("rotation off")')
    r.expect(f"{RO}.db.active == 2 and not {RO}.db.enabled", "slash: suivante, off")
    r.expect("BINDING_NAME_NIGHTBLADE_ROTATION_TOGGLE == 'Activer / couper la rotation' and BINDING_NAME_NIGHTBLADE_ROTATION_NEXT == 'Rotation suivante'",
             "binding names")
    r.expect("""(function() local c, s, t, x = false, false, false, false
        for _, e in ipairs(NightbladeDB.diag.rotation) do
            if e.ev == 'cast' then c = true end
            if e.ev == 'skip' and e.why then s = true end
            if e.ev == 'timer' then t = true end
            if e.ev == 'reset' and e.why then x = true end
        end return c and s and t and x end)()""", "diag: casts, skips with reason, timers, resets")

    # Stun lock: stun condition, then free play (0.5.2 behaviour).
    r = Run("rotation stun lock")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.do('RH.modules.Rotation.db.active = 2; RH.modules.Rotation.SetEnabled(true)')
    r.do('STATE.stealthed = true; STATE.target = true; Fire("PLAYER_TARGET_CHANGED"); Advance(0.2)')
    cast(1833)
    r.do('STATE.stealthed = false; inCombat = true; Fire("PLAYER_REGEN_DISABLED"); STATE.targetCP = 2; Advance(0.15)')
    cast(17348); cast(14278)
    r.do("STATE.targetCP = 4; Advance(0.15)")
    r.expect(f"{cur()} == 'kidney' and {U}.deadline.kind == 'stun'", "Aiguillon perfide before the stun ends (blue line)")
    r.do("Advance(RH.modules.Rotation.TimerLeft('stun') - 0.5)")
    r.expect(f"{U}.deadline and {U}.deadline.kind == 'late'", "last second: red")
    r.do("Advance(0.8)")
    r.expect(f"{cur()} == 'garrote'", "stun over: Aiguillon passé, Garrot")
    cast(11290); cast(1329549)
    r.do("STATE.targetCP = 5; Advance(0.15)")
    r.expect(f"{cur()} == 'rupture'", "Rupture last")
    cast(11275)
    r.expect(f"{RO}.state.free and not {U}.layer.shown and {R}.layers.shank.shown == false", "Ensuite: jeu libre; the slot goes back to 0.5.2 (Surin cooling here)")
    r.do("STATE.cooldowns = {}; Advance(0.2)")

    # Editor.
    r = Run("éditeur de rotation")
    r.do(LOGIN + 'Slash("")')
    r.lua.globals().RH = r.ns
    E = "RH.modules.RotationEditor"
    r.expect(f"{E}.frame and {E}.pool.step[1].shown and {E}.pool.branch[7].shown", "editor: steps and branch row")
    r.do(f"{E}.pool.step[2].down.scripts.OnClick()")
    r.expect(f"{RO}.db.list[1].steps[2].s == 'ghostly' and {RO}.db.list[1].steps[3].s == 'hemo'", "▼ moves a step")
    r.do(f"{E}.DragTo(3, 2)")
    r.expect(f"{RO}.db.list[1].steps[2].s == 'hemo'", "drag (grip) moves it back")
    r.do(f"{E}.frame.add.scripts.OnClick()")
    r.expect(f"{E}.pool.pick[1].shown and (function() for _, b in ipairs({E}.pool.pick) do if b.key == 'ambush' and b.shown then return false end end return true end)()",
             "picker: known spells only (Embuscade not known)")
    r.do(f"(function() for _, b in ipairs({E}.pool.pick) do if b.key == 'evis' then b.scripts.OnClick() end end end)()")
    r.expect(f"{RO}.db.list[1].steps[8].s == 'evis'", "step added")
    r.do(f"(function() {E}.frame.add.scripts.OnClick() for _, b in ipairs({E}.pool.pick) do if b.key == 'branch' then b.scripts.OnClick() end end end)()")
    r.expect(f"{RO}.db.list[1].steps[9].br == true", "branch added")
    r.do(f"{E}.pool.branch[9].del.scripts.OnClick(); {E}.pool.step[8].del.scripts.OnClick()")
    r.expect(f"#{RO}.db.list[1].steps == 7", "steps deleted")
    r.do(f"{E}.pool.step[3].wait.buttons[1].scripts.OnClick(); {E}.pool.step[3].name.scripts.OnClick()")
    r.expect(f"{RO}.db.list[1].steps[3].w == 'wait' and NightbladeRuleWindow.shown and {E}.rule.n == 3",
             "Attendre / Passer; 1.7.0: the step's name opens the rule window")
    r.do(f"{E}.rule.draft[1] = {{ on = 'effect', e = 'gs', t = 'on' }}; {E}.rule.ok.scripts.OnClick()")
    r.expect(f"{RO}.db.list[1].steps[3].c == 'gswin'", "condition chosen in the rule window")
    r.do(f"{E}.frame.after[2].scripts.OnClick()")
    r.expect(f"{RO}.db.list[1].after.mode == 'free'", "Ensuite: jeu libre")
    r.do(f"{E}.frame.reset.scripts.OnClick()")
    r.expect(f"{RO}.db.list[1].steps[3].c == 'always' and {RO}.db.list[1].after.mode == 'repeat'", "Réinitialiser le modèle")
    r.do(f"{E}.frame.bDup.scripts.OnClick()")
    r.expect(f"#{RO}.db.list == 4 and {RO}.db.list[4].name == 'Faire fondre (copie)' and {E}.sel == 4", "Dupliquer")
    r.do(f"{E}.frame.name:SetText('Ma rotation'); {E}.frame.name.scripts.OnEnterPressed({E}.frame.name)")
    r.expect(f"{RO}.db.list[4].name == 'Ma rotation'", "Renommer")
    r.do(f"{E}.frame.play.scripts.OnClick()")
    r.expect(f"{RO}.db.active == 4", "Jouer celle-ci")
    r.do(f"{E}.frame.bDel.scripts.OnClick()")
    r.expect(f"#{RO}.db.list == 3 and {RO}.db.active == 1", "Supprimer")
    r.do(f"{E}.frame.tpl[2].scripts.OnClick(); {E}.frame.bNew.scripts.OnClick()")
    r.expect(f"#{RO}.db.list == 5 and {RO}.db.list[4].name == 'Stun lock' and {RO}.db.list[5].name == 'Nouvelle rotation'", "modèle, nouvelle")

    # Corrupted saved data.
    r = Run("rotation données abîmées")
    r.do("NightbladeDB = { rotations = { enabled = 'oui', active = 7, list = { { name = 5, steps = { { s = 'bogus' }, { s = 'hemo', c = 'zzz' }, 'junk', { br = true, a = 'hemo' } }, after = { mode = 'x', from = 99 } }, 'bad' } } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"#{RO}.db.list == 2 and {RO}.db.list[2].template == 'smart' and {RO}.db.list[1].name == 'Rotation' and #{RO}.db.list[1].steps == 1 and {RO}.db.list[1].steps[1].c == 'always' and {RO}.db.list[1].after.mode == 'free' and {RO}.db.list[1].after.from == 1 and {RO}.db.active == 1 and {RO}.db.enabled == false",
             "validated: bad steps dropped, defaults restored")
    r.expect("(function() for _, e in ipairs(NightbladeDB.diag.rotation) do if e.ev == 'validated' and e.dropped > 0 then return true end end end)()", "diag: repairs recorded")
    r.do('RH.modules.Rotation.SetEnabled(true); STATE.target = true; inCombat = true; Fire("PLAYER_REGEN_DISABLED"); Advance(0.3)')
    r.expect(f"{cur()} == 'hemo'", "repaired rotation plays")


def readings_runs():
    """0.6.0: fixes from the 0.5.2 in-game readings."""
    H = "RH.modules.HealOverlay"
    r = Run("relevés 0.5.2")
    r.do("""STATE.spellNames = { [746] = 'Premiers soins', [18610] = 'Premiers soins' }
STATE.desc = { [18610] = 'Rend 2504 points de vie en 8 s.' }
STATE.items = { [2892] = 3 }; STATE.enchant = { mh = { left = 900000, id = 7 } }""" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("NightbladeDB.poisons.dur.mh == nil", "poison found half used at login: no full length learned")
    r.expect("RH.modules.Poisons.STANDARD_DUR == 1800", "standard 30 min used for the sweep meanwhile")
    r.do('STATE.playerChannel = true; Fire("UNIT_SPELLCAST_CHANNEL_START", "player", "c", 18610); Fire("UNIT_SPELLCAST_CHANNEL_START", "player", "c", 18610)')
    r.expect("""(function() local n = 0 for _, e in ipairs(NightbladeDB.diag.healEvents) do if e.what == 'start bandage' then n = n + 1 end end return n == 1 end)()""",
             "channel start seen twice: one bandage")
    r.do('Advance(0.5); Fire("UNIT_HEALTH", "player"); Advance(0.6)')
    r.expect(f"not {H}.lead.shown", "no lead piece between ticks")
    r.do("Advance(2)")
    r.expect(f"not {H}.lead.shown and {H}.hot.value == 2504", "no tick for 1.5 periods (full health): no lead piece; 1.0.4: the watermark waits for the health (no timer)")


def editor061_runs():
    """0.6.1: menu popup, caret texture, glyphs, labels, loop editor, row pools."""
    E = "RH.modules.RotationEditor"
    RO = "RH.modules.Rotation"
    r = Run("éditeur 0.6.1")
    r.do(LOGIN + 'Slash("")')
    r.lua.globals().RH = r.ns
    # Drop-down: top-level, opaque, sized to its widest item, closed by every route.
    r.do(f"{E}.frame.afterFrom.scripts.OnClick({E}.frame.afterFrom)")
    pop = "NightbladeMenuPopup"
    r.expect(f"{pop}.shown and {pop}.strata == 'FULLSCREEN_DIALOG' and {pop}._level >= 100 and {pop}.bg.alpha == 1 and NightbladeMenuCatcher.shown",
             "menu: FULLSCREEN_DIALOG, opaque, with an outside-click catcher")
    r.expect(f"{pop}.items[1].bg.alpha == 1 and {pop}.items[1].opaque", "menu items opaque")
    r.expect(f"""(function()
        for _, it in ipairs({pop}.items) do
            if it.shown and it.label:GetStringWidth() + 16 > it.width then return false end
        end
        return {pop}.width >= 200
    end)()""", "panel as wide as its widest sentence")
    r.do("NightbladeMenuCatcher.scripts.OnClick(NightbladeMenuCatcher)")
    r.expect(f"not {pop}.shown", "click outside closes")
    r.do(f"{E}.frame.afterFrom.scripts.OnClick({E}.frame.afterFrom); NightbladeOptionsWindow.scroll.scripts.OnMouseWheel(NightbladeOptionsWindow.scroll, -1)")
    r.expect(f"not {pop}.shown", "scrolling the settings closes")
    r.do(f"{E}.frame.afterFrom.scripts.OnClick({E}.frame.afterFrom); NightbladeOptionsWindow:Hide(); if NightbladeOptionsWindow.scripts.OnHide then NightbladeOptionsWindow.scripts.OnHide(NightbladeOptionsWindow) end")
    r.expect(f"not {pop}.shown", "closing the window closes it")
    r.do(f"RH.modules.Options.Open(); {E}.frame.afterFrom.scripts.OnClick({E}.frame.afterFrom); NightbladeOptionsWindow.shown = false; Advance(0.1)")
    r.expect(f"not {pop}.shown", "defensive: hidden whenever its owner is not visible")
    r.do("RH.modules.Options.Open()")
    r.expect("(function() for _, n in ipairs(UISpecialFrames) do if n == 'NightbladeMenuPopup' then return true end end end)()", "Escape closes it")
    # Caret texture, short labels fitting their buttons.
    r.expect(f"{E}.pool.step[1].cond.arrow.texture:find('caret$') and {E}.pool.step[1].cond.arrow.objectType == 'Texture'", "caret is a texture")
    r.expect(f"""(function()
        for _, row in pairs({E}.pool.step) do
            if row.shown and row.cond.label:GetStringWidth() > row.cond.width - 24 then return false end
        end
        for _, row in pairs({E}.pool.branch) do
            if row.shown and row.cond.label:GetStringWidth() > row.cond.width - 24 then return false end
        end
        return true
    end)()""", "closed condition labels fit before the caret")
    r.do(f"{RO}.db.list[1].steps[6].c = 'gswin'; {E}.Refresh()")
    r.expect(f"{E}.pool.step[6].cond.label.text == 'fenêtre de Frappe'", "short label on the closed button")
    # Ensuite explanations and the priority loop editor.
    r.expect(f"{E}.frame.after[1].note.text == 'La séquence recommence à cette étape.' and {E}.frame.after[3].note.text:find('première ligne')",
             "one-line explanation for each choice")
    r.do(f"{E}.frame.after[3].scripts.OnClick()")
    r.expect(f"{RO}.db.list[1].after.mode == 'loop' and {E}.pool.loop[1].shown and #{RO}.db.list[1].after.loop == 4 and {RO}.db.list[1].after.loop[1].s == 'rupture'",
             "loop selected: its default lines shown")
    r.do(f"{E}.pool.loop[1].down.scripts.OnClick()")
    r.expect(f"{RO}.db.list[1].after.loop[2].s == 'rupture'", "loop line moved")
    r.do(f"{E}.frame.loopAdd.scripts.OnClick(); (function() for _, b in pairs({E}.pool.loopPick) do if b.key == 'evis' then b.scripts.OnClick() end end end)()")
    r.expect(f"{RO}.db.list[1].after.loop[5].s == 'evis'", "loop line added from the known spells")
    r.do(f"{E}.pool.loop[5].del.scripts.OnClick()")
    r.expect(f"#{RO}.db.list[1].after.loop == 4", "loop line deleted")
    r.do(f"{RO}.SetLoop(1, 1, 'c', 'cp3')")
    r.expect(f"{RO}.db.list[1].after.loop[1].c == 'cp3'", "loop line condition")
    # Rows never show both kinds; hidden rows keep nothing visible.
    check = f"""(function()
        local _, rot = {E}.sel, {RO}.db.list[{E}.sel or {RO}.db.active]
        local n = #rot.steps
        for k, row in pairs({E}.pool.step) do
            local b = {E}.pool.branch[k]
            if row.shown and b and b.shown then return false end
            if k > n and row.shown then return false end
            if row.shown and rot.steps[k].br then return false end
        end
        for k, b in pairs({E}.pool.branch) do
            if k > n and b.shown then return false end
            if b.shown and not rot.steps[k].br then return false end
        end
        return true
    end)()"""
    r.expect(check, "rows: one kind each")
    r.do(f"{E}.sel = 2; {E}.Refresh()")
    r.expect(check, "switched to Stun lock: no branch row left over")
    r.do(f"{E}.sel = 1; {E}.Refresh(); {E}.pool.branch[7].up.scripts.OnClick()")
    r.expect(check + f" and {RO}.db.list[1].steps[6].br", "branch moved up")
    r.do(f"{E}.pool.branch[6].down.scripts.OnClick()")
    r.expect(check + f" and {RO}.db.list[1].steps[7].br", "branch moved down")
    r.do(f"{E}.pool.step[2].del.scripts.OnClick(); {E}.pool.step[2].del.scripts.OnClick()")
    r.expect(check, "steps deleted")
    r.do(f"{E}.frame.add.scripts.OnClick(); (function() for _, b in pairs({E}.pool.pick) do if b.key == 'hemo' then b.scripts.OnClick() end end end)()")
    r.expect(check + f" and #{RO}.db.list[1].steps == 6", "step re-added")
    # Lone arrow centred.
    r.expect(f"{E}.pool.step[6].up.points[1][1] == 'LEFT' and not {E}.pool.step[6].down.shown", "last row: lone ▲ centred")
    # Corrupted loop data.
    r2 = Run("boucle abîmée")
    r2.do("NightbladeDB = { rotations = { enabled = false, active = 1, list = { { name = 'X', steps = { { s = 'hemo' } }, after = { mode = 'loop', loop = { { s = 'bogus' }, { s = 'shank', c = 'nope' }, 'junk' } } } } } }" + LOGIN)
    r2.lua.globals().RH = r2.ns
    r2.expect(f"#{RO}.db.list[1].after.loop == 1 and {RO}.db.list[1].after.loop[1].s == 'shank' and {RO}.db.list[1].after.loop[1].c == 'always'",
              "loop validated")


def condition_runs():
    """1.7.0: composed conditions (Rotation.lua) and the rule window (RotationEditor.lua)."""
    RO, E = "RH.modules.Rotation", "RH.modules.RotationEditor"
    r = Run("conditions composées", lang="en")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.do("""RO = RH.modules.Rotation
CP = function(op, v) return { on = 'cp', op = op, v = v } end
SP = function(s, t) return { on = 'spell', s = s, t = t } end
EF = function(e, t, v) return { on = 'effect', e = e, t = t, v = v } end
ST = function(v) return { on = 'stealth', v = v } end
-- A timer with so many seconds left.
TIMER = function(name, left) RO.timers[name] = { at = GetTime() - 1, ends = GetTime() + left, dur = left + 1 } end
-- The nine old keys and their clause.
OLD = { cp5 = CP('ge', 5), lt5 = CP('le', 4), cp3 = CP('ge', 3), le3 = CP('le', 3), stealth = ST(true),
        gswin = EF('gs', 'on'), stun = EF('stun', 'on'), norup = EF('rupture', 'off') }
STATE.target = true; Fire("PLAYER_TARGET_CHANGED")""")

    # Canonical storage, and back.
    r.expect("(function() for key, k in pairs(OLD) do if RO.ValidCond({ k }) ~= key then return false end end return true end)()",
             "a clause that says what an old key says is stored as that key")
    r.expect("RO.ValidCond({}) == 'always' and #RO.Clauses('always') == 0 and RO.ValidCond('cp3') == 'cp3'", "no clause: always; old keys kept")
    r.expect("RO.ValidCond({ OLD.cp5, CP('ge', 5) }) == 'cp5'", "the same clause twice: once")
    r.expect("""(function() for key in pairs(OLD) do
        local k = RO.Clauses(key)
        if #k ~= 1 or RO.ValidCond(k) ~= key then return false end
        k[1].on = 'x'                                   -- a copy: the original is untouched
        if RO.ValidCond(RO.Clauses(key)) ~= key then return false end
    end return true end)()""", "an old key opens as its clause")
    r.expect("""(function() local c = { CP('ge', 2), EF('garrote', 'lt', 3) } local v = RO.ValidCond(c)
        return v ~= c and v[1] ~= c[1] and #v == 2 and v[1].op == 'ge' and v[1].v == 2 and v[2].e == 'garrote' and v[2].t == 'lt' and v[2].v == 3 end)()""",
             "two clauses: a clean copy")

    # Malformed conditions.
    r.do("""BAD = { 5, true, 'zzz', { 5 }, { 'cp5' }, { on = 'cp', op = 'ge', v = 2 }, { [2] = CP('ge', 2) }, { CP('gt', 2) }, { CP('ge', 6) },
        { CP('ge', -1) }, { CP('ge', 2.5) }, { CP('ge', '2') }, { CP('ge', 0/0) }, { CP('ge') }, { ST('yes') }, { ST() }, { SP('nope', 'ready') },
        { SP('finisher', 'ready') }, { SP({}, 'ready') }, { SP('hemo', 'on') }, { SP('hemo') }, { SP() }, { EF('nope', 'on') }, { EF('finisher', 'on') }, { EF({}, 'on') }, { EF('#12x', 'on') }, { EF('rupture', 'ready') },
        { EF('rupture', 'lt') }, { EF('rupture', 'lt', 0) }, { EF('rupture', 'lt', 31) }, { EF('rupture', 'lt', {}) }, { { on = {} } }, { {} },
        { CP('ge', 2), 'junk' }, { CP('ge', 2), ST(true), CP('le', 4) } }""")
    r.expect("(function() for i, c in ipairs(BAD) do if RO.ValidCond(c) ~= nil then return false end end return RO.ValidCond(nil) == nil end)()", "malformed: refused")
    r.do("""RO.db.list = { { name = 'Bad', steps = {}, after = { mode = 'loop', from = 1, loop = {} } } }
for i, c in ipairs(BAD) do
    RO.db.list[1].steps[2 * i - 1] = { s = 'hemo', c = c }
    RO.db.list[1].steps[2 * i] = { br = true, a = 'evis', b = 'hemo', c = c }
    RO.db.list[1].after.loop[i] = { s = 'hemo', c = c }
end
RO.db.list[2] = { name = 'Good', steps = { { s = 'hemo', c = { CP('eq', 2), ST(false), junk = 1 } }, { s = 'hemo', c = { CP('ge', 3) } }, { br = true, a = 'evis', b = 'hemo', c = {} } },
    after = { mode = 'loop', from = 1, loop = { { s = 'shank', c = { SP('shank', 'usable') } } } } }
RO.Validate()""")
    r.expect("""(function() local R = RO.db.list[1]
        if #R.steps ~= 2 * #BAD or #R.after.loop ~= #BAD then return false end
        for _, st in ipairs(R.steps) do if st.c ~= (st.br and 'cp5' or 'always') then return false end end
        for _, l in ipairs(R.after.loop) do if l.c ~= 'always' then return false end end
        return true end)()""", "saved data: a malformed composed condition is repaired like a malformed key")
    r.expect("""(function() local R = RO.db.list[2] local c = R.steps[1].c
        return #c == 2 and c.junk == nil and c[1].op == 'eq' and c[2].v == false and R.steps[2].c == 'cp3' and R.steps[3].c == 'cp5'
            and R.after.loop[1].c[1].t == 'usable' end)()""", "saved data: good ones kept, stored as the old key when there is one; no empty branch")
    r.do("DUP = RO.db.list[RO.Duplicate(2)]")
    r.expect("DUP.steps[1].c ~= RO.db.list[2].steps[1].c and DUP.steps[1].c[1] ~= RO.db.list[2].steps[1].c[1] and DUP.steps[1].c[1].v == 2",
             "a copied rotation shares no clause with the original")
    r.do("RO.SetLoop(2, 1, 'c', { SP('nope', 'ready') })")
    r.expect("RO.db.list[2].after.loop[1].c[1].t == 'usable'", "SetLoop: a malformed condition changes nothing")

    # Evaluation. Raw clauses against the old keys, in every state that matters.
    same = "(function() for key, k in pairs(OLD) do if RO.Cond({ k }) ~= RO.Cond(key) then return false end end return true end)()"
    for cp in range(6):
        r.do(f"STATE.targetCP = {cp}")
        r.expect(same, f"clauses = old keys at {cp} points")
        r.expect(f"RO.Cond({{ CP('ge', 2) }}) == {str(cp >= 2).lower()} and RO.Cond({{ CP('le', 1) }}) == {str(cp <= 1).lower()} "
                 f"and RO.Cond({{ CP('eq', 4) }}) == {str(cp == 4).lower()}", f"at least / at most / exactly, {cp} points")
    r.do("STATE.targetCP = MakeSecret(5)")
    r.expect(same + " and RO.Cond('lt5') and RO.Cond({ CP('le', 1) }) and not RO.Cond({ CP('ge', 2) }) and not RO.Cond({ CP('eq', 5) })",
             "points hidden: few points")
    r.do("STATE.targetCP = 3; STATE.stealthed = true")
    r.expect(same + " and RO.Cond({ ST(true) }) and not RO.Cond({ ST(false) })", "in stealth")
    r.do("STATE.stealthed = false")
    r.expect(same + " and not RO.Cond({ ST(true) }) and RO.Cond({ ST(false) })", "out of stealth")
    for name in ("rupture", "garrote", "deathmark", "stun", "gs"):
        r.do(f"RO.timers.{name} = nil")
        r.expect(f"{same} and not RO.Cond({{ EF('{name}', 'on') }}) and RO.Cond({{ EF('{name}', 'off') }}) and RO.Cond({{ EF('{name}', 'lt', 3) }})", f"{name}: over")
        r.do(f"TIMER('{name}', 5)")
        r.expect(f"{same} and RO.Cond({{ EF('{name}', 'on') }}) and not RO.Cond({{ EF('{name}', 'off') }}) and not RO.Cond({{ EF('{name}', 'lt', 3) }}) "
                 f"and RO.Cond({{ EF('{name}', 'lt', 6) }})", f"{name}: 5 s left")
        r.do(f"TIMER('{name}', 2)")
        r.expect(f"RO.Cond({{ EF('{name}', 'on') }}) and RO.Cond({{ EF('{name}', 'lt', 3) }})", f"{name}: 2 s left")
    # The old keys' special cases.
    r.do("TIMER('gs', 5); STATE.blocked = { [11290] = true }")
    r.expect(same + " and not RO.Cond({ EF('gs', 'on') }) and RO.Cond({ EF('gs', 'off') })", "Strike window closed early by the game's usable flag: not running, so over")
    r.do("STATE.blocked = nil; RO.timers.rupture = nil; KEPT = RH.modules.Kill.RuptureActive; RH.modules.Kill.RuptureActive = function() return true end")
    r.expect(same + " and not RO.Cond({ EF('rupture', 'off') }) and RO.Cond({ EF('rupture', 'on') })", "Rupture still listed by the kill model: not over, so running")
    r.do("RH.modules.Kill.RuptureActive = KEPT")
    # A spell of mine, in combat (hidden cooldown numbers).
    r.do('inCombat = true; Fire("PLAYER_REGEN_DISABLED")')
    r.expect("RO.Cond({ SP('shank', 'ready') }) and not RO.Cond({ SP('shank', 'cd') }) and RO.Cond({ SP('shank', 'usable') })", "ready, usable")
    r.do("STATE.cooldowns[1329549] = true; Advance(2)")
    r.expect("not RO.Cond({ SP('shank', 'ready') }) and RO.Cond({ SP('shank', 'cd') })", "on cooldown")
    r.do("STATE.cooldowns = {}; STATE.unusable = { [1329549] = true }; Advance(2)")
    r.expect("RO.Cond({ SP('shank', 'ready') }) and not RO.Cond({ SP('shank', 'usable') })", "short of energy: ready but not usable")
    r.do("STATE.unusable = nil")
    r.expect("not RO.Cond({ SP('ambush', 'usable') }) and not RO.Cond({ SP('ambush', 'cd') })", "a spell not learned: never usable")
    r.do("STATE.secretFlags = true")
    r.expect("RO.Cond({ SP('shank', 'ready') }) and not RO.Cond({ SP('shank', 'cd') })", "hidden flags: nothing raised, taken as ready")
    r.do("STATE.secretFlags = false")
    # Two clauses.
    r.do("RO.timers.rupture = nil; STATE.targetCP = 2; TWO = { EF('rupture', 'off'), CP('ge', 2) }")
    r.expect("RO.Cond(TWO)", "both true")
    r.do("STATE.targetCP = 1")
    r.expect("not RO.Cond(TWO)", "second false")
    r.do("STATE.targetCP = 2; TIMER('rupture', 5)")
    r.expect("not RO.Cond(TWO)", "first false")

    # In a sequence: the settling moment after a cast, and the slot's deadline.
    r.do("""RO.timers.rupture = nil; STATE.targetCP = 1
RO.db.list = { { name = 'Seq', steps = { { s = 'rupture', c = { EF('rupture', 'off'), CP('ge', 2) }, w = 'wait' }, { s = 'hemo', c = 'always', w = 'wait' } }, after = { mode = 'free', from = 1, loop = {} }, auto = {} } }
RO.db.active = 1; RO.db.enabled = true; RO.state.lastCast = GetTime(); RO.Restart('test'); EV = RO.Evaluate()""")
    r.expect("EV.key == 'rupture' and EV.settling", "points may still arrive just after a cast: the step waits")
    r.do("RO.state.lastCast = GetTime() - 1; EV = RO.Evaluate()")
    r.expect("EV.key == 'hemo'", "then it is skipped")
    r.do("TIMER('rupture', 5); STATE.targetCP = 1; RO.state.lastCast = GetTime(); RO.Restart('test'); EV = RO.Evaluate()")
    r.expect("EV.key == 'hemo'", "false for another reason than the points: skipped at once")
    r.expect("RO.CondDeadline('gswin') == 'gswin' and select(2, RO.CondDeadline({ CP('ge', 2), EF('gs', 'on') })) == 'gs' and RO.CondDeadline('stun') == 'stun' "
             "and RO.CondDeadline(TWO) == nil and RO.CondDeadline('cp5') == nil and RO.CondDeadline(nil) == nil", "the deadline of a composed condition")
    r.do("""TIMER('stun', 3); STATE.targetCP = 3
RO.db.list[1].steps = { { s = 'kidney', c = { EF('stun', 'on'), CP('ge', 2) }, w = 'wait' } }; RO.Restart('test'); Advance(0.15)""")
    r.expect("RH.modules.RotationUI.cur.key == 'kidney' and RH.modules.RotationUI.deadline.kind == 'stun'", "played in the slot, with the stun's line")

    # Texts.
    r.do("STATE.spellNames = { [11275] = 'Rupture', [11290] = 'Garrote', [1329549] = 'Shank', [14278] = 'Ghostly Strike' }; GetLocale = function() return 'enUS' end")
    def texts(code, short, full):
        got = r.eval(f"{{ RO.CondShort({code}), RO.CondSentence({code}) }}")
        if (got[1], got[2]) != (short, full):
            print("[conditions composées] FAILED text:", code, got[1], "|", got[2])
            sys.exit(1)
    texts("'always'", "always", "Always shown.")
    texts("'cp5'", "at 5 points", "Shown when you have at least 5 combo points.")
    texts("'norup'", "Rupture over", "Shown when Rupture is over.")
    texts("{ EF('rupture', 'off'), CP('ge', 2) }", "Rupture over and at least 2 points", "Shown when Rupture is over and you have at least 2 combo points.")
    texts("{ CP('ge', 1), ST(false) }", "at least 1 point and out of stealth", "Shown when you have at least 1 combo point and you are out of stealth.")
    texts("{ CP('eq', 0) }", "no points", "Shown when you have no combo points.")
    texts("{ SP('shank', 'cd'), EF('garrote', 'lt', 3) }", "Shank on cooldown and Garrote < 3 s", "Shown when Shank is on cooldown and Garrote ends in less than 3 s.")
    texts("{ EF('stun', 'off'), EF('gs', 'lt', 2) }", "stun over and Strike window < 2 s", "Shown when the stun is over and the Ghostly Strike window ends in less than 2 s.")
    r.expect("""(function()
        local function src(k) local kind, label, note = RO.ClauseSource(k) return kind .. '|' .. label .. '|' .. note end
        return src(OLD.norup) == 'timer|timer|Timer from your last Rupture: 8, 10, 12, 14, 16 s.' and RO.TIMER_NOTE.norup == nil and src(OLD.gswin) == 'timer|timer|' .. RO.TIMER_NOTE.gswin
            and src(OLD.stun) == 'timer|timer|' .. RO.TIMER_NOTE.stun and src(OLD.cp3) == 'live|read live|' .. RO.TIMER_NOTE.cp3
            and src(ST(false)) == 'live|read live|' .. RO.TIMER_NOTE.stealth
            and src(EF('garrote', 'on')) == 'timer|timer|Timer from your last Garrote: 18 s.'
            and src(SP('shank', 'cd')):find('not for how long') and src(SP('shank', 'usable')):find('energy included') end)()""", "source and note of each clause")
    r.do("NightbladeDB.lang = 'fr'")
    texts("{ EF('rupture', 'off'), CP('ge', 2) }", "fin de Rupture et au moins 2 points", "Affiché quand Rupture a pris fin et quand il y a au moins 2 points de combo.")
    texts("'norup'", "Rupture terminée", "Affiché quand Rupture a pris fin.")
    # Every text of the conditions and of the rule window has its French.
    fr = r.eval("RH.LOCALES.fr")
    rot, ed = (open(os.path.join(ADDON, f), encoding="utf-8").read() for f in ("Rotation.lua", "RotationEditor.lua"))
    part = rot[rot.index("-- Composed conditions (1.7.0)"):rot.index("-- 1.4.0: a loop line may name")] + ed[ed.index("-- The rule window (1.7.0)"):ed.index("-- Rows\n")]
    keys = set()
    for call in re.findall(r"\bL[\[(](.*)", part):
        keys.update(re.findall(r'"((?:[^"\\]|\\.)*)"', call.split(", Rot.")[0]))
    keys -= {"ready", "cd", "on", "rupture", "off", "ge", "le", "eq", "lt", "loop", "usable", "gs"}
    missing = [k for k in keys if fr[k] is None]
    if len(keys) < 55 or missing:
        print("[conditions composées] FAILED: French missing:", len(keys), missing)
        sys.exit(1)

    # The rule window.
    r = Run("fenêtre de règle", lang="en")
    r.do(LOGIN + 'Slash("")')
    r.lua.globals().RH = r.ns
    r.do("""E = RH.modules.RotationEditor; RO = RH.modules.Rotation; WIN = function() return NightbladeRuleWindow end
CLICK = function(b) b.scripts.OnClick(b, 'LeftButton') end
-- Opens one of the window's menus and takes a value, as the player does.
PICK = function(menu, label)
    CLICK(menu)
    for _, it in ipairs(NightbladeMenuPopup.items) do if it.shown and it.label.text == label then CLICK(it) return end end
    error('no menu item ' .. label)
end
RO.SetActive(1, true); RO.db.list[1].after.mode = 'loop'; E.Refresh()""")
    steps, loop = "RO.db.list[1].steps", "RO.db.list[1].after.loop"
    r.expect(f"E.pool.step[4].cond.label.text == 'at 5 points' and {steps}[4].c == 'cp5' and NightbladeRuleWindow == nil", "closed button: the old key's text; no window yet")
    r.do("CLICK(E.pool.step[4].cond); W = WIN()")
    r.expect("W.shown and W.strata == 'FULLSCREEN' and W.bg.alpha == 1 and W.title.text == 'Sort11275 · when to show it'", "opened, opaque, over the settings and under the menus")
    r.expect("W.rows[1].subject.label.text == 'combo points' and W.rows[1].detail.label.text == 'at least' and W.rows[1].value.label.text == '5' "
             "and W.rows[1].word.text == 'if' and W.rows[2].word.text == 'and' and not W.rows[2].shown and W.add.shown", "pre-filled with the old key's clause")
    r.expect("W.say.text == 'Shown when you have at least 5 combo points.' and W.sources[1].tag.text == 'read live' and W.sources[1].note.text == RO.TIMER_NOTE.cp5 "
             "and not W.sources[2].tag.shown and W.extra.shown and W.extra.text:find('^Short of energy')", "sentence, source, note, energy")
    # Compose « an effect I place · Garrote · ends in less than 3 s » and « at least 2 ».
    r.do("PICK(W.rows[1].subject, 'an effect I place')")
    r.expect("W.rows[1].detail.label.text == 'Sort11275' and W.rows[1].value.label.text == 'is over' and W.sources[1].tag.text == 'timer'", "another subject: usual values")
    r.do("PICK(W.rows[1].detail, 'Sort11290'); PICK(W.rows[1].value, 'ends in less than 3 s'); CLICK(W.add)")
    r.expect("W.rows[1].value.label.text == 'ends in < 3 s' and W.rows[2].shown and not W.add.shown and W.rows[2].detail.label.text == 'at least' and W.rows[2].value.label.text == '2' "
             "and W.say.text == 'Shown when Sort11290 ends in less than 3 s and you have at least 2 combo points.' and W.sources[2].tag.text == 'read live'", "second clause")
    r.expect(f"{steps}[4].c == 'cp5' and E.pool.step[4].cond.label.text == 'at 5 points'", "nothing saved before OK")
    r.do("SPAN = #NightbladeDB.diag.rotation; CLICK(W.ok)")
    r.expect(f"not W.shown and #{steps}[4].c == 2 and {steps}[4].c[1].e == 'garrote' and {steps}[4].c[1].v == 3 and {steps}[4].c[2].v == 2 "
             "and E.pool.step[4].cond.label.text == 'Sort11290 < 3 s and at least 2 points'", "OK: saved, the sentence on the button")
    r.expect("NightbladeDB.diag.rotation[#NightbladeDB.diag.rotation].why == 'rotation edited'", "through the setter: journaled, sequence restarted")
    r.expect("#E.pool.step[4].cond.label.points == 2 and E.pool.step[4].cond.label.points[2][1] == 'RIGHT'", "a long sentence is cut before the caret")
    # Cancel; the copy.
    r.do("CLICK(E.pool.step[4].cond); PICK(W.rows[2].value, '5'); CLICK(W.rows[1].del)")
    r.expect("W.rows[1].subject.label.text == 'combo points' and W.rows[1].value.label.text == '5' and not W.rows[2].shown", "× on the first clause: the second takes its place")
    r.do("CLICK(W.cancel)")
    r.expect(f"not W.shown and #{steps}[4].c == 2 and {steps}[4].c[2].v == 2", "Cancel changes nothing")
    # × then OK: stored as an old key; × twice: always.
    r.do("CLICK(E.pool.step[4].name)")
    r.expect("W.shown and #W.draft == 2", "a click on the step's name opens the window too")
    r.do("CLICK(W.rows[1].del); PICK(W.rows[1].value, '3'); CLICK(W.ok)")
    r.expect(f"{steps}[4].c == 'cp3' and E.pool.step[4].cond.label.text == '3 points or more'", "stored as the old key")
    r.do("CLICK(E.pool.step[4].cond); CLICK(W.rows[1].del)")
    r.expect("W.rows[1].subject.label.text == 'always' and not W.rows[1].detail.shown and not W.rows[1].del.shown and not W.add.shown "
             "and W.say.text == 'Always shown.' and W.extra.text:find('as soon as the previous one is done', 1, true)", "no clause: always")
    r.do("CLICK(W.ok)")
    r.expect(f"{steps}[4].c == 'always'", "always")
    # Stealth has no third menu; a spell of mine starts on the line's own spell.
    r.do("CLICK(E.pool.step[4].cond); PICK(W.rows[1].subject, 'stealth')")
    r.expect("not W.rows[1].value.shown and W.rows[1].detail.label.text == 'in stealth'", "stealth: two menus")
    r.do("PICK(W.rows[1].detail, 'out of stealth'); CLICK(W.add); PICK(W.rows[2].subject, 'a spell of mine'); PICK(W.rows[2].value, 'is usable')")
    r.do("CLICK(W.ok)")
    r.expect(f"{steps}[4].c[1].v == false and {steps}[4].c[2].s == 'rupture' and {steps}[4].c[2].t == 'usable'", "out of stealth, and this spell usable")
    r.do("CLICK(E.pool.step[4].cond); PICK(W.rows[2].subject, 'combo points'); PICK(W.rows[2].detail, 'at most'); PICK(W.rows[2].value, '0'); PICK(W.rows[2].detail, 'at least')")
    r.expect("W.draft[2].op == 'ge' and W.draft[2].v == 1", "« at least 0 » is never composed")
    r.do("CLICK(W.cancel)")
    # A branch: at least one clause.
    r.do("CLICK(E.pool.branch[7].cond); CLICK(W.rows[1].subject)")
    r.expect("not W.rows[1].del.shown and not W.extra.shown and W.title.text == 'Sort1325758 · when to show it' "
             "and (function() for _, it in ipairs(NightbladeMenuPopup.items) do if it.shown and it.label.text == 'always' then return false end end return true end)()",
             "a branch: no « always », nothing to remove")
    r.do("NightbladeMenuCatcher.scripts.OnClick(NightbladeMenuCatcher); PICK(W.rows[1].value, '4'); CLICK(W.ok)")
    r.expect(f"{steps}[7].br and {steps}[7].c[1].v == 4 and E.pool.branch[7].cond.label.text == 'at least 4 points'", "branch saved")
    # A loop line; one window at a time.
    r.do("CLICK(E.pool.step[1].cond); CLICK(E.pool.loop[2].cond)")
    r.expect("W == NightbladeRuleWindow and W.shown and W.kind == 'loop' and W.n == 2 and not W.extra.shown", "one window: moved to the loop line")
    r.do("CLICK(W.add); CLICK(W.ok)")
    r.expect(f"#{loop}[2].c == 2 and {loop}[2].c[2].e == 'rupture' and {loop}[2].c[2].t == 'off' and {steps}[1].c == 'stealth' "
             "and E.pool.loop[2].cond.label.text == 'at least 5 points and Sort11275 over'", "loop line saved")
    # Every way it closes.
    r.do("CLICK(E.pool.loop[2].cond); CLICK(E.pool.loop[2].cond)")
    r.expect("not W.shown", "the same button closes it")
    r.do("CLICK(E.pool.loop[2].cond); CLICK(E.pool.rot[2].name)")
    r.expect("not W.shown and E.sel == 2", "another rotation selected: closed")
    r.do("CLICK(E.pool.rot[1].name); CLICK(E.pool.loop[2].cond); CLICK(E.pool.loop[2].up)")
    r.expect("not W.shown", "its line moved: closed")
    r.do("CLICK(E.pool.step[2].cond); RO.Changed()")
    r.expect("W.shown", "a plain refresh keeps it open")
    r.do("E.frame.scripts.OnHide(E.frame)")
    r.expect("not W.shown", "the editor hidden: closed")
    r.do("CLICK(E.pool.step[2].cond); CLICK(W.rows[1].subject); NightbladeOptionsWindow.shown = false; Advance(0.1)")
    r.expect("not W.shown and not NightbladeMenuPopup.shown", "never left floating, nor its menu")
    r.expect("(function() for _, n in ipairs(UISpecialFrames) do if n == 'NightbladeRuleWindow' then return true end end end)()", "Escape closes it")
    # In French the texts fit their buttons.
    r = Run("fenêtre de règle en français")
    r.do(LOGIN + 'Slash("")')
    r.lua.globals().RH = r.ns
    r.do("E = RH.modules.RotationEditor; E.pool.step[4].cond.scripts.OnClick(); W = NightbladeRuleWindow")
    r.expect("W.rows[1].subject.label.text == 'points de combo' and W.ok.label.text == 'OK' and W.cancel.label.text == 'Annuler' "
             "and W.say.text == 'Affiché quand il y a au moins 5 points de combo.'", "French window")
    r.expect("""(function()
        for _, k in ipairs({ { on = 'cp', op = 'eq', v = 5 }, { on = 'stealth', v = false }, { on = 'spell', s = 'hemo', t = 'cd' },
                             { on = 'spell', s = 'hemo', t = 'usable' }, { on = 'effect', e = 'gs', t = 'lt', v = 15 }, { on = 'effect', e = 'stun', t = 'on' } }) do
            W.draft[1] = k
            for _, m in ipairs({ W.rows[1].subject, W.rows[1].detail, W.rows[1].value }) do
                m:Refresh()
                if m.label:GetStringWidth() > m.width - 24 then return false end
            end
        end return true end)()""", "French labels fit the three menus")


def effect_runs():
    """1.9.0: any spell with a duration as a tracked effect (Spellbook.lua, Rotation.lua) and the rule window's « lasts » line."""
    def q(s):
        return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\r", "\\r").replace("\n", "\\n") + '"'
    def points(intro, lines):
        return intro + " :" + "".join(f"\r\n {i} point{'s' if i > 1 else ''} : {t}" for i, t in enumerate(lines, 1))
    # The user's own client (French), 2026-12-22. id: line, name, text, duration read.
    SPELLS = [
        (6603, 1, "Attaque", "", None),
        (20577, 1, "Cannibalisme", "Une fois activé, rend 7 % du total des points de vie et 7 % du total des points de mana toutes les 2 s pendant 10 sec. Ne fonctionne que sur les corps des personnages morts-vivants et humanoïdes", 10),
        (11294, 2, "Attaque pernicieuse", "Une attaque instantanée qui inflige 68 points de dégâts en plus des dégâts normaux de votre arme. Vous gagnez 1 point de combo.", None),
        (5277, 2, "Evasion", "Les chances d'esquiver du voleur sont augmentées de 50% pendant 15 sec.", 15),
        (11305, 2, "Sprint", "Augmente la vitesse de déplacement du voleur de 70% pendant 15 sec. N'interrompt pas le camouflage.", 15),
        (11286, 2, "Suriner", "Inflige 75 points de dégâts, interrompt votre attaque et stupéfie la cible pendant 5 sec. La cible doit vous faire face. Tout dégât subi dissipe l’effet. Confère 1 point de combo.", 5),
        (11297, 3, "Assommer", "Stupéfie la cible pendant 45 sec au maximum. Ne fonctionne que sur les humanoïdes qui ne sont pas engagés en combat. Tous les dégâts subis interrompent l’effet.", 45),
        (1787, 3, "Camouflage", "Permet au voleur de se déplacer silencieusement, mais réduit sa vitesse de 25%. Dure jusqu'à ce qu'il soit annulé.", None),
        (14278, 3, "Frappe fantomatique", "Une attaque qui inflige 125 % des dégâts de l’arme (180 % si une dague est équipée en main droite), augmente vos chances d’esquiver de 15 % pendant 7 sec et permet à votre prochaine utilisation", 7),
        (1325758, 3, "Marque de mort", DM_REAL, 6),
        (8643, 4, "Aiguillon perfide", points("Coup de grâce qui étourdit la cible. La durée dépend du nombre de points de combo", [f"{i} secondes" for i in range(2, 7)]), [2, 3, 4, 5, 6]),
        (1833, 4, "Coup bas", "Etourdit la cible pendant 4 sec. Vous devez être camouflé. Vous gagnez 2 points de combo", 4),
        (6774, 4, "Débiter", points("Coup de grâce qui augmente la vitesse d’attaque en mêlée de 30 %. L’effet dure plus longtemps selon le nombre de points de combo", [f"{9 + 3 * i} s" for i in range(5)]), [9, 12, 15, 18, 21]),
        (11300, 4, "Eviscération", points("Coup de grâce qui inflige des dégâts en fonction du nombre de points de combo. Les dégâts sont augmentés par la puissance d’attaque", [f"{266 + 200 * i}-{394 + 200 * i} points de dégâts" for i in range(5)]), None),
        (11198, 4, "Exposer l'armure", points("Coup de grâce qui expose la cible pendant 30 sec et réduit l’armure selon le nombre de points de combo", [f"{450 * i} d’armure" for i in range(1, 6)]), 30),
        (11290, 4, "Garrot", "Garrotte l'ennemi et lui inflige 1177 points de dégâts en 27 sec, augmentés par votre puissance d'attaque. Il faut être camouflé et derrière la cible. Vous gagnez 1 point de combo.", 27),
        (11275, 4, "Rupture", RUP_REAL, [12, 14, 16, 18, 20]),
    ]
    def lua_value(v):
        return "nil" if v is None else "{" + ",".join(map(str, v)) + "}" if isinstance(v, list) else str(v)
    PRE = "STATE.desc, STATE.spellNames, BOOK, LINES = {}, {}, {}, {}\n"
    j = 0
    for tab, name in enumerate(("Général", "Combat", "Finesse", "Assassinat"), 1):
        mine = [s for s in SPELLS if s[1] == tab]
        PRE += f"LINES[{tab}] = {{ {q(name)}, {j}, {len(mine)} }}\n"
        for sid, _, nm, text, _ in mine:
            j += 1
            PRE += (f"BOOK[{j}] = {{ spellID = {sid}, name = {q(nm)}, subName = '', itemType = 1, isPassive = false }}; STATE.known[{sid}] = true; "
                    f"STATE.spellNames[{sid}] = {q(nm)}; STATE.desc[{sid}] = {q(text)}\n")
    PRE += """Enum.SpellBookSpellBank = { Player = 0 }
C_SpellBook = {
    GetNumSpellBookSkillLines = function() return #LINES end,
    GetSpellBookSkillLineInfo = function(i) local l = LINES[i] return { name = l[1], itemIndexOffset = l[2], numSpellBookItems = l[3] } end,
    GetSpellBookItemInfo = function(j) return BOOK[j] end,
}
SAME = function(a, b)
    if type(a) ~= 'table' or type(b) ~= 'table' then return a == b end
    for i = 1, 6 do if a[i] ~= b[i] then return false end end return true
end
EF = function(e, t, v) return { on = 'effect', e = e, t = t, v = v } end
"""
    HARM = """HARM = { [6774] = false, [11305] = false, [5277] = false, [20577] = false }
C_Spell.IsSpellHarmful = function(id) if HARM[id] == nil then return true end return HARM[id] end
"""
    SETUP = """RO, B, E, U = RH.modules.Rotation, RH.modules.Spellbook, RH.modules.RotationEditor, RH.modules.RotationUI
CAST = function(id) Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', id) end"""
    def start(name, pre=HARM, saved="", lang="fr"):
        r = Run(name, lang=lang)
        r.lua.globals().RH = r.ns
        r.do(PRE + pre + saved + LOGIN + SETUP)
        return r
    def rotations(*steps, extra="", loop=""):
        return ("NightbladeDB = { rotations = { enabled = true, active = 1, instinctAdded = true, shankCap = true, " + extra
                + "list = { { name = 'Suivi', steps = { " + ", ".join(steps) + " }, after = { mode = 'loop', loop = { " + loop + " } } } } } }\n")

    # The parser, on the texts and through the book.
    r = start("durée des effets")
    for sid, _, nm, text, want in SPELLS:
        r.expect(f"SAME(B.ParseDuration({q(text)}), {lua_value(want)})", "parsed: " + nm)
        r.expect(f"SAME(B.Duration(RH.SPELL_KEY[{sid}] or '#{sid}'), {lua_value(want)})", "read with the book: " + nm)
    for text, want in (
            (points("Finishing move that increases melee attack speed", [f"{9 + 3 * i} seconds" for i in range(5)]).replace(" :", ":"), [9, 12, 15, 18, 21]),
            ("Lasts 1 min.", 60), ("Dure 1,5 s.", 1.5), ("Lasts 2.5 Secs", 2.5), ("Dure 30\u00a0sec.", 30), ("Dure 30\u202fs", 30), ("pendant 8sec", 8), ("5 minutes, puis 10 secondes", 300),
            ("12 sorts, 5 mines, 3 s’il pleut, 4 s'il neige, 6 sécurités", None), ("", None),
            (points("Rien", ["2 s", "3 s", "4 s", "5 s"]), 5),
            (points("Dure 40 s", ["2 s et 3 s", "3 s", "4 s", "5 s", "6 s"]), 40)):
        r.expect(f"SAME(B.ParseDuration({q(text)}), {lua_value(want)})", "parsed: " + text[:50])
    r.expect("B.ParseDuration(nil) == nil and B.Duration('#424242') == nil and B.Duration('nope') == nil and B.Duration('stun') == nil", "no spell: no duration")
    # On the target or not.
    r.expect("B.OnTarget('rupture') and B.OnTarget('#11198') and not B.OnTarget('snd') and not B.OnTarget('sprint') and not B.OnTarget('#20577') and B.OnTarget('#424242')", "what the game says; unknown: on the target")
    r.expect("""(function() local d, by, n = NightbladeDB.diag.effects, {}, 0
        for _, e in ipairs(d.spells) do by[e.key] = e n = n + 1 end
        return d.harmful == 'C_Spell.IsSpellHarmful' and n == 13 and by.snd.read == '9/12/15/18/21' and by.snd.id == 6774 and by.snd.name == 'Débiter' and by.snd.onTarget == false
            and by['#11198'].read == 30 and by['#11198'].onTarget == true and by.evis == nil and by.sinister == nil end)()""", "journal of the durations read")
    r.do("STATE.desc[5277] = ''; STATE.desc[11305] = MakeSecret('Dure 99 sec'); STATE.desc[11286] = 'Dure 8 sec'; Fire('SPELLS_CHANGED')")
    r.expect("B.Duration('evasion') == 15 and B.Duration('sprint') == 15 and B.Duration('gouge') == 8", "an empty or hidden text keeps what was read; a new one is read")
    r = start("effets, fonction globale", "IsHarmfulSpell = function(id) if id == 11275 then return MakeSecret(false) end return id ~= 6774 end\n")
    r.expect("not B.OnTarget('snd') and B.OnTarget('sprint') and B.OnTarget('rupture') and NightbladeDB.diag.effects.harmful == 'IsHarmfulSpell'", "the global function; a hidden answer: on the target")
    r.expect("(function() for _, e in ipairs(NightbladeDB.diag.effects.spells) do if e.key == 'rupture' then return e.onTarget == 'unknown' end end end)()", "journal: unknown")
    r = start("effets, aucune fonction", "KEPT, STATE.desc = STATE.desc, {}\n")
    r.expect("B.OnTarget('rupture') and B.OnTarget('sprint') and NightbladeDB.diag.effects.harmful == 'none'", "no function: on the target")
    r.expect("not B.OnTarget('snd')", "1.9.1: Slice and Dice is on the rogue, whatever the game says of the spell")
    r.expect("select(2, RO.EffectDuration('rupture')) == 'built-in' and SAME(RO.EffectDuration('rupture'), { 8, 10, 12, 14, 16 }) and RO.EffectDuration('garrote') == 18 "
             "and RO.EffectDuration('deathmark') == 6 and RO.EffectDuration('snd') == nil", "nothing to read: the three built-in durations")
    r.do("inCombat = true; STATE.desc = KEPT")
    r.expect("B.Duration('snd') == nil", "in combat nothing is read")
    r.do("inCombat = false")
    r.expect("SAME(B.Duration('snd'), { 9, 12, 15, 18, 21 })", "a text the game loads late: read when asked again")
    # Death Mark: the 6 s checked in game stay its own, whatever its description's longest time is.
    r.do("STATE.desc[1325758] = 'Marque la cible pendant 6 s. Recharge de 30 sec.'; Fire('SPELLS_CHANGED')")
    r.expect("B.Duration('deathmark') == 30 and RO.EffectDuration('deathmark') == 6 and select(2, RO.EffectDuration('deathmark')) == 'built-in'",
             "Death Mark: what its description says is journaled, not used")
    r.expect("RO.SetEffectDuration('deathmark', 8) and RO.EffectDuration('deathmark') == 8 and RO.SetEffectDuration('deathmark', nil) and RO.EffectDuration('deathmark') == 6",
             "the user may still set it")

    # The order of the sources, and the user's value.
    r = start("durée réglée")
    def dur(e, value, source):
        r.expect(f"SAME((RO.EffectDuration('{e}')), {lua_value(value)}) and select(2, RO.EffectDuration('{e}')) == {'nil' if source is None else repr(source)}", f"{e}: {value} {source}")
    dur("rupture", [12, 14, 16, 18, 20], "description")
    dur("garrote", 27, "description")
    dur("#11198", 30, "description")
    r.expect("RO.SetEffectDuration('#11198', 36) and RO.SetEffectDuration('rupture', { 13, 15, 17, 19, 21.5 })", "set")
    dur("#11198", 36, "user")
    dur("rupture", [13, 15, 17, 19, 21.5], "user")
    r.expect("RO.SetEffectDuration('#11198', { 1, 2, 3, 4, 5 }) == false and RO.SetEffectDuration('rupture', 5) == false and RO.SetEffectDuration('#11198', 601) == false "
             "and RO.SetEffectDuration('#11198', 0.5) == false and RO.SetEffectDuration('#11198', 2.25) == false and RO.SetEffectDuration('stun', 5) == false and RO.SetEffectDuration('gs', 5) == false "
             "and RO.db.effects['#11198'] == 36 and RO.db.effects.stun == nil", "another shape, out of bounds, too precise, a composite effect: refused")
    r.do("RO.SetEffectDuration('#11198', 30); RO.SetEffectDuration('rupture', nil)")
    r.expect("next(RO.db.effects) == nil", "the value read, or nil: nothing stored")
    dur("rupture", [12, 14, 16, 18, 20], "description")
    dur("evis", None, None)
    dur("stun", None, None)
    r.expect("RO.DurationText(30) == '30 s' and RO.DurationText({ 9, 12, 15, 18, 21 }) == '9–21 s'", "short texts")

    # Saved data.
    r = start("durées enregistrées", saved=rotations("{ s = 'hemo' }", extra="""effects = { snd = { 9, 12, 15, 18, 30 }, ['#11198'] = 36.5, sprint = '15', evasion = 0, gouge = 700, cheap = 0/0,
        kidney = { 2, 3, 4, 5 }, garrote = { 1, 2, 3, 4, 5 }, rupture = { 1, 2, 3, 4, 5, 6 }, stun = 5, gs = 7, nope = 5, ['#12x'] = 5, [3] = 4, finisher = 5, deathmark = { 1, 2, 'x', 4, 5 } }, """))
    r.expect("RO.dropped == 13", "malformed durations dropped, and counted")
    r.expect("(function() local n = 0 for _ in pairs(RO.db.effects) do n = n + 1 end return n end)() == 2 and SAME(RO.db.effects.snd, { 9, 12, 15, 18, 30 }) and RO.db.effects['#11198'] == 36.5 "
             "and NightbladeDB.rotations.effects == RO.db.effects", "good ones kept; five numbers for a fixed effect dropped once it is read")
    r.expect("(function() for _, e in ipairs(NightbladeDB.diag.rotation) do if e.ev == 'effect durations' then return e.dropped == 1 end end end)()", "that one journaled")
    r = start("durées enregistrées, illisibles", saved=rotations("{ s = 'hemo' }", extra="effects = 5, "))
    r.expect("next(RO.db.effects) == nil and #RO.db.list == 1", "not a table: empty")

    # A rank learned: the clause and the duration follow.
    r = start("rang appris", saved=rotations("{ s = 'hemo', c = { { on = 'effect', e = '#11197', t = 'off' }, { on = 'cp', op = 'ge', v = 2 } } }", extra="effects = { ['#11197'] = 33 }, ",
                                             loop="{ s = 'hemo', c = { { on = 'effect', e = '#11197', t = 'lt', v = 3 } } }").replace("NightbladeDB", "STATE.spellNames[11197] = \"Exposer l'armure\"; NightbladeDB", 1))
    r.expect("RO.db.list[1].steps[1].c[1].e == '#11198' and RO.db.list[1].after.loop[1].c[1].e == '#11198' and RO.db.effects['#11198'] == 33 and RO.db.effects['#11197'] == nil", "the new rank written in the clauses and the durations")
    r.expect("(function() for _, e in ipairs(NightbladeDB.diag.rotation) do if e.ev == 'spell keys' then return e.rewritten == 3 end end end)()", "journaled")
    r.do("CAST(11198)")
    r.expect("RO.TimerLeft('#11198') == 33", "and its cast starts the timer")

    # Timers.
    r = start("minuteries suivies", saved=rotations("{ s = 'hemo', c = { { on = 'effect', e = 'snd', t = 'lt', v = 3 } } }", "{ br = true, a = 'evis', b = 'hemo', c = { { on = 'effect', e = '#11198', t = 'on' } } }",
                                                    loop="{ s = 'hemo', c = { { on = 'effect', e = 'sprint', t = 'on' } } }"))
    r.do("STATE.target = true; STATE.targetCP = 4; Fire('PLAYER_TARGET_CHANGED'); inCombat = true; Fire('PLAYER_REGEN_DISABLED'); Advance(0.1)")
    r.do("COUNT = function(name) local n = 0 for _, e in ipairs(NightbladeDB.diag.rotation) do if e.ev == 'timer' and e.timer == name then n = n + 1 end end return n end")
    r.do("CAST(6774); CAST(11198); CAST(11305); CAST(20577); CAST(5277); CAST(11294)")
    r.expect("RO.TimerLeft('snd') == 18 and RO.TimerLeft('#11198') == 30 and RO.TimerLeft('sprint') == 15", "4 points spent: 18 s; a # spell; one of the loop")
    r.expect("RO.timers['#20577'] == nil and RO.timers.evasion == nil and RO.timers.sinister == nil", "spells no clause follows: no timer")
    r.do("STATE.targetCP = 5; Advance(0.1); STATE.targetCP = 0; Advance(0.1); CAST(11275); CAST(11290)")
    r.expect("RO.TimerLeft('rupture') == 20 and RO.TimerLeft('garrote') == 27 and COUNT('rupture') == 1 and COUNT('garrote') == 1", "Rupture at 5 points already gone: 20 s; Garrote 27 s; one timer a cast")
    r.do("Advance(2); STATE.targetCP = 0; CAST(6774)")
    r.expect("RO.TimerLeft('snd') == 9", "points unknown: the shortest")
    r.do("CAST(1833); CAST(14278); CAST(1325758)")
    r.expect("RO.TimerLeft('stun') == 4 and RO.TimerLeft('gs') == 7 and RO.TimerLeft('deathmark') == 6 and RO.timers.cheap == nil and RO.timers.ghostly == nil", "the composite effects as before")
    # The clause.
    r.expect("RO.Cond({ EF('snd', 'on') }) and not RO.Cond({ EF('snd', 'off') }) and not RO.Cond({ EF('snd', 'lt', 9) }) and RO.Cond({ EF('snd', 'lt', 10) })", "running")
    r.expect("RO.CondDeadline({ EF('snd', 'on') }) == 'effect' and select(2, RO.CondDeadline({ { on = 'cp', op = 'ge', v = 1 }, EF('#11198', 'on') })) == '#11198' "
             "and RO.CondDeadline({ EF('snd', 'off') }) == nil and RO.CondDeadline({ EF('snd', 'lt', 3) }) == nil and U.DEADLINE.effect", "a deadline while it must run")
    r.do("RO.db.list[1].steps = { { s = 'evis', c = { EF('snd', 'on') }, w = 'wait' } }; STATE.cooldowns = {}; RO.Restart('test'); Advance(0.15)")
    r.expect("U.cur.key == 'evis' and U.deadline.kind == 'effect' and U.layer.secs.text ~= ''", "shown in the slot")
    # Another target.
    r.do("STATE.targetGuid = 2; Fire('PLAYER_TARGET_CHANGED')")
    r.expect("RO.timers['#11198'] == nil and RO.timers.rupture == nil and RO.timers.garrote == nil and RO.timers.deathmark == nil and RO.timers.stun == nil and RO.TimerLeft('gs') > 0 "
             "and RO.TimerLeft('snd') > 8 and RO.TimerLeft('sprint') > 10", "target changed: what sat on it forgotten, the player's own effects go on")
    r.do("Advance(10)")
    r.expect("not RO.Cond({ EF('snd', 'on') }) and RO.Cond({ EF('snd', 'off') }) and RO.Cond({ EF('snd', 'lt', 1) })", "over")
    # The set follows the rotations.
    r.do("RO.SetStep(1, 1, 'c', { EF('evasion', 'off') }); CAST(5277); CAST(6774)")
    r.expect("RO.TimerLeft('evasion') == 15 and RO.TimerLeft('snd') == 0", "a clause changed: its new effect starts a timer, the old one no more")
    r.do("RO.New(); RO.Delete(1); RO.timers.evasion = nil; CAST(5277); CAST(11305)")
    r.expect("RO.timers.evasion == nil and not RO.Followed('sprint')", "its rotation deleted")
    # « Rupture over », the old key.
    r = start("rupture terminée", saved=rotations("{ s = 'rupture', c = 'norup' }"), lang="en")
    r.do("GetLocale = function() return 'enUS' end; STATE.target = true; STATE.targetCP = 5; Fire('PLAYER_TARGET_CHANGED'); inCombat = true; Fire('PLAYER_REGEN_DISABLED'); Advance(0.1); RH.modules.Kill.RuptureActive = function() end; CAST(11275); Advance(19)")
    r.expect("not RO.Cond('norup') and RO.TimerLeft('rupture') > 0", "19 s after a Rupture at 5 points: not over (it was, at 16)")
    r.do("Advance(1.2)")
    r.expect("RO.Cond('norup')", "over after 20 s")
    r.expect("select(3, RO.ClauseSource(RO.Clauses('norup')[1])) == 'Timer from your last Rupture. Read in its description: 12, 14, 16, 18, 20 s.'", "its note")

    # The rule window.
    r = start("fenêtre de règle, durées", lang="en", saved=rotations("{ s = 'hemo' }", "{ s = 'hemo', c = 'norup' }"))
    r.do("""GetLocale = function() return 'enUS' end; Slash("")
CLICK = function(b) b.scripts.OnClick(b, 'LeftButton') end
PICK = function(menu, label)
    CLICK(menu)
    for _, it in ipairs(NightbladeMenuPopup.items) do if it.shown and it.label.text == label then CLICK(it) return end end
    error('no menu item ' .. label)
end
TYPE = function(box, t) box:SetText(t) box.scripts.OnEnterPressed(box) box.scripts.OnEditFocusLost(box) end
BOXES = function(n) local t, row = {}, W.lasts[n]
    if not row.shown then return 'none' end
    for i, b in ipairs(row.boxes) do if b.shown then t[#t + 1] = b.text .. (SAME(b.textColor, { W1.GOLD[1], W1.GOLD[2], W1.GOLD[3] }) and '*' or '') end end
    return row.label.text .. ' | ' .. table.concat(t, ' ') .. (row.reset.shown and ' | ' .. row.reset.label.text or '')
end
W1 = RH.modules.Widgets
CLICK(E.pool.step[1].cond); W = NightbladeRuleWindow; H = W.height""")
    def boxes(n, want):
        got = r.eval(f"BOXES({n})")
        if got != want:
            print(f"[fenêtre de règle, durées] FAILED lasts line {n}: {got!r}, wanted {want!r}")
            sys.exit(1)
    boxes(1, "none")
    r.do("PICK(W.rows[1].subject, 'an effect I place')")
    boxes(1, "lasts (s), by points | 12 14 16 18 20")
    r.expect("PointY(W.lasts[1]) == -66 and PointY(W.rows[2]) == -98 and PointY(W.say) == -136 and W.add.shown and not W.lasts[2].shown", "under its clause; the rest moves down")
    r.do("""CLICK(W.rows[1].detail); MENU = {}
for _, it in ipairs(NightbladeMenuPopup.items) do if it.shown then
    MENU[#MENU + 1] = it.label.text .. '=' .. (it.side and it.side.shown and it.side.text or '') .. (it.line and it.line.shown and '^' or '') end end
NightbladeMenuCatcher.scripts.OnClick(NightbladeMenuCatcher)""")
    got = list(r.eval("MENU").values())
    want = ["Cannibalisme=10 s", "Evasion=15 s", "Sprint=15 s", "Suriner=5 s", "Assommer=45 s", "Frappe fantomatique=7 s", "Marque de mort=6 s", "Aiguillon perfide=2–6 s", "Coup bas=4 s",
            "Débiter=9–21 s", "Exposer l'armure=30 s", "Garrot=27 s", "Rupture=12–20 s", "stun=^", "Strike window="]
    if got != want:
        print("[fenêtre de règle, durées] FAILED effect menu:", got)
        sys.exit(1)
    r.expect("SAME(NightbladeMenuPopup.items[1].side.textColor, { E.width and RH.modules.Console.COLORS.mute[1], RH.modules.Console.COLORS.mute[2], RH.modules.Console.COLORS.mute[3] })", "durations muted")
    r.do("CLICK(W.rows[1].subject)")
    r.expect("not NightbladeMenuPopup.items[1].side.shown", "another menu: no second text left over")
    r.do("NightbladeMenuCatcher.scripts.OnClick(NightbladeMenuCatcher); PICK(W.rows[1].detail, 'stun')")
    boxes(1, "none")
    r.do("PICK(W.rows[1].detail, 'Débiter'); PICK(W.rows[1].value, 'ends in less than 3 s')")
    boxes(1, "lasts (s), by points | 9 12 15 18 21")
    r.expect("W.sources[1].note.text == 'Timer from your last Débiter. Read in its description: 9, 12, 15, 18, 21 s.'", "the note")
    r.do("TYPE(W.lasts[1].boxes[5], '30')")
    boxes(1, "lasts (s), by points | 9 12 15 18 30* | Reset")
    r.expect("W.sources[1].note.text == 'Timer from your last Débiter: 9, 12, 15, 18, 30 s (set by you). Read in its description: 9, 12, 15, 18, 21 s.' and next(RO.db.effects) == nil", "a changed value: gold, said in the note, not saved yet")
    r.do("for _, t in ipairs({ '', 'abc', '0', '601', '-5', '1.25', '0x10' }) do TYPE(W.lasts[1].boxes[1], t) end")
    boxes(1, "lasts (s), by points | 9 12 15 18 30* | Reset")
    r.do("TYPE(W.lasts[1].boxes[1], ' 9,5 ')")
    boxes(1, "lasts (s), by points | 9.5* 12 15 18 30* | Reset")
    r.do("W.lasts[1].boxes[2]:SetText('99'); W.lasts[1].boxes[2].scripts.OnEscapePressed(W.lasts[1].boxes[2]); W.lasts[1].boxes[2].scripts.OnEditFocusLost(W.lasts[1].boxes[2])")
    boxes(1, "lasts (s), by points | 9.5* 12 15 18 30* | Reset")
    r.do("CLICK(W.lasts[1].reset)")
    boxes(1, "lasts (s), by points | 9 12 15 18 21")
    # Cancel discards; OK saves, a box still being typed in included.
    r.do("TYPE(W.lasts[1].boxes[5], '30'); CLICK(W.cancel)")
    r.expect("next(RO.db.effects) == nil and RO.db.list[1].steps[1].c == 'always'", "Cancel: nothing saved")
    r.do("CLICK(E.pool.step[1].cond); PICK(W.rows[1].subject, 'an effect I place'); PICK(W.rows[1].detail, 'Débiter')")
    boxes(1, "lasts (s), by points | 9 12 15 18 21")
    r.do("W.lasts[1].boxes[5]:SetText('30'); CLICK(W.ok)")
    r.expect("not W.shown and SAME(RO.db.effects.snd, { 9, 12, 15, 18, 30 }) and RO.db.list[1].steps[1].c[1].e == 'snd' and SAME(B.Duration('snd'), { 9, 12, 15, 18, 21 })", "OK: saved")
    r.do("STATE.target = true; STATE.targetCP = 5; Advance(0.1); CAST(6774)")
    r.expect("RO.TimerLeft('snd') == 30", "used by the next cast")
    # Two effects: two lines; the duration belongs to the effect, whatever the line.
    r.do("CLICK(E.pool.step[2].cond)")
    boxes(1, "lasts (s), by points | 12 14 16 18 20")
    r.do("CLICK(W.add); PICK(W.rows[2].subject, 'an effect I place'); PICK(W.rows[2].detail, 'Débiter')")
    boxes(2, "lasts (s), by points | 9 12 15 18 30* | Reset")
    r.expect("PointY(W.lasts[1]) == -66 and PointY(W.rows[2]) == -98 and PointY(W.lasts[2]) == -130 and PointY(W.say) == -168 and W.sources[2].note.text:find('set by you') and W.height > H", "each under its clause")
    r.do("CLICK(W.rows[2].detail); NOW = nil for _, it in ipairs(NightbladeMenuPopup.items) do if it.label.text == 'Débiter' then NOW = it.side.text end end NightbladeMenuCatcher.scripts.OnClick(NightbladeMenuCatcher)")
    r.expect("NOW == '9–30 s'", "the menu says the duration in use")
    r.do("CLICK(W.lasts[2].reset); PICK(W.rows[1].detail, \"Exposer l'armure\"); TYPE(W.lasts[1].boxes[1], '36')")
    boxes(1, "lasts (s) | 36* | Reset")
    r.do("TYPE(W.lasts[1].boxes[1], '30')")
    boxes(1, "lasts (s) | 30")
    r.do("CLICK(W.ok)")
    r.expect("next(RO.db.effects) == nil and RO.db.list[1].steps[2].c[1].e == '#11198'", "values equal to the ones read: nothing stored")
    # An effect whose spell is gone stays in its clause's menu.
    r.do("RO.SetStep(1, 1, 'c', { EF('#424242', 'off') }); CLICK(E.pool.step[1].cond)")
    r.expect("W.rows[1].detail.label.text == 'Sort424242' and not W.lasts[1].shown and not W.sources[1].tag.shown and (function() local l = RO.EffectList('#424242') return #l == 16 and l[14] == '#424242' and #RO.EffectList() == 15 end)()", "unknown spell: listed, no duration")
    # French.
    r = start("fenêtre de règle, durées en français", saved=rotations("{ s = 'hemo', c = 'norup' }"))
    r.do("Slash(''); E.pool.step[1].cond.scripts.OnClick(); W = NightbladeRuleWindow; L1 = W.lasts[1]")
    r.expect("L1.label.text == 'dure (s), selon les points' and L1.reset.label.text == 'Réinitialiser' and W.sources[1].note.text == 'Minuterie depuis ton dernier Rupture. Lu dans sa description : 12, 14, 16, 18, 20 s.'", "French texts")
    r.expect("34 + L1.label:GetStringWidth() <= L1.boxes[1].points[1][4] and L1.reset.label:GetStringWidth() < L1.reset.width and L1.boxes[5].points[1][4] + 32 + 6 + L1.reset.width <= L1.width", "they fit the line")
    r.do("L1.boxes[1]:SetText('13'); L1.boxes[1].scripts.OnEnterPressed(L1.boxes[1])")
    r.expect("W.sources[1].note.text == 'Minuterie depuis ton dernier Rupture : 13, 14, 16, 18, 20 s (réglé par toi). Lu dans sa description : 12, 14, 16, 18, 20 s.'", "set by the user")
    r.expect("RH.LOCALES.fr['lasts (s)'] == 'dure (s)' and RH.LOCALES.fr['Timer from your last %s: %s.'] == 'Minuterie depuis ton dernier %s : %s.' and RH.VERSION == '1.13.1'", "the other French texts; the version")


def spell_picker_runs():
    """1.8.0: the spellbook read and kept (Spellbook.lua), any of its spells in a rotation, the picker."""
    # Four lines, a gap in the offsets (item 17 belongs to none), passives, an
    # item that is no spell, one with hidden fields. Reading in combat fails the run.
    BOOK = """
BOOK = {
    [1] = { spellID = 6603, name = 'Attaque auto', subName = '', itemType = 1, isPassive = false },
    [2] = { spellID = 20577, name = 'Cannibalisme', subName = 'Raciale', itemType = 1, isPassive = false },
    [3] = { spellID = 20579, name = 'Résistance', subName = 'Passif', itemType = 1, isPassive = true },
    [4] = { spellID = 999, name = 'Menu', subName = '', itemType = 4, isPassive = false },
    [5] = { spellID = MakeSecret(998), name = MakeSecret('Caché'), itemType = 1, isPassive = false },
    [6] = { spellID = 997, name = 'Douteux', itemType = 1, isPassive = MakeSecret(false) },
    [17] = { spellID = 996, name = 'Hors onglet', subName = '', itemType = 1, isPassive = false },
    [18] = { spellID = 11294, name = 'Attaque pernicieuse', subName = 'Rang 8', itemType = 1, isPassive = false },
    [19] = { spellID = 1769, name = 'Coup de pied', subName = 'Rang 4', itemType = 1, isPassive = false },
    [20] = { spellID = 14251, name = 'Riposte', subName = '', itemType = 1, isPassive = false },
    [21] = { spellID = 13750, name = "Poussée d'adrénaline", subName = '', itemType = 1, isPassive = false },
    [22] = { spellID = 13863, name = 'Spécialisation', subName = 'Passif', itemType = 1, isPassive = true },
    [23] = { spellID = 1787, name = 'Camouflage', subName = 'Rang 4', itemType = 1, isPassive = false },
    [24] = { spellID = 14177, name = 'Sang froid', subName = '', itemType = 1, isPassive = false },
    [25] = { spellID = 26679, name = 'Évasion totale', subName = 'Rang 1', itemType = 1, isPassive = false },
}
LINES = { { 'Général', 0, 6 }, { 'Combat', 17, 5 }, { 'Finesse', 22, 1 }, { 'Assassinat', 23, 2 } }
READS = 0
Enum.SpellBookSpellBank = { Player = 0 }
C_SpellBook = {
    GetNumSpellBookSkillLines = function() if inCombat then error('SPELLBOOK READ IN COMBAT') end READS = READS + 1 return #LINES end,
    GetSpellBookSkillLineInfo = function(i) local l = LINES[i] return { name = l[1], itemIndexOffset = l[2], numSpellBookItems = l[3] } end,
    GetSpellBookItemInfo = function(j, bank) assert(bank == 0, 'bank') return BOOK[j] end,
}
STATE.spellNames = { [14250] = 'Riposte' }
for _, it in pairs(BOOK) do if not issecretvalue(it.name) then STATE.spellNames[it.spellID] = it.name end end
JOURNAL = function(ev) local n, last = 0, nil for _, e in ipairs(NightbladeDB.diag.rotation or {}) do if e.ev == ev then n, last = n + 1, e end end return n, last end
"""
    SETUP = """RO, B, E, U = RH.modules.Rotation, RH.modules.Spellbook, RH.modules.RotationEditor, RH.modules.RotationUI
KEYS = function(list) local t = {} for i, s in ipairs(list) do t[i] = s.key end return table.concat(t, ' ') end"""
    def start(name, pre="", book=BOOK, lang="fr"):
        r = Run(name, lang=lang)
        r.lua.globals().RH = r.ns
        r.do(book + pre + LOGIN + SETUP)
        return r

    r = start("grimoire lu")
    r.expect("#B.lines == 4 and B.lines[1].name == 'Général' and B.lines[4].name == 'Assassinat' and B.count == 9", "the tabs, castable spells only")
    r.expect("KEYS(B.lines[1].spells) == '#6603 #20577' and KEYS(B.lines[2].spells) == 'sinister kick #14251 #13750' and KEYS(B.lines[3].spells) == '#1787'",
             "each line read from its own offset; passives, other items and hidden values left out; ns.SPELLS' keys kept")
    r.expect("B.lines[2].spells[1].rank == 'Rang 8' and B.lines[2].spells[3].rank == nil", "rank text")
    r.expect("JOURNAL('spellbook') == 1 and select(2, JOURNAL('spellbook')).tabs == 4 and select(2, JOURNAL('spellbook')).spells == 9 and READS >= 2",
             "journal: one entry, counts only, though it was read twice")
    r.expect("RH.SPELLS['#14251'] == nil", "ns.SPELLS untouched")
    # The resolver.
    r.expect("B.Entry('hemo') == RH.SPELLS.hemo and B.Entry('#14251').known == 14251 and B.Name('#14251') == 'Riposte' and B.Texture('#14251') == 114251", "fixed and # keys")
    r.expect("B.Entry('#14250').known == 14251 and B.CurrentKey('#14250') == '#14251' and B.CurrentKey('#1766') == 'kick' and B.CurrentKey('hemo') == 'hemo'",
             "another rank, by name; a spell that has a key of its own")
    r.expect("B.Entry('#424242').known == nil and B.Name('#424242') == 'Sort424242' and B.CurrentKey('#424242') == '#424242'", "matches nothing: unknown, kept")
    r.expect("""(function() for _, k in ipairs({ '#', '#0', '#12x', '# 12', '#1.5', '12', 'nope', 'finisher', '#99999999999' }) do
        if B.ValidKey(k) or B.Entry(k) ~= nil then return false end end return not B.ValidKey(nil) and not B.ValidKey({}) and not B.ValidKey(12) and B.Entry(nil) == nil end)()""",
             "malformed keys refused")
    r.expect("B.CastKey(17348) == 'hemo' and B.CastKey(14251) == '#14251' and B.CastKey(14250) == '#14251' and B.CastKey(424242) == nil", "the key of a cast")
    # In combat nothing is read; a change waits for its end. An empty answer keeps what was read.
    r.do("""N = READS; inCombat = true; Fire('PLAYER_REGEN_DISABLED')
BOOK[26] = { spellID = 5938, name = 'Kriss', subName = '', itemType = 1, isPassive = false }; LINES[4][3] = 3; Fire('SPELLS_CHANGED'); Advance(0.2)""")
    r.expect("READS == N and B.count == 9 and B.Known('#14251') == 14251", "combat: not read, the kept book answers")
    r.do("inCombat = false; Fire('PLAYER_REGEN_ENABLED')")
    r.expect("READS == N + 1 and B.count == 10 and JOURNAL('spellbook') == 2", "read once combat ends")
    r.do("KEEP = LINES; LINES = {}; Fire('SPELLS_CHANGED')")
    r.expect("B.count == 10 and #B.lines == 4", "an empty answer changes nothing")
    r.do("LINES = KEEP; C_SpellBook.GetSpellBookItemInfo = function() error('refused') end; Fire('SPELLS_CHANGED')")
    r.expect("B.count == 10", "nor does a refusal")

    # Saved data: # keys kept, malformed ones dropped, an old rank rewritten once the book is read.
    SAVED = """NightbladeDB = { rotations = { enabled = true, active = 1, instinctAdded = true, shankCap = true, list = { { name = 'Combat', steps = {
    { s = '#14250', c = 'always', w = 'wait' }, { s = '#424242', w = 'skip' }, { s = '#12x' }, { s = 'kick', w = 'skip' },
    { br = true, a = '#14250', b = 'sinister', c = { { on = 'spell', s = '#14250', t = 'ready' } } }, { br = true, a = '#x', b = 'sinister' } },
    after = { mode = 'loop', loop = { { s = '#13750' }, { s = '#14250', c = { { on = 'spell', s = '#14250', t = 'usable' }, { on = 'cp', op = 'ge', v = 2 } } }, { s = '#' } } } } } } }
"""
    r = start("sorts du grimoire enregistrés", SAVED)
    ST, LO = "RO.db.list[1].steps", "RO.db.list[1].after.loop"
    r.expect(f"#{ST} == 4 and #{LO} == 2 and {ST}[2].s == '#424242' and {ST}[3].s == 'kick'", "well-formed keys kept, known or not")
    r.expect(f"{ST}[1].s == '#14251' and {ST}[4].a == '#14251' and {ST}[4].c[1].s == '#14251' and {LO}[1].s == '#13750' and {LO}[2].s == '#14251' and {LO}[2].c[1].s == '#14251' and {LO}[2].c[2].v == 2",
             "the new rank written everywhere")
    r.expect("JOURNAL('spell keys') == 1 and select(2, JOURNAL('spell keys')).rewritten == 5", "journaled once")
    r.do("LINE = RO.db.list[1].steps[1]; BOOK[20].spellID = 14252; STATE.spellNames[14252] = 'Riposte'; Fire('SPELLS_CHANGED'); Fire('SPELLS_CHANGED')")
    r.expect(f"{ST}[1] == LINE and {ST}[1].s == '#14252' and {ST}[4].c[1].s == '#14252' and JOURNAL('spell keys') == 2", "a rank learned while playing: the same line, followed once")
    r.do("RO.SetStep(1, 2, 's', '#14251'); RO.SetLoop(1, 1, 's', '#13750'); RO.SetLoop(1, 1, 's', '#bad'); D = RO.db.list[RO.Duplicate(1)]")
    r.expect(f"{ST}[2].s == '#14252' and {LO}[1].s == '#13750' and D.steps[1].s == '#14252' and D.steps[1] ~= {ST}[1]", "setters and copies")

    # Played: readiness, advance, no takeover, no timer.
    r = start("sort du grimoire joué", """NightbladeDB = { rotations = { enabled = true, active = 1, instinctAdded = true, shankCap = true, list = { { name = 'Combat', steps = {
    { s = '#14251', w = 'wait' }, { s = 'sinister', w = 'wait' }, { s = '#13750', w = 'skip' }, { s = '#424242' }, { s = '#14251', w = 'wait' }, { br = true, a = '#1787', b = '#14177', c = 'cp5' } }, after = { mode = 'free' } } } } }
""")
    r.do("STATE.target = true; Fire('PLAYER_TARGET_CHANGED'); inCombat = true; Fire('PLAYER_REGEN_DISABLED'); Advance(0.3)")
    r.expect("U.cur.key == '#14251' and U.cur.state == 'ready' and NightbladeRotationLabel.shown", "the slot shows the spellbook spell")
    r.expect("""(function() for _, f in ipairs(FRAMES) do for _, c in ipairs(f.children) do if c.text == 'Riposte' and c:IsVisible() then return true end end end end)()""", "with its name")
    r.do("STATE.blocked = { [14251] = true }")
    r.expect("RO.Readiness('#14251') == 'unusable'", "not usable (no parry)")
    r.do("STATE.blocked = nil; STATE.unusable = { [14251] = true }")
    r.expect("RO.Readiness('#14251') == 'energy' and not RO.Cond({ { on = 'spell', s = '#14251', t = 'usable' } }) and RO.Cond({ { on = 'spell', s = '#14251', t = 'ready' } })",
             "short of energy; a composed condition on it")
    r.do("STATE.unusable = nil; STATE.cooldowns[14251] = true; Advance(0.2)")
    r.expect("RO.Readiness('#14251') == 'cd' and U.cur.state == 'cd' and RO.Cond({ { on = 'spell', s = '#14251', t = 'cd' } }) and RO.CondShort({ { on = 'spell', s = '#14251', t = 'cd' } }):find('Riposte')",
             "on cooldown, in combat")
    r.do("STATE.cooldowns = {}; T = next(RO.timers); Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 14251); Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 14250); Advance(0.6)")
    r.expect("RO.state.idx == 2 and U.cur.key == 'sinister' and next(RO.timers) == T", "its cast advances, once even when announced under two ids; no timer")
    r.do("Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 14177); Advance(0.6); Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 20577); Advance(0.6)")
    r.expect("RO.state.idx == 2 and not RO.state.takeover and RO.state.offKeys == nil", "spellbook spells off the script: never the takeover")
    r.do("Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 11294); Advance(0.6)")
    r.expect("RO.state.idx == 3 and U.cur.key == '#13750'", "a fixed one advances as before")
    r.do("Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 14250); Advance(0.6)")
    r.expect("RO.state.idx == 6 and U.cur.key == '#14177'", "another rank's id, a jump over the unknown spell; the branch plays its « else »")
    r.do("STATE.targetCP = 5; Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 1787); Advance(0.2)")
    r.expect("RO.state.idx == 7 or RO.state.free", "the branch's first spell ends it")

    # The picker.
    r = start("choix d'un sort")
    r.do("""Slash('')
CLICK = function(b) b.scripts.OnClick(b, 'LeftButton') end
SHOWN = function(p) local t = {} for _, b in ipairs(p.pool) do if b.shown then t[#t + 1] = b.key end end return table.concat(t, ' ') end
FIND = function(p, key) for _, b in ipairs(p.pool) do if b.shown and b.key == key then return b end end end
TYPE = function(p, t) p.search:SetText(t) p.search.scripts.OnTextChanged(p.search, true) end
RO.SetActive(1, true); RO.db.list[1].after.mode = 'loop'; E.Refresh(); P, Q = E.frame.stepPicker, E.frame.linePicker; H0 = E.height; CLICK(E.frame.add)""")
    known = "cheap garrote hemo ghostly sinister shank rupture deathmark kidney evis snd gouge blind sprint vanish evasion"
    r.expect(f"P.shown and not Q.shown and SHOWN(P) == '{known} branch'", "« Rotation » first: today's list")
    r.expect("#P.tabs.buttons == 5 and P.tabs.selected == 'rotation' and P.tabs.buttons[2].label.text == 'GÉNÉRAL' and P.tabs.buttons[5].label.text == 'ASSASSINAT'", "one tab per line, the game's names")
    r.expect("P.view.objectType == 'ScrollFrame' and P.child.parent == P.view and P.view.height == 234 and P.range == 0 and E.height == H0 + P.height + 8 and P.height < 340 and P.width <= 728",
             "the list scrolls in a panel of fixed height")
    r.do("CLICK(P.tabs.buttons[3])")
    r.expect("P.tabs.selected == 2 and SHOWN(P) == 'sinister kick #14251 #13750'", "the Combat tab, in the spellbook's order")
    r.expect("FIND(P, 'sinister').hint.text == 'Rang 8' and FIND(P, 'kick').hint.text == 'Rang 4' and FIND(P, '#14251').hint.text == '' and FIND(P, '#14251').label.text == 'Riposte' and FIND(P, '#14251').icon.texture == 114251",
             "icon, name, and under it the spellbook's rank: no fixed word of ours (1.8.3)")
    r.do("CLICK(FIND(P, '#14251'))")
    r.expect("not P.shown and not E.picker and RO.db.list[1].steps[8].s == '#14251' and RO.db.list[1].steps[8].c == 'always' and E.height == H0 + 30", "a click adds the step and closes")
    r.expect("E.pool.step[8].name.label.text == 'Riposte' and E.pool.step[8].hint.text == '' and E.pool.step[8].icon.texture == 114251", "its row")
    # The search, over every tab, accents and case.
    r.do("CLICK(E.frame.add); TYPE(P, 'éVASION')")
    r.expect("SHOWN(P) == '#26679' and P.tabs.selected == nil and not P.ghost.shown", "search: any case, accents too, all tabs")
    r.do("TYPE(P, 'evasi')")
    r.expect("SHOWN(P) == '#26679'", "search: typed without the accent, the accented name is found")
    r.expect("E.Fold('Cécité') == 'cecite' and E.Fold('ÉVISCÉRATION') == 'evisceration' and E.Fold('Tir à l’arbalète') == \"tir a l'arbalete\" and E.Fold('Cœur') == 'coeur'", "accents folded")
    r.do("TYPE(P, 'sort11')")
    r.expect("SHOWN(P) == 'garrote rupture evis gouge sprint'", "our spells by their names")
    r.do("TYPE(P, 'p')")
    r.expect("SHOWN(P):find('sinister') and select(2, SHOWN(P):gsub('sinister', '')) == 1 and FIND(P, '#13750')", "a spell of two tabs listed once")
    r.do("TYPE(P, 'zzz')")
    r.expect("SHOWN(P) == '' and P.none.shown and P.none.text == 'Aucun de vos sorts ne correspond.'", "nothing found: said")
    r.do("E.Refresh()")
    r.expect("P.query == 'zzz' and P.search.text == 'zzz'", "a refresh of the editor keeps the search")
    r.do("CLICK(P.tabs.buttons[4])")
    r.expect("P.query == '' and P.search.text == '' and SHOWN(P) == '#1787' and P.ghost.shown", "a tab clears the search")
    r.do("TYPE(P, 'sang'); CLICK(E.frame.add); CLICK(E.frame.add)")
    r.expect("P.shown and P.query == '' and SHOWN(P) == '#1787'", "closed and opened again: no search, the same tab")
    # A loop line.
    r.do("CLICK(E.frame.add); CLICK(E.frame.loopAdd)")
    r.expect(f"Q.shown and SHOWN(Q) == '{known} finisher'", "loop picker: Finisher (auto), no branch")
    r.do("CLICK(Q.tabs.buttons[5]); CLICK(FIND(Q, '#14177'))")
    r.expect("not Q.shown and RO.db.list[1].after.loop[5].s == '#14177' and E.pool.loop[5].name.text == 'Sang froid'", "loop line added")
    # Menus: known rotation spells, then the book's others, no duplicates; a saved unknown one by its name.
    r.do("""RO.db.list[1].steps[7].b = '#424242'; E.Refresh(); CLICK(E.pool.branch[7].b)
MENU = {} for _, it in ipairs(NightbladeMenuPopup.items) do if it.shown then MENU[#MENU + 1] = it.label.text end end""")
    r.expect("E.pool.branch[7].b.label.text == 'Sort424242' and #MENU == 16 + 8 + 1 and MENU[17] == 'Attaque auto' and MENU[19] == 'Coup de pied' and MENU[25] == 'Sort424242'", "branch menu")
    r.expect("NightbladeMenuPopup.height == 24 * 20 + 2 and NightbladeMenuPopup.items[25].points[1][4] > 100 and NightbladeMenuPopup.items[25].points[1][5] == -1", "a long menu goes on in a second column")
    r.do("""NightbladeMenuCatcher.scripts.OnClick(NightbladeMenuCatcher); CLICK(E.pool.step[8].cond); W = NightbladeRuleWindow; CLICK(W.rows[1].subject)
for _, it in ipairs(NightbladeMenuPopup.items) do if it.shown and it.label.text == 'un de mes sorts' then CLICK(it) break end end""")
    r.expect("W.draft[1].on == 'spell' and W.draft[1].s == '#14251' and W.rows[1].detail.label.text == 'Riposte'", "rule window: starts on the line's own spell")
    r.do("CLICK(W.ok); RO.AddStep(1, '#424242')")
    r.expect("RO.db.list[1].steps[8].c[1].s == '#14251' and E.pool.step[9].hint.text == 'inconnu : passée' and E.pool.step[9].name.label.text == 'Sort424242'", "saved; an unknown one says so")
    # A long tab scrolls.
    r.do("""LINES[4][3] = 42 for j = 26, 65 do BOOK[j] = { spellID = 50000 + j, name = 'Long' .. j, subName = '', itemType = 1, isPassive = false } end
LINES[5] = { 'Vide', 100, 0 }; CLICK(E.frame.add); Fire('SPELLS_CHANGED'); CLICK(P.tabs.buttons[5])""")
    r.expect("#P.tabs.buttons == 6 and P.range == 21 * 26 - 234 and P.thumb.shown and P.height < 340", "book changed while open: its new tab; a list longer than the panel")
    r.do("P.view.scripts.OnMouseWheel(P.view, -100)")
    r.expect("P.offset == P.range", "wheel down, bounded")
    r.do("P.view.scripts.OnMouseWheel(P.view, 100)")
    r.expect("P.offset == 0", "and up")
    r.do("CLICK(P.tabs.buttons[6])")
    r.expect("SHOWN(P) == '' and P.none.shown and P.none.text == 'Rien à lancer ici.' and not P.thumb.shown", "an empty tab says so")

    # No C_SpellBook: the fixed spells, one tab, nothing journaled.
    r = start("sans grimoire", book="JOURNAL = function(ev) for _, e in ipairs(NightbladeDB.diag.rotation or {}) do if e.ev == ev then return true end end return false end\n")
    r.do("Slash(''); CLICK = function(b) b.scripts.OnClick(b, 'LeftButton') end; P = E.frame.stepPicker; CLICK(E.frame.add)")
    r.expect("#B.lines == 0 and #P.tabs.buttons == 1 and P.tabs.buttons[1].key == 'rotation' and not JOURNAL('spellbook') and not JOURNAL('spell keys')", "the « Rotation » tab only")
    r.expect("(function() local t = {} for _, b in ipairs(P.pool) do if b.shown then t[#t + 1] = b.key end end return table.concat(t, ' ') end)() == "
             f"'{known} branch' and B.CastKey(14251) == nil and B.CastKey(11294) == 'sinister' and B.Entry('#14251').known == nil", "today's list; other casts say nothing")

    # Every text of the picker has its French.
    ed = open(os.path.join(ADDON, "RotationEditor.lua"), encoding="utf-8").read()
    part = ed[ed.index("-- The spell picker (1.8.0)"):ed.index("-- ▲▼ of a row")]
    keys = set(re.findall(r'L\["((?:[^"\\]|\\.)*)"\]', part))
    missing = [k for k in keys if r.eval("RH.LOCALES.fr")[k.replace('\\"', '"')] is None]
    if len(keys) < 6 or missing:
        print("[choix d'un sort] FAILED: French missing:", len(keys), missing)
        sys.exit(1)


def auto_runs():
    """0.7.0: automatic choice of the rotation from the target."""
    RO = "RH.modules.Rotation"
    A = "RH.modules.RotationAuto"
    U = "RH.modules.RotationUI"
    r = Run("rotation automatique")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    # Kind detection.
    cases = [
        ("STATE.target = true; STATE.tPlayer = true; STATE.tClass = 'MAGE'", "'MAGE'"),
        ("STATE.tPlayer = true; STATE.tClass = 'secret'", "nil"),
        ("STATE.tPlayer = true; STATE.tClass = nil", "nil"),
        ("STATE.tPlayer = false; STATE.tPower = 0", "'caster'"),
        ("STATE.tPlayer = false; STATE.tPower = 1", "'melee'"),
        ("STATE.tPlayer = false; STATE.tPower = 'secret'", "nil"),
        ("STATE.tPlayer = false; STATE.tPower = nil", "nil"),
        ("STATE.tPlayer = 'secret'; STATE.tPower = 0", "nil"),
    ]
    for setup, want in cases:
        r.do(setup)
        r.expect(f"{A}.Kind() == {want}", f"kind: {setup} -> {want}")
    r.expect(f"{RO}.db.autoPick == false and next({RO}.db.list[1].auto) == nil and next({RO}.db.list[2].auto) == nil",
             "defaults: master off, no kind ticked")
    # Exclusivity through the editor chips.
    r.do('Slash("")')
    E = "RH.modules.RotationEditor"
    r.do(f"{E}.sel = 1; {E}.Refresh(); {E}.frame.chips[1].scripts.OnClick()")   # mêlée -> Faire fondre
    r.do(f"{E}.sel = 2; {E}.Refresh(); {E}.frame.chips[9].scripts.OnClick(); {E}.frame.chips[1].scripts.OnClick()")  # mage + mêlée -> Stun lock
    r.expect(f"{RO}.db.list[2].auto.MAGE and {RO}.db.list[2].auto.melee and not {RO}.db.list[1].auto.melee and {E}.frame.chips[1].selected",
             "a kind belongs to one rotation: ticking it moves it")
    r.do(f"{E}.sel = 1; {E}.Refresh(); {E}.frame.chips[2].scripts.OnClick()")   # lanceur -> Faire fondre
    r.expect(f"{RO}.db.list[1].auto.caster", "caster chip on Faire fondre")
    # Master switch off: nothing changes.
    r.do('RH.modules.Rotation.SetEnabled(true); STATE.target = false; Fire("PLAYER_TARGET_CHANGED"); STATE.target = true; STATE.targetGuid = 10; STATE.tPlayer = true; STATE.tClass = "MAGE"; Fire("PLAYER_TARGET_CHANGED"); Advance(0.1)')
    r.expect(f"{RO}.db.active == 1", "master switch off: no automatic change")
    r.do('Slash("rotation auto on")')
    r.expect(f"{RO}.db.autoPick and {RO}.db.active == 2 and {U}.toastText == 'Stun lock (mage)'", "switched on with a mage selected: Stun lock, short toast")
    r.expect("NightbladeRotationLabel.text.text == 'STUN LOCK · auto'", "label: · auto")
    # Out of combat, new target of another kind.
    r.do('STATE.targetGuid = 11; STATE.tPlayer = false; STATE.tPower = 0; Fire("PLAYER_TARGET_CHANGED"); Advance(0.1)')
    r.expect(f"{RO}.db.active == 1 and {U}.toastText == 'Faire fondre (lanceur de sorts)'", "creature caster: Faire fondre")
    r.do(f'{U}.toastText = nil; STATE.targetGuid = 12; STATE.tPower = 0; Fire("PLAYER_TARGET_CHANGED"); Advance(0.1)')
    r.expect(f"{RO}.db.active == 1 and {U}.toastText == nil and NightbladeRotationLabel.text.text == 'FAIRE FONDRE · auto'", "same rotation: no toast")
    # Stealthed before the pull.
    r.do('STATE.stealthed = true; STATE.targetGuid = 13; STATE.tPower = 1; Fire("PLAYER_TARGET_CHANGED"); Advance(0.1)')
    r.expect(f"{RO}.db.active == 2", "stealthed, melee creature: Stun lock")
    # In combat: no change mid-sequence on the same target; change on a new target.
    r.do('STATE.stealthed = false; inCombat = true; Fire("PLAYER_REGEN_DISABLED"); STATE.tPower = 0; Fire("PLAYER_TARGET_CHANGED"); Advance(0.1)')
    r.expect(f"{RO}.db.active == 2", "same target (same GUID) in combat: no change")
    r.do('STATE.targetGuid = 14; Fire("PLAYER_TARGET_CHANGED"); Advance(0.1)')
    r.expect(f"{RO}.db.active == 1 and {RO}.state.idx == 2", "new target in combat: rule applied, sequence restarted (first step that holds: no stealth)")
    # Manual override until the next target.
    r.do("NightbladeRotationLabel.scripts.OnClick(NightbladeRotationLabel, 'RightButton')")
    r.expect(f"{RO}.db.active == 2 and {A}.manual and NightbladeRotationLabel.text.text == 'STUN LOCK'", "manual choice: no · auto")
    r.do("Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect(f"{RO}.db.active == 2", "same target: the manual choice holds")
    r.do("STATE.targetGuid = 15; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect(f"{RO}.db.active == 1 and not {A}.manual", "next target: rules again")
    # No rule for the kind: stays.
    r.do("STATE.targetGuid = 16; STATE.tPlayer = true; STATE.tClass = 'PRIEST'; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect(f"{RO}.db.active == 1", "no rule (prêtre): current rotation stays")
    # Rotations off: nothing.
    r.do("RH.modules.Rotation.SetEnabled(false); STATE.targetGuid = 17; STATE.tClass = 'MAGE'; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect(f"{RO}.db.active == 1 and not {RO}.db.enabled", "rotations off: no automatic choice, not switched on")
    # Binding and slash.
    r.do("Nightblade_RotationAuto()")
    r.expect(f"not {RO}.db.autoPick and BINDING_NAME_NIGHTBLADE_ROTATION_AUTO == 'Choix automatique de la rotation'", "binding toggles the master switch")
    r.do('Slash("rotation auto on")')
    r.expect(f"{RO}.db.autoPick", "slash auto on")
    r.expect("""(function()
        local k = NightbladeDB.diag.targetKind
        if not (k and #k >= 5) then return false end
        local e = k[1]
        if not (e.isPlayer and e.class and e.power and e.creature and e.classification and e.kind and e.combat ~= nil) then return false end
        for _, x in ipairs(NightbladeDB.diag.rotation) do if x.ev == 'target kind' then return true end end
    end)()""", "diag: typed returns per new target, and the kind in diag.rotation")
    # Corrupted auto tables.
    r2 = Run("auto abîmé")
    r2.do("NightbladeDB = { rotations = { autoPick = 'yes', enabled = true, active = 1, list = { { name = 'A', steps = { { s = 'hemo' } }, auto = { MAGE = true, bogus = true, melee = 'x' } }, { name = 'B', steps = { { s = 'hemo' } }, auto = { MAGE = true, caster = true } }, { name = 'C', steps = { { s = 'hemo' } }, auto = 'junk' } } } }" + LOGIN)
    r2.lua.globals().RH = r2.ns
    r2.expect(f"{RO}.db.autoPick == false and {RO}.db.list[1].auto.MAGE and not {RO}.db.list[1].auto.bogus and not {RO}.db.list[1].auto.melee and not {RO}.db.list[2].auto.MAGE and {RO}.db.list[2].auto.caster and next({RO}.db.list[3].auto) == nil",
              "auto tables validated: unknown kinds dropped, a kind kept in one rotation only")


def kill_runs():
    """0.8.0: « Mise à mort »: gate primitive, bleed slice, skull, execute, sources, suggestion."""
    K = "RH.modules.Kill"
    RUP = "Finisseur. 1 point : 300 en 8 s 2 points : 450 en 10 s 3 points : 600 en 12 s 4 points : 750 en 14 s 5 points : 900 en 16 s"
    EVI = "Finisseur. 1 point : 100-140 2 points : 200-240 3 points : 300-340 4 points : 400-440 5 points : 500-540"
    r = Run("mise à mort")
    r.do("STATE.desc = { [11275] = '" + RUP + "', [11300] = '" + EVI + "' }" + LOGIN)
    r.lua.globals().RH = r.ns
    # Gate primitive.
    r.do("G = RH.SecretGate(UIParent, 24); G:SetSize(24, 24)")
    r.do("G:Update(MakeSecret(100), 120)"); r.expect("GateShows(G)", "gate: threshold above the hidden value -> shown")
    r.do("G:Update(MakeSecret(100), 100)"); r.expect("GateShows(G)", "gate: equal -> shown")
    r.do("G:Update(MakeSecret(100), 80)"); r.expect("not GateShows(G)", "gate: below -> hidden")
    r.do("G:Update(MakeSecret(100), nil)"); r.expect("not GateShows(G)", "gate: no threshold -> hidden")
    r.do("G:Update(MakeSecret(100), 150)"); r.expect("GateShows(G) and G.threshold == 150", "gate: threshold changed")
    r.expect("issecretvalue(G.bar.max)", "gate: the hidden value only goes to the widget")
    # Description parsing (languages, thousands, ambiguous -> table).
    r.expect(f"{K}.PerPoint({K}.Numbers(11300), 3)[3][1] == 300", "Eviscerate per point from the description")
    r.do("STATE.desc[11299] = 'Finishing move: 1 point: 1,144-1,184 damage 2 points: 1,245-1,285 damage 3 points: 1,346-1,386 damage 4 points: 1,447-1,487 damage 5 points: 1,548-1,588 damage'")
    r.expect(f"{K}.PerPoint({K}.Numbers(11299), 3)[1][1] == 1144", "English text, thousands separators joined")
    # Bleed slice and skull (own estimate).
    # The slice is the only marker whose visible rectangle is a status bar fill:
    # a fill sized from the secret max health is laid out but never drawn, so it
    # runs on a max learned out of combat (0.11.13).
    r.do('STATE.target = true; STATE.tHealth = 700; STATE.tMaxHealth = 1000; inCombat = false; Fire("PLAYER_TARGET_CHANGED")')
    r.expect("(RH.db.maxHP == nil or next(RH.db.maxHP) == nil) and (function() for _, e in ipairs(NightbladeDB.diag.kill) do "
             "if e.ev == 'max not learned' and e.why == 'max' and e.max == 'secret' then return true end end end)()",
             "as in game: the max hidden out of combat too, nothing learned, said why")
    r.do('STATE.plainTargetMax = true; Fire("PLAYER_TARGET_CHANGED")')
    r.expect("RH.db.maxHP['1:61'] == 1000", "max health learned out of combat, keyed by creature id and level")
    r.do('inCombat = true; Fire("PLAYER_REGEN_DISABLED"); Fire("PLAYER_TARGET_CHANGED"); STATE.targetCP = 5; Advance(0.2)')
    r.expect("issecretvalue(UnitHealthMax('target')) and RH.db.maxHP['1:61'] == 1000",
             "in combat the client hides the max; the learned one stays")
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 11275); Advance(0.1)')
    r.expect(f"{K}.source == 'parity' and math.abs({K}.state.bleed - 900) < 20", "own estimate: Rupture 5 points = 900 over 16 s")
    sl = f"{K}.slice"
    r.expect(f"{sl}.shown and {sl}.allPoints == RH.modules.Console.foe.hp and {sl}.bar.reverse and {sl}.bar.points[1][2] == RH.modules.Console.foe.hp.fill",
             "slice: inside the fill, at its leading edge")
    r.expect(f"{sl}.bar.max == 1000 and not issecretvalue({sl}.bar.max) and math.abs({sl}.bar.value - 900) < 20",
             "slice runs on the learned plain max, never the secret one (a secret-sized fill never drew)")
    r.expect(f"{K}.slice.bar.width == RH.modules.Console.foe.hp:GetWidth() and {K}.slice.bar.width > 0",
             "slice bar has the health bar's width (two right anchors alone drew nothing in game)")
    r.expect(f"{K}.slice.hatchBar.barTexture.texture:find('hatch%-wide$') ~= nil and {K}.slice.hatchBar.reverse "
             f"and {K}.slice.hatchBar.value == {K}.slice.bar.value and {K}.slice.hatchBar.max == {K}.slice.bar.max "
             f"and not issecretvalue({K}.slice.hatchBar.max) "
             f"and {K}.slice.hatchBar.width == {K}.slice.bar.width",
             "slice is hatched: a status bar with the hatch as its own texture, same range and value (no tiled region)")
    r.expect(f"GateShows({K}.skull)", "skull: 900 x 0.95 = 855 >= 700 health")
    r.do("Advance(4.5)")
    r.expect(f"not GateShows({K}.skull)", "4.6 s later (2 ticks gone): 675 x 0.95 < 700 -> no skull")
    r.do("STATE.tHealth = 500; Fire('UNIT_HEALTH', 'target'); Advance(0.1)")
    r.expect(f"GateShows({K}.skull)", "lower health: skull again")
    r.do("RH.db.killMarginMeasured = 30; Fire('UNIT_HEALTH', 'target'); Advance(0.1)")
    r.expect(f"not GateShows({K}.skull)", "bigger margin: no skull")
    r.do("RH.db.killMarginMeasured = 5")
    # Execute marker and suggestion.
    r.do("STATE.targetCP = 3; STATE.tHealth = 900; Fire('UNIT_POWER_UPDATE', 'player', 'COMBO_POINTS'); Advance(0.1)")
    r.expect(f"{K}.marker.shown and {K}.marker.value == 300 and issecretvalue({K}.marker.max) and not GateShows({K}.exec) and not GateShows({K}.sug)",
             "marker at the 3-point estimate (low end 300), health above: not lit")
    r.do("STATE.targetCP = 5; Fire('UNIT_POWER_UPDATE', 'player', 'COMBO_POINTS'); Advance(0.1)")
    r.expect(f"{K}.marker.value == 500", "marker moves with combo points")
    r.expect(f"{K}.marker.cap.texture:find('caret$') ~= nil and {K}.marker.cap.points[1][2] == {K}.marker.barTexture and {K}.marker.line.points[1][5] == 0",
             "marker: gold line inside the bar under a chevron (no pale overflowing line)")
    r.do("STATE.tHealth = 400; Fire('UNIT_HEALTH', 'target'); Advance(0.1)")
    r.expect(f"GateShows({K}.exec) and GateShows({K}.zone) and GateShows({K}.sug) and GateShows({K}.sugName)", "health under 450: execute lit, Éviscération suggested")
    r.expect(f"GateShows({K}.tag) and {K}.tag.text.text == 'Sort11300' and {K}.tag.points[1][2] == RH.modules.Console.foe.hp and {K}.tag.points[1][1] == 'TOP' "
             f"and {K}.tag.bar.width == 40000 and {K}.tag.width == {K}.tag.content.width and {K}.tag.width > 16",
             "health under the threshold: the spell's name lit at the centre of the bar (fixed window, sized to the text)")
    r.do("STATE.tHealth = 452; Fire('UNIT_HEALTH', 'target'); Advance(0.1)")
    r.expect(f"not GateShows({K}.tag) and not GateShows({K}.exec)", "0.5 % above the threshold: the name is not shown (as sharp as the small marks)")
    r.do("STATE.tHealth = 400; Fire('UNIT_HEALTH', 'target'); Advance(0.1)")
    r.expect(f"{K}.sug._level > RH.modules.RotationUI.layer._level and {K}.sug._level > RH.modules.Reminders.layers.shank._level and {K}.sugName.text.text == 'Sort11300'",
             "the suggestion covers the rotation step and the reminders")
    # 1.4.3: no dark plate under Eviscerate's name; the names it replaces step out behind their own gates.
    RN, SN, BN = "RH.modules.RotationUI.layer.name.gate", "RH.modules.Reminders.layers.shank.name.gate", "RH.modules.Reminders.bubble.nameBig.gate"
    r.expect(f"{K}.sugName.bg == nil and {RN} ~= nil and {SN} ~= nil and {BN} ~= nil and #{K}.nameGates >= 3", "every name above the slot has its gate; no plate")
    r.expect(f"{RN}.points[1][1] == 'BOTTOM' and {RN}.points[1][2] == RH.modules.Console.core and {RN}.points[1][5] == 4"
             f" and RH.modules.RotationUI.layer.name.points[1][2] == {RN}.content and RH.modules.RotationUI.layer.name.points[1][5] == 4",
             "the names stay where they were (8 above the centre)")
    r.expect(f"not GateShows({RN}) and not GateShows({SN}) and not GateShows({BN}) and issecretvalue({RN}.bar.value)",
             "health under the threshold: the other names step out, Eviscerate's alone is read")
    r.do("STATE.tHealth = 470; Fire('UNIT_HEALTH', 'target'); Advance(0.1)")
    r.expect(f"GateShows({RN}) and GateShows({SN}) and not GateShows({K}.sugName)", "health above it: the names are back, Eviscerate's is gone")
    r.do("STATE.tHealth = 400; Fire('UNIT_HEALTH', 'target'); Advance(0.1)")
    r.do("RH.db.killSuggest = false; Advance(0.6)")
    r.expect(f"GateShows({RN}) and GateShows({SN}) and {RN}.bar.max == 1", "no suggestion: every name shown, nothing hidden goes to the bars")
    r.do("RH.db.killSuggest = true; Advance(0.6)")
    r.do("RH.db.killSuggest = false; Advance(0.6)")
    r.expect(f"not GateShows({K}.sug) and GateShows({K}.exec)", "suggestion setting off")
    r.do("RH.db.killSuggest = true; STATE.targetCP = 0; Fire('UNIT_POWER_UPDATE', 'player', 'COMBO_POINTS'); Advance(0.6)")
    r.expect(f"not {K}.marker.shown and not GateShows({K}.exec)", "0 points: no marker")
    r.do("RH.db.killSlice = false; RH.db.killSkull = false; Advance(0.6)")
    r.expect(f"not {K}.slice.shown and not GateShows({K}.skull)", "slice and skull settings off")
    r.expect("""(function() local t, e, b = false, false, false
        for _, x in ipairs(NightbladeDB.diag.kill) do
            if x.ev == 'thresholds' then return false end
            if x.ev == 'evis read' and x.source == 'description' then e = true end
            if x.ev == 'bleed cast' then b = true end
        end
        for _, x in ipairs(NightbladeDB.diag.killThresholds) do if x.ev == 'thresholds' then t = true end end
        return t and e and b end)()""", "diag: Eviscerate source and bleed casts kept apart from the many thresholds")
    # Learned max health: the cases that decide whether a slice may be drawn.
    r.do("RH.db.killSlice = true; RH.db.killSkull = true")
    r.do("inCombat = false; STATE.targetGuid = 42; STATE.targetLevel = 61; STATE.tMaxHealth = 2200; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect("RH.db.maxHP['42:61'] == 2200", "another creature: its own max learned out of combat")
    r.do("inCombat = true; Fire('PLAYER_REGEN_DISABLED'); STATE.targetCP = 5; Fire('UNIT_POWER_UPDATE', 'player', 'COMBO_POINTS')")
    r.do("Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 11275); Advance(0.1)")
    r.expect(f"{K}.slice.shown and {K}.slice.bar.max == 2200", "slice runs on the max learned for THIS creature")
    r.do("RH.db.maxHP = {}; Fire('UNIT_HEALTH', 'target'); Advance(0.1)")
    r.expect(f"{K}.slice.shown and {K}.sliceMode == 'masked' and issecretvalue({K}.slice.bar.max) and not {K}.slice.hatchBar.shown and {K}.slice.layer.shown",
             "no learned max (0.11.14): the masked hatch on the secret max")
    r.expect(f"{K}.slice.hatch.width == {K}.slice.bar.width and {K}.slice.hatch.points[1][2] == RH.modules.Console.foe.hp.fill "
             f"and {K}.slice.hatch.points[1][1] == 'TOPRIGHT' and {K}.slice.veil.width == {K}.slice.bar.width",
             "masked: veil and hatch of a plain width, right edge on the health fill's end")
    r.expect(f"{K}.slice.mask.points[1][2] == {K}.slice.bar.barTexture and {K}.slice.mask.points[1][1] == 'TOPLEFT' "
             f"and {K}.slice.mask.width == 2 * {K}.slice.bar.width and {K}.slice.hatch.masks[1] == {K}.slice.mask and {K}.slice.veil.masks[1] == {K}.slice.mask",
             "masked: cut by a plain-width mask starting where the slice starts (the pale edge's anchor)")
    r.expect(f"{K}.slice.bar.color[4] == 0", "masked: the secret-sized fill itself is transparent")
    r.expect("""(function()
        for _, e in ipairs(NightbladeDB.diag.kill) do if e.ev == 'no max' and e.drawn == 'masked' then return true end end
        return false
    end)()""", "no max: journalled, with the way it is drawn")
    r.do("inCombat = false; STATE.targetLevel = -1; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect("next(RH.db.maxHP) == nil", "level '??' is never stored: a wrong max is worse than none")
    r.do("STATE.targetLevel = 61; STATE.tMaxHealth = 2200; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.do("STATE.targetLevel = 62; STATE.tMaxHealth = 2600; Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect("RH.db.maxHP['42:61'] == 2200 and RH.db.maxHP['42:62'] == 2600",
             "the same creature at another level is its own entry (levels differ on Forever)")
    # Ambiguous Eviscerate description -> table for the known rank.
    r2 = Run("mise à mort table")
    r2.do("STATE.desc = { [11300] = 'Finisseur qui inflige des dégâts.' }" + LOGIN)
    r2.lua.globals().RH = r2.ns
    r2.expect(f"{K}.Evis(5) == 833 and {K}.read.evisSource:find('table')", "ambiguous description: base table, said so")
    # DoesItDiePlus's DoT API first, fallback when it cannot track.
    r3 = Run("mise à mort DoesItDie", dotApi=True)
    r3.do(LOGIN)
    r3.lua.globals().RH = r3.ns
    r3.do("DOT.dmg = 750; STATE.target = true; STATE.tHealth = 600; inCombat = true; Fire('PLAYER_REGEN_DISABLED'); Fire('PLAYER_TARGET_CHANGED'); Advance(0.6)")
    r3.expect(f"{K}.source == 'DoesItDiePlus' and {K}.state.bleed == 750 and GateShows({K}.skull) and DOT_CB.Nightblade ~= nil", "API source first; callback registered")
    r3.do("DOT.can = false; Advance(0.6)")
    r3.expect(f"{K}.source == 'parity' and {K}.state.bleed == 0", "cannot track: our estimate")
    r3.do("DOT.can = true; DOT.list = { { spellID = 11275, expiresAt = now + 10 } }")
    r3.expect("RH.modules.Rotation.Cond('norup') == false", "rotation: Rupture known active from its DoT list")
    r3.do("DOT.list = {}")
    r3.expect("RH.modules.Rotation.Cond('norup') == true", "nothing listed and no timer: not active")
    # Preview phases.
    r3.do("inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Slash('test')")
    r3.expect(f"{K}.testPhase == 1 and not GateShows({K}.skull)", "preview 1: bleeds")
    r3.do("Advance(3.4)"); r3.expect(f"{K}.testPhase == 2 and GateShows({K}.skull)", "preview 2: bleeds kill")
    r3.do("Advance(3.4)"); r3.expect(f"{K}.testPhase == 3 and GateShows({K}.exec)", "preview 3: execute")
    r3.do("Advance(4)"); r3.expect(f"not {K}.testing", "preview ends")
    # Settings.
    r3.do('Slash("")')
    r3.expect("RH.modules.Options.ctl.killSize and RH.modules.Options.killSource.text:find('DoesItDiePlus')", "settings: section and active source shown")
    r3.do("RH.modules.Options.ctl.killSize.plus.scripts.OnClick()")
    r3.expect("RH.db.killSize == 25 and RH.modules.Console.foe.killSlot.width == 25 * 2 + 4", "size setting applied")

    # Auto-label refreshed at once when the automatic choice is switched.
    RO, A = "RH.modules.Rotation", "RH.modules.RotationAuto"
    r4 = Run("auto label")
    r4.do(LOGIN)
    r4.lua.globals().RH = r4.ns
    r4.do(f"{RO}.SetEnabled(true); {RO}.db.list[2].auto.MAGE = true; STATE.target = true; STATE.tPlayer = true; STATE.tClass = 'MAGE'; Fire('PLAYER_TARGET_CHANGED'); Nightblade_RotationNext(); Nightblade_RotationNext(); Nightblade_RotationNext()")
    r4.expect(f"{RO}.db.active == 1 and NightbladeRotationLabel.text.text == 'FAIRE FONDRE'", "hand-picked rotation")
    r4.do('Slash("rotation auto on")')
    r4.expect(f"{RO}.db.active == 2 and NightbladeRotationLabel.text.text == 'STUN LOCK · auto'", "switched on: applied at once to the current target")
    r4.do('Slash("rotation auto off")')
    r4.expect("NightbladeRotationLabel.text.text == 'STUN LOCK'", "switched off: label refreshed at once")
    r4.do("STATE.target = false; Fire('PLAYER_TARGET_CHANGED'); Slash('rotation auto on')")
    r4.expect("NightbladeRotationLabel.text.text == 'STUN LOCK'", "on with no target: plain name, no · auto")


RUP_FR = "Finisseur. 1 point : 300 en 8 s 2 points : 450 en 10 s 3 points : 600 en 12 s 4 points : 750 en 14 s 5 points : 900 en 16 s"
EVI_FR = "Finisseur. 1 point : 100-140 2 points : 200-240 3 points : 300-340 4 points : 400-440 5 points : 500-540"
GAR_FR = "Garrotte la cible, infligeant 600 points de dégâts en 18 s. Vous gagnez 1 point de combo."
DM_FR = "Finisseur. Marque la cible pendant 6 s. 1 point : 10 % stockés, 300 au plus 2 points : 20 % stockés, 600 au plus 3 points : 30 % stockés, 900 au plus 4 points : 40 % stockés, 1200 au plus 5 points : 50 % stockés, 1500 au plus"
DESCS = ("STATE.desc = { [11275] = '" + RUP_FR + "', [11300] = '" + EVI_FR + "', [11290] = '" + GAR_FR
         + "', [1325758] = '" + DM_FR + "' }\n")
FIGHT = 'STATE.target = true; STATE.tHealth = 5000; inCombat = true; Fire("PLAYER_REGEN_DISABLED"); Fire("PLAYER_TARGET_CHANGED"); STATE.targetCP = 5; Advance(0.2)\n'


def near(a, b):
    return f"math.abs(({a}) - ({b})) < 0.01"


def parity_runs():
    """0.9.0: our numbers with DoesItDiePlus's method. Every expected value is
    worked out by hand from its method (Core.lua remainingDamage/housekeep,
    Modifiers.lua amplifiers, DeathMark.lua, Execute.lua), see the report."""
    K, M = "RH.modules.Kill", "RH.modules.Kill.Model"
    TOT = f"(select(1, {M}.Total(UnitGUID('target'))))"

    def run(name, pre="", **cfg):
        r = Run(name, **cfg)
        r.do(DESCS + pre + LOGIN)
        r.lua.globals().RH = r.ns
        r.do(FIGHT)
        return r

    def cast(r, sid, cp=None):
        if cp is not None:
            r.do(f"STATE.targetCP = {cp}; Advance(0.1)")
        r.do(f'Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", {sid})')

    # A. Rupture 5 points: 900 over 16 s, a tick every 2 s (8 x 112.5).
    r = run("parité rupture")
    cast(r, 11275)
    r.do("T0 = now")
    r.expect(near(TOT, 900), "A1 cast: 8 ticks x 112.5 = 900")
    r.expect(f"(function() local d = {M}.dots[UnitGUID('target')].rupture return d.totalTicks == 8 and d.interval == 2 and d.nextTickAt == T0 + 2 end)()",
             "A1 tick count and interval")
    r.do("Advance(2.3)")
    r.expect(near(TOT, 900), "A2 t+2.3: the tick due at 2 s still counted (gone only 0.45 s after its time)")
    r.do("Advance(0.2)")
    r.expect(near(TOT, 787.5), "A3 t+2.5: 7 ticks = 787.5")
    r.do("Advance(1.2)")
    r.do('Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(118), 1)')
    r.expect(near(TOT, 675), "A4 t+3.7, hidden-amount hit 0.3 s before the 4 s tick: counted as it, 6 ticks = 675")
    r.expect(f"{M}.dots[UnitGUID('target')].rupture.ticksSeen == 1", "A4 tick seen by timing only")
    r.do('Advance(0.1); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(118), 1)')
    r.expect(f"{M}.dots[UnitGUID('target')].rupture.ticksSeen == 1", "A5 second hit in the same slot: not a tick")
    cast(r, 17348)
    r.expect(near(TOT, 945), "A6 Hemorrhage: remaining ticks x 1.40 = 945")
    r.do("Advance(13)")
    r.expect(near(TOT, 0) + f" and {M}.dots[UnitGUID('target')] == nil", "A7 past expiry + 0.45 s: gone")
    r.expect(f"select(2, {K}.Bleed()) == 'parity'", "source: our numbers")

    # B. Garrote: 600 over 18 s, every 3 s (6 x 100); refresh resets.
    r = run("parité garrot")
    cast(r, 11290)
    r.expect(near(TOT, 600) + f" and {M}.dots[UnitGUID('target')].garrote.totalTicks == 6", "B1 Garrote 6 x 100 = 600")
    r.do("Advance(3.5)")
    r.expect(near(TOT, 500), "B2 t+3.5: 5 ticks = 500")
    cast(r, 11290)
    r.expect(near(TOT, 600), "B3 recast: a fresh 600 (no carry-over)")

    # C. Improved Kidney Shot (+5 % rank 1, 1 + points seconds) on Rupture ticks.
    r = run("parité aiguillon", pre="STATE.known[14174] = true\n")
    cast(r, 11275)
    cast(r, 8643, cp=3)
    r.expect(f"{M}.amps[UnitGUID('target')].kidney.factor == 1.05", "C1 amp read from the talent (rank 1 known)")
    r.expect(near(TOT, 112.5 * 1.05 * 2 + 112.5 * 6), "C2 ticks at 2 and 4 s in the 4 s stun: 911.25")
    r.expect(near(f"{K}.Execute(3)", 300 * 1.05), "C3 Eviscerate in the stun: low end 300 x 1.05")
    r2 = run("parité aiguillon absent")
    cast(r2, 11275)
    cast(r2, 8643, cp=3)
    r2.expect(f"{M}.amps[UnitGUID('target')] == nil and " + near(TOT.replace("Creature", "Creature"), 900), "C4 talent not known: nothing added")

    # D. Avoids.
    r = run("parité esquive")
    cast(r, 11275)
    r.do('Advance(0.05); Fire("UNIT_COMBAT", "target", "DODGE", "", nil, 1)')
    r.expect(near(TOT, 0), "D1 dodge right after the cast: dropped")
    r.do("Advance(0.6)")
    r.expect(near(TOT, 0), "D2 points not spent: it missed, stays dropped")
    cast(r, 11275)
    r.do('STATE.targetCP = 0; Advance(0.05); Fire("UNIT_COMBAT", "target", "PARRY", "", nil, 1)')
    r.expect(near(TOT, 0), "D3 parry: dropped at first")
    r.do("Advance(0.6)")
    r.expect(near(TOT, 900), "D4 points were spent: it landed, put back")
    r.do("STATE.targetCP = 5; Advance(0.2)")
    cast(r, 11275)
    r.do('Advance(0.05); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(50), 1); Fire("UNIT_COMBAT", "target", "MISS", "", nil, 1)')
    r.expect(near(TOT, 900), "D5 a hit first: landed, a later miss is a white swing")
    r.do('Advance(1); Fire("UNIT_COMBAT", "target", "DODGE", "", nil, 1); Advance(0.05)')
    cast(r, 17348)
    r.expect(f"{M}.amps[UnitGUID('target')] == nil", "D6 Hemorrhage right after a dodge: not applied")

    # E. Death Mark: 50 % of what the bleeds deal in 6 s (doubled), capped.
    r = run("parité marque")
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.expect(f"{M}.marks[UnitGUID('target')].pct == 50 and {M}.marks[UnitGUID('target')].cap == 1500", "E1 description read: 5 points, 50 %, cap 1500")
    r.expect(near(f"select(2, {M}.Total(UnitGUID('target'))).deathmark", 337.5), "E2 ticks at 2, 4, 6 s: 3 x 112.5 x 2 x 50 % = 337.5")
    r.expect(near(TOT, 900 + 337.5), "E3 total 1237.5")
    r.do("Advance(2.5)")
    r.expect(near(TOT, 787.5 + 225), "E4 t+2.8, the 2 s tick not seen: only 4 and 6 s stored -> 787.5 + 225")
    r = run("parité marque vue")
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.do('Advance(1.8); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(110), 1); Advance(0.7)')
    r.expect(near(TOT, 787.5 + 337.5), "E5 the 2 s tick seen: its share stays stored -> 1125")
    r.do("Advance(4)")
    r.expect(f"select(2, {M}.Total(UnitGUID('target'))).deathmark == nil", "E6 after 6 s: the burst is no longer counted")
    # Target identity hidden (0.11.17, seen in an instance): a stand-in key.
    r = run("parité identité cachée")
    r.do("STATE.secretGuid = true; STATE.plateToken = 'nameplate7'")
    cast(r, 11275)
    r.expect(near(TOT.replace("UnitGUID('target')", f"{K}.TargetId()"), 900) + f" and {K}.TargetId() == 'plate:nameplate7'",
             "G-hidden: Rupture recorded under the target's nameplate token")
    r.expect(f"math.abs({K}.state.bleed - 900) < 20 or ({K}.Update() or math.abs({K}.state.bleed - 900) < 20)", "G-hidden: the slice gets the bleed")
    r.expect("""(function() for _, e in ipairs(NightbladeDB.diag.kill) do if e.ev == 'bleed cast' and e.id == 'plate' then return true end end end)()""",
             "G-hidden: journaled as recorded on the plate")
    r.do("Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect(f"{K}.TargetId() == 'plate:nameplate7' and {M}.dots['plate:nameplate7'].rupture ~= nil", "G-hidden: same plate after a target change: same mob, bleeds kept")
    r.do("Fire('NAME_PLATE_UNIT_REMOVED', 'nameplate7')")
    r.expect(f"{M}.dots['plate:nameplate7'] == nil", "G-hidden: plate gone, its bleeds forgotten (the token may go to another mob)")
    r.do("STATE.plateToken = nil")
    r.expect(f"{K}.TargetId():find('^target:') ~= nil", "G-hidden: no plate: one key per target change")
    cast(r, 11275)
    r.do("Fire('PLAYER_TARGET_CHANGED'); Advance(0.1)")
    r.expect(f"select(1, {M}.Total({K}.TargetId())) == 0", "G-hidden: another target change: another key, nothing carried over")

    # Auto attacks in the mark (0.11.19): damage per second learned from the meter.
    r = run("parité marque attaques auto")
    r.do("Advance(9.8); METER.spells = { [6603] = 500, [11294] = 80 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1.2)")
    r.expect(f"{M}.Store().white.dps == 50 and {M}.Store().white.ref == 110", "E-white1 melee row / fight length: 500 / 10 s = 50 per second, at the weapon damage")
    r.expect("""(function() for _, e in ipairs(NightbladeDB.diag.kill) do if e.ev == 'meter rows' and e.rows:find('6603:500:') then return true end end end)()""",
             "E-white2 the meter's rows journaled (to confirm the melee id in game)")
    r.do(FIGHT)
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    DMV = f"select(2, {M}.Total(UnitGUID('target'))).deathmark"
    r.expect(near(DMV, 337.5), "E-white3 not auto attacking: bleeds only")
    r.do("Fire('PLAYER_ENTER_COMBAT')")
    r.expect(near(DMV, 337.5 + 50 * 6 * 0.5), "E-white4 auto attacking: 6 s of swings to come x 50 % added")
    r.do("Advance(1); Fire('PLAYER_LEAVE_COMBAT')")
    r.expect(f"math.abs(({DMV}) - (337.5 + 50 * 1 * 0.5)) < 3", "E-white5 stopped after 1 s: only the swings already dealt stay stored")
    r.do("inCombat = false; STATE.weapon = { 120, 144 }; Fire('UNIT_ATTACK_POWER', 'player')")
    r.expect(f"math.abs({M}.WhiteDps() - 60) < 0.01", "E-white6 weapon damage up 20 %: 60 per second")
    r.do("STATE.weapon = nil; Fire('UNIT_ATTACK_POWER', 'player')")

    # 1.5.1, from a real journal (2026-12-22): after a login the meter's "current" session still held the evening's
    # last fight and every new fight was added to it. The figures are that journal's.
    EVE = "{ [1325758] = 2401, [6603] = 4309, [16511] = 2466, [11275] = 2114, [11290] = 1579, [11300] = 774 }"
    AM1 = "{ [1325758] = 4326, [6603] = 5615, [16511] = 2944, [11275] = 2971, [11290] = 2030, [11300] = 774 }"
    AM2 = "{ [1325758] = 5166, [6603] = 7228, [16511] = 3478, [11275] = 3657, [11290] = 2708, [11300] = 998 }"
    def fight(r, meter, secs, length=14):
        r.do(FIGHT)
        cast(r, 11275)
        r.do("Advance(0.1)")
        cast(r, 1325758, cp=5)
        r.do("Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1)")
        r.do(f"Advance({length} - 2.2); METER.spells = {meter}; METER.secs = {secs}; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1)")
    LAST = f"{M}.Store().dmlog[#{M}.Store().dmlog]"
    def session(what):
        return (f"(function() local d, e = NightbladeDB.diag.kill for i = 1, #d do if d[i].ev == 'meter session' then e = d[i] end end "
                f"return e and e.what == [[{what}]] end)()")
    r = Run("compteur cumulé")
    r.do(DESCS + f"METER.spells = {EVE}; METER.secs = 44\n" + LOGIN)
    r.lua.globals().RH = r.ns
    fight(r, AM1, 58)
    r.expect(f"{LAST}.meter == 1925 and {LAST}.rows:find('11275:857', 1, true) and {LAST}.rows:find('6603:1306', 1, true) and not {LAST}.rows:find('11300', 1, true)",
             "the session grew from the evening's fight: this fight is the difference (Death Mark 1925, Rupture 857 = 5 ticks, no Eviscerate)")
    r.expect(f"math.abs({M}.Store().white.dps - 1306 / 14) < 1.5 and " + session("a running total: the fight is the difference"),
             "white swings learned on the fight's own 1306, not the session's 5615; the journal says what was done")
    fight(r, AM2, 76, length=18)
    r.expect(f"{LAST}.meter == 840 and {LAST}.rows:find('11275:686', 1, true) and {LAST}.rows:find('11290:678', 1, true) and {LAST}.rows:find('11300:224', 1, true)",
             "the next fight again: Death Mark 840, Rupture 686 = 4 ticks, Garrote 678 = 3 ticks, Eviscerate 224")
    r.expect(f"{M}.DMRatio() < 3 and {M}.Store().white.dps < 110 and {LAST}.session == '76 s: a running total: the fight is the difference'",
             "nothing learned is out of range; the fight says how its session was read")
    # The meter back to one session a fight: taken as it is.
    fight(r, "{ [1325758] = 900, [6603] = 1400, [11275] = 686 }", 14)
    r.expect(f"{LAST}.meter == 900 and " + session("the fight's own"), "a session as long as the fight is that fight's own")
    # A longer session that does not hold what was there before: not this fight alone, nothing learned.
    r.do(f"WAS = {M}.Store().white.dps; N = #{M}.Store().dmlog")
    fight(r, "{ [1325758] = 800, [6603] = 9000 }", 300)
    r.expect(f"{M}.Store().white.dps == WAS and #{M}.Store().dmlog == N + 1 and {LAST}.meter == nil and {LAST}.skipped == 'meter: session longer than the fight' and "
             + session("longer than the fight: not learned"), "a longer session that is not a running total: nothing learned, the fight kept with the reason")
    # The session not written yet after the fight: read again, then given up.
    r.do(f"WAS = {M}.Store().white.dps")
    fight(r, "{ [1325758] = 800, [6603] = 9000 }", 300)
    r.do("Advance(12)")
    r.expect(f"{M}.Store().white.dps == WAS and {LAST}.skipped == 'meter: unchanged since before the fight'", "a session unchanged since before the fight teaches nothing")
    # A fight left unread (back in combat at once): the next difference would be two fights.
    r = Run("compteur cumulé, combat non lu")
    r.do(DESCS + f"METER.spells = {EVE}; METER.secs = 44\n" + LOGIN)
    r.lua.globals().RH = r.ns
    r.do(FIGHT)
    r.do(f"Advance(14); METER.hidden = true; METER.spells = {AM1}; METER.secs = 58; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(0.2)")
    r.do("METER.hidden = false")
    fight(r, AM2, 76, length=18)
    r.expect(f"{LAST}.meter == nil and " + session("longer than the fight: not learned"), "the fight before went unread: the difference is not learned")
    # What was learned before 1.5.1 starts again, once.
    r = Run("apprentissages repris")
    r.do("NightbladeDB = { killModel = { execRatios = { [11300] = { ratio = 0.939, weight = 11 } }, hitAvg = { [16511] = { avg = 707, n = 2 } }, "
         "white = { dps = 216.9, weight = 31 }, dmRatio = { ratio = 1.148, weight = 4, v = 3 }, stats = { ap = 714, crit = 18.75 }, dmlog = { { v = '1.5.0' } } } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"(function() local s = {M}.Store() return next(s.execRatios) == nil and (s.hitAvg == nil or next(s.hitAvg) == nil) and s.white == nil "
             "and s.dmRatio == nil and s.learnedV == 3 and s.relearnFrom == RH.VERSION and type(s.stats) == 'table' and #s.dmlog == 1 end)()",
             "averages and ratios learned from the meter start again; the stats and the fights kept stay")
    r.do(f"{M}.Store().white = {{ dps = 95, weight = 14 }}")
    r.expect(f"{M}.Store().white.dps == 95", "once only")

    # 1.5.3, journal only: the target's hits and our casts, with their times, kept with the fight.
    r = run("coups et sorts du combat notés")
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.do("Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', 'CRITICAL', MakeSecret(110), 1)")
    r.do("Advance(0.5); Fire('UNIT_COMBAT', 'target', 'MISS', '', MakeSecret(0), 1); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(40), 8)")
    r.do("Fire('UNIT_COMBAT', 'target', 'WOUND', MakeSecret('CRITICAL'), MakeSecret(40), MakeSecret(1))")
    r.do("Advance(5); METER.spells = { [1325758] = 270 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1)")
    r.expect(f"{LAST}.bursts[1].onTarget == 6", "1.9.9 the marked target stayed ours for the whole window: 6 s on target")
    r.expect(f"{LAST}.targets == '0:11275:g1@1 200:1325758:g1@1'", "1.9.8 the target of the bleed and of the mark: the same id, the same count of target changes")
    r.expect(f"{LAST}.casts == '0:11275:5 200:1325758:5' and {LAST}.events == '2000W1! 2500M1 2500W8 2500Ws?' and {LAST}.recEnd == 7500",
             "the casts with the points spent, each hit with its time, action, school and critical flag (hidden ones marked), the fight's end")
    r.do(FIGHT)
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.do("Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1)")
    r.do("STATE.targetGuid = 2; Fire('PLAYER_TARGET_CHANGED'); Advance(3); STATE.targetGuid = 1; Fire('PLAYER_TARGET_CHANGED'); Advance(2)")
    r.do("METER.spells = { [1325758] = 280 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1)")
    r.expect(f"{LAST}.bursts[1].onTarget == 3", "1.9.9 another target for 3 s of the window, then back until the mark's end: 1.8 + 1.2 s on target")
    r.expect(f"#{M}.Store().dmlog == 2 and {LAST}.casts == '0:11275:5 200:1325758:5' and {LAST}.events == '2000W1'", "the next fight starts its own lines")
    r.do(f"for i = 1, {M}.REC.fights do {M}.LogFight({{}}, 10, {{ list = {{ {{}} }}, rec = {{ events = {{ 'x' }}, casts = {{}} }} }}, {{}}) end")
    r.expect(f"#{M}.Store().dmlog == 42 and {M}.Store().dmlog[1].events == nil and {M}.Store().dmlog[2].events == nil and {M}.Store().dmlog[2].casts == nil "
             f"and {M}.Store().dmlog[2].meter == 280 and {M}.Store().dmlog[3].events == 'x' and {LAST}.events == 'x'",
             "only the last fights keep their lines; the older ones keep the rest")

    # 1.12.1, journal only: the control of our character lost and found again during a mark.
    LOC = ("LOC = {}; C_LossOfControl = { GetActiveLossOfControlDataCount = function() return #LOC end, "
           "GetActiveLossOfControlData = function(i) return LOC[i] end }; HasFullControl = function() return #LOC == 0 end; "
           "C_Spell.GetSpellLossOfControlCooldown = function() if LOC[1] then return LOC[1].startTime, LOC[1].duration end return 0, 0 end\n")
    STUN = "LOC[1] = { locType = 'STUN', spellID = 1833, displayType = 2, startTime = now, timeRemaining = 3, duration = 3, lockoutSchool = 0 }"
    END = "METER.spells = { [1325758] = 270 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1)"
    r = run("perte de contrôle : rien à lire")
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.do("Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); Fire('LOSS_OF_CONTROL_ADDED', 'player', 1); Advance(5.5); " + END)
    r.expect(f"{LAST}.bursts[1].lost == nil and {LAST}.bursts[1].lostBy == 'unreadable'", "1.12.1 a client that answers nothing: the mark says so, no seconds")
    r.expect(f"{LAST}.control == '2000An-f-l-' and {M}.Store().control.events.LOSS_OF_CONTROL_ADDED == 1", "the event is still noted, with what was missing")
    r.expect(f"{M}.Store().control.combatLog == 'no LoggingCombat'", "whether the game can write its combat log to a file")

    r = run("perte de contrôle : étourdi 3 s", pre=LOC)
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.do(f"Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); {STUN}; Fire('LOSS_OF_CONTROL_ADDED', 'player', 1); Advance(3); LOC = {{}}; Advance(2.5); " + END)
    r.expect(f"{LAST}.bursts[1].lostBy == 'count' and {LAST}.bursts[1].lost >= 3 and {LAST}.bursts[1].lost <= 3.2",
             "stunned for 3 s of the window, by the count of losses: about 3 s without control")
    r.expect(f"({LAST}.control):match('^2000An1f0l3:STUN/1833/3 5[01]%d%dTn0f1l0$') ~= nil",
             "the stun's start on its event with kind, spell and time left; its end seen by the ticker, no event needed")
    r.expect(f"(function() for _, a in ipairs({M}.Store().control.answers) do if a.code == 'A' and a.state == 'combat' and a.count == 'number=1' "
             "and a.full == 'boolean=false' and a.lock == 'number/number' and a.data:find('kind:string=STUN spell:number=1833', 1, true) "
             "and a.v == RH.VERSION then return true end end end)()", "what the game answered, once per distinct answer")
    r.do(f"N = #{M}.Store().control.answers; Fire('LOSS_OF_CONTROL_ADDED', 'player', 1); Fire('LOSS_OF_CONTROL_UPDATE', 'player')")
    r.expect(f"#{M}.Store().control.answers <= N + 2", "the same answer is not written twice")
    # A mark cast while already stunned (the trinket's turn): the whole window, cut at the mark's end.
    r.do(FIGHT)
    cast(r, 11275)
    r.do(f"Advance(0.1); {STUN}; Fire('LOSS_OF_CONTROL_ADDED', 'player', 1)")
    cast(r, 1325758, cp=5)
    r.do("Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); Advance(6.2); LOC = {}; Advance(0.5); " + END)
    r.expect(f"{LAST}.bursts[1].lost == 6 and {LAST}.bursts[1].lostBy == 'count'", "lost before the mark and after its end: the window's 6 s, no more")

    # The count hidden in combat: HasFullControl answers; nothing hidden is compared.
    r = run("perte de contrôle : compte caché", pre=LOC)
    r.do("C_LossOfControl.GetActiveLossOfControlDataCount = function() return MakeSecret(#LOC) end; "
         "C_LossOfControl.GetActiveLossOfControlData = function(i) return MakeSecret(LOC[i] or 0) end; "
         "C_Spell.GetSpellLossOfControlCooldown = function() return MakeSecret(0), MakeSecret(3) end")
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.do(f"Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); {STUN}; Fire('PLAYER_CONTROL_LOST'); Advance(2); LOC = {{}}; Fire('PLAYER_CONTROL_GAINED'); Advance(3.5); " + END)
    r.expect(f"{LAST}.bursts[1].lostBy == 'control' and {LAST}.bursts[1].lost == 2", "the count hidden: HasFullControl says it, 2 s")
    r.expect(f"{LAST}.control == '100Tnsf1ls:s 2000Lnsf0ls:s 4000Gnsf1ls:s'",
             "hidden answers are written as hidden (the first line: the ticker seeing the count turn hidden as the fight starts)")
    r.check()
    r.do(f"for i = 1, 300 do {M}.RecordEvent('WOUND', '', 1) end; R = {M}.TakeRecord()")
    r.expect("#R.events == 0", "out of combat with no cast before: nothing is noted")
    r.do(f"inCombat = true; for _, f in ipairs({{ 'ABSORB', 'BLOCK', 'RESIST', 'GLANCING', 'CRUSHING', 'CRITICAL', 'ODD', '' }}) do {M}.RecordEvent('WOUND', f, 1) end; "
         f"R = {M}.TakeRecord(); inCombat = false")
    r.expect("table.concat(R.events, ' ') == '0W1a 0W1b 0W1r 0W1g 0W1c 0W1! 0W1~ 0W1'", "1.8.3: every flag of a hit is noted, to tell what the hits of 0 are")
    r.do(f"inCombat = true; {M}.RecordEvent('ENERGIZE', '', 1); {M}.RecordEvent('WOUND', 'ODD', 1); {M}.TakeRecord(); inCombat = false")
    r.expect("NightbladeDB.diag.hitNames['WOUND/ODD'] == 2 and NightbladeDB.diag.hitNames['ENERGIZE/'] == 1 and NightbladeDB.diag.hitNames['WOUND/CRITICAL'] == nil",
             "1.8.4: the names of the actions and flags the list does not know, counted in the journal")
    r.do(f"inCombat = true; for i = 1, 300 do {M}.RecordEvent('WOUND', '', 1) end; R = {M}.TakeRecord(); inCombat = false")
    r.expect(f"#R.events == {M}.REC.lines", "a fight's lines are capped")

    # 1.4.5, from a real journal: the game reloaded 3 s after a fight, the burst left without its meter total.
    r = run("marque lue au rechargement")
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.do("Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); Advance(8.2)")
    # (the stats only show once the fight is over here: this scenario's ticks stay the description's)
    r.do("STATE.ap = 850; STATE.apBuff = 50; STATE.crit = 21.5")
    r.do("METER.spells = { [1325758] = 270 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Fire('PLAYER_LOGOUT')")
    r.expect(f"{M}.DMRatio() == 0.994", "reload right after the fight: the meter is read a last time, the burst is learned")
    r.expect(f"(function() local l = {M}.Store().dmlog local e = l and l[1] local b = e and e.bursts[1] "
             "return #l == 1 and e.meter == 270 and e.after == 0.994 and e.rows == '1325758:270' and #e.bursts == 1 and b.cp == 5 and b.raw == 338 "
             "and b.ratio == 1 and b.hits == 1 and b.crits == 0 and b.phys == 1 and e.v == RH.VERSION end)()",
             "1.4.6 the fight is kept: the burst, its estimate, what was seen during the mark, the meter's total")
    r.expect(f"(function() local b = {M}.Store().dmlog[1].bursts[1] return b.est == 338 and b.lo == 250 and b.hi == 400 and b.margin == 0.15 end)()",
             "1.13.0 the window announced at the mark's end is kept beside the estimate, which has not changed")
    r.expect(f"type({M}.Store().dmText) == 'string'", "the spell's own text is kept")
    r.expect(f"(function() local e = {M}.Store().dmlog[1] local b = e.bursts[1] return e.ap == 900 and e.crit == 21.5 and b.ap == nil "
             "and type(b.caps) == 'string' and select(2, b.caps:gsub('/', '')) == 4 end)()",
             "1.4.8 the five caps read at the cast are kept with the burst, attack power and crit with the fight "
             "(read after it: secret during it in the bench, kept on the burst too where the game lets them be read)")
    r.do("Advance(1.2)")
    r.expect(f"{M}.DMRatio() == 0.994 and {M}.Store().dmRatio.weight == 31", "the reading waiting on its timer does not count the fight twice")
    r.do("Fire('PLAYER_LOGOUT')")
    r.expect(f"{M}.Store().dmRatio.weight == 31", "leaving later: nothing left to read")
    # 1.9.1, from 113 real fights: a burst that kills its target shows on the meter as the health that was left.
    r = run("explosion qui tue : rien d'appris")
    r.do(f"{M}.Store().dmRatio = {{ ratio = 0.9, weight = 10, v = 5 }}")
    r.expect(f"{M}.DMRatio() == 1 and {M}.Store().dmRatio == nil", "a ratio learned up to 1.9.0 (killing bursts counted) is dropped")
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.do("Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); Advance(5.2)")
    r.do("METER.spells = { [1325758] = 270 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1.2)")
    r.expect(f"{M}.DMRatio() == 1 and {M}.Store().dmRatio == nil", "the fight ended 1 s after the burst: nothing learned")
    r.expect("(function() for _, e in ipairs(NightbladeDB.diag.kill) do if e.ev == 'dm learn' and tostring(e.skipped):find('killed its target', 1, true) "
             "and e.meter == 270 then return true end end end)()", "the journal says why")
    r.expect(f"{M}.Store().dmlog[1].killed == 'fight over right after the burst' and {M}.Store().dmlog[1].meter == 270", "the fight is kept, marked")
    r.do(FIGHT)
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.do("Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); Advance(7.5)")
    r.do("METER.spells = { [1325758] = 270 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1.2)")
    r.expect(f"{M}.DMRatio() ~= 1 and {M}.Store().dmlog[2].killed == nil", "the next fight, over 2 s after its burst: learned, and not marked by the one before")
    # 1.9.4, from a real fight: six marks cast, five bursts counted, the meter holding all six: the ratio went to 1.147 at once.
    r = run("marques lancées, pas toutes comptées : rien d'appris")
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.do("Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); Advance(7.5)")
    r.expect(f"{M}.dmTally.n == 1 and {M}.dmTally.cast == 1", "one mark cast, its burst counted")
    cast(r, 1325758, cp=5)
    r.do("Advance(3); METER.spells = { [1325758] = 540 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1.2)")
    r.expect(f"{M}.DMRatio() == 1 and {M}.Store().dmRatio == nil", "a second mark cast, the fight over before its end: the meter may hold it, nothing learned")
    r.expect("(function() for _, e in ipairs(NightbladeDB.diag.kill) do if e.ev == 'dm learn' and e.skipped == '2 marks cast, 1 bursts counted' "
             "and e.meter == 540 then return true end end end)()", "the journal says why")
    r.expect(f"{M}.Store().dmlog[1].cast == 2 and {M}.dmTally.cast == nil", "the fight is kept with its casts; the count starts again")
    r = run("marque non lue, combat repris")
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.do("Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); Advance(8.2)")
    r.do("METER.spells = { [1325758] = 270 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(0.2); inCombat = true; Fire('PLAYER_REGEN_DISABLED'); Advance(1.2)")
    r.expect("(function() for _, e in ipairs(NightbladeDB.diag.kill) do if e.ev == 'hit learn' and e.bursts == 1 "
             "and tostring(e.skipped):find('back in combat', 1, true) then return true end end end)()",
             "back in combat before the meter answered: the journal says the burst was not compared (it said nothing)")
    r.expect(f"{M}.DMRatio() == 1", "and nothing is learned from a meter that now holds another fight")
    r.expect(f"(function() local e = {M}.Store().dmlog[1] return e.meter == nil and e.skipped:find('back in combat', 1, true) and #e.bursts == 1 end)()",
             "the burst is kept all the same, marked as not compared")
    r.do("inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Fire('PLAYER_LOGOUT')")

    # Real bursts learned from the meter (0.11.20).
    r = run("parité marque apprise")
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.expect(near(DMV, 337.5), "E-dm1 estimate before any learning")
    r.do("Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); Advance(8.2)")
    r.expect(f"{M}.marks[UnitGUID('target')] == nil and {M}.dmTally.n == 1 and math.abs({M}.dmTally.expected - 337.5) < 0.01",
             "E-dm2 the burst passed: its last estimate kept for learning")
    r.do("METER.spells = { [1325758] = 270 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1.2)")
    r.expect(f"{M}.DMRatio() == 0.994 and {M}.Store().dmRatio.weight == 31 and {M}.Store().dmRatio.v == 8",
             "E-dm3 the meter's Death Mark total / the estimates: 270 / 337.5 = 0.8, blended with 1 seen thirty times (1.9.6): 0.994")
    r.do(FIGHT)
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.expect(near(DMV, 337.5 * 0.994), "E-dm4 later bursts scaled by the learned ratio")
    r.do("inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1.2)")
    r.expect(f"{M}.marks[UnitGUID('target')] == nil and {M}.dmTally.n == 0 and {M}.DMRatio() == 0.994",
             "E-dm5 fight over before the burst (the mob died): dropped, not counted")
    # 1.0.2: the burst leaves the estimate in the frame the target's health changes at the mark's end.
    r = run("parité marque explosion vue")
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.do("Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); Advance(3.9)")
    r.expect(f"({DMV}) ~= nil and ({DMV}) > 0", "E-land1 before the end: a health change is not the burst")
    r.do("Fire('UNIT_HEALTH', 'target')")
    r.expect(f"({DMV}) ~= nil", "E-land2 0.3 s before the end: still not the burst")
    r.do("Advance(0.3); Fire('UNIT_HEALTH', 'target')")
    r.expect(f"({DMV}) == nil and {M}.marks[UnitGUID('target')].landed", "E-land3 at the end, the health falls: the burst is out of the estimate at once")
    r.do("Advance(0.9)")
    r.expect(f"{M}.dmTally.n == 1 and math.abs({M}.dmTally.expected - 337.5) < 0.01", "E-land4 still counted for learning, at its last estimate")
    r.expect(f"{K}.slice.rangeKey ~= nil and {K}.slice.bar.interp ~= nil", "E-land5 the slice eases like the health bar (range set once)")

    # 0.11.21: a burst that kills its mob removes the plate within the grace: still counted.
    r = run("parité marque tue")
    r.do("STATE.secretGuid = true; STATE.plateToken = 'nameplate4'")
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.do("Advance(1.8); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); Advance(4.23)")
    r.expect(f"{M}.marks['plate:nameplate4'] ~= nil and {M}.dmTally.n == 0", "E-dm6 burst just due, still within the grace")
    r.do("Fire('NAME_PLATE_UNIT_REMOVED', 'nameplate4')")
    r.expect(f"{M}.marks['plate:nameplate4'] == nil and {M}.dmTally.n == 1", "E-dm7 the mob died of the burst (plate gone): the burst is counted")
    r.do(f"{M}.Store().dmRatio = {{ ratio = 1.437, weight = 1 }}")
    r.expect(f"{M}.DMRatio() == 1 and {M}.Store().dmRatio == nil", "E-dm8 a ratio learned before 0.11.21 is dropped")

    # 1.5.0, the bleeds' real ticks, with the figures of the solo fights of 2026-12-22: attack power 714, crit 18.75 %,
    # Opportunity 5/5, Serrated Blades 3/3, Coup de grâce 3/3; the descriptions as the game shows them (Garrote 1177
    # over 27 s, Rupture 812 over 20 s at 5 points); measured: Garrote 161.25 a tick, Rupture 122.4, x1.4 under Hemorrhage.
    CDG_TEXT = "Augmente les dégâts de Sort11300 et les dégâts et le taux de stockage de Sort1325758 de 20 %."
    TALENTS = f"{M}.TalentRank = function(ids) return ({{ [14162] = 3, [14057] = 5, [14171] = 3 }})[ids[1]] end"
    def real(name, ap="STATE.ap = 714; STATE.crit = 18.75; "):
        r = run(name, pre=f"{ap}STATE.desc[11275] = '{RUP_REAL}'; STATE.desc[11290] = '{GAR_REAL}'; STATE.desc[1325758] = '{DM_REAL}'; "
                          f"STATE.desc[14162] = '{CDG_TEXT}'\n")
        r.do(TALENTS)
        return r
    GT = 1177 / 9 + 1.2 * 0.0355 * 714                                         # 161.19
    RT = 81.2 + 0.3 * (81.2 - 681 / 9) * 5 + 1.3 * 0.0354 * 714                # 122.36
    DOT = f"{M}.dots[UnitGUID('target')]"
    r = real("ticks réels des saignements")
    r.expect(f"{M}.Store().stats.ap == 714 and {M}.Store().stats.crit == 18.75 and RH.Num(UnitAttackPower('player')) == nil",
             "attack power and crit read before the fight are kept; in the fight they are hidden")
    cast(r, 11290)
    r.expect(near(f"{DOT}.garrote.tick", GT) + f" and math.abs({DOT}.garrote.tick - 161.25) < 0.1",
             "Garrote: the description's 130.8 a tick + Opportunity x 3.55 % of attack power = the 161.25 measured")
    r.expect(near(TOT, GT * 9), "the kill estimate counts the real ticks, critical hits apart")
    cast(r, 11275, cp=5)
    r.expect(near(f"{DOT}.rupture.tick", RT) + f" and math.abs({DOT}.rupture.tick - 122.4) < 0.1 and {DOT}.rupture.total == 812",
             "Rupture at 5 points: 81.2 + Serrated Blades on the points too + its attack power part = the 122.4 measured")
    r.expect(near(f"{M}.RupturePerPoint(5)", 81.2 - 681 / 9) + " and " + near(f"{M}.RupturePerPoint(1)", 451 / 7 - 353 / 6),
             "the description's value per point, read off two entries")
    r.expect(f"(function() local d = NightbladeDB.diag.kill local e for i = 1, #d do if d[i].ev == 'bleed cast' and d[i].key == 'rupture' then e = d[i] end end "
             "return e and e.described == 81.2 and e.tick == 122.4 and e.ap == 714 and math.abs(e.talent - 1.3) < 1e-9 end)()",
             "journal: the description's tick, the real one, the attack power and the talent used")
    cast(r, 16511)
    cast(r, 1325758, cp=5)
    MARK = 2 * (2 * GT + 3 * RT) * 1.4 * 1.1875 * 0.72                         # 1650.4: the bleed part of the bursts of that evening
    r.expect(near(DMV, MARK) + f" and math.abs(({DMV}) - 1650) < 2 and {M}.DMRatio() == 1",
             "Death Mark: 2 Garrote and 3 Rupture ticks, doubled, x1.4, critical ticks at their average worth, x 72 %, no learned ratio")
    r.do(f"{M}.Store().dmRatio = {{ ratio = 1.2, weight = 10, v = 2 }}")
    r.expect(f"{M}.DMRatio() == 1 and {M}.Store().dmRatio == nil", "a ratio learned on the old ticks is dropped")
    r.do(f"{M}.Store().dmRatio = {{ ratio = 1.473, weight = 1, v = 3 }}")
    r.expect(f"{M}.DMRatio() == 1 and {M}.Store().dmRatio == nil", "the ratio learned in 1.5.1 from an estimate without its white swings is dropped")
    # 1.5.2, from a real journal: the averages had just been started again; the burst was estimated on the bleeds alone
    # (1651 for 2432 dealt) and the ratio became 1.473 at once.
    r = real("explosion estimée sans les coups blancs")
    cast(r, 11290)
    cast(r, 11275, cp=5)
    cast(r, 16511)
    cast(r, 1325758, cp=5)
    r.do("Fire('PLAYER_ENTER_COMBAT'); Advance(2.2); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); Advance(11)")
    r.do("METER.spells = { [1325758] = 2432, [6603] = 1044, [11275] = 1372, [11290] = 677 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1)")
    r.expect(f"{M}.DMRatio() == 1 and {M}.Store().dmRatio == nil and {LAST}.meter == 2432 and {LAST}.bursts[1].blind == 'white swings not learned yet' "
             f"and math.abs({M}.Store().white.dps - 1044 / 13.5) < 3",
             "swings landed with their damage a second unknown: the burst teaches no ratio; the fight is kept and says why; the swings are learned")
    r.do(FIGHT)
    cast(r, 11290)
    cast(r, 11275, cp=5)
    cast(r, 16511)
    cast(r, 1325758, cp=5)
    r.do("Fire('PLAYER_ENTER_COMBAT'); Advance(2.2); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); Advance(11)")
    r.do("METER.spells = { [1325758] = 2294, [6603] = 1260, [11275] = 1029, [11290] = 677 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1)")
    r.expect(f"{LAST}.bursts[1].blind == nil and {LAST}.bursts[1].white > 300 and {M}.Store().dmRatio.weight == 31 "
             f"and math.abs({M}.DMRatio() - (30 + 2294 / {LAST}.bursts[1].raw) / 31) < 0.002",
             "the next burst has its swings: it is learned, and one fight moves the ratio by a thirty-first of its gap (1.9.6)")
    # 4 points, and a rogue whose stats were never read: the talents' part only.
    r = real("ticks réels à 4 points")
    cast(r, 11275, cp=4)
    r.expect(near(f"{DOT}.rupture.tick", 681 / 9 + 0.3 * (681 / 9 - 70) * 4 + 1.3 * 0.0354 * 714) + f" and math.abs({DOT}.rupture.tick - 115.2) < 0.3",
             "Rupture at 4 points: 115.2 a tick, the attack power part the same as at 5 points (1.5.4; 599 = one tick alone + three x 1.4)")
    r.expect(f"math.abs({DOT}.rupture.tick * (1 + 3 * 1.4) - 599) < 2", "the 599 of a recorded fight, to the point")
    r = real("ticks réels sans stats lues", ap="")
    r.do(f"{M}.Store().stats = nil; {M}.Stats = function() return nil, nil end")
    cast(r, 11290)
    cast(r, 11275, cp=5)
    r.expect(near(f"{DOT}.garrote.tick", 1177 / 9) + " and " + near(f"{DOT}.rupture.tick", 81.2 + 0.3 * (81.2 - 681 / 9) * 5) + f" and {M}.CritFactor() == 1",
             "stats never read: the description's ticks with the talents' part, no attack power, no critical hits")

    # 1.6.0, the mark's estimate built on the hits seen. Rupture at 5 points (122.36 a tick, ticks 2, 4 and 6 s after its
    # cast), the mark 0.1 s after it (its window ends 6.1 s after the Rupture), Hemorrhage learned at 250 a plain hit.
    def seen(name, group=False):
        r = real(name)
        r.do(f"{M}.Store().hitAvg = {{ [16511] = {{ avg = 300, weight = 5, unit = 250, uw = 4 }} }}; STATE.inGroup = {'true' if group else 'false'}")
        cast(r, 11275, cp=5)
        r.do("R0 = now; GoTo(R0 + 0.1)")
        r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1325758)')
        r.do("GoTo(R0 + 2); Fire('UNIT_COMBAT', 'target', 'WOUND', 'CRITICAL', MakeSecret(240), 1)")                    # tick 1, critical, alone
        r.do("GoTo(R0 + 3); Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 16511); Fire('UNIT_COMBAT', 'target', 'WOUND', 'CRITICAL', MakeSecret(500), 1)")
        return r
    def rest(r):
        r.do("GoTo(R0 + 4.05); Fire('UNIT_COMBAT', 'target', 'WOUND', 'CRITICAL', MakeSecret(1), 1); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(1), 1)")
        r.do("GoTo(R0 + 5); Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 16511); Fire('UNIT_COMBAT', 'target', 'MISS', '', MakeSecret(0), 1)")
        r.do("GoTo(R0 + 6.12); Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(1300), 1)")                             # the burst, 20 ms after the mark's end
        r.do("GoTo(R0 + 9); METER.spells = { [1325758] = 1400, [16511] = 520 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1)")
    BANK = f"{M}.MarkCharge(UnitGUID('target')).banked"
    r = seen("marque bâtie sur les coups vus")
    r.do("GoTo(R0 + 3.5)")
    r.expect(near(BANK, (RT * 2 * 2 + 250 * 2) * 0.72),
             "a critical tick counts twice (not under the Hemorrhage cast after it), a critical strike twice its plain hit")
    r.expect(f"{DOT}.rupture.seen[1].mult == 2 and {M}.amps[UnitGUID('target')].hemo.from == R0 + 3", "the tick is told critical; the Hemorrhage holds from its cast")
    rest(r)
    WANT = (RT * 2 * (2 + 1.5 * 1.4 + 1.1875 * 1.4) + 500) * 0.72
    r.expect(f"math.abs({LAST}.bursts[1].est - {WANT}) < 1 and {LAST}.bursts[1].told == 'ticks 2 crit 1.5; strikes 0 crit 1 miss 1 unseen 0'",
             "two hits in a tick's window, one critical: half a critical tick; a missed strike stores nothing; the burst is not a tick's hit (the last tick keeps the average)")
    r.expect(f"{M}.DMRatio() ~= 1 and {M}.Store().dmRatio.v == 8", "the burst teaches the ratio (model 8)")
    r.expect(near(f"{M}.Store().hitAvg[16511].unit", round((250 * 4 + 520) / 6 * 10) / 10) + f" and {M}.Store().hitAvg[16511].uw == 6",
             "the plain hit is learned on the hits seen: 520 for one critical hit and one miss is 260 a hit")
    r.do(FIGHT)
    r.do("Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 16511)")
    r.expect(f"{M}.amps[UnitGUID('target')].hemo.from == R0 + 3 and {M}.amps[UnitGUID('target')].hemo.appliedAt > R0 + 7",
             "a Hemorrhage cast again while it runs holds from the first cast")
    r.do("Advance(20); Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 16511)")
    r.expect(f"{M}.amps[UnitGUID('target')].hemo.from == {M}.amps[UnitGUID('target')].hemo.appliedAt", "once it ran out, from its new cast")
    r = seen("marque en groupe : les moyennes", group=True)
    rest(r)
    WANT = (RT * 2 * 1.1875 * (1 + 1.4 + 1.4) + 300 * 2) * 0.72
    r.expect(f"math.abs({LAST}.bursts[1].est - {WANT}) < 1 and {LAST}.bursts[1].told == 'ticks 0 crit 0.0; strikes 0 crit 0 miss 0 unseen 2'",
             "in a group the hits are everybody's: ticks and strikes keep their averages")
    r.expect(f"{M}.Store().hitAvg[16511].unit == 250 and {M}.Store().hitAvg[16511].uw == 4", "and nothing is learned from them")
    r = real("marque : coup vu avant l'annonce du sort")
    r.do(f"{M}.Store().hitAvg = {{ [16511] = {{ avg = 300, weight = 5 }} }}")
    cast(r, 1325758, cp=5)
    r.do("Advance(1); Fire('UNIT_COMBAT', 'target', 'WOUND', 'CRITICAL', MakeSecret(500), 1); Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 16511); Advance(0.2)")
    r.expect(near(BANK, 300 / 1.1875 * 2 * 0.72), "the hit of the cast's own frame is the strike's, whichever came first; a plain hit never learned is the average less its critical part")
    r.do("Advance(1); Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 16511); Advance(0.2)")
    r.expect(near(BANK, (300 / 1.1875 * 2 + 300) * 0.72), "a strike whose hit was not seen keeps the average")
    r.do("Advance(1); Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 16511); Fire('UNIT_COMBAT', 'target', 'WOUND', MakeSecret('CRITICAL'), MakeSecret(500), MakeSecret(1)); Advance(0.2)")
    r.expect(near(BANK, (300 / 1.1875 * 2 + 300 * 2) * 0.72), "nor does one whose hit could not be read")
    # Eviscerate's ratio on the hits seen (the bench's description: 400-440 at 4 points).
    r = real("éviscération apprise sur les coups vus")
    cast(r, 11300, cp=4)
    r.do("Fire('UNIT_COMBAT', 'target', 'WOUND', 'CRITICAL', MakeSecret(840), 1); Advance(3); METER.spells = { [11300] = 840 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1)")
    r.expect(f"{M}.Ratio(11300) == 1", "840 for one critical hit of 420 x 2: the ratio is 1 (the average chance taken out gave 1.68)")
    r.do(FIGHT + "STATE.inGroup = true")
    cast(r, 11300, cp=4)
    r.do("Fire('UNIT_COMBAT', 'target', 'WOUND', 'CRITICAL', MakeSecret(840), 1); Advance(3); METER.spells = { [11300] = 420 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1)")
    r.expect(near(f"{M}.Ratio(11300)", round((1 + 420 / 1.1875 / 420) / 2 * 1000) / 1000), "in a group, the average chance as before")
    r.do(f"NightbladeDB.killModel.learnedV = 2; NightbladeDB.killModel.execRatios[11300] = {{ ratio = 0.7, weight = 9 }}; NightbladeDB.killModel.dmRatio = {{ ratio = 0.95, weight = 9, v = 4 }}")
    r.expect(f"{M}.Store().execRatios[11300].weight == 1 and {M}.Store().execRatios[11300].ratio == 0.7 and {M}.Store().learnedV == 3 and {M}.DMRatio() == 1",
             "coming from 1.5.4: Eviscerate's ratio weighs one cast, the burst ratio is learned again")

    # The six solo fights of 2026-12-22 as the game recorded them (hits and casts to the millisecond, the meter's rows),
    # replayed one after the other, each learning from those before; what was learned before them as the journal had it.
    import json
    fights = json.load(open(os.path.join(HERE, "fights_2026_12_22.json")))
    EVI_REAL = "Finisseur. 1 point : 198-258 2 points : 424-484 3 points : 650-710 4 points : 876-936 5 points : 1102-1162"
    ACT = dict(W='WOUND', A='ABSORB', M='MISS', D='DODGE', P='PARRY', B='BLOCK', X='RESIST')
    def replay(name, cast_first):
        r = Run(name)
        r.do(DESCS + f"STATE.ap = 714; STATE.crit = 18.75; STATE.weapon = {{ 241.3, 281.3 }}; STATE.desc[11275] = '{RUP_REAL}'; STATE.desc[11290] = '{GAR_REAL}'; "
             f"STATE.desc[1325758] = '{DM_REAL}'; STATE.desc[14162] = '{CDG_TEXT}'; STATE.desc[11300] = '{EVI_REAL}'\n" + LOGIN)
        r.lua.globals().RH = r.ns
        r.do(TALENTS)
        r.do(f"local s = {M}.Store(); s.hitAvg = {{ [16511] = {{ avg = 321, weight = 10, ref = 261.3 }}, [1329549] = {{ avg = 28, weight = 10, ref = 261.3 }}, "
             f"[14278] = {{ avg = 278, weight = 10, ref = 261.3 }} }}; s.white = {{ dps = 81.2, weight = 60, ref = 261.3 }}; s.execRatios[11300] = {{ ratio = 0.678, weight = 1 }}")
        errs = []
        for f in fights:
            r.do("Advance(30); STATE.target = true; STATE.tHealth = 5000; STATE.targetCP = 0; Fire('PLAYER_TARGET_CHANGED'); T0 = now")
            acts = [(c[0], 0 if cast_first else 2, 'cast', c) for c in f['casts']] + [(max(0, c[0] - 120), 1, 'cp', c[2]) for c in f['casts'] if len(c) > 2]
            acts += [(e[0], 1, 'ev', e) for e in f['events']]
            started = False
            for ms, _, kind, x in sorted(acts, key=lambda a: (a[0], a[1])):
                r.do(f"GoTo(T0 + {ms} / 1000)")
                if kind == 'cp':
                    r.do(f"STATE.targetCP = {x}")
                elif kind == 'cast':
                    r.do(f'Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", {x[1]})' + ("; STATE.targetCP = 0" if len(x) > 2 and x[1] in (11275, 1325758, 11300) else ""))
                else:
                    if not started:
                        started = True
                        r.do('inCombat = true; Fire("PLAYER_REGEN_DISABLED"); Fire("PLAYER_ENTER_COMBAT")')
                    r.do(f"Fire('UNIT_COMBAT', 'target', '{ACT[x[1]]}', '{'CRITICAL' if x[3] == '!' else ''}', MakeSecret(100), {x[2]})")
            rows = ", ".join(f"[{k}] = {v}" for k, v in f['rows'].items())
            r.do(f"GoTo(T0 + {f['end']} / 1000); METER.spells = {{ {rows} }}; METER.secs = {f['secs']}; STATE.target = false; inCombat = false; "
                 f"Fire('PLAYER_LEAVE_COMBAT'); Fire('PLAYER_REGEN_ENABLED'); Advance(2)")
            errs.append((r.eval(f"{LAST}.bursts[1].est") - f['meter']) / f['meter'] * 100)
        return r, errs
    for name, first in (("six combats réels rejoués", True), ("six combats réels rejoués, coups avant les sorts", False)):
        r, errs = replay(name, first)
        got = " ".join("%+.0f" % e for e in errs)
        # In game the estimates of those fights were -5, +1, -19, +5, -39 and +15 % off (14 % on average).
        if not (all(abs(e) <= 10 for i, e in enumerate(errs) if i != 4) and -25 <= errs[4] <= -15 and sum(abs(e) for e in errs) / 6 < 8):
            print(f"[{name}] FAILED: the bursts' estimates are off by {got} % (at most 10 % wanted, the fifth apart, 8 % on average)")
            sys.exit(1)
        # The fifth: a critical Eviscerate of 1584 (792 plain) where the ratio learned before gave 614; that fight sets it right.
        r.expect(near(f"{M}.Ratio(11300)", round((0.678 + 1584 / (906 * 2)) / 2 * 1000) / 1000), "the critical Eviscerate of the fifth fight teaches its ratio exactly")
        r.expect(f"{M}.Store().hitAvg[16511].unit > 255 and {M}.Store().hitAvg[16511].unit < 275 and math.abs({M}.DMRatio() - 1) < 0.03",
                 "Hemorrhage's plain hit is learned (about 265); the burst ratio stays about 1")
        print(f"  ok: {name}: {got} %")

    # Coup de grâce (0.11.19): +7/13/20 % storage when the text shows the base 12 % per point.
    DM_BASE = DM_FR.replace("10 %", "12 %").replace("20 %", "24 %").replace("30 %", "36 %").replace("40 %", "48 %").replace("50 %", "60 %")
    def cdg(name, rank, talent_text):
        r = run(name, pre=f"STATE.desc[1325758] = '{DM_BASE}'; STATE.desc[14162] = '{talent_text}'\n")
        r.do(f"{M}.TalentRank = function() return {rank} end")
        cast(r, 1325758, cp=5)
        return r
    r = cdg("parité coup de grâce", 3, "Augmente les dégâts de Sort11300 et les dégâts et le taux de stockage de Sort1325758 de 20 %.")
    r.expect(f"math.abs({M}.marks[UnitGUID('target')].pct - 72) < 1e-9", "E-cdg1 rank 3: 60 % x 1.20 = 72 %")
    r = cdg("parité coup de grâce absent", 0, "Augmente les dégâts de Sort1325758.")
    r.expect(f"{M}.marks[UnitGUID('target')].pct == 60", "E-cdg2 talent not taken: 60 %")
    r = cdg("parité coup de grâce sans marque", 3, "Augmente les dégâts de Sort11300 de 20 %.")
    r.expect(f"{M}.marks[UnitGUID('target')].pct == 60", "E-cdg3 the talent text does not name the mark: not applied")
    r = run("parité coup de grâce relevé")
    r.do(f"{M}.TalentRank = function() return 3 end")
    cast(r, 1325758, cp=5)
    r.expect(f"{M}.marks[UnitGUID('target')].pct == 50", "E-cdg4 the mark text is not the base 12 % per point: already raised, not counted twice")

    # Direct hits in the mark (0.11.15): averages learned from the meter.
    r = run("parité marque coups directs")
    cast(r, 11294)
    r.do("Advance(1.5)")
    cast(r, 11294)
    r.expect(f"{M}.hitTally[11294] == 2", "E7 Sinister Strike casts counted during the fight")
    r.do("METER.spells = { [11294] = 430 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1.2)")
    r.expect(f"{M}.HitAverage(11294) == 215", "E8 average per cast learned from the meter: 430 / 2")
    r.expect(f"{M}.Store().hitAvg[11294].ref == 110 and {M}.weaponRef == 110", "E8b learned at the weapon damage read out of combat (100-120: 110)")
    r.do("STATE.weapon = { 120, 144 }; Fire('UNIT_ATTACK_POWER', 'player')")
    r.expect(f"math.abs({M}.HitAverage(11294) - 258) < 0.01", "E8c attack power up 20 %: the average follows at once (215 x 132 / 110)")
    r.do("STATE.weapon = nil; Fire('UNIT_ATTACK_POWER', 'player')")
    r.do(f"{M}.Store().hitAvg[999] = {{ avg = 200, weight = 30, ref = 110 }}; {M}.LearnHits({{ [999] = 1500 }}, {{ [999] = 5 }})")
    r.expect(f"{M}.Store().hitAvg[999].avg == 233 and {M}.Store().hitAvg[999].weight == 15",
             "E8d the old average weighs 10 casts at most: (200 x 10 + 1500) / 15 = 233")
    r.do(f"STATE.weapon = {{ 120, 144 }}; {M}.Store().hitAvg[998] = {{ avg = 200, weight = 10, ref = 110 }}; {M}.LearnHits({{ [998] = 240 }}, {{ [998] = 1 }}); STATE.weapon = nil; Fire('UNIT_ATTACK_POWER', 'player')")
    r.expect(f"{M}.Store().hitAvg[998].avg == 240 and {M}.Store().hitAvg[998].ref == 132",
             "E8e the old average is brought to the new weapon damage before blending (200 x 1.2 = 240)")
    r.do(FIGHT)
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.do("Advance(0.5)")
    cast(r, 11294)
    r.expect(near(f"select(2, {M}.Total(UnitGUID('target'))).deathmark", 337.5 + 215 * 0.5),
             "E9 a Sinister Strike in the mark: its average x 50 % added to the burst")
    cast(r, 11300, cp=3)
    r.expect(near(f"select(2, {M}.Total(UnitGUID('target'))).deathmark", 337.5 + (215 + 300) * 0.5),
             "E10 an Eviscerate in the mark: our estimate (3 points: 300) x 50 % added")
    r.do("STATE.targetCP = 0; Advance(0.2)")
    cast(r, 16511)
    r.expect("""(function() for _, e in ipairs(NightbladeDB.diag.kill) do
        if e.ev == 'death mark hit' and e.id == 16511 and e.skipped then return true end end end)()""",
             "E11 an ability never measured: nothing added, said so")
    r.do("Advance(6)")
    cast(r, 11294)
    r.expect(f"select(2, {M}.Total(UnitGUID('target'))).deathmark == nil", "E12 after the mark: hits no longer stored")

    # F. Eviscerate: low end x ratio learned from the damage meter.
    r = run("parité éviscération")
    r.expect(f"{K}.Execute(3) == 300 and select(2, {K}.Execute(3)) == 'description'", "F1 3 points: low end 300, description")
    cast(r, 11300, cp=3)
    r.do("STATE.targetCP = 0; Advance(0.2)")
    cast(r, 11300, cp=3)
    r.do("STATE.targetCP = 0; Advance(0.2)")
    r.expect(f"{M}.tally[11300].casts == 2 and {M}.tally[11300].expected == 640", "F2 tally: 2 x average 320")
    r.do("METER.spells = { [11300] = 800 }; METER.hidden = true; STATE.crit = 10; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1.2)")
    r.expect(f"{M}.Store().execRatios[11300] == nil", "F3 meter still hidden: waiting")
    r.do("METER.hidden = false; Advance(0.6)")
    r.expect(f"{M}.Store().execRatios[11300].ratio == 1.136", "F4 800 / 1.1 crit / 640 = 1.136")
    r.expect(near(f"{K}.Execute(3)", 300 * 1.136) + f" and select(2, {K}.Execute(3)) == 'measured'", "F5 3 points: 340.8, measured")
    r.do(FIGHT)
    cast(r, 11300, cp=5)
    r.do("STATE.targetCP = 0; Advance(0.2); METER.spells = { [11300] = 600 }; STATE.crit = 0; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1)")
    r.expect(f"{M}.Store().execRatios[11300].ratio == 1.142 and {M}.Store().execRatios[11300].weight == 3", "F6 blended (1.136 x 2 + 600/520) / 3 = 1.142")
    r.do(FIGHT)
    cast(r, 11300, cp=3)
    r.do("STATE.targetCP = 0; Advance(0.2); METER.spells = { [11300] = 50 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1)")
    r.expect(f"{M}.Store().execRatios[11300].ratio == 1.142", "F7 50 for 320 expected (0.16x): out of bounds, skipped")
    r.do('Slash("")')
    r.expect("RH.modules.Options.killSource.text:find('compteur de dégâts')", "F8 source line")
    r.do("RH.modules.Options.killReset.scripts.OnClick()")
    r.expect(f"select(2, {K}.Execute(3)) == 'description'", "F9 reset: back to the description")
    r.do("STATE.unusable = { [11300] = true }; STATE.targetCP = 3; STATE.tHealth = 100; inCombat = true; Fire('UNIT_HEALTH', 'target'); Advance(0.6)")
    r.expect(f"{K}.marker.shown and GateShows({K}.exec) and GateShows({K}.sug) and {K}.evisUsable and {K}.evisWait and {K}.state.wait",
             "F10 not enough energy: still lit and suggested, waiting (0.11.11)")
    r.expect(f"{K}.sug.icon.alpha == 0.42", "F10b waiting for energy: the suggestion is dimmed")
    r.do("STATE.unusable = nil; Fire('UNIT_POWER_UPDATE', 'player', 'ENERGY'); Advance(0.6)")
    r.expect(f"GateShows({K}.sug) and not {K}.evisWait and {K}.sug.icon.alpha == 1", "F10c energy back: full brightness")
    r.do("STATE.blocked = { [11300] = true }; Fire('UNIT_POWER_UPDATE', 'player', 'ENERGY'); Advance(0.6)")
    r.expect(f"{K}.marker.shown and not GateShows({K}.exec) and not GateShows({K}.sug) and not {K}.evisUsable", "F10d not usable for another reason: not lit")
    r.do("STATE.blocked = nil")

    # G. Side-by-side journal, summary and the « own numbers » switch.
    r = run("parité journal", dotApi=True)
    r.do("DOT.can = true; DOT.dmg = 900; DOT.list = { { name = 'Rupture', spellID = 11275, damage = 900, appliedAt = now, expiresAt = now + 16 } }")
    cast(r, 11275)
    r.expect(f"{K}.source == 'DoesItDiePlus'", "G1 its numbers drawn while it is there")
    r.do("Advance(0.4)")
    r.expect("""(function() for _, e in ipairs(NightbladeDB.diag.parity) do
        if e.why == 'cast' and e.spell == 'Rupture' and e.ours == 900 and e.theirs == 900 and e.diff == 0 and e.cp == 5 then return true end end end)()""",
             "G2 cast logged: spell, points, ours, theirs, difference")
    r.expect("""(function() for _, e in ipairs(NightbladeDB.diag.parity) do if e.spell == 'Eviscerate' and e.note then return true end end end)()""",
             "G3 execute: said not comparable (not in its API)")
    r.do("DOT.list[1].damage = 850; DOT.dmg = 850; Advance(3.2)")
    r.expect("""(function() for _, e in ipairs(NightbladeDB.diag.parity) do if e.why == 'follow' and e.spell == 'Rupture' and e.theirs == 850 then return true end end end)()""",
             "G4 sampled while the bleed runs")
    r.expect("NightbladeDB.diag.parityStats.n >= 2 and NightbladeDB.diag.parityStats.max > 0", "G5 running totals")
    r.do('Slash("")')
    r.expect("RH.modules.Options.killParity.text:match('^Écart avec DoesItDie : moyenne [%d%.]+ %%, max [%d%.]+ %% sur %d+ relevés$')",
             "G6 summary line in « Mise à mort »")
    r.do("for i = 1, 200 do RH.modules.Parity.Sample('test') end")
    r.expect("#NightbladeDB.diag.parity == RH.modules.Parity.CAP", "G7 journal capped")
    r.expect("RH.db.killOwnNumbers == false and not RH.modules.Options.ctl.killOwn.checked", "G8 setting off by default")
    r.do("RH.modules.Options.ctl.killOwn.scripts.OnClick(); Advance(0.6)")
    r.expect(f"RH.db.killOwnNumbers == true and {K}.source == 'parity' and math.abs({K}.state.bleed - {TOT}) < 0.01",
             "G9 switch on: our own numbers drawn although DoesItDie is there")
    r.expect("RH.modules.Options.killSource.text:find('méthode de DoesItDie')", "G10 source line follows")
    r.do("RH.modules.Options.ctl.killOwn.scripts.OnClick(); Advance(0.6)")
    r.expect(f"{K}.source == 'DoesItDiePlus'", "G11 switch off: back to its numbers")
    r = run("parité sans DoesItDie")
    r.do('Slash("")')
    r.expect("RH.modules.Options.killParity.text == 'Écart avec DoesItDie : DoesItDie n\\'est pas chargé.' and NightbladeDB.diag.parity == nil",
             "G12 without it: nothing logged, said so")


def heal_shield_runs():
    """0.9.0: native incoming heals (own / others, hidden) and absorb shields."""
    H, S, C = "RH.modules.HealOverlay", "RH.modules.Shields", "RH.modules.Console"
    r = Run("soins natifs")
    r.do("HEAL.own = 40; HEAL.direct = 100" + LOGIN)
    r.lua.globals().RH = r.ns
    r.do("inCombat = true; Fire('PLAYER_REGEN_DISABLED'); Fire('UNIT_HEAL_PREDICTION', 'player')")
    r.expect(f"issecretvalue({H}.direct.value) and PlainOf({H}.direct.value) == 40 and issecretvalue({H}.others.value) and PlainOf({H}.others.value) == 100",
             "own share (40) and everyone's (100) straight to the widgets, hidden")
    r.expect(f"issecretvalue({H}.direct.max) == false and {H}.direct.max == 1000 and {H}.others.max == 1000", "on the player's readable maximum")
    r.expect(f"{H}.last.ownSecret and {H}.last.totalSecret and {H}.source == 'UnitGetIncomingHeals'", "source and secrecy recorded")
    r2 = Run("soins refusés", noIncoming=True)
    r2.do(LOGIN)
    r2.lua.globals().RH = r2.ns
    r2.expect(f"{H}.direct.value == 0 and {H}.others.value == 0", "API refusing: nothing drawn, no error")

    r = Run("boucliers")
    r.do("STATE.absorb = { player = 200, target = 0 }" + LOGIN)
    r.lua.globals().RH = r.ns
    P, T = f"{S}.parts.player", f"{S}.parts.target"
    r.expect(f"{P}.line.shown and {P}.line.value == 200 and {P}.line.max == 1000 and {P}.line.reverse and {P}.line.height == 3",
             "player: thin line, 200 of 1000, same fill direction as the bar")
    r.expect(f"{P}.line.points[1][2] == {C}.me.hp and {P}.line.points[1][1] == 'TOPLEFT' and {P}.line._level < {C}.me.hp.text._level and {P}.line._level > {C}.me.hp._level",
             "along the top of the bar, above the fill, under the texts")
    r.expect(f"{P}.num.shown and {P}.num.text == '200'", "number in the middle")
    r.expect(f"not {T}.line.shown", "no target: nothing")
    r.do("STATE.target = true; inCombat = true; STATE.absorb.target = 300; Fire('PLAYER_REGEN_DISABLED'); Fire('PLAYER_TARGET_CHANGED')")
    r.expect(f"{T}.line.shown and issecretvalue({T}.line.value) and issecretvalue({T}.line.max) and not {T}.line.reverse and {T}.num.shown",
             "target in combat: hidden values straight to the widgets")
    r.do("STATE.absorb.player = 0; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Fire('UNIT_ABSORB_AMOUNT_CHANGED', 'player')")
    r.expect(f"not {P}.line.shown and not {P}.num.shown", "plain zero: hidden")
    r.do('Slash(""); RH.modules.Options.ctl.shieldsNumber.scripts.OnClick()')
    r.expect(f"RH.db.shieldsNumber == false and not {T}.num.shown and {T}.line.shown", "number setting off")
    r.do("RH.modules.Options.ctl.shields.scripts.OnClick()")
    r.expect(f"RH.db.shields == false and not {T}.line.shown", "shields setting off")
    r.do("RH.modules.Options.ctl.shields.scripts.OnClick(); RH.modules.Options.ctl.shieldsNumber.scripts.OnClick()")
    r.do("STATE.target = false; Fire('PLAYER_TARGET_CHANGED'); Slash('test')")
    r.expect(f"{P}.line.shown and {P}.line.value == 25 and {T}.line.value == 15 and {P}.num.text == '250'", "preview: sample shields")
    r.do("Advance(11)")
    r.expect(f"not {S}.testing and not {P}.line.shown", "preview ends")
    r3 = Run("boucliers absents", noAbsorbs=True)
    r3.do(LOGIN)
    r3.lua.globals().RH = r3.ns
    r3.expect(f"not {S}.parts.player.line.shown", "no absorb API: nothing, no error")


def bagguard_runs():
    """0.9.1: in the gamepad interface the game's combined bag frame opens the
    bags while a spell waits for an item; our own clicks pause that rule."""
    G = "RH.modules.BagGuard"
    LB = "NightbladeLockpick"
    GAME = ("BAG_OPENS = 0; ContainerFrameCombinedBags = CreateFrame('Frame', 'ContainerFrameCombinedBags') "
            "ContainerFrameCombinedBags:RegisterEvent('CURRENT_SPELL_CAST_CHANGED') "
            "ContainerFrameCombinedBags:SetScript('OnEvent', function() if SpellCanTargetItem() then BAG_OPENS = BAG_OPENS + 1 end end) ")
    r = Run("sacs : pas de flash")
    r.do("STATE.bags = { [0] = { [3] = { id = 4633, locked = true } } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.do(GAME)
    r.do("ITEM_TARGETING = true; Fire('CURRENT_SPELL_CAST_CHANGED'); ITEM_TARGETING = false")
    r.expect("BAG_OPENS == 1", "without us, the game's rule opens the bags (control)")
    r.do(f"BAG_OPENS = 0; {LB}.scripts.PreClick({LB})")
    r.expect(f"{G}.Paused() == 1 and ContainerFrameCombinedBags:IsEventRegistered('CURRENT_SPELL_CAST_CHANGED') == false",
             "lockpick click: the game's bag frame stops listening")
    r.do("ITEM_TARGETING = true; Fire('CURRENT_SPELL_CAST_CHANGED'); ITEM_TARGETING = false; Fire('CURRENT_SPELL_CAST_CHANGED')")
    r.expect("BAG_OPENS == 0", "the spell waiting for its item during our click opens nothing")
    r.do("Advance(0.4)")
    r.expect(f"{G}.Paused() == 0 and ContainerFrameCombinedBags:IsEventRegistered('CURRENT_SPELL_CAST_CHANGED') == true",
             "0.3 s later the game's rule is back")
    r.do("ITEM_TARGETING = true; Fire('CURRENT_SPELL_CAST_CHANGED'); ITEM_TARGETING = false")
    r.expect("BAG_OPENS == 1", "an item used by hand afterwards still opens the bags")
    r.expect("(function() local n, seen = 0, false for _, e in ipairs(NightbladeDB.diag.bagGuard) do "
             "if e.ev == 'cast changed' and e.waitsForItem == true and e.paused == 1 then seen = true end end return seen end)()",
             "journal: what the rule would have seen during the click")
    # Two clicks in a row: one pause, one resume, never left unregistered.
    r.do(f"{G}.Begin('poison'); Advance(0.1); {G}.Begin('poison'); Advance(0.2)")
    r.expect(f"{G}.Paused() == 1", "second click inside the hold: still paused, timer restarted")
    r.do("Advance(0.2)")
    r.expect(f"{G}.Paused() == 0 and ContainerFrameCombinedBags:IsEventRegistered('CURRENT_SPELL_CAST_CHANGED') == true",
             "resumed once after the last click")
    # Setting off, combat, no such frame.
    r.do(f"RH.db.bagGuard = false; {G}.Begin('poison')")
    r.expect(f"{G}.Paused() == 0", "setting off: the rule is left alone")
    r.do(f"RH.db.bagGuard = true; inCombat = true; {G}.Begin('poison')")
    r.expect(f"{G}.Paused() == 0", "in combat: nothing touched")
    r.do(f"inCombat = false; ContainerFrameCombinedBags = nil; {G}.Begin('poison'); Advance(0.4)")
    r.expect(f"{G}.Paused() == 0", "no gamepad bag frame: harmless")
    r.expect("RH.modules.Options ~= nil", "options still load")
    r.check()


def interrupt_runs():
    """0.9.6: the interrupt alert is its own setting (on / off, above the slot
    or in it); Kick leaves the reminder list. The rotation toast has no box."""
    R = "RH.modules.Reminders"
    C = "RH.modules.Console"
    O = "RH.modules.Options"
    U = "RH.modules.RotationUI"
    START = ('inCombat = true; Fire("PLAYER_REGEN_DISABLED"); STATE.casting = true; STATE.notInt = %s; '
             'Fire("UNIT_SPELLCAST_START", "target"); Advance(0.2)')
    STOP = 'STATE.casting = false; Fire("UNIT_SPELLCAST_STOP", "target"); Advance(0.2)'
    r = Run("alerte d'interruption : réglage à part")
    r.do("NightbladeDB = { reminders = { kick = 'lancer' } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.do('STATE.target = true; STATE.hostile = true; Fire("PLAYER_TARGET_CHANGED"); Advance(0.1)')
    r.expect("RH.db.interruptAlert == true and RH.db.reminders.kick == 'savoir' and RH.db.interruptPlace == 'dessus'",
             "old Kick 'lancer' becomes: alert on, Kick's own pop kept")
    r.do(START % "false")
    r.expect(f"{R}.bubble.shown and {R}.bubble.key == 'kick' and not {R}.bubble.inSlot and {R}.bubble.box.points[1][2] == {C}.core.intr "
             f"and {C}.core.pops.points[1][2] == {C}.core.intr and {R}.bubble.nameSmall.shown and not {R}.bubble.nameBig.shown",
             "above the slot: bubble on its own component, pops aside")
    r.expect(f"{R}.layers.shank.shown and not {R}.layers.shank.name.shown and {C}.core.slot.alpha == 1",
             "above: the slot keeps its suggestion, the name gives way")
    r.do(STOP)
    # In the slot.
    r.do('Slash("interruption case")')
    r.expect("RH.db.interruptPlace == 'case'", "slash sets the place")
    r.do(START % "false")
    r.expect(f"{R}.bubble.shown and {R}.bubble.inSlot and {R}.bubble.box.points[1][2] == {C}.core.slot and {R}.bubble.box.width == {C}.SlotSize() "
             f"and {R}.bubble._level == {C}.core.slot:GetFrameLevel() + 50 and {R}.bubble.nameBig.shown and {R}.bubble.nameBig.text ~= '' and not {R}.bubble.nameSmall.shown",
             "in the slot: slot-sized, over the suggestion layers, name where the suggestions' names sit")
    r.expect(f"{R}.bubble.alpha == 'fromBoolean' and {C}.core.slot.alpha == 'fromBoolean' and {C}.core.pops.points[1][2] == {C}.core and {R}.layers.shank.name.shown",
             "in the slot, hidden flag: the game shows the bubble or the suggestion, never both; the pops stay put")
    r.do(f"RH.cast.notInt = false; {R}.UpdateSlot()")
    r.expect(f"{R}.bubble.shown and {R}.bubble.alpha == 1 and {C}.core.slot.alpha == 0", "in the slot, readable flag: the suggestion gives way")
    r.do(STOP)
    r.expect(f"not {R}.bubble.shown and {C}.core.slot.alpha == 1 and {R}.layers.shank.shown", "cast over: the suggestion is back")
    # Nothing ready: the trio stays above, the suggestion keeps the slot.
    r.do('STATE.cooldowns[1769] = true; STATE.cooldowns[11286] = true; STATE.targetCP = 0; Advance(0.3); ' + (START % "false"))
    r.expect(f"{R}.interrupt == 'none' and {R}.bubble.shown and not {R}.bubble.inSlot and {R}.bubble.trio.shown and {C}.core.slot.alpha == 1 "
             f"and {C}.core.pops.points[1][2] == {C}.core.intr",
             "nothing ready: dimmed trio above, the slot untouched")
    r.do(STOP + '; STATE.cooldowns[1769] = nil; STATE.cooldowns[11286] = nil; Advance(0.3)')
    # Off.
    r.do(f'Slash(""); {O}.ctl.interruptAlert.buttons[2].scripts.OnClick()')
    r.expect("RH.db.interruptAlert == false", "options: alert off")
    r.do(START % "false")
    r.expect(f"not {R}.bubble.shown and {R}.InterruptChoice() == nil and {C}.core.slot.alpha == 1", "off: no bubble, the slot as usual")
    r.do(STOP)
    # Independent of the centre slot's mode.
    r.do(f'{O}.ctl.interruptAlert.buttons[1].scripts.OnClick(); {O}.ctl.interruptPlace.buttons[1].scripts.OnClick(); RH.db.advice = "aucun"; ' + (START % "false"))
    r.expect(f"RH.db.interruptPlace == 'dessus' and {R}.bubble.shown and {C}.core.slot.alpha == 0 and not {R}.layers.shank.shown",
             "centre slot 'aucun': the alert still shows")
    r.do(STOP + '; RH.db.advice = "rappels"; inCombat = false; Fire("PLAYER_REGEN_ENABLED")')
    # Options: Kick is no longer a reminder row; its pop has its own box.
    r.expect(f"{O}.spellRows.kick == nil and {O}.spellRows.shank ~= nil and {O}.interruptNote.text:find('sinon') ~= nil", "Kick left the reminder list; the order is spelled out")
    r.do(f'{O}.ctl.kickPop.scripts.OnClick()')
    r.expect("RH.db.reminders.kick == 'off'", "Kick's 'ready' pop has its own check box")
    r.do('Slash("rappel kick lancer")')
    r.expect("RH.db.reminders.kick == 'savoir' and RH.db.interruptAlert == true", "old slash wording still understood")
    # Preview follows the place.
    r.do(f'RH.db.interruptPlace = "case"; {R}.SetBubbleTest(true)')
    r.expect(f"{R}.bubble.shown and {R}.bubble.inSlot and {C}.core.slot.alpha == 0", "preview in the slot")
    r.do(f'{R}.SetBubbleTest(false); {R}.UpdateSlot()')
    r.expect(f"not {R}.bubble.shown and not {R}.bubbleInSlot", "preview off")
    # Rotation toast.
    r.do(f'{U}.Toast("Rotation : Stun lock")')
    r.expect(f"{U}.toast.shown and {U}.toast.text.text == 'Stun lock' and {U}.toast.caption.text == 'ROTATION' and {U}.toast.bg == nil "
             f"and {U}.toast.alpha == 0 and {U}.toastText == 'Rotation : Stun lock'", "toast: caption over the name, no box, fades in")
    r.do("Advance(0.5)")
    r.expect(f"{U}.toast.alpha == 1", "toast fully shown")
    r.do(f'{U}.Toast("Rotation coupée")')
    r.expect(f"{U}.toast.text.text == 'Rotation coupée' and {U}.toast.caption.text == ''", "plain text: no caption")
    r.do("Advance(2.5)")
    r.expect(f"not {U}.toast.shown", "toast gone")
    r.check()

    # Other starting points.
    r = Run("alerte d'interruption : migration")
    r.do("NightbladeDB = { reminders = { kick = 'savoir' } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.db.interruptAlert == false and RH.db.reminders.kick == 'savoir'", "old Kick 'savoir': alert stays off")
    r.check()
    r = Run("alerte d'interruption : installation neuve")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.db.interruptAlert == true and RH.db.reminders.kick == 'savoir' and RH.db.interruptPlace == 'dessus'", "fresh install: alert on, above")
    r.check()

def cannibal_runs():
    """0.9.9: Cannibalize (a channel healing a share of the maximum health per
    tick) draws in the watermark like a bandage."""
    H = "RH.modules.HealOverlay"
    r = Run("cannibalisme", healApi=True)
    r.do("""STATE.spellNames = { [746] = 'Premiers soins', [20577] = 'Cannibalisme', [433] = 'Nourriture' }
STATE.desc = { [20577] = "Lorsqu'il est activé, régénère 7% du total des points de vie toutes les 2 sec pendant 10 sec. Ne fonctionne que sur les cadavres à moins de 5 mètres." }""" + LOGIN)
    r.lua.globals().RH = r.ns
    r.do('STATE.playerChannel = true; Fire("UNIT_SPELLCAST_CHANNEL_START", "player", "c", 20577)')
    r.expect(f"{H}.Own().kind == 'cannibal' and {H}.Own().total == 350 and {H}.Own().ticks == 5 and {H}.Own().interval == 2 and {H}.hot.value == 350",
             "7 % of 1000 every 2 s for the channel's 10 s: 350 to come")
    r.do('Advance(2.0); Fire("UNIT_HEALTH", "player")')
    r.expect(f"{H}.Own().done == 1 and {H}.hot.value == 280", "a tick lands: one share given up")
    r.do('Advance(1.0); Fire("UNIT_HEALTH", "player")')
    r.expect(f"{H}.Own().done == 1 and {H}.hot.value == 280", "health moving between the ticks is not a tick")
    r.do('Advance(0.3); Fire("UNIT_HEALTH", "player"); Advance(1.0)')
    r.expect(f"{H}.Own().done == 1 and {H}.hot.value == 280", "1.11.1 a change 0.7 s before a tick does not wait to be counted after it")
    r.do('STATE.playerChannel = false; Fire("UNIT_SPELLCAST_CHANNEL_STOP", "player", "c", 20577)')
    r.expect(f"{H}.Own() == nil and {H}.hot.value == 0", "channel stopped (moved, hit): nothing left to come")
    # 1.0.4: the same channel announced again 5 s in (seen in game): not a new heal.
    r.do('STATE.playerChannel = true; STATE.channelStart = now; Fire("UNIT_SPELLCAST_CHANNEL_START", "player", "c", 20577)')
    r.do('Advance(2.0); Fire("UNIT_HEALTH", "player"); Advance(2.0); Fire("UNIT_HEALTH", "player"); Advance(1.3)')
    r.do('Fire("UNIT_SPELLCAST_CHANNEL_START", "player", "c", 20577)')
    r.expect(f"{H}.Own().done == 2 and {H}.hot.value == 210", "announced again with the same end: the count goes on (2 ticks given up)")
    r.do('Advance(1.4)')
    r.expect(f"{H}.Own().done == 2 and {H}.hot.value == 210", "a tick due but no health change: the watermark keeps it (no timer)")
    r.do('Fire("UNIT_HEALTH", "player")')
    r.expect(f"{H}.Own().done == 3 and {H}.hot.value == 140", "the health moves, 0.7 s late: the tick leaves the watermark")
    r.do('STATE.playerChannel = false; STATE.channelStart = nil; Fire("UNIT_SPELLCAST_CHANNEL_STOP", "player", "c", 20577)')
    # 1.6.1, from a real journal: natural regeneration moved the health 0.3 s before the third, fourth and fifth ticks
    # (ticks at +2.09 and +4.08, then health changes at +5.70, +7.73 and +9.78): counted for them, the watermark's far
    # end went down, then up again when the real tick landed.
    r.do('STATE.playerChannel = true; STATE.channelStart = now; Fire("UNIT_SPELLCAST_CHANNEL_START", "player", "c", 20577); C0 = now')
    r.do('GoTo(C0 + 2.09); Fire("UNIT_HEALTH", "player"); GoTo(C0 + 4.08); Fire("UNIT_HEALTH", "player")')
    r.expect(f"{H}.Own().done == 2 and {H}.hot.value == 210", "two ticks on their time")
    r.do('GoTo(C0 + 5.70); Fire("UNIT_HEALTH", "player")')
    r.expect(f"{H}.Own().done == 2 and {H}.hot.value == 210", "the health moves 0.3 s before the third tick (regeneration): not the tick, the watermark keeps its share")
    r.do('GoTo(C0 + 6.09); Fire("UNIT_HEALTH", "player")')
    r.expect(f"{H}.Own().done == 3 and {H}.hot.value == 140", "the tick itself, on its time: given up now")
    r.do('GoTo(C0 + 7.73); Fire("UNIT_HEALTH", "player")')
    r.expect(f"{H}.Own().done == 3", "regeneration again before the fourth")
    # 1.11.1: a health change 0.08 s before a tick's time was taken for the tick up to 1.11.0 (window of 0.12 s). A journal
    # with both changes of each tick shows it is the regeneration; the tick follows on its time. It waits; alone, it is
    # counted once the tick's time has passed with nothing else.
    r.do('GoTo(C0 + 7.92); Fire("UNIT_HEALTH", "player")')
    r.expect(f"{H}.Own().done == 3 and {H}.hot.value == 140", "1.11.1 the health moves 0.08 s before the fourth tick: not counted yet")
    r.do('GoTo(C0 + 8.10)')
    r.expect(f"{H}.Own().done == 3 and {H}.hot.value == 140", "the tick's time just passed: still waiting for its own health change")
    r.do('GoTo(C0 + 8.20)')
    r.expect(f"{H}.Own().done == 4 and {H}.hot.value == 70", "nothing else came: that change was the tick, counted now")
    r.expect("(function() local e = NightbladeDB.diag.healEvents local n = 0 for i = 1, #e do if e[i].what:find('not a tick', 1, true) then n = n + 1 end end return n >= 2 end)()",
             "the health changes that were not ticks are in the journal")
    r.do('STATE.playerChannel = false; STATE.channelStart = nil; Fire("UNIT_SPELLCAST_CHANNEL_STOP", "player", "c", 20577)')
    # 1.11.1, from a real journal (2026-12-23): the health moved twice around every tick, at +1.90 and +2.01, +3.93 and
    # +4.00, +5.94 and +6.01, +7.95 and +8.02, then +9.97. The second of each pair is on the channel's own clock (the
    # tick); the first, on a 2.02 s rhythm of its own, is the natural regeneration. The first was counted as the tick:
    # the watermark gave a share up 0.1 s before the bar gained it, at every tick (its far end went back, then forward).
    r.do('STATE.playerChannel = true; STATE.channelStart = now; Fire("UNIT_SPELLCAST_CHANNEL_START", "player", "c", 20577); C0 = now')
    for n, (regen, tick) in enumerate(((1.90, 2.01), (3.93, 4.00), (5.94, 6.01), (7.95, 8.02)), 1):
        r.do(f'GoTo(C0 + {regen}); Fire("UNIT_HEALTH", "player")')
        r.expect(f"{H}.Own().done == {n - 1} and {H}.hot.value == {350 - 70 * (n - 1)}",
                 f"1.11.1 regeneration {2 * n - regen:.2f} s before tick {n}: the watermark keeps its share")
        r.do(f'GoTo(C0 + {tick}); Fire("UNIT_HEALTH", "player")')
        r.expect(f"{H}.Own().done == {n} and {H}.hot.value == {350 - 70 * n}", f"tick {n} on its time: its share given up with the bar's gain")
        r.do(f'GoTo(C0 + {tick} + 0.5)')
        r.expect(f"{H}.Own().done == {n} and {H}.hot.value == {350 - 70 * n}", "and nothing more is given up afterwards")
    r.do('GoTo(C0 + 9.97); Fire("UNIT_HEALTH", "player")')
    r.expect(f"{H}.Own().done == 5 and {H}.hot.value == 0", "a change 0.03 s before the last tick: within a tick's own jitter, counted")
    r.do('STATE.playerChannel = false; STATE.channelStart = nil; Fire("UNIT_SPELLCAST_CHANNEL_STOP", "player", "c", 20577)')
    # Description without the numbers: the usual 7 % / 2 s.
    r.do("STATE.desc[20577] = 'Dévore un cadavre.'; STATE.playerChannel = true; Fire('UNIT_SPELLCAST_CHANNEL_START', 'player', 'c', 20577)")
    r.expect(f"{H}.Own().total == 350 and {H}.Own().interval == 2", "unreadable description: usual values")
    r.do('STATE.playerChannel = false; Fire("UNIT_SPELLCAST_CHANNEL_STOP", "player", "c", 20577)')
    r.do("STATE.desc[20577] = 'Restaure 10 % de la vie maximale toutes les 2,5 s.'")
    r.expect(f"select(1, {H}.CannibalNumbers(20577, 10)) == 500 and select(2, {H}.CannibalNumbers(20577, 10)) == 2", "another share is followed (decimal comma: the whole part is kept)")
    r.check()

def combat_log_probe_runs():
    """1.9.8: the combat log probe is gone (its two event registrations were forbidden actions, a Blizzard error at each login)."""
    r = Run("journal de combat, sonde retirée", lang="en")
    r.do("ChatFrame2 = { AddMessage = function() end }; CLHOOKS = 0; local h = hooksecurefunc; hooksecurefunc = function(a, b, ...) if a == ChatFrame2 then CLHOOKS = CLHOOKS + 1 end return h(a, b, ...) end" + LOGIN)
    r.do("STATE.combat = true; Fire('PLAYER_REGEN_DISABLED'); Advance(1); STATE.combat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(2)")
    r.expect("NightbladeDB.diag.combatLog == nil and CLHOOKS == 0", "no journal of the combat log, no hook on its window")
    r.check()
    for root, _, files in os.walk(ADDON):
        for f in files:
            if f.endswith(".lua"):
                for n, line in enumerate(open(os.path.join(root, f), encoding="utf-8"), 1):
                    code = line.split("--", 1)[0]
                    if "COMBAT_LOG_EVENT" in code:
                        print(f"[journal de combat] FAILED: {f}:{n} names COMBAT_LOG_EVENT in code (registering it is a forbidden action)")
                        sys.exit(1)


def spellbook_probe_runs():
    """1.6.2, journal only: what the spellbook lets an addon read, for the spell picker to come."""
    r = Run("grimoire, relevé")
    r.do(LOGIN + "Advance(5)")
    r.expect("NightbladeDB.diag.spellbook ~= nil and NightbladeDB.diag.spellbook.apis.skillLines == false and #NightbladeDB.diag.spellbook.spells == 0",
             "no spellbook function on this client: said so, nothing read, no error")
    r = Run("grimoire, relevé par les tables")
    r.do("""STATE.desc = { [1752] = 'Frappe la cible.', [5171] = 'Finisseur qui augmente la vitesse pendant 21 s.' }
Enum.SpellBookSpellBank = { Player = 0 }
C_SpellBook = {
    GetNumSpellBookSkillLines = function() return 2 end,
    GetSpellBookSkillLineInfo = function(i) return ({ { name = 'General', itemIndexOffset = 0, numSpellBookItems = 1 }, { name = 'Combat', itemIndexOffset = 1, numSpellBookItems = 2 } })[i] end,
    GetSpellBookItemInfo = function(j, bank)
        return ({ { spellID = 6603, name = 'Attack', itemType = 1, isPassive = false }, { spellID = 1752, name = 'Sinister Strike', subName = 'Rank 8', itemType = 1, isPassive = false },
                  { spellID = 13750, name = 'Precision', itemType = 1, isPassive = true } })[j]
    end,
}
GetNumSpellTabs = function() return 1 end
GetSpellTabInfo = function(i) return 'General', 136243, 0, 1 end
GetSpellBookItemInfo = function(j, book) return 'SPELL', 6603 end
GetSpellBookItemName = function(j, book) return 'Attack' end
IsPassiveSpell = function(j, book) return false end
""" + LOGIN + "Advance(5)")
    SB = "NightbladeDB.diag.spellbook"
    r.expect(f"{SB}.count == 2 and #{SB}.lines == 2 and {SB}.lines[2].name == 'Combat' and {SB}.lines[2].offset == 1 and #{SB}.spells == 3", "the tabs and their spells")
    r.expect(f"{SB}.spells[2].id == 1752 and {SB}.spells[2].sub == 'Rank 8' and {SB}.spells[2].desc == 'Frappe la cible.' and {SB}.spells[2].line == 2",
             "a castable spell with its id, rank and description")
    r.expect(f"{SB}.spells[3].passive == true and {SB}.spells[3].desc == nil", "a passive one without its description")
    r.expect(f"{SB}.tabs == 1 and {SB}.old[1].name == 'General' and {SB}.old[1].first[1].id == 6603 and {SB}.old[1].first[1].passive == false", "the older functions, the first spells of each tab")
    r.do("inCombat = true; NightbladeDB.diag.spellbook = nil; RH = nil")
    r.check()


def ghostly_runs():
    """0.9.11: Ghostly Strike is a slot suggestion, after Shank."""
    R = "RH.modules.Reminders"
    r = Run("frappe fantomatique à lancer")
    r.do("NightbladeDB = { reminders = { ghostly = 'savoir', shank = 'lancer' } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.db.reminders.ghostly == 'lancer' and RH.db.migrated.ghostly0911 == true", "old 'savoir' follows the new default, once")
    r.do('RH.modules.Rotation.db.enabled = false; STATE.target = true; STATE.hostile = true; Fire("PLAYER_TARGET_CHANGED"); inCombat = true; Fire("PLAYER_REGEN_DISABLED"); Advance(0.3)')
    r.expect(f"{R}.layers.shank.shown and not {R}.layers.ghostly.shown", "Shank ready: Shank first")
    r.do("STATE.cooldowns[RH.SPELLS.shank.known] = true; Advance(0.3)")
    r.expect(f"not {R}.layers.shank.shown and {R}.layers.ghostly.shown and {R}.layers.ghostly.name.shown", "Shank cooling: Ghostly Strike takes the slot")
    r.do("STATE.cooldowns[14278] = true; Advance(0.3)")
    r.expect(f"not {R}.layers.ghostly.shown", "both cooling: nothing")
    r.do("STATE.cooldowns[RH.SPELLS.shank.known] = nil; STATE.cooldowns[14278] = nil; Advance(0.3)")
    r.expect(f"{R}.layers.shank.shown and not {R}.layers.ghostly.shown", "both back: Shank again")
    r.do("RH.db.reminders.ghostly = 'savoir'; RH.Migrate(RH.db)")
    r.expect("RH.db.reminders.ghostly == 'savoir'", "a later choice is kept")
    r.check()

def pad_runs():
    """0.10.0: gamepad trigger bar and Backhand paddles drawn in our style (display-only mirror)."""
    P = "RH.modules.Pad"
    PU = "GamepadMainActionBarFramePageUnit"
    ANCH = [f"{PU}.TopCenteredAnchor", f"{PU}.LeftCenteredAnchor", f"{PU}.RightCenteredAnchor", f"{PU}.BottomCenteredAnchor"]
    all_anchors = lambda a: " and ".join(f"{x}.alpha == {a}" for x in ANCH)
    visuals = lambda a: " and ".join(f"BackhandButton{p}_{k}.visual.alpha == {a}" for p in range(1, 5) for k in range(1, 5))

    # Off by default: nothing touched, no hook installed.
    r = Run("manette : désactivée par défaut", gamepad=True, backhand=True)
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.db.gp.sections == false and RH.db.gp.paddles == false and RH.db.gp.style == 'filet' "
             "and RH.db.gp.inactive == 0.6 and RH.db.gp.quiet == true", "defaults")
    r.expect(f"{P}.mode == 'off' and NightbladePadBar == nil and PadHooks() == 0", "off: nothing built, nothing hooked")
    r.expect(all_anchors(1) + " and " + visuals(1), "off: Blizzard and Backhand art untouched")
    r.expect("NightbladeDB.diag.gp.login.found.complete == true and NightbladeDB.diag.gp.login.addons.Backhand == true "
             "and NightbladeDB.diag.gp.login.cvars.GamepadStanceBarOverride == '0'", "login record: frames, addons, CVars")

    # Sections on, from our settings window.
    r.do("Slash(''); RH.modules.Options.ctl.gpSections.scripts.OnClick(); Advance(0.1)")
    r.expect(f"{P}.mode == 'sections' and NightbladePadBar.shown", "sections running")
    r.expect(all_anchors(0), "Blizzard anchors transparent")
    r.expect(visuals(1), "paddles still Backhand's")
    r.expect("NightbladePadBar.width == 1216 and NightbladePadBar.points[1][1] == 'TOP' and NightbladePadBar.points[1][2] == UIParent "
             "and NightbladePadBar.points[1][4] == 0 and NightbladePadBar.points[1][5] == 164", "bar centred on the screen axis, under the block")
    for i in range(4):
        r.expect(f"{P}.groups[{i + 1}].frame.points[1][4] == {i * 312} and {P}.groups[{i + 1}].frame.points[1][5] == 0",
                 f"section {i + 1} on one baseline, pitch 312")
    xs = [0, 34, 68, 102, 146, 180, 214, 248]
    for pos, x in enumerate(xs, 1):
        r.expect(f"{P}.groups[2].slots[{pos}].points[1][4] == {x} and {P}.groups[2].slots[{pos}].points[1][5] == 0 "
                 f"and {P}.groups[2].slots[{pos}].width == 32", f"slot {pos} at {x}")
    r.expect(f"{P}.groups[1].slots[3].blizzIndex == 4 and {P}.groups[1].slots[4].blizzIndex == 3 "
             f"and {P}.groups[1].slots[7].blizzIndex == 8 and {P}.groups[1].slots[8].blizzIndex == 7",
             "row order: left, up, down, right")
    r.expect(f"{P}.groups[2].slots[1].icon.texture == 5009 and {P}.groups[3].slots[4].icon.texture == 5019",
             "slots read from each section's buttons")
    r.expect(f"{P}.groups[1].slots[5].state.sys and {P}.groups[1].slots[5].icon.atlas == 'gamepad-special-5'",
             "reserved face slot: Blizzard's special icon")
    r.expect(f"{P}.groups[4].slots[8].state.empty and not {P}.groups[4].slots[8].icon.shown", "empty slot")
    r.expect(f"{P}.groups[2].slots[1].cd.durationObject.slot == 9", "cooldown from the action's duration object")
    r.expect(f"{P}.groups[1].label.parent == {P}.groups[1].frame and {P}.groups[2].text.text == 'LT' "
             f"and {P}.groups[4].text.text == 'LT + RT' and {P}.groups[1].text.text == 'SANS GÂCHETTE'", "trigger labels")
    r.expect(f"#{P}.groups[1].pads == 4 and not {P}.groups[1].pads[1].shown", "no paddle row without the paddle setting")
    # Quiet: out of combat, no hostile target.
    r.expect("NightbladePadBar.alpha == 0.65 and RH.modules.Pad.groups[1].acc.shown and RH.modules.Pad.groups[2].row.alpha == 0.6 "
             "and RH.modules.Pad.groups[1].glyph.shown == false and GamepadMainActionBarFramePageUnit.alpha ~= 0",
             "quiet out of combat: dimmer, but the section in use still marked; no trigger glyph")
    r.do('STATE.target = true; STATE.hostile = true; Fire("PLAYER_TARGET_CHANGED"); Advance(0.1)')
    r.expect("NightbladePadBar.alpha == 1", "hostile target: full bar")
    r.expect(f"{P}.active == 1 and {P}.groups[1].row.alpha == 1 and {P}.groups[2].row.alpha == 0.6 "
             f"and {P}.groups[1].acc.shown and not {P}.groups[2].acc.shown", "no trigger: first section in use")
    r.do(f"HoldTrigger(3); Advance(0.1)")
    r.expect(f"{P}.active == 3 and {P}.groups[3].row.alpha == 1 and {P}.groups[1].row.alpha == 0.6 and {P}.groups[3].acc.shown",
             "RT held: third section in use (SetActiveActionBar hook)")
    # Page indicator (0.11.4): the game's own tracker read; used pages only, the current one gold.
    r.do("GamepadMainActionBarFramePageUnit:SetCurrentPage(2); Advance(0.3)")
    r.expect(f"{P}.pager.shown and {P}.pager.digits[1].text == '1' and {P}.pager.digits[2].text == '2' "
             f"and {P}.pager.digits[2].isCurrent and not {P}.pager.digits[1].isCurrent and not {P}.pager.digits[3]",
             "page indicator: pages 1 and 2, page 2 current")
    r.do("PAGES_USED = { [1] = true }; GamepadMainActionBarFramePageUnit:SetCurrentPage(1); Advance(0.3)")
    r.expect(f"not {P}.pager.shown and GamepadMainActionBarFramePageUnit.PageTracker.alpha == 0",
             "a single page in use: no indicator; the game's own tracker hidden")
    r.expect("#NightbladeDB.diag.gp.active >= 1 and NightbladeDB.diag.gp.active[#NightbladeDB.diag.gp.active].to == 3", "active change journaled")
    r.do("RH.modules.Options.ctl.gpInactive.plus.scripts.OnClick(); Advance(0.1)")
    r.expect(f"math.abs(RH.db.gp.inactive - 0.61) < 1e-9 and math.abs({P}.groups[1].row.alpha - 0.61) < 1e-9", "inactive opacity setting")
    # Press feedback through PressActionButton.
    r.do("GamepadMainActionBarFrame:PressActionButton(4, 'LeftButton', true); Advance(0.05)")
    r.expect(f"PRESSED[1] == 4 and {P}.groups[3].byIndex[4].pressed and {P}.groups[3].byIndex[4].glow.alpha == 0.35",
             "press shown on the slot (Blizzard's call still made)")
    r.do("GamepadMainActionBarFrame:PressActionButton(4, 'LeftButton', false); Advance(0.05)")
    r.expect(f"not {P}.groups[3].byIndex[4].pressed and {P}.groups[3].byIndex[4].glow.alpha == 0", "release")
    # Range and energy, readable.
    r.do("ACTIONS[10].range = false; ACTIONS[11].usable = false; ACTIONS[11].lacking = true; ACTIONS[12].usable = false; Fire(\"ACTIONBAR_UPDATE_USABLE\"); Advance(0.3)")
    r.expect(f"{P}.groups[2].slots[2].red.alpha == 0.4 and {P}.groups[2].slots[2].state.range", "out of range: red")
    r.expect(f"{P}.groups[2].slots[4].blue.alpha == 0.35 and {P}.groups[2].slots[4].icon.alpha == 0.6", "not enough energy: bluish")
    r.expect(f"{P}.groups[2].slots[3].icon.alpha == 0.28 and {P}.groups[2].slots[3].icon.desat", "unusable: faded, desaturated")
    # Cooldown over without any game event (0.11.12): the grey tint goes.
    r.do('ACTIONS[9].cooling = true; Fire("ACTIONBAR_UPDATE_COOLDOWN"); Advance(0.3)')
    r.expect(f"{P}.groups[2].slots[1].state.cool and {P}.groups[2].slots[1].icon.vertex[1] == 0.55", "cooling: greyed")
    r.do(f"ACTIONS[9].cooling = false; {P}.coolRefreshes = 0; Advance(0.5)")
    r.expect(f"not {P}.groups[2].slots[1].state.cool and {P}.groups[2].slots[1].icon.vertex[1] == 1 and {P}.coolRefreshes >= 1",
             "cooldown over, no event: read again by the poll, bright again")
    r.do(f"{P}.dirty = false; {P}.groups[2].slots[1].cd.scripts.OnCooldownDone(); ")
    r.expect(f"{P}.dirty", "the sweep's end asks for a full read")
    r.do("Advance(0.1)")
    # Stealth: the stance bar takes the first section's place.
    r.do("SetStealthBar(true); HoldTrigger(1); Advance(0.3)")
    r.expect(f"{P}.active == 1 and {P}.groups[1].slots[1].icon.texture == 6001 and {P}.groups[1].slots[2].icon.texture == 6002",
             "stealth: stance bar actions in the first section")
    r.expect("#NightbladeDB.diag.gp.pages >= 1 and NightbladeDB.diag.gp.pages[#NightbladeDB.diag.gp.pages].ev == 'UPDATE_BONUS_ACTIONBAR'",
             "bonus bar change journaled")
    r.do("SetStealthBar(false); HoldTrigger(1); Advance(0.3)")
    r.expect(f"{P}.groups[1].slots[1].icon.texture == 5001", "stealth over: own actions back")
    # Combat: hidden values everywhere.
    r.do('inCombat = true; STATE.secretActions = true; STATE.secretTextures = true; ACTIONS[9].cooling = true; ACTIONS[9].range = true; ACTIONS[9].count = 3; '
         'Fire("PLAYER_REGEN_DISABLED"); Fire("ACTIONBAR_UPDATE_COOLDOWN"); Fire("ACTIONBAR_UPDATE_USABLE"); Advance(0.5)')
    r.expect(f"{P}.groups[2].slots[1].icon.alpha == 'fromBoolean' and {P}.groups[2].slots[1].red.alpha == 'fromBoolean' "
             f"and {P}.groups[2].slots[1].icon.texture == 5009 and issecretvalue({P}.groups[2].slots[1].count.text)",
             "hidden usable / range / count go to the widgets; hidden texture: last one kept")
    r.expect("NightbladeDB.diag.gp.slots[#NightbladeDB.diag.gp.slots].tex == 'secret'", "secret reads journaled")
    r.do('HoldTrigger(2); GamepadMainActionBarFrame:PressActionButton(1, "LeftButton", true); Advance(0.1); '
         'GamepadMainActionBarFrame:PressActionButton(1, "LeftButton", false)')
    r.do('inCombat = false; STATE.secretActions = false; STATE.secretTextures = false; Fire("PLAYER_REGEN_ENABLED"); Advance(0.3)')
    # Styles switch at once.
    r.do("RH.modules.Options.ctl.gpStyle.buttons[3].scripts.OnClick(); Advance(0.1)")
    r.expect(f"RH.db.gp.style == 'galet' and {P}.groups[2].row.scale == 1.08 and {P}.groups[1].row.scale == 1 "
             f"and {P}.groups[2].pill.shown and not {P}.groups[2].acc.shown and {P}.groups[2].slots[1].bg.texture:find('key%-round$') "
             f"and {P}.groups[2].slots[5].bg.texture:find('key%-disc$') and not {P}.groups[2].div.shown", "Galet")
    r.do("RH.modules.Options.ctl.gpStyle.buttons[2].scripts.OnClick(); Advance(0.1)")
    r.expect(f"RH.db.gp.style == 'ecrin' and {P}.groups[2].tray.shown and not {P}.groups[1].pill.shown "
             f"and {P}.groups[2].row.scale == 1 and {P}.groups[2].acc.height == 1", "Écrin")
    r.do("RH.modules.Options.ctl.gpStyle.buttons[1].scripts.OnClick(); Advance(0.1)")
    r.expect(f"not {P}.groups[2].tray.shown and {P}.groups[2].acc.height == 2", "Filet")
    # Blizzard's own bar editor: originals back while it is open.
    r.do("GamepadActionBarEditFrame.shown = true; Advance(0.3)")
    r.expect(all_anchors(1) + " and not NightbladePadBar.shown", "gamepad editor open: originals back")
    r.do("GamepadActionBarEditFrame.shown = false; Advance(0.3)")
    r.expect(all_anchors(0) + " and NightbladePadBar.shown", "editor closed: ours again")
    # Edit mode: a movable component.
    r.do('Slash("edition")')
    r.expect("RH.modules.Edit.handles.gpbar.shown", "edit mode handle")
    r.do('RH.modules.Edit.SetOffset("gpbar", 0, 20); RH.modules.Edit.Toggle(false)')
    r.expect("NightbladePadBar.points[1][5] == 184", "moved by its offset")
    # Blocked actions are journaled with the time since the last /nb.
    r.do('Slash("diag"); Advance(1); Fire("ADDON_ACTION_BLOCKED", "Nightblade", "PickupAction()")')
    r.expect("NightbladeDB.diag.blocked[1].addon == 'Nightblade' and NightbladeDB.diag.blocked[1].fn == 'PickupAction()' "
             "and NightbladeDB.diag.blocked[1].combat == false and NightbladeDB.diag.blocked[1].sinceSlash == 1", "ADDON_ACTION_BLOCKED journaled")
    # Off: everything back.
    r.do("RH.modules.Options.ctl.gpSections.scripts.OnClick(); Advance(0.1)")
    r.expect(f"{P}.mode == 'off' and not NightbladePadBar.shown and " + all_anchors(1), "sections off: anchors restored")
    r.expect("BackhandDB == nil and TriggerBarDB == nil and CVARS.GamepadStanceBarOverride == '0'", "nobody else's settings written")
    r.check()

    # Paddles under the sections, then alone, then off.
    r = Run("manette : palettes", gamepad=True, backhand=True)
    r.do("NightbladeDB = { gp = { sections = true, paddles = true } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"{P}.mode == 'sections' and {P}.paddles and " + visuals(0) + " and BackhandPanel1.focusBackground.alpha == 0 "
             "and BackhandPanel2.modifierIcon.alpha == 0", "paddles on: Backhand's art transparent")
    r.expect(f"{P}.groups[1].pads[1].points[1][4] == 68 and {P}.groups[1].pads[2].points[1][4] == 102 "
             f"and {P}.groups[1].pads[3].points[1][4] == 146 and {P}.groups[1].pads[4].points[1][4] == 180 "
             f"and {P}.groups[1].pads[1].points[1][5] == -34 and {P}.groups[1].pads[1].shown", "P1-P4 under D-pad 3-4 and face 1-2")
    r.expect(f"{P}.groups[1].slots[3].points[1][4] == 68 and {P}.groups[1].slots[5].points[1][4] == 146", "same columns as the slots above")
    r.expect(f"{P}.groups[1].pads[1].icon.texture == 7201 and {P}.groups[2].pads[3].state.empty and {P}.groups[1].pads[1].glyph.text == 'P1'",
             "paddle slots read from Backhand's attributes")
    r.expect("NightbladePadBar.height == 24 + 32 + 34", "two tiers")
    # Drag and drop (0.11.5): onto a trigger-bar slot = the game's button's action slot;
    # onto a paddle = Backhand's own handler on its button. Never in combat.
    r.do(f"BH_DROPPED = nil; BackhandButton1_1:SetScript('OnReceiveDrag', function(b) BH_DROPPED = b:GetName() end)")
    r.do(f"CURSOR = {{ 'spell', 1, 'spell', 1752 }}; {P}.groups[1].slots[1].scripts.OnReceiveDrag({P}.groups[1].slots[1])")
    r.expect(f"PLACED[#PLACED][1] == 'put' and PLACED[#PLACED][2] == GamepadMainActionBarFramePageUnit.TopCenteredAnchor.Bar.Left.ActionButton1.action "
             "and CURSOR == nil", "spell dropped on the bar's slot: the game's own action slot")
    r.do(f"CURSOR = {{ 'item', 6948 }}; {P}.groups[1].pads[1].scripts.OnMouseUp({P}.groups[1].pads[1])")
    r.expect("BH_DROPPED == 'BackhandButton1_1'", "item dropped on P1: Backhand's own drop handler")
    r.do(f"CURSOR = nil; {P}.groups[1].slots[1].scripts.OnDragStart({P}.groups[1].slots[1])")
    r.expect("PLACED[#PLACED][1] == 'pickup' and CURSOR ~= nil", "dragged off the bar")
    r.do(f"CURSOR = {{ 'spell', 1, 'spell', 1752 }}; N0 = #PLACED; inCombat = true; "
         f"{P}.groups[1].slots[1].scripts.OnReceiveDrag({P}.groups[1].slots[1]); inCombat = false")
    r.expect("#PLACED == N0", "nothing placed in combat")
    # Locked bars (the game's default): a drag needs Shift, as on the game's bars; our setting lifts it.
    r.do(f"CVARS.lockActionBars = '1'; CURSOR = nil; N0 = #PLACED; {P}.groups[1].slots[1].scripts.OnDragStart({P}.groups[1].slots[1])")
    r.expect(f"#PLACED == N0 and NightbladeDB.diag.gp.drag[#NightbladeDB.diag.gp.drag].why:find('locked') ~= nil",
             "locked bars: nothing picked up, journaled")
    r.do(f"MODIFIED.PICKUPACTION = true; {P}.groups[1].slots[1].scripts.OnDragStart({P}.groups[1].slots[1]); MODIFIED.PICKUPACTION = nil")
    r.expect("#PLACED == N0 + 1 and PLACED[#PLACED][1] == 'pickup'", "locked bars: Shift-drag picks up")
    r.do(f"CURSOR = nil; RH.db.gp.freeDrag = true; {P}.groups[1].slots[1].scripts.OnDragStart({P}.groups[1].slots[1])")
    r.expect("#PLACED == N0 + 2 and RH.modules.Options.ctl.gpFreeDrag ~= nil or #PLACED == N0 + 2", "free drag setting: no Shift needed")
    r.do("RH.db.gp.freeDrag = false; CVARS.lockActionBars = nil; CURSOR = nil")
    r.do("BackhandPanel1.focusBackground:SetAlpha(0.375)")
    r.expect("BackhandPanel1.focusBackground.alpha == 0", "Backhand re-fading its highlight: kept hidden")
    r.do("BackhandButton1_2.pushed = true; Advance(0.05)")
    r.expect(f"{P}.groups[1].pads[2].pressed and {P}.groups[1].pads[2].glow.alpha == 0.35", "paddle press shown (Backhand's pushed flag)")
    r.do("BackhandButton1_2.pushed = false; Advance(0.05)")
    r.expect(f"not {P}.groups[1].pads[2].pressed", "paddle release")
    r.do("BackhandButton1_3:SetAttribute('action', 205); Advance(0.3)")
    r.expect(f"{P}.groups[1].pads[3].icon.texture == 7205", "attribute change picked up by the poll")
    # Sections off, paddles alone: on Backhand's panel places.
    r.do("Slash(''); RH.modules.Options.ctl.gpSections.scripts.OnClick(); Advance(0.3)")
    r.expect(f"{P}.mode == 'paddles' and not NightbladePadBar.shown and NightbladePadPaddles1.shown and " + all_anchors(1), "paddles alone")
    r.expect("NightbladePadPaddles1.points[1][1] == 'CENTER' and NightbladePadPaddles1.points[1][4] == 445 "
             "and NightbladePadPaddles1.points[1][5] == 100", "row of four centred on Backhand's first panel")
    r.expect(f"{P}.padGroups[1].pads[1].icon.texture == 7201 and {P}.padGroups[1].pads[4].points[1][4] == 102", "paddle-only row")
    r.do("BackhandSecureDriver:SetAttribute('activePanel', 2); Advance(0.3)")
    r.expect(f"{P}.panel == 2 and #NightbladeDB.diag.gp.panel >= 1", "Backhand's active panel followed and journaled")
    # In game the attribute stays at 1: Backhand's own panel.isActive wins.
    r.do("for i = 1, 4 do _G['BackhandPanel' .. i].isActive = (i == 3) end; Advance(0.05)")
    r.expect(f"{P}.panel == 3 and NightbladeDB.diag.gp.panel[#NightbladeDB.diag.gp.panel].how == 'isActive'",
             "panel.isActive beats the stuck attribute, within a frame")
    r.do("for i = 1, 4 do _G['BackhandPanel' .. i].isActive = nil end")
    r.do("RH.modules.Options.ctl.gpPaddles.scripts.OnClick(); Advance(0.1)")
    r.expect(f"{P}.mode == 'off' and not NightbladePadPaddles1.shown and " + visuals(1)
             + " and BackhandPanel1.focusBackground.alpha == 0.375 and BackhandPanel2.modifierIcon.alpha == 1",
             "paddles off: Backhand's art back (its last wanted alpha)")
    r.check()

    # TriggerBar loaded: the sections refuse, the paddles work alone.
    r = Run("manette : TriggerBar", gamepad=True, backhand=True, triggerBar=True)
    r.do("NightbladeDB = { gp = { sections = true, paddles = true } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"{P}.mode == 'paddles' and {P}.why.sections == 'TriggerBar loaded' and " + all_anchors(1), "refused, anchors untouched")
    r.expect("NightbladeDB.diag.gp.refusals[1].why == 'TriggerBar loaded'", "refusal journaled")
    r.do("Slash('')")
    r.expect("RH.modules.Options.gpStatus.text:find('TriggerBar est actif : désactive%-le pour utiliser notre barre des gâchettes') ~= nil",
             "status line says why")
    r.check()

    # TriggerBar loaded after ours was on: everything given back.
    r = Run("manette : TriggerBar chargé ensuite", gamepad=True, backhand=True)
    r.do("NightbladeDB = { gp = { sections = true } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(all_anchors(0), "running")
    r.do('C_AddOns.LoadAddOn("TriggerBar"); Fire("ADDON_LOADED", "TriggerBar"); Advance(0.1)')
    r.expect(f"{P}.mode == 'off' and not NightbladePadBar.shown and " + all_anchors(1), "TriggerBar found: alphas restored")
    r.check()

    # No gamepad frames, no Backhand: refusals, nothing drawn, no error.
    r = Run("manette : rien trouvé")
    r.do("NightbladeDB = { gp = { sections = true, paddles = true, style = 'bizarre', inactive = 7 } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"{P}.mode == 'off' and {P}.why.sections == 'Blizzard gamepad frames missing' and {P}.why.paddles == 'Backhand not found' "
             "and RH.db.gp.style == 'filet' and RH.db.gp.inactive == 1", "refusals, settings sanitised")
    r.do("Slash('')")
    r.expect("RH.modules.Options.gpStatus.text:find('introuvable') ~= nil", "status line")
    r.check()


BH_DB = """{ version = 8, paddleKeys = { P1 = 'F13', P2 = 'F14', P3 = 'F15', P4 = 'F16' },
    paddleBehaviors = { P1 = 'action', P2 = 'action', P3 = 'action', P4 = 'next' }, hudScale = 1.1, gamepadOnly = true,
    panelPositions = {}, nativeSlots = {}, fallbackActions = { {}, {}, {}, {} } }"""
BH_CHAR = """{ nativeSlots = { 401, 402, 403, 404, 405, 406, 407, 408, 409, 410, 411, 412, 413, 414, 415, 416 },
    fallbackActions = { {}, {}, {}, {} } }"""
BH_GLOBALS = ["BackhandSecureDriver", "BackhandStanceDriver", "BackhandPageStep", "BackhandPageNavHeader",
              "BackhandPagePrevious", "BackhandPageNext", "BackhandPanel1", "BackhandButton1_1", "BackhandButton4_4",
              "SLASH_BACKHAND1", "SlashCmdList.BACKHAND", "BackhandDB", "BackhandCharDB", "RH.BackhandNS"]
DUMP = """
function Dump(t, seen)
    if type(t) ~= 'table' then return tostring(t) end
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = tostring(k) .. '=' .. Dump(t[k]) end
    return '{' .. table.concat(out, ',') .. '}'
end
"""


def backhand_embed_runs():
    """0.11.0: Backhand embedded in Nightblade (Backhand/_Guard.lua), its import and its guard."""
    nothing = lambda names: " and ".join(f"{n} == nil" for n in names)

    # 1. Standalone Backhand enabled and loaded: the embedded copy is inert,
    #    Nightblade only takes read-only snapshots at login and logout.
    r = Run("backhand : addon séparé actif", gamepad=True, backhand=True, bhEnable=2, settingsApi=True)
    r.lua.globals().RH = r.ns
    r.do(DUMP + f"BackhandDB = {BH_DB}; BackhandCharDB = {BH_CHAR}; BEFORE = Dump(BackhandDB) .. Dump(BackhandCharDB)")
    r.expect("RH.BH.mode == 'standalone' and RH.BackhandLoader == nil and #RH.BH.files == 0", "inert from the first line")
    r.do(LOGIN)
    r.expect(nothing(["BackhandStanceDriver", "BackhandPageStep", "BackhandRouter1", "SLASH_BACKHAND1",
                      "SlashCmdList.BACKHAND", "RH.BackhandNS", "Nightblade_BackhandDB", "Nightblade_BackhandCharDB"])
             + " and next(OVERRIDE_BINDINGS) == nil and SETTINGS_ALL.Backhand == nil and SETTINGS_ALL.Nightblade ~= nil", "no Backhand frame, global, binding or settings page from us")
    r.expect("NightbladeDB.backhandImport.db.paddleKeys.P1 == 'F13' and NightbladeDB.backhandImport.db ~= BackhandDB "
             "and NightbladeDB.backhandImport.version == '0.9.1-test' and type(NightbladeDB.backhandImport.at) == 'number'",
             "account snapshot at login (deep copy)")
    r.expect("NightbladeCharDB.backhandImport.char.nativeSlots[16] == 416 and NightbladeCharDB.backhandImport.char ~= BackhandCharDB",
             "character snapshot at login")
    r.expect("NightbladeDB.diag.bh[1].what == 'decision' and NightbladeDB.diag.bh[1].mode == 'standalone' "
             "and NightbladeDB.diag.bh[2].what == 'snapshot' and NightbladeDB.diag.bh[2].dbKeys == 8 "
             "and NightbladeDB.diag.bh[2].paddleKeys == nil", "journal: decision and key counts, not the content")
    r.expect("Dump(BackhandDB) .. Dump(BackhandCharDB) == BEFORE", "Backhand's tables not written")
    # Backhand changes a setting during the session: the logout snapshot follows.
    r.do("BackhandDB.hudScale = 1.3; BEFORE = Dump(BackhandDB) .. Dump(BackhandCharDB); Advance(60); Fire('PLAYER_LOGOUT')")
    r.expect("NightbladeDB.backhandImport.db.hudScale == 1.3 and NightbladeDB.diag.bh[3].reason == 'logout'", "snapshot again at logout")
    r.expect("Dump(BackhandDB) .. Dump(BackhandCharDB) == BEFORE", "still not written at logout")
    r.expect("RH.BH.StatusText():find('Backhand %(addon séparé%) est actif : la copie intégrée est en veille%. Réglages importés le') ~= nil",
             "status: standalone")
    r.do("Slash(''); Advance(0.1)")
    r.expect("RH.modules.Options.bhStatus.text:find('en veille') ~= nil and RH.modules.Options.ctl.gpEmbed ~= nil", "options: check box and status")
    r.check()

    # 1b. Seen in game (0.11.0): Backhand unticked, yet its enable state still
    # answers 2. What counts is that it is not loaded: the embedded copy runs.
    r = Run("backhand : état d'activation faux, non chargé", gamepad=True, bhEnable=2, settingsApi=True)
    r.lua.globals().RH = r.ns
    r.do(LOGIN)
    r.expect("RH.BH.mode == 'embedded' and RH.BH.error == nil and BackhandSecureDriver ~= nil "
             "and NightbladeDB.diag.bh[1].why:find('not loaded') ~= nil", "embedded copy runs despite the enable state")
    r.check()

    # 2. Standalone disabled, import present: seeded, frames as Backhand makes them.
    r = Run("backhand : intégré, import", gamepad=True, bhEnable=0, settingsApi=True)
    r.lua.globals().RH = r.ns
    r.expect("RH.BH.mode == 'pending' and #RH.BH.files == 15 and BackhandSecureDriver == nil", "file load: bodies kept, nothing run")
    r.do(f"""NightbladeDB = {{ gp = {{ paddles = true }}, backhandImport = {{ db = {BH_DB}, at = 1765000000, version = '0.9.1-test' }} }}
NightbladeCharDB = {{ backhandImport = {{ char = {BH_CHAR}, at = 1765000000 }} }}
for i = 1, 16 do ACTIONS[400 + i] = {{ tex = 9400 + i }} end
""" + LOGIN)
    r.expect("RH.BH.mode == 'embedded' and RH.BH.error == nil", "embedded copy running")
    r.expect(" and ".join(f"{n} ~= nil" for n in BH_GLOBALS), "Backhand's frames and globals under their own names")
    r.expect("BackhandDB == Nightblade_BackhandDB and BackhandCharDB == Nightblade_BackhandCharDB "
             "and Nightblade_BackhandDB ~= NightbladeDB.backhandImport.db and Nightblade_BackhandDB.paddleKeys.P1 == 'F13' "
             "and Nightblade_BackhandDB.hudScale == 1.1", "seeded from the import (deep copy), aliased")
    r.expect("Nightblade_BackhandCharDB.nativeSlots[1] == 401 and RH.BackhandNS.nativeStorageEnabled == true "
             "and RH.BackhandNS.nativeStorageStatus == 'using previously reserved C_GamepadUI slots'", "imported slots reused")
    r.expect("BackhandButton1_1:GetAttribute('type') == 'action' and BackhandButton1_1:GetAttribute('action') == 401 "
             "and BackhandButton2_3:GetAttribute('action') == 407", "a paddle button holds the imported slot")
    r.expect("BackhandButton1_1.protected and BackhandSecureDriver.template == 'SecureHandlerStateTemplate'", "secure templates")
    r.expect("OVERRIDE_BINDINGS.F13 ~= nil and OVERRIDE_BINDINGS.F13.button:find('^Backhand') ~= nil "
             "and OVERRIDE_BINDINGS.PADPADDLE1 == nil", "paddle keys bound from the imported mapping")
    r.expect("BackhandButton1_1.visual.slotArt.texture == 'Interface\\\\AddOns\\\\Nightblade\\\\Backhand\\\\Media\\\\SlotBase'",
             "media from Nightblade's folder")
    r.expect("SETTINGS_ALL.Backhand ~= nil", "Backhand's own settings page registered (Blizzard Settings panel)")
    r.expect("RH.BackhandNS ~= RH and RH.PANELS == nil and RH.addon == nil and RH.BackhandNS.PANELS ~= nil", "private namespace")
    r.expect("NightbladeDB.diag.bh[1].mode == 'embedded' and NightbladeDB.diag.bh[2].what == 'seed' "
             "and NightbladeDB.diag.bh[2].db == 1765000000 and NightbladeDB.diag.bh[2].char == 1765000000", "journal: seed")
    r.expect("RH.modules.Pad.mode == 'paddles' and RH.modules.Pad.haveBackhand and BackhandButton1_1.visual.alpha == 0 "
             "and RH.modules.Pad.padGroups[1].pads[1].icon.texture == 9401", "our mirror finds the embedded buttons")
    r.expect("NightbladeDB.diag.gp.login.addons.BackhandEmbedded == true and NightbladeDB.diag.gp.login.addons.Backhand == false",
             "login record knows the embedded copy")
    r.expect("RH.BH.StatusText():find('^Backhand intégré actif %(réglages importés le') ~= nil", "status: embedded, imported")
    r.do("SlashCmdList.BACKHAND('keys')")
    r.expect("table.concat(CHAT, ' '):find('P1: Keyboard F13') ~= nil", "/backhand works")
    r.do("Fire('PLAYER_LOGOUT')")
    r.expect("Nightblade_BackhandDB == BackhandDB and NightbladeDB.diag.bh[3] == nil", "logout: stored copy kept, no snapshot")
    r.check()

    # 2b. Next session: the stored copy is not empty, the import is not applied again.
    r = Run("backhand : intégré, session suivante", gamepad=True, bhEnable=0)
    r.lua.globals().RH = r.ns
    r.do(f"""NightbladeDB = {{ backhandImport = {{ db = {BH_DB}, at = 1765000000 }} }}
NightbladeCharDB = {{ backhandImport = {{ char = {BH_CHAR}, at = 1765000000 }} }}
Nightblade_BackhandDB = {BH_DB}; Nightblade_BackhandDB.paddleKeys.P1 = 'F20'
Nightblade_BackhandCharDB = {BH_CHAR}
""" + LOGIN)
    r.expect("RH.BH.mode == 'embedded' and BackhandDB.paddleKeys.P1 == 'F20' and OVERRIDE_BINDINGS.F20 ~= nil "
             "and RH.BH.seeded.db == nil", "stored copy wins, no reseed")
    r.check()

    # 3. Standalone disabled, no import: Backhand's defaults; any class.
    r = Run("backhand : intégré, sans import", gamepad=True, bhEnable=0)
    r.lua.globals().RH = r.ns
    r.do("STATE.class = 'WARRIOR'" + LOGIN)
    r.expect("RH.isRogue ~= true and RH.BH.mode == 'embedded'", "runs for every class")
    r.expect("Nightblade_BackhandDB.paddleKeys.P1 == 'PADPADDLE1' and Nightblade_BackhandDB.version == 8 "
             "and #Nightblade_BackhandCharDB.nativeSlots == 16 and Nightblade_BackhandCharDB.nativeSlots[16] == 436",
             "defaults, slots reserved by Backhand itself")
    r.expect("NightbladeDB.diag.bh[2].what == 'seed' and NightbladeDB.diag.bh[2].db == false", "journal: nothing to seed")
    r.expect("RH.BH.StatusText():find('réglages par défaut : aucun import trouvé') ~= nil "
             "and RH.BH.StatusText():find('réactive Backhand') ~= nil", "status: defaults, how to import")
    r.check()

    # 4. Setting off: inert even with the standalone addon disabled.
    r = Run("backhand : intégré désactivé", gamepad=True, bhEnable=0)
    r.lua.globals().RH = r.ns
    r.do("NightbladeDB = { gp = { embedBackhand = false, paddles = true } }" + LOGIN)
    r.expect("RH.BH.mode == 'off' and RH.BackhandLoader == nil and #RH.BH.files == 0", "off")
    r.expect(nothing(BH_GLOBALS + ["Nightblade_BackhandDB"]) + " and next(OVERRIDE_BINDINGS) == nil", "nothing created")
    r.expect("RH.BH.StatusText():find('^Backhand intégré désactivé%.') ~= nil and RH.modules.Pad.why.paddles == 'Backhand not found'",
             "status and mirror")
    r.do("Slash(''); RH.modules.Options.ctl.gpEmbed.scripts.OnClick()")
    r.expect("RH.db.gp.embedBackhand == true and RH.modules.Options.status.text:find('/reload') ~= nil", "check box: saved, asks for /reload")
    r.check()

    # 5. 1.2.0, setting "auto" (the default): only with a gamepad connected.
    r = Run("backhand : auto, sans manette", bhEnable=0)
    r.lua.globals().RH = r.ns
    r.do("C_GamePad = { GetActiveDeviceID = function() return nil end, GetAllDeviceIDs = function() return {} end }" + LOGIN)
    r.expect("RH.BH.mode == 'off' and RH.BH.auto == true and BackhandSecureDriver == nil and RH.db.gp.embedBackhand == 'auto'",
             "no gamepad: the embedded copy stays off, the setting stays auto")
    r.expect("NightbladeDB.diag.bh[1].why == 'auto: no gamepad connected' and NightbladeDB.diag.bh[1].gamepad == 'false (no device)'", "journal says why")
    r.expect("RH.BH.StatusText():find('aucune manette') ~= nil", "status line")
    r.do("Slash('')")
    r.expect("not RH.modules.Options.ctl.gpEmbed.checked", "check box unticked")
    r.do("CHAT = {}; Fire('GAME_PAD_CONNECTED'); Fire('GAME_PAD_CONNECTED')")
    r.expect("#CHAT == 1 and CHAT[1]:find('/reload') ~= nil", "a gamepad shows up: one line, /reload")
    r.do("RH.modules.Options.ctl.gpEmbed.scripts.OnClick()")
    r.expect("RH.db.gp.embedBackhand == true", "ticking the box: always")
    r.check()
    r = Run("backhand : auto, manette connectée", gamepad=True, bhEnable=0)
    r.lua.globals().RH = r.ns
    r.do("C_GamePad = { GetActiveDeviceID = function() return nil end, GetAllDeviceIDs = function() return { 1 } end }" + LOGIN)
    r.expect("RH.BH.mode == 'embedded' and BackhandSecureDriver ~= nil and NightbladeDB.diag.bh[1].gamepad == 'true (1 device(s))'", "a gamepad: embedded copy runs")
    r.check()
    r = Run("backhand : toujours, sans manette", gamepad=True, bhEnable=0)
    r.lua.globals().RH = r.ns
    r.do("NightbladeDB = { gp = { embedBackhand = true } }; C_GamePad = { GetAllDeviceIDs = function() return {} end }" + LOGIN)
    r.expect("RH.BH.mode == 'embedded' and RH.db.gp.embedBackhand == true", "saved true (before 1.2.0): runs without asking about the gamepad")
    r.check()


def float_runs():
    """1.1.0: floating damage over the target, with the spell worked out from our casts, bleeds, school."""
    FT = "RH.modules.FloatText"
    last = f"{FT}.live[#{FT}.live]"
    r = Run("floating damage", lang="en")
    r.do(LOGIN + 'STATE.target = true; Fire("PLAYER_TARGET_CHANGED"); inCombat = true; Fire("PLAYER_REGEN_DISABLED")')
    r.lua.globals().RH = r.ns
    r.expect(f"#{FT}.pool == {FT}.MAX and #{FT}.live == 0", "a pool of entries, none in flight")
    r.expect(f"{FT}.pool[1].num.noFont == nil and {FT}.pool[1].lbl.noFont == nil", "1.1.1: every text has its font before any text")
    r.do("E0 = #ERRORS; RH.ReportError('x boom'); RH.ReportError('x boom'); RH.ReportError('y boom'); SHOWN_ERRORS = #ERRORS - E0; ERRORS = {}")
    r.expect("SHOWN_ERRORS == 2 and NightbladeDB.errors[#NightbladeDB.errors].text == 'y boom'", "1.1.1: one error window per distinct error")
    # A strike, then its hit: the strike's icon, gold and big when critical, the amount written though secret.
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1752); Advance(0.2); Fire("UNIT_COMBAT", "target", "WOUND", "CRITICAL", MakeSecret(806), 1)')
    r.expect(f"#{FT}.live == 1 and {last}.kind == 'crit' and {last}.tex == RH.SpellTexture(1752) and {last}.num.text == '<secret>'"
             f" and {last}.icon.shown ~= false and {FT}.driver.shown", "strike + critical hit: icon, gold, amount")
    # The next swing is white: the strike was used once.
    r.do('Advance(0.1); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(138), 1)')
    r.expect(f"{last}.kind == 'white' and {last}.tex == nil", "a strike counts for one hit only")
    # The hit came before the cast event: the cast still claims it.
    r.do('Advance(1); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(500), 1); Advance(0.1); Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 16511)')
    r.expect(f"{last}.kind == 'hit' and {last}.tex == RH.SpellTexture(16511)", "cast event just after its hit")
    # A Nature hit alone is a poison; an avoid after a strike is written out.
    r.do('Advance(1); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(96), 8)')
    r.expect(f"{last}.kind == 'poison' and {last}.tex == {FT}.POISON_ICON", "Nature: poison")
    r.do('Advance(1); Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1752); Fire("UNIT_COMBAT", "target", "DODGE", "", nil, 1)')
    r.expect(f"{last}.kind == 'avoid' and {last}.num.text == 'Dodge' and {last}.tex == RH.SpellTexture(1752)", "avoid with its strike")
    # A Physical hit on one of our bleeds' ticks.
    r.do(f"""Advance(1); local M = RH.modules.Kill.Model; M.dots[RH.modules.Kill.TargetId()] = {{ rupture = M.NewDot("rupture", 1943, 600, 10, 3, GetTime() - 4.05) }}; Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(164), 1)""")
    r.expect(f"{last}.kind == 'tick' and {last}.tex == RH.SpellTexture(1943)", "bleed tick on its schedule")
    # 1.8.3, from the fights recorded hit by hit: one hit per scheduled tick, within 0.1 s of its time.
    r.do('Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(90), 1)')
    r.expect(f"{last}.kind == 'white' and {last}.tex == nil and {FT}.TICK_WINDOW == 0.1", "a second hit at the same tick: a swing, not another tick")
    r.do('Advance(1.6); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(90), 1)')
    r.expect(f"{last}.kind == 'white'", "a hit 0.3 s before the next tick (a tick until 1.8.2): a swing")
    r.do('Advance(0.3); Fire("UNIT_COMBAT", "target", "WOUND", "CRITICAL", MakeSecret(300), 1)')
    r.expect(f"{last}.kind == 'crit' and {last}.tex == RH.SpellTexture(1943)", "the next tick, 0.05 s early and critical: Rupture's")
    r.do('Advance(0.04); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(90), 1)')
    r.expect(f"{last}.kind == 'white' and {last}.tex == nil", "and the hit right after it is not a tick")
    r.do(f"""local M = RH.modules.Kill.Model; M.dots[RH.modules.Kill.TargetId()].rupture = M.NewDot("rupture", 1943, 600, 10, 3, GetTime() - 4); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(164), 1)""")
    r.expect(f"{last}.kind == 'tick'", "Rupture cast again: its ticks are counted anew")
    r.do('RH.modules.Kill.Model.dots = {}')
    # 1.9.1: a hit the target absorbed or blocked is drawn behind a gate that opens from 1: nothing for a hit of 0.
    r.do('Advance(1); Fire("UNIT_COMBAT", "target", "WOUND", "ABSORB", MakeSecret(0), 1)')
    r.expect(f"{last}.kind == 'white' and {last}.gate ~= nil and not GateShows({last}.gate)", "an absorbed hit of 0: not drawn")
    r.do('Advance(1); Fire("UNIT_COMBAT", "target", "WOUND", "BLOCK_REDUCED", MakeSecret(31), 1)')
    r.expect(f"{last}.gate ~= nil and GateShows({last}.gate) and {last}.num.text == '<secret>'", "a hit partly blocked: its number")
    r.do('Advance(1); Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1752); Fire("UNIT_COMBAT", "target", "WOUND", "ABSORB", MakeSecret(0), 1)')
    r.expect(f"{last}.kind == 'hit' and {last}.tex == RH.SpellTexture(1752) and not GateShows({last}.gate)", "a strike wholly absorbed: no 0 either")
    r.do('Advance(1); Fire("UNIT_COMBAT", "target", "WOUND", "GLANCING", MakeSecret(60), 1)')
    r.expect(f"{last}.gate == nil", "glancing and critical hits are drawn as before")
    # 1.9.1, journal: what was drawn for the hits outside a fight, or right after a cast that is no strike (a shot).
    r.do('NightbladeDB.diag.floatLog = nil; Advance(1); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(60), 1)')
    r.expect("NightbladeDB.diag.floatLog == nil", "in a fight, with no such cast: nothing noted")
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 11290); Advance(0.5); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(60), 1)')
    r.expect("NightbladeDB.diag.floatLog == nil", "1.9.4 after a Garrote (a spell the addon knows): nothing noted either")
    r.do('Advance(5)')
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 2764); Advance(0.8); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(60), 1)')
    r.expect("#NightbladeDB.diag.floatLog == 1 and NightbladeDB.diag.floatLog[1].cast == 2764 and NightbladeDB.diag.floatLog[1].drawn == 'hit' "
             "and NightbladeDB.diag.floatLog[1].action == 'WOUND' and NightbladeDB.diag.floatLog[1].school == 1", "after a throw: the hit and what was drawn (1.9.5: the throw itself)")
    r.do('Advance(5); inCombat = false; Fire("UNIT_COMBAT", "target", MakeSecret("WOUND"), "", MakeSecret(60), 1)')
    r.expect("#NightbladeDB.diag.floatLog == 2 and NightbladeDB.diag.floatLog[2].drawn == 'nothing' and NightbladeDB.diag.floatLog[2].action == 'secret' "
             "and NightbladeDB.diag.floatLog[2].cast == nil", "outside a fight: noted too, a hidden action said so")
    r.do('inCombat = true')
    # 1.9.5, from the journal: a shot of the crossbow was drawn as anybody's hit. The first Physical hit after it is the shot.
    r.do('Advance(3); Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 7919); Advance(0.3); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(80), 8)')
    r.expect(f"{last}.tex ~= RH.SpellTexture(7919)", "a Nature hit after the shot: not the bolt")
    r.do('Advance(0.3); Fire("UNIT_COMBAT", "target", "WOUND", "CRITICAL", MakeSecret(250), 1)')
    r.expect(f"{last}.kind == 'crit' and {last}.tex == RH.SpellTexture(7919)", "the first Physical hit within 1.2 s: the shot, with its icon")
    r.do('Advance(0.2); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(60), 1)')
    r.expect(f"{last}.tex == nil", "the next hit is a plain one again")
    r.do('Advance(3); Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 7919); Advance(1.5); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(60), 1)')
    r.expect(f"{last}.tex == nil", "a hit 1.5 s after the shot: too late to be it")
    # Everything fades out and the driver stops.
    r.do("Advance(2.5)")
    r.expect(f"#{FT}.live == 0 and not {FT}.driver.shown and #{FT}.pool == {FT}.MAX", "entries fade out and return to the pool")
    # In a group: unattributed hits grey, unattributed avoids hidden, Nature not taken for a poison.
    r.do('STATE.inGroup = true; Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(522), 1); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(80), 8)')
    r.expect(f"#{FT}.live == 2 and {FT}.live[1].kind == 'other' and {FT}.live[2].kind == 'other' and {FT}.live[1].tex == nil", "group: others' hits grey")
    r.do('Fire("UNIT_COMBAT", "target", "PARRY", "", nil, 1)')
    r.expect(f"#{FT}.live == 2", "group: an avoid that may not be ours is not shown")
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1752); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(400), 1)')
    r.expect(f"{last}.kind == 'hit'", "group: our strike still has its icon")
    r.do(f'STATE.inGroup = false; Advance(3)')
    # Settings: column path, icon and name, off.
    r.do('NightbladeDB.floatPath = "column"; NightbladeDB.floatLabel = "name"; Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1752); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(400), 1)')
    r.expect(f"{last}.x == 60 and {last}.vx == 0 and {last}.lbl.shown ~= false and {last}.lbl.text == RH.SpellName(1752)",
             "column on the right, with the spell's name")
    r.expect(f"{last}.y == 22 + 6 + 13 and {last}.points[1][5] == 41 and {FT}.ColumnBase('burst') == 22 + 6 + 27",
             "1.4.3: the column starts above the target's name row (the text is centred: half its height added)")
    r.do('NightbladeDB.floatPath = "fan"; NightbladeDB.floatLabel = "icon"; Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1752); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(400), 1)')
    r.expect(f"{last}.vx ~= 0 and {last}.lbl.shown == false", "fan, icon only")
    r.do(f'Advance(3); NightbladeDB.floatDamage = false; Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(400), 1)')
    r.expect(f"#{FT}.live == 0", "off: nothing shown")
    r.do('NightbladeDB.floatDamage = true')
    # Over the nameplate when the target has one.
    r.do('PLATE = CreateFrame("Frame"); C_NamePlate.GetNamePlateForUnit = function(u) if u == "target" then return PLATE end end')
    r.do('Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(400), 1)')
    r.expect(f"{last}.anchor == PLATE and {last}.points[1][2] == PLATE", "anchored over the target's nameplate")
    r.do('NightbladeDB.floatPath = "column"; Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(400), 1)')
    r.expect(f"{last}.anchor == RH.modules.Console.foe.hp and {last}.x == 60", "1.1.5: column: over our target bar even with a nameplate")
    r.expect("NightbladeDB.diag.floatAnchors.plate >= 1 and NightbladeDB.diag.floatAnchors.bar >= 1", "1.1.5: anchors journaled")
    # 1.1.6: column lines stack (each new one pushes the others up by its height); fan uses lanes.
    r.do('Advance(3); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(1), 1); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(2), 1); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(3), 1); Advance(0.5)')
    r.expect(f"#{FT}.live == 3 and {FT}.live[1].y - {FT}.live[2].y >= 20 and {FT}.live[2].y - {FT}.live[3].y >= 20",
             "1.1.6: column: three quick hits one above the other")
    r.do('NightbladeDB.floatPath = "fan"; Advance(3)')
    r.do('for i = 1, 6 do Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(i), 1) end')
    r.do(f"local a, b, c = math.abs({FT}.live[1].x), math.abs({FT}.live[3].x), math.abs({FT}.live[5].x); LANES_OK = math.abs(a - b) >= 20 and math.abs(b - c) >= 20 and math.abs(a - c) >= 20")
    r.expect(f"#{FT}.live == 6 and LANES_OK and ({FT}.live[1].x > 0) ~= ({FT}.live[2].x > 0)", "1.1.6: fan: sides alternate, three lanes per side")
    # The game's numbers: a game setting, changed on our check box only, out of combat.
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED")')
    r.expect(f"{FT}.GameNumbersShown() == nil", "no such setting on this client: nothing to change")
    r.do('CVARS.floatingCombatTextCombatDamage_v2 = "1"; CVARS.floatingCombatTextCombatLogPeriodicSpells_v2 = "1"')
    r.expect(f"{FT}.GameNumbersShown() == true and {FT}.SetGameNumbers(false) == true and CVARS.floatingCombatTextCombatDamage_v2 == '0'"
             f" and CVARS.floatingCombatTextCombatLogPeriodicSpells_v2 == '0' and {FT}.GameNumbersShown() == false",
             "the game's numbers turned off on request")
    r.do('CVAR_LOCKED = { floatingCombatTextCombatDamage_v2 = true }')
    r.expect(f"{FT}.SetGameNumbers(true) == false", "a refused setting is reported")
    r.do('CVAR_LOCKED = nil')
    # 1.1.4: while ours are shown, the game's are off by default; back when ours are turned off.
    r.do('CVARS.floatingCombatTextCombatDamage_v2 = "1"; CVARS.floatingCombatTextCombatLogPeriodicSpells_v2 = "1"; RH.Apply.gameNumbers()')
    r.expect("CVARS.floatingCombatTextCombatDamage_v2 == '0' and CVARS.floatingCombatTextCombatLogPeriodicSpells_v2 == '0' and NightbladeDB.gameNumbersHidden == true",
             "1.1.4: ours shown: the game's numbers off")
    r.do('NightbladeDB.floatDamage = false; RH.Apply.gameNumbers()')
    r.expect("CVARS.floatingCombatTextCombatDamage_v2 == '1' and NightbladeDB.gameNumbersHidden == nil", "1.1.4: ours off: the game's back")
    r.do('NightbladeDB.floatDamage = true; NightbladeDB.hideGameNumbers = false; RH.Apply.gameNumbers()')
    r.expect("CVARS.floatingCombatTextCombatDamage_v2 == '1'", "1.1.4: setting unticked: the game's numbers stay")
    r.do('NightbladeDB.hideGameNumbers = true; inCombat = true; Fire("PLAYER_REGEN_DISABLED"); RH.Apply.gameNumbers()')
    r.expect("CVARS.floatingCombatTextCombatDamage_v2 == '1'", "1.1.4: never changed in combat")
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED"); Advance(0.2)')
    r.expect("CVARS.floatingCombatTextCombatDamage_v2 == '0'", "1.1.4: done when combat ends")
    # 1.1.4: size setting: texts, icons and motion grow together.
    r.do('Advance(1); NightbladeDB.floatScale = 2; Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1752); Fire("UNIT_COMBAT", "target", "WOUND", "", MakeSecret(400), 1)')
    r.expect(f"{last}.icon.width == 44 and {last}.vy >= 116", "1.1.4: size x2: icon and motion scaled")
    r.do('NightbladeDB.floatScale = 9')
    r.expect(f"{FT}.Scale() == 2.5", "1.1.4: size capped")
    r.do('NightbladeDB.floatScale = 1; Advance(3)')
    # Preview.
    r.do(f'Advance(3); RH.slashCommands.test(""); Advance(0.3)')
    r.expect(f"#{FT}.live >= 1", "/nb test previews the floating damage")
    r.do("Advance(9)")
    r.expect(f"#{FT}.live == 0", "preview over")


def mark_gauge_runs():
    """1.3.0: the Death Mark gauge under the target's debuffs (MarkGauge.lua)."""
    MG, M, K, FT = "RH.modules.MarkGauge", "RH.modules.Kill.Model", "RH.modules.Kill", "RH.modules.FloatText"
    ST, FR = "RH.modules.MarkGauge.state", "RH.modules.MarkGauge.frame"

    def run(name):
        r = Run(name, lang="en")
        r.do(DESCS + LOGIN)
        r.lua.globals().RH = r.ns
        r.do(FIGHT)
        return r

    def cast(r, sid, cp=None):
        if cp is not None:
            r.do(f"STATE.targetCP = {cp}; Advance(0.1)")
        r.do(f'Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", {sid})')

    r = run("death mark gauge")
    r.expect(f"{FR} ~= nil and not {FR}.shown and {ST}.phase == nil", "built, hidden without a mark")
    r.expect(f"{M}.MarkCharge(UnitGUID('target')) == nil and {M}.MarkCharge(nil) == nil", "accessor: nil without a mark")
    r.expect(f"{FR}.label.noFont == nil and {FR}.tier.text.noFont == nil and {FR}.num.noFont == nil and {FR}.least.noFont == nil and {FR}.lo.noFont == nil and {FR}.hi.noFont == nil"
             f" and {FR}.left.noFont == nil and {FR}.cap.noFont == nil", "every text has its font before any text")
    r.expect(f"{FR}.parent == RH.modules.Console.foe and {FR}.points[1][1] == 'BOTTOMLEFT' and {FR}.points[1][2] == RH.modules.Console.foe"
             f" and {FR}.points[1][3] == 'TOPLEFT' and {FR}.points[1][5] == 8 and {FR}.width == RH.db.width",
             "1.4.2: placed above the target's name (the trigger bar is under the block), as wide as the target bar, inside the block (its scale)")
    POPS = "RH.modules.Console.core.pops.points[1]"
    r.expect(f"{POPS}[1] == 'BOTTOM' and {POPS}[2] == RH.modules.Console.core", "no gauge: the pops above the centre")
    r.do(f"{M}.Store().hitAvg = {{ [11294] = {{ avg = 215, weight = 10 }} }}")
    cast(r, 11275)
    r.do("Advance(0.1)")
    cast(r, 1325758, cp=5)
    r.expect(f"{FR}.shown and {ST}.phase == 'live' and {ST}.cap == 1500 and {ST}.points == 5", "shown on our Death Mark: cap and points from the description")
    r.expect(f"{FR}.cap.text == 'cap 1500 at 5 points' and {FR}.label.text == 'DEATH MARK' and {FR}.tier.text.text == 'I' and {FR}.num.text == '250'",
             "captions, tier I with nothing stored yet; 1.13.0 the number is the floor of the range (337.5 less 15 %, down to the 50 below)")
    r.expect(f"{FR}.least.text == '\\226\\137\\165' and {FR}.lo.text == '250' and {FR}.hi.text == '400' and {ST}.lo == 250 and {ST}.hi == 400",
             "1.13.0: the number is announced with a >= sign, both bounds are written under the track")
    r.expect(f"{POPS}[1] == 'BOTTOMRIGHT' and {POPS}[2] == RH.modules.Console.core and {POPS}[3] == 'TOPLEFT' and {POPS}[4] == -8 and {POPS}[5] == 38",
             "gauge shown above the target: the pops move over the player's column")
    r.expect(f"{MG}.Above() == 80 and RH.modules.FloatText.ColumnBase('tick') == 22 + 80 + 6 + 9", "1.4.3: the numbers' column starts over the gauge while it is there")
    r.do("RH.modules.Console.PlacePops(true)")
    r.expect(f"{POPS}[1] == 'BOTTOMRIGHT' and {POPS}[2] == RH.modules.Console.core.intr and {POPS}[3] == 'BOTTOMLEFT' and {POPS}[4] == -14",
             "with the interrupt bubble: on its left, away from the gauge")
    r.do("RH.modules.Console.PlacePops(false)")
    r.expect(f"(function() local c = {M}.MarkCharge(UnitGUID('target')) return c.banked == 0 and math.abs(c.projected - 337.5) < 0.01"
             f" and c.cap == 1500 and c.points == 5 and c.duration == 6 and c.left > 5.5 and c.landed == false end)()",
             "accessor: nothing banked, 3 ticks x 112.5 x 2 x 50 % projected")
    r.do("Advance(0.3)")
    r.expect(f"{FR}.alpha == 1 and {FR}.clock.shown and {FR}.clock.width > 0.9 * RH.db.width * 5 / 6 and {FR}.left.text:find(' s$') ~= nil",
             "faded in; the clock drains over the 6 s")
    # The Rupture tick at 2 s, seen on the target: stored.
    r.do(f"Advance(1.3); {ST}.popAge = nil; {ST}.flashAge = nil; Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(110), 1); Advance(0.3)")
    r.expect(f"math.abs({ST}.banked - 112.5) < 0.01 and {FR}.num.text == '250'", "a bleed tick in the window: banked, the announced floor does not move")
    r.expect(f"{ST}.popAge == nil and {ST}.flashAge ~= nil and {ST}.scale == 1 and {FR}.edge.shown and {FR}.glow.shown",
             "a gain under the same floor: the edge flashes, 1.13.0 the number does not pop")
    r.do("Advance(0.4)")
    r.expect(f"{ST}.popAge == nil and {ST}.scale == 1 and {ST}.flashAge == nil and not {FR}.edge.shown", "pop and flash settle")
    # A Sinister Strike: its learned average x 50 % stored.
    r.do(f"{ST}.popAge = nil")
    cast(r, 11294)
    r.expect(f"math.abs({ST}.banked - (112.5 + 107.5)) < 0.01 and {ST}.popAge == 0 and {FR}.num.text == '350'", "a direct hit in the window: banked, the floor rises to 350 and pops at once")
    r.do("Advance(0.05)")
    r.expect(f"{ST}.scale > 1", "the number is drawn larger while it pops")
    r.do(f"GHOST_OK = true; for i = 1, 30 do Advance(0.05); if {ST}.shownGhost < {ST}.shownFill - 1e-9 or {ST}.projected < {ST}.banked then GHOST_OK = false end end")
    r.expect(f"GHOST_OK and {ST}.shownFill > 0 and {FR}.fill.shown and {FR}.ghost.shown and {FR}.ghost.width >= {FR}.fill.width",
             "the hatched ghost never falls below the fill")
    # Target change: hidden at once; back on the marked mob: shown again, no pop.
    r.do("STATE.targetGuid = 2; Fire('PLAYER_TARGET_CHANGED')")
    r.expect(f"not {FR}.shown and {ST}.phase == nil", "another target without a mark: hidden at once")
    r.do("Advance(0.3); STATE.targetGuid = nil; Fire('PLAYER_TARGET_CHANGED')")
    r.expect(f"{FR}.shown and {ST}.phase == 'live' and {ST}.banked >= 220 and {ST}.popAge == nil and {ST}.shownFill > 0", "back on the marked mob: its mark again, as it stands (no pop)")
    # Setting off / on, live.
    r.do("RH.db.markGauge = false; RH.Apply.markGauge(); Advance(0.3)")
    r.expect(f"not {FR}.shown and {ST}.phase == nil", "setting off: hidden, and stays so")
    r.expect(f"{POPS}[1] == 'BOTTOM' and {POPS}[2] == RH.modules.Console.core and {POPS}[4] == 0", "gauge hidden: the pops back above the centre")
    r.do("RH.db.markGauge = true; RH.Apply.markGauge()")
    r.expect(f"{FR}.shown and {ST}.phase == 'live'", "setting on: back")
    # Tiers: a huge hit fills to the cap.
    r.do(f"{M}.Store().hitAvg[11294].avg = 4000")
    cast(r, 11294)
    r.expect(f"{ST}.banked == 1500 and {FR}.tier.text.text == 'MAX' and {FR}.num.text == '1,250' and {FR}.hi.text == '1,500'",
             "capped: MAX, thousands separated, the high bound at the cap")
    r.expect(f"{MG}.TierOf(49.9, 100) == 'I' and {MG}.TierOf(50, 100) == 'II' and {MG}.TierOf(74.9, 100) == 'II'"
             f" and {MG}.TierOf(75, 100) == 'III' and {MG}.TierOf(99.9, 100) == 'III' and {MG}.TierOf(100, 100) == 'MAX'",
             "tiers at 50, 75 and 100 % of the cap")
    r.do("NightbladeDB.lang = 'fr'")
    r.expect(f"{MG}.Format(2400) == '2 400' and {MG}.Format(1234567) == '1 234 567' and {MG}.Format(999) == '999'", "French: thousands with a space")
    r.do("NightbladeDB.lang = 'en'")
    # The burst at the mark's end: the real number in its own style, the gauge flashes and fades.
    r.do(f"Advance(({M}.marks[UnitGUID('target')].expiresAt - GetTime()) + 0.02)")
    r.do("Fire('UNIT_COMBAT', 'target', 'WOUND', '', MakeSecret(1480), 1); Fire('UNIT_HEALTH', 'target')")
    r.expect(f"{ST}.phase == 'end' and {ST}.why == 'landed'", "burst seen: the end animation starts")
    r.expect(f"{FT}.live[#{FT}.live].kind == 'burst' and {FT}.live[#{FT}.live].life == {FT}.STYLE.burst[4]"
             f" and {FT}.STYLE.burst[1] > {FT}.STYLE.crit[1] + 10 and {FT}.STYLE.burst[4] > {FT}.STYLE.crit[4]",
             "FloatText: the burst in its own bigger, longer style")
    r.do("Advance(0.1)")
    r.expect(f"{FR}.shown and {FR}.burst.alpha > 0 and {FR}.alpha == 1", "end: flash")
    r.do("Advance(0.3)")
    r.expect(f"{FR}.shown and {FR}.alpha < 1 and {FR}.alpha > 0", "end: fading")
    r.do("Advance(0.3)")
    r.expect(f"not {FR}.shown and {ST}.phase == nil", "end: hidden")
    r.expect("""(function() for _, e in ipairs(NightbladeDB.diag.kill) do if e.ev == 'dm gauge' and e.why == 'landed' and e.cap == 1500 and e.banked == 1500 then return true end end end)()""",
             "journal: one line per mark")
    r.do("Advance(1)")
    r.expect(f"not {FR}.shown", "the landed mark is not shown again")
    # A mark that runs out with no burst seen: ends too.
    cast(r, 1325758, cp=5)
    r.expect(f"{FR}.shown and {ST}.phase == 'live' and {ST}.banked == 0", "a fresh mark: from zero")
    r.do("Advance(6.45)")
    r.expect(f"{ST}.phase == 'end' and {ST}.why == 'expired'", "run out past its grace: the end animation")
    r.do("Advance(0.7)")
    r.expect(f"not {FR}.shown", "then hidden")

    # /nb test: a scripted mark through the tiers, then the burst; combat cancels it.
    r.do("inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1.5); STATE.target = false; Fire('PLAYER_TARGET_CHANGED'); Slash('test')")
    r.expect(f"{FR}.shown and {ST}.test.kind == 'demo' and {ST}.phase == 'live' and {FR}.tier.text.text == 'I'", "/nb test: the demo gauge")
    r.do("Advance(4.2)")
    r.expect(f"{FR}.tier.text.text == 'II'", "demo: tier II")
    r.do("Advance(1.75)")
    r.expect(f"{FR}.tier.text.text == 'III' and {ST}.phase == 'live'", "demo: tier III")
    r.do("Advance(0.15)")
    r.expect(f"{ST}.phase == 'end' and {FT}.live[#{FT}.live].kind == 'burst'", "demo: the burst")
    r.do("Advance(0.7)")
    r.expect(f"not {FR}.shown and {ST}.test == nil", "demo over")
    r.do("Advance(5); Slash('test'); Advance(1)")
    r.expect(f"{FR}.shown and {ST}.test ~= nil", "demo again")
    r.do("inCombat = true; Fire('PLAYER_REGEN_DISABLED')")
    r.expect(f"not {FR}.shown and {ST}.test == nil and {ST}.phase == nil", "combat starts: the demo is cancelled")
    r.do("RH.db.markGauge = false; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(11); Slash('test'); Advance(0.2)")
    r.expect(f"not {FR}.shown", "setting off: no demo")
    r.do("RH.db.markGauge = true; Advance(11)")

    # Edit mode: its own movable component, with a sample shown.
    E = "RH.modules.Edit"
    r.do("Slash('edit')")
    r.expect(f"{E}.active and {E}.handles.markGauge ~= nil and {E}.handles.markGauge.shown and {E}.handles.markGauge.label.text == 'Death Mark gauge'"
             f" and RH.modules.Console.componentFrames.markGauge == {FR} and {E}.handles.markGauge.allPoints == {FR}",
             "edit mode: a handle over the gauge")
    r.expect(f"{FR}.shown and {ST}.test.kind == 'sample' and {FR}.tier.text.text == 'II'", "edit mode: a sample gauge to place")
    r.expect(f"{FR}.shown and RH.modules.Console.popsLeft ~= true and RH.modules.Console.core.pops.points[1][1] ~= 'BOTTOMRIGHT'",
             "edit mode's sample: the pops are not moved aside for it")
    r.do(f"Y0 = {FR}.points[1][5]; {E}.SetOffset('markGauge', 12, -30)")
    r.expect(f"RH.db.offsets.markGauge[1] == 12 and RH.db.offsets.markGauge[2] == -30 and {FR}.points[1][4] == 12 and {FR}.points[1][5] == Y0 - 30",
             "moved")
    r.do(f"{E}.Reset('markGauge')")
    r.expect(f"RH.db.offsets.markGauge == nil and {FR}.points[1][4] == 0 and {FR}.points[1][5] == Y0", "reset")
    r.do(f"{E}.SetOffset('markGauge', 5, 5); {E}.ResetAll()")
    r.expect(f"RH.db.offsets.markGauge == nil and {FR}.points[1][4] == 0", "reset all")
    r.do(f"{E}.Toggle(false)")
    r.expect(f"not {FR}.shown and {ST}.test == nil", "edit mode closed: the sample goes")
    r.do("NightbladeDB.lang = 'fr'")
    r.expect("RH.L['Death Mark gauge'] == 'Jauge de Marque de mort' and RH.L['DEATH MARK'] == 'MARQUE DE MORT'"
             " and RH.L('cap %d at %d points', 2400, 5) == 'plafond 2400 à 5 points'", "French texts")

    # 1.13.0: the window drawn on the track.
    r = run("death mark gauge: the range")
    W = "RH.db.width"
    WIN = f"{FR}.window"
    r.do(f"function Near(a, b) return math.abs(a - b) < 0.5 end\n"
         f"function Show(whole, cap) {MG}.TestCharge = function() return {{ banked = math.min(100, whole), projected = whole, cap = cap, points = 5, left = 3, duration = 6, landed = false, castAt = 1 }} end; "
         f"{MG}.SetTest(true); Advance(1.5) end")
    r.do("REAL = RH.modules.MarkGauge.TestCharge; Show(1000, 2000)")
    r.expect(f"{ST}.lo == 850 and {ST}.hi == 1150 and {FR}.num.text == '850'", "1000 alone: 850 to 1150")
    r.expect(f"Near({FR}.ghost.width, {W} * 850 / 2000) and Near({FR}.fill.width, {W} * 100 / 2000)", "the hatched ghost stops at the floor, the solid fill at what is stored")
    r.expect(f"{WIN}.shown and Near({WIN}.points[1][4], {W} * 850 / 2000) and Near({WIN}.width, {W} * 300 / 2000) and {WIN}.points[1][5] == 3 and {WIN}.height == {MG}.TRACK_H + 6",
             "the window from the floor to the high bound, 3 units over and under the track")
    r.expect(f"{WIN}._level < {FR}.top._level and {WIN}.low.width == 2 and {WIN}.high.width == 2 and {WIN}.top.height == 1 and {WIN}.bottom.height == 1",
             "under the solid fill; side edges of 2 units, lines of 1")
    r.expect(f"{FR}.lo.shown and {FR}.hi.shown and Near({FR}.lo.points[1][4], {W} * 850 / 2000) and Near({FR}.hi.points[1][4], {W} * 1150 / 2000)",
             "each bound centred under its edge")
    r.expect(f"not {FR}.cap.shown and {FR}.left.shown", "the cap's caption leaves its line to the bounds, the seconds stay")
    r.do("Show(200, 4000)")
    r.expect(f"{ST}.lo == 150 and {ST}.hi == 250 and {WIN}.shown and not {FR}.lo.shown and {FR}.hi.shown and {FR}.num.text == '150'",
             "a narrow window: the low bound is hidden, the large number says it")
    r.expect(f"not {FR}.left.shown", "the seconds give way to a bound over them")
    r.do("Show(2000, 2000)")
    r.expect(f"{ST}.lo == 1700 and {ST}.hi == 2000 and Near({FR}.hi.points[1][4], {W} - 2.5 * 5.5)", "at the cap: the high bound's caption stays inside the gauge")
    r.do("Show(0, 2000)")
    r.expect(f"{FR}.num.text == '0' and not {WIN}.shown and not {FR}.lo.shown and not {FR}.hi.shown and {FR}.cap.shown and {FR}.left.shown",
             "nothing foreseen: no window, the cap's caption in its place")
    r.do("STATE.inGroup = true; Show(1000, 2000)")
    r.expect(f"{ST}.lo == 600 and {ST}.hi == 1400", "the same estimate in a group: 600 to 1400")
    # The previews: same drawing, a floor that rises.
    r.do(f"STATE.inGroup = false; {MG}.TestCharge = REAL; {MG}.SetTest(false); {MG}.SetTest(true); Advance(0.5)")
    r.expect(f"{FR}.num.text == '1,450' and {WIN}.shown", "demo: the floor at its start")
    r.do("Advance(3)")
    r.expect(f"{FR}.num.text == '1,700' and {FR}.hi.text == '2,400' and {WIN}.shown and {FR}.hi.shown", "demo: the floor rose with the estimate")
    r.do(f"{MG}.SetTest(false); {MG}.SetSample(true); Advance(0.1)")
    r.expect(f"{FR}.num.text == '1,650' and {FR}.hi.text == '2,300' and {FR}.lo.shown and {WIN}.shown", "edit mode's sample: a window too")

    # 1.13.0: the bounds and their margin (KillModel.lua).
    r = run("death mark: margin and bounds")
    r.expect(f"{M}.DMMargin(false) == 0.15 and {M}.DMMargin(true) == 0.35", "margins never learned: 15 % alone, 35 % in a group")
    r.do(f"function Win(...) local lo, hi, m = {M}.MarkWindow(...) return lo .. ' ' .. hi .. ' ' .. m end")
    r.expect("Win(1000, 3000) == '850 1150 0.15'", "alone, bounds already on a multiple of 50 are not pushed to the next")
    r.do("STATE.inGroup = true")
    r.expect("Win(1010, 3000) == '600 1400 0.35'", "in a group: multiples of 100")
    r.do("STATE.inGroup = false; GROUPFN = IsInGroup; IsInGroup = function() return MakeSecret(false) end")
    r.expect("Win(1010, 3000) == '600 1400 0.35'", "a hidden answer counts as a group")
    r.do("IsInGroup = GROUPFN")
    r.expect("Win(2309, 3608, false) == '1950 2700 0.15' and Win(2309, 3608, true) == '1500 3200 0.35'", "a real estimate: the floor down, the high bound up")
    r.expect("Win(3500, 3608, false) == '2950 3608 0.15'", "the high bound stops at the cap")
    r.expect("Win(20, 3000, false) == '50 50 0.15' and Win(20, 30, false) == '30 30 0.15' and Win(10, 60, true) == '60 60 0.35'", "the floor is one step at least, never over the high bound")
    r.do(f"""
function Fight(gap, group, more) local e = {{ group = group, meter = 1000 * (1 + gap), bursts = {{ {{ est = 1000 }} }} }}
    for k, v in pairs(more or {{}}) do e[k] = v end LOG[#LOG + 1] = e end
function Fights(n, gap, group, more) for i = 1, n do Fight(gap, group, more) end end
function Learn() {M}.Store().dmlog = LOG {M}.LearnMargins() return {M}.DMMargin(false) .. ' ' .. {M}.DMMargin(true) end
LOG = {{}}""")
    r.expect("(function() Fights(11, 0.22) return Learn() end)() == '0.15 0.35'", "11 fights: not enough, the default")
    r.expect("(function() Fights(1, -0.22) return Learn() end)() == '0.25 0.35'", "12 alone, off by 22 % either way: 25 % alone, the group's margin untouched")
    r.expect("(function() LOG = {} for i = 1, 20 do Fight(i / 100, true) end return Learn() end)() == '0.15 0.2'", "20 in a group, off by 1 to 20 %: the 17th, 17 %, rounded up to 20 %; alone untouched")
    r.expect("(function() LOG = {} Fights(17, 0.2) Fights(3, 0.9) return Learn() end)() == '0.2 0.35'", "exactly 20 % at the 85th percentile stays 20 %, the three wild fights are over it")
    r.expect("(function() LOG = {} Fights(12, 0.01) Fights(12, 0.8, true) return Learn() end)() == '0.1 0.5'", "never under 10 % nor over 50 %")
    r.expect("(function() LOG = {} Fights(11, 0.22) Fights(5, 0.22, nil, { bursts = { { est = 1000 }, { est = 1000 } } }) Fights(5, 0.22, nil, { meter = false }) "
             "Fights(5, 0.22, nil, { meter = 0 }) Fights(5, 0.22, nil, { bursts = { { est = 0 } } }) Fights(5, 0.22, nil, { bursts = {} }) return Learn() end)() == '0.15 0.35'",
             "several bursts, no meter total, no estimate: not counted")
    r.expect("(function() LOG = {} Fights(11, 0.22) Fights(5, 0.22, nil, { killed = 'plate removed after the burst' }) Fights(5, 0.22, nil, { cast = 2 }) "
             "Fights(5, 0.22, nil, { bursts = { { est = 1000, blind = 'white swings not learned yet' } } }) return Learn() end)() == '0.15 0.35' "
             "and (function() Fights(1, 0.22, nil, { cast = 1 }) return Learn() end)() == '0.25 0.35'",
             "a burst that killed its target, more marks cast than counted, an estimate without a part: not counted, as for the learned ratio")
    r.expect("(function() LOG = {} Fights(60, 0.4) Fights(60, 0.12) return Learn() end)() == '0.15 0.35' and #LOG == 120", "only the last 60 fights speak")
    r.do(f"LOG = {{}}; Fights(11, 0.28); Learn(); {M}.LogFight({{ [1325758] = 1280 }}, 10, {{ list = {{ {{ est = 1000 }} }} }}, {{}})")
    r.expect(f"{M}.DMMargin(false) == 0.3", "learned again as soon as a fight is kept")
    r = Run("death mark: margin at login", lang="en")
    r.do("NightbladeDB = { killModel = { learnedV = 3, dmlog = {} } }; for i = 1, 12 do NightbladeDB.killModel.dmlog[i] = { meter = 780, bursts = { { est = 1000 } } } end" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"{M}.DMMargin(false) == 0.25", "read from the kept fights at login")
    r.check()

    # Settings: the check box on the « Kill marks » page.
    r = Run("death mark gauge setting", lang="en")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.DEFAULTS.markGauge == true and RH.db.markGauge == true", "on by default")
    r.do("RH.modules.Options.Open(); RH.modules.Options.SelectTab('kill')")
    r.expect("RH.modules.Options.ctl.markGauge ~= nil", "check box on the Kill marks page")
    r.expect("RH.modules.Options.ctl.markGaugePlace ~= nil and RH.DEFAULTS.markGaugePlace == 'above'", "1.4.3: the gauge's place is a setting, above by default")


def mark_fixes_runs():
    """1.3.0, from a real journal: a mark cast right after a missed swing was dropped; plain hits near the mark's end all read as bursts."""
    MG, M, FT = "RH.modules.MarkGauge", "RH.modules.Kill.Model", "RH.modules.FloatText"
    ST, FR = "RH.modules.MarkGauge.state", "RH.modules.MarkGauge.frame"
    MARK = f"{M}.marks[UnitGUID('target')]"

    def run(name):
        r = Run(name, lang="en")
        r.do(DESCS + LOGIN)
        r.lua.globals().RH = r.ns
        r.do(FIGHT)
        r.do("""
function Note(ev, field, value) for _, e in ipairs(NightbladeDB.diag.kill) do if e.ev == ev and e[field] == value then return e end end end
function Kinds(kind) local n = 0 for _, e in ipairs(RH.modules.FloatText.live) do if e.kind == kind then n = n + 1 end end return n end
function MarkEnd(off) Advance(RH.modules.Kill.Model.marks[UnitGUID('target')].expiresAt + off - GetTime()) end
function Hit(flag, amount) Fire("UNIT_COMBAT", "target", "WOUND", flag or "", MakeSecret(amount or 43), 1) end
function Seen(kind) local n = 0 for _, e in ipairs(RH.modules.FloatText.live) do if e.kind == kind and (e.gate == nil or GateShows(e.gate)) then n = n + 1 end end return n end
function At(t) Advance(t - GetTime()) end
""")
        return r

    AFTER_MISS = ('STATE.targetCP = 5; Advance(0.1); Fire("UNIT_COMBAT", "target", "MISS", "", nil, 1); Advance(0.05); '
                  'Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1325758)')
    # A white swing misses, then the mark lands: the points were spent.
    r = run("mark after a missed swing")
    r.do(AFTER_MISS)
    r.expect(f"{MARK} ~= nil and {MARK}.unsure == true and {MARK}.cap == 1500", "cast right after a miss: the mark is kept, unsure")
    r.expect(f"{M}.MarkCharge(UnitGUID('target')) == nil and not {FR}.shown", "unsure: the gauge waits")
    r.expect("Note('death mark', 'check', 'points') ~= nil and Note('death mark', 'avoided', 'MISS') ~= nil", "journal: the avoid and the check are written")
    r.do("STATE.targetCP = 0; Advance(0.7)")
    r.expect(f"{MARK} ~= nil and {MARK}.unsure == nil", "points spent: the mark landed, the miss was the swing")
    r.expect(f"{M}.MarkCharge(UnitGUID('target')) ~= nil and {FR}.shown and {ST}.phase == 'live'", "then the gauge shows")
    r.expect("Note('death mark', 'note', 'landed: the avoid was another hit') ~= nil", "journal: landed")
    # The mark itself misses: the points are still there.
    r = run("mark missed")
    r.do(AFTER_MISS)
    r.do("Advance(0.7)")
    r.expect(f"{MARK} == nil and not {FR}.shown", "points kept: the mark missed, dropped")
    r.expect("Note('death mark', 'note', 'missed: points kept') ~= nil", "journal: missed")
    # No avoid: nothing to check.
    r = run("mark plain")
    r.do('STATE.targetCP = 5; Advance(0.1); Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1325758)')
    r.expect(f"{MARK} ~= nil and {MARK}.unsure == nil and {FR}.shown", "no avoid before: on at once")

    # 1.4.2, from two real journals: the burst is told by its amount, not by its time.
    r = run("burst told by its amount")
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 11275); T0 = GetTime(); Advance(0.15)')
    r.do('STATE.targetCP = 5; Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1325758)')
    r.do("At(T0 + 2); Hit(nil, 110); At(T0 + 4); Hit(nil, 110); MarkEnd(-0.5); Hit()")
    r.expect(f"Kinds('burst') == 0 and {FT}.live[#{FT}.live].gate == nil", "a hit 0.5 s before the end: outside the window, drawn once")
    r.do("At(T0 + 6); Hit(nil, 110)")
    r.expect(f"Kinds('burst') == 0 and {FT}.live[#{FT}.live].kind == 'tick' and {FT}.live[#{FT}.live].gate == nil", "Rupture's tick 0.15 s before the end: a tick, drawn once")
    r.expect(f"math.abs({MARK}.est - 337.5) < 0.01 and {FT}.BurstGate({MARK}, GetTime()) == 169", "threshold: half the estimate, at least 1.25 x the biggest plain tick (1.10.0: critical hits are told by their flag)")
    # 1.9.4, from a real fight: a critical swing 15 ms before the end, over half the estimate, was a second Death Mark on screen.
    r.do(f"local s = {M}.Store(); s.hitAvg = s.hitAvg or {{}}; s.hitAvg[16511] = {{ unit = 272, uw = 10, avg = 333, weight = 10 }}")
    r.expect(f"{FT}.BurstGate({MARK}, GetTime()) == 340", "threshold: at least 1.25 x a plain hit of our biggest strike learned (272 x 1.25)")
    r.do(f"MK = {MARK}; GoTo({MARK}.expiresAt - 0.015); Hit('CRITICAL', 600)")
    r.expect("Kinds('burst') == 0 and Seen('crit') == 1 and Note('dm float', 'off', -15) ~= nil and Note('dm float', 'set', 'critical: not the burst') ~= nil",
             "1.10.0 a critical swing of 600, 15 ms before the end, over the threshold: a critical hit is never the burst, it is drawn once, as itself")
    r.do(f"GoTo({MARK}.expiresAt); Hit(nil, 43)")
    r.expect("Kinds('burst') == 1 and Seen('burst') == 0", "a swing of 43 at the very end: drawn as a burst too, not seen as one")
    r.expect(f"{FT}.live[#{FT}.live - 1].gate ~= nil and GateShows({FT}.live[#{FT}.live - 1].gate) and {FT}.live[#{FT}.live - 1].kind ~= 'burst'", "it is seen as what it is")
    r.expect(f"issecretvalue({FT}.live[#{FT}.live].gate.bar.value) and issecretvalue({FT}.live[#{FT}.live - 1].gate.bar.max)", "the amount only goes to the bars")
    r.do("MarkEnd(0.1); Hit(nil, 2000)")
    r.expect("Kinds('burst') == 2 and Seen('burst') == 1 and Seen('crit') == 1",
             "the real burst right after: seen as the burst, its other drawing hidden (the one critical hit seen is the swing before the end)")
    r.expect(f"{FT}.live[#{FT}.live].kind == 'burst' and GateShows({FT}.live[#{FT}.live].gate) and {FT}.live[#{FT}.live].tex == RH.SpellTexture(1325758)",
             "with the mark's icon")
    r.expect("Note('dm float', 'off', 0) ~= nil and Note('dm float', 'off', 100) ~= nil and Note('dm float', 'gate', 340) ~= nil and Note('dm float', 'set', 'yes') ~= nil"
             " and Note('dm float', 'off', -500) == nil", "journal: the hits in the window, their offset and the threshold")
    r.expect("MK.floats == '-15:crit 0:burst 100:burst'", "1.11.0 journal: the same in short, kept on the mark")
    r.do("MarkEnd(0.3); Hit(nil, 2000)")
    r.expect("Kinds('burst') == 2 and Note('dm float', 'off', 300) == nil", "1.9.3 a big hit 0.3 s after the end: too late to be the burst")
    r.do("Advance(4)")
    r.expect(f"#{FT}.gpool == {FT}.GATED and #{FT}.live == 0", "the gated entries go back to their own pool")
    r.expect("MK.rec ~= nil and MK.rec.float == '-15:crit 0:burst 100:burst'", "1.11.0 journal: and on the fight's own record of the burst")
    # 1.10.0, from a real fight: a one-point mark's burst (under a critical strike of ours) in the frame of a critical Hemorrhage,
    # and bursts that came 62 to 91 ms before the computed end.
    r = run("small burst beside a critical strike, early burst")
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 11275); T0 = GetTime(); Advance(0.15)')
    r.do('STATE.targetCP = 5; Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1325758)')
    r.do("At(T0 + 2); Hit(nil, 110); At(T0 + 4); Hit(nil, 110)")
    r.do(f"local s = {M}.Store(); s.hitAvg = s.hitAvg or {{}}; s.hitAvg[16511] = {{ unit = 200, uw = 10, avg = 260, weight = 10 }}")
    r.expect(f"{FT}.BurstGate({MARK}, GetTime()) == 250 and {MARK}.est < 400", "the threshold (250) stays under the small burst, though a critical strike (400) is over it")
    r.do(f"GoTo({MARK}.expiresAt - 0.08); Hit(nil, 320); Hit('CRITICAL', 400)")
    r.expect("Kinds('burst') == 1 and Seen('burst') == 1 and Seen('crit') == 1 and Note('dm float', 'off', -80) ~= nil",
             "80 ms before the end: the plain hit of 320 is seen as the burst, the critical strike beside it as a critical hit")
    # The real case: the burst in the same frame as a bleed tick, 50 ms after the end.
    r = run("burst beside a tick")
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 11275); T0 = GetTime(); Advance(1.95)')
    r.do('STATE.targetCP = 5; Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1325758)')
    r.do("At(T0 + 2); Hit(nil, 110); At(T0 + 4); Hit(nil, 110); At(T0 + 6); Hit(nil, 110); At(T0 + 8); Hit(nil, 110); Hit(nil, 2000)")
    r.expect("Kinds('burst') == 2 and Kinds('tick') == 2", "two hits in the frame: each drawn both ways")
    r.expect("Seen('burst') == 1 and Seen('tick') == 1", "one is seen as the tick, the other as the burst")
    r.expect(f"GateShows({FT}.live[#{FT}.live].gate) and {FT}.live[#{FT}.live].kind == 'burst' and not GateShows({FT}.live[#{FT}.live - 2].gate)",
             "the burst is the hit of 2000, not the tick of 110")
    r.expect(f"{FT}.live[#{FT}.live - 3].kind == 'tick' and {FT}.live[#{FT}.live - 3].tex == RH.SpellTexture(11275) and GateShows({FT}.live[#{FT}.live - 3].gate)",
             "the tick keeps Rupture's icon")
    # 1.13.1, from a real fight (2026-12-27): the fight ended 66 ms before the mark's computed end, the model dropped
    # the mark there, and the burst that landed 4 ms after that end was drawn as anybody's hit. With a bleed tick due
    # at that time (Garrote cast 3 s before the mark: its third tick falls on the mark's end) it took the tick's icon.
    END = 'inCombat = false; Fire("PLAYER_REGEN_ENABLED")'

    def garrote_mark(name, before="", early=0.066):
        r = run(name)
        r.do(before + 'Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 11290); T0 = GetTime(); Advance(3)')
        r.do('Hit(nil, 160); STATE.targetCP = 5; Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1325758)')
        r.do(f"local _, m = next({M}.marks); MK = m; GoTo(T0 + 6); Hit(nil, 320); Advance(0.5)")
        r.expect("MK ~= nil and MK.est > 0 and Kinds('tick') >= 1", "a mark with an estimate, Garrote ticking")
        r.do(f"GoTo(MK.expiresAt - {early})")
        return r
    BURST = f"{FT}.live[#{FT}.live].kind == 'burst' and {FT}.live[#{FT}.live].tex == RH.SpellTexture(1325758)"
    r = garrote_mark("fight over just before the burst")
    r.do(END + "; GoTo(MK.expiresAt + 0.004)")
    r.expect(f"next({M}.marks) == nil", "the model has dropped the mark with the fight")
    r.do("Hit(nil, 971)")
    r.expect(f"Kinds('burst') == 1 and Seen('burst') == 1 and {BURST}", "the burst is seen as Death Mark all the same")
    r.expect(f"not GateShows({FT}.live[#{FT}.live - 1].gate)", "and not as Garrote's tick")
    r.expect("Note('dm float', 'dropped', 'fight over') ~= nil", "journal: a mark the model had dropped, and why")
    r.do("Hit(nil, 110)")
    r.expect("Seen('burst') == 1 and Kinds('burst') == 2", "Garrote's own tick in the same frame is not seen as a burst")
    r.do("GoTo(MK.expiresAt + 0.3); Hit(nil, 971)")
    r.expect("Kinds('burst') == 2", "0.3 s after the end: nothing is its burst any more")
    r.do("R0 = RH.modules.Kill.Model.DMRatio(); METER.spells = { [1325758] = 971, [11290] = 480 }; Advance(3)")
    r.expect("(function() local l = NightbladeDB.killModel.dmlog; local e = l and l[#l]; return e and e.meter == 971 and e.killed ~= nil and #e.bursts == 1"
             " and e.bursts[1].why == 'fight over' and e.bursts[1].float == '4:burst 4:burst' end)()", "the fight is kept in dmlog, with how its burst was drawn")
    r.expect("RH.modules.Kill.Model.DMRatio() == R0", "and teaches the ratio nothing")
    r = garrote_mark("fight over long before the burst", early=2)
    r.do(END + "; GoTo(MK.expiresAt + 0.004); Hit(nil, 971)")
    r.expect(f"Seen('burst') == 1 and {BURST} and MK.rec == nil", "out of the fight 2 s before the end, the target alive: its burst is seen; no record of the fight")
    r = garrote_mark("fight over between the end and the burst")
    r.do("GoTo(MK.expiresAt + 0.01); " + END + "; GoTo(MK.expiresAt + 0.05); Hit(nil, 971)")
    r.expect(f"Seen('burst') == 1 and {BURST} and MK.rec ~= nil and MK.rec.float == '50:burst'", "the burst too, on the fight's record")
    HIDDEN = "STATE.secretGuid = true; STATE.plateToken = 'nameplate7'; "
    r = garrote_mark("plate gone before the burst", HIDDEN)
    r.do("STATE.plateToken = nil; Fire('NAME_PLATE_UNIT_REMOVED', 'nameplate7'); GoTo(MK.expiresAt + 0.004); Hit(nil, 971)")
    r.expect(f"Seen('burst') == 1 and {BURST}", "hidden GUID, the plate removed just before the burst: still the same target, its burst is seen")
    r = garrote_mark("another target after the fight", HIDDEN)
    r.do(END + "; Fire('NAME_PLATE_UNIT_REMOVED', 'nameplate7'); Fire('PLAYER_TARGET_CHANGED'); GoTo(MK.expiresAt + 0.004); Hit(nil, 971)")
    r.expect("Kinds('burst') == 0", "another mob under the same plate token: a hit on it is not the mark's burst")
    # 1.13.1: held away from the target, no swing lands and the burst falls far under the estimate.
    r = garrote_mark("small burst on a tick's time", "IsInGroup = function() return true end; ")
    r.do("GoTo(MK.expiresAt + 0.004); MK.est = 1560; Hit(nil, 359)")
    r.expect(f"MK.est * 0.5 > 359 and Seen('burst') == 1 and {BURST}", "a plain hit well over our biggest tick is not the tick: the burst, though under half the estimate")
    r.do("MK.est = 1560; Hit(nil, 110)")
    r.expect(f"Seen('burst') == 1 and GateShows({FT}.live[#{FT}.live - 1].gate) and {FT}.live[#{FT}.live - 1].kind == 'tick'", "the tick itself stays a tick")
    r.expect(f"{FT}.BurstGate(MK, GetTime(), 11290) == 150", "the threshold there: 1.5 x our tick (100)")
    r.expect(f"{FT}.BurstGate(MK, GetTime()) == 780", "away from a tick's time, in a group: half the estimate still")
    # Nothing stored: no estimate, nothing is called a burst.
    r = run("burst without an estimate")
    r.do('STATE.targetCP = 5; Advance(0.1); Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1325758)')
    r.do("MarkEnd(0); Hit(nil, 2000)")
    r.expect("Kinds('burst') == 0 and Kinds('white') == 1 and Note('dm float', 'gate', 'no estimate') ~= nil", "no estimate: a plain hit, said in the journal")
    # 1.4.3: setting « right of the target »: after the kill slot, on the health bar's line.
    r = run("gauge on the right")
    r.do(f"RH.db.markGaugePlace = 'right'; {MG}.Layout(); {MG}.Place()")
    r.expect(f"{FR}.points[1][1] == 'LEFT' and {FR}.points[1][2] == RH.modules.Console.foe.killSlot and {FR}.points[1][3] == 'RIGHT'"
             f" and {FR}.points[1][4] == 14 and {FR}.points[1][5] == 9 and {FR}.width == 260", "placed after the kill slot, no wider than 260")
    r.do('STATE.targetCP = 5; Advance(0.1); Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1325758)')
    r.expect(f"{FR}.shown and RH.modules.Console.core.pops.points[1][1] == 'BOTTOM' and {MG}.Above() == 0", "on the right: the pops and the numbers keep their place")
    r.do(f"RH.db.markGaugePlace = 'above'; {MG}.Layout(); {MG}.Place()")
    r.expect(f"{FR}.points[1][1] == 'BOTTOMLEFT' and {FR}.width == RH.db.width", "back above")
    # Gauge moved by hand: the pops stay where they are.
    r = run("gauge moved, pops stay")
    r.do("RH.db.offsets.markGauge = { 12, -30 }")  # as saved by the edit mode (placing is for out of combat)
    r.do('STATE.targetCP = 5; Advance(0.1); Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1325758)')
    r.expect(f"{FR}.shown and RH.modules.Console.core.pops.points[1][1] == 'BOTTOM'", "a gauge moved in edit mode: the pops keep their place")

    # 1.4.0: after the fight, each bleed's meter total beside the model's ticks (journal only).
    r = run("bleed check")
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 11275); Advance(2); Hit(); Advance(0.1)')
    r.do('Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 1325758); Advance(1.9); Hit(); Advance(2); Hit()')
    r.expect(f"{M}.bleedTally[11275].ticks == 3 and {M}.bleedTally[11275].marked == 2 and math.abs({M}.bleedTally[11275].model - 337.5) < 0.01",
             "three Rupture ticks seen, two of them inside the mark, 112.5 each in the model")
    r.do("METER.spells = { [11275] = 675 }; inCombat = false; Fire('PLAYER_REGEN_ENABLED'); Advance(1.2)")
    r.expect("(function() local e = Note('bleed check', 'key', 'rupture') return e and e.meter == 675 and e.ticks == 3 and e.model == 338"
             " and e.marked == 2 and e.markedModel == 225 and e.ratio == 2 end)()", "journal: meter 675 for 337.5 in the model, ratio 2")
    r.expect(f"next({M}.bleedTally) == nil", "the tally starts again with the next fight")


def instinct_runs():
    """1.4.0: Instinct (pure priorities), the « finisher » pseudo-spell, the Eviscerate overlay over a long finisher, takeover."""
    RO, U, K, M = "RH.modules.Rotation", "RH.modules.RotationUI", "RH.modules.Kill", "RH.modules.Kill.Model"
    E = "RH.modules.RotationEditor"
    GUID = "UnitGUID('target')"

    def cur():
        return f"({U}.cur and {U}.layer.shown and {U}.cur.key)"

    def cast(r, sid, cp=None, settle=0.45):
        if cp is not None:
            r.do(f"STATE.targetCP = {cp}; Advance(0.1)")
        r.do(f'Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", {sid}); Advance({settle})')

    def instinct(name, pre=""):
        r = Run(name, lang="en")
        r.do(DESCS + pre + LOGIN)
        r.lua.globals().RH = r.ns
        r.do(f"{RO}.SetActive(3, true); {RO}.SetEnabled(true)")
        return r

    # The template, zero steps, the slot owned, priorities in order.
    r = instinct("instinct: priorities")
    r.expect(f"{RO}.TEMPLATES.smart ~= nil and {RO}.db.list[3].template == 'smart' and {RO}.db.list[3].name == 'Instinct'"
             f" and #{RO}.db.list[3].steps == 0 and {RO}.db.list[3].after.mode == 'loop'", "template: zero steps, the loop from the start")
    r.expect(f"""(function() local want = {{ 'cheap', 'garrote', 'ghostly', 'finisher', 'shank', 'hemo', 'sinister' }}
        local l = {RO}.db.list[3].after.loop
        for i, k in ipairs(want) do if l[i].s ~= k then return false end end
        return #l == 7 and l[1].c == 'stealth' and l[2].c == 'gswin' and l[4].c == 'cp5' and l[5].c == 'le3' end)()""", "priority list in order")
    r.expect(f"{RO}.TEMPLATE_NAMES.smart == 'Instinct' and {RO}.TEMPLATE_HINTS == nil", "template name; no fixed sentence beside it (1.8.2)")
    r.do(f"{RO}.Validate()")
    r.expect(f"#{RO}.db.list == 3 and #{RO}.db.list[3].steps == 0 and {RO}.db.list[3].after.loop[4].s == 'finisher'", "validated: zero steps and the finisher line kept")
    r.do('STATE.stealthed = true; STATE.target = true; STATE.targetCP = 0; Fire("PLAYER_TARGET_CHANGED"); Advance(0.2)')
    r.expect(f"{RO}.Owns() and {cur()} == 'cheap' and {U}.cur.loop", "stealthed with a target: owned, Cheap Shot")
    cast(r, 1833)
    r.do('STATE.stealthed = false; STATE.targetCP = 2; inCombat = true; Fire("PLAYER_REGEN_DISABLED"); Advance(0.2)')
    r.expect(f"{RO}.Owns() and {cur()} == 'ghostly'", "in combat: Ghostly Strike first")
    cast(r, 14278)
    r.expect(f"{cur()} == 'garrote'", "Ghostly Strike's window: Garrote")
    r.do("STATE.cooldowns[14278] = true")
    cast(r, 11290, cp=3)
    r.expect(f"{cur()} == 'shank'", "window used: Shank")
    r.do("STATE.cooldowns[1329549] = true; Advance(0.2)")
    r.expect(f"{cur()} == 'hemo'", "Shank cooling: Hemorrhage")
    r.do("STATE.targetCP = 5; Advance(0.2)")
    r.expect(f"{cur()} == 'rupture' and {U}.cur.finisher and {U}.cur.step.s == 'finisher'", "5 points: the finisher, Rupture missing -> Rupture")

    # Finisher resolution (a fresh fight: no Garrote on).
    r = instinct("instinct: finisher")
    r.do(FIGHT + "STATE.cooldowns[14278] = true; Advance(0.2)")
    r.expect(f"{cur()} == 'rupture' and select(2, {RO}.ResolveFinisher()) == 'no rupture'", "no Rupture: Rupture")
    cast(r, 11275, cp=5, settle=0.1)
    r.do("STATE.targetCP = 5; Advance(0.1)")
    r.expect(f"{M}.Has({GUID}, 'rupture') and math.abs({M}.PredictMark({GUID}, 5) - 337.5) < 0.01", "predictor: 3 Rupture ticks x 112.5 x 2 x 50 %")
    r.expect(f"{cur()} == 'evis' and {U}.cur.finisher and select(2, {RO}.ResolveFinisher()) == 'mark under eviscerate'",
             "a mark now would burst 337.5, under Eviscerate's 500: Eviscerate")
    r.do(f"{M}.Store().white = {{ dps = 100 }}; Advance(0.1)")
    r.expect(f"math.abs({M}.PredictMark({GUID}, 5) - (337.5 + 300)) < 0.01", "predictor: + white swings 100/s x 6 s x 50 %")
    r.expect(f"{cur()} == 'deathmark' and {U}.cur.finisher", "Rupture on, the mark ready and worth it: Death Mark")
    r.do("STATE.cooldowns[1325758] = true; Advance(0.1)")
    r.expect(f"{cur()} == 'evis'", "the mark cooling: Eviscerate")
    r.do("STATE.cooldowns[1325758] = nil; STATE.unusable = { [1325758] = true, [1329549] = true, [17348] = true, [11294] = true }; Advance(0.1)")
    r.expect(f"{RO}.ResolveFinisher() == 'deathmark' and {cur()} == 'deathmark' and {U}.cur.state == 'energy'", "short of energy: still the mark, dimmed (only a cooldown sends it to Eviscerate)")
    r.do("STATE.unusable = nil")
    r.expect(f"{M}.PredictMark({GUID}, 3) == math.min(900, (337.5 * 2 + 600) * 0.3)", "predictor: share and cap for 3 points")
    r.do(f"{M}.Store().white = nil")
    # Agreement with the live estimate right after the cast (same ticks, no hits, no swings).
    r.do(f"PRED = {M}.PredictMark({GUID}, 5, GetTime()); STATE.targetCP = 5; Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 1325758); LIVE = {M}.DeathMark({GUID}, GetTime())")
    r.expect("PRED and LIVE and math.abs(PRED - LIVE) < 0.01 and math.abs(LIVE - 337.5) < 0.01", "predicted burst == M.DeathMark right after the cast")
    r.expect(f"""(function() for _, e in ipairs(NightbladeDB.diag.rotation) do if e.ev == 'finisher' and e.key == 'deathmark' then return true end end end)()""",
             "journal: the finisher's choice")

    # No bleed (Rupture unknown) -> Eviscerate; Hemorrhage unknown -> Sinister Strike.
    r = instinct("instinct: unknown spells", pre="STATE.known[11275] = nil; STATE.known[17348] = nil; ")
    r.do(FIGHT + "STATE.cooldowns[14278] = true; Advance(0.2)")
    r.expect(f"not {M}.Has({GUID}, 'rupture') and not {M}.Has({GUID}, 'garrote') and {cur()} == 'evis'", "no bleed, Rupture unknown: Eviscerate")
    r.do("STATE.targetCP = 2; STATE.cooldowns[14278] = true; STATE.cooldowns[1329549] = true; Advance(0.2)")
    r.expect(f"{cur()} == 'sinister'", "Hemorrhage unknown: Sinister Strike builds")
    r.do("STATE.known[11300] = nil; STATE.known[1325758] = nil; Fire('SPELLS_CHANGED'); STATE.targetCP = 5; Advance(0.3)")
    r.expect(f"{RO}.ResolveFinisher() == nil and {cur()} == 'sinister'", "no finisher known: the line is skipped")

    # The overlay: Eviscerate over a long finisher, in the suggestion's gate.
    r = instinct("instinct: overlay")
    r.do(FIGHT + f"STATE.cooldowns[14278] = true; {M}.Store().white = {{ dps = 100 }}; Advance(0.6)")
    r.expect(f"{cur()} == 'rupture' and {U}.Finisher() == 'rupture'", "Rupture shown by the finisher")
    # Rupture: N = 8 s, no bleed: 100 x 8 = 800; Eviscerate 500 x 0.9 = 450.
    r.expect(f"{K}.overlay == 'instinct' and {K}.instinct.secs == 8 and math.abs({K}.state.instinct - 800) < 0.01 and math.abs({K}.sug.threshold - 800) < 0.01"
             f" and math.abs({K}.state.exec - 450) < 0.01", "solo threshold: max(450, 800)")
    r.do("STATE.tHealth = 790; Advance(0.6)")
    r.expect(f"GateShows({K}.sug) and GateShows({K}.sugName) and {K}.sug.icon.texture == 100000 + 11300", "health under it: Eviscerate over the slot")
    r.do("STATE.tHealth = 820; Advance(0.6)")
    r.expect(f"not GateShows({K}.sug)", "health above: hidden")
    r.do("STATE.inGroup = true; Advance(0.6)")
    r.expect(f"math.abs({K}.sug.threshold - 2400) < 0.01 and {K}.instinct.group and {K}.instinct.mult == 3 and GateShows({K}.sug)",
             "in a group: the expected part x caution 3")
    r.do(f"{RO}.SetCaution(9); Advance(0.6)")
    r.expect(f"{RO}.db.caution == 6 and math.abs({K}.sug.threshold - 4800) < 0.01", "caution capped at 6")
    r.do(f"{RO}.SetCaution(1); STATE.inGroup = false; STATE.tHealth = 5000")
    # Death Mark: N = 6 s; Rupture on: 3 ticks x 112.5 (not doubled) + 600 = 937.5.
    cast(r, 11275, cp=5, settle=0.1)
    r.do("STATE.targetCP = 5; Advance(0.6)")
    r.expect(f"{cur()} == 'deathmark' and {U}.Finisher() == 'deathmark' and {K}.instinct.secs == 6 and math.abs({K}.state.instinct - (3 * 112.5 + 600)) < 0.01",
             "Death Mark: N = the mark's 6 s")
    # Not a long finisher: no Instinct overlay, the suggestion as before.
    r.do("STATE.cooldowns[1325758] = true; Advance(0.6)")
    r.expect(f"{cur()} == 'evis' and {U}.Finisher() == nil and {K}.state.instinct == nil and {K}.overlay == 'kill' and math.abs({K}.sug.threshold - 450) < 0.01",
             "Eviscerate in the slot: only the kill suggestion")
    r.do("STATE.cooldowns[1325758] = nil; STATE.targetCP = 2; Advance(0.6)")
    r.expect(f"{cur()} == 'shank' and {K}.state.instinct == nil", "a builder: no Instinct overlay")
    # Never two overlays: one gate, the larger threshold.
    r.expect(f"{K}.sug ~= nil and {K}.sugName ~= nil and {K}.sug2 == nil", "one gate for both")
    # A scripted rotation showing Rupture as a step: unchanged behaviour.
    r.do(f"{RO}.SetActive(1, true); {RO}.state.idx = 4; STATE.targetCP = 5; Advance(0.6)")
    r.expect(f"{cur()} == 'rupture' and not {U}.cur.finisher and {K}.state.instinct == nil and {K}.overlay == 'kill' and math.abs({K}.sug.threshold - 450) < 0.01",
             "Melt down's own Rupture step: the suggestion as in 1.3.0")

    # Takeover.
    r = Run("instinct: takeover", lang="en")
    r.do(DESCS + LOGIN)
    r.lua.globals().RH = r.ns
    r.do(f"{RO}.SetEnabled(true)" + "\n" + FIGHT + "STATE.targetCP = 2; Advance(0.2)")
    r.expect(f"{cur()} == 'hemo' and {RO}.state.idx == 2", "Melt down: Hemorrhage expected")
    cast(r, 11294)
    r.expect(f"not {RO}.state.takeover and #{RO}.state.offKeys == 1", "one off-script strike: counted")
    cast(r, 1769); cast(r, 11286)
    r.expect(f"not {RO}.state.takeover and #{RO}.state.offKeys == 1", "Kick and Gouge: neither count nor reset")
    cast(r, 14278)
    r.expect(f"not {RO}.state.takeover and {RO}.state.offKeys == nil and {RO}.state.idx >= 4", "Ghostly Strike later in the script: a jump, the count reset")
    cast(r, 11294)
    r.expect(f"not {RO}.state.takeover and #{RO}.state.offKeys == 1", "counted again from one")
    cast(r, 11294)
    r.expect(f"{RO}.state.takeover and NightbladeRotationLabel.text.text == 'MELT DOWN → INSTINCT'"
             f" and math.abs(NightbladeRotationLabel.dia.vertex[1] - RH.modules.Console.COLORS.green[1]) < 1e-6"
             f" and {U}.toastText == 'Melt down: Instinct takes over'", "second in a row: Instinct takes over, green label, toast")
    r.expect("""(function() local n = 0 for _, e in ipairs(NightbladeDB.diag.rotation) do
        if e.ev == 'takeover' and e.first == 'sinister' and e.second == 'sinister' then n = n + 1 end end return n == 1 end)()""", "journal: one takeover line, both keys")
    # The user's Instinct rotation gives the priorities (Melt down repeats: its template loop is never played).
    r.expect(f"{RO}.db.list[3].template == 'smart' and {RO}.TakeoverLines({RO}.Current()) == {RO}.db.list[3].after.loop"
             f" and {cur()} == 'garrote' and {U}.cur.loop and {U}.cur.step.c == 'gswin'",
             "the Instinct rotation's priorities played (Garrote in the Ghostly Strike window)")
    r.expect("""(function() for _, e in ipairs(NightbladeDB.diag.rotation) do
        if e.ev == 'takeover' and e.lines == 'instinct rotation' then return true end end end)()""", "journal: where the priorities come from")
    r.do(f"{RO}.Current().after.mode = 'loop'; Advance(0.2)")
    r.expect(f"{RO}.TakeoverLines({RO}.Current()) == {RO}.Current().after.loop and {cur()} == 'rupture'",
             "a rotation that ends in its own priorities: those (Rupture missing -> Rupture)")
    r.do(f"{RO}.Current().after.mode = 'repeat'; table.remove({RO}.db.list, 3); Advance(0.2)")
    r.expect(f"{RO}.TakeoverLines({RO}.Current()) == {RO}.INSTINCT and {cur()} == 'garrote' and {U}.cur.step.c == 'gswin'",
             "Instinct rotation deleted: the built-in list")
    r.do(f"IDX = {RO}.state.idx; TOAST_AT = {U}.toast.at")
    cast(r, 11294)
    r.expect(f"{RO}.state.takeover and {RO}.state.idx == IDX and {U}.toast.at == TOAST_AT", "casts under takeover: the script stays still, no new toast")
    r.do("STATE.targetGuid = 2; Fire('PLAYER_TARGET_CHANGED'); Advance(0.2)")
    r.expect(f"not {RO}.state.takeover and NightbladeRotationLabel.text.text == 'MELT DOWN' and {cur()} == 'hemo'", "target change: the sequence again")
    cast(r, 11294); cast(r, 11294)
    r.expect(f"{RO}.state.takeover", "taken over again")
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED"); Advance(0.2)')
    r.expect(f"not {RO}.state.takeover", "end of the fight: cleared")
    r.do('inCombat = true; Fire("PLAYER_REGEN_DISABLED"); Advance(0.2)')
    r.do(f"{RO}.SetTakeover(false)")
    cast(r, 11294); cast(r, 11294); cast(r, 11294)
    r.expect(f"not {RO}.state.takeover and {cur()} == 'hemo'", "setting off: never")
    r.do(f"{RO}.SetTakeover(true); {RO}.SetActive(2, true); Advance(0.2)")
    cast(r, 11275); cast(r, 11294); cast(r, 11294)
    r.expect(f"{RO}.state.free and not {RO}.state.takeover", "a sequence ended in free play: not concerned")

    # 1.4.1: Shank at 3 points or fewer (it gives two in Subtlety: at 4, one would be lost).
    r = instinct("instinct: shank cap")
    r.do(FIGHT + "STATE.cooldowns[14278] = true; STATE.targetCP = 3; Advance(0.3)")  # Ghostly Strike cooling: Shank is next
    r.expect(f"{cur()} == 'shank' and {U}.cur.step.c == 'le3'", "3 points, Shank ready: Shank")
    r.do("STATE.targetCP = 4; Advance(0.3)")
    r.expect(f"{cur()} == 'hemo'", "4 points: Hemorrhage, Shank kept for after the finisher")
    r.do("STATE.targetCP = 0; Advance(0.3)")
    r.expect(f"{cur()} == 'shank'", "0 points: Shank")
    r.expect(f"{RO}.Cond('le3') and {RO}.COND_TEXT.le3 == 'at 3 points or fewer' and {RO}.COND_SHORT.le3 == '3 points or fewer'", "the condition, with its texts")
    r.do("NightbladeDB.lang = 'fr'")
    r.expect(f"RH.L[{RO}.COND_TEXT.le3] == 'à 3 points ou moins' and RH.L[{RO}.COND_SHORT.le3] == '3 points ou moins'", "French")
    # A 1.4.0 list: Instinct's Shank line « always » becomes « 3 or fewer », once.
    r = Run("instinct: shank cap migration", lang="en")
    r.do("""NightbladeDB = { rotations = { enabled = true, active = 1, instinctAdded = true, list = {
        { name = 'Instinct', template = 'smart', steps = {}, after = { mode = 'loop', from = 1, loop = { { s = 'finisher', c = 'cp5' }, { s = 'shank', c = 'always' }, { s = 'hemo', c = 'always' } } } },
        { name = 'Mine', steps = { { s = 'hemo' } }, after = { mode = 'loop', from = 1, loop = { { s = 'shank', c = 'always' } } } } } } }""" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"{RO}.db.list[1].after.loop[2].c == 'le3' and {RO}.db.shankCap == true", "1.4.0 Instinct: Shank now at 3 points or fewer")
    r.expect(f"{RO}.db.list[2].after.loop[1].c == 'always'", "another rotation's Shank line: untouched")
    r.do(f"{RO}.SetLoop(1, 2, 'c', 'always'); {RO}.Validate()")
    r.expect(f"{RO}.db.list[1].after.loop[2].c == 'always'", "set back to « always » by hand: it stays")

    # Migration.
    r = Run("instinct: migration", lang="en")
    r.do("NightbladeDB = { rotations = { enabled = true, active = 1, list = { { name = 'Mine', steps = { { s = 'hemo' } } } } } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"#{RO}.db.list == 2 and {RO}.db.list[2].template == 'smart' and {RO}.db.instinctAdded and {RO}.db.active == 1 and {RO}.db.enabled",
             "existing list: Instinct appended, the active one unchanged")
    r.expect("""(function() for _, e in ipairs(NightbladeDB.diag.rotation) do if e.ev == 'migrated' then return true end end end)()""", "journal: migrated")
    r.expect(f"{RO}.db.caution == 3 and {RO}.db.takeover == true", "settings: caution 3, takeover on")
    r.do(f"{RO}.Validate()")
    r.expect(f"#{RO}.db.list == 2", "validated again: added once")
    r.do(f"{RO}.Delete(2); {RO}.Validate()")
    r.expect(f"#{RO}.db.list == 1 and {RO}.db.list[1].name == 'Mine'", "deleted, reloaded: not brought back")
    r = Run("instinct: new install", lang="en")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"#{RO}.db.list == 3 and {RO}.db.list[3].template == 'smart' and {RO}.db.active == 1 and {RO}.db.enabled == false and {RO}.db.instinctAdded",
             "new install: Instinct in the defaults, not active, rotations off")
    r.do('Slash("rotation")')
    if "Instinct" not in r.chat()[-1]:
        print("[instinct: new install] FAILED: /nb rotation does not list Instinct:", r.chat()[-1]); sys.exit(1)
    r.do('Slash("rotation instinct")')
    r.expect(f"{RO}.db.active == 3 and not {RO}.db.autoPick", "/nb rotation instinct picks it; « auto » untouched")

    # Editor.
    r.do('Slash("")')
    r.do(f"{E}.sel = 3; {E}.Refresh()")
    r.expect(f"{E}.frame.empty.shown and {E}.frame.empty.text == 'No steps: the priorities below play from the start of the fight.'", "no steps: one explaining line")
    r.expect(f"{E}.pool.loop[4].shown and {E}.pool.loop[4].name.text == 'Finisher (auto)' and {E}.frame.loopNote.shown", "the finisher line: its name, a hint")
    # 1.4.9: the line shows the spells it chooses between, not Eviscerate alone.
    r.expect(f"(function() local ic = {E}.pool.loop[4].icons return #ic == 3 and ic[1].texture == RH.SpellTexture(RH.SPELLS.rupture.known)"
             f" and ic[2].texture == RH.SpellTexture(RH.SPELLS.deathmark.known) and ic[3].texture == 100000 + 11300"
             f" and ic[1].shown and ic[2].shown and ic[3].shown and ic[1].width == 15 and ic[1].points[1][4] == 50 and ic[2].points[1][4] == 67"
             f" and ic[3].points[1][4] == 84 end)()", "finisher line: Rupture, Death Mark, Eviscerate side by side, in the order tried")
    r.expect(f"{E}.pool.loop[4].name.points[1][4] == 105 and {E}.pool.loop[4].name.width == 74 and {E}.pool.loop[3].name.points[1][4] == 76"
             f" and {E}.pool.loop[3].name.width == 100 and #{E}.pool.loop[3].icons == 1 and {E}.pool.loop[3].icons[1].width == 20"
             f" and {E}.pool.loop[3].icons[1].points[1][4] == 50", "finisher line: its name after the three icons; the other lines unchanged")
    r.do(f"RH.modules.Rotation.MoveLoop({E}.sel, 4, 3); {E}.Refresh()")
    r.expect(f"#{E}.pool.loop[3].icons == 3 and {E}.pool.loop[3].icons[3].shown and {E}.pool.loop[3].name.points[1][4] == 105"
             f" and {E}.pool.loop[4].icons[1].width == 20 and {E}.pool.loop[4].icons[2].shown == false and {E}.pool.loop[4].icons[3].shown == false"
             f" and {E}.pool.loop[4].name.points[1][4] == 76 and {E}.pool.loop[4].name.width == 100", "a line moved: the rows take back their own icons")
    r.do(f"RH.modules.Rotation.MoveLoop({E}.sel, 3, 4); {E}.Refresh()")
    r.do(f"{E}.frame.add.scripts.OnClick()")
    r.expect(f"(function() for _, b in pairs({E}.pool.pick) do if b.shown and b.key == 'finisher' then return false end end return true end)()", "steps: no finisher")
    r.do(f"{E}.frame.loopAdd.scripts.OnClick(); (function() for _, b in pairs({E}.pool.loopPick) do if b.shown and b.key == 'finisher' then b.scripts.OnClick() end end end)()")
    r.expect(f"{RO}.db.list[3].after.loop[8].s == 'finisher'", "loop lines: the finisher can be added")
    r.expect(f"{E}.frame.tpl[3] ~= nil and {E}.frame.tpl[3].label.text == 'Instinct' and {E}.frame.tpl[3].hint == nil", "template button, without a sentence beside it")
    r.do(f"{E}.frame.caution.plus.scripts.OnClick()")
    r.expect(f"{RO}.db.caution == 4 and {E}.frame.caution.value.text == '×4'", "caution stepper")
    r.do(f"{E}.frame.takeover.scripts.OnClick()")
    r.expect(f"{RO}.db.takeover == false", "takeover check box")
    r.do(f"{E}.sel = 1; {E}.Refresh()")
    r.expect(f"not {E}.frame.empty.shown", "with steps: no line")

    # French.
    r.do("NightbladeDB.lang = 'fr'")
    r.expect(f"{RO}.TEMPLATE_NAMES.smart == 'Instinct'"
             f" and {RO}.HINT_PSEUDO.finisher == 'Rupture si elle manque, Marque de mort sur un saignement, sinon Éviscération'"
             " and RH.L('%s: Instinct takes over', 'Faire fondre') == 'Faire fondre : Instinct prend le relais'"
             " and RH.L['Finisher (auto)'] == 'Coup de grâce (auto)'", "French texts")
    import glob
    fr_keys = set()
    for path in glob.glob(os.path.join(ADDON, "Locales", "fr_*.lua")):
        for m in re.finditer(r'^\s*\["((?:[^"\\]|\\.)*)"\]\s*=', open(path, encoding="utf-8").read(), re.M):
            fr_keys.add(m.group(1))
    same = {"Stun lock", "ROTATION", "Instinct"}
    missing = [f"{f}.lua: {m.group(1)}" for f in ["Rotation", "RotationUI", "RotationEditor", "RotationAuto", "Kill", "KillModel"]
               for m in re.finditer(r'\b(?:L|Tr)[\[(]"((?:[^"\\]|\\.)*)"', open(os.path.join(ADDON, f + ".lua"), encoding="utf-8").read())
               if m.group(1) not in fr_keys and m.group(1) not in same]
    for en in ("Rupture if missing, Death Mark on a bleed, else Eviscerate", "Instinct"):
        if en not in fr_keys:
            missing.append("Rotation.lua table: " + en)
    if missing:
        print("[instinct] FAILED: no French text for", missing); sys.exit(1)


def game_numbers_login_runs():
    """1.1.4: at login, with our numbers on, the game's numbers are turned off (out of combat)."""
    r = Run("game numbers at login", lang="en")
    r.do('CVARS.floatingCombatTextCombatDamage_v2 = "1"; CVARS.floatingCombatTextCombatLogPeriodicSpells_v2 = "1"' + LOGIN + 'Advance(0.2)')
    r.expect("CVARS.floatingCombatTextCombatDamage_v2 == '0' and NightbladeDB.gameNumbersHidden == true", "login: the game's numbers off")
    r = Run("game numbers at login, ours off", lang="en")
    r.do('NightbladeDB = { floatDamage = false }; CVARS.floatingCombatTextCombatDamage_v2 = "1"' + LOGIN + 'Advance(0.2)')
    r.expect("CVARS.floatingCombatTextCombatDamage_v2 == '1'", "login, ours off: the game's numbers untouched")
    # 1.1.7: what we turned off comes back at logout, and on another class.
    r = Run("game numbers back at logout", lang="en")
    r.do('CVARS.floatingCombatTextCombatDamage_v2 = "1"' + LOGIN + 'Advance(0.2)')
    r.expect("CVARS.floatingCombatTextCombatDamage_v2 == '0'", "rogue: off")
    r.do('Fire("PLAYER_LOGOUT")')
    r.expect("CVARS.floatingCombatTextCombatDamage_v2 == '1' and NightbladeDB.gameNumbersHidden == nil", "1.1.7: back on at logout")
    r = Run("game numbers back on another class", lang="en")
    r.do('NightbladeDB = { gameNumbersHidden = true }; STATE.class = "MAGE"; CVARS.floatingCombatTextCombatDamage_v2 = "0"' + LOGIN)
    r.expect("CVARS.floatingCombatTextCombatDamage_v2 == '1' and NightbladeDB.gameNumbersHidden == nil", "1.1.7: a mage after a crash gets them back")
    r = Run("game numbers already off", lang="en")
    r.do('CVARS.floatingCombatTextCombatDamage_v2 = "0"' + LOGIN + 'Advance(0.2); Fire("PLAYER_LOGOUT")')
    r.expect("CVARS.floatingCombatTextCombatDamage_v2 == '0' and NightbladeDB.gameNumbersHidden == nil",
             "1.1.7: numbers the player had turned off stay off")


def licence_runs():
    """0.9.0: GPL-3.0-or-later, credits, adapted-file header."""
    def read(name):
        return open(os.path.join(ADDON, name), encoding="utf-8").read()
    errors = []
    lic = read("LICENSE")
    if "GNU GENERAL PUBLIC LICENSE" not in lic.splitlines()[0] or "Version 3, 29 June 2007" not in lic:
        errors.append("LICENSE is not the GPL v3 text")
    if "## X-License: GPL-3.0-or-later" not in read("Nightblade.toc"):
        errors.append("toc: X-License missing")
    if "## Version: 1.13.1" not in read("Nightblade.toc"):
        errors.append("toc: version")
    cr = read("CREDITS.md")
    for need in ("Ironship", "GPL-3.0-or-later", "Joe Greive", "MIT", "SmoothAnimatedBars", "0.9.155", "RoguecraftForever", "RogueResources",
                 "SillyNameRandomNumber", "snrn-Pontus/Backhand"):
        if need not in cr:
            errors.append("CREDITS.md: " + need)
    head = read("KillModel.lua")[:3000]
    for need in ("0.9.155", "Ironship", "GPL-3.0-or-later", "Modules/DoTInfo/Core.lua", "Modules/DoTInfo/Execute.lua",
                 "Modules/DoTInfo/DeathMark.lua", "Modules/DoTInfo/Modifiers.lua", "Core/Meter.lua"):
        if need not in head:
            errors.append("KillModel.lua header: " + need)
    # 0.11.0: embedded Backhand keeps its MIT notice and a header on every file.
    if "Copyright (c) 2026 SillyNameRandomNumber" not in read(os.path.join("Backhand", "LICENSE")):
        errors.append("Backhand/LICENSE")
    for f in toc_files():
        if f.startswith("Backhand" + os.sep) and not f.endswith("_Guard.lua"):
            head = read(f)[:400]
            if "SillyNameRandomNumber" not in head or "lines marked NB" not in head:
                errors.append(f + ": origin header")
    if os.path.exists(os.path.join(ADDON, "KillLearn.lua")) or "KillLearn" in read("Nightblade.toc"):
        errors.append("KillLearn.lua should be gone")
    if errors:
        print("[licence] FAILED:", errors)
        sys.exit(1)


def options_tabs_runs():
    """1.0: the settings window in tabs (General, Bars, Advice, Kill marks,
    Rotation, Gamepad, Utilities, Layout), the last tab remembered, the
    Language selector."""
    O = "RH.modules.Options"
    E = "RH.modules.RotationEditor"
    r = Run("réglages : onglets")
    r.do(LOGIN + 'Slash("")')
    r.lua.globals().RH = r.ns
    r.expect(f"NightbladeOptionsWindow.shown and NightbladeOptionsWindow.width >= 760 and #{O}.tabs.buttons == 8", "window about 760 px wide, eight tabs")
    r.expect(f"{O}.tab == 'general' and {O}.pages.general.shown and not {O}.pages.bars.shown and not {O}.pages.rotation.shown",
             "General by default, the other pages hidden")
    r.expect(f"{O}.tabs.byKey.general.line.shown and not {O}.tabs.byKey.bars.line.shown", "gold underline on the open tab only")
    r.expect(f"{O}.tabs.byKey.kill.label.text == 'MISE À MORT' and {O}.tabs.byKey.general.label.text == 'GÉNÉRAL' "
             f"and {O}.content.subtitle.text == 'RÉGLAGES'", "French tab labels in upper case, accents included")
    r.expect(f"{O}.minimapCheck:IsVisible() and {O}.ctl.lang:IsVisible() and {O}.diagButton:IsVisible() and not {O}.ctl.skin:IsVisible()",
             "General: language, minimap button, tools")
    r.do(f"{O}.tabs.byKey.bars.scripts.OnClick({O}.tabs.byKey.bars)")
    r.expect(f"{O}.pages.bars.shown and not {O}.pages.general.shown and {O}.ctl.skin:IsVisible() and {O}.castCheck:IsVisible() "
             f"and not {O}.minimapCheck:IsVisible() and NightbladeDB.optionsTab == 'bars'", "Bars: its controls shown, the tab saved")
    for tab, ctl in (("advice", "ctl.interruptAlert"), ("kill", "ctl.killSize"), ("gamepad", "ctl.gpSections"),
                     ("utilities", "ctl.poisons"), ("layout", "editButton")):
        r.do(f"{O}.tabs.byKey.{tab}.scripts.OnClick({O}.tabs.byKey.{tab})")
        r.expect(f"{O}.tab == '{tab}' and {O}.{ctl}:IsVisible() and not {O}.ctl.skin:IsVisible()", f"{tab}: its controls shown")
    r.expect(f"{O}.spellRows.shank:IsVisible() == false and {O}.ctl.width:IsVisible() and {O}.ctl.scale:IsVisible()",
             "Layout: positions and size")
    r.do(f"{O}.tabs.byKey.rotation.scripts.OnClick({O}.tabs.byKey.rotation)")
    r.expect(f"{E}.frame:IsVisible() and {E}.pool.step[1]:IsVisible() and {O}.pages.rotation.child.height > 400",
             "Rotation: the editor in its own page, sized to its steps")
    r.do(f"{E}.pool.branch[7].a.scripts.OnClick({E}.pool.branch[7].a); Advance(0.1)")
    r.expect("NightbladeMenuPopup.shown", "a menu of the open tab stays open")
    r.do(f"{O}.tabs.byKey.general.scripts.OnClick({O}.tabs.byKey.general)")
    r.expect("not NightbladeMenuPopup.shown and NightbladeOptionsWindow.scroll == RH.modules.Options.pages.general",
             "switching tabs closes the menu; the window's scroll is the open page")
    r.expect(f"(function() for k, sf in pairs({O}.pages) do if not (sf.child.height and sf.child.height > 40) then return false end end return true end)()",
             "every page has a height")
    r.do(f"{O}.tabs.byKey.kill.scripts.OnClick({O}.tabs.byKey.kill); NightbladeOptionsWindow:Hide(); Slash('')")
    r.expect(f"{O}.tab == 'kill' and {O}.pages.kill.shown and not {O}.pages.general.shown", "reopened on the last tab")
    r.expect(f"{O}.SelectTab('bogus') == 'general' and {O}.pages.general.shown", "an unknown tab: General")
    # Remembered across sessions; the game's options canvas shows the same tabs.
    r = Run("réglages : onglet mémorisé", settingsApi=True)
    r.do("NightbladeDB = { optionsTab = 'gamepad' }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.do("NightbladeOptionsCanvas.scripts.OnShow(NightbladeOptionsCanvas)")
    r.expect(f"{O}.content.parent == NightbladeOptionsCanvas and {O}.tab == 'gamepad' and {O}.ctl.gpSections:IsVisible() "
             f"and #{O}.tabs.buttons == 8", "game's options: the saved tab, same tab strip")
    r.do(f"{O}.tabs.byKey.layout.scripts.OnClick({O}.tabs.byKey.layout); Slash('')")
    r.expect(f"{O}.content.parent == NightbladeOptionsWindow and {O}.tab == 'layout' and {O}.editButton:IsVisible()",
             "our window borrows the content back, same tab")
    # English by default; the Language selector.
    r = Run("réglages : langue", lang="en")
    r.do(LOGIN + 'Slash("")')
    r.lua.globals().RH = r.ns
    r.expect(f"{O}.tabs.byKey.kill.label.text == 'KILL MARKS' and {O}.tabs.byKey.general.label.text == 'GENERAL' "
             f"and {O}.content.subtitle.text == 'SETTINGS'", "English tab labels")
    r.expect(f"{O}.ctl.lang.buttons[1].label.text == 'English' and {O}.ctl.lang.buttons[2].label.text == 'Français' "
             f"and {O}.ctl.lang.buttons[1].selected", "each language in its own name, English selected")
    r.expect(f"{O}.langNote.text == '' and not {O}.langReload.shown", "no reload line before a change")
    r.expect(f"{O}.ctl.combo.label.text == 'Combo point colors (4 and 5)' and {O}.interruptNote.text:find(', else ') "
             f"and {E}.frame.after[1].note.text == 'The sequence starts again at this step.' and {O}.ctl.skin.buttons[2].label.text == 'Blade'",
             "English texts in the pages")
    r.do(f"{O}.ctl.skin.buttons[2].scripts.OnClick()")
    r.expect(f"{O}.status.text == 'Applied.'", "English status line")
    r.do(f"{O}.ctl.lang.buttons[2].scripts.OnClick()")
    r.expect(f"NightbladeDB.lang == 'fr' and {O}.ctl.lang.buttons[2].selected and {O}.langReload.shown "
             f"and {O}.langNote.text == 'Rechargez l\\'interface pour appliquer.'", "French chosen: saved, reload line shown")
    r.do('RELOADED = nil; inCombat = true; Fire("PLAYER_REGEN_DISABLED"); RH.modules.Options.langReload.scripts.OnClick()')
    r.expect(f"RELOADED == nil and {O}.status.text == 'Rechargement indisponible en combat.'", "no reload in combat")
    r.do('inCombat = false; Fire("PLAYER_REGEN_ENABLED"); RH.modules.Options.langReload.scripts.OnClick()')
    r.expect("RELOADED == true", "Reload now")
    r.do(f"{O}.ctl.lang.buttons[1].scripts.OnClick()")
    r.expect(f"NightbladeDB.lang == 'en' and {O}.langNote.text == '' and not {O}.langReload.shown", "back to English: nothing to reload")


def language_runs():
    """1.0: English by default, French on the « Language » setting (Locale.lua)."""
    r = Run("langue", lang="en")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.Lang() == 'en' and NightbladeDB.lang == 'en'", "English by default, saved as such")
    r.do("RH.AddLocale('fr', { ['Test text'] = 'Texte d’essai', ['%d left'] = '%d restants' })")
    r.expect("RH.L['Test text'] == 'Test text' and RH.L('%d left', 3) == '3 left'", "English: the key itself, formatted with L(key, ...)")
    r.expect("RH.L['No translation'] == 'No translation'", "a text with no translation shows the key")
    r.do("NightbladeDB.lang = 'fr'")
    r.expect("RH.Lang() == 'fr' and RH.L['Test text'] == 'Texte d’essai' and RH.L('%d left', 3) == '3 restants'", "French on the setting")
    r.expect("RH.L['No translation'] == 'No translation'", "French: a missing translation falls back to English")
    r.do("NightbladeDB.lang = 'xx'")
    r.expect("RH.Lang() == 'en'", "an unknown language: English")
    # 1.2.0: a first run takes the game's language; a saved choice is never changed.
    r = Run("langue du jeu au premier lancement", lang="en")
    r.do("GetLocale = function() return 'frFR' end" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("NightbladeDB.lang == 'fr' and RH.Lang() == 'fr'", "French client, first run: French, saved")
    r = Run("langue du jeu : choix gardé", lang="en")
    r.do("NightbladeDB = { lang = 'en' }; GetLocale = function() return 'frFR' end" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("NightbladeDB.lang == 'en' and RH.Lang() == 'en'", "French client, English saved: stays English")
    r = Run("langue du jeu : autre langue", lang="en")
    r.do("GetLocale = function() return 'deDE' end" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("NightbladeDB.lang == 'en'", "German client, first run: English")
    # 1.2.0: the addon under its former name still loaded: we stay inert and say how to switch.
    r = Run("ancien addon encore chargé", oldAddon=True, bhEnable=0)
    r.do("CVARS = CVARS or {}; CVARS.floatingCombatTextCombatDamage_v2 = '0'; NightbladeDB = { gameNumbersHidden = true }; CHAT = {}" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.oldAddon == true and RH.disabled == true and not RH.built and RH.isRogue == nil", "old addon loaded: no HUD built")
    r.expect("#CHAT == 1 and CHAT[1]:find('Interface/AddOns/RogueHUD') ~= nil", "one line: how to switch")
    r.do("Fire('PLAYER_ENTERING_WORLD'); Fire('PLAYER_LOGOUT')")
    r.expect("CVARS.floatingCombatTextCombatDamage_v2 == '0' and NightbladeDB.gameNumbersHidden == true", "the game's damage numbers are left to the old addon")
    r.do("CHAT = {}; SlashCmdList.NIGHTBLADE('')")
    r.expect("#CHAT == 1 and CHAT[1]:find('RogueHUD') ~= nil", "/nb: the same line")
    r.check()
    r = Run("commandes", lang="en")
    r.do(LOGIN)
    r.do("Slash = SlashCmdList.NIGHTBLADE")
    r.expect("SLASH_NIGHTBLADE1 == '/nb' and SLASH_NIGHTBLADE2 == '/nightblade' and SLASH_ROGUEHUD1 == nil", "commands: /nb and /nightblade, the old one gone")
    # 1.0.1: game names (spells, classes, poisons) in the addon's language when the client speaks another.
    r = Run("noms du jeu", lang="en")
    r.do("NightbladeDB = { lang = 'en' }; GetLocale = function() return 'frFR' end" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect("RH.SpellName(1766) == 'Kick' and RH.SpellName(1325758) == 'Death Mark' and RH.GameSpellName(1766) == 'Sort1766'",
             "French client, addon in English: our English spell names; the game's name kept for comparisons")
    r.expect("RH.SpellName(1784) == 'Stealth' and RH.SpellName(7919) == 'Shoot Crossbow' and RH.SpellName(6603) == 'Attack' "
             "and RH.SpellName(20577) == 'Cannibalize' and RH.SpellName(7744) == 'Will of the Forsaken' and RH.SpellName(1804) == 'Pick Lock'",
             "1.9.7 the spells the addon gives no role to are in English too: the rogue's others, weapons, racials")
    r.expect("RH.modules.Spellbook.Name('#1784') == 'Stealth' and RH.modules.Spellbook.Name('garrote') == 'Garrote' "
             "and RH.modules.Rotation.SpellName('#2480') == 'Shoot Bow'", "1.9.7 the rule editor's spell menu: one language")
    r.expect("RH.SpellName(746) == 'Sort746' and RH.SpellName(nil) == nil", "a spell outside our list keeps the game's name")
    r.expect("(function() for key, s in pairs(RH.SPELLS) do local n = 0 for _, id in ipairs(s.ids) do "
             "local row = RH.SPELL_NAMES.id[id] if row and RH.SPELL_NAMES.en[row] and RH.SPELL_NAMES.fr[row] then n = n + 1 end end "
             "if n == 0 or (n < #s.ids and key ~= 'hemo') then return key end end return true end)() == true",
             "1.9.7 every spell the addon follows has its two names, for every rank (Hemorrhage's old ranks are not in this client)")
    r.expect("#RH.SPELL_NAMES.en == #RH.SPELL_NAMES.fr and #RH.SPELL_NAMES.en > 150", "as many French names as English ones")
    r.expect("RH.modules.RotationAuto.KindName('WARRIOR') == 'warrior'", "class name in English, not the client's")
    r.expect("RH.modules.Poisons.ItemName(8928) == 'Instant Poison VI' and RH.modules.Poisons.ItemName(6947) == 'Instant Poison'",
             "poison name: family and rank in English")
    r.do("NightbladeDB.lang = 'fr'")
    r.expect("RH.SpellName(1766) == 'Sort1766' and RH.modules.RotationAuto.KindName('WARRIOR') == 'guerrier'",
             "French client, addon in French: the game's own names")
    r.do("GetLocale = function() return 'enUS' end")
    r.expect("RH.SpellName(1784) == 'Camouflage' and RH.SpellName(1856) == 'Disparition' and RH.SpellName(2480) == \"Tir à l'arc\"",
             "1.9.7 English client, addon in French: the French client's own names for the other spells")
    r.expect("RH.SpellName(1766) == 'Coup de pied' and RH.modules.Poisons.ItemName(8928) == 'Poison instantané VI'",
             "English client, addon in French: our French names")


def misc_language_runs():
    """1.0: utilities, reminders, auras, core messages and the Backhand status in English by default, French on the setting."""
    TIP = "TIP = {}; GameTooltip.AddLine = function(_, t) TIP[#TIP + 1] = t end; "
    tip_has = lambda text: f"(function() for _, t in ipairs(TIP) do if t == {text!r} then return true end end end)()"
    for lang in ("en", "fr"):
        en = lang == "en"
        r = Run(f"misc texts ({lang})", lang=lang)
        r.do("STATE.items = { [2892] = 5 }; STATE.bags = { [0] = { [3] = { id = 4633, locked = true } } }" + LOGIN)
        r.lua.globals().RH = r.ns
        r.expect("_G['BINDING_NAME_CLICK NightbladePoisonNext:LeftButton'] == " + repr("Apply the missing poison" if en else "Appliquer le poison manquant")
                 + " and _G['BINDING_NAME_CLICK NightbladeLockpick:LeftButton'] == " + repr("Quick lockpick" if en else "Crochetage rapide"),
                 "key binding names")
        r.do("RH.Print('x')")
        r.expect("CHAT[#CHAT] == " + repr("|cffe3bd5bNightblade|r: x" if en else "|cffe3bd5bNightblade|r : x"), "chat prefix")
        r.expect("RH.modules.Reminders.popLabel.text == " + repr("READY" if en else "PRÊT"), "ready pops label")
        r.do("RH.modules.Reminders.Pop('kick')")
        r.expect("RH.modules.Reminders.popLabel.text == " + repr("READY" if en else "PRÊT")
                 + " and RH.modules.Reminders.popFrames[1].points[1][4] >= RH.modules.Reminders.popLabel:GetStringWidth() + 8",
                 "1.0.5: the first READY icon starts after the label, with a gap")
        r.expect("RH.modules.Auras.Describe():find(" + repr("^bleeds: native, crowd control: native" if en else "^saignements : natif, contrôles : natif") + ") ~= nil",
                 "aura status line")
        r.expect("RH.BH.StatusText() == " + repr("Backhand (standalone addon) is active: the embedded copy is on standby. Import at the next login or logout." if en
                 else "Backhand (addon séparé) est actif : la copie intégrée est en veille. Import à la prochaine connexion ou déconnexion."),
                 "Backhand status")
        r.do(TIP + "RH.modules.Poisons.Tooltip(NightbladePoisonMH)")
        r.expect(tip_has("Main hand (I)" if en else "Main droite (I)") + " and " + tip_has("Shift-click: apply anyway." if en else "Maj-clic : appliquer quand même."),
                 "poison tooltip")
        r.do(TIP + "RH.modules.Lockpick.Tooltip(NightbladeLockpick)")
        r.expect(tip_has("Box locked. Click: pick the lock." if en else "Coffre verrouillé. Clic : crocheter.") + " and "
                 + tip_has("1 box(es) to process." if en else "1 coffre(s) à traiter."), "lockpick tooltip")
        r.do(TIP + "RH.modules.Poisons.OpenPicker(RH.modules.Poisons.HANDS[2])")
        r.expect("NightbladePoisonPicker.title.text == " + repr("Poison for the off hand" if en else "Poison pour la main gauche"), "picker title")
def kill_rotation_english_runs():
    """1.0: kill marks, the rotation and /nb diag in English (the default)."""
    RO, U, K = "RH.modules.Rotation", "RH.modules.RotationUI", "RH.modules.Kill"
    r = Run("rotation en anglais", lang="en")
    r.do(LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"{RO}.db.list[1].name == 'Melt down' and {RO}.db.list[2].name == 'Stun lock'", "new install: template names in English")
    r.expect("NightbladeRotationLabel.text.text == 'ROTATION OFF'", "label: rotation off")
    r.do("NightbladeRotationLabel.scripts.OnClick(NightbladeRotationLabel, 'LeftButton'); Advance(0.1)")
    r.expect(f"{U}.toastText == 'Rotation: Melt down' and {U}.toast.text.text == 'Melt down' and {U}.toast.caption.text == 'ROTATION'",
             "toast: caption over the name")
    r.do(f"{RO}.Toggle()")
    r.expect(f"{U}.toastText == 'Rotation off' and {U}.toast.caption.text == ''", "toast: rotation off")
    r.expect(f"{RO}.COND_TEXT.cp5 == 'at 5 combo points' and {RO}.COND_SHORT.norup == 'Rupture over' and {RO}.HINT == nil "
             f"and {RO}.KIND_TEXT.caster == 'spellcaster' "
             f"and {RO}.TIMER_NOTE.cp3 == 'Read live: combo points.' and {RO}.COND_TEXT.nope == nil", "editor texts in English")
    r.expect("BINDING_NAME_NIGHTBLADE_ROTATION_TOGGLE == 'Toggle the rotation' and BINDING_NAME_NIGHTBLADE_ROTATION_NEXT == 'Next rotation' "
             "and BINDING_NAME_NIGHTBLADE_ROTATION_AUTO == 'Automatic rotation choice'", "key binding names")
    r.do(f"NEW_I = {RO}.New(); DUP_I = {RO}.Duplicate(1)")
    r.expect(f"{RO}.db.list[NEW_I].name == 'New rotation' and {RO}.db.list[DUP_I].name == 'Melt down (copy)'", "new and copied rotations")
    r.expect(f"{U}.Fmt(2.5) == '2.5' and {U}.Fmt(12.2) == '12'", "seconds with a decimal point")
    r.expect(f"{K}.SourceText() == 'Number source: bleeds: our calculations (DoesItDie\\'s method); Eviscerate: spell descriptions'", "number source line")
    r.expect("RH.modules.Parity.Summary() == 'Gap with DoesItDie: DoesItDie is not loaded.'", "parity summary")
    r.do('Slash("diag")')
    out = "\n".join(r.chat())
    if "diagnostics: " not in out or "full detail in the SavedVariables file" not in out or "diagnostic :" in out:
        print("[rotation en anglais] FAILED: /nb diag not in English")
        print(out)
        sys.exit(1)
    r.do("NightbladeDB.lang = 'fr'")
    r.expect(f"{RO}.COND_TEXT.cp5 == 'à 5 points de combo' and {U}.Fmt(2.5) == '2,5'", "French on the setting: looked up when shown")
    # A rotation saved under a French name keeps it: user data.
    r = Run("rotation en anglais, nom gardé", lang="en")
    r.do("NightbladeDB = { rotations = { enabled = true, active = 1, list = { { name = 'Faire fondre', template = 'fondre', "
         "steps = { { s = 'hemo', c = 'always', w = 'wait' } } } } } }" + LOGIN)
    r.lua.globals().RH = r.ns
    r.expect(f"#{RO}.db.list == 2 and {RO}.db.list[1].name == 'Faire fondre' and {RO}.db.list[2].name == 'Instinct'", "saved name kept (1.4.0: Instinct appended)")
def hud_language_runs():
    """1.0 (HUD, gamepad bars, slash commands, edit mode): English by default,
    French command names kept as aliases, French table complete for these files."""
    C = "RH.modules.Console"
    r = Run("HUD en anglais", lang="en", gamepad=True, backhand=True)
    r.do(LOGIN)
    g = r.lua.globals()
    g.RH = r.ns
    r.expect(f"{C}.me.state.text == 'OUT OF COMBAT'", "state word in English")
    # Slash commands: English names, French aliases, English answers.
    r.do('Slash("help")')
    out = "\n".join(r.chat())
    for needed in ["commands:", "/nb skin satin|lame|braise: bar finish", "/nb lang en|fr"]:
        if needed not in out:
            print("[HUD en anglais] FAILED: help lacks", needed); sys.exit(1)
    r.do('Slash("width 250"); Slash("advice none"); Slash("scale 1,2"); Slash("height 30"); Slash("skin lame")')
    r.expect("RH.db.width == 250 and RH.db.advice == 'aucun' and RH.db.scale == 1.2 and RH.db.barHeight == 30 and RH.db.skin == 'lame'",
             "English command names store the same values")
    r.do('Slash("reminder kidney cast"); Slash("interrupt slot")')
    r.expect("RH.db.reminders.kidney == 'lancer' and RH.db.interruptPlace == 'case'", "English level and place words")
    r.do('Slash("largeur 300"); Slash("conseils rappels"); Slash("rappel kidney savoir"); Slash("interruption dessus")')
    r.expect("RH.db.width == 300 and RH.db.advice == 'rappels' and RH.db.reminders.kidney == 'savoir' and RH.db.interruptPlace == 'dessus'",
             "French names still work as aliases")
    r.expect("RH.slashCommands.edit == RH.slashCommands.edition and RH.slashCommands.reminder == RH.slashCommands.rappel "
             "and RH.slashCommands.settings == RH.slashCommands.reglages and RH.slashCommands.lang == RH.slashCommands.langue",
             "aliases point to the English commands")
    out = "\n".join(r.chat())
    for needed in ["width 250 applied.", 'advice "none" applied.', "interrupt alert: on, in the slot."]:
        if needed not in out:
            print("[HUD en anglais] FAILED: chat lacks", needed); sys.exit(1)
    # Language switch: saved, a /reload asked for.
    r.do('Slash("lang de")')
    r.expect("NightbladeDB.lang == 'en'", "unknown language refused")
    r.do('Slash("lang fr")')
    r.expect("NightbladeDB.lang == 'fr' and RH.Lang() == 'fr'", "/nb lang fr saved")
    if "/reload" not in r.chat()[-1]:
        print("[HUD en anglais] FAILED: no /reload hint:", r.chat()[-1]); sys.exit(1)
    r.do('Slash("langue en")')
    r.expect("NightbladeDB.lang == 'en'", "/nb langue en (French alias)")
    # Edit mode, minimap tooltip, cast bars, test preview.
    r.do('Slash("edit")')
    r.expect("RH.modules.Edit.active and RH.modules.Edit.panel.title.text == 'Nightblade - edit mode' "
             "and RH.modules.Edit.handles.block.label.text == 'Whole block' and RH.modules.Edit.panel.done.label.text == 'Done'",
             "edit mode in English")
    r.expect("RH.modules.Edit.panel.name.text == 'Click or drag a frame.' and RH.modules.PlayerCast.label.text == 'Cannibalize'",
             "edit panel hint and sample cast")
    r.do('RH.modules.Edit.Toggle(false)')
    r.expect("""(function()
        local lines = {}
        RH.modules.Minimap.Tooltip({ AddLine = function(_, s) lines[#lines + 1] = s end })
        return lines[2] == 'Left click: settings' and lines[3] == 'Right click: edit mode (out of combat)'
    end)()""", "minimap tooltip in English")
    r.do('Slash("test elite")')
    r.expect(f"{C}.foe.name.text == 'Test target' and {C}.foe.rank.text == 'ELITE' and RH.modules.CastBar.tag.text.text == 'KICK'",
             "test preview in English")
    r.do("RH.modules.CastBar.Interrupted()")
    r.expect(f"(function() for _, c in ipairs(RH.modules.CastBar.bar.children) do if c.text == 'INTERRUPTED' then return true end end end)()",
             "INTERRUPTED in English")
    # Gamepad bar: section labels, page caption, status line.
    r.do("Advance(11); RH.db.gp.sections = true; RH.modules.Pad.Apply(); Advance(0.1)")
    r.expect("RH.modules.Pad.mode == 'sections' and RH.modules.Pad.groups[1].text.text == 'NO TRIGGER' "
             "and RH.modules.Pad.groups[4].text.text == 'LT + RT' and RH.modules.Pad.pager.caption.text == 'PAGE'",
             "trigger labels in English")
    r.expect("RH.modules.Pad.StatusText() == 'Trigger bar: in use.'", "gamepad status line in English")

    # Every literal L["..."] / L("...") of these files has a French text.
    import glob
    fr_keys = set()
    for path in glob.glob(os.path.join(ADDON, "Locales", "fr_*.lua")):
        for m in re.finditer(r'^\s*\["((?:[^"\\]|\\.)*)"\]\s*=', open(path, encoding="utf-8").read(), re.M):
            fr_keys.add(m.group(1))
    same = {"PAGE", "position"}         # the same word in both languages
    missing = []
    for f in ["Pad", "Slash", "Console", "Edit", "Minimap", "Skin", "Bars", "CastBar", "PlayerCast", "UnitClick", "Cooldowns", "Shields",
              "MarkGauge"]:
        src = open(os.path.join(ADDON, f + ".lua"), encoding="utf-8").read()
        for m in re.finditer(r'\bL[\[(]"((?:[^"\\]|\\.)*)"', src):
            if m.group(1) not in fr_keys and m.group(1) not in same:
                missing.append(f"{f}.lua: {m.group(1)}")
    if missing:
        print("[HUD en anglais] FAILED: no French text for", missing); sys.exit(1)


def food_runs():
    """1.0.3: a meal goes on through Stealth; its ticks only leave the watermark when the health moves."""
    H = "RH.modules.HealOverlay"
    r = Run("repas", healApi=True)
    r.do("""STATE.spellNames = { [433] = 'Nourriture', [10256] = 'Nourriture', [1787] = 'Camouflage' }
STATE.desc = { [10256] = 'Restaure 61 points de vie en 18 s. Vous devez rester assis.' }""" + LOGIN)
    r.lua.globals().RH = r.ns
    r.do("STATE.foodAura = { id = 10256, dur = 18, ends = now + 17.9 }; Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 10256)")
    r.expect(f"{H}.Own().kind == 'food' and math.abs({H}.Own().startAt - (STATE.foodAura.ends - 18)) < 1e-6",
             "the ticks follow the food aura's own start")
    r.do("Advance(1); Fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c', 1787); Advance(1)")
    r.expect(f"{H}.Own() ~= nil and {H}.Own().kind == 'food'", "Stealth while eating: the meal goes on")
    r.do("Advance(1.4)")
    r.expect(f"math.abs({H}.OwnRemaining() - 61) < 1e-6", "a tick due 0.5 s ago but no health change yet: the watermark keeps it")
    r.do("Fire('UNIT_HEALTH', 'player')")
    r.expect(f"math.abs({H}.OwnRemaining() - 61 * 14.5 / 18) < 1e-6", "the health moves, 3.5 s into the 18: the watermark keeps the share of the time left")
    r.expect("""(function() for _, e in ipairs(NightbladeDB.diag.healEvents) do if e.what == 'tick food' then return true end end end)()""",
             "the tick journaled")
    # 1.8.1, from a real journal: the health moves every 2 s on a phase of its own, not on the food's 3 s
    # (one beat in three was counted, two shares at once: the far end went forward, then back).
    r.do("Advance(1)")
    r.expect(f"math.abs({H}.OwnRemaining() - 61 * 14.5 / 18) < 1e-6", "between two beats the watermark does not move")
    r.do("Advance(1); Fire('UNIT_HEALTH', 'player')")
    r.expect(f"math.abs({H}.OwnRemaining() - 61 * 12.5 / 18) < 1e-6", "the next beat, 2 s later: again the share of the time left (one beat's worth given up)")
    r.do("Advance(2); Fire('UNIT_HEALTH', 'player'); A1 = " + f"{H}.OwnRemaining()" + "; Advance(2); Fire('UNIT_HEALTH', 'player'); A2 = " + f"{H}.OwnRemaining()")
    r.expect("math.abs((A1 - A2) - 61 * 2 / 18) < 1e-6", "every beat gives up the same share: never two at once")
    r.do("Advance(5)")
    r.expect(f"math.abs({H}.OwnRemaining() - 61 * 3.5 / 18) < 1e-6", "no beat for more than two beats (health full): the time alone says what is left")
    r.do("STATE.foodAura.ends = now; Advance(0.5)")
    r.expect(f"{H}.Own() == nil", "the food's aura gone: the meal is over")


def static_review():
    """Flags lines worth a second look: a plain truth test or nil comparison on
    a name that was just read from the game without IsSecret/Num/Str/Bool."""
    suspicious = []
    raw = re.compile(r"=\s*(Call\((Unit\w+|C_Spell\.\w+|GetComboPoints|IsStealthed)|UnitCastingInfo|UnitChannelInfo)")
    for f in toc_files():
        for i, line in enumerate(open(os.path.join(ADDON, f), encoding="utf-8"), 1):
            if raw.search(line) and re.search(r"\b(if|and|or|not)\b", line) and not re.search(r"IsSecret|Num\(|Str\(|Bool\(|Present\(", line):
                suspicious.append(f"{f}:{i}: {line.strip()}")
    return suspicious


if __name__ == "__main__":
    self_test()
    main_run()
    other_runs()
    cooldown_and_aura_runs()
    cast_runs()
    batch2_runs()
    target_power_runs()
    friendly_target_runs()
    combo_runs()
    batch3_runs()
    batch4_runs()
    colour_runs()
    batch5_runs()
    batch51_runs()
    garrote_runs()
    rotation_runs()
    readings_runs()
    editor061_runs()
    condition_runs()
    effect_runs()
    spell_picker_runs()
    auto_runs()
    kill_runs()
    spellbook_probe_runs()
    combat_log_probe_runs()
    parity_runs()
    heal_shield_runs()
    bagguard_runs()
    interrupt_runs()
    cannibal_runs()
    ghostly_runs()
    pad_runs()
    backhand_embed_runs()
    food_runs()
    language_runs()
    misc_language_runs()
    kill_rotation_english_runs()
    hud_language_runs()
    options_tabs_runs()
    float_runs()
    mark_gauge_runs()
    mark_fixes_runs()
    instinct_runs()
    game_numbers_login_runs()
    licence_runs()
    s = static_review()
    print("static review, lines to inspect by hand:", len(s))
    for x in s:
        print("  ", x)
    print("ALL SCENARIOS PASSED")
