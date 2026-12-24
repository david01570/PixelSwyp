# PixelSwyp (iOS) — AZERTY Français façon Gboard & PixelBoard+

Fork enrichi de [MLaminekane/swyp](https://github.com/MLaminekane/swyp) (licence MIT) transformé en clavier iOS **AZERTY Français** inspiré de **Gboard** et **PixelBoard (Material 3 Expressive)**.

## Ce qui le rend meilleur que Gboard & PixelBoard

- **Design Material 3 Expressive + Noir OLED** : palettes `Pixel You`, `Sauge Pixel`, `Corail Pixel`, `Noir OLED` (noir pur économie batterie), en plus des thèmes d'origine. Touches pilules/galets arrondies, touche Entrée pilule d'accent, **animation de rebond spring élastique** à l'appui, mode `Sans bordures` façon Gboard Borderless.
- **AZERTY Français par défaut** : rangée de chiffres `1–0` intégrée au-dessus des lettres (ou indices discrets `1–0` dans le coin des touches quand elle est masquée).
- **Traînée de swipe fluide lumineuse** : courbe quadratique lissée avec halo dégradé, prédiction et autocorrection 100 % hors ligne.
- **Geste Gboard sur ⌫** : glisser vers la gauche sur la touche Effacer supprime mot par mot avec retour haptique.
- **Dictée vocale intelligente « Rambler »** : bouton Micro dans la barre supérieure ouvrant la dictée française (sur l'iPhone si dispo) avec bascule **Rambler / Verbatim**, suppression des hésitations (`euh`, `hum`, `ben`), répétitions et auto-corrections parlées (`mardi non plutôt mercredi` → `mercredi`), ponctuation vocale, + option d'affinage IA.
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
> - L'accès micro direct étant interdit aux extensions clavier, le bouton Micro ouvre brièvement l'app PixelSwyp puis te redonne la main avec une pastille **Insérer la dictée** en haut du clavier.
