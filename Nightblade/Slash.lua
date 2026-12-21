-- /nb: settings from the chat. Every subcommand has an English name; the
-- French names of the earlier versions stay as aliases (habits, tests).
local ADDON, ns = ...
local Print = ns.Print
local L = ns.L

-- Reminder levels: stored value -> English key (shown through L).
local LEVEL_NAMES = { lancer = "to cast", savoir = "to know", off = "disabled" }
-- Words typed after a command, English or French -> stored value.
local LEVEL_WORDS = { cast = "lancer", lancer = "lancer", know = "savoir", savoir = "savoir", off = "off" }
local ADVICE_WORDS = { reminders = "rappels", rappels = "rappels", none = "aucun", aucun = "aucun", rotation = "rotation" }
local ADVICE_NAMES = { rappels = "reminders", aucun = "none", rotation = "rotation" }   -- stored -> English key
local PLACE_WORDS = { slot = "case", case = "case", above = "dessus", dessus = "dessus" }

-- Applies one feature through its ns.Apply entry point and says so.
local function apply(what, fn)
    if not ns.built then
        Print(L("%s saved; applied once the block is built.", what))
        return
    end
    if fn() then Print(L("%s applied.", what)) else Print(L("%s saved; applied at the end of combat.", what)) end
end
local function relayout(what) apply(what, ns.Apply.layout) end

local function findSpell(word)
    word = word and word:lower()
    if not word or word == "" then return nil end
    for key, s in pairs(ns.SPELLS) do
        if s.aliases then
            for _, a in ipairs(s.aliases) do
                if a == word then return key end
            end
        end
    end
end

local function spellLabel(key)
    local s = ns.SPELLS[key]
    return ns.SpellName(s.known or s.ids[1]) or key
end

local HELP = {
    "commands:",
    "/nb: settings window; /nb help: this list",
    "/nb edit: move the elements (out of combat)",
    "/nb rotation on|off|next|<name>: rotation mode",
    "/nb skin satin|lame|braise: bar finish",
    "/nb height 20 to 40: health bar height",
    "/nb cast: player cast bar inside the block (on / off)",
    "/nb width 250|300|340: width of the player and target columns",
    "/nb advice reminders|none|rotation: centre slot and reminders",
    "/nb scale 0.5 to 2: block size",
    "/nb position <x> <y> | /nb position reset: block place; reset also resets every element",
    "/nb blizzard: hide / show Blizzard's player and target frames",
    "/nb reminder <spell> cast|know|off: reminder level of a spell (no argument: the list)",
    "/nb interrupt on|off|slot|above: interrupt alert, and its place (in the slot or above it)",
    "/nb test [elite|rare]: 10 second preview (out of combat)",
    "/nb diag: summary of the automatic diagnostics (details in NightbladeDB.diag after /reload)",
    "/nb lang en|fr: language of the texts (needs a /reload)",
}
local function help()
    for _, line in ipairs(HELP) do Print(L[line]) end
end

local function listReminders()
    Print(L["reminders:"])
    for _, key in ipairs(ns.COOLDOWN_ORDER) do
        local s = ns.SPELLS[key]
        local known = s.known and "" or L[" (not learned)"]
        Print(L("  %s [%s]: %s%s", spellLabel(key), s.aliases[1], L[LEVEL_NAMES[ns.db.reminders[key]] or "disabled"], known))
    end
end

local commands = {}

function commands.skin(arg)
    local B = ns.modules.Bars
    if not (arg and B.SKINS[arg]) then
        Print(L("skin: satin, lame or braise (current: %s).", B.Skin()))
        return
    end
    ns.db.skin = arg
    apply(L("skin \"%s\"", arg), ns.Apply.skin)
end
commands.habillage = commands.skin
-- 0.1 name, kept as an alias.
commands.style = function(arg)
    if arg and ns.modules.Bars.SKINS[arg] then return commands.skin(arg) end
    Print(L["\"style\" is replaced by /nb skin satin|lame|braise."])
end

function commands.height(arg)
    local n = tonumber(arg)
    if not n or n < 20 or n > 40 then
        Print(L("height: a number between 20 and 40 (current: %s).", tostring(ns.db.barHeight)))
        return
    end
    ns.db.barHeight = math.floor(n + 0.5)
    relayout(L("height %s", tostring(ns.db.barHeight)))
end
commands.hauteur = commands.height

function commands.cast()
    ns.db.playerCast = not (ns.db.playerCast ~= false)
    if ns.db.playerCast then
        apply(L["cast bar in the block"], ns.Apply.playerCast)
    else
        apply(L["cast bar removed from the block"], ns.Apply.playerCast)
        if ns.modules.PlayerCast.blizzard == "parked" then
            Print(L["Blizzard's cast bar comes back after a /reload."])
        else
            Print(L["Blizzard's cast bar is given back (otherwise: /reload)."])
        end
    end
end
commands.incantation = commands.cast

function commands.width(arg)
    local n = tonumber(arg)
    if n ~= 250 and n ~= 300 and n ~= 340 then
        Print(L("width: 250, 300 or 340 (current: %s).", tostring(ns.db.width)))
        return
    end
    ns.db.width = n
    relayout(L("width %s", tostring(n)))
end
commands.largeur = commands.width

function commands.advice(arg)
    local v = arg and ADVICE_WORDS[arg]
    if not v then
        local cur = ns.db.advice
        Print(L("advice: reminders, none or rotation (current: %s).", L[ADVICE_NAMES[cur] or tostring(cur)]))
        return
    end
    ns.db.advice = v
    if v == "rotation" then
        Print(L["the rotation mode does not exist yet in 0.1: it behaves like \"reminders\"."])
    end
    relayout(L("advice \"%s\"", L[ADVICE_NAMES[v]]))
end
commands.conseils = commands.advice

function commands.scale(arg)
    local n = tonumber(arg and arg:gsub(",", "."))
    if not n or n < 0.5 or n > 2 then
        Print(L("scale: a number between 0.5 and 2 (current: %s).", tostring(ns.db.scale)))
        return
    end
    ns.db.scale = n
    relayout(L("scale %s", tostring(n)))
end
commands.echelle = commands.scale
commands["échelle"] = commands.scale

function commands.position(arg, rest)
    if arg == "reset" then
        apply(L["default positions"], ns.ResetPositions)
        return
    end
    local x, y = tonumber(arg), tonumber(rest and rest:match("^%S+"))
    if not x or not y then
        Print(L("position: /nb position <x> <y> (current: %d %d) or /nb position reset.", ns.db.x, ns.db.y))
        return
    end
    ns.db.x, ns.db.y = math.floor(x + 0.5), math.floor(y + 0.5)
    relayout(L["position"])
end
commands.reset = function() commands.position("reset") end

function commands.blizzard()
    local db = ns.db
    db.hideBlizzard = not db.hideBlizzard
    if db.hideBlizzard then
        if ns.built then
            ns.modules.Console.HideBlizzard()
            if ns.InCombat() then
                Print(L["Blizzard frames: hidden at the end of combat."])
            else
                Print(L["Blizzard frames hidden."])
            end
        else
            Print(L["Blizzard frames: will be hidden once the block is built."])
        end
    else
        Print(L["Blizzard frames: reload the interface (/reload) to show them again."])
    end
end

function commands.reminder(arg, rest)
    if not arg or arg == "" then listReminders() return end
    local key = findSpell(arg)
    if not key or not ns.db.reminders[key] then
        Print(L("unknown spell: %s. Type /nb reminder for the list.", arg))
        return
    end
    local word = rest and rest:match("^%S+")
    local lv = word and LEVEL_WORDS[word:lower()]
    if not lv then
        Print(L["level: cast, know or off."])
        return
    end
    if key == "kick" and lv == "lancer" then      -- old meaning: the interrupt alert
        ns.db.interruptAlert = true
        lv = "savoir"
        Print(L["interrupt alert enabled (see /nb interrupt)."])
    end
    ns.db.reminders[key] = lv
    Print(L("%s: %s.", spellLabel(key), L[LEVEL_NAMES[lv]]))
end
commands.rappel = commands.reminder

function commands.interrupt(arg)
    if arg == "on" or arg == "off" then
        ns.db.interruptAlert = arg == "on"
    elseif arg and PLACE_WORDS[arg] then
        ns.db.interruptPlace = PLACE_WORDS[arg]
    elseif arg and arg ~= "" then
        Print(L["interrupt: on, off, slot or above."])
        return
    end
    local place = ns.db.interruptPlace == "case" and L["in the slot"] or L["above the slot"]
    if ns.db.interruptAlert ~= false then
        Print(L("interrupt alert: on, %s.", place))
    else
        Print(L("interrupt alert: off, %s.", place))
    end
    if ns.built then ns.modules.Reminders.UpdateSlot() end
end
commands.interruption = commands.interrupt

function commands.test(arg)
    if not ns.built then Print(L["the block is not built."]) return end
    if ns.InCombat() then Print(L["test unavailable in combat."]) return end
    local rank = (arg == "elite" or arg == "élite") and "elite" or (arg == "rare" and "rare" or nil)
    ns.modules.Console.SetTest(true, rank)
    ns.modules.Reminders.SetTest(true)
    ns.modules.CastBar.SetTest(true)
    ns.modules.Reminders.SetBubbleTest(true)
    ns.modules.Poisons.SetTest(true)
    ns.modules.Lockpick.SetTest(true)
    ns.modules.HealOverlay.SetTest(true)
    ns.modules.Shields.SetTest(true)
    ns.modules.RotationUI.SetTest(true)
    ns.modules.Kill.SetTest(true, 1)
    if ns.modules.FloatText then ns.modules.FloatText.Demo() end
    -- 1.3.0: a made-up Death Mark fills the gauge, then bursts.
    if ns.modules.MarkGauge then ns.modules.MarkGauge.SetTest(true) end
    if C_Timer and C_Timer.After then
        C_Timer.After(10, function()
            if ns.modules.Edit.active then return end
            ns.modules.Reminders.SetBubbleTest(false)
            ns.modules.Poisons.SetTest(false)
            ns.modules.Lockpick.SetTest(false)
            ns.modules.HealOverlay.SetTest(false)
            ns.modules.Shields.SetTest(false)
            ns.modules.RotationUI.SetTest(false)
            ns.modules.Kill.SetTest(false)
            ns.modules.Reminders.UpdateSlot()
        end)
        -- Execute marks: bleeds, bleeds killing, execute, in turn.
        C_Timer.After(3.3, function() if ns.modules.Kill.testing then ns.modules.Kill.SetTest(true, 2) end end)
        C_Timer.After(6.6, function() if ns.modules.Kill.testing then ns.modules.Kill.SetTest(true, 3) end end)
    end
    Print(L("preview for 10 seconds. %s, cast bar: %s.", ns.modules.Auras.Describe(), ns.modules.CastBar.Timing()))
end

-- /nb rotation on | off | next | <name>
function commands.rotation(arg, rest)
    local Rot = ns.modules.Rotation
    if not Rot.db then return end
    local word = arg and (arg .. (rest and rest ~= "" and (" " .. rest) or "")) or nil
    if not word or word == "" then
        local names = {}
        for i, r in ipairs(Rot.db.list) do names[i] = (i == Rot.db.active and "[" .. r.name .. "]" or r.name) end
        Print(L("rotation: %s: %s. Automatic choice: %s. /nb rotation on|off|next|<name>|auto on|auto off",
            Rot.db.enabled and L["running"] or L["stopped"], table.concat(names, ", "), Rot.db.autoPick and L["yes"] or L["no"]))
        return
    end
    if word == "auto on" then ns.modules.RotationAuto.SetEnabled(true)
    elseif word == "auto off" then ns.modules.RotationAuto.SetEnabled(false)
    elseif word == "auto" then ns.modules.RotationAuto.Toggle()
    elseif word == "on" then Rot.SetEnabled(true)
    elseif word == "off" then Rot.SetEnabled(false)
    elseif word == "next" or word == "suivante" then Rot.NextRotation()
    else
        local i = Rot.Find(word)
        if i then Rot.SetActive(i) else Print(L("unknown rotation: %s", word)) return end
    end
    ns.modules.RotationUI.Label()
end

function commands.edit()
    ns.modules.Edit.Toggle()
end
commands.edition = commands.edit
commands["édition"] = commands.edit

function commands.settings() ns.modules.Options.Open() end
commands.reglages = commands.settings
commands["réglages"] = commands.settings

function commands.diag()
    ns.Diag.Summary()
end

-- Language of the texts: English (default) or French. Most labels are
-- written once when the frames are built, hence the /reload.
function commands.lang(arg)
    if not (arg and ns.LOCALES[arg]) then
        Print(L("lang: en or fr (current: %s).", ns.Lang()))
        return
    end
    ns.db.lang = arg
    Print(L("language: %s. Type /reload to apply it everywhere.", arg))
end
commands.langue = commands.lang

commands.help = help
commands.aide = help

SLASH_NIGHTBLADE1 = "/nb"
SLASH_NIGHTBLADE2 = "/nightblade"
SlashCmdList.NIGHTBLADE = function(msg)
    ns.lastSlash = GetTime()          -- Diag.lua: time since the last /nb in each blocked-action entry
    if not ns.db then return end
    if not ns.isRogue then
        if ns.oldAddon then Print(L[ns.OLD_ADDON_TEXT]) return end
        Print(L["Nightblade only works for a rogue."])
        return
    end
    msg = type(msg) == "string" and msg or ""
    local cmd, arg, rest = msg:match("^%s*(%S*)%s*(%S*)%s*(.-)%s*$")
    cmd = (cmd or ""):lower()
    if cmd == "" then ns.modules.Options.Open() return end
    local fn = commands[cmd]
    if not fn then help() return end
    fn(arg ~= "" and arg:lower() or nil, rest)
end
ns.slashCommands = commands      -- the tests check the English names and their French aliases

-- Test display ends early if combat starts.
ns.On("PLAYER_REGEN_DISABLED", function()
    if not ns.built then return end
    if ns.modules.MarkGauge then ns.modules.MarkGauge.SetTest(false) end
    if ns.modules.Console.testUntil then
        ns.modules.Console.SetTest(false)
        ns.modules.Reminders.SetTest(false)
        ns.modules.CastBar.SetTest(false)
        ns.modules.Reminders.SetBubbleTest(false)
        ns.modules.Poisons.SetTest(false)
        ns.modules.Lockpick.SetTest(false)
        ns.modules.HealOverlay.SetTest(false)
        ns.modules.Shields.SetTest(false)
        ns.modules.RotationUI.SetTest(false)
        ns.modules.Kill.SetTest(false)
    end
end)
