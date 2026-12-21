-- Clicks on our health bars, as on the game's unit frames (asked for in
-- game: with the game's player frame hidden by Nightblade, there was no
-- right-click on oneself any more, so no "Reset all instances").
-- Secure unit buttons over our player and target health bars: left click
-- targets the unit, right click opens the game's own unit menu
-- ("togglemenu", SecureTemplates.lua, forever branch), opened by secure
-- code so nothing of ours runs inside the menu (no taint for the gamepad).
-- Parented to UIParent and anchored to our bars out of combat only, like
-- the poison and lockpick buttons; the target's shows only while a target
-- exists (RegisterUnitWatch, handled by the game in combat too).
local ADDON, ns = ...
local U = {}
ns.modules.UnitClick = U

local C = ns.modules.Console

local function make(name, unit)
    local b = CreateFrame("Button", name, UIParent, "SecureUnitButtonTemplate")
    b:SetAttribute("unit", unit)
    b:SetAttribute("*type1", "target")
    b:SetAttribute("*type2", "togglemenu")
    b:RegisterForClicks("AnyUp")
    b:SetFrameStrata("MEDIUM")
    return b
end

function U.Build()
    if U.player or not (C.me and C.me.hp and C.foe and C.foe.hp) then return end
    if ns.db.unitClicks == false then return end
    U.player = make("NightbladePlayerClick", "player")
    U.target = make("NightbladeTargetClick", "target")
    if type(RegisterUnitWatch) == "function" then RegisterUnitWatch(U.target) end
end

function U.Place()
    if not U.player then return end
    ns.OutOfCombat("unitClicks", function()
        for _, pair in ipairs({ { U.player, C.me.hp }, { U.target, C.foe.hp } }) do
            local b, bar = pair[1], pair[2]
            b:ClearAllPoints()
            b:SetAllPoints(bar)
            b:SetFrameLevel((bar:GetFrameLevel() or 0) + 20)
        end
    end)
end

ns.Listen("BUILT", function()
    ns.OutOfCombat("unitClicksBuild", function()
        U.Build()
        U.Place()
    end)
end)
table.insert(C.placers, function() U.Place() end)
