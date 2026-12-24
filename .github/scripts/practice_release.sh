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
refused() {
  if publish "${@:4}" > "${KEYS}/$1.log"; then
    echo "::error::$3"
    exit 1
  fi
  if ! grep -qF "$2" "${KEYS}/$1.log"; then
    cat "${KEYS}/$1.log"
    echo "::error::refused for another reason, expected $2"
    exit 1
  fi
}
python3 .github/scripts/release_plan.py --practice
python3 .github/scripts/check_release_files.py --dir "${FOLDER}" --version "${APP_VERSION}" --build "${VERSION_NUM}"
STABLE_SUMS_SIGNING_KEY="$(cat "${KEYS}/key.pem")" PINNED_KEY_FILE="${KEYS}/public.txt" bash .github/scripts/sign_sums.sh "${FOLDER}"
python3 .github/scripts/release_notes.py .github/RELEASE_NOTES.md release-notes.md
cat release-notes.md
bash .github/scripts/altstore_release.sh "${FOLDER}"
publish "${FOLDER}" --key "${KEYS}/public.txt"
refused real-key "does not fit" "files signed with a throwaway key passed for the real key" "${FOLDER}"
cp -r "${FOLDER}" "${KEYS}/changed"
printf 'x' >> "${KEYS}/changed/cinejoy-windows.exe"
refused changed "cinejoy-windows.exe is not the file that was signed" "a file changed after signing was accepted" "${KEYS}/changed" --key "${KEYS}/public.txt"
cat "${KEYS}/real-key.log" "${KEYS}/changed.log" | sed 's/^::error::/refused as it should be, /'
echo "practice release passed, nothing was published"
