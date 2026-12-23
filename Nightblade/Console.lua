-- The console: one block at the bottom centre with the player (left),
-- the centre (slot, percents, combo points) and the target (right).
local ADDON, ns = ...
local C = {}
ns.modules.Console = C

local Call, IsSecret, Num, Str, Bool, Present = ns.Call, ns.IsSecret, ns.Num, ns.Str, ns.Bool, ns.Present
local L = ns.L

C.FONT = "Fonts\\ARIALN.TTF"   -- condensed
C.MEDIA = "Interface\\AddOns\\Nightblade\\Media\\"
C.LOCK_GAP = 10                  -- px between the lockpick button and the poison slots
-- "Rocaille" corner ornament: texture files per classification, and the
-- texture contract (64 x 64 logical canvas, bar top-left at (16, 16), bar 28 high).
C.ORNAMENT = {
    files = { elite = "orn-elite", rare = "orn-rare", rareelite = "orn-rareelite" },
    canvas = 64, barX = 16, barY = 16, barH = 28,
    textShift = 7,                 -- percent text moves right while an ornament is shown
    nameShift = 36,                -- logical px: the name starts right of the ornament's upper flourish
}
C.WHITE = "Interface\\Buttons\\WHITE8X8"
C.COLORS = {
    bone   = { 0.922, 0.902, 0.863 },
    mute   = { 0.553, 0.569, 0.608 },
    gold   = { 0.890, 0.741, 0.357 },
    red    = { 0.839, 0.302, 0.259 },
    green  = { 0.435, 0.690, 0.537 },
    steel  = { 0.494, 0.651, 0.839 },
    silver = { 0.788, 0.827, 0.878 },
    brightSilver = { 0.91, 0.937, 0.973 },
    back   = { 0.035, 0.043, 0.059, 0.78 },
    line   = { 0.922, 0.902, 0.863, 0.18 },
}
local COL = C.COLORS
-- Combo point colour code (db.comboColors): 1-3 gold, 4 amber, 5 "go" red,
-- with a short flash when 5 is reached. Exposed for a settings panel.
C.COMBO_COLORS = {
    base = { 0.890, 0.741, 0.357 },   -- gold (COL.gold)
    four = { 0.941, 0.635, 0.235 },   -- amber #f0a23c
    five = { 0.886, 0.322, 0.259 },   -- bright blood red (#c9473d family)
}
C.COMBO_FLASH = 0.35                  -- seconds
local ENERGY = (Enum and Enum.PowerType and type(Enum.PowerType.Energy) == "number") and Enum.PowerType.Energy or 3
local COMBO = (Enum and Enum.PowerType and type(Enum.PowerType.ComboPoints) == "number") and Enum.PowerType.ComboPoints or 4

-- Geometry of a side column: head 16, health db.barHeight (20-40, default 28),
-- resource 16 (energy / the target's own, 1.11.0), cast 12, icons 44, small
-- gaps. Both columns read alike: health, resource, cast, icons. The low row
-- exists while either side uses it (db.playerCast, db.targetPower); with the
-- target's resource turned off its cast bar goes back to the resource row,
-- 16 high, as before 1.11.0.
C.SUB_H, C.PCAST_H, C.ICONS_H = 16, 12, 44
function C.Rows()
    local h = ns.db and tonumber(ns.db.barHeight) or 28
    if h < 20 then h = 20 elseif h > 40 then h = 40 end
    local r = { head = 0, hp = -22, hpH = h }
    r.sub = r.hp - h - 6
    local own = ns.db and ns.db.playerCast ~= false
    local power = ns.db and ns.db.targetPower ~= false
    if own or power then
        local low = r.sub - C.SUB_H - 4
        if own then r.pcast = low end
        if power then r.fcast, r.fcastH = low, C.PCAST_H end
        r.icons = low - C.PCAST_H - 6
    else
        r.icons = r.sub - C.SUB_H - 6
    end
    if not r.fcast then r.fcast, r.fcastH = r.sub, C.SUB_H end
    r.height = -r.icons + C.ICONS_H
    return r
end
C.ROW = C.Rows()
C.HEIGHT = C.ROW.height

---------------------------------------------------------------------------
-- Small builders
---------------------------------------------------------------------------
function C.Fill(parent, layer, color, sub)
    local t = parent:CreateTexture(nil, layer, nil, sub)
    t:SetColorTexture(color[1], color[2], color[3], color[4] or 1)
    return t
end

-- 1 px hairline border made of four textures (no backdrop template needed).
function C.Border(frame, color)
    color = color or COL.line
    local b = {}
    for i = 1, 4 do b[i] = C.Fill(frame, "OVERLAY", color, 7) end
    b[1]:SetPoint("TOPLEFT") b[1]:SetPoint("TOPRIGHT")
    b[2]:SetPoint("BOTTOMLEFT") b[2]:SetPoint("BOTTOMRIGHT")
    b[3]:SetPoint("TOPLEFT") b[3]:SetPoint("BOTTOMLEFT")
    b[4]:SetPoint("TOPRIGHT") b[4]:SetPoint("BOTTOMRIGHT")
    -- One unit thick, but never less than one screen pixel: with a UI scale
    -- under 1 a 1-unit line falling between two pixels was rounded to none
    -- (seen in game: a check box missing its bottom edge, 1.0.0).
    local PU = PixelUtil
    for i = 1, 4 do
        local set = i <= 2 and "SetHeight" or "SetWidth"
        if not (PU and PU[set] and pcall(PU[set], b[i], 1, 1)) then b[i][set](b[i], 1) end
    end
    frame.border = b
    return b
end
function C.BorderColor(frame, r, g, b, a)
    if not frame.border then return end
    for i = 1, 4 do frame.border[i]:SetColorTexture(r, g, b, a or 1) end
end

function C.Font(parent, size, color, justify, flags)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    if not pcall(fs.SetFont, fs, C.FONT, size, flags or "") then fs:SetFontObject("GameFontNormal") end
    fs:SetShadowOffset(1, -1)
    fs:SetShadowColor(0, 0, 0, 1)
    color = color or COL.bone
    fs:SetTextColor(color[1], color[2], color[3], 1)
    fs:SetJustifyH(justify or "LEFT")
    if fs.SetWordWrap then fs:SetWordWrap(false) end
    return fs
end

function C.Bar(parent, color, reverse, name)
    local bar = CreateFrame("StatusBar", name, parent)
    bar:EnableMouse(false)
    bar.bg = C.Fill(bar, "BACKGROUND", COL.back)
    bar.bg:SetAllPoints()
    bar:SetStatusBarTexture(C.WHITE)
    bar:SetStatusBarColor(color[1], color[2], color[3], color[4] or 1)
    if reverse then bar:SetReverseFill(true) end
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)
    C.Border(bar)
    return bar
end

-- Square icon with backing, border and an optional Cooldown frame.
function C.Icon(parent, size, withCooldown)
    local f = CreateFrame("Frame", nil, parent)
    f:EnableMouse(false)
    f:SetSize(size, size)
    f.bg = C.Fill(f, "BACKGROUND", COL.back)
    f.bg:SetAllPoints()
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetPoint("TOPLEFT", 1, -1)
    f.icon:SetPoint("BOTTOMRIGHT", -1, 1)
    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    if withCooldown then
        local ok, cd = pcall(CreateFrame, "Cooldown", nil, f, "CooldownFrameTemplate")
        if ok and cd then
            cd:SetAllPoints(f.icon)
            Call(cd.SetDrawEdge, cd, false)
            Call(cd.SetHideCountdownNumbers, cd, true)
            Call(cd.SetSwipeColor, cd, 0.016, 0.02, 0.027, 0.8)
            f.cd = cd
        end
    end
    C.Border(f)
    -- Every icon is dressed by Skin.lua (top highlight, border, backing).
    C.allIcons = C.allIcons or {}
    C.allIcons[#C.allIcons + 1] = f
    return f
end

---------------------------------------------------------------------------
-- Build
---------------------------------------------------------------------------
local root, me, core, foe

local function buildSide(parent, mirrored)
    local s = CreateFrame("Frame", nil, parent)
    s:EnableMouse(false)
    s:SetHeight(C.HEIGHT)
    s.head = CreateFrame("Frame", nil, s)
    s.head:SetPoint("TOPLEFT", 0, C.ROW.head)
    s.head:SetPoint("TOPRIGHT", 0, C.ROW.head)
    s.head:SetHeight(16)
    s.icons = CreateFrame("Frame", nil, s)
    s.icons:EnableMouse(false)
    s.icons:SetHeight(C.ICONS_H)
    return s
end

-- Saved offset of a movable component (edit mode): db.offsets[key] = { x, y }.
function C.Offset(key)
    local o = ns.db and type(ns.db.offsets) == "table" and ns.db.offsets[key]
    if type(o) ~= "table" then return 0, 0 end
    return tonumber(o[1] or o.x) or 0, tonumber(o[2] or o.y) or 0
end

local function placeRow(widget, side, row, height, key)
    local ox, oy = 0, 0
    if key then ox, oy = C.Offset(key) end
    widget:ClearAllPoints()
    widget:SetPoint("TOPLEFT", side, "TOPLEFT", ox, row + oy)
    widget:SetPoint("TOPRIGHT", side, "TOPRIGHT", ox, row + oy)
    widget:SetHeight(height)
end

local function buildPlayer()
    me = buildSide(root)
    me.name = C.Font(me.head, 14, COL.bone, "RIGHT")
    me.name:SetPoint("RIGHT", me.head, "RIGHT", 0, 0)
    me.state = C.Font(me.head, 12, COL.mute, "LEFT")
    me.state:SetPoint("LEFT", me.head, "LEFT", 0, 0)
    -- Both bars drain outward: what remains touches the centre (right edge).
    local B = ns.modules.Bars
    me.hp = B.Make(me, "meHp", true, "NightbladePlayerHealthBar", { ghost = true, low = true })
    me.hp.animated = true
    C.HealthTexts(me.hp, "RIGHT", "LEFT")
    me.energy = B.Make(me, "energy", true)
    me.energy.val = C.Font(me.energy.text, 12, { 1, 0.957, 0.839 }, "RIGHT", "OUTLINE")
    me.energy.val:SetPoint("RIGHT", me.energy, "RIGHT", -8, 0)
    -- The player's own cast bar; PlayerCast.lua fills it.
    me.castRow = CreateFrame("Frame", nil, me)
    me.castRow:EnableMouse(false)
    C.me = me
end

local function emblem(parent)
    local e = CreateFrame("Frame", nil, parent)
    e:SetSize(12, 12)
    e.a = C.Fill(e, "OVERLAY", COL.gold)
    e.b = C.Fill(e, "OVERLAY", COL.gold)
    return e
end

local function setEmblem(e, kind, color)
    -- kind: "chevron" (elite) or "diamond" (rare)
    e.a:ClearAllPoints() e.b:ClearAllPoints()
    e.a:SetColorTexture(color[1], color[2], color[3], 1)
    e.b:SetColorTexture(color[1], color[2], color[3], 1)
    if kind == "chevron" then
        e.a:SetSize(2, 8) e.a:SetPoint("CENTER", e, "CENTER", -2.5, 0)
        e.b:SetSize(2, 8) e.b:SetPoint("CENTER", e, "CENTER", 2.5, 0)
        Call(e.a.SetRotation, e.a, -0.7854)
        Call(e.b.SetRotation, e.b, 0.7854)
        e.b:Show()
    else
        e.a:SetSize(7, 7) e.a:SetPoint("CENTER")
        Call(e.a.SetRotation, e.a, 0.7854)
        e.b:Hide()
    end
end

-- Texts inside a health bar: percent (large) at the centre-side end, health
-- points (small, muted) at the outer end. Thin outline + shadow, on the bar's
-- text layer above fill, trail and spark; no fixed width (no truncation).
function C.HealthTexts(bar, pctSide, ptsSide)
    bar.pct = C.Font(bar.text, 16, { 1, 1, 1 }, pctSide, "OUTLINE")
    bar.pct:SetPoint(pctSide, bar, pctSide, pctSide == "RIGHT" and -8 or 8, 0)
    bar.pts = C.Font(bar.text, 12, { 0.922, 0.902, 0.863 }, ptsSide, "OUTLINE")
    -- Readable over the bright leading edge at full health through the font
    -- itself only (outline + a firmer shadow), never a box; set a little inward.
    bar.pts:SetAlpha(0.86)
    bar.pts:SetShadowColor(0, 0, 0, 1)
    bar.pts:SetShadowOffset(1, -1)
    bar.pts:SetPoint(ptsSide, bar, ptsSide, ptsSide == "RIGHT" and -10 or 10, 0)
end

local function buildTarget()
    foe = buildSide(root)
    foe.emblem = emblem(foe.head)
    foe.emblem:SetPoint("LEFT", foe.head, "LEFT", 0, 0)
    foe.name = C.Font(foe.head, 14, COL.bone, "LEFT")
    foe.level = C.Font(foe.head, 13, COL.mute, "LEFT")
    foe.level:SetPoint("LEFT", foe.name, "RIGHT", 6, 0)
    foe.rank = C.Font(foe.head, 11, COL.gold, "LEFT")
    foe.rank:SetPoint("LEFT", foe.level, "RIGHT", 9, 0)
    local B = ns.modules.Bars
    foe.hp = B.Make(foe, "foeHp", false, "NightbladeTargetHealthBar", { ghost = true, low = true })
    foe.hp.animated = true
    C.HealthTexts(foe.hp, "LEFT", "RIGHT")
    -- "Rocaille" corner ornament for elite / rare targets: wraps the left end
    -- of the health bar, above the bar but below its text layer.
    foe.ornFrame = CreateFrame("Frame", nil, foe.hp)
    foe.ornFrame:SetAllPoints()
    foe.ornFrame:SetFrameLevel((Num(Call(foe.hp.text.GetFrameLevel, foe.hp.text)) or 5) - 1)
    foe.ornament = foe.ornFrame:CreateTexture(nil, "ARTWORK")
    foe.ornament:Hide()
    -- Where DoesItDie puts its kill icons: it centres them on the "portrait"
    -- it is given, at a fixed size from its own settings. Without this slot
    -- they land on top of the health bar.
    foe.killSlot = CreateFrame("Frame", nil, foe)
    foe.killSlot:EnableMouse(false)
    foe.killSlot:SetSize(24, 24)
    -- The target's resource (mana, rage, energy, focus), level with our energy.
    foe.power = B.Make(foe, "mana", false)
    foe.power.animated = true
    foe.power.val = C.Font(foe.power.text, 12, { 1, 0.957, 0.839 }, "LEFT", "OUTLINE")
    foe.power.val:SetPoint("LEFT", foe.power, "LEFT", 8, 0)
    B.SetShown(foe.power, false)
    -- The cast bar row; CastBar.lua fills it.
    foe.castRow = CreateFrame("Frame", nil, foe)
    C.foe = foe
end

local function buildCentre()
    core = CreateFrame("Frame", nil, root)
    core:EnableMouse(false)
    core:SetHeight(C.HEIGHT)
    -- The "to press" slot; Reminders.lua fills it.
    core.slot = CreateFrame("Frame", nil, core)
    core.slot:SetSize(68, 68)
    core.slot:SetPoint("TOP", core, "TOP", 0, 0)
    core.slot.bg = C.Fill(core.slot, "BACKGROUND", COL.back)
    core.slot.bg:SetAllPoints()
    C.Border(core.slot)
    core.pops = CreateFrame("Frame", nil, core)
    core.pops:SetSize(200, 32)
    -- Interrupt bubble above the slot; Reminders.lua fills it.
    core.intr = CreateFrame("Frame", nil, core)
    core.intr:SetSize(68, 62)
    core.divider = C.Fill(core, "ARTWORK", COL.line)
    core.divider:SetSize(1, 38)
    core.divider:SetPoint("TOP", core, "TOP", 0, -23)
    -- Combo points: one StatusBar per pip with range (i-1, i), fed the raw
    -- (maybe secret) count, so no comparison is ever made in Lua.
    core.pips = {}
    for i = 1, 5 do
        local p = CreateFrame("StatusBar", nil, core)
        p:EnableMouse(false)
        p.bg = C.Fill(p, "BACKGROUND", COL.back)
        p.bg:SetAllPoints()
        p:SetStatusBarTexture(C.WHITE)
        p:SetStatusBarColor(COL.gold[1], COL.gold[2], COL.gold[3], 1)
        p:SetMinMaxValues(i - 1, i)
        p:SetValue(0)
        p:SetAlpha(0)                 -- shown by C.UpdatePipAlpha
        core.pips[i] = p
    end
    -- "Ding" at 5 points: a bright flash over the pip row and a faint glow
    -- around it, alpha only.
    core.ding = CreateFrame("Frame", nil, core)
    core.ding:EnableMouse(false)
    core.ding:SetFrameLevel(core.pips[5]:GetFrameLevel() + 2)
    core.ding.flash = core.ding:CreateTexture(nil, "OVERLAY")
    core.ding.flash:SetTexture(C.WHITE)
    Call(core.ding.flash.SetBlendMode, core.ding.flash, "ADD")
    core.ding.flash:SetVertexColor(1, 0.92, 0.8)
    core.ding.glow = core.ding:CreateTexture(nil, "BACKGROUND")
    core.ding.glow:SetTexture(C.WHITE)
    Call(core.ding.glow.SetBlendMode, core.ding.glow, "ADD")
    core.ding.glow:SetVertexColor(1, 0.45, 0.35)
    core.ding:SetAlpha(0)
    core.ding:Hide()
    core.ding:SetScript("OnUpdate", function(self)
        local age = GetTime() - (self.startAt or 0)
        if age >= C.COMBO_FLASH then self:SetAlpha(0) self:Hide() return end
        self:SetAlpha(1 - age / C.COMBO_FLASH)
    end)
    C.core = core
end

---------------------------------------------------------------------------
-- Layout (out of combat only: aura containers inside may be protected)
---------------------------------------------------------------------------
-- The "to press" slot is as tall as the health bars and sits on their row,
-- so it never rises above or drops below them (68 px looked huge in game).
function C.SlotSize()
    local h = (C.ROW and C.ROW.hpH) or 28
    if h < 32 then h = 32 end
    return h
end

-- Combo pips: fixed 12 x 9 pills (textured, so never stretched), 4 px apart.
C.PIP_W, C.PIP_H, C.PIP_GAP = 12, 9, 4
function C.CentreWidth()
    -- The numbers sit inside the bars; the centre holds the slot (bar height)
    -- and the five pips (5 x 12 + 4 x 4 = 76) plus small margins, in both modes.
    return 84
end

function C.Layout()
    if not root then return end
    local db = ns.db
    local W, CW = db.width, C.CentreWidth()
    local narrow = db.advice == "aucun"
    local R = C.Rows()
    C.ROW, C.HEIGHT = R, R.height
    root:SetScale(db.scale)
    root:SetSize(W * 2 + CW, C.HEIGHT)
    me:SetWidth(W)
    foe:SetWidth(W)
    core:SetWidth(CW)
    for _, side in ipairs({ me, foe }) do side:SetHeight(C.HEIGHT) end
    core:SetHeight(C.HEIGHT)
    placeRow(me.hp, me, R.hp, R.hpH)
    placeRow(foe.hp, foe, R.hp, R.hpH)
    ns.modules.Bars.SetHeight(me.hp, R.hpH)
    ns.modules.Bars.SetHeight(foe.hp, R.hpH)
    placeRow(me.energy, me, R.sub, C.SUB_H)
    placeRow(foe.power, foe, R.sub, C.SUB_H)
    if R.pcast then me.castRow:Show() else me.castRow:Hide() end
    C.Place()
    C.PlaceOrnament()
    local slotSize = C.SlotSize()
    core.slot:SetSize(slotSize, slotSize)
    core.slot:ClearAllPoints()
    core.slot:SetPoint("TOP", core, "TOP", 0, R.hp - (R.hpH - slotSize) / 2)
    core.slot:SetShown(not narrow)
    core.pops:SetShown(not narrow)
    core.divider:SetShown(narrow)

    -- Low pills across the centre column, under the slot (mockup: 9 px high, 4 px gaps).
    -- Pills on the energy row's line, just under the slot.
    local pw, h, gap = C.PIP_W, C.PIP_H, C.PIP_GAP
    local side = (CW - (5 * pw + 4 * gap)) / 2
    local top = narrow and (R.hp - (R.hpH - h) / 2) or (R.sub - 3)
    for i, p in ipairs(core.pips) do
        p:ClearAllPoints()
        p:SetPoint("TOPLEFT", core, "TOPLEFT", side + (i - 1) * (pw + gap), top)
        p:SetSize(pw, h)
    end
    core.ding.flash:ClearAllPoints()
    core.ding.flash:SetPoint("TOPLEFT", core.pips[1], "TOPLEFT")
    core.ding.flash:SetPoint("BOTTOMRIGHT", core.pips[5], "BOTTOMRIGHT")
    core.ding.flash:SetAlpha(0.7)
    core.ding.glow:ClearAllPoints()
    core.ding.glow:SetPoint("TOPLEFT", core.pips[1], "TOPLEFT", -3, 3)
    core.ding.glow:SetPoint("BOTTOMRIGHT", core.pips[5], "BOTTOMRIGHT", 3, -3)
    core.ding.glow:SetAlpha(0.25)
    ns.modules.Bars.ApplyAll()
    if ns.modules.Skin then ns.modules.Skin.ApplyAll() end
    C.UpdateTargetPower(true)
    ns.Send("LAYOUT")
end

-- Positions of the movable components: default anchor + saved offset.
-- Children are anchored to their parent, so moving a parent carries them;
-- a child's own offset is added on top. Out of combat only (the icon rows
-- hold the native aura containers): called by Layout and by the edit mode.
C.COMPONENTS = { "block", "player", "target", "centre", "pops", "intr", "meIcons", "foeIcons", "foeCast", "meCast", "killSlot",
                  "poisons", "lockpick", "rotlab", "gpbar", "markGauge" }
-- Components placed by other modules (Pad.lua): fn(frames) positions its
-- frame and adds it to the table when shown. C.UNSCALED: not under the
-- block's scale (edit-mode drags are not divided by it).
C.placers = {}
C.UNSCALED = { gpbar = true }
function C.Place()
    if not root then return end
    local db = ns.db
    local R = C.ROW
    local x, y = C.Offset("block")
    root:ClearAllPoints()
    root:SetPoint("BOTTOM", UIParent, "BOTTOM", db.x + x, db.y + y)
    x, y = C.Offset("player")
    me:ClearAllPoints()
    me:SetPoint("TOPLEFT", root, "TOPLEFT", x, y)
    x, y = C.Offset("target")
    foe:ClearAllPoints()
    foe:SetPoint("TOPRIGHT", root, "TOPRIGHT", x, y)
    x, y = C.Offset("centre")
    core:ClearAllPoints()
    core:SetPoint("TOP", root, "TOP", x, y)
    C.PlacePops(false)            -- as before 1.4.2: a layout puts them back at their own place
    x, y = C.Offset("intr")
    core.intr:ClearAllPoints()
    core.intr:SetPoint("BOTTOM", core, "TOP", x, 6 + y)
    placeRow(foe.castRow, foe, R.fcast, R.fcastH, "foeCast")
    if R.pcast then placeRow(me.castRow, me, R.pcast, C.PCAST_H, "meCast") end
    placeRow(me.icons, me, R.icons, C.ICONS_H, "meIcons")
    placeRow(foe.icons, foe, R.icons, C.ICONS_H, "foeIcons")
    x, y = C.Offset("killSlot")
    foe.killSlot:ClearAllPoints()
    foe.killSlot:SetPoint("LEFT", foe.hp, "RIGHT", 16 + x, y)
    -- Utilities, outside the player column (secure buttons: parented to
    -- UIParent, anchored here, out of combat only).
    if C.poisonBox then
        x, y = C.Offset("poisons")
        C.poisonBox:ClearAllPoints()
        C.poisonBox:SetPoint("TOPRIGHT", me, "TOPLEFT", -12 + x, -28 + y)
    end
    if C.lockpickButton then
        x, y = C.Offset("lockpick")
        C.lockpickButton:ClearAllPoints()
        C.lockpickButton:SetPoint("TOPRIGHT", me, "TOPLEFT", -12 - 32 - C.LOCK_GAP + x, -28 + y)
    end
    if C.rotLabel then
        x, y = C.Offset("rotlab")
        C.rotLabel:ClearAllPoints()
        C.rotLabel:SetPoint("TOP", core, "BOTTOM", x, -2 + y)
    end
    -- Which frame each component moves (edit-mode handles cover these).
    C.componentFrames = { block = root, player = me, target = foe, centre = core, pops = core.pops, intr = core.intr,
        meIcons = me.icons, foeIcons = foe.icons, foeCast = foe.castRow, meCast = me.castRow, killSlot = foe.killSlot,
        poisons = C.poisonBox, lockpick = C.lockpickButton, rotlab = C.rotLabel }
    for i = 1, #C.placers do
        local ok, err = pcall(C.placers[i], C.componentFrames)
        if not ok then ns.ReportError(err) end
    end
end

-- "READY" pops: their place, or beside the interrupt bubble while it is shown
-- (plain frames: allowed in combat). 1.4.2: `left` while the Death Mark
-- gauge is shown above the target (MarkGauge.lua): over the player's column
-- then, and on the bubble's left. nil keeps what was last said (Reminders
-- says `aside`, the gauge says `left`).
function C.PlacePops(aside, left)
    if not core then return end
    if aside ~= nil then C.popsAside = aside and true or false end
    if left ~= nil then C.popsLeft = left and true or false end
    local x, y = C.Offset("pops")
    core.pops:ClearAllPoints()
    if C.popsAside then
        if C.popsLeft then core.pops:SetPoint("BOTTOMRIGHT", core.intr, "BOTTOMLEFT", -14, 0)
        else core.pops:SetPoint("BOTTOMLEFT", core.intr, "BOTTOMRIGHT", 14, 0) end
    elseif C.popsLeft then
        core.pops:SetPoint("BOTTOMRIGHT", core, "TOPLEFT", x - 8, 38 + y)
    else
        core.pops:SetPoint("BOTTOM", core, "TOP", x, 38 + y)
    end
end

---------------------------------------------------------------------------
-- Updates
---------------------------------------------------------------------------
local percentCurve
local function PercentCurve()
    if percentCurve ~= nil then return percentCurve end
    percentCurve = false
    if CurveConstants and CurveConstants.ScaleTo100 ~= nil then
        percentCurve = CurveConstants.ScaleTo100
    elseif C_CurveUtil and C_CurveUtil.CreateCurve then
        local c = Call(C_CurveUtil.CreateCurve)
        if c and not IsSecret(c) and c.AddPoint then
            if c.SetType and Enum and Enum.LuaCurveType and Enum.LuaCurveType.Linear then
                Call(c.SetType, c, Enum.LuaCurveType.Linear)
            end
            if pcall(c.AddPoint, c, 0, 0) and pcall(c.AddPoint, c, 1, 100) then percentCurve = c end
        end
    end
    return percentCurve
end

local function setPercent(fs, unit)
    local curve = PercentCurve()
    if UnitHealthPercent and curve then
        local v = Call(UnitHealthPercent, unit, true, curve)
        if Present(v) and pcall(fs.SetFormattedText, fs, "%.0f%%", v) then return end
    end
    -- Readable fallback (out of combat, or no curve support).
    local hp, max = Num(Call(UnitHealth, unit)), Num(Call(UnitHealthMax, unit))
    if hp and max and max > 0 then
        fs:SetFormattedText("%d%%", math.floor(hp / max * 100 + 0.5))
    else
        fs:SetText("")
    end
end

-- Raw values (maybe secret) go straight to the widgets. Health points are
-- printed whole: the client's number abbreviation (AbbreviatedNumberFormatter
-- :FormatNumber) refuses secret arguments from addons (AllowedWhenUntainted).
local function healthText(bar, unit, hp)
    setPercent(bar.pct, unit)
    if not (Present(hp) and pcall(bar.pts.SetFormattedText, bar.pts, "%.0f", hp)) then bar.pts:SetText("") end
end

local function updateHealth(bar, unit, snap)
    local hp = Call(UnitHealth, unit)
    ns.modules.Bars.SetValue(bar, hp, Call(UnitHealthMax, unit), snap)
    healthText(bar, unit, hp)
    ns.modules.Bars.UpdateLow(bar, unit)
end

function C.UpdatePlayerHealth()
    if not me then return end
    updateHealth(me.hp, "player")
end

function C.UpdateEnergy()
    if not me then return end
    local v = Call(UnitPower, "player", ENERGY)
    ns.modules.Bars.SetValue(me.energy, v, Call(UnitPowerMax, "player", ENERGY), true)
    if not (Present(v) and pcall(me.energy.val.SetFormattedText, me.energy.val, "%.0f", v)) then
        me.energy.val:SetText("")
    end
end

function C.UpdateCombo()
    if not core then return end
    -- This client keeps combo points on the target. Measured (RogueProbe):
    -- GetComboPoints and UnitPower(combo) are both readable in combat and agree
    -- while a target exists, but with no target (after a kill) UnitPower still
    -- says 5 while GetComboPoints says 0. GetComboPoints therefore decides,
    -- 0 included; UnitPower only fills in when GetComboPoints gives nothing.
    local v = Call(GetComboPoints, "player", "target")
    if not IsSecret(v) and v == nil then
        local p = Call(UnitPower, "player", COMBO)
        if Present(p) then v = p end
    end
    if not Present(v) then v = 0 end
    for i = 1, 5 do pcall(core.pips[i].SetValue, core.pips[i], v) end
    C.ComboColors(v)
    C.UpdatePipAlpha(v)
end

-- Pips: hidden out of combat with no point (fade 0.3 s), discreet empty
-- tracks in combat, fully shown from one point; always shown in the preview
-- and in edit mode. Plain frames: alpha is allowed in combat.
C.PIP_FADE, C.PIP_IDLE_ALPHA = 0.3, 0.55
function C.PipTarget(v)
    if C.testUntil or (ns.modules.Edit and ns.modules.Edit.active) then return 1 end
    if IsSecret(v) then return 1 end
    if type(v) == "number" and v >= 1 then return 1 end
    if ns.InCombat() or Bool(Call(UnitAffectingCombat, "player")) == true then return C.PIP_IDLE_ALPHA end
    return 0
end
function C.UpdatePipAlpha(v)
    if not core then return end
    local target = C.PipTarget(v)
    core.pipTarget = target
    if not core.pipFader then
        core.pipFader = CreateFrame("Frame", nil, core)
        core.pipFader:SetScript("OnUpdate", function(self, elapsed)
            local a, t = core.pipAlpha or 0, core.pipTarget or 0
            local step = (elapsed or 0.05) / C.PIP_FADE
            if a < t then a = math.min(t, a + step) elseif a > t then a = math.max(t, a - step) end
            core.pipAlpha = a
            for i = 1, 5 do core.pips[i]:SetAlpha(a) end
            if a == t then self:Hide() end
        end)
    end
    if core.pipAlpha ~= target then core.pipFader:Show() end
end

-- Colour code and the flash on reaching 5. Only for a readable count (the
-- measured case); a hidden count leaves the colours as they are.
local lastCombo
function C.ComboColors(v)
    if IsSecret(v) or type(v) ~= "number" then return end
    local on = ns.db.comboColors ~= false
    local c = C.COMBO_COLORS.base
    if on and v >= 5 then c = C.COMBO_COLORS.five elseif on and v >= 4 then c = C.COMBO_COLORS.four end
    if core.comboColor ~= c then
        core.comboColor = c
        for i = 1, 5 do core.pips[i]:SetStatusBarColor(c[1], c[2], c[3], 1) end
    end
    if on and v >= 5 and not (lastCombo and lastCombo >= 5) then
        core.ding.startAt = GetTime()
        core.ding.count = (core.ding.count or 0) + 1
        core.ding:SetAlpha(1)
        core.ding:Show()
    end
    lastCombo = v
end

function C.UpdateState()
    if not me then return end
    local inCombat = ns.InCombat() or Bool(Call(UnitAffectingCombat, "player")) == true
    if inCombat then
        me.state:SetText(L["IN COMBAT"])
        me.state:SetTextColor(COL.bone[1], COL.bone[2], COL.bone[3], 1)
    elseif Bool(Call(IsStealthed)) == true then
        me.state:SetText(L["STEALTH"])
        me.state:SetTextColor(COL.steel[1], COL.steel[2], COL.steel[3], 1)
    else
        me.state:SetText(L["OUT OF COMBAT"])
        me.state:SetTextColor(COL.mute[1], COL.mute[2], COL.mute[3], 1)
    end
end

function C.UpdatePlayerName()
    if not me then return end
    local n = Call(UnitName, "player")
    if not (Present(n) and pcall(me.name.SetText, me.name, n)) then me.name:SetText("") end
end

-- Target present? A hidden answer counts as yes (the side then shows what the game gives).
function ns.HasTarget()
    local e = Call(UnitExists, "target")
    if IsSecret(e) then return true end
    return e and true or false
end

-- An enemy we can fight. Unknown counts as no.
function ns.HostileTarget()
    if Bool(Call(UnitExists, "target")) ~= true then return false end
    if Bool(Call(UnitCanAttack, "player", "target")) ~= true then return false end
    return Bool(Call(UnitIsDeadOrGhost, "target")) ~= true
end

-- label: English key, shown through L.
local RANKS = {
    elite     = { label = "ELITE", color = "gold", mark = "chevron", ornament = "elite" },
    worldboss = { label = "ELITE", color = "gold", mark = "chevron", ornament = "elite" },
    rareelite = { label = "RARE ELITE", color = "brightSilver", mark = "chevron", ornament = "rareelite" },
    rare      = { label = "RARE", color = "silver", mark = "diamond", ornament = "rare" },
}

-- Ornament size and place for the current bar height (scale = H / 28).
function C.PlaceOrnament()
    if not foe then return end
    local o = C.ORNAMENT
    local k = (C.ROW and C.ROW.hpH or 28) / o.barH
    foe.ornament:SetSize(o.canvas * k, o.canvas * k)
    foe.ornament:ClearAllPoints()
    foe.ornament:SetPoint("TOPLEFT", foe.hp, "TOPLEFT", -o.barX * k, o.barY * k)
    -- The flourish rises into the name row: keep the name clear of it.
    if foe.ornament:IsShown() then
        foe.name:ClearAllPoints()
        foe.name:SetPoint("LEFT", foe.head, "LEFT", math.floor(o.nameShift * k + 0.5), 0)
    end
end

-- Returns true when the ornament is shown.
local function applyOrnament(kind)
    local file = kind and ns.db.ornament ~= false and C.ORNAMENT.files[kind]
    local pct = foe.hp.pct
    pct:ClearAllPoints()
    if not file then
        foe.ornament:Hide()
        pct:SetPoint("LEFT", foe.hp, "LEFT", 8, 0)
        return false
    end
    foe.ornament:SetTexture(C.MEDIA .. file)
    foe.ornament:Show()
    pct:SetPoint("LEFT", foe.hp, "LEFT", 8 + C.ORNAMENT.textShift, 0)
    return true
end

-- Long names are cut (ellipsis) so the level and the ELITE / RARE word always
-- fit in the column, also at width 250 with the ornament's name shift.
C.NAME_ROOM = 104             -- level + gap + "RARE ELITE"
function C.FitName()
    if not foe then return end
    Call(foe.name.SetWidth, foe.name, 0)
    local w = Num(Call(foe.name.GetStringWidth, foe.name))
    if not w then return end
    local start = 0
    if foe.ornament:IsShown() then start = math.floor(C.ORNAMENT.nameShift * (C.ROW and C.ROW.hpH or 28) / C.ORNAMENT.barH + 0.5)
    elseif foe.emblem:IsShown() then start = 17 end
    local max = math.max(40, ns.db.width - start - (foe.rank:GetText() ~= "" and C.NAME_ROOM or 30))
    if w > max then foe.name:SetWidth(max) end
end

local function applyRank(r)
    foe.name:ClearAllPoints()
    if not r then
        applyOrnament(nil)
        foe.emblem:Hide()
        foe.rank:SetText("")
        foe.name:SetPoint("LEFT", foe.head, "LEFT", 0, 0)
        return
    end
    local color = COL[r.color]
    foe.rank:SetText(L[r.label])
    foe.rank:SetTextColor(color[1], color[2], color[3], 1)
    if applyOrnament(r.ornament) then
        -- The ornament replaces the small emblem; the word stays, in the metal's colour.
        foe.emblem:Hide()
        foe.name:SetPoint("LEFT", foe.head, "LEFT", 0, 0)
        C.PlaceOrnament()
    else
        foe.emblem:Show()
        setEmblem(foe.emblem, r.mark, color)
        foe.name:SetPoint("LEFT", foe.emblem, "RIGHT", 5, 0)
    end
end
C.ApplyRank = function(kind) applyRank(kind and RANKS[kind] or nil) end

function C.UpdateClassification()
    if not foe then return end
    local cls = Str(Call(UnitClassification, "target"))   -- hidden: no ornament
    applyRank(cls and RANKS[cls] or nil)
    C.FitName()
end

function C.UpdateTargetHealth(snap)
    if not foe then return end
    updateHealth(foe.hp, "target", snap)
end

-- 1.12.0: the target's health bar is red for what we can attack and green,
-- as our own, for what we cannot (allies, friendly characters). Whether we
-- can attack is readable in combat (ns.HostileTarget relies on it); a hidden
-- answer keeps the red.
function C.UpdateTargetSide()
    if not foe or C.testUntil then return end
    local kind = "foeHp"
    if type(UnitCanAttack) == "function" and ns.HasTarget() and Bool(Call(UnitCanAttack, "player", "target")) == false then kind = "friendHp" end
    if foe.hp.kind ~= kind then
        foe.hp.kind = kind
        ns.modules.Bars.ApplySkin(foe.hp)
    end
end

---------------------------------------------------------------------------
-- The target's resource (1.11.0). The game's target frame showed it and we
-- hide that frame. The kind is readable in combat (measured for creatures,
-- RotationAuto.lua); the amount and its maximum are handed to the bar as
-- they come, hidden or not. A readable maximum of 0 (a target with no
-- resource) hides the bar; a hidden maximum cannot say so and the bar then
-- stays, empty. Mana reads as a percent (the game computes it), the others
-- as points. What was read is kept in the journal (diag.targetPower), once
-- per distinct answer.
---------------------------------------------------------------------------
C.POWER_KIND = { [0] = "mana", [1] = "rage", [2] = "focus", [3] = "energy" }
local function typed(v)
    if IsSecret(v) then return "secret" end
    if v == nil then return "nil" end
    return type(v) .. "=" .. tostring(v)
end
local powerSeen = {}
local function journalPower(ptype, v, max, pct, shown)
    local db = NightbladeDB and NightbladeDB.diag
    if not db then return end
    local combat = ns.InCombat() and "combat" or "rest"
    local key = typed(ptype) .. "|" .. (IsSecret(v) and "secret" or type(v)) .. "|" .. typed(max) .. "|"
        .. (IsSecret(pct) and "secret" or type(pct)) .. "|" .. combat .. "|" .. tostring(shown)
    if powerSeen[key] then return end
    powerSeen[key] = true
    db.targetPower = db.targetPower or {}
    if #db.targetPower < 40 then
        db.targetPower[#db.targetPower + 1] = { type = typed(ptype), value = typed(v), max = typed(max), percent = typed(pct),
            state = combat, shown = shown and true or false }
    end
end
-- Events seen for the target's resource, by name (journal: do they come at all).
function C.CountPower(event)
    local db = NightbladeDB and NightbladeDB.diag
    if not db then return end
    db.targetPowerEvents = db.targetPowerEvents or {}
    db.targetPowerEvents[event] = (db.targetPowerEvents[event] or 0) + 1
end

-- snap: no glide (new target, another kind, new maximum). quiet: the 10 Hz
-- refresh, nothing written to the journal.
function C.UpdateTargetPower(snap, quiet)
    if not (foe and foe.power) or C.testUntil then return end
    local B = ns.modules.Bars
    local bar = foe.power
    local on = ns.db.targetPower ~= false and ns.HasTarget()
    local ptype, v, max, pct
    if on then
        ptype = Num((Call(UnitPowerType, "target")))
        if ptype then
            v, max = Call(UnitPower, "target", ptype), Call(UnitPowerMax, "target", ptype)
        else
            -- Kind not readable: the game answers for the unit's own resource.
            v, max = Call(UnitPower, "target"), Call(UnitPowerMax, "target")
        end
        local plainMax = Num(max)
        if not (Present(v) and Present(max)) or (plainMax and plainMax <= 0) then on = false end
        if on and ptype == 0 then
            local curve = PercentCurve()
            if UnitPowerPercent and curve then pct = Call(UnitPowerPercent, "target", ptype, false, curve) end
        end
        if not quiet then journalPower(ptype, v, max, pct, on) end
    end
    if bar.on ~= on then
        bar.on = on
        B.SetShown(bar, on)
        snap = true
    end
    if not on then bar.val:SetText("") return end
    local kind = C.POWER_KIND[ptype] or "power"
    if bar.kind ~= kind then
        bar.kind = kind
        B.ApplySkin(bar)
        snap = true
    end
    B.SetValue(bar, v, max, snap)
    local fs = bar.val
    if ptype == 0 then
        if Present(pct) and pcall(fs.SetFormattedText, fs, "%.0f%%", pct) then return end
        local cur, top = Num(v), Num(max)
        if cur and top and top > 0 then fs:SetFormattedText("%d%%", math.floor(cur / top * 100 + 0.5)) return end
    end
    if not pcall(fs.SetFormattedText, fs, "%.0f", v) then fs:SetText("") end
end

function C.UpdateTarget()
    if not foe then return end
    if C.testUntil then return end
    if not ns.HasTarget() then
        -- Alpha, not Hide: the side may hold protected aura containers.
        foe:SetAlpha(0)
        foe.hp.pct:SetText("") foe.hp.pts:SetText("")
        ns.modules.Bars.ClearLow(foe.hp)
        applyRank(nil)
        C.UpdateTargetPower(true)
        return
    end
    foe:SetAlpha(1)
    C.UpdateTargetSide()
    local n = Call(UnitName, "target")
    if not (Present(n) and pcall(foe.name.SetText, foe.name, n)) then foe.name:SetText("") end
    C.FitName()
    local lvl = Call(UnitLevel, "target")
    local plain = Num(lvl)
    if plain and plain <= 0 then
        foe.level:SetText("??")
    elseif not (Present(lvl) and pcall(foe.level.SetFormattedText, foe.level, "%.0f", lvl)) then
        foe.level:SetText("")
    end
    C.UpdateClassification()
    C.UpdateTargetHealth(true)        -- a new target: no glide from the previous one
    C.UpdateTargetPower(true)
end

function C.RefreshAll()
    C.UpdatePlayerName()
    C.UpdatePlayerHealth()
    C.UpdateEnergy()
    C.UpdateCombo()
    C.UpdateState()
    C.UpdateTarget()
end

---------------------------------------------------------------------------
-- Blizzard frames: reparented to a hidden frame, out of combat only, and
-- only once the console exists. Undoing it needs a /reload.
---------------------------------------------------------------------------
local hider
local hiddenFrames = {}
function C.HideBlizzard()
    if not (ns.built and ns.db.hideBlizzard) then return end
    ns.OutOfCombat("blizzard", function()
        if not (ns.built and ns.db.hideBlizzard) then return end
        if not hider then
            hider = CreateFrame("Frame")
            hider:Hide()
        end
        for _, name in ipairs({ "PlayerFrame", "TargetFrame" }) do
            local f = _G[name]
            if f and not hiddenFrames[name] and pcall(f.SetParent, f, hider) then
                hiddenFrames[name] = true
            end
        end
    end)
end
function C.BlizzardHidden()
    return next(hiddenFrames) ~= nil
end

---------------------------------------------------------------------------
-- Test display (out of combat): shows the target side with sample values.
---------------------------------------------------------------------------
-- rank: nil (normal mob), "elite" or "rare".
function C.SetTest(on, rank, duration)
    if not foe then return end
    if on then
        C.testUntil = GetTime() + (duration or 10)
        foe:SetAlpha(1)
        applyRank(rank and RANKS[rank] or nil)
        foe.name:SetText(L["Test target"])
        C.FitName()
        foe.level:SetText("60")
        ns.modules.Bars.SetValue(foe.hp, 62, 100, true)
        foe.hp.pct:SetText("62%")
        foe.hp.pts:SetText("12400")
        if foe.hp.kind ~= "foeHp" then foe.hp.kind = "foeHp" ns.modules.Bars.ApplySkin(foe.hp) end
        local B, bar = ns.modules.Bars, foe.power
        local shown = ns.db.targetPower ~= false
        bar.on = shown
        B.SetShown(bar, shown)
        if shown then
            if bar.kind ~= "mana" then bar.kind = "mana" B.ApplySkin(bar) end
            B.SetValue(bar, 48, 100, true)
            bar.val:SetText("48%")
        end
        for i = 1, 5 do core.pips[i]:SetValue(3) end
        C.ComboColors(3)
        C.UpdatePipAlpha(3)
    else
        C.testUntil = nil
        C.RefreshAll()
    end
end

---------------------------------------------------------------------------
-- Wiring
---------------------------------------------------------------------------
function C.Build()
    root = CreateFrame("Frame", "NightbladeConsole", UIParent)
    root:EnableMouse(false)
    root:SetFrameStrata("MEDIUM")
    C.root = root
    buildPlayer()
    buildTarget()
    buildCentre()
    applyRank(nil)
    C.Layout()
end

ns.builders = ns.builders or {}
table.insert(ns.builders, 1, C.Build)
function ns.Build()
    for i = 1, #ns.builders do ns.builders[i]() end
end

ns.Listen("BUILT", function()
    C.RefreshAll()
    C.HideBlizzard()
end)

---------------------------------------------------------------------------
-- DoesItDie (UsefulPlatesAndTooltips) draws its "will die from bleeds" marks
-- on health bars it is given through its public Frames API. Its folder sorts
-- after ours, so registration is retried at login. Absent API: nothing happens.
---------------------------------------------------------------------------
local function frameSource(unit)
    if not ns.built or IsSecret(unit) then return end
    if unit == "target" then
        -- Always answered, target or not: answering nothing makes DoesItDie
        -- fall back to the hidden Blizzard frame and it may stay there in combat.
        return foe, foe.hp, foe.killSlot
    elseif unit == "player" then
        return me, me.hp, nil                    -- reverse fill: it reads GetReverseFill
    end
end
local registered = false
function C.RegisterDoesItDie()
    if registered then return true end
    if not ns.isRogue then return false end
    local root = _G.UsefulPlatesAndTooltips_API
    if type(root) ~= "table" then return false end
    local frames = Call(root.Get, "Frames")
    if type(frames) ~= "table" then frames = root.Frames end
    if type(frames) ~= "table" or type(frames.RegisterUnitFrameSource) ~= "function" then return false end
    registered = pcall(frames.RegisterUnitFrameSource, "Nightblade", frameSource) and true or false
    return registered
end
C.FrameSource = frameSource
ns.On("PLAYER_LOGIN", function() C.RegisterDoesItDie() end)
ns.On("ADDON_LOADED", function(_, name)
    if name == "UsefulPlatesAndTooltips" then C.RegisterDoesItDie() end
end)

local function whenBuilt(fn)
    return function(...) if ns.built then fn(...) end end
end
ns.On("UNIT_HEALTH", whenBuilt(function() C.UpdatePlayerHealth() end), "player")
ns.On("UNIT_MAXHEALTH", whenBuilt(function() me.hp.maxDirty = true C.UpdatePlayerHealth() end), "player")
ns.On("UNIT_HEALTH", whenBuilt(function() C.UpdateTargetHealth() end), "target")
ns.On("UNIT_MAXHEALTH", whenBuilt(function() foe.hp.maxDirty = true C.UpdateTargetHealth() end), "target")
ns.On("UNIT_POWER_FREQUENT", whenBuilt(function() C.UpdateEnergy() C.UpdateCombo() end), "player")
ns.On("UNIT_POWER_UPDATE", whenBuilt(function() C.UpdateEnergy() C.UpdateCombo() end), "player")
ns.On("UNIT_MAXPOWER", whenBuilt(function() C.UpdateEnergy() end), "player")
local function onPower(snap)
    return whenBuilt(function(event)
        C.CountPower(event)
        if snap then foe.power.maxDirty = true end
        C.UpdateTargetPower(snap)
    end)
end
ns.On("UNIT_POWER_UPDATE", onPower(false), "target")
ns.On("UNIT_POWER_FREQUENT", onPower(false), "target")
ns.On("UNIT_MAXPOWER", onPower(true), "target")
ns.On("UNIT_DISPLAYPOWER", onPower(true), "target")
-- A duel starting or ending, a mind control: the same target changes side.
ns.On("UNIT_FACTION", whenBuilt(function() C.UpdateTargetSide() end), "target")
ns.On("UNIT_NAME_UPDATE", whenBuilt(function() C.UpdateTarget() end), "target")
ns.On("UNIT_LEVEL", whenBuilt(function() C.UpdateTarget() end), "target")
ns.On("UNIT_CLASSIFICATION_CHANGED", whenBuilt(function() C.UpdateClassification() end), "target")
ns.On("PLAYER_TARGET_CHANGED", whenBuilt(function() C.UpdateTarget() C.UpdateCombo() end))
ns.On("PLAYER_ENTERING_WORLD", whenBuilt(function() C.RefreshAll() end))
ns.On("PLAYER_REGEN_DISABLED", whenBuilt(function() C.UpdateState() end))
ns.On("PLAYER_REGEN_ENABLED", whenBuilt(function() C.UpdateState() C.RefreshAll() end))
ns.On("UPDATE_STEALTH", whenBuilt(function() C.UpdateState() end))
ns.On("UNIT_FLAGS", whenBuilt(function() C.UpdateState() end), "player")
-- Healing flash: UNIT_COMBAT's action ("HEAL") is readable (RogueProbe); the
-- amount is secret and never used.
local function onCombat(bar)
    return whenBuilt(function(_, _, action)
        if Str(action) == "HEAL" then ns.modules.Bars.Flash(bar()) end
    end)
end
ns.On("UNIT_COMBAT", onCombat(function() return me.hp end), "player")
ns.On("UNIT_COMBAT", onCombat(function() return foe.hp end), "target")

ns.OnTick(function()
    if C.testUntil then
        if GetTime() > C.testUntil then C.SetTest(false) end
    else
        C.UpdateCombo()       -- no dependable combo point event on every client
        -- Whether the game sends the target's resource events is not measured
        -- yet (diag.targetPowerEvents): the bar is refreshed here as well.
        if foe and foe.power.on then C.UpdateTargetPower(false, true) end
    end
end)
