#!/usr/bin/env bash
set -euo pipefail

SOURCE_FILE="$(cd "$(dirname "${1:?altstore.json}")" && pwd)/$(basename "$1")"
VERSION="${2:?version}"
BUILD="${3:?build}"
REPO="${GITHUB_REPOSITORY:?repo}"

if [ -z "${ALTSTORE_DEPLOY_KEY:-}" ]; then
  echo "::warning::ALTSTORE_DEPLOY_KEY is not set. altstore.json is on the release but main was not updated."
  exit 0
fi

WORK="$(mktemp -d)"
KEY="${WORK}/key"
HOSTS="${WORK}/known_hosts"
trap 'rm -rf "${WORK}"' EXIT
printf '%s\n' "${ALTSTORE_DEPLOY_KEY}" > "${KEY}"
chmod 600 "${KEY}"
echo "github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl" > "${HOSTS}"
export GIT_SSH_COMMAND="ssh -i ${KEY} -o IdentitiesOnly=yes -o UserKnownHostsFile=${HOSTS} -o StrictHostKeyChecking=yes"
export GIT_AUTHOR_NAME="jewguard"
export GIT_AUTHOR_EMAIL="181013359+jewguard@users.noreply.github.com"
export GIT_COMMITTER_NAME="${GIT_AUTHOR_NAME}"
export GIT_COMMITTER_EMAIL="${GIT_AUTHOR_EMAIL}"

for attempt in 1 2 3; do
  rm -rf "${WORK}/repo"
  git clone --quiet --depth 1 --branch main "git@github.com:${REPO}.git" "${WORK}/repo"
  cd "${WORK}/repo"
  cp "${SOURCE_FILE}" altstore.json
  sed -i.bak -E "s/MARKETING_VERSION: \"[^\"]*\"/MARKETING_VERSION: \"${VERSION}\"/; s/CURRENT_PROJECT_VERSION: \"[^\"]*\"/CURRENT_PROJECT_VERSION: \"${BUILD}\"/" ios/project.yml
  rm -f ios/project.yml.bak
  python3 .github/scripts/altstore_source.py validate altstore.json --repo "${REPO}"
  if git diff --quiet; then
    echo "main already has this AltStore source."
    exit 0
  fi
  git add altstore.json ios/project.yml
  git commit --quiet -m "Update AltStore source to ${VERSION} [skip ci]"
  if git push --quiet origin HEAD:main; then
    echo "Updated altstore.json on main to ${VERSION}."
    exit 0
  fi
  cd "${WORK}"
  sleep $(( attempt * 5 ))
done

echo "::error::Could not push altstore.json to main. Check that the deploy key may bypass Protect main."
exit 1
