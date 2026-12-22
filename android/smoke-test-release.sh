#!/usr/bin/env bash
# Installs a release APK on the connected device or emulator, opens it and fails if it
# crashes. This is what catches a class R8 removed that only reflection asked for.
set -euo pipefail

APK="$1"
PACKAGE="com.pearsonmedia.lastlogged"

adb uninstall "$PACKAGE" >/dev/null 2>&1 || true
adb install "$APK"
adb logcat -c
adb shell monkey -p "$PACKAGE" -c android.intent.category.LAUNCHER 1 >/dev/null
sleep 15

if adb logcat -d -b crash | grep -q "$PACKAGE"; then
  echo "::error::The release build crashed on start."
  adb logcat -d -b crash
  exit 1
fi
adb shell pidof "$PACKAGE" >/dev/null || { echo "::error::The release build isn't running."; exit 1; }
adb shell dumpsys activity activities | grep -q "ResumedActivity.*$PACKAGE" \
  || { echo "::error::The release build isn't on screen."; exit 1; }

adb uninstall "$PACKAGE" >/dev/null
echo "The release build starts."
