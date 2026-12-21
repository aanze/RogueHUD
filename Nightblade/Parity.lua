-- « Kill marks »: side-by-side check of our numbers against DoesItDiePlus's
-- while it is loaded. Its DoT API gives plain numbers (GetRemainingDamage,
-- GetDoTs: per DoT { name, spellID, damage, ... }); ours come from
-- KillModel.lua. Logged to NightbladeDB.diag.parity (capped), at each bleed
-- cast or refresh (a moment later, once both have seen the cast) and every
-- few seconds while a bleed runs; running totals in diag.parityStats give
-- the summary line of the settings. The Eviscerate estimate is not in its
-- API (only DoT, CastPrediction, HealPrediction, SpellDamageInfo and Frames
-- are published), so it cannot be compared; the journal says so once.
local ADDON, ns = ...
local P = {}
ns.modules.Parity = P

local Call, Str = ns.Call, ns.Str
local L = ns.L
local K = ns.modules.Kill

P.CAP = 120          -- journal lines kept
P.EVERY = 3          -- seconds between samples while a bleed runs
P.AFTER_CAST = 0.3   -- both addons have handled the cast by then
-- Journal names (developer side, English).
P.NAMES = { rupture = "Rupture", garrote = "Garrote", deathmark = "Death Mark" }

local function db()
    local d = NightbladeDB and NightbladeDB.diag
    if not d then return nil end
    d.parity = d.parity or {}
    d.parityStats = d.parityStats or { n = 0, sumAbs = 0, max = 0 }
    return d
end

local function round1(x) return math.floor(x * 10 + 0.5) / 10 end

-- Theirs, per our key, from GetDoTs (plain numbers), and the total.
function P.Theirs()
    local api = K.Api()
    if not api then return nil end
    local by, total = {}, nil
    if type(api.GetDoTs) == "function" then
        local ok, list = pcall(api.GetDoTs, "target")
        if ok and type(list) == "table" then
            for _, e in ipairs(list) do
                local key = type(e.spellID) == "number" and ns.SPELL_KEY[e.spellID]
                if key and type(e.damage) == "number" and not e.remote then by[key] = (by[key] or 0) + e.damage end
            end
        end
    end
    local ok, d = pcall(api.GetRemainingDamage, "target")
    if ok and type(d) == "number" then total = d end
    return by, total
end

local function add(entry)
    local d = db()
    if not d then return end
    if #d.parity >= P.CAP then table.remove(d.parity, 1) end
    d.parity[#d.parity + 1] = entry
end

-- One sample: per spell either side has, and the total.
function P.Sample(why, cp)
    local d = db()
    if not d then return end
    local theirs, theirTotal = P.Theirs()
    if not theirs then return end
    local guid = K.TargetId()
    local ourTotal, ours = K.Model.Total(guid)
    local keys = {}
    for k in pairs(ours) do keys[k] = true end
    for k in pairs(theirs) do keys[k] = true end
    local any = false
    for key in pairs(keys) do
        local o, t = ours[key] or 0, theirs[key] or 0
        local e = { t = GetTime(), why = why, spell = P.NAMES[key] or key, cp = cp or "?",
                    ours = math.floor(o + 0.5), theirs = math.floor(t + 0.5) }
        if t > 0 then
            local diff = (o - t) / t * 100
            e.diff = round1(diff)
            local s = d.parityStats
            s.n = s.n + 1
            s.sumAbs = s.sumAbs + math.abs(diff)
            if math.abs(diff) > s.max then s.max = math.abs(diff) end
        end
        add(e)
        any = true
    end
    if any and theirTotal then
        add({ t = GetTime(), why = why, spell = "total", ours = math.floor(ourTotal + 0.5), theirs = theirTotal,
              diff = theirTotal > 0 and round1((ourTotal - theirTotal) / theirTotal * 100) or nil })
    end
    if not d.parityExecNote then
        d.parityExecNote = true
        add({ t = GetTime(), spell = "Eviscerate", note = "not comparable: its API does not publish the execute estimate" })
    end
    P.lastAt = GetTime()
end

function P.OnBleedCast(key, cp)
    if not K.Api() then return end
    if C_Timer and C_Timer.After then
        C_Timer.After(P.AFTER_CAST, function() P.Sample(key == "deathmark" and "mark" or "cast", cp) end)
    end
end

-- Every few seconds while one side has a bleed on the target.
local acc = 0
ns.OnTick(function()
    acc = acc + 0.1
    if acc < P.EVERY then return end
    acc = 0
    if not K.Api() then return end
    local guid = K.TargetId()
    local ours = guid and select(1, K.Model.Total(guid)) or 0
    local theirs, total = P.Theirs()
    if ours > 0 or (total and total > 0) then P.Sample("follow") end
end)

-- « Gap with DoesItDie: average x %, max y % over n samples » (settings window)
function P.Summary()
    if not K.Api() then return L["Gap with DoesItDie: DoesItDie is not loaded."] end
    local d = db()
    local s = d and d.parityStats
    if not s or s.n == 0 then return L["Gap with DoesItDie: no sample yet."] end
    return L("Gap with DoesItDie: average %.1f %%, max %.1f %% over %d samples", s.sumAbs / s.n, s.max, s.n)
end

function P.Reset()
    local d = db()
    if not d then return end
    d.parity, d.parityStats, d.parityExecNote = {}, { n = 0, sumAbs = 0, max = 0 }, nil
end
