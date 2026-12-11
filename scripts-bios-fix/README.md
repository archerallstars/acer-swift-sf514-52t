# BIOS Setup access — Insyde firmware hang (Limine and systemd-boot)

Back to the [chassis README](../README.md).

Workaround and recovery for an **Acer Insyde firmware bug**: when an
untrusted Linux EFI boot entry exists in NVRAM, pressing **F2** (BIOS
Setup) hangs forever on the Acer logo. The boot menu key (F12) and
`systemctl reboot --firmware-setup` may also hang.

This is an Acer Insyde firmware bug. Fedora Silverblue (GRUB2 + shim)
works fine with Secure Boot on this chassis. The hang is triggered by
**Limine** entries and by **systemd-boot** entries (Omarchy 4.6
**Omarchy Boot** / standard **Linux Boot Manager**).

| | |
| --- | --- |
| Machine | Acer Swift SF514-52T |
| BIOS | Insyde Corp V1.11 |
| Bootloader | Limine (older Omarchy) or systemd-boot (Omarchy 4.6) |
| Symptom | F2 hangs on Acer logo; BIOS Setup unreachable |
| Root cause | Acer Insyde firmware — untrusted Linux EFI entry in NVRAM |

```
scripts-bios-fix/restore-bios-access.sh  interactive recovery (delete hang-risk EFI entries)
scripts-bios-fix/verify.sh               check NVRAM hang-risk entries and Windows Boot Manager
```

No system payload is installed. This fix is documentation plus an
optional recovery tool. Nothing is copied into `/usr`, `/etc`, or `/var`.

## The problem

On Acer laptops with Insyde firmware, the BIOS Setup path (F2) hangs
when a Linux EFI boot entry is present in NVRAM and has not been
marked trusted. Acer's UEFI special-cases Windows Boot Manager and
breaks on Limine and systemd-boot entries. Fedora Silverblue (GRUB2
+ Microsoft-signed shim) works fine with Secure Boot on this chassis.

This chassis (Insyde V1.11): Limine hang is live-tested. systemd-boot
is the same firmware class, proven on other Acer Insyde machines, and
is what Omarchy 4.6 writes (`\EFI\systemd\systemd-bootx64.efi`, label
**Omarchy Boot**). systemd-boot has not been live-tested on this
SF514-52T.

Reports on Acer + Limine (2025–2026):

| Source | Date | Bootloader |
| --- | --- | --- |
| [CachyOS forum](https://discuss.cachyos.org/t/couldnt-boot-into-uefi-firmware-for-some-reason/14071) | Aug 2025 | Limine |
| [CachyOS forum](https://discuss.cachyos.org/t/no-bios-access-after-cachyos-install/32156) | Jun 2026 | Limine |
| [Acer Community](https://community.acer.com/en/discussion/727197) | Jul 2025 | Limine |

Reports on Acer + systemd-boot (same firmware class):

| Source | Date | Bootloader |
| --- | --- | --- |
| [Arch BBS SOLVED](https://bbs.archlinux.org/viewtopic.php?id=300026) | Oct 2024 | systemd-boot |
| [Arch Wiki: Acer Swift Go SFG16-72](https://wiki.archlinux.org/title/Acer_Swift_Go_SFG16-72) | Dec 2025 | systemd-boot |

**Not fixed.** Acer has not released a firmware update for this
chassis (V1.11 is the last BIOS). The bug is Acer's.

## Workarounds (ranked)

### 1. Delete the hang-risk EFI entry with `efibootmgr` (proven)

Once the Limine or systemd-boot entry is deleted, F2 BIOS Access is
restored immediately. Then whitelist the loader in firmware and
re-add the bootloader:

```bash
# Find the hang-risk entry (Limine, Omarchy Boot, Linux Boot Manager)
efibootmgr -v

# Delete it (replace 000X with your entry number)
efibootmgr --delete-bootnum --bootnum 000X
# Reboot → F2 now works
```

Or use the interactive helper (offers Limine and systemd-boot
entries only; never Fedora, GRUB, or Windows):

```bash
sudo ./scripts-bios-fix/restore-bios-access.sh
```

Then inside BIOS Setup:

1. Set a **supervisor password** (required to unlock Secure Boot
   options on Acer).
2. Enable **Secure Boot** (the trusted-file menu is greyed out
   while Secure Boot is off).
3. Use **"Select an UEFI file as trusted for executing"** → select
   **only** the stable loader:
   - Limine: `\EFI\limine\limine_x64.efi`
   - systemd-boot / Omarchy 4.6: `\EFI\systemd\systemd-bootx64.efi`
   Do **not** trust a file under `EFI\Linux\` (UKIs change on every
   kernel rebuild).
4. Set **Secure Boot: Disabled** again. Omarchy 4.6 still boots
   unsigned UKIs; firmware Secure Boot left on will refuse them.
   Official Omarchy Secure Boot enrollment is a separate path
   (see [Secure Boot](#secure-boot) below).
5. Re-add the bootloader entry:

Limine:

```bash
sudo efibootmgr --create \
  --disk /dev/nvme0n1 --part 1 \
  --label "Limine" \
  --loader '\EFI\limine\limine_x64.efi'
```

Omarchy 4.6 systemd-boot:

```bash
sudo efibootmgr --create \
  --disk /dev/nvme0n1 --part 1 \
  --label "Omarchy Boot" \
  --loader '\EFI\systemd\systemd-bootx64.efi'
```

### 2. In-menu Firmware Setup

- **Limine:** press **S** (`S Firmware Setup` in the menu header).
  One user reported it takes ~5 minutes on Acer firmware; it works.
- **systemd-boot:** "Reboot into firmware" in the menu. This also
  hung on Swift Go SFG16-72, so treat it as a try-first, not a
  guarantee.

### 3. `systemctl reboot --firmware-setup`

Works on some Acer models; hangs on others. Worth trying first.

### 4. Keep Windows Boot Manager entry intact

Even if you wipe Windows, **keep** the `Windows Boot Manager` EFI
NVRAM entry and `\EFI\Microsoft\Boot\bootmgfw.efi` on the ESP. The
firmware's special-case code for Windows Boot Manager may be what
keeps the setup path alive.

### 5. Physical fallback

Remove the NVMe SSD → boot (BIOS is accessible with no Linux boot
entries) → reinsert SSD. Last resort.

## Verify

```bash
./scripts-bios-fix/verify.sh
```

Reports hang-risk NVRAM entries (Limine and systemd-boot), Windows
Boot Manager presence, and the in-menu Firmware Setup reminder.
Needs no root. Entries still present after a successful whitelist
are reported as FAIL: the script cannot see the firmware
trusted-file list. F2 working is the real check.

## Does this survive Omarchy updates?

**Yes**, when you whitelist the **loader path** (not a UKI):

| Component | Survives? | Why |
| --- | --- | --- |
| This recovery tool | ✅ | Lives in this repo, not Omarchy |
| Firmware whitelist of the loader `.efi` | ✅ | Firmware setting, not OS state |
| Loader path (`limine_x64.efi` or `systemd-bootx64.efi`) | ✅ | Omarchy replaces the binary in-place |
| NVRAM entry | ⚠️ | Not re-created on weekly updates; install / `omarchy-boot-switch` / reinstall may create it |

The firmware whitelist ("Select an UEFI file as trusted for
executing") is **path-based** on this Insyde. Once the loader path
is marked trusted, F2 works even when that NVRAM entry is present.
Omarchy updates replace the binary at the same path, so the
whitelist stays valid.

Omarchy does **not** re-create the NVRAM entry on `omarchy-update`
or `pacman -Syu`. `omarchy-boot-switch` (Limine → systemd-boot) and
a fresh 4.6 install **do** create `\EFI\systemd\systemd-bootx64.efi`.
That is a new path: whitelist it once. Trusting a UKI under
`EFI\Linux\` would break on the next kernel rebuild.

This fix has no `install.sh`/`uninstall.sh` because it installs no
persistent payload. The firmware whitelist is manual BIOS work that
cannot be scripted from Linux.

## Secure Boot

The F2 whitelist and Omarchy's cryptographic Secure Boot are
different mechanisms:

| Mechanism | Purpose | Type | Survives binary update? |
| --- | --- | --- | --- |
| This fix (firmware whitelist) | Fixes F2 hang on Acer Insyde | Path-based | ✅ Yes |
| Omarchy 4.6 Secure Boot (`omarchy boot secure enable`) | Boot chain + kernel lockdown | Signature-based (Omarchy CA in `db`) | Needs Setup Mode enrollment |

**On this Acer, official Omarchy 4.6 Secure Boot enrollment does not
complete.** The guided flow needs firmware Setup Mode (keys
cleared) while Omarchy still boots. Acer Insyde only unlocks
"Erase all Secure Boot Settings" with Secure Boot **Enabled**;
erase leaves Secure Boot on; every loader then hits Security Boot
Fail; turning Secure Boot off restores the Acer factory keys
(`PK` = Acer Root CA). Same class as
[omarchy#21770](https://github.com/omacom/omarchy/issues/21770)
(Nitro, InsydeH2O; 4.7.0 milestone, no due date).

**Order of operations on this Acer (F2 access, daily boot):**

1. Delete the hang-risk NVRAM entry (`restore-bios-access.sh`).
2. Enter BIOS Setup (F2 now works).
3. Set a **supervisor password**.
4. Enable Secure Boot long enough to use **"Select an UEFI file as
   trusted for executing"** on the loader path above.
5. Set **Secure Boot: Disabled** for daily Omarchy 4.6.
6. Re-add the NVRAM entry with `efibootmgr --create`.

After step 4, F2 works even with the Linux entry present. Leave
firmware Secure Boot off until Omarchy ships a **Microsoft-signed
shim** (roadmap in
[docs/secure-boot.md](https://github.com/omacom/omarchy/blob/quattro/docs/secure-boot.md);
DHH on the 4.6 notes: "submitting our shim to Microsoft for signing
shortly"). That shim is what would boot with factory Acer+Microsoft
keys and skip Setup Mode. There is no public ship date: the 4.7.0
milestone has no due date, and
[omarchy#21770](https://github.com/omacom/omarchy/issues/21770) is
Insyde Setup Mode compatibility, not the shim package.

Do not run `sbctl sign` on Omarchy 4.6's loader or kernel. 4.6
ships them already signed; extra signatures fail
`omarchy boot secure status`.
