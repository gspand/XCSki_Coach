#!/bin/sh
# XC-GATE-1 · Release-Gate: Jans Zusagen am sichtbaren Plan. Vor jedem Build
# (package_mobile.sh ruft es auf). Scheitert eine Zusage, scheitert der Build.
#
# 1. Synthetische Lagen (frische Installation, Onboarding-Vorgabe, Jans Woche,
#    eigener Umfang, Doppeltage, Einstellungen gelöscht) und die Einstellungen.
# 2. Die echte Historie: eine Kopie der Coach-Datenbank dieses Macs, jedes
#    Profil mit seinen Einstellungen und wie frisch installiert. Die Kopie
#    liegt im Temp-Ordner und wird danach gelöscht; nur der Bericht bleibt.
#    XC_GATE_DB=<Pfad> nimmt eine andere Datenbank. Ohne lesbare Datenbank
#    scheitert das Gate – XC_GATE_SKIP_REAL=1 überspringt Teil 2 ausdrücklich.
set -e
cd "$(dirname "$0")/.."
FLUTTER=${FLUTTER_ROOT:-$HOME/development/flutter}/bin/flutter
[ -x "$FLUTTER" ] || FLUTTER=flutter
"$FLUTTER" test test/gate/release_gate_test.dart

if [ "${XC_GATE_SKIP_REAL:-0}" = "1" ]; then
  echo "WARNUNG: Echte Historie NICHT geprüft (XC_GATE_SKIP_REAL=1)."
  exit 0
fi
SRC=${XC_GATE_DB:-"$HOME/Library/Containers/at.skybase.xcSkiCoach/Data/Library/Application Support/at.skybase.xcSkiCoach/xc-coach.db"}
[ -r "$SRC" ] || {
  echo "Release-Gate: Coach-Datenbank nicht lesbar: $SRC"
  echo "XC_GATE_DB=<Kopie> setzen oder XC_GATE_SKIP_REAL=1 (dann ungeprüft)."
  exit 1
}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cp "$SRC" "$TMP/gate.db"
[ -f "$SRC-wal" ] && cp "$SRC-wal" "$TMP/gate.db-wal"
[ -f "$SRC-shm" ] && cp "$SRC-shm" "$TMP/gate.db-shm"
OUT=${XC_GATE_OUT:-$PWD/build/release_gate.md}
case "$OUT" in /*) ;; *) OUT="$PWD/$OUT" ;; esac
mkdir -p "$(dirname "$OUT")"
XC_GATE_DB="$TMP/gate.db" XC_GATE_OUT="$OUT" \
  "$FLUTTER" test test/gate/real_gate_test.dart
echo "Release-Gate bestanden. Bericht: $OUT"
