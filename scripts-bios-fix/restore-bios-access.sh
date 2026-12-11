#!/usr/bin/env bash
# Interactive recovery for the Acer Insyde F2 BIOS Setup hang caused
# by hang-risk Linux EFI entries in NVRAM (Limine and systemd-boot).
# Lists NVRAM boot entries, highlights hang-risk entries only, and
# deletes the selected entry after explicit per-entry confirmation.
# Fedora GRUB2 + shim, GRUB, and Windows Boot Manager are never
# touched. Never deletes without a typed "yes".
#
# Run on the host, as root. From distrobox the script re-execs with
# distrobox-host-exec sudo.

set -euo pipefail

# =============================================================================
# CONFIGURATION
# =============================================================================

# Upgraded for elementary-coder: hang-risk matching covers Limine and
# systemd-boot (Omarchy Boot / Linux Boot Manager); protected
# Fedora/GRUB/Windows entries are never offered. Structure taken from
# the previous Limine-only script.

# --- Tools ---
# Verbose listing is required so path fragments (File(\EFI\...)) can
# match even when the NVRAM label is generic.
efibootmgr_executable_name="efibootmgr"
efibootmgr_verbose_flag="-v"

# --- Hang-risk NVRAM entries (case-insensitive match on the full
#     efibootmgr -v line: label plus File() path) ---
# Limine is live-tested on this chassis. systemd-boot is the same
# firmware class (Omarchy 4.6 writes \EFI\systemd\systemd-bootx64.efi
# with label "Omarchy Boot"; other distros use "Linux Boot Manager").
hang_risk_entry_name_fragments=(
	"limine"
	"systemd-boot"
	"linux boot manager"
	"omarchy boot"
	"omarchy"
)
hang_risk_loader_path_fragments=(
	'\EFI\limine\limine_x64.efi'
	'limine_x64.efi'
	'\EFI\systemd\systemd-bootx64.efi'
	'systemd-bootx64.efi'
	'\EFI\Linux\'
)

# --- Protected entries: never offer these for deletion, even if a
#     hang-risk fragment also matches ---
protected_entry_name_fragments=(
	"windows boot manager"
	"fedora"
	"grub"
)
protected_loader_path_fragments=(
	'\EFI\Microsoft\'
	'\EFI\fedora\'
	'grubx64.efi'
	'shimx64.efi'
	'bootmgfw.efi'
)

# --- Confirmation prompt ---
confirmation_required_text="yes"

# --- Post-recovery recreate (this chassis: NVMe ESP partition 1) ---
bootloader_esp_disk="/dev/nvme0n1"
bootloader_esp_partition="1"
limine_bootloader_label="Limine"
limine_esp_loader='\EFI\limine\limine_x64.efi'
systemd_boot_bootloader_label="Omarchy Boot"
systemd_boot_esp_loader='\EFI\systemd\systemd-bootx64.efi'

# --- Log prefix ---
restore_log_name="sf514-bios-restore"

# =============================================================================
# LOGGER
# =============================================================================

# Print an error line to stderr.
log_error() {
	local log_message="$1"
	echo "${restore_log_name}: ${log_message}" >&2
}

# Print an informational line to stdout.
log_info() {
	local log_message="$1"
	echo "${restore_log_name}: ${log_message}"
}

# =============================================================================
# ENTRY POINT
# =============================================================================

# List NVRAM entries, prompt for deletion of hang-risk entries, and
# print post-recovery BIOS Setup steps. Exits 0 on success.
main() {
	require_root
	path_reexec_on_host_if_container "$@"
	host_require_efibootmgr
	entries_list_all
	entries_prompt_delete_hang_risk
	instructions_print_post_recovery
}

# =============================================================================
# HOST / PATH HELPERS
# =============================================================================

# Re-exec on the host with sudo when running inside distrobox.
# Passes all original arguments through. Exits the child's status.
path_reexec_on_host_if_container() {
	if [[ -n "${DISTROBOX_ENTER_PATH:-}" ]] || [[ -f "/run/.containerenv" ]]; then
		# Inside a container: re-exec on the host as root.
		exec distrobox-host-exec sudo "$0" "$@"
	else
		# Already on the host: nothing to re-exec.
		:
	fi
}

# Verify the script is running as root. Exits 1 when not root.
require_root() {
	if [[ "${EUID}" -ne 0 ]]; then
		# Not root; NVRAM writes need elevated privileges.
		log_error "must run as root (sudo). NVRAM writes need elevated privileges."
		exit 1
	else
		# Running as root; proceed.
		:
	fi
}

# Verify efibootmgr is available. Exits 1 when missing.
host_require_efibootmgr() {
	if command -v "${efibootmgr_executable_name}" >/dev/null 2>&1; then
		# efibootmgr is on PATH; proceed.
		:
	else
		# efibootmgr is not installed; cannot manage NVRAM entries.
		log_error "efibootmgr not found on PATH. Install it and retry."
		exit 1
	fi
}

# =============================================================================
# ENTRY MATCHING
# =============================================================================

# Return 0 when entry_line contains any of the remaining arguments as
# a fixed, case-insensitive substring. Inputs: entry_line, then one or
# more fragments. Used by the protected and hang-risk matchers.
entry_line_contains_any_fragment() {
	local entry_line="$1"
	local current_fragment
	shift
	for current_fragment in "$@"; do
		if echo "${entry_line}" | grep -qiF "${current_fragment}"; then
			return 0  # this fragment matched the NVRAM line
		else
			# This fragment did not match; try the next one.
			:
		fi
	done
	return 1  # none of the fragments matched
}

# Return 0 when this efibootmgr -v line is Windows, Fedora, GRUB, or
# shim. Those entries do not hang F2 on this chassis and must never
# be deleted. Inputs: entry_line (full Boot#### verbose line).
entry_line_is_protected() {
	local entry_line="$1"
	if entry_line_contains_any_fragment \
		"${entry_line}" \
		"${protected_entry_name_fragments[@]}"; then
		return 0  # protected by label
	else
		if entry_line_contains_any_fragment \
			"${entry_line}" \
			"${protected_loader_path_fragments[@]}"; then
			return 0  # protected by loader path
		else
			return 1  # not a protected entry
		fi
	fi
}

# Return 0 when this efibootmgr -v line is a hang-risk Limine or
# systemd-boot entry and is not protected. Inputs: entry_line.
entry_line_is_hang_risk() {
	local entry_line="$1"
	if entry_line_is_protected "${entry_line}"; then
		return 1  # protected entries are never offered for deletion
	else
		if entry_line_contains_any_fragment \
			"${entry_line}" \
			"${hang_risk_entry_name_fragments[@]}"; then
			return 0  # hang-risk label (Limine / Omarchy Boot / Linux Boot Manager)
		else
			if entry_line_contains_any_fragment \
				"${entry_line}" \
				"${hang_risk_loader_path_fragments[@]}"; then
				return 0  # hang-risk loader path
			else
				return 1  # neither label nor path is hang-risk
			fi
		fi
	fi
}

# =============================================================================
# ENTRY LISTING AND DELETION
# =============================================================================

# Print all NVRAM boot entries with their Boot#### numbers, labels,
# and File() paths (verbose).
entries_list_all() {
	log_info "current NVRAM boot entries:"
	log_info "----"
	"${efibootmgr_executable_name}" "${efibootmgr_verbose_flag}" || true
	log_info "----"
}

# Offer to delete one NVRAM entry. Asks for typed confirmation.
# Inputs: entry_boot_number (4 hex digits), entry_line (full verbose
# Boot#### line shown to the user).
entry_offer_delete() {
	local entry_boot_number="$1"
	local entry_line="$2"
	local confirmation_input

	log_info "----"
	log_info "candidate: ${entry_line}"
	log_info "deleting this entry restores F2 BIOS Setup access on Acer Insyde firmware."
	printf "type '%s' to delete Boot%s, anything else to skip: " "${confirmation_required_text}" "${entry_boot_number}"
	read -r confirmation_input

	if [[ "${confirmation_input}" == "${confirmation_required_text}" ]]; then
		# User confirmed deletion; remove the NVRAM entry.
		if "${efibootmgr_executable_name}" --delete-bootnum --bootnum "${entry_boot_number}"; then
			# Deletion succeeded.
			log_info "deleted Boot${entry_boot_number}."
		else
			# Deletion failed; report and continue with other entries.
			log_error "failed to delete Boot${entry_boot_number}."
		fi
	else
		# User did not confirm; skip this entry.
		log_info "skipped Boot${entry_boot_number}."
	fi
}

# Prompt the user to delete each hang-risk entry. Asks for a typed
# "yes" before each efibootmgr --delete-bootnum call. Never deletes
# without confirmation. Never touches Fedora, GRUB, shim, or the
# Windows Boot Manager entry.
entries_prompt_delete_hang_risk() {
	local entry_line
	local entry_boot_number
	local deletion_count=0

	# Iterate over Boot#### lines and offer hang-risk entries only.
	while IFS= read -r entry_line; do
		if [[ "${entry_line}" =~ ^Boot([0-9A-Fa-f]{4}) ]]; then
			entry_boot_number="${BASH_REMATCH[1]}"
			if entry_line_is_hang_risk "${entry_line}"; then
				# Hang-risk entry found; offer to delete it.
				entry_offer_delete "${entry_boot_number}" "${entry_line}"
				deletion_count=$((deletion_count + 1))
			else
				# Protected or unrelated entry; leave it alone.
				:
			fi
		else
			# Not a Boot#### line; skip.
			:
		fi
	done < <("${efibootmgr_executable_name}" "${efibootmgr_verbose_flag}" 2>/dev/null || true)

	if [[ "${deletion_count}" -eq 0 ]]; then
		# No hang-risk entries found; nothing to delete.
		log_info "no hang-risk EFI entries (Limine or systemd-boot) found in NVRAM. Nothing to delete."
	else
		# At least one hang-risk entry was offered for deletion.
		log_info "processed ${deletion_count} hang-risk entry/entries."
	fi
}

# =============================================================================
# POST-RECOVERY INSTRUCTIONS
# =============================================================================

# Print the BIOS Setup steps to run after F2 works again, and the
# efibootmgr commands to re-create Limine or Omarchy 4.6 systemd-boot.
instructions_print_post_recovery() {
	log_info "===="
	log_info "post-recovery steps (run these after F2 enters BIOS Setup again):"
	log_info "  1. set a supervisor password (required to unlock Secure Boot options on Acer)"
	log_info "  2. enable Secure Boot (the trusted-file menu is greyed out while it is off)"
	log_info "  3. 'Select an UEFI file as trusted for executing' on the loader only:"
	log_info "       Limine:        ${limine_esp_loader}"
	log_info "       systemd-boot:  ${systemd_boot_esp_loader}"
	log_info "     do not trust a file under EFI\\Linux\\ (UKIs change on every kernel rebuild)"
	log_info "  4. set Secure Boot: Disabled again (Omarchy 4.6 daily boot is unsigned UKIs)"
	log_info "  5. re-add the bootloader entry for the loader you use:"
	log_info "     Limine:"
	log_info "       sudo efibootmgr --create \\"
	log_info "         --disk ${bootloader_esp_disk} --part ${bootloader_esp_partition} \\"
	log_info "         --label '${limine_bootloader_label}' \\"
	log_info "         --loader '${limine_esp_loader}'"
	log_info "     Omarchy 4.6 systemd-boot:"
	log_info "       sudo efibootmgr --create \\"
	log_info "         --disk ${bootloader_esp_disk} --part ${bootloader_esp_partition} \\"
	log_info "         --label '${systemd_boot_bootloader_label}' \\"
	log_info "         --loader '${systemd_boot_esp_loader}'"
	log_info "===="
	log_info "tip: Limine menu key S, or systemd-boot 'Reboot into firmware', may reach Setup without F2."
	log_info "systemd-boot's firmware reboot also hung on Acer Swift Go SFG16-72; treat it as a try-first."
}

# =============================================================================
# SCRIPT ENTRY
# =============================================================================

main "$@"
