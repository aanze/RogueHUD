-- « Kill marks », the numbers: what the player's bleeds still have to deal
-- to the target, and the Eviscerate estimate, worked out the way
-- DoesItDiePlus works them out, so that it can be switched off without
-- losing anything.
--
-- ADAPTED CODE. The method and parts of the logic below are adapted from
-- UsefulPlatesAndTooltips / DoesItDiePlus 0.9.155 by Ironship
-- (GPL-3.0-or-later), whose DoTInfo module is itself partly based on
-- Does It Die by Joe Greive (MIT). Files it comes from (under
-- Interface/AddOns/UsefulPlatesAndTooltips/):
--   Modules/DoTInfo/Core.lua         KNOWN_TICK_INTERVALS, newDot (tick interval
--                                    and count), remainingDamage, housekeep
--                                    (tick schedule, drop and expiry rules),
--                                    distanceToExpectedTick + onHiddenAmountHit
--                                    (tick timing when amounts are hidden),
--                                    AVOIDED_ACTIONS, avoidJustBefore,
--                                    onTargetAvoided, onTargetHit,
--                                    removeAvoidedDot, _resolveComboCheck
--   Modules/DoTInfo/Locale_frFR.lua  parseFinisher, parseDot (French wording)
--   Modules/DoTInfo/Modifiers.lua    DAMAGE_AMPLIFIERS (Hemorrhage, Improved
--                                    Kidney Shot), Amps.OnCast / Factor /
--                                    HitFactor / OnAvoided / OnHit
--   Modules/DoTInfo/DeathMark.lua    Parse, OnCast, WindowDamage, Entry
--   Modules/DoTInfo/Execute.lua      parseHit (low end of the row), estimate,
--                                    onCastSent / onCastSucceeded tally, learn,
--                                    learnAfterCombat (damage meter ratio)
--   Core/Meter.lua                   Meter.Totals (C_DamageMeter after a fight)
--   Modules/CastPrediction/Talents.lua  collectTree / NodeRank (talent rank;
--                                    used here for Improved Kidney Shot only)
-- Only what a rogue on our bars needs was kept, rewritten against Nightblade's
-- own helpers; nothing of that addon's namespace is used or required.
-- Adapted parts Copyright (c) 2026 Ironship. Nightblade is GPL-3.0-or-later:
-- see LICENSE and CREDITS.md.
local ADDON, ns = ...
local K = ns.modules.Kill
local M = {}
K.Model = M

local Call, IsSecret, Num, Str = ns.Call, ns.IsSecret, ns.Num, ns.Str

M.SOURCE_VERSION = "0.9.155"
M.WINDOW = 0.45                          -- TICK_MATCH_WINDOW (Core.lua)
M.INTERVAL = { rupture = 2, garrote = 3 } -- KNOWN_TICK_INTERVALS / DEFAULT_TICK_INTERVAL
M.MISSED_BEFORE_DROP = 2                 -- MISSED_TICKS_BEFORE_DROP
-- { window after the cast, look-back before it } (AVOIDED_ACTIONS)
M.AVOID = {
    MISS = { 0.15, 0.15 }, DODGE = { 0.15, 0.15 }, PARRY = { 0.15, 0.15 }, EVADE = { 0.15, 0.15 },
    IMMUNE = { 0.4, 0.25 }, DEFLECT = { 0.4, 0.25 }, RESIST = { 0.4, 0.25 }, REFLECT = { 0.4, 0.25 },
}
M.COMBO_CHECK = 0.5                      -- points settle, then a dropped bleed is judged again
M.COMBO_CAP = 5
M.HEMO = { bonus = 0.40, duration = 15, affects = { garrote = true, rupture = true } }
M.IKS = { ids = { 14174 }, perRank = 0.05, maxRank = 2,          -- Improved Kidney Shot
          affects = { garrote = true, rupture = true, evis = true } }
-- grace: how long after its end a mark waits for the burst to be seen
-- (the target's health changing); early: how soon before its end a health
-- change counts as the burst (1.0.2).
M.DM = { duration = 6, grace = 0.3, early = 0.05, over = 0.1, doubled = { garrote = true, rupture = true } }
M.LEARN = { min = 0.5, max = 3, cap = 10, retry = 0.5, tries = 20, critMult = 2 }

M.dots = {}      -- guid -> key -> dot
M.amps = {}      -- guid -> slot -> amp
M.marks = {}     -- guid -> Death Mark
local lastOutcome, lastCast, lastAmp, comboCheck, markCheck

-- The target's GUID, or a stand-in when the client hides it (K.TargetId).
local function targetGuid() return K.TargetId() end
M.TargetGuid = targetGuid
local function CP()
    local Rot = ns.modules.Rotation
    return Rot and Rot.CP and Rot.CP() or nil
end

local function diag(ev, extra) if K.Diag then K.Diag(ev, extra) end end

---------------------------------------------------------------------------
-- Descriptions (Core.lua parseDot / parseFinisher, Locale_frFR.lua)
---------------------------------------------------------------------------
local function description(id)
    local fn = (C_Spell and C_Spell.GetSpellDescription) or GetSpellDescription
    local d = Str(Call(fn, id))
    if not d then return nil end
    d = d:gsub("\194\160", " "):gsub("\226\128\175", " ")
    local before
    repeat
        before = d
        d = d:gsub("(%d)[,%. ](%d%d%d)%f[%D]", "%1%2")
    until d == before
    return d
end
M.Description = description

-- Garrote: the last "<n> damage over <s> sec" / "<n> points de dégâts ... en <s> s".
function M.ParseDot(d)
    if not d then return nil end
    local total, dur
    for a, s in d:gmatch("(%d+)%s*[%a ]-%s*damage over (%d+%.?%d*) sec") do total, dur = tonumber(a), tonumber(s) end
    if not total then
        for a, s in d:gmatch("(%d+)%s*points de dégâts[^%d.]*en%s+(%d+%.?%d*)%s*s") do total, dur = tonumber(a), tonumber(s) end
    end
    if total and dur and dur > 0 then return total, dur end
    return nil
end

-- Total and duration of a bleed cast now. Unknown points: the lowest entry
-- (no false skull; the method's choice).
function M.ParseBleed(key, cp)
    if key == "rupture" then
        local total, dur = K.RuptureTotal(math.max(1, math.min(cp or 1, 5)))
        return total, dur
    end
    if key == "garrote" then
        local id = ns.SPELLS.garrote and ns.SPELLS.garrote.known
        local total, dur = M.ParseDot(id and description(id))
        if total then return total, dur end
        return K.GarroteTotal()
    end
end

---------------------------------------------------------------------------
-- Bleeds (Core.lua newDot / remainingDamage / housekeep)
---------------------------------------------------------------------------
function M.NewDot(key, spellID, total, duration, cp, now)
    local interval = M.INTERVAL[key] or 3
    return { key = key, spellID = spellID, cp = cp, total = total, duration = duration, interval = interval,
             totalTicks = math.max(1, math.floor(duration / interval + 0.5)),
             appliedAt = now, expiresAt = now + duration, nextTickAt = now + interval,
             ticksSeen = 0, missed = 0, missedUnseen = 0, hiddenSlot = 0 }
end

-- dot.tick: the tick the server deals (1.5.0, M.RealTick); without it, the
-- description's own.
function M.Tick(dot) return dot.tick or dot.total / dot.totalTicks end

-- Amplifiers on that mob covering `key` at time `at` (Amps.Factor).
function M.Factor(guid, key, at)
    local amps = guid and M.amps[guid]
    if not amps then return 1 end
    local f = 1
    for _, a in pairs(amps) do
        -- 1.6.0: nor before its cast (a tick of the mark dealt before the
        -- Hemorrhage was counted with it once the Hemorrhage came).
        if at <= a.expiresAt and (not a.from or at >= a.from) and a.affects[key] then f = f * a.factor end
    end
    return f
end

function M.Remaining(dot, guid)
    if dot.nextTickAt > dot.expiresAt + dot.interval / 2 then return 0 end
    local ticksLeft = math.floor((dot.expiresAt - dot.nextTickAt) / dot.interval + 0.5) + 1
    local tick = M.Tick(dot)
    if not (guid and M.amps[guid]) then return ticksLeft * tick end
    local total = 0
    for i = 0, ticksLeft - 1 do
        total = total + tick * M.Factor(guid, dot.key, dot.nextTickAt + i * dot.interval)
    end
    return total
end

local function resolveComboCheck(now)
    local c = comboCheck
    if not c or now < c.at then return end
    comboCheck = nil
    local cast = c.cast
    if targetGuid() ~= cast.guid then diag("combo check", { spell = cast.key, result = "target changed, stays dropped" }) return end
    local points = CP()
    local landed
    if cast.comboRead then landed = points and points < cast.comboRead
    else landed = points and points > cast.builderRead end
    if not landed then diag("combo check", { spell = cast.key, result = "missed", points = points }) return end
    local dots = M.dots[cast.guid]
    local current = dots and dots[cast.key]
    local replacedExpired = current == nil and c.replaced and now > c.replaced.expiresAt + M.WINDOW
    if (current ~= c.replaced and not replacedExpired) or now >= c.dot.expiresAt then return end
    M.dots[cast.guid] = dots or {}
    M.dots[cast.guid][cast.key] = c.dot
    diag("combo check", { spell = cast.key, result = "landed, restored", points = points })
end

-- 1.3.0: a Death Mark cast right after an avoided hit. Until 1.2.0 the mark
-- was dropped there, silently: a white swing that missed just before the
-- cast was enough (seen in a journal: a mark with no estimate at all, its
-- burst on the meter). The avoid may be the swing or the mark itself, so the
-- combo points decide, as for the bleeds: a finisher that misses keeps them.
local function resolveMarkCheck(now)
    local c = markCheck
    if not c or now < c.at then return end
    markCheck = nil
    local mark = M.marks[c.guid]
    if mark ~= c.mark then return end
    local points = targetGuid() == c.guid and CP() or nil
    if points and points >= c.cp then
        M.marks[c.guid] = nil
        diag("death mark", { note = "missed: points kept", action = c.action, points = points })
        return
    end
    mark.unsure = nil
    diag("death mark", { note = "landed: the avoid was another hit", action = c.action, points = points or "unread" })
end

function M.Housekeep(now)
    now = now or GetTime()
    resolveComboCheck(now)
    resolveMarkCheck(now)
    local tg = targetGuid()
    for guid, dots in pairs(M.dots) do
        for key, dot in pairs(dots) do
            while dot.nextTickAt < now - M.WINDOW and dot.nextTickAt <= dot.expiresAt do
                dot.nextTickAt = dot.nextTickAt + dot.interval
                if dot.missed == 0 then dot.missedUnseen = 0 end
                dot.missed = dot.missed + 1
                -- Ticks due while the mob was not our target could not be seen.
                if guid ~= tg then dot.missedUnseen = dot.missedUnseen + 1 end
            end
            if dot.ticksSeen == 0 and dot.missed >= math.max(M.MISSED_BEFORE_DROP, dot.totalTicks) then
                dots[key] = nil
                diag("bleed dropped", { spell = key, reason = "never ticked" })
            elseif now > dot.expiresAt + M.WINDOW then
                dots[key] = nil
            end
        end
        if next(dots) == nil then M.dots[guid] = nil end
    end
    for guid, amps in pairs(M.amps) do
        for slot, a in pairs(amps) do if now > a.expiresAt then amps[slot] = nil end end
        if next(amps) == nil then M.amps[guid] = nil end
    end
    for guid, mark in pairs(M.marks) do
        if now > mark.expiresAt + M.DM.grace then M.FinishMark(guid) end
    end
end

---------------------------------------------------------------------------
-- Outcomes on the target (UNIT_COMBAT): avoids drop a fresh cast, hits land
-- it, and hits on the tick schedule count as ticks (amounts are hidden).
---------------------------------------------------------------------------
local function avoidJustBefore(guid)
    if not lastOutcome or lastOutcome.guid ~= guid or not lastOutcome.avoided then return nil end
    local w = M.AVOID[lastOutcome.action]
    if w and GetTime() - lastOutcome.at <= w[2] then return lastOutcome.action end
end

local function removeAvoided(cast, action)
    local dots = M.dots[cast.guid]
    if not dots or dots[cast.key] ~= cast.dot then return end
    if cast.previous then dots[cast.key] = cast.previous
    else dots[cast.key] = nil end
    diag("bleed avoided", { spell = cast.key, action = action, kept = cast.previous and "previous" or "none" })
    -- A finisher that misses keeps its points; a builder that lands gains one.
    if cast.comboRead or (cast.builderRead and cast.builderRead < M.COMBO_CAP) then
        comboCheck = { cast = cast, dot = cast.dot, replaced = dots[cast.key], at = GetTime() + M.COMBO_CHECK }
    end
end

local function onAvoided(guid, action)
    local now = GetTime()
    local window = (M.AVOID[action] or M.AVOID.RESIST)[1]
    lastOutcome = { guid = guid, avoided = true, action = action, at = now }
    if lastCast and lastCast.guid == guid then
        if now - lastCast.at > window then lastCast = nil
        elseif not lastCast.landedAt or action == "IMMUNE" then removeAvoided(lastCast, action) lastCast = nil end
    end
    if lastAmp and lastAmp.guid == guid then
        if now - lastAmp.at > window then lastAmp = nil
        elseif not lastAmp.landedAt then
            local amps = M.amps[guid]
            if amps and amps[lastAmp.slot] == lastAmp.amp then
                amps[lastAmp.slot] = lastAmp.previous
                diag("amp avoided", { amp = lastAmp.slot, action = action })
            end
            lastAmp = nil
        end
    end
end

local function onHit(guid)
    local now = GetTime()
    lastOutcome = { guid = guid, avoided = false, at = now }
    if lastCast and lastCast.guid == guid and not lastCast.landedAt then lastCast.landedAt = now end
    if lastAmp and lastAmp.guid == guid and not lastAmp.landedAt then lastAmp.landedAt = now end
end

-- distanceToExpectedTick (no projectile, no anchored first tick for hidden
-- physical ticks): distance to appliedAt + k x interval, and k.
local function distance(dot, now)
    local k = math.max(1, math.floor((now - dot.appliedAt) / dot.interval + 0.5))
    return math.abs(now - (dot.appliedAt + k * dot.interval)), k
end

-- 1.4.0, journal only ("bleed check" after each fight): per bleed, the
-- ticks seen on our target and what the model gave them, those inside a
-- Death Mark of ours apart, to set beside the meter's total. Two real
-- bursts came out 24 % and 68 % over their estimate with nothing to tell
-- why: the tick amounts are hidden in combat, the meter's totals are not.
local bleedTally = {}
M.bleedTally = bleedTally
local function tallyTick(guid, dot, now)
    local t = bleedTally[dot.spellID]
    if not t then
        t = { key = dot.key, ticks = 0, model = 0, marked = 0, markedModel = 0 }
        bleedTally[dot.spellID] = t
    end
    local v = M.Tick(dot) * M.Factor(guid, dot.key, now)
    t.ticks, t.model = t.ticks + 1, t.model + v
    local mark = M.marks[guid]
    if mark and not mark.unsure and now >= mark.castAt and now <= mark.expiresAt + M.WINDOW then
        t.marked, t.markedModel = t.marked + 1, t.markedModel + v
    end
end

local function onTickTiming(guid, now)
    local dots = M.dots[guid]
    if not dots then return end
    local best, bestD, bestK
    for _, dot in pairs(dots) do
        local d, k = distance(dot, now)
        if k > dot.hiddenSlot and d <= M.WINDOW and (not bestD or d < bestD) then best, bestD, bestK = dot, d, k end
    end
    if not best then return end
    best.ticksSeen = best.ticksSeen + 1
    best.missed, best.hiddenSlot = 0, bestK
    tallyTick(guid, best, now)
    best.nextTickAt = math.max(best.nextTickAt, best.appliedAt + (bestK + 1) * best.interval)
    M.seenTicks = (M.seenTicks or 0) + 1
end

-- action, school as UNIT_COMBAT gives them for the target.
function M.OnCombat(action, school)
    if IsSecret(action) then return end
    local guid = targetGuid()
    if not guid then return end
    action = Str(action)
    if M.AVOID[action] then return onAvoided(guid, action) end
    if action ~= "WOUND" and action ~= "ABSORB" then return end
    onHit(guid)
    -- Bleeds are Physical: only a readable Physical hit can be one of their ticks.
    if not IsSecret(school) and Num(school) == 1 then onTickTiming(guid, GetTime()) end
end

---------------------------------------------------------------------------
-- Talent rank (CastPrediction/Talents.lua collectTree / NodeRank, reduced to
-- one talent): the trait tree, else the legacy talent API, else the spell
-- known (rank 1). Read out of combat and kept.
---------------------------------------------------------------------------
local function plain(v) if IsSecret(v) or type(v) ~= "number" then return nil end return v end
local function readTable(v) if IsSecret(v) or type(v) ~= "table" then return nil end return v end

function M.TalentRank(ids)
    local want, names = {}, {}
    for _, id in ipairs(ids) do
        want[id] = true
        local n = Str(Call(C_Spell and C_Spell.GetSpellName, id))
        if n then names[n] = true end
    end
    local best
    local function note(sid, name, rank)
        rank = plain(rank)
        if rank and ((sid and want[sid]) or (name and names[name])) then best = math.max(best or 0, rank) end
    end
    if C_Traits and C_ClassTalents and C_ClassTalents.GetActiveConfigID then
        local cfg = plain(Call(C_ClassTalents.GetActiveConfigID))
        local info = cfg and readTable(Call(C_Traits.GetConfigInfo, cfg))
        local trees = info and readTable(info.treeIDs)
        for _, tree in ipairs(trees or {}) do
            local nodes = readTable(Call(C_Traits.GetTreeNodes, plain(tree)))
            for _, node in ipairs(nodes or {}) do
                local ni = readTable(Call(C_Traits.GetNodeInfo, cfg, plain(node)))
                local entries = ni and readTable(ni.entryIDs)
                if entries then
                    for _, entry in ipairs(entries) do
                        local ei = readTable(Call(C_Traits.GetEntryInfo, cfg, plain(entry)))
                        local def = ei and readTable(Call(C_Traits.GetDefinitionInfo, plain(ei.definitionID)))
                        local sid = def and (plain(def.spellID) or plain(def.overrideSpellID))
                        local name = sid and Str(Call(C_Spell and C_Spell.GetSpellName, sid))
                        local rank = 0
                        local active = readTable(ni.activeEntry)
                        if active and active.entryID == entry then rank = plain(active.rank) or 0 end
                        if #entries == 1 then
                            for _, f in ipairs({ "activeRank", "currentRank", "ranksPurchased" }) do
                                local v = plain(ni[f])
                                if v and v > rank then rank = v end
                            end
                        end
                        note(sid, name, rank)
                    end
                end
            end
        end
    end
    if best == nil and GetNumTalentTabs and GetTalentInfo then
        for tab = 1, plain(Call(GetNumTalentTabs)) or 0 do
            for i = 1, plain(Call(GetNumTalents, tab)) or 0 do
                local ok, name, _, _, _, rank = pcall(GetTalentInfo, tab, i)
                if ok and not IsSecret(name) and type(name) == "string" then note(nil, name, rank) end
            end
        end
    end
    if best and best > 0 then return best, "tree" end
    for _, id in ipairs(ids) do
        if ns.Bool(Call(IsPlayerSpell, id)) then return 1, "known" end
    end
    if best == 0 then return 0, "tree0" end
    return nil
end

local iksRank, iksAt
function M.IKSBonus(force)
    local now = GetTime()
    if force or iksAt == nil or (not ns.InCombat() and now - iksAt > 10) then
        local ok, r = pcall(M.TalentRank, M.IKS.ids)
        if ok then iksRank = r end
        iksAt = now
    end
    if not iksRank or iksRank <= 0 then return 0 end
    return math.min(iksRank, M.IKS.maxRank) * M.IKS.perRank
end

---------------------------------------------------------------------------
-- Casts
---------------------------------------------------------------------------
local cpAtSend
ns.On("UNIT_SPELLCAST_SENT", function() cpAtSend = CP() end, "player")

-- Death Mark (DeathMark.lua Parse): five rising (k, pct, cap) triples.
function M.ParseDeathMark(d)
    if not d then return nil end
    local text = d:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", " "):gsub("|n", " ")
    local nums = {}
    for n in text:gmatch("%d+") do nums[#nums + 1] = tonumber(n) end
    for s = 1, #nums - 14 do
        local ok, caps, pcts = true, {}, {}
        for k = 1, 5 do
            local i = s + 3 * (k - 1)
            if nums[i] ~= k or nums[i + 1] <= 0 or nums[i + 1] > 100 or nums[i + 2] <= nums[i + 1]
                or (k > 1 and nums[i + 2] <= caps[k - 1]) then ok = false break end
            pcts[k], caps[k] = nums[i + 1], nums[i + 2]
        end
        if ok then return caps, pcts end
    end
    return nil
end

local function castAmp(guid, slot, factor, duration, affects)
    if avoidJustBefore(guid) then diag("amp skipped", { amp = slot, why = "avoided just before" }) return end
    local now = GetTime()
    M.amps[guid] = M.amps[guid] or {}
    local previous = M.amps[guid][slot]
    -- from: since when it holds without a gap (a refresh keeps the first cast's time).
    local from = (previous and previous.expiresAt >= now) and (previous.from or previous.appliedAt) or now
    local amp = { factor = factor, affects = affects, appliedAt = now, from = from, expiresAt = now + duration }
    M.amps[guid][slot] = amp
    lastAmp = { guid = guid, slot = slot, amp = amp, previous = previous, at = now }
    diag("amp", { amp = slot, factor = factor, dur = duration })
end

function M.OnCast(key, spellID, cp)
    local guid = targetGuid()
    if not guid then return end
    local now = GetTime()
    M.Housekeep(now)
    if key == "hemo" then
        castAmp(guid, "hemo", 1 + M.HEMO.bonus, M.HEMO.duration, M.HEMO.affects)
        return
    end
    if key == "kidney" then
        local bonus = M.IKSBonus()
        if bonus > 0 then
            local pts = (cp and cp > 0) and cp or 1
            castAmp(guid, "kidney", 1 + bonus, 1 + math.min(5, pts), M.IKS.affects)
        end
        return
    end
    if key == "deathmark" or key == "rupture" or key == "garrote" then M.RecordTarget(spellID, guid) end
    if key == "deathmark" then
        local text = description(spellID)
        local caps, pcts = M.ParseDeathMark(text)
        if text then M.Store().dmText = text end      -- the rule as the game words it (journal only)
        if not caps then diag("death mark", { note = "description not read" }) return end
        local avoided = avoidJustBefore(guid)
        local n = math.max(1, math.min((cp and cp > 0) and cp or 1, #caps))
        local cdg, why = M.CdGFactor(pcts[n], n, spellID)
        local pct = pcts[n] * cdg
        local mark = { castAt = now, expiresAt = now + M.DM.duration, points = n, pct = pct, cap = caps[n], past = {}, onAt = now,
                       stand = K.stand and K.stand.n }
        -- 1.4.8, journal only: the cap's formula is in the client's data
        -- ((156 + 245 n + 0.04 n AP) x (1 + crit) x 1.5 x Coup de Grace at rank
        -- 4, build 71542); the five caps with the attack power and the crit
        -- read at the cast let it be checked, and the bleeds' own attack
        -- power part (done by the server, published nowhere) be measured.
        mark.caps = table.concat(caps, "/")
        mark.ap, mark.crit = M.Stats()
        M.marks[guid] = mark
        if M.dmTally then M.dmTally.cast = (M.dmTally.cast or 0) + 1 end     -- 1.9.4, see M.LearnDM
        markCheck = nil
        -- An avoid just before: kept, unsure until the points tell (the gauge
        -- waits); with the points spent unread, kept as it is.
        if avoided and cp and cp > 0 then
            mark.unsure = true
            markCheck = { guid = guid, mark = mark, cp = cp, action = avoided, at = now + M.COMBO_CHECK }
        end
        diag("death mark", { cp = n, pct = pct, read = pcts[n], cdg = cdg, cdgWhy = why, cap = caps[n],
            avoided = avoided or nil, check = mark.unsure and "points" or nil })
        return
    end
    if key ~= "rupture" and key ~= "garrote" then return end
    local total, dur = M.ParseBleed(key, key == "rupture" and cp or nil)
    if not total then
        diag("bleed cast", { key = key, cp = cp or "?", total = "unreadable" })
        return
    end
    M.dots[guid] = M.dots[guid] or {}
    local previous = M.dots[guid][key]
    local dot = M.NewDot(key, spellID, total, dur, key == "rupture" and (cp or 1) or 0, now)
    -- 1.5.0: the tick the server deals, not the description's.
    local described = dot.total / dot.totalTicks
    local ap, talent
    dot.tick, ap, talent = M.RealTick(key, described, dot.cp)
    diag("bleed cast", { key = key, cp = cp or "?", total = total, dur = dur,
        described = math.floor(described * 10 + 0.5) / 10, tick = math.floor(dot.tick * 10 + 0.5) / 10, ap = ap or "never read", talent = talent,
        id = guid:find("^plate:") and "plate" or guid:find("^target:") and "target" or "guid" })
    dot.unsure = key == "rupture" and cp == nil or nil
    M.dots[guid][key] = dot
    if previous then previous.replaced = nil end
    lastCast = { guid = guid, key = key, dot = dot, previous = previous, at = now,
                 comboRead = key == "rupture" and cp or nil,
                 builderRead = key == "garrote" and cpAtSend or nil }
    local avoided = avoidJustBefore(guid)
    if avoided then removeAvoided(lastCast, avoided) lastCast = nil end
end

ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
    local id = Num(spellID)
    local key = id and ns.SPELL_KEY[id]
    if not key then return end
    local Rot = ns.modules.Rotation
    local cp = Rot and Rot.CPSpent and Rot.CPSpent() or nil
    M.RecordCast(id, cp)
    local strike
    if M.DIRECT[key] or key == "evis" then strike = M.OnDirect(key, id, cp) end
    if key == "rupture" or key == "garrote" or key == "hemo" or key == "kidney" or key == "deathmark" then
        M.OnCast(key, id, cp)
        if K.Update then K.Update() end
        if ns.modules.Parity then ns.modules.Parity.OnBleedCast(key, cp) end
    elseif key == "evis" then
        M.TallyEvis(id, cp, strike)
    end
end, "player")

-- A stand-in key on a nameplate token lives as long as the plate: once it
-- is gone the token may go to another mob, so what was kept under it goes.
ns.On("NAME_PLATE_UNIT_REMOVED", function(_, token)
    local k = "plate:" .. tostring(token)
    -- A burst that killed the mob removes its plate at once, before the
    -- grace after the burst: it did happen, so it is counted (0.11.21; up
    -- to 0.11.20 it was dropped, and the learned ratio doubled: the meter
    -- had two bursts for one estimate).
    local mark = M.marks[k]
    if mark and GetTime() >= mark.expiresAt then M.FinishMark(k, "plate removed after the burst")
    elseif mark then M.KeepGone(k, mark, "plate removed") end
    if M.gone and M.gone.guid == k then M.gone.guid = nil end       -- the token may go to another mob
    M.dots[k], M.amps[k], M.marks[k], M.hitlog[k] = nil, nil, nil, nil
end)

-- The burst lands when the mark ends: the first change of the target's
-- health from then on is it. The estimate drops the burst in that very
-- frame, as the health bar starts falling (1.0.2: it was dropped up to half
-- a second later, on the next refresh after a grace; in between the health
-- had already lost the burst while the estimate still counted it, so the
-- slice announced a kill, then took it back).
function M.BurstCheck()
    local guid = targetGuid()
    local mark = guid and M.marks[guid]
    if not mark or mark.landed then return end
    if GetTime() >= mark.expiresAt - M.DM.early then
        mark.landed = true
        diag("dm landed", { late = math.floor((GetTime() - mark.expiresAt) * 1000) })
        if K.Update then K.Update() end
    end
end
ns.On("UNIT_HEALTH", function() M.BurstCheck() end, "target")

-- The player's melee attack power and crit chance, when they can be read.
function M.Stats()
    local base, pos, neg = Call(UnitAttackPower, "player")
    base, pos, neg = Num(base), Num(pos), Num(neg)
    local crit = Num(Call(GetCritChance))
    return base and (base + (pos or 0) + (neg or 0)) or nil, crit and math.floor(crit * 100 + 0.5) / 100 or nil
end

---------------------------------------------------------------------------
-- 1.5.0, the bleeds' real ticks. The descriptions say "increased by your
-- Attack Power" and give a total without that part: the server adds it, and
-- nothing publishes how much (the client's data has no coefficient). It was
-- measured on 15 solo fights of 2026-12-22 (attack power 714), where every
-- total of the damage meter is a whole number of ticks: Garrote 161.25 a
-- tick for 130.8 in the description, Rupture at 5 points 122.4 for 81.2,
-- both x1.4 under Hemorrhage, critical ticks at twice that. With the
-- client's base values (tools/spell_specs.md):
--   Garrote tick           = (109 + 0.0355 AP) x Opportunity
--   Rupture tick, n points = (41 + 5.58 n + 0.0354 AP) x Serrated Blades
-- The descriptions already hold the talents, Garrote's on the whole tick
-- and Rupture's on its base value only (812 = (41 x 1.3 + 5 x 5.58) x 10
-- ticks), so the real tick is the description's own plus what it leaves out:
--   Garrote: + talent x 0.0355 AP
--   Rupture: + (talent - 1) x per point x n + talent x 0.0354 AP
-- "per point" is read off the description (the tick at n points less the
-- tick at n - 1), so the other ranks follow. One attack power only was
-- measured for Rupture; Garrote has a second (a group, about 831: 0.0352).
-- 1.5.4: Rupture's attack power part is the same at every number of points
-- (1.5.0 scaled it with the points, from one 4-point fight read wrong).
-- Fights recorded hit by hit (2026-12-22) give a 4-point tick of 115.2,
-- not 108.6: 599 = one tick alone and three under Hemorrhage, to the
-- point, and 828, 829, 877 and 760 fit the same way.
-- Until 1.4.9 the ticks were the description's, and the one ratio learned
-- on the bursts made up for it: bursts fed by bleeds came out 8 to 25 %
-- low, bursts without a bleed 10 to 50 % high.
---------------------------------------------------------------------------
M.BLEED = {
    garrote = { ap = 0.0355, talent = { ids = { 14057 }, perRank = 0.04, maxRank = 5 } },          -- Opportunity
    rupture = { ap = 0.0354, talent = { ids = { 14171 }, perRank = 0.10, maxRank = 3 } },  -- Serrated Blades
}

-- Attack power and crit are hidden in combat: the last ones read are kept,
-- across sessions (a reload in the middle of a fight still has them).
local statsAt
function M.KnownStats(force)
    local now = GetTime()
    if force or statsAt == nil or now - statsAt >= 0.5 then
        statsAt = now
        local ap, crit = M.Stats()
        if ap or crit then
            local s = M.Store()
            if type(s.stats) ~= "table" then s.stats = {} end
            if ap then s.stats.ap = ap end
            if crit then s.stats.crit = crit end
        end
    end
    local kept = M.Store().stats
    if type(kept) ~= "table" then return nil, nil end
    return kept.ap, kept.crit
end
for _, ev in ipairs({ "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_ENTERING_WORLD" }) do
    ns.On(ev, function() if NightbladeDB then M.KnownStats(true) end end)
end
ns.On("UNIT_ATTACK_POWER", function() if NightbladeDB then M.KnownStats(true) end end, "player")

-- A bleed's talent: its factor and the rank read (as Coup de grace below:
-- read out of combat, kept for the fight).
local talentRank, talentAt = {}, {}
function M.BleedTalent(key)
    local t = M.BLEED[key] and M.BLEED[key].talent
    if not t then return 1 end
    local now = GetTime()
    if talentAt[key] == nil or (not ns.InCombat() and now - talentAt[key] > 10) then
        local ok, r = pcall(M.TalentRank, t.ids)
        talentRank[key] = ok and r or nil
        talentAt[key] = now
    end
    local r = talentRank[key]
    if type(r) ~= "number" or r <= 0 then return 1, r end
    return 1 + t.perRank * math.min(r, t.maxRank), r
end

-- The description's tick of a Rupture at n points less the one at n - 1.
function M.RupturePerPoint(cp)
    local function tickAt(n)
        local total, dur = K.RuptureTotal(n)
        if not (total and dur) then return nil end
        return total / math.max(1, math.floor(dur / M.INTERVAL.rupture + 0.5))
    end
    local n = math.max(1, math.min(cp or 1, M.COMBO_CAP))
    local a, b = tickAt(n > 1 and n or 2), tickAt(n > 1 and n - 1 or 1)
    if not (a and b) or a < b then return 0 end
    return a - b
end

-- The tick the server deals for a bleed cast now, critical hits apart, from
-- the description's tick. Also: the attack power used (nil: never read, the
-- part is left out) and the talent's factor.
function M.RealTick(key, described, cp)
    local spec = M.BLEED[key]
    if not spec then return described end
    local talent = M.BleedTalent(key)
    local ap = M.KnownStats()
    local tick = described
    if key == "rupture" then
        local n = math.max(1, math.min(cp or 1, M.COMBO_CAP))
        tick = tick + (talent - 1) * M.RupturePerPoint(n) * n + talent * spec.ap * (ap or 0)
    else
        tick = tick + talent * spec.ap * (ap or 0)
    end
    return tick, ap, talent
end

-- What a tick is worth on average, its critical hits counted (the bursts
-- and the damage expected; the kill estimate keeps the plain tick, the
-- least a bleed deals).
function M.CritFactor()
    local _, crit = M.KnownStats()
    return 1 + math.max(0, math.min(crit or 0, 100)) / 100 * ((M.LEARN.critMult or 2) - 1)
end

-- 1.4.6, journal only: what lands on the target while it is marked (hits,
-- critical ones, Physical or not, what could not be read). The amounts are
-- secret; the counts say whether a burst over its estimate had more hits or
-- more critical hits than the model counts.
function M.MarkSeen(action, indicator, school)
    local guid = targetGuid()
    local mark = guid and M.marks[guid]
    if not mark or GetTime() > mark.expiresAt then return end
    local s = mark.seen
    if not s then s = { hits = 0, crits = 0, phys = 0, other = 0, unread = 0 } mark.seen = s end
    if IsSecret(action) then s.unread = s.unread + 1 return end
    action = Str(action)
    if action ~= "WOUND" and action ~= "ABSORB" then return end
    s.hits = s.hits + 1
    if not IsSecret(indicator) and Str(indicator) == "CRITICAL" then s.crits = s.crits + 1 end
    if IsSecret(school) then s.unread = s.unread + 1
    elseif Num(school) == 1 then s.phys = s.phys + 1
    else s.other = s.other + 1 end
end

---------------------------------------------------------------------------
-- 1.5.3, journal only: every hit the target takes and every spell of ours,
-- with their times, kept with the fight (M.LogFight). The bleeds' critical
-- ticks move a burst by a quarter and the estimate only knows their
-- average. The game flags a critical hit on the target but names neither
-- the spell nor the source: a critical tick can only be told from a
-- critical swing by its time, and two real journals showed a swing and a
-- tick in the same frame. Whether the time is enough is to be measured, not
-- guessed: after a fight the meter's total for a bleed says how many of its
-- ticks were critical, and these lines say what a rule would have counted.
--   events: "<ms><action><school><flag>" (W wound, A absorb, M miss, D
--           dodge, P parry, B block, X other; school 1 = Physical, s =
--           hidden; "!" critical, "?" flag hidden; 1.8.3, to see what
--           the hits drawn as "0" are: "a" absorb, "b" block, "r" resist,
--           "g" glancing, "c" crushing, "~" any other flag)
--   casts:  "<ms>:<spell id>[:<combo points spent>]"
-- ms from the first line of the fight. Nothing reads them back.
---------------------------------------------------------------------------
M.REC = { lines = 200, fights = 40, idle = 20, targets = 40, control = 60 }
local REC_ACT = { WOUND = "W", ABSORB = "A", MISS = "M", DODGE = "D", PARRY = "P", BLOCK = "B" }
local REC_FLAG = { CRITICAL = "!", ABSORB = "a", BLOCK = "b", RESIST = "r", GLANCING = "g", CRUSHING = "c" }
local rec = { events = {}, casts = {}, targets = {}, ids = {}, control = {} }
local function recMs()
    local now = GetTime()
    -- Lines left by a cast long before the fight (a stealth opener given up) go.
    if rec.t0 and not ns.InCombat() and now - rec.last > M.REC.idle then rec.t0, rec.events, rec.casts, rec.targets, rec.ids, rec.control = nil, {}, {}, {}, {}, {} end
    if not rec.t0 then rec.t0 = now end
    rec.last = now
    return math.floor((now - rec.t0) * 1000 + 0.5)
end
function M.RecordEvent(action, indicator, school)
    if IsSecret(action) or #rec.events >= M.REC.lines then return end
    if not (ns.InCombat() or rec.t0) then return end
    local act = Str(action) or ""
    local flag = "?"
    if not IsSecret(indicator) then
        local name = Str(indicator) or ""
        flag = REC_FLAG[name] or (name ~= "" and "~" or "")
        -- 1.8.4: 19 fights showed actions and flags this list does not know
        -- ("X", "~", about one a fight): their names, counted, in the journal.
        if flag == "~" or not REC_ACT[act] then M.NoteName(act .. "/" .. name) end
    elseif not REC_ACT[act] then M.NoteName(act .. "/?") end
    local sch = IsSecret(school) and "s" or tostring(Num(school) or 0)
    rec.events[#rec.events + 1] = recMs() .. (REC_ACT[act] or "X") .. sch .. flag
end
-- diag.hitNames: "<action>/<flag>" -> how many times (at most 30 names).
function M.NoteName(key)
    local d = ns.Diag and ns.Diag.Root and ns.Diag.Root()
    if type(d) ~= "table" then return end
    d.hitNames = d.hitNames or {}
    local n = d.hitNames[key]
    if not n then
        local count = 0
        for _ in pairs(d.hitNames) do count = count + 1 end
        if count >= 30 then return end
    end
    d.hitNames[key] = (n or 0) + 1
end
function M.RecordCast(id, cp)
    if #rec.casts >= M.REC.lines then return end
    rec.casts[#rec.casts + 1] = recMs() .. ":" .. id .. (cp and (":" .. cp) or "")
end
-- 1.9.8, journal only: which target a bleed and a mark went on. Twice a
-- mark's burst counted no bleed 1.7 s after a Garrote (real burst 1.5 and
-- 2.4 times the estimate): another target, or the same one under another
-- id? "<ms>:<spell>:<kind><n>@<target changes>", n numbering the fight's
-- ids in the order met, kind g (guid), p (nameplate) or t (neither).
function M.RecordTarget(id, guid)
    if type(guid) ~= "string" or #rec.targets >= M.REC.targets then return end
    local ms = recMs()
    local n = rec.ids[guid]
    if not n then
        n = 0
        for _ in pairs(rec.ids) do n = n + 1 end
        n = n + 1
        rec.ids[guid] = n
    end
    local kind = guid:find("^plate:") and "p" or guid:find("^target:") and "t" or "g"
    rec.targets[#rec.targets + 1] = ms .. ":" .. id .. ":" .. kind .. n .. "@" .. (K.stand and K.stand.n or "?")
end
-- 1.12.1, journal only: when we lost and got back the control of our
-- character (a stun), as Control.lua reads it. The white swings of a mark
-- are counted by the time auto attack is on, and a stunned rogue does not
-- swing: the gauge went on climbing. Whether the game says so in a fight,
-- and how, is to be measured before the model changes. Control.lua writes
-- the line's text; its time is the fight's, as for the hits and the casts.
function M.RecordControl(text)
    if #rec.control >= M.REC.control then return end
    if not (ns.InCombat() or rec.t0) then return end
    rec.control[#rec.control + 1] = recMs() .. text
end
-- The fight's lines, handed over when it ends.
function M.TakeRecord()
    local out = rec
    out.stop = rec.t0 and math.floor((GetTime() - rec.t0) * 1000 + 0.5) or nil
    rec = { events = {}, casts = {}, targets = {}, ids = {}, control = {} }
    return out
end

---------------------------------------------------------------------------
-- 1.6.0: the mark's estimate built on the hits seen. Six solo fights
-- recorded hit by hit (2026-12-22, tools/spell_specs.md) showed what the
-- game's events give, though they name neither spell nor source:
--   - a strike's hit comes in the frame of its cast: its critical flag (or
--     its miss) is the strike's own;
--   - a bleed's tick lands within 100 ms of its schedule (cast + k x
--     interval): the hits in that window say whether it was critical. With
--     several hits there (a swing, the other bleed's tick), the time cannot
--     tell which is which: the tick takes their share of critical hits;
--   - the burst is the hit closest to the mark's end: never a tick.
-- So a strike in the mark counts its plain value, twice when critical,
-- nothing when avoided (it counted an average: a critical Eviscerate left a
-- burst 39 % under), and a tick already dealt counts as it was dealt. What
-- is still to come keeps the averages. Replayed on the six fights, the
-- final estimate is off by 5 % on average where it was off by 14 %.
-- Alone only: in a group the hits on the target are everybody's, and the
-- averages are kept (M.Solo).
---------------------------------------------------------------------------
M.HITLOG = { strike = 0.06, tick = 0.13, burst = 0.15, keep = 30 }
M.hitlog = {}                            -- per mob: { events = {}, pending = strike }
local fightStrikes = {}

function M.Solo()
    local grouped = Call(IsInGroup)
    return not IsSecret(grouped) and not grouped
end

local function claim(strike, e)
    e.use, strike.event = "strike", e
    if not e.bad then strike.state = e.avoid and "miss" or (e.crit and "crit" or "hit") end
end

-- A hit (or an avoid) on the target, kept with its time. Not Physical:
-- neither a strike of ours nor a bleed.
function M.NoteHit(action, indicator, school)
    if IsSecret(action) or not M.Solo() then return end
    local guid = targetGuid()
    if not guid then return end
    action = Str(action)
    local avoid = M.AVOID[action] and true or nil
    if not avoid and action ~= "WOUND" and action ~= "ABSORB" then return end
    local now = GetTime()
    local e = { at = now, avoid = avoid }
    if not avoid then
        if IsSecret(school) or IsSecret(indicator) then e.bad = true
        elseif Num(school) ~= 1 then return
        else e.crit = Str(indicator) == "CRITICAL" end
    end
    local log = M.hitlog[guid]
    if not log then log = { events = {} } M.hitlog[guid] = log end
    local list = log.events
    while list[1] and now - list[1].at > M.HITLOG.keep do table.remove(list, 1) end
    list[#list + 1] = e
    -- The first hit after a strike's cast is the strike's.
    local s = log.pending
    if s and not s.event and now - s.at <= M.HITLOG.strike then claim(s, e) log.pending = nil end
end

-- A strike of ours was cast: its hit follows in the same frame (the cast is
-- announced first); M.Settle looks before the cast when nothing followed.
function M.NoteStrike(guid, id, key)
    if not M.Solo() then return nil end
    local log = M.hitlog[guid]
    if not log then log = { events = {} } M.hitlog[guid] = log end
    local s = { at = GetTime(), id = id, key = key }
    log.pending = s
    if ns.InCombat() then fightStrikes[#fightStrikes + 1] = s end
    return s
end

-- What a strike stored in a mark: as it landed once its hit is known,
-- else the average (misses and critical hits in it).
local function strikeValue(s)
    if s.state and s.unit then
        if s.state == "miss" then return 0 end
        return s.unit * (s.state == "crit" and M.LEARN.critMult or 1)
    end
    return s.avg or 0
end

-- Strikes, burst and ticks whose time has come are told from the hits kept.
-- final: the mark is over, nothing more is waited for.
function M.Settle(guid, now, final)
    local log = guid and M.hitlog[guid]
    if not log then return end
    local H = M.HITLOG
    local s = log.pending
    if s and (final or now - s.at > H.strike) then
        if not s.event then
            for i = #log.events, 1, -1 do
                local e = log.events[i]
                if e.at < s.at - 0.001 then break end
                if not e.use and e.at <= s.at + 0.001 then claim(s, e) break end
            end
        end
        log.pending = nil
    end
    local mark = M.marks[guid]
    if mark and not mark.burstTold and (final or now >= mark.expiresAt + H.burst) then
        local best, bestD
        for _, e in ipairs(log.events) do
            local d = math.abs(e.at - mark.expiresAt)
            if not e.use and not e.avoid and d <= H.burst and (not bestD or d < bestD) then best, bestD = e, d end
        end
        if best then best.use = "burst" end
        mark.burstTold = true
    end
    for _, dot in pairs(M.dots[guid] or {}) do
        dot.seen = dot.seen or {}
        local k = (dot.settled or 0) + 1
        while true do
            local T = dot.appliedAt + k * dot.interval
            if T > now or T > dot.expiresAt + dot.interval / 2 then break end
            -- A tick near the mark's end waits for the burst to be told first.
            local closed = now >= T + H.tick and not (mark and not mark.burstTold and T + H.tick >= mark.expiresAt - H.burst)
            if not closed and not final then break end
            local n, crits, bad, one = 0, 0, false, nil
            for _, e in ipairs(log.events) do
                if not e.use and not e.avoid and math.abs(e.at - T) <= H.tick then
                    n, one = n + 1, e
                    if e.bad then bad = true elseif e.crit then crits = crits + 1 end
                end
            end
            -- at: the hit's own time when it is alone (for Hemorrhage: a tick
            -- in the frame of its cast takes the bonus).
            dot.seen[k] = (n > 0 and not bad) and { mult = 1 + crits / n * (M.LEARN.critMult - 1), at = n == 1 and one.at or nil } or nil
            if closed then dot.settled = k end
            k = k + 1
        end
    end
end

ns.On("UNIT_COMBAT", function(_, unit, action, indicator, amount, school)
    M.RecordEvent(action, indicator, school)
    M.NoteHit(action, indicator, school)
    M.MarkSeen(action, indicator, school)
    M.OnCombat(action, school)
end, "target")

---------------------------------------------------------------------------
-- Death Mark burst (DeathMark.lua WindowDamage / Entry, "dots" mode)
---------------------------------------------------------------------------
-- A bleed's ticks inside [from, to], amplifiers included, not doubled:
-- those already due (counted only once the bleed was seen ticking) and
-- those still to come. The window is at most a few ticks long. 1.5.0: at
-- their average worth, critical ticks counted (their amounts are hidden).
-- 1.6.0: a tick already dealt whose hit was seen counts as it was dealt
-- (critical or not, M.Settle), under the amplifiers of its own time.
local function ticksIn(dot, guid, from, to, now)
    local plain = M.Tick(dot)
    local tick = plain * M.CritFactor()
    local past, future = 0, 0
    local span = math.ceil(math.max(M.DM.duration, to - from) / dot.interval) + 2
    local last = dot.expiresAt + dot.interval / 2
    for k = -span, span do
        local at = dot.nextTickAt + k * dot.interval
        if at > dot.appliedAt and at <= last and at >= from and at <= to then
            local amount = tick * M.Factor(guid, dot.key, at)
            if at <= now then
                local seen = dot.seen and dot.seen[math.floor((at - dot.appliedAt) / dot.interval + 0.5)]
                if seen then past = past + plain * seen.mult * M.Factor(guid, dot.key, seen.at or at)
                elseif dot.ticksSeen > 0 then past = past + amount end
            else
                future = future + amount
            end
        end
    end
    return past, future
end

function M.WindowDamage(dot, mark, guid, now)
    local past, future = ticksIn(dot, guid, mark.castAt, mark.expiresAt, now)
    local double = M.DM.doubled[dot.key] and 2 or 1
    return past * double, future * double
end

-- 1.4.0, plain numbers for the rotation (Instinct's finisher) and for the
-- display: the ticks our bleeds on that mob will deal in the next `secs`
-- seconds (amplifiers included).
function M.BleedWithin(guid, secs, now)
    now = now or GetTime()
    local total = 0
    for _, dot in pairs(guid and M.dots[guid] or {}) do
        local _, f = ticksIn(dot, guid, now, now + secs, now)
        total = total + f
    end
    return total
end

-- 1.4.0, read-only: what a Death Mark cast now with `cp` points would
-- burst on that mob, as M.DeathMark would work it out at the cast: the
-- bleed ticks of the next M.DM.duration seconds (doubled for the keys of
-- M.DM.doubled, amplifiers included) + the white swings over the duration
-- (M.WhiteDps), x the stored share for the points (Coup de grace as in
-- M.OnCast), x the learned ratio, capped. nil when the mark's description
-- cannot be read (or the spell is not known).
function M.PredictMark(guid, cp, now)
    now = now or GetTime()
    local id = ns.SPELLS.deathmark and ns.SPELLS.deathmark.known
    if not id then return nil end
    local caps, pcts = M.ParseDeathMark(description(id))
    if not caps then return nil end
    local n = math.max(1, math.min((cp and cp > 0) and cp or 1, #caps))
    local pct = pcts[n] * (M.CdGFactor(pcts[n], n, id))
    local window = { castAt = now, expiresAt = now + M.DM.duration }
    local stored = 0
    for _, dot in pairs(guid and M.dots[guid] or {}) do
        local p, f = M.WindowDamage(dot, window, guid, now)
        stored = stored + p + f
    end
    stored = stored + (M.WhiteDps() or 0) * M.DM.duration
    return math.min(caps[n], stored * pct / 100 * M.DMRatio())
end

-- final (1.6.0): the mark is over; the estimate is worked out a last time
-- as of its end, every hit of its window told (the last refresh before the
-- end left the last ticks and strikes at their averages).
local function estimate(guid, mark, now, final)
    M.Settle(guid, final and GetTime() or now, final)
    if mark.strikes then
        local d = 0
        for _, s in ipairs(mark.strikes) do d = d + strikeValue(s) end
        mark.direct = d
    end
    local future = 0
    for _, dot in pairs(M.dots[guid] or {}) do
        local p, f = M.WindowDamage(dot, mark, guid, now)
        if p > 0 or mark.past[dot] then mark.past[dot] = p end
        future = future + f
    end
    -- Auto attacks: time spent attacking in the window so far, and the time
    -- left while still attacking.
    local whiteFuture = 0
    local dps = M.IntegrateWhite(mark, now, M.Attacking())
    -- 1.5.2: swings land and their damage a second is not learned yet: the
    -- estimate lacks a part (see M.LearnDM).
    if not dps and M.Attacking() then mark.blind = "white swings not learned yet" end
    if dps and M.Attacking() then whiteFuture = dps * math.max(0, mark.expiresAt - now) end
    local stored = future + (mark.direct or 0) + (mark.white or 0) + whiteFuture
    local bleeds = future
    for _, p in pairs(mark.past) do stored, bleeds = stored + p, bleeds + p end
    local burst = math.min(mark.cap, stored * mark.pct / 100 * M.DMRatio())
    if now <= mark.expiresAt then
        mark.est = burst
        -- 1.4.2, journal only: what the estimate is made of (stored damage,
        -- before the share and the learned ratio), to see which part runs low.
        mark.parts = mark.parts or {}
        mark.parts.bleeds, mark.parts.direct, mark.parts.white = bleeds, mark.direct or 0, (mark.white or 0) + whiteFuture
    end
    if final then
        -- Journal only: what the hits told (ticks seen in the window and how
        -- many critical, strikes by outcome).
        local ticks, crits, out = 0, 0, { hit = 0, crit = 0, miss = 0, unseen = 0 }
        for _, dot in pairs(M.dots[guid] or {}) do
            for k, seen in pairs(dot.seen or {}) do
                local at = dot.appliedAt + k * dot.interval
                if at >= mark.castAt and at <= mark.expiresAt then ticks, crits = ticks + 1, crits + seen.mult - 1 end
            end
        end
        for _, s in ipairs(mark.strikes or {}) do
            local st = (s.state and s.unit) and s.state or "unseen"
            out[st] = out[st] + 1
        end
        mark.told = string.format("ticks %d crit %.1f; strikes %d crit %d miss %d unseen %d", ticks, crits, out.hit, out.crit, out.miss, out.unseen)
    end
    return burst
end

function M.DeathMark(guid, now)
    local mark = guid and M.marks[guid]
    if not mark then return nil end
    if now > mark.expiresAt + M.DM.grace then M.FinishMark(guid) return nil end
    -- Burst seen: its damage is in the health now, no longer to come.
    if mark.landed then return nil end
    local burst = estimate(guid, mark, now)
    if burst < 1 then return nil end
    return burst
end

-- 1.3.0, for the Death Mark gauge (MarkGauge.lua): where a live mark stands,
-- read-only. nil without a mark on that id. Otherwise a table:
--   banked    what the mark already holds, as burst damage: the bleed ticks
--             already dealt in the window, the direct hits and the white
--             swings so far, x the stored share x the learned ratio, capped;
--   projected the whole estimate (what M.DeathMark works out: the ticks and
--             swings still to come added), never below banked;
--   cap, points, left (seconds to the end, 0 at least), duration, landed.
-- M.DeathMark is called first so the ticks seen and the swings are counted
-- up to now; it returns nothing once the burst landed, then the last
-- figures are kept.
function M.MarkCharge(guid, now)
    now = now or GetTime()
    resolveMarkCheck(now)
    local mark = guid and M.marks[guid]
    if not mark then return nil end
    M.DeathMark(guid, now)
    if M.marks[guid] ~= mark then return nil end      -- run out past its grace: finished
    if mark.unsure then return nil end                -- cast after an avoid: not known to be on yet
    local stored = (mark.direct or 0) + (mark.white or 0)
    for _, p in pairs(mark.past) do stored = stored + p end
    local banked = math.min(mark.cap, stored * mark.pct / 100 * M.DMRatio())
    return {
        banked = banked,
        projected = math.max(banked, mark.est or 0),
        cap = mark.cap,
        points = mark.points,
        left = math.max(0, mark.expiresAt - now),
        duration = M.DM.duration,
        landed = mark.landed and true or false,
        castAt = mark.castAt,
    }
end

---------------------------------------------------------------------------
-- Death Mark: learning from the real bursts (0.11.20). The burst's amount
-- is hidden in combat, and what the mark really stores is not fully
-- published (auto attacks? poisons? the Hemorrhage bonus?). A wrong guess
-- showed in game as a change of mind: the slice covered the whole health
-- until the burst, then fell short. So each burst's last estimate is kept;
-- after the fight the damage meter's total for Death Mark divided by those
-- estimates is blended into a ratio that scales every later estimate.
-- A mark whose mob died or vanished before the burst is not counted.
---------------------------------------------------------------------------
-- 1.9.6: the ratio followed the noise. 108 fights whose burst did not kill
-- (2026-12-22): the meter is 0.98 of the plain estimate (median), but one
-- fight is off by 16 % on average, and two at 1.55 and 1.59 took the ratio
-- from 1.04 to 1.145 in a minute; the estimates of the eight fights after
-- the last restart were no closer with the ratio than without (15 % and
-- 15 % off). A ratio never learned now counts as 1 seen 30 times (5 before)
-- and keeps the weight of 60 bursts (10 before): one fight moves it by 2 %
-- at most, a real change of the game is still followed within some thirty
-- bursts.
M.DMLEARN = { min = 0.3, max = 3, cap = 60, v = 8, prior = 30, killWithin = 2 }
local dmTally = { expected = 0, n = 0, list = {} }
M.dmTally = dmTally

function M.DMRatio()
    local s = M.Store().dmRatio
    -- Ratios learned before 0.11.21 counted a burst that killed its mob as
    -- never dealt (doubling the ratio); those learned before 1.5.0 made up
    -- for bleed ticks without their attack power part and their critical
    -- hits (about 1.2); the one learned in 1.5.1 came from an estimate that
    -- lacked its white swings (1.473); those learned up to 1.5.4 made up for
    -- ticks counted under a Hemorrhage cast after them (0.92 to 0.98, where
    -- the six fights replayed give 1); those learned up to 1.9.0 counted the
    -- bursts that killed their target, of which the meter shows only the
    -- health that was left (0.85 to 0.95); the one learned on 1.9.2 came
    -- from a fight of six marks for five bursts counted (1.147), the one of
    -- 1.9.4 and 1.9.5 from two fights at 1.55 and 1.59 (1.126): not used,
    -- learned again.
    if type(s) == "table" and s.v ~= M.DMLEARN.v then M.Store().dmRatio = nil return 1 end
    return type(s) == "table" and s.ratio or 1
end

---------------------------------------------------------------------------
-- 1.13.0: the window announced for a burst. On 131 real marks the burst
-- landed under the estimate half of the time: a number to the point says
-- more than the model knows. The gauge and the journal both take their
-- bounds here. The estimate itself does not change (the learned ratio is
-- built on it).
---------------------------------------------------------------------------
-- solo, group: the margins until enough fights are kept (in a group the
-- hits seen on the target are everybody's, the estimate is looser). Then
-- the margin that held for `share` of the last `keep` fights of the same
-- situation, rounded up to `step`, between `min` and `max`.
M.DMWINDOW = { solo = 0.15, group = 0.35, need = 12, keep = 60, share = 0.85, step = 0.05, min = 0.10, max = 0.50,
    soloEdge = 50, groupEdge = 100 }     -- the bounds are multiples of these
local EPS = 1e-6                         -- 1000 x 1.15 must not round up to the next step
M.dmMargin = {}                          -- solo / group: learned, nil while not

-- One situation's margin read from the kept fights, or nil. Only fights
-- with a single burst: the meter's total is then that burst's. As for the
-- learned ratio (M.LearnDM), a fight says nothing of the estimate when its
-- burst killed the target (the meter holds the health that was left), when
-- more marks were cast than bursts counted, or when the estimate lacked a
-- part.
local function marginFrom(log, grouped)
    local W = M.DMWINDOW
    local gaps = {}
    for i = #log, 1, -1 do
        local e = log[i]
        local bursts = type(e) == "table" and type(e.bursts) == "table" and e.bursts
        if bursts and #bursts == 1 and (e.group and true or false) == grouped and not e.killed and (e.cast == nil or e.cast == 1) then
            local est = type(bursts[1]) == "table" and not bursts[1].blind and bursts[1].est
            if type(est) == "number" and est >= 1 and type(e.meter) == "number" and e.meter > 0 then
                gaps[#gaps + 1] = math.abs(e.meter / est - 1)
                if #gaps >= W.keep then break end
            end
        end
    end
    if #gaps < W.need then return nil end
    table.sort(gaps)
    local gap = gaps[math.ceil(#gaps * W.share - EPS)]
    local steps = math.ceil(gap / W.step - EPS)
    return math.max(W.min, math.min(W.max, math.floor(steps * W.step * 100 + 0.5) / 100))
end

-- Reads up to 150 fights: at login and after each fight kept, never while
-- the gauge draws.
function M.LearnMargins()
    local log = M.Store().dmlog
    if type(log) ~= "table" then log = {} end
    M.dmMargin.solo, M.dmMargin.group = marginFrom(log, false), marginFrom(log, true)
end

function M.DMMargin(grouped)
    if grouped then return M.dmMargin.group or M.DMWINDOW.group end
    return M.dmMargin.solo or M.DMWINDOW.solo
end

-- lo, hi, margin for a whole estimate. grouped: nil reads it now; a hidden
-- answer counts as a group, the wider margin (M.Solo).
function M.MarkWindow(whole, cap, grouped)
    if grouped == nil then grouped = not M.Solo() end
    local m = M.DMMargin(grouped)
    local step = grouped and M.DMWINDOW.groupEdge or M.DMWINDOW.soloEdge
    local lo = math.max(step, math.floor(whole * (1 - m) / step + EPS) * step)
    local hi = math.min(cap, math.ceil(whole * (1 + m) / step - EPS) * step)
    return math.min(lo, hi), hi, m
end

-- 1.13.1: the last mark taken out of M.marks, for the display of its burst
-- (FloatText.lua). The burst's hit may be announced after the mark is gone:
-- the fight that ends (or the plate that goes) with it comes first. A real
-- fight, 2026-12-27: over 66 ms before the mark's computed end, its burst
-- 4 ms after that end, drawn as anybody's hit. Nothing is estimated nor
-- learned from it. guid: nil once its stand-in key may name another mob.
function M.KeepGone(guid, mark, why)
    if not mark then return end
    mark.dropped = why
    M.gone = { guid = guid, mark = mark }
end
-- The mark on the current target, or the last one gone if it was on it: cast
-- on it with no change of target since, or kept under the same key.
function M.MarkOrGone(id)
    local mark = id and M.marks[id]
    if mark then return mark end
    local g = M.gone
    if id and g and (g.guid == id or (g.mark.stand ~= nil and g.mark.stand == (K.stand and K.stand.n))) then return g.mark end
end

function M.FinishMark(guid, why)
    local mark = M.marks[guid]
    M.KeepGone(guid, mark, why or "finished")
    if mark and mark.est and mark.est >= 1 and not mark.tallied then estimate(guid, mark, mark.expiresAt, true) end
    M.marks[guid] = nil
    if mark and mark.est and mark.est >= 1 and not mark.tallied then
        mark.tallied = true
        -- The estimate without the learned ratio: the ratio is learned on it.
        dmTally.expected = dmTally.expected + mark.est / M.DMRatio()
        dmTally.n = dmTally.n + 1
        if mark.blind then dmTally.blind = mark.blind end
        -- 1.9.1: when the burst landed, and whether its plate went with it.
        dmTally.lastEnd = math.max(dmTally.lastEnd or 0, mark.expiresAt)
        if why == "plate removed after the burst" then dmTally.killed = why end
        local p = mark.parts or {}
        local seen = mark.seen or {}
        local function whole(v) return v and math.floor(v + 0.5) or nil end
        M.MarkOnTarget(mark, GetTime(), false)
        M.IntegrateControl(mark, GetTime())
        local lo, hi, margin = M.MarkWindow(mark.est, mark.cap)
        -- mark.rec: FloatText.lua completes "float" when a hit comes after this.
        mark.rec = {
            cp = mark.points, pct = whole(mark.pct * 10) / 10, cap = mark.cap, est = whole(mark.est), raw = whole(mark.est / M.DMRatio()),
            ratio = M.DMRatio(), bleeds = whole(p.bleeds), direct = whole(p.direct), white = whole(p.white),
            hits = seen.hits, crits = seen.crits, phys = seen.phys, other = seen.other, unread = seen.unread, why = why,
            onTarget = math.floor((mark.onSecs or 0) * 10 + 0.5) / 10,
            lost = not mark.ctlBlind and math.floor((mark.lostSecs or 0) * 10 + 0.5) / 10 or nil,
            lostBy = mark.ctlBlind and "unreadable" or mark.ctlBy,
            caps = mark.caps, ap = mark.ap, crit = mark.crit, blind = mark.blind, told = mark.told, float = mark.floats,
            -- 1.13.0: the window announced at the mark's end, to see later whether it held.
            lo = lo, hi = hi, margin = math.floor(margin * 100 + 0.5) / 100,
        }
        dmTally.list[#dmTally.list + 1] = mark.rec
        diag("dm burst", { est = math.floor(mark.est), raw = math.floor(mark.est / M.DMRatio()), cap = mark.cap, pct = mark.pct, why = why or "end of the mark",
            bleeds = p.bleeds and math.floor(p.bleeds + 0.5) or nil, direct = p.direct and math.floor(p.direct + 0.5) or nil,
            white = p.white and math.floor(p.white + 0.5) or nil })
    end
end

-- 1.9.9, journal only: how long of its window the marked target was the one
-- we had targeted. The white swings are counted for the whole window while
-- auto attack is on, whoever they land on (about 600 of an estimate of
-- 2000); in a group two estimates were 39 and 56 % too high, unexplained.
-- Before the model changes, the fights must show that the time on target
-- explains such gaps.
function M.MarkOnTarget(mark, now, on)
    local to = math.min(now, mark.expiresAt)
    if mark.onAt and to > mark.onAt then mark.onSecs = (mark.onSecs or 0) + (to - mark.onAt) end
    mark.onAt = on and now or nil
end

-- 1.12.1, journal only: how long of its window we had lost the control of
-- our character (bursts[].lost, seconds), and which of the game's answers
-- said so (bursts[].lostBy: "count", "control" or "spell", see Control.lua;
-- "unreadable" when none could be read at some point of the window, and
-- then no "lost"). The estimate does not use it yet.
M.control = {}                          -- lost: true / false, nil while not known; by: the answer read
function M.IntegrateControl(mark, now)
    local from, to = mark.ctlAt or mark.castAt, math.min(now, mark.expiresAt)
    if to > from then
        if M.control.lost then mark.lostSecs = (mark.lostSecs or 0) + (to - from) end
        if M.control.lost == nil then mark.ctlBlind = true else mark.ctlBy = M.control.by end
        mark.ctlAt = to
    end
end
function M.SetControl(lost, by)
    local now = GetTime()
    for _, mark in pairs(M.marks) do M.IntegrateControl(mark, now) end
    M.control.lost, M.control.by = lost, by
end

function M.LearnDM(totals, counted)
    if not counted or counted.n == 0 or counted.expected <= 0 then return end
    local name = Str(Call(C_Spell and C_Spell.GetSpellName, 1325758))
    local ids = {}
    for _, id in ipairs(ns.SPELLS.deathmark.ids) do ids[id] = true end
    local total = 0
    for id, amount in pairs(totals) do
        local n = Str(Call(C_Spell and C_Spell.GetSpellName, id))
        if ids[id] or (name and n == name) then total = total + amount end
    end
    if total <= 0 then diag("dm learn", { skipped = "no Death Mark row on the meter", bursts = counted.n }) return end
    -- 1.5.2, from a real journal: the first fight after the averages were
    -- started again had its burst estimated on the bleeds alone (1651 for
    -- 2432 dealt); the ratio became 1.473 at once and the next estimate came
    -- out 26 % high (2896 for 2294). An estimate that lacked a part says
    -- nothing about the ratio.
    if counted.blind then
        diag("dm learn", { skipped = "estimate without a part: " .. counted.blind, meter = total, expected = math.floor(counted.expected) })
        return
    end
    if counted.killed then
        diag("dm learn", { skipped = "a burst killed its target: " .. counted.killed, meter = total, expected = math.floor(counted.expected) })
        return
    end
    -- 1.9.4, from a real fight: six marks cast, five bursts counted (the
    -- sixth ended with the fight), the meter holding all six: 10666 for
    -- 8240 expected, and the ratio went from 1 to 1.147 in one fight; the
    -- next estimates came out high (3776 shown for 3062 dealt). The meter's
    -- total is compared only when every mark cast in the fight was counted.
    if counted.cast ~= counted.n then
        diag("dm learn", { skipped = string.format("%d marks cast, %d bursts counted", counted.cast or 0, counted.n), meter = total, expected = math.floor(counted.expected) })
        return
    end
    local ratio = total / counted.expected
    if ratio < M.DMLEARN.min or ratio > M.DMLEARN.max then
        diag("dm learn", { skipped = string.format("%.2fx the estimate", ratio), meter = total, expected = math.floor(counted.expected) })
        return
    end
    local s = M.Store()
    M.DMRatio()                          -- drops a ratio from an older model
    local old = type(s.dmRatio) == "table" and s.dmRatio or nil
    -- 1.5.2: a ratio never learned counts as 1 seen M.DMLEARN.prior times,
    -- so one fight (a lucky run of critical ticks moves a burst by a
    -- quarter) no longer sets it alone. Since 1.5.0 the estimate is built
    -- on the real ticks: replayed on 15 fights, the ratio is 0.98.
    local w = old and math.min(old.weight or 0, M.DMLEARN.cap) or M.DMLEARN.prior
    local blended = ((old and old.ratio or 1) * w + ratio * counted.n) / (w + counted.n)
    s.dmRatio = { ratio = math.floor(blended * 1000 + 0.5) / 1000, weight = w + counted.n, v = M.DMLEARN.v }
    diag("dm learn", { meter = total, expected = math.floor(counted.expected), bursts = counted.n, fight = math.floor(ratio * 1000 + 0.5) / 1000, ratio = s.dmRatio.ratio })
end

---------------------------------------------------------------------------
-- Death Mark: direct hits (0.11.15, our own addition). The mark stores a
-- share of all the rogue's damage, not only the bleeds'. Hit amounts are
-- hidden in combat, so each direct ability's average per cast (misses and
-- crits included) is learned from the damage meter after a fight, and each
-- cast on the marked mob inside the window adds that average. Eviscerate:
-- our estimate for the points spent. Auto attacks are not counted (the
-- swings on the mob cannot be told from the group's): the burst still errs
-- low, less than before. An ability never seen in a finished fight adds
-- nothing.
---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- Death Mark: Coup de grace (0.11.19). The talent raises "the damage and
-- storage rate" of Death Mark by 7 / 13 / 20 % (its tooltip; the client's
-- own talent tables only list its Eviscerate part). Applied to the stored
-- share when (a) the talent is known, (b) its own text names Death Mark,
-- (c) the Death Mark text still shows the base 12 % per point (not already
-- raised by the client, which would count it twice).
---------------------------------------------------------------------------
M.CDG = { ids = { 14162 }, pct = { 7, 13, 20 }, base = 12 }
local cdgRank, cdgAt
function M.CdGFactor(readPct, points, markId)
    if readPct ~= M.CDG.base * points then return 1, "text already raised" end
    local now = GetTime()
    if cdgAt == nil or (not ns.InCombat() and now - cdgAt > 10) then
        local ok, r = pcall(M.TalentRank, M.CDG.ids)
        if ok then cdgRank = r end
        cdgAt = now
    end
    if not cdgRank or cdgRank <= 0 then return 1, "talent not known" end
    local text, name = description(M.CDG.ids[1]), Str(Call(C_Spell and C_Spell.GetSpellName, markId))
    if text and name and not text:find(name, 1, true) then return 1, "talent without the Mark" end
    return 1 + M.CDG.pct[math.min(cdgRank, #M.CDG.pct)] / 100, "rank " .. cdgRank
end

---------------------------------------------------------------------------
-- Death Mark: auto attacks (0.11.19). The mark stores "the damage dealt by
-- your attacks": white swings too. Their damage per second (misses, crits,
-- both hands and armour included) is learned from the damage meter after
-- each fight (melee row / fight length, scaled by the weapon damage like the
-- hit averages); during the mark it is added for the time already spent
-- auto attacking in the window, and for the time left while still attacking.
-- Poisons are left out (spell damage, not named by the tooltip).
---------------------------------------------------------------------------
M.WHITE = { ids = { [6603] = true }, cap = 60, minFight = 3 }
M.autoAttack = false
-- The swings dealt in a mark's window up to now, at the attacking state
-- that held since the last count; returns the damage per second in use.
function M.IntegrateWhite(mark, now, wasAttacking)
    local dps = M.WhiteDps()
    if not (dps and dps > 0) then return nil end
    local from, to = mark.whiteAt or mark.castAt, math.min(now, mark.expiresAt)
    if to > from then
        if wasAttacking then mark.white = (mark.white or 0) + dps * (to - from) end
        mark.whiteAt = to
    end
    return dps
end
local function setAttacking(on)
    local now, was = GetTime(), M.Attacking and M.Attacking()
    for _, mark in pairs(M.marks) do M.IntegrateWhite(mark, now, was) end
    M.autoAttack = on
    if K.Update then K.Update() end
end
ns.On("PLAYER_ENTER_COMBAT", function() setAttacking(true) end)
ns.On("PLAYER_LEAVE_COMBAT", function() setAttacking(false) end)
local function attacking()
    if M.autoAttack then return true end
    return ns.Bool(Call(IsCurrentSpell, 6603)) == true
end
M.Attacking = attacking

function M.WhiteDps()
    local w = M.Store().white
    if type(w) ~= "table" or not w.dps then return nil end
    if w.ref and w.ref > 0 and M.weaponRef then return w.dps * M.weaponRef / w.ref end
    return w.dps
end

function M.LearnWhite(totals, duration)
    local total = 0
    for id in pairs(M.WHITE.ids) do total = total + (totals[id] or 0) end
    if not duration or duration < M.WHITE.minFight then return end
    if total <= 0 then diag("white learn", { skipped = "no auto attack row", secs = math.floor(duration) }) return end
    M.ReadWeapon("learn")
    local ref = M.weaponRef
    local s = M.Store()
    local old = type(s.white) == "table" and s.white or nil
    local w = old and math.min(old.weight or 0, M.WHITE.cap) or 0
    local oldDps = old and old.dps or 0
    if old and old.ref and old.ref > 0 and ref then oldDps = oldDps * ref / old.ref end
    local dps = (oldDps * w + total) / (w + duration)
    s.white = { dps = math.floor(dps * 10 + 0.5) / 10, weight = w + duration, ref = ref }
    diag("white learn", { meter = total, secs = math.floor(duration), dps = s.white.dps, ref = ref or "unreadable" })
end

-- The meter's rows after a fight, for the journal (which id is the melee).
local function meterRows(totals)
    local list = {}
    for id, amount in pairs(totals) do list[#list + 1] = { id = id, amount = amount } end
    table.sort(list, function(a, b) return a.amount > b.amount end)
    local out = {}
    for i = 1, math.min(#list, 8) do
        local e = list[i]
        out[#out + 1] = e.id .. ":" .. math.floor(e.amount) .. ":" .. (Str(Call(C_Spell and C_Spell.GetSpellName, e.id)) or "?")
    end
    return table.concat(out, " ; ")
end

local fightStart
ns.On("PLAYER_REGEN_DISABLED", function() fightStart = GetTime() end)

M.DIRECT = { sinister = true, hemo = true, backstab = true, ambush = true, ghostly = true, shank = true, gouge = true }
-- cap: the old average weighs at most this many casts (0.11.18: 10, was
-- 30, so a stronger character shows within a fight or two).
M.HITS = { cap = 10 }

-- The player's weapon damage (main hand average, attack power included),
-- read out of combat only (hidden in combat). Each learned average keeps the
-- value it was measured at, and is scaled by the current one: a gain in
-- attack power or a new weapon shows at once (0.11.18).
function M.ReadWeapon(why)
    if ns.InCombat() then return end
    local lo, hi = Call(UnitDamage, "player")
    local a, b = Num(lo), Num(hi)
    if a and b and b > 0 then
        local ref = math.floor((a + b) / 2 * 10 + 0.5) / 10
        if M.weaponRef ~= ref then diag("weapon ref", { ref = ref, was = M.weaponRef or "?", why = why }) end
        M.weaponRef = ref
    elseif not M.weaponNoted then
        M.weaponNoted = true
        diag("weapon ref", { why = why, unreadable = IsSecret(lo) and "secret" or tostring(lo) })
    end
end
for _, ev in ipairs({ "PLAYER_REGEN_ENABLED", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_ENTERING_WORLD" }) do
    ns.On(ev, function() M.ReadWeapon(ev) end)
end
ns.On("UNIT_ATTACK_POWER", function() M.ReadWeapon("UNIT_ATTACK_POWER") end, "player")
ns.On("UNIT_DAMAGE", function() M.ReadWeapon("UNIT_DAMAGE") end, "player")
ns.Listen("BUILT", function() M.ReadWeapon("login") end)
ns.Listen("BUILT", function() M.LearnMargins() end)

local function hitStore()
    local s = M.Store()                  -- defined further down (Eviscerate)
    if type(s.hitAvg) ~= "table" then s.hitAvg = {} end
    return s.hitAvg
end

function M.HitAverage(id)
    local h = hitStore()[id]
    if not h then return nil end
    if h.ref and h.ref > 0 and M.weaponRef then return h.avg * M.weaponRef / h.ref end
    return h.avg
end

local hitTally = {}
M.hitTally = hitTally

-- 1.6.0: a hit that is not critical. Learned from the meter and the hits
-- seen (M.LearnHits); until then the average less its critical part.
function M.HitUnit(id)
    local h = hitStore()[id]
    if not h then return nil end
    if h.unit then
        if h.ref and h.ref > 0 and M.weaponRef then return h.unit * M.weaponRef / h.ref end
        return h.unit
    end
    local avg = M.HitAverage(id)
    return avg and avg / M.CritFactor() or nil
end
-- Eviscerate, not critical: the description's middle x the learned ratio
-- (which is learned with the critical hits taken out).
function M.EvisUnit(cp, id)
    if not cp or cp < 1 then return nil end
    id = id or (ns.SPELLS.evis and ns.SPELLS.evis.known)
    local low, high = M.EvisRow(cp, id)
    if not low then return nil end
    return (low + high) / 2 * M.Ratio(id) * M.HitFactor(targetGuid(), "evis", GetTime())
end

-- Returns the strike (1.6.0), which learns later how it landed (M.NoteHit).
function M.OnDirect(key, id, cp)
    if M.DIRECT[key] and ns.InCombat() then hitTally[id] = (hitTally[id] or 0) + 1 end
    local guid = targetGuid()
    if not guid then return nil end
    local s = M.NoteStrike(guid, id, key) or { id = id, key = key }
    local mark = M.marks[guid]
    if not mark then return s end
    local now = GetTime()
    if now < mark.castAt or now > mark.expiresAt then return s end
    local est, src, unit
    if key == "evis" then est, src, unit = M.Execute(cp), "eviscerate estimate", M.EvisUnit(cp, id)
    else est, src, unit = M.HitAverage(id), "meter", M.HitUnit(id) end
    if not est or est <= 0 then
        mark.blind = "a direct hit's average not learned yet"       -- 1.5.2, as the white swings
        diag("death mark hit", { id = id, skipped = "average not learned yet" })
        return s
    end
    s.avg, s.unit = est, unit
    mark.strikes = mark.strikes or {}
    mark.strikes[#mark.strikes + 1] = s
    mark.direct = (mark.direct or 0) + est
    diag("death mark hit", { id = id, est = math.floor(est), unit = unit and math.floor(unit) or nil, src = src, stored = math.floor(mark.direct) })
    return s
end

-- units (1.6.0): per ability, what its casts of the fight came to in plain
-- hits (1 a hit, 2 a critical one, 0 a miss), when every one was seen.
function M.LearnHits(totals, counted, units)
    local s = hitStore()
    for id, casts in pairs(counted) do
        local total = totals[id]
        if total and total > 0 and casts > 0 then
            M.ReadWeapon("learn")
            local ref = M.weaponRef
            local old = s[id]
            local w = old and math.min(old.weight or 0, M.HITS.cap) or 0
            local oldAvg = old and old.avg or 0
            -- The old average brought to today's weapon damage first.
            if old and old.ref and old.ref > 0 and ref then oldAvg = oldAvg * ref / old.ref end
            local blended = (oldAvg * w + total) / (w + casts)
            s[id] = { avg = math.floor(blended + 0.5), weight = w + casts, ref = ref }
            local oldUnit, uw = old and old.unit, old and old.unit and math.min(old.uw or 0, M.HITS.cap) or 0
            if oldUnit and old.ref and old.ref > 0 and ref then oldUnit = oldUnit * ref / old.ref end
            local u = units and units[id]
            if u and u.casts == casts and u.open == 0 and u.n > 0 then
                oldUnit, uw = ((oldUnit or 0) * uw + total) / (uw + u.n), uw + u.n
            end
            if oldUnit then s[id].unit, s[id].uw = math.floor(oldUnit * 10 + 0.5) / 10, uw end
            diag("hit learn", { id = id, meter = total, casts = casts, avg = s[id].avg, unit = s[id].unit, hits = u and u.n or nil, ref = ref or "unreadable" })
        else
            diag("hit learn", { id = id, skipped = "no total on the meter", casts = casts })
        end
    end
end

-- The meter's total of each bleed beside the model's (ticks seen only:
-- ticks on a mob that was not our target are on the meter, not here).
function M.BleedCheck(totals, bleeds, duration)
    for id, t in pairs(bleeds or {}) do
        local meter = totals[id]
        diag("bleed check", { key = t.key, id = id, meter = meter or "none", ticks = t.ticks, model = math.floor(t.model + 0.5),
            marked = t.marked, markedModel = math.floor(t.markedModel + 0.5),
            ratio = (meter and t.model > 0) and math.floor(meter / t.model * 1000 + 0.5) / 1000 or nil,
            secs = duration and math.floor(duration + 0.5) or nil })
    end
end

-- job: that fight's reading, still to come (1.4.5). A real journal ended on
-- a fight whose burst had no meter total beside it: the game was reloaded
-- while the meter had not answered yet, and nothing said so. The reading is
-- now tried a last time when the game closes the session (a reload too),
-- and a reading given up because another fight started is written down.
-- 1.4.6: every fight with a burst is kept, across sessions (the journal is
-- emptied at each login and keeps its last lines only: of six marks of one
-- evening, two could still be read). Estimate, its parts, what was seen
-- during the mark, the meter's totals. Since 1.13.0 the margin of the
-- announced window is read back from it (M.LearnMargins).
M.DMLOG = { keep = 150, rows = 14 }
function M.LogFight(totals, duration, dm, bleeds, why)
    if not (dm and dm.list and #dm.list > 0) then return end
    local s = M.Store()
    if type(s.dmlog) ~= "table" then s.dmlog = {} end
    local e = { v = ns.VERSION, secs = duration and math.floor(duration + 0.5) or nil, bursts = dm.list, skipped = why, killed = dm.killed, cast = dm.cast }
    if type(date) == "function" then e.at = date("%m-%d %H:%M:%S") end
    -- In a group the hits seen on the target are everybody's (1.4.7: a
    -- dungeon evening showed 18 non-Physical hits in one mark).
    local grouped = Call(IsInGroup)
    if not IsSecret(grouped) and grouped then e.group = true end
    e.ap, e.crit = M.Stats()             -- after the fight (the cast's own are on each burst)
    e.session = M.meterSaid              -- 1.5.1: how the meter's session was read
    M.meterSaid = nil
    if totals then
        local ids, total = {}, 0
        for _, id in ipairs(ns.SPELLS.deathmark.ids) do ids[id] = true end
        for id, amount in pairs(totals) do if ids[id] then total = total + amount end end
        e.meter = math.floor(total)
        e.after = M.DMRatio()
        local list = {}
        for id, amount in pairs(totals) do list[#list + 1] = { id = id, amount = amount } end
        table.sort(list, function(a, b) return a.amount > b.amount end)
        local out = {}
        for i = 1, math.min(#list, M.DMLOG.rows) do out[#out + 1] = list[i].id .. ":" .. math.floor(list[i].amount) end
        e.rows = table.concat(out, " ")
        local b = {}
        for id, t in pairs(bleeds or {}) do
            b[#b + 1] = string.format("%s:%d/%d:%d:%d", tostring(t.key or id), t.ticks or 0, t.marked or 0, math.floor(t.model or 0), math.floor(totals[id] or 0))
        end
        table.sort(b)
        e.bleeds = table.concat(b, " ")     -- key : ticks seen / inside a mark : model : meter
    end
    -- 1.5.3: the fight's hits and casts (the last M.REC.fights fights only: they are long).
    if dm.rec then
        e.events, e.casts, e.recEnd = table.concat(dm.rec.events, " "), table.concat(dm.rec.casts, " "), dm.rec.stop
        if dm.rec.targets and #dm.rec.targets > 0 then e.targets = table.concat(dm.rec.targets, " ") end
        if dm.rec.control and #dm.rec.control > 0 then e.control = table.concat(dm.rec.control, " ") end
    end
    s.dmlog[#s.dmlog + 1] = e
    local old = s.dmlog[#s.dmlog - M.REC.fights]
    if old then old.events, old.casts, old.targets, old.control = nil, nil, nil, nil end
    while #s.dmlog > M.DMLOG.keep do table.remove(s.dmlog, 1) end
    M.LearnMargins()
end

local pendingLearn
local function learnHitsAfterCombat(counted, duration, triesLeft, dm, bleeds, job)
    if job and job.done then return end
    local function close()
        if job then job.done = true end
        if pendingLearn == job then pendingLearn = nil end
    end
    if ns.InCombat() then
        close()
        diag("hit learn", { skipped = "back in combat before the meter answered", bursts = dm and dm.n > 0 and dm.n or nil })
        M.LogFight(nil, duration, dm, bleeds, "back in combat before the meter answered")
        return
    end
    local totals, why = M.MeterTotals(triesLeft <= 0)
    if not totals then
        if why == "wait" and triesLeft > 0 and C_Timer and C_Timer.After then
            C_Timer.After(M.LEARN.retry, function() learnHitsAfterCombat(counted, duration, triesLeft - 1, dm, bleeds, job) end)
            return
        end
        close()
        diag("hit learn", { skipped = "meter: " .. tostring(why) })
        M.LogFight(nil, duration, dm, bleeds, "meter: " .. tostring(why))
        return
    end
    close()
    if next(counted) then M.LearnHits(totals, counted, job and job.units) end
    M.LearnWhite(totals, duration)
    M.LearnDM(totals, dm)
    M.LogFight(totals, duration, dm, bleeds)
    M.BleedCheck(totals, bleeds, duration)
    diag("meter rows", { rows = meterRows(totals) })
end

ns.On("PLAYER_REGEN_ENABLED", function()
    local counted = {}
    for id, n in pairs(hitTally) do counted[id] = n hitTally[id] = nil end
    local duration = fightStart and (GetTime() - fightStart) or nil
    fightStart = nil
    -- A burst already due is counted; one still to come when the fight ends
    -- (the mob died first) never happened: dropped, not counted.
    -- 1.13.1: bursts come from 91 ms before the computed end on (FloatText.lua,
    -- F.DM_WINDOW): a fight over that close to it had its burst too. It is
    -- kept in dmlog, marked as over right after the burst: it teaches nothing.
    local nowEnd = GetTime()
    for guid, mark in pairs(M.marks) do
        if nowEnd >= mark.expiresAt then M.FinishMark(guid)
        elseif nowEnd >= mark.expiresAt - M.DM.over then M.FinishMark(guid, "fight over")
        else
            M.KeepGone(guid, mark, "fight over")
            M.marks[guid] = nil
        end
    end
    local dm = { expected = dmTally.expected, n = dmTally.n, list = dmTally.list, blind = dmTally.blind, rec = M.TakeRecord() }
    -- 1.9.1: a burst that killed its target shows on the meter as the health
    -- that was left, not as what it would have dealt. 113 fights (2026-12-22):
    -- the meter is 0.97 to 0.99 of the plain estimate when the target lives
    -- on, 0.83 to 0.88 when the plate goes with the burst or the fight ends
    -- within 2 s of it; learned all the same, those had brought the ratio
    -- down to 0.85-0.95. Such a fight teaches nothing.
    dm.killed = dmTally.killed
    dm.cast = dmTally.cast
    if not dm.killed and dmTally.lastEnd and nowEnd - dmTally.lastEnd <= M.DMLEARN.killWithin then dm.killed = "fight over right after the burst" end
    -- 1.6.0: what each ability's casts came to in plain hits; the hits kept go.
    local units = {}
    for guid in pairs(M.hitlog) do M.Settle(guid, nowEnd, true) end
    for _, s in ipairs(fightStrikes) do
        if M.DIRECT[s.key] then
            local u = units[s.id] or { n = 0, open = 0, casts = 0 }
            units[s.id] = u
            u.casts = u.casts + 1
            if not s.state then u.open = u.open + 1
            elseif s.state ~= "miss" then u.n = u.n + (s.state == "crit" and M.LEARN.critMult or 1) end
        end
    end
    fightStrikes, M.hitlog = {}, {}
    dmTally.expected, dmTally.n, dmTally.list, dmTally.blind = 0, 0, {}, nil
    dmTally.lastEnd, dmTally.killed, dmTally.cast = nil, nil, nil
    local bleeds = {}
    for id, t in pairs(bleedTally) do bleeds[id] = t bleedTally[id] = nil end
    if next(counted) == nil and dm.n == 0 and next(bleeds) == nil and not (duration and duration >= M.WHITE.minFight) then return end
    if C_Timer and C_Timer.After then
        local job = { counted = counted, duration = duration, dm = dm, bleeds = bleeds, units = units }
        pendingLearn = job
        C_Timer.After(M.LEARN.retry, function() learnHitsAfterCombat(counted, duration, M.LEARN.tries, dm, bleeds, job) end)
    end
end)
-- Leaving (or reloading) with a reading still to come: one last try, now.
ns.On("PLAYER_LOGOUT", function()
    local j = pendingLearn
    if j and not j.done then learnHitsAfterCombat(j.counted, j.duration, 0, j.dm, j.bleeds, j) end
end)

-- Remaining damage on a mob: total, and per key (rupture, garrote, deathmark).
function M.Total(guid, now)
    now = now or GetTime()
    M.Housekeep(now)
    local by, total = {}, 0
    if not guid then return 0, by end
    for key, dot in pairs(M.dots[guid] or {}) do
        local d = M.Remaining(dot, guid)
        by[key] = d
        total = total + d
    end
    local burst = M.DeathMark(guid, now)
    if burst then by.deathmark = burst total = total + burst end
    return total, by
end

function M.Has(guid, key, now)
    local dot = guid and M.dots[guid] and M.dots[guid][key]
    return dot ~= nil and (now or GetTime()) < dot.expiresAt
end

---------------------------------------------------------------------------
-- Eviscerate (Execute.lua): the low end of the row for the points, times the
-- ratio learned from the damage meter, times the amplifiers on the mob
-- (Improved Kidney Shot). Learning: each cast adds the row's average (times
-- the amplifiers) to a tally; after the fight the meter's total for the
-- spell, crits taken out, divided by that tally, is blended into the ratio.
---------------------------------------------------------------------------
local function store()
    local db = NightbladeDB
    if type(db.killModel) ~= "table" then db.killModel = {} end
    if type(db.killModel.execRatios) ~= "table" then db.killModel.execRatios = {} end
    -- 1.5.1: what was learned up to 1.5.0 may come from a meter session
    -- holding several fights (see M.MeterTotals): the averages and ratios
    -- learned from the meter start again, once. A fight or two bring them
    -- back.
    local m = db.killModel
    if m.learnedV ~= 3 then
        if m.learnedV == nil and (m.hitAvg or m.white or m.dmRatio or next(m.execRatios)) then
            m.execRatios, m.hitAvg, m.white, m.dmRatio = {}, nil, nil, nil
            m.relearnFrom = ns.VERSION
        end
        -- 1.6.0: Eviscerate's ratio was learned with the average critical
        -- chance taken out of each fight's total, so one fight's reading
        -- came out a sixth under (no critical hit) or two thirds over (one).
        -- It is now learned on each fight's own hits (M.Learn): what was
        -- learned before weighs one cast, and a fight or two set it right.
        for _, r in pairs(m.execRatios) do
            if type(r) == "table" and (r.weight or 0) > 1 then r.weight = 1 end
        end
        m.learnedV = 3
    end
    return db.killModel
end
M.Store = store

local evisRead = {}
function M.EvisRow(cp, id)
    id = id or (ns.SPELLS.evis and ns.SPELLS.evis.known)
    if not (id and cp and cp >= 1) then return nil end
    local t, src = K.PerPoint(K.Numbers(id), 3), "description"
    if not t then
        t = K.EVIS_TABLE[id]
        src = t and "table (description ambiguous)" or "none"
    end
    if evisRead[id] ~= src then
        evisRead[id] = src
        diag("evis read", { id = id, source = src })
    end
    local p = t and t[math.min(cp, 5)]
    if not (p and p[1] and p[2]) then return nil end
    return p[1], p[2]
end

function M.Ratio(id)
    local s = store().execRatios[id]
    return s and s.ratio or 1, s ~= nil
end

function M.HitFactor(guid, key, now)
    return M.Factor(guid, key, now or GetTime())
end

-- hit, source ("measured" when a meter ratio is known, else "description").
function M.Execute(cp)
    if not cp or cp < 1 then return nil end
    local id = ns.SPELLS.evis and ns.SPELLS.evis.known
    local low = M.EvisRow(cp, id)
    if not low then return nil end
    local ratio, learned = M.Ratio(id)
    local now = GetTime()
    M.Housekeep(now)
    local hit = low * ratio * M.HitFactor(targetGuid(), "evis", now)
    return hit, learned and "measured" or "description"
end

local tally = {}
M.tally = tally
-- strike (1.6.0): the cast as M.OnDirect noted it; how it landed (critical,
-- missed) is known later, and the ratio is learned on that (M.Learn).
function M.TallyEvis(id, cp, strike)
    local pts = (cp and cp >= 1) and cp or 1
    local low, high = M.EvisRow(pts, id)
    if not low then return end
    local t = tally[id] or { casts = 0, expected = 0, list = {} }
    tally[id] = t
    t.casts = t.casts + 1
    if not (cp and cp >= 1) then t.unclear = "combo points unreadable at a cast" end
    local expected = (low + high) / 2 * M.HitFactor(targetGuid(), "evis", GetTime())
    t.expected = t.expected + expected
    t.list[#t.list + 1] = { strike = strike, expected = expected }
end

-- Core/Meter.lua: the player's per-spell damage once the fight is over.
-- The meter's "current" session as it stands: the totals per spell, and how
-- long the session is when the client says (nil otherwise).
function M.MeterRaw(final)
    local DM = C_DamageMeter
    if type(DM) ~= "table" or type(DM.GetCombatSessionSourceFromType) ~= "function" then return nil, "no meter" end
    if type(DM.IsDamageMeterAvailable) == "function" then
        local ok, available = pcall(DM.IsDamageMeterAvailable)
        if ok and available == false then return nil, "disabled" end
    end
    local kinds = (Enum and Enum.DamageMeterType) or {}
    local sessions = (Enum and Enum.DamageMeterSessionType) or {}
    local guid = Str(Call(UnitGUID, "player"))
    if not guid then return nil, "unreadable" end
    local ok, source = pcall(DM.GetCombatSessionSourceFromType, sessions.Current or 1, kinds.DamageDone or 0, guid)
    if not ok then return nil, "unreadable" end
    if IsSecret(source) or type(source) ~= "table" or IsSecret(source.combatSpells) or type(source.combatSpells) ~= "table" then
        return nil, "wait"
    end
    local list = source.combatSpells
    local n = #list
    if IsSecret(n) then return nil, "wait" end
    local out = {}
    for i = 1, n do
        local row = list[i]
        if not IsSecret(row) and type(row) == "table" then
            local id, amount = row.spellID, row.totalAmount
            if IsSecret(id) or IsSecret(amount) then return nil, "wait" end
            if type(id) == "number" and type(amount) == "number" and amount > 0 then out[id] = (out[id] or 0) + amount end
        end
    end
    if not final and next(out) == nil then return nil, "wait" end
    local secs
    if type(DM.GetSessionDurationSeconds) == "function" then
        local okD, d = pcall(DM.GetSessionDurationSeconds, sessions.Current or 1)
        if okD and not IsSecret(d) and type(d) == "number" and d > 0 then secs = d end
    end
    return out, nil, secs
end

---------------------------------------------------------------------------
-- 1.5.1, the meter's "current" session is not always one fight. A real
-- journal (2026-12-22, first fights after a login): the session still held
-- the last fight of the evening before, and every new fight was added to it
-- (Death Mark 2401, then 4326, then 5166; Rupture 2114, 2971, 3657: the
-- differences are whole ticks, 857 = 5 x 171.4 and 686 = 4 x 171.5). Read
-- as one fight, that taught 217 damage a second of white swings for about
-- 95, 707 a Hemorrhage for about 270, and a burst ratio of 1.86. So:
--   - what the meter showed before the fight is kept (read out of combat:
--     at login, after each fight; the last reading stands when a fight
--     starts);
--   - a session about as long as the fight is that fight's own, as before;
--   - a session clearly longer that still holds every row it showed before
--     the fight is a running total: the fight is the difference (unless the
--     fight before went unread: the difference would be two fights);
--   - a longer session that is not such a total is not this fight alone:
--     nothing is learned from it;
--   - a session that has not changed since before the fight has not been
--     written yet: read again.
-- The session's length comes from the client; where it cannot be read the
-- totals are taken as they are, as before (the journal says so).
---------------------------------------------------------------------------
M.METER = { slack = 1.5, margin = 3 }      -- "about as long": up to fight x slack + margin seconds
local meterLast, meterBase, meterNoted
local meterFight = {}

local function noteMeter()
    if ns.InCombat() then return end
    local totals, _, secs = M.MeterRaw(true)
    if totals then meterLast = { totals = totals, secs = secs, at = GetTime() } end
end
M.NoteMeter = noteMeter
local function noteLater()
    if not (C_Timer and C_Timer.After) then return end
    for _, delay in ipairs({ 1, 3, 6 }) do C_Timer.After(delay, noteMeter) end
end
ns.On("PLAYER_REGEN_DISABLED", function()
    noteMeter()
    -- The fight before ended and the meter was not read since: what is
    -- kept is older than that fight.
    local stale = meterFight.stop ~= nil and not (meterLast and meterLast.at >= meterFight.stop)
    meterBase, meterNoted = meterLast, nil
    if meterBase then meterBase.stale = stale or nil end
    meterFight.start, meterFight.stop = GetTime(), nil
end)
ns.On("PLAYER_REGEN_ENABLED", function() meterFight.stop = GetTime() noteLater() end)
ns.On("PLAYER_ENTERING_WORLD", function() noteMeter() noteLater() end)

local function sameTotals(a, b)
    for id, v in pairs(a) do if b[id] ~= v then return false end end
    for id, v in pairs(b) do if a[id] ~= v then return false end end
    return true
end
local function holds(totals, base)
    for id, v in pairs(base) do if (totals[id] or 0) < v then return false end end
    return true
end

function M.MeterTotals(final)
    local raw, why, secs = M.MeterRaw(final)
    if not raw then return nil, why end
    local base = meterBase
    local fight = meterFight.start and ((meterFight.stop or GetTime()) - meterFight.start) or nil
    local function note(what, extra)
        if meterNoted == what then return end
        meterNoted = what
        local e = { session = secs and math.floor(secs + 0.5) or "length not read", fight = fight and math.floor(fight + 0.5) or "?",
                    before = base and base.secs and math.floor(base.secs + 0.5) or nil, what = what }
        for k, v in pairs(extra or {}) do e[k] = v end
        M.meterSaid = tostring(e.session) .. " s: " .. what      -- kept with the fight (M.LogFight)
        diag("meter session", e)
    end
    if not ns.InCombat() then meterLast = { totals = raw, secs = secs, at = GetTime() } end
    if not (secs and fight) then
        note("taken as it is")
        return raw
    end
    local room = fight * M.METER.slack + M.METER.margin
    if base and base.secs and secs == base.secs and next(raw) and sameTotals(raw, base.totals) then
        if not final then return nil, "wait" end
        note("unchanged since before the fight")
        return nil, "unchanged since before the fight"
    end
    if secs <= room then
        note("the fight's own")
        return raw
    end
    if base and not base.stale and holds(raw, base.totals) then
        local out, n = {}, 0
        for id, amount in pairs(raw) do
            local d = amount - (base.totals[id] or 0)
            if d > 0 then out[id] = d n = n + 1 end
        end
        note("a running total: the fight is the difference", { rows = n })
        if n == 0 and not final then return nil, "wait" end
        return out
    end
    note("longer than the fight: not learned")
    return nil, "session longer than the fight"
end

function M.Learn(totals, counted)
    local ratios = store().execRatios
    local learned = 0
    for id, t in pairs(counted) do
        local total = totals[id]
        if t.unclear then
            diag("evis learn", { id = id, skipped = t.unclear })
        elseif not total or total <= 0 then
            diag("evis learn", { id = id, skipped = "no total on the meter", casts = t.casts })
        else
            local chance = Num(Call(GetCritChance)) or 0
            local factor = 1 + math.max(0, math.min(100, chance)) / 100 * (M.LEARN.critMult - 1)
            local ratio = total / factor / t.expected
            -- 1.6.0: every cast's hit seen: the fight's own critical hits
            -- and misses, not the average chance (one critical Eviscerate
            -- of a fight put the ratio two thirds too high).
            local told, open = 0, 0
            for _, c in ipairs(t.list or {}) do
                local st = c.strike and c.strike.state
                if not st then open = open + 1
                elseif st ~= "miss" then told = told + c.expected * (st == "crit" and M.LEARN.critMult or 1) end
            end
            local seen = t.list and #t.list == t.casts and open == 0 and told > 0
            if seen then ratio = total / told end
            if ratio < M.LEARN.min or ratio > M.LEARN.max then
                diag("evis learn", { id = id, skipped = string.format("%.2fx the description", ratio) })
            else
                local old = ratios[id]
                local weight = old and math.min(old.weight or 0, M.LEARN.cap) or 0
                local blended = ((old and old.ratio or 0) * weight + ratio * t.casts) / (weight + t.casts)
                ratios[id] = { ratio = math.floor(blended * 1000 + 0.5) / 1000, weight = weight + t.casts }
                learned = learned + 1
                diag("evis learn", { id = id, meter = total, casts = t.casts, crit = chance, ratio = ratios[id].ratio, hits = seen and "seen" or nil })
            end
        end
    end
    return learned
end

local function learnAfterCombat(counted, triesLeft)
    if ns.InCombat() then diag("evis learn", { skipped = "new fight before the meter was read" }) return end
    local totals, why = M.MeterTotals(triesLeft <= 0)
    if not totals then
        if why == "wait" and triesLeft > 0 and C_Timer and C_Timer.After then
            C_Timer.After(M.LEARN.retry, function() learnAfterCombat(counted, triesLeft - 1) end)
            return
        end
        diag("evis learn", { skipped = "meter: " .. tostring(why) })
        return
    end
    M.Learn(totals, counted)
    if K.Update then K.Update() end
end

ns.On("PLAYER_REGEN_ENABLED", function()
    local counted = {}
    for id, t in pairs(tally) do counted[id] = t tally[id] = nil end
    if next(counted) == nil then return end
    if C_Timer and C_Timer.After then
        C_Timer.After(M.LEARN.retry, function() learnAfterCombat(counted, M.LEARN.tries) end)
    end
end)
ns.On("PLAYER_TARGET_CHANGED", function()
    lastCast, lastAmp, lastOutcome = nil, nil, nil
    local now, current = GetTime(), targetGuid()
    for guid, mark in pairs(M.marks) do M.MarkOnTarget(mark, now, guid == current) end
end)
ns.Listen("BUILT", function() pcall(M.IKSBonus, true) end)

function M.Reset()
    NightbladeDB.killModel = nil
    store()
end
