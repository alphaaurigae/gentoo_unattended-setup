#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
source "$ROOT_DIR/var/pre_variables.sh"
source "$ROOT_DIR/src/PRE/STAGE3.sh"

STAGE3_WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/gentoo-stage3-live.XXXXXXXX")
STAGE3_GNUPGHOME="$STAGE3_WORKDIR/gnupg"
STAGE3_PROFILE=${STAGE3DEFAULT#latest-stage3-amd64-}
STAGE3_MAX_ARCHIVE_SIZE=${STAGE3_MAX_ARCHIVE_SIZE:-8589934592}

cleanup() {
	rm -rf -- "$STAGE3_WORKDIR"
}

trap cleanup EXIT
mkdir -m 700 -- "$STAGE3_GNUPGHOME"

STAGE3_IMPORT_RELEASE_KEY
STAGE3_FETCH
STAGE3_VERIFY

printf 'PASS: live Gentoo autobuild verified: %s (%s bytes)\n' "$STAGE3_ARCHIVE_BASENAME" "$STAGE3_ARCHIVE_SIZE"
