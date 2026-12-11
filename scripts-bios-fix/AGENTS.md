# Agent instructions — BIOS Setup access fix

Load-bearing rules for `scripts-bios-fix/`. Breaking these will
leave the user without a way to enter BIOS Setup on this Acer
Insyde firmware.

User-facing steps: `scripts-bios-fix/README.md`. Repo-wide
layering: root `AGENTS.md`. Chassis index: root `README.md`.

## Do not

- Delete Fedora, GRUB, or Windows Boot Manager entries. The hang
  is Limine and systemd-boot (Omarchy Boot / Linux Boot Manager)
  NVRAM entries. Fedora Silverblue (GRUB2 + shim) works with
  Secure Boot on this chassis. The scripts must never delete
  Fedora, GRUB, or Windows.
- Try to patch Limine or systemd-boot. This is an Acer Insyde
  firmware bug. Removing the hang-risk NVRAM entry is the only
  userspace recovery.
- Auto-delete boot entries without explicit per-entry confirmation.
  Deleting the wrong entry (e.g. Windows Boot Manager) can make
  the situation worse.
- Delete the `Windows Boot Manager` NVRAM entry or
  `\EFI\Microsoft\Boot\bootmgfw.efi`. The firmware's special-case
  code for Windows Boot Manager may keep the setup path alive.
- Tell the user to leave firmware Secure Boot on after the
  whitelist, or to trust a UKI under `EFI/Linux/`. Daily Omarchy
  4.6 boots unsigned UKIs. Official enrollment needs Setup Mode,
  which this Insyde firmware has not been shown to allow while
  remaining bootable ([omarchy#21770](https://github.com/omacom/omarchy/issues/21770)).
- Touch `scripts-audio-fix/`, `scripts-fingerprint-fix/`,
  `scripts-igpu-fix/`, `ucm2/`, `systemd/`, `fingerprint/`, or
  `udev/`.
- Copy anything into `/usr`. This fix installs no payload.
- Run `sudo ./scripts-bios-fix/restore-bios-access.sh` on this
  machine unless the user asks.

## Hardware

- BIOS is Insyde Corp V1.11 on board Carlsberg_KL. The firmware
  hangs on the Acer logo when F2 is pressed and a hang-risk Linux
  EFI entry exists in NVRAM. F12 boot menu and `systemctl reboot
  --firmware-setup` may also hang.
- Hang-risk loaders: Limine (`\EFI\limine\limine_x64.efi`);
  systemd-boot (`\EFI\systemd\systemd-bootx64.efi`, labels
  **Omarchy Boot** on Omarchy 4.6 and **Linux Boot Manager**
  elsewhere). Limine is live-tested on this chassis. systemd-boot
  is the same firmware class (Swift Go SFG16-72) and is what a
  4.6 install writes; it is not live-tested here.
- Fedora Silverblue 44 with GRUB2 + shim and Secure Boot works
  fine on this chassis.
- After deleting the hang-risk entry, F2 works again. The user
  must then set a supervisor password, enable Secure Boot long
  enough to use "Select an UEFI file as trusted for executing" on
  the **loader** path, set Secure Boot Disabled again, and re-add
  the entry with `efibootmgr --create`.

## Recovery flow

- `restore-bios-access.sh` is interactive. It lists NVRAM entries,
  highlights hang-risk entries (Limine and systemd-boot / Omarchy
  Boot / Linux Boot Manager), and asks for confirmation before
  each `efibootmgr --delete-bootnum`. It never deletes without a
  typed `yes`. It never touches Fedora, GRUB, or Windows entries.
- `verify.sh` needs no root. It reports hang-risk entry status,
  Windows Boot Manager presence, and prints the in-menu Firmware
  Setup reminder (Limine `S`, systemd-boot "Reboot into firmware").
  It does not mutate anything. Entries still present after a
  whitelist are FAIL; F2 working is the real check.
- Host, not the container: `restore-bios-access.sh` re-execs via
  `distrobox-host-exec sudo`. `verify.sh` re-execs as the same user.

## Out of v1 unless the user asks

- A systemd unit that watches for new hang-risk EFI entries and warns.
- An install.sh/uninstall.sh pair (this fix has no persistent
  payload).
- A UEFI variable write to disable the F2 hang path (not possible
  from userspace).
- Extending restore/verify to Fedora/GRUB entries. Those do not
  hang F2 on this chassis.
