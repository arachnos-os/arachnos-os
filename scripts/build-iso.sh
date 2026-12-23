#!/usr/bin/env bash
set -euo pipefail
ARACHNOS_BUILD_ROOT="${ARACHNOS_BUILD_ROOT:-/run/media/michaelh/storage/arachnos-build}"
mkdir -p "$ARACHNOS_BUILD_ROOT/work" "$ARACHNOS_BUILD_ROOT/out"
[ "$(findmnt -n -o TARGET --target "$ARACHNOS_BUILD_ROOT")" != "/" ] || { echo FAIL storage; exit 1; }
bash "$(dirname "$0")/restore-symlinks.sh"
sudo mkarchiso -v -w "$ARACHNOS_BUILD_ROOT/work" -o "$ARACHNOS_BUILD_ROOT/out" "$(dirname "$0")/../archiso"
