# PixelSwyp (iOS) — AZERTY Français façon Gboard & PixelBoard+

Fork enrichi de [MLaminekane/swyp](https://github.com/MLaminekane/swyp) (licence MIT) transformé en clavier iOS **AZERTY Français** inspiré de **Gboard** et **PixelBoard (Material 3 Expressive)**.

## Ce qui le rend meilleur que Gboard & PixelBoard

- **Design Material 3 Expressive + Noir OLED** : palettes `Pixel You`, `Sauge Pixel`, `Corail Pixel`, `Noir OLED` (noir pur économie batterie), en plus des thèmes d'origine. Touches pilules/galets arrondies, touche Entrée pilule d'accent, **animation de rebond spring élastique** à l'appui, mode `Sans bordures` façon Gboard Borderless.
- **AZERTY Français par défaut** : rangée de chiffres `1–0` intégrée au-dessus des lettres (ou indices discrets `1–0` dans le coin des touches quand elle est masquée).
- **Traînée de swipe fluide lumineuse** : courbe quadratique lissée avec halo dégradé, prédiction et autocorrection 100 % hors ligne.
- **Geste Gboard sur ⌫** : glisser vers la gauche sur la touche Effacer supprime mot par mot avec retour haptique.
- **Dictée vocale intelligente « Rambler » directe dans la conversation** : active une fois le micro continu dans l'app PixelSwyp, puis le bouton Micro du clavier affiche un **point vert** : tu dictes sans quitter Messages / WhatsApp / Mail et le texte **s'écrit dans le champ au fur et à mesure que tu parles**, comme le clavier Apple, avec un retour haptique (et sonore si les sons du clavier sont activés) au démarrage et à l'arrêt. Le raccordement au texte déjà présent est automatique : espace seulement s'il en faut un, majuscule en début de phrase, espace insécable française avant `;` `!` `?` `:`. La session reste active sans expiration automatique jusqu'à ce que tu coupes le micro continu toi-même (bouton dans l'app ou appui long sur le micro du clavier) ; si iOS tue l'app en arrière-plan, rouvre-la une fois et la session repart toute seule. Bascule **Rambler / Verbatim**, suppression des hésitations (`euh`, `hum`, `ben`), répétitions et auto-corrections parlées (`mardi non plutôt mercredi` → `mercredi`), ponctuation vocale, + option d'affinage IA.
- **Typo FR hors ligne en 1 tap** : correction typographique française instantanée (espaces insécables avant `: ; ? !`, apostrophes `’`, majuscules, ponctuation) sans Internet ni clé API.
- **Outils IA & Undo multi-niveaux** : Apple Intelligence (iOS 26+) ou Claude / OpenAI / DeepSeek avec ta propre clé, **pile d'annulation jusqu'à 10 niveaux**.
- **Presse-papiers amélioré** : historique sécurisé (ignore codes SMS, CB, IBAN, mots de passe), dossiers, favoris, collage multiple, **Traduction directe (`Traduire`)** et **Coller (typo FR corrigée)**.

## Télécharger et installer le `.ipa` (SideStore / AltStore / Sideloadly)

1. Ouvre l'onglet **Actions → Build IPA** du dépôt GitHub (ou une **Release**).
2. Télécharge l'artifact **`PixelSwyp-ipa`** (`PixelSwyp.ipa`).
3. Installe `PixelSwyp.ipa` sur ton iPhone avec **SideStore**, **AltStore** ou **Sideloadly** (un compte Apple gratuit suffit, l'app est re-signée automatiquement avec tes propres App Group / certificats).
4. Sur l'iPhone :
   - Active le **Mode développeur** si demandé (`Réglages › Confidentialité et sécurité`).
   - Approuve le certificat (`Réglages › Général › VPN et gestion de l'appareil`).
   - Active le clavier et **Autoriser l'accès complet** dans `Réglages › PixelSwyp › Claviers`.
   - Dans un champ de texte, maintiens 🌐 et choisis **PixelSwyp**.

> **Rappels iOS natifs** :
> - Sur les champs de mot de passe, Apple impose le clavier système.
> - L'accès micro direct étant interdit aux extensions clavier, la première activation se fait dans l'app PixelSwyp (écran **Dictée Rambler**). Ensuite, **point vert** sur le micro du clavier = dictée directe dans la conversation, sans retour en arrière. Sans point vert (session coupée ou app tuée par iOS), le micro rouvre l'app une fois pour réactiver la session ; le texte dicté là-bas s'insère automatiquement au retour.

## Historique

- **24/12/2026 — Dictée directe persistante** : surveillance continue de la session micro dans le clavier (le point vert ne disparaît plus après quelques secondes), suppression de l'expiration automatique de 30 minutes, relance automatique de la session au retour dans l'app, insertion unique anti-doublon. Objectif : dicter et voir le texte s'insérer directement dans la conversation, sans retour en arrière.
- **24/12/2026 — Dictée progressive** : le texte dicté s'écrit mot à mot dans le champ pendant l'écoute (segment remplacé proprement à chaque transcription partielle, retiré si on annule, validé sans doublon à l'arrêt), retour haptique/sonore distinct au démarrage et à l'arrêt, raccordement malin au texte existant (espace, majuscule de début de phrase, ponctuation française insécable).
- **24/12/2026 — Édition vocale du brouillon + bascule Rambler/Verbatim** (idées inspirées de PixelBoard/Gboard, réimplémentées en Swift) : une dictée entière qui est une commande corrige le texte déjà dans le champ au lieu d'être insérée — « efface ça » / « efface la dernière phrase », « efface le dernier mot », « efface tout », « remplace X par Y » (dernière occurrence), « à la ligne », « nouveau paragraphe ». Chaque commande est annulable via la pile d'annulation. Bascule **Rambler ⇄ Verbatim** directement depuis le clavier : pastille du mode dans la barre de dictée, ou appui long sur le micro (pendant une dictée, vaut pour la phrase suivante).

<!-- relance CI du 24/12/2026 : édition vocale du brouillon -->

<!-- relance CI tests du 24/12/2026 : file runner xcode-27 -->
