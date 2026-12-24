#!/usr/bin/env bash
set -euo pipefail
FOLDER="${1:?folder with the release files}"
PREVIOUS=altstore.json
if gh release download --repo "${GITHUB_REPOSITORY}" --pattern altstore.json --dir previous-source >/dev/null 2>&1 \
  && python3 .github/scripts/altstore_source.py validate previous-source/altstore.json --repo "${GITHUB_REPOSITORY}"; then
  PREVIOUS=previous-source/altstore.json
fi
shopt -s nullglob
for shot in screenshots/cinejoy-ios-screenshot-*.png; do
  cp "${shot}" "${FOLDER}/"
done
python3 .github/scripts/altstore_source.py generate \
  --ipa "${FOLDER}/cinejoy-ios.ipa" \
  --tag "v${APP_VERSION}" \
  --repo "${GITHUB_REPOSITORY}" \
  --commit "${GITHUB_SHA}" \
  --notes release-notes.md \
  --previous "${PREVIOUS}" \
  --icon ios/CineJoy/Assets.xcassets/AppIcon.appiconset/AppIcon.png \
  --screenshots-dir "${FOLDER}" \
  --out "${FOLDER}/altstore.json"
python3 .github/scripts/altstore_source.py validate "${FOLDER}/altstore.json" \
  --ipa "${FOLDER}/cinejoy-ios.ipa" \
  --repo "${GITHUB_REPOSITORY}"
