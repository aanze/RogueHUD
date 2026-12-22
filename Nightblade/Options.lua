-- Settings window. One content frame (title, tab strip, one scrolling page
-- per tab, status line at the foot), shown either in our own window (/nb,
-- minimap button: works in combat, it is our frame) or inside the game's
-- options (Settings.RegisterCanvasLayoutCategory + RegisterAddOnCategory on
-- this client; InterfaceOptions_AddCategory on older ones). Every control
-- writes ns.db and calls an ns.Apply entry point; a change made in combat is
-- applied when combat ends and the status line says so. The last open tab
-- is kept in ns.db.optionsTab. Texts go through ns.L when the frames are
-- built, so a language change needs a /reload.
local ADDON, ns = ...
local O = {}
ns.modules.Options = O

local Call, Bool = ns.Call, ns.Bool
local C = ns.modules.Console
local W = ns.modules.Widgets
local COL = C.COLORS
local L = ns.L

---------------------------------------------------------------------------
-- DoesItDie (UsefulPlatesAndTooltips) helper: kill-icon sizes for our bar.
-- Paths (read from its code): CastPrediction's killIconSize in
-- UsefulPlatesAndTooltipsDB.modules.CastPrediction (or, for a character on
-- a named profile, UsefulPlatesAndTooltipsDB.profiles[name].modules.CastPrediction);
-- DoTInfo's skullSize / execSize in UsefulPlatesAndTooltips_DoTInfoDB (named
-- profile: profiles[name].ported.DoTInfo). The profile is chosen through
-- profileKeys["Name - Realm"]. It has no public refresh call: sizes are read
-- when its marks are next drawn; a /reload makes sure.
---------------------------------------------------------------------------
local DID = {}
O.DoesItDie = DID

function DID.Loaded()
    if C_AddOns and C_AddOns.IsAddOnLoaded then
        return Bool(Call(C_AddOns.IsAddOnLoaded, "UsefulPlatesAndTooltips")) == true
    end
    return type(UsefulPlatesAndTooltipsDB) == "table"
end

-- The two settings tables of the active profile (or nil).
function DID.Tables()
    local root = _G.UsefulPlatesAndTooltipsDB
    if type(root) ~= "table" then return nil end
    local profile
    local name = ns.Str(Call(UnitName, "player"))
    local realm = ns.Str(Call(GetRealmName))
    if name and type(root.profileKeys) == "table" then
        local p = root.profileKeys[realm and (name .. " - " .. realm) or name]
        if type(p) == "string" and p ~= "Default" and type(root.profiles) == "table" and type(root.profiles[p]) == "table" then
            profile = root.profiles[p]
        end
    end
    local cast, dot
    if profile then
        profile.modules = type(profile.modules) == "table" and profile.modules or {}
        profile.modules.CastPrediction = type(profile.modules.CastPrediction) == "table" and profile.modules.CastPrediction or {}
        profile.ported = type(profile.ported) == "table" and profile.ported or {}
        profile.ported.DoTInfo = type(profile.ported.DoTInfo) == "table" and profile.ported.DoTInfo or {}
        cast, dot = profile.modules.CastPrediction, profile.ported.DoTInfo
    else
        root.modules = type(root.modules) == "table" and root.modules or {}
        root.modules.CastPrediction = type(root.modules.CastPrediction) == "table" and root.modules.CastPrediction or {}
        if type(_G.UsefulPlatesAndTooltips_DoTInfoDB) ~= "table" then _G.UsefulPlatesAndTooltips_DoTInfoDB = {} end
        cast, dot = root.modules.CastPrediction, _G.UsefulPlatesAndTooltips_DoTInfoDB
    end
    return cast, dot
end

-- Its own kill marks (our « Kill marks » replace them): DoTInfo's skull
-- (showSkull) and execute icon (execShow), CastPrediction's kill icon
-- (showKillIcon). Only on the user's click; the previous values are kept
-- in NightbladeDB.doesItDieMarks and put back by « Restore ».
-- The third field is the English label, translated when shown.
DID.MARKS = { { "dot", "showSkull", "skull" }, { "dot", "execShow", "execute" }, { "cast", "showKillIcon", "kill (cast)" } }
function DID.Hide()
    if not DID.Loaded() then return false, "absent" end
    local cast, dot = DID.Tables()
    if not cast then return false, "absent" end
    local t = { dot = dot, cast = cast }
    if type(NightbladeDB.doesItDieMarks) ~= "table" then
        local b = {}
        for _, m in ipairs(DID.MARKS) do b[m[2]] = t[m[1]][m[2]] end
        NightbladeDB.doesItDieMarks = b
    end
    for _, m in ipairs(DID.MARKS) do t[m[1]][m[2]] = false end
    return true
end
function DID.Restore()
    if not DID.Loaded() then return false, "absent" end
    local cast, dot = DID.Tables()
    if not cast then return false, "absent" end
    local t = { dot = dot, cast = cast }
    local done = false
    local b = NightbladeDB.doesItDieMarks
    if type(b) == "table" then
        for _, m in ipairs(DID.MARKS) do
            local v = b[m[2]]
            if v == nil then v = true end         -- its own default
            t[m[1]][m[2]] = v
        end
        NightbladeDB.doesItDieMarks = nil
        done = true
    end
    local old = NightbladeDB.doesItDieBackup      -- 0.3 "Adapter" sizes
    if type(old) == "table" then
        dot.skullSize, dot.execSize, cast.killIconSize = old.skullSize, old.execSize, old.killIconSize
        NightbladeDB.doesItDieBackup = nil
        done = true
    end
    if not done then return false, "nobackup" end
    return true
end
-- "DoesItDie marks: skull: shown, execute: hidden, ..."
function DID.Status()
    if not DID.Loaded() then return L["DoesItDie is not loaded."] end
    local cast, dot = DID.Tables()
    if not cast then return "" end
    local t = { dot = dot, cast = cast }
    local parts = {}
    for _, m in ipairs(DID.MARKS) do
        parts[#parts + 1] = L("%s: %s", L[m[3]], t[m[1]][m[2]] == false and L["hidden"] or L["shown"])
    end
    return L("DoesItDie marks: %s.", table.concat(parts, ", "))
end

---------------------------------------------------------------------------
-- Status line
---------------------------------------------------------------------------
local content, window, status
local controls = {}

local function say(text, color)
    if not status then return end
    status:SetText(text)
    color = color or COL.mute
    status:SetTextColor(color[1], color[2], color[3], 1)
end

local DEFERRED = "Saved; applied when combat ends."

-- Runs an apply entry point and reports.
local function applied(fn)
    local now = true
    if fn then now = fn() end
    if now == false and ns.InCombat() then
        say(L[DEFERRED], COL.gold)
    else
        say(L["Applied."])
    end
end
O.Applied = applied

---------------------------------------------------------------------------
-- Geometry, tabs, pages
---------------------------------------------------------------------------
local PAD, WIDTH, HEIGHT = 16, 760, 600
local LABEL_W = 210                     -- labels on the left, their control after
local TITLE_H, TABS_H, FOOT_H = 40, 30, 28
local PAGE_W = WIDTH - 2
O.WIDTH, O.HEIGHT = WIDTH, HEIGHT
local HAIR = { COL.gold[1], COL.gold[2], COL.gold[3], 0.32 }     -- mockup --hair
local LINE = COL.line                                            -- mockup --line

-- Tab keys and their English labels (translated when built).
O.TABS = {
    { "general", "General" }, { "bars", "Bars" }, { "advice", "Advice" }, { "kill", "Kill marks" },
    { "rotation", "Rotation" }, { "gamepad", "Gamepad" }, { "utilities", "Utilities" }, { "layout", "Layout" },
}
O.pages = {}            -- key -> ScrollFrame (its .child holds the controls)
O.ctl = {}

local function wheel(self, delta)
    W.ClosePopup()
    local cur = ns.Num(Call(self.GetVerticalScroll, self)) or 0
    local max = ns.Num(Call(self.GetVerticalScrollRange, self)) or 0
    local v = cur - delta * 40
    if v < 0 then v = 0 elseif v > max then v = max end
    Call(self.SetVerticalScroll, self, v)
end

local pg                -- the page being built
local function page(key)
    local sf = O.pages[key]
    if not sf then
        sf = CreateFrame("ScrollFrame", nil, content)
        sf:SetPoint("TOPLEFT", content, "TOPLEFT", 1, -(TITLE_H + TABS_H + 1))
        sf:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -1, FOOT_H)
        local child = CreateFrame("Frame", nil, sf)
        child:SetSize(PAGE_W, 400)
        Call(sf.SetScrollChild, sf, child)
        Call(sf.EnableMouseWheel, sf, true)
        sf:SetScript("OnMouseWheel", wheel)
        sf.child, sf.key, sf.y = child, key, 4
        sf:Hide()
        O.pages[key] = sf
    end
    pg = sf
    return sf
end

local function place(widget, height, x)
    widget:SetPoint("TOPLEFT", pg.child, "TOPLEFT", x or PAD, -pg.y)
    pg.y = pg.y + (height or 26)
end
local function header(text)
    pg.y = pg.y + 10
    place(W.Header(pg.child, text), 24)
end
local function labelled(text, widget, height, key)
    if key then O.ctl[key] = widget end
    local l = W.Label(pg.child, text)
    l:SetPoint("TOPLEFT", pg.child, "TOPLEFT", PAD, -(pg.y + 4))
    widget:SetPoint("TOPLEFT", pg.child, "TOPLEFT", PAD + LABEL_W, -pg.y)
    pg.y = pg.y + (height or 28)
    controls[#controls + 1] = widget
    return widget
end
-- A check box on its own line (x: indent; wide: the whole line is clickable).
local function check(text, get, set, x, wide, key)
    local c = W.Check(pg.child, text, get, set)
    if wide then c:SetWidth(WIDTH - PAD * 2) end
    place(c, 26, x)
    controls[#controls + 1] = c
    if key then O.ctl[key] = c end
    return c
end

-- 1 px rule across the content at y from the top (or from the bottom).
local function rule(y, color, fromBottom)
    local t = content:CreateTexture(nil, "BORDER")
    t:SetTexture(C.WHITE)
    t:SetVertexColor(color[1], color[2], color[3], color[4] or 1)
    t:SetHeight(1)
    local p = fromBottom and "BOTTOM" or "TOP"
    t:SetPoint(p .. "LEFT", content, p .. "LEFT", 1, y)
    t:SetPoint(p .. "RIGHT", content, p .. "RIGHT", -1, y)
    return t
end

-- Reminder levels (English labels, translated when built).
local LEVELS = { { "lancer", "To cast" }, { "savoir", "Notify" }, { "off", "Off" } }
local function tr(options)
    local out = {}
    for i, o in ipairs(options) do out[i] = { o[1], L[o[2]] } end
    return out
end

---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------
-- General: version, language, minimap button, tools.
local function buildGeneral()
    page("general")
    O.version = W.Label(pg.child, "Nightblade " .. tostring(ns.VERSION), 18, COL.gold)
    place(O.version, 30)

    header(L["Language"])
    local langs = {}
    for i, l in ipairs(ns.LANGUAGES) do langs[i] = { l[1], l[2] } end   -- each language in its own name
    O.ctl.lang = W.Choice(pg.child, langs, 100,
        function() return ns.db.lang or "en" end,
        function(v) ns.db.lang = v O.RefreshLanguage() end)
    place(O.ctl.lang, 30)
    controls[#controls + 1] = O.ctl.lang
    O.langNote = W.Label(pg.child, "", 11, COL.gold)
    O.langNote:SetPoint("TOPLEFT", pg.child, "TOPLEFT", PAD, -(pg.y + 5))
    O.langReload = W.Button(pg.child, L["Reload now"], 150, 22, function() O.ReloadNow() end)
    O.langReload:SetPoint("TOPLEFT", pg.child, "TOPLEFT", PAD + LABEL_W + 60, -pg.y)
    pg.y = pg.y + 30

    header(L["Minimap"])
    O.minimapCheck = check(L["Minimap button"],
        function() return not (ns.db.minimap and ns.db.minimap.hide) end,
        function(v) ns.db.minimap.hide = not v applied(ns.Apply.minimap) end)

    header(L["Tools"])
    O.previewRank = "normal"
    local rank = W.Choice(pg.child, tr({ { "normal", "Normal" }, { "elite", "Elite" }, { "rare", "Rare" } }), 70,
        function() return O.previewRank end, function(v) O.previewRank = v end)
    O.previewButton = W.Button(pg.child, L["Preview"], 100, 22, function()
        if ns.InCombat() then say(L["Preview unavailable in combat."], COL.gold) return end
        SlashCmdList.NIGHTBLADE("test " .. (O.previewRank == "normal" and "" or O.previewRank))
    end)
    place(O.previewButton, 0)
    place(rank, 30, PAD + 110)
    controls[#controls + 1] = rank
    O.diagButton = W.Button(pg.child, L["Diagnostics"], 100, 22, function() ns.Diag.Summary() say(L["Summary written in the chat."]) end)
    place(O.diagButton, 32)
end

-- Bars: appearance and the frames around the block.
local function buildBars()
    page("bars")
    header(L["Appearance"])
    labelled(L["Bar skin"], W.Choice(pg.child, tr({ { "satin", "Satin" }, { "lame", "Blade" }, { "braise", "Ember" } }), 90,
        function() return ns.modules.Bars.Skin() end,
        function(v) ns.db.skin = v applied(ns.Apply.skin) end), nil, "skin")
    labelled(L["Health bar height"], W.Stepper(pg.child, 20, 40, 1, "%d px",
        function() return ns.db.barHeight end,
        function(v) ns.db.barHeight = v applied(ns.Apply.layout) end), nil, "height")
    O.ctl.combo = check(L["Combo point colors (4 and 5)"],
        function() return ns.db.comboColors ~= false end,
        function(v) ns.db.comboColors = v and true or false applied() end)
    O.ctl.ornament = check(L["Gold ornament on elite and rare targets"],
        function() return ns.db.ornament ~= false end,
        function(v) ns.db.ornament = v and true or false applied(ns.Apply.ornament) end)
    O.ctl.heal = check(L["Incoming heals on my health bar (bandage, food, heals)"],
        function() return ns.db.healOverlay ~= false end,
        function(v) ns.db.healOverlay = v and true or false applied(ns.Apply.healOverlay) end)
    -- Absorb shields on the player and target bars.
    O.ctl.shields = check(L["Absorb shields on the health bars (player and target)"],
        function() return ns.db.shields ~= false end,
        function(v) ns.db.shields = v and true or false applied(ns.Apply.shields) end)
    O.ctl.shieldsNumber = check(L["Shield amount in the middle of the bar"],
        function() return ns.db.shieldsNumber ~= false end,
        function(v) ns.db.shieldsNumber = v and true or false applied(ns.Apply.shields) end, 32)

    header(L["Target debuffs"])
    O.ctl.foePoisons = check(L["Second row: my poisons (green)"],
        function() return ns.db.foePoisons ~= false end,
        function(v) ns.db.foePoisons = v and true or false applied(ns.Apply.targetDebuffs) end)
    O.ctl.foeOthers = check(L["Second row: debuffs from the group and others (grey)"],
        function() return ns.db.foeOthers ~= false end,
        function(v) ns.db.foeOthers = v and true or false applied(ns.Apply.targetDebuffs) end)

    header(L["Floating damage"])
    O.ctl.float = check(L["Damage over the target with the spell's icon (crits bigger)"],
        function() return ns.db.floatDamage ~= false end,
        function(v)
            ns.db.floatDamage = v and true or false
            if not v then ns.modules.FloatText.Clear() end
            applied(ns.Apply.gameNumbers)
        end)
    labelled(L["Size"], W.Stepper(pg.child, 0.6, 2.5, 0.1, "%.1f",
        function() return ns.modules.FloatText.Scale() end,
        function(v) ns.db.floatScale = v applied() end), nil, "floatScale")
    labelled(L["Path"], W.Choice(pg.child, tr({ { "fan", "Fan" }, { "column", "Column on the right" } }), 150,
        function() return ns.db.floatPath == "column" and "column" or "fan" end,
        function(v) ns.db.floatPath = v applied() end), nil, "floatPath")
    labelled(L["Spell"], W.Choice(pg.child, tr({ { "icon", "Icon only" }, { "name", "Icon and name" } }), 150,
        function() return ns.db.floatLabel == "name" and "name" or "icon" end,
        function(v) ns.db.floatLabel = v applied() end), nil, "floatLabel")
    O.ctl.gameNumbers = check(L["Hide the game's damage numbers while ours are shown"],
        function() return ns.db.hideGameNumbers ~= false end,
        function(v)
            local FT = ns.modules.FloatText
            ns.db.hideGameNumbers = v and true or false
            if FT.GameNumbersShown() == nil then say(L["This client has no such setting."], COL.gold) return end
            if ns.InCombat() then ns.Apply.gameNumbers() say(L[DEFERRED], COL.gold) return end
            if FT.SyncGameNumbers() then applied()
            else say(L["The game refused: untick Damage under Options, Combat, floating text."], COL.gold) end
        end)

    header(L["Frames"])
    O.castCheck = check(L["Player cast bar inside the block"],
        function() return ns.db.playerCast ~= false end,
        function(v) ns.db.playerCast = v and true or false applied(ns.Apply.playerCast) end)
    O.powerCheck = check(L["Target's mana, rage or energy under its health"],
        function() return ns.db.targetPower ~= false end,
        function(v) ns.db.targetPower = v and true or false applied(ns.Apply.layout) end)
    O.blizzard = check(L["Hide the Blizzard player and target frames"],
        function() return ns.db.hideBlizzard end,
        function(v)
            ns.db.hideBlizzard = v and true or false
            if v then applied(ns.Apply.blizzard) else say(L["Reload the interface (/reload) to show the Blizzard frames again."], COL.gold) end
        end)
end

-- Advice: the centre slot, the reminder rows, the interrupt alert.
local function buildAdvice()
    page("advice")
    header(L["Advice"])
    labelled(L["Center slot"], W.Choice(pg.child, tr({ { "rappels", "Reminders" }, { "aucun", "None" } }), 90,
        function() return ns.db.advice == "aucun" and "aucun" or "rappels" end,
        function(v) ns.db.advice = v applied(ns.Apply.layout) end), nil, "advice")
    O.spellRows = {}
    O.ROW_KEYS = {}
    for _, key in ipairs(ns.COOLDOWN_ORDER) do
        if key ~= "kick" then O.ROW_KEYS[#O.ROW_KEYS + 1] = key end   -- Kick: see "Interrupt alert"
    end
    O.ROW_KEYS[#O.ROW_KEYS + 1] = "garrote"       -- Garrote after Ghostly Strike
    local levels = tr(LEVELS)
    for _, key in ipairs(O.ROW_KEYS) do
        local row = CreateFrame("Frame", nil, pg.child)
        row:SetSize(WIDTH - PAD * 2, 26)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(20, 20)
        row.icon:SetPoint("LEFT")
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.name = W.Label(row, "")
        row.name:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
        row.choice = W.Choice(row, levels, 90,
            function() return ns.db.reminders[key] or "off" end,
            function(v) ns.db.reminders[key] = v applied() end)
        row.choice:SetPoint("LEFT", row, "LEFT", LABEL_W, 0)
        row.key = key
        O.spellRows[key] = row
        controls[#controls + 1] = row.choice
    end
    -- Garrote's window, under its row (placed by O.Refresh).
    O.garroteWindow = CreateFrame("Frame", nil, pg.child)
    O.garroteWindow:SetSize(WIDTH - PAD * 2, 26)
    O.garroteWindow.label = W.Label(O.garroteWindow, L["Window after Ghostly Strike"], 11, COL.mute)
    O.garroteWindow.label:SetPoint("LEFT", O.garroteWindow, "LEFT", 28, 0)
    O.ctl.garroteWindow = W.Stepper(O.garroteWindow, 3, 15, 1, "%d s",
        function() return ns.db.garroteWindow end,
        function(v) ns.db.garroteWindow = v ns.db.garroteWindowSet = true applied() end)
    O.ctl.garroteWindow:SetPoint("LEFT", O.garroteWindow, "LEFT", LABEL_W, 0)
    controls[#controls + 1] = O.ctl.garroteWindow
    O.spellTop = pg.y
    pg.y = pg.y + (#O.ROW_KEYS + 1) * 28

    -- The interrupt alert: its own switch and place, apart from the reminders.
    header(L["Interrupt alert"])
    local function slotNow() ns.modules.Reminders.UpdateSlot() return true end
    labelled(L["During an enemy cast"], W.Choice(pg.child, tr({ { true, "Enabled" }, { false, "Disabled" } }), 140,
        function() return ns.db.interruptAlert ~= false end,
        function(v) ns.db.interruptAlert = v applied(slotNow) end), nil, "interruptAlert")
    labelled(L["Position"], W.Choice(pg.child, tr({ { "dessus", "Above the slot" }, { "case", "In the slot" } }), 140,
        function() return ns.db.interruptPlace == "case" and "case" or "dessus" end,
        function(v) ns.db.interruptPlace = v applied(slotNow) end), nil, "interruptPlace")
    O.interruptNote = W.Label(pg.child, "", 11, COL.mute)
    place(O.interruptNote, 22)
    O.ctl.kickPop = check(L["Show when Kick is back (small \"READY\" icon)"],
        function() return (ns.db.reminders.kick or "off") ~= "off" end,
        function(v) ns.db.reminders.kick = v and "savoir" or "off" applied() end)
end

-- Kill marks: our own markers on the target, and DoesItDie's own marks.
local function buildKill()
    page("kill")
    header(L["Kill marks"])
    local kills = {
        { "killSlice", "Bleed slice on the target's bar" },
        { "killSkull", "Skull when the bleeds will kill" },
        { "killExec", "Eviscerate marker on the bar (a line, and its name when it kills)" },
        { "killSuggest", "Suggest Eviscerate when it kills" },
        { "markGauge", "Death Mark gauge", ns.Apply.markGauge },
    }
    for _, k in ipairs(kills) do
        local c = W.Check(pg.child, L[k[2]], function() return ns.db[k[1]] ~= false end,
            function(v) ns.db[k[1]] = v and true or false applied(k[3] or ns.Apply.kill) end)
        c:SetWidth(WIDTH - PAD * 2)
        place(c, 24) controls[#controls + 1] = c
        O.ctl[k[1]] = c
    end
    labelled(L["Gauge place"], W.Choice(pg.child, tr({ { "above", "Above the target" }, { "right", "Right of the target" } }), 150,
        function() return ns.db.markGaugePlace == "right" and "right" or "above" end,
        function(v) ns.db.markGaugePlace = v applied(ns.Apply.layout) end), nil, "markGaugePlace")
    labelled(L["Mark size"], W.Stepper(pg.child, 14, 40, 1, "%d px",
        function() return ns.db.killSize end,
        function(v) ns.db.killSize = v applied(ns.Apply.kill) end), nil, "killSize")
    -- Two margins: the bleeds and a learned Eviscerate are at DoesItDie's
    -- level (its API, or ours with its method); an Eviscerate taken from
    -- its bare description is rougher.
    labelled(L["Margin (description only)"], W.Stepper(pg.child, 0, 30, 1, "%d %%",
        function() return ns.db.killMargin end,
        function(v) ns.db.killMargin = v applied(ns.Apply.kill) end), nil, "killMargin")
    labelled(L["Margin (DoesItDie level)"], W.Stepper(pg.child, 0, 30, 1, "%d %%",
        function() return ns.db.killMarginMeasured end,
        function(v) ns.db.killMarginMeasured = v applied(ns.Apply.kill) end), nil, "killMarginMeasured")
    O.ctl.killOwn = check(L["Use our own numbers even when DoesItDie is there"],
        function() return ns.db.killOwnNumbers == true end,
        function(v) ns.db.killOwnNumbers = v and true or false applied(ns.Apply.kill) O.Refresh() end)
    O.killSource = W.Label(pg.child, "", 11, COL.mute)
    place(O.killSource, 22)
    O.killParity = W.Label(pg.child, "", 11, COL.mute)
    place(O.killParity, 22)
    O.killReset = W.Button(pg.child, L["Reset measurements"], 190, 22, function()
        ns.modules.Kill.ResetMeasures()
        say(L["Measurements cleared (Eviscerate and gap with DoesItDie): back to the descriptions until the next fights."])
        O.Refresh()
    end)
    place(O.killReset, 30)

    -- DoesItDie's own marks, only when UsefulPlatesAndTooltips is loaded.
    pg.y = pg.y + 6
    O.didTop = pg.y
    O.did = CreateFrame("Frame", nil, pg.child)
    O.did:SetSize(WIDTH - PAD * 2, 90)
    O.did:SetPoint("TOPLEFT", pg.child, "TOPLEFT", PAD, -pg.y)
    O.did.title = W.Label(O.did, L["DoesItDie: its own marks"], 12, COL.gold)
    O.did.title:SetPoint("TOPLEFT")
    O.did.text = W.Label(O.did, "", 11, COL.mute)
    O.did.text:SetPoint("TOPLEFT", 0, -18)
    O.did.hide = W.Button(O.did, L["Hide DoesItDie's marks"], 220, 22, function() O.HideDoesItDie() end)
    O.did.hide:SetPoint("TOPLEFT", 0, -38)
    O.did.restore = W.Button(O.did, L["Restore"], 100, 22, function() O.RestoreDoesItDie() end)
    O.did.restore:SetPoint("TOPLEFT", 228, -38)
    O.did.reload = W.Button(O.did, L["Reload the interface"], 160, 22, function() Call(ReloadUI) end)
    O.did.reload:SetPoint("TOPLEFT", 336, -38)
    O.did.reload:Hide()
    pg.y = pg.y + 96
end

-- Rotation: the editor (RotationEditor.lua; its height changes with the steps).
local function buildRotation()
    local sf = page("rotation")
    local RE = ns.modules.RotationEditor
    if not RE then return end
    local top = 12
    RE.onResize = function(h) sf.child:SetHeight(top + h + 16) end
    RE.Build(sf.child, PAD, top, WIDTH - PAD * 2)
    O.rotation = RE.frame
    sf.dynamic = true
end

-- Gamepad bars drawn in our style (Pad.lua): a mirror, the originals keep the input.
local function buildGamepad()
    page("gamepad")
    header(L["Gamepad bars"])
    local function gpNow() local ok = ns.Apply.gamepad() O.Refresh() return ok end
    O.ctl.gpSections = check(L["Trigger bar in our style"],
        function() return ns.db.gp.sections == true end,
        function(v) ns.db.gp.sections = v and true or false applied(gpNow) end, nil, true)
    O.ctl.gpPaddles = check(L["Paddles in our style"],
        function() return ns.db.gp.paddles == true end,
        function(v) ns.db.gp.paddles = v and true or false applied(gpNow) end)
    labelled(L["Style"], W.Choice(pg.child, tr({ { "filet", "Hairline" }, { "ecrin", "Casket" }, { "galet", "Pebble" } }), 90,
        function() return ns.db.gp.style end,
        function(v) ns.db.gp.style = v applied(gpNow) end), nil, "gpStyle")
    labelled(L["Idle section opacity"], W.Stepper(pg.child, 0.1, 1, 0.01, "%.2f",
        function() return ns.db.gp.inactive end,
        function(v) ns.db.gp.inactive = v applied(gpNow) end), nil, "gpInactive")
    O.ctl.gpQuiet = check(L["Out of combat with no hostile target: faded bars (65%)"],
        function() return ns.db.gp.quiet ~= false end,
        function(v) ns.db.gp.quiet = v and true or false applied(gpNow) end, nil, true)
    O.ctl.gpFreeDrag = check(L["Move spells without Shift (even if the game's bars are locked)"],
        function() return ns.db.gp.freeDrag == true end,
        function(v) ns.db.gp.freeDrag = v and true or false end, nil, true)
    O.gpStatus = W.Label(pg.child, "", 11, COL.mute)
    O.gpStatus:SetWidth(WIDTH - PAD * 2)
    Call(O.gpStatus.SetWordWrap, O.gpStatus, true)
    place(O.gpStatus, 34)
    -- Embedded Backhand (Backhand/_Guard.lua): read once per load, so a change needs a /reload.
    O.ctl.gpEmbed = check(L["Paddles handled by Nightblade (built-in Backhand) — after /reload"],
        function()
            local v = ns.db.gp.embedBackhand
            return v == true or (v == "auto" and not (ns.BH and ns.BH.auto and ns.BH.mode == "off"))
        end,
        function(v)
            ns.db.gp.embedBackhand = v and true or false
            say(L["Reload the interface (/reload) to apply."], COL.gold)
        end, nil, true)
    O.bhStatus = W.Label(pg.child, "", 11, COL.mute)
    O.bhStatus:SetWidth(WIDTH - PAD * 2)
    Call(O.bhStatus.SetWordWrap, O.bhStatus, true)
    place(O.bhStatus, 46)
end

local function buildUtilities()
    page("utilities")
    header(L["Utilities"])
    O.ctl.poisons = check(L["Weapon poisons (click: apply the last poison)"],
        function() return ns.db.poisonsWidget ~= false end,
        function(v) ns.db.poisonsWidget = v and true or false applied(ns.Apply.utilities) end)
    O.ctl.lockpick = check(L["Quick lockbox picking"],
        function() return ns.db.lockpick ~= false end,
        function(v) ns.db.lockpick = v and true or false applied(ns.Apply.utilities) end)
    O.ctl.autoOpen = check(L["Open and loot automatically after picking"],
        function() return ns.db.lockpickAutoOpen ~= false end,
        function(v) ns.db.lockpickAutoOpen = v and true or false applied() end, 32)
    O.ctl.bagGuard = check(L["Gamepad: don't open the bags during these clicks"],
        function() return ns.db.bagGuard ~= false end,
        function(v) ns.db.bagGuard = v and true or false applied() end)
end

-- Layout: positions (edit mode) and the block's size.
local function buildLayout()
    page("layout")
    header(L["Positions"])
    O.editButton = W.Button(pg.child, L["Edit mode"], 150, 24, function()
        if ns.modules.Edit.Toggle(true) then
            if window then window:Hide() end
            Call(HideUIPanel, SettingsPanel)
        else
            say(L["Edit mode unavailable in combat."], COL.gold)
        end
    end)
    place(O.editButton, 0)
    O.resetButton = W.Button(pg.child, L["Reset positions"], 190, 24, function() applied(ns.ResetPositions) end)
    place(O.resetButton, 32, PAD + 160)

    header(L["Size"])
    labelled(L["Column width"], W.Choice(pg.child, { { 250, "250" }, { 300, "300" }, { 340, "340" } }, 60,
        function() return ns.db.width end,
        function(v) ns.db.width = v applied(ns.Apply.layout) end), nil, "width")
    labelled(L["Scale"], W.Stepper(pg.child, 0.5, 2, 0.05, "%.2f",
        function() return ns.db.scale end,
        function(v) ns.db.scale = v applied(ns.Apply.layout) end), nil, "scale")
end

local BUILDERS = {
    general = buildGeneral, bars = buildBars, advice = buildAdvice, kill = buildKill,
    rotation = buildRotation, gamepad = buildGamepad, utilities = buildUtilities, layout = buildLayout,
}

local function build()
    content = CreateFrame("Frame", "NightbladeOptionsContent", UIParent)
    content:SetSize(WIDTH, HEIGHT)
    O.content = content
    O.langLoaded = O.langLoaded or ns.db.lang or "en"
    -- Title: « NIGHTBLADE  SETTINGS ».
    content.title = C.Font(content, 18, COL.gold, "LEFT")
    content.title:SetText("NIGHTBLADE")
    content.title:SetPoint("TOPLEFT", content, "TOPLEFT", 14, -13)
    content.subtitle = C.Font(content, 14, COL.mute, "LEFT")
    content.subtitle:SetText(W.Upper(L["Settings"]))
    content.subtitle:SetPoint("BOTTOMLEFT", content.title, "BOTTOMRIGHT", 10, 1)
    rule(-TITLE_H, HAIR)
    -- Tab strip under the title.
    O.tabs = W.Tabs(content, tr(O.TABS), TABS_H, function(key) O.SelectTab(key) end)
    O.tabs:SetPoint("TOPLEFT", content, "TOPLEFT", 14, -TITLE_H)
    rule(-(TITLE_H + TABS_H), LINE)
    -- Foot: the status line.
    rule(FOOT_H, HAIR, true)
    status = W.Label(content, "", 11, COL.mute)
    status:SetPoint("BOTTOMLEFT", content, "BOTTOMLEFT", PAD, 9)
    status:SetWidth(WIDTH - PAD * 2)
    O.status = status
    -- One scrolling page per tab.
    for _, t in ipairs(O.TABS) do
        BUILDERS[t[1]]()
        if not pg.dynamic then pg.child:SetHeight(pg.y + 16) end
    end
end

-- Shows one tab's page (an unknown key: General) and remembers it.
function O.SelectTab(key)
    if not content then return nil end
    if not O.pages[key] then key = "general" end
    W.ClosePopup()
    for k, sf in pairs(O.pages) do sf:SetShown(k == key) end
    O.tabs:Select(key)
    O.tab = key
    if ns.db then ns.db.optionsTab = key end
    if window then window.scroll = O.pages[key] end       -- the scroll frame on screen
    local RE = ns.modules.RotationEditor
    if key == "rotation" and RE and RE.frame then RE.Refresh() end
    return key
end

-- Language: saved at once, shown after a reload.
function O.RefreshLanguage()
    if not O.langNote then return end
    local changed = (ns.db.lang or "en") ~= (O.langLoaded or "en")
    O.langNote:SetText(changed and L["Reload the interface to apply."] or "")
    O.langReload:SetShown(changed)
end
function O.ReloadNow()
    if ns.InCombat() then say(L["Reload unavailable in combat."], COL.gold) return false end
    Call(ReloadUI)
    return true
end

function O.HideDoesItDie()
    local ok, why = DID.Hide()
    if not ok then say(why == "absent" and L["DoesItDie is not loaded."] or L["Not possible."], COL.gold) return false end
    say(L["DoesItDie's marks hidden. Reload the interface to be sure of the result."], COL.gold)
    O.did.text:SetText(DID.Status())
    O.did.reload:Show()
    return true
end

function O.RestoreDoesItDie()
    local ok, why = DID.Restore()
    if not ok then
        say(why == "nobackup" and L["Nothing to restore."] or L["DoesItDie is not loaded."], COL.gold)
        return false
    end
    say(L["DoesItDie's values restored. Reload the interface."], COL.gold)
    O.did.text:SetText(DID.Status())
    O.did.reload:Show()
    return true
end

-- Re-reads every control and the spell list (known spells only).
function O.Refresh()
    if not content then return end
    for _, c in ipairs(controls) do if c.Refresh then c:Refresh() end end
    local parent = O.pages.advice.child
    local ry = O.spellTop
    O.garroteWindow:Hide()
    for _, key in ipairs(O.ROW_KEYS) do
        local row, id = O.spellRows[key], ns.SPELLS[key].known
        if id then
            row.icon:SetTexture(ns.SpellTexture(id) or 134400)
            row.name:SetText(ns.SpellName(id) or key)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", parent, "TOPLEFT", PAD, -ry)
            row:Show()
            ry = ry + 28
            if key == "garrote" then
                O.garroteWindow:ClearAllPoints()
                O.garroteWindow:SetPoint("TOPLEFT", parent, "TOPLEFT", PAD, -ry)
                O.garroteWindow:Show()
                ry = ry + 28
            end
        else
            row:Hide()
        end
    end
    do  -- the alert's order of choice, with the client's own spell names
        local names = {}
        for _, key in ipairs(ns.modules.Reminders.INTERRUPTS) do
            local id = ns.SPELLS[key].known
            if id then names[#names + 1] = ns.SpellName(id) or key end
        end
        O.interruptNote:SetText(#names > 0 and L("Suggests, in order: %s.", table.concat(names, L[", else "]))
            or L["No interrupt spell known."])
    end
    O.RefreshLanguage()
    if O.gpStatus and ns.modules.Pad then O.gpStatus:SetText(ns.modules.Pad.StatusText()) end
    if O.bhStatus and ns.BH then O.bhStatus:SetText(ns.BH.StatusText()) end
    O.did:SetShown(DID.Loaded())
    O.did.text:SetText(DID.Status())
    local K = ns.modules.Kill
    if K and O.killSource then
        O.killSource:SetText(K.SourceText())
    end
    if O.killParity and ns.modules.Parity then O.killParity:SetText(ns.modules.Parity.Summary()) end
end

---------------------------------------------------------------------------
-- Hosts: our window, the game's options
---------------------------------------------------------------------------
local function attach(host)
    if not content then build() end
    content:SetParent(host)
    content:ClearAllPoints()
    content:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
    content:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
    content:Show()
    O.host = host
    if host.close then host.close:SetFrameLevel((ns.Num(Call(content.GetFrameLevel, content)) or 1) + 20) end
    say("")
    O.SelectTab(ns.db.optionsTab or O.tab)
    O.Refresh()
    if ns.modules.RotationEditor and ns.modules.RotationEditor.frame then ns.modules.RotationEditor.Refresh() end
end
O.Attach = attach

function O.Open()
    if not window then
        window = W.Panel(UIParent, "NightbladeOptionsWindow")
        window:SetSize(WIDTH + 2, HEIGHT)
        window:SetPoint("CENTER")
        window:SetFrameStrata("DIALOG")
        -- Dark gradient with a hairline border (mockup .win).
        if not W.Gradient(window.bg, { 0.078, 0.090, 0.114 }, { 0.047, 0.055, 0.071 }) then
            window.bg:SetVertexColor(W.PANEL[1], W.PANEL[2], W.PANEL[3], W.PANEL[4])
        end
        C.BorderColor(window, HAIR[1], HAIR[2], HAIR[3], 0.6)
        Call(window.SetMovable, window, true)
        Call(window.EnableMouse, window, true)
        Call(window.SetClampedToScreen, window, true)
        Call(window.RegisterForDrag, window, "LeftButton")
        window:SetScript("OnDragStart", function(self) Call(self.StartMoving, self) end)
        window:SetScript("OnDragStop", function(self) Call(self.StopMovingOrSizing, self) end)
        window.close = W.Button(window, "×", 26, 24, function() window:Hide() end)
        window:SetScript("OnHide", function() W.ClosePopup() end)
        window.close:SetPoint("TOPRIGHT", -8, -8)
        -- Escape closes it.
        if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "NightbladeOptionsWindow") end
        O.window = window
    end
    attach(window)
    window:Show()
    return window
end

function O.Toggle()
    if window and window:IsShown() then window:Hide() return false end
    O.Open()
    return true
end

-- The game's options: a canvas that borrows the content while shown.
function O.Register()
    if O.category or O.legacy then return end
    local canvas = CreateFrame("Frame", "NightbladeOptionsCanvas")
    canvas.name = "Nightblade"
    canvas:SetScript("OnShow", function(self)
        if window then window:Hide() end
        attach(self)
    end)
    canvas:SetScript("OnHide", function() W.ClosePopup() end)
    O.canvas = canvas
    if Settings and type(Settings.RegisterCanvasLayoutCategory) == "function" then
        local ok, cat = pcall(Settings.RegisterCanvasLayoutCategory, canvas, "Nightblade")
        if ok and cat then
            pcall(Settings.RegisterAddOnCategory, cat)
            O.category = cat
            return
        end
    end
    if type(InterfaceOptions_AddCategory) == "function" and pcall(InterfaceOptions_AddCategory, canvas) then
        O.legacy = true
    end
end

ns.On("PLAYER_LOGIN", function()
    O.langLoaded = O.langLoaded or (ns.db and ns.db.lang) or "en"    -- the language the frames are built in
    if ns.isRogue then O.Register() end
end)
ns.Listen("SPELLS_RESOLVED", function() if content and content:IsVisible() then O.Refresh() end end)
-- Combat ends: deferred changes have been applied.
ns.On("PLAYER_REGEN_ENABLED", function()
    if content and content:IsVisible() and status and status:GetText() == L[DEFERRED] then
        say(L["Applied."])
    end
end)
