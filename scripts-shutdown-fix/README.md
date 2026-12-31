# Shutdown fix — ACPI S5 hang mitigation

Back to the [chassis README](../README.md).

Mitigation for the Acer Swift SF514-52T shutdown hang (ACPI S5) that
started before and persisted after the `i915.enable_dc=0` workaround.
It does **not** touch the BIOS and does **not** remove TPM support from
Linux: TPM devices stay available for the session and for Omarchy
features such as TPM-backed SSH keys and opt-in TPM disk unlock.

The capture layer in
[`scripts-shutdown-capture`](../scripts-shutdown-capture/README.md)
proved the failure point on 2026-12-30: the kernel completed userspace
shutdown, unmounts, driver shutdown, ACPI S5 preparation, and
`reboot: Power down`, while the fan and power stayed on. The hang is
after the kernel's final message, in the ACPI/firmware S5 transition,
not a kernel panic or systemd unmount hang.

## Why TPM

The host has Intel PTT/fTPM as the active hardware RNG:

```text
/sys/class/misc/hw_random/rng_current = tpm-rng-0
/sys/class/tpm/tpm0/tpm_version_major = 2
driver: tpm_crb_acpi (MSFT0101:00)
```

Intel fTPM/hwrng is a documented trigger for intermittent suspend and
post-`Power down` shutdown hangs (for example kernel Bugzilla 217890
and reports of ACPI S5 hangs fixed by disabling Intel PTT/TPM). This
layer targets both TPM paths without changing firmware settings:

| Safeguard | Unit | What it does |
| --- | --- | --- |
| A | `sf514-shutdown-tpm-hwrng-off.service` | At boot, writes `none` to `/sys/class/misc/hw_random/rng_current` when it is `tpm-rng-*`, stopping the hwrng fill thread while leaving `/dev/tpm0` and `/dev/tpmrm0` present |
| B | `sf514-shutdown-tpm-unbind.service` | On the `poweroff.target` path, before `shutdown.target` and `systemd-poweroff.service`, resolves the TPM platform device (currently `MSFT0101:00` on `tpm_crb_acpi`) and unbinds it; keeps TPM unbound through kernel `device_shutdown()` and S5 and logs an unbind marker to the journal and `/dev/kmsg` |

Safeguard B is enabled for `poweroff.target` only and is never started
during a normal session. The TPM driver re-binds automatically on the
next boot.

## Files

```
scripts-shutdown-fix/install.sh    install helpers and units, enable Safeguard A now, enable B for poweroff
scripts-shutdown-fix/uninstall.sh  stop/disable/remove units and helpers, request registered hwrng source when current is none
scripts-shutdown-fix/verify.sh     read-only check of helpers, units, hwrng state, TPM devices, and previous-boot marker
scripts-shutdown-fix/payload/      helper scripts and systemd units copied to /var and /etc
```

Installed paths:

- `/var/lib/sf514-shutdown-fix/disable-tpm-hwrng.sh`
- `/var/lib/sf514-shutdown-fix/unbind-tpm-at-shutdown.sh`
- `/etc/systemd/system/sf514-shutdown-tpm-hwrng-off.service`
- `/etc/systemd/system/sf514-shutdown-tpm-unbind.service`

The units run the helper scripts through `/usr/bin/bash` because SELinux
`init_t` cannot direct-execute a `var_lib_t` script (status 203/EXEC);
bash is `shell_exec_t` and reads the script as data. Nothing is copied
into `/usr`. The layer has no bootloader kargs and no
BIOS dependency.

## Install

On the **host**, as root. From distrobox the installer re-execs with
`distrobox-host-exec sudo`.

```bash
sudo ./scripts-shutdown-fix/install.sh
```

The installer copies the payload with `install(1)`, restores SELinux
contexts when `restorecon` is available, reloads systemd, enables and
starts the hwrng-off unit now, and enables the poweroff-only unbind
unit without starting it.

Run verify as your regular user:

```bash
./scripts-shutdown-fix/verify.sh
```

`verify.sh` checks that both helper scripts and unit files are
installed, both units run their helpers through `/usr/bin/bash`, the
hwrng-off unit is enabled and active, the hwrng source is `none`, TPM
version 2 and both `/dev/tpm0` and `/dev/tpmrm0` are still present, and
the unbind unit is enabled. The previous-boot TPM
unbind marker is reported PASS after a poweroff test has run; before
that it is reported SKIP.

## Shutdown test

Because the hang is intermittent, validate over several shutdowns:

1. Power off normally from GNOME or with `sudo systemctl poweroff`.
2. After shutdown, press any non-power keyboard key. The keyboard LED
   must stay off, which proves the laptop is completely off (not just
   the displays).
3. Boot, type the LUKS passphrase at the boot prompt, and re-run
   `verify.sh`.
4. Optionally check that the previous boot journal recorded the unbind:

```bash
journalctl -b -1 -u sf514-shutdown-tpm-unbind.service --no-pager
```

Keep the capture layer and pstore enabled while testing. If a hang
recurs, the next pstore archive will show whether the kernel still
reached `reboot: Power down` or hung earlier.

If TPM is not the cause and the hang still occurs with both safeguards
active, the next investigation moves to ACPI/EC firmware state and
GPIO/pinctrl shutdown behavior. Do not enable `intel_idle.max_cstate=1`
or other previously rejected iGPU kargs (see `scripts-igpu-fix/`).

## Uninstall

```bash
sudo ./scripts-shutdown-fix/uninstall.sh
```

Stops and disables the hwrng-off unit, disables the poweroff-only
unbind unit, deletes only this layer's files and units, reloads
systemd, and, when `rng_current` is `none`, requests the first
registered non-`none` source from `rng_available` best-effort
(`tpm-rng-0` on this host); it does not track the previous source. It
does not change TPM firmware state or erase shutdown pstore records.

## Live verification

- **2026-12-30**: installed together with the prompt-visibility capture
  layer, rebooted, and shut down cleanly without the hang. `verify.sh`
  passed 13/13 with `rng_current` set to `none`, `/dev/tpm0` and
  `/dev/tpmrm0` present, and the previous-boot journal recording
  `sf514-shutdown-fix: Unbound TPM device MSFT0101:00 from driver
  tpm_crb_acpi.` Capture `verify.sh` passed 37/37 on the same boot.
  Because the hang was intermittent, keep repeating the keyboard-LED-off
  shutdown test.

## Omarchy and Windows notes

- Linux/Omarchy does not require TPM for its default LUKS2 passphrase
  unlock. If you later want Omarchy TPM features (hardware-backed SSH
  key, opt-in TPM disk unlock), they need the TPM device to stay
  enabled in firmware, which this layer preserves while running.
- Disabling Intel PTT in BIOS is a known alternative but is out of
  scope for this layer. Re-enabling PTT after disabling it can clear
  or reset TPM ownership, affecting BitLocker/TPM-sealed Windows data.

## Last confirmed hangs

- **2026-12-30 07:53**: capture deployment with `i915.enable_dc=0`
  and pstore capture active. pstore archive
  `/var/lib/systemd/pstore/1798627989/001/dmesg.txt` ends with
  `ACPI: PM: Preparing to enter system sleep state S5`,
  `kvm: exiting hardware virtualization`, and `reboot: Power down`.
  Fan stayed on; user had to hold the power button. This proves an
  after-kernel firmware S5 hang.
- **2026-12-28 05:48**: boot `-1`, kernel `7.3.11-300.fc45`,
  `i915.enable_dc=0` live; journal stopped during unmounts, no Oops,
  forced power-off.
- **2026-10-14** and **2026-10-12**: earlier hangs in the same class;
  see `scripts-igpu-fix/README.md`.
