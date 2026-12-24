#!/usr/bin/env bash
set -euo pipefail
FOLDER="${1:?folder with the release files}"
PINNED_KEY_FILE="${PINNED_KEY_FILE:-.github/stable-sums-public-key.txt}"
if [ -z "${STABLE_SUMS_SIGNING_KEY:-}" ]; then
  echo "::error::STABLE_SUMS_SIGNING_KEY is missing from the stable-release environment. No release without a signed checksum list."
  exit 1
fi
umask 077
WORK="$(mktemp -d "${RUNNER_TEMP}/sums-sign.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT
printf '%s\n' "${STABLE_SUMS_SIGNING_KEY}" > "${WORK}/key.pem"
unset STABLE_SUMS_SIGNING_KEY
PINNED="$(tr -d '[:space:]' < "${PINNED_KEY_FILE}")"
DERIVED="$(openssl pkey -in "${WORK}/key.pem" -pubout -outform DER | base64 -w0)"
if [ "${DERIVED}" != "${PINNED}" ]; then
  echo "::error::The signing key does not match the public key pinned in the apps."
  exit 1
fi
printf '%s' "${PINNED}" | base64 -d > "${WORK}/pinned.der"
openssl pkey -pubin -inform DER -in "${WORK}/pinned.der" -out "${WORK}/pinned.pem"
openssl dgst -sha256 -sign "${WORK}/key.pem" -out "${WORK}/sums.sig" "${FOLDER}/SHA256SUMS.txt"
rm -f "${WORK}/key.pem"
openssl dgst -sha256 -verify "${WORK}/pinned.pem" -signature "${WORK}/sums.sig" "${FOLDER}/SHA256SUMS.txt"
umask 022
base64 -w0 "${WORK}/sums.sig" > "${FOLDER}/SHA256SUMS.txt.sig"
printf '\n' >> "${FOLDER}/SHA256SUMS.txt.sig"
test -s "${FOLDER}/SHA256SUMS.txt.sig"
cat "${FOLDER}/SHA256SUMS.txt.sig"
