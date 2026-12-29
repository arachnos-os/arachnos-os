#!/usr/bin/env bash
set -euo pipefail
ARACHNOS_BUILD_ROOT="${ARACHNOS_BUILD_ROOT:-/run/media/michaelh/storage/arachnos-build}"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$ARACHNOS_BUILD_ROOT/work" "$ARACHNOS_BUILD_ROOT/out"
[ "$(findmnt -n -o TARGET --target "$ARACHNOS_BUILD_ROOT")" != "/" ] || { echo FAIL storage; exit 1; }
generator_source="$script_dir/generate-plymouth-assets.py"
[ -f "$generator_source" ] || { echo "FAIL missing Plymouth asset generator: $generator_source"; exit 1; }
python3 "$generator_source"
emblem_destination="$script_dir/../archiso/airootfs/usr/share/plymouth/themes/arachnos/emblem.png"
[ -f "$emblem_destination" ] || { echo "FAIL Plymouth emblem was not generated: $emblem_destination"; exit 1; }
bash "$(dirname "$0")/restore-symlinks.sh"
install_source="$(dirname "$0")/install-arachnos.sh"
[ -f "$install_source" ] || { echo "FAIL missing install source: $install_source"; exit 1; }
# Generated copy; scripts/install-arachnos.sh is the source of truth and this file is gitignored.
install_destination="$(dirname "$0")/../archiso/airootfs/usr/local/bin/install-arachnos.sh"
cp "$install_source" "$install_destination"
chmod 0755 "$install_destination"
gpu_plan_source="$(dirname "$0")/arachnos-gpu-plan.sh"
[ -f "$gpu_plan_source" ] || { echo "FAIL missing GPU plan source: $gpu_plan_source"; exit 1; }
gpu_plan_destination="$(dirname "$0")/../archiso/airootfs/usr/local/bin/arachnos-gpu-plan.sh"
cp "$gpu_plan_source" "$gpu_plan_destination"
chmod 0755 "$gpu_plan_destination"
info_source="$(dirname "$0")/arachnos-info.sh"
[ -f "$info_source" ] || { echo "FAIL missing info source: $info_source"; exit 1; }
info_destination="$(dirname "$0")/../archiso/airootfs/usr/local/bin/arachnos-info.sh"
cp "$info_source" "$info_destination"
chmod 0755 "$info_destination"
pacman_source="$(dirname "$0")/../archiso/pacman.conf"
[ -f "$pacman_source" ] || { echo "FAIL missing pacman config: $pacman_source"; exit 1; }
pacman_destination="$(dirname "$0")/../archiso/airootfs/etc/pacman.conf"
cp "$pacman_source" "$pacman_destination"
chmod 0644 "$pacman_destination"
sudo mkarchiso -v -w "$ARACHNOS_BUILD_ROOT/work" -o "$ARACHNOS_BUILD_ROOT/out" "$(dirname "$0")/../archiso"
