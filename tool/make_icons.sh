#!/bin/sh
# Scales the rendered app icon into the iOS, macOS and Android folders.
#   flutter test tool/app_icon_test.dart && tool/make_icons.sh
set -e
cd "$(dirname "$0")/.."
SRC=build/app_icon/icon_1024.png
MAC=build/app_icon/icon_macos_1024.png
TMP=build/app_icon/tmp
mkdir -p "$TMP"
# iOS requires an opaque icon: a JPEG round trip drops the alpha channel.
sips -s format jpeg -s formatOptions 100 "$SRC" --out "$TMP/opaque.jpg" >/dev/null
IOS=ios/Runner/Assets.xcassets/AppIcon.appiconset
for spec in 20x20@1x:20 20x20@2x:40 20x20@3x:60 29x29@1x:29 29x29@2x:58 \
  29x29@3x:87 40x40@1x:40 40x40@2x:80 40x40@3x:120 60x60@2x:120 60x60@3x:180 \
  76x76@1x:76 76x76@2x:152 83.5x83.5@2x:167 1024x1024@1x:1024; do
  name=${spec%%:*}; px=${spec##*:}
  sips -s format png -z "$px" "$px" "$TMP/opaque.jpg" --out "$IOS/Icon-App-$name.png" >/dev/null
done
for px in 16 32 64 128 256 512 1024; do
  sips -z "$px" "$px" "$MAC" --out "macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_$px.png" >/dev/null
done
for spec in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
  d=${spec%%:*}; px=${spec##*:}
  sips -s format png -z "$px" "$px" "$TMP/opaque.jpg" --out "android/app/src/main/res/mipmap-$d/ic_launcher.png" >/dev/null
done
# Android 8+: adaptive icon, mark in front of the gradient background.
for spec in mdpi:108 hdpi:162 xhdpi:216 xxhdpi:324 xxxhdpi:432; do
  d=${spec%%:*}; px=${spec##*:}
  sips -z "$px" "$px" build/app_icon/icon_foreground_1024.png \
    --out "android/app/src/main/res/mipmap-$d/ic_launcher_foreground.png" >/dev/null
done
rm -rf "$TMP"
echo "Icons aktualisiert."
