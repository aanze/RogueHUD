-- Backhand (MIT) by SillyNameRandomNumber - https://github.com/snrn-Pontus/Backhand
-- Source: Backhand 0.9.1 with upstream pull requests #23 and #26 ("0.9.1-stance").
-- MIT licence, notice in Backhand/LICENSE; this file is not relicensed.
-- Embedded in RogueHUD: changes limited to the lines marked RHUD.
local RHUD_L = select(2, ...).BackhandLoader if not RHUD_L then return end RHUD_L.Add("Database.lua", function(...) -- RHUD
-- Default panel positions and the SavedVariables (account-wide and per
-- character), including migrations from older versions.
local _, ns = ...

local PANEL_COUNT = ns.PANEL_COUNT
local PADDLE_COUNT = ns.PADDLE_COUNT
local LAYOUT = ns.LAYOUT

-- Native crossbar geometry (Blizzard_GamepadActionBars/ActionBarTemplates.xml
-- and MainActionBarFrame.xml). GamepadMainActionBarFrame is 656 x 202 and sits
-- 25 units above the bottom of the screen; its four bars form a cross around
-- its centre: BASE on top (0, 58), LT left (-195, 0), RT right (195, 0) and
-- LT + RT at the bottom (0, -58). Each bar has a d-pad group on the left and a
-- face-button group on the right, whose inner slots are only 18 units apart,
-- so a 2 x 2 paddle grid cannot sit inside that gap. Instead every paddle
-- group is centred on its own bar and nested in the notch above the two inner
-- slots (the top d-pad and top face-button slots leave 80+ units of free width
-- there). LT + RT uses the free box in the middle of the cross, between the
-- BASE and LT + RT bars. All offsets are grid centres relative to the
-- crossbar's centre and are chosen so the expanded (focused) grid still
-- clears the expanded native slots.
local NATIVE_CROSSBAR_FRAME = "GamepadMainActionBarFrame"
local NATIVE_CROSSBAR_CENTER_Y = 25 + (202 / 2)
local DEFAULT_GRID_CENTERS = {
    [1] = { x = 0, y = 58 + 68 },   -- BASE: above the top bar
    [2] = { x = -195, y = 68 },     -- LT: above the left bar
    [3] = { x = 195, y = 68 },      -- RT: above the right bar
    [4] = { x = 0, y = 2 },         -- LT + RT: centre of the cross
}

local function DefaultPanelPosition(panelIndex)
    local center = DEFAULT_GRID_CENTERS[panelIndex] or DEFAULT_GRID_CENTERS[1]
    return {
        point = "CENTER",
        relativeTo = NATIVE_CROSSBAR_FRAME,
        relativePoint = "CENTER",
        x = center.x,
        -- The grid is drawn LAYOUT.GRID_CENTER_Y above the panel's centre.
        y = center.y - LAYOUT.GRID_CENTER_Y,
    }
end

-- Positions used by 0.6 / 0.7: panels flanking the crossbar on both sides.
local function LegacyDefaultPanelPosition(panelIndex)
    local outer = 328 + 16 + (LAYOUT.PANEL_WIDTH / 2)
    local inner = outer + LAYOUT.PANEL_WIDTH + 20
    local offsets = { -inner, -outer, outer, inner }
    return { point = "BOTTOM", relativePoint = "BOTTOM", x = offsets[panelIndex] or 0, y = 40 }
end

local function IsLegacyDefaultPosition(pos, panelIndex)
    local legacy = LegacyDefaultPanelPosition(panelIndex)
    return type(pos) == "table"
        and pos.relativeTo == nil
        and (pos.point or "BOTTOM") == legacy.point
        and (pos.relativePoint or "BOTTOM") == legacy.relativePoint
        and math.abs((tonumber(pos.x) or 0) - legacy.x) < 0.5
        and math.abs((tonumber(pos.y) or 0) - legacy.y) < 0.5
end

-- Resolves a stored position to something SetPoint accepts. Positions are
-- normally relative to the native crossbar so they follow it if it is moved
-- or scaled; when that frame does not exist the same spot is computed
-- relative to the bottom of the screen instead.
local function ResolvePanelAnchor(pos)
    local relativeTo = pos.relativeTo and _G[pos.relativeTo] or nil
    if relativeTo and type(relativeTo.GetObjectType) == "function" then
        return pos.point or "CENTER", relativeTo, pos.relativePoint or "CENTER", pos.x or 0, pos.y or 0
    end
    if pos.relativeTo == NATIVE_CROSSBAR_FRAME then
        return pos.point or "CENTER", UIParent, "BOTTOM", pos.x or 0, (pos.y or 0) + NATIVE_CROSSBAR_CENTER_Y
    end
    return pos.point or "BOTTOM", UIParent, pos.relativePoint or "BOTTOM", pos.x or 0, pos.y or 40
end

local function EnsureDatabase()
    BackhandDB = BackhandDB or {}
    local previousVersion = tonumber(BackhandDB.version) or 0
    -- Every build since 0.7.1 writes a version. A profile that has data but no
    -- version is therefore older, so it still needs the 0.7.1 migration.
    if BackhandDB.version == nil and next(BackhandDB) ~= nil then
        previousVersion = 7
    end
    BackhandDB.version = 8
    BackhandDB.unlocked = BackhandDB.unlocked == true

    if BackhandDB.hudScale == nil then
        BackhandDB.hudScale = 1.0
    end
    if BackhandDB.inactiveOpacity == nil then
        BackhandDB.inactiveOpacity = 1.0
    end
    if BackhandDB.highlightActivePanel == nil then
        BackhandDB.highlightActivePanel = true
    end
    if BackhandDB.highlightStrength == nil then
        BackhandDB.highlightStrength = 1.0
    end
    if BackhandDB.showPaddleBadges == nil then
        BackhandDB.showPaddleBadges = true
    end
    if BackhandDB.showPageArrows == nil then
        BackhandDB.showPageArrows = true
    end
    if BackhandDB.perStancePaddles == nil then
        BackhandDB.perStancePaddles = false
    end
    if BackhandDB.showPanelLabels == nil then
        BackhandDB.showPanelLabels = false
    end
    if BackhandDB.gamepadOnly == nil then
        BackhandDB.gamepadOnly = true
    end
    if type(BackhandDB.controllerProfile) ~= "string" then
        BackhandDB.controllerProfile = "auto"
    end

    BackhandDB.paddleKeys = BackhandDB.paddleKeys or {}
    for paddleIndex = 1, PADDLE_COUNT do
        local key = BackhandDB.paddleKeys["P" .. paddleIndex]
        if type(key) ~= "string" or key == "" then
            BackhandDB.paddleKeys["P" .. paddleIndex] = "PADPADDLE" .. paddleIndex
        end
    end

    -- What each paddle does. Everyone starts on (and keeps) Backhand actions;
    -- action-bar navigation is only ever chosen by the user.
    BackhandDB.paddleBehaviors = type(BackhandDB.paddleBehaviors) == "table" and BackhandDB.paddleBehaviors or {}
    for paddleIndex = 1, PADDLE_COUNT do
        if type(BackhandDB.paddleBehaviors["P" .. paddleIndex]) ~= "string" then
            BackhandDB.paddleBehaviors["P" .. paddleIndex] = "action"
        end
    end

    -- 0.7 adopts the native crossbar look, where unfocused bars are collapsed
    -- rather than dimmed. Existing profiles are moved to that default once.
    if previousVersion > 0 and previousVersion < 7 then
        BackhandDB.inactiveOpacity = 1.0
    end

    -- 0.7.1 nests the panels in the native crossbar, which already shows the
    -- LT / RT / LT + RT prompts under its own bars, so the addon's copies of
    -- those prompts become opt-in. Panels that still sit at the 0.6 / 0.7
    -- default spots move to the new layout; panels the user moved are kept.
    if previousVersion > 0 and previousVersion < 8 then
        BackhandDB.showPanelLabels = false
        BackhandDB.migrateLegacyPanelPositions = true
    end

    BackhandDB.hudScale = math.max(0.65, math.min(1.50, tonumber(BackhandDB.hudScale) or 1.0))
    BackhandDB.inactiveOpacity = math.max(0.10, math.min(1.0, tonumber(BackhandDB.inactiveOpacity) or 1.0))
    BackhandDB.highlightStrength = math.max(0.0, math.min(1.0, tonumber(BackhandDB.highlightStrength) or 1.0))
    BackhandDB.panelPositions = BackhandDB.panelPositions or {}

    -- Up to 0.7.6 the actions and reserved native slots lived here, account-wide.
    -- They are now per character (see EnsureCharacterDatabase), but the account
    -- copies are kept so every character can migrate them on its first login.
    BackhandDB.nativeSlots = BackhandDB.nativeSlots or {}
    BackhandDB.fallbackActions = BackhandDB.fallbackActions or {}
    for panelIndex = 1, PANEL_COUNT do
        BackhandDB.fallbackActions[panelIndex] = BackhandDB.fallbackActions[panelIndex] or {}
    end

    -- Migrate the original four-slot layout into the BASE panel if present.
    if BackhandDB.buttons and not BackhandDB.migratedLegacyButtons then
        for paddleIndex = 1, PADDLE_COUNT do
            local old = BackhandDB.buttons[paddleIndex]
            if old and old.action and not BackhandDB.fallbackActions[1][paddleIndex] then
                BackhandDB.fallbackActions[1][paddleIndex] = old.action
            end
        end
        BackhandDB.migratedLegacyButtons = true
    end

    -- v0.5 stored one position for the complete strip. Preserve that placement
    -- while splitting the four panels into independently movable frames.
    if not BackhandDB.migratedPanelPositions then
        local oldPosition = BackhandDB.position
        if type(oldPosition) == "table" then
            local legacyWidth = 114
            local legacyGap = 14
            local totalWidth = (legacyWidth * PANEL_COUNT) + (legacyGap * (PANEL_COUNT - 1))
            local firstCenter = -(totalWidth / 2) + (legacyWidth / 2)
            for panelIndex = 1, PANEL_COUNT do
                if not BackhandDB.panelPositions[panelIndex] then
                    BackhandDB.panelPositions[panelIndex] = {
                        point = "BOTTOM",
                        relativePoint = "BOTTOM",
                        x = (tonumber(oldPosition.x) or 0) + firstCenter + ((panelIndex - 1) * (legacyWidth + legacyGap)),
                        y = tonumber(oldPosition.y) or 115,
                    }
                end
            end
        end
        BackhandDB.migratedPanelPositions = true
    end

    for panelIndex = 1, PANEL_COUNT do
        local pos = BackhandDB.panelPositions[panelIndex]
        if type(pos) ~= "table" or (BackhandDB.migrateLegacyPanelPositions and IsLegacyDefaultPosition(pos, panelIndex)) then
            pos = DefaultPanelPosition(panelIndex)
            BackhandDB.panelPositions[panelIndex] = pos
        end
        local default = DefaultPanelPosition(panelIndex)
        pos.point = pos.point or default.point
        pos.relativePoint = pos.relativePoint or default.relativePoint
        pos.x = tonumber(pos.x) or default.x
        pos.y = tonumber(pos.y) or default.y
        if type(pos.relativeTo) ~= "string" then
            pos.relativeTo = nil
        end
    end
    BackhandDB.migrateLegacyPanelPositions = nil
end

local function CopyTable(source)
    if type(source) ~= "table" then
        return source
    end
    local copy = {}
    for key, value in pairs(source) do
        copy[key] = CopyTable(value)
    end
    return copy
end

-- Actions and reserved native slots are per character: a spell that one class
-- knows is nothing another class can cast, and action slot contents differ per
-- character anyway. Before 0.7.7 both lived account-wide in BackhandDB, so a
-- character that has no per-character table yet takes a copy of those values
-- once. That keeps whatever it saw before the update. Wrong-class spells that
-- came along can be cleared with /backhand clear.
local function EnsureCharacterDatabase()
    BackhandCharDB = BackhandCharDB or {}
    local db = BackhandCharDB

    if db.version == nil then
        if type(BackhandDB.fallbackActions) == "table" and type(db.fallbackActions) ~= "table" then
            db.fallbackActions = CopyTable(BackhandDB.fallbackActions)
        end
        if type(BackhandDB.nativeSlots) == "table" and type(db.nativeSlots) ~= "table" then
            db.nativeSlots = CopyTable(BackhandDB.nativeSlots)
        end
        local copiedActions = false
        for _, panelActions in pairs(db.fallbackActions or {}) do
            if type(panelActions) == "table" and next(panelActions) ~= nil then
                copiedActions = true
            end
        end
        if copiedActions or next(db.nativeSlots or {}) ~= nil then
            db.migratedFromAccount = true
        end
    end
    db.version = 1

    db.nativeSlots = db.nativeSlots or {}
    -- Per-stance paddle slots, four per bonus bar: { [bar] = { slot, ... } }.
    db.stanceSlots = type(db.stanceSlots) == "table" and db.stanceSlots or {}
    db.fallbackActions = db.fallbackActions or {}
    for panelIndex = 1, PANEL_COUNT do
        db.fallbackActions[panelIndex] = db.fallbackActions[panelIndex] or {}
    end
end

ns.NATIVE_CROSSBAR_FRAME = NATIVE_CROSSBAR_FRAME
ns.DefaultPanelPosition = DefaultPanelPosition
ns.ResolvePanelAnchor = ResolvePanelAnchor
ns.EnsureDatabase = EnsureDatabase
ns.EnsureCharacterDatabase = EnsureCharacterDatabase
end) -- RHUD
