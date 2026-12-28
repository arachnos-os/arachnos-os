# Stage 2.2 installer VM acceptance

**Rev 3 is conditionally cleared for VM testing only.** This runbook is not
authorization for a bare-metal install. Bare-metal approval is separate and
has **NOT** been given. Keep Riley OS/CachyOS untouched; the installer is
destructive, and a second install run is not idempotent. Use a disposable VM.

## Build and boot the live ISO

Build the ISO on the project build host with `bash scripts/build-iso.sh`; do
not substitute an existing ISO unless its contents have been verified. Create
a tools ISO as well, since the installer and acceptance scripts are project
files and are not part of the live image:

```sh
mkdir -p acceptance-tools/scripts/tests
cp scripts/install-arachnos.sh acceptance-tools/scripts/
cp scripts/tests/acceptance-vm.sh acceptance-tools/scripts/tests/
xorriso -as mkisofs -o arachnos-tools.iso acceptance-tools
```

Create a fresh 60 GiB qcow2 disk and use QEMU/KVM with OVMF, 4 vCPUs, 8 GiB
RAM, and a virtio disk and NIC. Use the ISO path produced in
`$ARACHNOS_BUILD_ROOT/out/` (or the build script's configured output
directory). For example:

```sh
qemu-img create -f qcow2 arachnos-stage2.qcow2 60G
cp OVMF_VARS.fd arachnos-stage2-vars.fd
qemu-system-x86_64 \
  -enable-kvm -cpu host -smp 4 -m 8G \
  -drive if=pflash,format=raw,readonly=on,file=OVMF_CODE.fd \
  -drive if=pflash,format=raw,file=arachnos-stage2-vars.fd \
  -drive file=arachnos-stage2.qcow2,if=virtio,format=qcow2 \
  -cdrom /path/to/arachnos-relentless-x86_64.iso \
  -drive file=arachnos-tools.iso,media=cdrom,readonly=on -boot d \
  -netdev user,id=net0,hostfwd=tcp:127.0.0.1:2222-:22 \
  -device virtio-net-pci,netdev=net0
```

Use only the loopback-bound SSH forward shown above; do not expose SSH on the
LAN or add other forwarded ports. Select the Arachnos live entry. Its boot
options retain `quiet splash` and set `cow_spacesize=4G`, leaving roughly 4 GiB
of the 8 GiB VM RAM for the live environment. **Live Steam is scoped out**:
Steam is installed-only and requires manual login.

## Installer and first boot

In the live VM, verify the target disk is the VM's virtio 60 GiB disk (`/dev/vda`
in the example), mount the tools ISO, then run the non-writing dry-run first:

```sh
sudo mkdir -p /mnt/arachnos-tools
sudo mount /dev/sr1 /mnt/arachnos-tools
sudo bash /mnt/arachnos-tools/scripts/install-arachnos.sh --target /dev/vda --dry-run
```

Proceed only if the plan and disk identity are correct. Run the installer
without `--dry-run` and enter its exact confirmation phrase when prompted:

```sh
sudo bash /mnt/arachnos-tools/scripts/install-arachnos.sh --target /dev/vda
```

Type exactly `INSTALL-ARACHNOS-VM:/dev/vda`. Do not reuse this command on any
host disk. Reboot into the installed system, log in as the installer-created
operator, and run `/usr/local/bin/arachnos-firstboot-setup.sh` on the console.
At the SSH key prompt, either enter a valid public key to enable SSH or type
exactly `SKIP` (uppercase) to keep SSH disabled. With a key, verify host login
using `ssh -p 2222 operator@127.0.0.1`; with `SKIP`, SSH must remain disabled.

## Acceptance commands and disposition

For the enabled-SSH path, alternatively copy the project `scripts/` directory
through the configured SSH forward after choosing a key. The attached tools
ISO also works for either SSH choice. Mount it after booting the installed VM
and copy its `scripts/` directory to the operator's home:

```sh
sudo mkdir -p /mnt/arachnos-tools
sudo mount /dev/sr1 /mnt/arachnos-tools
cp -r /mnt/arachnos-tools/scripts "$HOME/"
```

The installer source must sit at `scripts/install-arachnos.sh` beside
`scripts/tests/acceptance-vm.sh`. Run as the operator:

```sh
bash scripts/tests/acceptance-vm.sh --expect-sshd enabled
# or, after choosing SKIP:
bash scripts/tests/acceptance-vm.sh --expect-sshd disabled
```

The acceptance script reports each check as PASS/FAIL and exits nonzero on
any failure. It checks operator/sudo access, networking/DNS, the non-mutating
`checkupdates` status (0 means updates listed, 2 means none; other statuses
fail), absence of `nvidia-utils`, repository order, x86-64-v3 flags, UUID and
subvolume mounts, boot entries, four live-override classes, SSH state, Toronto
timezone/Canadian locale/US keymap, zram formula, Snapper, firstboot
idempotency, and the installer's `CREATED_MOUNTS` cleanup trap. **Never run
`pacman -Syu` as an acceptance check.**

For the separate greeter-recovery test, run from a root console inside a VM or
live VM:

```sh
bash scripts/tests/acceptance-vm.sh --kill-greeter
```

This is a VM-only fault injection: it kills `sddm-greeter` and requires it to
return within 60 seconds with a bounded watchdog counter. Do not run this mode
on bare metal. In a live VM, the watchdog timer may need to be started manually
if the image build did not apply presets:

```sh
sudo systemctl enable --now arachnos-sddm-watchdog.timer
```

The preset enables the timer for live images, while installed systems enable
it through the installer. Do not modify `restore-symlinks.sh` or its 23
invariant.

| Condition | Disposition |
| --- | --- |
| 1. ISO boots in OVMF with 4 vCPUs, 8 GiB RAM, and the disposable virtio disk | PASS required; otherwise stop |
| 2. Dry-run identifies only the intended 60 GiB VM disk and install completes with the exact phrase | PASS required; any target ambiguity is a hard stop |
| 3. Operator login, password, and firstboot SSH key or exact `SKIP` path work | PASS required; SSH state must match the selected path |
| 4. Acceptance checks for storage, boot, packages, locale, network, Snapper, and overrides pass | PASS required; any FAIL blocks clearance |
| 5. Default acceptance leaves the greeter untouched; optional VM-only recovery returns within 60 seconds | Record PASS/NOT RUN; a recovery failure blocks clearance |
| 6. No Riley OS/CachyOS or host disk was touched; no bare-metal work was attempted | PASS required; bare-metal authorization remains separate and absent |

Stage 2.2 is cleared only for this VM acceptance. Plymouth work remains
Stage 2.3; it is not part of this test.
