-- Mocked WoW API for Nightblade smoke tests (Lua 5.1 via lupa).
-- Secret values are userdata that raise on arithmetic, concatenation, ordering,
-- indexing, calling, tostring and length. Every raise is also recorded in
-- VIOLATIONS so a pcall in the addon cannot hide it.
-- CONFIG (a table set before this file runs) switches APIs off.
-- The secret / readable pattern follows what RogueProbe measured on WoW
-- Forever 1.60.1 (build 71427), see the comments on each function.

VIOLATIONS, ERRORS, CHAT = {}, {}, {}
local function violation(msg)
    VIOLATIONS[#VIOLATIONS + 1] = msg .. "\n" .. debug.traceback("", 3)
    error(msg, 3)
end

local secrets, plainOf = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
local function fail(what) return function() violation("attempt to " .. what .. " a secret value") end end
function MakeSecret(plain)
    local proxy = newproxy(true)
    local mt = getmetatable(proxy)
    for _, k in ipairs({ "__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm" }) do mt[k] = fail("do arithmetic on") end
    mt.__concat, mt.__lt, mt.__le = fail("concatenate"), fail("compare"), fail("compare")
    mt.__index, mt.__newindex, mt.__call = fail("index"), fail("index"), fail("call")
    mt.__tostring, mt.__len = fail("tostring"), fail("measure")
    secrets[proxy] = true
    plainOf[proxy] = plain
    return proxy
end
function issecretvalue(v) return secrets[v] == true end
-- Test-only: the value behind a secret (never available to the addon).
function PlainOf(v) if secrets[v] then return plainOf[v] end return v end
-- The real client reports the underlying type of a secret; so does the mock,
-- so code that checks type() before IsSecret is caught by the next operation.
local rawtype = type
function type(v)
    if secrets[v] then return rawtype(plainOf[v]) end
    return rawtype(v)
end
local function anySecret(...)
    for i = 1, select("#", ...) do if secrets[(select(i, ...))] then return true end end
    return false
end

inCombat = false
now = 1000
-- Wall clock (time / date) as the client has them, from the mock clock.
function time() return 1765000000 + math.floor(now) end
function date(fmt, t) return os.date(fmt, t or time()) end
function GetTime() return now end
function InCombatLockdown() return inCombat end
-- Item targeting (a spell waiting for an item), as the gamepad bag frame reads it.
ITEM_TARGETING = false
function SpellCanTargetItem() return ITEM_TARGETING end
function SpellIsTargeting() return ITEM_TARGETING end
local function S(plain) if inCombat then return MakeSecret(plain) end return plain end
SECRET = S

function geterrorhandler() return function(err) ERRORS[#ERRORS + 1] = tostring(err) end end
function print(...) local t = {} for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end CHAT[#CHAT + 1] = table.concat(t, " ") end
DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) CHAT[#CHAT + 1] = m end }

---------------------------------------------------------------------------
-- Game state
---------------------------------------------------------------------------
STATE = {
    class = "ROGUE",
    -- Ranks a level 60 rogue knows (measured: 1769, 8643, 1329549, 11286, 5277;
    -- IsPlayerSpell is false for the lower ranks 1766, 408, 1329283, 1776, 1856, 2983, 5171).
    known = { [1769] = true, [8643] = true, [1329549] = true, [11286] = true, [5277] = true,
              [11305] = true, [1857] = true, [6774] = true, [2094] = true, [14278] = true, [11290] = true,
              [1833] = true, [17348] = true, [11275] = true, [1325758] = true, [11300] = true, [11294] = true },
    -- Spells whose cooldown has no category: no isOnGCD field while they cool (measured: Shank).
    noCategory = { [1329549] = true, [1329283] = true, [14278] = true },
    items = {},           -- item id -> count in the bags
    enchant = {},         -- mh / oh = { left = ms, id = enchant id }
    bags = {},            -- [bag][slot] = { id, locked, need, loot }
    lockSkill = 300,
    gcdUntil = 0,         -- global cooldown running until this time
    target = false, hostile = true, classification = "elite",
    casting = false, notInt = false,
    cooldowns = {},       -- id -> true while cooling
    stealthed = false,
    secretFlags = false,  -- make isActive / isOnGCD secret too
    secretClass = false,  -- robustness option: classification is readable in combat on 1.60.1
    powerCP = 3,          -- UnitPower(player, ComboPoints): readable; keeps the count with no target
    targetCP = 3,         -- GetComboPoints(player, target): readable; 0 with no target
}

-- Target identity (what the client really returns is still to be measured):
-- STATE.tPlayer (true/false/"secret"), STATE.tClass (token), STATE.tPower (0 = mana).
local function maybe(v) if v == "secret" then return MakeSecret(true) end return v end
function UnitClass(u)
    if u == "target" then
        if STATE.tClass == "secret" then return MakeSecret("Mage"), MakeSecret("MAGE"), MakeSecret(8) end
        if not STATE.tClass then return nil end
        return "Classe" .. STATE.tClass, STATE.tClass, 1
    end
    return "Voleur", STATE.class
end
function UnitIsPlayer(u) if u == "target" then return maybe(STATE.tPlayer or false) end return true end
function UnitPowerType(u)
    if u == "target" then
        if STATE.tPower == "secret" then return MakeSecret(0), MakeSecret("MANA") end
        if STATE.tPower == nil then return nil end
        return STATE.tPower, STATE.tPower == 0 and "MANA" or "RAGE"
    end
    return 3, "ENERGY"
end
function UnitCreatureType(u) if u == "target" then return "Humanoïde", 7 end end
LOCALIZED_CLASS_NAMES_MALE = { MAGE = "Mage", WARRIOR = "Guerrier", PRIEST = "Prêtre", ROGUE = "Voleur" }
-- Identity is readable in combat (ShouldUnitIdentityBeSecret false).
function UnitName(u) if u == "target" then return "Sanglier" end return "Voleuse" end
-- Real shape: Creature-0-<server>-<instance>-<zone>-<creature id>-<spawn>.
-- The creature id is the 6th field; Nightblade keys the learned max health on it.
function UnitGUID(u)
    if u == "target" and STATE.target then
        local g = "Creature-0-3299-0-5-" .. (STATE.targetGuid or 1) .. "-000012345A"
        -- Seen in an instance: the client hides the target's identity.
        if STATE.secretGuid then return MakeSecret(g) end
        return g
    end
    if u == "player" then return "Player-1-0001" end
    return nil
end
function strsplit(sep, str, limit)
    local out, start = {}, 1
    while true do
        if limit and #out == limit - 1 then out[#out + 1] = str:sub(start) break end
        local a, b = str:find(sep, start, true)
        if not a then out[#out + 1] = str:sub(start) break end
        out[#out + 1] = str:sub(start, a - 1)
        start = b + 1
    end
    return unpack(out)
end
-- Nameplates: STATE.plateToken = the target's plate token, nil = no plate.
C_NamePlate = { GetNamePlateForUnit = function(u)
    if u == "target" and STATE.target and STATE.plateToken then return { namePlateUnitToken = STATE.plateToken } end
    return nil
end }
-- Weapon damage: hidden in combat; STATE.weapon = { min, max } out of it.
function UnitDamage(u)
    local w = STATE.weapon or { 100, 120 }
    if inCombat then return MakeSecret(w[1]), MakeSecret(w[2]) end
    return w[1], w[2], 50, 60, 0, 0, 1
end
function UnitExists(u) if u == "target" then return STATE.target end return true end
function UnitCanAttack() if STATE.hostile == "secret" then return MakeSecret(true) end return STATE.hostile end
function UnitIsDeadOrGhost() return false end
function UnitAffectingCombat() return inCombat end
function IsStealthed() return STATE.stealthed end
function UnitLevel(u) if u == "target" then return STATE.targetLevel or 61 end return 60 end
function UnitClassification()
    if STATE.secretClass and inCombat then return MakeSecret("elite") end
    return STATE.classification
end
-- Health and energy are secret ALWAYS, in and out of combat; the player's
-- maximum health is readable, the target's is secret.
function UnitHealth(u)
    -- STATE.plainHealth: the player's health readable out of combat (food watermark, 0.11.7).
    if u == "player" and STATE.plainHealth and not inCombat then return STATE.pHealth or 900 end
    return MakeSecret(u == "target" and (STATE.tHealth or 700) or 900)
end
function UnitHealthMax(u)
    if u == "player" then return 1000 end
    local m = STATE.tMaxHealth or 1000
    -- In game the target's max is hidden even out of combat (0.11.13 never
    -- learned one); STATE.plainTargetMax stands for a client that shows it.
    if u == "target" and not inCombat and STATE.plainTargetMax then return m end
    return MakeSecret(m)
end
if not CONFIG.noHealthPercent then
    function UnitHealthPercent(u, pred, curve)
        if curve == nil then violation("UnitHealthPercent without curve") end
        return MakeSecret(70)
    end
end
-- Combo points readable in combat; energy secret always.
-- The target's resource (1.11.0): amount hidden always; maximum hidden unless
-- STATE.plainTargetPowerMax; STATE.plainTargetPower: amount readable at rest.
function UnitPower(u, t)
    if t == 4 then return STATE.powerCP end
    if u == "target" then
        local v = STATE.tPowerValue or 40
        if STATE.plainTargetPower and not inCombat then return v end
        return MakeSecret(v)
    end
    return MakeSecret(80)
end
function UnitPowerMax(u, t)
    if t == 4 then return 5 end
    if u == "target" then
        local top = STATE.tPowerMax or 100
        if STATE.plainTargetPowerMax then return top end
        return MakeSecret(top)
    end
    return 110
end
if not CONFIG.noPowerPercent then
    function UnitPowerPercent(u, ptype, unmodified, curve)
        if curve == nil then violation("UnitPowerPercent without curve") end
        return MakeSecret(62)
    end
end
function GetComboPoints() if STATE.target then return STATE.targetCP end return 0 end
function IsPlayerSpell(id) return STATE.known[id] == true end
function UnitCastingInfo(u)
    if u == "player" then
        if not STATE.playerCasting then return nil end
        return S("Premiers soins"), S(""), S(1), S(now * 1000), S(now * 1000 + 3000), false, S("c"), S(false), S(18610), "CastBar-2", 0
    end
    if u ~= "target" or not STATE.casting then return nil end
    -- Measured in combat: 11 values; isTradeSkill (6) and the cast bar id (10) readable.
    return S("Éclair de l'ombre"), S("Éclair"), S(136197), S(now * 1000 - 500), S(now * 1000 + 1500), false,
           S("cast-1"), S(STATE.notInt), S(686), "CastBar-1", 0
end
function UnitChannelInfo(u)
    if u == "player" and STATE.playerChannel then
        local st = STATE.channelStart or now
        return S("Cannibalisme"), S("Cannibalisme"), S(132088), S(st * 1000), S(st * 1000 + 10000), false, S(false), S(20577)
    end
    return nil
end
if not CONFIG.noCastDuration then
    function UnitCastingDuration(u) return { kind = "duration" } end
    function UnitChannelDuration(u) return { kind = "duration" } end
end

Enum = { PowerType = { Energy = 3, ComboPoints = 4 }, LuaCurveType = { Step = 0, Linear = 1 },
         StatusBarTimerDirection = { ElapsedTime = 0, RemainingTime = 1 }, StatusBarInterpolation = { Immediate = 0, ExponentialEaseOut = 1 } }
function CreateColor(r, g, b, a) return { r = r, g = g, b = b, a = a } end

local function flag(v) if STATE.secretFlags and inCombat then return MakeSecret(v) end return v end
C_Spell = {
    GetSpellName = function(id) return (STATE.spellNames and STATE.spellNames[id]) or ("Sort" .. id) end,
    GetSpellDescription = function(id) return STATE.desc and STATE.desc[id] or "" end,
    GetSpellTexture = function(id) return 100000 + id end,
    -- Measured shape: startTime / duration / modRate hidden in combat;
    -- isEnabled / isActive / isOnGCD readable. Own cooldown: isOnGCD false
    -- (with a category) or absent (no category, Shank); GCD only: isActive
    -- true, isOnGCD true, duration 1.5; nothing running: isActive false, no isOnGCD.
    GetSpellCooldown = function(id)
        local c = STATE.cooldowns[id] == true
        local g = not c and now < STATE.gcdUntil
        -- STATE.noFlags: a client shape without isActive / isOnGCD (numbers only).
        if STATE.noFlags then
            return { startTime = S(c and now - 1 or 0), duration = S(c and 10 or 0), isEnabled = true, modRate = S(1) }
        end
        local onGCD
        if g then onGCD = true elseif c and not STATE.noCategory[id] then onGCD = false end
        local start, dur = 0, 0
        if c then start, dur = now - 1, 10 elseif g then start, dur = STATE.gcdUntil - 1.5, 1.5 end
        local info = { startTime = S(start), duration = S(dur), isEnabled = true, modRate = S(1), isActive = flag(c or g) }
        if onGCD ~= nil then info.isOnGCD = flag(onGCD) end
        return info
    end,
    -- Readable in combat.
    IsSpellUsable = function(id)
        if STATE.unusable and STATE.unusable[id] then return false, true end      -- lacking energy
        if STATE.blocked and STATE.blocked[id] then return false, false end      -- not usable for another reason
        return true, false
    end,
}
if not CONFIG.noCooldownDuration then
    -- A duration object; its methods answer hidden values in combat.
    C_Spell.GetSpellCooldownDuration = function(id)
        local c = STATE.cooldowns[id] == true or now < STATE.gcdUntil
        return { kind = "duration", IsZero = function() return S(not c) end,
                 HasSecretValues = function() return inCombat end }
    end
end
C_UnitAuras = {
    -- Measured: out of combat one value (aura table or nil); in combat NO value at all.
    GetPlayerAuraBySpellID = function(id)
        if inCombat then return end
        if id == 6774 and STATE.snd then return { auraInstanceID = 5, expirationTime = now + 10, duration = 15 } end
        local f = STATE.foodAura
        if f and id == f.id and now < f.ends then return { auraInstanceID = 9, expirationTime = f.ends, duration = f.dur } end
        return nil
    end,
    -- Measured: in combat the list readers raise instead of answering.
    GetAuraDataByIndex = function(...)
        if inCombat then error("GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'Nightblade'") end
        local unit, i, filter = ...
        local list = STATE.targetAuras
        if unit == "target" and list and filter == "HARMFUL" then return list[i] end
        return nil
    end,
    GetAuraDuration = function() return { kind = "duration" } end,
}
if not CONFIG.noCurve then
    C_CurveUtil = { CreateCurve = function() return { SetType = function() end, AddPoint = function() end } end }
    CurveConstants = { ScaleTo100 = { curve = 100 } }
end
-- Blizzard_AuraContainer is load-on-demand: its enum exists only once loaded.
local loaded = {}
if CONFIG.upt then loaded.UsefulPlatesAndTooltips = true end
if CONFIG.triggerBar then loaded.TriggerBar = true end
if CONFIG.backhand then loaded.Backhand = true end
if CONFIG.gamepad then loaded.Blizzard_GamepadActionBars = true end
-- Enable state of the standalone Backhand for this character (Enum.AddOnEnableState:
-- 0 none, 2 all). Default 2: the scenarios written before 0.11.0 keep the
-- embedded copy inert, as with the standalone addon installed and enabled.
BH_ENABLE = CONFIG.bhEnable or 2
-- What decides since 0.11.3 is whether Backhand is LOADED: the scenarios
-- without bhEnable keep the standalone addon running, as before.
if CONFIG.bhEnable == nil then loaded.Backhand = true end
-- bhLoaded: the standalone addon loaded whatever its enable state says.
if CONFIG.bhLoaded then loaded.Backhand = true end
-- oldAddon: the addon under its former name is loaded too (1.2.0).
if CONFIG.oldAddon then loaded.RogueHUD = true end
C_AddOns = {
    IsAddOnLoaded = function(name) return loaded[name] == true end,
    GetAddOnEnableState = function(name, character)
        assert(type(name) == "string", "GetAddOnEnableState(name, character)")
        if name == "Backhand" then return BH_ENABLE end
        return loaded[name] and 2 or 0
    end,
    GetAddOnMetadata = function(name, field)
        if name == "Backhand" and field == "Version" then return "0.9.1-test" end
        return nil
    end,
    LoadAddOn = function(name)
        if inCombat then violation("LoadAddOn in combat") end
        loaded[name] = true
        if name == "Blizzard_AuraContainer" and not CONFIG.noAuraContainer then
            AuraContainerSortMethod = { ExpirationOnly = 1 }
        end
        return true
    end,
}

---------------------------------------------------------------------------
-- Widgets
---------------------------------------------------------------------------
-- Methods that accept secret arguments.
local SECRET_OK = {
    SetMinMaxValues = true, SetValue = true, SetText = true, SetFormattedText = true,
    SetAlphaFromBoolean = true, SetVertexColorFromBoolean = true, SetCooldownFromDurationObject = true,
    SetTimerDuration = true, SetUnit = true, SetAlpha = true,
}
-- Methods restricted on protected frames (or frames holding one) in combat.
local LAYOUT = { Show = true, Hide = true, SetShown = true, SetPoint = true, ClearAllPoints = true,
                 SetParent = true, SetScale = true, SetSize = true, SetWidth = true, SetHeight = true, SetAllPoints = true }

local methods = {}
local cache = {}
local objMeta = {}
FRAMES = {}

local function holdsProtected(o)
    if o.protected then return true end
    for _, c in ipairs(o.children or {}) do if holdsProtected(c) then return true end end
    return false
end

objMeta.__index = function(o, key)
    if type(key) ~= "string" or not key:match("^%u") then return nil end
    local m = methods[key]
    if not m then
        if key:sub(1, 3) == "Get" or key:sub(1, 2) == "Is" then return nil end
        m = function() end
    end
    local w = cache[key]
    if not w then
        w = function(self, ...)
            if anySecret(...) and not SECRET_OK[key] then violation(key .. " was given a secret value") end
            if inCombat and LAYOUT[key] and rawget(self, "isFrame") and holdsProtected(self) then
                violation(key .. " on a protected frame in combat")
            end
            return m(self, ...)
        end
        cache[key] = w
    end
    return w
end

local function new(kind, parent, extra)
    local o = setmetatable({ objectType = kind, shown = true, alpha = 1, scripts = {}, events = {}, children = {} }, objMeta)
    if extra then for k, v in pairs(extra) do o[k] = v end end
    if parent and rawget(parent, "children") then
        o.parent = parent
        table.insert(parent.children, o)
    end
    return o
end

function methods:CreateTexture() return new("Texture", self) end
function methods:CreateFontString(_, _, template) return new("FontString", self, { text = "", noFont = template == nil }) end
function methods:CreateMaskTexture() return new("MaskTexture", self) end
function methods:AddMaskTexture(m) self.masks = self.masks or {} self.masks[#self.masks + 1] = m end
function methods:Show() self.shown = true end
function methods:Hide() self.shown = false end
function methods:SetShown(v) self.shown = v and true or false end
function methods:IsShown() return self.shown end
function methods:IsVisible()
    local o = self
    while o do if not o.shown then return false end o = o.parent end
    return true
end
function methods:SetAlpha(a) self.alpha = a end
function methods:GetAlpha() return self.alpha end
function methods:SetAlphaFromBoolean(b, t, f) self.alpha = "fromBoolean" end
function methods:SetParent(p)
    if self.parent then
        for i, c in ipairs(self.parent.children) do if c == self then table.remove(self.parent.children, i) break end end
    end
    self.parent = p
    if p then table.insert(p.children, self) end
end
function methods:GetParent() return self.parent end
function methods:SetScript(name, fn) self.scripts[name] = fn end
function methods:GetScript(name) return self.scripts[name] end
function methods:RegisterEvent(e) self.events[e] = true end
function methods:RegisterUnitEvent(e, ...) self.events[e] = { ... } end
function methods:UnregisterAllEvents() self.events = {} end
function methods:UnregisterEvent(e) self.events[e] = nil end
function methods:IsEventRegistered(e) return self.events[e] ~= nil end
function methods:GetFrameLevel() return self._level or 1 end
function methods:SetFrameLevel(l) self._level = l end
function methods:GetName() return self.name end
function methods:GetReverseFill() return self.reverse == true end
function methods:SetReverseFill(r) self.reverse = r end
function methods:SetFrameStrata(st) self.strata = st end
-- The game raises "Font not set" when a font string without a font gets text.
function methods:SetText(t)
    if rawget(self, "noFont") then error("FontString:SetText(): Font not set" .. (DEBUG_FONT and debug.traceback() or "")) end
    self.text = t
end
-- Rough text metrics (ARIALN 12 px: about 5.5 px per character).
function methods:GetStringWidth()
    local t = rawget(self, "text")
    if type(t) ~= "string" then return 0 end
    local n = select(2, t:gsub("[^\128-\191]", ""))
    return n * 5.5
end
function methods:GetText() return self.text end
function methods:SetTextColor(r, g, b) self.textColor = { r, g, b } end
function methods:SetFormattedText(fmt, ...)
    if rawget(self, "noFont") then error("FontString:SetFormattedText(): Font not set") end
    if anySecret(...) then self.text = "<secret>" return end
    self.text = string.format(fmt, ...)
end
function methods:SetMinMaxValues(a, b) self.min, self.max = a, b self.mmCount = (self.mmCount or 0) + 1 end
function methods:SetValue(v, interp) self.value, self.interp = v, interp end
function methods:SetGradient(o, a, b)
    assert(type(a) == "table" and type(b) == "table", "SetGradient colours")
    if rawget(self, "statusBarTexture") then violation("SetGradient on a status bar's own texture (wiped by the bar's colour)") end
    self.gradient = o
end
function methods:SetVertexColor(r, g, b, a)
    if rawget(self, "statusBarTexture") then violation("SetVertexColor on a status bar's own texture (use SetStatusBarColor)") end
    self.gradient = nil self.vertex = { r, g, b, a }
    if a ~= nil then self.alpha = a end   -- as in game: the vertex alpha is the region's alpha
end
function methods:CreateAnimationGroup() return new("AnimationGroup", self) end
function methods:CreateAnimation() return new("Animation", self) end
function methods:Play() self.playing = true end
function methods:Stop() self.playing = false end
function methods:SetAttribute(k, v)
    if inCombat and rawget(self, "protected") then violation("SetAttribute on a protected frame in combat") end
    self.attrs = self.attrs or {}
    self.attrs[k] = v
end
function methods:GetAttribute(k) return self.attrs and self.attrs[k] end
function methods:HookScript(name, fn)
    local prev = self.scripts[name]
    self.scripts[name] = function(...) if prev then prev(...) end return fn(...) end
end
function methods:SetAndUpdateShowCastbar(v)
    if inCombat then violation("SetAndUpdateShowCastbar in combat") end
    self.showCastbar = v
end
function methods:GetValue() return self.value end
function methods:SetTexture(t) self.texture = t end
function methods:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } if a ~= nil then self.alpha = a end end
function methods:GetWidth() return self.width or 10 end
function methods:SetWidth(w) self.width = w end
function methods:SetSize(w, h) self.width, self.height = w, h end
function methods:SetHeight(h) self.height = h end
function methods:SetPoint(...) self.points = self.points or {} self.points[#self.points + 1] = { ... } end
function methods:ClearAllPoints() self.points = {} self.allPoints = nil end
function methods:SetAllPoints(to) self.allPoints = to or self.parent end
-- y offset of the first anchor (row position checks).
function PointY(o) local p = o.points and o.points[1] return p and p[5] end
function methods:SetFont() self.noFont = nil return true end
function methods:SetFontObject() self.noFont = nil end
function methods:SetCooldown(s, d) self.cdStart, self.cdDur = s, d end
function methods:SetCooldownFromDurationObject(d) self.durationObject = d end
function methods:Clear() self.durationObject, self.cdStart = nil, nil end
function methods:SetTimerDuration(d) self.timer = d end
-- A StatusBar's own texture: the bar re-colours it with its flat colour, so a
-- gradient or vertex colour set on it directly would be lost in game.
function methods:GetStatusBarTexture()
    if not rawget(self, "barTexture") then self.barTexture = new("Texture", self, { statusBarTexture = true }) end
    return self.barTexture
end
function methods:SetStatusBarColor(r, g, b, a) self.color = { r, g, b, a } end
function methods:SetStatusBarTexture(t) self:GetStatusBarTexture().texture = t end
-- AuraContainer
function methods:AddAuraGroup(key, filter, opts)
    assert(type(key) == "string" and type(filter) == "string" and type(opts) == "table", "AddAuraGroup args")
    assert(type(opts.initializeFrame) == "function", "initializeFrame")
    assert(type(opts.layout) == "table" and opts.layout.elementWidth, "layout")
    local cf = opts.candidateFilters
    assert(type(cf) == "table" and (type(cf.includeSpellIDs) == "table" or type(cf.excludeSpellIDs) == "table"
        or cf.isFromPlayerOrPlayerPet ~= nil), "filters")
    self.groups = self.groups or {}
    self.groups[key] = { filter = filter, opts = opts, buttons = {} }
    for i = 1, opts.maxFrameCount or 1 do
        local b = new("AuraButton", self, { isFrame = true })
        -- The real factory swallows errors; the test records them instead.
        local ok, err = pcall(opts.initializeFrame, b)
        if not ok then violation("initializeFrame failed: " .. tostring(err)) end
        if not b.boundIcon then violation("aura button has no icon bound") end
        -- The game's flow layout never sizes buttons: the initializer must.
        if not (b.width and b.width >= 1 and b.height and b.height >= 1) then violation("aura button not sized") end
        self.groups[key].buttons[i] = b
    end
end
function methods:IsAuraGroupEnabled(key) return self.groups[key].enabled ~= false end
function methods:SetAuraGroupEnabled(key, on)
    if inCombat then violation("aura group toggled in combat") end
    self.groups[key].enabled = on
end
function methods:SetUnit(u) self.unit = u end
function methods:GetUnit() return self.unit end
function methods:SetEnabled(e) self.enabled = e end
function methods:IsEnabled() return self.enabled end
function methods:UpdateAllAuras() self.refreshes = (self.refreshes or 0) + 1 end
function methods:GetSize() return self.width or 0, self.height or 0 end
function methods:GetAuraGroupFrameCount(key) local g = self.groups and self.groups[key] return g and #g.buttons or 0 end
function methods:GetAuraGroupFrame(key, i) local g = self.groups and self.groups[key] return g and g.buttons[i] end
function methods:SetIcon(t) self.boundIcon = t end
function methods:SetDurationCooldown(cd) self.boundCooldown = cd end
function methods:SetDurationText(fs) self.boundText = fs end
function methods:SetApplicationCount(fs) self.boundCount = fs end

function CreateFrame(kind, name, parent, template)
    if CONFIG.failFrameType == kind then error("cannot create " .. kind) end
    if kind == "AuraContainer" then
        if CONFIG.noAuraContainer then error("Unknown frame type 'AuraContainer'") end
        if inCombat then violation("protected AuraContainer created in combat") end
    end
    local f = new(kind, parent, { isFrame = true, name = name, template = template })
    if kind == "AuraContainer" then f.protected = true end
    if type(template) == "string" and (template:find("SecureActionButtonTemplate", 1, true)
        or template:find("SecureUnitButtonTemplate", 1, true)) then f.protected = true end
    -- Template children the embedded Backhand's settings page uses.
    if template == "InterfaceOptionsCheckButtonTemplate" then f.Text = f:CreateFontString(nil, nil, "GameFontHighlight") end
    if template == "OptionsSliderTemplate" then f.Text, f.Low, f.High = f:CreateFontString(nil, nil, "GameFontHighlight"), f:CreateFontString(nil, nil, "GameFontHighlight"), f:CreateFontString(nil, nil, "GameFontHighlight") end
    if name then _G[name] = f end
    FRAMES[#FRAMES + 1] = f
    return f
end

UIParent = CreateFrame("Frame", "UIParent")
UIParent:SetSize(1920, 1080)
PlayerFrame = CreateFrame("Frame", "PlayerFrame", UIParent)
TargetFrame = CreateFrame("Frame", "TargetFrame", UIParent)
PlayerFrame.protected, TargetFrame.protected = true, true
PlayerCastingBarFrame = CreateFrame(CONFIG.failFrameType == "StatusBar" and "Frame" or "StatusBar", "PlayerCastingBarFrame", UIParent)
PlayerCastingBarFrame.showCastbar = true
Minimap = CreateFrame("Frame", "Minimap", UIParent)
CURSOR, SHIFT = { 0, 0 }, false
function GetCursorPosition() return CURSOR[1], CURSOR[2] end
function IsShiftKeyDown() return SHIFT end
function GetRealmName() return "Royaume" end
function ReloadUI() RELOADED = true end
UISpecialFrames = {}
LOCKED = "Verrouillé"
ITEM_MIN_SKILL = "Requiert %s (%d)"
function GetWeaponEnchantInfo()
    local m, o = STATE.enchant.mh, STATE.enchant.oh
    return m and true or false, m and m.left or nil, m and 0 or nil, m and m.id or nil,
           o and true or false, o and o.left or nil, o and 0 or nil, o and o.id or nil
end
C_Item = {
    GetItemCount = function(id) return STATE.items[id] or 0 end,
    GetItemIconByID = function(id) return 200000 + id end,
    GetItemNameByID = function(id) return "Objet" .. id end,
}
MerchantFrame = CreateFrame("Frame", "MerchantFrame", UIParent) MerchantFrame:Hide()
USED, LOOTED = {}, {}
LOOT_ITEMS = 0
function GetNumLootItems() return LOOT_ITEMS end
function LootSlot(i) LOOTED[#LOOTED + 1] = i end
C_Container = {
    UseContainerItem = function(bag, slot)
        if inCombat then violation("UseContainerItem in combat") end
        USED[#USED + 1] = bag .. " " .. slot
    end,
    GetContainerNumSlots = function(bag) return STATE.bags[bag] and 16 or 0 end,
    GetContainerItemID = function(bag, slot) local b = STATE.bags[bag] and STATE.bags[bag][slot] return b and b.id end,
    GetContainerItemInfo = function(bag, slot)
        local b = STATE.bags[bag] and STATE.bags[bag][slot]
        if not b then return nil end
        return { itemID = b.id, hasLoot = b.loot and true or false, isLocked = false, stackCount = 1, iconFileID = 1 }
    end,
}
ITEM_ENCHANT_TIME_LEFT_MIN = "%s (%d min)"
ITEM_ENCHANT_TIME_LEFT_HOURS = "%s (%d |4heure:heures;)"
ITEM_ENCHANT_TIME_LEFT_SEC = "%s (%d s)"
C_TooltipInfo = {
    GetInventoryItem = function(unit, slot)
        local t = STATE.weaponTip and STATE.weaponTip[slot]
        if not t then return nil end
        return { lines = { { leftText = "Arme" }, { leftText = t } } }
    end,
    GetBagItem = function(bag, slot)
        local b = STATE.bags[bag] and STATE.bags[bag][slot]
        if not b then return nil end
        local lines = { { leftText = "Coffre" } }
        if b.locked then lines[#lines + 1] = { leftText = LOCKED } end
        if b.need then lines[#lines + 1] = { leftText = string.format(ITEM_MIN_SKILL, "Crochetage", b.need) } end
        return { lines = lines }
    end,
}
function GetNumSkillLines() return 1 end
function GetSkillLineInfo(i) return "Crochetage", false, false, STATE.lockSkill end
GameTooltip = CreateFrame("GameTooltip", "GameTooltip", UIParent)
SETTINGS_ALL = {}
if CONFIG.settingsApi then
    Settings = {
        RegisterCanvasLayoutCategory = function(frame, name) return { frame = frame, name = name, GetID = function() return 7 end } end,
        RegisterAddOnCategory = function(cat) SETTINGS_REG = cat SETTINGS_ALL[cat.name] = cat end,
    }
end
if CONFIG.libs then
    LIBS = {
        ["LibDataBroker-1.1"] = { NewDataObject = function(self, name, t) t.name = name return t end },
        ["LibDBIcon-1.0"] = { Register = function(self, name, obj, db) LDBI_REG = { name = name, obj = obj, db = db } end,
                              Hide = function(self, name) LDBI_HIDDEN = true end, Show = function(self, name) LDBI_HIDDEN = false end },
    }
    LibStub = setmetatable({}, { __call = function(_, name, silent) return LIBS[name] end })
end

local timers = {}
C_Timer = { After = function(d, fn) timers[#timers + 1] = { at = now + (d or 0), fn = fn } end }
local function runTimers()
    local i = 1
    while i <= #timers do
        local t = timers[i]
        if t.at <= now + 1e-9 then table.remove(timers, i) t.fn() else i = i + 1 end
    end
end
SlashCmdList = {}

---------------------------------------------------------------------------
-- Drivers
---------------------------------------------------------------------------
function Fire(event, ...)
    for _, f in ipairs(FRAMES) do
        local reg = f.events[event]
        if reg and f.scripts.OnEvent then
            local unit = ...
            local pass = true
            if type(reg) == "table" and #reg > 0 then
                pass = false
                for _, u in ipairs(reg) do if u == unit then pass = true end end
            end
            if pass then f.scripts.OnEvent(f, event, ...) end
        end
    end
end
function Advance(seconds)
    local steps = math.floor(seconds / 0.05 + 0.5)
    for _ = 1, steps do
        now = now + 0.05
        for _, f in ipairs(FRAMES) do
            if f.scripts.OnUpdate and f:IsVisible() then f.scripts.OnUpdate(f, 0.05) end
        end
        runTimers()
    end
end
-- To an exact time (a recorded fight replayed to the millisecond), in steps
-- of 0.05 s at most.
function GoTo(t)
    while now < t - 1e-6 do
        local step = math.min(0.05, t - now)
        now = (t - now <= 0.05) and t or now + step
        for _, f in ipairs(FRAMES) do
            if f.scripts.OnUpdate and f:IsVisible() then f.scripts.OnUpdate(f, step) end
        end
        runTimers()
    end
    if now < t then now = t end          -- steps of 0.05 add up a hair short
end
function Slash(msg) SlashCmdList.NIGHTBLADE(msg) end
-- The player casts a spell: global cooldown, own cooldown if asked, then the
-- events in the order the client sends them (spell id readable in combat).
function PlayerCast(id, ownCooldown)
    STATE.gcdUntil = now + 1.5
    if ownCooldown then STATE.cooldowns[id] = true end
    Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-3-0-0-0-" .. id, id)
    Fire("SPELL_UPDATE_COOLDOWN", id, nil, 0, 133)
end

-- Optional DoesItDie API.
if CONFIG.diApi then
    DI_SOURCES = {}
    local frames = { API_VERSION = 1,
        RegisterUnitFrameSource = function(owner, fn)
            assert(owner ~= nil and type(fn) == "function")
            DI_SOURCES[owner] = fn
        end,
        Unregister = function(owner) DI_SOURCES[owner] = nil end }
    UsefulPlatesAndTooltips_API = { API_VERSION = 1, Get = function(n) if n == "Frames" then return frames end end }
end
-- Optional HealPrediction API (UsefulPlatesAndTooltips): GetIncoming -> direct (maybe secret), hot (number).
HEAL = { direct = 100, hot = 250 }
if CONFIG.healApi then
    HEAL_CB = {}
    local hp = { API_VERSION = 1,
        GetIncoming = function(unit) return MakeSecret(HEAL.direct), HEAL.hot end,
        RegisterCallback = function(owner, fn) HEAL_CB[owner] = fn end,
        UnregisterCallback = function(owner) HEAL_CB[owner] = nil end }
    local root = UsefulPlatesAndTooltips_API or { API_VERSION = 1 }
    local prev = root.Get
    root.Get = function(n) if n == "HealPrediction" then return hp end return prev and prev(n) end
    UsefulPlatesAndTooltips_API = root
end
-- Native incoming heals: everyone's (unit), or one healer's (unit, healer).
-- HEAL.own = the player's own share. Hidden always (as the other amounts).
function UnitGetIncomingHeals(unit, healer)
    if CONFIG.noIncoming then error("UnitGetIncomingHeals refused") end
    if healer == "player" then return MakeSecret(HEAL.own or 0) end
    return MakeSecret(HEAL.direct)
end
-- Absorb shields: STATE.absorb[unit], hidden in combat, plain out of it.
if not CONFIG.noAbsorbs then
    function UnitGetTotalAbsorbs(unit)
        local v = STATE.absorb and STATE.absorb[unit] or 0
        return S(v)
    end
end
-- Damage meter: per-spell totals of the current session, hidden in combat
-- (and while METER.hidden), readable after.
METER = { spells = {}, hidden = false }
C_DamageMeter = {
    IsDamageMeterAvailable = function() return true end,
    GetCombatSessionSourceFromType = function(session, kind, guid)
        if guid ~= "Player-1-0001" then return nil end
        if inCombat or METER.hidden then return MakeSecret(true) end
        local list = {}
        for id, amount in pairs(METER.spells) do list[#list + 1] = { spellID = id, totalAmount = amount } end
        return { combatSpells = list }
    end,
    -- The session's length: unknown unless a scenario sets METER.secs.
    GetSessionDurationSeconds = function(session)
        if inCombat or METER.hidden then return MakeSecret(0) end
        return METER.secs
    end,
}
function GetCritChance() return S(STATE.crit or 0) end
function UnitAttackPower(unit) return S(STATE.ap or 0), S(STATE.apBuff or 0), S(0) end
-- Optional DoT API (DoesItDiePlus): GetRemainingDamage, GetDoTs, CanTrack, RegisterCallback.
DOT = { dmg = 0, can = true, list = {} }
if CONFIG.dotApi then
    DOT_CB = {}
    local dot = { API_VERSION = 2,
        GetRemainingDamage = function(unit) return DOT.dmg, #DOT.list end,
        GetDoTs = function(unit) return DOT.list end,
        CanTrack = function(unit) return DOT.can end,
        RegisterCallback = function(owner, fn) DOT_CB[owner] = fn end }
    local root = UsefulPlatesAndTooltips_API or { API_VERSION = 1 }
    local prev = root.Get
    root.Get = function(n) if n == "DoT" then return dot end return prev and prev(n) end
    UsefulPlatesAndTooltips_API = root
end
-- Test-only: what a SecretGate shows, computed like the game draws it: the
-- long bar's fill (clamped to [0, 1]) ends inside the clipping window only
-- when value >= max (plain values behind the secrets).
function GateShows(g)
    local b = g.bar
    local max, v = PlainOf(b.max) or 0, PlainOf(b.value) or 0
    local frac
    if max <= 0 then frac = (v > 0) and 1 or 0 else frac = v / max end
    if frac > 1 then frac = 1 elseif frac < 0 then frac = 0 end
    local len = b.width or 10000
    return len * (1 - frac) <= (g.width or 24) + 1e-6
end

---------------------------------------------------------------------------
-- Gamepad bars (Blizzard_GamepadActionBars) and Backhand, minimal fakes.
---------------------------------------------------------------------------
-- hooksecurefunc: post-hook on a table's method (or a global function).
HOOKS = {}
-- Hooks other than the cast bar watch (PlayerCast.lua), for the Pad's "nothing hooked" check.
function PadHooks()
    local n = 0
    for _, h in ipairs(HOOKS) do if h ~= "SetAndUpdateShowCastbar" then n = n + 1 end end
    return n
end
function hooksecurefunc(t, name, fn)
    if type(t) == "string" then t, name, fn = _G, t, name end
    local orig = t[name]
    assert(type(orig) == "function", "hooksecurefunc: no function " .. tostring(name))
    HOOKS[#HOOKS + 1] = name
    rawset(t, name, function(...)
        local r = { orig(...) }
        fn(...)
        return unpack(r)
    end)
end
function CreateFont(name) local f = { SetFont = function() end } _G[name] = f return f end
CVARS = { GamepadStanceBarOverride = "0", GamepadShowActionBarScaling = "1" }
UNITWATCH = {}
function RegisterUnitWatch(f) if inCombat then violation("RegisterUnitWatch in combat") end UNITWATCH[#UNITWATCH + 1] = f end
C_CVar = { GetCVar = function(n) return CVARS[n] end,
           GetCVarBool = function(n) return CVARS[n] == "1" end,
           SetCVar = function(n, v)
               if inCombat then violation("SetCVar in combat") end
               if CVARS[n] ~= nil and not (CVAR_LOCKED and CVAR_LOCKED[n]) then CVARS[n] = tostring(v) end
           end }
function IsInGroup() return STATE.inGroup == true end
MODIFIED = {}
function IsModifiedClick(k) return MODIFIED[k] == true end
function methods:GetCenter() return self.cx, self.cy end
function methods:GetEffectiveScale() return 1 end
function methods:GetID() return self.id or 0 end
function methods:SetScale(k) self.scale = k end
function methods:GetAtlas() return self.atlas end
function methods:SetAtlas(a) self.atlas = a end
function methods:GetTexture() return self.texture end
function methods:SetDesaturated(v) self.desat = v end

-- Action slots: ACTIONS[slot] = { tex, cooling, usable, lacking, range, count }.
-- STATE.secretActions: usable / range / texture / count hidden (combat-like).
ACTIONS = {}
local function A(slot) return ACTIONS[slot] end
local function hide(v) if STATE.secretActions then return MakeSecret(v) end return v end
-- Cursor and action placing (drag and drop onto the gamepad bar, Pad.lua).
CURSOR = nil
PLACED = {}
function GetCursorInfo() if CURSOR then return CURSOR[1], CURSOR[2], CURSOR[3], CURSOR[4] end return nil end
function ClearCursor() CURSOR = nil end
function PickupAction(slot)
    if inCombat then violation("PickupAction in combat") end
    PLACED[#PLACED + 1] = { "pickup", slot }
    CURSOR = { "action", slot }
end
C_ActionBar = {
    PutActionInSlot = function(slot)
        if inCombat then violation("PutActionInSlot in combat") end
        PLACED[#PLACED + 1] = { "put", slot }
        CURSOR = nil
    end,
    HasAction = function(slot) return A(slot) ~= nil end,
    GetActionTexture = function(slot) local a = A(slot) if not a then return nil end
        if STATE.secretTextures then return MakeSecret(a.tex) end return a.tex end,
    GetActionCooldown = function(slot) local a = A(slot) or {}
        return { startTime = S(a.cooling and now - 1 or 0), duration = S(a.cooling and 10 or 0), isEnabled = true,
                 isActive = hide(a.cooling == true), modRate = 1 } end,
    GetActionCooldownDuration = function(slot, ignoreGCD)
        DURATION_ASKED = (DURATION_ASKED or 0) + 1
        local a = A(slot) or {}
        return { kind = "duration", slot = slot, cooling = a.cooling == true }
    end,
    IsUsableAction = function(slot) local a = A(slot) or {}
        return hide(a.usable ~= false), hide(a.lacking == true) end,
    IsActionInRange = function(slot, unit) local a = A(slot) or {}
        if a.range == nil then return nil end return hide(a.range) end,
    GetActionDisplayCount = function(slot) local a = A(slot) or {} return hide(a.count and tostring(a.count) or "") end,
    HasBonusActionBar = function() return STATE.stealthed == true end,
}

if CONFIG.gamepad then
    local function bar(parent, name)
        local b = CreateFrame("Frame", name, parent)
        b.protected = true
        b.Left = CreateFrame("Frame", nil, b)
        b.Right = CreateFrame("Frame", nil, b)
        b.actionButtons = {}
        for i = 1, 4 do
            for side, holder in pairs({ Left = b.Left, Right = b.Right }) do
                local btn = CreateFrame("CheckButton", nil, holder, "GamepadActionBarButtonTemplate")
                btn.protected = true
                btn.icon = btn:CreateTexture()
                btn.SpecialActionIcon = btn:CreateTexture()
                btn.SpecialActionIcon.shown = false
                holder["ActionButton" .. i] = btn
                b.actionButtons[(side == "Left" and 0 or 4) + i] = btn
            end
        end
        function b:GetActionButtonByIndex(i) return self.actionButtons[i] end
        return b
    end
    -- slot ids: section s, Blizzard index i -> (s - 1) * 8 + i (page 1), stance bar 101-108.
    local function assign(b, first)
        for i = 1, 8 do b.actionButtons[i].action = first + i - 1 end
    end
    GamepadMainActionBarFrame = CreateFrame("Frame", "GamepadMainActionBarFrame", UIParent)
    GamepadMainActionBarFrame.protected = true
    local pu = CreateFrame("Frame", "GamepadMainActionBarFramePageUnit", GamepadMainActionBarFrame)
    pu.protected = true
    GamepadMainActionBarFrame.PageUnit = pu
    local keys = { "TopCenteredAnchor", "LeftCenteredAnchor", "RightCenteredAnchor", "BottomCenteredAnchor" }
    pu.actionBars = {}
    for s, k in ipairs(keys) do
        local a = CreateFrame("Frame", nil, pu)
        a.protected = true
        pu[k] = a
        a.Bar = bar(a)
        assign(a.Bar, (s - 1) * 8 + 1)
    end
    -- Reserved top-bar face slots: action 0, special icon shown.
    for i = 5, 8 do
        local btn = pu.TopCenteredAnchor.Bar.actionButtons[i]
        btn.action = 0
        btn.SpecialActionIcon.shown = true
        btn.SpecialActionIcon.atlas = "gamepad-special-" .. i
    end
    local stance = bar(pu.TopCenteredAnchor)
    assign(stance, 101)
    stance.isOverrideBarActive = false
    function stance:IsBarActivelyOverridingActionBar(b) return self.isOverrideBarActive and b == pu.TopCenteredAnchor.Bar end
    pu.actionBars.stanceBar = stance
    pu.overrideBars = { stance }
    pu.activeBar = pu.TopCenteredAnchor.Bar
    pu.page = 1
    function pu:GetActiveBar() return self.activeBar end
    function pu:SetActiveActionBar(b) self.activeBar = b end
    function pu:GetCurrentPage() return self.page end
    -- The tracker's slots as PageUnit.lua keeps them: currentState 1 current,
    -- 2 page with actions, 3 empty. PAGES_USED: pages with actions.
    PAGES_USED = { [1] = true, [2] = true }
    function pu:SetCurrentPage(p)
        self.page = p
        for _, sl in ipairs(self.PageTracker.slots) do
            sl.currentState = (sl.num == p) and 1 or (PAGES_USED[sl.num] and 2 or 3)
        end
    end
    -- The page tracker's button (Backhand's BackhandPageStep clicks it).
    pu.PageTracker = CreateFrame("Frame", nil, pu)
    pu.PageTracker.slots = {}
    for i = 1, 4 do pu.PageTracker.slots[i] = { num = i, currentState = (i == 1) and 1 or (i == 2 and 2 or 3) } end
    pu.PageTracker.ChangePageButton = CreateFrame("Button", nil, pu.PageTracker)
    function GamepadMainActionBarFrame:PressActionButton(i, button, down) PRESSED = { i, down } end
    GamepadActionBarEditFrame = CreateFrame("Frame", "GamepadActionBarEditFrame", UIParent)
    GamepadActionBarEditFrame.shown = false
    -- Test helpers: trigger held (1 none, 2 LT, 3 RT, 4 both), stealth swap.
    function HoldTrigger(s)
        local a = pu[keys[s]]
        local b = a.Bar
        if s == 1 and stance.isOverrideBarActive then b = stance end
        pu:SetActiveActionBar(b)
    end
    function SetStealthBar(on)
        stance.isOverrideBarActive = on
        pu.TopCenteredAnchor.Bar.shown = not on
        stance.shown = on
        Fire("UPDATE_BONUS_ACTIONBAR")
    end
    for s = 1, 4 do for i = 1, 8 do
        local slot = (s - 1) * 8 + i
        if not (s == 1 and i >= 5) and slot <= 20 then ACTIONS[slot] = { tex = 5000 + slot } end
    end end
    for i = 1, 8 do ACTIONS[100 + i] = { tex = 6000 + i } end
end

if CONFIG.backhand then
    BackhandSecureDriver = CreateFrame("Frame", "BackhandSecureDriver", UIParent, "SecureHandlerStateTemplate")
    BackhandSecureDriver.protected = true
    BackhandSecureDriver:SetAttribute("activePanel", 1)
    local xs = { -515, -208, 102, 413 }
    for p = 1, 4 do
        local panel = CreateFrame("Frame", "BackhandPanel" .. p, UIParent)
        panel.cx, panel.cy = 960 + xs[p], 88
        panel.focusBackground = panel:CreateTexture()
        panel.modifierIcon = CreateFrame("Frame", nil, panel)
        for k = 1, 4 do
            local b = CreateFrame("Button", "BackhandButton" .. p .. "_" .. k, panel, "SecureActionButtonTemplate")
            b.visual = CreateFrame("Frame", nil, panel)
            b.visual.icon = b.visual:CreateTexture()
            b.panelIndex, b.paddleIndex = p, k
            local slot = 200 + (p - 1) * 4 + k
            if p == 1 or (p == 2 and k <= 2) then
                b:SetAttribute("type", "action")
                b:SetAttribute("action", slot)
                ACTIONS[slot] = { tex = 7000 + slot }
            end
        end
    end
end

---------------------------------------------------------------------------
-- Secure handlers, override bindings and gamepad storage: what the embedded
-- Backhand (Nightblade/Backhand) needs. Minimal, but strict where it matters:
-- protected calls refuse combat, bindings must name an existing button.
---------------------------------------------------------------------------
OVERRIDE_BINDINGS = {}        -- key -> { owner, button name }
function ClearOverrideBindings(owner)
    if inCombat then violation("ClearOverrideBindings in combat") end
    for key, b in pairs(OVERRIDE_BINDINGS) do if b.owner == owner then OVERRIDE_BINDINGS[key] = nil end end
end
function SetOverrideBindingClick(owner, isPriority, key, buttonName, mouseButton)
    if inCombat then violation("SetOverrideBindingClick in combat") end
    assert(type(owner) == "table" and type(key) == "string" and type(buttonName) == "string", "SetOverrideBindingClick args")
    assert(rawget(_G, buttonName) ~= nil, "SetOverrideBindingClick: no button named " .. buttonName)
    OVERRIDE_BINDINGS[key] = { owner = owner, button = buttonName, mouse = mouseButton }
end
function SetOverrideBinding(owner, isPriority, key, command)
    if inCombat then violation("SetOverrideBinding in combat") end
    OVERRIDE_BINDINGS[key] = { owner = owner, command = command }
end
function GetBindingAction(key, checkOverride)
    local b = checkOverride and OVERRIDE_BINDINGS[key]
    if b then return b.button and ("CLICK " .. b.button .. ":" .. (b.mouse or "LeftButton")) or b.command end
    return ""
end
function GetBindingName(action) return action end
function RegisterStateDriver(frame, state, condition)
    if inCombat then violation("RegisterStateDriver in combat") end
    assert(type(frame) == "table" and type(state) == "string" and type(condition) == "string", "RegisterStateDriver args")
    frame.stateDrivers = frame.stateDrivers or {}
    frame.stateDrivers[state] = condition
end
function UnregisterStateDriver(frame, state)
    if inCombat then violation("UnregisterStateDriver in combat") end
    if frame.stateDrivers then frame.stateDrivers[state] = nil end
end
function SecureHandlerSetFrameRef(frame, label, ref)
    if inCombat then violation("SecureHandlerSetFrameRef in combat") end
    frame.frameRefs = frame.frameRefs or {}
    frame.frameRefs[label] = ref
end
function methods:SetFrameRef(label, ref) SecureHandlerSetFrameRef(self, label, ref) end
function methods:WrapScript(frame, script, pre, post)
    if inCombat then violation("WrapScript in combat") end
    frame.wrapped = frame.wrapped or {}
    frame.wrapped[script] = pre
end
function methods:Execute(body) self.executed = (self.executed or 0) + 1 end
function CopyTable(t)
    local out = {}
    for k, v in pairs(t) do out[k] = type(v) == "table" and CopyTable(v) or v end
    return out
end
-- Gamepad action storage: slots 181-436 (pet storage starts lower, at 11).
C_GamepadUI = {
    GetFirstGamepadActionStorageSlotIndex = function() return 181 end,
    GetFirstGamepadPetActionStorageSlotIndex = function() return 11 end,
    IsValidGamepadActionStorageSlotIndex = function(slot) return type(slot) == "number" and slot >= 181 and slot <= 436 end,
    GetFirstGamepadActionBarStorageSlotIndexForActiveStance = function() return 101 end,
}
-- Global action API (the embedded Backhand calls these directly), on the same ACTIONS.
function GetActionTexture(slot) return C_ActionBar.GetActionTexture(slot) end
function IsUsableAction(slot) return C_ActionBar.IsUsableAction(slot) end
function IsActionInRange(slot) return C_ActionBar.IsActionInRange(slot) end
function GetActionCount(slot) local a = ACTIONS[slot] return a and a.count or 0 end
function GetActionInfo(slot) if ACTIONS[slot] then return "spell", 1752 end return nil end
function GetActionText() return nil end
function IsCurrentAction() return false end
function IsAutoRepeatAction() return false end
function IsAttackAction() return false end
function IsEquippedAction() return false end
