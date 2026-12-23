-- Health / energy bars: three dressings ("satin", "lame", "braise") plus the
-- hidden flat "aplat", smooth movement, a pale trailing slice on damage, a
-- short flash on healing and, for "braise", a low-health glow.
--
-- Everything here works with secret values: the raw value goes to widget
-- setters only, nothing is compared or computed in Lua.
--   * Smoothing: StatusBar:SetValue(value, Enum.StatusBarInterpolation.ExponentialEaseOut)
--     (SimpleStatusBarAPI: "interpolation" argument, NeverSecret; secret value allowed).
--   * Trailing slice: a second bar behind the main one gets the same raw value
--     GHOST_DELAY seconds later.
--   * Gradients: Texture:SetGradient(orientation, minColor, maxColor) with ColorMixin colours.
--   * Low health ("braise"): UnitHealthPercent(unit, true, stepCurve) returns a
--     (secret) 1 or 0 that goes straight to Region:SetAlpha, which accepts secrets.
local ADDON, ns = ...
local B = {}
ns.modules.Bars = B

local Call, IsSecret, Present = ns.Call, ns.IsSecret, ns.Present

B.SKINS = { satin = true, lame = true, braise = true, aplat = true }
B.SKIN_ORDER = { "satin", "lame", "braise" }   -- "aplat" stays hidden (comparison only)
B.GHOST_DELAY = 0.45
B.LOW_THRESHOLD = 0.35                          -- braise: glow under 35 % health

local WHITE = "Interface\\Buttons\\WHITE8X8"
local SMOOTH = Enum and Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.ExponentialEaseOut

local function hex(s)
    return { tonumber(s:sub(1, 2), 16) / 255, tonumber(s:sub(3, 4), 16) / 255, tonumber(s:sub(5, 6), 16) / 255 }
end

-- Colours per bar kind (from the mockup). "braise" uses its own warmer set.
local PALETTE = {
    meHp   = { c = hex("6fb089"), hi = hex("9fd2b0"), lo = hex("44795b"), ghost = { 0.886, 0.941, 0.894, 0.62 }, glow = { 0.78, 1, 0.86 } },
    foeHp  = { c = hex("d0473d"), hi = hex("ee7a6a"), lo = hex("8e2d27"), ghost = { 0.961, 0.839, 0.8, 0.62 }, glow = { 1, 0.82, 0.745 } },
    energy = { c = hex("d7b252"), hi = hex("f3dc8e"), lo = hex("a7832f"), glow = { 1, 0.94, 0.745 } },
    -- The target's resource (1.11.0). Rage is a carmine, bluer than the
    -- target's health red it sits under. "power": a kind we do not know.
    mana   = { c = hex("4f86d9"), hi = hex("93b9f0"), lo = hex("2f5aa3"), glow = { 0.78, 0.88, 1 } },
    rage   = { c = hex("b3263a"), hi = hex("e0607a"), lo = hex("741323"), glow = { 1, 0.75, 0.8 } },
    focus  = { c = hex("d98a45"), hi = hex("f0b27c"), lo = hex("96541f"), glow = { 1, 0.86, 0.7 } },
    power  = { c = hex("8d919b"), hi = hex("c9cdd6"), lo = hex("5a5e68"), glow = { 0.9, 0.92, 1 } },
}
local BRAISE = {
    meHp   = { c = hex("67a878"), hi = hex("b7d9a0"), lo = hex("2f5e44"), ghost = { 0.94, 0.886, 0.769, 0.6 }, glow = { 1, 0.886, 0.627 } },
    foeHp  = { c = hex("cf4a34"), hi = hex("f39a62"), lo = hex("7d2219"), ghost = { 0.98, 0.839, 0.706, 0.6 }, glow = { 1, 0.745, 0.47 } },
    energy = { c = hex("dba94a"), hi = hex("f7d98a"), lo = hex("94621f"), glow = { 1, 0.863, 0.588 } },
}
-- 1.12.0: a target we cannot attack wears the green of our own bar.
PALETTE.friendHp, BRAISE.friendHp = PALETTE.meHp, BRAISE.meHp
B.PALETTE, B.BRAISE = PALETTE, BRAISE

-- Per skin: track colours (top, bottom), spark width / alpha, ghost tint, lines.
local LOOK = {
    satin  = { trackTop = hex("07080b"), trackBottom = hex("13161d"), spark = 0, sparkA = 0, hiLine = 0.34, hiOffset = 1 },
    lame   = { trackTop = hex("08090c"), trackBottom = hex("101318"), spark = 26, sparkA = 0.55, hiLine = 0.42, hiOffset = 0,
               core = true, shade = 0.28, ghostWhite = 0.55 },
    braise = { trackTop = hex("17110f"), trackBottom = hex("08080a"), spark = 22, sparkA = 0.6, hiLine = 0.35, hiOffset = 0,
               warmLine = true, inset = 0.7, low = true },
    aplat  = { flat = true },
}
B.LOOK = LOOK

local bars = {}       -- every bar made here
B.bars = bars

local function color(t, a)
    if type(CreateColor) ~= "function" then return nil end
    return CreateColor(t[1], t[2], t[3], a or 1)
end

-- Vertical gradient (bottom -> top) or horizontal (left -> right); flat colour when unavailable.
local function gradient(tex, orientation, minC, maxC, fallback)
    local a, b = color(minC, minC[4]), color(maxC, maxC[4])
    if a and b and tex.SetGradient and pcall(tex.SetGradient, tex, orientation, a, b) then
        tex.gradient = orientation
        return true
    end
    tex:SetVertexColor(fallback[1], fallback[2], fallback[3], fallback[4] or 1)
    return false
end

---------------------------------------------------------------------------
-- Low-health curve: 1 below LOW_THRESHOLD, 0 above (step).
---------------------------------------------------------------------------
-- Edge curve: 0 when the bar is empty or full, 1 in between. The spark's
-- alpha comes straight from the game through it, so a full bar has no
-- bright end (health is hidden from addons, it cannot be compared).
local edgeCurve
local function EdgeCurve()
    if edgeCurve ~= nil then return edgeCurve or nil end
    edgeCurve = false
    if not (C_CurveUtil and C_CurveUtil.CreateCurve) then return nil end
    local c = Call(C_CurveUtil.CreateCurve)
    if not c or IsSecret(c) then return nil end
    local ok = pcall(function()
        c:AddPoint(0, 0)
        c:AddPoint(0.03, 1)
        c:AddPoint(0.94, 1)
        c:AddPoint(0.995, 0)
        c:AddPoint(1, 0)
    end)
    if ok then edgeCurve = c end
    return edgeCurve or nil
end
B.EdgeCurve = EdgeCurve

local lowCurve
local function LowCurve()
    if lowCurve ~= nil then return lowCurve or nil end
    lowCurve = false
    if not (C_CurveUtil and C_CurveUtil.CreateCurve) then return nil end
    local c = Call(C_CurveUtil.CreateCurve)
    if not c or IsSecret(c) then return nil end
    local ok = pcall(function()
        if c.SetType and Enum and Enum.LuaCurveType and Enum.LuaCurveType.Step ~= nil then
            c:SetType(Enum.LuaCurveType.Step)
        end
        c:AddPoint(0, 1)
        c:AddPoint(B.LOW_THRESHOLD, 0)
        c:AddPoint(1, 0)
    end)
    if ok then lowCurve = c end
    return lowCurve or nil
end

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------
-- kind: "meHp", "foeHp", "friendHp", "energy" or a target resource. reverse: fills from the right.
-- opts.ghost: trailing slice; opts.low: low-health glow (braise only).
function B.Make(parent, kind, reverse, name, opts)
    opts = opts or {}
    local C = ns.modules.Console
    local base = (Call(parent.GetFrameLevel, parent) or 1)

    -- Track and trailing slice live on the lower bar so the main fill covers them.
    local ghost = CreateFrame("StatusBar", nil, parent)
    ghost:EnableMouse(false)
    ghost:SetFrameLevel(base + 1)
    ghost.track = ghost:CreateTexture(nil, "BACKGROUND")
    ghost.track:SetAllPoints()
    ghost.track:SetTexture(WHITE)
    ghost:SetStatusBarTexture(WHITE)
    if reverse then ghost:SetReverseFill(true) end
    ghost:SetMinMaxValues(0, 1)
    ghost:SetValue(0)

    local bar = CreateFrame("StatusBar", name, parent)
    bar:EnableMouse(false)
    bar:SetFrameLevel(base + 2)
    bar:SetStatusBarTexture(WHITE)
    if reverse then bar:SetReverseFill(true) end
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)
    ghost:SetAllPoints(bar)
    bar.ghost, bar.kind, bar.reverse = ghost, kind, reverse and true or false
    bar.useGhost = opts.ghost and true or false
    bar.useLow = opts.low and true or false
    if not bar.useGhost then ghost:SetStatusBarColor(0, 0, 0, 0) end

    local fill = bar:GetStatusBarTexture()
    bar.fill = fill
    -- The gradient is painted on its own texture laid over the fill: a status
    -- bar keeps re-colouring its own texture with its flat colour, which wiped
    -- a gradient set directly on it (the bars came out plain white in game).
    bar.paint = bar:CreateTexture(nil, "OVERLAY", nil, 0)
    bar.paint:SetTexture(WHITE)
    bar.paint:SetAllPoints(fill)
    bar.paint:Hide()
    -- Lines and shades on the fill (they follow its width).
    bar.hiLine = bar:CreateTexture(nil, "OVERLAY", nil, 1)
    bar.hiLine:SetTexture(WHITE)
    bar.shade = bar:CreateTexture(nil, "OVERLAY", nil, 1)
    bar.shade:SetTexture(WHITE)
    bar.inset = bar:CreateTexture(nil, "OVERLAY", nil, 2)
    bar.inset:SetTexture(WHITE)
    bar.inset:SetPoint("TOPLEFT") bar.inset:SetPoint("TOPRIGHT")
    bar.inset:SetHeight(4)
    -- Spark on the leading edge of the fill (additive).
    -- Both spark textures live in their own frame: its alpha (given by the
    -- game through the edge curve) hides them on a full or empty bar.
    bar.sparkBox = CreateFrame("Frame", nil, bar)
    bar.sparkBox:SetAllPoints(bar)
    Call(bar.sparkBox.EnableMouse, bar.sparkBox, false)
    bar.spark = bar.sparkBox:CreateTexture(nil, "OVERLAY", nil, 3)
    bar.spark:SetTexture(WHITE)
    Call(bar.spark.SetBlendMode, bar.spark, "ADD")
    -- Inside the fill only (never past its edge), brightest at the edge.
    local edge = reverse and "LEFT" or "RIGHT"
    bar.spark:SetPoint("TOP" .. edge, fill, "TOP" .. edge, 0, 0)
    bar.spark:SetPoint("BOTTOM" .. edge, fill, "BOTTOM" .. edge, 0, 0)
    bar.sparkCore = bar.sparkBox:CreateTexture(nil, "OVERLAY", nil, 4)
    bar.sparkCore:SetTexture(WHITE)
    bar.sparkCore:SetWidth(2)
    bar.sparkCore:SetPoint("TOP" .. edge, fill, "TOP" .. edge, 0, 0)
    bar.sparkCore:SetPoint("BOTTOM" .. edge, fill, "BOTTOM" .. edge, 0, 0)
    -- Healing flash over the fill.
    bar.flash = bar:CreateTexture(nil, "OVERLAY", nil, 5)
    bar.flash:SetTexture(WHITE)
    Call(bar.flash.SetBlendMode, bar.flash, "ADD")
    bar.flash:SetAllPoints(fill)
    bar.flash:SetAlpha(0)
    -- Low-health glow: its own frame (pulsed) holding a texture whose alpha comes from the game.
    bar.lowFrame = CreateFrame("Frame", nil, bar)
    bar.lowFrame:SetAllPoints()
    bar.lowFrame:SetFrameLevel(base + 4)
    bar.lowGlow = bar.lowFrame:CreateTexture(nil, "OVERLAY")
    bar.lowGlow:SetTexture(WHITE)
    bar.lowGlow:SetAllPoints()
    Call(bar.lowGlow.SetBlendMode, bar.lowGlow, "ADD")
    bar.lowGlow:SetAlpha(0)
    bar.lowFrame:Hide()
    local ag = Call(bar.lowFrame.CreateAnimationGroup, bar.lowFrame)
    if ag then
        local fade = Call(ag.CreateAnimation, ag, "Alpha")
        if fade then
            Call(fade.SetFromAlpha, fade, 0.35)
            Call(fade.SetToAlpha, fade, 1)
            Call(fade.SetDuration, fade, 0.55)
        end
        Call(ag.SetLooping, ag, "BOUNCE")
        bar.lowAnim = ag
    end
    -- Text above everything; Console.lua adds the font strings.
    bar.text = CreateFrame("Frame", nil, bar)
    bar.text:SetAllPoints()
    -- Well above anything another addon may lay on the bar (DoesItDie's
    -- heal overlay uses bar+1 .. bar+4).
    bar.text:SetFrameLevel(base + 12)
    C.Border(bar)

    bars[#bars + 1] = bar
    B.ApplySkin(bar)
    return bar
end

---------------------------------------------------------------------------
-- Dressing
---------------------------------------------------------------------------
function B.Skin()
    local s = ns.db and ns.db.skin
    if B.SKINS[s] then return s end
    return "satin"
end

function B.ApplySkin(bar)
    local skin = B.Skin()
    local L = LOOK[skin]
    local P = (skin == "braise" and BRAISE[bar.kind]) or PALETTE[bar.kind] or PALETTE.energy
    local fill, ghost = bar.fill, bar.ghost
    bar.skin = skin

    -- Track
    ghost.track:SetVertexColor(1, 1, 1, 1)
    if L.flat then
        local back = ns.modules.Console.COLORS.back
        ghost.track:SetVertexColor(back[1], back[2], back[3], back[4])
        ghost.track.gradient = nil
    else
        gradient(ghost.track, "VERTICAL", { L.trackBottom[1], L.trackBottom[2], L.trackBottom[3], 0.92 },
            { L.trackTop[1], L.trackTop[2], L.trackTop[3], 0.92 }, { L.trackBottom[1], L.trackBottom[2], L.trackBottom[3], 0.92 })
    end
    -- Trailing slice colour
    if bar.useGhost then
        local g = P.ghost or { 1, 1, 1, 0.6 }
        if L.ghostWhite then ghost:SetStatusBarColor(1, 1, 1, L.ghostWhite)
        else ghost:SetStatusBarColor(g[1], g[2], g[3], g[4]) end
    end
    -- Fill
    -- The bar itself always carries the flat base colour; the gradient sits on bar.paint.
    local paint, painted = bar.paint, false
    bar:SetStatusBarColor(P.c[1], P.c[2], P.c[3], 1)
    paint:SetVertexColor(1, 1, 1, 1)
    paint.gradient = nil
    if L.flat then
        painted = false
    elseif skin == "lame" then
        -- Darker at the far end, bright at the leading edge.
        if bar.reverse then painted = gradient(paint, "HORIZONTAL", P.hi, P.lo, P.c)
        else painted = gradient(paint, "HORIZONTAL", P.lo, P.hi, P.c) end
    else
        painted = gradient(paint, "VERTICAL", P.lo, P.hi, P.c)
    end
    paint:SetShown(painted)
    fill.gradient = paint.gradient
    -- Highlight line near the top of the fill
    bar.hiLine:ClearAllPoints()
    if L.flat then
        bar.hiLine:Hide()
    else
        bar.hiLine:SetPoint("TOPLEFT", fill, "TOPLEFT", 0, -(L.hiOffset or 0))
        bar.hiLine:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, -(L.hiOffset or 0))
        bar.hiLine:SetHeight(1)
        if L.warmLine then bar.hiLine:SetVertexColor(1, 0.925, 0.784, L.hiLine)
        else bar.hiLine:SetVertexColor(1, 1, 1, L.hiLine) end
        bar.hiLine:Show()
    end
    -- Lower shade (lame)
    bar.shade:ClearAllPoints()
    if L.shade then
        bar.shade:SetPoint("BOTTOMLEFT", fill, "BOTTOMLEFT")
        bar.shade:SetPoint("BOTTOMRIGHT", fill, "BOTTOMRIGHT")
        bar.shade:SetHeight(math.max(2, math.floor((bar.height or 28) * 0.35)))
        bar.shade:SetVertexColor(0, 0, 0, 1)
        gradient(bar.shade, "VERTICAL", { 0, 0, 0, L.shade }, { 0, 0, 0, 0 }, { 0, 0, 0, L.shade / 2 })
        bar.shade:Show()
    else
        bar.shade:Hide()
    end
    -- Inner top shadow (braise)
    if L.inset then
        bar.inset:SetVertexColor(1, 1, 1, 1)
        gradient(bar.inset, "VERTICAL", { 0, 0, 0, 0 }, { 0, 0, 0, L.inset }, { 0, 0, 0, L.inset / 2 })
        bar.inset:Show()
    else
        bar.inset:Hide()
    end
    -- Spark
    if L.flat or (L.spark or 0) <= 0 or bar.kind == "energy" and skin ~= "lame" then
        bar.spark:Hide()
        bar.sparkCore:Hide()
    else
        local glow = P.glow
        bar.spark:SetWidth(L.spark)
        bar.spark:SetVertexColor(1, 1, 1, 1)
        local clear, lit = { glow[1], glow[2], glow[3], 0 }, { glow[1], glow[2], glow[3], L.sparkA }
        if bar.reverse then gradient(bar.spark, "HORIZONTAL", lit, clear, { glow[1], glow[2], glow[3], L.sparkA / 2 })
        else gradient(bar.spark, "HORIZONTAL", clear, lit, { glow[1], glow[2], glow[3], L.sparkA / 2 }) end
        bar.spark:Show()
        if L.core then
            bar.sparkCore:SetVertexColor(1, 1, 1, 0.9)
            bar.sparkCore:Show()
        else
            bar.sparkCore:Hide()
        end
    end
    -- Healing flash tint. In game the alpha given to SetVertexColor IS the
    -- texture's alpha: passing 1 here turned the hidden flash into a solid
    -- white additive layer over every bar. Colour only; alpha stays ours.
    bar.flash:SetVertexColor(1, 1, 1)
    if not bar.flashAt then bar.flash:SetAlpha(0) end
    -- Low-health glow (braise only): intensity folded into the colour, alpha comes from the game.
    bar.lowGlow:SetVertexColor(0.45, 0.19, 0.14)
    bar.lowGlow:SetAlpha(0)
    if L.low and bar.useLow and LowCurve() then
        bar.lowFrame:Show()
        if bar.lowAnim then Call(bar.lowAnim.Play, bar.lowAnim) end
    else
        bar.lowGlow:SetAlpha(0)
        if bar.lowAnim then Call(bar.lowAnim.Stop, bar.lowAnim) end
        bar.lowFrame:Hide()
    end
    if bar.unit then B.UpdateLow(bar, bar.unit) end
end

-- Dresses every bar (out of combat: called through ns.Apply.skin).
function B.ApplyAll()
    for _, bar in ipairs(bars) do
        local ok, err = pcall(B.ApplySkin, bar)
        if not ok then ns.ReportError(err) end
    end
end

-- Shows or hides a bar with its track (the lower bar, a sibling frame).
function B.SetShown(bar, on)
    on = on and true or false
    bar:SetShown(on)
    bar.ghost:SetShown(on)
end

-- Bar height, for the parts that depend on it (lame shade).
function B.SetHeight(bar, h)
    bar.height = h
    if bar.shade and bar.shade:IsShown() then bar.shade:SetHeight(math.max(2, math.floor(h * 0.35))) end
end

---------------------------------------------------------------------------
-- Values
---------------------------------------------------------------------------
local pending = {}            -- ghost -> due time
local driver = CreateFrame("Frame")
driver:Hide()

local function smoothSet(bar, value)
    if SMOOTH ~= nil and pcall(bar.SetValue, bar, value, SMOOTH) then return true end
    return pcall(bar.SetValue, bar, value)
end

local function flashTick(bar, now)
    if not bar.flashAt then return false end
    local age = now - bar.flashAt
    if age >= 0.35 then
        bar.flashAt = nil
        bar.flash:SetAlpha(0)
        return false
    end
    bar.flash:SetAlpha(0.5 * (1 - age / 0.35))
    return true
end

driver:SetScript("OnUpdate", function()
    local now = GetTime()
    local busy = false
    for ghost, due in pairs(pending) do
        if now >= due then
            pending[ghost] = nil
            smoothSet(ghost, ghost.next)
            ghost.next = nil
        else
            busy = true
        end
    end
    for _, bar in ipairs(bars) do
        if flashTick(bar, now) then busy = true end
    end
    if not busy then driver:Hide() end
end)

-- New value (maybe secret) and maximum (maybe secret). snap: no animation
-- (target change, first fill).
-- Smoothness: SetMinMaxValues re-lays the fill at once, which cut the eased
-- movement short on every health event (the jerky rise). The range
-- is now only set when it changes: a readable maximum when its value
-- differs, a hidden one on a snap or after UNIT_MAXHEALTH (bar.maxDirty).
-- 0.9.10: every change of health is eased by the client, heals over time
-- included (as SmoothAnimatedBars does). Up to 0.9.9 a known heal over time
-- made the bar step exactly while a predicted "leading piece" grew in front
-- of it: when a tick came late, early or smaller than predicted, the piece
-- fell back by a notch before rising again (seen in game while eating).
B.Smooth = smoothSet
function B.SetRange(bar, max, force)
    local plain = ns.Num(max)
    if not force and not bar.maxDirty then
        if plain and bar.maxPlain == plain then return true end
        if not plain and IsSecret(max) and bar.maxSecret then return true end   -- same target, hidden max
    end
    if not pcall(bar.SetMinMaxValues, bar, 0, max) then return false end
    pcall(bar.ghost.SetMinMaxValues, bar.ghost, 0, max)
    bar.maxPlain, bar.maxSecret, bar.maxSet, bar.maxDirty = plain, IsSecret(max), true, nil
    return true
end

function B.SetValue(bar, value, max, snap)
    if not B.SetRange(bar, max, snap) then return false end
    local ghost = bar.ghost
    if snap or not bar.animated then
        pcall(bar.SetValue, bar, value)
        pcall(ghost.SetValue, ghost, value)
        pending[ghost] = nil
        ghost.next = nil
        return true
    end
    smoothSet(bar, value)
    if bar.useGhost then
        -- The same raw value, a little later: the lost slice lingers, then shrinks.
        ghost.next = value
        pending[ghost] = GetTime() + B.GHOST_DELAY
        driver:Show()
    else
        pcall(ghost.SetValue, ghost, value)
    end
    return true
end

function B.Flash(bar)
    if not bar or bar.skin == "aplat" or bar.noFlash then return end   -- no flash on every bandage / food tick
    bar.flashAt = GetTime()
    bar.flash:SetAlpha(0.5)
    driver:Show()
end

-- Braise: glow alpha straight from the game (secret 1 / 0 through the step curve).
function B.UpdateLow(bar, unit)
    bar.unit = unit
    -- Spark: invisible on a full or empty bar (alpha from the game, maybe hidden).
    if bar.sparkBox and bar.kind ~= "energy" then
        local ec = EdgeCurve()
        local a = ec and UnitHealthPercent and Call(UnitHealthPercent, unit, true, ec)
        if not (Present(a) and pcall(bar.sparkBox.SetAlpha, bar.sparkBox, a)) then bar.sparkBox:SetAlpha(1) end
    end
    if not (bar.useLow and bar.skin == "braise") then return end
    local curve = LowCurve()
    if not (curve and UnitHealthPercent) then return end
    local v = Call(UnitHealthPercent, unit, true, curve)
    if Present(v) then pcall(bar.lowGlow.SetAlpha, bar.lowGlow, v) else bar.lowGlow:SetAlpha(0) end
end

-- Hides the low glow (no target).
function B.ClearLow(bar)
    bar.lowGlow:SetAlpha(0)
end
