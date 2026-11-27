#!/bin/sh
# Packages the macOS release build into Privatversion-<version> and signs it
# with a stable identity. A stable signature keeps macOS keychain access
# ("Immer erlauben") across updates; ad-hoc signatures change every build.
set -e
cd "$(dirname "$0")/.."
VERSION=$(sed -n 's/^version: \([^+]*\).*/\1/p' pubspec.yaml)
DEST="${XC_RELEASE_DIR:-/Volumes/SkyBase-Expansion/CodexBuilds/XCSki_Coach}/Privatversion-$VERSION"
IDENTITY="${XC_SIGN_IDENTITY:-Apple Development}"
APP="$DEST/XC Ski Coach.app"
mkdir -p "$DEST"
rm -rf "$APP"
ditto "build/macos/Build/Products/Release/XC Ski Coach.app" "$APP"
find "$APP/Contents/Frameworks" -maxdepth 1 \( -name '*.framework' -o -name '*.dylib' \) \
  -exec codesign --force --sign "$IDENTITY" --timestamp=none {} \;
codesign --force --sign "$IDENTITY" --timestamp=none \
  --entitlements macos/Runner/Release.entitlements "$APP"
codesign --verify --deep --strict "$APP"
codesign -dr - "$APP" 2>&1 | sed -n 's/^designated => /Signatur: /p'
echo "$APP"
