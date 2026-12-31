# Agent instructions — shutdown capture

Load-bearing rules for `scripts-shutdown-capture/`. This is a temporary
diagnostic capture layer for the random ACPI S5 shutdown hang, not a
fix. The real mitigation is `scripts-shutdown-fix/`.

User-facing steps: `scripts-shutdown-capture/README.md`. Repo-wide
layering: root `AGENTS.md`. Chassis index: root `README.md`.

## Do not

- Treat this layer as a fix for the hang. It only captures shutdown
  evidence; the fix lives in `scripts-shutdown-fix/`.
- Never call `rpm-ostree kargs` once per token in a loop. Each call
  creates a new deployment and recomposes layered packages on ostree.
  Build one options array with all `--append-if-missing=...` and
  `--delete-if-present=...` flags and invoke `rpm-ostree kargs` once
  per install or uninstall. Batch grubby the same way.
- Start a bootloader change while `rpm-ostree status` reports
  `State: busy`. The busy refusal runs before planning and applies even
  to a no-op rerun; wait for idle.
- Set `plymouth.enable=0`. It disables Plymouth, and i915 framebuffer
  takeover then erases the text LUKS passphrase prompt on this laptop;
  the machine waits with an invisible prompt. Keep boot Plymouth alive
  and mask only `plymouth-poweroff.service`, `plymouth-reboot.service`,
  `plymouth-halt.service`, and `plymouth-kexec.service` with
  `systemd.mask=`.
- Remove `rhgb` or `quiet` during install. They stay stock; install and
  uninstall restore them only when an older capture deployment lacks
  them.
- Keep `plymouth.enable=0` in staged/live kargs. It is a retired token
  and both install and uninstall delete it.
- Touch `scripts-audio-fix/`, `scripts-bios-fix/`,
  `scripts-fingerprint-fix/`, `scripts-igpu-fix/`,
  `scripts-shutdown-fix/`, `ucm2/`, `systemd/`, `fingerprint/`, or
  `udev/`.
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
- Run `sudo ./scripts-shutdown-capture/install.sh` on this machine
  unless the user asks.

## Hardware and log facts

- 2026-12-30 pstore capture proved the kernel completes shutdown:
  `ACPI: PM: Preparing to enter system sleep state S5`, `kvm: exiting
  hardware virtualization`, `reboot: Power down`. The hang is after the
  kernel in ACPI/firmware S5.
- The persistent journal always stops during unmounts, before
  `systemd-shutdown`, kernel `device_shutdown()`, and ACPI S5. A
  missing journal line is not hang proof; pstore shows how far the
  kernel got.
- Confirmed hangs: 2026-10-12, 2026-10-14, 2026-12-28, and
  2026-12-30. The 2026-12-28 and 2026-12-30 hangs had
  `i915.enable_dc=0` live on kernel `7.3.11`.
- `plymouth.enable=0` caused an invisible LUKS prompt on the 2026-12-29
  capture boot because i915 fbcon takeover at ~4.1 s removed the text
  prompt. Typing the passphrase blindly unlocked the disk, but the
  fixed capture scripts keep boot Plymouth for the prompt.
- 2026-12-30 live pass of the prompt-visibility revision: `verify.sh`
  passed 37/37 after reboot; live and staged kargs have the 8 base
  capture args plus 4 Plymouth masks, no `plymouth.enable=0`, and
  stock `rhgb`/`quiet`; all four shutdown Plymouth units report
  LoadState `masked`.
- `systemd.mask=` is handled only on the host by
  `systemd-debug-generator`; systemd 262 writes `/dev/null` mask
  symlinks under `/run/systemd/generator.early/` (older systemd used
  `/run/systemd/system/`), and `systemctl show -p LoadState --value`
  reports `masked`. It does not weaken the initrd Plymouth prompt.
- `systemd-pstore.service` archives `/sys/fs/pstore` records on boot
  under `/var/lib/systemd/pstore` and is enabled on this host.

## Install / uninstall / verify

- `install.sh` plans missing capture kargs, missing stock `rhgb`/`quiet`
  restores, and staged retired `plymouth.enable=0` deletions, then
  applies them in one bootloader transaction. Leaves other kargs alone.
  Skips the bootloader mutation call when staged kargs already match.
  Idempotent.
- `uninstall.sh` plans capture and retired removals plus stock
  `rhgb`/`quiet` restores, then applies them in one bootloader
  transaction. Skips the bootloader mutation call when staged kargs
  already match. Idempotent. Does not remove pstore records.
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
- `verify.sh` passes only when live and readable staged kargs have the
  capture set (8 base args plus 4 Plymouth masks), `plymouth.enable=0`
  is absent from live/staged kargs, the 4 shutdown Plymouth units report
  LoadState `masked` (or have a `/dev/null` mask symlink under
  `/run/systemd/generator.early/` or `/run/systemd/system/`), runtime
  pstore and lockup controls are active, and `systemd-pstore.service` is
  enabled. A staged-only match, live-not-yet-rebooted, or missing
  runtime mask is a fail (reboot required). If the bootloader tool
  cannot be read as the current user, staged checks are reported SKIP;
  run verify as root when staged proof is needed. If `systemctl` is not
  available, the `systemd-pstore.service` check is reported SKIP too.
- `verify.sh` does not itself trigger a shutdown or panic.

## Out of v1 unless the user asks

- A shutdown hook or ESP marker.
- Netconsole or serial-console setup.
- Permanent boot-console verbosity after diagnosis is complete.
- Automatic pstore log extraction tooling.
