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

DISK_GCD() {
	local left=$1
	local right=$2
	local remainder
	while ((right != 0)); do
		remainder=$((left % right))
		left=$right
		right=$remainder
	done
	printf '%s\n' "$left"
}

DISK_LCM() {
	local left=$1
	local right=$2
	local divisor
	((left > 0 && right > 0)) || return 1
	divisor=$(DISK_GCD "$left" "$right") || return 1
	((left / divisor <= 9223372036854775807 / right)) || return 1
	printf '%s\n' "$((left / divisor * right))"
}

DISK_ALIGN_END_EXCLUSIVE() {
	local end_bytes=$1
	local alignment_bytes=$2
	[[ "$end_bytes" =~ ^[0-9]+$ && "$alignment_bytes" =~ ^[0-9]+$ ]] || return 1
	((end_bytes > 0 && alignment_bytes > 0)) || return 1
	printf '%s\n' "$((end_bytes / alignment_bytes * alignment_bytes))"
}

DISK_CREATE_MAIN_PARTITION() {
	local gpt_info last_usable_sector available_end_exclusive main_start_bytes partition_size
	if [[ "$DISK_MAIN_END" == "100%" ]]; then
		gpt_info=$(DISK_CAPTURE_REQUIRED sgdisk --print "$DISK_DEVICE") || return 1
		last_usable_sector=$(sed -nE 's/.*last usable sector is ([0-9]+).*/\1/ip' <<<"$gpt_info")
		[[ "$last_usable_sector" =~ ^[0-9]+$ ]] || {
			printf '%s\n' 'ERROR: Cannot determine the last usable GPT sector before creating the main partition.' >&2
			return 1
		}
		available_end_exclusive=$(((last_usable_sector + 1) * DISK_LOGICAL_SECTOR_SIZE))
		DISK_MAIN_EXPECTED_END_BYTES=$(DISK_ALIGN_END_EXCLUSIVE "$available_end_exclusive" "$DISK_PARTITION_ALIGNMENT_BYTES") || {
			printf '%s\n' 'ERROR: Cannot calculate an aligned main partition endpoint.' >&2
			return 1
		}
		main_start_bytes=${DISK_MAIN_START_PARTED%B}
		((main_start_bytes % DISK_PARTITION_ALIGNMENT_BYTES == 0)) || {
			printf '%s\n' "ERROR: Main partition start is not aligned to ${DISK_PARTITION_ALIGNMENT_BYTES} bytes: $main_start_bytes" >&2
			return 1
		}
		((DISK_MAIN_EXPECTED_END_BYTES > main_start_bytes)) || {
			printf '%s\n' 'ERROR: Aligned main partition endpoint does not leave usable partition space.' >&2
			return 1
		}
		partition_size=$((DISK_MAIN_EXPECTED_END_BYTES - main_start_bytes))
		((partition_size % DISK_PARTITION_ALIGNMENT_BYTES == 0 && partition_size % 4096 == 0)) || {
			printf '%s\n' 'ERROR: Main partition size is not aligned for the configured storage and encryption sectors.' >&2
			return 1
		}
		DISK_MAIN_END_PARTED="$((DISK_MAIN_EXPECTED_END_BYTES - DISK_LOGICAL_SECTOR_SIZE))B"
		DISK_MAIN_AVAILABLE_END_BYTES=$available_end_exclusive
		DISK_MAIN_TAIL_BYTES=$((available_end_exclusive - DISK_MAIN_EXPECTED_END_BYTES))
		printf 'Main partition alignment: %s bytes; unused GPT tail: %s bytes\n' "$DISK_PARTITION_ALIGNMENT_BYTES" "$DISK_MAIN_TAIL_BYTES"
	else
		DISK_MAIN_EXPECTED_END_BYTES=$(DISK_VALUE_TO_BYTES "$DISK_MAIN_END") || return 1
	fi
	DISK_RUN_REQUIRED parted -a none -s "$DISK_DEVICE" mkpart primary "$FILESYSTEM_MAIN" "$DISK_MAIN_START_PARTED" "$DISK_MAIN_END_PARTED"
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

DISK_CAPTURE_REQUIRED() {
	printf '%s\n' "RUNNING: $*" >&2
	local status
	LC_ALL=C "$@"
	status=$?
	if ((status != 0)); then
		printf '%s\n' "ERROR: Command failed with exit status $status: $*" >&2
		return "$status"
	fi
	return 0
}

DISK_PARTED_POSITION() {
	local value=$1
	local bytes remainder
	if [[ "$value" == *% ]]; then
		printf '%s\n' "$value"
		return 0
	fi
	bytes=$(DISK_VALUE_TO_BYTES "$value") || return 1
	(( ${DISK_LOGICAL_SECTOR_SIZE:-0} > 0 )) || {
		printf '%s\n' 'ERROR: Logical sector size is unavailable while aligning a partition boundary.' >&2
		return 1
	}
	remainder=$((bytes % DISK_LOGICAL_SECTOR_SIZE))
	if ((remainder * 2 >= DISK_LOGICAL_SECTOR_SIZE)); then
		bytes=$((bytes + DISK_LOGICAL_SECTOR_SIZE - remainder))
	else
		bytes=$((bytes - remainder))
	fi
	printf '%sB\n' "$bytes"
}

DISK_PARTED_END_POSITION() {
	local value=$1
	local position bytes
	if [[ "$value" == *% ]]; then
		printf '%s\n' "$value"
		return 0
	fi
	position=$(DISK_PARTED_POSITION "$value") || return 1
	bytes=${position%B}
	((bytes >= DISK_LOGICAL_SECTOR_SIZE)) || {
		printf '%s\n' "ERROR: Partition end is smaller than one logical sector: '$value'" >&2
		return 1
	}
	printf '%sB\n' "$((bytes - DISK_LOGICAL_SECTOR_SIZE))"
}

DISK_PARTED_FIELD() {
	local table=$1
	local partition=$2
	local field=$3
	awk -F: -v partition="$partition" -v field="$field" '
		$1 == partition {
			value = $field
			sub(/;$/, "", value)
			print value
			found = 1
			exit
		}
		END {
			if (!found) {
				exit 1
			}
		}
	' <<<"$table"
}

DISK_BYTES_MATCH_SECTOR() {
	local actual=$1
	local expected=$2
	local difference=$((actual - expected))
	if ((difference < 0)); then
		difference=$((-difference))
	fi
	((difference < DISK_LOGICAL_SECTOR_SIZE))
}

DISK_PARTITION_FLAGS_MATCH() {
	local mode=$1
	local number=$2
	local flags=${3//[[:space:]]/}
	case "$mode:$number:$flags" in
		BIOS:1:bios_grub|BIOS:2:|BIOS:3:lvm|UEFI:2:|UEFI:3:lvm)
			return 0
			;;
		UEFI:1:esp|UEFI:1:boot,esp|UEFI:1:esp,boot)
			return 0
			;;
	esac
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
	if ((main_start_bytes % DISK_PARTITION_ALIGNMENT_BYTES != 0)); then
		printf '%s\n' "ERROR: MAIN_SIZE start must be aligned to ${DISK_PARTITION_ALIGNMENT_BYTES} bytes: '$main_start'" >&2
		return 1
	fi
	if [[ "$main_end" != "100%" ]] && (((main_end_bytes - main_start_bytes) % DISK_PARTITION_ALIGNMENT_BYTES != 0)); then
		printf '%s\n' "ERROR: MAIN_SIZE length must be aligned to ${DISK_PARTITION_ALIGNMENT_BYTES} bytes." >&2
		return 1
	fi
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
	DISK_GRUB_START_PARTED=$(DISK_PARTED_POSITION "$grub_start") || return 1
	DISK_GRUB_END_PARTED=$(DISK_PARTED_END_POSITION "$grub_end") || return 1
	DISK_BOOT_START_PARTED=$(DISK_PARTED_POSITION "$boot_start") || return 1
	DISK_BOOT_END_PARTED=$(DISK_PARTED_END_POSITION "$boot_end") || return 1
	DISK_MAIN_START_PARTED=$(DISK_PARTED_POSITION "$main_start") || return 1
	DISK_MAIN_END_PARTED=$(DISK_PARTED_END_POSITION "$main_end") || return 1
	return 0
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
	active_swaps=$(swapon --show=NAME --noheadings --raw) || return 1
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

DISK_LVM_HOLDER_PATH() {
	local holder=$1
	local holder_name=${holder##*/}
	local sys_path="/sys/class/block/${holder_name}/dm"
	local dm_uuid dm_name dependencies dependency dependency_type target_disk_found=0
	local rows lv_path lv_dm_path lv_segtype match_count=0 match_path
	[[ -b "$holder" && -r "$sys_path/uuid" && -r "$sys_path/name" ]] || return 1
	dm_uuid=$(< "$sys_path/uuid") || return 1
	[[ "$dm_uuid" == LVM-* ]] || return 1
	dm_name=$(< "$sys_path/name") || return 1
	[[ -n "$dm_name" ]] || return 1
	dependencies=$(lsblk -s -nrpo NAME,TYPE "$holder") || {
		printf '%s\n' "ERROR: Cannot inspect dependencies for LVM holder $holder." >&2
		return 1
	}
	while read -r dependency dependency_type; do
		case "$dependency_type" in
			disk)
				[[ "$dependency" == "$DISK_DEVICE" ]] || {
					printf '%s\n' "ERROR: LVM holder $holder also depends on an unrelated disk: $dependency" >&2
					return 1
				}
				target_disk_found=1
				;;
			part|lvm) ;;
			*)
				printf '%s\n' "ERROR: LVM holder $holder uses an unsupported backing device type: $dependency_type ($dependency)" >&2
				return 1
				;;
		esac
	done <<<"$dependencies"
	((target_disk_found == 1)) || {
		printf '%s\n' "ERROR: Cannot prove that LVM holder $holder uses only the target disk." >&2
		return 1
	}
	command -v lvs >/dev/null 2>&1 || {
		printf '%s\n' 'ERROR: lvs is required to identify the target-backed logical volume.' >&2
		return 1
	}
	rows=$(lvs --noheadings --separator '|' --options lv_path,lv_dm_path,segtype) || {
		printf '%s\n' "ERROR: Cannot inspect LVM metadata for holder $holder." >&2
		return 1
	}
	while IFS='|' read -r lv_path lv_dm_path lv_segtype; do
		lv_path=$(sed -E 's/^[[:space:]]+|[[:space:]]+$//g' <<<"$lv_path")
		lv_dm_path=$(sed -E 's/^[[:space:]]+|[[:space:]]+$//g' <<<"$lv_dm_path")
		lv_segtype=$(sed -E 's/^[[:space:]]+|[[:space:]]+$//g' <<<"$lv_segtype")
		[[ "$lv_dm_path" == "/dev/mapper/$dm_name" ]] || continue
		((match_count += 1))
		[[ "$match_count" == 1 && "$lv_segtype" == linear && -b "$lv_path" ]] || {
			printf '%s\n' "ERROR: LVM holder $holder is not one uniquely identifiable active linear logical volume." >&2
			return 1
		}
		match_path=$lv_path
	done <<<"$rows"
	((match_count == 1)) || {
		printf '%s\n' "ERROR: Cannot uniquely identify the logical volume for LVM holder $holder." >&2
		return 1
	}
	printf '%s\n' "$match_path"
}

DISK_CHECK_HOLDERS() {
	local allow_target_lvm=${1:-NO}
	local node node_device sys_name holder holder_name holder_device holder_lv nodes
	case "$allow_target_lvm" in
		YES|NO) ;;
		*) printf '%s\n' "ERROR: Invalid holder-check mode: '$allow_target_lvm'" >&2; return 1 ;;
	esac
	nodes=$(lsblk -nrpo NAME "$DISK_DEVICE") || return 1
	while IFS= read -r node; do
		node_device=$(readlink -f -- "$node") || return 1
		sys_name=${node_device##*/}
		[[ -d "/sys/class/block/${sys_name}/holders" ]] || {
			printf '%s\n' "ERROR: Cannot inspect block-device holders for $node." >&2
			return 1
		}
		for holder in "/sys/class/block/${sys_name}/holders/"*; do
			[[ -e "$holder" ]] || continue
			holder_name=${holder##*/}
			holder_device="/dev/$holder_name"
			if [[ "$allow_target_lvm" == YES ]]; then
				if holder_lv=$(DISK_LVM_HOLDER_PATH "$holder_device"); then
					printf '%s\n' "INFO: Target-backed LVM volume will be deactivated after wipe confirmation: $holder_lv"
					continue
				fi
			fi
			printf '%s\n' "ERROR: Active block-device holder detected: $node -> $holder_name" >&2
			printf '%s\n' 'Deactivate only the storage mapping associated with this target disk, then rerun partitioning.' >&2
			return 1
		done
	done <<<"$nodes"
	return 0
}

DISK_DEACTIVATE_TARGET_LVM() {
	local node node_device sys_name holder holder_name holder_device lv_path nodes
	local -A deactivated_lvs=()
	DISK_CHECK_HOLDERS YES || return 1
	nodes=$(lsblk -nrpo NAME "$DISK_DEVICE") || return 1
	command -v lvchange >/dev/null 2>&1 || {
		printf '%s\n' 'ERROR: lvchange is required to deactivate target-backed logical volumes.' >&2
		return 1
	}
	while IFS= read -r node; do
		node_device=$(readlink -f -- "$node") || return 1
		sys_name=${node_device##*/}
		[[ -d "/sys/class/block/${sys_name}/holders" ]] || continue
		for holder in "/sys/class/block/${sys_name}/holders/"*; do
			[[ -e "$holder" ]] || continue
			holder_name=${holder##*/}
			holder_device="/dev/$holder_name"
			[[ -b "$holder_device" ]] || {
				printf '%s\n' "ERROR: LVM holder device disappeared before deactivation: $holder_device" >&2
				return 1
			}
			lv_path=$(DISK_LVM_HOLDER_PATH "$holder_device") || {
				printf '%s\n' "ERROR: Refusing to deactivate an unidentified or unsupported holder: $holder_device" >&2
				return 1
			}
			[[ -z "${deactivated_lvs[$lv_path]:-}" ]] || continue
			deactivated_lvs["$lv_path"]=1
			printf '%s\n' "Deactivating unused target-backed LVM logical volume: $lv_path"
			DISK_RUN_REQUIRED lvchange --activate n "$lv_path" || return 1
		done
	done <<<"$nodes"
	DISK_RUN_REQUIRED udevadm settle || return 1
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
	local required_command device_type read_only partition_rows current_size current_sector
	DISK_ZERO_OVERWRITE_COUNT=${DISK_ZERO_OVERWRITE_COUNT:-1}
	[[ "$DISK_ZERO_OVERWRITE_COUNT" =~ ^[0-9]{1,2}$ ]] && ((10#$DISK_ZERO_OVERWRITE_COUNT <= 10)) || {
		printf '%s\n' 'ERROR: DISK_ZERO_OVERWRITE_COUNT must be an integer from 0 through 10.' >&2
		return 1
	}
	DISK_ZERO_OVERWRITE_COUNT=$((10#$DISK_ZERO_OVERWRITE_COUNT))
	DISK_SKIP_WIPE_CONFIRMATION=${DISK_SKIP_WIPE_CONFIRMATION:-NO}
	DISK_SKIP_WIPE_CONFIRMATION=${DISK_SKIP_WIPE_CONFIRMATION^^}
	DISK_SKIP_PARTITION_VERIFICATION=${DISK_SKIP_PARTITION_VERIFICATION:-NO}
	DISK_SKIP_PARTITION_VERIFICATION=${DISK_SKIP_PARTITION_VERIFICATION^^}
	case "$DISK_SKIP_WIPE_CONFIRMATION" in
		YES|NO) ;;
		*) printf '%s\n' "ERROR: Invalid DISK_SKIP_WIPE_CONFIRMATION: '$DISK_SKIP_WIPE_CONFIRMATION'" >&2; return 1 ;;
	esac
	case "$DISK_SKIP_PARTITION_VERIFICATION" in
		YES|NO) ;;
		*) printf '%s\n' "ERROR: Invalid DISK_SKIP_PARTITION_VERIFICATION: '$DISK_SKIP_PARTITION_VERIFICATION'" >&2; return 1 ;;
	esac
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
	DISK_PHYSICAL_SECTOR_SIZE=$(blockdev --getpbsz "$DISK_DEVICE") || return 1
	[[ "$DISK_PHYSICAL_SECTOR_SIZE" =~ ^[0-9]+$ ]] && ((DISK_PHYSICAL_SECTOR_SIZE > 0)) || {
		printf '%s\n' 'ERROR: Cannot determine target disk physical sector size.' >&2
		return 1
	}
	DISK_PARTITION_ALIGNMENT_BYTES=$(DISK_LCM 1048576 "$DISK_LOGICAL_SECTOR_SIZE") || return 1
	DISK_PARTITION_ALIGNMENT_BYTES=$(DISK_LCM "$DISK_PARTITION_ALIGNMENT_BYTES" "$DISK_PHYSICAL_SECTOR_SIZE") || return 1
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
	DISK_CHECK_HOLDERS YES || return 1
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
	printf 'Zero overwrite passes: %s\n' "$DISK_ZERO_OVERWRITE_COUNT"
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
	if [[ "${SETUP_RUN_MODE:-MENU}" == "AUTOMATED" && "$DISK_SKIP_WIPE_CONFIRMATION" == "YES" ]]; then
		printf '%s\n' 'WARNING: Disk wipe confirmation skipped by configuration in automated mode.' >&2
	else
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
	fi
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
	DISK_CHECK_HOLDERS YES || return 1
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
	local overwrite_count=${1:-${DISK_ZERO_OVERWRITE_COUNT:-1}}
	local block_size_bytes=$((16 * 1024 * 1024))
	local full_blocks remainder_bytes remainder_sectors full_sectors pass
	[[ "$overwrite_count" =~ ^[0-9]{1,2}$ ]] && ((10#$overwrite_count <= 10)) || {
		printf '%s\n' "ERROR: Invalid zero overwrite count: '$overwrite_count'." >&2
		return 1
	}
	overwrite_count=$((10#$overwrite_count))
	((overwrite_count > 0)) || return 0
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
	for ((pass = 1; pass <= overwrite_count; pass++)); do
		printf 'Zero overwrite pass %s/%s on %s\n' "$pass" "$overwrite_count" "$DISK_DEVICE"
		if ((full_blocks > 0)); then
			DISK_RUN_REQUIRED dd if=/dev/zero of="$DISK_DEVICE" bs=16M count="$full_blocks" conv=fsync status=progress || return 1
		fi
		if ((remainder_sectors > 0)); then
			DISK_RUN_REQUIRED dd if=/dev/zero of="$DISK_DEVICE" bs="$DISK_LOGICAL_SECTOR_SIZE" count="$remainder_sectors" seek="$full_sectors" conv=fsync,notrunc status=progress || return 1
		fi
	done
}

DISK_WIPE_DEVICE() {
	local overwrite_count=$DISK_ZERO_OVERWRITE_COUNT
	if ((overwrite_count == 0)); then
		printf '%s\n' 'Full-device zero overwrite disabled; partition and disk signatures will still be removed.'
		return 0
	fi
	case "$DISK_WIPE_STANDARD" in
		VM)
			DISK_ZERO_DEVICE "$overwrite_count" || return 1
			printf 'VM profile: complete logical device zeroed in %s pass(es); this is not a guaranteed secure erase.\n' "$overwrite_count"
			;;
		SSD)
			if command -v blkdiscard >/dev/null 2>&1 && DISK_RUN_REQUIRED blkdiscard --zeroout --verbose "$DISK_DEVICE"; then
				if ((overwrite_count > 1)); then
					DISK_ZERO_DEVICE "$((overwrite_count - 1))" || return 1
				fi
				printf 'SSD profile: complete logical device zeroed in %s pass(es).\n' "$overwrite_count"
			else
				printf '%s\n' 'WARNING: SSD block-layer zeroout was unavailable or failed; falling back to zero writes.' >&2
				DISK_ZERO_DEVICE "$overwrite_count" || return 1
				printf 'SSD profile: complete logical device zeroed using %s write pass(es).\n' "$overwrite_count"
			fi
			;;
		HDD)
			DISK_ZERO_DEVICE "$overwrite_count" || return 1
			printf 'HDD profile: complete logical device overwritten with zeros in %s pass(es).\n' "$overwrite_count"
			;;
		*) printf '%s\n' "ERROR: Invalid wipe standard at cleanup time: '$DISK_WIPE_STANDARD'" >&2; return 1 ;;
	esac
}

DISK_VERIFY_CLEAN_DEVICE() {
	local signatures
	signatures=$(DISK_CAPTURE_REQUIRED wipefs --no-act --noheadings --output TYPE,OFFSET "$DISK_DEVICE") || return 1
	[[ -z "$signatures" ]] || {
		printf '%s\n' "ERROR: Recognizable storage signatures remain on $DISK_DEVICE after wiping: $signatures" >&2
		return 1
	}
	printf '%s\n' "Verified: no recognizable storage signatures remain on $DISK_DEVICE."
	return 0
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
	DISK_DEACTIVATE_TARGET_LVM || return 1
	DISK_CHECK_HOLDERS || return 1
	DISK_WIPE_SIGNATURES || return 1
	DISK_WIPE_DEVICE || return 1
	DISK_RUN_REQUIRED blockdev --flushbufs "$DISK_DEVICE" || return 1
	DISK_VERIFY_CLEAN_DEVICE || return 1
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

DISK_VERIFY_PARTITION_LAYOUT() {
	local parted_output kernel_partition_rows disk_label partition_count kernel_partition_count
	local gpt_info gpt_verify_output last_usable_sector partition_number path
	local expected_start expected_end expected_start_bytes expected_end_bytes
	local actual_start_sectors actual_start_bytes actual_size_bytes actual_end_bytes
	local actual_type actual_filesystem actual_parted_filesystem actual_name actual_flags
	local expected_flag_display expected_filesystem_display actual_filesystem_display
	local i
	local -a partition_paths expected_starts expected_ends expected_names
	local -a expected_parted_filesystems expected_filesystems expected_types expected_flags

	DISK_RUN_REQUIRED udevadm settle || return 1

	printf '\n%s\n' 'PARTITION TABLE'
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" unit MiB print || return 1
	printf '\n%s\n' 'KERNEL PARTITION DETAILS'
	DISK_RUN_REQUIRED lsblk -o NAME,PATH,START,SIZE,FSTYPE,PARTTYPE,PARTLABEL,UUID "$DISK_DEVICE" || return 1

	if [[ "$DISK_SKIP_PARTITION_VERIFICATION" == "YES" ]]; then
		printf '%s\n' 'WARNING: Detailed partition verification skipped by configuration.'
		return 0
	fi

	parted_output=$(DISK_CAPTURE_REQUIRED parted -m -s "$DISK_DEVICE" unit B print) || return 1
	disk_label=$(awk -F: -v device="$DISK_DEVICE" '
		$1 == device {
			value = $6
			sub(/;$/, "", value)
			print value
			found = 1
			exit
		}
		END {
			if (!found) {
				exit 1
			}
		}
	' <<<"$parted_output") || {
		printf '%s\n' 'ERROR: Cannot determine the partition table type.' >&2
		return 1
	}

	[[ "$disk_label" == "gpt" ]] || {
		printf '%s\n' "ERROR: Expected GPT partition table, detected: '$disk_label'" >&2
		return 1
	}

	partition_count=$(awk -F: '$1 ~ /^[0-9]+$/ { count++ } END { print count+0 }' <<<"$parted_output")
	[[ "$partition_count" == 3 ]] || {
		printf '%s\n' "ERROR: Expected exactly 3 partitions, detected: $partition_count" >&2
		return 1
	}

	kernel_partition_rows=$(DISK_CAPTURE_REQUIRED lsblk -nrpo NAME,TYPE "$DISK_DEVICE") || return 1
	kernel_partition_count=$(awk '$2 == "part" { count++ } END { print count+0 }' <<<"$kernel_partition_rows")
	[[ "$kernel_partition_count" == 3 ]] || {
		printf '%s\n' "ERROR: Kernel exposes $kernel_partition_count partitions instead of 3." >&2
		return 1
	}

	gpt_info=$(DISK_CAPTURE_REQUIRED sgdisk --print "$DISK_DEVICE") || return 1
	printf '\n%s\n' 'GPT INFORMATION'
	printf '%s\n' "$gpt_info"

	last_usable_sector=$(sed -nE 's/.*last usable sector is ([0-9]+).*/\1/ip' <<<"$gpt_info")
	[[ "$last_usable_sector" =~ ^[0-9]+$ ]] || {
		printf '%s\n' 'ERROR: Cannot determine the last usable GPT sector.' >&2
		return 1
	}

	gpt_verify_output=$(DISK_CAPTURE_REQUIRED sgdisk --verify "$DISK_DEVICE") || return 1
	printf '\n%s\n' 'GPT INTEGRITY'
	printf '%s\n' "$gpt_verify_output"
	[[ "$gpt_verify_output" == *"No problems found."* ]] || {
		printf '%s\n' 'ERROR: GPT integrity verification failed.' >&2
		return 1
	}

	partition_paths=("$GRUB_PART" "$BOOT_PART" "$MAIN_PART")
	expected_starts=("$DISK_GRUB_START" "$DISK_BOOT_START" "$DISK_MAIN_START")
	expected_ends=("$DISK_GRUB_END" "$DISK_BOOT_END" "$DISK_MAIN_END")

	case "$BOOTINITVAR" in
		BIOS)
			expected_names=(grub boot mainfs)
			expected_parted_filesystems=('' "${FILESYSTEM_BOOT,,}" '')
			expected_filesystems=('' "${FILESYSTEM_BOOT,,}" '')
			expected_types=(
				21686148-6449-6E6F-744E-656564454649
				0FC63DAF-8483-4772-8E79-3D69D8477DE4
				E6D6D379-F507-44C2-A23C-238F2A3DF928
			)
			expected_flags=(bios_grub none lvm)
			;;
		UEFI)
			expected_names=(efi boot mainfs)
			expected_parted_filesystems=(fat32 "${FILESYSTEM_BOOT,,}" '')
			expected_filesystems=(vfat "${FILESYSTEM_BOOT,,}" '')
			expected_types=(
				C12A7328-F81F-11D2-BA4B-00A0C93EC93B
				0FC63DAF-8483-4772-8E79-3D69D8477DE4
				E6D6D379-F507-44C2-A23C-238F2A3DF928
			)
			expected_flags=(esp/boot none lvm)
			;;
		*)
			printf '%s\n' "ERROR: Unsupported boot mode: '$BOOTINITVAR'" >&2
			return 1
			;;
	esac

	printf '\n%s\n' 'PARTITION VERIFICATION'
	for ((i = 0; i < 3; i++)); do
		partition_number=$((i + 1))
		path=${partition_paths[$i]}
		DISK_VERIFY_PARTITION "$path" "$partition_number" || return 1

		expected_start_bytes=$(DISK_VALUE_TO_BYTES "${expected_starts[$i]}") || return 1
		if [[ "${expected_ends[$i]}" == "100%" ]]; then
			expected_end_bytes=${DISK_MAIN_EXPECTED_END_BYTES:-}
			[[ "$expected_end_bytes" =~ ^[0-9]+$ ]] || {
				printf '%s\n' 'ERROR: Aligned main partition endpoint was not recorded during creation.' >&2
				return 1
			}
		else
			expected_end_bytes=$(DISK_VALUE_TO_BYTES "${expected_ends[$i]}") || return 1
		fi

		actual_start_sectors=$(lsblk -dnro START "$path") || return 1
		[[ "$actual_start_sectors" =~ ^[0-9]+$ ]] || {
			printf '%s\n' "ERROR: Cannot determine starting sector of $path." >&2
			return 1
		}
		actual_start_bytes=$((actual_start_sectors * 512))
		actual_size_bytes=$(blockdev --getsize64 "$path") || return 1
		[[ "$actual_size_bytes" =~ ^[0-9]+$ ]] || {
			printf '%s\n' "ERROR: Cannot determine size of $path." >&2
			return 1
		}
		actual_end_bytes=$((actual_start_bytes + actual_size_bytes))

		if ((i == 2)); then
			local main_tail_bytes
			((actual_start_bytes % DISK_PARTITION_ALIGNMENT_BYTES == 0 && actual_end_bytes % DISK_PARTITION_ALIGNMENT_BYTES == 0 && actual_size_bytes % DISK_PARTITION_ALIGNMENT_BYTES == 0 && actual_size_bytes % 4096 == 0)) || {
				printf '%s\n' 'ERROR: Main partition size is not aligned for the configured storage and encryption sectors.' >&2
				return 1
			}
			main_tail_bytes=$((((last_usable_sector + 1) * DISK_LOGICAL_SECTOR_SIZE) - actual_end_bytes))
			((main_tail_bytes >= 0 && main_tail_bytes < DISK_PARTITION_ALIGNMENT_BYTES)) || {
				printf '%s\n' "ERROR: Main partition leaves an unexpected amount of GPT-usable space unused: $main_tail_bytes bytes." >&2
				return 1
			}
			printf '  Size alignment:     %s bytes\n' "$DISK_PARTITION_ALIGNMENT_BYTES"
			printf '  Unused GPT tail:    %s bytes\n' "$main_tail_bytes"
		fi

		actual_type=$(lsblk -dnro PARTTYPE "$path") || return 1
		actual_type=${actual_type^^}
		actual_filesystem=$(lsblk -dnro FSTYPE "$path") || return 1
		actual_filesystem=${actual_filesystem,,}
		actual_parted_filesystem=$(DISK_PARTED_FIELD "$parted_output" "$partition_number" 5) || return 1
		actual_name=$(DISK_PARTED_FIELD "$parted_output" "$partition_number" 6) || return 1
		actual_flags=$(DISK_PARTED_FIELD "$parted_output" "$partition_number" 7) || return 1
		actual_parted_filesystem=${actual_parted_filesystem,,}

		expected_flag_display=${expected_flags[$i]}
		expected_filesystem_display=${expected_filesystems[$i]:-none}
		actual_filesystem_display=${actual_filesystem:-none}

		printf '\nPartition %s: %s\n' "$partition_number" "$path"
		printf '  Start:              expected=%s actual=%s bytes\n' "$expected_start_bytes" "$actual_start_bytes"
		printf '  End (exclusive):    expected=%s actual=%s bytes\n' "$expected_end_bytes" "$actual_end_bytes"
		printf '  Size:               %s bytes\n' "$actual_size_bytes"
		printf '  Partition type:     expected=%s actual=%s\n' "${expected_types[$i]}" "$actual_type"
		printf '  Partition name:     expected=%s actual=%s\n' "${expected_names[$i]}" "$actual_name"
		printf '  Parted filesystem:  expected=%s actual=%s\n' "${expected_parted_filesystems[$i]:-none}" "${actual_parted_filesystem:-none}"
		printf '  Partition flags:    expected=%s actual=%s\n' "$expected_flag_display" "${actual_flags:-none}"
		printf '  Filesystem:         expected=%s actual=%s\n' "$expected_filesystem_display" "$actual_filesystem_display"

		DISK_BYTES_MATCH_SECTOR "$actual_start_bytes" "$expected_start_bytes" || {
			printf '%s\n' "ERROR: Partition $partition_number has an incorrect start boundary." >&2
			return 1
		}
		DISK_BYTES_MATCH_SECTOR "$actual_end_bytes" "$expected_end_bytes" || {
			printf '%s\n' "ERROR: Partition $partition_number has an incorrect end boundary." >&2
			return 1
		}
		[[ "$actual_type" == "${expected_types[$i]}" ]] || {
			printf '%s\n' "ERROR: Partition $partition_number has an incorrect GPT type." >&2
			return 1
		}
		[[ "$actual_name" == "${expected_names[$i]}" ]] || {
			printf '%s\n' "ERROR: Partition $partition_number has an incorrect GPT name." >&2
			return 1
		}
		[[ "$actual_parted_filesystem" == "${expected_parted_filesystems[$i]}" ]] || {
			printf '%s\n' "ERROR: Partition $partition_number has an incorrect partition filesystem type." >&2
			return 1
		}
		[[ "$actual_filesystem" == "${expected_filesystems[$i]}" ]] || {
			printf '%s\n' "ERROR: Partition $partition_number has an incorrect detected filesystem." >&2
			return 1
		}
		DISK_PARTITION_FLAGS_MATCH "$BOOTINITVAR" "$partition_number" "$actual_flags" || {
			printf '%s\n' "ERROR: Partition $partition_number has incorrect flags." >&2
			return 1
		}
	done

	printf '\n%s\n' 'SUCCESS: GPT integrity and partition layout verification passed.'
	return 0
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
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" mkpart primary "$DISK_GRUB_START_PARTED" "$DISK_GRUB_END_PARTED" || return 1 # The BIOS boot partition is needed when a GPT partition layout is used with GRUB2 in PC/BIOS mode.
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" name 1 grub || return 1 # https://wiki.gentoo.org/wiki/Handbook:AMD64/Installation/Disks#GPT
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" set 1 bios_grub on || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" mkpart primary "$FILESYSTEM_BOOT" "$DISK_BOOT_START_PARTED" "$DISK_BOOT_END_PARTED" || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" name 2 boot || return 1
	DISK_CREATE_MAIN_PARTITION || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" name 3 mainfs || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" set 3 lvm on || return 1
	PTABLES || return 1
	MAKEFS_BOOT || return 1
	DISK_VERIFY_PARTITION_LAYOUT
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
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" mkpart primary fat32 "$DISK_GRUB_START_PARTED" "$DISK_GRUB_END_PARTED" || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" name 1 efi || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" set 1 esp on || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" set 1 boot on || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" mkpart primary "$FILESYSTEM_BOOT" "$DISK_BOOT_START_PARTED" "$DISK_BOOT_END_PARTED" || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" name 2 boot || return 1 # Noot part not required when booting in EFI/UEFI mode.
	DISK_CREATE_MAIN_PARTITION || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" name 3 mainfs || return 1
	DISK_RUN_REQUIRED parted -s "$DISK_DEVICE" set 3 lvm on || return 1
	PTABLES || return 1
	MAKEFS_BOOT || return 1
	DISK_VERIFY_PARTITION_LAYOUT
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
