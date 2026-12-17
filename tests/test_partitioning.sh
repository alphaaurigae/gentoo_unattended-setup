#!/usr/bin/env bash
set -euo pipefail

REPOSITORY_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$REPOSITORY_ROOT/src/PRE/PARTITIONING.sh"
source "$REPOSITORY_ROOT/func/func_menu.sh"
source "$REPOSITORY_ROOT/var/pre_variables.sh"

BOLD=''
WHITE=''
MAGENTA=''
RESET=''

fail() {
	printf '%s\n' "$1" >&2
	exit 1
}

assert_equal() {
	[[ "$1" == "$2" ]] || fail "Expected '$2', received '$1'."
}

DISK_SIZE_BYTES=$((128 * 1024 * 1024 * 1024))
DISK_LOGICAL_SECTOR_SIZE=512

assert_equal "$(DISK_VALUE_TO_BYTES 1M)" 1000000
assert_equal "$(DISK_VALUE_TO_BYTES 1MiB)" 1048576
assert_equal "$(DISK_VALUE_TO_BYTES 2G)" 2000000000
assert_equal "$(DISK_VALUE_TO_BYTES 1GiB)" 1073741824
assert_equal "$(DISK_VALUE_TO_BYTES 3GiB)" 3221225472
assert_equal "$(DISK_VALUE_TO_BYTES 100%)" "$DISK_SIZE_BYTES"

assert_equal "$GRUB_SIZE" '1MiB 1GiB'
assert_equal "$BOOT_SIZE" '1GiB 3GiB'
assert_equal "$MAIN_SIZE" '3GiB 100%'

assert_equal "$(DISK_GCD 1048576 4096)" 4096
assert_equal "$(DISK_LCM 1048576 512)" 1048576
assert_equal "$(DISK_LCM 1048576 4096)" 1048576
assert_equal "$(DISK_LCM 1048576 2097152)" 2097152
assert_equal "$(DISK_ALIGN_END_EXCLUSIVE 111008333312 1048576)" 111007498240
assert_equal "$(((111007498240 - 3221225472) % 1048576))" 0
assert_equal "$((111008333312 - 111007498240))" 835072

PARTED_ARGS=()
parted() {
	PARTED_ARGS=("$@")
}
sgdisk() {
	printf '%s\n' 'First usable sector is 34, last usable sector is 216813150'
}

DISK_DEVICE=/dev/test
DISK_LOGICAL_SECTOR_SIZE=512
DISK_PARTITION_ALIGNMENT_BYTES=1048576
FILESYSTEM_MAIN=ext4
DISK_MAIN_START_PARTED=3221225472B
DISK_MAIN_END_PARTED=100%
DISK_MAIN_END=100%
DISK_CREATE_MAIN_PARTITION >/dev/null
assert_equal "${PARTED_ARGS[*]}" '-a none -s /dev/test mkpart primary ext4 3221225472B 111007497728B'
assert_equal "$DISK_MAIN_EXPECTED_END_BYTES" 111007498240
assert_equal "$DISK_MAIN_TAIL_BYTES" 835072
unset -f parted sgdisk

assert_equal "$(DISK_PARTED_POSITION 1MiB)" 1048576B
assert_equal "$(DISK_PARTED_POSITION 1G)" 1000000000B
assert_equal "$(DISK_PARTED_POSITION 1GiB)" 1073741824B
assert_equal "$(DISK_PARTED_POSITION 3GiB)" 3221225472B
assert_equal "$(DISK_PARTED_POSITION 100%)" 100%
assert_equal "$(DISK_PARTED_END_POSITION 1G)" 999999488B
assert_equal "$(DISK_PARTED_END_POSITION 3G)" 2999999488B
assert_equal "$(DISK_PARTED_END_POSITION 1GiB)" 1073741312B
assert_equal "$(DISK_PARTED_END_POSITION 3GiB)" 3221224960B
assert_equal "$(DISK_PARTED_END_POSITION 100%)" 100%

DISK_LOGICAL_SECTOR_SIZE=4096
assert_equal "$(DISK_PARTED_POSITION 1G)" 1000001536B
assert_equal "$(DISK_PARTED_END_POSITION 1G)" 999997440B
assert_equal "$(DISK_PARTED_POSITION 1GiB)" 1073741824B
assert_equal "$(DISK_PARTED_POSITION 3GiB)" 3221225472B
assert_equal "$(DISK_PARTED_END_POSITION 1GiB)" 1073737728B
assert_equal "$(DISK_PARTED_END_POSITION 3GiB)" 3221221376B
DISK_LOGICAL_SECTOR_SIZE=512

PARTED_SAMPLE=$'/dev/sda:103400000000B:scsi:512:512:gpt:VBOX HARDDISK:;\n1:1048576B:999999999B:998951424B::grub:bios_grub;'
assert_equal "$(DISK_PARTED_FIELD "$PARTED_SAMPLE" 1 5)" ""
assert_equal "$(DISK_PARTED_FIELD "$PARTED_SAMPLE" 1 6)" grub
assert_equal "$(DISK_PARTED_FIELD "$PARTED_SAMPLE" 1 7)" bios_grub

UEFI_PARTED_SAMPLE=$'/dev/sda:103400000000B:scsi:512:512:gpt:VBOX HARDDISK:;\n1:1048576B:999999999B:998951424B:fat32:efi:boot, esp;'
assert_equal "$(DISK_PARTED_FIELD "$UEFI_PARTED_SAMPLE" 1 5)" fat32
assert_equal "$(DISK_PARTED_FIELD "$UEFI_PARTED_SAMPLE" 1 6)" efi
assert_equal "$(DISK_PARTED_FIELD "$UEFI_PARTED_SAMPLE" 1 7)" 'boot, esp'

DISK_LOGICAL_SECTOR_SIZE=512
DISK_BYTES_MATCH_SECTOR 1048576 1048576 || fail 'Matching partition boundaries were rejected.'
DISK_BYTES_MATCH_SECTOR 1048577 1048576 || fail 'Sector-aligned partition tolerance was rejected.'

if DISK_BYTES_MATCH_SECTOR 1049088 1048576; then
	fail 'An incorrectly positioned partition boundary was accepted.'
fi

DISK_PARTITION_FLAGS_MATCH BIOS 1 bios_grub || fail 'BIOS GRUB partition flags were rejected.'
DISK_PARTITION_FLAGS_MATCH BIOS 2 '' || fail 'BIOS boot partition without GPT flags was rejected.'
DISK_PARTITION_FLAGS_MATCH BIOS 3 lvm || fail 'BIOS LVM partition flags were rejected.'
DISK_PARTITION_FLAGS_MATCH UEFI 1 'boot, esp' || fail 'UEFI EFI partition flags were rejected.'
DISK_PARTITION_FLAGS_MATCH UEFI 2 '' || fail 'UEFI boot partition without GPT flags was rejected.'
DISK_PARTITION_FLAGS_MATCH UEFI 3 lvm || fail 'UEFI LVM partition flags were rejected.'

if DISK_PARTITION_FLAGS_MATCH BIOS 2 boot || DISK_PARTITION_FLAGS_MATCH BIOS 2 legacy_boot; then
	fail 'BIOS boot partition accepted an unexpected GPT boot flag.'
fi

if DISK_PARTITION_FLAGS_MATCH UEFI 2 boot || DISK_PARTITION_FLAGS_MATCH UEFI 2 legacy_boot; then
	fail 'UEFI boot partition accepted an unexpected GPT boot flag.'
fi

DISK_DEVICE=/dev/sda
DISK_UPDATE_PARTITION_PATHS
assert_equal "$GRUB_PART" /dev/sda1
assert_equal "$EFI_PART" /dev/sda1
assert_equal "$BOOT_PART" /dev/sda2
assert_equal "$MAIN_PART" /dev/sda3

DISK_DEVICE=/dev/nvme0n1
DISK_UPDATE_PARTITION_PATHS
assert_equal "$GRUB_PART" /dev/nvme0n1p1
assert_equal "$EFI_PART" /dev/nvme0n1p1
assert_equal "$BOOT_PART" /dev/nvme0n1p2
assert_equal "$MAIN_PART" /dev/nvme0n1p3

DISK_DEVICE=/dev/mmcblk0
DISK_UPDATE_PARTITION_PATHS
assert_equal "$BOOT_PART" /dev/mmcblk0p2
assert_equal "$MAIN_PART" /dev/mmcblk0p3

DISK_VALIDATE_RANGE GRUB_SIZE '1MiB 1GiB'
DISK_VALIDATE_RANGE BOOT_SIZE '1GiB 3GiB'
DISK_VALIDATE_RANGE MAIN_SIZE '3GiB 100%'

if DISK_VALIDATE_RANGE INVALID '3G 2G' >/dev/null 2>&1; then
	fail 'An inverted partition range was accepted.'
fi

if DISK_VALIDATE_RANGE INVALID '3G 200G' >/dev/null 2>&1; then
	fail 'A partition range beyond the target disk was accepted.'
fi

(
ZERO_COMMANDS=()
DISK_RUN_REQUIRED() {
	ZERO_COMMANDS+=("$*")
}
DISK_DEVICE=/dev/test
DISK_SIZE_BYTES=$((32 * 1024 * 1024 + 512))
DISK_LOGICAL_SECTOR_SIZE=512
DISK_ZERO_DEVICE || fail 'Full-device zeroing failed.'
assert_equal "${#ZERO_COMMANDS[@]}" 2
assert_equal "${ZERO_COMMANDS[0]}" 'dd if=/dev/zero of=/dev/test bs=16M count=2 conv=fsync status=progress'
assert_equal "${ZERO_COMMANDS[1]}" 'dd if=/dev/zero of=/dev/test bs=512 count=1 seek=65536 conv=fsync,notrunc status=progress'
)

(
WIPE_CALLS=()
WIPE_STATUS=0
ZERO_CALLS=0
DISK_DEVICE=/dev/test
DISK_RUN_REQUIRED() {
	WIPE_CALLS+=("$*")
	return "$WIPE_STATUS"
}
DISK_ZERO_DEVICE() {
	ZERO_CALLS=$((ZERO_CALLS + 1))
	return 0
}
blkdiscard() {
	return 0
}
DISK_WIPE_STANDARD=VM
DISK_WIPE_DEVICE >/dev/null || fail 'VM full-device wipe failed.'
DISK_WIPE_STANDARD=HDD
DISK_WIPE_DEVICE >/dev/null || fail 'HDD full-device wipe failed.'
assert_equal "$ZERO_CALLS" 2
assert_equal "${#WIPE_CALLS[@]}" 0
DISK_WIPE_STANDARD=SSD
DISK_WIPE_DEVICE >/dev/null || fail 'SSD block-layer zeroout failed.'
assert_equal "${WIPE_CALLS[0]}" 'blkdiscard --zeroout --verbose /dev/test'
WIPE_CALLS=()
WIPE_STATUS=1
DISK_WIPE_DEVICE >/dev/null 2>&1 || fail 'SSD zero-write fallback failed.'
assert_equal "${WIPE_CALLS[0]}" 'blkdiscard --zeroout --verbose /dev/test'
assert_equal "$ZERO_CALLS" 3
)

(
DISK_DEVICE=/dev/test
DISK_EXISTING_PARTITIONS=(/dev/test1)
WIPE_TEST_PARTITION_SIGNATURES=''
WIPE_TEST_DISK_SIGNATURES=''
DISK_CAPTURE_REQUIRED() {
	local target="${!#}"
	case "$target" in
		/dev/test1) printf '%s' "$WIPE_TEST_PARTITION_SIGNATURES" ;;
		/dev/test) printf '%s' "$WIPE_TEST_DISK_SIGNATURES" ;;
		*) return 2 ;;
	esac
}
DISK_VERIFY_CLEAN_DEVICE >/dev/null || fail 'A clean device failed signature verification.'
WIPE_TEST_PARTITION_SIGNATURES='ext4 0x438'
if DISK_VERIFY_CLEAN_DEVICE >/dev/null 2>&1; then
	fail 'A remaining partition filesystem signature was accepted.'
fi
WIPE_TEST_PARTITION_SIGNATURES=''
WIPE_TEST_DISK_SIGNATURES='gpt 0x200'
if DISK_VERIFY_CLEAN_DEVICE >/dev/null 2>&1; then
	fail 'A remaining disk partition-table signature was accepted.'
fi
)

declare -A PRE_STEPS=([1]="TEST_FAILURE" [2]="TEST_FOLLOWUP")
declare -A PRE_GROUPS=([21]="1,2")
FOLLOWUP_EXECUTED=0

TEST_FAILURE() {
	return 42
}

TEST_FOLLOWUP() {
	FOLLOWUP_EXECUTED=1
}

if PRE_run_multistep_group PRE 21; then
	fail 'A failed grouped step was reported as successful.'
else
	assert_equal "$?" 42
fi
assert_equal "$FOLLOWUP_EXECUTED" 0

PRE_GROUPS=()
if PRE_select_steps PRE_STEPS <<<"1,2"; then
	fail 'A failed menu-selected step was reported as successful.'
else
	assert_equal "$?" 42
fi
assert_equal "$FOLLOWUP_EXECUTED" 0

printf '%s\n' 'Partitioning and PRE failure-propagation tests passed.'
