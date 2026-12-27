#!/usr/bin/env bash
# Affiche un message en gros sur la télé Android (écran MessageActivity de l'appli Nomad).
#   tv/android/tell.sh <IP:port> "Titre" "Texte (\n pour aller à la ligne)" [secondes, 0 = reste affiché]
set -euo pipefail
ADB="${NOMAD_ANDROID_TOOLS:-$HOME/.local/share/nomad-android}/platform-tools/adb"
q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
"$ADB" -s "$1" shell am start -n fr.nomadstream.tv/.MessageActivity \
  --es titre "$(q "$2")" --es texte "$(q "$3")" --ei secondes "${4:-20}" >/dev/null
