#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
INSTALLER="$SCRIPT_DIR/../install-arachnos.sh"
TEMP_DIR="$(mktemp -d)"
PASS_COUNT=0
FAIL_COUNT=0

cleanup() {
    rm -rf -- "$TEMP_DIR"
}
trap cleanup EXIT

make_fixture() {
    local fixture="$1"
    mkdir -p "$fixture"
    cat > "$fixture/lsblk.tsv" <<'LSBLK'
NAME	TYPE	MODEL	SERIAL	TRAN	VENDOR	SIZE	RM	RO	MOUNTPOINTS	PKNAME	LABEL
/dev/vmtest	disk	QEMU Virtual Disk	TEST123	virtio	QEMU	64424509440	0	0			
/dev/vmtest1	part					1073741824	0	0		vmtest	
/dev/vmtest2	part					63350767616	0	0		vmtest	
LSBLK
    cat > "$fixture/findmnt.tsv" <<'FINDMNT'
SOURCE	TARGET	FSTYPE
FINDMNT
    cat > "$fixture/losetup.tsv" <<'LOSETUP'
LOOP	BACK-FILE
LOSETUP
    cat > "$fixture/cpuinfo" <<'CPUINFO'
processor : 0
flags : fpu vme de pse tsc msr pae mce cx8 apic sep mtrr pge mca cmov pat pse36 clflush mmx fxsr sse sse2 ss ht syscall nx lm ssse3 sse4_1 sse4_2 popcnt lahf_lm cx16 avx avx2 f16c fma bmi1 bmi2 abm movbe xsave
CPUINFO
    cat > "$fixture/pacman.conf" <<'PACMAN'
[options]
[cachyos-v3]
[cachyos-core-v3]
[cachyos-extra-v3]
[cachyos]
[core]
[extra]
[multilib]
PACMAN
}

set_field() {
    local fixture="$1"
    local line="$2"
    local column="$3"
    local value="$4"
    local input="$fixture/lsblk.tsv"
    local output="$fixture/lsblk.tsv.tmp"

    awk -F '\t' -v OFS='\t' -v line="$line" -v column="$column" -v value="$value" '
        NR == line { $column = value }
        { print }
    ' "$input" > "$output"
    mv -- "$output" "$input"
}

run_case() {
    local name="$1"
    local expected_status="$2"
    local fixture="$3"
    shift 3
    local output
    local status

    set +e
    if [[ "$fixture" == "-" ]]; then
        output="$(bash "$INSTALLER" "$@" 2>&1)"
    else
        output="$(ARACHNOS_TEST_FIXTURE_DIR="$fixture" bash "$INSTALLER" "$@" 2>&1)"
    fi
    status=$?
    set -e

    if [[ "$status" -eq "$expected_status" ]]; then
        if [[ "$name" == "valid bare-metal serial-locked dry-run" ]]; then
            if [[ "$output" != *"Z9AV60XG"* || "$output" != *"BARE-METAL"* ||
                "$output" != *"hard-locked"* || "$output" != *"NVMe"* ]]; then
                printf 'FAIL: %s (bare-metal plan output incomplete)\n' "$name"
                ((FAIL_COUNT += 1))
                return
            fi
        fi
        if [[ "$name" == "valid virtio 60 GiB dry-run" ||
            "$name" == "valid virtio-scsi QEMU dry-run" ]]; then
            if [[ "$output" != *"Btrfs subvolumes:"* || "$output" != *"NO LUKS"* ||
                "$output" != *"cow_spacesize=4G"* ]]; then
                printf 'FAIL: %s (plan output incomplete)\n' "$name"
                ((FAIL_COUNT += 1))
                return
            fi
        fi
        printf 'PASS: %s\n' "$name"
        ((PASS_COUNT += 1))
    else
        printf 'FAIL: %s (expected exit %s, got %s)\n' "$name" "$expected_status" "$status"
        if [[ -n "$output" ]]; then
            printf '  %s\n' "$output"
        fi
        ((FAIL_COUNT += 1))
    fi
}

assert_wrong_confirmation() {
    local output
    local status

    set +e
    output="$(bash -c '
        source "$1"
        CANONICAL_TARGET=/dev/vmtest
        confirm_install
    ' _ "$INSTALLER" <<< 'not-the-required-phrase' 2>&1)"
    status=$?
    set -e

    if [[ "$status" -ne 0 && "$output" == *"confirmation did not match"* ]]; then
        printf 'PASS: wrong confirmation phrase refused\n'
        ((PASS_COUNT += 1))
    else
        printf 'FAIL: wrong confirmation phrase refused\n'
        ((FAIL_COUNT += 1))
    fi
}

make_bare_metal_fixture() {
    local fixture="$1"
    make_fixture "$fixture"
    set_field "$fixture" 2 3 "ST1000DM010-2EP102"
    set_field "$fixture" 2 4 "Z9AV60XG"
    set_field "$fixture" 2 5 "sata"
    set_field "$fixture" 2 6 "ATA"
    set_field "$fixture" 2 7 "1000204886016"
}

assert_wrong_bare_metal_confirmation() {
    local output
    local status
    set +e
    output="$(bash -c '
        source "$1"
        BARE_METAL=true
        CANONICAL_TARGET=/dev/sda
        confirm_install
    ' _ "$INSTALLER" <<< 'INSTALL-ARACHNOS-BARE-METAL:WRONGSERIAL' 2>&1)"
    status=$?
    set -e
    if [[ "$status" -ne 0 && "$output" == *"confirmation did not match"* ]]; then
        printf 'PASS: wrong bare-metal confirmation phrase refused\n'
        ((PASS_COUNT += 1))
    else
        printf 'FAIL: wrong bare-metal confirmation phrase refused\n'
        ((FAIL_COUNT += 1))
    fi
}

assert_bare_metal_hard_lock() {
    local output
    local status
    set +e
    output="$(bash -c '
        source "$1"
        refuse_bare_metal_install
    ' _ "$INSTALLER" 2>&1)"
    status=$?
    set -e
    if [[ "$status" -ne 0 && "$output" == *"hard-locked"* &&
        "$output" == *"Z9AV60XG"* ]]; then
        printf 'PASS: bare-metal hard lock refuses real install\n'
        ((PASS_COUNT += 1))
    else
        printf 'FAIL: bare-metal hard lock refuses real install\n'
        ((FAIL_COUNT += 1))
    fi
}

valid_fixture="$TEMP_DIR/valid"
make_fixture "$valid_fixture"
run_case "valid virtio 60 GiB dry-run" 0 "$valid_fixture" --target /dev/vmtest --dry-run

scsi_fixture="$TEMP_DIR/virtio-scsi"
make_fixture "$scsi_fixture"
set_field "$scsi_fixture" 2 3 "QEMU HARDDISK"
set_field "$scsi_fixture" 2 5 "scsi"
run_case "valid virtio-scsi QEMU dry-run" 0 "$scsi_fixture" --target /dev/vmtest --dry-run

nvme_fixture="$TEMP_DIR/nvme"
make_fixture "$nvme_fixture"
set_field "$nvme_fixture" 2 5 "nvme"
run_case "nvme QEMU model refused" 1 "$nvme_fixture" --target /dev/vmtest --dry-run

sata_fixture="$TEMP_DIR/sata"
make_fixture "$sata_fixture"
set_field "$sata_fixture" 2 5 "sata"
run_case "sata refused" 1 "$sata_fixture" --target /dev/vmtest --dry-run

small_fixture="$TEMP_DIR/small"
make_fixture "$small_fixture"
set_field "$small_fixture" 2 7 "10737418240"
run_case "too small 10 GiB refused" 1 "$small_fixture" --target /dev/vmtest --dry-run

large_fixture="$TEMP_DIR/large"
make_fixture "$large_fixture"
set_field "$large_fixture" 2 7 "214748364800"
run_case "too big 200 GiB refused" 1 "$large_fixture" --target /dev/vmtest --dry-run

removable_fixture="$TEMP_DIR/removable"
make_fixture "$removable_fixture"
set_field "$removable_fixture" 2 8 "1"
run_case "RM=1 refused" 1 "$removable_fixture" --target /dev/vmtest --dry-run

readonly_fixture="$TEMP_DIR/readonly"
make_fixture "$readonly_fixture"
set_field "$readonly_fixture" 2 9 "1"
run_case "RO=1 refused" 1 "$readonly_fixture" --target /dev/vmtest --dry-run

mounted_fixture="$TEMP_DIR/mounted"
make_fixture "$mounted_fixture"
set_field "$mounted_fixture" 3 10 "/mnt"
run_case "mounted partition refused" 1 "$mounted_fixture" --target /dev/vmtest --dry-run

live_fixture="$TEMP_DIR/live-boot"
make_fixture "$live_fixture"
printf '/dev/vmtest2\t/run/archiso/bootmnt\tiso9660\n' >> "$live_fixture/findmnt.tsv"
run_case "live-boot backing device refused" 1 "$live_fixture" --target /dev/vmtest --dry-run

loop_iso_fixture="$TEMP_DIR/loop-iso"
make_fixture "$loop_iso_fixture"
cat >> "$loop_iso_fixture/lsblk.tsv" <<'LSBLK'
/dev/sr0	rom
/dev/loop0	loop
LSBLK
cat >> "$loop_iso_fixture/findmnt.tsv" <<'FINDMNT'
/dev/sr0	/run/archiso/bootmnt	iso9660
/dev/loop0	/run/archiso/airootfs	squashfs
FINDMNT
printf '/dev/loop0\t/run/archiso/bootmnt/arch/x86_64/airootfs.sfs\n' \
    >> "$loop_iso_fixture/losetup.tsv"
run_case "loop-backed ISO dry-run proceeds" 0 "$loop_iso_fixture" --target /dev/vmtest --dry-run

loop_target_fixture="$TEMP_DIR/loop-target"
make_fixture "$loop_target_fixture"
printf '/dev/loop0\t/run/archiso/airootfs\tsquashfs\n' >> "$loop_target_fixture/findmnt.tsv"
printf '/dev/loop0\t/mnt/target-image.sfs\n' >> "$loop_target_fixture/losetup.tsv"
printf '/dev/vmtest2\t/mnt\text4\n' >> "$loop_target_fixture/findmnt.tsv"
cat >> "$loop_target_fixture/lsblk.tsv" <<'LSBLK'
/dev/loop0	loop
LSBLK
run_case "loop-backed target disk refused" 1 "$loop_target_fixture" --target /dev/vmtest --dry-run

run_case "missing target refused" 1 "$valid_fixture" --dry-run
run_case "partition target refused" 1 "$valid_fixture" --target /dev/vmtest1 --dry-run
assert_wrong_confirmation

run_case "fixture refused in real mode" 1 "$valid_fixture" --target /dev/vmtest
run_case "dry-run guard failure is non-zero" 1 "$nvme_fixture" --target /dev/vmtest --dry-run

repo_fixture="$TEMP_DIR/repo-order"
make_fixture "$repo_fixture"
cat > "$repo_fixture/pacman.conf" <<'PACMAN'
[options]
[cachyos-v3]
[cachyos-core-v3]
[cachyos-extra-v3]
[core]
[cachyos]
[extra]
[multilib]
PACMAN
run_case "wrong repo order refused" 1 "$repo_fixture" --target /dev/vmtest --dry-run

cpu_fixture="$TEMP_DIR/cpu-flags"
make_fixture "$cpu_fixture"
cat > "$cpu_fixture/cpuinfo" <<'CPUINFO'
processor : 0
flags : fpu sse2
CPUINFO
run_case "missing CPU flags refused" 1 "$cpu_fixture" --target /dev/vmtest --dry-run

run_case "fixture without dry-run refused" 1 "$valid_fixture" --target /dev/vmtest

# --- Bare-metal guard-prep (serial-locked, hard-locked install) ---
bare_fixture="$TEMP_DIR/bare-metal-valid"
make_bare_metal_fixture "$bare_fixture"
run_case "valid bare-metal serial-locked dry-run" 0 "$bare_fixture" --target /dev/vmtest --bare-metal --dry-run

bare_wrong_serial="$TEMP_DIR/bare-metal-wrong-serial"
make_bare_metal_fixture "$bare_wrong_serial"
set_field "$bare_wrong_serial" 2 4 "Z9AV60XH"
run_case "bare-metal wrong serial refused" 1 "$bare_wrong_serial" --target /dev/vmtest --bare-metal --dry-run

bare_wrong_model="$TEMP_DIR/bare-metal-wrong-model"
make_bare_metal_fixture "$bare_wrong_model"
set_field "$bare_wrong_model" 2 3 "ST1000DM010-2EP999"
run_case "bare-metal wrong model refused" 1 "$bare_wrong_model" --target /dev/vmtest --bare-metal --dry-run

bare_nvme_tran="$TEMP_DIR/bare-metal-nvme-tran"
make_bare_metal_fixture "$bare_nvme_tran"
set_field "$bare_nvme_tran" 2 5 "nvme"
run_case "bare-metal nvme transport refused" 1 "$bare_nvme_tran" --target /dev/vmtest --bare-metal --dry-run

run_case "bare-metal nvme device path refused" 1 "$bare_fixture" --target /dev/nvme0n1 --bare-metal --dry-run
run_case "bare-metal nvme1 device path refused" 1 "$bare_fixture" --target /dev/nvme1n1 --bare-metal --dry-run

bare_small="$TEMP_DIR/bare-metal-small"
make_bare_metal_fixture "$bare_small"
set_field "$bare_small" 2 7 "64424509440"
run_case "bare-metal 60 GiB size refused" 1 "$bare_small" --target /dev/vmtest --bare-metal --dry-run

bare_mounted="$TEMP_DIR/bare-metal-mounted"
make_bare_metal_fixture "$bare_mounted"
set_field "$bare_mounted" 3 10 "/run/media/michaelh/Cold Storage"
run_case "bare-metal mounted Cold Storage refused" 1 "$bare_mounted" --target /dev/vmtest --bare-metal --dry-run

run_case "vm disk in bare-metal mode refused" 1 "$valid_fixture" --target /dev/vmtest --bare-metal --dry-run
run_case "bare-metal disk in vm mode refused" 1 "$bare_fixture" --target /dev/vmtest --dry-run
run_case "duplicate bare-metal flag refused" 1 "$bare_fixture" --target /dev/vmtest --bare-metal --bare-metal --dry-run
run_case "bare-metal fixture without dry-run refused" 1 "$bare_fixture" --target /dev/vmtest --bare-metal

assert_wrong_bare_metal_confirmation
assert_bare_metal_hard_lock

printf '\nResults: %s passed, %s failed\n' "$PASS_COUNT" "$FAIL_COUNT"
((FAIL_COUNT == 0))
