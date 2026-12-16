# Nomad pour iPhone, iPad et Mac

Appli SwiftUI native (iOS/iPadOS 17+, macOS 14+), une seule cible `Nomad` (`com.matteocnda.nomad`).
Cadrage : [docs/apple-app-cadrage.md](../docs/apple-app-cadrage.md).

## Phase 1 (cette version)
Connexion par code d'accès (cookie `nomad_auth`, code gardé dans le trousseau), choix du profil
(cookie `nomad_profile`), accueil (`/api/hubs`), films et séries paginés, fiche série par saison,
fiche titre, recherche. **Pas encore de lecture** (phase 2).

Serveur : `https://nomad.tail4df302.ts.net` uniquement (Tailscale requis sur l'appareil), voir `Nomad/Config.swift`.

## Projet
- `Nomad.xcodeproj` utilise un dossier synchronisé (Xcode 16) : tout fichier ajouté dans `Nomad/` est compilé, sans toucher au `.pbxproj`.
- Le `.pbxproj` a été écrit à la main (pas de Mac) : le premier build Xcode Cloud le valide.
- `ci_scripts/ci_post_clone.sh` : numéro de build = `CI_BUILD_NUMBER`.

## Préparation (à faire une fois, par toi)
1. developer.apple.com → Identifiers → App ID `com.matteocnda.nomad`.
2. App Store Connect → Mes apps → « + » → Nouvelle app : plateformes iOS et macOS, nom « Nomad », bundle `com.matteocnda.nomad`, SKU `nomad`.
3. App Store Connect → l'appli → Xcode Cloud → Commencer : connecter le dépôt GitHub `nomad-stream` (accès à l'appli GitHub Xcode Cloud), projet `apple/Nomad.xcodeproj`, schéma `Nomad`.
4. Workflow « TestFlight » : déclencheur sur `main` (chemin `apple/**`) + planning toutes les 8 semaines (expiration des builds à 90 jours) ; actions Archive iOS et Archive macOS ; post-action « TestFlight (test interne) ».
5. TestFlight → groupe interne avec ton compte, installer l'appli TestFlight sur l'iPhone.
6. Optionnel dès maintenant : demander l'entitlement CarPlay audio (developer.apple.com/contact/carplay) pour la phase 4.

Le nom « Nomad » peut être déjà pris sur l'App Store : App Store Connect le refusera alors à l'étape 2 (choisir par ex. « Nomad Stream » ; le nom affiché sous l'icône reste « Nomad »).
