#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${1:?output folder}"
DERIVED="${2:-ios/SimDerivedData}"
WAIT_SECONDS="${3:-120}"
BUNDLE_ID="pk.cinejoy.ios"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "${OUT_DIR}"

UDID="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
data = json.load(sys.stdin)["devices"]
best = None
for runtime, devices in data.items():
    if "iOS" not in runtime:
        continue
    for dev in devices:
        name = dev.get("name", "")
        if name.startswith("iPhone") and "Pro" in name and "Max" not in name:
            best = (runtime, dev["udid"]) if best is None or runtime > best[0] else best
print(best[1] if best else "")
')"
if [ -z "${UDID}" ]; then
  UDID="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
data = json.load(sys.stdin)["devices"]
for runtime, devices in sorted(data.items(), reverse=True):
    for dev in devices:
        if "iOS" in runtime and dev.get("name", "").startswith("iPhone"):
            print(dev["udid"])
            raise SystemExit
')"
fi
test -n "${UDID}"

full_picture() {
  sips -s format bmp "$1" --out "${1%.png}.bmp" > /dev/null || return 1
  python3 "${SCRIPT_DIR}/picture_colors.py" "${1%.png}.bmp"
}

SECONDS=0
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
