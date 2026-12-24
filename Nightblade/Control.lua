-- Loss of control (1.12.1), journal only: a measure, nothing is drawn and
-- the estimates do not use it yet.
--
-- A Death Mark's white swings are counted by the time auto attack is on
-- (KillModel.lua, M.IntegrateWhite). Stunned, auto attack stays on and no
-- swing lands: the gauge went on climbing, and the largest gaps between an
-- estimate and its burst were seen on stunned marks (player, 2026-12-24).
-- Before the model stops the count, the fights must show what the game
-- says of a stun in combat, where so much is hidden. Three answers are
-- read, each one maybe hidden, missing or blind to a stun:
--   count    how many losses of control are active (C_LossOfControl), and
--            the first one's kind, spell and time left;
--   control  HasFullControl();
--   spell    the lockout a loss of control puts on Sinister Strike (a stun
--            locks it; a silence or a root should not).
-- They are read on the game's events (LOSS_OF_CONTROL_ADDED / _UPDATE,
-- PLAYER_CONTROL_LOST / _GAINED) and by the 10 Hz ticker in combat, which
-- alone can see a loss end if no event comes.
--
-- What is kept (NightbladeDB.killModel, across sessions):
--   dmlog[].control   the fight's lines, "<ms><code>n<count>f<control>l<lock>
--                     [:<kind>/<spell>/<seconds left>]", ms as the hits and
--                     the casts of that fight. code: A added, U update,
--                     L control lost, G control gained, T seen by the
--                     ticker. count: a number; control: 1 full, 0 lost;
--                     lock: the lockout's seconds, 0 without one. "s" where
--                     the game hides the answer, "-" where there is none.
--   dmlog[].bursts[].lost / lostBy   seconds of the mark's window without
--                     control, and the answer that said so (KillModel.lua).
--   control.events    events seen, by name.
--   control.answers   what the game answered, once per distinct answer
--                     (lock: the types of the lockout's start / duration,
--                     then of its duration object where the game has one).
--   control.combatLog whether the game can write its combat log to a file
--                     (LoggingCombat), read at login.
local ADDON, ns = ...
local T = {}
ns.modules.Control = T

local Call, IsSecret, Num, Str, Bool = ns.Call, ns.IsSecret, ns.Num, ns.Str, ns.Bool
local M = ns.modules.Kill.Model

T.ANSWERS = 40
T.CODES = { LOSS_OF_CONTROL_ADDED = "A", LOSS_OF_CONTROL_UPDATE = "U", PLAYER_CONTROL_LOST = "L", PLAYER_CONTROL_GAINED = "G" }
-- Codes whose line is written even when nothing changed since the last one.
T.ALWAYS = { A = true, L = true, G = true }

-- Plain numbers for the three answers, compared by the ticker without
-- building anything: the value itself, -1 hidden, -2 no answer.
local HIDDEN, NONE = -1, -2
local last = { n = NONE, f = NONE, l = NONE }
local lastSig

local function typed(v)
    if IsSecret(v) then return "secret" end
    if v == nil then return "nil" end
    return type(v) .. "=" .. tostring(v)
end
local function kind(v)
    if IsSecret(v) then return "secret" end
    return type(v)
end

local function lockSpell()
    local s = ns.SPELLS and ns.SPELLS.sinister
    return s and (s.known or (s.ids and s.ids[1])) or nil
end

-- The raw answers, as the game gives them (anything may be hidden).
local function rawCount()
    local L = C_LossOfControl
    if type(L) ~= "table" then return nil end
    if L.GetActiveLossOfControlDataCount then return Call(L.GetActiveLossOfControlDataCount) end
    if L.GetActiveLossOfControlDataCountByUnit then return Call(L.GetActiveLossOfControlDataCountByUnit, "player") end
end
local function rawData(i)
    local L = C_LossOfControl
    if type(L) ~= "table" then return nil end
    if L.GetActiveLossOfControlData then return Call(L.GetActiveLossOfControlData, i) end
    if L.GetActiveLossOfControlDataByUnit then return Call(L.GetActiveLossOfControlDataByUnit, "player", i) end
end
local function rawLock()
    local id = lockSpell()
    if not (id and C_Spell and C_Spell.GetSpellLossOfControlCooldown) then return nil, nil end
    return Call(C_Spell.GetSpellLossOfControlCooldown, id)
end

local function code3(v, isFlag)
    if IsSecret(v) then return HIDDEN end
    if isFlag then
        if v == nil then return NONE end
        return v and 1 or 0
    end
    if type(v) ~= "number" then return NONE end
    return v
end

-- n: active losses; f: 1 full control, 0 lost; l: 1 Sinister Strike locked, 0 not.
local function read3()
    local n = code3(rawCount())
    local f = NONE
    if type(HasFullControl) == "function" then f = code3(Call(HasFullControl), true) end
    local _, dur = rawLock()
    local l = code3(dur)
    if l > 0 then l = 1 end
    return n, f, l
end

-- Lost or not, by the first answer that can be read.
local function verdict(n, f, l)
    if n >= 0 then return n > 0, "count" end
    if f >= 0 then return f == 0, "control" end
    if l >= 0 then return l > 0, "spell" end
    return nil, nil
end

local function mark3(v)
    if v == HIDDEN then return "s" end
    if v == NONE then return "-" end
    return tostring(v)
end
local function tenth(v) return tostring(math.floor(v * 10 + 0.5) / 10) end

local function field(t, k)
    local ok, v = pcall(function() return t[k] end)
    if ok then return v end
end

local function store()
    if type(NightbladeDB) ~= "table" then return nil end
    local s = M.Store and M.Store()
    if type(s) ~= "table" then return nil end
    if type(s.control) ~= "table" then s.control = {} end
    s.control.events = s.control.events or {}
    s.control.answers = s.control.answers or {}
    return s.control
end

local seen = {}
local function journal(code, n, f, data, start, dur)
    local c = store()
    if not c then return end
    local d = "none"
    if IsSecret(data) then d = "secret"
    elseif type(data) == "table" then
        d = "kind:" .. typed(field(data, "locType")) .. " spell:" .. typed(field(data, "spellID")) .. " display:" .. typed(field(data, "displayType"))
            .. " start:" .. kind(field(data, "startTime")) .. " left:" .. kind(field(data, "timeRemaining")) .. " dur:" .. kind(field(data, "duration"))
            .. " school:" .. typed(field(data, "lockoutSchool"))
    end
    local state = ns.InCombat() and "combat" or "rest"
    local count, full = typed(n), typed(f)
    local lock = kind(start) .. "/" .. kind(dur)
    -- The same lockout as an object the game alone can read, where it has one.
    local id = lockSpell()
    if id and C_Spell and C_Spell.GetSpellLossOfControlCooldownDuration then
        lock = lock .. "/object:" .. kind(Call(C_Spell.GetSpellLossOfControlCooldownDuration, id))
    end
    local key = code .. "|" .. state .. "|" .. count .. "|" .. full .. "|" .. lock .. "|" .. d
    if seen[key] then return end
    seen[key] = true
    if #c.answers >= T.ANSWERS then return end
    for _, a in ipairs(c.answers) do
        if a.code == code and a.state == state and a.count == count and a.full == full and a.lock == lock and a.data == d then return end
    end
    c.answers[#c.answers + 1] = { v = ns.VERSION, code = code, state = state, count = count, full = full, lock = lock, data = d }
end

-- One reading, on an event or when the ticker saw a change.
function T.Sample(code)
    local n, f, l = read3()
    last.n, last.f, last.l = n, f, l
    local rn, rf = rawCount(), nil
    if type(HasFullControl) == "function" then rf = Call(HasFullControl) end
    local start, dur = rawLock()
    local data = rawData(1)
    journal(code, rn, rf, data, start, dur)

    local lost, by = verdict(n, f, l)
    if lost ~= M.control.lost or by ~= M.control.by then M.SetControl(lost, by) end

    local lock = "-"
    if IsSecret(dur) then lock = "s" elseif type(dur) == "number" then lock = tenth(dur) end
    local sig = "n" .. mark3(n) .. "f" .. mark3(f) .. "l" .. (l > 0 and "+" or mark3(l))
    local tail = ""
    if not IsSecret(data) and type(data) == "table" then
        local k, sp, left = field(data, "locType"), field(data, "spellID"), field(data, "timeRemaining")
        local who = (IsSecret(k) and "s" or Str(k) or "-") .. "/" .. (IsSecret(sp) and "s" or (Num(sp) and tostring(sp)) or "-")
        sig = sig .. ":" .. who
        tail = ":" .. who .. "/" .. (IsSecret(left) and "s" or (Num(left) and tenth(left)) or "-")
    elseif IsSecret(data) then
        sig, tail = sig .. ":s", ":s"
    end
    if sig == lastSig and not T.ALWAYS[code] then return end
    lastSig = sig
    M.RecordControl(code .. "n" .. mark3(n) .. "f" .. mark3(f) .. "l" .. lock .. tail)
end

local function onEvent(event)
    local c = store()
    if c then c.events[event] = (c.events[event] or 0) + 1 end
    T.Sample(T.CODES[event] or "U")
end
for event in pairs(T.CODES) do ns.On(event, onEvent) end

-- The ticker: a loss that ends (or starts) without an event. Only in a
-- fight, or while a loss is still on.
ns.OnTick(function()
    if not (ns.InCombat() or M.control.lost) then return end
    local n, f, l = read3()
    if n ~= last.n or f ~= last.f or l ~= last.l then T.Sample("T") end
end)

ns.Listen("BUILT", function()
    T.Sample("T")
    local c = store()
    if c then
        c.combatLog = type(LoggingCombat) == "function" and typed(Call(LoggingCombat)) or "no LoggingCombat"
    end
end)
