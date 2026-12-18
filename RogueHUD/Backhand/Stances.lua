-- Backhand (MIT) by SillyNameRandomNumber - https://github.com/snrn-Pontus/Backhand
-- Source: Backhand 0.9.1 with upstream pull requests #23 and #26 ("0.9.1-stance").
-- MIT licence, notice in Backhand/LICENSE; this file is not relicensed.
-- Embedded in RogueHUD: changes limited to the lines marked RHUD.
local RHUD_L = select(2, ...).BackhandLoader if not RHUD_L then return end RHUD_L.Add("Stances.lua", function(...) -- RHUD
-- Per-stance paddles: the layer whose bar the native stance bar replaces
-- (Stance Bar Override) gets its own four slots for each form or stance,
-- like the native crossbar gives each one its own stance bar. Forms without
-- a stance bar (Travel Form, Aquatic Form, caster form) keep the layer's
-- normal slots, and the other three layers never change.
local _, ns = ...

local PANEL_COUNT = ns.PANEL_COUNT
local PADDLE_COUNT = ns.PADDLE_COUNT
local buttons = ns.buttons
local focusRouting = ns.focusRouting
local SafeCall = ns.SafeCall
local GetNativeSlot = ns.GetNativeSlot
local DiscoverNativeStorageSlots = ns.DiscoverNativeStorageSlots
local UpdateButtonVisual = ns.UpdateButtonVisual

-- Bonus bars 1-4 are expected to be a class's forms or stances. Measured on
-- Forever 1.60 (GetBonusBarOffset): Cat Form 1 (also while prowling), Bear
-- Form 3, and 0 in caster, Travel and Aquatic Form. Other classes are
-- assumed to reuse the same numbers (warrior stances 1-3, Stealth 1, as in
-- other WoW clients), so four sets should cover any character; raise this if
-- a class turns out to use more. Bonus bar 5 is presumably the possess bar,
-- which has its own override setting, so it is left alone.
local MAX_BONUS_BAR = 4

local stances = { enabled = false, panel = nil, bar = 0, status = "not initialized" }
local driver = CreateFrame("Frame", "BackhandStanceDriver", UIParent, "SecureHandlerStateTemplate")

-- Runs in restricted code whenever the bonus bar changes, in combat too.
-- Points the stance layer's buttons, and the routers' copies of them, at
-- the slots of the new bar ("slot0_N" are the layer's normal slots). Slots
-- of a paddle that pages the crossbar are not action buttons and are skipped.
local SECURE_STANCE_SWAP = [[
    local panel = tonumber(self:GetAttribute("panel"))
    if not panel then
        return
    end
    local bar = tonumber(newstate) or 0
    for i = 1, 4 do
        local slot = self:GetAttribute("slot" .. bar .. "_" .. i) or self:GetAttribute("slot0_" .. i)
        local button = self:GetFrameRef("button" .. i)
        if slot and button and button:GetAttribute("type") == "action" then
            button:SetAttribute("action", slot)
            local router = self:GetFrameRef("router" .. i)
            if router then
                router:SetAttribute("*action-panel" .. panel, slot)
            end
        end
    end
]]
driver:SetAttribute("_onstate-stance", SECURE_STANCE_SWAP)

local function BuildStateCondition()
    local parts = {}
    for bar = 1, MAX_BONUS_BAR do
        parts[#parts + 1] = string.format("[bonusbar:%d] %d", bar, bar)
    end
    parts[#parts + 1] = "0"
    return table.concat(parts, "; ")
end

-- The first slot after the native crossbar's own storage: the standard
-- pages, then one stance bar block per bonus bar. Measured on Forever 1.60:
-- pages 181-264, Cat's block 265-272 and Bear's 281-288, so each bar N
-- appears to start at 265 + 8 x (N - 1). Room is left for bars 1-5 (5 in
-- case the possess bar has a block too), so this is 181 + 84 + 5 x 8 = 305.
-- Bars a character has not learned yet are still empty, so they must be
-- skipped explicitly rather than found by HasAction.
local function GetFirstFreeStorageSlot()
    local first = SafeCall(C_GamepadUI and C_GamepadUI.GetFirstGamepadActionStorageSlotIndex)
    if type(first) ~= "number" then
        return nil
    end
    local constants = Constants and Constants.GamepadActionBarConstants or {}
    local pageSlots = (constants.NUM_PAGEABLE_SLOTS_PER_GAMEPAD_ACTION_BAR_PAGE_UNIT_STANDARD_PAGE or 32)
        - (constants.NUM_RESERVED_SLOTS_PER_GAMEPAD_ACTION_BAR_PAGE_UNIT or 4)
    local pageCount = constants.NUM_STANDARD_PAGES_PER_GAMEPAD_ACTION_BAR_PAGE_UNIT or 3
    local barSlots = constants.NUM_SLOTS_PER_GAMEPAD_ACTION_BAR or 8
    return first + pageSlots * pageCount + barSlots * (MAX_BONUS_BAR + 1)
end

local function IsValidStorageSlot(slot)
    return type(slot) == "number"
        and C_GamepadUI and type(C_GamepadUI.IsValidGamepadActionStorageSlotIndex) == "function"
        and SafeCall(C_GamepadUI.IsValidGamepadActionStorageSlotIndex, slot) == true
end

-- Keeps every saved set that is still usable and reserves four empty slots
-- for each bar that has none. Sets are saved per bar number, so raising
-- MAX_BONUS_BAR later only adds sets and never moves existing actions.
local function ReserveSlots()
    local saved = BackhandCharDB.stanceSlots
    local taken = {}
    for _, slot in ipairs(ns.nativeStorageSlots) do
        taken[slot] = true
    end

    for bar = 1, MAX_BONUS_BAR do
        local set = saved[bar]
        local usable = type(set) == "table" and #set == PADDLE_COUNT
        if usable then
            local seen = {}
            for _, slot in ipairs(set) do
                if not IsValidStorageSlot(slot) or taken[slot] or seen[slot] then
                    usable = false
                    break
                end
                seen[slot] = true
            end
        end
        if usable then
            for _, slot in ipairs(set) do
                taken[slot] = true
            end
        else
            saved[bar] = nil
        end
    end

    local firstFree = GetFirstFreeStorageSlot()
    local pool = DiscoverNativeStorageSlots()
    if not firstFree or not pool then
        return false, "gamepad action storage unavailable"
    end

    -- From the top of the pool down, like the normal paddle slots.
    local candidates = {}
    for i = #pool, 1, -1 do
        local slot = pool[i]
        if slot >= firstFree and not taken[slot] and not C_ActionBar.HasAction(slot) then
            candidates[#candidates + 1] = slot
        end
    end

    for bar = 1, MAX_BONUS_BAR do
        if not saved[bar] then
            if #candidates < PADDLE_COUNT then
                return false, string.format("not enough unused action slots for bonus bar %d", bar)
            end
            local set = {}
            for i = PADDLE_COUNT, 1, -1 do
                set[i] = table.remove(candidates, 1)
            end
            saved[bar] = set
        end
    end
    return true
end

-- The slot a stance-layer button should show and use on the given bar.
local function GetSlotForBar(paddleIndex, bar)
    local set = BackhandCharDB.stanceSlots[bar]
    return set and set[paddleIndex] or GetNativeSlot(stances.panel, paddleIndex)
end

-- Insecure side of a bar change: what the slots show, drag and drop, range
-- checks and tooltips all read button.actionSlot. Safe in combat.
local function SetCurrentBar(bar)
    stances.bar = tonumber(bar) or 0
    if not stances.enabled then
        return
    end
    for paddleIndex = 1, PADDLE_COUNT do
        local button = buttons[stances.panel] and buttons[stances.panel][paddleIndex]
        if button then
            button.actionSlot = GetSlotForBar(paddleIndex, stances.bar)
            UpdateButtonVisual(button)
        end
    end
end

driver:HookScript("OnAttributeChanged", function(_, name, value)
    if name == "state-stance" then
        SetCurrentBar(value)
    end
end)

local function Disable(status)
    if stances.driverRegistered then
        pcall(UnregisterStateDriver, driver, "stance")
        stances.driverRegistered = false
    end
    driver:SetAttribute("panel", nil)
    stances.enabled = false
    stances.panel = nil
    stances.status = status
end

-- Sets everything up again from the current setting, Stance Bar Override
-- and reserved slots. Secure attributes cannot change in combat, so there
-- it waits for PLAYER_REGEN_ENABLED.
function stances.Apply()
    if InCombatLockdown() then
        stances.pendingApply = true
        return
    end
    stances.pendingApply = false

    -- Every layer back on its normal slots first, in case the stance layer moved.
    if ns.nativeStorageEnabled then
        for panelIndex = 1, PANEL_COUNT do
            for paddleIndex = 1, PADDLE_COUNT do
                local button = buttons[panelIndex] and buttons[panelIndex][paddleIndex]
                if button then
                    button.actionSlot = GetNativeSlot(panelIndex, paddleIndex)
                end
            end
        end
    end

    local panel = focusRouting.GetStanceBarPanel()
    if not BackhandDB.perStancePaddles then
        Disable("off")
    elseif not ns.nativeStorageEnabled then
        Disable("unavailable: needs native action slots (this character uses SavedVariables fallback storage)")
    elseif not panel then
        Disable("inactive: Stance Bar Override is None, so no layer changes with stance")
    else
        local ok, failure = ReserveSlots()
        if not ok then
            Disable("unavailable: " .. failure)
        else
            stances.panel = panel
            driver:SetAttribute("panel", panel)
            for paddleIndex = 1, PADDLE_COUNT do
                driver:SetAttribute("slot0_" .. paddleIndex, GetNativeSlot(panel, paddleIndex))
                for bar = 1, MAX_BONUS_BAR do
                    driver:SetAttribute("slot" .. bar .. "_" .. paddleIndex, BackhandCharDB.stanceSlots[bar][paddleIndex])
                end
                driver:SetFrameRef("button" .. paddleIndex, buttons[panel][paddleIndex])
                if focusRouting.routers[paddleIndex] then
                    driver:SetFrameRef("router" .. paddleIndex, focusRouting.routers[paddleIndex])
                end
            end
            if not stances.driverRegistered then
                stances.driverRegistered = pcall(RegisterStateDriver, driver, "stance", BuildStateCondition())
            end
            if stances.driverRegistered then
                stances.enabled = true
                stances.status = "on"
            else
                Disable("unavailable: failed to register the stance state driver")
            end
        end
    end

    -- Out of combat the buttons' secure attributes are simply rebuilt from
    -- actionSlot, so the current bar's slots apply right away.
    SetCurrentBar(driver:GetAttribute("state-stance") or SafeCall(GetBonusBarOffset) or 0)
    ns.RefreshButtons()
end

-- Every stance slot reserved for this character, for the overlap checks.
function stances.GetReservedSlots()
    local slots = {}
    if type(BackhandCharDB.stanceSlots) == "table" then
        for bar = 1, MAX_BONUS_BAR do
            for _, slot in ipairs(BackhandCharDB.stanceSlots[bar] or {}) do
                slots[#slots + 1] = slot
            end
        end
    end
    return slots
end

function stances.GetDiagnostic(separator)
    if not stances.enabled then
        return stances.status
    end
    local sets = {}
    for bar = 1, MAX_BONUS_BAR do
        sets[#sets + 1] = string.format("bar %d=%s", bar, table.concat(BackhandCharDB.stanceSlots[bar], ","))
    end
    return string.format("on (%s layer)%scurrent bonus bar %d%s%s",
        ns.PANELS[stances.panel].label, separator, stances.bar, separator, table.concat(sets, "  "))
end

ns.stances = stances
end) -- RHUD
