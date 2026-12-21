-- French texts for utilities, reminders, heal overlay, auras and core messages. English key = the text in the code.
local _, ns = ...
ns.AddLocale("fr", {
    -- Core: chat prefix, start-up messages, key binding names
    ["|cffe3bd5bNightblade|r: "] = "|cffe3bd5bNightblade|r : ",
    ["error while building the block; the Blizzard frames stay shown."] = "erreur à la construction du bloc ; les cadres Blizzard restent affichés.",
    ["in combat at load: the block will be built when combat ends."] = "en combat au chargement : le bloc sera construit à la fin du combat.",
    ["Apply the missing poison"] = "Appliquer le poison manquant",
    ["Poison: main hand (I)"] = "Poison : main droite (I)",
    ["Poison: off hand (II)"] = "Poison : main gauche (II)",
    ["Quick lockpick"] = "Crochetage rapide",

    -- Shared by the poison and lockpick tooltips
    ["Unavailable in combat."] = "Indisponible en combat.",

    -- Poisons
    ["Poison for the main hand"] = "Poison pour la main droite",
    ["Poison for the off hand"] = "Poison pour la main gauche",
    ["Main hand (I)"] = "Main droite (I)",
    ["Off hand (II)"] = "Main gauche (II)",
    ["Poison applied."] = "Poison appliqué.",
    ["Another temporary effect on the weapon (not a known poison)."] = "Autre effet temporaire sur l'arme (pas un poison connu).",
    ["Ending soon. Click: reapply."] = "Bientôt fini. Clic : réappliquer.",
    ["No poison. Click: apply %s."] = "Aucun poison. Clic : appliquer %s.",
    ["No poison. Click: choose a poison."] = "Aucun poison. Clic : choisir un poison.",
    ["No poison left in the bags."] = "Plus de poison dans les sacs.",
    ["Shift-click: apply anyway."] = "Maj-clic : appliquer quand même.",
    ["Right click: choose another poison (applied at once)."] = "Clic droit : choisir un autre poison (appliqué aussitôt).",

    -- Lockpick
    ["Box unlocked. Click: open it."] = "Coffre déverrouillé. Clic : l'ouvrir.",
    ["Box locked. Click: pick the lock."] = "Coffre verrouillé. Clic : crocheter.",
    ["%d box(es) to process."] = "%d coffre(s) à traiter.",
    ["%d box(es) refused by the game (lockpicking too low), skipped."] = "%d coffre(s) refusé(s) par le jeu (crochetage trop bas), ignoré(s).",

    -- Reminders
    ["READY"] = "PRÊT",
    ["Kick"] = "Coup de pied",

    -- Auras (preview line of /nb test)
    ["bleeds: %s, crowd control: %s, %s: %s"] = "saignements : %s, contrôles : %s, %s : %s",
    ["native"] = "natif",
    ["read by the addon"] = "lecture",
    ["absent"] = "absent",
    ["Slice and Dice"] = "Débiter",
    ["(icon dressing partly failed, see /nb diag)"] = "(habillage des icônes en échec partiel, voir /nb diag)",

    -- Embedded Backhand status (settings)
    ["%Y-%m-%d at %H:%M"] = "%d/%m/%Y à %H:%M",
    ["Backhand (standalone addon) is enabled but not loaded: no paddle is active. Disable it to use the embedded copy."] = "Backhand (addon séparé) est activé mais n'est pas chargé : aucune palette active. Désactive-le pour utiliser la copie intégrée.",
    ["Backhand (standalone addon) is active: the embedded copy is on standby. Settings imported on %s."] = "Backhand (addon séparé) est actif : la copie intégrée est en veille. Réglages importés le %s.",
    ["Backhand (standalone addon) is active: the embedded copy is on standby. Import at the next login or logout."] = "Backhand (addon séparé) est actif : la copie intégrée est en veille. Import à la prochaine connexion ou déconnexion.",
    ["Embedded Backhand active (settings imported on %s)."] = "Backhand intégré actif (réglages importés le %s).",
    ["No import for this character: its paddles start from scratch (enable Backhand once on this character to import them)."] = "Aucun import pour ce personnage : ses palettes repartent de zéro (réactiver Backhand une fois sur ce personnage pour les importer).",
    ["Embedded Backhand active, default settings: no import found. To import: re-enable Backhand (standalone addon), log in, log out, then disable it."] = "Backhand intégré actif, réglages par défaut : aucun import trouvé. Pour importer : réactive Backhand (addon séparé), connecte-toi, déconnecte-toi, puis désactive-le.",
    ["Embedded Backhand active (settings kept by Nightblade)."] = "Backhand intégré actif (réglages gardés par Nightblade).",
    ["Embedded Backhand disabled."] = "Backhand intégré désactivé.",
    ["Embedded Backhand not started: no gamepad connected. Tick the box to start it anyway."] = "Backhand intégré non démarré : aucune manette connectée. Coche la case pour le démarrer quand même.",
    ["gamepad connected: type /reload to turn the paddles on."] = "manette connectée : tape /reload pour activer les palettes.",
    ["No paddle is active (standalone Backhand disabled too)."] = "Aucune palette active (Backhand séparé désactivé lui aussi).",
    ["Embedded Backhand: start-up error, paddles inactive (details: /nb diag, NightbladeDB.diag.bh)."] = "Backhand intégré : erreur au démarrage, palettes inactives (détail : /nb diag, NightbladeDB.diag.bh).",
    ["Embedded Backhand: waiting to load."] = "Backhand intégré : en attente du chargement.",
    -- Spell names (shown in our own words when the client speaks another language).
    ["Kick"] = "Coup de pied",
    ["Kidney Shot"] = "Aiguillon perfide",
    ["Shank"] = "Surin",
    ["Ghostly Strike"] = "Frappe fantomatique",
    ["Garrote"] = "Garrot",
    ["Gouge"] = "Suriner",
    ["Evasion"] = "Évasion",
    ["Sprint"] = "Sprint",
    ["Vanish"] = "Disparition",
    ["Blind"] = "Cécité",
    ["Slice and Dice"] = "Débiter",
    ["Cheap Shot"] = "Coup bas",
    ["Hemorrhage"] = "Hémorragie",
    ["Rupture"] = "Rupture",
    ["Death Mark"] = "Marque de mort",
    ["Eviscerate"] = "Éviscération",
    ["Sinister Strike"] = "Attaque pernicieuse",
    ["Backstab"] = "Attaque sournoise",
    ["Ambush"] = "Embuscade",
    -- Poison families.
    ["Instant Poison"] = "Poison instantané",
    ["Deadly Poison"] = "Poison mortel",
    ["Crippling Poison"] = "Poison affaiblissant",
    ["Mind-numbing Poison"] = "Poison de distraction mentale",
    ["Wound Poison"] = "Poison douloureux",
})
