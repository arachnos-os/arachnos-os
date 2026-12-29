#!/usr/bin/env bash
set -euo pipefail

# VM-ONLY install. Bare metal requires Michael's separate explicit yes; it
# has NOT been given. The --bare-metal guard mode below is prep only: its
# guards and dry-run plan exist and are tested, but a non-dry-run bare-metal
# invocation is hard-locked and refuses before any write. Removing that lock
# is a future reviewed change, only after Michael's explicit yes naming
# serial Z9AV60XG. Riley OS/CachyOS is untouched. This is mutable Arch+CachyOS,
# never bootc. Zero secrets; no deck art. Do not alter the restore-symlinks
# 23 invariant.
# Reinstall means wipe the qcow2 host-side. Second-run idempotency belongs to
# helper/first-boot scripts, not this destructive installer.
#
# ARACHNOS_TEST_FIXTURE_DIR is a loudly restricted test seam: with --dry-run
# only, it supplies lsblk.tsv, findmnt.tsv, losetup.tsv, cpuinfo, and
# pacman.conf inputs.
# It never substitutes commands and is rejected for real mode.

CREATED_MOUNTS=()
CANONICAL_TARGET=""
DRY_RUN=false
BARE_METAL=false
TARGET=""
TARGET_SIZE_BYTES=""
# Bare-metal target lock: exactly one physical disk is ever eligible.
# Device letters shuffle between boots; model+serial do not.
BARE_METAL_MODEL="ST1000DM010-2EP102"
BARE_METAL_SERIAL="Z9AV60XG"
FIXTURE_MODE=false

usage() {
    cat <<'USAGE'
Usage: install-arachnos.sh --target /dev/DEV [--dry-run] [--bare-metal] [--help]

--target     Required whole-disk device. There is no default disk.
--dry-run    Run all guards and print the plan without writing anything.
--bare-metal Guard-prep mode for the one serial-locked physical disk
             (ST1000DM010-2EP102 / Z9AV60XG). Dry-run only in effect:
             a real bare-metal install is hard-locked pending Michael's
             separate explicit yes and refuses before any write.
--help       Show this help.
USAGE
}

die() {
    printf 'ERROR: %s\n' "$*" >&2
    return 1
}

mount_created() {
    local -a mount_args=("$@")
    local mount_target

    if ((${#mount_args[@]} < 2)); then
        die "mount_created requires a mount source and target"
        return 1
    fi
    mount_target="${mount_args[${#mount_args[@]}-1]}"
    mount "${mount_args[@]}"
    CREATED_MOUNTS+=("$mount_target")
}

umount_created() {
    local mount_target="${1:?mount target required}"
    local last_index
    last_index=$((${#CREATED_MOUNTS[@]} - 1))

    if ((last_index < 0)) || [[ "${CREATED_MOUNTS[$last_index]}" != "$mount_target" ]]; then
        die "mounts must be unmounted in strict LIFO order"
        return 1
    fi
    umount -- "$mount_target"
    unset 'CREATED_MOUNTS[last_index]'
}

cleanup_created_mounts() {
    local status=$?
    local last_index

    trap - EXIT ERR
    while ((${#CREATED_MOUNTS[@]} > 0)); do
        last_index=$((${#CREATED_MOUNTS[@]} - 1))
        if ! umount -- "${CREATED_MOUNTS[$last_index]}"; then
            printf 'ERROR: failed to unmount installer-created mount %s\n' \
                "${CREATED_MOUNTS[$last_index]}" >&2
            status=1
        fi
        unset 'CREATED_MOUNTS[last_index]'
    done
    exit "$status"
}

parse_args() {
    local target_seen=false
    local help_seen=false
    local bare_metal_seen=false

    while (($# > 0)); do
        case "$1" in
            --target)
                if [[ "$target_seen" == true ]] || (($# < 2)); then
                    die "--target must be provided exactly once with a device path"
                    return 1
                fi
                TARGET="$2"
                target_seen=true
                shift 2
                ;;
            --dry-run)
                DRY_RUN=true
                shift
                ;;
            --bare-metal)
                if [[ "$bare_metal_seen" == true ]]; then
                    die "--bare-metal must be provided at most once"
                    return 1
                fi
                BARE_METAL=true
                bare_metal_seen=true
                shift
                ;;
            --help)
                help_seen=true
                shift
                ;;
            *)
                die "unknown argument: $1"
                usage >&2
                return 1
                ;;
        esac
    done

    if [[ "$help_seen" == true ]]; then
        usage
        exit 0
    fi
    if [[ "$target_seen" != true ]]; then
        die "--target is required; no default disk is selected"
        usage >&2
        return 1
    fi
    if [[ ! "$TARGET" =~ ^/dev/[^/]+(/[^/]+)*$ ]]; then
        die "--target must be an absolute path under /dev"
        return 1
    fi
}

configure_fixture_mode() {
    if [[ ${ARACHNOS_TEST_FIXTURE_DIR+x} ]]; then
        if [[ "$DRY_RUN" != true ]]; then
            die "ARACHNOS_TEST_FIXTURE_DIR is permitted only with --dry-run"
            return 1
        fi
        FIXTURE_MODE=true
        if [[ ! -d "$ARACHNOS_TEST_FIXTURE_DIR" ]]; then
            die "test fixture directory does not exist"
            return 1
        fi
        local fixture_file
        for fixture_file in lsblk.tsv findmnt.tsv losetup.tsv cpuinfo pacman.conf; do
            if [[ ! -f "$ARACHNOS_TEST_FIXTURE_DIR/$fixture_file" ]]; then
                die "test fixture is missing $fixture_file"
                return 1
            fi
        done
    fi
}

fixture_field() {
    local field="$1"
    local device="$2"
    local fixture="$ARACHNOS_TEST_FIXTURE_DIR/lsblk.tsv"

    awk -F '\t' -v wanted="$device" -v field="$field" '
        NR == 1 {
            for (i = 1; i <= NF; i++) {
                column[$i] = i
            }
            next
        }
        $1 == wanted {
            print $(column[field])
            found = 1
            exit
        }
        END {
            if (!found) {
                exit 1
            }
        }
    ' "$fixture"
}

lsblk_value() {
    local field="$1"
    local device="$2"

    if [[ "$FIXTURE_MODE" == true ]]; then
        fixture_field "$field" "$device"
    else
        lsblk --bytes --nodeps --noheadings --raw --paths --output "$field" "$device"
    fi
}

lsblk_tree() {
    if [[ "$FIXTURE_MODE" == true ]]; then
        awk -F '\t' 'NR > 1 { printf "%s\t%s\t%s\n", $1, $2, $11 }' \
            "$ARACHNOS_TEST_FIXTURE_DIR/lsblk.tsv"
    else
        lsblk --noheadings --raw --paths --output NAME,TYPE,PKNAME "$CANONICAL_TARGET"
    fi
}

findmnt_rows() {
    if [[ "$FIXTURE_MODE" == true ]]; then
        awk -F '\t' 'NR > 1 { printf "%s\t%s\t%s\n", $1, $2, $3 }' \
            "$ARACHNOS_TEST_FIXTURE_DIR/findmnt.tsv"
    else
        findmnt --raw --noheadings --output SOURCE,TARGET,FSTYPE
    fi
}

losetup_backing_file() {
    local device="$1"
    if [[ "$FIXTURE_MODE" == true ]]; then
        awk -F '\t' -v wanted="$device" '
            NR > 1 && $1 == wanted { print $2; found = 1; exit }
            END { if (!found) exit 1 }
        ' "$ARACHNOS_TEST_FIXTURE_DIR/losetup.tsv"
    else
        losetup -n -O BACK-FILE "$device"
    fi
}

cpuinfo_path() {
    if [[ "$FIXTURE_MODE" == true ]]; then
        printf '%s\n' "$ARACHNOS_TEST_FIXTURE_DIR/cpuinfo"
    else
        printf '%s\n' /proc/cpuinfo
    fi
}

pacman_conf_path() {
    if [[ "$FIXTURE_MODE" == true ]]; then
        printf '%s\n' "$ARACHNOS_TEST_FIXTURE_DIR/pacman.conf"
    else
        printf '%s\n' /etc/pacman.conf
    fi
}

guard_target_path() {
    if [[ ! -e "$TARGET" && "$FIXTURE_MODE" != true ]]; then
        die "target device does not exist: $TARGET"
        return 1
    fi
    if [[ "$FIXTURE_MODE" != true && ! -b "$TARGET" ]]; then
        die "target is not a block device: $TARGET"
        return 1
    fi

    CANONICAL_TARGET="$(readlink -m -- "$TARGET")"
    if [[ ! "$CANONICAL_TARGET" =~ ^/dev/[^/]+(/[^/]+)*$ ]]; then
        die "target did not resolve to a canonical /dev path"
        return 1
    fi
    # Bare-metal mode refuses every NVMe device by path before any other
    # identity check: the CachyOS/Riley OS drive and the Crucial storage
    # drive are both NVMe and are never eligible targets.
    if [[ "$BARE_METAL" == true && "$CANONICAL_TARGET" == /dev/nvme* ]]; then
        die "bare-metal mode refuses NVMe targets outright: $CANONICAL_TARGET"
        return 1
    fi
}

guard_disk_identity() {
    local name
    local disk_type
    local serial
    local transport
    local vendor
    local model
    local size_bytes
    local removable
    local read_only
    local minimum_bytes=$((20 * 1024 * 1024 * 1024))
    local maximum_bytes=$((120 * 1024 * 1024 * 1024))
    if [[ "$BARE_METAL" == true ]]; then
        # 1 TB Seagate reports 1000204886016 bytes (931.5 GiB). The window
        # tolerates reporting variance while excluding every other disk
        # class in the tower; serial below is the primary lock.
        minimum_bytes=$((900 * 1024 * 1024 * 1024))
        maximum_bytes=$((1000 * 1024 * 1024 * 1024))
    fi

    name="$(lsblk_value NAME "$CANONICAL_TARGET")" || {
        die "unable to read target name from lsblk"
        return 1
    }
    if [[ -z "$name" ]]; then
        die "lsblk returned an empty target name"
        return 1
    fi
    disk_type="$(lsblk_value TYPE "$CANONICAL_TARGET")" || {
        die "unable to read target type from lsblk"
        return 1
    }
    if [[ "$disk_type" != disk ]]; then
        die "target must be a whole disk (lsblk TYPE=disk)"
        return 1
    fi

    transport="$(lsblk_value TRAN "$CANONICAL_TARGET")" || {
        die "unable to read target transport from lsblk"
        return 1
    }
    vendor="$(lsblk_value VENDOR "$CANONICAL_TARGET")" || {
        die "unable to read target vendor from lsblk"
        return 1
    }
    serial="$(lsblk_value SERIAL "$CANONICAL_TARGET")" || {
        die "unable to read target serial from lsblk"
        return 1
    }
    if [[ "$BARE_METAL" != true ]]; then
        : "$serial" # Virtio-blk may legitimately expose no serial.
    fi
    model="$(lsblk_value MODEL "$CANONICAL_TARGET")" || {
        die "unable to read target model from lsblk"
        return 1
    }
    # These are deliberately alternative signatures: virtio-blk has no
    # QEMU vendor/model strings, while virtio-scsi is exposed as scsi.
    # Requiring one pure AND condition would reject virtio-blk; accepting
    # model-only matches would incorrectly admit physical SATA/NVMe/USB disks.
    if [[ "$BARE_METAL" == true ]]; then
        # Serial-locked physical disk: transport, model and serial must ALL
        # match exactly (case-sensitive). Any mismatch refuses, including a
        # same-model disk with a different serial.
        if [[ "$transport" == nvme ]]; then
            die "bare-metal mode refuses NVMe transport outright"
            return 1
        fi
        if [[ "$transport" != sata ]]; then
            die "bare-metal target must be SATA (TRAN=$transport)"
            return 1
        fi
        if [[ "$model" != "$BARE_METAL_MODEL" ]]; then
            die "bare-metal model mismatch (MODEL=$model, required $BARE_METAL_MODEL)"
            return 1
        fi
        if [[ "$serial" != "$BARE_METAL_SERIAL" ]]; then
            die "bare-metal serial mismatch (SERIAL=$serial, required $BARE_METAL_SERIAL)"
            return 1
        fi
    elif [[ "$transport" == virtio ]]; then
        :
    elif [[ "$transport" == scsi && "${vendor^^}" == QEMU && "${model^^}" == *QEMU* ]]; then
        :
    else
        die "VM-only target signature rejected (TRAN=$transport, VENDOR=$vendor, MODEL=$model)"
        return 1
    fi

    size_bytes="$(lsblk_value SIZE "$CANONICAL_TARGET")" || {
        die "unable to read target size from lsblk"
        return 1
    }
    if [[ ! "$size_bytes" =~ ^[0-9]+$ ]] ||
        ((size_bytes < minimum_bytes || size_bytes > maximum_bytes)); then
        die "target size $size_bytes outside permitted range $minimum_bytes-$maximum_bytes bytes"
        return 1
    fi
    TARGET_SIZE_BYTES="$size_bytes"

    removable="$(lsblk_value RM "$CANONICAL_TARGET")" || {
        die "unable to read target removable flag from lsblk"
        return 1
    }
    if [[ "$removable" != 0 ]]; then
        die "removable targets are refused"
        return 1
    fi
    read_only="$(lsblk_value RO "$CANONICAL_TARGET")" || {
        die "unable to read target read-only flag from lsblk"
        return 1
    }
    if [[ "$read_only" != 0 ]]; then
        die "read-only targets are refused"
        return 1
    fi
}

guard_target_partitions() {
    local tree
    local device
    local device_type
    local mountpoints
    local label
    local swap_device
    local swap_canonical
    local -a partition_devices=()

    tree="$(lsblk_tree)" || {
        die "unable to enumerate target and partitions with lsblk"
        return 1
    }
    while IFS=$'\t ' read -r device device_type _; do
        [[ -n "$device" ]] || continue
        if [[ "$device_type" == part ]]; then
            partition_devices+=("$device")
            label="$(lsblk_value LABEL "$device")" || {
                die "unable to read partition label from lsblk"
                return 1
            }
            if [[ "${label,,}" == *arachnos* ]]; then
                die "an Arachnos-labelled partition already exists; reinstall by wiping the qcow2 host-side"
                return 1
            fi
        fi
        mountpoints="$(lsblk_value MOUNTPOINTS "$device")" || {
            die "unable to read mountpoints from lsblk"
            return 1
        }
        if [[ -n "${mountpoints//[[:space:]]/}" ]]; then
            die "target or partition is mounted: $device"
            return 1
        fi
    done <<< "$tree"

    if [[ ! -r /proc/swaps ]]; then
        die "cannot inspect /proc/swaps; refusing target"
        return 1
    fi
    while IFS= read -r swap_device; do
        [[ -n "$swap_device" ]] || continue
        swap_canonical="$(readlink -m -- "$swap_device")"
        for device in "${partition_devices[@]}"; do
            if [[ "$swap_canonical" == "$(readlink -m -- "$device")" ]]; then
                die "target partition is active swap: $device"
                return 1
            fi
        done
    done < <(awk 'NR > 1 { print $1 }' /proc/swaps)
}

resolve_source_disk() {
    local source="$1"
    local depth="${2:-0}"
    local source_path
    local source_type
    local parent_name
    local backing_file
    local mount_rows
    local candidate_source
    local candidate_target
    local mount_source=""
    local longest_mount=0

    ((depth < 16)) || return 1

    source="${source%%\[*}"
    if [[ ! "$source" =~ ^/dev/ ]]; then
        return 2
    fi
    source_path="$(readlink -m -- "$source")"
    source_type="$(lsblk_value TYPE "$source_path")" || return 1
    if [[ "$source_type" == rom ]]; then
        return 2
    elif [[ "$source_type" == part ]]; then
        parent_name="$(lsblk_value PKNAME "$source_path")" || return 1
        [[ -n "$parent_name" ]] || return 1
        if [[ "$parent_name" == /dev/* ]]; then
            printf '%s\n' "$(readlink -m -- "$parent_name")"
        else
            printf '%s\n' "$(readlink -m -- "/dev/$parent_name")"
        fi
    elif [[ "$source_type" == disk ]]; then
        printf '%s\n' "$source_path"
    elif [[ "$source_type" == loop ]]; then
        backing_file="$(losetup_backing_file "$source_path")" || return 1
        backing_file="${backing_file#"${backing_file%%[![:space:]]*}"}"
        backing_file="${backing_file%"${backing_file##*[![:space:]]}"}"
        [[ -n "$backing_file" ]] || return 1
        if [[ "$backing_file" == /dev/* ]]; then
            resolve_source_disk "$backing_file" "$((depth + 1))"
            return $?
        fi

        mount_rows="$(findmnt_rows)" || return 1
        while IFS=$'\t ' read -r candidate_source candidate_target _; do
            [[ -n "$candidate_source" && -n "$candidate_target" ]] || continue
            if [[ "$candidate_target" == / ]]; then
                [[ "$backing_file" == /* ]] || continue
            elif [[ "$backing_file" != "$candidate_target" &&
                "$backing_file" != "$candidate_target"/* ]]; then
                continue
            fi
            if ((${#candidate_target} > longest_mount)); then
                longest_mount=${#candidate_target}
                mount_source="$candidate_source"
            fi
        done <<< "$mount_rows"
        [[ -n "$mount_source" ]] || return 1
        resolve_source_disk "$mount_source" "$((depth + 1))"
    else
        return 1
    fi
}

guard_live_boot_backing_device() {
    local rows
    local source
    local mount_target
    local filesystem
    local backing_disk
    local resolve_status

    rows="$(findmnt_rows)" || {
        die "unable to inspect active mounts with findmnt"
        return 1
    }
    while IFS=$'\t ' read -r source mount_target filesystem _; do
        [[ -n "$source" ]] || continue
        if [[ "$mount_target" != /run/archiso && "$mount_target" != /run/archiso/* &&
            "$filesystem" != iso9660 && "$filesystem" != udf ]]; then
            continue
        fi
        if backing_disk="$(resolve_source_disk "$source")"; then
            if [[ "$backing_disk" == "$CANONICAL_TARGET" ]]; then
                die "target backs the running live boot or an active ISO mount"
                return 1
            fi
        else
            resolve_status=$?
            if ((resolve_status == 1)) && [[ "$source" == /dev/* ]]; then
                die "unable to resolve active live/ISO mount backing device: $source"
                return 1
            fi
        fi
    done <<< "$rows"
}

guard_cpu_features() {
    local cpuinfo
    local flags_line
    local flags
    local required_flag
    local -a required_flags=(
        avx avx2 bmi1 bmi2 f16c fma movbe xsave popcnt
        sse4_1 sse4_2 ssse3 lahf_lm
    )

    cpuinfo="$(cpuinfo_path)"
    flags_line="$(grep -m 1 -E '^[[:space:]]*flags[[:space:]]*:' "$cpuinfo" || true)"
    if [[ -z "$flags_line" ]]; then
        die "cannot read CPU flags; refusing non-x86-64-v3 live environment"
        return 1
    fi
    flags="${flags_line#*:}"
    for required_flag in "${required_flags[@]}"; do
        if [[ " $flags " != *" $required_flag "* ]]; then
            die "live CPU is missing required x86-64-v3 flag: $required_flag"
            return 1
        fi
    done
    if [[ " $flags " != *" lzcnt "* && " $flags " != *" abm "* ]]; then
        die "live CPU is missing required x86-64-v3 flag group: lzcnt/abm"
        return 1
    fi
    if [[ " $flags " != *" cmpxchg16b "* && " $flags " != *" cx16 "* ]]; then
        die "live CPU is missing required x86-64-v3 flag group: cmpxchg16b/cx16"
        return 1
    fi
}

guard_repo_order() {
    local pacman_conf
    local actual_order
    local expected_order

    pacman_conf="$(pacman_conf_path)"
    expected_order=$'cachyos-v3\ncachyos-core-v3\ncachyos-extra-v3\ncachyos\ncore\nextra\nmultilib'
    actual_order="$(awk '
        /^[[:space:]]*\[[^]]+\][[:space:]]*(#.*)?$/ {
            section = $0
            sub(/^[[:space:]]*\[/, "", section)
            sub(/\].*$/, "", section)
            if (section == "cachyos-v3" || section == "cachyos-core-v3" ||
                section == "cachyos-extra-v3" || section == "cachyos" ||
                section == "core" || section == "extra" || section == "multilib") {
                print section
            }
        }
    ' "$pacman_conf")"

    if [[ "$actual_order" != "$expected_order" ]]; then
        die "live /etc/pacman.conf repository order is missing or incorrect"
        return 1
    fi
    # The target copy is checked after it is written in the install body.
}

run_all_guards() {
    guard_target_path
    guard_disk_identity
    guard_target_partitions
    guard_live_boot_backing_device
    guard_cpu_features
    guard_repo_order
}

print_plan() {
    if [[ "$BARE_METAL" == true ]]; then
        cat <<PLAN
Arachnos BARE-METAL guard-prep plan (no writes in --dry-run; real install
is hard-locked pending Michael's separate explicit yes):
  Target disk: $CANONICAL_TARGET ($BARE_METAL_MODEL, serial $BARE_METAL_SERIAL,
               $TARGET_SIZE_BYTES bytes, SATA). No other disk is eligible;
               every NVMe device is refused outright, so the CachyOS/Riley
               OS drive and the Crucial storage drive cannot be selected.
  Disk layout: GPT; 1 GiB EFI System Partition on THIS disk; Btrfs root on
               remaining space (~930 GiB). Btrfs subvolumes: @, @home,
               @var_log, @var_cache, @.snapshots.
  Boot: systemd-boot entry on this disk's own ESP, selected via the BIOS
        boot menu. CachyOS/Riley OS boot entries are never edited.
        Secure Boot must be verified disabled before first boot (Arachnos
        boot chain is unsigned); checked 2026-12-28: disabled (setup).
  Packages: mutable Arch + CachyOS base/system, Btrfs + Snapper, systemd-boot,
            networking, SSH, zram, and Steam support; no bootc.
  Strip list: live autologin, lock-screen, faillock, locale, and ISO overrides.
  User setup: prompt for an operator account and configure it in chroot.
  SSH firstboot: first-boot SSH setup; no credentials or secrets embedded.
  Snapper: configure root snapshots and their scheduled cleanup.
  zram: size = min(installed RAM / 2, 16384 MiB).
  Encryption: NO LUKS.
  Steam is installed-only and requires manual login by Michael.
  Preconditions at install sitting: Cold Storage unmounted (mounted target
  is refused), verified backup on the Crucial present, Michael present.
PLAN
        return 0
    fi
    cat <<'PLAN'
Arachnos VM installer plan (no writes in --dry-run):
  Disk layout: GPT; 1 GiB EFI System Partition; Btrfs root on remaining space.
  Btrfs subvolumes: @, @home, @var_log, @var_cache, @.snapshots.
  Packages: mutable Arch + CachyOS base/system, Btrfs + Snapper, systemd-boot,
            networking, SSH, zram, and Steam support; no bootc.
  Boot entries: UEFI systemd-boot Arachnos entry and fallback entry.
  Strip list: live autologin, lock-screen, faillock, locale, and ISO overrides.
  User setup: prompt for an operator account and configure it in chroot.
  SSH firstboot: first-boot SSH setup; no credentials or secrets embedded.
  Snapper: configure root snapshots and their scheduled cleanup.
  zram: size = min(installed RAM / 2, 16384 MiB).
  Encryption: NO LUKS.
  Overlay: cow_spacesize=4G for the live environment; Steam is installed-only
           and requires manual login.
PLAN
}

confirm_install() {
    local phrase
    if [[ "$BARE_METAL" == true ]]; then
        # Phrase names the serial, not the device letter: letters shuffle.
        phrase="INSTALL-ARACHNOS-BARE-METAL:$BARE_METAL_SERIAL"
    else
        phrase="INSTALL-ARACHNOS-VM:$CANONICAL_TARGET"
    fi
    local response

    printf 'Type exactly %s to continue: ' "$phrase" >&2
    if ! IFS= read -r response; then
        die "confirmation was not received"
        return 1
    fi
    if [[ "$response" != "$phrase" ]]; then
        die "confirmation did not match"
        return 1
    fi
}

refuse_bare_metal_install() {
    die "bare-metal install is hard-locked: guard-prep build only. Michael's separate explicit yes naming serial $BARE_METAL_SERIAL has not been given; no writes were made."
    return 1
}

run_or_die() {
    local description="$1"
    shift

    if ! "$@"; then
        die "$description failed"
        return 1
    fi
}

wait_for_partitions() {
    local rows
    local device
    local number
    local attempts=0
    local partition_count
    local esp_device=""
    local root_device=""

    while ((attempts < 60)); do
        udevadm settle
        rows="$(lsblk --noheadings --raw --paths --output NAME,PARTN \
            "$CANONICAL_TARGET")" || {
            die "unable to enumerate newly-created partitions"
            return 1
        }
        partition_count=0
        esp_device=""
        root_device=""
        while read -r device number _; do
            [[ "$number" =~ ^[0-9]+$ ]] || continue
            ((partition_count += 1))
            case "$number" in
                1) esp_device="$device" ;;
                2) root_device="$device" ;;
            esac
        done <<< "$rows"

        if ((partition_count == 2)) &&
            [[ -b "$esp_device" && -b "$root_device" ]]; then
            printf '%s\n%s\n' "$esp_device" "$root_device"
            return 0
        fi
        sleep 1
        ((attempts += 1))
    done

    die "timed out waiting for the two GPT partition devices"
    return 1
}

format_and_mount_filesystems() {
    local esp_device="$1"
    local root_device="$2"
    local -a subvolumes=(
        @
        @home
        @var_log
        @var_cache
        @.snapshots
    )
    local subvolume

    # FAT volume labels are limited to 11 characters; the GPT name remains full.
    run_or_die "formatting the EFI System Partition" \
        mkfs.fat -F32 -n ARACHNOS_ES "$esp_device"
    run_or_die "formatting the Btrfs root partition" \
        mkfs.btrfs -f -L ARACHNOS "$root_device"

    mkdir -p /mnt
    mount_created -o noatime,compress=zstd:1,subvolid=5 "$root_device" /mnt
    for subvolume in "${subvolumes[@]}"; do
        run_or_die "creating Btrfs subvolume $subvolume" \
            btrfs subvolume create "/mnt/$subvolume"
    done
    umount_created /mnt

    mount_created -o noatime,compress=zstd:1,subvol=@ "$root_device" /mnt
    mkdir -p /mnt/home /mnt/var/log /mnt/var/cache /mnt/boot /mnt/.snapshots
    mount_created -o noatime,compress=zstd:1,subvol=@home \
        "$root_device" /mnt/home
    mount_created -o noatime,compress=zstd:1,subvol=@var_log \
        "$root_device" /mnt/var/log
    mount_created -o noatime,compress=zstd:1,subvol=@var_cache \
        "$root_device" /mnt/var/cache
    mount_created "$esp_device" /mnt/boot
    mount_created -o noatime,compress=zstd:1,subvol=@.snapshots \
        "$root_device" /mnt/.snapshots
}

verify_target_repo_order() {
    local target_conf="$1"
    local actual_order
    local expected_order

    expected_order=$'cachyos-v3\ncachyos-core-v3\ncachyos-extra-v3\ncachyos\ncore\nextra\nmultilib'
    actual_order="$(awk '
        /^[[:space:]]*\[[^]]+\][[:space:]]*(#.*)?$/ {
            section = $0
            sub(/^[[:space:]]*\[/, "", section)
            sub(/\].*$/, "", section)
            if (section == "cachyos-v3" || section == "cachyos-core-v3" ||
                section == "cachyos-extra-v3" || section == "cachyos" ||
                section == "core" || section == "extra" || section == "multilib") {
                print section
            }
        }
    ' "$target_conf")"

    if [[ "$actual_order" != "$expected_order" ]]; then
        die "target /etc/pacman.conf repository order is missing or incorrect"
        return 1
    fi
}

configure_target_base() {
    local locale_gen=/mnt/etc/locale.gen

    mkdir -p /mnt/etc
    cp -- /etc/pacman.conf /mnt/etc/pacman.conf
    verify_target_repo_order /mnt/etc/pacman.conf

    run_or_die "writing target hostname" \
        install -m 0644 /dev/stdin /mnt/etc/hostname <<< 'arachnos'
    ln -sfn /usr/share/zoneinfo/America/Toronto /mnt/etc/localtime
    printf 'LANG=en_CA.UTF-8\n' > /mnt/etc/locale.conf
    printf 'KEYMAP=us\n' > /mnt/etc/vconsole.conf

    if ! grep -Eq '^[[:space:]]*en_CA\.UTF-8[[:space:]]+UTF-8([[:space:]]|$)' \
        "$locale_gen"; then
        sed -i -E \
            's/^[[:space:]]*#[[:space:]]*(en_CA\.UTF-8[[:space:]]+UTF-8)/\1/' \
            "$locale_gen"
    fi
    if ! grep -Eq '^[[:space:]]*en_CA\.UTF-8[[:space:]]+UTF-8([[:space:]]|$)' \
        "$locale_gen"; then
        printf 'en_CA.UTF-8 UTF-8\n' >> "$locale_gen"
    fi
    arch-chroot /mnt locale-gen

    mkdir -p /mnt/etc/systemd
    cat > /mnt/etc/systemd/zram-generator.conf <<'ZRAM'
[zram0]
zram-size = min(ram / 2, 16384)
compression-algorithm = zstd
ZRAM

    if [[ -f /etc/sysctl.d/99-arachnos-relentless.conf ]]; then
        mkdir -p /mnt/etc/sysctl.d
        cp -- /etc/sysctl.d/99-arachnos-relentless.conf \
            /mnt/etc/sysctl.d/99-arachnos-relentless.conf
    fi

    cat > /mnt/etc/os-release <<'OS_RELEASE'
NAME="Arachnos OS"
PRETTY_NAME="Arachnos OS (Relentless)"
ID=arachnos
ID_LIKE=arch
BUILD_ID=rolling
VERSION_ID="2.4"
VARIANT="Relentless"
ANSI_COLOR="38;2;128;0;255"
HOME_URL="https://github.com/arachnos-os/arachnos-os"
OS_RELEASE

    if [[ -f /etc/sddm.conf.d/10-arachnos-wayland.conf ]]; then
        install -Dm644 /etc/sddm.conf.d/10-arachnos-wayland.conf \
            /mnt/etc/sddm.conf.d/10-arachnos-wayland.conf
    fi
    if [[ -f /etc/default/cpupower ]]; then
        install -Dm644 /etc/default/cpupower /mnt/etc/default/cpupower
    fi
}

write_mkinitcpio_config() {
    local live_theme=/usr/share/plymouth/themes/arachnos
    local image
    [[ -s "$live_theme/arachnos.plymouth" &&
        -s "$live_theme/arachnos.script" &&
        -s "$live_theme/emblem.png" ]] || {
        die "Arachnos Plymouth theme is missing from the live ISO"
        return 1
    }
    if ! {
        [[ -s /etc/plymouth/plymouthd.conf ]] &&
            grep -Eq '^[[:space:]]*Theme=arachnos[[:space:]]*$' \
                /etc/plymouth/plymouthd.conf
    }; then
        die "Arachnos Plymouth daemon configuration is missing from the live ISO"
        return 1
    fi
    mkdir -p /mnt/usr/share/plymouth/themes /mnt/etc/plymouth
    cp -a -- "$live_theme" /mnt/usr/share/plymouth/themes/arachnos
    install -m 0644 /etc/plymouth/plymouthd.conf /mnt/etc/plymouth/plymouthd.conf

    mkdir -p /mnt/etc/mkinitcpio.conf.d /mnt/etc/mkinitcpio.d
    rm -f /mnt/etc/mkinitcpio.conf.d/archiso.conf
    cat > /mnt/etc/mkinitcpio.conf.d/zz-arachnos.conf <<'MKINITCPIO'
HOOKS=(base systemd plymouth autodetect microcode modconf kms keyboard sd-vconsole block filesystems fsck)
MKINITCPIO
    sed -i -E \
        's/^HOOKS=.*/HOOKS=(base systemd plymouth autodetect microcode modconf kms keyboard sd-vconsole block filesystems fsck)/' \
        /mnt/etc/mkinitcpio.conf
    if ! grep -Eq '^HOOKS=.*\bplymouth\b' /mnt/etc/mkinitcpio.conf; then
        die "Plymouth hook is missing from the target mkinitcpio main configuration"
        return 1
    fi
    cat > /mnt/etc/mkinitcpio.d/linux-cachyos.preset <<'PRESET'
ALL_config="/etc/mkinitcpio.conf"
ALL_kver="/boot/vmlinuz-linux-cachyos"
PRESETS=('default' 'fallback')
default_image="/boot/initramfs-linux-cachyos.img"
fallback_image="/boot/initramfs-linux-cachyos-fallback.img"
fallback_options="-S autodetect"
PRESET

    if grep -R -Eiq '(^|[[:space:]])archiso([[:space:]]|$)' \
        /mnt/etc/mkinitcpio.conf /mnt/etc/mkinitcpio.conf.d; then
        die "archiso hook or configuration remains in the target initramfs config"
        return 1
    fi

    arch-chroot /mnt mkinitcpio -P
    [[ -s /mnt/boot/initramfs-linux-cachyos.img ]] || {
        die "default linux-cachyos initramfs was not generated"
        return 1
    }
    [[ -s /mnt/boot/initramfs-linux-cachyos-fallback.img ]] || {
        die "fallback linux-cachyos initramfs was not generated"
        return 1
    }
    for image in \
        /boot/initramfs-linux-cachyos.img \
        /boot/initramfs-linux-cachyos-fallback.img; do
        if ! arch-chroot /mnt lsinitcpio -l "$image" |
            grep -Fq 'usr/share/plymouth/themes/arachnos/arachnos.script'; then
            die "Arachnos Plymouth theme script is missing from $image"
            return 1
        fi
    done
}

install_systemd_boot() {
    local root_device="$1"
    local root_uuid
    local cpu_vendor
    local microcode_image=""
    local entries_dir=/mnt/boot/loader/entries

    root_uuid="$(blkid -s UUID -o value "$root_device")" || {
        die "unable to read root filesystem UUID"
        return 1
    }
    [[ -n "$root_uuid" ]] || {
        die "root filesystem UUID is empty"
        return 1
    }
    cpu_vendor="$(awk -F: '/^[[:space:]]*vendor_id[[:space:]]*:/ {
        gsub(/[[:space:]]/, "", $2)
        print $2
        exit
    }' /proc/cpuinfo)"
    case "$cpu_vendor" in
        AuthenticAMD) microcode_image=amd-ucode.img ;;
        GenuineIntel) microcode_image=intel-ucode.img ;;
        *) microcode_image="" ;;
    esac

    bootctl --path=/mnt/boot install
    mkdir -p "$entries_dir"
    cat > /mnt/boot/loader/loader.conf <<'LOADER'
default arachnos-relentless.conf
timeout 3
console-mode max
LOADER

    {
        printf 'title   Arachnos Relentless\n'
        printf 'linux   /vmlinuz-linux-cachyos\n'
        if [[ -n "$microcode_image" ]]; then
            printf 'initrd  /%s\n' "$microcode_image"
        fi
        printf 'initrd  /initramfs-linux-cachyos.img\n'
        printf 'options root=UUID=%s rootflags=subvol=@ rw quiet splash\n' \
            "$root_uuid"
    } > "$entries_dir/arachnos-relentless.conf"
    {
        printf 'title   Arachnos Relentless (fallback)\n'
        printf 'linux   /vmlinuz-linux-cachyos\n'
        if [[ -n "$microcode_image" ]]; then
            printf 'initrd  /%s\n' "$microcode_image"
        fi
        printf 'initrd  /initramfs-linux-cachyos-fallback.img\n'
        printf 'options root=UUID=%s rootflags=subvol=@ rw\n' "$root_uuid"
    } > "$entries_dir/arachnos-relentless-fallback.conf"
}

verify_fstab() {
    local fstab=/mnt/etc/fstab
    local entries
    local source
    local mountpoint
    local filesystem
    local options
    local uuid
    local resolved
    local -a required_mounts=(
        '/:subvol=@'
        '/home:subvol=@home'
        '/var/log:subvol=@var_log'
        '/var/cache:subvol=@var_cache'
        '/.snapshots:subvol=@.snapshots'
        '/boot:'
    )
    local required
    local required_path
    local required_subvol
    local expected_option

    [[ -s "$fstab" ]] || {
        die "target fstab is empty"
        return 1
    }
    if awk '
        /^[[:space:]]*#/ || NF == 0 { next }
        tolower($0) ~ /(archiso|cowspace|livecd)/ { found = 1 }
        END { exit !found }
    ' "$fstab"; then
        die "target fstab contains an archiso/live entry"
        return 1
    fi

    entries="$(awk '!/^[[:space:]]*#/ && NF { print $1, $2, $3, $4 }' "$fstab")"
    [[ -n "$entries" ]] || {
        die "target fstab has no active entries"
        return 1
    }
    if [[ "$(printf '%s\n' "$entries" | wc -l)" -ne 6 ]]; then
        die "target fstab must contain exactly five Btrfs mounts and /boot"
        return 1
    fi

    for required in "${required_mounts[@]}"; do
        required_path="${required%%:*}"
        required_subvol="${required#*:}"
        if [[ -n "$required_subvol" ]]; then
            expected_option="${required_subvol#subvol=}"
            if ! awk -v wanted="$required_path" -v subvolume="$expected_option" '
                /^[[:space:]]*#/ || NF == 0 { next }
                $2 == wanted &&
                    $4 ~ ("(^|,)subvol=/?" subvolume "($|,)") &&
                    $4 ~ /(^|,)noatime(,|$)/ &&
                    $4 ~ /(^|,)compress=zstd:1(,|$)/ { found++ }
                END { exit found == 1 ? 0 : 1 }
            ' "$fstab"; then
                die "target fstab is missing valid Btrfs mount $required_path"
                return 1
            fi
        elif ! awk -v wanted="$required_path" '
            /^[[:space:]]*#/ || NF == 0 { next }
            $2 == wanted && $3 ~ /^(vfat|fat|fat32)$/ { found++ }
            END { exit found == 1 ? 0 : 1 }
        ' "$fstab"; then
            die "target fstab is missing the EFI mount at /boot"
            return 1
        fi
    done

    while read -r source mountpoint filesystem options; do
        [[ -n "$source" ]] || continue
        if [[ -z "$filesystem" || -z "$options" ]]; then
            die "target fstab entry is missing its filesystem or mount options: $mountpoint"
            return 1
        fi
        if [[ "$mountpoint" == /boot ]]; then
            if [[ "$filesystem" != vfat && "$filesystem" != fat &&
                "$filesystem" != fat32 ]]; then
                die "target /boot fstab entry is not a FAT filesystem"
                return 1
            fi
        elif [[ "$filesystem" != btrfs ]]; then
            die "target Btrfs fstab entry has an unexpected filesystem: $mountpoint"
            return 1
        fi
        if [[ "$source" != UUID=* ]]; then
            die "target fstab entry does not use a UUID: $mountpoint"
            return 1
        fi
        uuid="${source#UUID=}"
        if [[ ! "$uuid" =~ ^[[:xdigit:]-]+$ ]]; then
            die "target fstab contains an invalid or empty UUID: $mountpoint"
            return 1
        fi
        resolved="$(blkid -U "$uuid")" || {
            die "target fstab UUID does not resolve: $mountpoint"
            return 1
        }
        [[ -b "$resolved" ]] || {
            die "target fstab UUID resolved to a non-device: $mountpoint"
            return 1
        }
    done <<< "$entries"
}

generate_and_verify_fstab() {
    genfstab -U /mnt > /mnt/etc/fstab
    verify_fstab
}

configure_snapper() {
    local snapshots_mount=/mnt/.snapshots

    # Snapper creates a nested subvolume; replace it with the flat @.snapshots.
    umount_created "$snapshots_mount"
    run_or_die "removing the temporary snapshots mountpoint" \
        rmdir "$snapshots_mount"
    run_or_die "creating the Snapper root configuration" \
        arch-chroot /mnt snapper --no-dbus -c root create-config /
    run_or_die "deleting Snapper's nested snapshots subvolume" \
        btrfs subvolume delete "$snapshots_mount"
    if [[ -e "$snapshots_mount" ]]; then
        run_or_die "removing Snapper's nested snapshots directory" \
            rmdir "$snapshots_mount"
    fi
    run_or_die "recreating the flat snapshots mountpoint" \
        mkdir -p "$snapshots_mount"
    if ! arch-chroot /mnt mount -a; then
        if mountpoint -q "$snapshots_mount"; then
            CREATED_MOUNTS+=("$snapshots_mount")
        fi
        die "mount -a failed after configuring flat Snapper snapshots"
        return 1
    fi
    if ! mountpoint -q "$snapshots_mount"; then
        die "mount -a did not mount the flat @.snapshots subvolume"
        return 1
    fi
    CREATED_MOUNTS+=("$snapshots_mount")
    run_or_die "setting snapshots directory permissions" \
        chmod 750 "$snapshots_mount"
    run_or_die "verifying the Snapper root configuration" \
        arch-chroot /mnt snapper --no-dbus -c root list
}

remove_live_overrides() {
    local config
    local grep_status
    local pam_dropin
    local sddm_dir=/mnt/etc/sddm.conf.d
    local -a pam_dropins=(
        /mnt/etc/pam.d/faillock.conf
        /mnt/etc/pam.d/system-auth.d
        /mnt/etc/security/faillock.conf.d
    )

    for config in /mnt/etc/sddm.conf "$sddm_dir"/*.conf; do
        [[ -f "$config" ]] || continue
        if grep -Eiq '^[[:space:]]*\[Autologin\][[:space:]]*$' "$config"; then
            rm -f -- "$config"
        fi
    done
    if [[ -d "$sddm_dir" ]]; then
        find "$sddm_dir" -type f -iname '*autologin*' -delete
    fi

    rm -f -- /mnt/etc/systemd/system/getty@tty2.service.d/autologin.conf
    for config in \
        /mnt/etc/xdg \
        /mnt/etc/skel/.config; do
        [[ -d "$config" ]] || continue
        while IFS= read -r -d '' pam_dropin; do
            sed -i -E \
                '/^[[:space:]]*(Autolock[[:space:]]*=[[:space:]]*false|LockOnResume[[:space:]]*=[[:space:]]*false|Timeout[[:space:]]*=[[:space:]]*0)[[:space:]]*$/Id' \
                "$pam_dropin"
        done < <(find "$config" -type f \
            \( -name kscreenlockerrc -o -name powerdevilrc \) -print0)
    done

    # pacstrap creates fresh stock PAM files; never import live PAM state.
    for pam_dropin in "${pam_dropins[@]}"; do
        rm -rf -- "$pam_dropin"
    done
    arch-chroot /mnt pacman -Q pambase
    rm -f -- /mnt/etc/udev/rules.d/90-arachnos-hide-iso.rules
    rm -f -- /mnt/etc/systemd/system/arachnos-locale.service
    rm -f -- /mnt/usr/lib/systemd/system/arachnos-locale.service
    rm -f -- /mnt/etc/systemd/system/multi-user.target.wants/arachnos-locale.service

    if [[ -e /mnt/etc/systemd/system/getty@tty2.service.d/autologin.conf ||
        -e /mnt/etc/udev/rules.d/90-arachnos-hide-iso.rules ||
        -e /mnt/etc/systemd/system/arachnos-locale.service ||
        -e /mnt/usr/lib/systemd/system/arachnos-locale.service ||
        -L /mnt/etc/systemd/system/multi-user.target.wants/arachnos-locale.service ]]; then
        die "a live-only getty, ISO, or locale override remains in the target"
        return 1
    fi

    if [[ -d "$sddm_dir" ]]; then
        if find "$sddm_dir" -type f -iname '*autologin*' -print -quit |
            grep -q .; then
            die "an SDDM autologin configuration remains in the target"
            return 1
        fi
    fi
    for config in /mnt/etc/sddm.conf "$sddm_dir"/*.conf; do
        [[ -f "$config" ]] || continue
        if grep -Eiq '^[[:space:]]*\[Autologin\][[:space:]]*$' "$config"; then
            die "an SDDM Autologin section remains in the target"
            return 1
        fi
    done

    for config in \
        /mnt/etc/xdg/kscreenlockerrc \
        /mnt/etc/xdg/powerdevilrc \
        /mnt/etc/skel/.config/kscreenlockerrc \
        /mnt/etc/skel/.config/powerdevilrc; do
        [[ -f "$config" ]] || continue
        if grep -Eiq \
            '^[[:space:]]*(Autolock[[:space:]]*=[[:space:]]*false|LockOnResume[[:space:]]*=[[:space:]]*false|Timeout[[:space:]]*=[[:space:]]*0)[[:space:]]*$' \
            "$config"; then
            die "a live lock-screen override remains in $config"
            return 1
        else
            grep_status=$?
            if ((grep_status > 1)); then
                die "unable to verify lock-screen configuration $config"
                return 1
            fi
        fi
    done
}

install_sddm_watchdog() {
    install -d -m 755 /mnt/usr/local/bin
    cat > /mnt/usr/local/bin/arachnos-sddm-watchdog.sh <<'WATCHDOG'
#!/usr/bin/env bash
set -euo pipefail

state_dir=/run/arachnos
count_file=$state_dir/sddm-watchdog.count
window_file=$state_dir/sddm-watchdog.window-start
window_reset=false

reset_window() {
    rm -f -- "$count_file" "$window_file"
}

active_seat0_user_session() {
    local sessions
    local session_id
    local uid
    local seat
    local active
    local session_class

    sessions="$(loginctl list-sessions --no-legend)" || return 2
    while read -r session_id uid _ seat _; do
        [[ "$session_id" =~ ^[0-9]+$ && "$seat" == seat0 ]] || continue
        active="$(loginctl show-session "$session_id" --property=Active --value)" ||
            return 2
        session_class="$(loginctl show-session "$session_id" \
            --property=Class --value)" || return 2
        if [[ "$active" == yes && "$session_class" == user &&
            "$uid" =~ ^[0-9]+$ ]]; then
            return 0
        fi
    done <<< "$sessions"
    return 1
}

notify_operator() {
    local message='Arachnos stopped restarting SDDM after three attempts. Use Ctrl+Alt+F2 for a VT2 console login.'

    install -d -m 755 /etc/issue.d
    printf '%s\n' "$message" > /etc/issue.d/arachnos-sddm.issue
    if ! wall "$message"; then
        logger -t arachnos-sddm-watchdog "wall notification failed"
    fi
    if [[ -w /dev/tty1 ]]; then
        printf '\n%s\n' "$message" > /dev/tty1
    fi
    logger -t arachnos-sddm-watchdog "$message"
}

if ! systemctl is-active --quiet sddm.service; then
    exit 0
fi

if pgrep -f '^(/usr/bin/)?sddm-greeter(-qt6?)?( |$)' >/dev/null 2>&1; then
    reset_window
    exit 0
fi

install -d -m 755 "$state_dir"
now="$(date +%s)"
if [[ -e "$window_file" ]]; then
    window_start="$(<"$window_file")"
    if [[ ! "$window_start" =~ ^[0-9]+$ ]]; then
        logger -t arachnos-sddm-watchdog "invalid restart window timestamp"
        exit 1
    fi
else
    window_start="$now"
    window_reset=true
fi

if ((now < window_start || now - window_start > 120)); then
    window_start="$now"
    window_reset=true
fi
if [[ "$window_reset" == true ]]; then
    count=0
    printf '%s\n' "$count" > "$count_file"
elif [[ -e "$count_file" ]]; then
    count="$(<"$count_file")"
    if [[ ! "$count" =~ ^[0-9]+$ ]]; then
        logger -t arachnos-sddm-watchdog "invalid restart counter"
        exit 1
    fi
else
    count=0
fi
printf '%s\n' "$window_start" > "$window_file"

session_status=0
active_seat0_user_session || session_status=$?
if ((session_status == 0)); then
    exit 0
elif ((session_status != 1)); then
    logger -t arachnos-sddm-watchdog "unable to inspect active seat0 sessions"
    exit 1
fi

if ((count >= 3)); then
    systemctl stop sddm.service
    notify_operator
    exit 0
fi

((count += 1))
printf '%s\n' "$count" > "$count_file"
logger -t arachnos-sddm-watchdog "restarting SDDM (attempt $count of 3)"
systemctl restart sddm.service
WATCHDOG
    chmod 755 /mnt/usr/local/bin/arachnos-sddm-watchdog.sh

    mkdir -p /mnt/etc/systemd/system
    cat > /mnt/etc/systemd/system/arachnos-sddm-watchdog.service <<'SERVICE'
[Unit]
Description=Arachnos SDDM recovery check
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/arachnos-sddm-watchdog.sh
SERVICE
    cat > /mnt/etc/systemd/system/arachnos-sddm-watchdog.timer <<'TIMER'
[Unit]
Description=Check SDDM health for Arachnos

[Timer]
OnBootSec=25s
OnUnitActiveSec=10s
Unit=arachnos-sddm-watchdog.service

[Install]
WantedBy=timers.target
TIMER
    mkdir -p /mnt/etc/systemd/system/sddm.service.d
    cat > /mnt/etc/systemd/system/sddm.service.d/arachnos-watchdog.conf <<'DROPIN'
[Unit]
StartLimitBurst=3
StartLimitIntervalSec=60

[Service]
Restart=on-failure
RestartSec=2
DROPIN
}

create_operator() {
    local username
    local snapper_config=/mnt/etc/snapper/configs/root

    while true; do
        printf 'Operator username: ' >&2
        if ! IFS= read -r username; then
            die "operator username was not received"
            return 1
        fi
        if [[ "$username" =~ ^[a-z_][a-z0-9_-]{0,31}$ && "$username" != root ]]; then
            break
        fi
        printf 'Use a non-root username matching [a-z_][a-z0-9_-]{0,31}.\n' >&2
    done

    if awk -F: '$3 == 1000 { found = 1 } END { exit !found }' \
        /mnt/etc/passwd; then
        die "target UID 1000 is already assigned"
        return 1
    fi
    if arch-chroot /mnt getent passwd "$username" >/dev/null; then
        die "operator username already exists in the target"
        return 1
    fi
    run_or_die "creating operator account $username" \
        arch-chroot /mnt useradd -m -u 1000 -G wheel,video,render,audio,input \
        -s /bin/bash "$username"

    if [[ ! -f "$snapper_config" ]]; then
        die "Snapper root configuration is missing"
        return 1
    fi
    run_or_die "configuring Snapper access for operator $username" \
        sed -i -e "s/^ALLOW_USERS=.*/ALLOW_USERS=\"$username\"/" \
        -e 's/^SYNC_ACL=.*/SYNC_ACL="yes"/' "$snapper_config"

    printf '%s\n' \
        'Set the operator password now. passwd prompts for confirmation; repeated failures may trigger faillock, so wait and retry at the console if locked.' \
        >&2
    arch-chroot /mnt passwd "$username"

    mkdir -p /mnt/etc/sudoers.d /mnt/var/lib/arachnos
    printf '%%wheel ALL=(ALL:ALL) ALL\n' \
        > /mnt/etc/sudoers.d/10-arachnos-wheel
    chmod 0440 /mnt/etc/sudoers.d/10-arachnos-wheel
    arch-chroot /mnt visudo -c
    printf '%s\n' "$username" > /mnt/var/lib/arachnos/operator

    if [[ ! -f /usr/local/bin/arachnos-firstboot-setup.sh ]]; then
        die "required /usr/local/bin/arachnos-firstboot-setup.sh is missing; the installer ISO must ship it"
        return 1
    fi
    install -Dm755 /usr/local/bin/arachnos-firstboot-setup.sh \
        /mnt/usr/local/bin/arachnos-firstboot-setup.sh
}

disable_sshd_and_enable_services() {
    local sshd_state

    run_or_die "disabling SSH until firstboot installs a key" \
        systemctl --root=/mnt disable sshd.service
    run_or_die "enabling Snapper timers, the SDDM watchdog, SDDM, NetworkManager, cpupower, and fstrim" \
        systemctl --root=/mnt enable arachnos-sddm-watchdog.timer \
        snapper-timeline.timer snapper-cleanup.timer \
        sddm.service NetworkManager.service \
        cpupower.service fstrim.timer

    if sshd_state="$(systemctl --root=/mnt is-enabled sshd.service 2>&1)"; then
        die "sshd unexpectedly remains enabled in the target"
        return 1
    fi
    if [[ "$sshd_state" != disabled && "$sshd_state" != static ]]; then
        die "unable to verify sshd is disabled in the target: $sshd_state"
        return 1
    fi
}

assert_nvidia_absent() {
    local output

    if output="$(arch-chroot /mnt pacman -Q nvidia-utils 2>&1)"; then
        die "nvidia-utils must not be installed in the target"
        return 1
    fi
    if [[ "$output" != *nvidia-utils* || "$output" != *"not found"* ]]; then
        die "pacman -Q failed for an unexpected reason while checking nvidia-utils: $output"
        return 1
    fi
}

assert_target_state() {
    local boot_entry
    local operator

    remove_live_overrides
    for boot_entry in \
        /mnt/boot/loader/entries/arachnos-relentless.conf \
        /mnt/boot/loader/entries/arachnos-relentless-fallback.conf; do
        [[ -s "$boot_entry" ]] || {
            die "required systemd-boot entry is missing: $boot_entry"
            return 1
        }
    done
    verify_fstab
    [[ -s /mnt/var/lib/arachnos/operator ]] || {
        die "operator record is missing from the target"
        return 1
    }
    operator="$(</mnt/var/lib/arachnos/operator)"
    if [[ ! "$operator" =~ ^[a-z_][a-z0-9_-]{0,31}$ ||
        "$operator" == root ]]; then
        die "operator record contains an invalid username"
        return 1
    fi
    if [[ "$(arch-chroot /mnt id -u "$operator")" != 1000 ]]; then
        die "target operator does not exist with UID 1000"
        return 1
    fi
    assert_nvidia_absent
    if [[ -e /mnt/etc/udev/rules.d/90-arachnos-hide-iso.rules ||
        -e /mnt/etc/systemd/system/arachnos-locale.service ||
        -e /mnt/usr/lib/systemd/system/arachnos-locale.service ||
        -e /mnt/etc/systemd/system/getty@tty2.service.d/autologin.conf ]]; then
        die "a forbidden live override remains in the target"
        return 1
    fi
    if systemctl --root=/mnt is-enabled --quiet sshd.service; then
        die "sshd is enabled in the target"
        return 1
    fi
}

perform_install() {
    local partition_rows
    local esp_device
    local root_device
    local -a packages=(
        base
        tzdata
        linux-cachyos
        linux-cachyos-headers
        linux-firmware
        amd-ucode
        intel-ucode
        btrfs-progs
        dosfstools
        gptfdisk
        sudo
        mkinitcpio
        cachyos-keyring
        cachyos-mirrorlist
        cachyos-v3-mirrorlist
        networkmanager
        openssh
        tailscale
        nftables
        iproute2
        iputils
        curl
        wget
        inetutils
        zram-generator
        cpupower
        plasma-desktop
        konsole
        dolphin
        sddm
        mesa
        layer-shell-qt
        qt6-wayland
        xorg-xwayland
        plymouth
        pipewire
        pipewire-pulse
        wireplumber
        pciutils
        usbutils
        nano
        vim
        tmux
        snapper
        pacman-contrib
        fakeroot
        steam
    )

    if [[ ! -f /usr/local/bin/arachnos-firstboot-setup.sh ]]; then
        die "required firstboot script is missing; the installer ISO must ship it"
        return 1
    fi

    if ! command -v systemctl >/dev/null 2>&1; then
        die "systemctl is unavailable; cannot wait for pacman-init.service"
        return 1
    fi
    run_or_die "starting pacman-init.service; inspect journalctl -u pacman-init.service" \
        systemctl start pacman-init.service
    if ! systemctl is-active --quiet pacman-init.service; then
        die "pacman-init.service is not active; inspect journalctl -u pacman-init.service"
        return 1
    fi

    sgdisk --zap-all "$CANONICAL_TARGET"
    sgdisk --clear \
        --new=1:0:+1G --typecode=1:ef00 --change-name=1:ARACHNOS_ESP \
        --new=2:0:0 --typecode=2:8300 --change-name=2:ARACHNOS \
        "$CANONICAL_TARGET"
    partprobe "$CANONICAL_TARGET"
    partition_rows="$(wait_for_partitions)"
    esp_device="$(printf '%s\n' "$partition_rows" | sed -n '1p')"
    root_device="$(printf '%s\n' "$partition_rows" | sed -n '2p')"
    [[ -b "$esp_device" && -b "$root_device" ]] || {
        die "failed to resolve ESP and root partition devices"
        return 1
    }

    format_and_mount_filesystems "$esp_device" "$root_device"
    mkdir -p /mnt/etc
    cp -- /etc/pacman.conf /mnt/etc/pacman.conf
    verify_target_repo_order /mnt/etc/pacman.conf

    # Steam is installed on disk only; its account login is always manual.
    pacstrap -C /etc/pacman.conf /mnt "${packages[@]}"
    assert_nvidia_absent
    if [[ -f /usr/local/bin/arachnos-gpu-plan.sh ]]; then
        install -D -m 0755 /usr/local/bin/arachnos-gpu-plan.sh \
            /mnt/usr/local/bin/arachnos-gpu-plan.sh
    fi
    if [[ -f /usr/local/bin/arachnos-info.sh ]]; then
        install -D -m 0755 /usr/local/bin/arachnos-info.sh \
            /mnt/usr/local/bin/arachnos-info.sh
    fi

    configure_target_base
    generate_and_verify_fstab
    write_mkinitcpio_config
    configure_snapper
    install_systemd_boot "$root_device"
    remove_live_overrides
    install_sddm_watchdog
    create_operator
    disable_sshd_and_enable_services
    assert_target_state

    cat <<'SUMMARY'
Arachnos VM installation completed.
Next steps:
  1. Reboot the VM and log in at the console.
  2. Run: sudo arachnos-firstboot-setup.sh
     Select SKIP or install an SSH key; no SSH key was embedded or enabled.
  3. For loopback SSH after firstboot setup, use: ssh -p 2222 localhost
SUMMARY
}

main() {
    trap cleanup_created_mounts EXIT ERR
    parse_args "$@"
    configure_fixture_mode
    run_all_guards

    if [[ "$DRY_RUN" == true ]]; then
        print_plan
        return 0
    fi
    if [[ "$BARE_METAL" == true ]]; then
        # Hard lock: guards above may pass on the real disk, but this build
        # can never proceed to confirm_install/perform_install bare-metal.
        refuse_bare_metal_install
        return 1
    fi
    if ((EUID != 0)); then
        die "real installation requires root"
        return 1
    fi
    confirm_install

    perform_install
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
