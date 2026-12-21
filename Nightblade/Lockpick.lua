-- Quick lockpick: one button, shown only while the bags hold a lockbox.
-- Locked box  -> "lockbox" glyph + gold count; click: Pick Lock (1804) on it.
-- Picked box  -> "lockbox-open" glyph; click: open it.
-- Then the next box; none left -> hidden (out of combat; alpha 0 in combat).
--
-- Detection: the bag tooltip (C_TooltipInfo.GetBagItem lines) carries the
-- game's LOCKED word on a locked box, and "Requires <Lockpicking> (N)"
-- (ITEM_MIN_SKILL) when it needs a skill; C_Container.GetContainerItemInfo's
-- hasLoot tells an openable item. Known lockbox ids help (and pick up boxes
-- whose tooltip is not loaded yet).
-- Secure: a SecureActionButtonTemplate button with a macro
-- "/cast [nocombat] <Pick Lock>" + "/use [nocombat] <bag> <slot>" (the item
-- targeted right after the spell), or "/use [nocombat] <bag> <slot>" to open.
-- Attributes only out of combat; [nocombat] makes it inert in combat.
local ADDON, ns = ...
local LP = {}
ns.modules.Lockpick = LP

local Call, IsSecret, Num, Str, Bool = ns.Call, ns.IsSecret, ns.Num, ns.Str, ns.Bool
local L = ns.L
local C = ns.modules.Console
local COL = C.COLORS

LP.SPELL = 1804
LP.SIZE = 32
-- Lockboxes and junkboxes (classic item ids).
LP.BOXES = {}
for _, id in ipairs({ 4632, 4633, 4634, 4636, 4637, 4638, 5758, 5759, 5760, 6354, 6355, 6712, 7209, 12033,
                      16882, 16883, 16884, 16885 }) do LP.BOXES[id] = true end
LP.BAGS = { 0, 1, 2, 3, 4 }

local btn
local picked = {}          -- itemID -> true: seen locked here, so it is a box to open
LP.boxes = {}               -- current scan: { bag, slot, id, locked, need, tooFar }

local WORD_LOCKED = (type(LOCKED) == "string" and LOCKED) or "Locked"

-- "Requires %s (%d)" -> pattern.
local skillPattern
local function minSkill(text)
    if not skillPattern then
        local fmt = type(ITEM_MIN_SKILL) == "string" and ITEM_MIN_SKILL or "Requires %s (%d)"
        local p = fmt:gsub("([%(%)%.%-%+%[%]%^%$%?%*])", "%%%1"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
        skillPattern = "^" .. p .. "$"
    end
    local a, b = text:match(skillPattern)
    if a and b then return tonumber(b) or tonumber(a) end
end

local function lines(bag, slot)
    local out = {}
    if C_TooltipInfo and C_TooltipInfo.GetBagItem then
        local data = Call(C_TooltipInfo.GetBagItem, bag, slot)
        if type(data) == "table" and not IsSecret(data) and type(data.lines) == "table" then
            for _, l in ipairs(data.lines) do
                local t = Str(l.leftText)
                if t then out[#out + 1] = t end
            end
        end
    end
    return out
end

-- Lockpicking skill, or nil: on this client the skill list did not answer
-- (diag: lockSkill = nil). Nothing depends on it any more: a box the game
-- refuses (skill too low) is skipped after the failed attempt.
function LP.Skill()
    if not (GetNumSkillLines and GetSkillLineInfo) then return nil end
    local n = Num(Call(GetNumSkillLines)) or 0
    local pick = ns.Str(Call(C_Spell and C_Spell.GetSpellName, LP.SPELL))
    for i = 1, n do
        local name, _, _, rank = Call(GetSkillLineInfo, i)
        name = Str(name)
        -- The skill's name as English and French clients write it (game text).
        if name and (name == "Lockpicking" or name == "Crochetage" or name == pick) then return Num(rank) end
    end
    return nil
end

-- Local knowledge, faster than the tooltip (whose LOCKED line may lag after
-- the unlock): boxes we unlocked, boxes the game refused.
LP.unlocked, LP.refused = {}, {}
local function keyOf(bag, slot, id) return bag .. ":" .. slot .. ":" .. id end

function LP.Scan()
    local list = {}
    local C_C = C_Container
    if not C_C then LP.boxes = list return list end
    local skill = LP.Skill()
    local seen = {}
    for _, bag in ipairs(LP.BAGS) do
        local n = Num(Call(C_C.GetContainerNumSlots, bag)) or 0
        for slot = 1, n do
            local id = Num(Call(C_C.GetContainerItemID, bag, slot))
            if id then
                local key = keyOf(bag, slot, id)
                seen[key] = true
                local locked, need = false, nil
                for _, t in ipairs(lines(bag, slot)) do
                    if t == WORD_LOCKED then locked = true end
                    need = need or minSkill(t)
                end
                -- Our unlock is trusted a few seconds (the tooltip lags the
                -- cast); a box still reading LOCKED after that is locked.
                local u = LP.unlocked[key]
                if u then
                    if locked and GetTime() - u > LP.UNLOCK_TRUST then
                        LP.unlocked[key] = nil
                        LP.Note("unlock not confirmed", { box = key })
                    else
                        locked = false
                    end
                end
                local info = Call(C_C.GetContainerItemInfo, bag, slot)
                local loot = type(info) == "table" and Bool(info.hasLoot) == true
                if locked then picked[id] = true end
                if locked or LP.unlocked[key] or ((LP.BOXES[id] or picked[id]) and (loot or LP.BOXES[id])) then
                    list[#list + 1] = { bag = bag, slot = slot, id = id, key = key, locked = locked, need = need,
                        tooFar = locked and ((need and skill and need > skill) or LP.refused[key]) and true or false }
                end
            end
        end
    end
    for key in pairs(LP.unlocked) do if not seen[key] then LP.unlocked[key] = nil end end
    LP.boxes = list
    return list
end

-- Next action: an unlocked box to open first, then the next locked one.
function LP.Next()
    for _, b in ipairs(LP.boxes) do if not b.locked then return b, "open" end end
    for _, b in ipairs(LP.boxes) do if b.locked and not b.tooFar then return b, "locked" end end
    return nil
end

-- Boxes still to process: locked (that can be picked) + unlocked not yet opened.
function LP.Count()
    local n = 0
    for _, b in ipairs(LP.boxes) do if not b.tooFar then n = n + 1 end end
    return n
end

local function note(event, extra)
    local D = ns.Diag
    if not (D and NightbladeDB and NightbladeDB.diag) then return end
    local db = NightbladeDB.diag
    db.lockpick = db.lockpick or {}
    local e = { t = GetTime(), ev = event, state = btn and btn.state, count = LP.Count(), boxes = {} }
    for _, b in ipairs(LP.boxes) do
        e.boxes[#e.boxes + 1] = string.format("%d:%d id %d %s%s", b.bag, b.slot, b.id, b.locked and "locked" or "open",
            b.tooFar and " skipped" or "")
    end
    if extra then for k, v in pairs(extra) do e[k] = v end end
    if #db.lockpick >= 40 then table.remove(db.lockpick, 1) end
    db.lockpick[#db.lockpick + 1] = e
end
LP.Note = note

local function media(name) return C.MEDIA .. name end

local function build()
    btn = CreateFrame("Button", "NightbladeLockpick", UIParent, "SecureActionButtonTemplate")
    btn:SetSize(LP.SIZE, LP.SIZE)
    btn:SetFrameStrata("MEDIUM")
    Call(btn.RegisterForClicks, btn, "AnyUp")
    btn:SetAttribute("useOnKeyDown", false)
    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetAllPoints()
    btn.bg:SetTexture(C.WHITE)
    btn.bg:SetVertexColor(0.07, 0.08, 0.1, 0.95)
    btn.glyph = btn:CreateTexture(nil, "ARTWORK")
    btn.glyph:SetSize(24, 24)
    btn.glyph:SetPoint("CENTER")
    btn.glyph:SetTexture(media("lockbox"))
    btn.inner = btn:CreateTexture(nil, "BORDER")
    btn.inner:SetPoint("TOPLEFT", 1, -1) btn.inner:SetPoint("TOPRIGHT", -1, -1)
    btn.inner:SetHeight(9)
    btn.inner:SetTexture(C.WHITE)
    C.Border(btn, { 1, 1, 1, 0.18 })
    btn.badge = CreateFrame("Frame", nil, btn)
    -- Inside the button's own bounds, on the outer (left) corner: it never
    -- touches the poison slots, wherever the widgets are moved.
    btn.badge:SetSize(14, 13)
    btn.badge:SetPoint("TOPLEFT", btn, "TOPLEFT", 1, -1)
    btn.badge:SetFrameLevel((Num(Call(btn.GetFrameLevel, btn)) or 1) + 3)
    btn.badge.bg = btn.badge:CreateTexture(nil, "ARTWORK")
    btn.badge.bg:SetAllPoints()
    btn.badge.bg:SetTexture(C.WHITE)
    btn.badge.bg:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3], 1)
    btn.count = C.Font(btn.badge, 10, { 0.09, 0.075, 0.04 }, "CENTER")
    btn.count:SetShadowOffset(0, 0)
    btn.count:SetPoint("CENTER")
    btn:HookScript("PreClick", function(self)
        -- Opening an already unlocked box by this click: its loot is taken too.
        if self.state == "open" and ns.db.lockpickAutoOpen ~= false then LP.autoLootUntil = GetTime() + LP.LOOT_WINDOW end
        LP.Note("click", { action = self.state, box = self.target and self.target.key })
        -- A Pick Lock of OURS: only a cast that follows this click counts
        -- for the box (see UNIT_SPELLCAST_SUCCEEDED below).
        if self.state ~= "open" and self.target then LP.pending = { box = self.target, at = GetTime() } end
        -- The spell gets its target in this same click: keep the bags shut.
        if self.state ~= "open" then ns.modules.BagGuard.Begin("lockpick") end
    end)
    btn:SetScript("OnEnter", function(self) LP.Tooltip(self) end)
    btn:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    btn:Hide()
    LP.button = btn
    C.lockpickButton = btn
end
table.insert(ns.builders, build)

local function look(state, n)
    btn.state = state
    btn.count:SetText(n and n > 0 and tostring(n) or "")
    btn.badge:SetShown(n and n > 0 and true or false)
    if state == "open" then
        btn.glyph:SetTexture(media("lockbox-open"))
        btn.glyph:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3], 1)
        C.BorderColor(btn, COL.gold[1], COL.gold[2], COL.gold[3], 0.6)
        btn.inner:SetVertexColor(1, 0.86, 0.55, 0.18)
    else
        btn.glyph:SetTexture(media("lockbox"))
        btn.glyph:SetVertexColor(COL.bone[1], COL.bone[2], COL.bone[3], 1)
        C.BorderColor(btn, 1, 1, 1, 0.18)
        btn.inner:SetVertexColor(1, 1, 1, 0)
    end
    btn.badge.bg:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3], 1)
end

-- Secure attributes (out of combat only):
--   pick: type "spell" + spell 1804 + target-bag / target-slot: the game's
--         own secure path casts the spell, then, as the spell waits for an
--         item, uses that bag slot as its target (SecureTemplates.lua).
--   open: type "item" + item "<bag> <slot>".
-- No macro text: the earlier "/cast" + "/use <bag> <slot>" macro is gone.
local function clearAttributes()
    btn:SetAttribute("type1", nil)
    btn:SetAttribute("spell1", nil)
    btn:SetAttribute("item1", nil)
    btn:SetAttribute("target-bag", nil)
    btn:SetAttribute("target-slot", nil)
end

function LP.Update()
    if not btn or LP.testing then return end
    if ns.InCombat() then
        -- Inert in combat (the game refuses both actions) and dimmed.
        btn.badge.bg:SetVertexColor(0.357, 0.373, 0.408)
        btn:SetAlpha(btn.target and 0.42 or 0)
        return
    end
    LP.Scan()
    local target, state = LP.Next()
    btn.target = target
    if not target or ns.db.lockpick == false then
        clearAttributes()
        btn:Hide()
        return
    end
    clearAttributes()
    if state == "locked" then
        btn:SetAttribute("type1", "spell")
        btn:SetAttribute("spell1", LP.SPELL)
        btn:SetAttribute("target-bag", target.bag)
        btn:SetAttribute("target-slot", target.slot)
    else
        btn:SetAttribute("type1", "item")
        btn:SetAttribute("item1", target.bag .. " " .. target.slot)
    end
    look(state, LP.Count())
    btn:SetAlpha(1)
    btn:Show()
end

function LP.Tooltip(b)
    if not GameTooltip then return end
    GameTooltip:SetOwner(b, "ANCHOR_LEFT")
    GameTooltip:AddLine(L["Quick lockpick"])
    if ns.InCombat() then GameTooltip:AddLine(L["Unavailable in combat."], 0.84, 0.3, 0.26)
    elseif b.state == "open" then GameTooltip:AddLine(L["Box unlocked. Click: open it."], 1, 1, 1)
    else GameTooltip:AddLine(L["Box locked. Click: pick the lock."], 1, 1, 1) end
    GameTooltip:AddLine(L("%d box(es) to process.", LP.Count()), 0.55, 0.57, 0.61)
    local skipped = 0
    for _, x in ipairs(LP.boxes) do if x.tooFar then skipped = skipped + 1 end end
    if skipped > 0 then
        GameTooltip:AddLine(L("%d box(es) refused by the game (lockpicking too low), skipped.", skipped), 0.55, 0.57, 0.61)
    end
    GameTooltip:Show()
end

function LP.SetTest(on)
    if not btn then return end
    LP.testing = on and true or false
    if on then
        look("locked", 3)
        btn:SetAlpha(1)
        btn:Show()
    else
        LP.Update()
    end
end

local function refresh() if ns.built then LP.Update() end end
---------------------------------------------------------------------------
-- One click per box: after our own Pick Lock succeeds, the addon opens the
-- box itself with the container "use" call (allowed from event code out of
-- combat), then takes the loot of the window it caused (LootSlot).
-- db.lockpickAutoOpen (default on); off: the button switches to "open".
---------------------------------------------------------------------------
LP.OPEN_TRIES, LP.OPEN_STEP, LP.LOOT_WINDOW = 6, 0.15, 3
LP.UNLOCK_TRUST = 3          -- seconds our own unlock outweighs a LOCKED tooltip
LP.PENDING_FOR = 10          -- seconds a click's Pick Lock may take to land (cast 5 s)
LP.BLOCKING = { "MerchantFrame", "BankFrame", "MailFrame", "SendMailFrame", "TradeFrame", "AuctionFrame",
               "AuctionHouseFrame", "GuildBankFrame", "LootFrame" }
LP.autoLootUntil = 0

-- Why the addon may not use a bag item right now, or nil.
function LP.Blocked()
    if ns.InCombat() then return "combat" end
    if ns.Present(Call(UnitCastingInfo, "player")) or ns.Present(Call(UnitChannelInfo, "player")) then return "casting" end
    for _, name in ipairs(LP.BLOCKING) do
        local f = _G[name]
        if type(f) == "table" and f.IsShown and Bool(Call(f.IsShown, f)) == true then return name end   -- a merchant would SELL it
    end
    return nil
end

local function stillLocked(bag, slot)
    for _, t in ipairs(lines(bag, slot)) do if t == WORD_LOCKED then return true end end
    return false
end

function LP.AutoOpen(box, try)
    try = try or 1
    if ns.db.lockpickAutoOpen == false then return false end
    local why = LP.Blocked()
    local id = Num(Call(C_Container.GetContainerItemID, box.bag, box.slot))
    if not why and id ~= box.id then why = "slot changed" end
    if not why and stillLocked(box.bag, box.slot) then why = "still reads locked" end
    if why then
        -- The bag data lags the cast: a few short retries, except for a hard stop.
        if try < LP.OPEN_TRIES and why == "still reads locked" or (try < LP.OPEN_TRIES and why == "casting") then
            C_Timer.After(LP.OPEN_STEP, function() LP.AutoOpen(box, try + 1) end)
        else
            note("auto-open skipped", { box = box.key, why = why })
        end
        return false
    end
    local use = (C_Container and C_Container.UseContainerItem) or UseContainerItem
    LP.autoLootUntil = GetTime() + LP.LOOT_WINDOW
    local ok = pcall(use, box.bag, box.slot)
    note("auto-open", { box = box.key, ok = ok })
    return ok
end

-- The loot window we caused: take everything.
local function takeLoot()
    if GetTime() > LP.autoLootUntil then return end
    LP.autoLootUntil = 0
    local n = Num(Call(GetNumLootItems)) or 0
    for i = n, 1, -1 do pcall(LootSlot, i) end
    note("looted", { slots = n })
end
ns.On("LOOT_READY", takeLoot)
ns.On("LOOT_OPENED", takeLoot)

-- Our own Pick Lock: the targeted box is unlocked now (no waiting for the
-- tooltip to change); a failure (skill too low, ...) skips that box.
-- Only a cast started by a click on our button: a Pick Lock on a chest or a
-- door, or cast from elsewhere, used to mark the button's box unlocked (seen
-- in game: the button then stayed on "open" for a locked box, "Item is
-- locked" on every click, until a /reload).
local function ours()
    local p = LP.pending
    if not (p and btn and btn.target and p.box.key == btn.target.key and GetTime() - p.at < LP.PENDING_FOR) then return nil end
    return p.box
end
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
    if Num(spellID) ~= LP.SPELL or not btn then return end
    local box = ours()
    LP.pending = nil
    if not box then
        note("pick lock not from the button")
        refresh()
        return
    end
    LP.unlocked[box.key] = GetTime()
    C_Timer.After(LP.UNLOCK_TRUST + 0.1, refresh)
    note("unlocked", { box = box.key })
    refresh()
    if ns.db.lockpickAutoOpen ~= false then C_Timer.After(LP.OPEN_STEP, function() LP.AutoOpen(box) end) end
end, "player")
ns.On("UNIT_SPELLCAST_FAILED", function(_, unit, _, spellID)
    if Num(spellID) ~= LP.SPELL or not btn or not btn.target then return end
    if not ours() then return end
    LP.pending = nil
    LP.refused[btn.target.key] = true
    note("refused", { box = btn.target.key })
    refresh()
end, "player")
ns.On("BAG_UPDATE_DELAYED", refresh)
ns.On("ITEM_LOCK_CHANGED", refresh)
ns.On("ITEM_UNLOCKED", refresh)
ns.On("PLAYER_REGEN_ENABLED", refresh)
ns.On("PLAYER_REGEN_DISABLED", function() if btn then btn:SetAlpha(btn:IsShown() and 0.42 or 0) end end)
ns.On("LOOT_CLOSED", refresh)
ns.Listen("BUILT", function() refresh() note("scan") end)
