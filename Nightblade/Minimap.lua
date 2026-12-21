-- Minimap button. Through LibDataBroker-1.1 + LibDBIcon-1.0 when another
-- addon has loaded them (OneForAll collects "LibDBIcon10_*" buttons and
-- LibDBIcon's own list); otherwise our own round button, a named Button
-- parented to Minimap, 31 x 31, which OneForAll also picks up (it scans the
-- named, clickable, 18-48 px square children of Minimap / MinimapBackdrop /
-- MinimapCluster). Left click: settings; right click: edit mode.
local ADDON, ns = ...
local M = {}
ns.modules.Minimap = M

local Call, Num = ns.Call, ns.Num
local L = ns.L
M.ICON = "Interface\\Icons\\Ability_Stealth"
M.NAME = "NightbladeMinimapButton"

local function onClick(button)
    if button == "RightButton" then
        ns.modules.Edit.Toggle()
    else
        ns.modules.Options.Toggle()
    end
end
M.OnClick = onClick

local function tooltip(tt)
    tt:AddLine("Nightblade")
    tt:AddLine(L["Left click: settings"], 1, 1, 1)
    tt:AddLine(L["Right click: edit mode (out of combat)"], 1, 1, 1)
end
M.Tooltip = tooltip

local function libs()
    if type(LibStub) ~= "function" and type(LibStub) ~= "table" then return nil end
    local ok1, ldb = pcall(LibStub, "LibDataBroker-1.1", true)
    local ok2, icon = pcall(LibStub, "LibDBIcon-1.0", true)
    if ok1 and ok2 and ldb and icon then return ldb, icon end
    return nil
end

-- Own button: position on the minimap rim, angle saved in db.minimap.angle.
local function placeOwn()
    local b = M.button
    local angle = math.rad(tonumber(ns.db.minimap.angle) or 200)
    local r = 80
    b:ClearAllPoints()
    b:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

local function dragTick(self)
    local mx, my = Call(Minimap.GetCenter, Minimap)
    local cx, cy = Call(GetCursorPosition)
    local scale = Num(Call(Minimap.GetEffectiveScale, Minimap)) or 1
    mx, my, cx, cy = Num(mx), Num(my), Num(cx), Num(cy)
    if not (mx and my and cx and cy) then return end
    ns.db.minimap.angle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
    placeOwn()
end

local function makeOwn()
    local parent = Minimap or UIParent
    local b = CreateFrame("Button", M.NAME, parent)
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    Call(b.RegisterForClicks, b, "LeftButtonUp", "RightButtonUp")
    Call(b.RegisterForDrag, b, "LeftButton")
    b.icon = b:CreateTexture(nil, "BACKGROUND")
    b.icon:SetTexture(M.ICON)
    b.icon:SetSize(20, 20)
    b.icon:SetPoint("CENTER", 0, 1)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.border = b:CreateTexture(nil, "OVERLAY")
    b.border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    b.border:SetSize(53, 53)
    b.border:SetPoint("TOPLEFT")
    Call(b.SetHighlightTexture, b, "Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    b:SetScript("OnClick", function(_, button) onClick(button) end)
    b:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", dragTick) end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    b:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        tooltip(GameTooltip)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    M.button = b
    placeOwn()
end

function M.Create()
    if M.kind then return M.kind end
    if type(ns.db.minimap) ~= "table" then ns.db.minimap = { hide = false } end
    local ldb, icon = libs()
    if ldb then
        local ok = pcall(function()
            M.object = ldb:NewDataObject("Nightblade", {
                type = "launcher", text = "Nightblade", icon = M.ICON,
                OnClick = function(_, button) onClick(button) end,
                OnTooltipShow = function(tt) tooltip(tt) end,
            })
            icon:Register("Nightblade", M.object, ns.db.minimap)
        end)
        if ok then M.kind, M.lib = "libdbicon", icon return M.kind end
    end
    makeOwn()
    M.kind = "own"
    M.Apply()
    return M.kind
end

-- db.minimap.hide
function M.Apply()
    local hide = ns.db.minimap and ns.db.minimap.hide
    if M.kind == "libdbicon" then
        if hide then pcall(M.lib.Hide, M.lib, "Nightblade") else pcall(M.lib.Show, M.lib, "Nightblade") end
    elseif M.button then
        M.button:SetShown(not hide)
    end
end

ns.On("PLAYER_LOGIN", function() if ns.isRogue then M.Create() end end)
