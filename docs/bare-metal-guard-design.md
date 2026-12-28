# Arachnos bare-metal guard design (prep only, hard-locked)

Prepared Mon Dec 28, 2026, at Michael's tap: "Prep the guard design and
Secure Boot check, no install." Nothing here authorizes a wipe or install.
Bare metal still needs Michael's separate, explicit yes naming serial
**Z9AV60XG**, at a sitting where he is present.

## Secure Boot check (read-only, Dec 28, 2026)

- `bootctl status` on the tower (CachyOS, UEFI 2.70 AMI): **Secure Boot:
  disabled (setup)**, TPM2 present, current loader Limine.
- EFI variables confirm: `SecureBoot` value byte `00` (off), `SetupMode`
  value byte `01` (setup mode, no enrolled keys enforcing).
- Conclusion: **nothing to decide.** Arachnos's unsigned boot chain will
  boot as-is; no BIOS change, no shim/MOK signing work needed for the first
  hardware test. Signing remains an optional later stage if Michael ever
  wants Secure Boot on. Re-verify state at the install sitting before
  first boot (the dry-run plan says so).

## Guard mode implemented (`--bare-metal`, hard-locked)

In `scripts/install-arachnos.sh`, reviewed diff, VM mode unchanged:

- **Serial lock:** transport, model and serial must ALL match exactly
  (case-sensitive): SATA + `ST1000DM010-2EP102` + `Z9AV60XG`. A same-model
  disk with a different serial refuses. Size window 900–1000 GiB (disk
  reports 1,000,204,886,016 bytes / 931.5 GiB) as a secondary check.
- **NVMe refused outright**, twice: by canonical device path (`/dev/nvme*`)
  before any identity read, and by transport. The CachyOS/Riley OS drive
  (ADATA Legend 860, `2P212L14G8CF`) and Crucial storage
  (`2540EAE037DE`) can never be selected.
- **Existing guards still apply:** whole disk only, not removable, not
  read-only, no mounted partition (Cold Storage must be unmounted at the
  install sitting), no active swap on target, not the live-boot backing
  device, CPU x86-64-v3 flags, repo order.
- **Confirmation phrase names the serial**, not the device letter:
  `INSTALL-ARACHNOS-BARE-METAL:Z9AV60XG` (letters shuffle; serial doesn't).
  Preferred target path: `/dev/disk/by-id/ata-ST1000DM010-2EP102_Z9AV60XG`.
- **Dry-run plan** prints exact disk, GPT + 1 GiB ESP on the Seagate itself
  + Btrfs remainder (~930 GiB, five subvolumes), BIOS boot-menu selection,
  CachyOS/Riley boot entries never edited, NO LUKS, Steam manual login,
  and install-sitting preconditions.
- **Hard lock:** a non-dry-run `--bare-metal` invocation refuses before
  root check, confirmation, or any write, even if every guard passes.
  Removing the lock is a future reviewed change, only after Michael's
  explicit yes. This build physically cannot install bare-metal.

## Proof (Dec 28, 2026)

- Guard tests: **34/34 PASS** (20 existing VM + 14 new bare-metal:
  valid serial-locked dry-run, wrong serial, wrong model, NVMe transport,
  NVMe0/NVMe1 device paths, 60 GiB size, mounted Cold Storage, VM disk in
  bare-metal mode, bare-metal disk in VM mode, duplicate flag, fixture
  without dry-run, wrong confirmation phrase, hard lock).
- ShellCheck clean on installer + tests.
- Real-disk dry-runs (no writes): Seagate by-id path passed identity
  (model/serial/size/transport) then correctly refused as **mounted**
  (`/dev/sda1` Cold Storage) — the one expected blocker, resolved by
  unmounting at the install sitting. `/dev/nvme0n1` and `/dev/nvme1n1`
  refused outright. VM mode refuses the SATA Seagate, as before.

## Remaining before any install

1. Michael's separate explicit yes naming serial Z9AV60XG.
2. Reviewed change removing the hard lock (and only that), re-run tests.
3. Install sitting: Michael present, Cold Storage unmounted, verified
   backup on Crucial re-confirmed, Secure Boot re-verified disabled,
   Steam manual login by Michael.
4. Rollback unchanged: boot CachyOS (untouched), reformat Seagate to
   ext4 "Cold Storage", rsync back from `cold-storage-backup-2026-12-28/`
   on the Crucial, zero-difference verify.
