#!/bin/bash
# Installe l'appli Nomad sur une télé Samsung (Tizen) en mode développeur.
#
#   tv/samsung/install.sh [URL de la page télé] [IP de la télé]
#   (par défaut http://192.168.1.147:3000/tv/ et 192.168.1.11)
#
# L'appli n'est qu'une coque : elle ouvre la page télé de la passerelle (client/public/tv/).
# Les mises à jour de Nomad arrivent donc sans réinstaller ; seule l'adresse est figée ici.
#
# Prérequis :
# - Docker (les outils officiels Tizen tournent dans l'image nomad-tizen-cli, construite au besoin) ;
# - la télé en mode développeur, avec l'IP de CE PC (Applis, 1 2 3 4 5 sur la télécommande),
#   puis redémarrée.
#
# Le certificat d'auteur (créé au premier lancement) et son mot de passe restent hors du dépôt,
# dans ~/.config/nomad-tizen : il faut le même pour mettre l'appli à jour sans la désinstaller.
#
# Tailscale : si ce PC accepte les routes du LAN annoncées par pve, il joint la télé via pve et la
# télé refuse l'installation (elle attend l'IP de ce PC). NOMAD_DIRECT_ROUTE=1 ajoute pendant
# l'installation une règle de routage temporaire (sudo) pour passer en direct, retirée à la fin.
set -euo pipefail

TARGET=${1:-http://192.168.1.147:3000/tv/}
TV=${2:-192.168.1.11}
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
STATE=$HOME/.config/nomad-tizen
IMAGE=nomad-tizen-cli:6.1

mkdir -p "$STATE/data" "$STATE/build" "$STATE/out"
chmod 700 "$STATE"

# Outils Tizen
if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  echo "Construction de l'image $IMAGE (téléchargement d'environ 300 Mo depuis download.tizen.org)…"
  docker build -t "$IMAGE" "$HERE"
fi

# Certificat d'auteur, créé une fois
if [ ! -f "$STATE/author-password" ]; then
  (umask 077; python3 -c "import secrets; print(secrets.token_urlsafe(18))" > "$STATE/author-password")
fi
if [ ! -f "$STATE/data/keystore/author/nomad.p12" ]; then
  docker run --rm -v "$STATE/data:/home/tizen/tizen-studio-data" -v "$STATE/author-password:/run/pw:ro" "$IMAGE" \
    bash -c 'tizen certificate -a NomadStream -p "$(cat /run/pw)" -c FR -o "Nomad Stream" -n "Nomad Stream" -f nomad >/dev/null'
  chmod 600 "$STATE/data/keystore/author/nomad.p12"
fi

# Coque de l'appli, pointée sur la page télé
rm -rf "$STATE/build" && mkdir -p "$STATE/build"
cp "$HERE/app/"* "$STATE/build/"
cp "$REPO/client/public/icon-512.png" "$STATE/build/icon.png"
sed -i "s|@TARGET@|$TARGET|" "$STATE/build/shell.js"
rm -f "$STATE/out/"*.wgt

# Route directe vers la télé pendant l'installation (voir plus haut)
DEV=$(ip route get "$TV" | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -1)
if [ "$DEV" = "tailscale0" ]; then
  if [ "${NOMAD_DIRECT_ROUTE:-}" != "1" ]; then
    echo "Ce PC joint la télé via Tailscale : la télé refusera l'installation." >&2
    echo "Relancer avec NOMAD_DIRECT_ROUTE=1 pour passer en direct le temps de l'installation (sudo)." >&2
    exit 1
  fi
  sudo ip rule add to "$TV" lookup main priority 5200
  trap 'sudo ip rule del to "$TV" lookup main priority 5200' EXIT
fi

# Signature (profil écrit dans le conteneur : sans trousseau de clés, la CLI Tizen ne sait pas
# relire les mots de passe qu'elle chiffre), installation et lancement
docker run --rm --network host -v "$STATE/data:/home/tizen/tizen-studio-data" -v "$STATE/build:/work/app" \
  -v "$STATE/out:/work/out" -v "$STATE/author-password:/run/pw:ro" -e TV="$TV" -e RUN="${NOMAD_RUN:-1}" "$IMAGE" bash -c '
  set -e
  C=/home/tizen/tizen-studio/tools/certificate-generator/certificates/distributor
  cat > /tmp/profiles.xml <<XML
<?xml version="1.0" encoding="UTF-8" standalone="no"?>
<profiles active="nomad" version="3.1">
<profile name="nomad">
<profileitem ca="" distributor="0" key="/home/tizen/tizen-studio-data/keystore/author/nomad.p12" password="$(cat /run/pw)" rootca=""/>
<profileitem ca="$C/tizen-distributor-ca.cer" distributor="1" key="$C/tizen-distributor-signer.p12" password="tizenpkcs12passfordsigner" rootca=""/>
<profileitem ca="" distributor="2" key="" password="" rootca=""/>
</profile>
</profiles>
XML
  tizen cli-config "profiles.path=/tmp/profiles.xml" >/dev/null
  tizen package -t wgt -s nomad -o /work/out -- /work/app | grep -E "Package File|rror" || true
  [ -f /work/out/Nomad.wgt ] || { echo "Échec de la signature"; exit 1; }
  sdb connect "$TV:26101"
  sdb -s "$TV:26101" get-state >/dev/null || { echo "Télé injoignable : mode développeur actif, avec l IP de ce PC ?"; exit 1; }
  tizen install -s "$TV:26101" -n Nomad.wgt -- /work/out | grep -E "install completed|rror|Failed" || true
  if [ "$RUN" = "1" ]; then tizen run -s "$TV:26101" -p NomadStrem.Nomad | grep -E "launched|rror" || true; fi
'
echo "Appli Nomad installée sur $TV ($TARGET)."
