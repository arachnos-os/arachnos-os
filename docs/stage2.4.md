# Stage 2.4: VM polish and acceptance expansion

Stage 2.4 is VM-only polish on top of the Stage 2.3 working VM beta.
Bare-metal installation still requires Michael's separate explicit yes
naming serial Z9AV60XG; the hard lock is untouched by this stage.

## Design

- `scripts/arachnos-info.sh`: read-only system summary (os-release, kernel,
  hostname, sshd/tailscaled state, cpupower governor, zram swap, GPU-plan
  hint). No network, writes, or sudo; exits 0 with absent optional items.
  Shipped in the live image by `build-iso.sh` (generated copy gitignored)
  and copied into the installed system by the installer, like the GPU plan.
- Installer enables `cpupower.service` (governor `schedutil` from
  `/etc/default/cpupower`) and `fstrim.timer` alongside SDDM/NetworkManager/
  Snapper timers.
- Identity polish: os-release gains `VERSION_ID="2.4"` and
  `VARIANT="Relentless"`; ISO application string updated from Phase 1 alpha
  to Stage 2.4 VM Beta; SDDM theme pinned explicitly to `breeze`.
- Acceptance grows 18 -> 23 checks: os-release identity, arachnos-info,
  cpupower/fstrim enabled, zram swap active, SDDM breeze theme +
  schedutil governor config carried into the target. Kill-greeter unchanged.
- Installer also copies the live SDDM Wayland config and cpupower
  governor file into the target (previously live-only).

## VM proof plan

1. Guard tests and ShellCheck clean on the host.
2. Build fresh ISO, boot disposable OVMF VM (virtio disk/network/display,
   4 vCPU, 8 GiB, 60 GiB qcow2). No host disk targeted.
3. Dry-run then install to /dev/vda with exact confirmation phrase.
4. Reboot installed system; firstboot with invalid-then-valid SSH key;
   acceptance `--expect-sshd enabled` must pass 23/23; SSH loopback login;
   kill-greeter recovery pass; SDDM screenshot.

## Gates and evidence

| Gate | Required evidence |
| --- | --- |
| VM-only scope | Disposable VM; no bare-metal install, hard lock intact |
| Guard tests | 34/34 PASS (VM + bare-metal negative/positive) |
| ShellCheck | All repository shell scripts clean |
| Install | Dry-run exit 0, install exit 0, reboot to SDDM |
| Acceptance | 23/23 including the five Stage 2.4 checks |
| SSH | Firstboot key path enables sshd; loopback login OK |
| Greeter recovery | Kill-greeter PASS within 60 seconds |

Proof result: **PASS**, 2026-12-29. ISO
`arachnos-relentless-2026.12.29-x86_64.iso` (final rebuild SHA-256
`f45841c2b53251993eb29ea60029be76f0cb15677ee48db572d54f64488e8807`;
VM install proof ran on the immediately preceding build, differing only
by a cosmetic arachnos-info unit-state formatting fix). Dry-run and
install exited 0; installed system rebooted to SDDM; firstboot
invalid-then-valid key enabled sshd; acceptance 23/23; SSH loopback
login OK; kill-greeter PASS. Guard tests 34/34, ShellCheck clean.
Bare metal remains hard-locked and unauthorized.
