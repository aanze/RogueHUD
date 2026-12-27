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
--   * a Physical hit on the tick schedule of one of our bleeds is its tick
--     (within 0.1 s, one hit per tick: F.TICK_WINDOW);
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
-- Bleed tick schedule match. 0.45 s until 1.8.2, and every hit in it: with
-- ticks every 2 or 3 s, that called a tick any plain hit over a third of the
-- time. The fights recorded hit by hit (2026-12-22, 26 alone and 14 in a
-- group) show the real ticks within 0.1 s of their time, and around them a
-- flat background of swings; in a group the target took 7 to 15 hits a
-- second and two to five times more "ticks" were drawn than there were.
-- 1.8.3: 0.1 s, and one hit per scheduled tick. The game names neither the
-- spell nor who hit: in a group the hit that takes a tick's place may still
-- be somebody else's.
F.TICK_WINDOW = 0.1
-- Death Mark burst around the mark's end (seconds before, after). Until
-- 1.2.0 every plain hit within 0.6 s of the end took the mark's icon (a
-- white swing of 43 read as a second burst); 1.3.0 gave it to the hit
-- closest to the end. 1.4.2, from two real journals: time cannot tell. A
-- swing 31 ms before the end took the burst, and the real one, 96 ms after
-- the end in the same frame as a bleed tick, read as a tick. So the amount
-- decides, in the widgets (it is hidden from Lua): every plain hit in the
-- window is drawn twice, as what it would be otherwise and as the burst,
-- each behind a gate (ns.SecretGate's bar): the burst shows when the amount
-- reaches the threshold, the other one below it. Real bursts came 10 to
-- 96 ms after the end, never before.
-- 1.9.3: the window let hits in from 50 ms before the end to 600 ms after
-- it. A fight of 2026-12-22: estimate 766, so a gate at 383; a critical hit
-- 15 ms before the end (a swing, well over 383) was drawn as a burst, then
-- the real one 10 ms after the end: two Death Marks on screen for one.
-- Every burst on record came 9 to 96 ms after the end (9, 10, 10 in that
-- journal): nothing 250 ms after the end is a burst.
-- 1.9.4: 1.9.3 also shut the window 5 ms before the end. The next journal
-- had a mark whose only hits near its end came 9 ms before it (in the frame
-- the target's health fell) and 276 ms after: that burst would have been
-- drawn as a plain hit. Time cannot tell (1.4.2 was right); the 50 ms
-- before the end are back, and the threshold does the work (F.BurstGate).
-- 1.10.0, from 44 marks recorded with every hit around their end: the burst
-- is never flagged critical (the 13 marks with one hit only near their end
-- all had a plain one, at a crit rate of 32 %), and it comes from 91 ms
-- before the computed end to 96 ms after. So a critical hit is never the
-- burst, whatever its amount, and the window opens 100 ms before the end.
F.DM_WINDOW = { before = 0.1, after = 0.25 }
-- Threshold: that share of the model's estimate (real bursts ran 1.3 to 2
-- times over it), and at least `over` times the biggest crit tick of our
-- bleeds on the target, so a tick or a swing cannot pass.
-- 1.9.4: a critical swing could pass (estimate 766, threshold 383, see
-- F.DM_WINDOW). The threshold is also at least `over` times a critical hit
-- of the biggest of our strikes the model has learned (a weapon strike: no
-- swing of ours goes over it). A burst smaller than that is drawn as a
-- plain hit: its amount cannot tell it from one.
-- 1.10.0: that floor hid the burst of a one-point mark (estimate 531,
-- threshold 571) beside a critical Hemorrhage: the player read the burst
-- under Hemorrhage's name. Critical hits are now told by their flag, so the
-- floor only has to clear plain hits: `over` times a plain tick, a plain
-- strike.
F.DM_GATE = { share = 0.5, over = 1.25, tick = 1.5 }
F.GATED = 8                             -- entries with a gate (two per hit in the window)
F.GATE = { w = 1000, h = 240, len = 60000 }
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
local gpool = {}                        -- gated entries (Death Mark's end)
local driver
local lastCast                          -- { id, key, at, used }
local lastPlain                         -- last unattributed entry { e, at }
local fanSide = 1
local fanLane = { [1] = 0, [-1] = 0 }
F.LANES = 3                             -- fan: lanes per side (1.1.6)
F.COL_DRIFT = 18                        -- column: slow rise, px/s
F.COL_GAP = 6                           -- column: above the target's name row (1.4.3)
F.live, F.pool, F.gpool = live, pool, gpool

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
-- gated: the icon and the texts live in a gate's content (a clipping window
-- centred on the entry), shown or not by the amount (setGate).
local function newEntry(gated)
    local e = CreateFrame("Frame", nil, UIParent)
    e:SetFrameStrata("MEDIUM")
    e:SetSize(1, 1)
    e:EnableMouse(false)
    e.host = e
    if gated and ns.SecretGate then
        e.gate = ns.SecretGate(e, F.GATE.w, F.GATE.len)
        e.gate:SetSize(F.GATE.w, F.GATE.h)
        e.gate:SetPoint("CENTER", e, "CENTER", 0, 0)
        e.host = e.gate.content
    end
    e.gated = gated and true or nil
    e.icon = C.Icon(e.host, 20, false)
    e.num = e.host:CreateFontString(nil, "OVERLAY")
    e.lbl = e.host:CreateFontString(nil, "OVERLAY")
    font(e.num, 20)
    font(e.lbl, 14)
    e:Hide()
    return e
end

local function build()
    for i = 1, F.MAX do pool[i] = newEntry() end
    for i = 1, F.GATED do gpool[i] = newEntry(true) end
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
        e.icon:SetPoint("RIGHT", e.host, "CENTER", -2, 0)
        e.icon:Show()
        e.num:SetPoint("LEFT", e.host, "CENTER", 2, 0)
    else
        e.icon:Hide()
        e.num:SetPoint("CENTER", e.host, "CENTER", 0, 0)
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

local function take(gated)
    local e = table.remove(gated and gpool or pool)
    if e then return e end
    -- All in flight: recycle the oldest of that sort.
    for i, o in ipairs(live) do
        if (o.gated or false) == (gated or false) then
            table.remove(live, i)
            o:Hide()
            return o
        end
    end
end

-- gate.min: shown when the amount reaches it; gate.max: shown up to it;
-- no gate: shown. The amount only goes to the bar. A refused call leaves
-- the burst hidden and the other drawing shown. Returns whether it is set.
local function setGate(e, amount, gate)
    local bar = e.gate.bar
    bar:SetMinMaxValues(0, 1)
    if not gate then bar:SetValue(1) return true end
    local burst = gate.min ~= nil
    bar:SetValue(burst and 0 or 1)
    local ok
    if burst then
        ok = Present(amount) and pcall(bar.SetMinMaxValues, bar, 0, gate.min) and pcall(bar.SetValue, bar, amount)
    else
        ok = Present(amount) and pcall(bar.SetMinMaxValues, bar, 0, amount) and pcall(bar.SetValue, bar, gate.max)
    end
    if not ok then
        bar:SetMinMaxValues(0, 1)
        bar:SetValue(burst and 0 or 1)
    end
    return ok and true or false
end

-- Journal: where the entries were anchored (diag.floatAnchors), to see in
-- game whether the nameplate anchor holds.
function F.NoteAnchor(where)
    local d = ns.Diag and ns.Diag.Root and ns.Diag.Root()
    if type(d) ~= "table" then return end
    d.floatAnchors = d.floatAnchors or {}
    d.floatAnchors[where] = (d.floatAnchors[where] or 0) + 1
end

-- Column: where a new line starts, above our target bar's top. 1.4.3: over
-- the name row (until then 10 px over the health bar, on the name and the
-- "ELITE" tag), and over the Death Mark gauge while it stands there. The
-- text is centred on the entry: half its height is added.
function F.ColumnBase(kind)
    local scale = tonumber(ns.db and ns.db.scale) or 1
    local head = C.ROW and C.ROW.hp and -C.ROW.hp or 22
    local G = ns.modules.MarkGauge
    local gauge = G and G.Above and G.Above() or 0
    return (head + gauge) * scale + F.COL_GAP + F.STYLE[kind][1] * F.Scale() / 2
end

-- An entry's offsets are read in its own scale: divided by it, so that a
-- number popping in (scale 1.7 or 2.2) does not start further out.
local function setPoint(e, scale)
    e:SetScale(scale)
    e:ClearAllPoints()
    if not (e.anchor and pcall(e.SetPoint, e, "BOTTOM", e.anchor, "TOP", e.x / scale, e.y / scale)) then
        if e.anchor then F.NoteAnchor("screen") end
        e.anchor = nil
        e:SetPoint("CENTER", UIParent, "CENTER", e.x / scale, (120 + e.y) / scale)
    end
end

-- kind, amount (secret or nil), text (avoids), spell id (icon and name);
-- gate: { min = n } or { max = n }, drawn only when the amount is on that
-- side; twin: the other drawing of the same hit (they share a line).
function F.Spawn(kind, amount, text, spellID, tex, gate, twin)
    if not driver then return nil end
    local e = take(gate and true or false)
    if not e then return nil end
    e.gateSet = nil
    if e.gate then e.gateSet = setGate(e, amount, gate) end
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
        if not (twin and twin.col) then
            for _, o in ipairs(live) do
                if o.col and o.ty then o.ty = o.ty + h end
            end
        end
        e.x, e.y = 60, 0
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
    if column then e.y = (twin and twin.col and twin.ty) or F.ColumnBase(kind) end
    e.ty = column and e.y or nil
    e.age, e.life = 0, F.STYLE[kind][4]
    e:SetAlpha(F.STYLE[kind][3])
    setPoint(e, F.POP[kind] and F.POP[kind][1] or 1)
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
            local back = e.gated and gpool or pool
            back[#back + 1] = e
        else
            -- Crits pop (1.7 -> 1 in 0.1 s) and hang a little before rising;
            -- the Death Mark burst likewise, bigger and longer (1.3.0).
            local slow, scale = 1, 1
            local pop = F.POP[e.kind]
            if pop then
                scale = e.age < pop[2] and pop[1] - (pop[1] - 1) * e.age / pop[2] or 1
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
            setPoint(e, scale)
            i = i + 1
        end
    end
    if #live == 0 and driver then driver:Hide() end
end

function F.Clear()
    for i = #live, 1, -1 do
        live[i]:Hide()
        local back = live[i].gated and gpool or pool
        back[#back + 1] = live[i]
        live[i] = nil
    end
    if driver then driver:Hide() end
end

---------------------------------------------------------------------------
-- Which spell did it
---------------------------------------------------------------------------
local function grouped() return ns.Bool(Call(IsInGroup)) == true end

-- One of our bleeds ticking now on this target: its spell id, the distance
-- to the tick's time, the bleed and the tick's number. A tick already given
-- to a hit (F.TakeTick) is not given again.
function F.BleedTick(now)
    local K = ns.modules.Kill
    local M = K and K.Model
    local id = K and K.TargetId and K.TargetId()
    local dots = M and id and M.dots and M.dots[id]
    if not dots then return nil end
    local best, bestD, bestK
    for _, dot in pairs(dots) do
        if dot.interval and dot.appliedAt and now <= (dot.expiresAt or 0) + dot.interval / 2 then
            local k = math.max(1, math.floor((now - dot.appliedAt) / dot.interval + 0.5))
            local d = math.abs(now - (dot.appliedAt + k * dot.interval))
            local taken = dot.floatTick == k and dot.floatFrom == dot.appliedAt
            if d <= F.TICK_WINDOW and not taken and (not bestD or d < bestD) then best, bestD, bestK = dot, d, k end
        end
    end
    return best and best.spellID or nil, bestD, best, bestK
end
-- That tick of that bleed has its hit.
function F.TakeTick(dot, k) dot.floatTick, dot.floatFrom = k, dot.appliedAt end

-- A Death Mark of ours ending now on this target: its spell id, the mark,
-- the seconds from its end (negative before). 1.13.1: also when the model has
-- just let go of it, the fight over a moment before the burst (M.MarkOrGone).
function F.MarkBurst(now)
    local K = ns.modules.Kill
    local M = K and K.Model
    local id = K and K.TargetId and K.TargetId()
    local mark = M and id and M.MarkOrGone and M.MarkOrGone(id)
    if not (mark and mark.expiresAt) or mark.unsure then return nil end
    local off = now - mark.expiresAt
    if off >= -F.DM_WINDOW.before and off <= F.DM_WINDOW.after then
        return ns.SPELLS.deathmark and ns.SPELLS.deathmark.known or 1325758, mark, off
    end
end

-- The amount from which a plain hit at that mark's end is its burst, or
-- nil when the model has no estimate (then nothing is called a burst).
-- 1.13.1, tick: the hit falls on the time of one of our ticks. The share of
-- the estimate is left out: a plain hit well over our biggest plain tick is
-- not that tick, however small beside the estimate. The estimate counts the
-- swings to come; held away from the target none lands, and a burst under
-- half of it was drawn as the tick (journal: 359 for 1560 estimated).
-- `tick` times our biggest tick: another rogue's Hemorrhage, that the model
-- does not see, makes it 1.4 times bigger.
function F.BurstGate(mark, now, tick)
    local K = ns.modules.Kill
    local M = K and K.Model
    local id = K and K.TargetId and K.TargetId()
    local est = mark and mark.est
    if not (M and id and type(est) == "number" and est >= 1) then return nil end
    local top = 0
    for _, dot in pairs(M.dots[id] or {}) do
        local v = M.Tick(dot) * M.Factor(id, dot.key, now)
        if v > top then top = v end
    end
    local strike = 0
    local store = M.Store and M.Store()
    for spell in pairs(store and type(store.hitAvg) == "table" and store.hitAvg or {}) do
        local unit = M.HitUnit(spell)
        if type(unit) == "number" and unit > strike then strike = unit end
    end
    local least = math.max(top, strike) * F.DM_GATE.over
    if tick and top > 0 then return math.floor(math.max(top * F.DM_GATE.tick, least) + 0.5) end
    return math.floor(math.max(est * F.DM_GATE.share, least) + 0.5)
end

-- A plain Physical hit while a mark of ours ends: drawn twice, as the tick
-- or the swing it would be otherwise and as the burst, the amount choosing
-- which one is seen (see F.DM_WINDOW). Each hit goes to the journal ("dm
-- float": off in ms, gate, tick distance), to check against real fights.
function F.MarkHit(now, amount, crit)
    local id, mark, off = F.MarkBurst(now)
    if not id then return nil end
    local tick, dTick = F.BleedTick(now)
    local gate = F.BurstGate(mark, now, tick)
    local plain, burst
    if gate and not crit then
        local kind = tick and (crit and "crit" or "tick") or (grouped() and "other" or (crit and "crit" or "white"))
        plain = F.Spawn(kind, amount, nil, tick, nil, { max = gate * (1 - F.GATE.w / F.GATE.len) })
        burst = F.Spawn("burst", amount, nil, id, nil, { min = gate }, plain)
    end
    mark.floatNotes = (mark.floatNotes or 0) + 1
    if mark.floatNotes <= F.DM_NOTES then
        -- 1.11.0, journal only: the same in a few characters on the fight's
        -- own record (dmlog[].bursts[].float), which outlives the journal's
        -- ring: "<ms from the end>:<crit | burst | refused | none>".
        local how = crit and "crit" or gate and ((burst and burst.gateSet and plain and plain.gateSet) and "burst" or "refused") or "none"
        mark.floats = (mark.floats and (mark.floats .. " ") or "") .. math.floor(off * 1000 + 0.5) .. ":" .. how
        if mark.rec then mark.rec.float = mark.floats end
        local K = ns.modules.Kill
        if K and K.Diag then
            K.Diag("dm float", { off = math.floor(off * 1000 + 0.5), gate = gate or "no estimate", crit = crit or nil, dropped = mark.dropped,
                tick = dTick and math.floor(dTick * 1000 + 0.5) or nil,
                set = crit and "critical: not the burst" or gate and ((burst and burst.gateSet and plain and plain.gateSet) and "yes" or "refused") or nil })
        end
    end
    return plain or burst
end

-- 1.9.5: a shot of the ranged weapon. The player saw no number for it: the
-- journal (diag.floatLog) showed Shoot Crossbow (7919) cast and the hits
-- after it drawn as anybody's, small and grey in a group, plain white alone.
-- The bolt flies: the first Physical hit within F.SHOT_AFTER of the cast,
-- that is no tick of our bleeds nor a mark's burst, takes the shot's icon.
-- Only 7919 was read in game; the others are the same spell for the other
-- weapons, by their usual ids (the meter files them under Auto Shot, 75).
F.SHOTS = { [7919] = true, [7918] = true, [2480] = true, [3018] = true, [2764] = true, [75] = true }
F.SHOT_AFTER = 1.2
local lastShot
local function shot(now)
    if lastShot and now - lastShot.at <= F.SHOT_AFTER and not F.BleedTick(now) and not F.MarkBurst(now) then
        local id = lastShot.id
        lastShot = nil
        return id
    end
end

-- A fresh strike of ours, used once.
local function strike(now)
    if lastCast and not lastCast.used and now - lastCast.at <= F.AFTER then
        lastCast.used = true
        return lastCast.id
    end
end

-- 1.9.1: a hit the target absorbed, blocked or resisted may come to nothing,
-- and was drawn as "0" (the journal showed hits flagged ABSORB and
-- BLOCK_REDUCED in the fights where zeros were seen; the amount is hidden).
-- Such a hit is drawn behind a gate that opens from 1: a hit of 0 is not
-- drawn at all.
F.PLAIN_FLAG = { [""] = true, CRITICAL = true, CRUSHING = true, GLANCING = true }
local function onCombat(action, flag, amount, school)
    if not on() or IsSecret(action) then return end
    action = Str(action)
    local now = GetTime()
    flag = not IsSecret(flag) and Str(flag) or nil
    school = not IsSecret(school) and Num(school) or nil
    local some = flag and not F.PLAIN_FLAG[flag] and { min = 1 } or nil
    if F.AVOIDS[action] then
        local id = strike(now)
        if not id and grouped() then return end      -- maybe not ours
        return F.Spawn("avoid", nil, L[F.AVOIDS[action]], id)
    end
    if action ~= "WOUND" then return end
    local crit = flag == "CRITICAL"
    local id = strike(now)
    if not id and school == 1 then id = shot(now) end
    if id then return F.Spawn(crit and "crit" or "hit", amount, nil, id, nil, some) end
    if school == 1 then
        -- The burst has its own style, crit or not, so that it reads as one
        -- event with the end of the gauge (1.3.0); told by its amount (1.4.2).
        if F.MarkHit(now, amount, crit) then return end
        local tick, _, dot, k = F.BleedTick(now)
        if tick then
            F.TakeTick(dot, k)
            return F.Spawn(crit and "crit" or "tick", amount, nil, tick, nil, some)
        end
    end
    local alone = not grouped()
    if school == 8 and alone then return F.Spawn(crit and "crit" or "poison", amount, nil, nil, F.POISON_ICON, some) end
    local kind = alone and (crit and "crit" or "white") or "other"
    local e = F.Spawn(kind, amount, nil, nil, nil, some)
    -- The cast event may come just after its hit: it can still claim it.
    if e and alone then lastPlain = { e = e, at = now } end
    return e
end

-- 1.9.1, journal only (diag.floatLog): what was drawn for the hits that land
-- outside a fight or within 4 s of a cast of ours that is no strike (a shot,
-- a throw: the player saw no number for his ranged weapon, and the fight's
-- own record starts too late to show the pull).
F.NOTE = { keep = 60, after = 4 }
local otherCast
function F.Note(action, flag, school, e)
    local now = GetTime()
    local cast = otherCast and now - otherCast.at <= F.NOTE.after and otherCast.id or nil
    if ns.InCombat() and not cast then return end
    local d = ns.Diag and ns.Diag.Root and ns.Diag.Root()
    if type(d) ~= "table" then return end
    d.floatLog = d.floatLog or {}
    if #d.floatLog >= F.NOTE.keep then table.remove(d.floatLog, 1) end
    local function say(v) if IsSecret(v) then return "secret" end return v end
    d.floatLog[#d.floatLog + 1] = { t = math.floor(now * 100 + 0.5) / 100, action = say(action), flag = say(flag), school = say(school), cast = cast,
                                    on = on(), fight = ns.InCombat() or nil, drawn = e and e.kind or "nothing" }
end
function F.OnCombat(action, flag, amount, school)
    local e = onCombat(action, flag, amount, school)
    F.Note(action, flag, school, e)
    return e
end

function F.OnCast(spellID)
    local id = Num(spellID)
    local key = id and ns.SPELL_KEY[id]
    if not (key and F.STRIKES[key]) then
        -- (1.9.4: only a spell the addon does not know: Garrote, Rupture
        -- and the mark had filled the journal in one fight)
        if id and not key then otherCast = { id = id, at = GetTime() } end
        if id and F.SHOTS[id] then lastShot = { id = id, at = GetTime() } end
        return
    end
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
