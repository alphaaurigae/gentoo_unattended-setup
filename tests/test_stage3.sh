#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
source "$ROOT_DIR/src/PRE/STAGE3.sh"
TEST_ROOT=$(mktemp -d)
trap 'rm -rf -- "$TEST_ROOT"' EXIT
export GNUPGHOME="$TEST_ROOT/gnupg-sign"
mkdir -m 700 -- "$GNUPGHOME"
STAGE3_GNUPGHOME=$GNUPGHOME
STAGE3_WORKDIR=$TEST_ROOT
GPG_KEYSERV=hkps://keys.gentoo.org
GENTOO_EBUILD_KEYFINGERPRINT1=''
GENTOO_EBUILD_KEYFINGERPRINT3=''
STAGE3_PROFILE='testing-openrc'
STAGE3_MAX_ARCHIVE_SIZE=16777216

fail() {
	printf 'FAIL: %s\n' "$*" >&2
	exit 1
}

pass() {
	printf 'PASS: %s\n' "$*"
}

assert_success() {
	local name=$1
	shift
	"$@" || fail "$name"
	pass "$name"
}

assert_failure() {
	local name=$1
	shift
	if "$@"; then
		fail "$name unexpectedly succeeded"
	fi
	pass "$name"
}

gpg --batch --pinentry-mode loopback --passphrase '' --quick-generate-key 'Stage3 verification test <stage3-test@example.invalid>' ed25519 cert 0 >/dev/null 2>&1
GENTOO_EBUILD_KEYFINGERPRINT1=$(gpg --batch --with-colons --list-keys | awk -F: '$1 == "pub" { found = 1; next } found && $1 == "fpr" { print toupper($10); exit }')
gpg --batch --pinentry-mode loopback --passphrase '' --quick-add-key "$GENTOO_EBUILD_KEYFINGERPRINT1" ed25519 sign 0 >/dev/null 2>&1
GENTOO_EBUILD_KEYFINGERPRINT3=$(gpg --batch --with-colons --fingerprint --list-keys "$GENTOO_EBUILD_KEYFINGERPRINT1" | awk -F: '$1 == "sub" { want = 1; next } want && $1 == "fpr" { print toupper($10); exit }')
[[ "$GENTOO_EBUILD_KEYFINGERPRINT1" =~ ^[A-F0-9]{40}$ ]] || fail 'generated primary fingerprint'
[[ "$GENTOO_EBUILD_KEYFINGERPRINT3" =~ ^[A-F0-9]{40}$ ]] || fail 'generated signing subkey fingerprint'
gpg --batch --export "$GENTOO_EBUILD_KEYFINGERPRINT1" > "$TEST_ROOT/release-key.asc"
gpg --homedir "$STAGE3_GNUPGHOME" --batch --import "$TEST_ROOT/release-key.asc" >/dev/null 2>&1

key_records="$TEST_ROOT/key.colons"
gpg --batch --no-options --with-colons --fingerprint --list-keys "$GENTOO_EBUILD_KEYFINGERPRINT1" > "$key_records"
assert_success 'primary and signing subkey key-record validation' STAGE3_VALIDATE_RELEASE_KEY "$key_records"
awk -F: 'BEGIN { OFS = ":" } $1 == "pub" { $7 = 1 } { print }' "$key_records" > "$TEST_ROOT/key.expired"
assert_failure 'expired primary release key rejection' STAGE3_VALIDATE_RELEASE_KEY "$TEST_ROOT/key.expired"
awk -F: 'BEGIN { OFS = ":" } $1 == "sub" { $2 = "r" } { print }' "$key_records" > "$TEST_ROOT/key.revoked"
assert_failure 'revoked release signing subkey rejection' STAGE3_VALIDATE_RELEASE_KEY "$TEST_ROOT/key.revoked"
awk -F: 'BEGIN { OFS = ":" } $1 == "sub" { $12 = "e" } { print }' "$key_records" > "$TEST_ROOT/key.no-sign"
assert_failure 'non-signing release subkey rejection' STAGE3_VALIDATE_RELEASE_KEY "$TEST_ROOT/key.no-sign"

valid_status="$TEST_ROOT/valid.status"
printf '[GNUPG:] VALIDSIG %s 2026-12-16 1797456600 0 4 0 22 8 00 %s\n' "$GENTOO_EBUILD_KEYFINGERPRINT3" "$GENTOO_EBUILD_KEYFINGERPRINT1" > "$valid_status"
assert_success 'pinned primary and signing-subkey status validation' STAGE3_GPG_STATUS_VALIDATE "$valid_status"
sed "s/$GENTOO_EBUILD_KEYFINGERPRINT3/0000000000000000000000000000000000000000/" "$valid_status" > "$TEST_ROOT/status.wrong-signer"
assert_failure 'unexpected signing fingerprint status rejection' STAGE3_GPG_STATUS_VALIDATE "$TEST_ROOT/status.wrong-signer"
sed "s/$GENTOO_EBUILD_KEYFINGERPRINT1/0000000000000000000000000000000000000000/" "$valid_status" > "$TEST_ROOT/status.wrong-primary"
assert_failure 'unexpected primary fingerprint status rejection' STAGE3_GPG_STATUS_VALIDATE "$TEST_ROOT/status.wrong-primary"
sed 's/ 22 8 00 / 22 2 00 /' "$valid_status" > "$TEST_ROOT/status.weak-hash"
assert_failure 'weak OpenPGP hash algorithm rejection' STAGE3_GPG_STATUS_VALIDATE "$TEST_ROOT/status.weak-hash"
cat "$valid_status" > "$TEST_ROOT/status.bad-signature"
printf '%s\n' '[GNUPG:] BADSIG 0000000000000000000000000000000000000000 Invalid' >> "$TEST_ROOT/status.bad-signature"
assert_failure 'bad signature status rejection' STAGE3_GPG_STATUS_VALIDATE "$TEST_ROOT/status.bad-signature"
cat "$valid_status" "$valid_status" > "$TEST_ROOT/status.multiple"
assert_failure 'multiple signature status rejection' STAGE3_GPG_STATUS_VALIDATE "$TEST_ROOT/status.multiple"

mock_bin="$TEST_ROOT/mock-bin"
mkdir -m 700 -- "$mock_bin"
cat > "$mock_bin/curl" <<'EOF_CURL'
#!/usr/bin/env bash
set -Eeuo pipefail
output=''
url=''
while (($#)); do
	case "$1" in
		--output) output=$2; shift 2 ;;
		--) url=$2; shift 2; break ;;
		*) shift ;;
	esac
done
case "$url" in
	*missing*) printf '404'; exit 22 ;;
	*server-error*) printf '503'; exit 22 ;;
	*success*) printf 'verified-download' > "$output"; printf '200' ;;
	*) printf '400'; exit 22 ;;
esac
EOF_CURL
chmod 700 -- "$mock_bin/curl"
original_path=$PATH
PATH="$mock_bin:$PATH"
mkdir -m 700 -- "$TEST_ROOT/downloads"
if STAGE3_CURL_DOWNLOAD_OPTIONAL 'https://example.invalid/missing' "$TEST_ROOT/downloads/missing" 1024; then
	fail 'optional HTTP 404 unexpectedly succeeded'
else
	optional_status=$?
	[[ "$optional_status" == 2 ]] || fail "optional HTTP 404 returned $optional_status instead of 2"
	pass 'optional HTTP 404 is reported as absent'
fi
assert_failure 'optional HTTP server error rejection' STAGE3_CURL_DOWNLOAD_OPTIONAL 'https://example.invalid/server-error' "$TEST_ROOT/downloads/server-error" 1024
assert_success 'atomic successful optional download' STAGE3_CURL_DOWNLOAD_OPTIONAL 'https://example.invalid/success' "$TEST_ROOT/downloads/success" 1024
[[ "$(< "$TEST_ROOT/downloads/success")" == verified-download ]] || fail 'downloaded payload mismatch'
[[ ! -e "$TEST_ROOT/downloads/success.part" ]] || fail 'temporary download file was not removed'
pass 'download publication completed without a temporary file'
PATH=$original_path

metadata_payload="$TEST_ROOT/metadata.payload"
cat > "$metadata_payload" <<'EOF_META'
# Latest as of Wed, 16 Dec 2026 21:30:00 +0000
# ts=1797456600
20261206T170153Z/stage3-amd64-testing-openrc-20261206T170153Z.tar.xz 1024
EOF_META
metadata_signed="$TEST_ROOT/latest-stage3.txt"
gpg --batch --yes --local-user "$GENTOO_EBUILD_KEYFINGERPRINT1" --clearsign --output "$metadata_signed" "$metadata_payload"
metadata_output="$TEST_ROOT/metadata.out"
metadata_status="$TEST_ROOT/metadata.status"
assert_success 'clear-signed metadata signature validation' STAGE3_GPG_VERIFY_CLEAR_SIGNED "$metadata_signed" "$metadata_output" "$metadata_status"
assert_success 'signed metadata profile and timestamp parsing' STAGE3_PARSE_LATEST_METADATA "$metadata_output"
printf '%s\n' '# ts=1797456600' '# ts=1797456600' '20261206T170153Z/stage3-amd64-testing-openrc-20261206T170153Z.tar.xz 1024' > "$TEST_ROOT/duplicate-timestamp.payload"
assert_failure 'duplicate metadata timestamp rejection' STAGE3_PARSE_LATEST_METADATA "$TEST_ROOT/duplicate-timestamp.payload"
printf '%s\n' '# ts=1609459200' '20261206T170153Z/stage3-amd64-testing-openrc-20261206T170153Z.tar.xz 1024' > "$TEST_ROOT/stale-metadata.payload"
assert_failure 'stale signed metadata rejection' STAGE3_PARSE_LATEST_METADATA "$TEST_ROOT/stale-metadata.payload"
printf '%s\n' "# ts=$(( $(date +%s) + 3600 ))" '20261206T170153Z/stage3-amd64-testing-openrc-20261206T170153Z.tar.xz 1024' > "$TEST_ROOT/future-metadata.payload"
assert_failure 'future signed metadata rejection' STAGE3_PARSE_LATEST_METADATA "$TEST_ROOT/future-metadata.payload"
[[ "$STAGE3_ARCHIVE_SIZE" == 1024 && "$STAGE3_ARCHIVE_BASENAME" == stage3-amd64-testing-openrc-20261206T170153Z.tar.xz ]] || fail 'metadata fields were not retained'
pass 'signed metadata fields retained'

bad_metadata="$TEST_ROOT/bad-metadata.txt"
sed 's/ 1024$/ 2048/' "$metadata_signed" > "$bad_metadata"
assert_failure 'modified latest metadata rejection' STAGE3_GPG_VERIFY_CLEAR_SIGNED "$bad_metadata" "$TEST_ROOT/bad.out" "$TEST_ROOT/bad.status"

cat > "$TEST_ROOT/multiple.payload" <<'EOF_MULTI'
20261206T170153Z/stage3-amd64-testing-openrc-20261206T170153Z.tar.xz 1024
20261206T170153Z/stage3-amd64-testing-openrc-20261206T170153Z.tar.xz 1024
EOF_MULTI
assert_failure 'multiple metadata records rejection' STAGE3_PARSE_LATEST_METADATA "$TEST_ROOT/multiple.payload"
printf '%s\n' '# ts=1797456600' '../stage3-amd64-testing-openrc-20261206T170153Z.tar.xz 1024' > "$TEST_ROOT/traversal.payload"
assert_failure 'metadata path traversal rejection' STAGE3_PARSE_LATEST_METADATA "$TEST_ROOT/traversal.payload"
printf '%s\n' '# ts=1797456600' '20261206T170153Z/stage3-amd64-other-openrc-20261206T170153Z.tar.xz 1024' > "$TEST_ROOT/wrong-profile.payload"
assert_failure 'profile substitution rejection' STAGE3_PARSE_LATEST_METADATA "$TEST_ROOT/wrong-profile.payload"

source_root="$TEST_ROOT/rootfs"
mkdir -p "$source_root/etc" "$source_root/usr" "$source_root/var" "$source_root/root"
printf '%s\n' stage3-test > "$source_root/etc/os-release"
tar --create --xz --file "$TEST_ROOT/stage3-amd64-testing-openrc-20261206T170153Z.tar.xz" -C "$source_root" etc usr var root
printf '%s\n' 'verified contents inventory' | gzip --stdout > "$TEST_ROOT/stage3-amd64-testing-openrc-20261206T170153Z.tar.xz.CONTENTS.gz"
STAGE3_ARCHIVE_FILE="$TEST_ROOT/stage3-amd64-testing-openrc-20261206T170153Z.tar.xz"
STAGE3_ARCHIVE_BASENAME=${STAGE3_ARCHIVE_FILE##*/}
STAGE3_ARCHIVE_SIZE=$(stat --format='%s' "$STAGE3_ARCHIVE_FILE")
STAGE3_MAX_ARCHIVE_SIZE=16777216
STAGE3_SIGNATURE_FILE="$STAGE3_ARCHIVE_FILE.asc"
gpg --batch --yes --local-user "$GENTOO_EBUILD_KEYFINGERPRINT1" --detach-sign --output "$STAGE3_SIGNATURE_FILE" "$STAGE3_ARCHIVE_FILE"
STAGE3_DIGESTS_FILE="$STAGE3_ARCHIVE_FILE.DIGESTS"
sha512_line=$(sha512sum -- "$STAGE3_ARCHIVE_FILE" | awk -v name="$STAGE3_ARCHIVE_BASENAME" '{print $1 "  " name}')
contents_sha512_line=$(sha512sum -- "$TEST_ROOT/stage3-amd64-testing-openrc-20261206T170153Z.tar.xz.CONTENTS.gz" | awk '{print $1 "  stage3-amd64-testing-openrc-20261206T170153Z.tar.xz.CONTENTS.gz"}')
printf '# SHA512 HASH\n%s\n%s\n' "$sha512_line" "$contents_sha512_line" > "$TEST_ROOT/digests.payload"
gpg --batch --yes --local-user "$GENTOO_EBUILD_KEYFINGERPRINT1" --clearsign --output "$STAGE3_DIGESTS_FILE" "$TEST_ROOT/digests.payload"
STAGE3_SHA256_FILE="$STAGE3_ARCHIVE_FILE.sha256"
sha256_line=$(sha256sum -- "$STAGE3_ARCHIVE_FILE" | awk -v name="$STAGE3_ARCHIVE_BASENAME" '{print $1 "  " name}')
printf '%s\n' "$sha256_line" > "$TEST_ROOT/sha256.payload"
gpg --batch --yes --local-user "$GENTOO_EBUILD_KEYFINGERPRINT1" --clearsign --output "$STAGE3_SHA256_FILE" "$TEST_ROOT/sha256.payload"
STAGE3_CONTENTS_FILE="$TEST_ROOT/stage3-amd64-testing-openrc-20261206T170153Z.tar.xz.CONTENTS.gz"
STAGE3_ARCHIVE_SIZE=$(stat --format='%s' "$STAGE3_ARCHIVE_FILE")
assert_success 'detached archive, signed SHA512 and signed SHA256 chain' STAGE3_VERIFY

cp -- "$STAGE3_ARCHIVE_FILE" "$TEST_ROOT/archive.original"
printf X | dd of="$STAGE3_ARCHIVE_FILE" bs=1 seek=0 conv=notrunc status=none
assert_failure 'same-size archive tampering rejection' STAGE3_VERIFY
mv -- "$TEST_ROOT/archive.original" "$STAGE3_ARCHIVE_FILE"

cp -- "$STAGE3_DIGESTS_FILE" "$TEST_ROOT/digests.original"
sed 's/[[:xdigit:]]/0/' "$STAGE3_DIGESTS_FILE" > "$TEST_ROOT/digests.modified"
cp -- "$TEST_ROOT/digests.modified" "$STAGE3_DIGESTS_FILE"
assert_failure 'modified signed DIGESTS rejection' STAGE3_VERIFY
mv -- "$TEST_ROOT/digests.original" "$STAGE3_DIGESTS_FILE"

cp -- "$STAGE3_DIGESTS_FILE" "$TEST_ROOT/digests.valid"
printf '# SHA512 HASH\n%s  %s\n' "$(printf '0%.0s' {1..128})" "$STAGE3_ARCHIVE_BASENAME" > "$TEST_ROOT/digests.wrong.payload"
gpg --batch --yes --local-user "$GENTOO_EBUILD_KEYFINGERPRINT1" --clearsign --output "$STAGE3_DIGESTS_FILE" "$TEST_ROOT/digests.wrong.payload"
assert_failure 'signed but incorrect SHA512 digest rejection' STAGE3_VERIFY
mv -- "$TEST_ROOT/digests.valid" "$STAGE3_DIGESTS_FILE"

cp -- "$STAGE3_SHA256_FILE" "$TEST_ROOT/sha256.valid"
printf '%s  %s\n' "$(printf '0%.0s' {1..64})" "$STAGE3_ARCHIVE_BASENAME" > "$TEST_ROOT/sha256.wrong.payload"
gpg --batch --yes --local-user "$GENTOO_EBUILD_KEYFINGERPRINT1" --clearsign --output "$STAGE3_SHA256_FILE" "$TEST_ROOT/sha256.wrong.payload"
assert_failure 'signed but incorrect SHA256 digest rejection' STAGE3_VERIFY
mv -- "$TEST_ROOT/sha256.valid" "$STAGE3_SHA256_FILE"

original_signer=$GENTOO_EBUILD_KEYFINGERPRINT3
GENTOO_EBUILD_KEYFINGERPRINT3=0000000000000000000000000000000000000000
assert_failure 'unexpected signing subkey rejection' STAGE3_VERIFY
GENTOO_EBUILD_KEYFINGERPRINT3=$original_signer

STAGE3_TARGET="$TEST_ROOT/target"
mkdir -p -- "$STAGE3_TARGET/boot/lost+found" "$STAGE3_TARGET/lost+found"
assert_success 'verified Stage 3 archive extraction and publication' STAGE3_EXTRACT
[[ -d "$STAGE3_TARGET/etc" && -d "$STAGE3_TARGET/usr" && -d "$STAGE3_TARGET/var" && -d "$STAGE3_TARGET/root" ]] || fail 'extracted root filesystem directories are missing'
[[ -f "$STAGE3_TARGET/$STAGE3_ARCHIVE_BASENAME" ]] || fail 'verified archive was not published'
pass 'verified archive and root filesystem were published'

printf '%s\n' 'All Stage 3 verification tests passed.'
