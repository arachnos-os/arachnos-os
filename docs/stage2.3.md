# Stage 2.3: Plymouth and VM GPU planning

Stage 2.3 adds the Arachnos Plymouth theme, preserves hostname availability in
installed systems, and provides a read-only GPU plan. This stage is VM-only.
Bare-metal installation or GPU changes require separate authorization; no
bare-metal actions are part of this plan.

## Design

- The live image uses the script-plugin theme at
  `/usr/share/plymouth/themes/arachnos`, with a dark violet background, a
  deterministic generated emblem, and boot-progress feedback. Messages and
  password prompts are displayed without logging or retaining input.
- `scripts/generate-plymouth-assets.py` uses only Python's standard library
  and writes the theme's PNG. The emblem is generated during ISO builds and
  is not stored in Git.
- Installation copies the theme and Plymouth daemon configuration into the
  target before generating initramfs images. Both the drop-in and main
  `/etc/mkinitcpio.conf` set `HOOKS` with the systemd base followed by Plymouth
  immediately after `systemd`; the main configuration must contain the hook
  because it can override the drop-in. The default and fallback images must
  each contain the theme script. The primary boot entry retains `quiet splash`;
  the fallback entry remains without `splash`.
- `inetutils` supplies the installed `hostname` command. The GPU planner is
  shipped in the live image and copied into the installed system when present.
- `arachnos-gpu-plan.sh` is explicitly dry-run only. It refuses `--apply` and
  `install`. VM/virtio plans stay Mesa-only; vendor-specific plans are
  recommendations, never package installation.
- The GTX 1660 Ti 6GB path is a candidate plan recorded against CachyOS repos
  on 2026-12-28. NVIDIA open driver/CUDA, Ollama CUDA, NVENC and cross-GPU
  Sunshine capture remain hardware/repository validation work. The base image
  intentionally does not include `nvidia-utils`.

## VM proof plan

1. Generate the emblem, build the ISO, and boot a disposable OVMF VM with a
   virtio display, disk and network. Do not target a host disk.
2. Complete the installer and verify hostname, theme configuration, theme
   assets, and the theme script in both generated initramfs images.
3. Confirm the primary entry has `splash` and the fallback does not. Capture
   the boot frame as visual proof of the rendered theme; a captured frame is
   proof, not configuration and does not replace file/initramfs checks.
4. Run `scripts/tests/acceptance-vm.sh` in the installed VM for the 18 normal
   checks. Confirm the GPU planner returns a Mesa VM plan and rejects
   `--apply`.
5. Keep all GPU package decisions dry-run. The 1660 Ti plan is not a hardware
   test or approval to install its candidate packages.

## Gates and evidence

| Gate | Required evidence |
| --- | --- |
| VM-only scope | Disposable VM used; no bare-metal install or GPU changes |
| Theme integration | Theme files and `Theme=arachnos` installed; default and fallback initramfs contain `arachnos.script` |
| Boot UX | Primary has `quiet splash`, fallback has no `splash`, and a captured boot frame shows the theme |
| Hostname | `hostname` command exists and returns `arachnos` |
| GPU safety | VM plan is Mesa-only; `--apply` is refused; base image has no `nvidia-utils` |
| 1660 Ti disposition | Candidate remains dry-run; record repository/package and model-workload verification separately |
| ShellCheck | ShellCheck 0.11.0 static binary (Ziggy tower home only; no host install): all 16 repository shell scripts clean. `profiledef.sh` justifiably disables SC2034 for mkarchiso-external variables; SC2015/SC2181 findings were fixed. Guard tests: 20/20. |

Stage 2.3 VM proof **PASS**, 2026-12-28: `arachnos-relentless-2026.12.28-x86_64.iso`
(SHA-256 `5f49130a012f004f4d8e69972aaba31bc5a9b0e5761bd3325f4e99b062ed31ba`);
dry-run and install exited 0. The Plymouth emblem frame was captured during
live boot, and the theme was installed; there was no serial console because
Plymouth disables on serial. Acceptance: 18/18; kill-greeter: PASS; SSH
loopback: OK. GPU plan was virtio/Mesa and `--apply` was refused. Proof fixes:
the main mkinitcpio configuration sets `HOOKS` (the main file overrides
drop-ins), using the systemd base plus Plymouth; greeter detection is anchored
to `sddm-greeter-qt6`. Bare-metal work still requires separate explicit
authorization.
