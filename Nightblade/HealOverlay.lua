-- Heal watermark on the player's health bar: what incoming heals will
-- restore, drawn in the missing part of the bar: own direct heals
-- ("direct", translucent green), the other healers' share behind them
-- ("others", translucent cyan) and bandage / food ("hot", translucent gold).
--
-- The player bar fills from the centre (reverse fill): the missing part runs
-- from the bar's outer (left) edge to the fill texture's free (left) edge.
-- A clip frame covers exactly that part (SetClipsChildren); inside it, each
-- layer is a status bar one full bar wide, anchored at the free edge and
-- filling outward, SetMinMaxValues(0, max health) / SetValue(amount): both
-- accept hidden values, the clip cuts any overheal, nothing is computed.
--
-- Data, straight from the client (the way UsefulPlatesAndTooltips'
-- HealPrediction reads it, see CREDITS.md): UnitGetIncomingHeals("player",
-- "player") for our own heals, UnitGetIncomingHeals("player") for everyone's.
-- Both may be hidden: the total cannot be split by arithmetic, so the
-- "others" layer gets the TOTAL and sits in its own clip that starts where
-- the own layer ends: only the part beyond our own heals shows. "hot" starts
-- after the "others" fill (the total is never below our own share).
-- UsefulPlatesAndTooltips' HealPrediction API is no longer a source: when
-- it is loaded it is only read for the diagnostic (cross-check).
--
-- Our own source for what the player does to themself (bandage, food):
-- the client's incoming heals leave them out. The approach (channel events
-- for bandages, the eating spell for food, the amount from the spell
-- description, one share per tick, bandages every second) follows
-- SmoothAnimatedBars' Heals.lua (MIT, Copyright (c) 2026 Jordan); food,
-- every 3 s there, follows the health's own beats here since 1.8.1;
-- the code here is our own and reads the description language-independently
-- (its first number is the amount, the next one the seconds). Drinking
-- restores mana (nothing to draw for a rogue); other players' heals over
-- time cannot be read (auras are refused in combat), so they are not drawn.
local ADDON, ns = ...
local H = {}
ns.modules.HealOverlay = H

local Call, IsSecret, Num, Present = ns.Call, ns.IsSecret, ns.Num, ns.Present
local C = ns.modules.Console

H.HOT = { 0.89, 0.741, 0.357, 0.5 }       -- gold, ~50 %
H.DIRECT = { 0.435, 0.80, 0.54, 0.45 }    -- green, ~45 %
H.OTHERS = { 0.36, 0.78, 0.86, 0.40 }     -- cyan, ~40 %
H.source = "none"

local clip, direct, others, othersClip, hot, lead

---------------------------------------------------------------------------
-- Own heals: bandage (channel) and food
---------------------------------------------------------------------------
H.BANDAGE_REF, H.FOOD_REF = 746, 433       -- "First Aid" / "Food": names in the client's language
-- 1.8.1, food: 2 s, not 3. Two meals of a real journal: the health moved
-- every 2.03 s, on a phase of its own (1.16 s and 1.35 s after the aura's
-- start), and never on a 3 s rhythm. On this client the food's health comes
-- with the regeneration beat, not on a rhythm of the food's aura. Counting
-- ticks of 3 s, one beat in three was taken for a tick and the watermark
-- gave two shares up at once every 6 s: its far end went forward with the
-- bar for three beats, then back. Now every health change of a meal is a
-- beat, and what is left to come is the food's total times the share of
-- its time still to run, read at that beat (H.OnHealth).
H.BANDAGE_TICK, H.FOOD_TICK = 1, 2
H.FOOD_STALE = 4.5         -- no beat for two beats and more (health full): the time alone says what is left
-- Cannibalize (Undead): a channel restoring a share of the maximum health at
-- each tick. Share and rhythm are read from the description ("7% ... every
-- 2 sec"); these are the fallback.
H.CANNIBAL_REF = 20577
H.CANNIBAL = { pct = 7, interval = 2, duration = 10 }
local INTERVAL = { bandage = H.BANDAGE_TICK, food = H.FOOD_TICK }
local own                                   -- { kind, spellID, total, ticks, interval, startAt, endsAt, lastTick }

local function spellName(id) return ns.Str(Call(C_Spell and C_Spell.GetSpellName, id)) end
local function numbers(id)
    local fn = (C_Spell and C_Spell.GetSpellDescription) or GetSpellDescription
    local d = ns.Str(Call(fn, id))
    if not d then return {} end
    d = d:gsub("\194\160", " "):gsub("\226\128\175", " ")
    local out = {}
    -- thousands written "1,234", "1.234" or "1 234": joined before reading
    d = d:gsub("(%d)[,%. ](%d%d%d)%f[^%d]", "%1%2")
    for n in d:gmatch("%d+%.?%d*") do out[#out + 1] = tonumber(n) end
    return out
end
H.Numbers = numbers

-- Cannibalize: (total, interval, duration) from the description's percent
-- and the player's maximum health (plain out of combat, where it is used).
function H.CannibalNumbers(spellID, duration)
    local fn = (C_Spell and C_Spell.GetSpellDescription) or GetSpellDescription
    local d = ns.Str(Call(fn, spellID)) or ""
    d = d:gsub("\194\160", " "):gsub("\226\128\175", " ")
    local pct = tonumber(d:match("(%d+%.?%d*)%s*%%"))
    local interval
    if pct then interval = tonumber(d:match("%%.-(%d+%.?%d*)")) end   -- the first number after the percent
    if not (pct and pct > 0 and pct <= 50) then pct = H.CANNIBAL.pct end
    if not (interval and interval >= 1 and interval <= 5) then interval = H.CANNIBAL.interval end
    duration = duration or H.CANNIBAL.duration
    local max = Num(Call(UnitHealthMax, "player"))
    if not (max and max > 0) then return nil end
    local ticks = math.max(1, math.floor(duration / interval + 0.5))
    return max * pct / 100 * ticks, interval, duration, pct
end

local function start(kind, spellID, duration)
    -- The channel start was seen twice at the same moment in game: idempotent.
    if own and own.kind == kind and own.spellID == spellID and GetTime() - own.startAt < 0.5 then return end
    local total, interval
    if kind == "cannibal" then
        total, interval, duration = H.CannibalNumbers(spellID, duration)
        if not total then H.Note("cannibal: maximum health hidden") return end
    else
        local n = numbers(spellID)
        total = n[1]
        duration = duration or n[2]
        interval = INTERVAL[kind]
    end
    if not (total and total > 0 and duration and duration > 0) then return end
    local now = GetTime()
    own = { kind = kind, spellID = spellID, total = total, interval = interval,
            ticks = math.max(1, math.floor(duration / interval + 0.5)), startAt = now, endsAt = now + duration, lastTick = now,
            done = 0, channel = kind ~= "food" }
    -- Food is eaten out of combat, where the player's health is readable:
    -- the watermark then ends at a FIXED point, health at the start + the
    -- food's total, and shrinks as the bar fills, whatever moves it (seen in
    -- game: counting ticks, natural regeneration and food ticks off the
    -- expected rhythm made the far end go back and forth all along).
    if kind == "food" then
        local hp = Num(Call(UnitHealth, "player"))
        if hp then own.target = hp + total end
    end
    C.me.hp.noFlash = true
    H.Note("start " .. kind)
    H.Update()
end

local function stop(why)
    if not own then return end
    H.Note("stop " .. own.kind .. " (" .. why .. ")")
    own = nil
    if C.me and C.me.hp then C.me.hp.noFlash = nil end
    H.Update()
end
H.Stop = stop

-- What the own heal still has to restore (plain), and one tick's share.
-- Ticks are counted when the health really moves (H.OnHealth), so the
-- watermark gives up one tick in the very frame the bar gains it: its far
-- end stays where it is instead of jumping back and forth (seen in game as a
-- flash at each tick when the count followed a timer). The timer only
-- catches up a tick whose health change never came (health already full).
H.TICK_WINDOW = 0.3        -- seconds either side of a tick's expected time
-- 1.6.1, a channel (Cannibalize, bandage): its ticks follow the channel's
-- own start, and 10 ticks of a real journal came between 0.08 s before and
-- 0.09 s after their time. Natural regeneration moves the health every 2 s
-- on a rhythm of its own: in that journal it fell 0.3 s before the third,
-- fourth and fifth ticks of a Cannibalize and was counted for them. The
-- watermark gave a share up before the bar gained it: its far end went
-- down, then up again when the real tick landed, at each tick.
-- 1.11.1: 0.12 s was still too wide. A journal that kept both health
-- changes around each tick (2026-12-23) shows them at +1.90 and +2.01, +3.93
-- and +4.00, +5.94 and +6.01, +7.95 and +8.02 of one Cannibalize: the second
-- of each pair is on the channel's own clock, the first on the 2.02 s rhythm
-- of the natural regeneration. The "ticks 0.08 s early" of the older
-- journals were that regeneration too (their second change was not kept
-- then). Whenever the regeneration fell within 0.12 s before the ticks,
-- which lasts the whole channel since both beat every 2 s, the watermark
-- gave a share up 0.1 s before the bar gained it: its far end went back,
-- then forward, at every tick. Over 12 ticks told from the regeneration,
-- none came more than 0.02 s before its time. So: a change within
-- TICK_EARLY of the time is the tick; an earlier one (down to TICK_CLAIM)
-- waits for the tick itself and is only counted when nothing else has come
-- TICK_WAIT after the time (a tick that really came early, or the only
-- change there was).
H.TICK_EARLY = 0.04        -- a channel's tick comes no earlier than this before its time
H.TICK_CLAIM = 0.12        -- an earlier health change, this close, may still be the tick: it waits
H.TICK_WAIT = 0.15         -- after the tick's time with nothing else: the earlier change was the tick
H.TICK_GRACE = 0.35        -- a tick not seen this long after its time is counted anyway (not food)
H.TICK_LATE = 0.8          -- a health change up to this late is still the tick
function H.OwnRemaining(now)
    if not own then return 0, 0 end
    now = now or GetTime()
    if now >= own.endsAt + H.TICK_GRACE then stop("ended") return 0, 0 end
    local per = own.total / own.ticks
    if own.target then
        local hp = Num(Call(UnitHealth, "player"))
        if hp then return math.max(0, own.target - hp), per end
    end
    if own.kind == "food" then
        local dur = own.endsAt - own.startAt
        if dur > 0 and now - own.lastTick > H.FOOD_STALE then
            return own.total * math.max(0, math.min(1, (own.endsAt - now) / dur)), per
        end
        return own.left or own.total, per
    end
    -- 1.11.1: an early health change that waited, and nothing came after it.
    local early = own.early
    if early and early > own.done and now >= own.startAt + early * own.interval + H.TICK_WAIT then
        own.done, own.early, own.lastTick = early, nil, now
        H.Note("tick " .. own.kind .. " (early change, counted after its time)")
    end
    local late = math.floor((now - own.startAt - H.TICK_GRACE) / own.interval)
    -- (lastTick is left alone: it only follows ticks really seen, so the
    -- leading piece stops promising when the health no longer moves.)
    -- Not for food (1.0.3): the player's health is hidden even out of
    -- combat, so a food tick is only known when the health moves on the
    -- food's rhythm; counted by the timer first, the watermark gave the tick
    -- up before the bar gained it and its far end went down. Beyond full
    -- health the watermark is cut by the bar's end anyway.
    -- 1.0.4: no more for any heal (Cannibalize showed the same steps back).
    if false and late > own.done then own.done = math.min(late, own.ticks) end
    local left = math.max(0, own.ticks - own.done)
    return per * left, per
end

-- The player's health moved: is it a tick of the own heal? Only when it
-- falls on the heal's own rhythm (natural regeneration also moves the
-- health, every 2 s, between the ticks: it restarted the leading piece).
function H.OnHealth(now)
    if not own then return false end
    now = now or GetTime()
    -- Food (1.8.1): each health change of the meal is a beat; the watermark
    -- gives up what the time says, in the frame the bar gains its share.
    if own.kind == "food" then
        local dur = own.endsAt - own.startAt
        if dur <= 0 then return false end
        own.left = own.total * math.max(0, math.min(1, (own.endsAt - now) / dur))
        own.lastTick = now
        own.done = own.done + 1
        return true
    end
    local n = math.floor((now - own.startAt) / own.interval + 0.5)
    if n < 1 or n <= own.done or n > own.ticks then return false end
    local off = now - (own.startAt + n * own.interval)
    if off > H.TICK_LATE then return false end
    if own.channel then
        if off < -H.TICK_EARLY then
            if off >= -H.TICK_CLAIM then own.early = n end      -- waits (H.OwnRemaining)
            return false
        end
    elseif off < -H.TICK_WINDOW then
        return false
    end
    own.done = n
    own.early = nil
    own.lastTick = now
    return true
end
function H.Own() return own end

ns.On("UNIT_SPELLCAST_CHANNEL_START", function(_, unit, _, spellID)
    local id = Num(spellID)
    if not id then return end
    local name = spellName(id)
    local kind = name and ((name == spellName(H.BANDAGE_REF) and "bandage")
        or ((id == H.CANNIBAL_REF or name == spellName(H.CANNIBAL_REF)) and "cannibal")) or nil
    if not kind then
        H.Note("channel not a heal: " .. id .. " " .. tostring(name))    -- for the journal: a heal we do not know yet
        return
    end
    local _, _, _, s, e = Call(UnitChannelInfo, "player")
    s, e = Num(s), Num(e)
    -- The same channel announced again (seen in game 5 s into a
    -- Cannibalize: same end, the channel went on): not a new heal (1.0.4;
    -- up to 1.0.3 the estimate started over and lost the ticks' rhythm).
    if own and own.channel and own.kind == kind and own.spellID == id and e and math.abs(e / 1000 - own.endsAt) < 0.3 then
        H.Note("channel start again, same channel")
        return
    end
    start(kind, id, (s and e and e > s) and (e - s) / 1000 or nil)
    -- The ticks follow the channel's own start (same clock as GetTime, in ms).
    if own and own.kind == kind and s and e and e > s then own.startAt, own.endsAt = s / 1000, e / 1000 end
end, "player")
ns.On("UNIT_SPELLCAST_CHANNEL_UPDATE", function()
    if own and own.channel then
        local _, _, _, s, e = Call(UnitChannelInfo, "player")
        e = Num(e)
        if e then own.endsAt = e / 1000 end                -- same clock as GetTime, in ms
    end
end, "player")
ns.On("UNIT_SPELLCAST_CHANNEL_STOP", function() if own and own.channel then stop("channel stop") end end, "player")
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
    local id = Num(spellID)
    if not id then return end
    local name = spellName(id)
    -- Journal: own spells out of combat, to see why a meal is not recognised.
    if not ns.InCombat() then
        local db = NightbladeDB and NightbladeDB.diag
        if db then
            db.ownSpells = db.ownSpells or {}
            if #db.ownSpells >= 30 then table.remove(db.ownSpells, 1) end
            db.ownSpells[#db.ownSpells + 1] = { t = GetTime(), id = id, name = name, food = spellName(H.FOOD_REF) }
        end
    end
    if name and name == spellName(H.FOOD_REF) then
        local aura = Call(C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID, id)
        local dur = type(aura) == "table" and not IsSecret(aura) and Num(aura.duration) or nil
        start("food", id, dur)
        -- The ticks follow the aura's own start (same clock as GetTime).
        local exp = type(aura) == "table" and not IsSecret(aura) and Num(aura.expirationTime) or nil
        if own and own.kind == "food" and exp and dur and dur > 0 then
            own.startAt = exp - dur
            own.endsAt = exp
            H.Note("food aura start " .. string.format("%+.2f", own.startAt - GetTime()))
        end
    end
    -- (Up to 1.0.2 any other spell ended the meal; Stealth does not make the
    -- player stand up, and the meal went on unseen. The food's aura, readable
    -- out of combat, is what ends it now: checkFood.)
end, "player")
-- A tick landed: the watermark gives it up and the leading piece starts
-- again from the fill's new edge, all in this same frame.
ns.On("UNIT_HEALTH", function()
    if own and H.OnHealth() then
        H.lastLeft = (H.OwnRemaining())
        H.Update()
        H.Lead()
        H.Note("tick " .. own.kind)
    elseif own then
        -- Journal: every other health change during a channel, against its
        -- rhythm (1.6.1; for food every change is a beat since 1.8.1).
        H.Note(string.format("health +%.2f (not a tick)", GetTime() - own.startAt))
    end
end, "player")

-- Food: its aura gone (readable out of combat) ends it.
local function checkFood()
    if not (own and own.kind == "food") or ns.InCombat() then return end
    local get = C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID
    if type(get) ~= "function" then return end
    local ok, a = pcall(get, own.spellID)
    if ok and a == nil and GetTime() - own.startAt > 0.5 then stop("aura gone") end
end

local function layer(parent, anchorTo, color)
    local b = CreateFrame("StatusBar", nil, parent)
    b:EnableMouse(false)
    b:SetStatusBarTexture(C.WHITE)
    b:SetStatusBarColor(color[1], color[2], color[3], color[4])
    b:SetReverseFill(true)                          -- grows outward (to the left)
    b:SetMinMaxValues(0, 1)
    b:SetValue(0)
    b:SetPoint("TOPRIGHT", anchorTo, "TOPLEFT", 0, 0)
    b:SetPoint("BOTTOMRIGHT", anchorTo, "BOTTOMLEFT", 0, 0)
    b.top = b:CreateTexture(nil, "OVERLAY")
    b.top:SetTexture(C.WHITE)
    local fill = b:GetStatusBarTexture()
    b.top:SetPoint("TOPLEFT", fill, "TOPLEFT", 0, 0)
    b.top:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, 0)
    b.top:SetHeight(1)
    return b
end

local function build()
    local bar = C.me.hp
    local base = ns.Num(Call(bar.GetFrameLevel, bar)) or 2
    clip = CreateFrame("Frame", nil, bar)
    clip:EnableMouse(false)
    Call(clip.SetClipsChildren, clip, true)
    clip:SetFrameLevel(base + 1)                    -- above fill and trail, below the text layer
    -- The window is the health bar itself (a fixed rectangle): every layer
    -- starts at the fill's free edge and grows outward, so it only has to cut
    -- what would pass the bar's end. No window may end on the fill or on
    -- another layer's fill: those rectangles depend on hidden values, and in
    -- combat such a window drew nothing (seen with the bleed slice).
    clip:SetAllPoints(bar)
    -- Everyone's heals from the fill's edge, our own drawn over their first
    -- part: what shows beyond ours is the other healers' share.
    othersClip = CreateFrame("Frame", nil, clip)
    othersClip:EnableMouse(false)
    othersClip:SetAllPoints(clip)
    others = layer(othersClip, bar.fill, H.OTHERS)
    direct = layer(clip, bar.fill, H.DIRECT)
    others:SetFrameLevel(base + 2)
    direct:SetFrameLevel(base + 3)                  -- over the first part of everyone's heals
    hot = layer(clip, others:GetStatusBarTexture(), H.HOT)
    -- Leading piece: the fill's own colour at its free edge, growing from 0 to
    -- one tick's width between two ticks of an own heal, so the bar rises
    -- continuously while the watermark shrinks from the front.
    lead = clip:CreateTexture(nil, "OVERLAY")
    lead:SetTexture(C.WHITE)
    lead:SetPoint("TOPRIGHT", bar.fill, "TOPLEFT", 0, 0)
    lead:SetPoint("BOTTOMRIGHT", bar.fill, "BOTTOMLEFT", 0, 0)
    lead:SetWidth(0)
    lead:Hide()
    clip:SetScript("OnUpdate", function() H.Lead() end)
    H.clip, H.direct, H.others, H.othersClip, H.hot, H.lead = clip, direct, others, othersClip, hot, lead
    H.Layout()
    H.Skin()
end
table.insert(ns.builders, build)

-- Each layer is one full bar wide (out of combat, with the layout).
function H.Layout()
    if not clip then return end
    local w = ns.db.width
    direct:SetWidth(w)
    others:SetWidth(w)
    hot:SetWidth(w)
end

function H.Skin()
    if not clip then return end
    local s = ns.modules.Bars.Skin()
    local P = (s == "braise" and ns.modules.Bars.BRAISE or ns.modules.Bars.PALETTE).meHp
    lead:SetVertexColor(P.c[1], P.c[2], P.c[3])
    for _, b in ipairs({ direct, others, hot }) do
        b.top:SetVertexColor(1, 1, 1)
        b.top:SetAlpha(s == "aplat" and 0 or 0.3)
    end
end

-- The HealPrediction API of UsefulPlatesAndTooltips, if loaded and running:
-- read for the diagnostic only.
function H.Api()
    local root = _G.UsefulPlatesAndTooltips_API
    if type(root) ~= "table" or type(root.Get) ~= "function" then return nil end
    local ok, api = pcall(root.Get, "HealPrediction")
    if ok and type(api) == "table" and type(api.GetIncoming) == "function" then return api end
    return nil
end

-- Reads (own, total, hot): own and total may be hidden (nil when the API is
-- missing); hot = our own bandage / food, plain.
function H.Read()
    local mine = H.OwnRemaining()
    local own, total
    if type(UnitGetIncomingHeals) == "function" then
        local ok, v = pcall(UnitGetIncomingHeals, "player", "player")
        if ok then own = v end
        ok, v = pcall(UnitGetIncomingHeals, "player")
        if ok then total = v end
        H.source = mine > 0 and "UnitGetIncomingHeals + own" or "UnitGetIncomingHeals"
    else
        H.source = mine > 0 and "own" or "none"
    end
    return own, total, mine
end

function H.Update()
    if not clip or H.testing then return end
    if ns.db.healOverlay == false then clip:Hide() return end
    clip:Show()
    local max = Call(UnitHealthMax, "player")
    local d, t, h = H.Read()
    if not Present(d) then d = 0 end
    -- No total: the "others" fill ends where ours does (nothing of theirs).
    if not Present(t) then t = d end
    -- While eating, the client predicts the food too: drawn under our own
    -- estimate it doubled the watermark, its far end stepping at each tick
    -- (0.11.16). Out of combat no one else heals in practice: ours alone.
    if own and own.kind == "food" then d, t = 0, 0 end
    -- The range only when the maximum changes (0.11.16): SetMinMaxValues
    -- re-lays the fill at once and cuts the easing (as B.SetRange avoids for
    -- the health bar). Set at every update, the watermark gave up a tick in
    -- one frame while the bar was still gliding up to it: its far end went
    -- back, then came again, at each tick of food.
    local plain = Num(max)
    if H.maxDirty or not ((plain and H.maxPlain == plain) or (not plain and IsSecret(max) and H.maxSecret)) then
        for _, b in ipairs({ direct, others, hot }) do pcall(b.SetMinMaxValues, b, 0, max) end
        H.maxPlain, H.maxSecret, H.maxDirty = plain, IsSecret(max), nil
        H.rangeSets = (H.rangeSets or 0) + 1
    end
    -- The game's own predictions, eased like the health bar too (0.11.10):
    -- set at once, they gave up a tick in one frame while the bar was still
    -- gliding up to it, so the far end stepped back and came again (seen
    -- while eating, the food not recognised as ours: the client predicted it).
    local Bz = ns.modules.Bars
    if not (Bz and Bz.Smooth and Bz.Smooth(direct, d)) then pcall(direct.SetValue, direct, d) end
    if not (Bz and Bz.Smooth and Bz.Smooth(others, t)) then pcall(others.SetValue, others, t) end
    -- Eased like the health bar itself: when a tick lands the fill gains a
    -- share and this layer gives one up at the same pace, so its far end
    -- stays where it is instead of stepping back and forth.
    local B = ns.modules.Bars
    if not (B and B.Smooth and B.Smooth(hot, h)) then pcall(hot.SetValue, hot, h) end
    H.last = { ownSecret = IsSecret(d), totalSecret = IsSecret(t), hot = h }
end

-- Leading piece width: one tick's share of the bar times the time since the
-- last tick (all plain numbers: the tick, the player's readable maximum,
-- the bar's width).
function H.Lead()
    if not lead then return end
    if not own or ns.db.healOverlay == false then lead:Hide() return end
    local now = GetTime()
    local left, per = H.OwnRemaining(now)
    if left ~= H.lastLeft then H.lastLeft = left H.Update() end    -- the watermark drops tick by tick
    -- No predicted piece in front of the fill any more (0.9.10): it fell
    -- back by a notch whenever a tick did not come as predicted. The bar and
    -- the watermark are eased by the client instead.
    lead:Hide()
    H.leadWidth = 0
    checkFood()
end

-- Sample for /nb test and the edit mode: the player bar at 55 % so the
-- missing part is there to draw in.
function H.SetTest(on)
    if not clip then return end
    H.testing = on and true or false
    local bar = C.me.hp
    if on then
        clip:Show()
        ns.modules.Bars.SetValue(bar, 55, 100, true)
        direct:SetMinMaxValues(0, 100) direct:SetValue(12)
        others:SetMinMaxValues(0, 100) others:SetValue(12)
        hot:SetMinMaxValues(0, 100) hot:SetValue(18)
    else
        bar.maxDirty = true
        H.maxDirty = true
        C.UpdatePlayerHealth()
        H.Update()
    end
end

function H.Apply() if ns.built then H.Update() end return true end

local function refresh() if ns.built then H.Update() end end
-- Diagnostics: amounts by source and what is drawn (start / tick / stop).
function H.Note(what)
    local db = NightbladeDB and NightbladeDB.diag
    if not db then return end
    db.healEvents = db.healEvents or {}
    local d, t, h = H.Read()
    local function size(f) return f and Num(Call(f.GetWidth, f)) or "?" end
    local e = { t = GetTime(), what = what, source = H.source, own = own and { kind = own.kind, total = own.total, ticks = own.ticks } or nil,
                ownLeft = (H.OwnRemaining()), hot = h, directSecret = IsSecret(d), totalSecret = IsSecret(t),
                clipShown = clip and clip:IsShown(), clipWidth = size(clip), hotWidth = size(hot), leadWidth = H.leadWidth }
    if #db.healEvents >= 60 then table.remove(db.healEvents, 1) end
    db.healEvents[#db.healEvents + 1] = e
end

ns.On("UNIT_HEAL_PREDICTION", refresh, "player")
ns.On("UNIT_HEALTH", refresh, "player")
ns.On("UNIT_MAXHEALTH", refresh, "player")
ns.Listen("BUILT", refresh)
ns.Listen("LAYOUT", function() H.Layout() end)
local acc = 0
ns.OnTick(function()
    acc = acc + 1
    if acc >= 10 then acc = 0 refresh() end        -- slow tick: once a second
end)
