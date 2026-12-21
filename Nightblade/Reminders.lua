-- Reminders. Each watched spell has a level:
--   "lancer": its icon fills the centre slot while it is ready and usable,
--             only in combat and never while stealthed (no opener suggestion
--             until a rotation exists);
--   "savoir": a small icon pops above the centre for 3 s when it comes back;
--   "off".
-- Interrupt alert (its own setting, db.interruptAlert, independent of the
-- reminders and of the centre slot's mode): while a hostile target casts
-- something not known to be uninterruptible, a bubble shows Kick if ready,
-- else Gouge, else Kidney Shot (with at least one combo point); none ready: a
-- dimmed triple icon until one comes back before the cast ends.
-- db.interruptPlace: "dessus" = above the slot (its own component);
-- "case" = in the slot, in place of the suggestion (the triple icon stays
-- above: nothing to cast, so the suggestion keeps the slot).
local ADDON, ns = ...
local R = {}
ns.modules.Reminders = R

local Call, IsSecret, Bool, Num = ns.Call, ns.IsSecret, ns.Bool, ns.Num
local L = ns.L
R.INTERRUPTS = { "kick", "gouge", "kidney" }      -- priority order
local TRIPLE_ORDER = { "gouge", "kick", "kidney" } -- left to right in the "nothing ready" icon
local C = ns.modules.Console

local ORDER = ns.COOLDOWN_ORDER         -- Kick first: it outranks everything in the slot
local layers = {}
R.layers = layers
local POP_SIZE, POP_GAP, POP_TIME, POP_FADE = 32, 5, 3, 0.5
local MAX_POPS = 4
local POP_LABEL_GAP = 8
local popFrames, popKeys, popStart, popCount = {}, {}, {}, 0
local popLabel, popDriver
local testUntil

local function build()
    local core = C.core
    local COL = C.COLORS
    local n = #ORDER
    for i, key in ipairs(ORDER) do
        local lay = CreateFrame("Frame", nil, core.slot)
        lay:EnableMouse(false)
        lay:SetAllPoints(core.slot)
        lay:SetFrameLevel(core.slot:GetFrameLevel() + 1 + (n - i) * 2)
        lay.inner = CreateFrame("Frame", nil, lay)       -- second alpha level (usable)
        lay.inner:SetAllPoints()
        lay.icon = lay.inner:CreateTexture(nil, "ARTWORK")
        lay.icon:SetPoint("TOPLEFT", 2, -2)
        lay.icon:SetPoint("BOTTOMRIGHT", -2, 2)
        lay.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        local edge = key == "kick" and COL.steel or COL.bone
        C.Border(lay, { edge[1], edge[2], edge[3], 1 })
        lay.name = C.Font(lay, 19, key == "kick" and { 0.663, 0.784, 0.933 } or COL.bone, "CENTER")
        lay.name:SetPoint("BOTTOM", core, "TOP", 0, 8)
        lay:Hide()
        layers[key] = lay
    end
    -- Garrote after Ghostly Strike: its own layer above the attack layers,
    -- with a thin line under the icon draining as the window closes.
    do
        local lay = CreateFrame("Frame", nil, core.slot)
        lay:EnableMouse(false)
        lay:SetAllPoints(core.slot)
        lay:SetFrameLevel(core.slot:GetFrameLevel() + 2 + n * 2)
        lay.inner = CreateFrame("Frame", nil, lay)
        lay.inner:SetAllPoints()
        lay.icon = lay.inner:CreateTexture(nil, "ARTWORK")
        lay.icon:SetPoint("TOPLEFT", 2, -2)
        lay.icon:SetPoint("BOTTOMRIGHT", -2, 2)
        lay.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        C.Border(lay, { COL.bone[1], COL.bone[2], COL.bone[3], 1 })
        lay.name = C.Font(lay, 19, COL.bone, "CENTER")
        lay.name:SetPoint("BOTTOM", core, "TOP", 0, 8)
        lay.drain = lay:CreateTexture(nil, "OVERLAY", nil, 7)
        lay.drain:SetTexture(C.WHITE)
        lay.drain:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3])
        lay.drain:SetHeight(2)
        lay.drain:SetPoint("BOTTOMLEFT", lay, "BOTTOMLEFT", 2, 2)
        lay:SetScript("OnUpdate", function(self)
            local G = ns.modules.Garrote
            local w = (ns.Num(Call(self.GetWidth, self)) or C.SlotSize()) - 4
            local k = G and G.Left() or 0
            self.drain:SetWidth(math.max(0.001, w * k))
            self.drainLeft = k
        end)
        lay:Hide()
        R.garrote = lay
    end
    -- Interrupt bubble above the slot (core.intr, its own component): a
    -- 40 px icon with the spell name above it, a soft halo and a border that
    -- pulse gold -> blood red twice a second (colour / alpha only). When
    -- nothing is ready: the small dimmed trio, no glow.
    local Bub = CreateFrame("Frame", nil, core.intr)
    Bub:EnableMouse(false)
    Bub:SetAllPoints(core.intr)
    Bub.halo = Bub:CreateTexture(nil, "BACKGROUND")
    Bub.halo:SetTexture(C.MEDIA .. "glow-soft")
    Call(Bub.halo.SetBlendMode, Bub.halo, "ADD")
    Bub.halo:SetSize(76, 76)
    Bub.box = C.Icon(Bub, 40, false)
    Bub.box:SetPoint("BOTTOM", core.intr, "BOTTOM", 0, 0)
    Bub.halo:SetPoint("CENTER", Bub.box, "CENTER", 0, 0)
    Bub.baseLevel = Bub:GetFrameLevel()
    Bub.edge = {}
    for i = 1, 4 do Bub.edge[i] = C.Fill(Bub.box, "OVERLAY", COL.gold, 6) end
    Bub.edge[1]:SetPoint("TOPLEFT", Bub.box, "TOPLEFT") Bub.edge[1]:SetPoint("TOPRIGHT", Bub.box, "TOPRIGHT") Bub.edge[1]:SetHeight(2)
    Bub.edge[2]:SetPoint("BOTTOMLEFT", Bub.box, "BOTTOMLEFT") Bub.edge[2]:SetPoint("BOTTOMRIGHT", Bub.box, "BOTTOMRIGHT") Bub.edge[2]:SetHeight(2)
    Bub.edge[3]:SetPoint("TOPLEFT", Bub.box, "TOPLEFT") Bub.edge[3]:SetPoint("BOTTOMLEFT", Bub.box, "BOTTOMLEFT") Bub.edge[3]:SetWidth(2)
    Bub.edge[4]:SetPoint("TOPRIGHT", Bub.box, "TOPRIGHT") Bub.edge[4]:SetPoint("BOTTOMRIGHT", Bub.box, "BOTTOMRIGHT") Bub.edge[4]:SetWidth(2)
    Bub.nameSmall = C.Font(Bub, 12, COL.gold, "CENTER", "OUTLINE")
    Bub.nameSmall:SetPoint("BOTTOM", Bub.box, "TOP", 0, 5)
    Bub.nameBig = C.Font(Bub, 19, COL.gold, "CENTER")        -- in the slot: where the suggestions' names sit
    Bub.nameBig:SetPoint("BOTTOM", core, "TOP", 0, 8)
    Bub.nameBig:Hide()
    Bub.name = Bub.nameSmall
    Bub.trio = CreateFrame("Frame", nil, Bub)
    Bub.trio:SetSize(68, 24)
    Bub.trio:SetPoint("BOTTOM", core.intr, "BOTTOM", 0, 8)
    Bub.trio.icons = {}
    for i = 1, 3 do
        local ic = C.Icon(Bub.trio, 20, false)
        Call(ic.icon.SetDesaturated, ic.icon, true)
        ic:SetAlpha(0.45)                     -- dimmed: "not available"
        ic:Hide()
        Bub.trio.icons[i] = ic
    end
    Bub:Hide()
    Bub:SetScript("OnUpdate", function(self) R.Pulse(self) end)
    R.bubble = Bub
    popLabel = C.Font(core.pops, 11, COL.bone, "LEFT")
    popLabel:SetText(L["READY"])
    popLabel:SetPoint("LEFT", core.pops, "LEFT", 0, 0)
    popLabel:Hide()
    R.popLabel = popLabel
    R.popFrames = popFrames
    for i = 1, MAX_POPS do
        local p = C.Icon(core.pops, POP_SIZE, false)
        C.BorderColor(p, COL.bone[1], COL.bone[2], COL.bone[3], 1)
        p:Hide()
        popFrames[i] = p
    end
    popDriver = CreateFrame("Frame", nil, core)
    popDriver:Hide()
    popDriver:SetScript("OnUpdate", R.PopTick)
end
table.insert(ns.builders, build)

local function refreshTextures()
    for _, key in ipairs(ORDER) do
        local lay, id = layers[key], ns.SPELLS[key].known
        if lay and id then
            lay.icon:SetTexture(ns.SpellTexture(id) or 134400)
            lay.name:SetText(ns.SpellName(id) or "")
        end
    end
    do
        local lay, id = R.garrote, ns.SPELLS.garrote.known
        if lay and id then
            lay.icon:SetTexture(ns.SpellTexture(id) or 134400)
            lay.name:SetText(ns.SpellName(id) or "")
        end
    end
    -- Trio: known interrupts only, packed and centred.
    local T = R.bubble and R.bubble.trio
    if T then
        local list = {}
        for _, key in ipairs(TRIPLE_ORDER) do
            if ns.SPELLS[key].known then list[#list + 1] = key end
        end
        local size, gap = 20, 2
        local w = #list * size + math.max(0, #list - 1) * gap
        for i = 1, 3 do
            local ic, key = T.icons[i], list[i]
            if key then
                ic.icon:SetTexture(ns.SpellTexture(ns.SPELLS[key].known) or 134400)
                ic:ClearAllPoints()
                ic:SetPoint("LEFT", T, "CENTER", -w / 2 + (i - 1) * (size + gap), 0)
                ic:Show()
            else
                ic:Hide()
            end
        end
        T.count = #list
    end
end

-- Urgency pulse: gold -> blood red, twice a second (colour / alpha only).
R.PULSE_HZ = 2
local GOLD, BLOOD = { 0.89, 0.741, 0.357 }, { 0.863, 0.329, 0.259 }
function R.Pulse(b)
    if not b.urgent then return end
    local k = (1 - math.cos(GetTime() * R.PULSE_HZ * 2 * math.pi)) / 2
    local r, g, bl = GOLD[1] + (BLOOD[1] - GOLD[1]) * k, GOLD[2] + (BLOOD[2] - GOLD[2]) * k, GOLD[3] + (BLOOD[3] - GOLD[3]) * k
    for i = 1, 4 do b.edge[i]:SetVertexColor(r, g, bl, 1) end
    b.halo:SetVertexColor(r, g, bl, 1)
    b.halo:SetAlpha(0.5 + 0.3 * k)
    b.name:SetTextColor(0.965 + (1 - 0.965) * k, 0.886 - 0.188 * k, 0.627 + 0.008 * k, 1)
    b.phase = k
end

local function level(key)
    return ns.db.reminders[key] or "off"
end

local function usableAlpha(lay, id)
    local fn = (C_Spell and C_Spell.IsSpellUsable) or IsUsableSpell
    local usable = Call(fn, id)
    if IsSecret(usable) then
        if not (lay.inner.SetAlphaFromBoolean and pcall(lay.inner.SetAlphaFromBoolean, lay.inner, usable, 1, 0.4)) then
            lay.inner:SetAlpha(1)
        end
    else
        lay.inner:SetAlpha(usable and 1 or 0.4)
    end
end

local function inCombat()
    return ns.InCombat() or Bool(Call(UnitAffectingCombat, "player")) == true
end
local function stealthed()
    return Bool(Call(IsStealthed)) == true
end

-- Ready, known and usable (IsSpellUsable is readable in combat; a hidden
-- answer counts as usable). Kick: an unknown cooldown state counts as ready.
local function available(key)
    local id = ns.SPELLS[key].known
    if not id then return false end
    local cooling = ns.cd[key] and ns.cd[key].cooling
    if not (cooling == false or (key == "kick" and cooling == nil)) then return false end
    local fn = (C_Spell and C_Spell.IsSpellUsable) or IsUsableSpell
    local usable = Call(fn, id)
    if not IsSecret(usable) and not usable then return false end
    if key == "kidney" then
        local cp = Num(Call(GetComboPoints, "player", "target"))
        if not (cp and cp > 0) then return false end
    end
    return true
end
R.Available = available

-- Interrupt choice while the hostile target casts something that may be
-- interrupted: a spell key, "none" (nothing ready: triple icon), or nil (no
-- interrupt situation). Also read by the cast bar's tag.
function R.InterruptChoice()
    if ns.db.interruptAlert == false then return nil end
    if not (ns.cast and ns.cast.active) then return nil end
    local n = ns.cast.notInt
    if not IsSecret(n) and n then return nil end
    if not ns.HostileTarget() or stealthed() then return nil end
    local anyKnown = false
    for _, key in ipairs(R.INTERRUPTS) do
        if ns.SPELLS[key].known then
            anyKnown = true
            if available(key) then return key end
        end
    end
    if not anyKnown then return nil end
    return "none"
end

-- notInterruptible hidden: the game sets the opacity (0 when true).
local function gate(lay)
    local n = ns.cast.notInt
    if IsSecret(n) then
        return lay.SetAlphaFromBoolean and pcall(lay.SetAlphaFromBoolean, lay, n, 0, 1)
    end
    lay:SetAlpha(1)
    return true
end

-- Where the bubble is drawn: above the slot (core.intr, 40 px) or in the
-- slot itself (slot-sized, over the rotation and reminder layers, under the
-- "Eviscerate kills" suggestion).
function R.PlaceBubble(inSlot)
    local b, core = R.bubble, C.core
    inSlot = inSlot and true or false
    b.inSlot = inSlot
    b.box:ClearAllPoints()
    if inSlot then
        local s = C.SlotSize()
        b.box:SetSize(s, s)
        b.box:SetPoint("CENTER", core.slot, "CENTER", 0, 0)
        b.halo:SetSize(s * 1.9, s * 1.9)
        b:SetFrameLevel(core.slot:GetFrameLevel() + 50)
    else
        b.box:SetSize(40, 40)
        b.box:SetPoint("BOTTOM", core.intr, "BOTTOM", 0, 0)
        b.halo:SetSize(76, 76)
        b:SetFrameLevel(b.baseLevel)
    end
    local name = inSlot and b.nameBig or b.nameSmall
    if b.name ~= name then b.name:SetText("") b.name:Hide() end
    b.name = name
    name:Show()
end

-- The "READY" pops step aside while the bubble stands above the slot.
local function bubbleState(shown, inSlot)
    R.bubbleShown = shown or nil
    R.bubbleInSlot = (shown and inSlot) and true or false
    local aside = (shown and not inSlot) and true or false
    if aside ~= R.popsAside then
        R.popsAside = aside
        C.PlacePops(aside)
    end
end

-- The names of the slot's suggestions give way to a bubble standing above.
local function namesFree()
    return not (R.bubbleShown and not R.bubbleInSlot)
end

-- The slot with a suggestion in it. While the bubble is drawn in the slot
-- the two take turns on the cast's "cannot be interrupted" flag: the game
-- sets the opacity when that flag is hidden.
local function slotAlpha(visible)
    local slot = C.core.slot
    if visible and R.bubbleInSlot then
        local n = ns.cast and ns.cast.notInt
        if IsSecret(n) and slot.SetAlphaFromBoolean and pcall(slot.SetAlphaFromBoolean, slot, n, 1, 0) then return end
        slot:SetAlpha(0)
        return
    end
    slot:SetAlpha(visible and 1 or 0)
end

-- The interrupt bubble: a spell key, "none" (dimmed trio) or nil (hidden).
function R.ShowBubble(choice)
    local b = R.bubble
    if not b then return end
    local id = choice and choice ~= "none" and ns.SPELLS[choice].known
    local inSlot = id and ns.db.interruptPlace == "case"
    local shown = false
    if id and gate(b) then
        R.PlaceBubble(inSlot)
        b.key = choice
        b.box.icon:SetTexture(ns.SpellTexture(id) or 134400)
        Call(b.box.icon.SetDesaturated, b.box.icon, false)
        b.box:Show()
        b.name:SetText(ns.SpellName(id) or "")
        b.halo:Show()
        for i = 1, 4 do b.edge[i]:Show() end
        b.trio:Hide()
        b.urgent = true
        R.Pulse(b)
        shown = true
    elseif choice == "none" and b.trio.count and b.trio.count > 0 and gate(b) then
        R.PlaceBubble(false)
        inSlot = false
        b.key = "none"
        b.box:Hide()
        b.name:SetText("")
        b.halo:Hide()
        b.trio:Show()
        b.urgent = false
        shown = true
    end
    if shown then b:Show() else b.key = nil b.urgent = false b:Hide() end
    bubbleState(shown, inSlot)
end

-- Preview / edit mode: a sample Kick bubble.
function R.SetBubbleTest(on)
    local b = R.bubble
    if not b then return end
    if on then
        local id = ns.SPELLS.kick.known or ns.SPELLS.kick.ids[1]
        local inSlot = ns.db.interruptPlace == "case"
        R.PlaceBubble(inSlot)
        b.key = "kick"
        b.box.icon:SetTexture(ns.SpellTexture(id) or 134400)
        b.box:Show() b.halo:Show() b.trio:Hide()
        for i = 1, 4 do b.edge[i]:Show() end
        b.name:SetText(ns.SpellName(id) or L["Kick"])
        b:SetAlpha(1)
        b.urgent = true
        b:Show()
        bubbleState(true, inSlot)
        if inSlot then C.core.slot:SetAlpha(0) end       -- the sample stands in for the suggestion
    else
        R.ShowBubble(nil)
        if not testUntil then R.UpdateSlot() end         -- the slot gets its suggestion back
    end
end

-- The slot keeps the attack suggestion; the interrupt is in its bubble
-- (above the slot, or in it: db.interruptPlace), whatever the slot's mode.
function R.UpdateSlot()
    if not layers.kick then return end
    if ns.db.advice == "aucun" then
        for _, key in ipairs(ORDER) do layers[key]:Hide() end
        R.garrote:Hide()
        if ns.modules.RotationUI then ns.modules.RotationUI.Show(nil) end
        C.core.slot:SetAlpha(0)
        if testUntil then return end
        R.interrupt = R.InterruptChoice()
        R.ShowBubble(R.interrupt)
        return
    end
    if testUntil then return end
    local covered = false
    local choice = R.InterruptChoice()
    R.interrupt = choice
    R.ShowBubble(choice)
    -- Rotation mode: the rotation owns the slot (next action only).
    local Rot, RU = ns.modules.Rotation, ns.modules.RotationUI
    if Rot and RU then
        local cur = Rot.Next()
        if Rot.Owns() then
            for _, key in ipairs(ORDER) do layers[key]:Hide() end
            R.garrote:Hide()
            local on = RU.Show(cur, not covered and namesFree())
            R.rotationShown = on
            slotAlpha(covered or on)
            return
        end
        RU.Show(nil)
        R.rotationShown = false
    end
    -- Ordinary reminders: in combat only, never while stealthed.
    local allowed = ns.HostileTarget() and inCombat() and not stealthed()
    local shown = false
    -- Garrote in Ghostly Strike's window outranks the other attack suggestions.
    local G, gid = ns.modules.Garrote, ns.SPELLS.garrote.known
    if allowed and gid and G and G.Active() and level("garrote") == "lancer" then
        local lay = R.garrote
        lay:SetAlpha(1)
        usableAlpha(lay, gid)
        lay.name:SetShown(not covered and namesFree())
        lay:Show()
        shown = true
    else
        R.garrote:Hide()
    end
    for _, key in ipairs(ORDER) do
        local lay, id = layers[key], ns.SPELLS[key].known
        local show = not shown and allowed and key ~= "kick" and id and level(key) == "lancer"
            and ns.cd[key].cooling == false
        if show then
            lay:SetAlpha(1)
            usableAlpha(lay, id)
            lay.name:SetShown(not covered and namesFree())   -- a bubble above: its name sits there
            lay:Show()
            shown = true
        else
            lay:Hide()
        end
    end
    -- No suggestion: the slot (background, border) disappears entirely.
    -- Alpha only, so this stays safe in combat.
    slotAlpha(covered or shown)
end

---------------------------------------------------------------------------
-- "Ready" pops
---------------------------------------------------------------------------
local function packPops()
    -- The label is written when shown (language) and the icons start after
    -- its real width plus a gap: "READY" is wider than "PRÊT".
    popLabel:SetText(L["READY"])
    local w = popLabel:GetStringWidth()
    if type(w) ~= "number" or w <= 0 then w = 28 end
    local x = math.floor(w + 0.5) + POP_LABEL_GAP
    for i = 1, MAX_POPS do
        local p = popFrames[i]
        if i <= popCount then
            local id = ns.SPELLS[popKeys[i]].known
            p.icon:SetTexture(ns.SpellTexture(id) or 134400)
            p:ClearAllPoints()
            p:SetPoint("LEFT", C.core.pops, "LEFT", x, 0)
            p:Show()
            x = x + POP_SIZE + POP_GAP
        else
            p:Hide()
        end
    end
    C.core.pops:SetWidth(math.max(x - POP_GAP, 1))
    popLabel:SetShown(popCount > 0)
    popDriver:SetShown(popCount > 0)
end

local function removePop(i)
    for j = i, popCount - 1 do
        popKeys[j], popStart[j] = popKeys[j + 1], popStart[j + 1]
    end
    popKeys[popCount], popStart[popCount] = nil, nil
    popCount = popCount - 1
end

function R.Pop(key)
    if not popDriver then return end
    for i = 1, popCount do
        if popKeys[i] == key then removePop(i) break end
    end
    if popCount >= MAX_POPS then removePop(1) end
    popCount = popCount + 1
    popKeys[popCount], popStart[popCount] = key, GetTime()
    packPops()
end

function R.PopTick()
    local now, changed = GetTime(), false
    local i = 1
    while i <= popCount do
        local age = now - popStart[i]
        if age >= POP_TIME then
            removePop(i)
            changed = true
        else
            local a = age > POP_TIME - POP_FADE and (POP_TIME - age) / POP_FADE or 1
            popFrames[i]:SetAlpha(a)
            i = i + 1
        end
    end
    if changed then packPops() end
end

ns.Listen("COOLDOWN_READY", function(_, key)
    if ns.db.advice == "aucun" then return end
    local lv = level(key)
    if lv == "savoir" or (key == "kick" and lv == "lancer") then R.Pop(key) end
end)

---------------------------------------------------------------------------
-- Test display
---------------------------------------------------------------------------
function R.SetTest(on, duration)
    if not layers.kick then return end
    if not on then
        testUntil = nil
        R.UpdateSlot()
        return
    end
    testUntil = GetTime() + (duration or 10)
    R.ShowBubble(nil)
    R.garrote:Hide()
    local shown = false
    for _, key in ipairs(ORDER) do
        local lay = layers[key]
        if not shown and level(key) == "lancer" and key ~= "kick" then
            local id = ns.SPELLS[key].known or ns.SPELLS[key].ids[1]
            lay.icon:SetTexture(ns.SpellTexture(id) or 134400)
            lay.name:SetText(ns.SpellName(id) or key)
            lay:SetAlpha(1) lay.inner:SetAlpha(1) lay.name:Show() lay:Show()
            shown = true
        else
            lay:Hide()
        end
    end
    C.core.slot:SetAlpha(shown and 1 or 0)
    if ns.db.advice ~= "aucun" then
        for _, key in ipairs(ORDER) do
            if level(key) == "savoir" and ns.SPELLS[key].known then R.Pop(key) end
        end
    end
end

ns.Listen("BUILT", function() refreshTextures() R.UpdateSlot() end)
ns.Listen("SPELLS_RESOLVED", function() if ns.built then refreshTextures() R.UpdateSlot() end end)
ns.Listen("CAST_CHANGED", function() R.UpdateSlot() end)
ns.Listen("LAYOUT", function() R.UpdateSlot() end)
ns.On("PLAYER_TARGET_CHANGED", function() if ns.built then R.UpdateSlot() end end)
ns.OnTick(function()
    if testUntil and GetTime() > testUntil then R.SetTest(false) end
    R.UpdateSlot()
end)
