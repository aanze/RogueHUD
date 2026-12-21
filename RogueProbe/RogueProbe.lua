-- RogueProbe: a read-only diagnostic. It asks the client the questions a rogue
-- addon suite would ask (health, energy, combo points, auras, cooldowns,
-- casts, nameplates, ...) and records, for every answer, whether the value
-- is readable or "secret", in and out of combat. Nothing is displayed or
-- changed in the game; the results land in SavedVariables (RogueProbeDB),
-- which the client writes on /reload or logout.
--
-- Rule followed everywhere below: a value coming from the game is never
-- compared, tested or concatenated before IsSecret() has cleared it.
local ADDON_NAME = ...

local MAX_SNAPSHOTS = 60
local MAX_AUTO_PER_KIND = 4
local MAX_SAMPLES = 3
local STRING_CAP = 120
local MAX_CAST_SPELLS = 40

local DB
local autoCount = {}

-- Classic rogue spells (rank 1 IDs) plus Forever's Shank; the spells the
-- player actually casts are added to this list as they are seen.
local STATIC_SPELLS = {
    1752,    -- Sinister Strike
    53,      -- Backstab
    2098,    -- Eviscerate
    5171,    -- Slice and Dice
    1943,    -- Rupture
    703,     -- Garrote
    1833,    -- Cheap Shot
    408,     -- Kidney Shot
    1766,    -- Kick
    1776,    -- Gouge
    2983,    -- Sprint
    5277,    -- Evasion
    1856,    -- Vanish
    1784,    -- Stealth
    1329283, -- Shank
}

local SLICE_AND_DICE_IDS = { 5171, 6774 }

local function Print(message)
    print("|cff33ccffRogueProbe|r: " .. message)
end

-- ---------------------------------------------------------------------------
-- Secret-safe description of any value
-- ---------------------------------------------------------------------------

local function IsSecret(value)
    if type(issecretvalue) == "function" then
        local ok, result = pcall(issecretvalue, value)
        if ok then
            return result == true
        end
        return true
    end
    -- No predicate on this client: a secret refuses comparison.
    local ok = pcall(function()
        return value == 0
    end)
    return not ok
end

-- The value when it is readable, nil when it is secret.
local function Plain(value)
    if IsSecret(value) then
        return nil
    end
    return value
end

local Describe

local function DescribeTable(value, depth)
    if type(canaccesstable) == "function" then
        local ok, can = pcall(canaccesstable, value)
        if ok and not IsSecret(can) and can == false then
            return "TABLE<inaccessible>"
        end
    end

    -- Frames and other widgets: name the type instead of dumping fields.
    local okObject, objectType = pcall(function()
        if type(value.GetObjectType) == "function" then
            return value:GetObjectType()
        end
        return nil
    end)
    if okObject and not IsSecret(objectType) and objectType ~= nil then
        return "widget<" .. tostring(objectType) .. ">"
    end

    if depth >= 2 then
        return "table"
    end

    local out = {}
    local count = 0
    local ok = pcall(function()
        for key, field in pairs(value) do
            count = count + 1
            if count > 40 then
                out["!truncated"] = "more than 40 fields"
                break
            end
            local keyText = IsSecret(key) and "SECRETKEY" or tostring(key)
            out[keyText] = Describe(field, depth + 1)
        end
    end)
    if not ok then
        out["!error"] = "iteration failed"
    end
    return out
end

Describe = function(value, depth)
    depth = depth or 0
    if IsSecret(value) then
        local ok, valueType = pcall(type, value)
        if ok and not IsSecret(valueType) and type(valueType) == "string" then
            return "SECRET<" .. valueType .. ">"
        end
        return "SECRET<?>"
    end

    local valueType = type(value)
    if valueType == "nil" then
        return "nil"
    elseif valueType == "boolean" then
        return value and "true" or "false"
    elseif valueType == "number" then
        return tostring(value)
    elseif valueType == "string" then
        if #value > STRING_CAP then
            -- Cut on a character boundary: drop a trailing partial UTF-8 sequence.
            value = string.gsub(string.sub(value, 1, STRING_CAP), "[\192-\255][\128-\191]*$", "") .. "..."
        end
        return '"' .. value .. '"'
    elseif valueType == "table" then
        return DescribeTable(value, depth)
    end
    return valueType
end

-- Turns the results of a pcall into a list of descriptions.
local function Collect(ok, ...)
    if not ok then
        local err = ...
        if IsSecret(err) then
            return { error = "SECRET error" }
        end
        return { error = string.sub(tostring(err), 1, 200) }
    end
    local count = select("#", ...)
    if count == 1 then
        -- The common case, kept flat so the saved file stays readable.
        return Describe((...))
    end
    local out = { n = count }
    for i = 1, math.min(count, 12) do
        out[i] = Describe((select(i, ...)))
    end
    return out
end

local function Resolve(path)
    local node = _G
    for part in string.gmatch(path, "[^%.]+") do
        if type(node) ~= "table" then
            return nil
        end
        node = node[part]
    end
    return node
end

local function ArgText(...)
    local parts = {}
    for i = 1, select("#", ...) do
        local arg = select(i, ...)
        local argType = type(arg)
        if argType == "string" or argType == "number" or argType == "boolean" or argType == "nil" then
            parts[#parts + 1] = tostring(arg)
        else
            parts[#parts + 1] = "<" .. argType .. ">"
        end
    end
    return table.concat(parts, ",")
end

-- Calls a global function by path, records what came back under
-- "path(args)" and returns the raw results for follow-up probes.
local function Call(store, path, ...)
    local label = path .. "(" .. ArgText(...) .. ")"
    local fn = Resolve(path)
    if type(fn) ~= "function" then
        store[label] = "MISSING"
        return nil
    end
    local function Finish(ok, ...)
        store[label] = Collect(ok, ...)
        if ok then
            return ...
        end
        return nil
    end
    return Finish(pcall(fn, ...))
end

-- Calls object:method() for each method name, for duration objects and such.
local function DescribeMethods(object, methods)
    local out = {}
    for _, method in ipairs(methods) do
        out[method] = Collect(pcall(function()
            return object[method](object)
        end))
    end
    return out
end

local DURATION_METHODS = { "HasSecretValues", "IsZero", "GetRemainingDuration", "GetTotalDuration", "GetElapsedDuration" }

local function CountSecrets(node)
    local secrets, total = 0, 0
    if type(node) == "string" then
        total = 1
        if string.sub(node, 1, 6) == "SECRET" then
            secrets = 1
        end
    elseif type(node) == "table" then
        for _, child in pairs(node) do
            local childSecrets, childTotal = CountSecrets(child)
            secrets = secrets + childSecrets
            total = total + childTotal
        end
    end
    return secrets, total
end

-- ---------------------------------------------------------------------------
-- Probes
-- ---------------------------------------------------------------------------

local stepCurve
local function GetStepCurve()
    if stepCurve ~= nil then
        return stepCurve or nil
    end
    stepCurve = false
    local create = Resolve("C_CurveUtil.CreateCurve")
    if type(create) == "function" then
        local ok, curve = pcall(create)
        if ok and curve ~= nil then
            pcall(function()
                local stepType = Resolve("Enum.LuaCurveType.Step")
                if stepType ~= nil then
                    curve:SetType(stepType)
                end
                curve:AddPoint(0, 1)
                curve:AddPoint(0.2, 0)
                curve:AddPoint(1, 0)
            end)
            stepCurve = curve
        end
    end
    return stepCurve or nil
end

local readbackBar
local function GetReadbackBar()
    if not readbackBar then
        readbackBar = CreateFrame("StatusBar", nil, UIParent)
        readbackBar:SetSize(100, 4)
        readbackBar:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
        readbackBar:SetAlpha(0)
        readbackBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
        readbackBar:SetMinMaxValues(0, 5)
    end
    return readbackBar
end

local function ProbeContext()
    local context = {
        time = date("%H:%M:%S"),
        inCombatLockdown = InCombatLockdown() and "true" or "false",
    }
    Call(context, "UnitAffectingCombat", "player")
    Call(context, "IsInInstance")
    Call(context, "GetRealZoneText")
    Call(context, "UnitExists", "target")
    Call(context, "UnitIsDead", "target")

    local isActive = Resolve("C_RestrictedActions.IsAddOnRestrictionActive")
    local types = Resolve("Enum.AddOnRestrictionType")
    if type(isActive) == "function" and type(types) == "table" then
        context.restrictions = {}
        for name, value in pairs(types) do
            context.restrictions[tostring(name)] = Collect(pcall(isActive, value))
        end
    else
        context.restrictions = "MISSING"
    end
    for _, path in ipairs({ "C_Secrets.ShouldUnitIdentityBeSecret", "C_Secrets.ShouldUnitStatsBeSecret" }) do
        Call(context, path, "target")
        Call(context, path, "player")
    end
    return context
end

local function ProbeResources(store)
    for _, unit in ipairs({ "player", "target" }) do
        Call(store, "UnitHealth", unit)
        Call(store, "UnitHealthMax", unit)
        Call(store, "UnitHealthPercent", unit)
    end
    local scale = Resolve("CurveConstants.ScaleTo100")
    if scale ~= nil then
        store["UnitHealthPercent(target,true,ScaleTo100)"] = Collect(pcall(UnitHealthPercent, "target", true, scale))
    end
    local curve = GetStepCurve()
    if curve and type(UnitHealthPercent) == "function" then
        store["UnitHealthPercent(target,false,stepCurve)"] = Collect(pcall(UnitHealthPercent, "target", false, curve))
    else
        store["UnitHealthPercent(target,false,stepCurve)"] = "MISSING curve"
    end

    Call(store, "UnitPowerType", "player")
    Call(store, "UnitPower", "player", 3)
    Call(store, "UnitPowerMax", "player", 3)
    local combo = Call(store, "UnitPower", "player", 4)
    Call(store, "UnitPowerMax", "player", 4)
    Call(store, "GetComboPoints", "player", "target")
    Call(store, "UnitPowerPercent", "player", 3)

    -- Can a secret combo count be read back from a bar it was handed to?
    local ok, result = pcall(function()
        local bar = GetReadbackBar()
        -- No "combo or 0": even a truth test on a secret can raise.
        if IsSecret(combo) then
            bar:SetValue(combo)
        else
            bar:SetValue(type(combo) == "number" and combo or 0)
        end
        return {
            GetValue = Collect(pcall(bar.GetValue, bar)),
            fillWidth = Collect(pcall(function()
                return bar:GetStatusBarTexture():GetWidth()
            end)),
        }
    end)
    store["comboReadback"] = ok and result or { error = "bar test failed" }
end

local function ProbeIdentity(store)
    for _, unit in ipairs({ "target", "nameplate1" }) do
        Call(store, "UnitGUID", unit)
        Call(store, "UnitName", unit)
        Call(store, "UnitLevel", unit)
        Call(store, "UnitClassification", unit)
        Call(store, "UnitCreatureType", unit)
        Call(store, "UnitIsPlayer", unit)
        Call(store, "UnitCanAttack", "player", unit)
    end
    Call(store, "UnitIsUnit", "target", "nameplate1")
    Call(store, "UnitThreatSituation", "player", "target")
    Call(store, "UnitDetailedThreatSituation", "player", "target")
end

local function ProbeCasts(store)
    for _, unit in ipairs({ "target", "player" }) do
        Call(store, "UnitCastingInfo", unit)
        Call(store, "UnitChannelInfo", unit)
        local castDuration = Call(store, "UnitCastingDuration", unit)
        if not IsSecret(castDuration) and castDuration ~= nil and type(castDuration) ~= "number" then
            store["UnitCastingDuration(" .. unit .. "):methods"] = DescribeMethods(castDuration, DURATION_METHODS)
        end
        Call(store, "UnitChannelDuration", unit)
    end
end

local function ProbeAuraList(store, unit, filter)
    local byIndex = Resolve("C_UnitAuras.GetAuraDataByIndex")
    local prefix = "auras(" .. unit .. "," .. filter .. ")"
    if type(byIndex) ~= "function" then
        store[prefix] = "MISSING"
        return
    end

    local firstInstanceID
    local readable = 0
    for index = 1, 40 do
        local ok, aura = pcall(byIndex, unit, index, filter)
        if index <= 3 then
            store[prefix .. "#" .. index] = Collect(ok, aura)
        end
        if not ok or IsSecret(aura) or aura == nil then
            break
        end
        readable = readable + 1
        if not firstInstanceID and type(aura) == "table" then
            local okField, instanceID = pcall(function()
                return aura.auraInstanceID
            end)
            if okField then
                firstInstanceID = Plain(instanceID)
            end
        end
    end
    store[prefix .. ":readableCount"] = tostring(readable)

    Call(store, "C_UnitAuras.GetUnitAuras", unit, filter)
    Call(store, "C_UnitAuras.GetUnitAuraInstanceIDs", unit, filter)

    if firstInstanceID then
        Call(store, "C_UnitAuras.GetAuraDataByAuraInstanceID", unit, firstInstanceID)
        local duration = Call(store, "C_UnitAuras.GetAuraDuration", unit, firstInstanceID)
        if not IsSecret(duration) and duration ~= nil then
            store[prefix .. ":durationObject"] = DescribeMethods(duration, DURATION_METHODS)
        end
    end
end

local function ProbeAuras(store)
    ProbeAuraList(store, "target", "HARMFUL|PLAYER")
    ProbeAuraList(store, "target", "HARMFUL")
    ProbeAuraList(store, "player", "HELPFUL")
    ProbeAuraList(store, "nameplate1", "HARMFUL|PLAYER")

    for _, spellID in ipairs(SLICE_AND_DICE_IDS) do
        Call(store, "C_UnitAuras.GetPlayerAuraBySpellID", spellID)
    end
    local getName = Resolve("C_Spell.GetSpellName")
    if type(getName) == "function" then
        local ok, name = pcall(getName, SLICE_AND_DICE_IDS[1])
        name = ok and Plain(name) or nil
        if type(name) == "string" then
            Call(store, "C_UnitAuras.GetAuraDataBySpellName", "player", name, "HELPFUL")
        end
    end
end

local function ProbeSpell(spellID)
    local entry = {}
    Call(entry, "C_Spell.GetSpellName", spellID)
    Call(entry, "IsPlayerSpell", spellID)
    Call(entry, "C_SpellBook.IsSpellKnown", spellID)
    Call(entry, "C_Spell.GetSpellCooldown", spellID)
    Call(entry, "C_Spell.GetSpellBaseCooldown", spellID)
    Call(entry, "C_Spell.IsSpellUsable", spellID)
    Call(entry, "C_Spell.GetSpellPowerCost", spellID)
    Call(entry, "C_Spell.IsSpellInRange", spellID, "target")
    Call(entry, "C_Spell.GetSpellCharges", spellID)
    local duration = Call(entry, "C_Spell.GetSpellCooldownDuration", spellID)
    if not IsSecret(duration) and duration ~= nil then
        entry.durationObject = DescribeMethods(duration, DURATION_METHODS)
    end
    return entry
end

local function ProbeSpells(store)
    store.spells = {}
    local seen = {}
    for _, spellID in ipairs(STATIC_SPELLS) do
        seen[spellID] = true
        store.spells["s" .. spellID] = ProbeSpell(spellID)
    end
    for spellID in pairs(DB.castSpells) do
        if not seen[spellID] then
            store.spells["s" .. spellID] = ProbeSpell(spellID)
        end
    end
    Call(store, "C_Spell.GetSpellDescription", 2098)
end

local function ProbeStats(store)
    Call(store, "UnitAttackPower", "player")
    Call(store, "UnitDamage", "player")
    Call(store, "UnitAttackSpeed", "player")
    Call(store, "GetCritChance")
    Call(store, "C_ClassTalents.GetActiveConfigID")
    Call(store, "GetShapeshiftForm")
    Call(store, "GetBonusBarOffset")
    Call(store, "IsStealthed")
end

local function ProbeNameplates(store)
    local plate = Call(store, "C_NamePlate.GetNamePlateForUnit", "target")
    if not IsSecret(plate) and plate ~= nil then
        store["targetPlate:IsForbidden"] = Collect(pcall(function()
            return plate:IsForbidden()
        end))
        store["targetPlate:IsProtected"] = Collect(pcall(function()
            return plate:IsProtected()
        end))
        store["targetPlate:GetSize"] = Collect(pcall(function()
            return plate:GetSize()
        end))
    end
    local getPlates = Resolve("C_NamePlate.GetNamePlates")
    if type(getPlates) == "function" then
        local ok, plates = pcall(getPlates)
        if ok and not IsSecret(plates) and type(plates) == "table" then
            store["C_NamePlate.GetNamePlates:count"] = tostring(#plates)
        else
            store["C_NamePlate.GetNamePlates:count"] = Collect(ok, plates)
        end
    end
    Call(store, "UnitHealth", "nameplate1")
    Call(store, "UnitHealthMax", "nameplate1")
end

local function TakeSnapshot(reason)
    if not DB then
        return
    end
    if #DB.snapshots >= MAX_SNAPSHOTS then
        Print("limite de " .. MAX_SNAPSHOTS .. " relevés atteinte. Fais /reload, ou /rprobe reset pour repartir de zéro.")
        return
    end

    local snapshot = { reason = reason }
    local ok, err = pcall(function()
        snapshot.context = ProbeContext()
        snapshot.resources = {}
        ProbeResources(snapshot.resources)
        snapshot.identity = {}
        ProbeIdentity(snapshot.identity)
        snapshot.casts = {}
        ProbeCasts(snapshot.casts)
        snapshot.auras = {}
        ProbeAuras(snapshot.auras)
        snapshot.cooldowns = {}
        ProbeSpells(snapshot.cooldowns)
        snapshot.stats = {}
        ProbeStats(snapshot.stats)
        snapshot.nameplates = {}
        ProbeNameplates(snapshot.nameplates)
    end)
    if not ok then
        snapshot.probeError = IsSecret(err) and "SECRET error" or tostring(err)
    end

    DB.snapshots[#DB.snapshots + 1] = snapshot
    local counted, secrets, total = pcall(CountSecrets, snapshot)
    if not counted then secrets, total = -1, -1 end
    Print(string.format("relevé n°%d (%s, %s) : %d valeurs secrètes sur %d.%s",
        #DB.snapshots, reason, InCombatLockdown() and "en combat" or "hors combat", secrets, total,
        ok and "" or " ERREUR interne, voir probeError."))
end

-- Automatic snapshots, a few per kind and per instance type so that open
-- world, dungeons and battlegrounds each get their share.
local function AutoSnapshot(kind)
    local instanceType = "world"
    local ok, _, kindOfInstance = pcall(IsInInstance)
    if ok and not IsSecret(kindOfInstance) and type(kindOfInstance) == "string" and kindOfInstance ~= "none" then
        instanceType = kindOfInstance
    end
    local key = kind .. ":" .. instanceType
    autoCount[key] = (autoCount[key] or 0) + 1
    if autoCount[key] > MAX_AUTO_PER_KIND then
        return
    end
    TakeSnapshot("auto " .. key)
end

-- ---------------------------------------------------------------------------
-- One-off inventory of the API surface
-- ---------------------------------------------------------------------------

local NAMESPACES = {
    "C_Secrets", "C_RestrictedActions", "C_CurveUtil", "C_DurationUtil", "C_UnitAuras", "C_NamePlate",
    "C_DamageMeter", "C_CombatLog", "C_Spell", "C_SpellBook", "C_StringUtil", "C_ClassTalents", "C_Traits",
    "C_CooldownViewer", "CurveConstants",
}

local ENUMS = {
    "AddOnRestrictionType", "LuaCurveType", "DurationTextBindingProperty", "StatusBarTimerDirection",
    "StatusBarInterpolation", "PowerType",
}

local GLOBALS = {
    "issecretvalue", "canaccessvalue", "canaccesstable", "canaccesssecrets", "UnitHealthPercent", "UnitPowerPercent",
    "UnitCastingDuration", "UnitChannelDuration", "CombatLogGetCurrentEventInfo", "GetComboPoints", "IsPlayerSpell",
    "UnitAura", "UnitDebuff", "GetSpellCooldown", "AuraContainerSortMethod",
}

local function SortedKeys(source)
    local keys = {}
    for key in pairs(source) do
        keys[#keys + 1] = tostring(key)
    end
    table.sort(keys)
    return keys
end

local function HasMethods(object, methods)
    local out = {}
    for _, method in ipairs(methods) do
        local ok, present = pcall(function()
            return type(object[method]) == "function"
        end)
        out[method] = ok and present and "yes" or "no"
    end
    return out
end

local function RecordApiSurface()
    local api = { namespaces = {}, enums = {}, globals = {}, widgets = {} }

    for _, name in ipairs(NAMESPACES) do
        local namespace = _G[name]
        api.namespaces[name] = type(namespace) == "table" and table.concat(SortedKeys(namespace), " ") or "MISSING"
    end
    for _, name in ipairs(ENUMS) do
        local enum = Enum and Enum[name]
        if type(enum) == "table" then
            local parts = {}
            for _, key in ipairs(SortedKeys(enum)) do
                parts[#parts + 1] = key .. "=" .. tostring(enum[key])
            end
            api.enums[name] = table.concat(parts, " ")
        else
            api.enums[name] = "MISSING"
        end
    end
    for _, name in ipairs(GLOBALS) do
        api.globals[name] = type(_G[name])
    end

    local ok, err = pcall(function()
        local bar = CreateFrame("StatusBar", nil, UIParent)
        bar:Hide()
        api.widgets.StatusBar = HasMethods(bar, { "SetTimerDuration", "SetValue", "SetMinMaxValues" })

        local cooldown = CreateFrame("Cooldown", nil, UIParent, "CooldownFrameTemplate")
        cooldown:Hide()
        api.widgets.Cooldown = HasMethods(cooldown, { "SetCooldownFromDurationObject", "SetCooldownFromExpirationTime", "SetCooldown" })

        local frame = CreateFrame("Frame", nil, UIParent)
        frame:Hide()
        api.widgets.Frame = HasMethods(frame, { "SetAlphaFromBoolean", "SetShownFromBoolean" })
        local texture = frame:CreateTexture()
        api.widgets.Texture = HasMethods(texture, { "SetVertexColorFromBoolean", "SetAlphaFromBoolean" })
    end)
    if not ok then
        api.widgets.error = tostring(err)
    end

    -- The native aura container RoguecraftForever relies on for in-combat
    -- debuff icons. Only created out of combat.
    if InCombatLockdown() then
        api.auraContainer = "skipped (in combat at login)"
    else
        local loadAddOn = Resolve("C_AddOns.LoadAddOn")
        if type(loadAddOn) == "function" then
            pcall(loadAddOn, "Blizzard_AuraContainer")
        end
        local okContainer, container = pcall(CreateFrame, "AuraContainer", nil, UIParent, "CustomAuraContainerTemplate")
        if okContainer and container then
            pcall(container.Hide, container)
            api.auraContainer = HasMethods(container, {
                "AddAuraGroup", "AddAuraSlot", "SetUnit", "SetEnabled", "UpdateAllAuras",
                "SetAuraGroupLayout", "SetAuraGroupCandidateFilters",
            })
        else
            api.auraContainer = { error = string.sub(tostring(container), 1, 200) }
        end
    end

    DB.api = api
end

-- ---------------------------------------------------------------------------
-- Event log: counts per event, plus a few described samples
-- ---------------------------------------------------------------------------

local UNIT_FILTER = { player = true, target = true }

-- Events whose first argument is a unit; other units are ignored.
local UNIT_EVENTS = {
    "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_SUCCEEDED",
    "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_CHANNEL_START",
    "UNIT_SPELLCAST_INTERRUPTIBLE", "UNIT_SPELLCAST_NOT_INTERRUPTIBLE",
    "UNIT_AURA", "UNIT_COMBAT", "UNIT_HEALTH", "UNIT_POWER_UPDATE", "UNIT_POWER_FREQUENT",
    "UNIT_THREAT_SITUATION_UPDATE",
}

local OTHER_EVENTS = {
    "COMBAT_LOG_EVENT_UNFILTERED", "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", "SPELL_ACTIVATION_OVERLAY_GLOW_HIDE",
    "SPELL_UPDATE_COOLDOWN", "SPELL_UPDATE_USABLE", "PLAYER_TARGET_CHANGED", "NAME_PLATE_UNIT_ADDED",
    "NAME_PLATE_UNIT_REMOVED", "ADDON_RESTRICTION_STATE_CHANGED", "UPDATE_SHAPESHIFT_FORM",
    "UPDATE_STEALTH", "PLAYER_DEAD",
}

local isUnitEvent = {}

local function LogEvent(event, ...)
    local context = InCombatLockdown() and "combat" or "ooc"
    local detail

    if isUnitEvent[event] then
        local unit = Plain((...))
        if unit ~= nil and not UNIT_FILTER[unit] then
            return
        end
        detail = unit and tostring(unit) or "secretUnit"
        if event == "UNIT_SPELLCAST_SUCCEEDED" or event == "UNIT_SPELLCAST_SENT" then
            -- SUCCEEDED: unit, castGUID, spellID. SENT: unit, target, castGUID, spellID.
            local spellID = Plain((select(event == "UNIT_SPELLCAST_SENT" and 4 or 3, ...)))
            if type(spellID) == "number" then
                detail = detail .. ":" .. spellID
                if unit == "player" and event == "UNIT_SPELLCAST_SUCCEEDED" and not DB.castSpells[spellID] then
                    local known = 0
                    for _ in pairs(DB.castSpells) do
                        known = known + 1
                    end
                    if known < MAX_CAST_SPELLS then
                        local getName = Resolve("C_Spell.GetSpellName")
                        local ok, name = pcall(getName or tostring, spellID)
                        DB.castSpells[spellID] = ok and Plain(name) or "?"
                    end
                end
            else
                detail = detail .. ":secretSpell"
            end
        elseif event == "UNIT_POWER_UPDATE" or event == "UNIT_POWER_FREQUENT" then
            local powerType = Plain((select(2, ...)))
            detail = detail .. ":" .. (powerType and tostring(powerType) or "secretType")
        end
    end

    local bucket = DB.events[event]
    if not bucket then
        bucket = { count = {}, samples = {} }
        DB.events[event] = bucket
    end
    bucket.count[context] = (bucket.count[context] or 0) + 1

    local sampleKey = detail and (context .. ":" .. detail) or context
    local samples = bucket.samples[sampleKey]
    if not samples then
        samples = {}
        bucket.samples[sampleKey] = samples
    end
    if #samples < MAX_SAMPLES then
        local sample = { args = Collect(true, ...) }
        if event == "COMBAT_LOG_EVENT_UNFILTERED" then
            local getInfo = _G.CombatLogGetCurrentEventInfo
            sample.info = type(getInfo) == "function" and Collect(pcall(getInfo)) or "MISSING"
        end
        samples[#samples + 1] = sample
    end
end

-- ---------------------------------------------------------------------------
-- Setup
-- ---------------------------------------------------------------------------

local function EnsureDatabase()
    if type(RogueProbeDB) ~= "table" then
        RogueProbeDB = {}
    end
    DB = RogueProbeDB
    DB.snapshots = type(DB.snapshots) == "table" and DB.snapshots or {}
    DB.events = type(DB.events) == "table" and DB.events or {}
    DB.castSpells = type(DB.castSpells) == "table" and DB.castSpells or {}
    DB.registered = {}

    local version, build, buildDate, interface = GetBuildInfo()
    local _, class = UnitClass("player")
    DB.meta = {
        probeVersion = "0.1.1",
        client = tostring(version) .. " build " .. tostring(build) .. " (" .. tostring(buildDate) .. "), interface " .. tostring(interface),
        locale = GetLocale(),
        class = Describe(class),
        level = Describe(UnitLevel("player")),
        lastLogin = date("%Y-%m-%d %H:%M:%S"),
    }
end

local frame = CreateFrame("Frame")
local loggedIn = false

local function RegisterLoggedEvents()
    for _, event in ipairs(UNIT_EVENTS) do
        isUnitEvent[event] = true
        DB.registered[event] = pcall(frame.RegisterEvent, frame, event) and "yes" or "REFUSED"
    end
    for _, event in ipairs(OTHER_EVENTS) do
        DB.registered[event] = pcall(frame.RegisterEvent, frame, event) and "yes" or "REFUSED"
    end
end

frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PLAYER_REGEN_DISABLED")
frame:RegisterEvent("PLAYER_REGEN_ENABLED")

frame:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        if ... == ADDON_NAME then
            EnsureDatabase()
            -- 0.1.1: at rest unless asked (/rprobe auto). The probe was made to
            -- find out what the client lets addons read; left running, its
            -- automatic readings in a dungeon raised interface errors ("Auras
            -- cannot be accessed when secret while tainted by 'RogueProbe'").
            if DB.auto then RegisterLoggedEvents() end
        end
        return
    end
    if not DB then
        return
    end
    if not DB.auto then
        if event == "PLAYER_LOGIN" then loggedIn = true end
        return
    end

    if event == "PLAYER_LOGIN" then
        loggedIn = true
        local ok, err = pcall(RecordApiSurface)
        if not ok then
            DB.api = { error = tostring(err) }
        end
        Print("relevés automatiques actifs (/rprobe auto pour les couper).")
    elseif event == "PLAYER_ENTERING_WORLD" then
        C_Timer.After(5, function()
            if not InCombatLockdown() then
                AutoSnapshot("zone")
            end
        end)
    elseif event == "PLAYER_REGEN_DISABLED" then
        pcall(LogEvent, event, ...)
        C_Timer.After(2, function()
            if InCombatLockdown() then
                AutoSnapshot("combat+2s")
            end
        end)
        C_Timer.After(7, function()
            if InCombatLockdown() then
                AutoSnapshot("combat+7s")
            end
        end)
    elseif event == "PLAYER_REGEN_ENABLED" then
        pcall(LogEvent, event, ...)
        C_Timer.After(1.5, function()
            if not InCombatLockdown() then
                AutoSnapshot("aftercombat")
            end
        end)
    elseif loggedIn then
        local ok, err = pcall(LogEvent, event, ...)
        if not ok then
            DB.logError = IsSecret(err) and "SECRET error" or tostring(err)
        end
    end
end)

SLASH_ROGUEPROBE1 = "/rprobe"
SlashCmdList.ROGUEPROBE = function(message)
    local command = string.lower(strtrim(message or ""))
    if not DB then
        Print("pas encore initialisé.")
    elseif command == "" or command == "snap" then
        TakeSnapshot("manual")
    elseif command == "auto" then
        DB.auto = not DB.auto or nil
        Print(DB.auto and "relevés automatiques : oui, après un /reload." or "relevés automatiques : non, après un /reload.")
    elseif command == "reset" then
        DB.snapshots = {}
        DB.events = {}
        DB.castSpells = {}
        autoCount = {}
        Print("relevés effacés.")
    elseif command == "status" then
        local events = 0
        for _ in pairs(DB.events) do
            events = events + 1
        end
        local spells = 0
        for _ in pairs(DB.castSpells) do
            spells = spells + 1
        end
        Print(string.format("%d relevés, %d types d'événements, %d sorts lancés vus. Fais /reload pour écrire le fichier.",
            #DB.snapshots, events, spells))
    else
        Print("/rprobe : relevé immédiat (cible un ennemi avant)")
        Print("/rprobe status : nombre de relevés enregistrés")
        Print("/rprobe reset : tout effacer")
        Print("/rprobe auto : relevés automatiques en combat, oui / non (non par défaut)")
        Print("Avec /rprobe auto : relevés en début, milieu et fin de combat. /reload écrit le fichier.")
    end
end
