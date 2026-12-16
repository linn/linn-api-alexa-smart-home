#!/bin/bash
# Uploads coverage/lcov.info to Codecov. The figure is informational and must never fail or hang a build,
# or block a deploy: any failure to download, verify or upload, and a stall (the whole stage is capped),
# warns and skips with exit 0. The one error is a missing report when a token is set - an empty report
# must never look like success.
set -e

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
cd "$(dirname "${BASH_SOURCE[0]}")"
cd ../

if [ -z "${CODECOV_TOKEN:-}" ]; then
  echo "coverage upload skipped: CODECOV_TOKEN is not set"
  exit 0
fi

REPORT="$PWD/coverage/lcov.info"
[ -s "$REPORT" ] \
  || { echo "coverage/lcov.info is missing or empty - npm run test:all should have written it" >&2; exit 1; }

# A pinned release, never /latest/. Its checksum file's signature is verified against Codecov's key,
# committed as scripts/codecov-public-key.asc rather than fetched from uploader.codecov.io, because a key
# served by the same host as the binary cannot vouch for it; then the binary is checked against that
# checksum file. Same pattern as linn/linn-web-app scripts/ci-install.sh.
CODECOV_VERSION=v0.8.0
CODECOV_FINGERPRINT=27034E7FDB850E0BBC2C62FF806BB28AED779869
ROOT="$PWD"
KEY="$ROOT/scripts/codecov-public-key.asc"

# download, verify, upload. Run under `timeout` from a child bash (below), where it is not inside an `if`,
# so errexit applies; every step is also checked explicitly. The binary is run only after every check
# passed, so an unverified uploader is never executed.
stage() {
  set -e
  cd "$DIR"
  for f in codecov codecov.SHA256SUM codecov.SHA256SUM.sig; do
    curl -fsSL --connect-timeout 10 --max-time 60 --retry 3 --retry-all-errors \
      "https://uploader.codecov.io/${CODECOV_VERSION}/linux/$f" -o "$f" || return 1
  done
  export GNUPGHOME="$DIR/gnupg"
  mkdir -m 700 "$GNUPGHOME" || return 1
  gpg --batch --quiet --import "$KEY" || return 1
  gpg --batch --with-colons --fingerprint | grep -q "^fpr:::::::::${CODECOV_FINGERPRINT}:" || return 1
  gpg --batch --verify codecov.SHA256SUM.sig codecov.SHA256SUM || return 1
  sha256sum -c codecov.SHA256SUM || return 1
  chmod +x codecov || return 1
  # -Z: without it v0.8.0 exits 0 on an upload error, so the warning below could never fire. The token
  # is read from CODECOV_TOKEN in the environment, not passed on the command line.
  ./codecov -f "$REPORT" -R "$ROOT" -Z || return 1
}

if [ "${1:-}" = "--stage" ]; then
  stage
  exit
fi

DIR=$(mktemp -d) || { echo "warning: coverage upload skipped: no temporary directory" >&2; exit 0; }
export DIR CODECOV_VERSION CODECOV_FINGERPRINT ROOT KEY REPORT
trap 'rm -rf "$DIR"' EXIT

if ! timeout 180 bash "$SELF" --stage; then
  echo "warning: coverage upload skipped: the Codecov uploader could not be downloaded, verified or run, or timed out; coverage figures are informational" >&2
fi
exit 0
