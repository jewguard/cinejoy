#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${1:?output folder}"
DERIVED="${2:-ios/SimDerivedData}"
WAIT_SECONDS="${3:-120}"
BUNDLE_ID="pk.cinejoy.ios"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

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

full_picture() {
  sips -s format bmp "$1" --out "${1%.png}.bmp" > /dev/null || return 1
  python3 "${SCRIPT_DIR}/picture_colors.py" "${1%.png}.bmp"
}

SECONDS=0
find_phone > "${OUT_DIR}/phone" &
PHONE=$!
xcodebuild build \
  -project ios/CineJoy.xcodeproj \
  -scheme CineJoy \
  -sdk iphonesimulator \
  -configuration Release \
  -destination "generic/platform=iOS Simulator" \
  -derivedDataPath "${DERIVED}" \
  CODE_SIGNING_ALLOWED=NO \
  MARKETING_VERSION="${APP_VERSION:-1.0.99999}" \
  ARCHS=arm64 \
  ONLY_ACTIVE_ARCH=YES > "${RUNNER_TEMP:-/tmp}/ios-sim-build.log" 2>&1 || { tail -n 60 "${RUNNER_TEMP:-/tmp}/ios-sim-build.log"; exit 1; }

APP_PATH="${DERIVED}/Build/Products/Release-iphonesimulator/CineJoy.app"
test -d "${APP_PATH}"
codesign --force --sign - "${APP_PATH}"
echo "app built after ${SECONDS} s"
wait "${PHONE}"
UDID="$(cat "${OUT_DIR}/phone")"
rm -f "${OUT_DIR}/phone"
test -n "${UDID}"

xcrun simctl boot "${UDID}" || true
xcrun simctl bootstatus "${UDID}" -b
echo "simulator ready after ${SECONDS} s"
xcrun simctl status_bar "${UDID}" override --time "9:41" --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4 || true
xcrun simctl install "${UDID}" "${APP_PATH}"
xcrun simctl launch "${UDID}" "${BUNDLE_ID}"

echo "app opened after ${SECONDS} s"

SHOT="${OUT_DIR}/cinejoy-ios-screenshot-1.png"
DEADLINE=$(( $(date +%s) + WAIT_SECONDS ))
GOOD=0
sleep 15
while [ "$(date +%s)" -lt "${DEADLINE}" ]; do
  xcrun simctl io "${UDID}" screenshot --type=png "${SHOT}" >/dev/null 2>&1 || true
  if [ -s "${SHOT}" ] && full_picture "${SHOT}"; then
    GOOD=1
    echo "good picture after ${SECONDS} s"
    break
  fi
  sleep 10
done

if [ "${GOOD}" = "1" ]; then
  sleep 8
  LATER="${OUT_DIR}/later.png"
  xcrun simctl io "${UDID}" screenshot --type=png "${LATER}" >/dev/null 2>&1 || true
  if [ -s "${LATER}" ] && full_picture "${LATER}"; then
    mv "${LATER}" "${SHOT}"
  fi
  rm -f "${LATER}"
fi
rm -f "${OUT_DIR}"/*.bmp

[ -n "${GITHUB_ACTIONS:-}" ] || xcrun simctl shutdown "${UDID}" || true

if [ "${GOOD}" != "1" ]; then
  rm -f "${SHOT}"
  echo "::warning::No usable iOS screenshot. The AltStore source keeps its last screenshots."
  exit 0
fi
ls -l "${OUT_DIR}"
