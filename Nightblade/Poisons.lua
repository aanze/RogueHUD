-- Weapon poisons: one 32 px slot per weapon (I main hand, II off hand).
-- States: "on" (poison icon, time left, sweep, green border), "soon" (under
-- 5 min: amber, breathing), "empty" (engraved blade glyph, dashed green
-- outline breathing, small drop: click applies the last poison), "nobag"
-- (darker blade, grey drop, nothing to click), "unknown" (game hides the
-- answer: last look kept).
--
-- Applying: secure buttons (SecureActionButtonTemplate) with a macro
-- "/use [nocombat] item:<id>" then "/use [nocombat] 16|17" (using an item that
-- targets an item, then the inventory slot, is how the game applies a
-- poison; SecureTemplates' "target-slot" does the same after a spell). The
-- [nocombat] condition makes them inert in combat; attributes are only set
-- out of combat. Plain click: only when missing or ending soon (no "replace
-- the enchantment?" question otherwise); Shift-click forces it.
--
-- Which poison is on which hand: GetWeaponEnchantInfo gives, per hand, has /
-- time left (ms) / charges / enchant id but not the item. 1.4.4: the poison
-- is read on the weapon's own tooltip (its enchant line carries the poison's
-- name) and the link enchant id -> item is kept from that. Where the tooltip
-- cannot be read, the link learned before is used (NightbladeDB.poisons):
-- our own clicks, and a poison count dropping in the bags while a hand's
-- enchant is applied. Until 1.4.3 only that pairing existed, by time alone:
-- a real journal shows enchant 627 (Deadly Poison IV, on the weapon for
-- 19 minutes) linked to Wound Poison IV, whose icon the slot then showed.
local ADDON, ns = ...
local P = {}
ns.modules.Poisons = P

local Call, IsSecret, Num, Bool = ns.Call, ns.IsSecret, ns.Num, ns.Bool
local L = ns.L
local C = ns.modules.Console
local COL = C.COLORS

P.SIZE, P.GAP = 32, 6
P.SOON = 300                      -- seconds: "ending soon"
P.STANDARD_DUR = 1800             -- a fresh poison: 30 min (1 789 478 ms seen in game)
P.HANDS = { { key = "mh", slot = 16, mark = "I", glyph = "blade-mh" }, { key = "oh", slot = 17, mark = "II", glyph = "blade-oh" } }

-- Rogue poison items on WoW Forever, by family, lowest rank first
-- (item ids as used by RoguecraftForever / RogueResources).
P.FAMILIES = {
    { key = "instant",  6947, 6949, 6950, 8926, 8927, 8928 },
    { key = "deadly",   2892, 2893, 8984, 8985, 20844, 22053, 22054 },
    { key = "crippling", 3775, 3776 },
    { key = "mind",     5237, 6951, 9186 },
    { key = "wound",    10918, 10920, 10921, 10922 },
}
-- English family names (French in Locales\fr_misc.lua), for the poison's
-- name when the client speaks another language than the addon (1.0.1).
P.FAMILY_NAMES = { instant = "Instant Poison", deadly = "Deadly Poison", crippling = "Crippling Poison",
                   mind = "Mind-numbing Poison", wound = "Wound Poison" }
local ROMAN = { "", " II", " III", " IV", " V", " VI", " VII" }
P.FAMILY_OF, P.ALL = {}, {}
for _, f in ipairs(P.FAMILIES) do
    for _, id in ipairs(f) do P.FAMILY_OF[id] = f P.ALL[#P.ALL + 1] = id end
end
local GREEN = { 0.486, 0.784, 0.463 }
local AMBER = { 0.91, 0.667, 0.329 }

local function store()
    local db = NightbladeDB
    if type(db.poisons) ~= "table" then db.poisons = {} end
    local p = db.poisons
    if type(p.known) ~= "table" then p.known = {} end   -- enchant id -> item id
    if type(p.dur) ~= "table" then p.dur = {} end       -- hand -> full length seen (s)
    for k, v in pairs(p.dur) do                         -- repair values saved by 0.5.0 (bad tooltip read)
        if type(v) ~= "number" or v <= 0 or v > 7200 then p.dur[k] = nil end
    end
    return p
end
P.Store = store

local function count(id)
    local fn = (C_Item and C_Item.GetItemCount) or GetItemCount
    return Num(Call(fn, id)) or 0
end
P.Count = count

-- The item to use for a hand: the remembered one if carried, else the
-- highest rank of its family that is carried, else nil.
function P.ItemFor(hand)
    local want = store()[hand]
    if not want then return nil end
    if count(want) > 0 then return want end
    local fam = P.FAMILY_OF[want]
    if fam then
        for i = #fam, 1, -1 do if count(fam[i]) > 0 then return fam[i] end end
    end
    return nil
end

-- Poisons in the bags (for the picker), highest rank of each family.
function P.Carried()
    local out = {}
    for _, fam in ipairs(P.FAMILIES) do
        for i = #fam, 1, -1 do
            if count(fam[i]) > 0 then out[#out + 1] = fam[i] break end
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Weapon enchant reading (classic layout: 4 values per hand)
---------------------------------------------------------------------------
-- The weapon's tooltip time ("Instant Poison VI (29 min) (98 charges)"),
-- read with the game's own ITEM_ENCHANT_TIME_LEFT_* formats: seconds or nil.
-- Used to check GetWeaponEnchantInfo's unit (documented as milliseconds).
local timeFormats
local function buildFormats()
    timeFormats = {}
    -- Hours last: its plural token makes a loose pattern that would also match "(53 min)".
    for _, f in ipairs({ { "ITEM_ENCHANT_TIME_LEFT_MIN", 60 }, { "ITEM_ENCHANT_TIME_LEFT_SEC", 1 },
                         { "ITEM_ENCHANT_TIME_LEFT_HOURS", 3600 } }) do
        local fmt = _G[f[1]]
        if type(fmt) == "string" and fmt:find("%%d") then
            local p = fmt:gsub("|4[^;]*;", "\1"):gsub("%%%d?%$?s", "\2"):gsub("%%%d?%$?d", "\3")
            p = p:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
            p = p:gsub("\1", ".-"):gsub("\2", ".-"):gsub("\3", "(%%d+)")
            timeFormats[#timeFormats + 1] = { pat = p, mult = f[2] }
        end
    end
end
function P.TooltipSeconds(slot)
    if not (C_TooltipInfo and C_TooltipInfo.GetInventoryItem) then return nil end
    local data = Call(C_TooltipInfo.GetInventoryItem, "player", slot)
    if IsSecret(data) or type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
    if not timeFormats then buildFormats() end
    for _, l in ipairs(data.lines) do
        local t = ns.Str(l.leftText)
        if t then
            for _, f in ipairs(timeFormats) do
                local n = t:match(f.pat)
                if n then return tonumber(n) * f.mult end
            end
        end
    end
    return nil
end

-- Returns { mh = { has, left (s), id, raw }, oh = ... } or nil when hidden.
-- GetWeaponEnchantInfo: has, time left in MILLISECONDS, charges, enchant id
-- per hand; the tooltip's own time wins when the two disagree by more than
-- a minute (the raw value is kept for the diagnostics).
function P.Read()
    local r = { pcall(GetWeaponEnchantInfo) }
    if not r[1] then return nil end
    local out = {}
    for i, h in ipairs(P.HANDS) do
        local base = (i - 1) * 4 + 2
        local has, ms, id = r[base], r[base + 1], r[base + 3]
        if IsSecret(has) then return nil end
        local raw = Num(ms)
        local left = raw and raw / 1000 or nil
        if has then
            local tip = P.TooltipSeconds(h.slot)
            -- The game's own time is the reference (milliseconds, confirmed in
            -- game: 1789478 for a fresh 30 min poison). Just after applying it
            -- reads 0 for a moment: only then the tooltip is used, if plausible
            -- (a loose match once gave 900000 s).
            if not left or left <= 0 then
                left = (tip and tip > 0 and tip <= P.MAX_LEFT) and tip or nil
            end
        end
        out[h.key] = { has = has and true or false, left = left, id = Num(id), raw = raw }
    end
    P.lastRead = out
    return out
end

P.MAX_LEFT = 7200                       -- no weapon poison lasts longer than this (s)
local pendingUse, pendingHand          -- { id, at } / { hand, id, at }

-- The names a poison item may bear on a weapon's tooltip: the game's own
-- item name, and family + rank in English and in the addon's language.
local asked, namesOf = {}, {}
function P.NamesOf(id)
    if namesOf[id] then return namesOf[id] end
    local out = {}
    local name = ns.Str(Call(C_Item and C_Item.GetItemNameByID, id))
    if name and name ~= "" then
        out[#out + 1] = name
        namesOf[id] = out                -- complete: kept (the language cannot change without a reload)
    elseif not asked[id] then
        asked[id] = true                 -- not in the client's cache yet: ask for it, once
        Call(C_Item and C_Item.RequestLoadItemDataByID, id)
    end
    local f = P.FAMILY_OF[id]
    local base = f and P.FAMILY_NAMES[f.key]
    if base then
        for rank, x in ipairs(f) do
            if x == id then
                out[#out + 1] = base .. (ROMAN[rank] or "")
                local loc = ns.L[base]
                if type(loc) == "string" and loc ~= base then out[#out + 1] = loc .. (ROMAN[rank] or "") end
            end
        end
    end
    return out
end

-- The poison on a weapon, read on its tooltip ("Deadly Poison IV (12 min)
-- (163 charges)"): the item id, or nil (no poison there, or the tooltip is
-- hidden). The longest name wins and a name followed by a rank numeral is
-- not taken ("Deadly Poison" is inside "Deadly Poison IV").
function P.OnWeapon(slot)
    if not (C_TooltipInfo and C_TooltipInfo.GetInventoryItem) then return nil end
    local data = Call(C_TooltipInfo.GetInventoryItem, "player", slot)
    if IsSecret(data) or type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
    local best, bestLen = nil, 0
    for _, l in ipairs(data.lines) do
        local t = ns.Str(l.leftText)
        if t then
            for _, id in ipairs(P.ALL) do
                for _, name in ipairs(P.NamesOf(id)) do
                    local _, stop = t:find(name, 1, true)
                    if stop and #name > bestLen and not t:sub(stop + 1):match("^%s*[IVX]") then best, bestLen = id, #name end
                end
            end
        end
    end
    return best
end

-- The item for the enchant on a hand: read on the weapon (and the link
-- enchant id -> item is set right from it), else the link kept.
function P.ItemOn(h, e)
    local p = store()
    local on = P.OnWeapon(h.slot)
    if on and e.id then p.known[e.id] = on end
    return on or (e.id and p.known[e.id]) or nil
end

-- Is the enchant on this hand a poison? A poison's name on the weapon's
-- tooltip, a known enchant id, or a poison we applied a moment ago.
function P.IsPoison(h, e)
    if P.ItemOn(h, e) then return true end
    if pendingUse and GetTime() - pendingUse.at <= P.LEARN_WINDOW then return true end
    return false
end

---------------------------------------------------------------------------
-- Learning which poison went on which hand
---------------------------------------------------------------------------
local lastRead, lastCounts = nil, {}
P.LEARN_WINDOW = 5
P.appliedAt = {}                        -- hand -> when an application was seen on it

local function snapshotCounts()
    local t = {}
    for _, id in ipairs(P.ALL) do t[id] = count(id) end
    return t
end

local function learn(hand, itemID, enchantID)
    local p = store()
    p[hand] = itemID
    if enchantID then p.known[enchantID] = itemID end
end
P.Learn = learn

local function tryLearn(now)
    if pendingUse and pendingHand and math.abs(pendingUse.at - pendingHand.at) <= P.LEARN_WINDOW then
        learn(pendingHand.hand, pendingUse.id, pendingHand.id)
        pendingUse, pendingHand = nil, nil
    end
end

function P.Observe()
    local now = GetTime()
    local counts = snapshotCounts()
    for id, n in pairs(counts) do
        if lastCounts[id] and n < lastCounts[id] then pendingUse = { id = id, at = now } end
    end
    lastCounts = counts
    local cur = P.Read()
    if cur then
        for _, h in ipairs(P.HANDS) do
            local a, b = lastRead and lastRead[h.key], cur[h.key]
            if b.has then
                local fresh = not (a and a.has)
                    or (a.left and b.left and b.left > a.left + 60)
                    or (a.id ~= b.id)
                -- An application seen on this hand: it was read before, and it
                -- was bare, or its time jumped up, or its enchant changed (both
                -- ids read: an id hidden for a moment is not a change, and the
                -- first read after a login is not an application; 1.4.4).
                local seen = a and (not a.has or (a.left and b.left and b.left > a.left + 60)
                    or (a.id and b.id and a.id ~= b.id)) or false
                local on = P.OnWeapon(h.slot)
                if on and b.id then store().known[b.id] = on end
                if seen then P.appliedAt[h.key] = now end
                if on and P.appliedAt[h.key] and now - P.appliedAt[h.key] <= P.LEARN_WINDOW then
                    -- Read on the weapon: that is the poison of this hand now.
                    learn(h.key, on, b.id)
                    P.appliedAt[h.key] = nil
                    if pendingHand and pendingHand.hand == h.key then pendingHand = nil end
                    if pendingUse and pendingUse.id == on then pendingUse = nil end
                elseif seen then
                    pendingHand = { hand = h.key, id = b.id, at = now }
                end
                -- Full length: the largest time left seen right after an application.
                local p = store()
                -- Full length: only from an application we just saw (our own
                -- click within the learning window, or the time jumping up);
                -- a poison found half used at login must not teach a short length.
                local applied = (pendingUse and now - pendingUse.at <= P.LEARN_WINDOW)
                    or (a and a.has and a.left and b.left and b.left > a.left + 60)
                if b.left and P.IsPoison(h, b) and applied and (not p.dur[h.key] or fresh or b.left > p.dur[h.key]) then
                    p.dur[h.key] = b.left
                end
                -- A known enchant on a hand without history fills it in.
                if b.id and p.known[b.id] and not p[h.key] then p[h.key] = p.known[b.id] end
            end
        end
        lastRead = cur
    end
    tryLearn(now)
end

---------------------------------------------------------------------------
-- Widget
---------------------------------------------------------------------------
local box, slots, nextBtn, picker
P.slots = {}

local function media(name) return C.MEDIA .. name end

local function makeSlot(h)
    local name = h.key == "mh" and "NightbladePoisonMH" or "NightbladePoisonOH"
    local b = CreateFrame("Button", name, box, "SecureActionButtonTemplate")
    b:SetSize(P.SIZE, P.SIZE)
    Call(b.RegisterForClicks, b, "AnyUp")
    b:SetAttribute("useOnKeyDown", false)
    b.hand = h
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.bg:SetTexture(C.WHITE)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 1, -1)
    b.icon:SetPoint("BOTTOMRIGHT", -1, 1)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.glyph = b:CreateTexture(nil, "ARTWORK", nil, 1)
    b.glyph:SetSize(24, 24)
    b.glyph:SetPoint("CENTER")
    b.glyph:SetTexture(media(h.glyph))
    b.dash = b:CreateTexture(nil, "OVERLAY", nil, 1)
    b.dash:SetAllPoints()
    b.dash:SetTexture(media("dash-border"))
    b.drop = b:CreateTexture(nil, "OVERLAY", nil, 2)
    b.drop:SetSize(11, 11)
    b.drop:SetPoint("BOTTOMRIGHT", -1, 1)
    b.drop:SetTexture(media("drop"))
    b.glow = b:CreateTexture(nil, "BORDER")
    b.glow:SetPoint("TOPLEFT", -6, 6)
    b.glow:SetPoint("BOTTOMRIGHT", 6, -6)
    b.glow:SetTexture(media("glow-soft"))
    Call(b.glow.SetBlendMode, b.glow, "ADD")
    local ok, cd = pcall(CreateFrame, "Cooldown", nil, b, "CooldownFrameTemplate")
    if ok and cd then
        cd:SetAllPoints(b.icon)
        Call(cd.SetDrawEdge, cd, false)
        Call(cd.SetHideCountdownNumbers, cd, true)
        Call(cd.SetSwipeColor, cd, 0.016, 0.02, 0.027, 0.5)
        b.cd = cd
    end
    b.top = CreateFrame("Frame", nil, b)
    b.top:SetAllPoints()
    b.top:SetFrameLevel((Num(Call(b.GetFrameLevel, b)) or 1) + 3)
    b.time = C.Font(b.top, 10, COL.bone, "RIGHT", "OUTLINE")
    b.time:SetPoint("BOTTOMRIGHT", -2, 1)
    b.mark = C.Font(b.top, 9, { 0.922, 0.902, 0.863 }, "LEFT", "OUTLINE")
    b.mark:SetAlpha(0.55)
    b.mark:SetPoint("TOPLEFT", 3, -1)
    b.mark:SetText(h.mark)
    C.Border(b, { 1, 1, 1, 0.18 })
    b.sheen = b:CreateTexture(nil, "OVERLAY", nil, 3)
    b.sheen:SetTexture(C.WHITE)
    b.sheen:SetPoint("TOPLEFT", 1, -1) b.sheen:SetPoint("TOPRIGHT", -1, -1)
    b.sheen:SetHeight(1)
    b.sheen:SetVertexColor(1, 1, 1, 0.14)
    -- Learning from our own click; picker on first use.
    b:HookScript("PreClick", function(self, button) P.PreClick(self, button) end)
    b:SetScript("OnEnter", function(self) P.Tooltip(self) end)
    b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    P.slots[h.key] = b
    return b
end

local function build()
    box = CreateFrame("Frame", "NightbladePoisons", UIParent)
    box:SetSize(P.SIZE, P.SIZE * 2 + P.GAP)
    box:SetFrameStrata("MEDIUM")
    for i, h in ipairs(P.HANDS) do
        local b = makeSlot(h)
        b:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -(i - 1) * (P.SIZE + P.GAP))
    end
    -- Hidden button for the "next missing poison" key binding.
    nextBtn = CreateFrame("Button", "NightbladePoisonNext", UIParent, "SecureActionButtonTemplate")
    Call(nextBtn.RegisterForClicks, nextBtn, "AnyUp")
    nextBtn:SetAttribute("useOnKeyDown", false)
    nextBtn:SetAttribute("type1", "macro")
    nextBtn:SetAttribute("macrotext1", "")
    nextBtn:HookScript("PreClick", function() P.PreClick(nextBtn) end)
    nextBtn:Hide()
    P.box, P.next = box, nextBtn
    C.poisonBox = box
end
table.insert(ns.builders, build)

local function setLook(b, state, item, left)
    local glyphA, dashA = 0, 0
    b.icon:Hide() b.glyph:Hide() b.dash:Hide() b.drop:Hide()
    b.time:SetText("")
    b.bg:SetVertexColor(0.07, 0.08, 0.1, 0.95)
    b.glow:SetAlpha(0)
    b.breathe = nil
    if state == "on" or state == "soon" then
        b.icon:SetTexture(item and Call(C_Item and C_Item.GetItemIconByID, item) or media("vial"))
        b.icon:Show()
        local c = state == "soon" and AMBER or GREEN
        C.BorderColor(b, c[1], c[2], c[3], state == "soon" and 0.9 or 0.45)
        if left then
            local txt = left >= 3600 and string.format("%d h", math.floor(left / 3600))
                or left >= 60 and string.format("%d m", math.floor(left / 60)) or string.format("%d s", math.floor(left))
            b.time:SetText(txt)
            if state == "soon" then b.time:SetTextColor(0.945, 0.749, 0.431, 1) else b.time:SetTextColor(COL.bone[1], COL.bone[2], COL.bone[3], 1) end
        end
        if state == "soon" then
            b.glow:SetVertexColor(AMBER[1], AMBER[2], AMBER[3])   -- colour only: the breathing owns the alpha
            b.breathe = { from = 0, to = 0.45, period = 3.6, tex = b.glow }
        end
        local total = store().dur[b.hand.key] or P.STANDARD_DUR      -- 30 min until an application is seen
        if b.cd and left and total and total > 0 then
            pcall(b.cd.SetCooldown, b.cd, GetTime() - (total - left), total)
        elseif b.cd then b.cd:Clear() end
    elseif state == "empty" then
        b.glyph:Show() b.glyph:SetVertexColor(0.922, 0.902, 0.863, 0.35)
        b.dash:Show() b.dash:SetVertexColor(GREEN[1], GREEN[2], GREEN[3], 0.7)
        b.drop:Show() b.drop:SetVertexColor(GREEN[1], GREEN[2], GREEN[3], 1)
        C.BorderColor(b, 1, 1, 1, 0)
        b.breathe = { from = 0.45, to = 1, period = 2.4, tex = b.dash }
        if b.cd then b.cd:Clear() end
    elseif state == "other" then
        b.glyph:Show() b.glyph:SetVertexColor(0.922, 0.902, 0.863, 0.3)
        C.BorderColor(b, 1, 1, 1, 0.18)
        if b.cd then b.cd:Clear() end
    else -- "nobag"
        b.glyph:Show() b.glyph:SetVertexColor(0.922, 0.902, 0.863, 0.18)
        b.drop:Show() b.drop:SetVertexColor(0.553, 0.569, 0.608, 0.6)
        b.bg:SetVertexColor(0.055, 0.06, 0.075, 0.95)
        C.BorderColor(b, 1, 1, 1, 0.12)
        if b.cd then b.cd:Clear() end
    end
    b.state = state
end

-- Secure attributes for one slot (out of combat only).
local function macroFor(item, slot)
    if not item then return "" end
    return "/use [nocombat] item:" .. item .. "\n/use [nocombat] " .. slot
end

function P.SetAttributes()
    if not box or ns.InCombat() then return false end
    local firstMissing
    for _, h in ipairs(P.HANDS) do
        local b = P.slots[h.key]
        local item = P.ItemFor(h.key)
        local plain = (b.state == "empty" or b.state == "soon") and item or nil
        b:SetAttribute("type1", "macro")
        b:SetAttribute("macrotext1", macroFor(plain, h.slot))
        b:SetAttribute("shift-type1", "macro")
        b:SetAttribute("shift-macrotext1", macroFor(item, h.slot))
        b.item = item
        if plain and not firstMissing then firstMissing = { item = plain, hand = h } end
    end
    nextBtn:SetAttribute("macrotext1", firstMissing and macroFor(firstMissing.item, firstMissing.hand.slot) or "")
    nextBtn.item, nextBtn.hand = firstMissing and firstMissing.item, firstMissing and firstMissing.hand
    return true
end

-- The whole widget.
function P.Update()
    if not box or P.testing then return end
    local enabled = ns.db.poisonsWidget ~= false
    if not ns.InCombat() then box:SetShown(enabled) end
    if not enabled then return end
    local cur = P.Read()
    for _, h in ipairs(P.HANDS) do
        local b = P.slots[h.key]
        local e = cur and cur[h.key]
        if e then
            local state
            if e.has and not P.IsPoison(h, e) then
                -- Some other temporary enchant (the 0.4 session showed ~60 s ones):
                -- no poison icon and no time we do not know to be a poison's.
                state = "other"
            elseif e.has then
                state = (e.left and e.left < P.SOON) and "soon" or "on"
            else
                local item = P.ItemFor(h.key) or (not store()[h.key] and #P.Carried() > 0 and "pick")
                state = item and "empty" or "nobag"
            end
            -- What is on the weapon; the hand's remembered poison only when that is not known.
            local shown = e.has and (P.ItemOn(h, e) or store()[h.key]) or nil
            setLook(b, state, shown, e.left)
        end
    end
    box:SetAlpha(ns.InCombat() and 0.45 or 1)
    P.SetAttributes()
end

-- Breathing (alpha only).
local function breathe()
    if not box then return end
    local t = GetTime()
    for _, b in pairs(P.slots) do
        local br = b.breathe
        if br then
            local k = (math.sin(t * 2 * math.pi / br.period) + 1) / 2
            br.tex:SetAlpha(br.from + (br.to - br.from) * k)
        end
    end
end

---------------------------------------------------------------------------
-- Clicks: learning and the first-use picker
---------------------------------------------------------------------------
function P.PreClick(b, button)
    if ns.InCombat() then return end
    local hand = b.hand
    if b == nextBtn then hand = nextBtn.hand end
    if not hand then return end
    -- Right click on a slot: choose another poison (the choice is applied at once).
    if button == "RightButton" and b ~= nextBtn then
        if picker and picker:IsShown() and picker.hand == hand then P.ClosePicker()
        elseif #P.Carried() > 0 then P.OpenPicker(hand) end
        return
    end
    -- Clicking the slot whose picker is open closes it.
    if picker and picker:IsShown() and picker.hand == hand and b ~= nextBtn then P.ClosePicker() return end
    local item = b.item or (b == nextBtn and nextBtn.item)
    if item then
        ns.modules.BagGuard.Begin("poison")     -- the weapon is given in this same click: keep the bags shut
        pendingUse = { id = item, at = GetTime() }
        store()[hand.key] = item
        return
    end
    -- No history: choose one of the poisons in the bags.
    if not store()[hand.key] and #P.Carried() > 0 then P.OpenPicker(hand) end
end

---------------------------------------------------------------------------
-- Picker: opaque panel above the HUD widgets, opened on the free side of the
-- widget group (never over the poison slots or the lockpick button).
-- Closes on: the same slot again, right click, Escape, a click outside,
-- the other slot's picker, combat start, the "×" button, 8 s idle.
---------------------------------------------------------------------------
P.PICKER_IDLE = 8
P.PICKER_GAP = 8
local catcher

function P.ClosePicker()
    if not picker then return end
    if ns.InCombat() then picker:SetAlpha(0) return end     -- holds secure buttons: alpha only in combat
    picker:Hide()
    if catcher then catcher:Hide() end
end

local function touch() if picker then picker.lastTouch = GetTime() end end

local function makePicker()
    local W = ns.modules.Widgets
    picker = W.Panel(UIParent, "NightbladePoisonPicker")
    picker.bg:SetVertexColor(0.035, 0.043, 0.059) picker.bg:SetAlpha(1)     -- fully opaque
    picker:SetFrameStrata("DIALOG")
    picker:SetFrameLevel(60)
    Call(picker.SetToplevel, picker, true)
    Call(picker.SetClampedToScreen, picker, true)
    Call(picker.EnableMouse, picker, true)
    picker:SetScript("OnMouseUp", function(_, button) if button == "RightButton" then P.ClosePicker() else touch() end end)
    picker:SetScript("OnEnter", touch)
    picker:SetScript("OnUpdate", function(self)
        if self.lastTouch and GetTime() - self.lastTouch > P.PICKER_IDLE then P.ClosePicker() end
    end)
    picker:SetScript("OnHide", function() if catcher and not ns.InCombat() then catcher:Hide() end end)
    picker.title = W.Label(picker, "", 11, COL.gold)
    picker.title:SetPoint("TOPLEFT", 6, -5)
    picker.close = W.Button(picker, "×", 16, 16, function() P.ClosePicker() end)
    picker.close:SetPoint("TOPRIGHT", -3, -3)
    picker.buttons = {}
    -- Escape closes it (the game hides shown frames listed here; nothing is
    -- swallowed while it is hidden).
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "NightbladePoisonPicker") end
    -- A click anywhere else closes it.
    catcher = CreateFrame("Button", "NightbladePoisonPickerCatcher", UIParent)
    catcher:SetAllPoints(UIParent)
    catcher:SetFrameStrata("DIALOG")
    catcher:SetFrameLevel(55)
    Call(catcher.RegisterForClicks, catcher, "AnyUp")
    catcher:SetScript("OnClick", function() P.ClosePicker() end)
    catcher:Hide()
    P.picker, P.catcher = picker, catcher
end

-- Left of the widget group (lockpick button included), or right of it when
-- there is no room on the left; aligned with the slot that opened it.
local function placePicker(hand)
    local slot = P.slots[hand.key]
    local slotY = hand.key == "mh" and 0 or -(P.SIZE + P.GAP)
    local LP = ns.modules.Lockpick
    local lock = LP and LP.button
    local leftMost = box
    local bl = Num(Call(box.GetLeft, box))
    if lock and lock:IsShown() then
        local ll = Num(Call(lock.GetLeft, lock))
        if not (ll and bl) or ll < bl then leftMost = lock end
    end
    picker:ClearAllPoints()
    local left = Num(Call(leftMost.GetLeft, leftMost))
    local w = Num(Call(picker.GetWidth, picker)) or 150
    if left and left < w + P.PICKER_GAP + 4 then
        picker:SetPoint("TOPLEFT", box, "TOPRIGHT", P.PICKER_GAP, slotY)
        picker.side = "right"
    else
        local dy = slotY
        if leftMost ~= box then
            local bt, lt = Num(Call(box.GetTop, box)), Num(Call(lock.GetTop, lock))
            if bt and lt then dy = slotY + (bt - lt) end
        end
        picker:SetPoint("TOPRIGHT", leftMost, "TOPLEFT", -P.PICKER_GAP, dy)
        picker.side = "left"
    end
    picker.anchor, picker.slot = leftMost, slot
end

function P.OpenPicker(hand)
    if ns.InCombat() then return end
    local list = P.Carried()
    if not picker then makePicker() end
    picker.hand = hand
    picker.title:SetText(hand.key == "mh" and L["Poison for the main hand"] or L["Poison for the off hand"])
    for i, id in ipairs(list) do
        local pb = picker.buttons[i]
        if not pb then
            pb = CreateFrame("Button", "NightbladePoisonPick" .. i, picker, "SecureActionButtonTemplate")
            pb:SetSize(28, 28)
            Call(pb.RegisterForClicks, pb, "AnyUp")
            -- Without this the game only acts on key-down: the choice was
            -- remembered but the poison was not applied (two clicks in game).
            pb:SetAttribute("useOnKeyDown", false)
            pb.icon = pb:CreateTexture(nil, "ARTWORK")
            pb.icon:SetAllPoints()
            C.Border(pb, { COL.gold[1], COL.gold[2], COL.gold[3], 0.5 })
            pb:SetScript("OnEnter", touch)
            pb:HookScript("PreClick", function(self, button)
                if button ~= "RightButton" and not ns.InCombat() then ns.modules.BagGuard.Begin("poison picker") end
            end)
            pb:HookScript("PostClick", function(self, button)
                if button == "RightButton" then P.ClosePicker() return end
                store()[self.hand.key] = self.item
                pendingUse = { id = self.item, at = GetTime() }
                P.ClosePicker()
                P.Update()
            end)
            picker.buttons[i] = pb
        end
        pb.item, pb.hand = id, hand
        pb.icon:SetTexture(Call(C_Item and C_Item.GetItemIconByID, id) or media("vial"))
        pb:SetAttribute("type1", "macro")
        pb:SetAttribute("macrotext1", macroFor(id, hand.slot))
        pb:ClearAllPoints()
        pb:SetPoint("TOPLEFT", picker, "TOPLEFT", 6 + (i - 1) * 32, -22)
        pb:Show()
    end
    for i = #list + 1, #picker.buttons do picker.buttons[i]:Hide() end
    picker:SetSize(math.max(170, 12 + #list * 32), 58)
    placePicker(hand)
    picker:SetAlpha(1)
    catcher:Show()
    picker:Show()
    touch()
end

ns.On("PLAYER_REGEN_DISABLED", function() if picker and picker:IsShown() then P.ClosePicker() end end)

-- A poison item's name for display: the game's, or family + rank in the
-- addon's language when the client speaks another one.
function P.ItemName(id)
    if not id then return nil end
    local f = P.FAMILY_OF[id]
    if f and ns.ForeignClient() and P.FAMILY_NAMES[f.key] then
        for rank, x in ipairs(f) do
            if x == id then return ns.L[P.FAMILY_NAMES[f.key]] .. (ROMAN[rank] or "") end
        end
    end
    return ns.Str(Call(C_Item and C_Item.GetItemNameByID, id))
end

function P.Tooltip(b)
    if not GameTooltip then return end
    GameTooltip:SetOwner(b, "ANCHOR_LEFT")
    GameTooltip:AddLine(b.hand.key == "mh" and L["Main hand (I)"] or L["Off hand (II)"])
    local item = store()[b.hand.key]
    local name = P.ItemName(item)
    if b.state == "on" then GameTooltip:AddLine(L["Poison applied."], 1, 1, 1)
    elseif b.state == "other" then GameTooltip:AddLine(L["Another temporary effect on the weapon (not a known poison)."], 1, 1, 1)
    elseif b.state == "soon" then GameTooltip:AddLine(L["Ending soon. Click: reapply."], 1, 1, 1)
    elseif b.state == "empty" then
        GameTooltip:AddLine(name and L("No poison. Click: apply %s.", name) or L["No poison. Click: choose a poison."], 1, 1, 1)
    else GameTooltip:AddLine(L["No poison left in the bags."], 1, 1, 1) end
    GameTooltip:AddLine(L["Shift-click: apply anyway."], 0.55, 0.57, 0.61)
    GameTooltip:AddLine(L["Right click: choose another poison (applied at once)."], 0.55, 0.57, 0.61)
    if ns.InCombat() then GameTooltip:AddLine(L["Unavailable in combat."], 0.84, 0.3, 0.26) end
    GameTooltip:Show()
end

-- /nb test: sample states.
function P.SetTest(on)
    if not box then return end
    P.testing = on and true or false
    if on then
        box:SetShown(true)
        setLook(P.slots.mh, "on", 2892, 42 * 60)
        setLook(P.slots.oh, "empty")
    else
        P.Update()
    end
end

function P.Apply()
    return ns.OutOfCombat("poisons", function() P.Update() end)
end

local function refresh() if ns.built then P.Observe() P.Update() end end
ns.On("UNIT_INVENTORY_CHANGED", refresh, "player")
ns.On("BAG_UPDATE_DELAYED", refresh)
ns.On("PLAYER_REGEN_ENABLED", refresh)
ns.On("PLAYER_REGEN_DISABLED", function() if box then box:SetAlpha(0.45) end end)
ns.Listen("BUILT", function() lastCounts = snapshotCounts() lastRead = P.Read() P.Update() end)
local acc = 0
ns.OnTick(function()
    breathe()
    acc = acc + 1
    if acc >= 10 then acc = 0 if ns.built then P.Update() end end    -- time left, once a second
end)
