-- Floating damage over the target: our own numbers, with the icon (or the
-- name) of the spell that did it, crits bigger and gold, bleed ticks small
-- and red, poisons green, white swings discreet, avoids written out.
--
-- What the game gives (UNIT_COMBAT on "target", source branch forever):
-- the action ("WOUND", "DODGE", ...), the flag ("CRITICAL", ...), the
-- amount (always secret: written with SetFormattedText, never compared)
-- and the school. No spell, no source: the spell is worked out here:
--   * a hit up to 0.4 s after one of our strikes (or 0.25 s before its
--     cast event) is that strike;
--   * a Physical hit on the tick schedule of one of our bleeds is its tick;
--   * the Death Mark burst lands when the mark runs out;
--   * a Nature hit is a poison (solo only);
--   * anything else is a white swing, or in a group, somebody's hit (grey).
-- Anchored over the target's nameplate, else over our target bar.
local ADDON, ns = ...
local F = {}
ns.modules.FloatText = F

local Call, IsSecret, Num, Str, Present = ns.Call, ns.IsSecret, ns.Num, ns.Str, ns.Present
local C = ns.modules.Console
local L = ns.L

F.MAX = 18
F.AFTER, F.BEFORE = 0.4, 0.25          -- strike window around our cast event
F.TICK_WINDOW = 0.45                    -- bleed tick schedule match
-- Death Mark burst around the mark's end (seconds before, after). 1.3.0:
-- one burst per mark, the hit closest to the end (until 1.2.0 every plain
-- hit within 0.6 s of the end took the mark's icon: a white swing of 43
-- read as a second burst).
F.DM_WINDOW = { before = 0.3, after = 0.6 }
F.DM_NOTES = 6                          -- journal lines per mark
-- Strikes that hit at once (bleeds start later, controls deal nothing).
F.STRIKES = { sinister = true, hemo = true, backstab = true, ambush = true, ghostly = true, shank = true,
              gouge = true, evis = true, kick = true, riposte = true }
F.AVOIDS = { MISS = "Miss", DODGE = "Dodge", PARRY = "Parry", BLOCK = "Block", RESIST = "Resist",
             IMMUNE = "Immune", ABSORB = "Absorb", EVADE = "Evade", DEFLECT = "Deflect", REFLECT = "Reflect" }
F.POISON_ICON = 132273                  -- Deadly Poison
-- kind -> font size, colour, alpha, life (s)
F.STYLE = {
    hit    = { 26, { 0.92, 0.90, 0.86 }, 1,   1.4 },
    crit   = { 38, { 0.89, 0.74, 0.36 }, 1,   1.9 },
    tick   = { 18, { 0.94, 0.51, 0.47 }, 1,   1.4 },
    poison = { 19, { 0.65, 0.86, 0.58 }, 1,   1.4 },
    white  = { 17, { 0.73, 0.74, 0.77 }, 1,   1.3 },
    avoid  = { 20, { 0.61, 0.75, 0.92 }, 1,   1.4 },
    other  = { 15, { 0.55, 0.57, 0.61 }, 0.6, 1.2 },
    -- 1.3.0: the Death Mark burst, the end of the gauge (MarkGauge.lua):
    -- the biggest number of all, gold, and it stays a little longer.
    burst  = { 54, { 0.96, 0.80, 0.40 }, 1,   2.6 },
}
-- Kinds that pop in: scale at birth, seconds to settle, seconds held
-- before rising (crits as before; the burst since 1.3.0).
F.POP = { crit = { 1.7, 0.1, 0.5 }, burst = { 2.2, 0.16, 0.9 } }
F.FADE = 0.4

local pool, live = {}, {}
local driver
local lastCast                          -- { id, key, at, used }
local lastPlain                         -- last unattributed entry { e, at }
local fanSide = 1
local fanLane = { [1] = 0, [-1] = 0 }
F.LANES = 3                             -- fan: lanes per side (1.1.6)
F.COL_DRIFT = 18                        -- column: slow rise, px/s
F.live, F.pool = live, pool

local function on() return ns.db and ns.db.floatDamage ~= false end

-- Size setting (db.floatScale): texts, icons and spacing grow together.
F.SCALE_MIN, F.SCALE_MAX = 0.6, 2.5
function F.Scale()
    local k = tonumber(ns.db and ns.db.floatScale) or 1
    if k < F.SCALE_MIN then k = F.SCALE_MIN elseif k > F.SCALE_MAX then k = F.SCALE_MAX end
    return k
end

-- A font string without a font raises "Font not set" on SetText: every
-- font string gets its font when made, before any text (1.1.1).
local function font(fs, size)
    if not pcall(fs.SetFont, fs, C.FONT, size, "OUTLINE") then fs:SetFontObject("GameFontNormalLarge") end
    Call(fs.SetShadowOffset, fs, 1, -1)
    Call(fs.SetShadowColor, fs, 0, 0, 0, 0.9)
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------
local function newEntry()
    local e = CreateFrame("Frame", nil, UIParent)
    e:SetFrameStrata("MEDIUM")
    e:SetSize(1, 1)
    e:EnableMouse(false)
    e.icon = C.Icon(e, 20, false)
    e.num = e:CreateFontString(nil, "OVERLAY")
    e.lbl = e:CreateFontString(nil, "OVERLAY")
    font(e.num, 20)
    font(e.lbl, 14)
    e:Hide()
    return e
end

local function build()
    for i = 1, F.MAX do pool[i] = newEntry() end
    driver = CreateFrame("Frame")
    driver:Hide()
    driver:SetScript("OnUpdate", function(_, dt) F.Step(dt) end)
    F.driver = driver
end
table.insert(ns.builders, build)

-- Over the target's nameplate, else over our target bar.
function F.Anchor()
    local NP = C_NamePlate
    local plate = NP and Call(NP.GetNamePlateForUnit, "target")
    if plate and not IsSecret(plate) and type(plate) == "table" then return plate, "plate" end
    return C.foe and C.foe.hp, "bar"
end

-- Lays out icon, number and label of an entry for its kind.
local function dress(e)
    local st = F.STYLE[e.kind]
    local size, col = math.floor(st[1] * F.Scale() + 0.5), st[2]
    font(e.num, size)
    e.num:SetTextColor(col[1], col[2], col[3])
    e.icon:ClearAllPoints()
    e.num:ClearAllPoints()
    e.lbl:ClearAllPoints()
    local isz = math.floor(size * 0.85 + 0.5)
    if e.tex then
        e.icon:SetSize(isz, isz)
        e.icon.icon:SetTexture(e.tex)
        e.icon:SetPoint("RIGHT", e, "CENTER", -2, 0)
        e.icon:Show()
        e.num:SetPoint("LEFT", e, "CENTER", 2, 0)
    else
        e.icon:Hide()
        e.num:SetPoint("CENTER", e, "CENTER", 0, 0)
    end
    if e.name and ns.db.floatLabel == "name" then
        font(e.lbl, math.max(12, math.floor(size * 0.55)))
        e.lbl:SetTextColor(0.92, 0.90, 0.86)
        e.lbl:SetText(e.name)
        e.lbl:SetPoint("LEFT", e.num, "RIGHT", 5, 0)
        e.lbl:Show()
    else
        e.lbl:Hide()
    end
end

local function take()
    local e = table.remove(pool)
    if e then return e end
    -- All in flight: recycle the oldest.
    e = table.remove(live, 1)
    if e then e:Hide() end
    return e
end

-- Journal: where the entries were anchored (diag.floatAnchors), to see in
-- game whether the nameplate anchor holds.
function F.NoteAnchor(where)
    local d = ns.Diag and ns.Diag.Root and ns.Diag.Root()
    if type(d) ~= "table" then return end
    d.floatAnchors = d.floatAnchors or {}
    d.floatAnchors[where] = (d.floatAnchors[where] or 0) + 1
end

-- kind, amount (secret or nil), text (avoids), spell id (icon and name)
function F.Spawn(kind, amount, text, spellID, tex)
    if not driver then return nil end
    local e = take()
    if not e then return nil end
    e.claim = nil
    e.kind = kind
    e.tex = tex or (spellID and ns.SpellTexture(spellID)) or nil
    e.name = spellID and ns.SpellName(spellID) or nil
    dress(e)
    if text then e.num:SetText(text)
    elseif not (Present(amount) and pcall(e.num.SetFormattedText, e.num, "%.0f", amount)) then e.num:SetText("") end
    -- Column: a fixed place over our target bar (as in /nb test, 1.1.5);
    -- fan: over the mob's nameplate.
    local column = ns.db.floatPath == "column"
    local anchor, where
    if column then anchor, where = C.foe and C.foe.hp, "bar"
    else anchor, where = F.Anchor() end
    e.anchor = anchor
    F.NoteAnchor(where)
    local k = F.Scale()
    e.col = column
    if column then
        -- A stack: the new line starts at the bottom and pushes the lines
        -- already there up by its own height (1.1.6: no overlap).
        local h = (F.STYLE[kind][1] + 6) * k
        for _, o in ipairs(live) do
            if o.col and o.ty then o.ty = o.ty + h end
        end
        e.x, e.y = 60, 10
        e.vx, e.vy = 0, F.COL_DRIFT
        if kind == "crit" then e.x = e.x + 14 elseif kind == "burst" then e.x = e.x + 24 end
    else
        -- Alternate sides; on each side, three lanes further and further out.
        fanSide = -fanSide
        local lane = fanLane[fanSide]
        fanLane[fanSide] = (lane + 1) % F.LANES
        e.x, e.y = fanSide * (14 + lane * 34 + math.random() * 8), 6 + lane * 12
        e.vx, e.vy = fanSide * (10 + lane * 8 + math.random() * 6), 60 + math.random() * 10
        if kind == "crit" then e.x, e.y, e.vx, e.vy = 0, 20, 0, 40
        elseif kind == "burst" then e.x, e.y, e.vx, e.vy = 0, 34, 0, 26 end
    end
    e.x, e.y, e.vx, e.vy = e.x * k, e.y * k, e.vx * k, e.vy * k
    e.ty = column and e.y or nil
    e.age, e.life = 0, F.STYLE[kind][4]
    e:SetScale(F.POP[kind] and F.POP[kind][1] or 1)
    e:SetAlpha(F.STYLE[kind][3])
    e:ClearAllPoints()
    if not (anchor and pcall(e.SetPoint, e, "BOTTOM", anchor, "TOP", e.x, e.y)) then
        e.anchor = nil
        F.NoteAnchor("screen")
        e:SetPoint("CENTER", UIParent, "CENTER", e.x, 120 + e.y)
    end
    e:Show()
    live[#live + 1] = e
    driver:Show()
    return e
end

function F.Step(dt)
    local i = 1
    while i <= #live do
        local e = live[i]
        e.age = e.age + dt
        if e.age >= e.life then
            e:Hide()
            table.remove(live, i)
            pool[#pool + 1] = e
        else
            -- Crits pop (1.7 -> 1 in 0.1 s) and hang a little before rising;
            -- the Death Mark burst likewise, bigger and longer (1.3.0).
            local slow = 1
            local pop = F.POP[e.kind]
            if pop then
                e:SetScale(e.age < pop[2] and pop[1] - (pop[1] - 1) * e.age / pop[2] or 1)
                if e.age < pop[3] then slow = 0.15 end
            end
            if e.col and e.ty then
                -- Drift up slowly; glide to the stacked place.
                e.ty = e.ty + e.vy * dt * slow
                e.y = e.y + (e.ty - e.y) * math.min(1, dt * 14)
            else
                e.x, e.y = e.x + e.vx * dt * slow, e.y + e.vy * dt * slow
            end
            local a = F.STYLE[e.kind][3]
            if e.age > e.life - F.FADE then a = a * (e.life - e.age) / F.FADE end
            e:SetAlpha(a)
            e:ClearAllPoints()
            if not (e.anchor and pcall(e.SetPoint, e, "BOTTOM", e.anchor, "TOP", e.x, e.y)) then
                e:SetPoint("CENTER", UIParent, "CENTER", e.x, 120 + e.y)
            end
            i = i + 1
        end
    end
    if #live == 0 and driver then driver:Hide() end
end

function F.Clear()
    for i = #live, 1, -1 do
        live[i]:Hide()
        pool[#pool + 1] = live[i]
        live[i] = nil
    end
    if driver then driver:Hide() end
end

---------------------------------------------------------------------------
-- Which spell did it
---------------------------------------------------------------------------
local function grouped() return ns.Bool(Call(IsInGroup)) == true end

-- One of our bleeds ticking now on this target: its spell id.
function F.BleedTick(now)
    local K = ns.modules.Kill
    local M = K and K.Model
    local id = K and K.TargetId and K.TargetId()
    local dots = M and id and M.dots and M.dots[id]
    if not dots then return nil end
    local best, bestD
    for _, dot in pairs(dots) do
        if dot.interval and dot.appliedAt and now <= (dot.expiresAt or 0) + dot.interval / 2 then
            local k = math.max(1, math.floor((now - dot.appliedAt) / dot.interval + 0.5))
            local d = math.abs(now - (dot.appliedAt + k * dot.interval))
            if d <= F.TICK_WINDOW and (not bestD or d < bestD) then best, bestD = dot, d end
        end
    end
    return best and best.spellID or nil, bestD
end

-- A Death Mark of ours ending now on this target: its spell id, the mark,
-- the seconds from its end (negative before).
function F.MarkBurst(now)
    local K = ns.modules.Kill
    local M = K and K.Model
    local id = K and K.TargetId and K.TargetId()
    local mark = M and id and M.marks and M.marks[id]
    if not (mark and mark.expiresAt) or mark.unsure then return nil end
    local off = now - mark.expiresAt
    if off >= -F.DM_WINDOW.before and off <= F.DM_WINDOW.after then
        return ns.SPELLS.deathmark and ns.SPELLS.deathmark.known or 1325758, mark, off
    end
end

-- A plain Physical hit while a mark of ours ends. The amount is hidden, so
-- the time decides: a bleed tick closer to its own schedule than to the
-- mark's end stays a tick; else the hit closest to the end is the burst,
-- once per mark. A closer hit takes the burst from an earlier one, which
-- goes back to what it would have been. Each hit goes to the journal
-- ("dm float": off in ms, as), to check the rule against real fights.
function F.TakeBurst(now, amount, crit)
    local id, mark, off = F.MarkBurst(now)
    if not id then return nil end
    local d = math.abs(off)
    local tick, dTick = F.BleedTick(now)
    local had = mark.float
    local as
    if tick and dTick < d then as = "tick"
    elseif had and had.d <= d then as = "plain"
    else as = "burst" end
    mark.floatNotes = (mark.floatNotes or 0) + 1
    if mark.floatNotes <= F.DM_NOTES then
        local K = ns.modules.Kill
        if K and K.Diag then
            K.Diag("dm float", { off = math.floor(off * 1000 + 0.5), as = as, crit = crit or nil,
                tick = dTick and math.floor(dTick * 1000 + 0.5) or nil, took = (as == "burst" and had) and "from an earlier hit" or nil })
        end
    end
    if as ~= "burst" then return nil end
    if had and had.e and had.e.claim == had and had.e:IsShown() then
        local e = had.e
        e.claim = nil
        e.kind = had.kind
        e.tex = had.id and ns.SpellTexture(had.id) or nil
        e.name = had.id and ns.SpellName(had.id) or nil
        e.life = math.max(e.age + 0.2, F.STYLE[e.kind][4])
        e:SetScale(1)
        dress(e)
    end
    local e = F.Spawn("burst", amount, nil, id)
    -- What this hit is, should a closer one take the burst from it.
    local kind = tick and (crit and "crit" or "tick") or (grouped() and "other" or (crit and "crit" or "white"))
    local claim = { e = e, d = d, kind = kind, id = tick }
    mark.float = claim
    if e then e.claim = claim end
    return e or true
end

-- A fresh strike of ours, used once.
local function strike(now)
    if lastCast and not lastCast.used and now - lastCast.at <= F.AFTER then
        lastCast.used = true
        return lastCast.id
    end
end

function F.OnCombat(action, flag, amount, school)
    if not on() or IsSecret(action) then return end
    action = Str(action)
    local now = GetTime()
    flag = not IsSecret(flag) and Str(flag) or nil
    school = not IsSecret(school) and Num(school) or nil
    if F.AVOIDS[action] then
        local id = strike(now)
        if not id and grouped() then return end      -- maybe not ours
        return F.Spawn("avoid", nil, L[F.AVOIDS[action]], id)
    end
    if action ~= "WOUND" then return end
    local crit = flag == "CRITICAL"
    local id = strike(now)
    if id then return F.Spawn(crit and "crit" or "hit", amount, nil, id) end
    if school == 1 then
        -- 1.3.0: the burst has its own style, crit or not, so that it reads
        -- as one event with the end of the gauge.
        if F.TakeBurst(now, amount, crit) then return end
        local tick = F.BleedTick(now)
        if tick then return F.Spawn(crit and "crit" or "tick", amount, nil, tick) end
    end
    local alone = not grouped()
    if school == 8 and alone then return F.Spawn(crit and "crit" or "poison", amount, nil, nil, F.POISON_ICON) end
    local kind = alone and (crit and "crit" or "white") or "other"
    local e = F.Spawn(kind, amount)
    -- The cast event may come just after its hit: it can still claim it.
    if e and alone then lastPlain = { e = e, at = now } end
end

function F.OnCast(spellID)
    local id = Num(spellID)
    local key = id and ns.SPELL_KEY[id]
    if not (key and F.STRIKES[key]) then return end
    local now = GetTime()
    if lastPlain and now - lastPlain.at <= F.BEFORE and lastPlain.e:IsShown() and lastPlain.e.tex == nil then
        local e = lastPlain.e
        lastPlain = nil
        e.kind = e.kind == "crit" and "crit" or "hit"
        e.tex, e.name = ns.SpellTexture(id), ns.SpellName(id)
        e.life = F.STYLE[e.kind][4]
        dress(e)
        lastCast = { id = id, key = key, at = now, used = true }
        return
    end
    lastCast = { id = id, key = key, at = now }
end

ns.On("UNIT_COMBAT", function(_, unit, action, flag, amount, school)
    if unit ~= nil and not IsSecret(unit) and unit ~= "target" then return end
    F.OnCombat(action, flag, amount, school)
end, "target")
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
    if unit ~= nil and not IsSecret(unit) and unit ~= "player" then return end
    F.OnCast(spellID)
end, "player")
ns.On("PLAYER_TARGET_CHANGED", function() lastPlain = nil end)

---------------------------------------------------------------------------
-- Preview (/nb test): a short made-up fight, plain numbers.
---------------------------------------------------------------------------
F.DEMO = {
    { 0.2, "hit", 412, "sinister" }, { 0.8, "white", 138 }, { 1.5, "crit", 806, "hemo" },
    { 1.9, "poison", 96 }, { 2.6, "avoid", nil, "sinister", "Dodge" }, { 3.2, "tick", 164, "rupture" },
    { 3.9, "white", 141 }, { 4.6, "crit", 1648, "evis" }, { 5.3, "tick", 164, "rupture" },
    { 6.0, "hit", 455, "ghostly" }, { 6.6, "tick", 92, "garrote" }, { 7.3, "other", 522 },
}
function F.Demo()
    if not (on() and driver and C_Timer and C_Timer.After) then return false end
    for _, d in ipairs(F.DEMO) do
        C_Timer.After(d[1], function()
            local sp = d[4] and ns.SPELLS[d[4]]
            local id = sp and (sp.known or (sp.ids and sp.ids[#sp.ids])) or nil
            F.Spawn(d[2], d[3], d[5] and L[d[5]] or nil, id, d[2] == "poison" and F.POISON_ICON or nil)
        end)
    end
    return true
end

---------------------------------------------------------------------------
-- The game's own numbers over enemies (a game setting: changed only when the
-- player clicks our check box).
---------------------------------------------------------------------------
F.CVARS = { "floatingCombatTextCombatDamage_v2", "floatingCombatTextCombatLogPeriodicSpells_v2",
            "floatingCombatTextCombatDamage", "floatingCombatTextCombatLogPeriodicSpells" }

local function getCVar(name)
    local v = C_CVar and C_CVar.GetCVar and Call(C_CVar.GetCVar, name)
    if v == nil and GetCVar then v = Call(GetCVar, name) end
    return Str(v)
end

-- true / false: shown or not; nil: the client has none of these settings.
function F.GameNumbersShown()
    for _, name in ipairs(F.CVARS) do
        local v = getCVar(name)
        if v ~= nil then return v ~= "0" end
    end
    return nil
end

-- 1.1.4, on the player's request: while our numbers are shown, the game's
-- are off (db.hideGameNumbers, on by default); when ours are turned off,
-- or that setting is unticked, the game's come back if we hid them.
function F.SyncGameNumbers()
    local db = ns.db
    if not db then return true end
    local want
    if on() and db.hideGameNumbers ~= false then want = false
    elseif db.gameNumbersHidden then want = true
    else return true end
    local now = F.GameNumbersShown()
    if now == nil then return true end
    if now == want then
        -- Already as wanted: numbers the player had turned off themself are
        -- not ours to turn back on later (1.1.7).
        if want == true then db.gameNumbersHidden = nil end
        return true
    end
    if ns.InCombat() then return false end
    local ok = F.SetGameNumbers(want)
    if ok then db.gameNumbersHidden = (want == false) or nil end
    return ok
end
ns.Listen("BUILT", function() if ns.Apply and ns.Apply.gameNumbers then ns.Apply.gameNumbers() end end)

-- 1.1.7: the game setting is shared by every character. What we turned off
-- is turned back on at logout (any class), and at login on a character that
-- does not run the HUD (a crash skipped the logout), so other classes, or
-- the game without this addon, keep their damage numbers. The next rogue
-- login turns them off again.
function F.RestoreGameNumbers()
    local db = ns.db
    if not (db and db.gameNumbersHidden) or ns.InCombat() then return false end
    if F.GameNumbersShown() == false and not F.SetGameNumbers(true) then return false end
    db.gameNumbersHidden = nil
    return true
end
-- Not while the addon under its former name runs (1.2.0): the setting is its to keep.
ns.On("PLAYER_LOGOUT", function() if not ns.OldAddonLoaded() then F.RestoreGameNumbers() end end)
ns.On("PLAYER_ENTERING_WORLD", function() if not ns.isRogue and not ns.OldAddonLoaded() then F.RestoreGameNumbers() end end)

-- Returns true when every setting the client has took the value.
function F.SetGameNumbers(show)
    if ns.InCombat() then return false end
    local want, any, ok = show and "1" or "0", false, true
    for _, name in ipairs(F.CVARS) do
        if getCVar(name) ~= nil then
            any = true
            local set = C_CVar and C_CVar.SetCVar or SetCVar
            pcall(set, name, want)
            if getCVar(name) ~= want then ok = false end
            local d = ns.Diag and ns.Diag.Root and ns.Diag.Root()
            if type(d) == "table" then
                d.gameNumbers = d.gameNumbers or {}
                d.gameNumbers[name] = { want = want, now = getCVar(name) or "nil" }
            end
        end
    end
    return any and ok
end
