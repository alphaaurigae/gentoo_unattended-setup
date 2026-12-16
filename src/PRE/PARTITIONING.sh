# Variables defined in: g1_PRE_main.sh && var/var_main.sh unless noted otherwise behind the var line / func

DISK_RUN_REQUIRED() {
	printf '%s\n' "RUNNING: $*"
	"$@"
	local status=$?
	if ((status != 0)); then
		printf '%s\n' "ERROR: Command failed with exit status $status: $*" >&2
		return "$status"
	fi
	return 0
}

DISK_VALUE_TO_BYTES() {
	local value=$1
	local amount suffix multiplier
	if [[ "$value" =~ ^([0-9]+)(B|K|M|G|T|KiB|MiB|GiB|TiB|%)?$ ]]; then
		amount=${BASH_REMATCH[1]}
		amount=$((10#$amount))
		suffix=${BASH_REMATCH[2]:-B}
		case "$suffix" in
			B) multiplier=1 ;;
			K) multiplier=1000 ;;
			M) multiplier=$((1000 ** 2)) ;;
			G) multiplier=$((1000 ** 3)) ;;
			T) multiplier=$((1000 ** 4)) ;;
			KiB) multiplier=1024 ;;
			MiB) multiplier=$((1024 ** 2)) ;;
			GiB) multiplier=$((1024 ** 3)) ;;
			TiB) multiplier=$((1024 ** 4)) ;;
			%) printf '%s\n' "$((DISK_SIZE_BYTES * amount / 100))"; return 0 ;;
			*) return 1 ;;
		esac
		printf '%s\n' "$((amount * multiplier))"
		return 0
	fi
	return 1
}

DISK_VALIDATE_RANGE() {
	local name=$1
	local value=$2
	local start end extra start_bytes end_bytes
	read -r start end extra <<<"$value"
	[[ -n "$start" && -n "$end" && -z "${extra:-}" ]] || {
		printf '%s\n' "ERROR: $name must contain exactly a start and end value: '$value'" >&2
		return 1
	}
	start_bytes=$(DISK_VALUE_TO_BYTES "$start") || {
		printf '%s\n' "ERROR: Invalid start value in $name: '$start'" >&2
		return 1
	}
	end_bytes=$(DISK_VALUE_TO_BYTES "$end") || {
		printf '%s\n' "ERROR: Invalid end value in $name: '$end'" >&2
		return 1
	}
	((start_bytes < end_bytes && end_bytes <= DISK_SIZE_BYTES)) || {
		printf '%s\n' "ERROR: Invalid or out-of-disk range in $name: '$value'" >&2
		return 1
	}
}

DISK_VALIDATE_LAYOUT() {
	local grub_start grub_end boot_start boot_end main_start main_end extra
	local grub_start_bytes grub_end_bytes boot_start_bytes boot_end_bytes main_start_bytes main_end_bytes
	DISK_VALIDATE_RANGE GRUB_SIZE "$GRUB_SIZE" || return 1
	DISK_VALIDATE_RANGE BOOT_SIZE "$BOOT_SIZE" || return 1
	DISK_VALIDATE_RANGE MAIN_SIZE "$MAIN_SIZE" || return 1
	read -r grub_start grub_end extra <<<"$GRUB_SIZE"
	read -r boot_start boot_end extra <<<"$BOOT_SIZE"
	read -r main_start main_end extra <<<"$MAIN_SIZE"
	grub_start_bytes=$(DISK_VALUE_TO_BYTES "$grub_start") || return 1
	grub_end_bytes=$(DISK_VALUE_TO_BYTES "$grub_end") || return 1
	boot_start_bytes=$(DISK_VALUE_TO_BYTES "$boot_start") || return 1
	boot_end_bytes=$(DISK_VALUE_TO_BYTES "$boot_end") || return 1
	main_start_bytes=$(DISK_VALUE_TO_BYTES "$main_start") || return 1
	main_end_bytes=$(DISK_VALUE_TO_BYTES "$main_end") || return 1
	((grub_start_bytes >= 1048576 && grub_start_bytes < grub_end_bytes && grub_end_bytes <= boot_start_bytes && boot_start_bytes < boot_end_bytes && boot_end_bytes <= main_start_bytes && main_start_bytes < main_end_bytes && main_end_bytes <= DISK_SIZE_BYTES)) || {
		printf '%s\n' 'ERROR: Partition ranges overlap, are out of order or exceed the target disk.' >&2
		return 1
	}
	case "$FILESYSTEM_BOOT" in
		ext2|ext3|ext4|xfs|btrfs) ;;
		*) printf '%s\n' "ERROR: Unsupported FILESYSTEM_BOOT: '$FILESYSTEM_BOOT'" >&2; return 1 ;;
	esac
	command -v "mkfs.${FILESYSTEM_BOOT}" >/dev/null 2>&1 || {
		printf '%s\n' "ERROR: Filesystem formatter is unavailable: mkfs.${FILESYSTEM_BOOT}" >&2
		return 1
	}
	command -v mkfs.ext4 >/dev/null 2>&1 || {
		printf '%s\n' 'ERROR: mkfs.ext4 is required by the current LVM root setup.' >&2
		return 1
	}
	if [[ "$BOOTINITVAR" == "UEFI" ]]; then
		command -v mkfs.fat >/dev/null 2>&1 || {
			printf '%s\n' 'ERROR: UEFI partitioning requires mkfs.fat.' >&2
			return 1
		}
	fi
	DISK_GRUB_START=$grub_start
	DISK_GRUB_END=$grub_end
	DISK_BOOT_START=$boot_start
	DISK_BOOT_END=$boot_end
	DISK_MAIN_START=$main_start
	DISK_MAIN_END=$main_end
}

DISK_UPDATE_PARTITION_PATHS() {
	local basename separator
	basename=${DISK_DEVICE##*/}
	separator=""
	[[ "$basename" =~ [0-9]$ ]] && separator="p"
	DISK_PARTITION_PREFIX="${DISK_DEVICE}${separator}"
	GRUB_PART="${DISK_PARTITION_PREFIX}1"
	EFI_PART="${DISK_PARTITION_PREFIX}1"
	BOOT_PART="${DISK_PARTITION_PREFIX}2"
	MAIN_PART="${DISK_PARTITION_PREFIX}3"
}

DISK_SOURCE_USES_TARGET() {
	local source=${1%%\[*}
	local depth=${2:-0}
	local resolved device_type backing backing_source
	((depth < 8)) || return 2
	case "$source" in
		UUID=*|PARTUUID=*|LABEL=*|PARTLABEL=*)
			resolved=$(findfs "$source" 2>/dev/null) || return 2
			DISK_SOURCE_USES_TARGET "$resolved" "$depth"
			return $?
			;;
		/dev/*)
			resolved=$(readlink -f -- "$source" 2>/dev/null) || return 2
			[[ -b "$resolved" ]] || return 2
			if lsblk -s -nrpo NAME "$resolved" 2>/dev/null | grep -Fxq -- "$DISK_DEVICE"; then
				return 0
			fi
			device_type=$(lsblk -dnro TYPE "$resolved" 2>/dev/null) || return 2
			if [[ "$device_type" == "loop" ]]; then
				backing=$(losetup --noheadings --raw --output BACK-FILE "$resolved" 2>/dev/null) || return 2
				backing=${backing%\ (deleted)}
				[[ -n "$backing" && -e "$backing" ]] || return 2
				backing_source=$(findmnt -n -o SOURCE --target "$backing" 2>/dev/null) || return 2
				[[ -n "$backing_source" ]] || return 2
				DISK_SOURCE_USES_TARGET "$backing_source" "$((depth + 1))"
				return $?
			fi
			return 1
			;;
		*) return 1 ;;
	esac
}

DISK_CHECK_MOUNTED_PATH() {
	local path=$1
	local source status
	[[ -e "$path" ]] || return 0
	source=$(findmnt -n -o SOURCE --target "$path" 2>/dev/null) || return 2
	[[ -n "$source" ]] || return 2
	if DISK_SOURCE_USES_TARGET "$source"; then
		printf '%s\n' "ERROR: The target disk backs a mounted path: $path ($source)" >&2
		return 1
	else
		status=$?
		((status == 1)) && return 0
		printf '%s\n' "ERROR: Cannot safely resolve mounted path: $path ($source)" >&2
		return 1
	fi
}

DISK_CHECK_MOUNTS() {
	local source status mount_sources option
	mount_sources=$(findmnt -rn -o SOURCE) || return 1
	while IFS= read -r source; do
		[[ -n "$source" ]] || continue
		if DISK_SOURCE_USES_TARGET "$source"; then
			printf '%s\n' "ERROR: The target disk is used by a mounted filesystem: $source" >&2
			return 1
		else
			status=$?
			if ((status == 2)); then
				printf '%s\n' "ERROR: Cannot safely resolve mounted filesystem source: $source" >&2
				return 1
			fi
		fi
	done <<<"$mount_sources"
	local root_options lowerdirs upperdir workdir path
	local -a lowerdir_list
	root_options=$(findmnt -n -o OPTIONS --target /) || return 1
	if [[ "$root_options" == *lowerdir=* ]]; then
		lowerdirs=${root_options#*lowerdir=}
		lowerdirs=${lowerdirs%%,*}
		IFS=: read -ra lowerdir_list <<<"$lowerdirs"
		for path in "${lowerdir_list[@]}"; do
			DISK_CHECK_MOUNTED_PATH "$path" || return 1
		done
	fi
	for option in upperdir workdir; do
		if [[ "$root_options" == *"${option}="* ]]; then
			path=${root_options#*"${option}"=}
			path=${path%%,*}
			DISK_CHECK_MOUNTED_PATH "$path" || return 1
		fi
	done
	return 0
}

DISK_CHECK_BOOT_PARAMETERS() {
	local token source status command_line
	local -a boot_tokens
	[[ -r /proc/cmdline ]] || {
		printf '%s\n' 'ERROR: Cannot inspect /proc/cmdline to protect the running live environment.' >&2
		return 1
	}
	command_line=$(< /proc/cmdline) || return 1
	read -r -a boot_tokens <<<"$command_line"
	for token in "${boot_tokens[@]}"; do
		case "$token" in
			root=*|real_root=*|isoboot=*)
				source=${token#*=}
				case "$source" in
					/dev/*|UUID=*|PARTUUID=*|LABEL=*|PARTLABEL=*)
						if DISK_SOURCE_USES_TARGET "$source"; then
							printf '%s\n' "ERROR: The target disk is referenced by the running system boot parameters: $token" >&2
							return 1
						else
							status=$?
							if ((status == 2)); then
								printf '%s\n' "ERROR: Cannot safely resolve running system boot parameter: $token" >&2
								return 1
							fi
						fi
						;;
				esac
				;;
			loop=*)
				source=${token#*=}
				DISK_CHECK_MOUNTED_PATH "$source" || return 1
				;;
		esac
	done
	return 0
}

DISK_CHECK_SWAP() {
	local swap status active_swaps
	active_swaps=$(swapon --noheadings --raw --output NAME) || return 1
	while IFS= read -r swap; do
		[[ "$swap" == /dev/* || "$swap" == UUID=* || "$swap" == PARTUUID=* || "$swap" == LABEL=* || "$swap" == PARTLABEL=* ]] || continue
		if DISK_SOURCE_USES_TARGET "$swap"; then
			printf '%s\n' "ERROR: The target disk is used by active swap: $swap" >&2
			return 1
		else
			status=$?
			if ((status == 2)); then
				printf '%s\n' "ERROR: Cannot safely resolve active swap source: $swap" >&2
				return 1
			fi
		fi
	done <<<"$active_swaps"
	return 0
}

DISK_CHECK_HOLDERS() {
	local node sys_name holder holder_name nodes
	nodes=$(lsblk -nrpo NAME "$DISK_DEVICE") || return 1
	while IFS= read -r node; do
		sys_name=${node##*/}
		[[ -d "/sys/class/block/${sys_name}/holders" ]] || {
			printf '%s\n' "ERROR: Cannot inspect block-device holders for $node." >&2
			return 1
		}
		for holder in "/sys/class/block/${sys_name}/holders/"*; do
			[[ -e "$holder" ]] || continue
			holder_name=${holder##*/}
			printf '%s\n' "ERROR: Active block-device holder detected: $node -> $holder_name" >&2
			printf '%s\n' 'Deactivate only the storage mapping associated with this target disk, then rerun partitioning.' >&2
			return 1
		done
	done <<<"$nodes"
	return 0
}

DISK_VALIDATE_EXISTING_PARTITION_PATHS() {
	local partition parent_name partition_number expected_path
	for partition in "${DISK_EXISTING_PARTITIONS[@]}"; do
		[[ -b "$partition" ]] || {
			printf '%s\n' "ERROR: Existing partition is not a block device: $partition" >&2
			return 1
		}
		parent_name=$(lsblk -dnro PKNAME "$partition") || return 1
		partition_number=$(lsblk -dnro PARTN "$partition") || return 1
		expected_path="${DISK_PARTITION_PREFIX}${partition_number}"
		[[ "/dev/$parent_name" == "$DISK_DEVICE" && "$partition" == "$expected_path" && "$partition_number" =~ ^[0-9]+$ ]] || {
			printf '%s\n' "ERROR: Existing partition path does not match the selected disk: $partition" >&2
			return 1
		}
	done
	return 0
}

DISK_PREFLIGHT() {
	DISK_WIPE_CONFIRMED=0
	DISK_PARTITIONING_ALLOWED=0
	local required_command device_type read_only discard_max partition_rows current_size current_sector
	local required_commands=(lsblk findmnt readlink wipefs sgdisk parted partprobe partx udevadm blockdev dd swapon losetup findfs awk grep)
	for required_command in "${required_commands[@]}"; do
		command -v "$required_command" >/dev/null 2>&1 || {
			printf '%s\n' "ERROR: Required command is unavailable: $required_command" >&2
			return 1
		}
	done
	((EUID == 0)) || {
		printf '%s\n' 'ERROR: Partitioning requires root privileges.' >&2
		return 1
	}
	[[ -n "${HDD1:-}" ]] || {
		printf '%s\n' 'ERROR: HDD1 is empty.' >&2
		return 1
	}
	DISK_REQUESTED_PATH=$HDD1
	DISK_DEVICE=$(readlink -f -- "$HDD1") || {
		printf '%s\n' "ERROR: Cannot resolve HDD1: '$HDD1'" >&2
		return 1
	}
	[[ "$DISK_DEVICE" == /dev/* && -b "$DISK_DEVICE" ]] || {
		printf '%s\n' "ERROR: HDD1 does not resolve to a block device: '$HDD1'" >&2
		return 1
	}
	device_type=$(lsblk -dnro TYPE "$DISK_DEVICE") || return 1
	[[ "$device_type" == disk ]] || {
		printf '%s\n' "ERROR: HDD1 must identify a whole disk. Detected type: '$device_type'" >&2
		return 1
	}
	read_only=$(blockdev --getro "$DISK_DEVICE") || return 1
	[[ "$read_only" == 0 ]] || {
		printf '%s\n' 'ERROR: Target disk is read-only.' >&2
		return 1
	}
	DISK_SIZE_BYTES=$(blockdev --getsize64 "$DISK_DEVICE") || return 1
	DISK_LOGICAL_SECTOR_SIZE=$(blockdev --getss "$DISK_DEVICE") || return 1
	[[ "$DISK_SIZE_BYTES" =~ ^[0-9]+$ && "$DISK_LOGICAL_SECTOR_SIZE" =~ ^[0-9]+$ ]] || {
		printf '%s\n' 'ERROR: Cannot determine target disk geometry.' >&2
		return 1
	}
	((DISK_SIZE_BYTES > 0 && DISK_LOGICAL_SECTOR_SIZE > 0 && DISK_SIZE_BYTES % DISK_LOGICAL_SECTOR_SIZE == 0)) || {
		printf '%s\n' 'ERROR: Invalid target disk size or logical sector size.' >&2
		return 1
	}
	DISK_MAJOR_MINOR=$(lsblk -dnro MAJ:MIN "$DISK_DEVICE") || return 1
	DISK_MODEL=$(lsblk -dnro MODEL "$DISK_DEVICE") || return 1
	DISK_SERIAL=$(lsblk -dnro SERIAL "$DISK_DEVICE") || return 1
	DISK_TRANSPORT=$(lsblk -dnro TRAN "$DISK_DEVICE") || return 1
	DISK_ROTATIONAL=$(lsblk -dnro ROTA "$DISK_DEVICE") || return 1
	DISK_WIPE_STANDARD=${DISK_WIPE_STANDARD^^}
	case "$DISK_WIPE_STANDARD" in
		VM|SSD|HDD) ;;
		*) printf '%s\n' "ERROR: Unknown DISK_WIPE_STANDARD: '$DISK_WIPE_STANDARD'" >&2; return 1 ;;
	esac
	if [[ "$DISK_WIPE_STANDARD" == SSD ]]; then
		command -v blkdiscard >/dev/null 2>&1 || {
			printf '%s\n' 'ERROR: SSD profile requires blkdiscard.' >&2
			return 1
		}
		discard_max=$(lsblk -b -dnro DISC-MAX "$DISK_DEVICE") || return 1
		[[ "$discard_max" =~ ^[0-9]+$ ]] && ((discard_max > 0)) || {
			printf '%s\n' 'ERROR: The target disk does not report discard support.' >&2
			return 1
		}
	fi
	case "${BOOTINITVAR^^}" in
		BIOS|UEFI) BOOTINITVAR=${BOOTINITVAR^^} ;;
		*) printf '%s\n' "ERROR: BOOTINITVAR must be BIOS or UEFI: '$BOOTINITVAR'" >&2; return 1 ;;
	esac
	HDD1=$DISK_DEVICE
	DISK_UPDATE_PARTITION_PATHS || return 1
	DISK_VALIDATE_LAYOUT || return 1
	partition_rows=$(lsblk -nrpo NAME,TYPE "$DISK_DEVICE") || return 1
	mapfile -t DISK_EXISTING_PARTITIONS < <(awk '$2 == "part" {print $1}' <<<"$partition_rows")
	DISK_VALIDATE_EXISTING_PARTITION_PATHS || return 1
	DISK_CHECK_MOUNTS || return 1
	DISK_CHECK_BOOT_PARAMETERS || return 1
	DISK_CHECK_SWAP || return 1
	DISK_CHECK_HOLDERS || return 1
	current_size=$(blockdev --getsize64 "$DISK_DEVICE") || return 1
	current_sector=$(blockdev --getss "$DISK_DEVICE") || return 1
	[[ "$current_size" == "$DISK_SIZE_BYTES" && "$current_sector" == "$DISK_LOGICAL_SECTOR_SIZE" ]] || {
		printf '%s\n' 'ERROR: Target disk geometry changed during preflight.' >&2
		return 1
	}
	return 0
}

DISK_DISPLAY_INFO() {
	printf '\n%s\n' 'TARGET DISK'
	printf 'Configured as: %s\n' "$DISK_REQUESTED_PATH"
	printf 'Resolved to:   %s\n' "$DISK_DEVICE"
	printf 'Size:          %s\n' "$(lsblk -dnro SIZE "$DISK_DEVICE")"
	printf 'Model:         %s\n' "${DISK_MODEL:-Unavailable}"
	printf 'Serial:        %s\n' "${DISK_SERIAL:-Unavailable}"
	printf 'Transport:     %s\n' "${DISK_TRANSPORT:-Unavailable}"
	printf 'Rotational:    %s\n' "${DISK_ROTATIONAL:-Unknown}"
	printf 'Major:Minor:   %s\n' "$DISK_MAJOR_MINOR"
	printf 'Wipe standard: %s\n' "$DISK_WIPE_STANDARD"
	printf '\n%s\n' 'EXISTING PARTITIONS AND SIGNATURES'
	lsblk -o NAME,PATH,TYPE,SIZE,FSTYPE,LABEL,UUID,MOUNTPOINT "$DISK_DEVICE"
	printf '\n%s\n' 'DERIVED PARTITION PATHS'
	printf 'Partition 1: %s\n' "${DISK_PARTITION_PREFIX}1"
	printf 'Partition 2: %s\n' "$BOOT_PART"
	printf 'Partition 3: %s\n' "$MAIN_PART"
	printf '\n'
}

DISK_CONFIRM_WIPE() {
	local confirmation current_device current_major_minor current_size current_serial
	printf '%s\n' "DESTRUCTIVE OPERATION: $DISK_WIPE_STANDARD will erase the selected disk: $DISK_DEVICE" >&2
	printf '%s\n' "Type exactly: WIPE $DISK_DEVICE $DISK_WIPE_STANDARD" >&2
	IFS= read -r -p '> ' confirmation </dev/tty || {
		printf '%s\n' 'ERROR: No interactive terminal available for destructive confirmation.' >&2
		return 1
	}
	[[ "$confirmation" == "WIPE $DISK_DEVICE $DISK_WIPE_STANDARD" ]] || {
		printf '%s\n' 'ERROR: Destructive confirmation did not match. Nothing was wiped.' >&2
		return 1
	}
	current_device=$(readlink -f -- "$DISK_REQUESTED_PATH") || return 1
	current_major_minor=$(lsblk -dnro MAJ:MIN "$DISK_DEVICE") || return 1
	current_size=$(blockdev --getsize64 "$DISK_DEVICE") || return 1
	current_serial=$(lsblk -dnro SERIAL "$DISK_DEVICE") || return 1
	[[ "$current_device" == "$DISK_DEVICE" && -b "$current_device" && "$current_major_minor" == "$DISK_MAJOR_MINOR" && "$current_size" == "$DISK_SIZE_BYTES" && "$current_serial" == "$DISK_SERIAL" ]] || {
		printf '%s\n' 'ERROR: Target disk identity or size changed after confirmation.' >&2
		return 1
	}
	DISK_CHECK_MOUNTS || return 1
	DISK_CHECK_BOOT_PARAMETERS || return 1
	DISK_CHECK_SWAP || return 1
	DISK_CHECK_HOLDERS || return 1
	DISK_WIPE_CONFIRMED=1
}

DISK_WIPE_SIGNATURES() {
	local partition
	for partition in "${DISK_EXISTING_PARTITIONS[@]}"; do
		[[ -b "$partition" ]] || {
			printf '%s\n' "ERROR: Existing partition disappeared during cleanup: $partition" >&2
			return 1
		}
		DISK_RUN_REQUIRED wipefs --all --force "$partition" || return 1
	done
	DISK_RUN_REQUIRED wipefs --all --force "$DISK_DEVICE" || return 1
	DISK_RUN_REQUIRED sgdisk --zap-all "$DISK_DEVICE" || return 1
}

DISK_ZERO_DEVICE() {
	local block_size_bytes=$((16 * 1024 * 1024))
	local full_blocks remainder_bytes remainder_sectors full_sectors
	((block_size_bytes % DISK_LOGICAL_SECTOR_SIZE == 0)) || {
		printf '%s\n' 'ERROR: Zero-write block size is incompatible with the logical sector size.' >&2
		return 1
	}
	full_blocks=$((DISK_SIZE_BYTES / block_size_bytes))
	remainder_bytes=$((DISK_SIZE_BYTES % block_size_bytes))
	((remainder_bytes % DISK_LOGICAL_SECTOR_SIZE == 0)) || {
		printf '%s\n' 'ERROR: Disk size remainder is not aligned to the logical sector size.' >&2
		return 1
	}
	remainder_sectors=$((remainder_bytes / DISK_LOGICAL_SECTOR_SIZE))
	full_sectors=$((full_blocks * block_size_bytes / DISK_LOGICAL_SECTOR_SIZE))
	if ((full_blocks > 0)); then
		DISK_RUN_REQUIRED dd if=/dev/zero of="$DISK_DEVICE" bs=16M count="$full_blocks" conv=fsync status=progress || return 1
	fi
	if ((remainder_sectors > 0)); then
		DISK_RUN_REQUIRED dd if=/dev/zero of="$DISK_DEVICE" bs="$DISK_LOGICAL_SECTOR_SIZE" count="$remainder_sectors" seek="$full_sectors" conv=fsync,notrunc status=progress || return 1
	fi
}

DISK_ZERO_METADATA_REGIONS() {
	local total_sectors metadata_sectors tail_sector
	metadata_sectors=$((16 * 1024 * 1024 / DISK_LOGICAL_SECTOR_SIZE))
	total_sectors=$((DISK_SIZE_BYTES / DISK_LOGICAL_SECTOR_SIZE))
	((total_sectors > metadata_sectors * 2)) || return 0
	DISK_RUN_REQUIRED dd if=/dev/zero of="$DISK_DEVICE" bs="$DISK_LOGICAL_SECTOR_SIZE" count="$metadata_sectors" conv=fsync status=progress || return 1
	tail_sector=$((total_sectors - metadata_sectors))
	DISK_RUN_REQUIRED dd if=/dev/zero of="$DISK_DEVICE" bs="$DISK_LOGICAL_SECTOR_SIZE" count="$metadata_sectors" seek="$tail_sector" conv=fsync,notrunc status=progress || return 1
}

CLEANUP_DISK() {
	[[ -b "${DISK_DEVICE:-}" ]] || {
		printf '%s\n' 'ERROR: Disk cleanup called without a validated target disk.' >&2
		return 1
	}
	[[ "${DISK_WIPE_CONFIRMED:-0}" == 1 ]] || {
		printf '%s\n' 'ERROR: Disk cleanup requires an explicit destructive confirmation.' >&2
		return 1
	}
	DISK_WIPE_CONFIRMED=0
	DISK_CHECK_MOUNTS || return 1
	DISK_CHECK_BOOT_PARAMETERS || return 1
	DISK_CHECK_SWAP || return 1
	DISK_CHECK_HOLDERS || return 1
	DISK_WIPE_SIGNATURES || return 1
	case "$DISK_WIPE_STANDARD" in
		VM)
			DISK_ZERO_METADATA_REGIONS || return 1
			printf '%s\n' 'VM profile: partition metadata and edge metadata regions erased; disk contents are not securely erased.'
			;;
		SSD)
			DISK_RUN_REQUIRED blkdiscard --verbose "$DISK_DEVICE" || return 1
			printf '%s\n' 'SSD profile: whole-device discard completed; this is not a guaranteed secure erase.'
			;;
		HDD)
			DISK_ZERO_DEVICE || return 1
			;;
		*) printf '%s\n' "ERROR: Invalid wipe standard at cleanup time: '$DISK_WIPE_STANDARD'" >&2; return 1 ;;
	esac
	DISK_RUN_REQUIRED blockdev --flushbufs "$DISK_DEVICE" || return 1
	DISK_RUN_REQUIRED blockdev --rereadpt "$DISK_DEVICE" || return 1
	DISK_RUN_REQUIRED partprobe "$DISK_DEVICE" || return 1
	DISK_RUN_REQUIRED udevadm settle || return 1
	local attempt remaining
	for ((attempt = 0; attempt < 10; attempt++)); do
		remaining=$(lsblk -nrpo NAME,TYPE "$DISK_DEVICE" | awk '$2 == "part" {print $1}') || return 1
		[[ -z "$remaining" ]] && break
		sleep 1
	done
	[[ -z "$remaining" ]] || {
		printf '%s\n' "ERROR: Kernel still exposes old partitions after cleanup: $remaining" >&2
		return 1
	}
	DISK_PARTITIONING_ALLOWED=1
	return 0
}

DISK_VERIFY_PARTITION() {
	local path=$1
	local expected_number=$2
	local parent_name partition_number
	[[ -b "$path" ]] || {
		printf '%s\n' "ERROR: Expected partition device was not created: $path" >&2
		return 1
	}
	parent_name=$(lsblk -dnro PKNAME "$path") || return 1
	partition_number=$(lsblk -dnro PARTN "$path") || return 1
	[[ "/dev/$parent_name" == "$DISK_DEVICE" && "$partition_number" == "$expected_number" ]] || {
		printf '%s\n' "ERROR: Partition identity mismatch: $path" >&2
		return 1
	}
	return 0
}

PTABLES() {
	DISK_RUN_REQUIRED partprobe "$DISK_DEVICE" || return 1
	DISK_RUN_REQUIRED partx --update "$DISK_DEVICE" || return 1
	DISK_RUN_REQUIRED udevadm settle || return 1
	local attempt
	for ((attempt = 0; attempt < 10; attempt++)); do
		if [[ -b "$BOOT_PART" && -b "$MAIN_PART" ]]; then
			break
		fi
		sleep 1
	done
	if [[ "$BOOTINITVAR" == BIOS ]]; then
		DISK_VERIFY_PARTITION "$GRUB_PART" 1 || return 1
	else
		DISK_VERIFY_PARTITION "$EFI_PART" 1 || return 1
	fi
	DISK_VERIFY_PARTITION "$BOOT_PART" 2 || return 1
	DISK_VERIFY_PARTITION "$MAIN_PART" 3 || return 1
}

MAKEFS_BOOT() {
	local mkfs_command="mkfs.${FILESYSTEM_BOOT}"
	command -v "$mkfs_command" >/dev/null 2>&1 || {
		printf '%s\n' "ERROR: Filesystem formatter is unavailable: $mkfs_command" >&2
		return 1
	}
	if [[ "$BOOTINITVAR" == UEFI ]]; then
		command -v mkfs.fat >/dev/null 2>&1 || {
			printf '%s\n' 'ERROR: UEFI partitioning requires mkfs.fat.' >&2
			return 1
		}
		DISK_RUN_REQUIRED mkfs.fat -F32 "$EFI_PART" || return 1
	fi
	DISK_RUN_REQUIRED "$mkfs_command" "$BOOT_PART"
}

PARTITIONING_BIOS() { # LVM on LUKS https://wiki.archlinux.org/index.php/GNU_Parted
	[[ "${DISK_PARTITIONING_ALLOWED:-0}" == 1 ]] || {
		printf '%s\n' 'ERROR: BIOS partition creation requires successful disk cleanup.' >&2
		return 1
	}
	DISK_PARTITIONING_ALLOWED=0
	# parted -s $HDD1 rm 1
	# parted -s $HDD1 rm 2
	# parted -s $HDD1 rm 3
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" mklabel gpt || return 1 # GUID Part-Table
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" mkpart primary "$DISK_GRUB_START" "$DISK_GRUB_END" || return 1 # The BIOS boot partition is needed when a GPT partition layout is used with GRUB2 in PC/BIOS mode.
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" name 1 grub || return 1 # https://wiki.gentoo.org/wiki/Handbook:AMD64/Installation/Disks#GPT
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" set 1 bios_grub on || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" mkpart primary "$FILESYSTEM_BOOT" "$DISK_BOOT_START" "$DISK_BOOT_END" || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" name 2 boot || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" set 2 boot on || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" mkpart primary "$FILESYSTEM_MAIN" "$DISK_MAIN_START" "$DISK_MAIN_END" || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" name 3 mainfs || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" set 3 lvm on || return 1
	PTABLES || return 1
	MAKEFS_BOOT
}

PARTITIONING_UEFI() { # EFI + LVM on LUKS
	[[ "${DISK_PARTITIONING_ALLOWED:-0}" == 1 ]] || {
		printf '%s\n' 'ERROR: UEFI partition creation requires successful disk cleanup.' >&2
		return 1
	}
	DISK_PARTITIONING_ALLOWED=0
	# parted -s $HDD1 rm 1
	# parted -s $HDD1 rm 2
	# parted -s $HDD1 rm 3
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" mklabel gpt || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" mkpart primary fat32 "$DISK_GRUB_START" "$DISK_GRUB_END" || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" name 1 efi || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" set 1 esp on || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" set 1 boot on || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" mkpart primary "$FILESYSTEM_BOOT" "$DISK_BOOT_START" "$DISK_BOOT_END" || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" name 2 boot || return 1 # Noot part not required when booting in EFI/UEFI mode.
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" mkpart primary "$FILESYSTEM_MAIN" "$DISK_MAIN_START" "$DISK_MAIN_END" || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" name 3 mainfs || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" set 3 lvm on || return 1
	PTABLES || return 1
	MAKEFS_BOOT
}

PARTITIONING_MAIN() {
	DISK_PREFLIGHT || return 1
	DISK_DISPLAY_INFO
	DISK_CONFIRM_WIPE || return 1
	CLEANUP_DISK || return 1
	case "$BOOTINITVAR" in
		BIOS) PARTITIONING_BIOS ;;
		UEFI) PARTITIONING_UEFI ;;
		*) printf '%s\n' "ERROR: Unsupported BOOTINITVAR: '$BOOTINITVAR'" >&2; return 1 ;;
	esac
}
