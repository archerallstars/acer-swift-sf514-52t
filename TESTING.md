# Verification outline

Living outline of live verification for the Acer Swift SF514-52T
fix-layer repository. `AGENTS.md` and each `scripts-<area>-fix/AGENTS.md`
hold the behavior rules; this file records what has been checked in
the real environment.

## Gates

- [x] `bash -n` passes on every shell script in the repository.
- [x] `shellcheck -x` passes on the shutdown capture and shutdown fix
  shell scripts (including payload helpers).
- [ ] Root host install/uninstall/live-shutdown checks run after a
  reboot when a fix changes bootloader kargs.

## Features

- [x] Audio (`scripts-audio-fix/`): speakers, 3.5 mm headset mic,
  internal DMIC, and HDMI playback verified on this chassis; see
  `scripts-audio-fix/README.md`.
- [x] Fingerprint (`scripts-fingerprint-fix/`): press-pad capture and
  enroll verified on this chassis; see `scripts-fingerprint-fix/README.md`.
- [x] iGPU (`scripts-igpu-fix/`): `i915.enable_dc=0` live and staged
  verified; the random shutdown hang recurred 2026-12-28 with it live
  (host journal boot `-1`); see `scripts-igpu-fix/README.md` for the
  existing workaround.
- [x] BIOS Setup access (`scripts-bios-fix/`): Limine recovery
  documented and live-tested; systemd-boot same firmware class; see
  `scripts-bios-fix/README.md`.
- [x] Shutdown capture (`scripts-shutdown-capture/`): install stages the
  verbose-console, pstore/lockup, and shutdown-Plymouth-mask kargs plus
  stock `rhgb`/`quiet` restores in one bootloader transaction;
  `verify.sh` passes after reboot; pstore archives the shutdown-hang
  kernel log. Prior capture revision was live-verified 2026-12-30
  (29/29 verify, pstore archive proved `reboot: Power down`); the
  prompt-visibility revision (Plymouth kept at boot, shutdown Plymouth
  masked) was live-verified 2026-12-30 (37/37 verify, four shutdown
  Plymouth units LoadState `masked`, `plymouth.enable=0` absent, stock
  `rhgb`/`quiet` live).
- [ ] Shutdown capture uninstall removes its kargs (including retired
  `plymouth.enable=0`) and restores stock `rhgb`/`quiet` when missing
  in one bootloader transaction; not live-tested yet.
- [x] Shutdown fix (`scripts-shutdown-fix/`): install enables the TPM
  hwrng-off unit (`rng_current=none`) and the poweroff-only TPM unbind
  unit while `/dev/tpm0` and `/dev/tpmrm0` stay present; `verify.sh`
  passes; previous-boot journal shows the TPM unbind marker before
  `reboot: Power down`; clean poweroffs pass the keyboard-LED-off test
  (keep repeating over several shutdowns because the hang is
  intermittent). Live-verified 2026-12-30: clean poweroff, 13/13 verify
  passed, both TPM character devices present, previous-boot journal
  recorded `sf514-shutdown-fix: Unbound TPM device MSFT0101:00 from
  driver tpm_crb_acpi.`
- [ ] Shutdown fix uninstall removes only its units and helpers,
  requests a registered hwrng source from `rng_available` best-effort
  when `rng_current` is `none`, and leaves TPM devices available; not
  live-tested yet.

## Not features

- Automatic diagnosis of a shutdown hang.
- An upstream kernel patch.
- A permanent replacement for `rhgb quiet` after diagnosis.
