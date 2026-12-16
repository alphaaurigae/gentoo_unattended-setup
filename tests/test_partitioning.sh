#!/usr/bin/env bash
set -euo pipefail

REPOSITORY_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$REPOSITORY_ROOT/src/PRE/PARTITIONING.sh"
source "$REPOSITORY_ROOT/func/func_menu.sh"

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
assert_equal "$(DISK_VALUE_TO_BYTES 100%)" "$DISK_SIZE_BYTES"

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

DISK_VALIDATE_RANGE GRUB_SIZE '1M 1G'
DISK_VALIDATE_RANGE BOOT_SIZE '1G 3G'
DISK_VALIDATE_RANGE MAIN_SIZE '3G 100%'

if DISK_VALIDATE_RANGE INVALID '3G 2G' >/dev/null 2>&1; then
	fail 'An inverted partition range was accepted.'
fi

if DISK_VALIDATE_RANGE INVALID '3G 200G' >/dev/null 2>&1; then
	fail 'A partition range beyond the target disk was accepted.'
fi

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
