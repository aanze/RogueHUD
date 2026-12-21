-- Cooldown row on the player side: known spells only, outward from Slice and Dice.
-- Readiness combines every readable signal (see ns.ReadCooldown in Core.lua)
-- with our own record of the player's casts, which needs no game value at
-- all; the sweep comes from a duration object (plain SetCooldown rejects
-- hidden numbers).
local ADDON, ns = ...
local CDM = {}
ns.modules.Cooldowns = CDM

local Call, Num, Present, IsSecret = ns.Call, ns.Num, ns.Present, ns.IsSecret
local C = ns.modules.Console

local GAP, MAX_SIZE, SND_SIZE = 5, 30, 30
local GCD_MAX = 1.6          -- anything this short is the global cooldown
local icons = {}

-- Base cooldowns (seconds) used by the cast record when the game shows nothing.
-- Talents may shorten them: the real length is learned whenever a readable
-- signal says "ready" before the record ends.
CDM.BASE = { kick = 10, kidney = 20, shank = 10, ghostly = 20, gouge = 10, evasion = 300, sprint = 300, vanish = 300, blind = 300 }

-- ns.cd[key]:
--   cooling   true = cooling, false = ready, nil = unknown / not known
--   castAt    GetTime() of our last cast, castUntil = expected end (cast record)
--   learned   cooldown length learned from the game
--   evGCD, evAt  isOnGCD as last read while answering SPELL_UPDATE_COOLDOWN (diagnostics only)
--   why       which signal decided last (for the diagnostics)
ns.cd = {}
for _, key in ipairs(ns.COOLDOWN_ORDER) do ns.cd[key] = { cooling = nil } end
CDM.lastCastAt = nil         -- any successful player cast (the global cooldown runs after it)

local function build()
    local row = C.me.icons
    for _, key in ipairs(ns.COOLDOWN_ORDER) do
        local o = C.Icon(row, MAX_SIZE, true)
        o.key = key
        o:Hide()
        icons[key] = o
    end
end
table.insert(ns.builders, build)

-- One size for the whole row, Slice and Dice included (it counts as one icon).
function CDM.IconSize(W)
    W = W or ns.db.width
    local n = 1
    for _, key in ipairs(ns.COOLDOWN_ORDER) do
        if ns.SPELLS[key].known then n = n + 1 end
    end
    return math.min(MAX_SIZE, math.floor((W + GAP) / n - GAP))
end
CDM.GAP = GAP

function CDM.Layout()
    if not (C.me and icons.kick) then return end
    local row = C.me.icons
    local size = CDM.IconSize()
    CDM.size = size
    local A = ns.modules.Auras
    if A and A.SetSndSize then A.SetSndSize(size) end
    local x = -(size + GAP)
    for _, key in ipairs(ns.COOLDOWN_ORDER) do
        local o, s = icons[key], ns.SPELLS[key]
        if s.known then
            o:SetSize(size, size)
            o:ClearAllPoints()
            o:SetPoint("TOPRIGHT", row, "TOPRIGHT", x, 0)
            o.icon:SetTexture(ns.SpellTexture(s.known) or 134400)
            o:Show()
            x = x - size - GAP
        else
            o:Hide()
            ns.cd[key].cooling = nil
        end
    end
end

local function feed(o, id)
    local cd = o.cd
    if not cd then return end
    if C_Spell and C_Spell.GetSpellCooldownDuration and cd.SetCooldownFromDurationObject then
        -- ignoreGCD: the sweep shows the spell's own cooldown only.
        local d = Call(C_Spell.GetSpellCooldownDuration, id, true)
        if Present(d) and pcall(cd.SetCooldownFromDurationObject, cd, d) then return end
    end
    local info = ns.CooldownInfo(id)
    local s, du = Num(ns.RawField(info, "startTime")), Num(ns.RawField(info, "duration"))
    if s and du and du > GCD_MAX then pcall(cd.SetCooldown, cd, s, du) else cd:Clear() end
end

local function look(o, cooling)
    if cooling then
        Call(o.icon.SetDesaturated, o.icon, true)
        o.icon:SetVertexColor(0.55, 0.57, 0.61)
    else
        Call(o.icon.SetDesaturated, o.icon, false)
        o.icon:SetVertexColor(1, 1, 1)
    end
end

local function learn(st, key, len)
    local base = CDM.BASE[key]
    if base and len > GCD_MAX and len <= base + 0.5 then st.learned = len end
end

-- One decision from the signals, strongest first.
-- Returns cooling (true / false / nil) and the name of the deciding signal.
local sig = {}
function CDM.Decide(key, id, now)
    local st = ns.cd[key]
    local s = ns.ReadCooldown(id, sig)
    local recording = st.castUntil and now < st.castUntil
    local sinceCast = st.castAt and (now - st.castAt) or math.huge

    -- 0) Cooldown on hold (starts later, e.g. when an effect ends).
    if s.enabled == false then return true, "isEnabled" end
    -- 1) Readable numbers (out of combat).
    if s.start and s.dur then
        if s.dur <= GCD_MAX or s.start + s.dur <= now then
            if recording and sinceCast > GCD_MAX then learn(st, key, sinceCast) end
            if sinceCast > GCD_MAX then st.castUntil = nil end
            -- Just cast, numbers still show only the global cooldown: trust the record.
            if recording and sinceCast <= GCD_MAX then return true, "cast" end
            return false, "numbers"
        end
        st.castUntil = s.start + s.dur
        return true, "numbers"
    end
    -- 2) isActive == false: no cooldown at all (documented never hidden).
    if s.active == false then
        if recording and sinceCast <= GCD_MAX then return true, "cast" end
        if recording then learn(st, key, sinceCast) end
        st.castUntil = nil
        return false, "isActive"
    end
    -- 3) A readable duration object.
    if s.zero ~= nil then
        if s.zero then
            if recording and sinceCast <= GCD_MAX then return true, "cast" end
            if recording then learn(st, key, sinceCast) end
            st.castUntil = nil
            return false, "duration"
        end
        return true, "duration"
    end
    -- 4) isActive == true: cooling unless only the global cooldown runs.
    -- Measured on 1.60.1 (RogueProbe, 140 readings in and out of combat):
    -- isOnGCD is readable at any time, not only inside SPELL_UPDATE_COOLDOWN;
    -- every GCD-only reading (duration 1.5) carries isOnGCD = true; the spell's
    -- own cooldown reads isOnGCD = false (spells with a cooldown category: Kick,
    -- Kidney Shot, Evasion) or no isOnGCD field at all (Shank, Ghostly Strike,
    -- Preparation). So true = GCD only (ready), false or absent = cooling.
    if s.active == true then
        if s.gcd == true then
            -- Right after our own cast, trust the record over a GCD-only reading.
            if recording and sinceCast <= GCD_MAX then return true, "cast" end
            return false, "isOnGCD"
        end
        return true, s.gcd == false and "isOnGCD" or "isActive"
    end
    -- 5) Nothing readable: our own cast record (talents may make it long).
    if recording then return true, "cast" end
    if st.castAt then st.castUntil = nil end
    return false, "cast-none"
end

local function apply(key, now, refeed)
    local id, st = ns.SPELLS[key].known, ns.cd[key]
    if not id then return end
    local cooling, why = CDM.Decide(key, id, now)
    st.why = why
    local o = icons[key]
    if cooling ~= nil and cooling ~= st.cooling then
        local before = st.cooling
        st.cooling = cooling
        local coolFor = st.since and (now - st.since) or 0
        st.since = now
        if o then
            look(o, cooling)
            if cooling then feed(o, id) elseif o.cd then o.cd:Clear() end
        end
        if ns.Diag then ns.Diag.Flip(key, before, cooling, why) end
        -- A cooling spell of global-cooldown length was only the GCD misread: no pop.
        if before == true and cooling == false and coolFor > GCD_MAX + 0.2 then ns.Send("COOLDOWN_READY", key) end
    elseif refeed and cooling == true and o then
        feed(o, id)
    end
end

-- Polled (10 Hz) and on cooldown events: the flags flip without a dependable event.
function CDM.Update(refeed)
    local now = GetTime()
    for _, key in ipairs(ns.COOLDOWN_ORDER) do
        local ok, err = pcall(apply, key, now, refeed)
        if not ok then
            ns.ReportError(err)
            if ns.Diag then ns.Diag.Error("cooldown " .. key, err) end
        end
    end
end

-- isOnGCD as seen while answering this event, kept for the diagnostics only
-- (measured readable at any time: Decide reads it directly).
local evSig = {}
local function onCooldownEvent()
    local now = GetTime()
    for _, key in ipairs(ns.COOLDOWN_ORDER) do
        local id, st = ns.SPELLS[key].known, ns.cd[key]
        if id then
            local s = ns.ReadCooldown(id, evSig)
            if s.gcd ~= nil then st.evGCD, st.evAt = s.gcd, now end
        end
    end
    if ns.built then CDM.Update(true) end
end

-- Our cast record: the spell id of the player's own successful cast.
local function onCast(_, unit, _, spellID)
    if IsSecret(unit) or unit ~= "player" then return end
    local now = GetTime()
    CDM.lastCastAt = now
    local id = Num(spellID)
    if not id then return end
    local key = ns.SPELL_KEY[id]
    if not key then
        -- Unknown id: maybe another rank of a tracked spell, matched by name.
        local name = ns.GameSpellName(id)
        if name then
            for _, k in ipairs(ns.COOLDOWN_ORDER) do
                local known = ns.SPELLS[k].known
                if known and ns.GameSpellName(known) == name then key = k break end
            end
        end
    end
    if ns.Diag then ns.Diag.Cast(id, key) end
    local st = key and ns.cd[key]
    if not st then return end
    st.castAt = now
    st.castUntil = now + (st.learned or CDM.BASE[key] or 10) - 0.3
    if ns.built then CDM.Update(true) end
end

ns.Listen("BUILT", function() CDM.Layout() CDM.Update() end)
ns.Listen("LAYOUT", function() CDM.Layout() end)
ns.Listen("SPELLS_RESOLVED", function()
    for _, key in ipairs(ns.COOLDOWN_ORDER) do ns.cd[key].learned = nil end   -- talents may have changed
    if ns.built then CDM.Layout() CDM.Update() end
end)
ns.On("SPELL_UPDATE_COOLDOWN", onCooldownEvent)
ns.On("UNIT_SPELLCAST_SUCCEEDED", onCast, "player")
ns.OnTick(function() CDM.Update() end)
