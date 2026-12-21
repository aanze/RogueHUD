-- Death Mark gauge (1.3.0): while one of our marks is on the target, a bar
-- above the target's name fills with what the mark has stored so far,
-- like the combo damage counter of an action game, until the burst.
--   * solid fill: already stored (bleed ticks dealt in the window, direct
--     hits, white swings), as burst damage, out of the mark's cap;
--   * hatched ghost: the whole estimate, the ticks and swings still to come;
--   * the number « ≈ N » pops on every gain, a white flash runs on the
--     fill's edge; tiers I / II / III / MAX at 50, 75 and 100 % of the cap;
--   * a thin steel line drains over the mark's 6 s;
--   * at the end (burst seen, or mark run out) the gauge flashes and fades,
--     as FloatText shows the real burst over the target in its own style.
-- Every number comes from KillModel (M.MarkCharge): plain estimates of our
-- own. Nothing here reads the target's health or a damage amount, so there
-- is no secret value to handle. Plain frames only (allowed in combat).
local ADDON, ns = ...
local G = {}
ns.modules.MarkGauge = G

local Call, Num = ns.Call, ns.Num
local C = ns.modules.Console
local L = ns.L
local COL = C.COLORS

G.KEY = "markGauge"                     -- edit-mode component, db.offsets key
G.HEIGHT = 72
G.TOP_H = 34                            -- label, tier and number row
G.TRACK_H = 14
G.NUM_SIZE = 34
G.QUERY = 0.05                          -- seconds between two model reads while shown
G.FILL_RATE, G.GHOST_RATE = 12, 8       -- easing speeds of the fill and the ghost
G.POP = { scale = 1.45, time = 0.28 }   -- the number on a gain
G.FLASH = 0.3                           -- white edge on a gain
G.APPEAR = 0.2                          -- fade in
G.END = { time = 0.6, flash = 0.15 }    -- end: bright flash, then fade out
G.GAIN = 0.5                            -- smallest gain that pops
-- Share of the cap -> tier (the mockup's tierOf).
G.TIERS = { { 1, "MAX" }, { 0.75, "III" }, { 0.5, "II" }, { 0, "I" } }
G.FILL_FROM = { 0.561, 0.184, 0.157 }   -- blood ...
G.FILL_TO = { 0.890, 0.741, 0.357 }     -- ... to gold

local gauge
local st = { queryAcc = 0 }
G.state = st

local function on() return ns.db and ns.db.markGauge ~= false end

-- Setting db.markGaugePlace (1.4.3): "above" the target's name, or to the
-- "right" of the target column, after the kill slot.
function G.PlaceKey() return ns.db and ns.db.markGaugePlace == "right" and "right" or "above" end
G.RIGHT = { gap = 14, dy = 9, max = 260 }   -- dy: the track on the health bar's line

-- Above: the target column's width (the health bar's), the setting the
-- layout uses. On the right: no wider than G.RIGHT.max (a 16:9 screen ends
-- about there).
function G.Width()
    local w = tonumber(ns.db and ns.db.width) or 300
    if w < 50 then w = 300 end
    if G.PlaceKey() == "right" then w = math.min(w, G.RIGHT.max) end
    return w
end

function G.TierOf(banked, cap)
    if not (cap and cap > 0) then return "I" end
    local q = banked / cap
    for _, t in ipairs(G.TIERS) do
        if q >= t[1] - 1e-6 then return t[2] end
    end
    return "I"
end

-- Whole number, thousands grouped the way the language writes them
-- ("2,400" / "2 400"), like the decimal comma of RotationUI's seconds.
function G.Format(n)
    local s = tostring(math.floor((n or 0) + 0.5))
    local sep = ns.Lang() == "fr" and " " or ","
    local out = s
    repeat
        local k
        out, k = out:gsub("^(-?%d+)(%d%d%d)", "%1" .. sep .. "%2")
    until k == 0
    return out
end

local function seconds(s)
    local U = ns.modules.RotationUI
    if U and U.Fmt then return U.Fmt(s) end
    return string.format("%.1f", s)
end

local function grad(tex, a, b)
    if type(CreateColor) == "function" and tex.SetGradient
        and pcall(tex.SetGradient, tex, "HORIZONTAL", CreateColor(a[1], a[2], a[3], 1), CreateColor(b[1], b[2], b[3], 1)) then
        return
    end
    tex:SetVertexColor(b[1], b[2], b[3])
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------
local function texture(parent, layer, sub, file)
    local t = parent:CreateTexture(nil, layer, nil, sub)
    t:SetTexture(file or C.WHITE)
    return t
end

local function build()
    local foe = C.foe
    gauge = CreateFrame("Frame", nil, foe)
    gauge:EnableMouse(false)
    gauge:SetHeight(G.HEIGHT)
    gauge:SetWidth(G.Width())
    G.frame = gauge
    local base = Num(Call(gauge.GetFrameLevel, gauge)) or 2

    -- Top row: label, tier box, number (right).
    gauge.label = C.Font(gauge, 13, COL.mute, "LEFT")
    gauge.label:SetPoint("BOTTOMLEFT", gauge, "TOPLEFT", 0, -G.TOP_H + 4)
    gauge.label:SetText(L["DEATH MARK"])
    gauge.tier = CreateFrame("Frame", nil, gauge)
    gauge.tier:EnableMouse(false)
    gauge.tier:SetSize(24, 19)
    gauge.tier:SetPoint("BOTTOMLEFT", gauge.label, "BOTTOMRIGHT", 8, -3)
    C.Border(gauge.tier, { COL.gold[1], COL.gold[2], COL.gold[3], 0.6 })
    gauge.tier.text = C.Font(gauge.tier, 13, COL.gold, "CENTER")
    gauge.tier.text:SetPoint("CENTER", gauge.tier, "CENTER", 0, 0)
    gauge.tier.text:SetText("I")
    -- The number pops from its bottom-right corner: it lives in a small
    -- holder whose scale changes, pinned there with no offset (an offset
    -- would be scaled too and the number would slide).
    gauge.pin = CreateFrame("Frame", nil, gauge)
    gauge.pin:EnableMouse(false)
    gauge.pin:SetSize(1, 1)
    gauge.pin:SetPoint("BOTTOMRIGHT", gauge, "TOPRIGHT", 0, -G.TOP_H)
    gauge.holder = CreateFrame("Frame", nil, gauge)
    gauge.holder:EnableMouse(false)
    gauge.holder:SetSize(1, 1)
    gauge.holder:SetPoint("BOTTOMRIGHT", gauge.pin, "BOTTOMRIGHT", 0, 0)
    gauge.holder:SetFrameLevel(base + 6)
    gauge.num = C.Font(gauge.holder, G.NUM_SIZE, COL.gold, "RIGHT", "OUTLINE")
    gauge.num:SetPoint("BOTTOMRIGHT", gauge.holder, "BOTTOMRIGHT", 0, -2)
    gauge.num:SetText("0")
    gauge.approx = C.Font(gauge.holder, 16, COL.mute, "RIGHT")
    gauge.approx:SetPoint("BOTTOMRIGHT", gauge.num, "BOTTOMLEFT", -4, 3)
    gauge.approx:SetText("\226\137\136")          -- "≈": an estimate, not the game's number

    -- Track: dark ground, hairline border, ghost, fill, quarter ticks.
    local track = CreateFrame("Frame", nil, gauge)
    track:EnableMouse(false)
    track:SetPoint("TOPLEFT", gauge, "TOPLEFT", 0, -G.TOP_H - 4)
    track:SetPoint("TOPRIGHT", gauge, "TOPRIGHT", 0, -G.TOP_H - 4)
    track:SetHeight(G.TRACK_H)
    gauge.track = track
    track.bg = texture(track, "BACKGROUND")
    track.bg:SetAllPoints(track)
    track.bg:SetVertexColor(0.078, 0.086, 0.106, 0.92)
    -- The ghost: a window as wide as the estimate over a hatch as wide as the
    -- track, so the stripes stay put while the window grows (no stretching).
    local clip = CreateFrame("Frame", nil, track)
    clip:EnableMouse(false)
    Call(clip.SetClipsChildren, clip, true)
    clip:SetPoint("TOPLEFT", track, "TOPLEFT", 0, 0)
    clip:SetPoint("BOTTOMLEFT", track, "BOTTOMLEFT", 0, 0)
    clip:SetWidth(1)
    clip:SetFrameLevel(base + 2)
    gauge.ghost = clip
    clip.art = CreateFrame("Frame", nil, clip)
    clip.art:EnableMouse(false)
    clip.art:SetPoint("TOPLEFT", track, "TOPLEFT", 0, 0)
    clip.art:SetPoint("BOTTOMLEFT", track, "BOTTOMLEFT", 0, 0)
    clip.art:SetWidth(G.Width())
    clip.tint = texture(clip.art, "ARTWORK", 0)
    clip.tint:SetAllPoints(clip.art)
    clip.tint:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3], 0.08)
    clip.hatch = clip.art:CreateTexture(nil, "ARTWORK", nil, 1)
    if not pcall(clip.hatch.SetTexture, clip.hatch, ns.modules.Kill.HATCH, "REPEAT", "CLAMP") then
        clip.hatch:SetTexture(ns.modules.Kill.HATCH)
    end
    clip.hatch:SetAllPoints(clip.art)
    clip.hatch:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3], 0.42)
    -- Fill, edge flash and ticks over the ghost.
    local top = CreateFrame("Frame", nil, track)
    top:EnableMouse(false)
    top:SetAllPoints(track)
    top:SetFrameLevel(base + 3)
    gauge.top = top
    -- The border on the top layer, so the fill never covers it.
    C.Border(top, { COL.bone[1], COL.bone[2], COL.bone[3], 0.28 })
    gauge.fill = texture(top, "ARTWORK", 0)
    gauge.fill:SetPoint("TOPLEFT", track, "TOPLEFT", 0, 0)
    gauge.fill:SetPoint("BOTTOMLEFT", track, "BOTTOMLEFT", 0, 0)
    gauge.fill:SetWidth(1)
    grad(gauge.fill, G.FILL_FROM, G.FILL_TO)
    gauge.ticks = {}
    for i = 1, 3 do
        local t = texture(top, "OVERLAY", 1)
        t:SetVertexColor(0.051, 0.059, 0.075, 0.8)
        t:SetWidth(1)
        gauge.ticks[i] = t
    end
    gauge.glow = texture(top, "OVERLAY", 2, C.MEDIA .. "glow-soft")
    Call(gauge.glow.SetBlendMode, gauge.glow, "ADD")
    gauge.glow:SetVertexColor(1, 0.94, 0.78)
    gauge.glow:SetSize(26, G.TRACK_H + 18)
    gauge.edge = texture(top, "OVERLAY", 3)
    gauge.edge:SetVertexColor(1, 1, 1)
    gauge.edge:SetSize(3, G.TRACK_H + 6)
    gauge.burst = texture(top, "OVERLAY", 4)
    Call(gauge.burst.SetBlendMode, gauge.burst, "ADD")
    gauge.burst:SetAllPoints(track)
    gauge.burst:SetVertexColor(1, 0.92, 0.7)
    gauge.burst:SetAlpha(0)

    -- Clock under the track, then the captions.
    gauge.clock = texture(gauge, "ARTWORK")
    gauge.clock:SetVertexColor(COL.steel[1], COL.steel[2], COL.steel[3], 1)
    gauge.clock:SetHeight(2)
    gauge.clock:SetPoint("TOPLEFT", track, "BOTTOMLEFT", 0, -4)
    gauge.clock:SetWidth(G.Width())
    gauge.left = C.Font(gauge, 12, COL.mute, "LEFT")
    gauge.left:SetPoint("TOPLEFT", track, "BOTTOMLEFT", 0, -9)
    gauge.left:SetText("")
    gauge.cap = C.Font(gauge, 12, COL.mute, "RIGHT")
    gauge.cap:SetPoint("TOPRIGHT", track, "BOTTOMRIGHT", 0, -9)
    gauge.cap:SetText("")

    gauge:SetScript("OnUpdate", function(_, dt)
        local ok, err = pcall(G.Step, dt)
        if not ok then ns.ReportError(err) end
    end)
    gauge:Hide()
    G.Layout()
    G.Place()
end

-- Sizes that follow the column width (setting « width »).
function G.Layout()
    if not gauge then return end
    local w = G.Width()
    gauge:SetWidth(w)
    gauge.ghost.art:SetWidth(w)
    gauge.clock:SetWidth(w)
    -- One hatch tile per 128 px of a 16 px track: as the target bar's.
    local tile = 512 * G.TRACK_H / 64
    Call(gauge.ghost.hatch.SetTexCoord, gauge.ghost.hatch, 0, w / tile, 0, 1)
    for i, t in ipairs(gauge.ticks) do
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", gauge.track, "TOPLEFT", math.floor(w * i / 4 + 0.5), 0)
        t:SetPoint("BOTTOMLEFT", gauge.track, "BOTTOMLEFT", math.floor(w * i / 4 + 0.5), 0)
    end
end

-- Default place: above the target's name, as wide as the target bar;
-- db.offsets.markGauge moves it (edit mode). Called by C.Place. Until 1.4.1
-- it sat under the target's debuff rows, on top of the trigger bar, which
-- starts 26 units under the block (mockups/jauge-emplacement.html).
G.GAP = 8
function G.Place(frames)
    if not gauge then return end
    local x, y = C.Offset(G.KEY)
    gauge:ClearAllPoints()
    if G.PlaceKey() == "right" then
        gauge:SetPoint("LEFT", C.foe.killSlot, "RIGHT", G.RIGHT.gap + x, G.RIGHT.dy + y)
    else
        gauge:SetPoint("BOTTOMLEFT", C.foe, "TOPLEFT", x, G.GAP + y)
    end
    gauge:SetWidth(G.Width())
    if frames then frames[G.KEY] = gauge end
end
-- At its default place the gauge takes the room of the "READY" pops' right
-- half: they move over the player's column while it is shown (not for the
-- edit mode's still sample: there the pops show their own place).
local function atDefault()
    local x, y = C.Offset(G.KEY)
    return G.PlaceKey() == "above" and x == 0 and y == 0
end
local function pops(shown)
    local sample = st.test and st.test.kind == "sample"
    C.PlacePops(nil, shown and not sample and atDefault())
end
-- For the floating numbers' column (FloatText.lua): the height the gauge
-- takes above the target column while it is shown at its default place.
function G.Above()
    if not (gauge and st.phase and gauge:IsShown() and atDefault()) then return 0 end
    return G.GAP + G.HEIGHT
end
table.insert(C.placers, function(frames) G.Place(frames) end)

---------------------------------------------------------------------------
-- Where the numbers come from: the model, or a made-up mark (/nb test, edit
-- mode).
---------------------------------------------------------------------------
-- /nb test: a short scripted mark (the mockup's fight): 2,050 of a 2,400 cap
-- stored in 6 s, through tiers I, II and III, then the burst.
G.DEMO = { cap = 2400, points = 5, duration = 6, ratio = 1.04,
    hits = { { 0.4, 150 }, { 1.0, 55 }, { 1.5, 190 }, { 2.0, 260 }, { 2.3, 120 }, { 3.0, 55 },
             { 3.4, 150 }, { 4.0, 260 }, { 4.5, 190 }, { 5.0, 210 }, { 5.5, 150 }, { 5.9, 260 } } }

function G.TestCharge(now)
    local test, d = st.test, G.DEMO
    if not test then return nil end
    if test.kind == "sample" then
        return { banked = d.cap * 0.58, projected = d.cap * 0.82, cap = d.cap, points = d.points,
                 left = 3.6, duration = d.duration, landed = false, castAt = test.t0 }
    end
    local t = now - test.t0
    local banked, all = 0, 0
    for _, h in ipairs(d.hits) do
        all = all + h[2]
        if h[1] <= t then banked = banked + h[2] end
    end
    return { banked = math.min(d.cap, banked), projected = math.min(d.cap, all), cap = d.cap, points = d.points,
             left = math.max(0, d.duration - t), duration = d.duration, landed = t >= d.duration, castAt = test.t0 }
end

local function model()
    local K = ns.modules.Kill
    return K, K and K.Model
end

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
local function reset()
    st.phase, st.guid, st.castAt = nil, nil, nil
    st.banked, st.projected, st.cap, st.points = 0, 0, 0, 0
    st.shownFill, st.shownGhost, st.lastBanked = 0, 0, 0
    st.popAge, st.flashAge, st.endAge, st.appearAge = nil, nil, nil, nil
    st.numShown, st.tierShown, st.leftShown, st.capShown = nil, nil, nil, nil
    st.scale, st.why = 1, nil
end
reset()

function G.HideNow()
    reset()
    if gauge then gauge:Hide() pops(false) end
end

local function setNumber(v)
    local text = G.Format(v)
    if text ~= st.numShown then
        st.numShown = text
        gauge.num:SetText(text)
    end
    local tier = G.TierOf(v, st.cap)
    if tier ~= st.tierShown then
        st.tierShown = tier
        gauge.tier.text:SetText(tier)
        local w = Num(Call(gauge.tier.text.GetStringWidth, gauge.tier.text)) or 10
        gauge.tier:SetWidth(math.max(22, math.floor(w + 12)))
    end
end

local function start(id, c, now)
    reset()
    st.phase, st.guid, st.castAt = "live", id, c.castAt
    st.cap, st.points, st.duration = c.cap, c.points, c.duration
    local w = G.Width()
    st.banked, st.projected, st.lastBanked = c.banked, c.projected, c.banked
    st.shownFill = math.min(1, c.banked / c.cap) * w
    st.shownGhost = math.max(st.shownFill, math.min(1, c.projected / c.cap) * w)
    st.appearAge = 0
    gauge.label:SetText(L["DEATH MARK"])
    local capText = c.points == 1 and L("cap %d at 1 point", c.cap) or L("cap %d at %d points", c.cap, c.points)
    st.capShown = capText
    gauge.cap:SetText(capText)
    gauge.num:SetTextColor(COL.gold[1], COL.gold[2], COL.gold[3], 1)
    gauge.burst:SetAlpha(0)
    gauge.edge:Hide() gauge.glow:Hide()
    Call(gauge.holder.SetScale, gauge.holder, 1)
    gauge:SetAlpha(0)
    gauge:Show()
    pops(true)
    setNumber(c.banked)
end

-- A fresh reading of the mark: a gain pops the number and flashes the edge.
local function take(c, now)
    if c.banked > st.lastBanked + G.GAIN then
        st.popAge, st.flashAge = 0, 0
    end
    st.lastBanked = math.max(st.lastBanked, c.banked)
    st.banked, st.projected = c.banked, math.max(c.banked, c.projected)
    st.endsAt = now + c.left
    setNumber(st.banked)
end

local function finish(why, now)
    st.phase, st.endAge, st.why = "end", 0, why
    -- The burst holds everything stored: the fill runs to the estimate.
    if why == "landed" then st.banked = math.max(st.banked, st.projected) setNumber(st.banked) end
    st.endsAt = now
    if st.test and st.test.kind == "demo" then
        local F = ns.modules.FloatText
        if F and F.Spawn and ns.db.floatDamage ~= false then
            local sp = ns.SPELLS.deathmark
            F.Spawn("burst", st.banked * G.DEMO.ratio, nil, sp and (sp.known or (sp.ids and sp.ids[1])) or nil)
        end
    elseif st.guid then
        -- Journal: one line per mark, what the gauge showed at its end.
        local K = model()
        if K and K.Diag then
            K.Diag("dm gauge", { why = why, banked = math.floor(st.banked), projected = math.floor(st.projected),
                cap = st.cap, points = st.points })
        end
    end
end

-- Reads the mark on the current target (or the test one) and moves the
-- gauge to it: shown, followed, ended, or hidden at once.
function G.Refresh(now)
    if not gauge then return end
    now = now or GetTime()
    if not on() then
        if st.phase then G.HideNow() end
        return
    end
    local id, c
    if st.test then
        id, c = "test", G.TestCharge(now)
    else
        local K, M = model()
        id = K and K.TargetId and K.TargetId()
        c = id and M and M.MarkCharge and M.MarkCharge(id, now) or nil
    end
    -- Another target: follow it (its own mark, or nothing at once).
    if st.phase and st.guid ~= id then G.HideNow() end
    if not c then
        if st.phase == "live" then finish("expired", now) end
        return
    end
    if st.phase == "end" and c.castAt == st.castAt then return end
    if st.phase ~= "live" or c.castAt ~= st.castAt then
        -- A burst already landed is not shown again (back on its mob).
        if c.landed then return end
        start(id, c, now)
    end
    take(c, now)
    if c.landed then finish("landed", now) end
end

---------------------------------------------------------------------------
-- Motion: one OnUpdate on the gauge, only while it is shown.
---------------------------------------------------------------------------
local function ease(cur, target, rate, dt) return cur + (target - cur) * math.min(1, dt * rate) end

function G.Step(dt)
    if not st.phase then return end
    if st.phase == "live" then
        st.queryAcc = st.queryAcc + dt
        if st.queryAcc >= G.QUERY then
            st.queryAcc = 0
            G.Refresh()
            if not st.phase then return end
        end
    end
    local w = G.Width()
    local cap = st.cap > 0 and st.cap or 1
    local fillT = math.min(1, st.banked / cap) * w
    local ghostT = math.max(fillT, math.min(1, st.projected / cap) * w)
    st.shownFill = ease(st.shownFill, fillT, G.FILL_RATE, dt)
    st.shownGhost = math.max(st.shownFill, ease(st.shownGhost, ghostT, G.GHOST_RATE, dt))
    if st.shownFill < 0.5 then gauge.fill:Hide()
    else gauge.fill:SetWidth(st.shownFill) gauge.fill:Show() end
    if st.shownGhost < 0.5 then gauge.ghost:Hide()
    else gauge.ghost:SetWidth(st.shownGhost) gauge.ghost:Show() end

    -- Edge flash on a gain.
    if st.flashAge then
        st.flashAge = st.flashAge + dt
        local a = 1 - st.flashAge / G.FLASH
        if a <= 0 then
            st.flashAge = nil
            gauge.edge:Hide() gauge.glow:Hide()
        else
            local x = math.max(1, st.shownFill)
            gauge.edge:ClearAllPoints()
            gauge.edge:SetPoint("CENTER", gauge.track, "LEFT", x, 0)
            gauge.glow:ClearAllPoints()
            gauge.glow:SetPoint("CENTER", gauge.track, "LEFT", x, 0)
            gauge.edge:SetAlpha(a) gauge.glow:SetAlpha(a * 0.9)
            gauge.edge:Show() gauge.glow:Show()
        end
    end

    -- Number pop: 1.45 -> 1, white -> gold.
    local col = COL.gold
    if st.popAge then
        st.popAge = st.popAge + dt
        local k = st.popAge / G.POP.time
        if k >= 1 then
            st.popAge, st.scale = nil, 1
            gauge.num:SetTextColor(col[1], col[2], col[3], 1)
        else
            local e = 1 - (1 - k) * (1 - k)
            st.scale = G.POP.scale - (G.POP.scale - 1) * e
            gauge.num:SetTextColor(1 + (col[1] - 1) * e, 1 + (col[2] - 1) * e, 1 + (col[3] - 1) * e, 1)
        end
        Call(gauge.holder.SetScale, gauge.holder, st.scale)
    end

    -- Clock and seconds left.
    local dur = st.duration and st.duration > 0 and st.duration or 6
    local left = st.phase == "live" and math.max(0, (st.endsAt or 0) - GetTime()) or 0
    if left * w / dur < 0.5 then gauge.clock:Hide()
    else gauge.clock:SetWidth(left * w / dur) gauge.clock:Show() end
    local lt = L("%s s", seconds(left))
    if lt ~= st.leftShown then st.leftShown = lt gauge.left:SetText(lt) end

    -- Fade in; at the end, a bright flash then fade out.
    if st.phase == "end" then
        st.endAge = st.endAge + dt
        local landed = st.why == "landed"
        local f = math.max(0, 1 - st.endAge / G.END.flash)
        gauge.burst:SetAlpha(f * (landed and 0.85 or 0.4))
        if f > 0 then gauge.num:SetTextColor(1 + (col[1] - 1) * (1 - f), 1 + (col[2] - 1) * (1 - f), 1 + (col[3] - 1) * (1 - f), 1) end
        local fade = math.max(0, (st.endAge - G.END.flash) / (G.END.time - G.END.flash))
        gauge:SetAlpha(math.max(0, 1 - fade))
        if st.endAge >= G.END.time then
            local demo = st.test and st.test.kind == "demo"
            if demo then st.test = nil end
            G.HideNow()
            -- Back to the real target (a mark of ours may be on it).
            if demo then G.Refresh() end
        end
    elseif st.appearAge then
        st.appearAge = st.appearAge + dt
        if st.appearAge >= G.APPEAR then st.appearAge = nil gauge:SetAlpha(1)
        else gauge:SetAlpha(st.appearAge / G.APPEAR) end
    end
end

---------------------------------------------------------------------------
-- Previews
---------------------------------------------------------------------------
-- /nb test: the scripted mark. on = false cancels it (combat starts).
function G.SetTest(on)
    if not gauge then return false end
    if on then
        if not (ns.db and ns.db.markGauge ~= false) then return false end
        G.HideNow()
        st.test = { kind = "demo", t0 = GetTime() }
        G.Refresh()
        return true
    end
    if st.test and st.test.kind == "demo" then
        st.test = nil
        G.HideNow()
        G.Refresh()
    end
    return false
end

-- Edit mode: a still gauge, so it can be seen and moved.
function G.SetSample(on)
    if not gauge then return end
    if on then
        G.HideNow()
        st.test = { kind = "sample", t0 = GetTime() }
        if ns.db.markGauge ~= false then
            G.Refresh()
            st.appearAge = nil
            gauge:SetAlpha(1)
        end
        return
    end
    if st.test then
        st.test = nil
        G.HideNow()
        G.Refresh()
    end
end

-- Setting (Options: « Death Mark gauge »).
function ns.Apply.markGauge()
    if not gauge then return true end
    if ns.db.markGauge == false then G.HideNow()
    else G.Refresh() end
    return true
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function refresh() if gauge then G.Refresh() end end
ns.Listen("BUILT", function()
    if not ns.isRogue or gauge then return end
    build()
    refresh()
end)
ns.Listen("LAYOUT", function() G.Layout() G.Place() end)
-- KillModel's handlers for these events are registered first (file order):
-- the mark, the ticks seen and the burst are already counted when we read.
ns.On("PLAYER_TARGET_CHANGED", refresh)
ns.On("UNIT_SPELLCAST_SUCCEEDED", refresh, "player")
ns.On("UNIT_COMBAT", refresh, "target")
ns.On("UNIT_HEALTH", refresh, "target")
-- Hidden: a cheap look for a mark appearing without an event of ours.
ns.OnTick(function()
    if not gauge or st.phase or not on() then return end
    local _, M = model()
    if M and M.marks and next(M.marks) ~= nil then G.Refresh() end
end)
