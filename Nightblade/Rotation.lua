-- Rotation mode: an ordered list of steps the user edits (two templates
-- shipped). In combat the centre slot shows only the next action; the list
-- advances when the player really casts the suggested spell (own
-- UNIT_SPELLCAST_SUCCEEDED, any rank). Casting a later step's spell jumps
-- just after it; other casts change nothing.
--
-- Nothing about the target, nor the player's own auras, is readable in
-- combat: durations (Ghostly Strike window, stuns, Rupture, Garrote, Death
-- Mark) are our own timers started on the player's casts.
--
-- Saved in NightbladeDB.rotations = { enabled, active, list = { { name,
-- template, steps = { { s, c, w } | { br = true, c, a, b } }, after = {
-- mode = "repeat" | "free" | "loop", from, loop = { { s, c } } } } },
-- instinctAdded, shankCap, caution, takeover }. Validated on load.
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
-- Spells a step may use (keys of ns.SPELLS), in the picker's order.
Rot.SPELLS = { "cheap", "ambush", "garrote", "hemo", "ghostly", "sinister", "backstab", "shank", "rupture", "deathmark",
               "kidney", "evis", "snd", "gouge", "blind", "sprint", "vanish", "evasion" }
Rot.IS_SPELL = {}
for _, k in ipairs(Rot.SPELLS) do Rot.IS_SPELL[k] = true end
-- Short hint under the name in the editor.
Rot.HINT = translated({ cheap = "from stealth", ambush = "from stealth", garrote = "bleed",
             hemo = "+1 point", ghostly = "+1 point, cooldown", sinister = "+1 point", backstab = "+1 point",
             shank = "+1 point, cooldown", rupture = "finisher, bleed", deathmark = "finisher",
             kidney = "finisher, stuns", evis = "finisher", snd = "finisher", gouge = "incapacitates",
             blind = "control", sprint = "cooldown", vanish = "cooldown", evasion = "cooldown" })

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
Rot.BRANCH_CONDS = { "cp5", "lt5", "cp3", "le3", "gswin", "norup", "stun", "stealth" }
-- Short labels for closed menu buttons (the open menu keeps the full sentences).
Rot.COND_SHORT = translated({ always = "always", stealth = "in stealth", cp5 = "at 5 points", lt5 = "under 5 points",
                   cp3 = "3 points or more", le3 = "3 points or fewer", gswin = "Strike window", stun = "until the stun ends",
                   norup = "Rupture over" })
Rot.TIMER_NOTE = translated({
    gswin = "Timer: window after your last successful Ghostly Strike (setting, 7 s). The game also says whether Garrote is usable.",
    stun = "Timer: 4 s after your Cheap Shot, or 1 s + 1 s per point after your Kidney Shot. A resisted or broken stun cannot be seen.",
    norup = "Timer: Rupture's duration since your last cast (8 to 16 s depending on the points). Starts over when the target changes.",
    stealth = "Read live: the addon knows whether you are in stealth.",
    cp5 = "Read live: combo points.", lt5 = "Read live: combo points.", cp3 = "Read live: combo points.",
    le3 = "Read live: combo points.",
    always = "The step shows as soon as the previous one is done.",
})
-- 1.4.0: a loop line may name the pseudo-spell "finisher" instead of a real
-- spell (never a step): resolved to Rupture, Death Mark or Eviscerate by
-- Rot.ResolveFinisher before anything is shown or compared.
Rot.PSEUDO = { finisher = true }
Rot.HINT_PSEUDO = translated({ finisher = "Rupture if missing, Death Mark on a bleed, else Eviscerate" })
local function loopSpell(k) return Rot.IS_SPELL[k] or Rot.PSEUDO[k] or false end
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
Rot.TEMPLATE_HINTS = translated({ fondre = "melee that can neither stun nor flee", stun = "chain the stuns, then move away",
                                  smart = "no script: the best strike at every moment" })

---------------------------------------------------------------------------
-- Saved data and validation
---------------------------------------------------------------------------
local function validStep(st)
    if type(st) ~= "table" then return nil end
    if st.br then
        local c = Rot.COND_TEXT[st.c] and st.c or "cp5"
        if not (Rot.IS_SPELL[st.a] and Rot.IS_SPELL[st.b]) then return nil end
        return { br = true, c = c, a = st.a, b = st.b }
    end
    if not Rot.IS_SPELL[st.s] then return nil end
    return { s = st.s, c = Rot.COND_TEXT[st.c] and st.c or "always", w = st.w == "skip" and "skip" or "wait" }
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
                loop[#loop + 1] = { s = l.s, c = Rot.COND_TEXT[l.c] and l.c or "always" }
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

-- Repairs NightbladeDB.rotations in place (never raises).
function Rot.Validate()
    local db = NightbladeDB
    local R = db.rotations
    Rot.dropped = 0
    Rot.migrated = nil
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
              instinctAdded = added, shankCap = true, caution = R.caution, takeover = R.takeover }
        if R.active < 1 or R.active > #list then R.active = 1 end
    end
    R.caution = caution(R.caution)
    R.takeover = R.takeover ~= false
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
    local id = ns.SPELLS[key] and ns.SPELLS[key].known
    if not id then return nil, nil end
    local fn = (C_Spell and C_Spell.IsSpellUsable) or IsUsableSpell
    local u, noMana = Call(fn, id)
    return Bool(u), Bool(noMana)
end
Rot.Usable = usable

function Rot.Cond(c, now)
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

-- Cooling (true / false / nil) from the readable flags, as the cooldown row.
local tmp = {}
function Rot.Cooling(key)
    local id = ns.SPELLS[key] and ns.SPELLS[key].known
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

local function knownKey(k) return ns.SPELLS[k] ~= nil and ns.SPELLS[k].known ~= nil end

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
            if not (ns.SPELLS[key] and ns.SPELLS[key].known) then
                skip(st, "unknown spell")
            elseif not st.br and not Rot.Cond(st.c, now) then
                -- Combo points may arrive just after the cast event: a points
                -- condition is not judged false in the first moment after a cast.
                if (st.c == "cp5" or st.c == "lt5" or st.c == "cp3" or st.c == "le3") and S.lastCast and now - S.lastCast < Rot.SETTLE then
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

local function onTimers(key)
    if key == "ghostly" then startTimer("gs", dur("gs"))
    elseif key == "cheap" then startTimer("stun", dur("stunCheap"))
    elseif key == "kidney" then startTimer("stun", dur("stunKidney", cpSpent()))
    elseif key == "rupture" then startTimer("rupture", dur("rupture", cpSpent()))
    elseif key == "garrote" then startTimer("garrote", dur("garrote")) timers.gs = nil
    elseif key == "deathmark" then startTimer("deathmark", dur("deathmark")) end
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
function Rot.ClearTargetTimers()
    timers.stun, timers.rupture, timers.garrote, timers.deathmark = nil, nil, nil, nil
end

function Rot.Changed()
    local R = ns.modules.Reminders
    if R and R.UpdateSlot then R.UpdateSlot() end
    local U = ns.modules.RotationUI
    if U and U.Label then U.Label() end
    local E = ns.modules.RotationEditor
    if E and E.Refresh then E.Refresh() end
end

ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
    local id = Num(spellID)
    if not id then return end
    watchCP()
    Rot.OnCast(ns.SPELL_KEY[id])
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
    if i == nil or i == Rot.db.active then Rot.Restart("rotation edited") end
end
function Rot.New()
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
    local list = Rot.db.list
    list[#list + 1] = c
    return #list
end
function Rot.FromTemplate(key)
    local f = Rot.TEMPLATES[key]
    if not f then return end
    local list = Rot.db.list
    list[#list + 1] = f()
    return #list
end
function Rot.Delete(i)
    local list = Rot.db.list
    if #list < 2 or not list[i] then return false end
    table.remove(list, i)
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
    elseif Rot.IS_SPELL[key] then r.steps[#r.steps + 1] = { s = key, c = "always", w = "wait" } end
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
    if r and loopSpell(key) then r.after.loop[#r.after.loop + 1] = { s = key, c = "always" } Rot.Edited(i) end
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
    if field == "c" and Rot.COND_TEXT[value] then line.c = value end
    if field == "s" and loopSpell(value) then line.s = value end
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
