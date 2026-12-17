# Nomad sur Apple — cadrage (16/12/2026)

Statut : **cadrage à valider**. Aucun code, aucun déploiement sans go.

## Existant
- Serveur Node (LXC 105, `192.168.1.147:3000`, `https://nomad.tail4df302.ts.net` via `tailscale serve`) : proxy Plex, catalogue (`/api/hubs`, `/api/movies`, `/api/shows`, `/api/metadata/:id`), recherche, profils, reprise (`/api/timeline`), musique/radio.
- Lecture : fichier direct (`/api/stream/file`), HLS Plex (`/api/stream/hls/*`), transcodeur HLS VAAPI multi-débits H.264 (`/api/tx/*`, 1080p→360p) — compatible AVPlayer.
- Hors-ligne : `/api/offline/prepare|status|file/:key.mp4`.
- Auth : `POST /api/auth` → cookie signé `nomad_auth`.
- Clients : PWA React, appli Samsung Tizen (PR #110), APK Android TV.

## Décisions
| Sujet | Choix |
|---|---|
| Plateformes | iPhone, iPad, Mac (pas d'Apple TV pour l'instant) |
| Technique | SwiftUI natif, AVPlayer, une cible multiplateforme |
| Indispensable v1 | Lecture + reprise, téléchargements hors-ligne, AirPlay + PiP, musique en arrière-plan + CarPlay |
| En plus | Sous-titres / pistes audio, recherche |
| Hors périmètre | Notifications push, Chromecast, tvOS, Vision Pro |
| Utilisateurs | moi, famille, grands-parents, amis |
| Accès | Tailscale partout (`nomad.tail4df302.ts.net`), rien d'exposé publiquement |
| Auth | Mot de passe actuel, cookie stocké dans le trousseau, puis choix du profil |
| Distribution | TestFlight, rebuild automatique avant les 90 jours d'expiration |
| Build | Pas de Mac → GitHub Actions macOS (Xcode Cloud indisponible sans Mac), envoi TestFlight par clé d'API |
| Identité | « Nomad », `com.matteocnda.nomad`, icône PWA ; iOS/iPadOS 17+, macOS 14+ |

## Points d'attention
- **Tailscale requis** sur chaque appareil (appli Tailscale iOS/macOS) ; pour les amis : partage de nœud ou invitation. À accompagner pour les grands-parents.
- **CarPlay** : l'entitlement audio CarPlay doit être demandé à Apple (formulaire) ; délai inconnu → phase séparée.
- **ATS** : HTTPS Tailscale OK ; l'adresse LAN en HTTP nécessiterait une exception → on n'utilise que l'URL Tailscale.
- **Sans Mac** : pas de simulateur local ; tests sur appareils réels via TestFlight. Xcode Cloud se met en route depuis Xcode (Mac) : remplacé par `.github/workflows/apple.yml` (dépôt public : minutes macOS gratuites).
- **Rebuild 90 j** : workflow GitHub planifié tous les 2 mois sur `main`.
- Sous-titres : vérifier que le transcodeur expose des pistes WebVTT dans le master HLS (sinon ajout serveur).
- Secrets : signature automatique par xcodebuild avec la clé d'API (secrets GitHub) ; aucun mot de passe dans le repo.

## Plan par phases
0. **Préparation** (utilisateur) : créer l'App ID et l'appli dans App Store Connect, créer la clé d'API et les secrets GitHub, demander l'entitlement CarPlay.
1. ✅ **Squelette** : projet `apple/` SwiftUI, connexion + profils, catalogue, recherche ; workflow GitHub Actions → TestFlight interne (build 110, 17/12).
2. ✅ (code, PR #115) **Lecture** : AVPlayer (direct play / HLS transcodé), reprise synchronisée, PiP, AirPlay, pistes audio/sous-titres.
3. ✅ (code, PR #115) **Hors-ligne** : téléchargements en arrière-plan via `/api/offline`, lecture sans réseau, reprise remontée au retour.
4. ✅ (code, PR #115) **Musique + CarPlay** : lecture audio arrière-plan, Now Playing, écran CarPlay (si entitlement accordé).
   Demande du 17/12 : films/séries dans CarPlay → impossible (Apple n'a aucune catégorie vidéo CarPlay) ; dans CarPlay on navigue
   dans les playlists, artistes et genres. Pour la vidéo en voiture : AirPlay depuis le lecteur vers l'écran du véhicule à l'arrêt
   (iOS 26, voitures compatibles).
5. **Ouverture** : testeurs externes (famille, grands-parents, amis), guide d'installation [docs/apple-testeurs.md](apple-testeurs.md), rebuild planifié (fait).
6. **Mac** : profil Mac App Store + certificat Mac Installer Distribution à créer, puis archive macOS dans le workflow.

Chaque phase = PR brouillon, go explicite avant fusion/publication TestFlight.
