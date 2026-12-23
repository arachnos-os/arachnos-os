#!/usr/bin/env bash
# Arachnos OS (Relentless) — Hardened First-Boot Setup (Rev 3, Blocker 5)
# Console-first interactive execution on tty2. Zero eval, one-shot guarded, validated keys.
set -euo pipefail

GUARD_FILE="/var/lib/arachnos/firstboot.done"
if [[ -f "$GUARD_FILE" ]]; then
  echo "Arachnos first-boot setup has already run ($GUARD_FILE exists). Exiting cleanly."
  exit 0
fi

if [[ "${EUID}" -ne 0 ]]; then
  echo "ERROR: Run as root on the VM console (tty2)." >&2
  exit 1
fi

read -r -p "Enter non-root username to create/configure (e.g. operator): " TARGET_USER
if [[ ! "$TARGET_USER" =~ ^[a-z_][a-z0-9_-]{0,31}$ || "$TARGET_USER" == "root" ]]; then
  echo "ERROR: Invalid username. Use lowercase letters, digits, '_' or '-' (max 32 chars, not 'root')." >&2
  exit 1
fi

TARGET_UID=1000
if ! id "$TARGET_USER" >/dev/null 2>&1; then
  if getent passwd "$TARGET_UID" >/dev/null 2>&1; then
    EXISTING_USER="$(getent passwd "$TARGET_UID" | cut -d: -f1)"
    echo "ERROR: UID $TARGET_UID is already allocated to '$EXISTING_USER'. Aborting." >&2
    exit 1
  fi
  useradd -m -u "$TARGET_UID" -G wheel,video,render,audio,input -s /bin/bash "$TARGET_USER"
fi

echo "Set password interactively for $TARGET_USER (for console/SDDM/sudo):"
passwd "$TARGET_USER"

HOME_DIR="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
if [[ -z "$HOME_DIR" || ! -d "$HOME_DIR" ]]; then
  echo "ERROR: Invalid home directory for $TARGET_USER: $HOME_DIR" >&2
  exit 1
fi

echo "Validating sudoers drop-in..."
visudo -c -f /etc/sudoers.d/10-arachnos-wheel

echo "Paste operator SSH public key (single line), followed by ENTER:"
read -r PUBKEY_INPUT
if [[ -z "$PUBKEY_INPUT" ]]; then
  echo "ERROR: No public key provided. Aborting setup without marking complete." >&2
  exit 1
fi

TMP_KEY="$(mktemp)"
echo "$PUBKEY_INPUT" > "$TMP_KEY"
if ! ssh-keygen -l -f "$TMP_KEY" >/dev/null 2>&1; then
  echo "ERROR: Key validation failed via ssh-keygen; invalid public key format." >&2
  rm -f "$TMP_KEY"
  exit 1
fi

install -d -m 700 -o "$TARGET_USER" -g "$TARGET_USER" "$HOME_DIR/.ssh"
AUTH_KEYS="$HOME_DIR/.ssh/authorized_keys"
cat "$TMP_KEY" >> "$AUTH_KEYS"
rm -f "$TMP_KEY"
chmod 600 "$AUTH_KEYS"
chown "$TARGET_USER:$TARGET_USER" "$AUTH_KEYS"

if [[ ! -s "$AUTH_KEYS" ]]; then
  echo "ERROR: authorized_keys file is empty after write." >&2
  exit 1
fi

install -d -m 755 /var/lib/arachnos
touch "$GUARD_FILE"

echo "=== FIRSTBOOT SETUP COMPLETE ==="
echo "1. Verify key-only SSH login from host: ssh -p 2222 $TARGET_USER@127.0.0.1"
echo "2. NOTE: Autologin on tty2 is LIVE-VM-ONLY. Delete /etc/systemd/system/getty@tty2.service.d/autologin.conf before any install target."
