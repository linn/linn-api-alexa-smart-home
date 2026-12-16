#!/bin/bash
# Uploads coverage/lcov.info to Codecov. The figure is informational: nothing gates on it, so a failed
# upload only warns, but a missing report is an error - an empty report must never look like success.
set -e

cd "$(dirname "${BASH_SOURCE[0]}")"
cd ../

if [ -z "${CODECOV_TOKEN:-}" ]; then
  echo "coverage upload skipped: CODECOV_TOKEN is not set"
  exit 0
fi

[ -f coverage/lcov.info ] \
  || { echo "coverage/lcov.info is missing - npm run test:all should have written it" >&2; exit 1; }

# A pinned release, never /latest/. Its checksum file's signature is verified against Codecov's key,
# committed as scripts/codecov-public-key.asc rather than fetched from uploader.codecov.io, because a key
# served by the same host as the binary cannot vouch for it; then the binary is checked against that
# checksum file. Same pattern as linn/linn-web-app scripts/ci-install.sh.
CODECOV_VERSION=v0.8.0
CODECOV_FINGERPRINT=27034E7FDB850E0BBC2C62FF806BB28AED779869
KEY="$PWD/scripts/codecov-public-key.asc"
DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT

# A failed download only warns (nothing was run). A failed verification is fatal: set -e stops the build
# rather than let an unverified binary near the token.
download_uploader() (
  cd "$DIR"
  for f in codecov codecov.SHA256SUM codecov.SHA256SUM.sig; do
    curl -fsSL --retry 3 --retry-all-errors "https://uploader.codecov.io/${CODECOV_VERSION}/linux/$f" -o "$f" || return 1
  done
)

if ! download_uploader; then
  echo "warning: coverage upload skipped: the Codecov uploader could not be downloaded" >&2
  exit 0
fi

(
  cd "$DIR"
  export GNUPGHOME="$DIR/gnupg"
  mkdir -m 700 "$GNUPGHOME"
  gpg --batch --quiet --import "$KEY"
  gpg --batch --with-colons --fingerprint | grep -q "^fpr:::::::::${CODECOV_FINGERPRINT}:" \
    || { echo "scripts/codecov-public-key.asc is not the Codecov key $CODECOV_FINGERPRINT" >&2; exit 1; }
  gpg --batch --verify codecov.SHA256SUM.sig codecov.SHA256SUM
  sha256sum -c codecov.SHA256SUM
  chmod +x codecov
)

"$DIR/codecov" upload-process -t "$CODECOV_TOKEN" -f coverage/lcov.info \
  || echo "warning: the Codecov upload failed; coverage figures are informational" >&2
