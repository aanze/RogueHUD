-- Garrote after Ghostly Strike (WoW Forever): for a few seconds after our own
-- Ghostly Strike, Garrote can be used out of stealth. The centre slot then
-- suggests Garrote (reminder "garrote"), ahead of the other attack
-- suggestions, with a thin line draining under the icon.
--
-- Window length W: the buff Ghostly Strike puts on the player when its
-- duration is readable (out of combat); else ns.db.garroteWindow (default 7 s,
-- 3-15 in the settings), first set from the spell description when it holds
-- exactly one plausible number of seconds. IsSpellUsable(Garrote) is
-- readable in combat: when it turns false inside the window for a reason
-- other than energy, the window has really ended.
local ADDON, ns = ...
local G = {}
ns.modules.Garrote = G

local Call, IsSecret, Num, Bool = ns.Call, ns.IsSecret, ns.Num, ns.Bool

G.GHOSTLY = 14278
G.MIN, G.MAX, G.DEFAULT = 3, 15, 7
G.GRACE = 0.4               -- the usable flag may lag the cast this long
G.startAt, G.endAt = nil, nil
G.learned = nil             -- buff duration read in game (this session)

-- Numbers of a spell description, read without words. Returns the ones not
-- followed by "%" (window candidates) and all of them (diagnostics).
function G.DescriptionNumbers(id)
    local fn = (C_Spell and C_Spell.GetSpellDescription) or GetSpellDescription
    local d = ns.Str(Call(fn, id or G.GHOSTLY))
    local out, all = {}, {}
    if not d then return out, all end
    for n, rest in d:gmatch("(%d+%.?%d*)%s*(.?)") do
        all[#all + 1] = tonumber(n)
        if rest ~= "%" then out[#out + 1] = tonumber(n) end
    end
    return out, all
end

-- The window from the description, only when exactly one number fits (2-30 s).
function G.WindowFromDescription()
    local nums = G.DescriptionNumbers()
    local found
    for _, n in ipairs(nums) do
        if n and n >= 2 and n <= 30 then
            if found then return nil end      -- ambiguous
            found = n
        end
    end
    return found
end

function G.Window()
    if G.learned then return G.learned end
    local w = tonumber(ns.db.garroteWindow) or G.DEFAULT
    if w < G.MIN then w = G.MIN elseif w > G.MAX then w = G.MAX end
    return w
end

function G.Active(now)
    if not G.endAt then return false end
    return (now or GetTime()) < G.endAt
end

-- Fraction of the window left (1 -> 0), for the draining line.
function G.Left(now)
    if not G.Active(now) then return 0 end
    local w = G.endAt - G.startAt
    if w <= 0 then return 0 end
    return (G.endAt - (now or GetTime())) / w
end

local function finish(why)
    if not G.endAt then return end
    G.endAt, G.endReason = nil, why
    G.Diag("end", { why = why })
    if ns.modules.Reminders then ns.modules.Reminders.UpdateSlot() end
end
G.Finish = finish

local function garroteId() return ns.SPELLS.garrote and ns.SPELLS.garrote.known end

-- usable, noMana as readable booleans (nil when hidden or absent).
function G.Usable()
    local id = garroteId()
    if not id then return nil, nil end
    local fn = (C_Spell and C_Spell.IsSpellUsable) or IsUsableSpell
    local u, noMana = Call(fn, id)
    return ns.Bool(u), ns.Bool(noMana)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local follow = 0
local function trace(serial, at)
    if serial ~= follow or at > 12 then return end
    local u, m = G.Usable()
    G.Diag("usable", { at = at, usable = u == nil and "hidden" or u, noMana = m == nil and "hidden" or m })
    if C_Timer and C_Timer.After then
        local nextAt = at == 0 and 0.5 or math.floor(at) + 1
        C_Timer.After(nextAt - at, function() trace(serial, nextAt) end)
    end
end

ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
    local id = Num(spellID)
    if not id then return end
    if id == G.GHOSTLY then
        local now = GetTime()
        -- The buff's duration, when readable (out of combat).
        local a = Call(C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID, G.GHOSTLY)
        local dur = type(a) == "table" and not IsSecret(a) and Num(a.duration)
        if dur and dur > 0 and dur <= 60 then G.learned = dur end
        G.startAt, G.endAt, G.endReason = now, now + G.Window(), nil
        follow = follow + 1
        G.Diag("ghostly", { window = G.Window(), buff = dur or "unreadable", description = G.WindowFromDescription() or "ambiguous" })
        trace(follow, 0)
        if ns.db.reminders.garrote == "savoir" and ns.modules.Reminders then ns.modules.Reminders.Pop("garrote") end
        if ns.modules.Reminders then ns.modules.Reminders.UpdateSlot() end
    elseif ns.SPELLS.garrote and ns.SPELL_KEY[id] == "garrote" then
        G.Diag("garrote cast", { since = G.startAt and (GetTime() - G.startAt) or "no window", inWindow = G.Active() })
        finish("garrote cast")
    end
end, "player")
ns.On("PLAYER_REGEN_ENABLED", function() finish("combat end") end)
ns.On("PLAYER_TARGET_CHANGED", function() if not ns.HostileTarget() then finish("target lost") end end)
ns.On("UNIT_HEALTH", function()
    if G.endAt and Bool(Call(UnitIsDeadOrGhost, "target")) == true then finish("target dead") end
end, "target")

-- Checked on the shared tick: time out, target gone, usable flag turned off.
ns.OnTick(function()
    if not G.endAt then return end
    local now = GetTime()
    if now >= G.endAt then finish("window end") return end
    if not ns.HostileTarget() then finish("target lost") return end
    if now - G.startAt >= G.GRACE then
        local u, noMana = G.Usable()
        if u == false and noMana ~= true then finish("not usable") end
    end
end)

-- First use: the description may set the default window once.
ns.Listen("BUILT", function()
    if not ns.db.garroteWindowSet then
        local w = G.WindowFromDescription()
        if w and w >= G.MIN and w <= G.MAX then ns.db.garroteWindow = w end
    end
    local _, all = G.DescriptionNumbers()
    local t = {}
    for i, n in ipairs(all) do t[i] = tostring(n) end
    G.Diag("description", { numbers = table.concat(t, " "), window = G.WindowFromDescription() or "ambiguous" })
end)

function G.Diag(ev, extra)
    local db = NightbladeDB and NightbladeDB.diag
    if not db then return end
    db.garrote = db.garrote or {}
    local e = { t = GetTime(), ev = ev, combat = ns.InCombat() }
    if extra then for k, v in pairs(extra) do e[k] = v end end
    if #db.garrote >= 80 then table.remove(db.garrote, 1) end
    db.garrote[#db.garrote + 1] = e
end

-- Preview.
function G.SetTest(on)
    if on then
        G.startAt, G.endAt, G.testing = GetTime(), GetTime() + G.Window(), true
    elseif G.testing then
        G.testing, G.startAt, G.endAt = nil, nil, nil
    end
end
