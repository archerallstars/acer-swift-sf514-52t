# Agent instructions — shutdown diagnostics

Load-bearing rules for `scripts-shutdown-fix/`. This is a temporary
diagnostic capture layer for the random shutdown hang, not a fix.

User-facing steps: `scripts-shutdown-fix/README.md`. Repo-wide
layering: root `AGENTS.md`. Chassis index: root `README.md`.

## Do not

- Treat this layer as a fix for the hang. It only makes the next hang
  visible and persistent.
- Never call `rpm-ostree kargs` once per token in a loop. Each call
  creates a new deployment and recomposes layered packages on ostree.
  Build one options array with all `--append-if-missing=...` and
  `--delete-if-present=...` flags and invoke `rpm-ostree kargs` once
  per install or uninstall. Batch grubby the same way.
- Invoke the bootloader mutation call when staged kargs already match.
  Skip the `rpm-ostree kargs` or `grubby` update call when no token
  changes.
- Start a bootloader change while `rpm-ostree status` reports
  `State: busy`. The busy refusal runs before planning and applies even
  to a no-op rerun; wait for idle.
- Touch `scripts-audio-fix/`, `scripts-bios-fix/`,
  `scripts-fingerprint-fix/`, or `scripts-igpu-fix/` files.
- Add, remove, or change `i915.enable_dc=0` or
  `i915.enable_psr=0` here. The iGPU fix owns those arguments.
- Copy anything into `/usr`. This layer only changes bootloader kernel
  arguments (`rpm-ostree kargs` or `grubby`).
- Replace `nmi_watchdog=1,panic` with a `hardlockup_panic=1` boot
  token. Current kernels parse hard-lockup panic through the
  `nmi_watchdog=` setup handler.
- Add `panic_on_warn=1`. Unrelated warnings (for example the btrfs
  kswapd warning) would panic the machine.
- Drop `efi_pstore.pstore_disable=N`. Fedora builds with
  `CONFIG_EFI_VARS_PSTORE_DEFAULT_DISABLE=y`, which leaves the EFI
  pstore backend inactive.
- Drop `printk.always_kmsg_dump=Y`. Without it, normal shutdown does
  not dump the kernel log to pstore.
- Delete archived pstore records from `/var/lib/systemd/pstore` during
  install or uninstall.
- Run `sudo ./scripts-shutdown-fix/install.sh` on this machine unless
  the user asks.

## Hardware and log facts

- A bird's-eye log review found the persistent journal always stops
  during unmounts, before `systemd-shutdown`, kernel `device_shutdown()`,
  and ACPI S5. A missing `Reached target poweroff` line is not hang
  proof.
- Confirmed hangs: 2026-10-12, 2026-10-14, and 2026-12-28. The
  2026-12-28 hang had `i915.enable_dc=0` live on kernel `7.3.11`.
- Stop-job timeouts (`libpod-*.scope`, `mpris-proxy.service`) and
  `/etc` unmount busy occur on clean and hung shutdowns. The Dec 28
  hang had no stop-job timeout.
- `systemd-pstore.service` archives `/sys/fs/pstore` records on boot
  under `/var/lib/systemd/pstore` and is enabled on this host.

## Install / uninstall / verify

- `install.sh` plans missing capture kargs and staged `rhgb`/`quiet`
  removals, then applies them in one bootloader transaction. Leaves
  other kargs alone. Skips the bootloader mutation call when staged
  kargs already match. Idempotent.
- `uninstall.sh` plans capture removals and `rhgb`/`quiet` restores,
  then applies them in one bootloader transaction. Skips the bootloader
  mutation call when staged kargs already match. Idempotent. Does not
  remove pstore records.
- Ostree: `/ostree` exists and `rpm-ostree` is on PATH. Mutable
  Fedora: `grubby --update-kernel=ALL`. Exit 1 if neither backend
  exists. No Debian `/etc/default/grub` editor. Install/uninstall
  exit 1 while `rpm-ostree status` reports `State: busy`, including
  before a no-op rerun.
- The grubby path edits all entries with `--update-kernel=ALL` but
  reads/verifies `grubby --info=DEFAULT` only. On a multi-kernel
  mutable host, inspect non-default entries manually.
- Token match is space-padded whole-word, not a substring of another
  value.
- Install/uninstall re-exec via `distrobox-host-exec sudo`; verify
  re-execs as the same user.
- `verify.sh` passes only when live and readable staged kargs match
  the capture set, `rhgb`/`quiet` are absent, runtime pstore and
  lockup controls are active, and `systemd-pstore.service` is enabled.
  A staged-only match or live-not-yet-rebooted is a fail (reboot
  required). If the bootloader tool cannot be read as the current
  user, staged checks are reported SKIP; run verify as root when staged
  proof is needed. If `systemctl` is not available, the
  `systemd-pstore.service` check is reported SKIP too.
- `verify.sh` does not itself trigger a shutdown or panic.

## Out of v1 unless the user asks

- A shutdown hook or ESP marker.
- Netconsole or serial-console setup.
- Permanent boot-console verbosity after diagnosis is complete.
- Automatic pstore log extraction tooling.
