# RogueHUD

Un bloc unique joueur / cible pour **voleur** sur **WoW Forever** (interface 16001), pensé pour le jeu à la manette : tout ce qu'il faut regarder en combat au même endroit.

> Projet personnel en développement actif. Le nom est provisoire.

## Ce que fait l'addon

- **Barres de vie et d'énergie** du joueur et de la cible, animées, avec les points de vie dans la barre et plusieurs habillages (Satin, Aplat, Lame…).
- **Points de combo** stylisés, avec code couleur à 4 et 5 points.
- **Saignements et effets** posés sur la cible, en icônes à progression horaire.
- **Suggestions** : interruption (Coup de pied, Suriner, Aiguillon perfide), Débiter, Garrot après Frappe fantomatique.
- **Mode rotation** : séquences modifiables (modèles « Faire fondre » et « Stun lock »), choix automatique selon la cible, bascule rapide.
- **Mise à mort** : part de vie que les saignements vont encore enlever (zone hachurée), marque « va mourir des saignements », repère d'exécution selon les points de combo et les dégâts d'Éviscération.
- **Soins entrants et boucliers** sur les barres, bandage et nourriture compris.
- **Utilitaires** : poisons des armes en un clic, crochetage rapide des coffres (déverrouillage, ouverture et butin en un clic).
- **Mode édition** pour déplacer chaque élément, et fenêtre de réglages (`/rhud`).

## Installation

Copier le dossier `RogueHUD` dans `World of Warcraft/_forever_/Interface/AddOns/`, puis `/reload`.

Commandes : `/rhud` (réglages), `/rhud test` (aperçu), `/rhud rotation on|off|suivante|auto on|off`.

## Contraintes du client

WoW Forever « scelle » en combat la plupart des valeurs (vie, énergie, auras, montants de dégâts) : un addon peut les afficher, pas les lire ni les comparer. Tout l'addon est écrit autour de cette règle ; les comparaisons du type « ces dégâts tuent-ils la cible ? » sont faites par l'affichage lui-même (barres d'état), jamais par le code.

## Dépôt

| Dossier | Contenu |
|---|---|
| `RogueHUD/` | l'addon |
| `RogueHUD_tests/` | banc de test hors ligne (`python RogueHUD_tests/run_test.py`, nécessite `lupa`) |
| `RogueProbe/` | petit addon de relevés qui a servi à mesurer ce que le client laisse lire |
| `tools/textures/` | scripts qui génèrent les textures (`Media/*.tga`) |
| `mockups/` | maquettes HTML des écrans |

## Licence et crédits

GPL-3.0-or-later, voir [RogueHUD/LICENSE](RogueHUD/LICENSE).

Les calculs de saignements et d'exécution sont adaptés de **UsefulPlatesAndTooltips / DoesItDiePlus** par Ironship (GPL-3.0-or-later), lui-même issu de **Does It Die** par Joe Greive (MIT). L'animation des barres s'inspire de **SmoothAnimatedBars** (MIT). Détails dans [RogueHUD/CREDITS.md](RogueHUD/CREDITS.md).
