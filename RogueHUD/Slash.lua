-- /rhud: settings from the chat (French).
local ADDON, ns = ...
local Print = ns.Print

local LEVEL_NAMES = { lancer = "à lancer", savoir = "à savoir", off = "désactivé" }

-- Applies one feature through its ns.Apply entry point and says so.
local function apply(what, fn)
    if not ns.built then
        Print(what .. " enregistré ; appliqué une fois le bloc construit.")
        return
    end
    if fn() then Print(what .. " appliqué.") else Print(what .. " enregistré ; appliqué à la fin du combat.") end
end
local function relayout(what) apply(what, ns.Apply.layout) end

local function findSpell(word)
    word = word and word:lower()
    if not word or word == "" then return nil end
    for key, s in pairs(ns.SPELLS) do
        if s.aliases then
            for _, a in ipairs(s.aliases) do
                if a == word then return key end
            end
        end
    end
end

local function spellLabel(key)
    local s = ns.SPELLS[key]
    return ns.SpellName(s.known or s.ids[1]) or key
end

local function help()
    Print("commandes :")
    Print("/rhud : fenêtre de réglages ; /rhud aide : cette liste")
    Print("/rhud edition : déplacer les éléments (hors combat)")
    Print("/rhud rotation on|off|suivante|<nom> : mode rotation")
    Print("/rhud habillage satin|lame|braise : finition des barres")
    Print("/rhud hauteur 20 à 40 : hauteur des barres de vie")
    Print("/rhud incantation : barre d'incantation du joueur dans le bloc (oui / non)")
    Print("/rhud largeur 250|300|340 : largeur des colonnes joueur et cible")
    Print("/rhud conseils rappels|aucun|rotation : case centrale et rappels")
    Print("/rhud echelle 0.5 à 2 : taille du bloc")
    Print("/rhud position <x> <y> | /rhud position reset : place du bloc ; reset remet aussi tous les éléments")
    Print("/rhud blizzard : masquer / réafficher les cadres joueur et cible de Blizzard")
    Print("/rhud rappel <sort> lancer|savoir|off : niveau de rappel d'un sort (sans argument : la liste)")
    Print("/rhud interruption on|off|case|dessus : alerte d'interruption, et sa place (dans la case ou au-dessus)")
    Print("/rhud test [elite|rare] : aperçu de 10 secondes (hors combat)")
    Print("/rhud diag : résumé du diagnostic automatique (détail dans RogueHUDDB.diag après /reload)")
end

local function listReminders()
    Print("rappels :")
    for _, key in ipairs(ns.COOLDOWN_ORDER) do
        local s = ns.SPELLS[key]
        local known = s.known and "" or " (non appris)"
        Print(string.format("  %s [%s] : %s%s", spellLabel(key), s.aliases[1], LEVEL_NAMES[ns.db.reminders[key]] or "désactivé", known))
    end
end

local commands = {}

function commands.habillage(arg)
    local B = ns.modules.Bars
    if not (arg and B.SKINS[arg]) then
        Print("habillage : satin, lame ou braise (actuel : " .. B.Skin() .. ").")
        return
    end
    ns.db.skin = arg
    apply("habillage « " .. arg .. " »", ns.Apply.skin)
end
-- 0.1 name, kept as an alias.
commands.style = function(arg)
    if arg and ns.modules.Bars.SKINS[arg] then return commands.habillage(arg) end
    Print("« style » est remplacé par /rhud habillage satin|lame|braise.")
end

function commands.hauteur(arg)
    local n = tonumber(arg)
    if not n or n < 20 or n > 40 then
        Print("hauteur : un nombre entre 20 et 40 (actuelle : " .. ns.db.barHeight .. ").")
        return
    end
    ns.db.barHeight = math.floor(n + 0.5)
    relayout("hauteur " .. ns.db.barHeight)
end

function commands.incantation()
    ns.db.playerCast = not (ns.db.playerCast ~= false)
    if ns.db.playerCast then
        apply("barre d'incantation dans le bloc", ns.Apply.playerCast)
    else
        apply("barre d'incantation du bloc retirée", ns.Apply.playerCast)
        if ns.modules.PlayerCast.blizzard == "parked" then
            Print("la barre d'incantation de Blizzard revient après un /reload.")
        else
            Print("la barre d'incantation de Blizzard est rendue (sinon : /reload).")
        end
    end
end

function commands.largeur(arg)
    local n = tonumber(arg)
    if n ~= 250 and n ~= 300 and n ~= 340 then
        Print("largeur : 250, 300 ou 340 (actuelle : " .. ns.db.width .. ").")
        return
    end
    ns.db.width = n
    relayout("largeur " .. n)
end

function commands.conseils(arg)
    if arg ~= "rappels" and arg ~= "aucun" and arg ~= "rotation" then
        Print("conseils : rappels, aucun ou rotation (actuel : " .. ns.db.advice .. ").")
        return
    end
    ns.db.advice = arg
    if arg == "rotation" then
        Print("le mode rotation n'existe pas encore en 0.1 : il se comporte comme « rappels ».")
    end
    relayout("conseils « " .. arg .. " »")
end

function commands.echelle(arg)
    local n = tonumber(arg and arg:gsub(",", "."))
    if not n or n < 0.5 or n > 2 then
        Print("échelle : un nombre entre 0.5 et 2 (actuelle : " .. ns.db.scale .. ").")
        return
    end
    ns.db.scale = n
    relayout("échelle " .. n)
end

function commands.position(arg, rest)
    if arg == "reset" then
        apply("positions par défaut", ns.ResetPositions)
        return
    end
    local x, y = tonumber(arg), tonumber(rest and rest:match("^%S+"))
    if not x or not y then
        Print(string.format("position : /rhud position <x> <y> (actuelle : %d %d) ou /rhud position reset.", ns.db.x, ns.db.y))
        return
    end
    ns.db.x, ns.db.y = math.floor(x + 0.5), math.floor(y + 0.5)
    relayout("position")
end
commands.reset = function() commands.position("reset") end

function commands.blizzard()
    local db = ns.db
    db.hideBlizzard = not db.hideBlizzard
    if db.hideBlizzard then
        if ns.built then
            ns.modules.Console.HideBlizzard()
            if ns.InCombat() then
                Print("cadres Blizzard : masqués à la fin du combat.")
            else
                Print("cadres Blizzard masqués.")
            end
        else
            Print("cadres Blizzard : seront masqués une fois le bloc construit.")
        end
    else
        Print("cadres Blizzard : rechargez l'interface (/reload) pour les réafficher.")
    end
end

function commands.rappel(arg, rest)
    if not arg or arg == "" then listReminders() return end
    local key = findSpell(arg)
    if not key or not ns.db.reminders[key] then
        Print("sort inconnu : " .. arg .. ". Tapez /rhud rappel pour la liste.")
        return
    end
    local lv = rest and rest:match("^%S+")
    lv = lv and lv:lower()
    if lv ~= "lancer" and lv ~= "savoir" and lv ~= "off" then
        Print("niveau : lancer, savoir ou off.")
        return
    end
    if key == "kick" and lv == "lancer" then      -- old meaning: the interrupt alert
        ns.db.interruptAlert = true
        lv = "savoir"
        Print("alerte d'interruption activée (voir /rhud interruption).")
    end
    ns.db.reminders[key] = lv
    Print(string.format("%s : %s.", spellLabel(key), LEVEL_NAMES[lv]))
end

function commands.interruption(arg)
    if arg == "on" or arg == "off" then
        ns.db.interruptAlert = arg == "on"
    elseif arg == "case" or arg == "dessus" then
        ns.db.interruptPlace = arg
    elseif arg and arg ~= "" then
        Print("interruption : on, off, case ou dessus.")
        return
    end
    Print(string.format("alerte d'interruption : %s, %s.", ns.db.interruptAlert ~= false and "activée" or "désactivée",
        ns.db.interruptPlace == "case" and "dans la case" or "au-dessus de la case"))
    if ns.built then ns.modules.Reminders.UpdateSlot() end
end

function commands.test(arg)
    if not ns.built then Print("le bloc n'est pas construit.") return end
    if ns.InCombat() then Print("test indisponible en combat.") return end
    local rank = (arg == "elite" or arg == "élite") and "elite" or (arg == "rare" and "rare" or nil)
    ns.modules.Console.SetTest(true, rank)
    ns.modules.Reminders.SetTest(true)
    ns.modules.CastBar.SetTest(true)
    ns.modules.Reminders.SetBubbleTest(true)
    ns.modules.Poisons.SetTest(true)
    ns.modules.Lockpick.SetTest(true)
    ns.modules.HealOverlay.SetTest(true)
    ns.modules.Shields.SetTest(true)
    ns.modules.RotationUI.SetTest(true)
    ns.modules.Kill.SetTest(true, 1)
    if C_Timer and C_Timer.After then
        C_Timer.After(10, function()
            if ns.modules.Edit.active then return end
            ns.modules.Reminders.SetBubbleTest(false)
            ns.modules.Poisons.SetTest(false)
            ns.modules.Lockpick.SetTest(false)
            ns.modules.HealOverlay.SetTest(false)
            ns.modules.Shields.SetTest(false)
            ns.modules.RotationUI.SetTest(false)
            ns.modules.Kill.SetTest(false)
            ns.modules.Reminders.UpdateSlot()
        end)
        -- Mise à mort: bleeds, bleeds killing, execute, in turn.
        C_Timer.After(3.3, function() if ns.modules.Kill.testing then ns.modules.Kill.SetTest(true, 2) end end)
        C_Timer.After(6.6, function() if ns.modules.Kill.testing then ns.modules.Kill.SetTest(true, 3) end end)
    end
    Print("aperçu pendant 10 secondes. " .. ns.modules.Auras.Describe() .. ", barre d'incantation : " .. ns.modules.CastBar.Timing() .. ".")
end

-- /rhud rotation on | off | suivante | <nom>
function commands.rotation(arg, rest)
    local Rot = ns.modules.Rotation
    if not Rot.db then return end
    local word = arg and (arg .. (rest and rest ~= "" and (" " .. rest) or "")) or nil
    if not word or word == "" then
        local names = {}
        for i, r in ipairs(Rot.db.list) do names[i] = (i == Rot.db.active and "[" .. r.name .. "]" or r.name) end
        Print("rotation : " .. (Rot.db.enabled and "activée" or "coupée") .. " : " .. table.concat(names, ", ")
            .. ". Choix automatique : " .. (Rot.db.autoPick and "oui" or "non")
            .. ". /rhud rotation on|off|suivante|<nom>|auto on|auto off")
        return
    end
    if word == "auto on" then ns.modules.RotationAuto.SetEnabled(true)
    elseif word == "auto off" then ns.modules.RotationAuto.SetEnabled(false)
    elseif word == "auto" then ns.modules.RotationAuto.Toggle()
    elseif word == "on" then Rot.SetEnabled(true)
    elseif word == "off" then Rot.SetEnabled(false)
    elseif word == "suivante" or word == "next" then Rot.NextRotation()
    else
        local i = Rot.Find(word)
        if i then Rot.SetActive(i) else Print("rotation inconnue : " .. word) return end
    end
    ns.modules.RotationUI.Label()
end

function commands.edition()
    ns.modules.Edit.Toggle()
end
commands["édition"] = commands.edition
function commands.reglages() ns.modules.Options.Open() end

function commands.diag()
    ns.Diag.Summary()
end

commands.aide = help
commands.help = help

SLASH_ROGUEHUD1 = "/rhud"
SlashCmdList.ROGUEHUD = function(msg)
    ns.lastSlash = GetTime()          -- Diag.lua: time since the last /rhud in each blocked-action entry
    if not ns.db then return end
    if not ns.isRogue then
        Print("RogueHUD ne fonctionne que pour un voleur.")
        return
    end
    msg = type(msg) == "string" and msg or ""
    local cmd, arg, rest = msg:match("^%s*(%S*)%s*(%S*)%s*(.-)%s*$")
    cmd = (cmd or ""):lower()
    if cmd == "échelle" then cmd = "echelle" end
    if cmd == "" then ns.modules.Options.Open() return end
    local fn = commands[cmd]
    if not fn then help() return end
    fn(arg ~= "" and arg:lower() or nil, rest)
end

-- Test display ends early if combat starts.
ns.On("PLAYER_REGEN_DISABLED", function()
    if not ns.built then return end
    if ns.modules.Console.testUntil then
        ns.modules.Console.SetTest(false)
        ns.modules.Reminders.SetTest(false)
        ns.modules.CastBar.SetTest(false)
        ns.modules.Reminders.SetBubbleTest(false)
        ns.modules.Poisons.SetTest(false)
        ns.modules.Lockpick.SetTest(false)
        ns.modules.HealOverlay.SetTest(false)
        ns.modules.Shields.SetTest(false)
        ns.modules.RotationUI.SetTest(false)
        ns.modules.Kill.SetTest(false)
    end
end)
