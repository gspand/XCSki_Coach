#!/bin/sh
# Installs the test APK on a connected Android phone (USB-Debugging an).
#   ./install_android.sh
set -e
cd "$(dirname "$0")"
APK=$(ls XC-Ski-Coach-*-Android.apk 2>/dev/null | head -1)
[ -n "$APK" ] || APK=../../build/app/outputs/flutter-apk/app-release.apk
ADB=${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}/platform-tools/adb
"$ADB" install -r "$APK"
"$ADB" shell am start -n at.skybase.xc_ski_coach/.MainActivity
