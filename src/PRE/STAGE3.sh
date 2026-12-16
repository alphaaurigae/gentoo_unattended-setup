# Variables defined in: var/1_PRE_main.sh && var/var_main.sh unless noted otherwise behind the var line / func

# https://wiki.gentoo.org/wiki/Handbook:AMD64/Installation/Stage#Choosing_a_stage_tarball
# https://wiki.gentoo.org/wiki/Handbook:AMD64/Installation/Stage#Unpacking_the_stage_tarball
# http://distfiles.gentoo.org/releases/amd64/autobuilds/"$STAGE3_FILENAME"

STAGE3_ERROR() {
	printf 'ERROR: %s\n' "$*" >&2
	return 1
}

STAGE3_INFO() {
	printf '%s\n' "$*"
}

STAGE3_REQUIRE_COMMANDS() {
	local command_name
	for command_name in "$@"; do
		command -v "$command_name" >/dev/null 2>&1 || {
			STAGE3_ERROR "Required command is unavailable: $command_name"
			return 1
		}
	done
}

STAGE3_VALIDATE_FINGERPRINT() {
	[[ "${1:-}" =~ ^[[:xdigit:]]{40}$ ]]
}

STAGE3_VALIDATE_CONFIG() {
	local profile
	local maximum_size
	[[ "${EUID:-$(id -u)}" == 0 ]] || {
		STAGE3_ERROR 'Stage 3 preparation requires root privileges.'
		return 1
	}
	[[ "${SYSINITVAR:-}" == openrc || "${SYSINITVAR:-}" == systemd ]] || {
		STAGE3_ERROR "Unsupported SYSINITVAR: '${SYSINITVAR:-}'"
		return 1
	}
	[[ "${STAGE3TAG:-}" == "hardened-$SYSINITVAR" || "${STAGE3TAG:-}" == "$SYSINITVAR" ]] || {
		STAGE3_ERROR "Invalid STAGE3TAG: '${STAGE3TAG:-}'"
		return 1
	}
	[[ "${STAGE3DEFAULT:-}" =~ ^latest-stage3-amd64-[a-z0-9.+-]+$ ]] || {
		STAGE3_ERROR "Invalid STAGE3DEFAULT: '${STAGE3DEFAULT:-}'"
		return 1
	}
	profile=${STAGE3DEFAULT#latest-stage3-amd64-}
	[[ "$STAGE3DEFAULT" == "latest-stage3-amd64-$STAGE3TAG" ]] || {
		STAGE3_ERROR "STAGE3DEFAULT and STAGE3TAG disagree: '$STAGE3DEFAULT' versus '$STAGE3TAG'"
		return 1
	}
	[[ -n "$profile" && "$profile" != *..* ]] || {
		STAGE3_ERROR "Invalid Stage 3 profile: '$profile'"
		return 1
	}
	[[ "${GENTOO_RELEASE_URL:-}" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._~+/-]*)?$ ]] || {
		STAGE3_ERROR "GENTOO_RELEASE_URL must be an HTTPS base URL: '${GENTOO_RELEASE_URL:-}'"
		return 1
	}
	[[ "$GENTOO_RELEASE_URL" != *..* ]] || {
		STAGE3_ERROR 'GENTOO_RELEASE_URL must not contain parent-directory components.'
		return 1
	}
	[[ "${GPG_KEYSERV:-}" =~ ^hkps://[A-Za-z0-9.-]+(:[0-9]+)?$ ]] || {
		STAGE3_ERROR "GPG_KEYSERV must be an HKPS keyserver URL: '${GPG_KEYSERV:-}'"
		return 1
	}
	STAGE3_VALIDATE_FINGERPRINT "${GENTOO_EBUILD_KEYFINGERPRINT1:-}" || {
		STAGE3_ERROR 'GENTOO_EBUILD_KEYFINGERPRINT1 must contain a complete 40-character fingerprint.'
		return 1
	}
	STAGE3_VALIDATE_FINGERPRINT "${GENTOO_EBUILD_KEYFINGERPRINT3:-}" || {
		STAGE3_ERROR 'GENTOO_EBUILD_KEYFINGERPRINT3 must contain a complete 40-character fingerprint.'
		return 1
	}
	[[ -n "${CHROOTX:-}" && "$CHROOTX" == /* && "$CHROOTX" != / && ! -L "$CHROOTX" && -d "$CHROOTX" ]] || {
		STAGE3_ERROR "CHROOTX must be an existing absolute directory and must not be a symlink: '${CHROOTX:-}'"
		return 1
	}
	STAGE3_TARGET=$(realpath -e -- "$CHROOTX") || {
		STAGE3_ERROR "Cannot resolve CHROOTX: '$CHROOTX'"
		return 1
	}
	[[ "$STAGE3_TARGET" != / ]] || {
		STAGE3_ERROR 'Refusing to use the live system root as the Stage 3 target.'
		return 1
	}
	mountpoint -q -- "$STAGE3_TARGET" || {
		STAGE3_ERROR "CHROOTX is not an exact mountpoint: '$STAGE3_TARGET'"
		return 1
	}
	STAGE3_MOUNT_TARGET=$(findmnt --raw --noheadings --output TARGET --mountpoint "$STAGE3_TARGET" 2>/dev/null) || {
		STAGE3_ERROR "Cannot inspect the CHROOTX mount: '$STAGE3_TARGET'"
		return 1
	}
	[[ "$STAGE3_MOUNT_TARGET" == "$STAGE3_TARGET" ]] || {
		STAGE3_ERROR "CHROOTX mountpoint mismatch: expected '$STAGE3_TARGET', got '$STAGE3_MOUNT_TARGET'"
		return 1
	}
	[[ -w "$STAGE3_TARGET" ]] || {
		STAGE3_ERROR "CHROOTX is not writable: '$STAGE3_TARGET'"
		return 1
	}
	maximum_size=${STAGE3_MAX_ARCHIVE_SIZE:-8589934592}
	[[ "$maximum_size" =~ ^[1-9][0-9]{0,10}$ ]] || {
		STAGE3_ERROR "Invalid STAGE3_MAX_ARCHIVE_SIZE: '$maximum_size'"
		return 1
	}
	STAGE3_MAX_ARCHIVE_SIZE=$maximum_size
	STAGE3_PROFILE=$profile
	return 0
}

STAGE3_CURL_DOWNLOAD() {
	local url=$1
	local destination=$2
	local maximum_size=$3
	local part_file="${destination}.part"
	local http_code=''
	local curl_status=0
	[[ "$url" == https://* ]] || {
		STAGE3_ERROR "Refusing non-HTTPS download URL: '$url'"
		return 1
	}
	rm -f -- "$part_file" "$destination"
	http_code=$(curl \
		--silent \
		--show-error \
		--fail \
		--location \
		--proto '=https' \
		--proto-redir '=https' \
		--tlsv1.2 \
		--connect-timeout 20 \
		--speed-time 120 \
		--speed-limit 1024 \
		--max-time 7200 \
		--retry 3 \
		--retry-delay 2 \
		--retry-connrefused \
		--max-filesize "$maximum_size" \
		--output "$part_file" \
		--write-out '%{http_code}' \
		-- "$url") || curl_status=$?
	if ((curl_status != 0)); then
		rm -f -- "$part_file"
		STAGE3_ERROR "Download failed (curl=$curl_status, HTTP=${http_code:-unknown}): $url"
		return 1
	fi
	[[ "$http_code" == 200 && -s "$part_file" ]] || {
		rm -f -- "$part_file"
		STAGE3_ERROR "Unexpected HTTP response or empty download (HTTP=$http_code): $url"
		return 1
	}
	local actual_size
	actual_size=$(stat --format='%s' -- "$part_file") || {
		rm -f -- "$part_file"
		STAGE3_ERROR "Cannot determine downloaded file size: '$part_file'"
		return 1
	}
	[[ "$actual_size" =~ ^[0-9]+$ ]] && ((actual_size > 0 && actual_size <= maximum_size)) || {
		rm -f -- "$part_file"
		STAGE3_ERROR "Downloaded file has an invalid size ($actual_size bytes): $url"
		return 1
	}
	mv -- "$part_file" "$destination" || {
		rm -f -- "$part_file" "$destination"
		STAGE3_ERROR "Cannot publish downloaded file: '$destination'"
		return 1
	}
	return 0
}

STAGE3_CURL_DOWNLOAD_OPTIONAL() {
	local url=$1
	local destination=$2
	local maximum_size=$3
	local part_file="${destination}.part"
	local http_code=''
	local curl_status=0
	rm -f -- "$part_file" "$destination"
	http_code=$(curl \
		--silent \
		--show-error \
		--fail \
		--location \
		--proto '=https' \
		--proto-redir '=https' \
		--tlsv1.2 \
		--connect-timeout 20 \
		--speed-time 120 \
		--speed-limit 1024 \
		--max-time 7200 \
		--retry 2 \
		--retry-delay 2 \
		--retry-connrefused \
		--max-filesize "$maximum_size" \
		--output "$part_file" \
		--write-out '%{http_code}' \
		-- "$url") || curl_status=$?
	if ((curl_status != 0)); then
		rm -f -- "$part_file"
		if [[ "$http_code" == 404 ]]; then
			return 2
		fi
		STAGE3_ERROR "Optional download failed (curl=$curl_status, HTTP=${http_code:-unknown}): $url"
		return 1
	fi
	[[ "$http_code" == 200 && -s "$part_file" ]] || {
		rm -f -- "$part_file"
		STAGE3_ERROR "Unexpected HTTP response or empty optional download (HTTP=$http_code): $url"
		return 1
	}
	local actual_size
	actual_size=$(stat --format='%s' -- "$part_file") || {
		rm -f -- "$part_file"
		STAGE3_ERROR "Cannot determine optional download size: '$part_file'"
		return 1
	}
	[[ "$actual_size" =~ ^[0-9]+$ ]] && ((actual_size > 0 && actual_size <= maximum_size)) || {
		rm -f -- "$part_file"
		STAGE3_ERROR "Optional download has an invalid size ($actual_size bytes): $url"
		return 1
	}
	mv -- "$part_file" "$destination" || {
		rm -f -- "$part_file" "$destination"
		STAGE3_ERROR "Cannot publish optional download: '$destination'"
		return 1
	}
	return 0
}

STAGE3_GPG_STATUS_VALIDATE() {
	local status_file=$1
	local expected_signer=${GENTOO_EBUILD_KEYFINGERPRINT3^^}
	local expected_primary=${GENTOO_EBUILD_KEYFINGERPRINT1^^}
	awk -v expected_signer="$expected_signer" -v expected_primary="$expected_primary" '
		$1 == "[GNUPG:]" {
			if ($2 == "VALIDSIG") {
				valid_count++
				if (toupper($3) != expected_signer || toupper($12) != expected_primary || NF < 12 || $10 !~ /^(8|9|10)$/) {
					invalid = 1
				}
			}
			if ($2 == "BADSIG" || $2 == "ERRSIG" || $2 == "NO_PUBKEY" || $2 == "EXPSIG" || $2 == "EXPKEYSIG" || $2 == "REVKEYSIG" || $2 == "KEYEXPIRED" || $2 == "SIGEXPIRED" || $2 == "KEYREVOKED" || $2 == "BADARMOR" || $2 == "NODATA" || $2 == "FAILURE") {
				invalid = 1
			}
		}
		END {
			exit !(valid_count == 1 && invalid == 0)
		}
	' "$status_file"
}

STAGE3_GPG_VERIFY_CLEAR_SIGNED() {
	local signed_file=$1
	local cleartext_file=$2
	local status_file=$3
	local gpg_status=0
	rm -f -- "$cleartext_file" "$status_file"
	gpg --batch --no-options --no-auto-key-retrieve --homedir "$STAGE3_GNUPGHOME" --status-fd 3 --output "$cleartext_file" --decrypt "$signed_file" 3>"$status_file" || gpg_status=$?
	if ((gpg_status != 0)) || ! STAGE3_GPG_STATUS_VALIDATE "$status_file"; then
		rm -f -- "$cleartext_file"
		STAGE3_ERROR "Clear-signed Gentoo metadata failed signature or signer validation: '$signed_file'"
		return 1
	fi
	return 0
}

STAGE3_GPG_VERIFY_DETACHED() {
	local signature_file=$1
	local data_file=$2
	local status_file=$3
	local gpg_status=0
	gpg --batch --no-options --no-auto-key-retrieve --homedir "$STAGE3_GNUPGHOME" --status-fd 3 --verify "$signature_file" "$data_file" 3>"$status_file" || gpg_status=$?
	if ((gpg_status != 0)) || ! STAGE3_GPG_STATUS_VALIDATE "$status_file"; then
		STAGE3_ERROR "Detached Gentoo signature failed verification or signer validation: '$signature_file'"
		return 1
	fi
	return 0
}

STAGE3_VALIDATE_RELEASE_KEY() {
	local key_records=$1
	local now
	now=$(date +%s) || return 1
	awk -F: -v primary="${GENTOO_EBUILD_KEYFINGERPRINT1^^}" -v signing="${GENTOO_EBUILD_KEYFINGERPRINT3^^}" -v now="$now" '
		$1 == "pub" {
			pub_count++
			kind = "pub"
			validity = $2
			expiry = $7
			capabilities = $12
			next
		}
		$1 == "sub" {
			kind = "sub"
			validity = $2
			expiry = $7
			capabilities = $12
			next
		}
		$1 == "fpr" {
			fingerprint = toupper($10)
			if (kind == "pub" && fingerprint == primary) {
				primary_count++
				if (validity == "r" || validity == "e" || validity == "d" || validity == "i" || (expiry ~ /^[0-9]+$/ && expiry > 0 && expiry <= now) || capabilities !~ /c/) {
					invalid = 1
				}
			}
			if (kind == "sub" && fingerprint == signing) {
				signing_count++
				if (validity == "r" || validity == "e" || validity == "d" || validity == "i" || (expiry ~ /^[0-9]+$/ && expiry > 0 && expiry <= now) || capabilities !~ /s/) {
					invalid = 1
				}
			}
			kind = ""
		}
		END {
			exit !(pub_count == 1 && primary_count == 1 && signing_count == 1 && invalid == 0)
		}
	' "$key_records"
}

STAGE3_IMPORT_RELEASE_KEY() {
	local key_records="$STAGE3_WORKDIR/release-key.colons"
	gpg --batch --no-options --no-auto-key-retrieve --homedir "$STAGE3_GNUPGHOME" --keyserver "$GPG_KEYSERV" --keyserver-options timeout=20 --recv-keys "$GENTOO_EBUILD_KEYFINGERPRINT1" || {
		STAGE3_ERROR "Cannot retrieve the pinned Gentoo release key from $GPG_KEYSERV"
		return 1
	}
	gpg --batch --no-options --homedir "$STAGE3_GNUPGHOME" --with-colons --fingerprint --list-keys "$GENTOO_EBUILD_KEYFINGERPRINT1" >"$key_records" || {
		STAGE3_ERROR 'Cannot inspect the imported Gentoo release key.'
		return 1
	}
	STAGE3_VALIDATE_RELEASE_KEY "$key_records" || {
		STAGE3_ERROR 'Imported Gentoo release key does not contain the expected current primary key and signing subkey.'
		return 1
	}
	STAGE3_INFO "Validated Gentoo primary key ${GENTOO_EBUILD_KEYFINGERPRINT1^^} and signing subkey ${GENTOO_EBUILD_KEYFINGERPRINT3^^}."
	return 0
}

STAGE3_PARSE_LATEST_METADATA() {
	local payload_file=$1
	local record_count=0
	local relative_path=''
	local archive_size=''
	local timestamp=''
	local filename=''
	local metadata_timestamp=''
	local metadata_timestamp_count=0
	while IFS= read -r line || [[ -n "$line" ]]; do
		if [[ "$line" == '# ts='* ]]; then
			metadata_timestamp=${line#\# ts=}
			[[ "$metadata_timestamp" =~ ^[1-9][0-9]{9}$ ]] || {
				STAGE3_ERROR "Invalid signed metadata timestamp: '$metadata_timestamp'"
				return 1
			}
			((metadata_timestamp_count += 1))
			continue
		fi
		[[ -z "$line" || "$line" == \#* ]] && continue
		local parsed_path parsed_size extra
		read -r parsed_path parsed_size extra <<<"$line"
		[[ -n "$parsed_path" && -n "$parsed_size" && -z "${extra:-}" ]] || {
			STAGE3_ERROR "Malformed signed Stage 3 metadata record: '$line'"
			return 1
		}
		((record_count += 1))
		relative_path=$parsed_path
		archive_size=$parsed_size
	done < "$payload_file"
	((record_count == 1 && metadata_timestamp_count == 1)) || {
		STAGE3_ERROR "Expected exactly one Stage 3 metadata record and timestamp, received $record_count records and $metadata_timestamp_count timestamps."
		return 1
	}
	local now maximum_metadata_age
	now=$(date +%s) || return 1
	maximum_metadata_age=${STAGE3_METADATA_MAX_AGE_SECONDS:-2592000}
	[[ "$maximum_metadata_age" =~ ^[1-9][0-9]{0,8}$ ]] || {
		STAGE3_ERROR "Invalid STAGE3_METADATA_MAX_AGE_SECONDS: '$maximum_metadata_age'"
		return 1
	}
	((metadata_timestamp <= now + 300)) || {
		STAGE3_ERROR 'Signed Stage 3 metadata timestamp is too far in the future.'
		return 1
	}
	((now - metadata_timestamp <= maximum_metadata_age)) || {
		STAGE3_ERROR 'Signed Stage 3 metadata is older than the permitted freshness window.'
		return 1
	}
	[[ "$relative_path" != /* && "$relative_path" != *..* && "$relative_path" != *\\* && "$relative_path" != *'?'* && "$relative_path" != *'#'* ]] || {
		STAGE3_ERROR "Unsafe path in signed Stage 3 metadata: '$relative_path'"
		return 1
	}
	[[ "$archive_size" =~ ^[1-9][0-9]{0,10}$ ]] || {
		STAGE3_ERROR "Invalid archive size in signed Stage 3 metadata: '$archive_size'"
		return 1
	}
	((archive_size <= STAGE3_MAX_ARCHIVE_SIZE)) || {
		STAGE3_ERROR "Signed Stage 3 archive size exceeds configured maximum: $archive_size"
		return 1
	}
	[[ "$relative_path" == */* && "${relative_path#*/}" != */* ]] || {
		STAGE3_ERROR "Unexpected Stage 3 metadata path: '$relative_path'"
		return 1
	}
	timestamp=${relative_path%%/*}
	filename=${relative_path#*/}
	[[ "$timestamp" =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || {
		STAGE3_ERROR "Invalid autobuild timestamp directory: '$timestamp'"
		return 1
	}
	[[ "$filename" == "stage3-amd64-${STAGE3_PROFILE}-"* ]] || {
		STAGE3_ERROR "Signed archive does not match configured profile '${STAGE3_PROFILE}': '$filename'"
		return 1
	}
	local filename_timestamp=${filename#"stage3-amd64-${STAGE3_PROFILE}-"}
	[[ "$filename_timestamp" == "$timestamp.tar.xz" ]] || {
		STAGE3_ERROR "Archive timestamp or filename does not match its signed directory: '$relative_path'"
		return 1
	}
	STAGE3_RELATIVE_PATH=$relative_path
	STAGE3_ARCHIVE_BASENAME=$filename
	STAGE3_ARCHIVE_SIZE=$archive_size
	STAGE3_AUTOBUILD_TIMESTAMP=$timestamp
	STAGE3_FILENAME=${filename%.tar.xz}
	STAGE3_FILEPATH=${relative_path%.tar.xz}
	return 0
}

STAGE3_PARSE_SIGNED_SHA256() {
	local payload_file=$1
	local filename=$2
	LC_ALL=C awk -v expected="$filename" '
		{
			sub(/\r$/, "", $0)
			if (NF >= 2) {
				name = $2
				sub(/^\*/, "", name)
				if (name == expected) {
					count++
					if (NF != 2 || length($1) != 64 || $1 ~ /[^[:xdigit:]]/) {
						invalid = 1
					} else {
						digest = tolower($1)
					}
				}
			}
		}
		END {
			if (count != 1 || invalid) {
				exit 1
			}
			print digest
		}
	' "$payload_file"
}

STAGE3_PARSE_SIGNED_SHA512() {
	local payload_file=$1
	local filename=$2
	LC_ALL=C awk -v expected="$filename" '
		{
			sub(/\r$/, "", $0)
			header = toupper($0)
			if (header ~ /^#[[:space:]]*SHA512[[:space:]]+HASH[[:space:]]*$/) {
				algorithm = "SHA512"
				next
			}
			if (header ~ /^#[[:space:]]*[[:alnum:]_-]+[[:space:]]+HASH[[:space:]]*$/) {
				algorithm = "OTHER"
				next
			}
			if (algorithm == "SHA512" && NF >= 2) {
				name = $2
				sub(/^\*/, "", name)
				if (name == expected) {
					count++
					if (NF != 2 || length($1) != 128 || $1 ~ /[^[:xdigit:]]/) {
						invalid = 1
					} else {
						digest = tolower($1)
					}
				}
			}
		}
		END {
			if (count != 1 || invalid) {
				exit 1
			}
			print digest
		}
	' "$payload_file"
}

STAGE3_VERIFY_DIGESTS() {
	local archive=$1
	local signed_digests=$2
	local verified_digests="$STAGE3_WORKDIR/$(basename -- "$signed_digests").verified"
	local actual_sha512 expected_sha512
	local contents_file="${STAGE3_CONTENTS_FILE:-}"
	local contents_digest expected_contents_digest actual_contents_digest
	STAGE3_GPG_VERIFY_CLEAR_SIGNED "$signed_digests" "$verified_digests" "$STAGE3_WORKDIR/digests.status" || return 1
	expected_sha512=$(STAGE3_PARSE_SIGNED_SHA512 "$verified_digests" "$(basename -- "$archive")") || {
		STAGE3_ERROR 'The authenticated DIGESTS file does not contain exactly one SHA512 entry for the selected archive.'
		return 1
	}
	actual_sha512=$(sha512sum -- "$archive" | awk '{print tolower($1)}') || {
		STAGE3_ERROR 'Cannot calculate the Stage 3 SHA512 checksum.'
		return 1
	}
	[[ "$actual_sha512" == "$expected_sha512" ]] || {
		STAGE3_ERROR "Stage 3 SHA512 mismatch: expected $expected_sha512, calculated $actual_sha512"
		return 1
	}
	STAGE3_INFO 'Authenticated SHA512 checksum: OK'
	if [[ -n "$contents_file" && -f "$contents_file" ]]; then
		expected_contents_digest=$(STAGE3_PARSE_SIGNED_SHA512 "$verified_digests" "$(basename -- "$contents_file")") || {
			STAGE3_ERROR 'The authenticated DIGESTS file does not contain exactly one SHA512 entry for the downloaded CONTENTS file.'
			return 1
		}
		actual_contents_digest=$(sha512sum -- "$contents_file" | awk '{print tolower($1)}') || {
			STAGE3_ERROR 'Cannot calculate the Stage 3 CONTENTS SHA512 checksum.'
			return 1
		}
		[[ "$actual_contents_digest" == "$expected_contents_digest" ]] || {
			STAGE3_ERROR "Stage 3 CONTENTS SHA512 mismatch: expected $expected_contents_digest, calculated $actual_contents_digest"
			return 1
		}
		STAGE3_INFO 'Authenticated CONTENTS SHA512 checksum: OK'
	fi
	STAGE3_VERIFIED_DIGESTS=$verified_digests
	return 0
}

STAGE3_VERIFY_SHA256() {
	local archive=$1
	local signed_sha256=$2
	local verified_sha256="$STAGE3_WORKDIR/$(basename -- "$signed_sha256").verified"
	local expected_sha256 actual_sha256
	STAGE3_GPG_VERIFY_CLEAR_SIGNED "$signed_sha256" "$verified_sha256" "$STAGE3_WORKDIR/sha256.status" || return 1
	expected_sha256=$(STAGE3_PARSE_SIGNED_SHA256 "$verified_sha256" "$(basename -- "$archive")") || {
		STAGE3_ERROR 'The authenticated SHA256 file does not contain exactly one SHA256 entry for the selected archive.'
		return 1
	}
	actual_sha256=$(sha256sum -- "$archive" | awk '{print tolower($1)}') || {
		STAGE3_ERROR 'Cannot calculate the Stage 3 SHA256 checksum.'
		return 1
	}
	[[ "$actual_sha256" == "$expected_sha256" ]] || {
		STAGE3_ERROR "Stage 3 SHA256 mismatch: expected $expected_sha256, calculated $actual_sha256"
		return 1
	}
	STAGE3_INFO 'Authenticated SHA256 checksum: OK'
	STAGE3_VERIFIED_SHA256=$verified_sha256
	return 0
}

STAGE3_FETCH() {
	local metadata_url metadata_file metadata_payload archive_url archive_file
	local signature_file digests_file contents_file sha256_file
	local optional_status
	metadata_url="${GENTOO_RELEASE_URL%/}/${STAGE3DEFAULT}.txt"
	metadata_file="$STAGE3_WORKDIR/$STAGE3DEFAULT.txt"
	metadata_payload="$STAGE3_WORKDIR/$STAGE3DEFAULT.payload"
	STAGE3_INFO "Downloading signed release metadata: $metadata_url"
	STAGE3_CURL_DOWNLOAD "$metadata_url" "$metadata_file" 1048576 || return 1
	STAGE3_GPG_VERIFY_CLEAR_SIGNED "$metadata_file" "$metadata_payload" "$STAGE3_WORKDIR/metadata.status" || return 1
	STAGE3_PARSE_LATEST_METADATA "$metadata_payload" || return 1
	STAGE3_INFO "Selected autobuild: $STAGE3_RELATIVE_PATH ($STAGE3_ARCHIVE_SIZE bytes)"
	archive_url="${GENTOO_RELEASE_URL%/}/$STAGE3_RELATIVE_PATH"
	archive_file="$STAGE3_WORKDIR/$STAGE3_ARCHIVE_BASENAME"
	signature_file="$archive_file.asc"
	digests_file="$archive_file.DIGESTS"
	contents_file="$archive_file.CONTENTS.gz"
	sha256_file="$archive_file.sha256"
	STAGE3_CURL_DOWNLOAD "$archive_url" "$archive_file" "$STAGE3_ARCHIVE_SIZE" || return 1
	local actual_size
	actual_size=$(stat --format='%s' -- "$archive_file") || return 1
	[[ "$actual_size" == "$STAGE3_ARCHIVE_SIZE" ]] || {
		STAGE3_ERROR "Archive size mismatch: signed metadata says $STAGE3_ARCHIVE_SIZE bytes, downloaded $actual_size bytes."
		return 1
	}
	STAGE3_CURL_DOWNLOAD "${archive_url}.asc" "$signature_file" 1048576 || return 1
	STAGE3_CURL_DOWNLOAD "${archive_url}.DIGESTS" "$digests_file" 4194304 || return 1
	if STAGE3_CURL_DOWNLOAD_OPTIONAL "${archive_url}.CONTENTS.gz" "$contents_file" 33554432; then
		optional_status=0
	else
		optional_status=$?
	fi
	((optional_status == 0 || optional_status == 2)) || return 1
	if STAGE3_CURL_DOWNLOAD_OPTIONAL "${archive_url}.sha256" "$sha256_file" 1048576; then
		optional_status=0
	else
		optional_status=$?
	fi
	((optional_status == 0 || optional_status == 2)) || return 1
	STAGE3_ARCHIVE_FILE=$archive_file
	STAGE3_SIGNATURE_FILE=$signature_file
	STAGE3_DIGESTS_FILE=$digests_file
	STAGE3_CONTENTS_FILE=$contents_file
	STAGE3_SHA256_FILE=$sha256_file
	STAGE3_INFO 'Stage 3 downloads completed.'
	return 0
}

STAGE3_VERIFY() {
	local actual_size
	actual_size=$(stat --format='%s' -- "$STAGE3_ARCHIVE_FILE") || return 1
	[[ "$actual_size" == "$STAGE3_ARCHIVE_SIZE" ]] || {
		STAGE3_ERROR "Stage 3 archive size changed before verification: expected $STAGE3_ARCHIVE_SIZE, found $actual_size"
		return 1
	}
	STAGE3_GPG_VERIFY_DETACHED "$STAGE3_SIGNATURE_FILE" "$STAGE3_ARCHIVE_FILE" "$STAGE3_WORKDIR/archive.status" || return 1
	STAGE3_INFO 'Detached Stage 3 archive signature: OK'
	STAGE3_VERIFY_DIGESTS "$STAGE3_ARCHIVE_FILE" "$STAGE3_DIGESTS_FILE" || return 1
	if [[ -f "$STAGE3_SHA256_FILE" ]]; then
		STAGE3_VERIFY_SHA256 "$STAGE3_ARCHIVE_FILE" "$STAGE3_SHA256_FILE" || return 1
	else
		STAGE3_INFO 'No signed SHA256 sidecar is published for this autobuild; the authenticated SHA512 DIGESTS entry was verified.'
	fi
	if [[ -f "$STAGE3_CONTENTS_FILE" ]]; then
		gzip --test -- "$STAGE3_CONTENTS_FILE" || {
			STAGE3_ERROR 'The downloaded Stage 3 CONTENTS file is not a valid gzip stream.'
			return 1
		}
	fi
	xz --test -- "$STAGE3_ARCHIVE_FILE" || {
		STAGE3_ERROR 'The Stage 3 archive failed its XZ integrity test.'
		return 1
	}
	tar --list --file "$STAGE3_ARCHIVE_FILE" --xz >/dev/null || {
		STAGE3_ERROR 'The Stage 3 archive cannot be listed by GNU tar.'
		return 1
	}
	STAGE3_INFO 'XZ integrity and GNU tar archive structure: OK'
	return 0
}

STAGE3_PUBLISH_VERIFIED_FILES() {
	local source_file target_file
	local -a files=("$STAGE3_ARCHIVE_FILE" "$STAGE3_SIGNATURE_FILE" "$STAGE3_DIGESTS_FILE")
	[[ -f "$STAGE3_CONTENTS_FILE" ]] && files+=("$STAGE3_CONTENTS_FILE")
	[[ -f "$STAGE3_SHA256_FILE" ]] && files+=("$STAGE3_SHA256_FILE")
	for source_file in "${files[@]}"; do
		target_file="$STAGE3_TARGET/$(basename -- "$source_file")"
		[[ ! -e "$target_file" && ! -L "$target_file" ]] || {
			STAGE3_ERROR "Refusing to overwrite an existing Stage 3 artifact: '$target_file'"
			return 1
		}
	done
	local -a published_files=()
	for source_file in "${files[@]}"; do
		target_file="$STAGE3_TARGET/$(basename -- "$source_file")"
		if ! mv -- "$source_file" "$target_file"; then
			local published_file
			for published_file in "${published_files[@]}"; do
				rm -f -- "$published_file"
			done
			STAGE3_ERROR "Cannot publish verified Stage 3 artifact: '$target_file'"
			return 1
		fi
		published_files+=("$target_file")
	done
	STAGE3_ARCHIVE_FILE="$STAGE3_TARGET/$STAGE3_ARCHIVE_BASENAME"
	return 0
}

STAGE3_VALIDATE_TARGET_CONTENTS() {
	local entry name
	local -a entries=()
	mapfile -d '' -t entries < <(find "$STAGE3_TARGET" -mindepth 1 -maxdepth 1 -print0) || {
		STAGE3_ERROR "Cannot inspect Stage 3 target directory: '$STAGE3_TARGET'"
		return 1
	}
	for entry in "${entries[@]}"; do
		name=${entry##*/}
		case "$name" in
			boot|lost+found)
				[[ -d "$entry" && ! -L "$entry" ]] || {
					STAGE3_ERROR "Unexpected target entry: '$entry'"
					return 1
				}
				local nested_entry
				while IFS= read -r -d '' nested_entry; do
					[[ "$name" == boot && "${nested_entry##*/}" == lost+found && -d "$nested_entry" && ! -L "$nested_entry" ]] || {
						STAGE3_ERROR "The target contains unexpected data: '$nested_entry'"
						return 1
					}
				done < <(find "$entry" -mindepth 1 -maxdepth 1 -print0)
				;;
			*)
				STAGE3_ERROR "Stage 3 target is not empty; unexpected entry: '$entry'"
				return 1
				;;
		esac
	done
	return 0
}

STAGE3_EXTRACT() {
	STAGE3_PUBLISH_VERIFIED_FILES || return 1
	tar --extract --xz --file "$STAGE3_ARCHIVE_FILE" --preserve-permissions --numeric-owner --xattrs --xattrs-include='*.*' --directory "$STAGE3_TARGET" || {
		STAGE3_ERROR 'Stage 3 extraction failed. The target may contain a partially extracted filesystem and must be inspected before retrying.'
		return 1
	}
	[[ -d "$STAGE3_TARGET/etc" && -d "$STAGE3_TARGET/usr" && -d "$STAGE3_TARGET/var" && -d "$STAGE3_TARGET/root" ]] || {
		STAGE3_ERROR 'Stage 3 extraction completed but required root filesystem directories are missing.'
		return 1
	}
	STAGE3_INFO "Stage 3 extracted successfully into '$STAGE3_TARGET'."
	return 0
}

STAGE3() {
	(
		NOTICE_START
		local STAGE3_WORKDIR=''
		local STAGE3_GNUPGHOME=''
		local original_umask
		original_umask=$(umask)
		umask 077
		if ! STAGE3_REQUIRE_COMMANDS curl gpg awk stat sha512sum sha256sum xz tar gzip find findmnt mountpoint realpath mktemp mv date; then
			umask "$original_umask"
			return 1
		fi
		if ! STAGE3_VALIDATE_CONFIG; then
			umask "$original_umask"
			return 1
		fi
		if ! STAGE3_VALIDATE_TARGET_CONTENTS; then
			umask "$original_umask"
			return 1
		fi
		STAGE3_WORKDIR=$(mktemp -d "$STAGE3_TARGET/.gentoo-stage3.XXXXXXXX") || {
			umask "$original_umask"
			STAGE3_ERROR 'Cannot create private Stage 3 working directory on the target filesystem.'
			return 1
		}
		trap 'rm -rf -- "$STAGE3_WORKDIR"; umask "$original_umask"' EXIT
		trap 'exit 129' HUP
		trap 'exit 130' INT
		trap 'exit 143' TERM
		STAGE3_GNUPGHOME="$STAGE3_WORKDIR/gnupg"
		mkdir -m 700 -- "$STAGE3_GNUPGHOME" || return 1
		local stage3_status=0
		STAGE3_IMPORT_RELEASE_KEY || stage3_status=$?
		if ((stage3_status == 0)); then STAGE3_FETCH || stage3_status=$?; fi
		if ((stage3_status == 0)); then STAGE3_VERIFY || stage3_status=$?; fi
		if ((stage3_status == 0)); then STAGE3_EXTRACT || stage3_status=$?; fi
		if ((stage3_status != 0)); then
			STAGE3_ERROR "Stage 3 preparation aborted with status $stage3_status. No unverified archive was extracted."
			return "$stage3_status"
		fi
		NOTICE_END
		return 0
	)
}
