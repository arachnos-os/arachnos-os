#!/usr/bin/env bash
set -uo pipefail

usage() {
    cat <<'USAGE'
Usage: acceptance-vm.sh --expect-sshd enabled|disabled [--kill-greeter]

Run inside the installed VM. --kill-greeter is a VM-only, root-only fault test.
USAGE
}

EXPECT_SSHD=""
KILL_GREETER=false
while (($# > 0)); do
    case "$1" in
        --expect-sshd)
            (($# >= 2)) || { usage >&2; exit 2; }
            EXPECT_SSHD="$2"
            shift 2
            ;;
        --kill-greeter)
            KILL_GREETER=true
            shift
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        *)
            usage >&2
            exit 2
            ;;
    esac
done

if [[ "$KILL_GREETER" == false &&
    "$EXPECT_SSHD" != enabled && "$EXPECT_SSHD" != disabled ]]; then
    usage >&2
    exit 2
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
INSTALLER_SCRIPT="${ARACHNOS_INSTALLER_SCRIPT:-$SCRIPT_DIR/../install-arachnos.sh}"
PASS_COUNT=0
FAIL_COUNT=0

check() {
    local description="$1"
    shift
    if "$@"; then
        printf 'PASS: %s\n' "$description"
        ((PASS_COUNT += 1))
    else
        printf 'FAIL: %s\n' "$description"
        ((FAIL_COUNT += 1))
    fi
}

check_operator_access() {
    local operator
    [[ -s /var/lib/arachnos/operator ]] || return 1
    operator="$(</var/lib/arachnos/operator)"
    [[ "$(id -un)" == "$operator" ]] || return 1
    sudo -n true || sudo -v
}

check_network() {
    local resolved
    systemctl is-active --quiet NetworkManager.service || return 1
    if [[ -L /etc/resolv.conf ]]; then
        resolved="$(readlink -f -- /etc/resolv.conf)" || return 1
        [[ "$resolved" != /run/systemd/resolve/* ]] || return 1
    fi
    getent hosts example.com >/dev/null
}

check_pacman_updates() {
    local status
    checkupdates
    status=$?
    case "$status" in
        0|2) return 0 ;;
        *) return "$status" ;;
    esac
}

check_no_nvidia_utils() {
    if pacman -Q nvidia-utils >/dev/null 2>&1; then
        return 1
    fi
    return 0
}

check_plymouth() {
    local primary=/boot/loader/entries/arachnos-relentless.conf
    local fallback=/boot/loader/entries/arachnos-relentless-fallback.conf
    local image
    grep -Eq '^HOOKS=.*\bplymouth\b' /etc/mkinitcpio.conf || return 1
    grep -Eq '^[[:space:]]*Theme=arachnos[[:space:]]*$' \
        /etc/plymouth/plymouthd.conf || return 1
    [[ -s /usr/share/plymouth/themes/arachnos/arachnos.plymouth &&
        -s /usr/share/plymouth/themes/arachnos/arachnos.script &&
        -s /usr/share/plymouth/themes/arachnos/emblem.png ]] || return 1
    command -v lsinitcpio >/dev/null 2>&1 || return 1
    for image in \
        /boot/initramfs-linux-cachyos.img \
        /boot/initramfs-linux-cachyos-fallback.img; do
        lsinitcpio -l "$image" |
            grep -Fq 'usr/share/plymouth/themes/arachnos/arachnos.script' ||
            return 1
    done
    [[ -s "$primary" && -s "$fallback" ]] || return 1
    grep -Eq '^[[:space:]]*options[[:space:]].*([[:space:]]|^)splash([[:space:]]|$)' \
        "$primary" || return 1
    ! grep -Eq '^[[:space:]]*options[[:space:]].*([[:space:]]|^)splash([[:space:]]|$)' \
        "$fallback"
}

check_hostname() {
    command -v hostname >/dev/null 2>&1 || return 1
    [[ "$(hostname)" == arachnos ]]
}

check_gpu_plan() {
    local output
    local status
    output="$(/usr/local/bin/arachnos-gpu-plan.sh 2>&1)"
    status=$?
    [[ "$status" -eq 0 && "$output" == *mesa* &&
        ( "$output" == *virtio* || "$output" == *VM* ) ]] || return 1
    /usr/local/bin/arachnos-gpu-plan.sh --apply >/dev/null 2>&1
    status=$?
    [[ "$status" -ne 0 ]]
}

check_repo_order() {
    local actual
    actual="$(awk '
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
    ' /etc/pacman.conf)" || return 1
    [[ "$actual" == $'cachyos-v3\ncachyos-core-v3\ncachyos-extra-v3\ncachyos\ncore\nextra\nmultilib' ]]
}

check_x86_64_v3() {
    local flags_line
    local flags
    local flag
    local required_flags=(
        avx avx2 bmi1 bmi2 f16c fma movbe xsave popcnt
        sse4_1 sse4_2 ssse3 lahf_lm
    )
    flags_line="$(grep -m 1 -E '^[[:space:]]*flags[[:space:]]*:' /proc/cpuinfo)" ||
        return 1
    flags=" ${flags_line#*:} "
    for flag in "${required_flags[@]}"; do
        [[ "$flags" == *" $flag "* ]] || return 1
    done
    if [[ "$flags" != *" lzcnt "* && "$flags" != *" abm "* ]]; then
        printf 'missing required x86-64-v3 flag group: lzcnt/abm\n' >&2
        return 1
    fi
    if [[ "$flags" != *" cmpxchg16b "* && "$flags" != *" cx16 "* ]]; then
        printf 'missing required x86-64-v3 flag group: cmpxchg16b/cx16\n' >&2
        return 1
    fi
}

check_fstab() {
    local fstab=/etc/fstab
    local -a required=(
        '/:subvol=@'
        '/home:subvol=@home'
        '/var/log:subvol=@var_log'
        '/var/cache:subvol=@var_cache'
        '/.snapshots:subvol=@.snapshots'
    )
    local item
    local mountpoint
    local subvol

    [[ -s "$fstab" ]] || return 1
    ! grep -Eiq '^[[:space:]]*[^#].*(archiso|cowspace|livecd)' "$fstab" || return 1
    awk '
        /^[[:space:]]*#/ || NF == 0 { next }
        $1 !~ /^UUID=[[:xdigit:]-]+$/ { bad = 1 }
        END { exit bad }
    ' "$fstab" || return 1
    for item in "${required[@]}"; do
        mountpoint="${item%%:*}"
        subvol="${item#*:}"
        awk -v mountpoint="$mountpoint" -v subvol="$subvol" '
            /^[[:space:]]*#/ || NF == 0 { next }
            $2 == mountpoint && $3 == "btrfs" &&
                $4 ~ ("(^|,)subvol=/?" substr(subvol, 8) "($|,)") { found++ }
            END { exit found == 1 ? 0 : 1 }
        ' "$fstab" || return 1
    done
    awk '
        /^[[:space:]]*#/ || NF == 0 { next }
        $2 == "/boot" && $3 ~ /^(vfat|fat|fat32)$/ { found++ }
        END { exit found == 1 ? 0 : 1 }
    ' "$fstab"
}

check_boot_entries() {
    local entry
    local found=0
    for entry in /boot/loader/entries/arachnos-relentless*.conf; do
        [[ -s "$entry" ]] || continue
        grep -Eq '^[[:space:]]*options[[:space:]].*root=UUID=[[:xdigit:]-]+.*rootflags=subvol=@([[:space:]]|$)' \
            "$entry" || return 1
        ((found += 1))
    done
    ((found >= 2))
}

check_live_overrides_absent() {
    local config
    local paths=(
        /etc/systemd/system/getty@tty2.service.d/autologin.conf
        /etc/udev/rules.d/90-arachnos-hide-iso.rules
        /etc/systemd/system/arachnos-locale.service
        /usr/lib/systemd/system/arachnos-locale.service
        /etc/systemd/system/multi-user.target.wants/arachnos-locale.service
        /etc/pam.d/faillock.conf
        /etc/pam.d/system-auth.d
        /etc/security/faillock.conf.d
    )
    local path
    for path in "${paths[@]}"; do
        [[ ! -e "$path" && ! -L "$path" ]] || return 1
    done
    if [[ -d /etc/sddm.conf.d ]]; then
        find /etc/sddm.conf.d -type f -iname '*autologin*' -print -quit |
            grep -q . && return 1
    fi
    for config in /etc/sddm.conf /etc/sddm.conf.d/*.conf; do
        [[ -f "$config" ]] || continue
        grep -Eiq '^[[:space:]]*\[Autologin\][[:space:]]*$' "$config" &&
            return 1
    done
    for config in /etc/xdg/kscreenlockerrc /etc/xdg/powerdevilrc \
        /etc/skel/.config/kscreenlockerrc /etc/skel/.config/powerdevilrc; do
        [[ -f "$config" ]] || continue
        if grep -Eiq \
            '^[[:space:]]*(Autolock[[:space:]]*=[[:space:]]*false|LockOnResume[[:space:]]*=[[:space:]]*false|Timeout[[:space:]]*=[[:space:]]*0)[[:space:]]*$' \
            "$config"; then
            return 1
        fi
    done
}

check_sshd_state() {
    local state
    systemctl cat sshd.service >/dev/null 2>&1 || return 1
    state="$(systemctl is-enabled sshd.service 2>/dev/null)" || true
    if [[ "$EXPECT_SSHD" == enabled ]]; then
        [[ "$state" == enabled ]] && systemctl is-active --quiet sshd.service
    else
        [[ "$state" == disabled ]] && ! systemctl is-active --quiet sshd.service
    fi
}

check_zram_formula() {
    grep -Eq '^[[:space:]]*zram-size[[:space:]]*=[[:space:]]*min\(ram[[:space:]]*/[[:space:]]*2,[[:space:]]*16384\)[[:space:]]*$' \
        /etc/systemd/zram-generator.conf
}

check_snapper() {
    snapper -c root list >/dev/null
}

check_firstboot_idempotent() {
    local output
    local status
    [[ -f /var/lib/arachnos/firstboot.done ]] || return 1
    output="$("/usr/local/bin/arachnos-firstboot-setup.sh" 2>&1)"
    status=$?
    [[ "$status" -eq 0 && "$output" == *"already run"* ]]
}

check_installer_cleanup_note() {
    [[ -f "$INSTALLER_SCRIPT" ]] || return 1
    grep -q 'CREATED_MOUNTS=()' "$INSTALLER_SCRIPT" &&
        grep -q 'cleanup_created_mounts' "$INSTALLER_SCRIPT" &&
        grep -q 'trap cleanup_created_mounts EXIT ERR' "$INSTALLER_SCRIPT"
}

check_timezone_locale_keymap() {
    [[ "$(timedatectl show --property=Timezone --value)" == America/Toronto ]] &&
        [[ "$(localectl status --no-pager)" == *"System Locale: LANG=en_CA.UTF-8"* ]] &&
        [[ "$(localectl status --no-pager)" == *"VC Keymap: us"* ]]
}

check_greeter_recovery() {
    local pid
    local current_pid=""
    local elapsed=0
    local count_file=/run/arachnos/sddm-watchdog.count
    local count=0

    printf 'WARNING: VM-ONLY fault test: terminating the SDDM greeter.\n' >&2
    [[ "$EUID" -eq 0 ]] || return 1
    systemd-detect-virt --vm >/dev/null 2>&1 || return 1
    pid="$(pgrep -f -o '^(/usr/bin/)?sddm-greeter(-qt6?)?( |$)')" || return 1
    kill "$pid" || return 1
    while ((elapsed < 60)); do
        current_pid="$(pgrep -f -o '^(/usr/bin/)?sddm-greeter(-qt6?)?( |$)' 2>/dev/null || true)"
        if [[ -n "$current_pid" && "$current_pid" != "$pid" ]]; then
            break
        fi
        sleep 1
        ((elapsed += 1))
    done
    [[ -n "$current_pid" && "$current_pid" != "$pid" ]] || return 1
    if [[ -e "$count_file" ]]; then
        count="$(<"$count_file")"
    fi
    [[ "$count" =~ ^[0-9]+$ ]] && ((count <= 3))
}

check_os_release() {
    grep -Eq '^ID=arachnos$' /etc/os-release &&
        grep -Eq '^VERSION_ID="?2\.4"?$' /etc/os-release
}

check_arachnos_info() {
    local output
    [[ -x /usr/local/bin/arachnos-info.sh ]] || return 1
    output="$(/usr/local/bin/arachnos-info.sh 2>&1)" || return 1
    [[ "$output" == *Arachnos* ]]
}

check_power_trim_services() {
    [[ "$(systemctl is-enabled cpupower.service 2>/dev/null)" == enabled ]] &&
        [[ "$(systemctl is-enabled fstrim.timer 2>/dev/null)" == enabled ]]
}

check_sddm_theme() {
    grep -Eq '^[[:space:]]*Current=breeze[[:space:]]*$' \
        /etc/sddm.conf.d/10-arachnos-wayland.conf &&
        grep -Eq "^governor='schedutil'" /etc/default/cpupower
}

check_zram_active() {
    awk '$1 ~ /zram/ { found=1 } END { exit found ? 0 : 1 }' /proc/swaps
}

if [[ "$KILL_GREETER" == true ]]; then
    check "SDDM greeter returns within 60 seconds; restart count bounded" \
        check_greeter_recovery
else
    check "operator login and sudo access" check_operator_access
    check "NetworkManager, direct resolv.conf and DNS" check_network
    check "pacman update check (checkupdates)" check_pacman_updates
    check "Plymouth theme, initramfs contents and splash entries" check_plymouth
    check "hostname command and arachnos hostname" check_hostname
    check "VM GPU dry-run plan and apply refusal" check_gpu_plan
    check "nvidia-utils is absent" check_no_nvidia_utils
    check "pacman repository order" check_repo_order
    check "x86-64-v3 CPU flags" check_x86_64_v3
    check "UUID fstab, Btrfs subvolumes and no live entries" check_fstab
    check "systemd-boot entries use root UUID and @ subvolume" check_boot_entries
    check "four classes of live overrides are absent" check_live_overrides_absent
    check "sshd state matches --expect-sshd" check_sshd_state
    check "America/Toronto, en_CA.UTF-8 and us keymap" check_timezone_locale_keymap
    check "zram sizing formula" check_zram_formula
    check "Snapper root configuration" check_snapper
    check "firstboot second run is idempotent" check_firstboot_idempotent
    check "installer CREATED_MOUNTS cleanup trap is present" check_installer_cleanup_note
    check "os-release identifies Arachnos 2.4" check_os_release
    check "arachnos-info runs read-only" check_arachnos_info
    check "cpupower and fstrim are enabled" check_power_trim_services
    check "zram swap is active" check_zram_active
    check "SDDM breeze theme and schedutil governor config" check_sddm_theme
fi

printf '\nResults: %s passed, %s failed\n' "$PASS_COUNT" "$FAIL_COUNT"
((FAIL_COUNT == 0))
