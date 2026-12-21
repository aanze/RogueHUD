-- Gamepad bars in the HUD's style: a display-only mirror of Blizzard's
-- gamepad trigger bar (four sections: no trigger, LT, RT, LT + RT) and of
-- Backhand's paddle panels (four paddles per trigger layer).
--
-- Nothing secure is moved, resized, re-parented or restyled. Input stays
-- with Blizzard's gamepad bindings and Backhand's override bindings. We
-- make the original art transparent (SetAlpha, allowed in combat) and draw
-- our own plain, mouse-disabled slots, reading at display time what each
-- original button holds. Turning a setting off puts every alpha back.
--
-- Facts used (Blizzard_GamepadActionBars, "forever" branch):
--   PageUnit.lua: TopCenteredAnchor / Left / Right / Bottom each hold .Bar;
--     SetActiveActionBar(bar) is the one place the active bar changes;
--     GetActiveBar(); overrideBars (possess, stance, targeting bars) take the
--     place of an anchor's bar and report it with IsBarActivelyOverridingActionBar.
--   ActionBar.lua: bar.actionButtons[1..8] = Left.ActionButton1-4 then
--     Right.ActionButton1-4; buttons 1-4 of a group are left, top, right,
--     bottom (TargetActionBars_StaticOverrideActionBar.lua names them so).
--   ActionButton.lua: button.action is the action slot shown; reserved
--     slots (top bar face buttons: interact, inspect, back, jump) have
--     action 0 and show button.SpecialActionIcon instead.
--   MainActionBarFrame.lua: PressActionButton(index, mouseButton, down) is
--     what the GAMEPADACTIONBUTTON1-8 bindings call (Bindings.xml).
--   Backhand (MIT): secure buttons BackhandButton<panel>_<paddle>, their art
--     on button.visual, attributes "type" / "action" (or spell / item),
--     button.pushed while held, panel frames BackhandPanel<n> with
--     focusBackground and modifierIcon, BackhandSecureDriver's "activePanel".
local ADDON, ns = ...
local P = {}
ns.modules.Pad = P

local Call, IsSecret, Num, Str, Bool, Present = ns.Call, ns.IsSecret, ns.Num, ns.Str, ns.Bool, ns.Present
local RawField = ns.RawField
local L = ns.L
local C = ns.modules.Console
local COL = C.COLORS
local blzActionOf          -- set below (blizzAction), used by the drag-and-drop helpers
local WHITE = C.WHITE

---------------------------------------------------------------------------
-- Geometry (game UI units, from mockups/barres-manette.html, "Two tiers")
---------------------------------------------------------------------------
P.SLOT, P.PITCH, P.GROUP_GAP = 32, 34, 12
P.GROUP_W = 4 * P.PITCH - 2                       -- 134: four slots
P.SEC_W = 2 * P.GROUP_W + P.GROUP_GAP             -- 280: D-pad group + face group
P.SEC_GAP = 32
P.TOTAL_W = 4 * P.SEC_W + 3 * P.SEC_GAP           -- 1216
P.LABEL_H = 24                                    -- label row above the slots
P.PAD_COLS = { 2 * 34, 3 * 34, 134 + 12, 134 + 12 + 34 }   -- P1, P2 under D-pad 3-4; P3, P4 under face 1-2
P.TOP_GAP = 26                                    -- under the block and the rotation name beneath it
P.QUIET_ALPHA = 0.65
P.SHOULDER_ART = { "LeftShoulderBackground", "RightShoulderBackground", "LeftShoulderIcon", "RightShoulderIcon",
    "LeftShoulderHighlight", "RightShoulderHighlight", "PageTracker" }
P.IGNORE_GCD = true                               -- the sweep shows each action's own cooldown
P.POLL = 0.2                                      -- range / action re-read (5 Hz)
-- Row position (1-4 in a group, mockup order: left, up, down, right) ->
-- Blizzard button index in that group (1 left, 2 top, 3 right, 4 bottom).
P.ORDER = { 1, 2, 4, 3 }
P.DPAD = { "l", "u", "r", "d" }                   -- by Blizzard index in the D-pad group
P.FACE = { "x", "y", "b", "a" }                   -- by Blizzard index in the face group
P.LABELS = { "NO TRIGGER", "LT", "RT", "LT + RT" }   -- English keys, shown through L
P.TRIG = { { false, false }, { true, false }, { false, true }, { true, true } }
P.ANCHORS = { "TopCenteredAnchor", "LeftCenteredAnchor", "RightCenteredAnchor", "BottomCenteredAnchor" }
P.STYLES = { filet = true, ecrin = true, galet = true }
P.LABEL_DIM = { filet = 0.75, ecrin = 0.75, galet = 0.6 }

local BACK = { 0.035, 0.043, 0.059, 0.78 }
local STEEL = COL.steel
local BLOOD = { 0.788, 0.278, 0.239 }

---------------------------------------------------------------------------
-- Journal: NightbladeDB.diag.gp (reset at each login with the rest of diag)
---------------------------------------------------------------------------
local CAPS = { refusals = 30, active = 80, pages = 60, panel = 60, slots = 200, drag = 40 }
local function J()
    local D = ns.Diag
    local root = D and D.Root and D.Root()
    if type(root) ~= "table" then return nil end
    local g = root.gp
    if type(g) ~= "table" then
        g = { refusals = {}, active = {}, pages = {}, panel = {}, slots = {} }
        root.gp = g
    end
    g.drag = g.drag or {}
    return g
end
local function journal(list, entry)
    local g = J()
    if not g then return end
    entry.t = ns.Diag.Since()
    entry.combat = ns.Diag.InCombat()
    ns.Diag.Push(g[list], CAPS[list], entry)
end
P.Journal = journal
local Enc = function(v) return ns.Diag and ns.Diag.Enc(v) or "?" end

local function kindOf(v)
    if IsSecret(v) then return "secret" end
    if v == nil then return "nil" end
    return type(v)
end

---------------------------------------------------------------------------
-- Holding the original art at alpha 0, and giving it back
---------------------------------------------------------------------------
local held = {}          -- region -> alpha to give back
local guarded = {}       -- regions whose owner may set their alpha again
local busy = false
local function hold(r)
    if not r or held[r] ~= nil then return end
    local a = Num(Call(r.GetAlpha, r))
    held[r] = a or 1
    busy = true                   -- our own SetAlpha(0) is not the owner's wish
    Call(r.SetAlpha, r, 0)
    busy = false
end
local function release(r)
    local a = r and held[r]
    if a == nil then return end
    held[r] = nil
    Call(r.SetAlpha, r, a)
end
-- For art its owner re-fades on its own (Backhand's focus background):
-- remember the alpha it asked for and keep it at 0 while held.
local function guard(r)
    if not r or guarded[r] or type(hooksecurefunc) ~= "function" then return end
    guarded[r] = true
    pcall(hooksecurefunc, r, "SetAlpha", function(self, a)
        if busy or held[self] == nil then return end
        if not IsSecret(a) and type(a) == "number" then held[self] = a end
        busy = true
        pcall(self.SetAlpha, self, 0)
        busy = false
    end)
end
P.held = held
function P.IsHeld(r) return held[r] ~= nil end

---------------------------------------------------------------------------
-- Finding the originals
---------------------------------------------------------------------------
local function loaded(name)
    if C_AddOns and C_AddOns.IsAddOnLoaded then return Bool(Call(C_AddOns.IsAddOnLoaded, name)) == true end
    if IsAddOnLoaded then return Bool(Call(IsAddOnLoaded, name)) == true end
    return false
end
P.Loaded = loaded
-- Backhand's frames come from the standalone addon or from our embedded copy (Backhand/_Guard.lua).
local function backhandOn() return loaded("Backhand") or (ns.BH ~= nil and ns.BH.Running()) end

local blz = {}           -- main, pageUnit, anchors[1..4]
local bh = {}            -- buttons[p][k], panels[p], driver

local function findBlizzard()
    blz.main = _G.GamepadMainActionBarFrame
    blz.pageUnit = blz.main and RawField(blz.main, "PageUnit")
    blz.anchors = {}
    if not blz.pageUnit then return false end
    for i, key in ipairs(P.ANCHORS) do
        local a = RawField(blz.pageUnit, key)
        if not (a and RawField(a, "Bar")) then return false end
        blz.anchors[i] = a
    end
    return true
end

local function findBackhand()
    bh.buttons, bh.panels = {}, {}
    bh.driver = _G.BackhandSecureDriver
    for p = 1, 4 do
        bh.panels[p] = _G["BackhandPanel" .. p]
        bh.buttons[p] = {}
        for k = 1, 4 do bh.buttons[p][k] = _G["BackhandButton" .. p .. "_" .. k] end
    end
    return bh.buttons[1][1] ~= nil and bh.panels[1] ~= nil
end

-- The bar shown in anchor i: an override bar (stance, possess, targeting)
-- when one actively replaces the anchor's own bar, else the bar itself.
local function barFor(i)
    local a = blz.anchors[i]
    local base = a and RawField(a, "Bar")
    if not base then return nil end
    local list = RawField(blz.pageUnit, "overrideBars")
    if type(list) == "table" and not IsSecret(list) then
        for _, ob in ipairs(list) do
            if Bool(Call(ob.IsBarActivelyOverridingActionBar, ob, base)) == true then return ob end
        end
    end
    return base
end
P.BarFor = barFor

local function buttonOf(bar, idx)
    if not bar then return nil end
    local list = RawField(bar, "actionButtons")
    local b = type(list) == "table" and not IsSecret(list) and list[idx] or nil
    if b then return b end
    local side = RawField(bar, idx <= 4 and "Left" or "Right")
    return side and RawField(side, "ActionButton" .. ((idx - 1) % 4 + 1))
end

-- Which section (1-4) a bar belongs to: its anchor.
local function sectionOf(bar)
    if not bar then return nil end
    for i, a in ipairs(blz.anchors) do
        if RawField(a, "Bar") == bar then return i end
    end
    local parent = Call(bar.GetParent, bar)
    for i, a in ipairs(blz.anchors) do
        if parent == a then return i end
    end
    return nil
end

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
P.mode = "off"           -- "off", "sections" (with paddles under them or not), "paddles" (alone)
P.sections = false       -- sections mirror running
P.paddles = false        -- paddle mirror running
P.active = 1             -- active section (Blizzard)
P.panel = 1              -- Backhand's active panel
P.why = {}               -- refusal reasons: sections, paddles
local root, groups, padGroups = nil, {}, {}
P.groups, P.padGroups = groups, padGroups

local function db() return ns.db and ns.db.gp end

---------------------------------------------------------------------------
-- Small drawing helpers
---------------------------------------------------------------------------
local function tex(parent, layer, sub, path)
    local t = parent:CreateTexture(nil, layer, nil, sub)
    t:SetTexture(path or WHITE)
    return t
end
local function grad(t, top, bottom)
    if type(CreateColor) == "function" and t.SetGradient
        and pcall(t.SetGradient, t, "VERTICAL", CreateColor(bottom[1], bottom[2], bottom[3], bottom[4]),
                  CreateColor(top[1], top[2], top[3], top[4])) then
        return true
    end
    t:SetVertexColor(top[1], top[2], top[3])
    t:SetAlpha(top[4])
    return false
end

-- Two-pip trigger glyph, 15 x 9: left and right trigger, filled when held for the section.
local function trigGlyph(parent, l, r)
    local f = CreateFrame("Frame", nil, parent)
    f:EnableMouse(false)
    f:SetSize(15, 9)
    for side = 1, 2 do
        local on = side == 1 and l or r
        local box = CreateFrame("Frame", nil, f)
        box:SetSize(6, 9)
        box:SetPoint("TOPLEFT", f, "TOPLEFT", side == 1 and 0 or 9, 0)
        C.Border(box, { 1, 1, 1, 1 })
        if on then
            box.fillTex = tex(box, "ARTWORK")
            box.fillTex:SetAllPoints()
        end
        box.on = on
        f[side] = box
    end
    return f
end

-- Binding glyph, 9 x 9: the D-pad cross with one arm lit, or the face
-- diamond with one dot lit. Cells 3 x 3 (the font has no such shapes).
local CELLS = { l = { 0, 3 }, u = { 3, 0 }, r = { 6, 3 }, d = { 3, 6 }, x = { 0, 3 }, y = { 3, 0 }, b = { 6, 3 }, a = { 3, 6 } }
local function bindGlyph(parent, kind, lit)
    local f = CreateFrame("Frame", nil, parent)
    f:EnableMouse(false)
    f:SetSize(9, 9)
    f.cells = {}
    local keys = kind == "d" and { "l", "u", "r", "d" } or { "x", "y", "b", "a" }
    if kind == "d" then
        local c = tex(f, "OVERLAY")
        c:SetSize(3, 3) c:SetPoint("TOPLEFT", 3, -3) c:SetAlpha(0.3)
        f.centre = c
    end
    for _, k in ipairs(keys) do
        local t = tex(f, "OVERLAY", nil, kind == "f" and (C.MEDIA .. "key-disc") or WHITE)
        t:SetSize(3, 3)
        t:SetPoint("TOPLEFT", CELLS[k][1], -CELLS[k][2])
        t:SetAlpha(k == lit and 1 or 0.3)
        f.cells[k] = t
    end
    f.lit = lit
    return f
end

---------------------------------------------------------------------------
-- Slot widget
---------------------------------------------------------------------------
local fontReady
local function countdownFont()
    if fontReady ~= nil then return fontReady end
    fontReady = false
    if type(CreateFont) == "function" then
        local ok, f = pcall(CreateFont, "NightbladePadCountdown")
        if ok and f then
            Call(f.SetFont, f, C.FONT, 13, "OUTLINE")
            fontReady = "NightbladePadCountdown"
        end
    end
    return fontReady
end

---------------------------------------------------------------------------
-- Drag and drop onto our slots (asked for in game: the originals are
-- invisible, so nothing could be put on the bar any more).
--  * paddle slot: Backhand's own handlers on its button (OnReceiveDrag /
--    OnDragStart, Buttons.lua), so navigation paddles, native storage and
--    fallback actions behave exactly as on Backhand's own slots;
--  * trigger-bar slot: the action slot the game's button shows now
--    (button.action, which follows paging and the stealth bar), as the
--    game's action buttons do: C_ActionBar.PutActionInSlot / PlaceAction,
--    PickupAction. Locked bars give up an action only with the pickup
--    modifier, as everywhere in the game.
-- Never in combat (those functions are refused there).
---------------------------------------------------------------------------
local function inCombat() return Bool(Call(InCombatLockdown)) == true end

local function barsLocked()
    local d = ns.db and ns.db.gp
    if d and d.freeDrag then return false end      -- our setting: move without the modifier
    local v
    if C_CVar and C_CVar.GetCVarBool then v = Call(C_CVar.GetCVarBool, "lockActionBars")
    elseif GetCVarBool then v = Call(GetCVarBool, "lockActionBars") end
    if Bool(v) ~= true then return false end
    return not (IsModifiedClick and Bool(Call(IsModifiedClick, "PICKUPACTION")) == true)
end

local function slotAction(s)
    if s.kind == "p" then return nil end
    local a = blzActionOf and blzActionOf(s.source)
    if type(a) == "number" and a > 0 then return a end
    return nil
end

local function backhandScript(s, name)
    local b = s.kind == "p" and s.source
    if not b then return nil end
    local fn = Call(b.GetScript, b, name)
    return type(fn) == "function" and fn or nil, b
end

local function dragNote(what, s, ok, why)
    journal("drag", { what = what, slot = s.name or s.kind, ok = ok and true or false, why = why })
    return ok
end

function P.DropOn(s)
    if inCombat() then return dragNote("drop", s, false, "combat") end
    if not Call(GetCursorInfo) then return false end
    if s.kind == "p" then
        local fn, b = backhandScript(s, "OnReceiveDrag")
        if not fn then return false end
        local ok, err = pcall(fn, b)
        P.MarkDirty()
        return dragNote("drop", s, ok, ok and "backhand" or tostring(err))
    end
    local a = slotAction(s)
    if not a then return dragNote("drop", s, false, "no action slot") end
    local put = (C_ActionBar and C_ActionBar.PutActionInSlot) or _G.PlaceAction
    if type(put) ~= "function" then return dragNote("drop", s, false, "no put function") end
    local ok, err = pcall(put, a)
    P.MarkDirty()
    return dragNote("drop", s, ok, ok and ("slot " .. a) or tostring(err))
end

function P.PickFrom(s)
    if inCombat() then return dragNote("pick", s, false, "combat") end
    if s.kind == "p" then
        -- Backhand checks the game's lock itself; our free-drag setting wins.
        if barsLocked() then return dragNote("pick", s, false, "bars locked (hold Shift)") end
        local fn, b = backhandScript(s, "OnDragStart")
        if not fn then return dragNote("pick", s, false, "no Backhand handler") end
        local ok, err
        local d = ns.db and ns.db.gp
        if d and d.freeDrag then
            -- Backhand's handler would refuse on a locked bar: take its slot ourselves.
            local pa = Num(Call(b.GetAttribute, b, "action"))
            local pick = _G.PickupAction or (C_ActionBar and C_ActionBar.PickupAction)
            if pa and pa > 0 and type(pick) == "function" and RawField(b, "actionSlot") then
                ok, err = pcall(pick, pa)
            else
                ok, err = pcall(fn, b)
            end
        else
            ok, err = pcall(fn, b)
        end
        P.MarkDirty()
        return dragNote("pick", s, ok, ok and "backhand" or tostring(err))
    end
    if barsLocked() then return dragNote("pick", s, false, "bars locked (hold Shift)") end
    local a = slotAction(s)
    if not a then return dragNote("pick", s, false, "no action slot") end
    local has = (C_ActionBar and C_ActionBar.HasAction) or _G.HasAction
    if type(has) == "function" and Bool(Call(has, a)) ~= true then return dragNote("pick", s, false, "empty") end
    local pick = _G.PickupAction or (C_ActionBar and C_ActionBar.PickupAction)
    if type(pick) ~= "function" then return dragNote("pick", s, false, "no pickup function") end
    local ok, err = pcall(pick, a)
    P.MarkDirty()
    return dragNote("pick", s, ok, ok and ("slot " .. a) or tostring(err))
end

function P.WireDrag(s)
    if s.RegisterForDrag then s:RegisterForDrag("LeftButton") end
    s:SetScript("OnReceiveDrag", function(self) P.DropOn(self) end)
    s:SetScript("OnDragStart", function(self) P.PickFrom(self) end)
    -- A click with something on the cursor puts it down, as on the game's bars.
    s:SetScript("OnMouseUp", function(self) if Call(GetCursorInfo) then P.DropOn(self) end end)
    s:SetScript("OnEnter", function(self)
        local tip = _G.GameTooltip
        if not tip then return end
        local a = slotAction(self)
        local b = self.kind == "p" and self.source
        if not (a or b) then return end
        Call(tip.SetOwner, tip, self, "ANCHOR_TOP")
        if a then Call(tip.SetAction, tip, a)
        else
            local pa = Num(Call(b.GetAttribute, b, "action"))
            if pa and pa > 0 then Call(tip.SetAction, tip, pa) else Call(tip.Hide, tip) return end
        end
        Call(tip.Show, tip)
    end)
    s:SetScript("OnLeave", function()
        local tip = _G.GameTooltip
        if tip then Call(tip.Hide, tip) end
    end)
end

-- kind: "d" (D-pad), "f" (face), "p" (paddle); bind: glyph letter or paddle number.
local function newSlot(parent, kind, bind)
    local s = CreateFrame("Frame", nil, parent)
    -- Our own, non-secure frame: it takes the mouse only to drag and drop
    -- actions (P.WireDrag); casting stays with the game's and Backhand's buttons.
    s:EnableMouse(true)
    P.WireDrag(s)
    s:SetSize(P.SLOT, P.SLOT)
    s.kind, s.bind = kind, bind
    s.bg = tex(s, "BACKGROUND")
    s.bg:SetAllPoints()
    s.sheen = tex(s, "BORDER")
    s.sheen:SetPoint("TOPLEFT", 1, -1)
    s.sheen:SetSize(P.SLOT - 2, 1)
    s.icon = s:CreateTexture(nil, "ARTWORK")
    s.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    s.blue = tex(s, "ARTWORK", 1)                 -- not enough energy
    s.blue:SetVertexColor(STEEL[1], STEEL[2], STEEL[3])
    s.blue:SetAlpha(0)
    s.red = tex(s, "ARTWORK", 2)                  -- out of range
    s.red:SetVertexColor(BLOOD[1], BLOOD[2], BLOOD[3])
    s.red:SetAlpha(0)
    local ok, cd = pcall(CreateFrame, "Cooldown", nil, s, "CooldownFrameTemplate")
    if ok and cd then
        Call(cd.SetDrawEdge, cd, false)
        Call(cd.SetDrawBling, cd, false)
        Call(cd.SetSwipeColor, cd, 0.016, 0.02, 0.027, 0.78)
        Call(cd.SetHideCountdownNumbers, cd, false)
        local font = countdownFont()
        if font then Call(cd.SetCountdownFont, cd, font) end
        -- The game does not always send an event when a cooldown ends: the
        -- grey tint is read again when the sweep finishes (0.11.12).
        Call(cd.HookScript, cd, "OnCooldownDone", function() P.MarkDirty() end)
        s.cd = cd
    end
    if s.CreateMaskTexture then
        local okM, m = pcall(s.CreateMaskTexture, s)
        if okM and m then s.mask = m end
    end
    -- Everything drawn over the sweep: frame, ring, glyph, count, press.
    s.over = CreateFrame("Frame", nil, s)
    s.over:EnableMouse(false)
    s.over:SetAllPoints()
    s.over:SetFrameLevel((Num(Call(s.GetFrameLevel, s)) or 1) + 3)
    C.Border(s.over, COL.line)
    s.ring = tex(s.over, "OVERLAY", 1)
    s.ring:SetAllPoints()
    s.ring:SetAlpha(0)
    s.glow = tex(s.over, "BACKGROUND", nil, C.MEDIA .. "glow-soft")
    s.glow:SetPoint("CENTER")
    s.glow:SetSize(P.SLOT + 14, P.SLOT + 14)
    Call(s.glow.SetBlendMode, s.glow, "ADD")
    s.glow:SetVertexColor(COL.bone[1], COL.bone[2], COL.bone[3])
    s.glow:SetAlpha(0)
    s.count = C.Font(s.over, 11, COL.bone, "RIGHT", "OUTLINE")
    s.count:SetPoint("BOTTOMRIGHT", s.over, "BOTTOMRIGHT", -2, 1)
    if kind == "p" then
        s.glyph = C.Font(s.over, 8, COL.bone, "LEFT", "OUTLINE")
        s.glyph:SetText("P" .. bind)
    else
        s.glyph = bindGlyph(s.over, kind, bind)
    end
    s.state = {}
    return s
end
P.NewSlot = newSlot

-- Places the icon, glyph and mask for the style; empty / system variants.
local function shapeSlot(s, style, empty, sys)
    local round = style == "galet"
    local shape = (s.kind == "f") and "key-disc" or "key-round"
    local inset = round and 3 or 1
    s.icon:ClearAllPoints()
    if sys then
        s.icon:SetSize(16, 16)
        s.icon:SetPoint("CENTER")
    else
        s.icon:SetPoint("TOPLEFT", inset, -inset)
        s.icon:SetSize(P.SLOT - 2 * inset, P.SLOT - 2 * inset)
    end
    for _, t in ipairs({ s.blue, s.red }) do
        t:ClearAllPoints()
        t:SetAllPoints(s.icon)
    end
    if s.cd then
        s.cd:ClearAllPoints()
        s.cd:SetAllPoints(s.icon)
        Call(s.cd.SetSwipeTexture, s.cd, round and (C.MEDIA .. shape) or WHITE)
    end
    if s.mask then
        if round and not sys then
            Call(s.mask.SetTexture, s.mask, C.MEDIA .. shape, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            s.mask:ClearAllPoints()
            s.mask:SetAllPoints(s.icon)
            if not s.masked then Call(s.icon.AddMaskTexture, s.icon, s.mask) s.masked = true end
        elseif s.masked then
            Call(s.icon.RemoveMaskTexture, s.icon, s.mask)
            s.masked = false
        end
    end
    s.glyph:ClearAllPoints()
    if empty then
        s.glyph:SetPoint("CENTER", s.over, "CENTER", 0, 0)
        s.glyph:SetAlpha(0.3)
    else
        local d = (round and s.kind == "f") and 4 or 2
        s.glyph:SetPoint("TOPLEFT", s.over, "TOPLEFT", d, s.kind == "p" and -1 or -d)
        s.glyph:SetAlpha(0.7)
    end
end

-- The slot's dressing for the style and state. on: its section is in use.
local function dressSlot(s, style, on, quiet)
    local st = s.state
    local empty, sys = st.empty, st.sys
    if s.style ~= style or s.wasEmpty ~= empty or s.wasSys ~= sys then
        shapeSlot(s, style, empty, sys)
        s.style, s.wasEmpty, s.wasSys = style, empty, sys
    end
    local round = style == "galet"
    -- Backing
    if empty then
        s.bg:SetAlpha(0)
    elseif round then
        s.bg:SetTexture(C.MEDIA .. (s.kind == "f" and "key-disc" or "key-round"))
        s.bg:SetVertexColor(0.063, 0.071, 0.094)
        s.bg:SetAlpha(sys and 0.5 or 0.8)
    elseif style == "ecrin" and not sys then
        s.bg:SetTexture(WHITE)
        grad(s.bg, { 0.09, 0.102, 0.133, 1 }, { 0.039, 0.047, 0.063, 1 })
    else
        s.bg:SetTexture(WHITE)
        s.bg:SetVertexColor(BACK[1], BACK[2], BACK[3])
        s.bg:SetAlpha(sys and 0.5 or BACK[4])
    end
    s.sheen:SetVertexColor(1, 1, 1)
    s.sheen:SetAlpha((style == "ecrin" and not empty and not sys) and 0.1 or 0)
    -- Frame: 1 px hairline (filet, ecrin styles) or the rounded ring (galet).
    local r, g, b, a = COL.line[1], COL.line[2], COL.line[3], COL.line[4]
    if empty then a = 0.1
    elseif st.range then r, g, b, a = BLOOD[1], BLOOD[2], BLOOD[3], 0.6
    elseif st.energy then r, g, b, a = STEEL[1], STEEL[2], STEEL[3], 0.35 end
    if s.pressed then r, g, b, a = COL.bone[1], COL.bone[2], COL.bone[3], 1 end
    if round then
        C.BorderColor(s.over, r, g, b, 0)
        s.ring:SetTexture(C.MEDIA .. (s.kind == "f" and "key-disc-ring" or "key-round-ring"))
        local ra = 0
        if s.pressed then ra = 1
        elseif empty then ra = 0.08
        elseif st.range or st.energy then ra = a
        elseif on and not quiet then ra = 0.4 end
        if s.pressed or not (st.range or st.energy) then r, g, b = COL.bone[1], COL.bone[2], COL.bone[3] end
        s.ring:SetVertexColor(r, g, b)
        s.ring:SetAlpha(ra)
    else
        s.ring:SetAlpha(0)
        C.BorderColor(s.over, r, g, b, a)
    end
    s.glow:SetAlpha(s.pressed and 0.35 or 0)
    if s.pressed and not empty then
        if round then s.bg:SetVertexColor(0.157, 0.165, 0.188) s.bg:SetAlpha(0.92)
        else s.bg:SetTexture(WHITE) s.bg:SetVertexColor(0.157, 0.165, 0.188) s.bg:SetAlpha(0.92) end
    end
end
P.DressSlot = dressSlot

---------------------------------------------------------------------------
-- Reading what a slot holds
---------------------------------------------------------------------------
local AB = C_ActionBar
local function abCall(name, global, ...)
    local fn = AB and AB[name] or (global and _G[global])
    return Call(fn, ...)
end

local function setEmpty(s)
    local st = s.state
    st.empty, st.sys, st.range, st.energy = true, false, false, false
    s.icon:Hide()
    s.icon:SetTexture(nil)
    s.blue:SetAlpha(0)
    s.red:SetAlpha(0)
    if s.cd then Call(s.cd.Clear, s.cd) end
    s.count:SetText("")
end

local function setIcon(s, texture, atlas)
    s.icon:Show()
    -- An atlas brings its own coordinates; a plain icon gets the usual crop back.
    if atlas and pcall(s.icon.SetAtlas, s.icon, atlas) then return end
    s.icon:SetTexture(texture or 134400)
    s.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
end

-- Cooldown: the game's duration object first (accepted by the Cooldown
-- frame even when its values are hidden), readable numbers otherwise.
local function feedCooldown(s, durFn, infoFn, id)
    local cd = s.cd
    if not cd then return "no frame" end
    if durFn and cd.SetCooldownFromDurationObject then
        local d = Call(durFn, id, P.IGNORE_GCD)
        if Present(d) and pcall(cd.SetCooldownFromDurationObject, cd, d) then return IsSecret(d) and "duration secret" or "duration" end
    end
    local info = infoFn and Call(infoFn, id)
    if IsSecret(info) or type(info) ~= "table" then Call(cd.Clear, cd) return kindOf(info) end
    local start, dur = Num(RawField(info, "startTime")), Num(RawField(info, "duration"))
    local active = RawField(info, "isActive")
    if start and dur and dur > 1.6 and not (Bool(active) == false) then
        pcall(cd.SetCooldown, cd, start, dur)
        return "numbers"
    end
    Call(cd.Clear, cd)
    return (start and dur) and "numbers" or "secret numbers"
end

-- Cooling (own cooldown, not the global one), only when readable.
local function cooling(info)
    if IsSecret(info) or type(info) ~= "table" then return nil end
    local active, gcd = RawField(info, "isActive"), RawField(info, "isOnGCD")
    if IsSecret(active) or type(active) ~= "boolean" then return nil end
    if not active then return false end
    if IsSecret(gcd) then return nil end
    return gcd ~= true
end

-- Usable / energy / range onto the icon and its washes. Hidden values go
-- straight to SetAlphaFromBoolean; readable ones are decided here.
local function feedUsable(s, usable, lacking)
    local st = s.state
    st.energy = false
    s.icon:SetVertexColor(1, 1, 1)
    Call(s.icon.SetDesaturated, s.icon, false)
    if IsSecret(usable) then
        if not (s.icon.SetAlphaFromBoolean and pcall(s.icon.SetAlphaFromBoolean, s.icon, usable, 1, 0.45)) then s.icon:SetAlpha(1) end
        if IsSecret(lacking) then
            if not (s.blue.SetAlphaFromBoolean and pcall(s.blue.SetAlphaFromBoolean, s.blue, lacking, 0.35, 0)) then s.blue:SetAlpha(0) end
        else
            s.blue:SetAlpha(lacking and 0.35 or 0)
        end
        return
    end
    if usable == nil then s.icon:SetAlpha(1) s.blue:SetAlpha(0) return end
    if usable then
        s.icon:SetAlpha(1)
        s.blue:SetAlpha(0)
    elseif Bool(lacking) == true then
        st.energy = true
        s.icon:SetAlpha(0.6)
        s.blue:SetAlpha(0.35)
    else
        s.icon:SetAlpha(0.28)
        s.blue:SetAlpha(0)
        Call(s.icon.SetDesaturated, s.icon, true)
    end
end

local function feedRange(s, inRange)
    local st = s.state
    st.range = false
    if IsSecret(inRange) then
        if not (s.red.SetAlphaFromBoolean and pcall(s.red.SetAlphaFromBoolean, s.red, inRange, 0, 0.4)) then s.red:SetAlpha(0) end
        return
    end
    if inRange == false then
        st.range = true
        s.red:SetAlpha(0.4)
    else
        s.red:SetAlpha(0)
    end
end

local function hasTarget()
    return Bool(Call(UnitExists, "target")) == true
end

-- One action slot (Blizzard button or Backhand "action" attribute).
local function fromAction(s, action, rec)
    local st = s.state
    local texture = abCall("GetActionTexture", "GetActionTexture", action)
    rec.tex = kindOf(texture)
    if IsSecret(texture) then
        texture = s.texCache and s.texCache[action]
    elseif texture then
        s.texCache = s.texCache or {}
        s.texCache[action] = texture
    end
    st.empty, st.sys = false, false
    setIcon(s, texture or 134400)
    local cool = cooling(abCall("GetActionCooldown", nil, action))
    rec.cd = feedCooldown(s, AB and AB.GetActionCooldownDuration, AB and AB.GetActionCooldown, action)
    local usable, lacking = abCall("IsUsableAction", "IsUsableAction", action)
    rec.usable = kindOf(usable)
    feedUsable(s, usable, lacking)
    if cool then s.icon:SetVertexColor(0.55, 0.57, 0.61) end
    st.cool = cool == true
    local inRange = nil
    if hasTarget() then inRange = abCall("IsActionInRange", "IsActionInRange", action, "target") end
    rec.range = kindOf(inRange)
    feedRange(s, inRange)
    local count = abCall("GetActionDisplayCount", nil, action)
    if Present(count) then
        if not pcall(s.count.SetText, s.count, count) then s.count:SetText("") end
    else
        s.count:SetText("")
    end
end

local function fromSpell(s, id, rec)
    local st = s.state
    st.empty, st.sys = false, false
    setIcon(s, ns.SpellTexture(id) or 134400)
    rec.tex = "spell"
    rec.cd = feedCooldown(s, C_Spell and C_Spell.GetSpellCooldownDuration, C_Spell and C_Spell.GetSpellCooldown, id)
    local isUsable, inRangeFn = C_Spell and C_Spell.IsSpellUsable, C_Spell and C_Spell.IsSpellInRange
    local usable, lacking = Call(isUsable, id)
    rec.usable = kindOf(usable)
    feedUsable(s, usable, lacking)
    local inRange
    if hasTarget() then inRange = Call(inRangeFn, id, "target") end
    rec.range = kindOf(inRange)
    feedRange(s, inRange)
    local count = C_Spell and C_Spell.GetSpellDisplayCount and Call(C_Spell.GetSpellDisplayCount, id)
    if Present(count) and pcall(s.count.SetText, s.count, count) then return end
    s.count:SetText("")
end

local function fromItem(s, id, rec)
    local st = s.state
    st.empty, st.sys = false, false
    local icon = C_Item and C_Item.GetItemIconByID and Call(C_Item.GetItemIconByID, id)
    setIcon(s, (not IsSecret(icon) and icon) or 134400)
    rec.tex = "item"
    if s.cd then Call(s.cd.Clear, s.cd) end
    feedUsable(s, true, false)
    feedRange(s, nil)
    local n = Num(Call((C_Item and C_Item.GetItemCount) or GetItemCount, id))
    s.count:SetText(n and n > 1 and tostring(n) or "")
end

-- A texture copied from the original's own icon (system slots, targeting
-- bars, Backhand's macro / navigation slots).
local function fromRegion(s, region, sys, rec)
    if not region or Bool(Call(region.IsShown, region)) ~= true then return false end
    local atlas = Str(Call(region.GetAtlas, region))
    local texture = Call(region.GetTexture, region)
    if IsSecret(texture) then texture = nil end
    if not atlas and not texture then return false end
    local st = s.state
    st.empty, st.sys = false, sys and true or false
    setIcon(s, texture, atlas)
    if s.cd then Call(s.cd.Clear, s.cd) end
    feedUsable(s, true, false)
    feedRange(s, nil)
    s.count:SetText("")
    if sys then s.icon:SetVertexColor(COL.mute[1], COL.mute[2], COL.mute[3]) end
    rec.tex = atlas and "atlas" or "copied"
    return true
end

-- A hidden answer counts as "something is there".
local function hasAction(action)
    local has = abCall("HasAction", "HasAction", action)
    return IsSecret(has) or has == true
end

-- Identity of what a Blizzard button shows, cheap (re-read at 5 Hz).
local function blizzAction(button)
    if not button then return nil end
    local a = RawField(button, "action")
    if IsSecret(a) then a = nil end
    if type(a) ~= "number" then a = Num(Call(button.GetID, button)) end
    return a
end
blzActionOf = blizzAction

local function readBlizzard(s, button, rec)
    if not button then setEmpty(s) rec.src = "none" return end
    local action = blizzAction(button)
    rec.action = action
    if action and action > 0 and hasAction(action) then
        rec.src = "action"
        return fromAction(s, action, rec)
    end
    local special = RawField(button, "SpecialActionIcon")
    if fromRegion(s, special, true, rec) then rec.src = "special" return end
    if fromRegion(s, RawField(button, "icon"), false, rec) then rec.src = "icon" return end
    rec.src = "empty"
    setEmpty(s)
end

local function attr(b, k)
    local v = Call(b.GetAttribute, b, k)
    if IsSecret(v) then return nil end
    return v
end

local function paddleIdentity(b)
    if not b then return "none" end
    local ty = attr(b, "type")
    return tostring(ty) .. ":" .. tostring(attr(b, "action") or attr(b, "spell") or attr(b, "item") or "")
end

local function readPaddle(s, b, rec)
    if not b then setEmpty(s) rec.src = "none" return end
    local ty = attr(b, "type")
    rec.type = Enc(ty)
    if ty == "action" then
        local action = tonumber(attr(b, "action"))
        rec.action = action
        if action and action > 0 and hasAction(action) then
            rec.src = "action"
            return fromAction(s, action, rec)
        end
    elseif ty == "spell" then
        local id = tonumber(attr(b, "spell"))
        if id then rec.src = "spell" rec.action = id return fromSpell(s, id, rec) end
    elseif ty == "item" then
        local id = tonumber(tostring(attr(b, "item") or ""):match("(%d+)"))
        if id then rec.src = "item" rec.action = id return fromItem(s, id, rec) end
    end
    local visual = RawField(b, "visual")
    if visual and fromRegion(s, RawField(visual, "icon"), false, rec) then rec.src = "visual" return end
    rec.src = "empty"
    setEmpty(s)
end

-- Journal: one entry per slot each time what it reads changes.
local function note(s, rec)
    local sig = table.concat({ tostring(rec.src), tostring(rec.action), tostring(rec.type), tostring(rec.tex),
        tostring(rec.cd), tostring(rec.usable), tostring(rec.range) }, "|")
    if s.sig == sig then return end
    s.sig = sig
    rec.slot = s.name
    journal("slots", rec)
end

---------------------------------------------------------------------------
-- Groups: a section (label, 8 slots, optional paddle row) or a paddle row alone
---------------------------------------------------------------------------
local function newGroup(parent, index, isSection)
    local g = { index = index, isSection = isSection, slots = {}, pads = {} }
    local f = CreateFrame("Frame", nil, parent)
    f:EnableMouse(false)
    g.frame = f
    -- Case of the "ecrin" style
    g.tray = CreateFrame("Frame", nil, f)
    g.tray:EnableMouse(false)
    g.tray.bg = tex(g.tray, "BACKGROUND", -1)
    g.tray.bg:SetAllPoints()
    g.tray.sheen = tex(g.tray, "BORDER")
    g.tray.sheen:SetPoint("TOPLEFT", 1, -1)
    g.tray.sheen:SetHeight(1)
    C.Border(g.tray, COL.line)
    -- Gold rule over what is in use
    g.acc = tex(f, "OVERLAY", 2)
    g.acc:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3])
    -- Galet: bone bar under what is in use
    g.pill = tex(f, "OVERLAY", 2)
    g.pill:SetVertexColor(COL.bone[1], COL.bone[2], COL.bone[3])
    -- Slots live in a row frame anchored by its bottom centre (Galet grows from there).
    g.row = CreateFrame("Frame", nil, f)
    g.row:EnableMouse(false)
    if isSection then
        g.label = CreateFrame("Frame", nil, f)
        g.label:EnableMouse(false)
        g.label:SetSize(P.SEC_W, 14)
        g.label:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -4)
        g.glyph = trigGlyph(g.label, P.TRIG[index][1], P.TRIG[index][2])
        g.glyph:SetPoint("LEFT", g.label, "LEFT", 0, 0)
        g.text = C.Font(g.label, 12, COL.mute, "LEFT")
        g.glyph:Hide()                          -- judged ugly in game: the label alone
        g.text:SetPoint("LEFT", g.label, "LEFT", 0, 0)
        g.text:SetText(L[P.LABELS[index]])
        if index == #P.LABELS then P.BuildPager(g) end
        g.div = tex(f, "ARTWORK")
        g.div:SetVertexColor(COL.line[1], COL.line[2], COL.line[3])
        for pos = 1, 8 do
            local group, k = pos <= 4 and "d" or "f", (pos - 1) % 4 + 1
            local idx = P.ORDER[k] + (group == "f" and 4 or 0)
            local s = newSlot(g.row, group, group == "d" and P.DPAD[P.ORDER[k]] or P.FACE[P.ORDER[k]])
            s.blizzIndex = idx
            s.name = "S" .. index .. "." .. idx
            s:SetPoint("TOPLEFT", g.row, "TOPLEFT", (group == "f" and (P.GROUP_W + P.GROUP_GAP) or 0) + (k - 1) * P.PITCH, 0)
            g.slots[pos] = s
        end
        g.byIndex = {}
        for _, s in ipairs(g.slots) do g.byIndex[s.blizzIndex] = s end
    end
    for k = 1, 4 do
        local s = newSlot(g.row, "p", k)
        s.paddle = k
        s.name = "P" .. index .. "." .. k
        g.pads[k] = s
    end
    return g
end

-- Sizes and places a group's pieces. withPads: a section with its paddle row.
local function layoutGroup(g, withPads)
    local f, w, rowsH, top
    if g.isSection then
        w, rowsH, top = P.SEC_W, withPads and (P.SLOT + P.PITCH) or P.SLOT, P.LABEL_H
        g.frame:SetSize(w, top + rowsH)
        for k = 1, 4 do
            local s = g.pads[k]
            s:ClearAllPoints()
            s:SetPoint("TOPLEFT", g.row, "TOPLEFT", P.PAD_COLS[k], -P.PITCH)
            s:SetShown(withPads)
        end
        g.div:ClearAllPoints()
    else
        w, rowsH, top = P.GROUP_W, P.SLOT, 0
        g.frame:SetSize(w, rowsH)
        for k = 1, 4 do
            local s = g.pads[k]
            s:ClearAllPoints()
            s:SetPoint("TOPLEFT", g.row, "TOPLEFT", (k - 1) * P.PITCH, 0)
            s:Show()
        end
    end
    f = g.frame
    g.w, g.rowsH, g.top, g.withPads = w, rowsH, top, withPads
    g.row:ClearAllPoints()
    g.row:SetSize(w, rowsH)
    g.row:SetPoint("BOTTOM", f, "BOTTOM", 0, 0)
    -- Rule 5 px above the slots (filet: 2 px; ecrin: 1 px on the case's top edge).
    g.acc:ClearAllPoints()
    g.acc:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -(top - 5))
    g.tray:ClearAllPoints()
    g.tray:SetPoint("TOPLEFT", f, "TOPLEFT", -5, -(top - 5))
    g.tray:SetSize(w + 10, rowsH + 10)
    g.tray.sheen:SetWidth(w + 8)
    g.pill:ClearAllPoints()
    g.pill:SetPoint("TOP", f, "BOTTOM", 0, -8)
    g.pill:SetSize(80, 3)
end

---------------------------------------------------------------------------
-- Build
---------------------------------------------------------------------------
local function build()
    if root then return end
    root = CreateFrame("Frame", "NightbladePadBar", UIParent)
    root:EnableMouse(false)
    root:SetFrameStrata("LOW")
    root:SetSize(P.TOTAL_W, P.LABEL_H + P.SLOT)
    root:Hide()
    P.root = root
    for i = 1, 4 do
        local g = newGroup(root, i, true)
        g.frame:SetPoint("TOPLEFT", root, "TOPLEFT", (i - 1) * (P.SEC_W + P.SEC_GAP), 0)
        groups[i] = g
    end
    for i = 1, 4 do
        local holder = CreateFrame("Frame", "NightbladePadPaddles" .. i, UIParent)
        holder:EnableMouse(false)
        holder:SetFrameStrata("LOW")
        holder:SetSize(P.GROUP_W, P.SLOT)
        holder:Hide()
        local g = newGroup(holder, i, false)
        g.holder = holder
        g.frame:SetAllPoints(holder)
        layoutGroup(g, true)
        padGroups[i] = g
    end
    -- Coalesced refresh (at most one full read per frame), press feedback
    -- of the paddles (Backhand's own button.pushed), range poll.
    local acc = 0
    root.driver = CreateFrame("Frame", nil, UIParent)
    root.driver:SetScript("OnUpdate", function(_, elapsed)
        if P.mode == "off" then return end
        if P.dirty then P.dirty = false P.Refresh() end
        P.TrackPanel()
        P.PollPaddlePress()
        acc = acc + (elapsed or 0)
        if acc >= P.POLL then acc = 0 P.Poll() end
        P.UpdatePress()
    end)
end

---------------------------------------------------------------------------
-- Placement
---------------------------------------------------------------------------
-- Under the block, centred on the screen's vertical axis; its own edit-mode offset.
function P.Place(frames)
    if not root then return end
    local x, y = C.Offset("gpbar")
    local _, by = C.Offset("block")
    local base = ((ns.db and tonumber(ns.db.y)) or 190) + by
    root:ClearAllPoints()
    root:SetPoint("TOP", UIParent, "BOTTOM", x, base - P.TOP_GAP + y)
    if frames and P.mode == "sections" then frames.gpbar = root end
end
table.insert(C.placers, function(frames) P.Place(frames) end)

-- Paddle rows alone: on each Backhand panel's grid centre (2 x 2 grid is
-- drawn 12 units above the panel's centre, Backhand Core.lua LAYOUT).
P.BACKHAND_GRID_Y = 12
function P.PlacePaddles()
    local uiScale = Num(Call(UIParent.GetEffectiveScale, UIParent)) or 1
    for i, g in ipairs(padGroups) do
        local panel = bh.panels and bh.panels[i]
        local cx, cy = nil, nil
        if panel then cx, cy = Call(panel.GetCenter, panel) end
        cx, cy = Num(cx), Num(cy)
        local k = (panel and Num(Call(panel.GetEffectiveScale, panel)) or uiScale) / uiScale
        g.holder:ClearAllPoints()
        if cx and cy then
            g.holder:SetPoint("CENTER", UIParent, "BOTTOMLEFT", cx * k, (cy + P.BACKHAND_GRID_Y) * k)
        else
            -- Not readable yet: the mockup's saved Backhand places, from the screen centre.
            local xs = { -515, -208, 102, 413 }
            g.holder:SetPoint("CENTER", UIParent, "BOTTOM", xs[i], 88 + 34)
        end
    end
end

---------------------------------------------------------------------------
-- Look: opacity, markers, style
---------------------------------------------------------------------------
local function editing() return ns.modules.Edit and ns.modules.Edit.active end

function P.Quiet()
    local d = db()
    if not (d and d.quiet) or editing() then return false end
    if ns.InCombat() or Bool(Call(UnitAffectingCombat, "player")) == true then return false end
    return not ns.HostileTarget()
end

local function lookGroup(g, on, style, quiet, inactive)
    local trayOn = style == "ecrin"
    g.tray:SetShown(trayOn)
    if trayOn then
        local lit = on and not quiet
        if lit then grad(g.tray.bg, { 0.118, 0.129, 0.161, 0.85 }, { 0.035, 0.043, 0.059, 0.85 })
        else grad(g.tray.bg, { 0.078, 0.09, 0.118, 0.72 }, { 0.027, 0.031, 0.043, 0.72 }) end
        g.tray.sheen:SetVertexColor(1, 1, 1)
        g.tray.sheen:SetAlpha(lit and 0.1 or 0.06)
        local b = COL.bone
        if lit then C.BorderColor(g.tray, b[1], b[2], b[3], 0.55)
        else C.BorderColor(g.tray, COL.line[1], COL.line[2], COL.line[3], COL.line[4]) end
    end
    g.acc:SetSize(g.w, style == "ecrin" and 1 or 2)
    g.acc:SetShown(on and not quiet and style ~= "galet")
    g.pill:SetShown(on and not quiet and style == "galet")
    g.row:SetScale((on and not quiet and style == "galet") and 1.08 or 1)
    g.row:SetAlpha((on or quiet) and 1 or inactive)
    if g.div then
        g.div:SetShown(style ~= "galet")
        g.div:ClearAllPoints()
        if style == "ecrin" then
            g.div:SetPoint("TOPLEFT", g.frame, "TOPLEFT", 140, -23)
            g.div:SetSize(1, 34)
        else
            g.div:SetPoint("TOPLEFT", g.frame, "TOPLEFT", 140, -32)
            g.div:SetSize(1, 16)
        end
    end
    if g.label then
        local c = (on and not quiet) and COL.bone or COL.mute
        g.text:SetTextColor(c[1], c[2], c[3], 1)
        for side = 1, 2 do
            local box = g.glyph[side]
            C.BorderColor(box, c[1], c[2], c[3], 1)
        end
        g.label:SetAlpha((on or quiet) and 1 or (P.LABEL_DIM[style] or 0.75))
        for side = 1, 2 do
            local box = g.glyph[side]
            if box.fillTex then box.fillTex:SetVertexColor(c[1], c[2], c[3]) end
        end
    end
    for _, s in ipairs(g.slots) do dressSlot(s, style, on, quiet) end
    for _, s in ipairs(g.pads) do dressSlot(s, style, on, quiet) end
end

function P.Look()
    if not root then return end
    local d = db()
    local style = d and P.STYLES[d.style] and d.style or "filet"
    -- Quiet only lowers the whole bar: the section in use keeps its marker
    -- and the others their dimming, so a trigger press always shows (in
    -- 0.10.1 quiet removed the highlight: "sometimes it lights, sometimes not").
    P.isQuiet = P.Quiet()
    local quiet = false
    local inactive = d and tonumber(d.inactive) or 0.6
    P.quiet = quiet
    local a = P.isQuiet and P.QUIET_ALPHA or 1
    root:SetAlpha(a)
    for _, g in ipairs(padGroups) do g.holder:SetAlpha(a) end
    if P.mode == "sections" then
        for i, g in ipairs(groups) do lookGroup(g, i == P.active, style, quiet, inactive) end
    elseif P.mode == "paddles" then
        for i, g in ipairs(padGroups) do lookGroup(g, i == P.panel, style, quiet, inactive) end
    end
end

---------------------------------------------------------------------------
-- Refresh: read every original and draw
---------------------------------------------------------------------------
function P.Refresh()
    if P.mode == "off" then return end
    if P.sections then
        for i, g in ipairs(groups) do
            local bar = barFor(i)
            for _, s in ipairs(g.slots) do
                local button = buttonOf(bar, s.blizzIndex)
                s.source, s.ident = button, blizzAction(button)
                local rec = {}
                readBlizzard(s, button, rec)
                note(s, rec)
            end
        end
    end
    if P.paddles then
        local list = P.mode == "sections" and groups or padGroups
        for i, g in ipairs(list) do
            for k, s in ipairs(g.pads) do
                local b = bh.buttons[i] and bh.buttons[i][k]
                s.source, s.ident = b, paddleIdentity(b)
                local rec = {}
                readPaddle(s, b, rec)
                note(s, rec)
            end
        end
    end
    P.Look()
    P.UpdatePager()
end

function P.MarkDirty() if P.mode ~= "off" then P.dirty = true end end

---------------------------------------------------------------------------
-- Page indicator: "PAGE 1 2 3" at the right end of the last section's
-- label row. Read from the game's own tracker (PageUnit.lua, forever
-- branch): PageUnit.PageTracker.slots[i] = { num, currentState } with
-- 1 = current page, 2 = page with actions, 3 = empty page. Plain fields,
-- only read. Empty pages are not drawn; with a single page in use the
-- indicator is hidden.
---------------------------------------------------------------------------
P.PAGE_ACTIVE, P.PAGE_USED = 1, 2
function P.BuildPager(g)
    local pg = CreateFrame("Frame", nil, g.label)
    pg:EnableMouse(false)
    pg:SetSize(120, 14)
    pg:SetPoint("RIGHT", g.label, "RIGHT", 0, 0)
    pg.digits = {}
    pg.caption = C.Font(pg, 10, COL.mute, "RIGHT")
    pg.caption:SetText(L["PAGE"])
    pg:Hide()
    g.pager = pg
    P.pager = pg
end

function P.ReadPages()
    local pu = blz.pageUnit
    local tracker = pu and RawField(pu, "PageTracker")
    local slots = tracker and RawField(tracker, "slots")
    if type(slots) ~= "table" then return nil end
    local special = Constants and Constants.GamepadActionBarConstants
        and Constants.GamepadActionBarConstants.GAMEPAD_ACTION_BAR_PAGE_UNIT_SPECIAL_PAGE_INDEX
    local list = {}
    for _, slot in ipairs(slots) do
        local num, st = Num(RawField(slot, "num")), Num(RawField(slot, "currentState"))
        if num and (st == P.PAGE_ACTIVE or st == P.PAGE_USED) then
            list[#list + 1] = { num = num, label = (num == special) and "S" or tostring(num), current = st == P.PAGE_ACTIVE }
        end
    end
    table.sort(list, function(a, b) return a.num < b.num end)
    return list
end

function P.UpdatePager()
    local pg = P.pager
    if not pg then return end
    local list = P.mode == "sections" and P.ReadPages() or nil
    if not list or #list < 2 then pg:Hide() return end
    local x = 0
    for i = #list, 1, -1 do
        local e = list[i]
        local d = pg.digits[i]
        if not d then d = C.Font(pg, 12, COL.bone, "RIGHT") pg.digits[i] = d end
        d:ClearAllPoints()
        d:SetPoint("RIGHT", pg, "RIGHT", -x, 0)
        d:SetText(e.label)
        d.isCurrent = e.current
        local c = e.current and COL.gold or COL.mute
        d:SetTextColor(c[1], c[2], c[3], 1)
        d:Show()
        x = x + 14
    end
    for i = #list + 1, #pg.digits do pg.digits[i]:Hide() end
    pg.caption:ClearAllPoints()
    pg.caption:SetPoint("RIGHT", pg, "RIGHT", -(x + 4), 0)
    pg:Show()
end

-- 5 Hz: what changed without an event (paging, stance swaps, Backhand
-- attributes) gets a full read; range is re-read on every action slot.
function P.Poll()
    if P.mode == "off" then return end
    P.Watch()
    local changed = false
    if P.sections then
        for i, g in ipairs(groups) do
            local bar = barFor(i)
            for _, s in ipairs(g.slots) do
                local button = buttonOf(bar, s.blizzIndex)
                if button ~= s.source or blizzAction(button) ~= s.ident then changed = true end
            end
        end
    end
    if P.paddles then
        local list = P.mode == "sections" and groups or padGroups
        for i, g in ipairs(list) do
            for k, s in ipairs(g.pads) do
                local b = bh.buttons[i] and bh.buttons[i][k]
                if b ~= s.source or paddleIdentity(b) ~= s.ident then changed = true end
            end
        end
    end
    if changed then P.Refresh() return end
    -- Range, and the end of cooldowns.
    local target = hasTarget()
    local coolOver = false
    local function range(s)
        if s.state.empty or s.state.sys or not s.source then return end
        local a
        if s.kind ~= "p" then a = blizzAction(s.source)
        elseif attr(s.source, "type") == "action" then a = tonumber(attr(s.source, "action")) end
        if not a then return end
        local inRange = nil
        if target then inRange = abCall("IsActionInRange", "IsActionInRange", a, "target") end
        local was = s.state.range
        feedRange(s, inRange)
        if was ~= s.state.range then s.lookDirty = true end
        -- Greyed for a cooldown: read again, full read once it is over
        -- (0.11.12: up to 0.11.11 the tint stayed until the next game event).
        if s.state.cool and cooling(abCall("GetActionCooldown", nil, a)) ~= true then coolOver = true end
    end
    for _, g in ipairs(P.mode == "sections" and groups or padGroups) do
        if P.sections then for _, s in ipairs(g.slots) do range(s) end end
        if P.paddles then for _, s in ipairs(g.pads) do range(s) end end
    end
    if coolOver then P.coolRefreshes = (P.coolRefreshes or 0) + 1 P.Refresh() return end
    P.Look()
end

---------------------------------------------------------------------------
-- Active section, pages, presses
---------------------------------------------------------------------------
function P.OnActiveBar(bar)
    if not P.sections then return end
    local i = sectionOf(bar)
    if i and i ~= P.active then
        journal("active", { from = P.active, to = i, override = RawField(blz.anchors[i], "Bar") ~= bar })
        P.active = i
        P.Look()
        P.MarkDirty()
    elseif not i then
        journal("active", { to = "unknown bar", name = Enc(Call(bar and bar.GetName, bar)) })
    end
end

local function stanceAnchor()
    local bars = RawField(blz.pageUnit, "actionBars")
    local sb = bars and RawField(bars, "stanceBar")
    if not sb then return "none" end
    local parent = Call(sb.GetParent, sb)
    for i, a in ipairs(blz.anchors) do if parent == a then return i end end
    return parent and "other" or "none"
end

function P.NotePage(reason)
    if not blz.pageUnit then return end
    local bars = RawField(blz.pageUnit, "actionBars")
    local sb = bars and RawField(bars, "stanceBar")
    journal("pages", { ev = reason, page = Enc(Call(blz.pageUnit.GetCurrentPage, blz.pageUnit)),
        stanceAnchor = stanceAnchor(), stanceActive = Enc(sb and RawField(sb, "isOverrideBarActive")),
        bonus = Enc(AB and Call(AB.HasBonusActionBar)), stealth = Enc(Call(IsStealthed)) })
end

-- Presses: Blizzard index on the active bar (PressActionButton's hook);
-- paddles: Backhand's own button.pushed on the panel in use.
local pressed = {}       -- slot -> time pressed (nil when released)
P.pressedSlots = pressed
local pressOwner = {}    -- Blizzard index -> slot that took the press
function P.OnPress(idx, down)
    if not P.sections then return end
    idx = Num(idx)
    if not idx then return end
    if down then
        local g = groups[P.active]
        local s = g and g.byIndex and g.byIndex[idx]
        if s then
            pressOwner[idx] = s
            pressed[s] = GetTime()
            s.pressed = true
            s.lookDirty = true
        end
    else
        local s = pressOwner[idx]
        pressOwner[idx] = nil
        if s then pressed[s] = nil s.pressed = false s.lookDirty = true end
    end
end

function P.PollPaddlePress()
    if not P.paddles then return end
    local list = P.mode == "sections" and groups or padGroups
    local i = P.mode == "sections" and P.active or P.panel
    for gi, g in ipairs(list) do
        for k, s in ipairs(g.pads) do
            local b = bh.buttons[gi] and bh.buttons[gi][k]
            local down = gi == i and b and RawField(b, "pushed") == true or false
            if down ~= (s.pressed == true) then
                s.pressed = down
                if down then pressed[s] = GetTime() else pressed[s] = nil end
                s.lookDirty = true
            end
        end
    end
end

-- Re-dress the slots whose press / range state changed; a lost release
-- (bar switched mid-press) clears after a second.
-- Which Backhand panel the triggers select. The secure driver's
-- "activePanel" attribute was seen stuck at 1 in game while the triggers
-- were held, so Backhand's own plain field panel.isActive (what its visuals
-- follow) comes first; the attribute is only the fallback.
function P.BackhandPanel()
    local seen = false
    for i = 1, 4 do
        local panel = bh.panels and bh.panels[i]
        local on = panel and RawField(panel, "isActive")
        if on ~= nil then seen = true end
        if on == true then return i, "isActive" end
    end
    if seen then return nil end
    local v = bh.driver and tonumber(attr(bh.driver, "activePanel"))
    return v, "attribute"
end

-- Every frame: a trigger press must light its paddle row at once.
function P.TrackPanel()
    if not P.paddles then return end
    local panel, how = P.BackhandPanel()
    if panel and panel ~= P.panel then
        journal("panel", { from = P.panel, to = panel, how = how })
        P.panel = panel
        if P.mode == "paddles" then P.Look() end
    end
end

function P.UpdatePress()
    local now = GetTime()
    for s, at in pairs(pressed) do
        if now - at > 1 and s.kind ~= "p" then pressed[s] = nil s.pressed = false s.lookDirty = true end
    end
    local d = db()
    local style = d and P.STYLES[d.style] and d.style or "filet"
    local list = P.mode == "sections" and groups or padGroups
    local act = P.mode == "sections" and P.active or P.panel
    for i, g in ipairs(list) do
        for _, s in ipairs(g.slots) do
            if s.lookDirty then s.lookDirty = false dressSlot(s, style, i == act, P.quiet) end
        end
        for _, s in ipairs(g.pads) do
            if s.lookDirty then s.lookDirty = false dressSlot(s, style, i == act, P.quiet) end
        end
    end
end

---------------------------------------------------------------------------
-- Hooks (installed once; inert while the feature is off)
---------------------------------------------------------------------------
local hooked = {}
local function hookOnce(key, t, method, fn)
    if hooked[key] or not t or type(hooksecurefunc) ~= "function" then return end
    if type(RawField(t, method)) ~= "function" then return end
    if pcall(hooksecurefunc, t, method, fn) then hooked[key] = true end
end
P.hooked = hooked

local function installHooks()
    hookOnce("active", blz.pageUnit, "SetActiveActionBar", function(_, bar) P.OnActiveBar(bar) end)
    hookOnce("page", blz.pageUnit, "SetCurrentPage", function()
        if P.sections then P.NotePage("SetCurrentPage") P.MarkDirty() end
    end)
    hookOnce("press", blz.main, "PressActionButton", function(_, idx, _, down) P.OnPress(idx, down) end)
end

---------------------------------------------------------------------------
-- Visibility of the originals and of ours
---------------------------------------------------------------------------
local function editFrameShown()
    local e = _G.GamepadActionBarEditFrame
    return e and Bool(Call(e.IsShown, e)) == true or false
end

local function holdBlizzard(on)
    for _, a in ipairs(blz.anchors or {}) do
        if on then hold(a) else release(a) end
    end
    -- The friendly / hostile targeting badges of the shoulder buttons are
    -- textures of PageUnit itself (MainActionBarFrame.xml:18-50), not of the
    -- anchors: they stayed on screen in game.
    local pu = blz.pageUnit
    for _, key in ipairs(P.SHOULDER_ART) do
        local r = pu and RawField(pu, key)
        if type(r) == "table" then if on then hold(r) else release(r) end end
    end
end

local function holdBackhand(on)
    for p = 1, 4 do
        local panel = bh.panels and bh.panels[p]
        if panel then
            for _, key in ipairs({ "focusBackground", "modifierIcon" }) do
                local r = RawField(panel, key)
                if r then
                    if on then guard(r) hold(r) else release(r) end
                end
            end
        end
        for k = 1, 4 do
            local b = bh.buttons and bh.buttons[p] and bh.buttons[p][k]
            local v = b and RawField(b, "visual")
            if v then
                if on then guard(v) hold(v) else release(v) end
            end
        end
    end
end

-- Shown when the game's gamepad bar is shown and its own editor is closed.
function P.Watch()
    if P.mode == "off" then return end
    local editor = editFrameShown()
    local mainShown = not blz.main or Bool(Call(blz.main.IsVisible, blz.main)) ~= false
    local show = (not editor) and (mainShown or editing())
    if P.sections then holdBlizzard(not editor) end
    if P.paddles then holdBackhand(not editor) end
    if editor ~= P.editorOpen then
        P.editorOpen = editor
        journal("refusals", { what = "gamepad editor", open = editor })
    end
    local shownNow = P.shown
    P.shown = show
    if P.mode == "sections" then
        root:SetShown(show)
        for _, g in ipairs(padGroups) do g.holder:Hide() end
    else
        root:Hide()
        for _, g in ipairs(padGroups) do g.holder:SetShown(show) end
        if not ns.InCombat() then P.PlacePaddles() end
    end
    if show and not shownNow then P.MarkDirty() end
end

---------------------------------------------------------------------------
-- Apply: decide what runs, hold / release the originals
---------------------------------------------------------------------------
local function refuse(what, why)
    if P.why[what] ~= why then
        P.why[what] = why
        if why then journal("refusals", { what = what, why = why }) end
    end
end

function P.Apply()
    if not ns.isRogue then return true end
    local d = db()
    if not d then return true end
    local haveBlz = findBlizzard()
    local haveBh = findBackhand() and backhandOn()
    local triggerBar = loaded("TriggerBar")
    -- Sections
    local sections = false
    if d.sections then
        if triggerBar then refuse("sections", "TriggerBar loaded")
        elseif not haveBlz then refuse("sections", "Blizzard gamepad frames missing")
        else refuse("sections", nil) sections = true end
    else
        refuse("sections", nil)
    end
    -- Paddles
    local paddles = false
    if d.paddles then
        if not haveBh then refuse("paddles", "Backhand not found")
        else refuse("paddles", nil) paddles = true end
    else
        refuse("paddles", nil)
    end
    P.triggerBar, P.haveBlizzard, P.haveBackhand = triggerBar, haveBlz, haveBh
    -- Give back what is no longer ours to hide.
    if not sections then holdBlizzard(false) end
    if not paddles then holdBackhand(false) end
    P.sections, P.paddles = sections, paddles
    P.mode = sections and "sections" or (paddles and "paddles" or "off")
    if P.mode == "off" and not root then return true end      -- never turned on: nothing built
    build()
    if sections then installHooks() end
    for _, g in ipairs(groups) do layoutGroup(g, sections and paddles) end
    root:SetSize(P.TOTAL_W, P.LABEL_H + ((sections and paddles) and (P.SLOT + P.PITCH) or P.SLOT))
    if P.mode == "off" then
        root:Hide()
        for _, g in ipairs(padGroups) do g.holder:Hide() end
        P.shown = false
        return true
    end
    if sections then
        local bar = Call(blz.pageUnit.GetActiveBar, blz.pageUnit)
        P.active = sectionOf(bar) or P.active or 1
    end
    if paddles then
        P.panel = P.BackhandPanel() or P.panel or 1
    end
    P.Place()
    P.shown = nil
    P.Watch()
    P.Refresh()
    return true
end

-- Everything back (logout, tests).
function P.ReleaseAll()
    for r in pairs(held) do release(r) end
end

---------------------------------------------------------------------------
-- Status line for the settings (through L)
---------------------------------------------------------------------------
function P.StatusText()
    local d = db() or {}
    local parts = {}
    if d.sections then
        if P.why.sections == "TriggerBar loaded" then
            parts[#parts + 1] = L["TriggerBar is active: disable it to use our trigger bar."]
        elseif P.why.sections then
            parts[#parts + 1] = L["Blizzard gamepad bar not found (gamepad interface disabled?)."]
        elseif P.sections then
            parts[#parts + 1] = L["Trigger bar: in use."]
        end
    elseif loaded("TriggerBar") then
        parts[#parts + 1] = L["TriggerBar is active."]
    end
    if d.paddles then
        if P.why.paddles then
            parts[#parts + 1] = L["Backhand not found."]
        elseif P.paddles then
            parts[#parts + 1] = P.mode == "sections" and L["Paddles: under the sections."] or L["Paddles: in place of Backhand's panels."]
        end
    elseif not (P.haveBackhand or backhandOn()) then
        parts[#parts + 1] = L["Backhand not found."]
    end
    if #parts == 0 then return L["Blizzard and Backhand bars unchanged."] end
    return table.concat(parts, " ")
end

---------------------------------------------------------------------------
-- Login record
---------------------------------------------------------------------------
local CVARS = { "GamepadStanceBarOverride", "GamepadPossessBarOverride", "GamepadShowActionBarScaling",
                "GamepadShowActionBarHighlight", "GamepadShowActionBarButtonPrompts", "GamepadSwapTargetModifiers",
                "useUiScale", "uiScale" }
local function cvar(name)
    local fn = (C_CVar and C_CVar.GetCVar) or GetCVar
    if type(fn) ~= "function" then return "no GetCVar" end
    local ok, v = pcall(fn, name)
    if not ok then return "error" end
    return Enc(v)
end

function P.RecordLogin()
    local g = J()
    if not g then return end
    local haveBlz = findBlizzard()
    local haveBh = findBackhand()
    local found = { main = blz.main ~= nil, pageUnit = blz.pageUnit ~= nil, anchors = #blz.anchors,
        editFrame = _G.GamepadActionBarEditFrame ~= nil, complete = haveBlz }
    if haveBlz then
        found.buttonsPerBar = {}
        for i = 1, 4 do
            local n = 0
            for idx = 1, 8 do if buttonOf(RawField(blz.anchors[i], "Bar"), idx) then n = n + 1 end end
            found.buttonsPerBar[i] = n
        end
        found.compact = Enc(RawField(blz.main, "useCompactLayout"))
        found.showEmptyBars = Enc(RawField(blz.main, "showEmptyBars"))
        found.shouldExpand = Enc(RawField(blz.main, "shouldExpand"))
        found.overrideBars = type(RawField(blz.pageUnit, "overrideBars")) == "table" and #RawField(blz.pageUnit, "overrideBars") or 0
        found.stanceAnchor = stanceAnchor()
        found.visible = Enc(Call(blz.main.IsVisible, blz.main))
    end
    found.backhand = { buttons = haveBh, driver = bh.driver ~= nil, activePanel = bh.driver and Enc(attr(bh.driver, "activePanel")) or "none" }
    local addons = {}
    for _, n in ipairs({ "TriggerBar", "Backhand", "Blizzard_GamepadActionBars" }) do addons[n] = loaded(n) end
    addons.BackhandEmbedded = ns.BH ~= nil and ns.BH.Running() or false
    local cv = {}
    for _, n in ipairs(CVARS) do cv[n] = cvar(n) end
    local apis = {}
    for _, n in ipairs({ "GetActionCooldownDuration", "GetActionCooldown", "GetActionDisplayCount", "IsUsableAction",
                         "IsActionInRange", "GetActionTexture", "HasAction" }) do
        apis[n] = AB and type(AB[n]) == "function" or false
    end
    apis.hooksecurefunc = type(hooksecurefunc) == "function"
    g.login = { found = found, addons = addons, cvars = cv, apis = apis,
        settings = { sections = db() and db().sections, paddles = db() and db().paddles, style = db() and db().style } }
end

---------------------------------------------------------------------------
-- Wiring
---------------------------------------------------------------------------
ns.Listen("BUILT", function()
    local ok, err = pcall(P.RecordLogin)
    if not ok then ns.ReportError(err) end
    P.Apply()
end)
ns.On("ADDON_LOADED", function(_, name)
    if (name == "TriggerBar" or name == "Backhand" or name == "Blizzard_GamepadActionBars") and ns.built then P.Apply() end
end)
for _, ev in ipairs({ "ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_UPDATE_COOLDOWN", "ACTIONBAR_UPDATE_USABLE",
                      "ACTIONBAR_UPDATE_STATE", "SPELL_UPDATE_CHARGES", "SPELL_UPDATE_COOLDOWN", "BAG_UPDATE",
                      "UPDATE_SHAPESHIFT_FORM" }) do
    ns.On(ev, function() P.MarkDirty() end)
end
for _, ev in ipairs({ "ACTIONBAR_PAGE_CHANGED", "UPDATE_BONUS_ACTIONBAR", "UPDATE_STEALTH" }) do
    ns.On(ev, function(event) if P.mode ~= "off" then P.NotePage(event) P.MarkDirty() end end)
end
ns.On("PLAYER_TARGET_CHANGED", function() P.MarkDirty() end)
ns.On("PLAYER_REGEN_DISABLED", function() if P.mode ~= "off" then P.Look() end end)
ns.On("PLAYER_REGEN_ENABLED", function() if P.mode ~= "off" then P.Look() P.Watch() end end)
ns.On("PLAYER_LOGOUT", function() P.ReleaseAll() end)
