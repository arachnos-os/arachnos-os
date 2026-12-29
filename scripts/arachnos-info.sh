#!/usr/bin/env bash
# Arachnos OS read-only system summary. No network, no writes, no sudo.
set -uo pipefail

pretty="unknown"
os_id="unknown"
if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    pretty="${PRETTY_NAME:-unknown}"
    os_id="${ID:-unknown}"
fi

unit_state() {
    local unit="$1" enabled active
    enabled="$(systemctl is-enabled "$unit" 2>/dev/null || true)"
    [[ -n "$enabled" ]] || enabled="unknown"
    active="$(systemctl is-active "$unit" 2>/dev/null || true)"
    [[ -n "$active" ]] || active="unknown"
    printf '%s/%s' "$enabled" "$active"
}

governor="absent"
if [[ -r /etc/default/cpupower ]]; then
    governor="$(sed -n "s/^governor='\([^']*\)'/\1/p" /etc/default/cpupower | head -n 1)"
    [[ -n "$governor" ]] || governor="unknown"
fi

zram="absent"
if [[ -r /proc/swaps ]]; then
    zram="$(awk '$1 ~ /zram/ {print $1 " " $3 " KiB"; exit}' /proc/swaps)"
    [[ -n "$zram" ]] || zram="absent"
fi

printf 'Arachnos OS info\n'
printf '  System:   %s (ID=%s)\n' "$pretty" "$os_id"
printf '  Kernel:   %s\n' "$(uname -r)"
printf '  Hostname: %s\n' "$(hostname 2>/dev/null || printf 'unknown')"
printf '  sshd:     %s (enabled/active)\n' "$(unit_state sshd.service)"
printf '  tailscaled: %s (enabled/active)\n' "$(unit_state tailscaled.service)"
printf '  cpupower governor: %s\n' "$governor"
printf '  zram swap: %s\n' "$zram"
printf '  GPU plan (dry-run): /usr/local/bin/arachnos-gpu-plan.sh\n'
