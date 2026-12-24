#!/usr/bin/env bash
set -uo pipefail
adb wait-for-device
for _ in $(seq 1 120); do
  [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] && break
  sleep 2
done
sleep 10
adb install -r "$1"
adb shell dumpsys package com.google.android.webview 2>/dev/null | grep -m1 versionName
adb shell dumpsys package com.android.webview 2>/dev/null | grep -m1 versionName
adb shell dumpsys package com.android.chrome 2>/dev/null | grep -m1 versionName
adb shell input keyevent 82
adb logcat -c
for mode in font fontfixed; do
  adb shell settings put system font_scale 1.0
  adb shell am force-stop probe.timers
  adb shell am start -n probe.timers/.Main --es mode "${mode}"
  sleep 14
  adb shell input keyevent 3
  sleep 4
  adb shell settings put system font_scale 1.3
  sleep 2
  adb shell am start -n probe.timers/.Main --es mode "${mode}"
  sleep 16
done
adb logcat -d | grep -E "PROBE   |FATAL|AndroidRuntime: (java|Caused)" | head -60
