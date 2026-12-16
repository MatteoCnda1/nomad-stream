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
- Build et envoi TestFlight : `.github/workflows/apple.yml` (runner macOS GitHub ; Xcode Cloud indisponible sans Mac).

## Préparation (à faire une fois, par toi)
1. ✅ App ID `com.matteocnda.nomad` et appli « Nomad » (iOS + macOS) créés dans App Store Connect.
2. **Clé d'API** : App Store Connect → Utilisateurs et accès → Intégrations → Clés d'API d'App Store Connect → « + », nom `github-actions`, rôle **Admin**. Télécharger le `.p8` (une seule fois possible), noter le Key ID et l'Issuer ID.
3. **Team ID** : developer.apple.com → Compte → Détails de l'abonnement (10 caractères).
4. GitHub → dépôt → Settings → Secrets and variables → Actions :
   - secrets `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (tout le contenu du `.p8`) ;
   - variables `APPLE_TEAM_ID` et, quand prêt à envoyer, `APPLE_UPLOAD_ENABLED` = `true`.
5. ✅ Signature manuelle : certificat Apple Distribution, profil App Store « Nomad App Store 2 » et `.p12` dans `~/.config/nomad-apple` (laptop) ; secrets `APPLE_DIST_P12`, `APPLE_DIST_P12_PASSWORD`, `APPLE_PROFILE`. La signature à distance d'Apple était rejetée (« Invalid Signature »). Certificat et profil expirent le 16/12/2027 : les recréer avec la même clé, puis mettre à jour les secrets.
6. Lancer : Actions → Apple → Run workflow (sur `main` une fois la PR fusionnée). Le workflow repasse seul tous les 2 mois.
7. TestFlight → groupe interne, installer TestFlight sur l'iPhone.
8. Optionnel : demander l'entitlement CarPlay audio (developer.apple.com/contact/carplay) pour la phase 4.

Ne jamais committer le `.p8` ni le coller dans une conversation.

Le nom « Nomad » peut être déjà pris sur l'App Store : App Store Connect le refusera alors à l'étape 2 (choisir par ex. « Nomad Stream » ; le nom affiché sous l'icône reste « Nomad »).
