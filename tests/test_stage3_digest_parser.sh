#!/usr/bin/env bash
set -euo pipefail

script_path=${1:-"$(dirname -- "${BASH_SOURCE[0]}")/STAGE3.fixed.sh"}
[[ -f "$script_path" ]]
source "$script_path"

workdir=$(mktemp -d)
trap 'rm -rf -- "$workdir"' EXIT

archive='stage3-amd64-hardened-openrc-20261206T170153Z.tar.xz'
contents="$archive.CONTENTS"
sha512_archive=$(printf 'a%.0s' {1..128})
sha512_contents=$(printf 'b%.0s' {1..128})
blake_archive=$(printf 'c%.0s' {1..128})
blake_contents=$(printf 'd%.0s' {1..128})
sha256_archive=$(printf 'e%.0s' {1..64})

cat >"$workdir/DIGESTS.verified" <<EOF_DIGESTS
# BLAKE2B HASH
$blake_archive  $archive
$blake_contents  $contents
# SHA512 HASH
$sha512_archive  $archive
$sha512_contents  $contents
EOF_DIGESTS

cat >"$workdir/archive.sha256.verified" <<EOF_SHA256
$sha256_archive  $archive
EOF_SHA256

actual=$(STAGE3_PARSE_SIGNED_SHA512 "$workdir/DIGESTS.verified" "$archive")
[[ "$actual" == "$sha512_archive" ]]

actual=$(STAGE3_PARSE_SIGNED_SHA512 "$workdir/DIGESTS.verified" "$contents")
[[ "$actual" == "$sha512_contents" ]]

actual=$(STAGE3_PARSE_SIGNED_SHA256 "$workdir/archive.sha256.verified" "$archive")
[[ "$actual" == "$sha256_archive" ]]

cat >>"$workdir/DIGESTS.verified" <<EOF_DUPLICATE
$sha512_archive  $archive
EOF_DUPLICATE
if STAGE3_PARSE_SIGNED_SHA512 "$workdir/DIGESTS.verified" "$archive" >/dev/null 2>&1; then
	printf '%s\n' 'Duplicate SHA512 entries were accepted.' >&2
	exit 1
fi

cat >"$workdir/BLAKE2B-only" <<EOF_BLAKE
# BLAKE2B HASH
$blake_archive  $archive
EOF_BLAKE
if STAGE3_PARSE_SIGNED_SHA512 "$workdir/BLAKE2B-only" "$archive" >/dev/null 2>&1; then
	printf '%s\n' 'A BLAKE2B digest was accepted as SHA512.' >&2
	exit 1
fi

printf '%s\n' 'All Stage 3 digest parser tests passed.'
