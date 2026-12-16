#!/bin/bash
# Uploads coverage/lcov.info to Codecov. The figure is informational and must never fail a build or block
# a deploy: any failure to download, verify or upload warns and skips. The one error is a missing report
# when a token is set - an empty report must never look like success.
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

# Codecov is informational: no failure to download, verify or upload may fail the build or block the
# deploy. Every failure warns and skips the upload with exit 0. errexit does not apply inside a function
# called from an `if`, so every step here is checked explicitly and returns 1 on failure; the binary is
# run only if the whole function returned 0, so an unverified uploader is never executed.
fetch_and_verify_uploader() {
  cd "$DIR" || return 1
  for f in codecov codecov.SHA256SUM codecov.SHA256SUM.sig; do
    curl -fsSL --retry 3 --retry-all-errors "https://uploader.codecov.io/${CODECOV_VERSION}/linux/$f" -o "$f" || return 1
  done
  export GNUPGHOME="$DIR/gnupg"
  mkdir -m 700 "$GNUPGHOME" || return 1
  gpg --batch --quiet --import "$KEY" || return 1
  gpg --batch --with-colons --fingerprint | grep -q "^fpr:::::::::${CODECOV_FINGERPRINT}:" || return 1
  gpg --batch --verify codecov.SHA256SUM.sig codecov.SHA256SUM || return 1
  sha256sum -c codecov.SHA256SUM || return 1
  chmod +x codecov || return 1
}

if ! (fetch_and_verify_uploader); then
  echo "warning: coverage upload skipped: the Codecov uploader could not be downloaded and verified" >&2
  exit 0
fi

# The token goes through the environment (the uploader reads CODECOV_TOKEN), not the command line.
"$DIR/codecov" upload-process -f coverage/lcov.info \
  || echo "warning: the Codecov upload failed; coverage figures are informational" >&2
exit 0
