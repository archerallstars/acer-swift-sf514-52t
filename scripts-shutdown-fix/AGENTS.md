# Agent instructions — shutdown fix

Load-bearing rules for `scripts-shutdown-fix/`. This is the real
mitigation for the Acer Swift SF514-52T ACPI S5 shutdown hang. The
kernel-argument capture layer is separate in
`scripts-shutdown-capture/`.

User-facing steps: `scripts-shutdown-fix/README.md`. Repo-wide
layering: root `AGENTS.md`. Chassis index: root `README.md`.

## Do not

- Disable Intel PTT/TPM in BIOS from this layer, or use a boot-time
  `initcall_blacklist=tpm_init`/full TPM blacklist. The goal is to keep
  the TPM usable for the session and for Omarchy TPM features while
  removing only the hwrng source and the poweroff-time driver binding.
- Start or restart `sf514-shutdown-tpm-unbind.service` during a normal
  session. It is wanted by `poweroff.target` only; starting it manually
  unbinds the TPM immediately. Install enables it without starting;
  uninstall only disables it.
- Write `none` to `rng_current` when the current source is not a
  `tpm-rng-*` source. Leave unrelated hwrng sources and hardware
  untouched.
- Remove `/dev/tpm0`, `/dev/tpmrm0`, or TPM sysfs support as a
  "simplification". Verify must see TPM version 2 and both character
  devices present.
- Direct-exec a `/var/lib/sf514-shutdown-fix/*.sh` helper from a
  systemd unit. Under SELinux Enforcing, `init_t` is denied execute on
  the `var_lib_t` script type (status 203/EXEC). Both units must use
  `ExecStart=/usr/bin/bash <helper>`; bash is `shell_exec_t` and reads
  the script as data. Verify checks this wrapper in both unit files.
- Touch `scripts-audio-fix/`, `scripts-bios-fix/`,
  `scripts-fingerprint-fix/`, `scripts-igpu-fix/`,
  `scripts-shutdown-capture/`, `ucm2/`, `systemd/`, `fingerprint/`, or
  `udev/`.
- Copy anything into `/usr`. Helper scripts live under
  `/var/lib/sf514-shutdown-fix` and systemd units under
  `/etc/systemd/system`.
- Add, remove, or change `i915.enable_dc=0` or `i915.enable_psr=0`
  here. The iGPU fix owns those arguments.
- Run `sudo ./scripts-shutdown-fix/install.sh` or
  `uninstall.sh` on this machine unless the user asks.
- Mark live-verification boxes in `TESTING.md` checked without a real
  clean shutdown pass using the keyboard-LED check.

## Hardware and log facts

- Machine: Acer Swift SF514-52T, board `Carlsberg_KL`, Insyde BIOS
  V1.11, kernel `7.3.11-300.fc45` on Fedora Silverblue 45.
- 2026-12-30 pstore archive proved the kernel completes shutdown:
  `ACPI: PM: Preparing to enter system sleep state S5`, `kvm: exiting
  hardware virtualization`, `reboot: Power down`. The hang happens
  after the kernel, in ACPI/firmware S5, with fan/power still on.
- TPM: Intel PTT/fTPM `MSFT0101:00`, driver `tpm_crb_acpi`, TPM 2.0,
  `/sys/class/misc/hw_random/rng_current = tpm-rng-0` before this fix.
  Intel fTPM/hwrng has documented intermittent suspend/shutdown hangs
  (kernel Bugzilla 217890 class).
- Linux root LUKS uses a passphrase only; `cryptsetup luksDump` shows no
  TPM2 token enrolled. Disabling TPM would not affect LUKS unlock, but
  this layer keeps TPM devices available for Omarchy features.
- The physical shutdown oracle is the keyboard LED: after a complete
  poweroff, pressing any non-power key must not light the keyboard LED.
- 2026-12-30 live pass: capture + fix installed and rebooted; fix
  verify passed 13/13 with `rng_current=none` and both TPM character
  devices present; previous-boot journal recorded
  `Unbound TPM device MSFT0101:00 from driver tpm_crb_acpi.` and the
  shutdown completed cleanly. Keep repeating the shutdown test because
  the hang was intermittent.
- The invisible LUKS prompt during boot belongs to the capture layer's
  old `plymouth.enable=0` karg; `scripts-shutdown-capture/` fixes that
  with shutdown Plymouth masks and stock `rhgb`/`quiet` restoration.

## Install / uninstall / verify

- `install.sh`: root-on-host with distrobox re-exec; resolves repo
  payload from the script directory; copies helpers executable (0755)
  and units (0644) with `install -D`; restores SELinux context with
  `restorecon` when available; `systemctl daemon-reload`; enables and
  restarts `sf514-shutdown-tpm-hwrng-off.service`; enables
  `sf514-shutdown-tpm-unbind.service` without starting it. Idempotent.
- `uninstall.sh`: root-on-host with distrobox re-exec; stops/disables
  the hwrng-off unit; disables (never starts/stops) the unbind unit;
  removes only this layer's files and helper directory; reloads
  systemd; when current value is `none`, reads `rng_available` and
  requests the first registered non-none source best-effort (for
  example `tpm-rng-0`). Idempotent.
- `verify.sh`: read-only, reexecs on host as the same user; checks
  helper executables, unit files, unit enabled/active states, hwrng
  source is `none`, TPM version 2 and both character devices exist,
  unbind unit enabled, and previous-boot journal unbind marker (PASS
  only after a poweroff test; SKIP before that). Exits 1 on any FAIL.
- Helper scripts use the elementary-coder section order, function
  headers, explicit else branches, and queued local I/O.
- Units are prefixed `sf514-shutdown-`; helper directory is
  `/var/lib/sf514-shutdown-fix/`; no unit or path collides with another
  fix layer.

## Out of v1 unless the user asks

- Disabling Intel PTT/TPM in BIOS (documented as alternative, not
  applied).
- ACPI DSDT/EC or pinctrl/GPIO shutdown experiments when both TPM
  safeguards are active and the hang still recurs.
- Converting pstore records or shutdown logs into automated analysis.
