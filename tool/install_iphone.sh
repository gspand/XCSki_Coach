#!/bin/sh
# Installs the test IPA on an iPhone registered in the development profile.
# iPhone entsperrt per Kabel oder im selben WLAN, Entwicklermodus an.
#   ./install_iphone.sh [Geräte-ID]   (ohne ID: erstes erreichbares iPhone)
set -e
cd "$(dirname "$0")"
IPA=$(ls XC-Ski-Coach-*-iPhone.ipa 2>/dev/null | head -1)
[ -n "$IPA" ] || IPA=../../build/ios/ipa/xc_ski_coach.ipa
DEVICE=$1
if [ -z "$DEVICE" ]; then
  DEVICE=$(xcrun devicectl list devices 2>/dev/null |
    awk '/iPhone/ && /physical/ && !/unavailable/ {for (i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) print $i}' | head -1)
fi
[ -n "$DEVICE" ] || { echo "Kein iPhone erreichbar: entsperren und per Kabel anschließen."; exit 1; }
TMP=$(mktemp -d)
unzip -q "$IPA" -d "$TMP"
xcrun devicectl device install app --device "$DEVICE" "$TMP/Payload/Runner.app"
xcrun devicectl device process launch --device "$DEVICE" at.skybase.xcSkiCoach || true
rm -rf "$TMP"
