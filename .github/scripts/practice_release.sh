#!/usr/bin/env bash
set -euo pipefail
FOLDER="${1:?folder with the release files}"
KEYS="$(mktemp -d "${RUNNER_TEMP}/practice.XXXXXX")"
trap 'rm -rf "${KEYS}"' EXIT
openssl ecparam -name prime256v1 -genkey -noout -out "${KEYS}/key.pem"
openssl pkey -in "${KEYS}/key.pem" -pubout -outform DER | base64 -w0 > "${KEYS}/public.txt"
publish() {
  python3 .github/scripts/publish_release.py \
    --repo "${GITHUB_REPOSITORY}" --tag "v${APP_VERSION}" --sha "${GITHUB_SHA}" \
    --dir "$1" --title "CineJoy v${APP_VERSION}" --notes release-notes.md --practice "${@:2}"
}
python3 .github/scripts/release_plan.py --practice
python3 .github/scripts/check_release_files.py --dir "${FOLDER}" --version "${APP_VERSION}" --build "${VERSION_NUM}"
STABLE_SUMS_SIGNING_KEY="$(cat "${KEYS}/key.pem")" PINNED_KEY_FILE="${KEYS}/public.txt" bash .github/scripts/sign_sums.sh "${FOLDER}"
python3 .github/scripts/release_notes.py .github/RELEASE_NOTES.md release-notes.md
cat release-notes.md
bash .github/scripts/altstore_release.sh "${FOLDER}"
publish "${FOLDER}" --key "${KEYS}/public.txt"
if publish "${FOLDER}" > "${KEYS}/real-key.log"; then
  echo "::error::files signed with a throwaway key passed for the real key"
  exit 1
fi
cp -r "${FOLDER}" "${KEYS}/changed"
printf 'x' >> "${KEYS}/changed/cinejoy-windows.exe"
if publish "${KEYS}/changed" --key "${KEYS}/public.txt" > "${KEYS}/changed.log"; then
  echo "::error::a file changed after signing was accepted"
  exit 1
fi
cat "${KEYS}/real-key.log" "${KEYS}/changed.log" | sed 's/^::error::/refused as it should be, /'
echo "practice release passed, nothing was published"
