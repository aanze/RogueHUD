-- Nightblade: loader for the embedded copy of Backhand (MIT, see Backhand/LICENSE).
--
-- Who runs the paddles:
--   * the standalone Backhand addon, when it is enabled for this character
--     (or already loaded): the embedded copy stays inert, and Nightblade only
--     takes read-only snapshots of Backhand's saved tables (import);
--   * otherwise the embedded copy, unless NightbladeDB.gp.embedBackhand is
--     false, or "auto" (the default since 1.2.0) with no gamepad connected.
--
-- When things run:
--   * file load (this file, then each embedded file): the standalone check
--     uses only the enable state, readable at load time. If the standalone
--     addon is enabled, ns.BackhandLoader is never created and every embedded
--     file returns on its first line: no closure, no frame, no global.
--     Otherwise each embedded file only hands its body (a closure) to the
--     loader; nothing of Backhand runs yet.
--   * ADDON_LOADED "Nightblade": our saved variables are loaded now, so the
--     setting can be read; the enable state is read again (the character
--     name is surely known by then) and an already loaded standalone addon
--     also wins. If allowed, the stored tables are seeded from the
--     import when empty, aliased to the globals BackhandDB / BackhandCharDB,
--     the bodies run in Backhand's own file order (creating the same frames
--     and globals as the standalone addon does when its files load), then
--     Backhand's own ADDON_LOADED branch is called once, as the client would
--     call it for the standalone addon. The embedded copy is given a private
--     addon name, so the client's own ADDON_LOADED events never match it and
--     it cannot initialise twice.
--
-- Saved variables: Nightblade stores the embedded copy's tables under its own
-- names (Nightblade_BackhandDB, Nightblade_BackhandCharDB), never BackhandDB /
-- BackhandCharDB: declaring those would let Nightblade's (possibly stale) file
-- overwrite the standalone addon's globals right after Backhand loads.
local ADDON, ns = ...

local BH = { mode = "pending", files = {}, log = {} }
ns.BH = BH

local STANDALONE = "Backhand"
local EMBED_NAME = "Nightblade_Backhand"     -- private: no real addon has this name
local EMBED_VERSION = "0.9.1-stance (PR #23 + #26)"

local function pget(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a = pcall(fn, ...)
    if ok then return a end
    return nil
end

local function isLoaded(name)
    if C_AddOns and type(C_AddOns.IsAddOnLoaded) == "function" then
        local v = pget(C_AddOns.IsAddOnLoaded, name)
        if v ~= nil then return v == true or v == 1 end
    end
    if type(IsAddOnLoaded) == "function" then
        local v = pget(IsAddOnLoaded, name)
        return v == true or v == 1
    end
    return false
end
BH.IsLoaded = isLoaded

local function playerName()
    local n = pget(UnitName, "player")
    if type(n) == "string" and n ~= "" then return n end
    return nil
end

-- true / false, and how it was read; nil when it cannot be told (decided
-- again at ADDON_LOADED). Without a character name, 1 means "enabled for some
-- characters", which says nothing about this one.
local function standaloneEnabled()
    local who = playerName()
    local function answer(v, how)
        if v == 1 and not who then return nil, how .. "=1 (no character name)" end
        return v > 0, how .. "=" .. v
    end
    if C_AddOns and type(C_AddOns.GetAddOnEnableState) == "function" then
        local v = pget(C_AddOns.GetAddOnEnableState, STANDALONE, who)
        if type(v) == "number" then return answer(v, "C_AddOns.GetAddOnEnableState") end
    end
    if type(GetAddOnEnableState) == "function" then
        -- Older signature: (character, addon).
        local v = pget(GetAddOnEnableState, who, STANDALONE)
        if type(v) == "number" then return answer(v, "GetAddOnEnableState") end
    end
    if isLoaded(STANDALONE) then return true, "IsAddOnLoaded" end
    return nil, "no enable-state API"
end

-- What decides: whether the standalone addon actually RUNS. Seen in game
-- (0.11.0): with Backhand unticked for the character in the AddOns list,
-- C_AddOns.GetAddOnEnableState("Backhand", <name>) still answered 2, the
-- embedded copy stayed inert and no paddle worked. Nightblade's toc lists
-- Backhand in OptionalDeps, so an enabled standalone addon is loaded before
-- our files run: its own frame BackhandSecureDriver exists by then. The
-- enable state is kept for the journal only.
local function standaloneRunning()
    if isLoaded(STANDALONE) then return true, "IsAddOnLoaded" end
    if rawget(_G, "BackhandSecureDriver") ~= nil then return true, "BackhandSecureDriver exists" end
    return false, "not loaded"
end
BH.StandaloneRunning = standaloneRunning

local function journal(what, data)
    data = data or {}
    data.what = what
    data.when = date and date("%Y-%m-%d %H:%M:%S") or nil
    BH.log[#BH.log + 1] = data
    local db = NightbladeDB
    if type(db) == "table" and type(db.diag) == "table" then
        db.diag.bh = db.diag.bh or {}
        local list = db.diag.bh
        if #list < 40 then list[#list + 1] = data end
    end
end
BH.Journal = journal

-- Deep copy of plain saved data (strings, numbers, booleans, tables); only reads the source.
local function copy(src, seen)
    if type(src) ~= "table" then return src end
    seen = seen or {}
    if seen[src] then return seen[src] end
    local out = {}
    seen[src] = out
    for k, v in pairs(src) do
        local tk, tv = type(k), type(v)
        if (tk == "string" or tk == "number" or tk == "boolean")
            and (tv == "string" or tv == "number" or tv == "boolean" or tv == "table") then
            out[k] = copy(v, seen)
        end
    end
    return out
end
BH.Copy = copy

local function count(t)
    if type(t) ~= "table" then return 0 end
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function empty(t) return type(t) ~= "table" or next(t) == nil end

---------------------------------------------------------------------------
-- File-load decision (enable state only: our saved variables are not loaded yet)
---------------------------------------------------------------------------
do
    local enabled, how = standaloneEnabled()
    BH.enableState, BH.enableHow = enabled, how
    local running, rhow = standaloneRunning()
    if running then
        BH.mode = "standalone"
        BH.why = "standalone running (" .. rhow .. "; enable state " .. tostring(how) .. ")"
    else
        ns.BackhandLoader = {
            Add = function(name, body) BH.files[#BH.files + 1] = { name = name, body = body } end,
        }
    end
end

---------------------------------------------------------------------------
-- Import: read-only snapshots of the standalone addon's tables
---------------------------------------------------------------------------
local function standaloneVersion()
    local v
    if C_AddOns and type(C_AddOns.GetAddOnMetadata) == "function" then v = pget(C_AddOns.GetAddOnMetadata, STANDALONE, "Version") end
    if v == nil and type(GetAddOnMetadata) == "function" then v = pget(GetAddOnMetadata, STANDALONE, "Version") end
    return type(v) == "string" and v or nil
end

function BH.Snapshot(reason)
    if BH.mode == "embedded" or not isLoaded(STANDALONE) then return false end
    if type(NightbladeDB) ~= "table" then return false end
    local at = time and time() or 0
    if type(BackhandDB) == "table" then
        NightbladeDB.backhandImport = { db = copy(BackhandDB), at = at, version = standaloneVersion() }
    end
    if type(BackhandCharDB) == "table" then
        if type(NightbladeCharDB) ~= "table" then NightbladeCharDB = {} end
        NightbladeCharDB.backhandImport = { char = copy(BackhandCharDB), at = at }
    end
    journal("snapshot", { reason = reason, dbKeys = count(BackhandDB), charKeys = count(BackhandCharDB),
        version = standaloneVersion() })
    return true
end

---------------------------------------------------------------------------
-- Start of the embedded copy
---------------------------------------------------------------------------
local function seed()
    local imp = type(NightbladeDB.backhandImport) == "table" and NightbladeDB.backhandImport or nil
    local cimp = type(NightbladeCharDB.backhandImport) == "table" and NightbladeCharDB.backhandImport or nil
    BH.seeded = {}
    if empty(Nightblade_BackhandDB) then
        if imp and not empty(imp.db) then
            Nightblade_BackhandDB = copy(imp.db)
            BH.seeded.db = imp.at or true
        else
            Nightblade_BackhandDB = {}
            BH.seeded.db = false
        end
    end
    if empty(Nightblade_BackhandCharDB) then
        if cimp and not empty(cimp.char) then
            Nightblade_BackhandCharDB = copy(cimp.char)
            BH.seeded.char = cimp.at or true
        else
            Nightblade_BackhandCharDB = {}
            BH.seeded.char = false
        end
    end
    if BH.seeded.db ~= nil or BH.seeded.char ~= nil then
        journal("seed", { db = BH.seeded.db, char = BH.seeded.char,
            dbKeys = count(Nightblade_BackhandDB), charKeys = count(Nightblade_BackhandCharDB) })
    end
    -- Same tables under Backhand's names: Backhand keeps them (Database.lua
    -- only replaces a missing table), so its changes land in ours.
    BackhandDB = Nightblade_BackhandDB
    BackhandCharDB = Nightblade_BackhandCharDB
end

-- A gamepad connected to the client? true / false and how it was read; nil
-- when the client has no way to tell (then: start, as before 1.2.0).
local function gamepadSeen()
    if not C_GamePad then return nil, "no C_GamePad" end
    local told = false
    if type(C_GamePad.GetActiveDeviceID) == "function" then
        told = true
        if pget(C_GamePad.GetActiveDeviceID) ~= nil then return true, "active device" end
    end
    if type(C_GamePad.GetAllDeviceIDs) == "function" then
        told = true
        local ids = pget(C_GamePad.GetAllDeviceIDs)
        if type(ids) == "table" and #ids > 0 then return true, #ids .. " device(s)" end
    end
    if not told then return nil, "no device list" end
    return false, "no device"
end
BH.GamepadSeen = gamepadSeen

local function fail(where, err)
    BH.mode = "error"
    BH.error = where .. ": " .. tostring(err)
    journal("error", { where = where, err = tostring(err) })
    if ns.ReportError then ns.ReportError(BH.error) end
end

local function start()
    if type(NightbladeCharDB) ~= "table" then NightbladeCharDB = {} end
    if BH.mode == "standalone" then
        journal("decision", { mode = "standalone", why = BH.why })
        return
    end
    local files = BH.files
    BH.files = {}
    ns.BackhandLoader = nil
    local gp = type(NightbladeDB) == "table" and NightbladeDB.gp
    if type(gp) == "table" and gp.embedBackhand == false then
        BH.mode, BH.why = "off", "setting gp.embedBackhand = false"
        journal("decision", { mode = "off", why = BH.why, enable = BH.enableHow })
        return
    end
    -- Again now that everything is known (character name, addons loaded before us).
    local enabled, how = standaloneEnabled()
    local running, rhow = standaloneRunning()
    if running then
        BH.mode, BH.why = "standalone", "standalone running (" .. rhow .. "; enable state " .. tostring(how) .. ")"
        journal("decision", { mode = "standalone", why = BH.why })
        return
    end
    BH.enableHow = how
    -- "auto" (also: nothing saved yet, a first run): only with a gamepad.
    local setting = type(gp) == "table" and gp.embedBackhand
    if setting == nil or setting == "auto" then
        local seen, show = gamepadSeen()
        BH.gamepad = tostring(seen) .. " (" .. tostring(show) .. ")"
        if seen == false then
            BH.mode, BH.why, BH.auto = "off", "auto: no gamepad connected", true
            journal("decision", { mode = "off", why = BH.why, enable = BH.enableHow, gamepad = BH.gamepad })
            return
        end
    end
    BH.why = "standalone not loaded (enable state " .. tostring(BH.enableHow) .. ")"
    journal("decision", { mode = "embedded", why = BH.why, files = #files, gamepad = BH.gamepad })
    seed()
    local bns = {
        NB_MEDIA_PATH = "Interface\\AddOns\\" .. ADDON .. "\\Backhand\\Media\\",
        NB_VERSION = EMBED_VERSION .. ", embedded in Nightblade " .. tostring(ns.VERSION),
    }
    ns.BackhandNS = bns
    local trace = debugstack and function(e) return tostring(e) .. "\n" .. tostring(debugstack(2, 8, 0)) end
        or function(e) return tostring(e) end
    for _, f in ipairs(files) do
        local ok, err = xpcall(function() f.body(EMBED_NAME, bns) end, trace)
        if not ok then fail(f.name, err) return end
    end
    local frame = bns.addon
    local onEvent = frame and frame.GetScript and frame:GetScript("OnEvent")
    if type(onEvent) ~= "function" then fail("init", "Backhand's event frame is missing") return end
    local ok, err = xpcall(function() onEvent(frame, "ADDON_LOADED", EMBED_NAME) end, trace)
    if not ok then fail("ADDON_LOADED", err) return end
    BH.mode = "embedded"
    BH.started = true
end

ns.On("ADDON_LOADED", function(_, name)
    if name ~= ADDON then return end
    start()
end)

-- Left off for want of a gamepad, and one shows up: say once how to get the paddles.
ns.On("GAME_PAD_CONNECTED", function()
    if not (BH.auto and BH.mode == "off") or BH.told then return end
    BH.told = true
    if ns.Print then ns.Print(ns.L["gamepad connected: type /reload to turn the paddles on."]) end
end)

ns.On("PLAYER_LOGIN", function() BH.Snapshot("login") end)
ns.On("PLAYER_LOGOUT", function()
    if BH.mode == "embedded" then
        -- Backhand never replaces its tables, but keep ours in step if it ever does.
        if type(BackhandDB) == "table" then Nightblade_BackhandDB = BackhandDB end
        if type(BackhandCharDB) == "table" then Nightblade_BackhandCharDB = BackhandCharDB end
    else
        BH.Snapshot("logout")
    end
end)

---------------------------------------------------------------------------
-- Status line for the settings (player-facing: looked up through ns.L)
---------------------------------------------------------------------------
local function day(at)
    if type(at) ~= "number" or not date then return "?" end
    return date(ns.L["%Y-%m-%d at %H:%M"], at)
end

function BH.Running() return BH.mode == "embedded" end

function BH.StatusText()
    local L = ns.L
    local imp = type(NightbladeDB) == "table" and type(NightbladeDB.backhandImport) == "table" and NightbladeDB.backhandImport or nil
    local cimp = type(NightbladeCharDB) == "table" and type(NightbladeCharDB.backhandImport) == "table" and NightbladeCharDB.backhandImport or nil
    local mode = BH.mode
    if mode == "standalone" then
        if not isLoaded(STANDALONE) then
            return L["Backhand (standalone addon) is enabled but not loaded: no paddle is active. Disable it to use the embedded copy."]
        end
        if imp then
            return L("Backhand (standalone addon) is active: the embedded copy is on standby. Settings imported on %s.", day(imp.at))
        end
        return L["Backhand (standalone addon) is active: the embedded copy is on standby. Import at the next login or logout."]
    elseif mode == "embedded" then
        local s
        if imp then
            s = L("Embedded Backhand active (settings imported on %s).", day(imp.at))
            if not cimp then
                s = s .. " " .. L["No import for this character: its paddles start from scratch (enable Backhand once on this character to import them)."]
            end
        elseif BH.seeded and BH.seeded.db == false then
            s = L["Embedded Backhand active, default settings: no import found. To import: re-enable Backhand (standalone addon), log in, log out, then disable it."]
        else
            s = L["Embedded Backhand active (settings kept by Nightblade)."]
        end
        return s
    elseif mode == "off" and BH.auto then
        return L["Embedded Backhand not started: no gamepad connected. Tick the box to start it anyway."]
    elseif mode == "off" then
        return L["Embedded Backhand disabled."] .. (isLoaded(STANDALONE) and "" or " " .. L["No paddle is active (standalone Backhand disabled too)."])
    elseif mode == "error" then
        return L["Embedded Backhand: start-up error, paddles inactive (details: /nb diag, NightbladeDB.diag.bh)."]
    end
    return L["Embedded Backhand: waiting to load."]
end
