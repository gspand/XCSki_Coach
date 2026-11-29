#!/bin/sh
# Creates the Android upload keystore for XC Ski Coach (once).
# Keystore: ~/Keys/XCSki_Coach/upload-keystore.jks
# Password: macOS Keychain entry "XCSki_Coach Android Upload Keystore"
# Writes android/key.properties (ignored by git). Back up the keystore!
set -e
cd "$(dirname "$0")/.."
D="$HOME/Keys/XCSki_Coach"
KS="$D/upload-keystore.jks"
if [ -e "$KS" ]; then echo "Keystore existiert schon: $KS"; exit 1; fi
mkdir -p "$D"; chmod 700 "$D"
PW=$(openssl rand -base64 24 | tr -d '/+=' | cut -c1-28)
keytool -genkeypair -keystore "$KS" -storetype JKS -keyalg RSA -keysize 4096 \
  -validity 10000 -alias upload -storepass "$PW" -keypass "$PW" \
  -dname "CN=Jan Gspandl, O=SkyBase, C=AT" >/dev/null 2>&1
security add-generic-password -a upload -s "XCSki_Coach Android Upload Keystore" -w "$PW" -U
umask 077
printf 'storePassword=%s\nkeyPassword=%s\nkeyAlias=upload\nstoreFile=%s\n' "$PW" "$PW" "$KS" > android/key.properties
echo "Keystore angelegt: $KS"
keytool -list -v -keystore "$KS" -storepass "$PW" | grep "SHA256:"
