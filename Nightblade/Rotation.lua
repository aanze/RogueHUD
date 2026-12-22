-- Rotation mode: an ordered list of steps the user edits (two templates
-- shipped). In combat the centre slot shows only the next action; the list
-- advances when the player really casts the suggested spell (own
-- UNIT_SPELLCAST_SUCCEEDED, any rank). Casting a later step's spell jumps
-- just after it; other casts change nothing.
--
-- Nothing about the target, nor the player's own auras, is readable in
-- combat: durations (Ghostly Strike window, stuns, Rupture, Garrote, Death
-- Mark, and since 1.9.0 any spell a condition follows) are our own timers
-- started on the player's casts.
--
-- Saved in NightbladeDB.rotations = { enabled, active, list = { { name,
-- template, steps = { { s, c, w } | { br = true, c, a, b } }, after = {
-- mode = "repeat" | "free" | "loop", from, loop = { { s, c } } } } },
-- instinctAdded, shankCap, caution, takeover, effects }. Validated on load.
-- effects (1.9.0): the durations the user corrected, { [effect] = seconds, or
-- { five } for 1 to 5 points }.
-- c: a key of Rot.CONDS, or since 1.7.0 a list of clauses (see "Composed
-- conditions").
-- s, a, b: a key of ns.SPELLS, or since 1.8.0 "#<spell id>" for any other
-- spell of the spellbook (Spellbook.lua says what a key stands for).
--
-- 1.4.0, « Instinct »: a rotation with no steps whose loop plays from the
-- start (pure priorities); the pseudo-spell "finisher" in loop lines; and
-- Instinct taking over a scripted sequence the player ignores (two
-- offensive casts in a row the script did not expect) until the fight ends
-- or the target changes.
local ADDON, ns = ...
local Rot = {}
ns.modules.Rotation = Rot

local Call, IsSecret, Num, Bool = ns.Call, ns.IsSecret, ns.Num, ns.Bool
local L = ns.L
local Book = ns.modules.Spellbook

-- A table of English texts that answers through L when it is read: the
-- display code gets the text in the player's language at the moment it asks
-- (the saved language is not known yet when this file loads). Reading it
-- through L once more is harmless.
local function translated(en)
    return setmetatable({}, { __index = function(_, k)
        local v = en[k]
        if v ~= nil then return L[v] end
    end })
end
Rot.Translated = translated

---------------------------------------------------------------------------
-- Vocabulary
---------------------------------------------------------------------------
-- The rogue's rotation spells (keys of ns.SPELLS), in the order of the
-- picker's first tab. A line may name others: see Spellbook.lua (1.8.0).
Rot.SPELLS = { "cheap", "ambush", "garrote", "hemo", "ghostly", "sinister", "backstab", "shank", "rupture", "deathmark",
               "kidney", "evis", "snd", "gouge", "blind", "sprint", "vanish", "evasion" }
Rot.IsSpell = Book.ValidKey
-- The key as it is saved: a "#" key whose spell has a new rank follows it.
local rewritten = 0             -- keys changed, counted for Rot.FollowBook
local function spellKey(k)
    local now = Book.CurrentKey(k)
    if now ~= k then rewritten = rewritten + 1 end
    return now
end
-- (1.8.3: no fixed hint under a spell's name any more ("+1 point",
-- "finisher, bleed"...): every spell shows its rank, read in the spellbook.)

-- le3 (1.4.1): 3 points or fewer, for a strike that gives two points (Shank
-- in Subtlety): at 4 it would waste one.
Rot.CONDS = { "always", "stealth", "cp5", "lt5", "cp3", "le3", "gswin", "stun", "norup" }
Rot.COND_TEXT = translated({
    always = "always",
    stealth = "in stealth",
    cp5 = "at 5 combo points",
    lt5 = "under 5 points",
    cp3 = "at 3 points or more",
    le3 = "at 3 points or fewer",
    gswin = "during the Ghostly Strike window",
    stun = "before the stun ends",
    norup = "if Rupture is no longer active (timer)",
})
-- Short labels for the closed button.
Rot.COND_SHORT = translated({ always = "always", stealth = "in stealth", cp5 = "at 5 points", lt5 = "under 5 points",
                   cp3 = "3 points or more", le3 = "3 points or fewer", gswin = "Strike window", stun = "until the stun ends",
                   norup = "Rupture over" })
Rot.TIMER_NOTE = translated({
    gswin = "Timer: window after your last successful Ghostly Strike (setting, 7 s). The game also says whether Garrote is usable.",
    stun = "Timer: 4 s after your Cheap Shot, or 1 s + 1 s per point after your Kidney Shot. A resisted or broken stun cannot be seen.",
    stealth = "Read live: the addon knows whether you are in stealth.",
    cp5 = "Read live: combo points.", lt5 = "Read live: combo points.", cp3 = "Read live: combo points.",
    le3 = "Read live: combo points.",
    always = "The step shows as soon as the previous one is done.",
})

---------------------------------------------------------------------------
-- Composed conditions (1.7.0)
---------------------------------------------------------------------------
-- A condition is one of the nine keys above, or a list of one or two
-- clauses that must all hold:
--   { on = "cp", op = "ge" | "le" | "eq", v = 0..5 }          combo points
--   { on = "stealth", v = true | false }                      in / out of it
--   { on = "spell", s = <spell key>, t = "ready" | "cd" | "usable" }
--   { on = "effect", e = <Rot.EFFECTS or a spell key>, t = "on" | "off" | "lt", v = 1..30 }
-- (v is the number of seconds, for "lt" only). 1.9.0: the effect may be any
-- spell's whose duration is known, see Rot.EffectDuration. What an old key already says
-- is always stored as that key: the templates, the migrations and the slot
-- compare c to those strings.
Rot.EFFECTS = { "rupture", "garrote", "deathmark", "stun", "gs" }   -- the timers that always run (onTimers)
Rot.MAX_CLAUSES = 2
local OP = { ge = true, le = true, eq = true }
local SPELL_TEST = { ready = true, cd = true, usable = true }
local EFFECT_TEST = { on = true, off = true, lt = true }
local IS_EFFECT = {}
for _, k in ipairs(Rot.EFFECTS) do IS_EFFECT[k] = true end
-- Made of several spells, or of a setting: no duration of their own.
local COMPOSITE = { stun = true, gs = true }
local OLD_CLAUSE = {
    stealth = { on = "stealth", v = true },
    cp5 = { on = "cp", op = "ge", v = 5 }, lt5 = { on = "cp", op = "le", v = 4 },
    cp3 = { on = "cp", op = "ge", v = 3 }, le3 = { on = "cp", op = "le", v = 3 },
    gswin = { on = "effect", e = "gs", t = "on" }, stun = { on = "effect", e = "stun", t = "on" },
    norup = { on = "effect", e = "rupture", t = "off" },
}

local function whole(v, lo, hi) return type(v) == "number" and v >= lo and v <= hi and v == math.floor(v) end

-- A clean copy of a clause, or nil when it is malformed.
local function validClause(k)
    if type(k) ~= "table" then return nil end
    if k.on == "cp" then
        if OP[k.op] and whole(k.v, 0, 5) then return { on = "cp", op = k.op, v = k.v } end
    elseif k.on == "stealth" then
        if type(k.v) == "boolean" then return { on = "stealth", v = k.v } end
    elseif k.on == "spell" then
        if Rot.IsSpell(k.s) and SPELL_TEST[k.t] then return { on = "spell", s = spellKey(k.s), t = k.t } end
    elseif k.on == "effect" then
        if not (type(k.e) == "string" and (IS_EFFECT[k.e] or Rot.IsSpell(k.e)) and EFFECT_TEST[k.t]) then return nil end
        if k.t ~= "lt" then return { on = "effect", e = spellKey(k.e), t = k.t } end
        if whole(k.v, 1, 30) then return { on = "effect", e = spellKey(k.e), t = "lt", v = k.v } end
    end
    return nil
end

local FIELDS = { "on", "op", "v", "s", "t", "e" }
local function sameClause(a, b)
    for _, f in ipairs(FIELDS) do if a[f] ~= b[f] then return false end end
    return true
end
-- The old key that says exactly the same as a clause, or nil.
local function oldKey(k)
    for key, old in pairs(OLD_CLAUSE) do if sameClause(k, old) then return key end end
    return nil
end

-- The condition as it is stored (an old key, or a fresh list of clauses),
-- or nil when it is malformed: one bad clause spoils the whole, since the
-- rest alone would mean something else.
function Rot.ValidCond(c)
    if type(c) == "string" then return Rot.COND_TEXT[c] and c or nil end
    if type(c) ~= "table" then return nil end
    if next(c) == nil then return "always" end
    if c[1] == nil or c[Rot.MAX_CLAUSES + 1] ~= nil then return nil end
    local out = {}
    for i = 1, Rot.MAX_CLAUSES do
        if c[i] ~= nil then
            local k = validClause(c[i])
            if not k then return nil end
            if not (out[1] and sameClause(out[1], k)) then out[#out + 1] = k end
        end
    end
    return #out == 1 and oldKey(out[1]) or out
end

-- The clauses of a condition, as copies the editor may change (none: always).
function Rot.Clauses(c)
    if type(c) == "string" then c = OLD_CLAUSE[c] and { OLD_CLAUSE[c] } or {} end
    local out = {}
    for _, k in ipairs(type(c) == "table" and c or {}) do out[#out + 1] = validClause(k) end
    return out
end

-- Texts. Spell names come from the game, in the client's language.
Rot.SpellName = Book.Name
-- short: for menus and buttons; else as it reads inside a sentence.
function Rot.EffectName(e, short)
    if e == "stun" then return short and L["stun"] or L["the stun"] end
    if e == "gs" then return short and L["Strike window"] or L("the %s window", Rot.SpellName("ghostly")) end
    return Rot.SpellName(e)
end
local function clauseShort(k)
    if k.on == "cp" then
        if k.v == 0 and k.op ~= "ge" then return L["no points"] end
        if k.op == "ge" then return k.v == 1 and L["at least 1 point"] or L("at least %d points", k.v) end
        if k.op == "le" then return k.v == 1 and L["at most 1 point"] or L("at most %d points", k.v) end
        return k.v == 1 and L["exactly 1 point"] or L("exactly %d points", k.v)
    elseif k.on == "stealth" then
        return k.v and L["in stealth"] or L["out of stealth"]
    elseif k.on == "spell" then
        return L(k.t == "ready" and "%s ready" or k.t == "cd" and "%s on cooldown" or "%s usable", Rot.SpellName(k.s))
    end
    local name = Rot.EffectName(k.e, true)
    if k.t == "lt" then return L("%s < %d s", name, k.v) end
    return L(k.t == "on" and "%s running" or "%s over", name)
end
local function clauseText(k)
    if k.on == "cp" then
        if k.v == 0 and k.op ~= "ge" then return L["you have no combo points"] end
        if k.op == "ge" then return k.v == 1 and L["you have at least 1 combo point"] or L("you have at least %d combo points", k.v) end
        if k.op == "le" then return k.v == 1 and L["you have at most 1 combo point"] or L("you have at most %d combo points", k.v) end
        return k.v == 1 and L["you have exactly 1 combo point"] or L("you have exactly %d combo points", k.v)
    elseif k.on == "stealth" then
        return k.v and L["you are in stealth"] or L["you are out of stealth"]
    elseif k.on == "spell" then
        return L(k.t == "ready" and "%s is ready" or k.t == "cd" and "%s is on cooldown" or "%s is usable", Rot.SpellName(k.s))
    end
    local name = Rot.EffectName(k.e)
    if k.t == "lt" then return L("%s ends in less than %d s", name, k.v) end
    return L(k.t == "on" and "%s is running" or "%s is over", name)
end
-- The closed button's text: an old key keeps its own.
function Rot.CondShort(c)
    if type(c) == "string" then return Rot.COND_SHORT[c] or "" end
    local k = Rot.Clauses(c)
    if not k[1] then return Rot.COND_SHORT.always end
    if not k[2] then return clauseShort(k[1]) end
    return L("%s and %s", clauseShort(k[1]), clauseShort(k[2]))
end
-- The whole sentence, read back in the rule window.
function Rot.CondSentence(c)
    local k = Rot.Clauses(c)
    if not k[1] then return L["Always shown."] end
    if not k[2] then return L("Shown when %s.", clauseText(k[1])) end
    return L("Shown when %s and %s.", clauseText(k[1]), clauseText(k[2]))
end

---------------------------------------------------------------------------
-- An effect's duration (1.9.0): the user's own value, else the one read in
-- the spell's description, else (three spells) the built-in one.
---------------------------------------------------------------------------
-- Two durations: the same shape (one number, or five)? The same numbers?
local function sameShape(a, b) return (type(a) == "table") == (type(b) == "table") end
function Rot.SameDuration(a, b)
    if a == nil or b == nil or not sameShape(a, b) then return a == b end
    if type(a) ~= "table" then return a == b end
    for i = 1, 5 do if a[i] ~= b[i] then return false end end
    return true
end
-- A number of seconds the user may give: 1 to 600, one decimal at most.
function Rot.ValidSeconds(v)
    if type(v) ~= "number" or not (v >= 1 and v <= 600) then return nil end
    local tenths = math.floor(v * 10 + 0.5)
    return math.abs(v * 10 - tenths) < 1e-6 and tenths / 10 or nil
end
-- A clean copy of a duration given by the user, or nil when it is malformed.
local function validDuration(v)
    if type(v) ~= "table" then return Rot.ValidSeconds(v) end
    local out = {}
    for i = 1, 5 do
        out[i] = Rot.ValidSeconds(v[i])
        if not out[i] then return nil end
    end
    return v[6] == nil and out or nil
end
-- May this effect have a duration at all?
local function timed(e) return type(e) == "string" and not COMPOSITE[e] and Rot.IsSpell(e) end

-- The duration without the user's: value, "description" or "built-in"; or nil.
function Rot.BaseDuration(e)
    if not timed(e) then return nil end
    -- Death Mark keeps the 6 s the bursts confirmed in game: its description
    -- was never read whole, and the longest time in it may be another one
    -- (the journal's diag.effects says what is read; the user may set it).
    local read = e ~= "deathmark" and Book.Duration(e)
    if read then return read, "description" end
    if e == "rupture" then
        local out = {}
        for cp = 1, 5 do out[cp] = Rot.Duration("rupture", cp) end
        return out, "built-in"
    end
    if IS_EFFECT[e] then return Rot.Duration(e), "built-in" end
    return nil
end
-- The one the timers use: value, "user" / "description" / "built-in"; or nil.
-- A saved value of another shape than the spell's is not used.
function Rot.EffectDuration(e)
    local base, source = Rot.BaseDuration(e)
    local own = timed(e) and Rot.db and Rot.db.effects and Rot.db.effects[e]
    if own and (base == nil or sameShape(own, base)) then return own, "user" end
    return base, source
end
-- The user's value; nil, or the value it would have anyway: none. False when
-- it is refused.
function Rot.SetEffectDuration(e, value)
    if not (timed(e) and Rot.db) then return false end
    if value ~= nil then
        local base = Rot.BaseDuration(e)
        if Rot.SameDuration(value, base) then
            value = nil
        else
            value = validDuration(value)
            if not value or (base and not sameShape(value, base)) then return false end
        end
    end
    Rot.db.effects[e] = value
    return true
end

-- "30 s", or "9–21 s" when it depends on the points.
function Rot.DurationText(value)
    if type(value) ~= "table" then return string.format("%g s", value) end
    local lo, hi = math.min(unpack(value)), math.max(unpack(value))
    if lo == hi then return string.format("%g s", lo) end
    return string.format("%g–%g s", lo, hi)
end
-- "30 s", or "9, 12, 15, 18, 21 s".
local function durationList(value)
    return (type(value) == "table" and table.concat(value, ", ") or tostring(value)) .. " s"
end
-- The note of an effect that has a duration. value: the one being edited in
-- the rule window, else the one in use.
local function durationNote(e, value)
    local base, source = Rot.BaseDuration(e)
    value = value or Rot.EffectDuration(e)
    if not value then return nil end
    local name = Rot.SpellName(e)
    if source ~= "description" then return L("Timer from your last %s: %s.", name, durationList(value)) end
    if Rot.SameDuration(value, base) then
        return L("Timer from your last %s. Read in its description: %s.", name, durationList(base))
    end
    return L("Timer from your last %s: %s (set by you). Read in its description: %s.", name, durationList(value), durationList(base))
end

-- The effects the rule window offers: the known spells that have a duration,
-- in the spellbook's order, then the two made of several spells. saved: the
-- clause's own effect, listed even when its spell is no longer known.
function Rot.EffectList(saved)
    local out, seen = {}, {}
    for _, key in ipairs(Book.Keys()) do
        if Rot.EffectDuration(key) then out[#out + 1] = key seen[key] = true end
    end
    if saved and not seen[saved] and not COMPOSITE[saved] then out[#out + 1] = saved end
    out[#out + 1] = "stun"
    out[#out + 1] = "gs"
    return out
end

-- Where a clause's answer comes from: "timer" or "live", its label, the note.
-- duration: see durationNote.
function Rot.ClauseSource(k, duration)
    if k.on == "effect" then
        local note
        if k.e == "stun" then note = Rot.TIMER_NOTE.stun
        elseif k.e == "gs" then note = Rot.TIMER_NOTE.gswin
        else note = durationNote(k.e, duration) end
        return "timer", L["timer"], note
    end
    local note
    if k.on == "cp" then note = Rot.TIMER_NOTE.cp5
    elseif k.on == "stealth" then note = Rot.TIMER_NOTE.stealth
    elseif k.t == "usable" then note = L["Read live: the game says whether the spell can be cast now, energy included."]
    else note = L["Read live: the game says whether a spell is on cooldown, not for how long."] end
    return "live", L["read live"], note
end

-- 1.4.0: a loop line may name the pseudo-spell "finisher" instead of a real
-- spell (never a step): resolved to Rupture, Death Mark or Eviscerate by
-- Rot.ResolveFinisher before anything is shown or compared.
Rot.PSEUDO = { finisher = true }
Rot.HINT_PSEUDO = translated({ finisher = "Rupture if missing, Death Mark on a bleed, else Eviscerate" })
local function loopSpell(k) return Rot.IsSpell(k) or Rot.PSEUDO[k] or false end
Rot.IsLoopSpell = loopSpell
-- 1.4.0, takeover: the spells that count as playing off the script when
-- the sequence did not expect them. Utility (Kick, Gouge, Kidney Shot,
-- Vanish, Sprint, Evasion, Feint, Blind, Sap) and anything else: neither
-- counts nor resets.
Rot.OFFENSIVE = { cheap = true, ambush = true, garrote = true, hemo = true, ghostly = true, sinister = true, backstab = true,
                  shank = true, rupture = true, deathmark = true, evis = true, snd = true }
Rot.AFTER = { "repeat", "free", "loop" }
-- Target kinds for the automatic choice: creatures by power type, players by class.
Rot.KINDS = { "melee", "caster", "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
Rot.KIND_TEXT = translated({ melee = "melee", caster = "spellcaster", WARRIOR = "warrior", PALADIN = "paladin", HUNTER = "hunter",
                  ROGUE = "rogue", PRIEST = "priest", SHAMAN = "shaman", MAGE = "mage", WARLOCK = "warlock", DRUID = "druid" })

-- Timers started on our own casts. Source per entry; "desc" = read from
-- the spell description when exactly one number of seconds fits.
Rot.DUR = {
    gs        = function() return ns.modules.Garrote and ns.modules.Garrote.Window() or 7 end, -- setting, 7 s confirmed in game
    stunCheap = 4,                                    -- Cheap Shot: 4 s (description when readable)
    stunKidney = function(cp) return 1 + (cp or 1) end, -- Kidney Shot rank 2: 1 s + 1 s per point
    rupture   = function(cp) return 6 + 2 * (cp or 1) end, -- 8 / 10 / 12 / 14 / 16 s
    garrote   = 18,                                   -- 18 s (description when readable)
    deathmark = 6,                                    -- Forever's Death Mark: 6 s
}
Rot.read = {}            -- durations read from the game (diag)

---------------------------------------------------------------------------
-- Templates (the user's two). The name is given in the player's language
-- when the rotation is created; after that it is the user's own text.
---------------------------------------------------------------------------
Rot.TEMPLATES = {
    fondre = function() return { name = L["Melt down"], template = "fondre", steps = {
        { s = "cheap", c = "stealth", w = "wait" },
        { s = "hemo", c = "always", w = "wait" },
        { s = "ghostly", c = "always", w = "skip" },
        { s = "rupture", c = "cp5", w = "wait" },
        { s = "shank", c = "always", w = "skip" },
        { s = "garrote", c = "gswin", w = "skip" },
        { br = true, c = "cp5", a = "deathmark", b = "hemo" },
    }, after = { mode = "repeat", from = 2, loop = Rot.DefaultLoop() } } end,
    stun = function() return { name = L["Stun lock"], template = "stun", steps = {
        { s = "cheap", c = "stealth", w = "wait" },
        { s = "hemo", c = "always", w = "wait" },
        { s = "ghostly", c = "always", w = "wait" },
        { s = "kidney", c = "stun", w = "skip" },
        { s = "garrote", c = "gswin", w = "skip" },
        { s = "shank", c = "always", w = "skip" },
        { s = "rupture", c = "always", w = "wait" },
    }, after = { mode = "free", from = 1, loop = Rot.DefaultLoop() } } end,
    -- 1.4.0, « Instinct »: no script, pure priorities (the loop from the start).
    smart = function() return { name = L["Instinct"], template = "smart", steps = {},
        after = { mode = "loop", from = 1, loop = Rot.InstinctLoop() } } end,
}
Rot.TEMPLATE_ORDER = { "fondre", "stun", "smart" }
Rot.TEMPLATE_NAMES = translated({ fondre = "Melt down", stun = "Stun lock", smart = "Instinct" })
-- (1.8.2: no fixed sentence beside a template's button any more: what a
-- rotation is for is the user's own business, and its name says it.)

---------------------------------------------------------------------------
-- Saved data and validation
---------------------------------------------------------------------------
local function validStep(st)
    if type(st) ~= "table" then return nil end
    if st.br then
        -- A branch chooses on something: "always" (an empty rule) is no choice.
        local c = Rot.ValidCond(st.c)
        if c == nil or c == "always" then c = "cp5" end
        if not (Rot.IsSpell(st.a) and Rot.IsSpell(st.b)) then return nil end
        return { br = true, c = c, a = spellKey(st.a), b = spellKey(st.b) }
    end
    if not Rot.IsSpell(st.s) then return nil end
    return { s = spellKey(st.s), c = Rot.ValidCond(st.c) or "always", w = st.w == "skip" and "skip" or "wait" }
end

local function validRotation(r)
    if type(r) ~= "table" then return nil end
    local out = { name = (type(r.name) == "string" and r.name ~= "") and r.name:sub(1, 40) or "Rotation",
                  template = Rot.TEMPLATES[r.template] and r.template or nil, steps = {} }
    if type(r.steps) == "table" then
        for _, st in ipairs(r.steps) do
            local v = validStep(st)
            if v then out.steps[#out.steps + 1] = v else Rot.dropped = (Rot.dropped or 0) + 1 end
        end
    end
    local a = type(r.after) == "table" and r.after or {}
    local mode = (a.mode == "repeat" or a.mode == "free" or a.mode == "loop") and a.mode or "free"
    local from = math.floor(tonumber(a.from) or 1)
    if from < 1 then from = 1 end
    if from > #out.steps then from = math.max(1, #out.steps) end
    -- The priority loop: lines { s, c }, validated like the steps.
    local loop = {}
    if type(a.loop) == "table" then
        for _, l in ipairs(a.loop) do
            if type(l) == "table" and loopSpell(l.s) then
                loop[#loop + 1] = { s = spellKey(l.s), c = Rot.ValidCond(l.c) or "always" }
            else
                Rot.dropped = (Rot.dropped or 0) + 1
            end
        end
    end
    if type(a.loop) ~= "table" then loop = Rot.DefaultLoop() end
    out.after = { mode = mode, from = from, loop = loop }
    out.auto = r.auto               -- filtered by Rot.Validate (kinds are exclusive across rotations)
    return out
end

-- The shipped rotations of a new install (rotations stay off).
local function defaults() return { Rot.TEMPLATES.fondre(), Rot.TEMPLATES.stun(), Rot.TEMPLATES.smart() } end

-- Settings of the rotation mode kept beside the list (1.4.0): caution, the
-- multiplier of the expected damage in a group (Instinct's Eviscerate
-- overlay, 1 to 6); takeover, Instinct taking over an ignored sequence.
Rot.CAUTION = { min = 1, max = 6, default = 3 }
local function caution(v)
    v = math.floor(tonumber(v) or Rot.CAUTION.default)
    if v < Rot.CAUTION.min then v = Rot.CAUTION.min elseif v > Rot.CAUTION.max then v = Rot.CAUTION.max end
    return v
end

-- 1.9.0: a clean copy of the durations the user set, without the malformed
-- ones; the keys follow their spell's rank. (A value already there under the
-- new key is kept.) Whether a value has its spell's shape is known only once
-- the descriptions are read.
local function validEffects(t)
    local out, dropped = {}, 0
    for e, v in pairs(type(t) == "table" and t or {}) do
        local value = timed(e) and validDuration(v)
        local key = value and spellKey(e)
        local read = value and Book.Duration(key)
        if not value or (read and not sameShape(value, read)) then dropped = dropped + 1
        elseif key == e or t[key] == nil then out[key] = value end
    end
    return out, dropped
end

-- The spells some clause of some rotation follows as an effect (1.9.0): only
-- those start a timer, so that the journal is not filled by every cast.
-- Made again after any change of the rotations.
local followed
local function changedList() followed = nil end
function Rot.Followed(key)
    if not followed then
        followed = {}
        local function add(c)
            for _, k in ipairs(type(c) == "table" and c or {}) do if k.on == "effect" then followed[k.e] = true end end
        end
        for _, r in ipairs(Rot.db and Rot.db.list or {}) do
            for _, st in ipairs(r.steps) do add(st.c) end
            for _, l in ipairs(r.after.loop) do add(l.c) end
        end
    end
    return followed[key] == true
end

-- Repairs NightbladeDB.rotations in place (never raises).
function Rot.Validate()
    local db = NightbladeDB
    local R = db.rotations
    Rot.dropped = 0
    Rot.migrated = nil
    changedList()
    if type(R) ~= "table" or type(R.list) ~= "table" then
        R = { enabled = false, active = 1, list = defaults(), instinctAdded = true, shankCap = true }
    else
        local list = {}
        for _, r in ipairs(R.list) do
            local v = validRotation(r)
            if v then list[#list + 1] = v else Rot.dropped = Rot.dropped + 1 end
        end
        local added = R.instinctAdded == true
        if #list == 0 then list = defaults() added = true end
        -- 1.4.0: an existing list gets Instinct once; deleted, it stays gone.
        if not added then
            list[#list + 1] = Rot.TEMPLATES.smart()
            added = true
            Rot.migrated = "instinct added"
        end
        -- 1.4.1: Instinct's Shank line, « always » in 1.4.0, waits for 3 points
        -- or fewer (once: set back to « always » by hand, it stays).
        if R.shankCap ~= true then
            for _, r in ipairs(list) do
                if r.template == "smart" then
                    for _, l in ipairs(r.after.loop) do
                        if l.s == "shank" and l.c == "always" then
                            l.c = "le3"
                            Rot.migrated = (Rot.migrated and Rot.migrated .. ", " or "") .. "shank at 3 or fewer"
                        end
                    end
                end
            end
        end
        R = { enabled = R.enabled == true, autoPick = R.autoPick == true, active = math.floor(tonumber(R.active) or 1), list = list,
              instinctAdded = added, shankCap = true, caution = R.caution, takeover = R.takeover,
              effects = R.effects }
        if R.active < 1 or R.active > #list then R.active = 1 end
    end
    R.caution = caution(R.caution)
    R.takeover = R.takeover ~= false
    local lost
    R.effects, lost = validEffects(R.effects)
    Rot.dropped = Rot.dropped + lost
    -- Automatic choice: each rotation's target kinds, a kind in one rotation only.
    local taken = {}
    for _, r in ipairs(R.list) do
        local auto = {}
        if type(r.auto) == "table" then
            for k, v in pairs(r.auto) do
                if v == true and Rot.KIND_TEXT[k] and not taken[k] then auto[k] = true taken[k] = true
                elseif v ~= nil then Rot.dropped = Rot.dropped + 1 end
            end
        end
        r.auto = auto
    end
    R.autoPick = R.autoPick == true
    db.rotations = R
    Rot.db = R
    return R
end

function Rot.Current()
    local R = Rot.db
    return R and R.list[R.active]
end

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
-- takeover: Instinct plays the slot after an ignored sequence (1.4.0);
-- offKeys: the offensive casts in a row the sequence did not expect.
local S = { idx = 1, pass = 0, free = false, takeover = false }
Rot.state = S
local timers = {}               -- name -> { at, ends, dur }
Rot.timers = timers

local function journal(ev, extra)
    local db = NightbladeDB and NightbladeDB.diag
    if not db then return end
    db.rotation = db.rotation or {}
    local e = { t = GetTime(), ev = ev, idx = S.idx, pass = S.pass, rot = Rot.Current() and Rot.Current().name }
    if extra then for k, v in pairs(extra) do e[k] = v end end
    if #db.rotation >= 120 then table.remove(db.rotation, 1) end
    db.rotation[#db.rotation + 1] = e
end
Rot.Journal = journal

local function timerLeft(name, now)
    local t = timers[name]
    if not t then return 0 end
    local left = t.ends - (now or GetTime())
    return left > 0 and left or 0
end
Rot.TimerLeft = timerLeft

local function startTimer(name, dur)
    local now = GetTime()
    timers[name] = { at = now, ends = now + dur, dur = dur }
    journal("timer", { timer = name, dur = dur })
end

-- Combo points: readable on this client; the value just before a finisher
-- is kept (the drop may come before the cast event).
local cpNow, cpPrev, cpAt = 0, 0, 0
function Rot.CP()
    local v = Call(GetComboPoints, "player", "target")
    if IsSecret(v) then return nil end
    return Num(v) or 0
end
local function watchCP()
    local v = Rot.CP()
    if v and v ~= cpNow then cpPrev, cpNow, cpAt = cpNow, v, GetTime() end
end
function Rot.CPSpent() return (function() if cpNow > 0 then return cpNow end if GetTime() - cpAt <= 1 then return cpPrev end end)() end
local function cpSpent()
    if cpNow > 0 then return cpNow end
    if GetTime() - cpAt <= 1 then return cpPrev end
    return nil
end

local function stealthed() return Bool(Call(IsStealthed)) == true end
local function inCombat() return ns.InCombat() or Bool(Call(UnitAffectingCombat, "player")) == true end

---------------------------------------------------------------------------
-- Conditions and readiness
---------------------------------------------------------------------------
local function usable(key)
    local id = Book.Known(key)
    if not id then return nil, nil end
    local fn = (C_Spell and C_Spell.IsSpellUsable) or IsUsableSpell
    local u, noMana = Call(fn, id)
    return Bool(u), Bool(noMana)
end
Rot.Usable = usable

-- One clause of a composed condition (1.7.0). What an old key says goes
-- through that key, special cases included.
local function clauseHolds(k, now)
    local old = oldKey(k)
    if old then return Rot.Cond(old, now) end
    if k.on == "cp" then
        local cp = Rot.CP()
        if cp == nil then return k.op == "le" end       -- hidden: few points, as above
        if k.op == "ge" then return cp >= k.v end
        if k.op == "le" then return cp <= k.v end
        return cp == k.v
    end
    if k.on == "stealth" then return stealthed() == k.v end
    if k.on == "spell" then
        if k.t == "usable" then return (usable(k.s)) == true end
        return (Rot.Cooling(k.s) == true) == (k.t == "cd")
    end
    if k.t == "lt" then return timerLeft(k.e, now) < k.v end
    -- "Is running" and "is over" are opposites, from one answer: Rupture's
    -- and the Strike window's come from their old keys (the kill model's
    -- real expiry for the first, the game's usable flag for the second).
    local running
    if k.e == "rupture" then running = not Rot.Cond("norup", now)
    elseif k.e == "gs" then running = Rot.Cond("gswin", now)
    else running = timerLeft(k.e, now) > 0 end
    return running == (k.t == "on")
end

function Rot.Cond(c, now)
    if type(c) == "table" then
        for _, k in ipairs(c) do if not clauseHolds(k, now) then return false end end
        return true
    end
    if c == "always" then return true end
    if c == "stealth" then return stealthed() end
    if c == "cp5" or c == "lt5" or c == "cp3" or c == "le3" then
        local cp = Rot.CP()
        if cp == nil then return c == "lt5" or c == "le3" end
        if c == "cp5" then return cp >= 5 end
        if c == "cp3" then return cp >= 3 end
        if c == "le3" then return cp <= 3 end
        return cp < 5
    end
    if c == "gswin" then
        -- The timer bounds it; the game's usable flag (measured: false
        -- without the energy reason once the window is closed or consumed)
        -- closes it early, after a short grace.
        if timerLeft("gs", now) <= 0 then return false end
        local t = timers.gs
        if t and (now or GetTime()) - t.at >= 0.4 then
            local u, noMana = usable("garrote")
            if u == false and noMana == false then return false end
        end
        return true
    end
    if c == "stun" then return timerLeft("stun", now) > 0 end
    if c == "norup" then
        -- DoesItDiePlus's real expiry when it lists Rupture (it only adds
        -- certainty: just after the cast it may not list it yet), else our timer.
        local K = ns.modules.Kill
        if K and K.RuptureActive and K.RuptureActive(now) then return false end
        return timerLeft("rupture", now) <= 0
    end
    return true
end

-- Is the condition false only for its combo points? (They may arrive just
-- after the cast event: Rot.Evaluate then waits a moment.)
local function pointsPending(c, now)
    if type(c) ~= "table" then return c == "cp5" or c == "lt5" or c == "cp3" or c == "le3" end
    local points = false
    for _, k in ipairs(c) do
        if k.on == "cp" then points = true elseif not clauseHolds(k, now) then return false end
    end
    return points
end

-- The deadline a condition puts on its step, for the slot: the old key
-- "gswin" or "stun" (alone or as a clause) and its timer's name; "effect" and
-- the timer's name while a spell's effect must run (1.9.0); or nil.
function Rot.CondDeadline(c)
    if c == "gswin" then return "gswin", "gs" end
    if c == "stun" then return "stun", "stun" end
    if type(c) ~= "table" then return nil end
    for _, k in ipairs(c) do
        local old = oldKey(k)
        if old == "gswin" or old == "stun" then return Rot.CondDeadline(old) end
        if k.on == "effect" and k.t == "on" and timed(k.e) then return "effect", k.e end
    end
    return nil
end

-- Cooling (true / false / nil) from the readable flags, as the cooldown row.
local tmp = {}
function Rot.Cooling(key)
    local id = Book.Known(key)
    if not id then return nil end
    local s = ns.ReadCooldown(id, tmp)
    if s.enabled == false then return true end
    if s.start and s.dur then return s.dur > 1.6 and s.start + s.dur > GetTime() end
    if s.active == false then return false end
    if s.active == true then return s.gcd ~= true end
    return nil
end

-- State of a spell for the slot: "ready", "energy" (wait, dimmed), "cd"
-- (on cooldown), "unusable" (not usable for another reason).
function Rot.Readiness(key)
    if Rot.Cooling(key) == true then return "cd" end
    local u, noMana = usable(key)
    if u == false then return noMana and "energy" or "unusable" end
    return "ready"
end

---------------------------------------------------------------------------
-- Evaluation: walk the list from the pointer
---------------------------------------------------------------------------
local function skip(st, why)
    journal("skip", { why = why, step = st.br and "branch" or st.s })
    S.idx = S.idx + 1
end

-- Priority loop after the list ("Priority loop"), editable per
-- rotation: after the sequence, at every moment, the first line whose
-- condition holds and whose spell is ready; if none is ready, the first
-- whose condition holds and only lacks energy (shown dimmed).
function Rot.DefaultLoop()
    return { { s = "rupture", c = "norup" }, { s = "deathmark", c = "cp5" }, { s = "shank", c = "always" }, { s = "hemo", c = "always" } }
end
-- Instinct's priorities (1.4.0). Lines whose spell is unknown are skipped:
-- a rogue without Hemorrhage falls through to Sinister Strike.
Rot.INSTINCT = {
    { s = "cheap", c = "stealth" }, { s = "garrote", c = "gswin" }, { s = "ghostly", c = "always" },
    { s = "finisher", c = "cp5" }, { s = "shank", c = "le3" }, { s = "hemo", c = "always" }, { s = "sinister", c = "always" },
}
function Rot.InstinctLoop()
    local out = {}
    for i, l in ipairs(Rot.INSTINCT) do out[i] = { s = l.s, c = l.c } end
    return out
end

local function knownKey(k) return Book.Known(k) ~= nil end

-- The pseudo-spell "finisher", by plain logic only (the target's health is
-- for the display, Kill.lua): Rupture when it is not on the target; else
-- Death Mark when it is off cooldown and one of our bleeds is on the target,
-- unless a mark cast now would burst for less than Eviscerate at these
-- points; else Eviscerate. An unknown spell falls to the next rule.
-- Returns the real key (or nil) and the rule that chose it.
function Rot.ResolveFinisher(now)
    now = now or GetTime()
    if knownKey("rupture") and Rot.Cond("norup", now) then return "rupture", "no rupture" end
    local K = ns.modules.Kill
    local M = K and K.Model
    if knownKey("deathmark") and M and Rot.Cooling("deathmark") ~= true then
        local guid = K.TargetId and K.TargetId()
        if guid and (M.Has(guid, "rupture", now) or M.Has(guid, "garrote", now)) then
            local cp = Rot.CP()
            local burst = M.PredictMark and M.PredictMark(guid, cp, now)
            local evis = knownKey("evis") and cp and cp >= 1 and M.Execute(cp) or nil
            if not (burst and evis and burst < evis) then return "deathmark", "bleed on" end
            if knownKey("evis") then return "evis", "mark under eviscerate" end
        end
    end
    if knownKey("evis") then return "evis", "default" end
    return nil, "none known"
end

-- lines: the priority list (default: the active rotation's own loop).
function Rot.Loop(now, lines)
    if not lines then
        local R = Rot.Current()
        lines = R and R.after.loop or {}
    end
    local waiting
    for n, l in ipairs(lines) do
        if Rot.Cond(l.c, now) then
            local key, fin = l.s, nil
            if Rot.PSEUDO[key] then
                local why
                key, why = Rot.ResolveFinisher(now)
                fin = true
                if key ~= S.finisherKey then
                    S.finisherKey = key
                    journal("finisher", { key = key or "none", why = why })
                end
            end
            if key and knownKey(key) then
                local r = Rot.Readiness(key)
                if r == "ready" then return { key = key, state = "ready", loop = true, line = n, step = l, finisher = fin } end
                if r == "energy" and not waiting then waiting = { key = key, state = "energy", loop = true, line = n, step = l, finisher = fin } end
            end
        end
    end
    return waiting
end

-- The priorities Instinct plays when it takes over a sequence, and where
-- they come from: the rotation's own priorities when it ends in them
-- (mode "loop"); else the user's Instinct rotation, as edited; else the
-- built-in list. A template's loop that its rotation never plays (Melt
-- down repeats) is not used: it has neither Garrote nor Ghostly Strike.
function Rot.TakeoverLines(R)
    local own = R and R.after and R.after.loop
    if own and #own > 0 and R.after.mode == "loop" then return own, "own priorities" end
    for _, r in ipairs(Rot.db and Rot.db.list or {}) do
        if r.template == "smart" and r.after and r.after.loop and #r.after.loop > 0 then return r.after.loop, "instinct rotation" end
    end
    return Rot.INSTINCT, "built-in"
end

-- Returns { key, state, step, idx } or nil (nothing to show).
function Rot.Evaluate(now)
    local R = Rot.Current()
    if not R then return nil end
    if S.takeover then return Rot.Loop(now, Rot.TakeoverLines(R)) end
    -- No steps: valid only as pure priorities (Instinct).
    if #R.steps == 0 then
        if R.after.mode == "loop" then return Rot.Loop(now) end
        return nil
    end
    if S.free then return nil end
    now = now or GetTime()
    for _ = 1, 40 do
        if S.idx > #R.steps then
            local a = R.after
            if a.mode == "repeat" then
                S.idx = math.min(a.from, #R.steps)
                S.pass = S.pass + 1
                journal("repeat", { from = S.idx })
            elseif a.mode == "loop" then
                return Rot.Loop(now)
            else
                S.free = true
                journal("free play")
                return nil
            end
        else
            local st = R.steps[S.idx]
            local key = st.br and (Rot.Cond(st.c, now) and st.a or st.b) or st.s
            if not knownKey(key) then
                skip(st, "unknown spell")
            elseif not st.br and not Rot.Cond(st.c, now) then
                -- Combo points may arrive just after the cast event: a points
                -- condition is not judged false in the first moment after a cast.
                if pointsPending(st.c, now) and S.lastCast and now - S.lastCast < Rot.SETTLE then
                    return { key = key, state = "energy", step = st, idx = S.idx, settling = true }
                end
                skip(st, "condition")
            else
                local r = Rot.Readiness(key)
                if r == "energy" then return { key = key, state = "energy", step = st, idx = S.idx } end
                if r ~= "ready" then
                    if (st.w or "wait") == "skip" and not st.br then
                        skip(st, r == "cd" and "on cooldown" or "unusable")
                    else
                        return { key = key, state = r == "cd" and "cd" or "energy", step = st, idx = S.idx }
                    end
                else
                    return { key = key, state = "ready", step = st, idx = S.idx }
                end
            end
        end
    end
    return nil
end

---------------------------------------------------------------------------
-- Ownership of the slot
---------------------------------------------------------------------------
function Rot.Enabled()
    return Rot.db and Rot.db.enabled == true and Rot.Current() ~= nil
end

-- Does the rotation own the slot right now? (enabled, a hostile target, in
-- combat or stealthed before the pull, sequence not ended in free play).
-- When it does, nothing else (Shank, the Ghostly Strike -> Garrote window,
-- other "to cast" reminders) takes the slot.
function Rot.Owns()
    if not Rot.Enabled() or ns.db.advice == "aucun" or S.free then return false end
    if not ns.HostileTarget() then return false end
    return inCombat() or stealthed()
end

-- What the slot shows when the rotation owns it, or nil (the 0.5.2
-- behaviour applies: reminders, Garrote window, ...).
function Rot.Next()
    if not Rot.Enabled() or ns.db.advice == "aucun" then return nil end
    if not ns.HostileTarget() then return nil end
    local fighting = inCombat()
    if not fighting and not stealthed() then return nil end      -- before the pull: only stealthed
    return Rot.Evaluate()
end

---------------------------------------------------------------------------
-- Casts, timers, resets
---------------------------------------------------------------------------
-- Durations from the descriptions, when exactly one plausible number fits.
local function fromDescription(key, lo, hi)
    local id = ns.SPELLS[key] and ns.SPELLS[key].known
    if not id then return nil end
    local fn = (C_Spell and C_Spell.GetSpellDescription) or GetSpellDescription
    local d = ns.Str(Call(fn, id))
    if not d then return nil end
    local found
    for n, rest in d:gmatch("(%d+%.?%d*)%s*(.?)") do
        local v = tonumber(n)
        if rest ~= "%" and v and v >= lo and v <= hi then
            if found then return nil end
            found = v
        end
    end
    return found
end
function Rot.ReadDurations()
    Rot.read.cheap = fromDescription("cheap", 3, 10)
    Rot.read.garrote = fromDescription("garrote", 10, 30)
    journal("durations", { cheap = Rot.read.cheap or "table", garrote = Rot.read.garrote or "table" })
end
local function dur(name, cp)
    if name == "stunCheap" and Rot.read.cheap then return Rot.read.cheap end
    if name == "garrote" and Rot.read.garrote then return Rot.read.garrote end
    local d = Rot.DUR[name]
    if type(d) == "function" then return d(cp) end
    return d
end
Rot.Duration = dur

-- 1.9.0: the timer of a spell's own effect, for the points just spent when it
-- depends on them.
local function startEffect(key)
    local value = Rot.EffectDuration(key)
    if type(value) == "table" then value = value[math.max(1, math.min(cpSpent() or 1, 5))] end
    if value then startTimer(key, value) end
end

local function onTimers(key)
    if key == "ghostly" then startTimer("gs", dur("gs"))
    elseif key == "cheap" then startTimer("stun", dur("stunCheap"))
    elseif key == "kidney" then startTimer("stun", dur("stunKidney", cpSpent()))
    elseif key == "garrote" then timers.gs = nil end
    -- Rupture, Garrote and Death Mark always; another spell when followed.
    if IS_EFFECT[key] or Rot.Followed(key) then startEffect(key) end
end

Rot.fired = 0
-- Our own successful cast.
Rot.SETTLE = 0.4
function Rot.OnCast(key)
    if not key then return end
    S.lastCast = GetTime()
    onTimers(key)
    local R = Rot.Current()
    if not (Rot.Enabled() and R) then return end
    if S.free then return end
    if S.takeover then
        Rot.fired = Rot.fired + 1
        journal("cast", { key = key, move = "takeover" })
        return
    end
    local st = R.steps[S.idx]
    if st then
        local want = st.br and (Rot.Cond(st.c) and st.a or st.b) or st.s
        if st.br then
            if key == st.a then
                S.idx = S.idx + 1 Rot.fired = Rot.fired + 1 S.offKeys = nil
                journal("cast", { key = key, move = "branch A, next" })
                return
            elseif key == st.b then
                Rot.fired = Rot.fired + 1 S.offKeys = nil
                journal("cast", { key = key, move = "branch B, stays" })
                return
            end
        elseif key == want then
            S.idx = S.idx + 1 Rot.fired = Rot.fired + 1 S.offKeys = nil
            journal("cast", { key = key, move = "next" })
            return
        end
    end
    for j = S.idx + 1, #R.steps do
        local s2 = R.steps[j]
        if s2.s == key or (s2.br and s2.a == key) then
            S.idx = j + 1 Rot.fired = Rot.fired + 1 S.offKeys = nil
            journal("cast", { key = key, move = "jump", to = S.idx })
            return
        end
    end
    journal("cast", { key = key, move = "none" })
    -- Off the script: two offensive casts in a row hand the slot to Instinct
    -- (only while a step is pending and the rotation shows in the slot).
    if st and Rot.OFFENSIVE[key] and Rot.db.takeover ~= false and Rot.Owns() then
        S.offKeys = S.offKeys or {}
        S.offKeys[#S.offKeys + 1] = key
        if #S.offKeys >= 2 then Rot.TakeOver(S.offKeys[#S.offKeys - 1], key) end
    end
end

-- Instinct takes over the sequence until the fight ends or the target
-- changes (Rot.Restart clears it).
function Rot.TakeOver(first, second)
    local R = Rot.Current()
    S.takeover = true
    S.offKeys = nil
    journal("takeover", { first = first, second = second, lines = select(2, Rot.TakeoverLines(R)) })
    local U = ns.modules.RotationUI
    if U and R then U.Toast(L("%s: Instinct takes over", R.name)) end
end

-- Restart at the first step (the walk skips what does not hold).
function Rot.Restart(why)
    S.idx, S.free = 1, false
    S.takeover, S.offKeys = false, nil
    S.pass = S.pass + 1
    journal("reset", { why = why })
    Rot.Changed()
end
-- What sat on the target is forgotten with it; an effect on the player
-- (Slice and Dice, Sprint: 1.9.0) goes on.
function Rot.ClearTargetTimers()
    timers.stun, timers.rupture, timers.garrote, timers.deathmark = nil, nil, nil, nil
    for key in pairs(timers) do
        if timed(key) and Book.OnTarget(key) then timers[key] = nil end
    end
end

function Rot.Changed()
    local R = ns.modules.Reminders
    if R and R.UpdateSlot then R.UpdateSlot() end
    local U = ns.modules.RotationUI
    if U and U.Label then U.Label() end
    local E = ns.modules.RotationEditor
    if E and E.Refresh then E.Refresh() end
end

-- 1.8.0: a spellbook spell advances its step too. It is recognised by name as
-- well (other ranks), and one cast may be announced under several ids of the
-- same name (a strike of both weapons): within half a second, less than the
-- global cooldown, the same "#" spell counts once.
local lastBookKey, lastBookAt
local function castKey(id)
    local key = Book.CastKey(id)
    if not Book.Id(key) then return key end
    local now = GetTime()
    if key == lastBookKey and now - lastBookAt < 0.5 then return nil end
    lastBookKey, lastBookAt = key, now
    return key
end
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
    local id = Num(spellID)
    if not id then return end
    watchCP()
    Rot.OnCast(castKey(id))
    Rot.Changed()
end, "player")
ns.On("PLAYER_REGEN_ENABLED", function()
    timers.gs = nil
    Rot.ClearTargetTimers()
    if S.idx ~= 1 or S.free or S.takeover or S.offKeys then Rot.Restart("combat end") end
end)
local lastTarget
ns.On("PLAYER_TARGET_CHANGED", function()
    local g = ns.Str(Call(UnitGUID, "target"))
    if g ~= lastTarget then
        lastTarget = g
        Rot.ClearTargetTimers()
        if inCombat() or S.takeover or S.offKeys then Rot.Restart("target changed") end
    end
end)
ns.On("UNIT_HEALTH", function()
    if Bool(Call(UnitIsDeadOrGhost, "target")) == true and inCombat() and not S.deadSeen then
        S.deadSeen = true
        Rot.ClearTargetTimers()
        Rot.Restart("target dead")
    elseif Bool(Call(UnitIsDeadOrGhost, "target")) ~= true then
        S.deadSeen = nil
    end
end, "target")
local wasStealthed = false
local function stealthCheck()
    local now = stealthed()
    if now and not wasStealthed and inCombat() then Rot.Restart("stealth again") end
    wasStealthed = now
end
ns.On("UPDATE_STEALTH", stealthCheck)
ns.On("UNIT_POWER_UPDATE", function() watchCP() end, "player")
ns.OnTick(function() watchCP() stealthCheck() end)

---------------------------------------------------------------------------
-- Toggle, next rotation (click, binding, slash; in or out of combat)
---------------------------------------------------------------------------
function Rot.SetEnabled(on)
    Rot.db.enabled = on and true or false
    Rot.Restart(on and "rotation on" or "rotation off")
    if ns.modules.RotationUI then ns.modules.RotationUI.Toast(on and L("Rotation: %s", Rot.Current().name) or L["Rotation off"]) end
end
function Rot.Toggle() Rot.SetEnabled(not Rot.db.enabled) end
-- source: "auto" for the automatic choice; anything else is the user's
-- own choice, which holds until the next target change.
function Rot.SetActive(i, quiet, source)
    local R = Rot.db
    if not R.list[i] then return false end
    R.active = i
    local A = ns.modules.RotationAuto
    if A then A.Chosen(i, source) end
    Rot.Restart("rotation changed")
    if not quiet and ns.modules.RotationUI then
        ns.modules.RotationUI.Toast(R.enabled and L("Rotation: %s", R.list[i].name) or L("Rotation: %s (off)", R.list[i].name))
    end
    return true
end
function Rot.NextRotation()
    local R = Rot.db
    return Rot.SetActive(R.active % #R.list + 1)
end
function Rot.Find(name)
    name = name and name:lower()
    for i, r in ipairs(Rot.db.list) do
        if r.name:lower() == name then return i end
    end
    for i, r in ipairs(Rot.db.list) do
        if r.name:lower():find(name, 1, true) then return i end
    end
end

-- Key bindings (Bindings.xml).
function Nightblade_RotationToggle() if Rot.db then Rot.Toggle() end end
function Nightblade_RotationNext() if Rot.db then Rot.NextRotation() end end
-- Their names: English until the saved language is known (ADDON_LOADED, below).
BINDING_NAME_NIGHTBLADE_ROTATION_TOGGLE = "Toggle the rotation"
BINDING_NAME_NIGHTBLADE_ROTATION_NEXT = "Next rotation"

---------------------------------------------------------------------------
-- Editing (settings window); every change restarts the active sequence.
---------------------------------------------------------------------------
function Rot.Edited(i)
    changedList()
    if i == nil or i == Rot.db.active then Rot.Restart("rotation edited") end
end
function Rot.New()
    changedList()
    local list = Rot.db.list
    list[#list + 1] = { name = L["New rotation"], steps = { { s = "cheap", c = "stealth", w = "wait" } }, after = { mode = "free", from = 1, loop = Rot.DefaultLoop() } }
    return #list
end
function Rot.Duplicate(i)
    local r = Rot.db.list[i]
    if not r then return end
    local c = validRotation(r)
    c.name = L("%s (copy)", r.name):sub(1, 40)
    c.template = nil
    c.auto = {}                     -- a target kind belongs to one rotation only
    changedList()
    local list = Rot.db.list
    list[#list + 1] = c
    return #list
end
function Rot.FromTemplate(key)
    local f = Rot.TEMPLATES[key]
    if not f then return end
    changedList()
    local list = Rot.db.list
    list[#list + 1] = f()
    return #list
end
function Rot.Delete(i)
    local list = Rot.db.list
    if #list < 2 or not list[i] then return false end
    table.remove(list, i)
    changedList()
    if Rot.db.active == i then Rot.db.active = 1 Rot.Edited()
    elseif Rot.db.active > i then Rot.db.active = Rot.db.active - 1 end
    return true
end
function Rot.Rename(i, name)
    local r = Rot.db.list[i]
    if r and type(name) == "string" and name ~= "" then r.name = name:sub(1, 40) end
end
function Rot.ResetTemplate(i)
    local r = Rot.db.list[i]
    if not (r and r.template and Rot.TEMPLATES[r.template]) then return false end
    local fresh = Rot.TEMPLATES[r.template]()
    fresh.name = r.name
    fresh.auto = r.auto or {}       -- the target kinds stay with the rotation
    Rot.db.list[i] = fresh
    Rot.Edited(i)
    return true
end
function Rot.Move(i, from, to)
    local r = Rot.db.list[i]
    if not r or not r.steps[from] or to < 1 or to > #r.steps or from == to then return false end
    local st = table.remove(r.steps, from)
    table.insert(r.steps, to, st)
    Rot.Edited(i)
    return true
end
function Rot.AddStep(i, key)
    local r = Rot.db.list[i]
    if not r then return end
    if key == "branch" then r.steps[#r.steps + 1] = { br = true, c = "cp5", a = "deathmark", b = "hemo" }
    elseif Rot.IsSpell(key) then r.steps[#r.steps + 1] = { s = spellKey(key), c = "always", w = "wait" } end
    Rot.Edited(i)
end
function Rot.DeleteStep(i, n)
    local r = Rot.db.list[i]
    if not (r and r.steps[n]) then return end
    table.remove(r.steps, n)
    if r.after.from > #r.steps then r.after.from = math.max(1, #r.steps) end
    Rot.Edited(i)
end
function Rot.SetStep(i, n, field, value)
    local r = Rot.db.list[i]
    local st = r and r.steps[n]
    if not st then return end
    st[field] = value
    r.steps[n] = validStep(st) or st
    Rot.Edited(i)
end
function Rot.AddLoop(i, key)
    local r = Rot.db.list[i]
    if r and loopSpell(key) then r.after.loop[#r.after.loop + 1] = { s = spellKey(key), c = "always" } Rot.Edited(i) end
end
function Rot.DeleteLoop(i, n)
    local r = Rot.db.list[i]
    if r and r.after.loop[n] then table.remove(r.after.loop, n) Rot.Edited(i) end
end
function Rot.MoveLoop(i, from, to)
    local r = Rot.db.list[i]
    local l = r and r.after.loop
    if not l or not l[from] or to < 1 or to > #l or from == to then return false end
    table.insert(l, to, table.remove(l, from))
    Rot.Edited(i)
    return true
end
function Rot.SetLoop(i, n, field, value)
    local r = Rot.db.list[i]
    local line = r and r.after.loop[n]
    if not line then return end
    if field == "c" then line.c = Rot.ValidCond(value) or line.c end
    if field == "s" and loopSpell(value) then line.s = spellKey(value) end
    Rot.Edited(i)
end
-- Settings of the mode (1.4.0).
function Rot.SetCaution(v)
    Rot.db.caution = caution(v)
    local K = ns.modules.Kill
    if K and K.Update then K.Update() end
end
function Rot.SetTakeover(on)
    Rot.db.takeover = on and true or false
    if not on and (S.takeover or S.offKeys) then Rot.Restart("takeover off") end
end
function Rot.SetAfter(i, mode, from)
    local r = Rot.db.list[i]
    if not r then return end
    if mode then r.after.mode = mode end
    if from then r.after.from = math.max(1, math.min(from, #r.steps)) end
    Rot.Edited(i)
end

-- 1.8.0, after each reading of the spellbook: the saved "#" keys whose spell
-- has another rank now (or a key of its own in ns.SPELLS) are written again,
-- through the validation. The lines stay the same tables: the editor's rule
-- window holds on to them.
function Rot.FollowBook()
    if not Rot.db then return end
    local total = 0
    for i, r in ipairs(Rot.db.list) do
        rewritten = 0
        for _, st in ipairs(r.steps) do
            for k, v in pairs(validStep(st) or {}) do st[k] = v end
        end
        for _, l in ipairs(r.after.loop) do l.s, l.c = spellKey(l.s), Rot.ValidCond(l.c) or l.c end
        if rewritten > 0 then
            total = total + rewritten
            Rot.Edited(i)
        end
    end
    -- 1.9.0: the user's durations too, whose shape can be checked now.
    rewritten = 0
    local lost
    Rot.db.effects, lost = validEffects(Rot.db.effects)
    total = total + rewritten
    if lost > 0 then journal("effect durations", { dropped = lost }) end
    changedList()
    if total > 0 then journal("spell keys", { rewritten = total }) end
end
ns.Listen("SPELLBOOK_READ", function(_, changed)
    if changed then journal("spellbook", { tabs = #Book.lines, spells = Book.count }) end
    Rot.FollowBook()
end)

---------------------------------------------------------------------------
ns.On("ADDON_LOADED", function(_, name)
    if name == ADDON then
        BINDING_NAME_NIGHTBLADE_ROTATION_TOGGLE = L["Toggle the rotation"]
        BINDING_NAME_NIGHTBLADE_ROTATION_NEXT = L["Next rotation"]
        local ok = pcall(Rot.Validate)
        if not ok then NightbladeDB.rotations = nil pcall(Rot.Validate) end
    end
end)
ns.Listen("BUILT", function()
    if not Rot.db then Rot.Validate() end
    Rot.ReadDurations()
    if Rot.dropped and Rot.dropped > 0 then journal("validated", { dropped = Rot.dropped }) end
    if Rot.migrated then journal("migrated", { what = Rot.migrated }) end
end)
