#!/usr/bin/env bash
# La touche YouTube de la télécommande ouvre Nomad (NomadKeyService, appli déjà installée).
#   tv/android/touche-youtube.sh <IP:port> [off]
# Les autres services d'accessibilité activés sur la télé sont gardés.
set -euo pipefail
ADB="${NOMAD_ANDROID_TOOLS:-$HOME/.local/share/nomad-android}/platform-tools/adb"
SVC=fr.nomadstream.tv/fr.nomadstream.tv.NomadKeyService
sh_() { "$ADB" -s "$TV" shell "$@" | tr -d '\r'; }
TV="$1"
KEEP="$(sh_ settings get secure enabled_accessibility_services | tr ':' '\n' | grep -vxF -e null -e "$SVC" | paste -sd: || true)"
if [ "${2:-}" = off ]; then
  if [ -n "$KEEP" ]; then sh_ settings put secure enabled_accessibility_services "$KEEP"
  else sh_ settings delete secure enabled_accessibility_services >/dev/null; sh_ settings put secure accessibility_enabled 0; fi
  echo "Touche YouTube : comportement d'origine."
else
  sh_ settings put secure enabled_accessibility_services "${KEEP:+$KEEP:}$SVC"
  sh_ settings put secure accessibility_enabled 1
  echo "Touche YouTube : ouvre Nomad."
fi
