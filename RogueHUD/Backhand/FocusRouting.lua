-- Backhand (MIT) by SillyNameRandomNumber - https://github.com/snrn-Pontus/Backhand
-- Source: Backhand 0.9.1 with upstream pull requests #23 and #26 ("0.9.1-stance").
-- MIT licence, notice in Backhand/LICENSE; this file is not relicensed.
-- Embedded in RogueHUD: changes limited to the lines marked RHUD.
local RHUD_L = select(2, ...).BackhandLoader if not RHUD_L then return end RHUD_L.Add("FocusRouting.lua", function(...) -- RHUD
-- Switches paddle layers in combat by following the native crossbar focus,
-- for setups where LT and RT are not emulated modifier keys.
local _, ns = ...

local PADDLE_COUNT = ns.PADDLE_COUNT
local secureDriver = ns.secureDriver
local buttons = ns.buttons
local focusRouting = ns.focusRouting
local SafeCall = ns.SafeCall
local SetButtonPushed = ns.SetButtonPushed

-- The paddle's router (see focusRouting.CreateRouters) performs the action itself, so
-- it keeps a copy of every panel's attributes under the button name "panelN".
-- The "*" prefix makes them match with any modifier key held.
local ROUTED_ATTRIBUTES = { "type", "action", "spell", "item", "macrotext" }

function focusRouting.SyncAttributes(button)
    local router = focusRouting.routers[button.paddleIndex]
    if not router then
        return
    end
    local suffix = "-panel" .. button.panelIndex
    for _, name in ipairs(ROUTED_ATTRIBUTES) do
        router:SetAttribute("*" .. name .. suffix, button:GetAttribute(name))
    end
end

-- The crossbar layer whose bar the stance bar stands in for, from the
-- game's Stance Bar Override setting (Enum.GamepadStanceBarOverride: None,
-- or Page<N><Top|Left|Right|Bottom>Bar). Only the bar's position matters:
-- the stance bar is raised only while it shows in that bar's place, whatever
-- page that is on. nil when no stance bar replaces a bar.
local BAR_POSITION_PANELS = { Top = 1, Left = 2, Right = 3, Bottom = 4 }

local function GetStanceBarPanel()
    local enum = Enum and Enum.GamepadStanceBarOverride
    local value = tonumber(SafeCall(GetCVar, "GamepadStanceBarOverride"))
    if type(enum) ~= "table" or not value then
        return nil
    end
    for name, enumValue in pairs(enum) do
        if enumValue == value and type(name) == "string" then
            local position = name:match("^Page%d+(%a-)Bar$")
            return position and BAR_POSITION_PANELS[position] or nil
        end
    end
    return nil
end
focusRouting.GetStanceBarPanel = GetStanceBarPanel

-- Picks the panel from the native crossbar focus at the moment a paddle is
-- pressed. The crossbar raises its focused bar one frame level above the
-- others (Blizzard_GamepadActionBars ShowHighlight/HideHighlight), and that
-- level is readable from restricted code in combat. Refs 1-4 are the top,
-- left, right and bottom bars, matching panels 1-4. Ref 5 is the stance bar:
-- in a form or stance the crossbar raises it instead of the bar it replaces,
-- so it counts as that bar's panel ("stancePanel"). No single highest bar
-- (not set up yet, or a possess bar holds the focus) means panel 1.
local PRECLICK = [[
    local stancePanel = tonumber(self:GetAttribute("stancePanel"))
    local panel, best, tied = 1, nil, false
    for i = 1, 5 do
        local ref
        if i < 5 or stancePanel then
            ref = self:GetFrameRef("nativeBar" .. i)
        end
        if ref then
            local level = ref:GetFrameLevel()
            local refPanel = i
            if i == 5 then
                refPanel = stancePanel
            end
            if not best or level > best then
                panel, best, tied = refPanel, level, false
            elseif level == best then
                tied = true
            end
        elseif i < 5 then
            tied = true
            break
        end
    end
    if tied then
        panel = 1
    end
    self:SetAttribute("routedPanel", panel)
    return "panel" .. panel
]]

-- When LT and RT are not emulated Shift/Ctrl/Alt, no macro condition can see
-- them, so the layer driver cannot switch bindings in combat. Instead each
-- paddle key is bound to one hidden router that chooses the panel itself.
function focusRouting.CreateRouters()
    for paddleIndex = 1, PADDLE_COUNT do
        local router = CreateFrame("Button", "BackhandRouter" .. paddleIndex, UIParent, "SecureActionButtonTemplate")
        router.paddleIndex = paddleIndex
        router:SetSize(1, 1)
        router:SetAlpha(0)
        router:EnableMouse(false)
        router:RegisterForClicks("AnyUp", "AnyDown")
        router:SetAttribute("useOnKeyDown", true)
        secureDriver:WrapScript(router, "OnClick", PRECLICK)
        -- Mirror the pressed look onto the panel button that fired.
        router:SetScript("PostClick", function(self, _, down)
            if self.pushedButton then
                SetButtonPushed(self.pushedButton, false)
                self.pushedButton = nil
            end
            if down then
                local panel = tonumber(self:GetAttribute("routedPanel")) or 1
                local button = buttons[panel] and buttons[panel][self.paddleIndex]
                if button then
                    SetButtonPushed(button, true)
                    self.pushedButton = button
                end
            end
        end)
        focusRouting.routers[paddleIndex] = router
    end
end

-- The top, left, right and bottom crossbar bars, or nil when the native
-- crossbar is missing. Restricted code may only read protected frames in
-- combat; the bars are protected through their secure action buttons, but
-- fall back to a button in case the client does not propagate that.
local NATIVE_BAR_ANCHORS = { "TopCenteredAnchor", "LeftCenteredAnchor", "RightCenteredAnchor", "BottomCenteredAnchor" }

-- A bar, or its first button if the bar itself is not protected, and
-- whether the bar itself was used; nil when neither can be read in combat.
local function GetProtectedBarFrame(bar)
    if not bar then
        return nil
    end
    if SafeCall(bar.IsProtected, bar) then
        return bar, true
    end
    local frame = bar.Left and bar.Left.ActionButton1
    if frame and SafeCall(frame.IsProtected, frame) then
        return frame, false
    end
    return nil
end

-- The four crossbar bars (top, left, right, bottom), then the stance bar as
-- frames[5] when it can be compared with them. nil when the crossbar is
-- missing.
local function FindNativeBars()
    local pageUnit = _G.GamepadMainActionBarFramePageUnit
        or (_G.GamepadMainActionBarFrame and _G.GamepadMainActionBarFrame.PageUnit)
    if not pageUnit then
        return nil
    end

    local frames = {}
    local usedBar
    for i, anchorKey in ipairs(NATIVE_BAR_ANCHORS) do
        local frame, isBar = GetProtectedBarFrame(pageUnit[anchorKey] and pageUnit[anchorKey].Bar)
        if not frame then
            return nil
        end
        if usedBar == nil then
            usedBar = isBar
        elseif usedBar ~= isBar then
            usedBar = "mixed"
        end
        frames[i] = frame
    end

    -- Optional. A bar and a button sit at different frame levels, so the
    -- stance bar only joins when it is read the same way as the four bars.
    -- Without it, a stance layer falls back to panel 1 as before.
    local stanceFrame, stanceIsBar = GetProtectedBarFrame((pageUnit.actionBars and pageUnit.actionBars.stanceBar)
        or (pageUnit.TopCenteredAnchor and pageUnit.TopCenteredAnchor.StanceBar))
    if stanceFrame and stanceIsBar == usedBar then
        frames[5] = stanceFrame
    end
    return frames
end

-- The panel the routers would pick right now (same rule as PRECLICK).
function focusRouting.GetPanel()
    local frames = FindNativeBars()
    if not frames then
        return nil
    end
    local stancePanel = frames[5] and GetStanceBarPanel()
    local panel, best, tied = 1, nil, false
    for i = 1, 5 do
        local frame = frames[i]
        if frame and (i < 5 or stancePanel) then
            local level = frame:GetFrameLevel()
            local framePanel = i == 5 and stancePanel or i
            if not best or level > best then
                panel, best, tied = framePanel, level, false
            elseif level == best then
                tied = true
            end
        end
    end
    return tied and 1 or panel
end

function focusRouting.Setup()
    local frames = FindNativeBars()
    if not frames or not focusRouting.routers[1] or type(SecureHandlerSetFrameRef) ~= "function" then
        return false
    end
    local stancePanel = frames[5] and GetStanceBarPanel()
    for _, router in ipairs(focusRouting.routers) do
        for i = 1, 5 do
            if frames[i] then
                SecureHandlerSetFrameRef(router, "nativeBar" .. i, frames[i])
            end
        end
        router:SetAttribute("stancePanel", stancePanel)
    end
    focusRouting.stancePanel = stancePanel
    focusRouting.stanceBarFound = frames[5] ~= nil
    return true
end

-- Follows a change to the Stance Bar Override setting. The routers can only
-- be updated out of combat; in combat this waits for PLAYER_REGEN_ENABLED,
-- which sets the routers up again.
function focusRouting.UpdateStancePanel()
    if not focusRouting.enabled then
        return
    end
    local stancePanel = focusRouting.stanceBarFound and GetStanceBarPanel() or nil
    if stancePanel == focusRouting.stancePanel then
        return
    end
    if InCombatLockdown() then
        ns.pendingSecureRefresh = true
        return
    end
    for _, router in ipairs(focusRouting.routers) do
        router:SetAttribute("stancePanel", stancePanel)
    end
    focusRouting.stancePanel = stancePanel
end
end) -- RHUD
