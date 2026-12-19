-- Settings window. One content frame, shown either in our own window
-- (/rhud, minimap button: works in combat, it is our frame) or inside the
-- game's options (Settings.RegisterCanvasLayoutCategory + RegisterAddOnCategory
-- on this client; InterfaceOptions_AddCategory on older ones). Every control
-- writes ns.db and calls an ns.Apply entry point; a change made in combat is
-- applied when combat ends and the status line says so.
local ADDON, ns = ...
local O = {}
ns.modules.Options = O

local Call, Bool = ns.Call, ns.Bool
local C = ns.modules.Console
local W = ns.modules.Widgets
local COL = C.COLORS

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

-- Its own kill marks (our « Mise à mort » replaces them): DoTInfo's skull
-- (showSkull) and execute icon (execShow), CastPrediction's kill icon
-- (showKillIcon). Only on the user's click; the previous values are kept
-- in RogueHUDDB.doesItDieMarks and put back by « Restaurer ».
DID.MARKS = { { "dot", "showSkull", "tête de mort" }, { "dot", "execShow", "exécution" }, { "cast", "showKillIcon", "mise à mort (incantation)" } }
function DID.Hide()
    if not DID.Loaded() then return false, "absent" end
    local cast, dot = DID.Tables()
    if not cast then return false, "absent" end
    local t = { dot = dot, cast = cast }
    if type(RogueHUDDB.doesItDieMarks) ~= "table" then
        local b = {}
        for _, m in ipairs(DID.MARKS) do b[m[2]] = t[m[1]][m[2]] end
        RogueHUDDB.doesItDieMarks = b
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
    local b = RogueHUDDB.doesItDieMarks
    if type(b) == "table" then
        for _, m in ipairs(DID.MARKS) do
            local v = b[m[2]]
            if v == nil then v = true end         -- its own default
            t[m[1]][m[2]] = v
        end
        RogueHUDDB.doesItDieMarks = nil
        done = true
    end
    local old = RogueHUDDB.doesItDieBackup      -- 0.3 "Adapter" sizes
    if type(old) == "table" then
        dot.skullSize, dot.execSize, cast.killIconSize = old.skullSize, old.execSize, old.killIconSize
        RogueHUDDB.doesItDieBackup = nil
        done = true
    end
    if not done then return false, "nobackup" end
    return true
end
-- "tête de mort : affichée, exécution : masquée, ..."
function DID.Status()
    if not DID.Loaded() then return "DoesItDie n'est pas chargé." end
    local cast, dot = DID.Tables()
    if not cast then return "" end
    local t = { dot = dot, cast = cast }
    local parts = {}
    for _, m in ipairs(DID.MARKS) do
        parts[#parts + 1] = m[3] .. " : " .. (t[m[1]][m[2]] == false and "masquée" or "affichée")
    end
    return "Marques de DoesItDie : " .. table.concat(parts, ", ") .. "."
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

-- Runs an apply entry point and reports.
local function applied(fn)
    local now = true
    if fn then now = fn() end
    if now == false and ns.InCombat() then
        say("Enregistré ; appliqué à la fin du combat.", COL.gold)
    else
        say("Appliqué.")
    end
end
O.Applied = applied

---------------------------------------------------------------------------
-- Content
---------------------------------------------------------------------------
local PAD, WIDTH = 16, 560
local y = 0
local function place(widget, height, x)
    widget:SetPoint("TOPLEFT", content, "TOPLEFT", x or PAD, -y)
    y = y + (height or 26)
end
local function header(text)
    y = y + 10
    place(W.Header(content, text), 24)
end
O.ctl = {}
local function labelled(text, widget, height, key)
    if key then O.ctl[key] = widget end
    local l = W.Label(content, text)
    l:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -(y + 4))
    widget:SetPoint("TOPLEFT", content, "TOPLEFT", PAD + 190, -y)
    y = y + (height or 28)
    controls[#controls + 1] = widget
    return widget
end

local LEVELS = { { "lancer", "À lancer" }, { "savoir", "À savoir" }, { "off", "Désactivé" } }

local function build()
    content = CreateFrame("Frame", "RogueHUDOptionsContent", UIParent)
    content:SetSize(WIDTH, 1100)
    y = 12
    local title = W.Label(content, "RogueHUD " .. ns.VERSION, 18, COL.gold)
    place(title, 30)

    header("Apparence")
    labelled("Habillage des barres", W.Choice(content, { { "satin", "Satin" }, { "lame", "Lame" }, { "braise", "Braise" } }, 90,
        function() return ns.modules.Bars.Skin() end,
        function(v) ns.db.skin = v applied(ns.Apply.skin) end), nil, "skin")
    labelled("Largeur des colonnes", W.Choice(content, { { 250, "250" }, { 300, "300" }, { 340, "340" } }, 60,
        function() return ns.db.width end,
        function(v) ns.db.width = v applied(ns.Apply.layout) end), nil, "width")
    labelled("Hauteur des barres de vie", W.Stepper(content, 20, 40, 1, "%d px",
        function() return ns.db.barHeight end,
        function(v) ns.db.barHeight = v applied(ns.Apply.layout) end), nil, "height")
    labelled("Échelle", W.Stepper(content, 0.5, 2, 0.05, "%.2f",
        function() return ns.db.scale end,
        function(v) ns.db.scale = v applied(ns.Apply.layout) end), nil, "scale")
    local combo = W.Check(content, "Couleurs des points de combo (4 et 5)",
        function() return ns.db.comboColors ~= false end,
        function(v) ns.db.comboColors = v and true or false applied() end)
    place(combo, 26) controls[#controls + 1] = combo
    O.ctl.combo = combo
    local orn = W.Check(content, "Ornement doré des cibles élites et rares",
        function() return ns.db.ornament ~= false end,
        function(v) ns.db.ornament = v and true or false applied(ns.Apply.ornament) end)
    place(orn, 26) controls[#controls + 1] = orn
    O.ctl.ornament = orn
    O.ctl.heal = W.Check(content, "Soins à venir sur ma barre de vie (bandage, nourriture, soins)",
        function() return ns.db.healOverlay ~= false end,
        function(v) ns.db.healOverlay = v and true or false applied(ns.Apply.healOverlay) end)
    place(O.ctl.heal, 26) controls[#controls + 1] = O.ctl.heal
    -- Barres: absorb shields on the player and target bars.
    O.ctl.shields = W.Check(content, "Boucliers d'absorption sur les barres de vie (joueur et cible)",
        function() return ns.db.shields ~= false end,
        function(v) ns.db.shields = v and true or false applied(ns.Apply.shields) end)
    place(O.ctl.shields, 26) controls[#controls + 1] = O.ctl.shields
    O.ctl.shieldsNumber = W.Check(content, "Montant du bouclier au milieu de la barre",
        function() return ns.db.shieldsNumber ~= false end,
        function(v) ns.db.shieldsNumber = v and true or false applied(ns.Apply.shields) end)
    place(O.ctl.shieldsNumber, 26, 32) controls[#controls + 1] = O.ctl.shieldsNumber

    header("Conseils")
    labelled("Case centrale", W.Choice(content, { { "rappels", "Rappels" }, { "aucun", "Aucun" } }, 90,
        function() return ns.db.advice == "aucun" and "aucun" or "rappels" end,
        function(v) ns.db.advice = v applied(ns.Apply.layout) end), nil, "advice")
    O.spellRows = {}
    O.ROW_KEYS = {}
    for _, key in ipairs(ns.COOLDOWN_ORDER) do
        if key ~= "kick" then O.ROW_KEYS[#O.ROW_KEYS + 1] = key end   -- Kick: see "Alerte d'interruption"
    end
    O.ROW_KEYS[#O.ROW_KEYS + 1] = "garrote"       -- Garrote after Ghostly Strike
    for _, key in ipairs(O.ROW_KEYS) do
        local row = CreateFrame("Frame", nil, content)
        row:SetSize(WIDTH - PAD * 2, 26)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(20, 20)
        row.icon:SetPoint("LEFT")
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.name = W.Label(row, "")
        row.name:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
        row.choice = W.Choice(row, LEVELS, 90,
            function() return ns.db.reminders[key] or "off" end,
            function(v) ns.db.reminders[key] = v applied() end)
        row.choice:SetPoint("LEFT", row, "LEFT", 190, 0)
        row.key = key
        O.spellRows[key] = row
        controls[#controls + 1] = row.choice
    end
    -- Garrote's window, under its row (placed by O.Refresh).
    O.garroteWindow = CreateFrame("Frame", nil, content)
    O.garroteWindow:SetSize(WIDTH - PAD * 2, 26)
    O.garroteWindow.label = W.Label(O.garroteWindow, "Fenêtre après Frappe fantomatique", 11, COL.mute)
    O.garroteWindow.label:SetPoint("LEFT", O.garroteWindow, "LEFT", 28, 0)
    O.ctl.garroteWindow = W.Stepper(O.garroteWindow, 3, 15, 1, "%d s",
        function() return ns.db.garroteWindow end,
        function(v) ns.db.garroteWindow = v ns.db.garroteWindowSet = true applied() end)
    O.ctl.garroteWindow:SetPoint("LEFT", O.garroteWindow, "LEFT", 190, 0)
    controls[#controls + 1] = O.ctl.garroteWindow
    O.spellTop = y
    y = y + (#O.ROW_KEYS + 1) * 28

    -- The interrupt alert: its own switch and place, apart from the reminders.
    header("Alerte d'interruption")
    local function slotNow() ns.modules.Reminders.UpdateSlot() return true end
    labelled("Pendant une incantation ennemie", W.Choice(content, { { true, "Activée" }, { false, "Désactivée" } }, 140,
        function() return ns.db.interruptAlert ~= false end,
        function(v) ns.db.interruptAlert = v applied(slotNow) end), nil, "interruptAlert")
    labelled("Emplacement", W.Choice(content, { { "dessus", "Au-dessus de la case" }, { "case", "Dans la case" } }, 140,
        function() return ns.db.interruptPlace == "case" and "case" or "dessus" end,
        function(v) ns.db.interruptPlace = v applied(slotNow) end), nil, "interruptPlace")
    O.interruptNote = W.Label(content, "", 11, COL.mute)
    place(O.interruptNote, 22)
    O.ctl.kickPop = W.Check(content, "Signaler le retour du Coup de pied (petite icône « PRÊT »)",
        function() return (ns.db.reminders.kick or "off") ~= "off" end,
        function(v) ns.db.reminders.kick = v and "savoir" or "off" applied() end)
    place(O.ctl.kickPop, 26) controls[#controls + 1] = O.ctl.kickPop

    header("Cadres")
    O.blizzard = W.Check(content, "Masquer les cadres Blizzard joueur et cible",
        function() return ns.db.hideBlizzard end,
        function(v)
            ns.db.hideBlizzard = v and true or false
            if v then applied(ns.Apply.blizzard) else say("Rechargez l'interface (/reload) pour réafficher les cadres Blizzard.", COL.gold) end
        end)
    place(O.blizzard, 26) controls[#controls + 1] = O.blizzard
    O.castCheck = W.Check(content, "Barre d'incantation du joueur dans le bloc",
        function() return ns.db.playerCast ~= false end,
        function(v) ns.db.playerCast = v and true or false applied(ns.Apply.playerCast) end)
    place(O.castCheck, 26) controls[#controls + 1] = O.castCheck
    O.minimapCheck = W.Check(content, "Bouton de la minicarte",
        function() return not (ns.db.minimap and ns.db.minimap.hide) end,
        function(v) ns.db.minimap.hide = not v applied(ns.Apply.minimap) end)
    place(O.minimapCheck, 26) controls[#controls + 1] = O.minimapCheck

    -- Gamepad bars drawn in our style (Pad.lua): a mirror, the originals keep the input.
    header("Barres manette")
    local function gpNow() local ok = ns.Apply.gamepad() O.Refresh() return ok end
    O.ctl.gpSections = W.Check(content, "Barre des gâchettes dans notre style",
        function() return ns.db.gp.sections == true end,
        function(v) ns.db.gp.sections = v and true or false applied(gpNow) end)
    O.ctl.gpSections:SetWidth(WIDTH - PAD * 2)
    place(O.ctl.gpSections, 26) controls[#controls + 1] = O.ctl.gpSections
    O.ctl.gpPaddles = W.Check(content, "Palettes dans notre style",
        function() return ns.db.gp.paddles == true end,
        function(v) ns.db.gp.paddles = v and true or false applied(gpNow) end)
    place(O.ctl.gpPaddles, 26) controls[#controls + 1] = O.ctl.gpPaddles
    labelled("Style", W.Choice(content, { { "filet", "Filet" }, { "ecrin", "Écrin" }, { "galet", "Galet" } }, 90,
        function() return ns.db.gp.style end,
        function(v) ns.db.gp.style = v applied(gpNow) end), nil, "gpStyle")
    labelled("Opacité des sections au repos", W.Stepper(content, 0.1, 1, 0.01, "%.2f",
        function() return ns.db.gp.inactive end,
        function(v) ns.db.gp.inactive = v applied(gpNow) end), nil, "gpInactive")
    O.ctl.gpQuiet = W.Check(content, "Hors combat et sans cible hostile : barres discrètes (65 %)",
        function() return ns.db.gp.quiet ~= false end,
        function(v) ns.db.gp.quiet = v and true or false applied(gpNow) end)
    O.ctl.gpQuiet:SetWidth(WIDTH - PAD * 2)
    place(O.ctl.gpQuiet, 26) controls[#controls + 1] = O.ctl.gpQuiet
    O.ctl.gpFreeDrag = W.Check(content, "Déplacer les sorts sans Maj (même si les barres du jeu sont verrouillées)",
        function() return ns.db.gp.freeDrag == true end,
        function(v) ns.db.gp.freeDrag = v and true or false end)
    O.ctl.gpFreeDrag:SetWidth(WIDTH - PAD * 2)
    place(O.ctl.gpFreeDrag, 26) controls[#controls + 1] = O.ctl.gpFreeDrag
    O.gpStatus = W.Label(content, "", 11, COL.mute)
    O.gpStatus:SetWidth(WIDTH - PAD * 2)
    Call(O.gpStatus.SetWordWrap, O.gpStatus, true)
    place(O.gpStatus, 34)
    -- Embedded Backhand (Backhand/_Guard.lua): read once per load, so a change needs a /reload.
    O.ctl.gpEmbed = W.Check(content, "Palettes gérées par RogueHUD (Backhand intégré) — après /reload",
        function() return ns.db.gp.embedBackhand ~= false end,
        function(v)
            ns.db.gp.embedBackhand = v and true or false
            say("Rechargez l'interface (/reload) pour appliquer.", COL.gold)
        end)
    O.ctl.gpEmbed:SetWidth(WIDTH - PAD * 2)
    place(O.ctl.gpEmbed, 26) controls[#controls + 1] = O.ctl.gpEmbed
    O.bhStatus = W.Label(content, "", 11, COL.mute)
    O.bhStatus:SetWidth(WIDTH - PAD * 2)
    Call(O.bhStatus.SetWordWrap, O.bhStatus, true)
    place(O.bhStatus, 46)

    header("Utilitaires")
    O.ctl.poisons = W.Check(content, "Poisons des armes (clic : appliquer le dernier poison)",
        function() return ns.db.poisonsWidget ~= false end,
        function(v) ns.db.poisonsWidget = v and true or false applied(ns.Apply.utilities) end)
    place(O.ctl.poisons, 26) controls[#controls + 1] = O.ctl.poisons
    O.ctl.lockpick = W.Check(content, "Crochetage rapide des coffres",
        function() return ns.db.lockpick ~= false end,
        function(v) ns.db.lockpick = v and true or false applied(ns.Apply.utilities) end)
    place(O.ctl.lockpick, 26) controls[#controls + 1] = O.ctl.lockpick
    O.ctl.autoOpen = W.Check(content, "Ouvrir et vider automatiquement après crochetage",
        function() return ns.db.lockpickAutoOpen ~= false end,
        function(v) ns.db.lockpickAutoOpen = v and true or false applied() end)
    place(O.ctl.autoOpen, 26, 32) controls[#controls + 1] = O.ctl.autoOpen
    O.ctl.bagGuard = W.Check(content, "Manette : ne pas ouvrir les sacs pendant ces clics",
        function() return ns.db.bagGuard ~= false end,
        function(v) ns.db.bagGuard = v and true or false applied() end)
    place(O.ctl.bagGuard, 26) controls[#controls + 1] = O.ctl.bagGuard

    header("Positions")
    O.editButton = W.Button(content, "Mode édition", 150, 24, function()
        if ns.modules.Edit.Toggle(true) then
            if window then window:Hide() end
            Call(HideUIPanel, SettingsPanel)
        else
            say("Mode édition indisponible en combat.", COL.gold)
        end
    end)
    place(O.editButton, 0)
    O.resetButton = W.Button(content, "Réinitialiser les positions", 190, 24, function() applied(ns.ResetPositions) end)
    place(O.resetButton, 32, PAD + 160)

    header("Outils")
    O.previewRank = "normal"
    local rank = W.Choice(content, { { "normal", "Normal" }, { "elite", "Élite" }, { "rare", "Rare" } }, 70,
        function() return O.previewRank end, function(v) O.previewRank = v end)
    O.previewButton = W.Button(content, "Aperçu", 100, 22, function()
        if ns.InCombat() then say("Aperçu indisponible en combat.", COL.gold) return end
        SlashCmdList.ROGUEHUD("test " .. (O.previewRank == "normal" and "" or O.previewRank))
    end)
    place(O.previewButton, 0)
    place(rank, 30, PAD + 110)
    controls[#controls + 1] = rank
    O.diagButton = W.Button(content, "Diagnostic", 100, 22, function() ns.Diag.Summary() say("Résumé écrit dans la discussion.") end)
    place(O.diagButton, 32)

    -- « Mise à mort »: our own kill markers on the target.
    header("Mise à mort")
    local kills = {
        { "killSlice", "Tranche des saignements sur la barre de la cible" },
        { "killSkull", "Tête de mort quand les saignements vont tuer" },
        { "killExec", "Repère d'Éviscération sur la barre (trait, et son nom quand elle tue)" },
        { "killSuggest", "Suggérer Éviscération quand elle tue" },
    }
    for _, k in ipairs(kills) do
        local c = W.Check(content, k[2], function() return ns.db[k[1]] ~= false end,
            function(v) ns.db[k[1]] = v and true or false applied(ns.Apply.kill) end)
        c:SetWidth(WIDTH - PAD * 2)
        place(c, 24) controls[#controls + 1] = c
        O.ctl[k[1]] = c
    end
    labelled("Taille des marques", W.Stepper(content, 14, 40, 1, "%d px",
        function() return ns.db.killSize end,
        function(v) ns.db.killSize = v applied(ns.Apply.kill) end), nil, "killSize")
    -- Two margins: the bleeds and a learned Eviscerate are at DoesItDie's
    -- level (its API, or ours with its method); an Eviscerate taken from
    -- its bare description is rougher.
    labelled("Marge (description seule)", W.Stepper(content, 0, 30, 1, "%d %%",
        function() return ns.db.killMargin end,
        function(v) ns.db.killMargin = v applied(ns.Apply.kill) end), nil, "killMargin")
    labelled("Marge (niveau DoesItDie)", W.Stepper(content, 0, 30, 1, "%d %%",
        function() return ns.db.killMarginMeasured end,
        function(v) ns.db.killMarginMeasured = v applied(ns.Apply.kill) end), nil, "killMarginMeasured")
    O.ctl.killOwn = W.Check(content, "Utiliser nos propres chiffres même si DoesItDie est là",
        function() return ns.db.killOwnNumbers == true end,
        function(v) ns.db.killOwnNumbers = v and true or false applied(ns.Apply.kill) O.Refresh() end)
    place(O.ctl.killOwn, 26) controls[#controls + 1] = O.ctl.killOwn
    O.killSource = W.Label(content, "", 11, COL.mute)
    place(O.killSource, 22)
    O.killParity = W.Label(content, "", 11, COL.mute)
    place(O.killParity, 22)
    O.killReset = W.Button(content, "Réinitialiser les mesures", 190, 22, function()
        ns.modules.Kill.ResetMeasures()
        say("Mesures effacées (Éviscération et écart avec DoesItDie) : retour aux descriptions jusqu'aux prochains combats.")
        O.Refresh()
    end)
    place(O.killReset, 30)

    -- DoesItDie's own marks, only when UsefulPlatesAndTooltips is loaded.
    O.didTop = y
    O.did = CreateFrame("Frame", nil, content)
    O.did:SetSize(WIDTH - PAD * 2, 90)
    O.did:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -y)
    O.did.title = W.Label(O.did, "DoesItDie : ses propres marques", 12, COL.gold)
    O.did.title:SetPoint("TOPLEFT")
    O.did.text = W.Label(O.did, "", 11, COL.mute)
    O.did.text:SetPoint("TOPLEFT", 0, -18)
    O.did.hide = W.Button(O.did, "Masquer les marques de DoesItDie", 220, 22, function() O.HideDoesItDie() end)
    O.did.hide:SetPoint("TOPLEFT", 0, -38)
    O.did.restore = W.Button(O.did, "Restaurer", 100, 22, function() O.RestoreDoesItDie() end)
    O.did.restore:SetPoint("TOPLEFT", 228, -38)
    O.did.reload = W.Button(O.did, "Recharger l'interface", 160, 22, function() Call(ReloadUI) end)
    O.did.reload:SetPoint("TOPLEFT", 336, -38)
    O.did.reload:Hide()
    y = y + 96

    status = W.Label(content, "", 11, COL.mute)
    status:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -y)
    O.status = status
    y = y + 24
    -- Rotation editor (its height changes with the steps).
    local RE = ns.modules.RotationEditor
    if RE then
        local top = y + 6
        RE.onResize = function(h)
            content:SetHeight(top + h + 16)
            if O.host and O.host.scrollChild then O.host.scrollChild:SetHeight(top + h + 16) end
        end
        RE.Build(content, PAD, top, WIDTH - PAD * 2)
        O.rotation = RE.frame
    else
        content:SetHeight(y)
    end
end

function O.HideDoesItDie()
    local ok, why = DID.Hide()
    if not ok then say(why == "absent" and "DoesItDie n'est pas chargé." or "Impossible.", COL.gold) return false end
    say("Marques de DoesItDie masquées. Rechargez l'interface pour être sûr du résultat.", COL.gold)
    O.did.text:SetText(DID.Status())
    O.did.reload:Show()
    return true
end

function O.RestoreDoesItDie()
    local ok, why = DID.Restore()
    if not ok then
        say(why == "nobackup" and "Rien à restaurer." or "DoesItDie n'est pas chargé.", COL.gold)
        return false
    end
    say("Valeurs de DoesItDie restaurées. Rechargez l'interface.", COL.gold)
    O.did.text:SetText(DID.Status())
    O.did.reload:Show()
    return true
end

-- Re-reads every control and the spell list (known spells only).
function O.Refresh()
    if not content then return end
    for _, c in ipairs(controls) do if c.Refresh then c:Refresh() end end
    local ry = O.spellTop
    O.garroteWindow:Hide()
    for _, key in ipairs(O.ROW_KEYS) do
        local row, id = O.spellRows[key], ns.SPELLS[key].known
        if id then
            row.icon:SetTexture(ns.SpellTexture(id) or 134400)
            row.name:SetText(ns.SpellName(id) or key)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -ry)
            row:Show()
            ry = ry + 28
            if key == "garrote" then
                O.garroteWindow:ClearAllPoints()
                O.garroteWindow:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -ry)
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
        O.interruptNote:SetText(#names > 0 and ("Propose, dans l'ordre : " .. table.concat(names, ", sinon ") .. ".")
            or "Aucun sort d'interruption connu.")
    end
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
    content:SetParent(host.scrollChild or host)
    content:ClearAllPoints()
    content:SetPoint("TOPLEFT", host.scrollChild or host, "TOPLEFT", 0, 0)
    content:Show()
    O.host = host
    say("")
    O.Refresh()
    if ns.modules.RotationEditor and ns.modules.RotationEditor.frame then ns.modules.RotationEditor.Refresh() end
end
O.Attach = attach

local function scrollHost(parent)
    local sf = CreateFrame("ScrollFrame", nil, parent)
    sf:SetPoint("TOPLEFT", 1, -30)
    sf:SetPoint("BOTTOMRIGHT", -1, 1)
    local child = CreateFrame("Frame", nil, sf)
    child:SetSize(WIDTH, 1100)
    Call(sf.SetScrollChild, sf, child)
    Call(sf.EnableMouseWheel, sf, true)
    sf:SetScript("OnMouseWheel", function(self, delta)
        W.ClosePopup()
        local cur = ns.Num(Call(self.GetVerticalScroll, self)) or 0
        local max = ns.Num(Call(self.GetVerticalScrollRange, self)) or 0
        local v = cur - delta * 40
        if v < 0 then v = 0 elseif v > max then v = max end
        Call(self.SetVerticalScroll, self, v)
    end)
    parent.scrollChild = child
    return sf
end

function O.Open()
    if not window then
        window = W.Panel(UIParent, "RogueHUDOptionsWindow")
        window:SetSize(WIDTH + 2, 560)
        window:SetPoint("CENTER")
        window:SetFrameStrata("DIALOG")
        Call(window.SetMovable, window, true)
        Call(window.EnableMouse, window, true)
        Call(window.SetClampedToScreen, window, true)
        Call(window.RegisterForDrag, window, "LeftButton")
        window:SetScript("OnDragStart", function(self) Call(self.StartMoving, self) end)
        window:SetScript("OnDragStop", function(self) Call(self.StopMovingOrSizing, self) end)
        window.close = W.Button(window, "×", 24, 22, function() window:Hide() end)
        window:SetScript("OnHide", function() W.ClosePopup() end)
        window.close:SetPoint("TOPRIGHT", -4, -4)
        window.scroll = scrollHost(window)
        -- Escape closes it.
        if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "RogueHUDOptionsWindow") end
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
    local canvas = CreateFrame("Frame", "RogueHUDOptionsCanvas")
    canvas.name = "RogueHUD"
    scrollHost(canvas)
    canvas:SetScript("OnShow", function(self)
        if window then window:Hide() end
        attach(self)
    end)
    canvas:SetScript("OnHide", function() W.ClosePopup() end)
    O.canvas = canvas
    if Settings and type(Settings.RegisterCanvasLayoutCategory) == "function" then
        local ok, cat = pcall(Settings.RegisterCanvasLayoutCategory, canvas, "RogueHUD")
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

ns.On("PLAYER_LOGIN", function() if ns.isRogue then O.Register() end end)
ns.Listen("SPELLS_RESOLVED", function() if content and content:IsVisible() then O.Refresh() end end)
-- Combat ends: deferred changes have been applied.
ns.On("PLAYER_REGEN_ENABLED", function()
    if content and content:IsVisible() and status and status:GetText() == "Enregistré ; appliqué à la fin du combat." then
        say("Appliqué.")
    end
end)
