# Threat model

This repository is an out-of-tree device-fix layer for one Acer Swift
SF514-52T laptop. It contains no application service, credentials,
API keys, or network code. Real secrets must never enter the tree,
fixtures, logs, or commits.

## Trust boundaries

- All scripts in this repository are trusted local code. Run only
  reviewed copies from this tree, and do not run untrusted copies with
  `sudo`.
- Installers and uninstallers run as **root on the host** and write
  host state:
  - `scripts-igpu-fix/` and `scripts-shutdown-capture/` change
    bootloader kernel arguments through `rpm-ostree kargs` or `grubby`.
  - `scripts-shutdown-fix/` installs root-owned systemd units under
    `/etc/systemd/system` and helper scripts under
    `/var/lib/sf514-shutdown-fix`. The boot helper writes `none` to
    `/sys/class/misc/hw_random/rng_current` when it is a TPM source;
    the poweroff-only unit resolves the TPM platform driver and writes
    the TPM device name to its `unbind` file during `poweroff.target`.
    When `rng_current` is `none`, uninstall writes the first registered
    non-`none` source from `rng_available` back to `rng_current`
    best-effort. This is root systemd/sysfs state and leaves
    `/dev/tpm0` and `/dev/tpmrm0` available during the session; it does
    not change BIOS settings.
  - `scripts-audio-fix/` writes systemd units and user drop-ins under
    `/etc/systemd`, udev rules under `/etc/udev/rules.d`, WirePlumber
    fragments under `/etc/wireplumber`, an environment drop-in under
    `/etc/environment.d/50-sf514-alsa-ucm.conf`, and an overlay plus
    helper script under `/var/lib/alsa`; it enables/starts services
    and can remove matching WirePlumber fragments from the session
    user's home configuration.
  - `scripts-fingerprint-fix/` installs a root-owned `libfprint`
    overlay library under `/var/usrlocal/lib64`, a fprintd systemd
    drop-in under `/etc/systemd/system`, and a `uaccess` udev rule,
    sets SELinux file-context state (`semanage`/`chcon`), may add an
    AppArmor local snippet under `/etc/apparmor.d/local`, and
    transitions fprintd and related units.
  - `scripts-bios-fix/restore-bios-access.sh` deletes selected
    hang-risk EFI NVRAM boot entries after typed confirmation and
    installs no persistent payload.
- Verify scripts run as the regular user and are mostly read-only, but
  `scripts-audio-fix/verify.sh` writes the DMIC mixer control and runs
  `arecord`, and `scripts-fingerprint-fix/verify.sh --live` enrolls a
  fingerprint print.
- Inside distrobox, install/uninstall re-exec through
  `distrobox-host-exec sudo`; verify scripts re-exec as the same user.
- `scripts-shutdown-capture/` temporarily enables verbose console
  output, lockup-triggered kernel panic, and EFI pstore capture. These
  are diagnostic settings, not security hardening; uninstall them after
  collecting the diagnosis.
- Pstore records contain the kernel log and may include hardware IDs,
  usernames, process names, mount paths, or other host details. EFI
  pstore keeps them in firmware NVRAM until `systemd-pstore.service`
  moves them to `/var/lib/systemd/pstore`, which is root-readable.
  Treat pstore captures as private diagnostic data and do not commit
  them to this repository.
- Kernel command-line changes and EFI variables are sensitive to
  physical access and firmware compromise. Secure Boot, BIOS
  passwords, and firmware integrity are outside this layer's control.

## What this layer does not protect against

- A local attacker who already has root on the host.
- Firmware or hardware compromise, or a compromised Fedora base image.
- Data written to unencrypted filesystems by user applications.
