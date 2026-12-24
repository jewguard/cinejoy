#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${1:?output folder}"
DERIVED="${2:-ios/SimDerivedData}"
BUNDLE_ID="pk.cinejoy.ios"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG="${RUNNER_TEMP:-/tmp}/ios-sim-build.log"
SHOT="${OUT_DIR}/cinejoy-ios-screenshot-1.png"

mkdir -p "${OUT_DIR}"

find_phone() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
phones = [(runtime, "Pro" in dev.get("name", "") and "Max" not in dev["name"], dev["udid"])
          for runtime, devices in json.load(sys.stdin)["devices"].items() if "iOS" in runtime
          for dev in devices if dev.get("name", "").startswith("iPhone")]
wanted = [phone for phone in phones if phone[1]] or phones
newest = max((phone[0] for phone in wanted), default="")
print(next((phone[2] for phone in wanted if phone[0] == newest), ""))
'
}

xcodebuild build \
  -project ios/CineJoy.xcodeproj \
  -scheme CineJoy \
  -sdk iphonesimulator \
  -configuration Release \
  -destination "generic/platform=iOS Simulator" \
  -derivedDataPath "${DERIVED}" \
  CODE_SIGNING_ALLOWED=NO \
  ARCHS=arm64 \
  ONLY_ACTIVE_ARCH=YES > "${LOG}" 2>&1 || { tail -n 60 "${LOG}"; exit 1; }

APP_PATH="${DERIVED}/Build/Products/Release-iphonesimulator/CineJoy.app"
codesign --force --sign - "${APP_PATH}"
UDID="$(find_phone)"
test -n "${UDID}"
xcrun simctl boot "${UDID}" || true
xcrun simctl bootstatus "${UDID}" -b > /dev/null
xcrun simctl status_bar "${UDID}" override --time "9:41" --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
xcrun simctl install "${UDID}" "${APP_PATH}"

if [ -n "${GITHUB_ACTIONS:-}" ]; then
  echo "192.0.2.1 cinejoy.pk www.cinejoy.pk" | sudo tee -a /etc/hosts > /dev/null
fi

for turn in 1 2 3 4 5; do
  xcrun simctl terminate "${UDID}" "${BUNDLE_ID}" 2> /dev/null || true
  xcrun simctl launch "${UDID}" "${BUNDLE_ID}"
  for look in 1 2 3; do
    xcrun simctl io "${UDID}" screenshot --type=png "${OUT_DIR}/look-${look}.png" > /dev/null 2>&1 || true
  done
  for look in 1 2 3; do
    if [ -s "${OUT_DIR}/look-${look}.png" ] && python3 "${SCRIPT_DIR}/store_picture.py" "${OUT_DIR}/look-${look}.png"; then
      mv "${OUT_DIR}/look-${look}.png" "${SHOT}"
      rm -f "${OUT_DIR}"/look-*.png
      shasum -a 256 "${SHOT}"
      exit 0
    fi
  done
  echo "no clean start screen on turn ${turn}"
done
rm -f "${OUT_DIR}"/look-*.png
echo "::error::The simulator never showed a clean start screen, so there is no new picture."
exit 1
