#!/usr/bin/env bash
set -uo pipefail

usage() {
    cat <<'USAGE'
Usage: arachnos-gpu-plan.sh [--help]

Print a GPU software plan without changing the system. Installation is not
implemented; --apply and install are refused.
USAGE
}

case "${1:-}" in
    --help|-h)
        usage
        exit 0
        ;;
    --apply|install)
        printf 'Refusing: GPU plan is dry-run only; no packages will be installed.\n' >&2
        exit 1
        ;;
    "")
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac
if (($# > 1)); then
    usage >&2
    exit 2
fi

virt_type=""
if command -v systemd-detect-virt >/dev/null 2>&1; then
    virt_type="$(systemd-detect-virt 2>/dev/null || true)"
fi
devices=""
if command -v lspci >/dev/null 2>&1; then
    devices="$(lspci -nn 2>/dev/null | grep -Ei 'VGA|3D|Display' || true)"
fi

printf 'Arachnos GPU plan (dry-run only; no system changes)\n'
if [[ -n "$virt_type" && "$virt_type" != none ]]; then
    printf 'Virtualization: %s\n' "$virt_type"
else
    printf 'Virtualization: none detected\n'
fi
if [[ -n "$devices" ]]; then
    printf 'Display devices:\n%s\n' "$devices"
else
    printf 'Display devices: unavailable or not detected\n'
fi

if [[ ( -n "$virt_type" && "$virt_type" != none ) ||
    "$devices" =~ [Vv]irtio|[Bb]ochs|[Qq][Xx][Ll] ]]; then
    cat <<'PLAN'
Plan: VM graphics; Mesa-only userspace.
Packages: mesa, mesa-utils (use the VM's virtual display driver).
Explicitly not planned: NVIDIA, ROCm, or CUDA.
PLAN
else
    gpu_plan_matched=false
    if [[ "$devices" =~ 1002:73ef ]]; then
        cat <<'PLAN'
Plan: AMD Radeon RX 6650 XT (1002:73ef); keep display on AMD.
Packages: mesa, vulkan-radeon, lib32-vulkan-radeon, mesa-utils.
ROCm is not assumed for gfx1032; use Ollama Vulkan or CPU unless separately verified.
PLAN
        gpu_plan_matched=true
    fi
    if [[ "$devices" =~ 10de:2182 ]]; then
        cat <<'PLAN'
Plan: NVIDIA GeForce GTX 1660 Ti 6GB candidate.
Candidate packages: linux-cachyos-nvidia-open + nvidia-utils (620.85.02;
candidate/version verified against CachyOS repos on 2026-12-28).
CUDA/Ollama-CUDA and NVENC-enabled ffmpeg are candidate workloads, not installed
by this script. Keep quantized model memory near the 6GB VRAM ceiling (roughly
7-8B Q4 models); pin Ollama with CUDA_VISIBLE_DEVICES when needed. Sunshine
NVENC capture may be cross-GPU when the display remains on another adapter.
The base image intentionally keeps nvidia-utils absent.
PLAN
        gpu_plan_matched=true
    fi
    if [[ "$gpu_plan_matched" == false ]]; then
        cat <<'PLAN'
Plan: unknown or undetected GPU; generic Mesa userspace (mesa, mesa-utils).
Warning: no vendor-specific packages, ROCm, CUDA, or NVIDIA driver are selected.
PLAN
    fi
fi
