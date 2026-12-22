-- Automatic diagnostics, saved in NightbladeDB.diag (reset at each login) so
-- they can be read from the SavedVariables file after a /reload. Nothing to
-- type. Every stored value goes through Enc / Field: a hidden value is
-- stored as the string "secret", never as itself.
local ADDON, ns = ...
local D = {}
ns.Diag = D

local Call, IsSecret = ns.Call, ns.IsSecret
local L = ns.L                -- the chat summary only; the journal stays in English

local CAP_CD, CAP_AURA, CAP_ERR, CAP_CAST = 260, 100, 30, 60
local t0 = GetTime()
local db                     -- NightbladeDB.diag

---------------------------------------------------------------------------
-- Secret-safe encoding
---------------------------------------------------------------------------
local function typeOf(v)
    local ok, t = pcall(type, v)
    return ok and t or "?"
end

-- A plain copy of a readable value; "secret" for a hidden one; the type
-- name for anything that is not a number, boolean or short string.
function D.Enc(v)
    if IsSecret(v) then return "secret" end
    local t = typeOf(v)
    if t == "number" or t == "boolean" then return v end
    if t == "string" then return #v > 160 and v:sub(1, 160) or v end
    if t == "nil" then return "nil" end
    return t
end
local Enc = D.Enc

-- "type=value", "type secret" or "absent", for one field.
function D.Field(v)
    if IsSecret(v) then return typeOf(v) .. " secret" end
    local t = typeOf(v)
    if t == "nil" then return "absent" end
    if t == "number" or t == "boolean" then return t .. "=" .. tostring(v) end
    if t == "string" then return "string=" .. v:sub(1, 80) end
    return t
end
local Field = D.Field

local function errText(err)
    if IsSecret(err) then return "secret" end
    return tostring(err)
end

local function since()
    return math.floor((GetTime() - t0) * 10 + 0.5) / 10
end

local function inCombat()
    local v = Call(InCombatLockdown)
    if IsSecret(v) then return "secret" end
    return v and true or false
end

local function push(list, cap, entry)
    if not db then return end
    if #list >= cap then
        table.remove(list, 1)
        db.counts.dropped = db.counts.dropped + 1
    end
    list[#list + 1] = entry
end
-- Shared with the other modules' journals (Pad.lua): capped ring, clock, combat flag.
D.Push, D.Since, D.InCombat = push, since, inCombat
function D.Root() return db end

---------------------------------------------------------------------------
-- Blocked / forbidden actions: which addon, which function, in combat or
-- not, and how long after our last /nb (Slash.lua stamps ns.lastSlash).
---------------------------------------------------------------------------
local CAP_BLOCKED = 40
local function blocked(event, addon, fn)
    if not db then return end
    db.blocked = db.blocked or {}
    local last = ns.lastSlash
    push(db.blocked, CAP_BLOCKED, { t = since(), ev = event, addon = Enc(addon), fn = Enc(fn), combat = inCombat(),
        sinceSlash = last and math.floor((GetTime() - last) * 10 + 0.5) / 10 or "none" })
end
ns.On("ADDON_ACTION_BLOCKED", blocked)
ns.On("ADDON_ACTION_FORBIDDEN", blocked)

function D.Error(where, err)
    if not db then return end
    db.counts.errors = db.counts.errors + 1
    local text = errText(err)
    for _, e in ipairs(db.errors) do
        if e.where == where and e.msg == text then e.n = e.n + 1 return end
    end
    if #db.errors >= CAP_ERR then return end
    db.errors[#db.errors + 1] = { where = where, msg = text, n = 1, t = since(), combat = inCombat() }
end

-- Runs fn in pcall; a failure goes to the diagnostics, never further.
local function guarded(where, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then D.Error(where, err) end
end

---------------------------------------------------------------------------
-- Cooldowns
---------------------------------------------------------------------------
local DOC_FIELDS = { "startTime", "duration", "isEnabled", "isActive", "modRate", "activeCategory",
                     "timeUntilEndOfStartRecovery", "isOnGCD" }

local function index(t, k) return t[k] end

-- Every field returned by C_Spell.GetSpellCooldown(query), as "type=value" strings.
local function describeInfo(query)
    if not (C_Spell and C_Spell.GetSpellCooldown) then return "no API" end
    local ok, info = pcall(C_Spell.GetSpellCooldown, query)
    if not ok then return "error: " .. errText(info) end
    if IsSecret(info) then return "secret table" end
    if typeOf(info) ~= "table" then return Field(info) end
    local out = {}
    local okPairs, perr = pcall(function()
        for k, v in pairs(info) do
            local key = IsSecret(k) and "secret key" or tostring(k)
            out[key] = Field(v)
        end
    end)
    if not okPairs then out["(pairs)"] = "error: " .. errText(perr) end
    for _, k in ipairs(DOC_FIELDS) do
        if out[k] == nil then
            local okI, v = pcall(index, info, k)
            out[k] = okI and Field(v) or "error"
        end
    end
    return out
end

local function describeDuration(id, ignoreGCD)
    if not (C_Spell and C_Spell.GetSpellCooldownDuration) then return "no API" end
    local ok, d = pcall(C_Spell.GetSpellCooldownDuration, id, ignoreGCD)
    if not ok then return "error: " .. errText(d) end
    if IsSecret(d) then return "secret" end
    local text = typeOf(d)
    local okI, isZero = pcall(index, d, "IsZero")
    if okI and not IsSecret(isZero) and typeOf(isZero) == "function" then
        local okZ, z = pcall(isZero, d)
        text = text .. ", IsZero " .. (okZ and Field(z) or ("error: " .. errText(z)))
    else
        text = text .. ", IsZero absent"
    end
    local okH, hsv = pcall(index, d, "HasSecretValues")
    if okH and not IsSecret(hsv) and typeOf(hsv) == "function" then
        local okV, v = pcall(hsv, d)
        text = text .. ", HasSecretValues " .. (okV and Field(v) or "error")
    end
    return text
end

function D.SnapCooldown(key, phase)
    if not db then return end
    local s = ns.SPELLS[key]
    local id = s and s.known
    if not id then return end
    local st = ns.cd and ns.cd[key] or {}
    local name = ns.GameSpellName(id)
    push(db.cd, CAP_CD, {
        t = since(), ev = "cd", key = key, id = id, phase = phase, combat = inCombat(),
        byId = describeInfo(id),
        byName = name and describeInfo(name) or "no name",
        durNoGCD = describeDuration(id, true),
        durGCD = describeDuration(id, false),
        state = Enc(st.cooling), why = Enc(st.why),
        castLeft = st.castUntil and math.floor((st.castUntil - GetTime()) * 10 + 0.5) / 10 or nil,
        learned = st.learned,
    })
end

local tracking = {}          -- key -> serial of the cast being followed

-- Every 2 s for 20 s, then every 15 s, until ready (at most 30 snapshots, ~6 min).
local function follow(key, serial, elapsed, n)
    if tracking[key] ~= serial or n > 30 then return end
    guarded("snap " .. key, D.SnapCooldown, key, "+" .. elapsed .. "s")
    local st = ns.cd and ns.cd[key]
    if st and st.cooling == false then return end   -- ready: the flip entry has the moment
    local nextIn = elapsed < 20 and 2 or 15
    C_Timer.After(nextIn, function() follow(key, serial, elapsed + nextIn, n + 1) end)
end

local function after(delay, fn)
    if C_Timer and C_Timer.After then C_Timer.After(delay, fn) end
end

-- Called by Cooldowns.lua for every successful player cast.
function D.Cast(id, key)
    if not db then return end
    db.counts.casts = db.counts.casts + 1
    local tracked = key and ns.cd and ns.cd[key] ~= nil
    local bleed = ns.BLEED_IDS[id] or ns.CC_IDS[id]
    if not (tracked or bleed) then return end
    push(db.cd, CAP_CD, { t = since(), ev = "cast", id = id, key = key, combat = inCombat() })
    if tracked then
        local serial = (tracking[key] or 0) + 1
        tracking[key] = serial
        guarded("snap " .. key, D.SnapCooldown, key, "0")
        after(0.2, function() guarded("snap " .. key, D.SnapCooldown, key, "+0.2s") end)
        after(1.5, function() guarded("snap " .. key, D.SnapCooldown, key, "+1.5s") end)
        after(2, function() follow(key, serial, 2, 1) end)
    end
    if bleed then
        after(0.3, function() guarded("aura snap", D.SnapAuras, "cast " .. id) end)
        after(1.5, function() guarded("aura snap", D.SnapAuras, "cast " .. id .. " +1.5s") end)
    end
end

function D.Flip(key, before, after_, why)
    if not db then return end
    db.counts.flips = db.counts.flips + 1
    push(db.cd, CAP_CD, { t = since(), ev = "flip", key = key, from = Enc(before), to = Enc(after_), why = Enc(why),
        combat = inCombat() })
end

---------------------------------------------------------------------------
-- Auras
---------------------------------------------------------------------------
local function method(obj, name, ...)
    local okI, fn = pcall(index, obj, name)
    if not okI or IsSecret(fn) or typeOf(fn) ~= "function" then return "absent" end
    local ok, a, b = pcall(fn, obj, ...)
    if not ok then return "error: " .. errText(a) end
    if IsSecret(b) or b ~= nil then return { Enc(a), Enc(b) } end
    return Enc(a)
end

-- Status of each native container: shape, unit, and its buttons.
function D.Containers()
    local A = ns.modules.Auras
    local out = {}
    if not A or not A.containers then return out end
    for name, info in pairs(A.containers) do
        local c = { created = info.created == true, err = info.err, sortEnum = info.sortEnum,
                    init = A.initCount and A.initCount[info.kind] or 0 }
        local failed = A.initFailed and A.initFailed[info.kind]
        if failed then
            c.initFailed = {}
            for step, msg in pairs(failed) do c.initFailed[step] = msg end
        end
        local f = info.frame
        if f then
            c.size = method(f, "GetSize")
            c.shown = method(f, "IsShown")
            c.visible = method(f, "IsVisible")
            c.alphaEff = method(f, "GetEffectiveAlpha")
            c.level = method(f, "GetFrameLevel")
            c.unit = method(f, "GetUnit")
            c.enabled = method(f, "IsEnabled")
            local n = method(f, "GetAuraGroupFrameCount", info.group)
            c.frames = n
            if typeOf(n) == "number" then
                local shown, hidden, secret, failedN, firstSize = 0, 0, 0, 0, nil
                for i = 1, math.min(n, 12) do
                    local okB, b = pcall(f.GetAuraGroupFrame, f, info.group, i)
                    if okB and b and not IsSecret(b) then
                        local okS, v = pcall(b.IsShown, b)
                        if not okS then failedN = failedN + 1
                        elseif IsSecret(v) then secret = secret + 1
                        elseif v then shown = shown + 1
                        else hidden = hidden + 1 end
                        if i == 1 then firstSize = method(b, "GetSize") end
                    else
                        failedN = failedN + 1
                    end
                end
                c.buttons = { shown = shown, hidden = hidden, secret = secret, denied = failedN, firstSize = firstSize }
            end
        end
        out[name] = c
    end
    return out
end

-- Every readable spell id of the player's own debuffs seen on a target
-- (out of combat only: the list readers raise in combat), with its name.
local function noteDebuff(sid, source)
    if not db or IsSecret(sid) or typeOf(sid) ~= "number" then return end
    db.debuffIds = db.debuffIds or {}
    local e = db.debuffIds[sid]
    if not e then
        e = { name = Enc(ns.SpellName(sid)), n = 0, source = source,
              bleedGroup = ns.BLEED_IDS[sid] == true, ccGroup = ns.CC_IDS[sid] == true }
        db.debuffIds[sid] = e
    end
    e.n = e.n + 1
end
D.NoteDebuff = noteDebuff

-- What C_UnitAuras lets addons read about the player's debuffs on the target.
local function readTargetAuras()
    local r = { exists = Enc(Call(UnitExists, "target")) }
    local get = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    if typeOf(get) ~= "function" then r.api = "GetAuraDataByIndex absent" return r end
    local count, ids, secret = 0, {}, 0
    for i = 1, 16 do
        local ok, a = pcall(get, "target", i, "HARMFUL|PLAYER")
        if not ok then r.err = errText(a) break end
        if IsSecret(a) then secret = secret + 1 count = count + 1
        elseif a == nil then break
        else
            count = count + 1
            local okI, sid = pcall(index, a, "spellId")
            ids[#ids + 1] = okI and Enc(sid) or "error"
            if okI then noteDebuff(sid, "list") end
        end
    end
    r.count, r.ids, r.secretEntries = count, ids, secret
    return r
end

function D.SnapAuras(reason)
    if not db then return end
    db.counts.auraSnaps = db.counts.auraSnaps + 1
    push(db.aura, CAP_AURA, { t = since(), reason = reason, combat = inCombat(),
        containers = D.Containers(), read = readTargetAuras() })
end

-- Out of combat the UNIT_AURA payload is readable: the player's own added
-- debuffs give their spell ids directly (in combat the payload is secret).
local function payloadIds(info)
    if IsSecret(info) or typeOf(info) ~= "table" then return end
    local okA, added = pcall(index, info, "addedAuras")
    if not okA or IsSecret(added) or typeOf(added) ~= "table" then return end
    for _, a in ipairs(added) do
        if not IsSecret(a) and typeOf(a) == "table" then
            local okP, mine = pcall(index, a, "isFromPlayerOrPlayerPet")
            local okH, harmful = pcall(index, a, "isHarmful")
            if okP and not IsSecret(mine) and mine == true and not (okH and not IsSecret(harmful) and harmful == false) then
                local okS, sid = pcall(index, a, "spellId")
                if okS then noteDebuff(sid, "UNIT_AURA") end
            end
        end
    end
end

local lastAura = 0
ns.On("UNIT_AURA", function(_, _, info)
    if not db then return end
    db.counts.auraEvents = db.counts.auraEvents + 1
    guarded("aura payload", payloadIds, info)
    local now = GetTime()
    if now - lastAura < 1.5 then return end
    lastAura = now
    guarded("aura snap", D.SnapAuras, "UNIT_AURA")
end, "target")
ns.On("PLAYER_TARGET_CHANGED", function()
    if not db then return end
    after(0.3, function() guarded("aura snap", D.SnapAuras, "target changed") end)
end)
-- Right after combat the lists are readable again: the debuffs still on the target.
ns.On("PLAYER_REGEN_ENABLED", function()
    if not db then return end
    after(0.2, function() guarded("aura snap", D.SnapAuras, "after combat") end)
end)

---------------------------------------------------------------------------
-- Target casts: what UnitCastingInfo / UnitChannelInfo return (1.60.1 order),
-- per event, at most once per 0.5 s per event name.
---------------------------------------------------------------------------
local CAST_FIELDS = { "name", "displayName", "textureID", "startTimeMs", "endTimeMs", "isTradeskill", "castID",
                      "notInterruptible", "castingSpellID", "castBarID", "delayTimeMs" }
local CHANNEL_FIELDS = { "name", "displayName", "textureID", "startTimeMs", "endTimeMs", "isTradeskill",
                         "notInterruptible", "spellID", "isEmpowered", "numEmpowerStages", "castBarID" }
local function describeReturns(fn, names)
    if typeOf(fn) ~= "function" then return "absent" end
    local r = { pcall(fn, "target") }
    if not r[1] then return "error: " .. errText(r[2]) end
    local out, any = {}, false
    for i, n in ipairs(names) do
        out[i .. " " .. n] = Field(r[i + 1])
        if IsSecret(r[i + 1]) or r[i + 1] ~= nil then any = true end
    end
    if not any then return "nothing" end
    return out
end

local lastCastEv = {}
function D.CastEvent(event)
    if not db then return end
    db.counts.castEvents = (db.counts.castEvents or 0) + 1
    -- Which target cast events this client fires at all (channel ones included).
    db.castEventCounts = db.castEventCounts or {}
    local key = event .. (inCombat() == true and ":combat" or ":ooc")
    db.castEventCounts[key] = (db.castEventCounts[key] or 0) + 1
    local now = GetTime()
    if lastCastEv[event] and now - lastCastEv[event] < 0.5 then return end
    lastCastEv[event] = now
    local st = ns.cd and ns.cd.kick or {}
    local R = ns.modules.Reminders
    local kickLayer = R and R.layers and R.layers.kick
    push(db.cast, CAP_CAST, {
        t = since(), ev = event, combat = inCombat(),
        hostile = Enc(ns.HostileTarget and ns.HostileTarget()),
        casting = describeReturns(UnitCastingInfo, CAST_FIELDS),
        channel = describeReturns(UnitChannelInfo, CHANNEL_FIELDS),
        castDuration = UnitCastingDuration and Field(Call(UnitCastingDuration, "target")) or "absent",
        channelDuration = UnitChannelDuration and Field(Call(UnitChannelDuration, "target")) or "absent",
        kick = { known = ns.SPELLS.kick.known, cooling = Enc(st.cooling), why = Enc(st.why),
                 level = ns.db and ns.db.reminders and ns.db.reminders.kick,
                 alert = ns.db and Enc(ns.db.interruptAlert), place = ns.db and ns.db.interruptPlace },
        before = { active = Enc(ns.cast and ns.cast.active), layerShown = kickLayer and Enc(kickLayer:IsShown()) or "none" },
    })
    -- How the event was handled, a moment later.
    after(0.05, function()
        local e = db.cast[#db.cast]
        if e and e.ev == event then
            e.after = { active = Enc(ns.cast and ns.cast.active),
                        notIntSecret = ns.cast and IsSecret(ns.cast.notInt) or false,
                        layerShown = kickLayer and Enc(kickLayer:IsShown()) or "none",
                        tagShown = ns.modules.CastBar and ns.modules.CastBar.tag and Enc(ns.modules.CastBar.tag:IsShown()) or "none",
                        interrupted = ns.modules.CastBar and ns.modules.CastBar.interrupted or false }
        end
    end)
end

---------------------------------------------------------------------------
-- Utilities: what the weapon-enchant and container APIs return (types,
-- secret or not), at login, entering / leaving combat and on changes.
---------------------------------------------------------------------------
local WEAPON_FIELDS = { "mhHas", "mhExpirationMs", "mhCharges", "mhEnchantID", "ohHas", "ohExpirationMs", "ohCharges", "ohEnchantID" }
function D.SnapUtilities(reason)
    if not db then return end
    db.utils = db.utils or {}
    local e = { t = since(), reason = reason, combat = inCombat() }
    local r = { pcall(GetWeaponEnchantInfo) }
    if not r[1] then e.weapon = "error: " .. errText(r[2])
    else
        e.weapon = {}
        for i, n in ipairs(WEAPON_FIELDS) do e.weapon[n] = Field(r[i + 1]) end
    end
    local C_C = C_Container
    if C_C then
        e.numSlots0 = Field(Call(C_C.GetContainerNumSlots, 0))
        e.itemID01 = Field(Call(C_C.GetContainerItemID, 0, 1))
        local info = Call(C_C.GetContainerItemInfo, 0, 1)
        if IsSecret(info) then e.itemInfo01 = "secret"
        elseif typeOf(info) == "table" then
            e.itemInfo01 = { hasLoot = Field(info.hasLoot), isLocked = Field(info.isLocked), itemID = Field(info.itemID),
                             stackCount = Field(info.stackCount) }
        else e.itemInfo01 = Field(info) end
    else
        e.container = "no C_Container"
    end
    e.tooltipInfo = C_TooltipInfo and typeOf(C_TooltipInfo.GetBagItem) or "absent"
    local cnt = (C_Item and C_Item.GetItemCount) or GetItemCount
    e.itemCount2892 = Field(Call(cnt, 2892))
    local P = ns.modules.Poisons
    if P then
        local rd = P.Read()
        e.poisonTime = {
            mhRawMs = rd and rd.mh.raw, mhTooltipS = P.TooltipSeconds(16), mhLeftS = rd and rd.mh.left,
            ohRawMs = rd and rd.oh.raw, ohTooltipS = P.TooltipSeconds(17), ohLeftS = rd and rd.oh.left,
        }
    end
    if P and NightbladeDB.poisons then
        e.learned = { mh = NightbladeDB.poisons.mh, oh = NightbladeDB.poisons.oh }
    end
    local L = ns.modules.Lockpick
    if L then e.boxes = #L.boxes e.lockSkill = Enc(L.Skill()) end
    -- What the skill list answers on this client (the lockpicking skill was not found by name).
    e.skillLines = typeOf(GetNumSkillLines) == "function" and Enc(Call(GetNumSkillLines)) or "no GetNumSkillLines"
    if typeOf(GetSkillLineInfo) == "function" then
        e.skillNames = {}
        for i = 1, math.min(25, ns.Num(Call(GetNumSkillLines)) or 0) do
            local name, _, _, rank = Call(GetSkillLineInfo, i)
            e.skillNames[i] = Enc(name) .. "=" .. tostring(Enc(rank))
        end
    end
    push(db.utils, 30, e)
end
-- Heal watermark data: which source, what it returned; HealPrediction's
-- API (UsefulPlatesAndTooltips), when loaded, beside it as a cross-check.
function D.SnapHeal(reason)
    if not db then return end
    local H = ns.modules.HealOverlay
    if not H then return end
    local root = _G.UsefulPlatesAndTooltips_API
    local e = { t = since(), reason = reason, combat = inCombat(),
        api = typeOf(root) == "table" and typeOf(root.Get) == "function" and (H.Api() and "HealPrediction found" or "HealPrediction absent / off") or "no UsefulPlatesAndTooltips_API",
        unitGetIncomingHeals = typeOf(UnitGetIncomingHeals) }
    local api = H.Api()
    if api then
        local r = { pcall(api.GetIncoming, "player") }
        e.getIncoming = r[1] and { direct = Field(r[2]), hot = Field(r[3]) } or ("error: " .. errText(r[2]))
    end
    if typeOf(UnitGetIncomingHeals) == "function" then
        e.incoming = Field(Call(UnitGetIncomingHeals, "player"))
        e.incomingOwn = Field(Call(UnitGetIncomingHeals, "player", "player"))
    end
    H.Read()
    e.source = H.source
    db.heal = db.heal or {}
    push(db.heal, 20, e)
end
ns.Listen("BUILT", function() guarded("heal snap", D.SnapHeal, "login") end)
ns.On("PLAYER_REGEN_DISABLED", function() after(1.5, function() guarded("heal snap", D.SnapHeal, "combat") end) end)
ns.Listen("BUILT", function() guarded("utils snap", D.SnapUtilities, "login") end)
ns.On("PLAYER_REGEN_DISABLED", function() after(1, function() guarded("utils snap", D.SnapUtilities, "combat") end) end)
ns.On("PLAYER_REGEN_ENABLED", function() guarded("utils snap", D.SnapUtilities, "after combat") end)
local lastInv = 0
ns.On("UNIT_INVENTORY_CHANGED", function()
    local now = GetTime()
    if now - lastInv < 5 then return end
    lastInv = now
    guarded("utils snap", D.SnapUtilities, "inventory")
end, "player")

---------------------------------------------------------------------------
-- Start-up record
---------------------------------------------------------------------------
local function template(name)
    if not (C_XMLUtil and C_XMLUtil.GetTemplateInfo) then return "no C_XMLUtil" end
    local ok, info = pcall(C_XMLUtil.GetTemplateInfo, name)
    if not ok then return "error: " .. errText(info) end
    if IsSecret(info) then return "secret" end
    return info ~= nil
end

local function exists(fn) return typeOf(fn) == "function" end

function D.RecordBuild()
    if not db then return end
    local A = ns.modules.Auras
    local build = { Call(GetBuildInfo) }
    db.client = { version = Enc(build[1]), build = Enc(build[2]), interface = Enc(build[4]) }
    db.apis = {
        issecretvalue = exists(issecretvalue),
        GetSpellCooldown = exists(C_Spell and C_Spell.GetSpellCooldown),
        GetSpellCooldownDuration = exists(C_Spell and C_Spell.GetSpellCooldownDuration),
        IsSpellUsable = exists(C_Spell and C_Spell.IsSpellUsable),
        LoadAddOn = exists(C_AddOns and C_AddOns.LoadAddOn),
        auraContainerLoad = A and A.load and {
            api = A.load.api, loadedBefore = A.load.before, pcallOk = A.load.ok,
            result = A.load.result, reason = A.load.reason,
        } or "not tried",
        auraContainerLoadedNow = C_AddOns and Enc(Call(C_AddOns.IsAddOnLoaded, "Blizzard_AuraContainer")) or "no C_AddOns",
        AuraContainerSortMethod = AuraContainerSortMethod ~= nil,
        CustomAuraContainerTemplate = template("CustomAuraContainerTemplate"),
        DisableUntrustedLayoutScriptsTemplate = template("DisableUntrustedLayoutScriptsTemplate"),
        GetAuraDataByIndex = exists(C_UnitAuras and C_UnitAuras.GetAuraDataByIndex),
        GetPlayerAuraBySpellID = exists(C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID),
        C_Timer = exists(C_Timer and C_Timer.After),
    }
    db.spells = {}
    for key, s in pairs(ns.SPELLS) do
        local known = {}
        for _, id in ipairs(s.ids) do
            known[#known + 1] = string.format("%d:%s/%s", id, Field(Call(IsPlayerSpell, id)), Field(Call(IsSpellKnown, id)))
        end
        db.spells[key] = { known = s.known, name = Enc(s.known and ns.SpellName(s.known)), ranks = known }
    end
    db.containers = D.Containers()
    for _, key in ipairs(ns.COOLDOWN_ORDER) do guarded("snap " .. key, D.SnapCooldown, key, "build") end
end

ns.On("ADDON_LOADED", function(_, name)
    if name ~= ADDON then return end
    if type(NightbladeDB) ~= "table" then NightbladeDB = {} end
    t0 = GetTime()
    db = {
        addon = ns.VERSION,
        started = date and date("%Y-%m-%d %H:%M:%S") or nil,
        note = "reset at each login; values hidden by the game are stored as 'secret'",
        counts = { dropped = 0, errors = 0, casts = 0, flips = 0, auraEvents = 0, auraSnaps = 0, castEvents = 0 },
        cd = {}, aura = {}, cast = {}, errors = {},
    }
    NightbladeDB.diag = db
end)

---------------------------------------------------------------------------
-- 1.6.2, journal only, for the rotation editor's spell picker to come: what
-- the client lets an addon read of the spellbook out of combat. Which
-- functions exist, the tabs, and for each spell its id, name, kind and
-- passive flag; for the castable ones the start of the description (the
-- seconds an effect lasts are to be read from it). Both ways of reading the
-- book are tried: the tables (C_SpellBook) and the older functions.
---------------------------------------------------------------------------
D.SPELLBOOK = { lines = 12, spells = 220, old = 6 }
function D.SnapSpellbook()
    if not db or inCombat() ~= false then return end
    local Str, Num, Bool = ns.Str, ns.Num, ns.Bool
    local B = C_SpellBook
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
    local r = { lines = {}, spells = {}, old = {}, bank = Enc(bank) }
    r.apis = {
        skillLines = exists(B and B.GetNumSpellBookSkillLines), lineInfo = exists(B and B.GetSpellBookSkillLineInfo),
        itemInfo = exists(B and B.GetSpellBookItemInfo), passiveNew = exists(C_Spell and C_Spell.IsSpellPassive),
        tabs = exists(GetNumSpellTabs), tabInfo = exists(GetSpellTabInfo), oldItemInfo = exists(GetSpellBookItemInfo),
        oldItemName = exists(GetSpellBookItemName), passiveOld = exists(IsPassiveSpell),
    }
    local describe = (C_Spell and C_Spell.GetSpellDescription) or GetSpellDescription
    if r.apis.skillLines and r.apis.lineInfo then
        local n = Num(Call(B.GetNumSpellBookSkillLines))
        r.count = n or Enc(Call(B.GetNumSpellBookSkillLines))
        for i = 1, math.min(n or 0, D.SPELLBOOK.lines) do
            local info = Call(B.GetSpellBookSkillLineInfo, i)
            if typeOf(info) == "table" and not IsSecret(info) then
                local offset, items = Num(info.itemIndexOffset) or 0, Num(info.numSpellBookItems) or 0
                r.lines[#r.lines + 1] = { name = Enc(info.name), offset = offset, n = items, offSpec = Enc(info.offSpecID), guild = Enc(info.isGuild) }
                for j = offset + 1, offset + items do
                    if #r.spells >= D.SPELLBOOK.spells or not r.apis.itemInfo then break end
                    local it = Call(B.GetSpellBookItemInfo, j, bank)
                    if typeOf(it) == "table" and not IsSecret(it) then
                        local id = Num(it.spellID) or Num(it.actionID)
                        local passive = Bool(it.isPassive)
                        local e = { line = i, id = id or Enc(it.spellID), name = Enc(it.name), sub = Enc(it.subName), kind = Enc(it.itemType),
                                    passive = passive, off = Bool(it.isOffSpec) or nil }
                        if id and not passive then
                            local d = Str(Call(describe, id))
                            e.desc = d and d:sub(1, 200) or Enc(Call(describe, id))
                        end
                        r.spells[#r.spells + 1] = e
                    else
                        r.spells[#r.spells + 1] = { line = i, index = j, info = Enc(it) }
                    end
                end
            else
                r.lines[#r.lines + 1] = { index = i, info = Enc(info) }
            end
        end
    end
    if r.apis.tabs and r.apis.tabInfo then
        local n = Num(Call(GetNumSpellTabs))
        r.tabs = n or Enc(Call(GetNumSpellTabs))
        for i = 1, math.min(n or 0, D.SPELLBOOK.lines) do
            local name, _, offset, items = Call(GetSpellTabInfo, i)
            local tab = { name = Enc(name), offset = Enc(offset), n = Enc(items), first = {} }
            offset, items = Num(offset) or 0, Num(items) or 0
            for j = offset + 1, math.min(offset + items, offset + D.SPELLBOOK.old) do
                local kind, id = Call(GetSpellBookItemInfo, j, "spell")
                local e = { kind = Enc(kind), id = Enc(id), name = Enc(Call(GetSpellBookItemName, j, "spell")) }
                if r.apis.passiveOld then e.passive = Enc(Call(IsPassiveSpell, j, "spell")) end
                tab.first[#tab.first + 1] = e
            end
            r.old[#r.old + 1] = tab
        end
    end
    db.spellbook = r
end
ns.On("SPELLS_CHANGED", function()
    if db and not db.spellbook then after(2, function() guarded("spellbook snap", D.SnapSpellbook) end) end
end)

ns.Listen("BUILT", function()
    after(4, function() guarded("spellbook snap", D.SnapSpellbook) end)
    guarded("build record", D.RecordBuild)
    -- Aura button restrictions are applied at PLAYER_ENTERING_WORLD: look again later.
    after(3, function()
        if db then db.containersLater = D.Containers() end
    end)
end)

---------------------------------------------------------------------------
-- /nb diag: short summary in the chat (player-facing: through L)
---------------------------------------------------------------------------
function D.Summary()
    local Print = ns.Print
    if not db then Print(L["diagnostics: nothing recorded."]) return end
    local c = db.counts
    Print(L("diagnostics: %d cooldown entries, %d aura entries, %d enemy cast entries, %d spells cast, %d flips, %d errors (%d entries dropped).",
        #db.cd, #db.aura, #db.cast, c.casts, c.flips, c.errors, c.dropped))
    local A = ns.modules.Auras
    if A and A.containers then
        for name, info in pairs(A.containers) do
            local fmt = info.created and "  container %s: created, buttons initialised: %d" or "  container %s: absent (%s), buttons initialised: %d"
            if info.created then Print(L(fmt, name, A.initCount[info.kind] or 0))
            else Print(L(fmt, name, tostring(info.err), A.initCount[info.kind] or 0)) end
        end
    end
    for _, key in ipairs(ns.COOLDOWN_ORDER) do
        local st = ns.cd and ns.cd[key]
        if st and ns.SPELLS[key].known then
            local fmt = st.cooling == true and "  %s: on cooldown (signal: %s)" or st.cooling == false and "  %s: ready (signal: %s)" or "  %s: unknown (signal: %s)"
            Print(L(fmt, key, tostring(st.why)))
        end
    end
    local last = db.errors[#db.errors]
    if last then Print(L("  last error: %s: %s", tostring(last.where), tostring(last.msg))) end
    Print(L["full detail in the SavedVariables file (NightbladeDB.diag) after /reload."])
end

---------------------------------------------------------------------------
-- Probe, journal only (diag.combatLog): does the game give addons its
-- combat log? The first reading of this client (RogueProbe) got no event at
-- all, which is why the hits are told by their time. The player asked why,
-- when the game's own log names each spell.
-- 1.9.2 read in game: COMBAT_LOG_EVENT_UNFILTERED never fires,
-- CombatLogGetCurrentEventInfo does not exist, and the combat log window
-- (ChatFrame2) got 1282 lines an addon can hook, readable outside a fight
-- (the six kept were crafts). 1.9.4 asks the rest: are the lines of a fight
-- readable, which carry a number, which chat events of the first clients
-- (CHAT_MSG_COMBAT_*, CHAT_MSG_SPELL_*) exist here and what they carry.
-- 1.9.4 read in game: none of those chat events exists, the window only
-- listens to crafts, experience and the like, and no line came through its
-- AddMessage in a session of fights: the game draws its combat lines
-- another way. 1.9.5 asks the last thing left: can the lines the window
-- holds be read back after a fight (GetNumMessages / GetMessageInfo), and
-- do the functions the game's own log is refilled with exist
-- (CombatLogGetNumEntries, C_CombatLog).
-- 1.9.5 read in game: the lines of a fight do come through AddMessage (373
-- in a session), but their text is a token the game alone can draw
-- ("|Ky3140|k"), in the fight and read back after it; C_CombatLog has
-- filters and limits, nothing that returns an entry. The text is closed.
-- 1.9.6, the one thing a line still tells is when it came: a trace of the
-- first fights (L: a line, T: a hit on the target, P: a hit on the player,
-- C: a cast of ours, in ms), to see whether the lines fall on our own hits
-- (the window's filter chooses which lines there are).
-- Nothing reads it back.
---------------------------------------------------------------------------
D.COMBATLOG = { samples = 8, perEvent = 3, events = {
    "CHAT_MSG_COMBAT_SELF_HITS", "CHAT_MSG_COMBAT_SELF_MISSES", "CHAT_MSG_SPELL_SELF_DAMAGE",
    "CHAT_MSG_SPELL_PERIODIC_CREATURE_DAMAGE", "CHAT_MSG_SPELL_PERIODIC_HOSTILEPLAYER_DAMAGE",
    "CHAT_MSG_COMBAT_PARTY_HITS", "CHAT_MSG_SPELL_PARTY_DAMAGE", "CHAT_MSG_COMBAT_FRIENDLYPLAYER_HITS",
    "CHAT_MSG_SPELL_FRIENDLYPLAYER_DAMAGE", "CHAT_MSG_COMBAT_CREATURE_VS_SELF_HITS", "CHAT_MSG_COMBAT_HOSTILE_DEATH",
    "CHAT_MSG_SPELL_AURA_GONE_OTHER", "CHAT_MSG_COMBAT_XP_GAIN", "CHAT_MSG_TRADESKILLS",
    "COMBAT_TEXT_UPDATE", "COMBAT_LOG_EVENT", "COMBAT_LOG_EVENT_UNFILTERED",
} }
local function logRoot()
    if not db then return nil end
    db.combatLog = db.combatLog or { chat = 0, chatFight = 0, chatHidden = 0, fight = {}, numbers = {}, events = {}, windows = {},
                                     fn = exists(CombatLogGetCurrentEventInfo) }
    return db.combatLog
end
D.COMBATLOG.trace = 600
local traceFrom
local function trace(code, ...)
    if inCombat() ~= true then return end
    local r = logRoot()
    if not r then return end
    r.trace = r.trace or {}
    if #r.trace >= D.COMBATLOG.trace then return end
    local now = GetTime()
    traceFrom = traceFrom or now
    local parts = { code, tostring(math.floor((now - traceFrom) * 1000 + 0.5)) }
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        parts[#parts + 1] = IsSecret(v) and "s" or (typeOf(v) == "number" and tostring(math.floor(v * 100 + 0.5) / 100) or tostring(v))
    end
    r.trace[#r.trace + 1] = table.concat(parts, " ")
end
D.CombatTrace = trace
ns.On("UNIT_COMBAT", function(_, unit, action, flag, _, school)
    if unit ~= nil and not IsSecret(unit) and unit ~= "target" then return end
    trace("T", action, flag == "" and "-" or flag, school)
end, "target")
ns.On("UNIT_COMBAT", function(_, unit, action)
    if unit ~= nil and not IsSecret(unit) and unit ~= "player" then return end
    trace("P", action)
end, "player")
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
    if unit ~= nil and not IsSecret(unit) and unit ~= "player" then return end
    trace("C", spellID)
end, "player")
ns.On("PLAYER_REGEN_ENABLED", function() trace("E") end)
local logFrame = CreateFrame("Frame")
logFrame:SetScript("OnEvent", function(_, event, a1, a2)
    local r = logRoot()
    local e = r and r.events[event]
    if typeOf(e) ~= "table" then return end
    e.n = e.n + 1
    if #e.first < D.COMBATLOG.perEvent then e.first[#e.first + 1] = { t = since(), combat = inCombat(), a1 = Field(a1), a2 = Field(a2) } end
end)
ns.Listen("BUILT", function()
    local r = logRoot()
    if not r then return end
    for _, event in ipairs(D.COMBATLOG.events) do
        if r.events[event] == nil then
            r.events[event] = pcall(logFrame.RegisterEvent, logFrame, event) and { n = 0, first = {} } or "refused"
        end
    end
    -- the chat windows by name, and what the combat log window listens to
    for i = 1, 10 do
        local name = exists(GetChatWindowInfo) and Call(GetChatWindowInfo, i) or nil
        if typeOf(name) == "string" and not IsSecret(name) and name ~= "" then r.windows[#r.windows + 1] = i .. "=" .. tostring(name) end
    end
    if exists(GetChatWindowMessages) then
        local ok, list = pcall(function() return { GetChatWindowMessages(2) } end)
        if ok and typeOf(list) == "table" then
            local out = {}
            for i = 1, math.min(#list, 60) do out[i] = IsSecret(list[i]) and "secret" or tostring(list[i]) end
            r.groups = table.concat(out, " ")
        end
    end
    local frame = ChatFrame2
    if not (typeOf(frame) == "table" and typeOf(frame.AddMessage) == "function" and hooksecurefunc) then
        r.chatHook = "no combat log window"
        return
    end
    if exists(C_CombatLog and C_CombatLog.IsCombatLogRestricted) then r.restricted = Field(Call(C_CombatLog.IsCombatLogRestricted)) end
    if exists(C_CombatLog and C_CombatLog.AreFilteredEventsEnabled) then r.filtered = Field(Call(C_CombatLog.AreFilteredEventsEnabled)) end
    local ok = pcall(hooksecurefunc, frame, "AddMessage", function(_, text, red, green, blue)
        local c = logRoot()
        if not c then return end
        trace("L", red, green, blue)
        c.chat = c.chat + 1
        local fight, hidden = inCombat(), IsSecret(text)
        if hidden then c.chatHidden = c.chatHidden + 1 end
        if not fight then return end
        c.chatFight = c.chatFight + 1
        if #c.fight < D.COMBATLOG.samples then c.fight[#c.fight + 1] = { t = since(), text = Field(text) } end
        if not hidden and typeOf(text) == "string" and #c.numbers < D.COMBATLOG.samples and text:find("%d") then
            c.numbers[#c.numbers + 1] = { t = since(), text = Field(text) }
        end
    end)
    r.chatHook = ok and "hooked" or "refused"
end)

-- 1.9.5: what the combat log window holds, read after a fight.
D.COMBATLOG.reads, D.COMBATLOG.lines = 3, 6
function D.ReadCombatWindow(why)
    local r = logRoot()
    if not r then return end
    r.reads = r.reads or {}
    if #r.reads >= D.COMBATLOG.reads then return end
    local frame = ChatFrame2
    local e = { t = since(), why = why, combat = inCombat(), same = COMBATLOG ~= nil and COMBATLOG == frame or nil, lines = {} }
    if typeOf(frame) == "table" then
        e.fns = (exists(frame.GetNumMessages) and "N" or "-") .. (exists(frame.GetMessageInfo) and "I" or "-") .. (exists(frame.GetNumVisibleLines) and "V" or "-")
        local n = exists(frame.GetNumMessages) and Call(frame.GetNumMessages, frame) or nil
        e.n = Field(n)
        n = (not IsSecret(n) and typeOf(n) == "number") and n or 0
        if exists(frame.GetMessageInfo) then
            for i = math.max(1, n - D.COMBATLOG.lines + 1), n do e.lines[#e.lines + 1] = Field(Call(frame.GetMessageInfo, frame, i)) end
        end
    end
    local names = {}
    for _, name in ipairs({ "CombatLogGetNumEntries", "CombatLogSetCurrentEntry", "CombatLogGetCurrentEntry", "CombatLogAdvanceEntry",
                            "CombatLogResetFilter", "CombatLogAddFilter", "CombatLog_OnEvent", "Blizzard_CombatLog_Refilter" }) do
        if exists(_G[name]) then names[#names + 1] = name end
    end
    e.globals = table.concat(names, " ")
    if typeOf(C_CombatLog) == "table" then
        local keys = {}
        for k in pairs(C_CombatLog) do if typeOf(k) == "string" and #keys < 40 then keys[#keys + 1] = k end end
        table.sort(keys)
        e.cCombatLog = table.concat(keys, " ")
    end
    if exists(CombatLogGetNumEntries) then e.entries = Field(Call(CombatLogGetNumEntries)) end
    r.reads[#r.reads + 1] = e
end
ns.On("PLAYER_REGEN_ENABLED", function()
    if C_Timer and C_Timer.After then C_Timer.After(1, function() D.ReadCombatWindow("after a fight") end) else D.ReadCombatWindow("fight over") end
end)
