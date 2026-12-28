#!/usr/bin/env bash
set -euo pipefail

state_dir=/run/arachnos
count_file=$state_dir/sddm-watchdog.count
window_file=$state_dir/sddm-watchdog.window-start
window_reset=false

reset_window() {
    if [[ -d "$state_dir" ]]; then
        rm -f -- "$count_file" "$window_file"
    fi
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
    if [[ -w /dev/tty1 ]] &&
        ! printf '\n%s\n' "$message" > /dev/tty1; then
        logger -t arachnos-sddm-watchdog "tty1 notification failed"
    fi
    logger -t arachnos-sddm-watchdog "$message"
}

if ! systemctl is-active --quiet sddm.service; then
    exit 0
fi

if pgrep -f -o '^(/usr/bin/)?sddm-greeter(-qt6?)?( |$)' >/dev/null 2>&1; then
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
    reset_window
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
