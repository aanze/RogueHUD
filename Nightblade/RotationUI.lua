-- Rotation on screen: the next action in the centre slot (transition ring,
-- slide-in, dimmed while waiting for energy, cooldown sweep, deadline line
-- with seconds for timed steps), the small label under the block to switch
-- rotations on / off and to the next one, and a brief confirmation.
local ADDON, ns = ...
local U = {}
ns.modules.RotationUI = U

local Call, IsSecret, Num = ns.Call, ns.IsSecret, ns.Num
local Tr = ns.L                          -- translations (L is the slot layer here)
local C = ns.modules.Console
local COL = C.COLORS

U.RING_TIME, U.SLIDE_TIME, U.SLIDE = 0.38, 0.22, 7
U.DEADLINE = {                           -- colours of the deadline line (mockup)
    gswin = { { 0.435, 0.388, 0.722 }, { 0.812, 0.78, 0.957 } },   -- Ghostly Strike window: violet
    stun  = { { 0.282, 0.408, 0.561 }, { 0.725, 0.824, 0.941 } },  -- stun: blue
    effect = { { 0.435, 0.388, 0.722 }, { 0.812, 0.78, 0.957 } },  -- a spell's effect (1.9.0): as the window
    late  = { { 0.557, 0.176, 0.153 }, { 0.933, 0.478, 0.416 } },  -- last second: red
}

local L, label, toast

-- Seconds left: whole above 10, one decimal below (a decimal comma in French).
local function fmt(s)
    if s >= 9.95 then return tostring(math.floor(s + 0.5)) end
    local text = string.format("%.1f", s)
    if ns.Lang() == "fr" then text = text:gsub("%.", ",") end
    return text
end
U.Fmt = fmt

local function grad(tex, a, b)
    if type(CreateColor) == "function" and tex.SetGradient
        and pcall(tex.SetGradient, tex, "HORIZONTAL", CreateColor(a[1], a[2], a[3], 1), CreateColor(b[1], b[2], b[3], 1)) then
        return
    end
    tex:SetVertexColor(b[1], b[2], b[3])
end

local function build()
    local core = C.core
    L = CreateFrame("Frame", nil, core.slot)
    L:EnableMouse(false)
    L:SetAllPoints(core.slot)
    L:SetFrameLevel(core.slot:GetFrameLevel() + 40)
    L.inner = CreateFrame("Frame", nil, L)
    L.inner:SetAllPoints()
    L.icon = L.inner:CreateTexture(nil, "ARTWORK")
    L.icon:SetPoint("TOPLEFT", 2, -2)
    L.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    L.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    C.Border(L, { COL.bone[1], COL.bone[2], COL.bone[3], 1 })
    local ok, cd = pcall(CreateFrame, "Cooldown", nil, L, "CooldownFrameTemplate")
    if ok and cd then
        cd:SetAllPoints(L.icon)
        Call(cd.SetDrawEdge, cd, false)
        Call(cd.SetHideCountdownNumbers, cd, true)
        Call(cd.SetSwipeColor, cd, 0.016, 0.02, 0.027, 0.8)
        L.cd = cd
    end
    L.name = ns.modules.Kill.SlotName(L, 19, COL.bone)
    -- Gold ring that fades when the suggested spell is cast.
    L.ring = CreateFrame("Frame", nil, L)
    L.ring:SetPoint("TOPLEFT", -3, 3)
    L.ring:SetPoint("BOTTOMRIGHT", 3, -3)
    L.ring:SetFrameLevel(L:GetFrameLevel() + 5)
    L.ring.edges = {}
    for i = 1, 4 do L.ring.edges[i] = C.Fill(L.ring, "OVERLAY", COL.gold, 6) end
    local e = L.ring.edges
    e[1]:SetPoint("TOPLEFT") e[1]:SetPoint("TOPRIGHT") e[1]:SetHeight(2)
    e[2]:SetPoint("BOTTOMLEFT") e[2]:SetPoint("BOTTOMRIGHT") e[2]:SetHeight(2)
    e[3]:SetPoint("TOPLEFT") e[3]:SetPoint("BOTTOMLEFT") e[3]:SetWidth(2)
    e[4]:SetPoint("TOPRIGHT") e[4]:SetPoint("BOTTOMRIGHT") e[4]:SetWidth(2)
    L.ring:SetAlpha(0)
    -- Deadline: a thin line under the slot and the seconds in its corner.
    L.dl = CreateFrame("Frame", nil, L)
    L.dl:SetPoint("TOPLEFT", L, "BOTTOMLEFT", 0, -2)
    L.dl:SetPoint("TOPRIGHT", L, "BOTTOMRIGHT", 0, -2)
    L.dl:SetHeight(3)
    L.dl.bg = C.Fill(L.dl, "BACKGROUND", { 0.035, 0.043, 0.059, 0.8 })
    L.dl.bg:SetAllPoints()
    L.dl.bar = L.dl:CreateTexture(nil, "ARTWORK")
    L.dl.bar:SetTexture(C.WHITE)
    L.dl.bar:SetPoint("TOPLEFT") L.dl.bar:SetPoint("BOTTOMLEFT")
    L.dl:Hide()
    L.secs = C.Font(L, 12, COL.bone, "RIGHT", "OUTLINE")
    L.secs:SetPoint("BOTTOMRIGHT", L, "BOTTOMRIGHT", -2, 1)
    L:SetScript("OnUpdate", function() U.Animate() end)
    L:Hide()
    U.layer = L

    -- Label under the block: ◆ NAME (on) / ◇ ROTATION OFF (off).
    label = CreateFrame("Button", "NightbladeRotationLabel", core)
    label:SetSize(160, 16)
    Call(label.RegisterForClicks, label, "LeftButtonUp", "RightButtonUp")
    Call(label.EnableMouseWheel, label, true)
    label.dia = label:CreateTexture(nil, "ARTWORK")
    label.dia:SetTexture(C.WHITE)
    label.dia:SetSize(6, 6)
    Call(label.dia.SetRotation, label.dia, math.pi / 4)
    label.hole = label:CreateTexture(nil, "OVERLAY")
    label.hole:SetTexture(C.WHITE)
    label.hole:SetSize(3, 3)
    Call(label.hole.SetRotation, label.hole, math.pi / 4)
    label.hole:SetVertexColor(0.035, 0.043, 0.059)
    label.text = C.Font(label, 11, COL.gold, "LEFT", "OUTLINE")
    label.text:SetPoint("CENTER", label, "CENTER", 5, 0)
    label.dia:SetPoint("RIGHT", label.text, "LEFT", -5, 0)
    label.hole:SetPoint("CENTER", label.dia, "CENTER")
    label:SetScript("OnClick", function(_, button)
        if button == "RightButton" then ns.modules.Rotation.NextRotation() else ns.modules.Rotation.Toggle() end
        U.Label()
    end)
    label:SetScript("OnMouseWheel", function() ns.modules.Rotation.NextRotation() U.Label() end)
    label:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(Tr["Rotation"])
        GameTooltip:AddLine(Tr["Left click: on / off"], 1, 1, 1)
        GameTooltip:AddLine(Tr["Right click or wheel: next rotation"], 1, 1, 1)
        local A, Rot = ns.modules.RotationAuto, ns.modules.Rotation
        if A and Rot.db and Rot.db.autoPick then
            if A.IsAuto() then
                GameTooltip:AddLine(Tr("Chosen automatically: %s (rule of \"%s\")", A.KindName(A.chosen.kind), Rot.Current().name), 0.89, 0.74, 0.36)
            elseif A.manual then
                GameTooltip:AddLine(Tr["Chosen by hand: holds until the next target."], 0.89, 0.74, 0.36)
            elseif ns.HostileTarget() then
                GameTooltip:AddLine(Tr["Automatic choice on: no rule for this target."], 0.89, 0.74, 0.36)
            else
                GameTooltip:AddLine(Tr["Automatic choice on: waiting for a target."], 0.89, 0.74, 0.36)
            end
        end
        GameTooltip:AddLine(Tr["Key bindings: Options > Keybindings > Nightblade"], 0.55, 0.57, 0.61)
        GameTooltip:Show()
    end)
    label:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    U.label = label
    C.rotLabel = label

    -- Brief confirmation above the block: no box. A small muted caption, the
    -- name in gold, a gold rule fading out at both ends, over a soft shadow
    -- so it stays readable on any ground. Fades in, holds, fades out.
    toast = CreateFrame("Frame", nil, core)
    toast:EnableMouse(false)
    toast:SetSize(220, 38)
    toast:SetPoint("BOTTOM", core, "TOP", 0, 92)
    toast.shade = toast:CreateTexture(nil, "BACKGROUND")
    toast.shade:SetTexture(C.MEDIA .. "glow-soft")
    toast.shade:SetVertexColor(0, 0, 0)
    toast.shade:SetAlpha(0.7)
    toast.shade:SetPoint("TOPLEFT", toast, "TOPLEFT", -30, 12)
    toast.shade:SetPoint("BOTTOMRIGHT", toast, "BOTTOMRIGHT", 30, -12)
    toast.caption = C.Font(toast, 9, COL.mute, "CENTER", "OUTLINE")
    toast.caption:SetPoint("TOP", toast, "TOP", 0, -1)
    toast.text = C.Font(toast, 16, COL.gold, "CENTER", "OUTLINE")
    toast.text:SetPoint("BOTTOM", toast, "BOTTOM", 0, 7)
    toast.rule = {}
    for i = 1, 2 do
        local t = toast:CreateTexture(nil, "ARTWORK")
        t:SetTexture(C.WHITE)
        t:SetHeight(1)
        local clear, gold = { COL.gold[1], COL.gold[2], COL.gold[3], 0 }, { COL.gold[1], COL.gold[2], COL.gold[3], 0.9 }
        local a, b = i == 1 and clear or gold, i == 1 and gold or clear
        if not (type(CreateColor) == "function" and t.SetGradient
            and pcall(t.SetGradient, t, "HORIZONTAL", CreateColor(a[1], a[2], a[3], a[4]), CreateColor(b[1], b[2], b[3], b[4]))) then
            t:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3])
            t:SetAlpha(0.5)
        end
        toast.rule[i] = t
    end
    toast.rule[1]:SetPoint("BOTTOMRIGHT", toast, "BOTTOM", 0, 2)
    toast.rule[2]:SetPoint("BOTTOMLEFT", toast, "BOTTOM", 0, 2)
    toast:SetAlpha(0)
    toast:Hide()
    toast:SetScript("OnUpdate", function(self)
        local age = GetTime() - (self.at or 0)
        if age > U.TOAST_TIME then self:Hide() return end
        local a = 1
        if age < 0.15 then a = age / 0.15 elseif age > U.TOAST_TIME - 0.45 then a = (U.TOAST_TIME - age) / 0.45 end
        self:SetAlpha(a)
    end)
    U.toast = toast
end
table.insert(ns.builders, build)

-- "Rotation: X" (French "Rotation : X") is shown as the caption ROTATION
-- over X; any other text stands alone unless a caption comes with it.
U.TOAST_TIME = 2.2
function U.Toast(text, caption)
    if not toast then return end
    local main = text
    local name = type(text) == "string" and text:match("^Rotation ?: (.+)$")
    if name then main, caption = name, caption or Tr["ROTATION"] end
    toast.caption:SetText(caption or "")
    toast.text:SetText(main)
    local w = Num(Call(toast.text.GetStringWidth, toast.text)) or 140
    w = math.max(120, w + 40)
    toast:SetWidth(w)
    toast.rule[1]:SetWidth(w / 2) toast.rule[2]:SetWidth(w / 2)
    toast.at = GetTime()
    toast:SetAlpha(0)
    toast:Show()
    U.toastText, U.toastCaption = text, caption
end

function U.Label()
    if not label then return end
    local Rot = ns.modules.Rotation
    if ns.db.rotationLabel == false or not Rot.db then label:Hide() return end
    label:Show()
    local on = Rot.db.enabled
    local r = Rot.Current()
    if on and r and Rot.state.takeover then
        -- 1.4.0: Instinct took over an ignored sequence, in the "ready" green.
        label.text:SetText(r.name:upper() .. " → " .. Tr["Instinct"]:upper())
        label.text:SetTextColor(COL.green[1], COL.green[2], COL.green[3], 1)
        label.dia:SetVertexColor(COL.green[1], COL.green[2], COL.green[3])
        label.hole:Hide()
        label:SetAlpha(1)
    elseif on and r then
        local A = ns.modules.RotationAuto
        label.text:SetText(r.name:upper() .. ((A and A.IsAuto()) and " · auto" or ""))
        label.text:SetTextColor(COL.gold[1], COL.gold[2], COL.gold[3], 1)
        label.dia:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3])
        label.hole:Hide()
        label:SetAlpha(1)
    else
        label.text:SetText(Tr["ROTATION OFF"])
        label.text:SetTextColor(COL.mute[1], COL.mute[2], COL.mute[3], 1)
        label.dia:SetVertexColor(COL.mute[1], COL.mute[2], COL.mute[3])
        label.hole:Show()
        label:SetAlpha(0.7)                -- discreet, still easy to click back on
    end
    local w = Num(Call(label.text.GetStringWidth, label.text))
    label:SetWidth(math.max(80, (w or 120) + 24))
end

---------------------------------------------------------------------------
-- The slot
---------------------------------------------------------------------------
local shownKey
U.state = {}

local function feedSweep(id)
    local cd = L.cd
    if not cd then return end
    if C_Spell and C_Spell.GetSpellCooldownDuration and cd.SetCooldownFromDurationObject then
        local d = Call(C_Spell.GetSpellCooldownDuration, id, true)
        if ns.Present(d) and pcall(cd.SetCooldownFromDurationObject, cd, d) then return end
    end
    local info = ns.CooldownInfo(id)
    local s, du = Num(ns.RawField(info, "startTime")), Num(ns.RawField(info, "duration"))
    if s and du and du > 1.6 then pcall(cd.SetCooldown, cd, s, du) else cd:Clear() end
end

-- 1.4.0: the long finisher (Rupture, Death Mark) the slot shows when the
-- pseudo-spell "finisher" chose it, or nil: Kill.lua lays Eviscerate over
-- it when the mob will not live long enough (by the hidden health).
local function longFinisher(cur)
    if cur and cur.finisher and (cur.key == "rupture" or cur.key == "deathmark") then return cur.key end
    return nil
end
function U.Finisher()
    if not (L and L:IsShown()) then return nil end
    return longFinisher(U.cur)
end
-- The overlay follows the slot at once, not at Kill.lua's next refresh.
local function finisherChanged(key)
    if key == U.finShown then return end
    U.finShown = key
    local K = ns.modules.Kill
    if K and K.Update then K.Update() end
end

-- Shows `cur` ({ key, state, step, idx }) or hides the layer. Returns shown.
function U.Show(cur, nameShown)
    if not L then return false end
    if not cur then
        L:Hide()
        shownKey = nil
        U.cur = nil
        finisherChanged(nil)
        return false
    end
    local Rot = ns.modules.Rotation
    local Book = ns.modules.Spellbook           -- 1.8.0: any spell of the spellbook
    local id = Book.Known(cur.key)
    local key = cur.key .. ":" .. tostring(cur.idx) .. ":" .. tostring(Rot.state.pass)
    if key ~= shownKey then
        L.icon:SetTexture(ns.SpellTexture(id) or 134400)
        L.name:SetText(Book.Name(cur.key))
        if shownKey then U.state.slideAt = GetTime() end
        shownKey = key
        U.state.cdShown = nil
    end
    if (U.state.fired or 0) ~= Rot.fired then
        U.state.fired = Rot.fired
        U.state.ringAt = GetTime()
    end
    -- Waiting for energy (or not usable yet): dimmed; cooldown: sweep.
    local dim = cur.state ~= "ready"
    Call(L.icon.SetDesaturated, L.icon, dim)
    L.inner:SetAlpha(dim and 0.42 or 1)
    if cur.state == "cd" then
        if U.state.cdShown ~= key then U.state.cdShown = key feedSweep(id) end
    elseif L.cd then
        L.cd:Clear()
        U.state.cdShown = nil
    end
    if cur.state == "ready" then L.name:SetTextColor(COL.bone[1], COL.bone[2], COL.bone[3], 1)
    else L.name:SetTextColor(COL.mute[1], COL.mute[2], COL.mute[3], 1) end
    L.name:SetShown(nameShown ~= false)
    U.cur = cur
    L:Show()
    finisherChanged(longFinisher(cur))
    U.Animate()
    return true
end

-- Ring, slide-in, deadline (plain numbers, our own timers).
function U.Animate()
    if not L then return end
    local now = GetTime()
    local st = U.state
    if st.ringAt and now - st.ringAt < U.RING_TIME then
        L.ring:SetAlpha(0.95 * (1 - (now - st.ringAt) / U.RING_TIME))
    else
        L.ring:SetAlpha(0)
    end
    local dx, a = 0, 1
    if st.slideAt and now - st.slideAt < U.SLIDE_TIME then
        local k = (now - st.slideAt) / U.SLIDE_TIME
        k = 1 - (1 - k) * (1 - k)
        dx, a = U.SLIDE * (1 - k), k
    end
    L.icon:ClearAllPoints()
    L.icon:SetPoint("TOPLEFT", 2 + dx, -2)
    L.icon:SetPoint("BOTTOMRIGHT", -2 + dx, 2)
    L.icon:SetAlpha(a)
    -- Deadline of a timed step.
    local cur, Rot = U.cur, ns.modules.Rotation
    -- c: "gswin" or "stun", alone or as a clause of a composed condition (1.7.0);
    -- "effect": the timer of a spell the user chose to follow (1.9.0).
    local c, tname = Rot.CondDeadline(cur and cur.step and cur.step.c)
    local left = tname and Rot.TimerLeft(tname, now) or 0
    if left > 0 then
        local t = Rot.timers[tname]
        local frac = t.dur > 0 and left / t.dur or 0
        local colors = left < 1 and U.DEADLINE.late or U.DEADLINE[c]
        grad(L.dl.bar, colors[1], colors[2])
        local w = (Num(Call(L.GetWidth, L)) or C.SlotSize())
        L.dl.bar:SetWidth(math.max(0.001, w * frac))
        L.dl:Show()
        L.secs:SetText(fmt(left))
        U.deadline = { kind = left < 1 and "late" or c, left = left, frac = frac }
    else
        L.dl:Hide()
        L.secs:SetText("")
        U.deadline = nil
    end
end

-- Preview (/nb test).
function U.SetTest(on)
    if not L then return end
    if on then
        local key = ns.SPELLS.garrote.known and "garrote" or "hemo"
        local Rot = ns.modules.Rotation
        Rot.timers.gs = { at = GetTime(), ends = GetTime() + 7, dur = 7 }
        U.Show({ key = key, state = "ready", step = { s = key, c = "gswin" }, idx = 99 })
    else
        ns.modules.Rotation.timers.gs = nil
        U.Show(nil)
    end
end

ns.Listen("BUILT", function() U.Label() end)
