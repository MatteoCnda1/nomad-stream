#!/usr/bin/env bash
# Compile l'appli Nomad pour Android TV / Google TV (coque WebView, sans Gradle) et l'installe par adb.
#
#   tv/android/install.sh [URL de la page télé] [IP de la télé]
#
# Variables : NOMAD_RUN=0 pour installer sans lancer ; NOMAD_BUILD_ONLY=1 pour seulement compiler.
# Outils officiels (platform-tools, build-tools, android.jar) téléchargés depuis dl.google.com dans
# ~/.local/share/nomad-android ; clé de signature dans ~/.config/nomad-android (à garder : une mise à
# jour signée avec une autre clé oblige à désinstaller d'abord).
set -euo pipefail

TARGET="${1:-https://nomad.tail4df302.ts.net/tv/}"
TV="${2:-}"
HERE="$(cd "$(dirname "$0")" && pwd)"
TOOLS="${NOMAD_ANDROID_TOOLS:-$HOME/.local/share/nomad-android}"
KEYDIR="$HOME/.config/nomad-android"
SDK="$TOOLS/sdk"
BT="$SDK/build-tools/35.0.0"
JAR="$SDK/platforms/android-35/android.jar"
ADB="$TOOLS/platform-tools/adb"
PKG=fr.nomadstream.tv

mkdir -p "$TOOLS" "$KEYDIR"
if [ ! -x "$ADB" ]; then
  curl -sSLo "$TOOLS/pt.zip" https://dl.google.com/android/repository/platform-tools-latest-linux.zip
  unzip -qo "$TOOLS/pt.zip" -d "$TOOLS"
fi
if [ ! -x "$BT/aapt2" ] || [ ! -f "$JAR" ]; then
  curl -sSLo "$TOOLS/cmdline.zip" https://dl.google.com/android/repository/commandlinetools-linux-13114758_latest.zip
  rm -rf "$TOOLS/sdk-tmp" && unzip -qo "$TOOLS/cmdline.zip" -d "$TOOLS/sdk-tmp"
  mkdir -p "$SDK/cmdline-tools" && rm -rf "$SDK/cmdline-tools/latest"
  mv "$TOOLS/sdk-tmp/cmdline-tools" "$SDK/cmdline-tools/latest"
  yes | "$SDK/cmdline-tools/latest/bin/sdkmanager" --sdk_root="$SDK" "build-tools;35.0.0" "platforms;android-35" >/dev/null
fi

# Clé de signature (créée une fois)
KS="$KEYDIR/nomad.keystore"
if [ ! -f "$KS" ]; then
  head -c 24 /dev/urandom | base64 | tr -d '/+=' > "$KEYDIR/password"
  chmod 600 "$KEYDIR/password"
  keytool -genkeypair -keystore "$KS" -storepass "$(cat "$KEYDIR/password")" -alias nomad \
    -keyalg RSA -keysize 3072 -validity 20000 -dname "CN=Nomad Stream" >/dev/null 2>&1
fi

# Compilation
B="$(mktemp -d)"
trap 'rm -rf "$B"' EXIT
VCODE="$(date +%s)"
VCODE=$(( VCODE / 60 ))   # minutes : croît à chaque compilation
sed -e "s|@TARGET@|$TARGET|" -e "s|@VERSION_CODE@|$VCODE|" -e "s|@VERSION_NAME@|1.0.$VCODE|" \
  "$HERE/app/AndroidManifest.xml" > "$B/AndroidManifest.xml"
"$BT/aapt2" compile --dir "$HERE/app/res" -o "$B/res.zip"
"$BT/aapt2" link -I "$JAR" --manifest "$B/AndroidManifest.xml" -o "$B/base.apk" "$B/res.zip"
mkdir -p "$B/classes"
javac -nowarn --release 11 -classpath "$JAR" -d "$B/classes" $(find "$HERE/app/src" -name '*.java')
"$BT/d8" --release --min-api 21 --lib "$JAR" --output "$B" $(find "$B/classes" -name '*.class')
(cd "$B" && zip -qj base.apk classes.dex)
"$BT/zipalign" -f 4 "$B/base.apk" "$B/aligned.apk"
OUT="$HERE/build"
mkdir -p "$OUT"
"$BT/apksigner" sign --ks "$KS" --ks-pass "file:$KEYDIR/password" --out "$OUT/nomad-tv.apk" "$B/aligned.apk"
echo "APK : $OUT/nomad-tv.apk (page : $TARGET)"
[ "${NOMAD_BUILD_ONLY:-0}" = 1 ] && exit 0

# Installation
if [ -n "$TV" ]; then
  "$ADB" connect "$TV" | grep -q connected || { echo "adb ne joint pas $TV (débogage activé ? autorisation acceptée sur la télé ?)"; exit 1; }
  DEV=(-s "$TV")
  case "$TV" in *:*) ;; *) DEV=(-s "$TV:5555") ;; esac
else
  DEV=()
fi
"$ADB" "${DEV[@]}" install -r "$OUT/nomad-tv.apk"
if [ "${NOMAD_RUN:-1}" != 0 ]; then
  "$ADB" "${DEV[@]}" shell am start -n "$PKG/.MainActivity" >/dev/null
fi
echo "Nomad installé."
