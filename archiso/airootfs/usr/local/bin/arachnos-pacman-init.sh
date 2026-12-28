#!/usr/bin/env bash
set -uo pipefail

for attempt in 1 2 3; do
  printf 'pacman keyring initialization attempt %s/3\n' "$attempt" >&2

  if pacman-key --init && pacman-key --populate archlinux cachyos; then
    if key_listing="$(pacman-key --list-keys 2>&1)"; then
      if grep -Eiq 'CachyOS|882DCFE48E2051D48E2562ABF3B607488DB35A47' <<<"$key_listing"; then
        exit 0
      fi
      printf 'pacman keyring verification failed: CachyOS signing key not found\n' >&2
    else
      printf '%s\n' "$key_listing" >&2
      printf 'pacman keyring verification failed: unable to list keys\n' >&2
    fi
  fi

  printf 'pacman keyring initialization attempt %s/3 failed\n' "$attempt" >&2
  if (( attempt < 3 )); then
    gpgconf --kill all || true
    sleep 2
  fi
done

printf 'pacman keyring initialization failed after 3 attempts\n' >&2
exit 1
