# Verification outline

Living outline of live verification for the Acer Swift SF514-52T
fix-layer repository. `AGENTS.md` and each `scripts-<area>-fix/AGENTS.md`
hold the behavior rules; this file records what has been checked in
the real environment.

## Gates

- [x] `bash -n` passes on every shell script in the repository.
- [x] `shellcheck -x` passes on `scripts-shutdown-fix/*.sh`.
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
- [ ] Shutdown diagnostics (`scripts-shutdown-fix/`): install stages
  the verbose-console and pstore/lockup capture kargs in one bootloader
  transaction; `verify.sh` passes after reboot; a shutdown hang leaves
  a pstore record or a visible last console line. Not live-tested after
  reboot yet.
- [ ] Shutdown diagnostics uninstall removes its kargs and restores
  `rhgb` and `quiet` in one bootloader transaction; not live-tested yet.

## Not features

- Automatic diagnosis of a shutdown hang.
- An upstream kernel patch.
- A permanent replacement for `rhgb quiet` after diagnosis.
