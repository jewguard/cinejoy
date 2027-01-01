#!/usr/bin/env bash
# Builds GuruStream for Apple Silicon (arm64) and packages it as a DMG.
# Usage: APP_VERSION=1.0.0 VERSION_NUM=1 ./macos/build.sh [output-dir]
set -euo pipefail

cd "$(dirname "$0")"

VERSION="${APP_VERSION:?APP_VERSION is required, for example 1.0.0}"
BUILD="${VERSION_NUM:-1}"
OUT_DIR="${1:-build}"
APP="${OUT_DIR}/GuruStream.app"
DMG="${OUT_DIR}/gurustreams-macos-arm64.dmg"

if ! [[ "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "APP_VERSION must look like 1.2.3" >&2
  exit 1
fi

rm -rf "${OUT_DIR}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"

swiftc -O -swift-version 5 \
  -target arm64-apple-macosx14.0 \
  -framework AppKit -framework WebKit \
  GuruStream/*.swift \
  -o "${APP}/Contents/MacOS/GuruStream"

iconutil -c icns GuruStream/AppIcon.iconset -o "${APP}/Contents/Resources/AppIcon.icns"
sed -e "s/__VERSION__/${VERSION}/" -e "s/__BUILD__/${BUILD}/" GuruStream/Info.plist > "${APP}/Contents/Info.plist"
cp ../LICENSE ../notices/THIRD_PARTY_NOTICES.txt "${APP}/Contents/Resources/"

# Ad-hoc signature so the arm64 binary carries a valid code signature.
codesign --force --deep --sign - "${APP}"
codesign --verify --deep --strict "${APP}"

lipo -archs "${APP}/Contents/MacOS/GuruStream" | grep -qx "arm64"
test "$(plutil -extract CFBundleShortVersionString raw "${APP}/Contents/Info.plist")" = "${VERSION}"

STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT
cp -R "${APP}" "${STAGE}/GuruStream.app"
ln -s /Applications "${STAGE}/Applications"
hdiutil create -volname "GuruStream" -srcfolder "${STAGE}" -ov -format UDZO "${DMG}"
hdiutil verify "${DMG}"
test -s "${DMG}"
echo "Built ${DMG}"
