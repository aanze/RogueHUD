-- Edit mode: move the block's components one by one. Each component keeps
-- an offset from its default anchor (ns.db.offsets[key] = { x, y }); C.Place
-- applies them. Handles are separate frames laid over the components, so the
-- components themselves (and the native aura containers inside the icon
-- rows) are only re-anchored, out of combat, never dragged directly.
local ADDON, ns = ...
local E = {}
ns.modules.Edit = E

local Call, Num = ns.Call, ns.Num
local C = ns.modules.Console
local W = ns.modules.Widgets
local COL = C.COLORS
local L = ns.L

-- English keys, shown through L.
E.NAMES = {
    block = "Whole block", player = "Player column", target = "Target column", centre = "Centre (slot, points)",
    pops = "\"READY\" reminders", intr = "Interrupt", poisons = "Poisons", lockpick = "Lockpicking", rotlab = "Rotation name", meIcons = "Player cooldowns", foeIcons = "Debuffs on the target",
    foeCast = "Target cast", meCast = "Player cast", killSlot = "Execute marks",
    gpbar = "Trigger bar", markGauge = "Death Mark gauge",
}
-- Drawing order: bigger first, so the small handles sit on top.
E.ORDER = { "block", "player", "target", "centre", "pops", "intr", "meIcons", "foeIcons", "foeCast", "meCast", "killSlot",
            "poisons", "lockpick", "rotlab", "gpbar", "markGauge" }

E.active = false
local handles = {}
local panel
local selected
E.handles = handles

local function offsets()
    if type(ns.db.offsets) ~= "table" then ns.db.offsets = {} end
    return ns.db.offsets
end

-- Sets a component's offset and re-places it. Refused in combat.
function E.SetOffset(key, x, y)
    if ns.InCombat() or not C.componentFrames then return false end
    x, y = math.floor(x + 0.5), math.floor(y + 0.5)
    -- Clamp: never further than the screen size from the default place.
    local sw = Num(Call(UIParent.GetWidth, UIParent)) or 4000
    local sh = Num(Call(UIParent.GetHeight, UIParent)) or 3000
    if x > sw then x = sw elseif x < -sw then x = -sw end
    if y > sh then y = sh elseif y < -sh then y = -sh end
    if x == 0 and y == 0 then offsets()[key] = nil else offsets()[key] = { x, y } end
    C.Place()
    E.ClampToScreen(key)
    E.UpdatePanel()
    return true
end

-- Pulls a component back inside the screen when its edges are readable.
function E.ClampToScreen(key)
    local f = C.componentFrames and C.componentFrames[key]
    if not f then return end
    local l, r = Num(Call(f.GetLeft, f)), Num(Call(f.GetRight, f))
    local t, b = Num(Call(f.GetTop, f)), Num(Call(f.GetBottom, f))
    local sw, sh = Num(Call(UIParent.GetWidth, UIParent)), Num(Call(UIParent.GetHeight, UIParent))
    if not (l and r and t and b and sw and sh) then return end
    local dx, dy = 0, 0
    if l < 0 then dx = -l elseif r > sw then dx = sw - r end
    if b < 0 then dy = -b elseif t > sh then dy = sh - t end
    if dx ~= 0 or dy ~= 0 then
        local x, y = C.Offset(key)
        offsets()[key] = { math.floor(x + dx + 0.5), math.floor(y + dy + 0.5) }
        C.Place()
    end
end

function E.Reset(key)
    if ns.InCombat() then return false end
    offsets()[key] = nil
    if key == "block" then ns.db.x, ns.db.y = ns.DEFAULTS.x, ns.DEFAULTS.y end
    C.Place()
    E.UpdatePanel()
    return true
end

function E.ResetAll()
    if ns.InCombat() then return false end
    ns.ResetPositions()
    E.UpdatePanel()
    return true
end

---------------------------------------------------------------------------
-- Handles
---------------------------------------------------------------------------
local function cursor()
    local x, y = Call(GetCursorPosition)
    local scale = Num(Call(UIParent.GetEffectiveScale, UIParent)) or 1
    return (Num(x) or 0) / scale, (Num(y) or 0) / scale
end

local function selectKey(key)
    selected = key
    for k, h in pairs(handles) do
        if k == key then C.BorderColor(h, COL.gold[1], COL.gold[2], COL.gold[3], 1)
        else C.BorderColor(h, COL.gold[1], COL.gold[2], COL.gold[3], 0.55) end
    end
    E.UpdatePanel()
end
E.Select = selectKey

local function dragTick(h)
    if not h.dragFrom then return end
    local cx, cy = cursor()
    local scale = C.UNSCALED[h.key] and 1 or Num(Call(C.root.GetScale, C.root)) or 1
    E.SetOffset(h.key, h.startX + (cx - h.dragFrom[1]) / scale, h.startY + (cy - h.dragFrom[2]) / scale)
end

-- Called by the handle scripts (and by the tests).
function E.StartDrag(key)
    local h = handles[key]
    if not h or ns.InCombat() then return end
    selectKey(key)
    h.startX, h.startY = C.Offset(key)
    h.dragFrom = { cursor() }
    h:SetScript("OnUpdate", dragTick)
end
function E.StopDrag(key)
    local h = handles[key]
    if not h then return end
    dragTick(h)
    h.dragFrom = nil
    h:SetScript("OnUpdate", nil)
end

local function makeHandle(key)
    local h = CreateFrame("Button", nil, UIParent)
    h.key = key
    h:SetFrameStrata("DIALOG")
    h.fill = h:CreateTexture(nil, "BACKGROUND")
    h.fill:SetAllPoints()
    h.fill:SetTexture(C.WHITE)
    h.fill:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3], key == "block" and 0.04 or 0.12)
    C.Border(h, { COL.gold[1], COL.gold[2], COL.gold[3], 0.55 })
    h.label = C.Font(h, 11, COL.gold, "LEFT", "OUTLINE")
    h.label:SetPoint("BOTTOMLEFT", h, "TOPLEFT", 2, 2)
    h.label:SetText(L[E.NAMES[key]])
    Call(h.RegisterForDrag, h, "LeftButton")
    Call(h.RegisterForClicks, h, "LeftButtonUp", "RightButtonUp")
    h:SetScript("OnDragStart", function() E.StartDrag(key) end)
    h:SetScript("OnDragStop", function() E.StopDrag(key) end)
    h:SetScript("OnClick", function(_, button)
        if button == "RightButton" then E.Reset(key) else selectKey(key) end
    end)
    h:Hide()
    handles[key] = h
    return h
end

---------------------------------------------------------------------------
-- Panel: selected component, x / y, nudges, reset all, done.
---------------------------------------------------------------------------
local function nudge(dx, dy)
    if not selected then return end
    local step = Call(IsShiftKeyDown) and 10 or 1
    local x, y = C.Offset(selected)
    E.SetOffset(selected, x + dx * step, y + dy * step)
end
E.Nudge = nudge

local function makePanel()
    panel = W.Panel(UIParent, "NightbladeEditPanel")
    panel:SetSize(250, 120)
    panel:SetPoint("TOP", UIParent, "TOP", 0, -120)
    panel:SetFrameStrata("DIALOG")
    Call(panel.SetMovable, panel, true)
    Call(panel.EnableMouse, panel, true)
    Call(panel.RegisterForDrag, panel, "LeftButton")
    panel:SetScript("OnDragStart", function(self) Call(self.StartMoving, self) end)
    panel:SetScript("OnDragStop", function(self) Call(self.StopMovingOrSizing, self) end)
    panel.title = W.Label(panel, L["Nightblade - edit mode"], 13, COL.gold)
    panel.title:SetPoint("TOPLEFT", 10, -8)
    panel.name = W.Label(panel, "", 12)
    panel.name:SetPoint("TOPLEFT", 10, -28)
    panel.xy = W.Label(panel, "", 12, COL.mute)
    panel.xy:SetPoint("TOPLEFT", 10, -46)
    -- Arrows drawn with the caret texture (the font has no arrow glyphs).
    local arrows = { { "left", -1, 0 }, { "right", 1, 0 }, { "up", 0, 1 }, { "down", 0, -1 } }
    panel.nudges = {}
    for i, a in ipairs(arrows) do
        local b = W.ArrowButton(panel, a[1], 24, 20, function() nudge(a[2], a[3]) end)
        b:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -10 - (4 - i) * 28, -26)
        panel.nudges[i] = b
    end
    panel.hint = W.Label(panel, L["Shift: 10 px · right click on a frame: reset it"], 10, COL.mute)
    panel.hint:SetPoint("TOPLEFT", 10, -66)
    panel.resetAll = W.Button(panel, L["Reset all"], 112, 22, function() E.ResetAll() end)
    panel.resetAll:SetPoint("BOTTOMLEFT", 10, 10)
    panel.done = W.Button(panel, L["Done"], 112, 22, function() E.Toggle(false) end)
    panel.done:SetPoint("BOTTOMRIGHT", -10, 10)
    panel:Hide()
    E.panel = panel
end

function E.UpdatePanel()
    if not panel then return end
    if selected then
        local x, y = C.Offset(selected)
        panel.name:SetText(L[E.NAMES[selected]])
        panel.xy:SetText(string.format("x %d   y %d", x, y))
    else
        panel.name:SetText(L["Click or drag a frame."])
        panel.xy:SetText("")
    end
end

---------------------------------------------------------------------------
-- On / off
---------------------------------------------------------------------------
local EDIT_PREVIEW = 1e9      -- previews last as long as the edit mode

local function samples(on)
    C.SetTest(on, on and "elite" or nil, EDIT_PREVIEW)
    local R, CB, PC = ns.modules.Reminders, ns.modules.CastBar, ns.modules.PlayerCast
    if R then R.SetTest(on, EDIT_PREVIEW) end
    if CB then CB.SetTest(on, EDIT_PREVIEW, true) end
    if PC and ns.db.playerCast ~= false then PC.SetTest(on) end
    if ns.modules.Poisons then ns.modules.Poisons.SetTest(on) end
    if ns.modules.HealOverlay then ns.modules.HealOverlay.SetTest(on) end
    if ns.modules.Shields then ns.modules.Shields.SetTest(on) end
    if ns.modules.Lockpick then ns.modules.Lockpick.SetTest(on) end
    if R then R.SetBubbleTest(on) end
    if ns.modules.MarkGauge then ns.modules.MarkGauge.SetSample(on) end
    if ns.modules.RotationUI then
        ns.modules.RotationUI.SetTest(on)
        if on and C.rotLabel then C.rotLabel:Show() elseif ns.modules.RotationUI.Label then ns.modules.RotationUI.Label() end
    end
end

-- E.Toggle([on]): returns true when the edit mode is now open.
function E.Toggle(on)
    if on == nil then on = not E.active end
    if on then
        if not ns.built then ns.Print(L["the block is not built."]) return false end
        if ns.InCombat() then ns.Print(L["edit mode unavailable in combat."]) return false end
        if not panel then makePanel() end
        C.Place()
        for _, key in ipairs(E.ORDER) do
            local f = C.componentFrames[key]
            local h = handles[key] or makeHandle(key)
            h:ClearAllPoints()
            if f then h:SetAllPoints(f) end
            if not f or (key == "meCast" and ns.db.playerCast == false) then h:Hide() else h:Show() end
        end
        E.active = true
        samples(true)
        selected = nil
        selectKey(nil)
        panel:Show()
        ns.Print(L["edit mode: drag the frames, right click to reset. \"Done\" to finish."])
        return true
    end
    if not E.active then return false end
    E.active = false
    for _, h in pairs(handles) do
        h.dragFrom = nil
        h:SetScript("OnUpdate", nil)
        h:Hide()
    end
    if panel then panel:Hide() end
    samples(false)
    return false
end

-- Combat starts: close, keep what was moved.
ns.On("PLAYER_REGEN_DISABLED", function()
    if E.active then
        E.Toggle(false)
        ns.Print(L["edit mode closed: combat starts. The positions are kept."])
    end
end)
-- Positions re-applied after every layout (C.Layout calls C.Place) and at login (BUILT).
ns.Listen("BUILT", function() C.Place() end)
