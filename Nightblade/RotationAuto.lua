-- Automatic choice of the rotation from the target (master switch
-- Rotation.db.autoPick, default off). The kind of a hostile target:
--   enemy player  -> its class token (UnitClass, second return);
--   creature      -> "caster" when its power type is mana (0), else "melee"
--                    (a player's pet counts as a creature).
-- Nothing of this is proven readable on this client: every return is
-- checked (secret or absent -> unknown kind -> no automatic change), and the
-- typed returns are recorded once per new target in diag.targetKind.
-- It acts on a target change only (out of combat, stealthed before the
-- pull, or a new target in combat), never in the middle of a sequence on
-- the same target. A rotation chosen by hand holds until the next target.
local ADDON, ns = ...
local A = ns.modules.RotationAuto or {}
ns.modules.RotationAuto = A

local Call, IsSecret, Num, Str, Bool = ns.Call, ns.IsSecret, ns.Num, ns.Str, ns.Bool
local L = ns.L

A.manual = false            -- the user's own choice holds until the next target
A.chosen = nil              -- { i, kind } when the active rotation came from a rule
A.lastKind = nil

local function Rot() return ns.modules.Rotation end

-- Called by Rotation.SetActive: who chose.
function A.Chosen(i, source)
    if source == "auto" then return end
    A.manual = true
    A.chosen = nil
end

local function typed(v)
    if IsSecret(v) then return "secret" end
    if v == nil then return "nil" end
    return type(v) .. "=" .. tostring(v)
end

-- The kind of the current target, or nil (unknown). Also returns a record
-- of what was read, for the diagnostics.
function A.Kind()
    local rec = {}
    local isPlayer = Call(UnitIsPlayer, "target")
    rec.isPlayer = typed(isPlayer)
    local c1, c2, c3 = Call(UnitClass, "target")
    rec.class = typed(c1) .. " | " .. typed(c2) .. " | " .. typed(c3)
    local p1, p2 = Call(UnitPowerType, "target")
    rec.power = typed(p1) .. " | " .. typed(p2)
    rec.creature = typed((Call(UnitCreatureType, "target")))
    rec.classification = typed((Call(UnitClassification, "target")))
    local player = Bool(isPlayer)
    local kind
    if player == true then
        local token = Str(c2)
        if token and Rot().KIND_TEXT[token] and token ~= "melee" and token ~= "caster" then kind = token end
    elseif player == false then
        local pt = Num(p1)
        if pt then kind = (pt == 0) and "caster" or "melee" end
    end
    rec.kind = kind or "unknown"
    return kind, rec
end

-- The class name: the client's when it speaks the addon's language, else
-- our own text (Rotation.KIND_TEXT, translated; 1.0.1).
function A.KindName(kind)
    if not kind then return "" end
    local loc = _G.LOCALIZED_CLASS_NAMES_MALE
    if not ns.ForeignClient() and type(loc) == "table" and type(loc[kind]) == "string" then return loc[kind]:lower() end
    return Rot().KIND_TEXT[kind] or kind
end

-- Which rotation has this kind ticked.
function A.RuleFor(kind)
    for i, r in ipairs(Rot().db.list) do
        if r.auto and r.auto[kind] then return i end
    end
end

-- Ticks / unticks a kind on a rotation; a kind belongs to one rotation only.
function A.SetKind(i, kind, on)
    local list = Rot().db.list
    if not (list[i] and Rot().KIND_TEXT[kind]) then return end
    for _, r in ipairs(list) do
        if r.auto then r.auto[kind] = nil end
    end
    if on then
        list[i].auto = list[i].auto or {}
        list[i].auto[kind] = true
    end
end

local seen = {}
local function record(kind, rec)
    local db = NightbladeDB and NightbladeDB.diag
    if not db then return end
    rec.combat = ns.InCombat()
    db.targetKind = db.targetKind or {}
    if #db.targetKind < 40 then db.targetKind[#db.targetKind + 1] = rec end
    if Rot().Journal then Rot().Journal("target kind", { kind = kind or "unknown" }) end
end

-- A new hostile target: apply the rule for its kind.
function A.OnTarget()
    local R = Rot().db
    if not R then return end
    A.manual = false                        -- a hand-picked rotation holds until here
    if not ns.HostileTarget() then return end
    local guid = Str(Call(UnitGUID, "target")) or "?"
    local kind, rec = A.Kind()
    if not seen[guid] then
        seen[guid] = true
        rec.guid = guid
        record(kind, rec)
    end
    A.lastKind = kind
    if not (R.autoPick and R.enabled) or not kind then return end
    local i = A.RuleFor(kind)
    if not i then return end                -- no rule: the current rotation stays
    local changed = i ~= R.active
    if changed then Rot().SetActive(i, true, "auto") end
    A.chosen = { i = i, kind = kind }
    if changed and ns.modules.RotationUI then
        ns.modules.RotationUI.Toast(R.list[i].name .. " (" .. A.KindName(kind) .. ")", L["AUTO ROTATION"])
    end
    if ns.modules.RotationUI then ns.modules.RotationUI.Label() end
end

-- Master switch.
function A.SetEnabled(on)
    Rot().db.autoPick = on and true or false
    -- Applied at once: the current target is evaluated now (a hand-picked
    -- rotation no longer holds), and the label shows the automatic state
    -- either way (" · auto" only when a rule actually chose the rotation).
    A.manual = false
    A.chosen = nil
    local before = Rot().db.active
    if on and ns.HostileTarget() then A.OnTarget() end
    if ns.modules.RotationUI then
        -- A rule that changed the rotation already said so (« Stun lock (mage) »).
        if Rot().db.active == before then
            ns.modules.RotationUI.Toast(on and L["Automatic rotation choice"] or L["Automatic choice off"])
        end
        ns.modules.RotationUI.Label()
    end
end
function A.Toggle() A.SetEnabled(not Rot().db.autoPick) end

-- Current rotation chosen by a rule? (label suffix, tooltip)
function A.IsAuto()
    local R = Rot().db
    return R and R.autoPick and A.chosen ~= nil and A.chosen.i == R.active and not A.manual
end

local lastGuid
ns.On("PLAYER_TARGET_CHANGED", function()
    if not ns.built then return end
    local g = Str(Call(UnitGUID, "target"))
    if g == lastGuid then return end        -- same target: never mid-sequence
    lastGuid = g
    A.OnTarget()
end)

function Nightblade_RotationAuto() if Rot().db then A.Toggle() end end
-- Its name: English until the saved language is known (ADDON_LOADED).
BINDING_NAME_NIGHTBLADE_ROTATION_AUTO = "Automatic rotation choice"
ns.On("ADDON_LOADED", function(_, name)
    if name == ADDON then BINDING_NAME_NIGHTBLADE_ROTATION_AUTO = L["Automatic rotation choice"] end
end)
