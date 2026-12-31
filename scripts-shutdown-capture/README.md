# Shutdown capture — verbose console + pstore diagnostics

Back to the [chassis README](../README.md).

Temporary diagnostic boot setup for the random shutdown hang (ACPI S5)
on the Acer Swift SF514-52T. It is **not a fix** for the hang. The real
mitigation lives in
[`scripts-shutdown-fix`](../scripts-shutdown-fix/README.md).

On 2026-12-30 this capture archived the kernel log at the shutdown
hang: it ended with `ACPI: PM: Preparing to enter system sleep state
S5`, `kvm: exiting hardware virtualization`, and `reboot: Power down`,
proving the hang is after the kernel in the firmware/ACPI S5
transition. The prompt-visibility revision (Plymouth kept for boot,
shutdown Plymouth masked) was live-verified on 2026-12-30:
`verify.sh` passed 37/37 after reboot with all four shutdown Plymouth
units at LoadState `masked`.

| | |
| --- | --- |
| Purpose | capture the next shutdown hang |
| Scope | bootloader kernel arguments only |
| Payload | none copied into `/usr`, `/etc`, or `/var` |
| Status | capture proven 2026-12-30; prompt-visibility revision live-verified 2026-12-30 (37/37 verify) |

```
scripts-shutdown-capture/install.sh    stage capture kargs, restore stock rhgb/quiet
scripts-shutdown-capture/uninstall.sh  delete capture kargs, restore stock rhgb/quiet
scripts-shutdown-capture/verify.sh     check live, staged, runtime, and mask state
```

## Kernel arguments staged

| Argument | Why |
| --- | --- |
| `systemd.show_status=1` | show service stop progress on console |
| `systemd.log_target=console` | send systemd messages to console |
| `systemd.log_level=info` | keep normal shutdown messages visible |
| `ignore_loglevel` | show all kernel messages on console |
| `printk.always_kmsg_dump=Y` | dump the kernel log to pstore on normal shutdown |
| `efi_pstore.pstore_disable=N` | Fedora disables EFI pstore by default; activate it |
| `nmi_watchdog=1,panic` | panic on a hard lockup so pstore gets a backtrace |
| `softlockup_panic=1` | panic on a soft lockup so pstore gets a backtrace |
| `systemd.mask=plymouth-poweroff.service` | mask the shutdown poweroff splash so it cannot cover the console |
| `systemd.mask=plymouth-reboot.service` | mask the shutdown reboot splash |
| `systemd.mask=plymouth-halt.service` | mask the shutdown halt splash |
| `systemd.mask=plymouth-kexec.service` | mask the shutdown kexec splash |

Plymouth is **not** disabled at boot. `plymouth.enable=0` was retired
because it removes the graphical LUKS prompt; the i915 framebuffer
takeover then erases the text prompt and the machine waits at an
invisible passphrase prompt. Instead, `systemd.mask=` is honored on
the host by `systemd-debug-generator`, which masks only the shutdown
Plymouth units while boot Plymouth remains available for LUKS unlock.
The retired `plymouth.enable=0` token is deleted from older capture
deployments.

Install and uninstall leave `rhgb` and `quiet` in stock place; if an
older capture deployment removed them, both scripts restore them when
missing. Both scripts build one change list and apply it in a single
bootloader transaction: one `rpm-ostree kargs` call on ostree (one new
deployment) or one `grubby` call on mutable Fedora. They skip the
bootloader mutation call when staged kargs already match. The busy
check runs first and refuses to run while `rpm-ostree status` reports
`State: busy`, even for a no-op rerun.

`nmi_watchdog=1,panic` is deliberate: current kernels set hard-lockup
panic through the `nmi_watchdog=` parser, not a separate
`hardlockup_panic=1` boot token. `panic_on_warn=1` is not set because
unrelated warnings would panic the machine.

This layer leaves other kargs alone, including `i915.enable_dc=0` from
[`scripts-igpu-fix`](../scripts-igpu-fix/README.md).

## Install

On the **host**, as root. From distrobox the installer re-execs with
`distrobox-host-exec sudo`.

```bash
sudo ./scripts-shutdown-capture/install.sh
```

Then reboot and verify:

```bash
./scripts-shutdown-capture/verify.sh
```

`verify.sh` checks all capture kargs in live `/proc/cmdline`, checks
that `plymouth.enable=0` is absent from live and staged kargs, checks
staged bootloader kargs, checks that the four shutdown Plymouth units
report systemd LoadState `masked` (with a `/dev/null` mask-symlink
fallback under `/run/systemd/generator.early/` or
`/run/systemd/system/`), and checks the live runtime controls (`pstore`
backend `efi_pstore`, `efi_pstore.pstore_disable=N`,
`always_kmsg_dump=Y`, lockup panic sysctls, and enabled
`systemd-pstore.service`). If the bootloader tool cannot be read as the
current user, staged checks are reported SKIP; run verify as root when
staged proof is needed. If `systemctl` is unavailable, the
`systemd-pstore.service` check is reported SKIP too.

On a mutable Fedora root, install/uninstall edit all kernel entries
with `grubby --update-kernel=ALL`, while verify and staged reads use
`grubby --info=DEFAULT`. On a multi-kernel mutable host, inspect
non-default entries manually.

## When a shutdown hang happens

1. Hold the power button to power off completely.
2. Boot the machine normally and run `verify.sh` again if needed.
3. Photograph or note any last lines on the console before power-off.
4. Collect the archived pstore records:

```bash
sudo find /var/lib/systemd/pstore -type f -printf '%TY-%Tm-%Td %TH:%TM:%TS %p\n' | sort
sudo journalctl -b -u systemd-pstore.service --no-pager
```

`systemd-pstore.service` moves pstore records out of `/sys/fs/pstore`
and saves them under `/var/lib/systemd/pstore` on boot. If that service
did not run, check the raw records:

```bash
sudo ls -la /sys/fs/pstore
```

Keep the record files; do not delete them before analysis.

## What a capture tells us

- Console stops in `systemd-shutdown` userspace: fix the blocking mount
  or unit.
- `printk.always_kmsg_dump=Y` record ends at `Power down` or in
  `machine_power_off`: failure is after kernel driver shutdown, in
  ACPI/firmware S5. This was confirmed on 2026-12-30.
- Lockup panic record with a driver stack: failure is in that kernel
  driver shutdown path.

## Uninstall

```bash
sudo ./scripts-shutdown-capture/uninstall.sh
```

Deletes only this diagnostic's kargs (including the shutdown Plymouth
masks and retired `plymouth.enable=0`) and restores stock `rhgb` and
`quiet` when missing. Reboot to restore the normal boot console. It
does not delete archived pstore records.

## Last confirmed hang

- **2026-12-30 07:53**: capture deployment with `i915.enable_dc=0`
  live. pstore archive `/var/lib/systemd/pstore/1798627989/001/dmesg.txt`
  ends with `EXT4-fs ... unmounting`, `ACPI: PM: Preparing to enter
  system sleep state S5`, `kvm: exiting hardware virtualization`, and
  `reboot: Power down`. Fan stayed on; user forced power-off.
- **2026-12-28 05:48:36–42**: boot `-1`, kernel `7.3.11-300.fc45`,
  `i915.enable_dc=0` live. `poweroff` requested from GNOME, shutdown
  reached unmounts, then the journal stopped at `05:48:42.306` while
  `var-home`, `BACKUP`, and overlay mounts were unmounting. No stop-job
  timeout and no Oops. The user had to hold the power button to turn it
  off. This is why the capture setup exists.
