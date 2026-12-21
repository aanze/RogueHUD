-- Dressing of everything around the bars, in the chosen skin (db.skin):
-- combo pips, cast bars, centre slot, icons (cooldowns, pops, interrupt
-- bubble), all re-applied by ns.Apply.skin().
--
-- Status bars are never coloured on their own texture beyond
-- SetStatusBarColor: the look comes from overlays laid on the fill texture
-- (a neutral sheen gradient, a 1 px top line, a bright leading edge), so a
-- bar keeps whatever colour its owner gives it (combo colour code, cast
-- states). Alpha-only layers are coloured with 3-argument SetVertexColor so
-- their alpha (visibility) is never overwritten.
local ADDON, ns = ...
local S = {}
ns.modules.Skin = S

local Call = ns.Call
local C = ns.modules.Console
local WHITE = C.WHITE

local function skin() return ns.modules.Bars.Skin() end
S.Skin = skin

local function grad(tex, orient, a, b)
    if type(CreateColor) == "function" and tex.SetGradient
        and pcall(tex.SetGradient, tex, orient, CreateColor(a[1], a[2], a[3], a[4]), CreateColor(b[1], b[2], b[3], b[4])) then
        tex.gradient = orient
        return true
    end
    tex.gradient = nil
    return false
end

-- Overlays on a status bar's fill. edge: "RIGHT" (normal) or "LEFT" (reverse).
function S.Dress(bar, edge)
    edge = edge or (bar.GetReverseFill and bar:GetReverseFill() and "LEFT" or "RIGHT")
    local fill = bar:GetStatusBarTexture()
    if not bar.sheen then
        bar.sheen = bar:CreateTexture(nil, "OVERLAY", nil, 1)
        bar.sheen:SetTexture(WHITE)
        bar.sheen:SetAllPoints(fill)
        bar.topLine = bar:CreateTexture(nil, "OVERLAY", nil, 2)
        bar.topLine:SetTexture(WHITE)
        bar.topLine:SetPoint("TOPLEFT", fill, "TOPLEFT", 0, 0)
        bar.topLine:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, 0)
        bar.topLine:SetHeight(1)
        bar.edgeLine = bar:CreateTexture(nil, "OVERLAY", nil, 3)
        bar.edgeLine:SetTexture(WHITE)
        bar.edgeLine:SetWidth(2)
        bar.edgeLine:SetPoint("TOP" .. edge, fill, "TOP" .. edge, 0, 0)
        bar.edgeLine:SetPoint("BOTTOM" .. edge, fill, "BOTTOM" .. edge, 0, 0)
        bar.inner = bar:CreateTexture(nil, "OVERLAY", nil, 1)
        bar.inner:SetTexture(WHITE)
        bar.inner:SetAllPoints(fill)
        Call(bar.inner.SetBlendMode, bar.inner, "ADD")
        if bar.bg then bar.track = bar.bg end
    end
    local s = skin()
    bar.dressed = s
    bar.sheen:Hide() bar.topLine:Hide() bar.edgeLine:Hide() bar.inner:Hide()
    if s == "aplat" then return end
    if s == "satin" then
        -- light from above: bright top, shaded bottom
        bar.sheen:SetVertexColor(1, 1, 1)
        if grad(bar.sheen, "VERTICAL", { 0, 0, 0, 0.30 }, { 1, 1, 1, 0.22 }) then bar.sheen:Show() end
        bar.topLine:SetVertexColor(1, 1, 1) bar.topLine:SetAlpha(0.35) bar.topLine:Show()
    elseif s == "lame" then
        -- dark far end, brighter towards the leading edge, sharp edge line
        bar.sheen:SetVertexColor(1, 1, 1)
        local dark, light = { 0, 0, 0, 0.35 }, { 1, 1, 1, 0.18 }
        local ok = edge == "LEFT" and grad(bar.sheen, "HORIZONTAL", light, dark) or grad(bar.sheen, "HORIZONTAL", dark, light)
        if ok then bar.sheen:Show() end
        bar.topLine:SetVertexColor(1, 1, 1) bar.topLine:SetAlpha(0.42) bar.topLine:Show()
        bar.edgeLine:SetVertexColor(1, 1, 1) bar.edgeLine:SetAlpha(0.85) bar.edgeLine:Show()
    else -- braise: warm top, deep bottom, soft inner glow
        bar.sheen:SetVertexColor(1, 1, 1)
        if grad(bar.sheen, "VERTICAL", { 0, 0, 0, 0.38 }, { 1, 0.85, 0.6, 0.25 }) then bar.sheen:Show() end
        bar.topLine:SetVertexColor(1, 0.925, 0.784) bar.topLine:SetAlpha(0.35) bar.topLine:Show()
        bar.inner:SetVertexColor(1, 0.77, 0.47) bar.inner:SetAlpha(0.18) bar.inner:Show()
    end
end

-- Track (background) of a status bar or a pip: dark vertical gradient.
function S.Track(tex)
    local s = skin()
    tex:SetTexture(WHITE)
    if s == "aplat" then
        local b = C.COLORS.back
        tex:SetVertexColor(b[1], b[2], b[3]) tex:SetAlpha(b[4])
        tex.gradient = nil
        return
    end
    tex:SetVertexColor(1, 1, 1) tex:SetAlpha(1)
    local top = s == "braise" and { 0.09, 0.067, 0.059, 0.92 } or { 0.027, 0.031, 0.043, 0.92 }
    local bottom = s == "braise" and { 0.031, 0.031, 0.039, 0.92 } or { 0.075, 0.086, 0.114, 0.92 }
    if not grad(tex, "VERTICAL", bottom, top) then
        local b = C.COLORS.back
        tex:SetVertexColor(b[1], b[2], b[3]) tex:SetAlpha(b[4])
    end
end

-- Square icon frame (C.Icon): 1 px top highlight, consistent hairline border,
-- satin / braise backing.
function S.Icon(f)
    if not f.topLine then
        f.topLine = f:CreateTexture(nil, "OVERLAY", nil, 6)
        f.topLine:SetTexture(WHITE)
        f.topLine:SetPoint("TOPLEFT", 1, -1)
        f.topLine:SetPoint("TOPRIGHT", -1, -1)
        f.topLine:SetHeight(1)
    end
    local s = skin()
    f.topLine:SetVertexColor(1, 1, 1)
    f.topLine:SetAlpha(s == "aplat" and 0 or (s == "lame" and 0.28 or 0.14))
    if f.bg then S.Track(f.bg) end
    if not f.keepBorder then
        local l = C.COLORS.line
        if s == "braise" then C.BorderColor(f, 0.94, 0.706, 0.51, 0.22)
        else C.BorderColor(f, l[1], l[2], l[3], l[4]) end
    end
end

-- Centre slot.
function S.Slot(slot)
    S.Track(slot.bg)
    if not slot.topLine then
        slot.topLine = slot:CreateTexture(nil, "BORDER")
        slot.topLine:SetTexture(WHITE)
        slot.topLine:SetPoint("TOPLEFT", 1, -1) slot.topLine:SetPoint("TOPRIGHT", -1, -1)
        slot.topLine:SetHeight(1)
        slot.glow = slot:CreateTexture(nil, "BORDER")
        slot.glow:SetTexture(C.MEDIA .. "glow-soft")
        slot.glow:SetAllPoints()
        Call(slot.glow.SetBlendMode, slot.glow, "ADD")
    end
    local s = skin()
    slot.topLine:SetVertexColor(1, 1, 1) slot.topLine:SetAlpha(s == "aplat" and 0 or 0.16)
    slot.glow:SetVertexColor(1, 0.745, 0.47) slot.glow:SetAlpha(s == "braise" and 0.15 or 0)
    local bone = C.COLORS.bone
    C.BorderColor(slot, bone[1], bone[2], bone[3], s == "lame" and 0.6 or 1)
end

-- Combo pips: textured pills (Media/pip-*.tga, tools/textures/pips.py).
-- The track carries its colours; the fill is luminance only, tinted by the
-- bar's colour (SetStatusBarColor: gold, amber at 4, red at 5). No border,
-- no overlay.
S.PIP_SHAPE = { satin = "pill", lame = "slant", braise = "round", aplat = "pill" }
function S.Pip(p)
    local s = skin()
    local shape = S.PIP_SHAPE[s] or "pill"
    p.bg:SetTexture(C.MEDIA .. "pip-" .. shape .. "-track")
    p.bg:SetVertexColor(1, 1, 1)
    p.bg:SetAlpha(1)
    p.bg.gradient = nil
    p:SetStatusBarTexture(C.MEDIA .. "pip-" .. shape .. (s == "aplat" and "-flat" or "-fill"))
    p.shape = shape
    if p.border then for i = 1, 4 do p.border[i]:Hide() end end
    for _, k in ipairs({ "sheen", "topLine", "edgeLine", "inner" }) do if p[k] then p[k]:Hide() end end
end

-- Everything; called by ns.Apply.skin (and after the build).
function S.ApplyAll()
    local core = C.core
    if not core then return end
    for _, p in ipairs(core.pips) do S.Pip(p) end
    S.Slot(core.slot)
    for _, f in ipairs(C.allIcons or {}) do S.Icon(f) end
    local CB, PC = ns.modules.CastBar, ns.modules.PlayerCast
    if CB and CB.bar then S.Track(CB.bar.bg) S.Dress(CB.bar, "RIGHT") end
    if PC and PC.bar then S.Track(PC.bar.bg) S.Dress(PC.bar, "RIGHT") end
    if ns.modules.HealOverlay then ns.modules.HealOverlay.Skin() end
end

ns.Listen("BUILT", function() S.ApplyAll() end)
