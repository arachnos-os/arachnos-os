#!/usr/bin/env bash
set -euo pipefail
command -v mkarchiso
test -s /etc/pacman.d/cachyos-mirrorlist
test -s /etc/pacman.d/cachyos-v3-mirrorlist
pacman-key --list-keys | grep -qi cachyos
echo PASS
