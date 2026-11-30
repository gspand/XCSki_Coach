#!/bin/sh
# Builds the test versions for iPhone (development IPA) and Android (APK) and
# puts them with install scripts into CodexBuilds/XCSki_Coach/Testversion-<v>.
#   tool/package_mobile.sh
set -e
cd "$(dirname "$0")/.."
VERSION=$(sed -n 's/^version: \([0-9.]*\)+.*/\1/p' pubspec.yaml)
OUT=/Volumes/SkyBase-Expansion/CodexBuilds/XCSki_Coach/Testversion-$VERSION
FLUTTER=${FLUTTER_ROOT:-$HOME/development/flutter}/bin/flutter
"$FLUTTER" pub get >/dev/null
# XC-GATE-1: no build while a promise to the athlete is broken.
FLUTTER_ROOT=$(dirname "$(dirname "$FLUTTER")") tool/release_gate.sh
"$FLUTTER" build ipa --release --export-method development
"$FLUTTER" build apk --release
rm -rf "$OUT"
mkdir -p "$OUT"
cp build/ios/ipa/xc_ski_coach.ipa "$OUT/XC-Ski-Coach-$VERSION-iPhone.ipa"
cp build/app/outputs/flutter-apk/app-release.apk "$OUT/XC-Ski-Coach-$VERSION-Android.apk"
cp tool/install_iphone.sh tool/install_android.sh "$OUT/"
cp docs/MOBILE_TEST.md "$OUT/ANLEITUNG.md"
echo "$OUT"
