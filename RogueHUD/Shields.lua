-- Absorb shields on the player and target health bars: a thin line along
-- the top of the bar, as long as the shield is a share of the maximum
-- health, and the amount in the middle of the bar (setting).
--
-- The reading is the client's own (UnitGetTotalAbsorbs), passed straight to
-- the widgets: StatusBar SetMinMaxValues / SetValue, and the number through
-- C_StringUtil.TruncateWhenZero (empty for a zero shield, hidden or not)
-- when the client has it, else SetFormattedText. It may be hidden: it is
-- never compared, added or stored. Only a plain zero (or no reading) hides
-- the line. The approach is the one of UsefulPlatesAndTooltips' ShieldsInfo
-- (GPL-3.0-or-later, see CREDITS.md), reduced to our two bars.
local ADDON, ns = ...
local S = {}
ns.modules.Shields = S

local Call, IsSecret, Num, Present = ns.Call, ns.IsSecret, ns.Num, ns.Present
local C = ns.modules.Console
local L = ns.L

S.COLOR = { 0.62, 0.86, 1.0, 0.85 }    -- pale blue
S.HEIGHT = 3
local parts = {}                        -- unit -> { line, num, bar }

local function make(bar, unit)
    local base = Num(Call(bar.GetFrameLevel, bar)) or 2
    local line = CreateFrame("StatusBar", nil, bar)
    line:EnableMouse(false)
    line:SetFrameLevel(base + 4)         -- over the fill and the watermarks, under the text layer
    line:SetStatusBarTexture(C.WHITE)
    line:SetStatusBarColor(S.COLOR[1], S.COLOR[2], S.COLOR[3], S.COLOR[4])
    if bar.reverse then line:SetReverseFill(true) end
    line:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
    line:SetPoint("TOPRIGHT", bar, "TOPRIGHT", 0, 0)
    line:SetHeight(S.HEIGHT)
    line:SetMinMaxValues(0, 1)
    line:SetValue(0)
    line:Hide()
    local num = C.Font(bar.text or bar, 11, { S.COLOR[1], S.COLOR[2], S.COLOR[3] }, "CENTER", "OUTLINE")
    num:SetPoint("CENTER", bar, "CENTER", 0, 0)
    num:Hide()
    parts[unit] = { line = line, num = num, bar = bar }
end

local function build()
    make(C.me.hp, "player")
    make(C.foe.hp, "target")
    S.parts = parts
    S.Update()
end
table.insert(ns.builders, build)

-- The client's answer, untouched (nil when missing or refused).
function S.Read(unit)
    if type(UnitGetTotalAbsorbs) ~= "function" then return nil end
    local ok, v = pcall(UnitGetTotalAbsorbs, unit)
    if not ok then return nil end
    return v
end

local function hide(p)
    p.line:Hide()
    p.num:Hide()
end

local function setNumber(p, v)
    if C_StringUtil and type(C_StringUtil.TruncateWhenZero) == "function" then
        local ok, txt = pcall(C_StringUtil.TruncateWhenZero, v)
        if ok and pcall(p.num.SetText, p.num, txt) then return true end
    end
    return pcall(p.num.SetFormattedText, p.num, "%.0f", v)
end

function S.UpdateUnit(unit)
    local p = parts[unit]
    if not p or S.testing then return end
    if ns.db.shields == false then hide(p) return end
    if unit == "target" and not ns.Bool(Call(UnitExists, "target")) then hide(p) return end
    local v = S.Read(unit)
    if not Present(v) or (not IsSecret(v) and (type(v) ~= "number" or v <= 0)) then hide(p) return end
    local max = Call(UnitHealthMax, unit)
    pcall(p.line.SetMinMaxValues, p.line, 0, max)
    pcall(p.line.SetValue, p.line, v)
    p.line:Show()
    if ns.db.shieldsNumber ~= false and setNumber(p, v) then p.num:Show() else p.num:Hide() end
end

function S.Update()
    S.UpdateUnit("player")
    S.UpdateUnit("target")
end

-- Sample for /rhud test: a quarter of the player's health, a sixth of the target's.
function S.SetTest(on)
    S.testing = on and true or false
    if not parts.player then return end
    if not on then S.Update() return end
    for unit, share in pairs({ player = 25, target = 15 }) do
        local p = parts[unit]
        if ns.db.shields ~= false then
            p.line:SetMinMaxValues(0, 100) p.line:SetValue(share) p.line:Show()
            if ns.db.shieldsNumber ~= false then p.num:SetText(unit == "player" and "250" or L["1,500"]) p.num:Show() else p.num:Hide() end
        else
            hide(p)
        end
    end
end

local function refresh() if ns.built then S.Update() end end
ns.On("UNIT_ABSORB_AMOUNT_CHANGED", function() if ns.built then S.UpdateUnit("player") end end, "player")
ns.On("UNIT_ABSORB_AMOUNT_CHANGED", function() if ns.built then S.UpdateUnit("target") end end, "target")
ns.On("UNIT_MAXHEALTH", refresh, "player")
ns.On("UNIT_MAXHEALTH", refresh, "target")
ns.On("PLAYER_TARGET_CHANGED", refresh)
ns.Listen("BUILT", refresh)
local acc = 0
ns.OnTick(function()
    acc = acc + 1
    if acc >= 5 then acc = 0 refresh() end        -- a missed event: twice a second
end)
