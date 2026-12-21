-- French texts for kill marks, the rotation and the diagnostics. English key = the text in the code.
local _, ns = ...
ns.AddLocale("fr", {
    -- Kill marks (Kill.lua, Parity.lua)
    ["Eviscerate"] = "Éviscération",
    ["our calculations (DoesItDie's method)"] = "nos calculs (méthode de DoesItDie)",
    ["our calculations, adjusted to the damage meter"] = "nos calculs, ajustés au compteur de dégâts",
    ["spell descriptions"] = "description des sorts",
    ["Number source: bleeds: %s; Eviscerate: %s"] = "Source des chiffres : saignements : %s ; Éviscération : %s",
    ["Gap with DoesItDie: DoesItDie is not loaded."] = "Écart avec DoesItDie : DoesItDie n'est pas chargé.",
    ["Gap with DoesItDie: no sample yet."] = "Écart avec DoesItDie : pas encore de relevé.",
    ["Gap with DoesItDie: average %.1f %%, max %.1f %% over %d samples"] = "Écart avec DoesItDie : moyenne %.1f %%, max %.1f %% sur %d relevés",

    -- Death Mark gauge (MarkGauge.lua, 1.3.0)
    ["DEATH MARK"] = "MARQUE DE MORT",
    ["cap %d at %d points"] = "plafond %d à %d points",
    ["cap %d at 1 point"] = "plafond %d à 1 point",
    ["%s s"] = "%s s",

    -- Rotation: step hints (Rotation.HINT)
    ["from stealth"] = "depuis le camouflage",
    ["bleed"] = "saignement",
    ["+1 point, cooldown"] = "+1 point, recharge",
    ["finisher, bleed"] = "finisseur, saignement",
    ["finisher"] = "finisseur",
    ["finisher, stuns"] = "finisseur, étourdit",
    ["incapacitates"] = "incapacite",
    ["control"] = "contrôle",
    ["cooldown"] = "recharge",

    -- Rotation: conditions (Rotation.COND_TEXT, COND_SHORT)
    ["always"] = "toujours",
    ["in stealth"] = "en camouflage",
    ["at 5 combo points"] = "à 5 points de combo",
    ["under 5 points"] = "moins de 5 points",
    ["at 3 points or more"] = "à 3 points ou plus",
    ["at 3 points or fewer"] = "à 3 points ou moins",
    ["during the Ghostly Strike window"] = "pendant la fenêtre de Frappe fantomatique",
    ["before the stun ends"] = "avant la fin de l'étourdissement",
    ["if Rupture is no longer active (timer)"] = "si Rupture n'est plus active (chronomètre)",
    ["at 5 points"] = "à 5 points",
    ["3 points or more"] = "3 points ou plus",
    ["3 points or fewer"] = "3 points ou moins",
    ["Strike window"] = "fenêtre de Frappe",
    ["until the stun ends"] = "avant la fin du stun",
    ["Rupture over"] = "Rupture terminée",

    -- Rotation: timer notes (Rotation.TIMER_NOTE)
    ["Timer: window after your last successful Ghostly Strike (setting, 7 s). The game also says whether Garrote is usable."] = "Chronomètre : fenêtre après ton dernier lancer réussi de Frappe fantomatique (réglage, 7 s). Le jeu dit aussi si Garrot est utilisable.",
    ["Timer: 4 s after your Cheap Shot, or 1 s + 1 s per point after your Kidney Shot. A resisted or broken stun cannot be seen."] = "Chronomètre : 4 s après ton Coup bas, ou 1 s + 1 s par point après ton Aiguillon perfide. Un étourdissement résisté ou brisé ne se voit pas.",
    ["Timer: Rupture's duration since your last cast (8 to 16 s depending on the points). Starts over when the target changes."] = "Chronomètre : durée de Rupture depuis ton dernier lancer (8 à 16 s selon les points). Repart de zéro si la cible change.",
    ["Read live: the addon knows whether you are in stealth."] = "Lu en direct : l'addon sait si tu es en camouflage.",
    ["Read live: combo points."] = "Lu en direct : points de combo.",
    ["The step shows as soon as the previous one is done."] = "L'étape s'affiche dès que la précédente est faite.",

    -- Rotation: target kinds (Rotation.KIND_TEXT)
    ["melee"] = "mêlée",
    ["spellcaster"] = "lanceur de sorts",
    ["warrior"] = "guerrier",
    ["hunter"] = "chasseur",
    ["rogue"] = "voleur",
    ["priest"] = "prêtre",
    ["shaman"] = "chaman",
    ["warlock"] = "démoniste",
    ["druid"] = "druide",

    -- Rotation: templates, names, toasts, key bindings
    ["Melt down"] = "Faire fondre",
    ["melee that can neither stun nor flee"] = "mêlée qui ne peut ni étourdir ni fuir",
    ["chain the stuns, then move away"] = "enchaîner les étourdissements puis s'éloigner",
    ["New rotation"] = "Nouvelle rotation",
    ["%s (copy)"] = "%s (copie)",
    ["Rotation: %s"] = "Rotation : %s",
    ["Rotation: %s (off)"] = "Rotation : %s (coupée)",
    ["Rotation off"] = "Rotation coupée",
    ["Toggle the rotation"] = "Activer / couper la rotation",
    ["Next rotation"] = "Rotation suivante",
    ["Automatic rotation choice"] = "Choix automatique de la rotation",
    ["Automatic choice off"] = "Choix automatique coupé",
    ["AUTO ROTATION"] = "ROTATION AUTO",

    -- Rotation label under the block (RotationUI.lua)
    ["ROTATION OFF"] = "ROTATION COUPÉE",
    ["Left click: on / off"] = "Clic gauche : activer / couper",
    ["Right click or wheel: next rotation"] = "Clic droit ou molette : rotation suivante",
    ["Chosen automatically: %s (rule of \"%s\")"] = "Choisie automatiquement : %s (règle de « %s »)",
    ["Chosen by hand: holds until the next target."] = "Choisie à la main : vaut jusqu'à la prochaine cible.",
    ["Automatic choice on: no rule for this target."] = "Choix automatique actif : aucune règle pour cette cible.",
    ["Automatic choice on: waiting for a target."] = "Choix automatique actif : en attente d'une cible.",
    ["Key bindings: Options > Keybindings > Nightblade"] = "Raccourcis : Options > Raccourcis > Nightblade",

    -- /nb diag summary in the chat (Diag.lua)
    ["diagnostics: nothing recorded."] = "diagnostic : rien d'enregistré.",
    ["diagnostics: %d cooldown entries, %d aura entries, %d enemy cast entries, %d spells cast, %d flips, %d errors (%d entries dropped)."] = "diagnostic : %d entrées de recharge, %d d'auras, %d d'incantations ennemies, %d sorts lancés, %d bascules, %d erreurs (%d entrées écartées).",
    ["  container %s: created, buttons initialised: %d"] = "  conteneur %s : créé, boutons initialisés : %d",
    ["  container %s: absent (%s), buttons initialised: %d"] = "  conteneur %s : absent (%s), boutons initialisés : %d",
    ["  %s: on cooldown (signal: %s)"] = "  %s : en recharge (signal : %s)",
    ["  %s: ready (signal: %s)"] = "  %s : prêt (signal : %s)",
    ["  %s: unknown (signal: %s)"] = "  %s : inconnu (signal : %s)",
    ["  last error: %s: %s"] = "  dernière erreur : %s : %s",
    ["full detail in the SavedVariables file (NightbladeDB.diag) after /reload."] = "détail complet dans le fichier SavedVariables (NightbladeDB.diag) après /reload.",

    -- Instinct (Rotation.lua, RotationUI.lua, 1.4.0)
    ["Instinct"] = "Instinct",
    ["no script: the best strike at every moment"] = "sans script : la meilleure attaque à chaque instant",
    ["Rupture if missing, Death Mark on a bleed, else Eviscerate"] = "Rupture si elle manque, Marque de mort sur un saignement, sinon Éviscération",
    ["%s: Instinct takes over"] = "%s : Instinct prend le relais",
})
