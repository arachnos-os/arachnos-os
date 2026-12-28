#!/usr/bin/env bash
set -euo pipefail
ARACHNOS_BUILD_ROOT="${ARACHNOS_BUILD_ROOT:-/run/media/michaelh/storage/arachnos-build}"
mkdir -p "$ARACHNOS_BUILD_ROOT/work" "$ARACHNOS_BUILD_ROOT/out"
[ "$(findmnt -n -o TARGET --target "$ARACHNOS_BUILD_ROOT")" != "/" ] || { echo FAIL storage; exit 1; }
bash "$(dirname "$0")/restore-symlinks.sh"
install_source="$(dirname "$0")/install-arachnos.sh"
[ -f "$install_source" ] || { echo "FAIL missing install source: $install_source"; exit 1; }
# Generated copy; scripts/install-arachnos.sh is the source of truth and this file is gitignored.
install_destination="$(dirname "$0")/../archiso/airootfs/usr/local/bin/install-arachnos.sh"
cp "$install_source" "$install_destination"
chmod 0755 "$install_destination"
pacman_source="$(dirname "$0")/../archiso/pacman.conf"
[ -f "$pacman_source" ] || { echo "FAIL missing pacman config: $pacman_source"; exit 1; }
pacman_destination="$(dirname "$0")/../archiso/airootfs/etc/pacman.conf"
cp "$pacman_source" "$pacman_destination"
chmod 0644 "$pacman_destination"
sudo mkarchiso -v -w "$ARACHNOS_BUILD_ROOT/work" -o "$ARACHNOS_BUILD_ROOT/out" "$(dirname "$0")/../archiso"
