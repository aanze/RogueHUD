-- Nightblade core: namespace, secret-value helpers, saved settings, events, chat output.
local ADDON, ns = ...
ns.VERSION = "1.9.4"

-- Key bindings (Bindings.xml): names shown in the game's key binding list.
-- Written once the saved language is known (ADDON_LOADED, see below): the
-- game reads these globals only when its key binding list opens.
BINDING_HEADER_NIGHTBLADE = "Nightblade"
local BINDING_NAMES = {
    ["BINDING_NAME_CLICK NightbladePoisonNext:LeftButton"] = "Apply the missing poison",
    ["BINDING_NAME_CLICK NightbladePoisonMH:LeftButton"] = "Poison: main hand (I)",
    ["BINDING_NAME_CLICK NightbladePoisonOH:LeftButton"] = "Poison: off hand (II)",
    ["BINDING_NAME_CLICK NightbladeLockpick:LeftButton"] = "Quick lockpick",
}
function ns.SetBindingNames()
    local L = ns.L
    for global, text in pairs(BINDING_NAMES) do _G[global] = L[text] end
end
ns.modules = {}

---------------------------------------------------------------------------
-- Secret values
-- In combat the client hands addons opaque values: they may be stored and
-- given to widgets, but any comparison, arithmetic, concatenation or truth
-- test on them raises. Every game value goes through IsSecret first.
---------------------------------------------------------------------------
local issecret = issecretvalue

function ns.IsSecret(v)
    if not issecret then return false end
    local ok, hidden = pcall(issecret, v)
    if not ok then return true end      -- the check itself failed: assume hidden
    return hidden == true
end
local IsSecret = ns.IsSecret

-- Readable number, or nil.
function ns.Num(v)
    if IsSecret(v) then return nil end
    if type(v) == "number" then return v end
    return nil
end

-- Readable string, or nil.
function ns.Str(v)
    if IsSecret(v) then return nil end
    if type(v) == "string" then return v end
    return nil
end

-- true / false for a readable flag (nil counts as false); nil when hidden.
function ns.Bool(v)
    if IsSecret(v) then return nil end
    if v then return true end
    return false
end

-- "Something is there": a secret counts as present, without testing it.
function ns.Present(v)
    if IsSecret(v) then return true end
    return v ~= nil
end

local function index(t, k) return t[k] end
-- t[k] for a table that may itself be hidden; returns the raw value (maybe secret).
function ns.RawField(t, k)
    if IsSecret(t) or type(t) ~= "table" then return nil end
    local ok, v = pcall(index, t, k)
    if ok then return v end
    return nil
end
-- Same, but only a readable value.
function ns.Field(t, k)
    local v = ns.RawField(t, k)
    if IsSecret(v) then return nil end
    return v
end

-- pcall that returns the function's results, or nothing on error / missing function.
local function passthrough(ok, ...)
    if ok then return ... end
end
function ns.Call(fn, ...)
    if type(fn) ~= "function" then return end
    return passthrough(pcall(fn, ...))
end
local Call = ns.Call

---------------------------------------------------------------------------
-- Errors: reported through the game's handler, never allowed to stop the
-- other handlers of the same event.
---------------------------------------------------------------------------
-- Each distinct error is also kept in the saved settings (30 at most), so
-- it can be read from the SavedVariables file after a /reload.
local function journal(err)
    local db = NightbladeDB
    if type(db) ~= "table" then return end
    if type(db.errors) ~= "table" then db.errors = {} end
    local text = tostring(err)
    for _, e in ipairs(db.errors) do
        if e.text == text then e.count = (e.count or 1) + 1 return end
    end
    if #db.errors >= 30 then return end
    db.errors[#db.errors + 1] = {
        text = text, count = 1,
        combat = InCombatLockdown and InCombatLockdown() and true or false,
        when = date and date("%Y-%m-%d %H:%M:%S") or nil,
        stack = debugstack and debugstack(3, 8, 0) or nil,
    }
end

-- Each distinct error reaches the game's error window once per session
-- (1.1.1: an error on every hit opened dozens of windows in combat); the
-- journal still counts every occurrence.
ns.errorsShown = {}
function ns.ReportError(err)
    pcall(journal, err)
    local text = tostring(err)
    if ns.errorsShown[text] then return end
    ns.errorsShown[text] = true
    local handler = geterrorhandler and geterrorhandler()
    if handler then handler(err) else print("Nightblade: " .. text) end
end

---------------------------------------------------------------------------
-- Chat
---------------------------------------------------------------------------
-- The prefix goes through L too: French puts a space before the colon.
function ns.Print(msg)
    local prefix = ns.L["|cffe3bd5bNightblade|r: "]
    local frame = DEFAULT_CHAT_FRAME
    if frame and frame.AddMessage then frame:AddMessage(prefix .. msg) else print(prefix .. msg) end
end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------
ns.DEFAULTS = {
    lang = "en",             -- texts: "en" or "fr" (Locale.lua); a first run takes the game's language (ns.FirstLanguage); a change needs a /reload
    skin = "satin",          -- bar dressing: "satin", "lame", "braise" (hidden: "aplat")
    barHeight = 28,          -- health bars, 20 to 40 px
    playerCast = true,       -- player cast bar inside the block (hides Blizzard's)
    comboColors = true,      -- combo points: amber at 4, red at 5 with a short flash
    offsets = {},            -- edit mode: [component] = { x, y } from its default anchor
    minimap = { hide = false },
    ornament = true,         -- "Rocaille" corner ornament on elite / rare targets (off: small emblem)
    poisonsWidget = true,    -- weapon poison slots
    lockpick = true,         -- quick lockpick button
    lockpickAutoOpen = true, -- open and empty the box right after the unlock (one click per box)
    bagGuard = true,         -- gamepad interface: our lockpick / poison clicks do not flash the bags open
    healOverlay = true,      -- heal watermark on the player's health bar
    garroteWindow = 7,       -- seconds Garrote stays usable after Ghostly Strike (3-15)
    rotationLabel = true,    -- the rotation's name under the block (toggle on click)
    killSlice = true,        -- kill section (Kill.lua): bleed slice on the target bar
    killSkull = true,        --   skull in the kill slot when the bleeds kill
    killExec = true,         --   Eviscerate execute marker and mark
    killSuggest = true,      --   Eviscerate over the centre slot when it kills
    killSize = 24,           --   kill slot icon size (14-40)
    killMargin = 10,         --   safety margin, % taken off description-only estimates
    killMarginMeasured = 5,  --   safety margin for DoesItDie-level numbers (its API, or ours with its method)
    killOwnNumbers = false,  --   use our own numbers even when DoesItDiePlus is loaded
    markGauge = true,        --   Death Mark gauge above the target's name (MarkGauge.lua, 1.3.0; moved in 1.4.2)
    markGaugePlace = "above", --   "above" the target's name or "right" of the target column (1.4.3)
    shields = true,          -- absorb shields: thin line on the player / target bars
    shieldsNumber = true,    --   and the amount in the middle of the bar
    foeOthers = true,        -- second row under the target: debuffs from others
    foePoisons = true,       --   and my poisons first (green)
    floatDamage = true,      -- our floating damage over the target (FloatText.lua)
    floatPath = "fan",       --   "fan" or "column"
    floatLabel = "icon",     --   "icon" or "name" (icon and spell name)
    floatScale = 1,          --   size of texts and icons (0.6 - 2.5)
    hideGameNumbers = true,  --   the game's damage numbers off while ours are shown
    width = 300,             -- side columns: 250, 300 or 340
    scale = 1,
    x = 0, y = 190,          -- offset of the block's bottom centre from the screen's bottom centre
    advice = "rappels",      -- "rappels", "aucun", "rotation" (rotation not implemented in 0.1)
    hideBlizzard = true,
    unitClicks = true,       -- left click targets, right click opens the game's unit menu, on our health bars
    interruptAlert = true,   -- alert while a hostile target casts: Kick, else Gouge, else Kidney Shot
    interruptPlace = "dessus", -- "dessus": bubble above the slot; "case": in the slot, instead of the suggestion
    gp = {                   -- gamepad bars drawn in our style (Pad.lua): a display-only mirror
        sections = false,    --   trigger bar (four sections) instead of Blizzard's art
        paddles = false,     --   Backhand's paddle panels instead of its art
        style = "filet",     --   "filet", "ecrin" or "galet"
        inactive = 0.6,      --   opacity of the sections not in use
        quiet = true,        --   out of combat with no hostile target: whole bar at 65 %
        freeDrag = false,    --   drag actions off the bars without Shift, even when the game locks its bars
        embedBackhand = "auto", -- embedded Backhand when the standalone addon is not enabled: "auto" (1.2.0: only with a gamepad connected), true (always) or false; read at load
    },
    reminders = {            -- per spell: "lancer", "savoir" or "off"
        kick = "savoir",     -- Kick's own "ready again" pop; the interrupt alert is interruptAlert
        kidney = "savoir",
        shank = "lancer",
        gouge = "savoir",
        ghostly = "lancer",  -- after Shank in the slot's order (ns.COOLDOWN_ORDER)
        garrote = "lancer",  -- Garrote in the window opened by Ghostly Strike
        evasion = "savoir",
        sprint = "off",
        vanish = "savoir",
        blind = "off",
    },
}

local function merge(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            merge(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

---------------------------------------------------------------------------
-- Spells. Ranks are listed lowest first; the highest known rank is used.
---------------------------------------------------------------------------
ns.SPELLS = {
    kick    = { ids = { 1766, 1767, 1768, 1769 }, aliases = { "kick", "coupdepied", "coup" } },
    kidney  = { ids = { 408, 8643 }, aliases = { "kidney", "aiguillon" } },
    shank   = { ids = { 1329283, 1329549 }, aliases = { "shank" } },
    ghostly = { ids = { 14278 }, aliases = { "ghostly", "fantomatique", "frappe" } },
    garrote = { ids = { 703, 8631, 8632, 8633, 11289, 11290 }, aliases = { "garrot", "garrote" } },
    gouge   = { ids = { 1776, 1777, 8629, 11285, 11286 }, aliases = { "gouge", "suriner" } },
    evasion = { ids = { 5277 }, aliases = { "evasion", "évasion" } },
    sprint  = { ids = { 2983, 8696, 11305 }, aliases = { "sprint" } },
    vanish  = { ids = { 1856, 1857 }, aliases = { "vanish", "disparition" } },
    blind   = { ids = { 2094 }, aliases = { "blind", "cecite", "cécité" } },
    snd     = { ids = { 5171, 6774 } },
    -- Spells used by the rotations (known rank resolved like the others).
    cheap     = { ids = { 1833 } },
    hemo      = { ids = { 16511, 17347, 17348 } },
    rupture   = { ids = { 1943, 8639, 8640, 11273, 11274, 11275 } },
    deathmark = { ids = { 1316709, 1325756, 1325757, 1325758 } },
    evis      = { ids = { 2098, 6760, 6761, 6762, 8623, 8624, 11299, 11300 } },
    sinister  = { ids = { 1752, 1757, 1758, 1759, 1760, 8621, 11293, 11294 } },
    backstab  = { ids = { 53, 2589, 2590, 2591, 8721, 11279, 11280, 11281 } },
    ambush    = { ids = { 8676, 8724, 8725, 11267, 11268, 11269 } },
}
-- Order of the cooldown row, outward from the centre (after Slice and Dice).
ns.COOLDOWN_ORDER = { "kick", "kidney", "shank", "ghostly", "gouge", "evasion", "sprint", "vanish", "blind" }

ns.BLEED_IDS = {}
for _, id in ipairs({ 16511, 17347, 17348,                          -- Hemorrhage
                      1943, 8639, 8640, 11273, 11274, 11275,        -- Rupture
                      703, 8631, 8632, 8633, 11289, 11290,          -- Garrote
                      -- Death Mark (WoW Forever), ranks 1-4; the player casts 1325758.
                      -- Aura id assumed equal to the cast id
                      -- (the probe could not read target auras: see RogueProbe notes).
                      1316709, 1325756, 1325757, 1325758 }) do
    ns.BLEED_IDS[id] = true
end
ns.CC_IDS = {}
for _, id in ipairs({ 408, 8643,                                    -- Kidney Shot
                      1833,                                         -- Cheap Shot
                      1776, 1777, 8629, 11285, 11286,               -- Gouge
                      2094,                                         -- Blind
                      6770, 2070, 11297 }) do                       -- Sap
    ns.CC_IDS[id] = true
end
ns.SND_IDS = { [5171] = true, [6774] = true }

local function knows(id)
    if ns.Bool(Call(IsPlayerSpell, id)) then return true end
    if ns.Bool(Call(IsSpellKnown, id)) then return true end
    return false
end

-- Re-resolve the known rank of every spell; returns true when something changed.
function ns.ResolveSpells()
    local changed = false
    for _, s in pairs(ns.SPELLS) do
        local found
        for i = #s.ids, 1, -1 do
            if knows(s.ids[i]) then found = s.ids[i] break end
        end
        if found ~= s.known then changed = true end
        s.known = found
    end
    return changed
end

function ns.SpellTexture(id)
    if not id then return nil end
    local tex
    if C_Spell and C_Spell.GetSpellTexture then tex = Call(C_Spell.GetSpellTexture, id) end
    if IsSecret(tex) then return nil end
    if tex == nil and GetSpellTexture then tex = Call(GetSpellTexture, id) end
    if IsSecret(tex) then return nil end
    return tex
end

-- The spell's name as the game gives it (the client's language): for
-- comparisons with other game text.
function ns.GameSpellName(id)
    if not id then return nil end
    local name
    if C_Spell and C_Spell.GetSpellName then name = Call(C_Spell.GetSpellName, id) end
    if IsSecret(name) then return nil end
    if name == nil and GetSpellInfo then name = Call(GetSpellInfo, id) end
    return ns.Str(name)
end

-- Whether game texts (spell, class, item names) are in another language
-- than the addon's: then the names we show are our own (1.0.1; a French
-- client with the addon in English showed French spell names).
function ns.ForeignClient()
    local loc = ns.Str(Call(GetLocale))
    if not loc then return false end
    return loc:sub(1, 2) ~= ns.Lang()
end

-- English names of the spells we show, by key (French in Locales\fr_misc.lua).
ns.SPELL_LABELS = {
    kick = "Kick", kidney = "Kidney Shot", shank = "Shank", ghostly = "Ghostly Strike",
    garrote = "Garrote", gouge = "Gouge", evasion = "Evasion", sprint = "Sprint",
    vanish = "Vanish", blind = "Blind", snd = "Slice and Dice", cheap = "Cheap Shot",
    hemo = "Hemorrhage", rupture = "Rupture", deathmark = "Death Mark", evis = "Eviscerate",
    sinister = "Sinister Strike", backstab = "Backstab", ambush = "Ambush",
}

-- The spell's name for display: the game's, or ours in the addon's language
-- when the client speaks another one.
function ns.SpellName(id)
    local name = ns.GameSpellName(id)
    if id and ns.ForeignClient() then
        local key = ns.SPELL_KEY and ns.SPELL_KEY[id]
        local label = key and ns.SPELL_LABELS[key]
        if label then return ns.L[label] end
    end
    return name
end

---------------------------------------------------------------------------
-- Cooldown signals. Field shapes come from the 1.60.1 API documentation
-- (SpellCooldownInfo), confirmed by RogueProbe in game: startTime, duration,
-- modRate, activeCategory, timeUntilEndOfStartRecovery are hidden in combat
-- (readable out of combat); isEnabled / isActive / isOnGCD are readable in
-- and out of combat, at any time; isOnGCD is absent when nothing runs and for
-- cooldowns without a category (Shank). The duration object's methods are
-- hidden in combat too. Each signal is read alone and left nil when absent or
-- hidden. Cooldowns.lua combines them.
---------------------------------------------------------------------------
-- spell id (any rank) -> key in ns.SPELLS
ns.SPELL_KEY = {}
for key, s in pairs(ns.SPELLS) do
    for _, id in ipairs(s.ids) do ns.SPELL_KEY[id] = key end
end

-- Raw cooldown info for a spell: by id, then by name (the game resolves a
-- name to the rank in the spell book). Returns info, how ("id" / "name").
function ns.CooldownInfo(id)
    if not id or not (C_Spell and C_Spell.GetSpellCooldown) then return nil end
    local info = Call(C_Spell.GetSpellCooldown, id)
    if IsSecret(info) then return nil end
    if type(info) == "table" then return info, "id" end
    local name = ns.SpellName(id)
    if name then
        info = Call(C_Spell.GetSpellCooldown, name)
        if not IsSecret(info) and type(info) == "table" then return info, "name" end
    end
    return nil
end

-- Readable signals, written into `out` (reused by the caller):
-- found, active, enabled, gcd (booleans or nil), start, dur (numbers or nil), zero (duration object empty?).
local function readFlag(info, k)
    local v = ns.RawField(info, k)
    if IsSecret(v) or type(v) ~= "boolean" then return nil end
    return v
end

function ns.ReadCooldown(id, out)
    out.found, out.active, out.enabled, out.gcd, out.start, out.dur, out.zero = false, nil, nil, nil, nil, nil, nil
    local info = ns.CooldownInfo(id)
    if info then
        out.found = true
        out.active, out.enabled, out.gcd = readFlag(info, "isActive"), readFlag(info, "isEnabled"), readFlag(info, "isOnGCD")
        out.start, out.dur = ns.Num(ns.RawField(info, "startTime")), ns.Num(ns.RawField(info, "duration"))
    end
    -- The cooldown's own duration object without the global cooldown; its
    -- emptiness is used only when the game lets it be read.
    if C_Spell and C_Spell.GetSpellCooldownDuration then
        local d = Call(C_Spell.GetSpellCooldownDuration, id, true)
        if not IsSecret(d) and d ~= nil then
            local okIdx, isZero = pcall(index, d, "IsZero")
            if okIdx and not IsSecret(isZero) and type(isZero) == "function" then
                local z = Call(isZero, d)
                if not IsSecret(z) and type(z) == "boolean" then out.zero = z end
            end
        end
    end
    return out
end

-- Flags-only reading, kept for simple callers: true = cooling (not just the
-- global cooldown), false = ready, nil = cannot be told.
local scratch = {}
function ns.CooldownState(id)
    local s = ns.ReadCooldown(id, scratch)
    if s.active == false then return false end
    if s.start and s.dur then
        if s.dur <= 1.6 then return false end
        return s.start + s.dur > GetTime()
    end
    if s.active == true then
        if s.gcd == nil then return nil end
        return s.gcd ~= true
    end
    return nil
end

---------------------------------------------------------------------------
-- Events. One frame for global events, one per unit for unit events.
---------------------------------------------------------------------------
local handlers = {}
local driver = CreateFrame("Frame")
local unitDrivers = {}

local function dispatch(_, event, ...)
    local list = handlers[event]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], event, ...)
        if not ok then ns.ReportError(err) end
    end
end
driver:SetScript("OnEvent", dispatch)

local function unitDispatch(self, event, ...)
    local list = self.handlers[event]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], event, ...)
        if not ok then ns.ReportError(err) end
    end
end

-- ns.On(event, fn [, unit]): fn(event, ...) is called inside pcall.
function ns.On(event, fn, unit)
    if unit then
        local f = unitDrivers[unit]
        if not f then
            f = CreateFrame("Frame")
            f.handlers = {}
            f:SetScript("OnEvent", unitDispatch)
            unitDrivers[unit] = f
        end
        if not f.handlers[event] then
            f.handlers[event] = {}
            if not (f.RegisterUnitEvent and pcall(f.RegisterUnitEvent, f, event, unit)) then
                -- Without unit filtering the handler must check the unit itself.
                pcall(f.RegisterEvent, f, event)
            end
        end
        local list = f.handlers[event]
        list[#list + 1] = fn
        return
    end
    if not handlers[event] then
        handlers[event] = {}
        pcall(driver.RegisterEvent, driver, event)
    end
    local list = handlers[event]
    list[#list + 1] = fn
end

-- Internal messages between modules (not game events).
local messages = {}
function ns.Listen(msg, fn)
    messages[msg] = messages[msg] or {}
    local list = messages[msg]
    list[#list + 1] = fn
end
function ns.Send(msg, ...)
    local list = messages[msg]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], msg, ...)
        if not ok then ns.ReportError(err) end
    end
end

-- Shared ticker (10 Hz) for things the game gives no event for
-- (cooldown flags flipping, Kick readiness during a cast). No allocation here.
local tickers = {}
function ns.OnTick(fn) tickers[#tickers + 1] = fn end
local acc = 0
local tickFrame = CreateFrame("Frame")
tickFrame:Hide()
tickFrame:SetScript("OnUpdate", function(_, elapsed)
    acc = acc + elapsed
    if acc < 0.1 then return end
    acc = 0
    for i = 1, #tickers do
        local ok, err = pcall(tickers[i])
        if not ok then ns.ReportError(err) end
    end
end)

---------------------------------------------------------------------------
-- Combat-deferred work: protected frames cannot be touched in combat.
---------------------------------------------------------------------------
local deferred = {}
function ns.InCombat()
    return ns.Bool(Call(InCombatLockdown)) == true
end
-- Runs fn now if out of combat, else once combat ends. Returns true if run now.
function ns.OutOfCombat(key, fn)
    if not ns.InCombat() then
        fn()
        return true
    end
    deferred[key] = fn
    return false
end
ns.On("PLAYER_REGEN_ENABLED", function()
    for key, fn in pairs(deferred) do
        deferred[key] = nil
        local ok, err = pcall(fn)
        if not ok then ns.ReportError(err) end
    end
end)

---------------------------------------------------------------------------
-- Start-up: only rogues get the HUD.
---------------------------------------------------------------------------
-- 1.2.0, the rename: is the addon under its former name loaded too? Then it
-- keeps the HUD for this session and we stay out of its way (the toc lists
-- it in OptionalDeps, so it is loaded before us when it is there).
local FORMER = "Rogue" .. "HUD"
function ns.OldAddonLoaded()
    local fn = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    local v = Call(fn, FORMER)
    return v == true or v == 1
end
ns.OLD_ADDON_TEXT = "the former RogueHUD folder is still installed and runs this session. To switch: quit the game, delete Interface/AddOns/RogueHUD, start again."

local function start()
    if ns.OldAddonLoaded() then
        ns.disabled, ns.oldAddon = true, true
        ns.Print(ns.L[ns.OLD_ADDON_TEXT])
        return
    end
    local _, class = Call(UnitClass, "player")
    if ns.Str(class) ~= "ROGUE" then
        ns.disabled = true
        return
    end
    ns.isRogue = true
    ns.ResolveSpells()
    ns.Send("SPELLS_RESOLVED")
    ns.OutOfCombat("build", function()
        if ns.Build then
            local ok, err = pcall(ns.Build)
            if not ok then
                ns.buildFailed = true
                -- A half-built block would sit on screen with stale bars.
                local root = ns.modules.Console and ns.modules.Console.root
                if root then Call(root.Hide, root) end
                ns.ReportError(err)
                ns.Print(ns.L["error while building the block; the Blizzard frames stay shown."])
                return
            end
            ns.built = true
            ns.Send("BUILT")
            tickFrame:Show()
        end
    end)
    if not ns.built and not ns.buildFailed then
        ns.Print(ns.L["in combat at load: the block will be built when combat ends."])
    end
end

-- Before the defaults are merged in. 0.9.6: the interrupt alert has its own
-- setting; it used to be Kick's "lancer" level (which also meant the pop).
function ns.PreMigrate(db)
    if db.interruptAlert == nil and type(db.reminders) == "table" and db.reminders.kick ~= nil then
        db.interruptAlert = db.reminders.kick == "lancer"
        if db.reminders.kick == "lancer" then db.reminders.kick = "savoir" end
    end
end

-- 0.1 -> 0.2: the old "style" (lame / ombre) becomes the satin dressing.
function ns.Migrate(db)
    if db.style ~= nil then
        db.style = nil
        db.skin = "satin"
    end
    if db.skin ~= "satin" and db.skin ~= "lame" and db.skin ~= "braise" and db.skin ~= "aplat" then db.skin = "satin" end
    -- 0.4: Gouge's default became "savoir"; an untouched old "off" follows, once.
    if type(db.migrated) ~= "table" then db.migrated = {} end
    if not db.migrated.gouge04 then
        db.migrated.gouge04 = true
        if type(db.reminders) == "table" and db.reminders.gouge == "off" then db.reminders.gouge = "savoir" end
    end
    -- 0.9.11: Ghostly Strike becomes a slot suggestion (asked for in game);
    -- an old "savoir" follows, once.
    if not db.migrated.ghostly0911 then
        db.migrated.ghostly0911 = true
        if type(db.reminders) == "table" and db.reminders.ghostly == "savoir" then db.reminders.ghostly = "lancer" end
    end
    local h = tonumber(db.barHeight)
    if not h then h = ns.DEFAULTS.barHeight end
    db.barHeight = math.max(20, math.min(40, math.floor(h + 0.5)))
    if db.interruptPlace ~= "case" then db.interruptPlace = "dessus" end
    if db.markGaugePlace ~= "right" then db.markGaugePlace = "above" end
    local gp = db.gp
    -- 0.10.2: 0.42 was nearly invisible on the game's dark ground; the old default follows, once.
    if not db.migrated.gpdim0102 then
        db.migrated.gpdim0102 = true
        if tonumber(gp.inactive) == 0.42 then gp.inactive = 0.6 end
    end
    if gp.style ~= "filet" and gp.style ~= "ecrin" and gp.style ~= "galet" then gp.style = "filet" end
    local a = tonumber(gp.inactive) or ns.DEFAULTS.gp.inactive
    gp.inactive = math.max(0.1, math.min(1, a))
    gp.sections, gp.paddles, gp.quiet = gp.sections == true, gp.paddles == true, gp.quiet ~= false
    gp.freeDrag = gp.freeDrag == true
    if gp.embedBackhand ~= false and gp.embedBackhand ~= "auto" then gp.embedBackhand = true end
    db.interruptAlert = db.interruptAlert ~= false
end

-- 1.2.0: a first run (no saved language) takes the game's language when we
-- have it, else English. Saved at once, so it never changes by itself later.
function ns.FirstLanguage(db)
    if db.lang ~= nil then return end
    local loc = ns.Str(Call(GetLocale))
    local short = loc and loc:sub(1, 2):lower() or nil
    db.lang = (short and ns.LOCALES[short] and next(ns.LOCALES[short]) ~= nil) and short or "en"
end

ns.On("ADDON_LOADED", function(_, name)
    if name ~= ADDON then return end
    if type(NightbladeDB) ~= "table" then NightbladeDB = {} end
    ns.FirstLanguage(NightbladeDB)
    ns.PreMigrate(NightbladeDB)
    merge(NightbladeDB, ns.DEFAULTS)
    ns.Migrate(NightbladeDB)
    ns.db = NightbladeDB
    ns.SetBindingNames()
end)

---------------------------------------------------------------------------
-- Apply entry points, one per feature, for the slash commands and the
-- coming settings panel. Each one is safe to call any time: work on the
-- block is deferred to the end of combat when needed. Returns true when
-- applied now, false when deferred.
--   layout     : width, scale, x / y, advice, barHeight, playerCast (rows)
--   skin       : skin
--   playerCast : playerCast (own cast bar + Blizzard player cast bar)
--   blizzard   : hideBlizzard
---------------------------------------------------------------------------
ns.Apply = {}
local function deferred(key, fn)
    if not ns.built then return false end
    return ns.OutOfCombat(key, fn)
end
function ns.Apply.layout() return deferred("layout", function() ns.modules.Console.Layout() end) end
function ns.Apply.gameNumbers() return deferred("gameNumbers", function() ns.modules.FloatText.SyncGameNumbers() end) end
function ns.Apply.targetDebuffs() return deferred("targetDebuffs", function() ns.modules.Auras.ApplyOthers() end) end
function ns.Apply.skin()
    return deferred("skin", function()
        ns.modules.Bars.ApplyAll()
        ns.modules.Skin.ApplyAll()
    end)
end
function ns.Apply.playerCast()
    return deferred("playerCast", function()
        ns.modules.Console.Layout()
        ns.modules.PlayerCast.ApplyBlizzard()
        ns.modules.PlayerCast.Update()
    end)
end
function ns.Apply.positions() return deferred("layout", function() ns.modules.Console.Layout() end) end
-- Every saved position back to default (block place and component offsets).
function ns.ResetPositions()
    ns.db.x, ns.db.y = ns.DEFAULTS.x, ns.DEFAULTS.y
    ns.db.offsets = {}
    return ns.Apply.positions()
end
function ns.Apply.ornament()
    if ns.built then ns.modules.Console.UpdateClassification() end
    return true
end
function ns.Apply.utilities()
    return deferred("utilities", function()
        ns.modules.Poisons.Update()
        ns.modules.Lockpick.Update()
    end)
end
function ns.Apply.healOverlay() return ns.modules.HealOverlay.Apply() end
function ns.Apply.shields() if ns.modules.Shields then ns.modules.Shields.Update() end return true end
function ns.Apply.kill()
    if ns.built and ns.modules.Kill then ns.modules.Kill.Layout() ns.modules.Kill.Update() end
    return true
end
function ns.Apply.minimap() if ns.modules.Minimap then ns.modules.Minimap.Apply() end return true end
function ns.Apply.gamepad() if ns.modules.Pad then return ns.modules.Pad.Apply() end return true end
function ns.Apply.blizzard() if ns.built then ns.modules.Console.HideBlizzard() end return not ns.InCombat() end

ns.On("PLAYER_LOGIN", function()
    if not ns.db then
        if type(NightbladeDB) ~= "table" then NightbladeDB = {} end
        ns.FirstLanguage(NightbladeDB)
        merge(NightbladeDB, ns.DEFAULTS)
        ns.Migrate(NightbladeDB)
        ns.db = NightbladeDB
        ns.SetBindingNames()
    end
    start()
end)

local function spellsChanged()
    if not ns.isRogue then return end
    if ns.ResolveSpells() then ns.Send("SPELLS_RESOLVED") end
end
ns.On("SPELLS_CHANGED", spellsChanged)
ns.On("LEARNED_SPELL_IN_TAB", spellsChanged)
