#!/usr/bin/env bash
# Check NVRAM boot-entry status on this Acer Insyde laptop and warn
# when the F2 BIOS Setup hang risk is present (Limine or
# systemd-boot entries). Also checks whether the Windows Boot
# Manager entry is intact (recommended on Acer). Needs no root.
# Pass nothing.

set -euo pipefail

# =============================================================================
# CONFIGURATION
# =============================================================================

# Upgraded for elementary-coder: hang-risk matching covers Limine and
# systemd-boot (Omarchy Boot / Linux Boot Manager); Fedora/GRUB/Windows
# are ignored. Structure taken from the previous Limine-only script.

# --- Tools ---
# Verbose listing is required so path fragments (File(\EFI\...)) can
# match even when the NVRAM label is generic.
efibootmgr_executable_name="efibootmgr"
efibootmgr_verbose_flag="-v"

# --- Hang-risk NVRAM entries (case-insensitive match on the full
#     efibootmgr -v line: label plus File() path) ---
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

# --- Protected entries: never counted as hang-risk ---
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

# --- Windows Boot Manager (NVRAM label and ESP file) ---
windows_entry_name_fragment="Windows Boot Manager"
windows_boot_manager_relative_path="EFI/Microsoft/Boot/bootmgfw.efi"
esp_candidate_mount_points=("/boot" "/boot/efi" "/efi")

# --- In-menu Firmware Setup reminders ---
limine_firmware_setup_key="S"
systemd_boot_firmware_setup_label="Reboot into firmware"

# --- Log prefix ---
verify_log_name="sf514-bios-verify"

# =============================================================================
# LOGGER AND CHECK COUNTERS
# =============================================================================

check_pass_count=0
check_fail_count=0
check_skip_count=0
efibootmgr_output_text=""
hang_risk_entry_count=0
windows_entry_present=0

# Print an error line to stderr.
log_error() {
	local log_message="$1"
	echo "${verify_log_name}: ${log_message}" >&2
}

# Print an informational line to stdout.
log_info() {
	local log_message="$1"
	echo "${verify_log_name}: ${log_message}"
}

# =============================================================================
# ENTRY POINT
# =============================================================================

# Run NVRAM entry checks and print the Firmware Setup reminders.
# Exits 0 when no F2-hang risk is present, 1 otherwise.
main() {
	path_reexec_on_host_if_container "$@"
	host_read_efibootmgr_output
	check_hang_risk_entries_present
	check_windows_boot_manager_entry_present
	check_windows_boot_manager_file_present
	report_firmware_setup_escape_hatch
	report_summarize
}

# =============================================================================
# REPORT HELPERS
# =============================================================================

# Record a failed check. Inputs: check_name, check_detail.
report_fail() {
	local check_name="$1"
	local check_detail="$2"
	check_fail_count=$((check_fail_count + 1))
	log_error "FAIL  ${check_name}: ${check_detail}"
}

# Record a passed check. Inputs: check_name, check_detail.
report_pass() {
	local check_name="$1"
	local check_detail="$2"
	check_pass_count=$((check_pass_count + 1))
	log_info "PASS  ${check_name}: ${check_detail}"
}

# Record a skipped check. Inputs: check_name, check_detail.
report_skip() {
	local check_name="$1"
	local check_detail="$2"
	check_skip_count=$((check_skip_count + 1))
	log_info "SKIP  ${check_name}: ${check_detail}"
}

# Print Firmware Setup escape-hatch reminders for both loaders
# (always shown). systemd-boot's reboot also hung on Swift Go
# SFG16-72, so it is a try-first, not a guarantee.
report_firmware_setup_escape_hatch() {
	log_info "INFO  limine-escape-hatch: press '${limine_firmware_setup_key}' in the Limine menu to enter Firmware Setup"
	log_info "INFO  systemd-boot-escape-hatch: '${systemd_boot_firmware_setup_label}' in the systemd-boot menu (may also hang on Acer Insyde)"
	log_info "INFO  whitelist-note: a hang-risk entry still present after a firmware whitelist is reported as FAIL; F2 working is the real check"
}

# Print totals and exit 1 when any required check failed.
report_summarize() {
	log_info "----"
	log_info "pass=${check_pass_count} fail=${check_fail_count} skip=${check_skip_count}"
	if [[ "${check_fail_count}" -gt 0 ]]; then
		# F2-hang risk is present or Windows Boot Manager is missing.
		return 1
	else
		# All required checks passed; no F2-hang risk detected.
		return 0
	fi
}

# =============================================================================
# HOST / PATH HELPERS
# =============================================================================

# Re-exec on the host when running inside distrobox. Passes all
# original arguments through. Exits the child's status.
path_reexec_on_host_if_container() {
	if [[ -n "${DISTROBOX_ENTER_PATH:-}" ]] || [[ -f "/run/.containerenv" ]]; then
		# Inside a container: re-exec on the host as the same user.
		exec distrobox-host-exec "$0" "$@"
	else
		# Already on the host: nothing to re-exec.
		:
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
# shim. Those entries do not hang F2 on this chassis. Inputs:
# entry_line (full Boot#### verbose line).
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
		return 1  # protected entries are never counted as hang-risk
	else
		if entry_line_contains_any_fragment \
			"${entry_line}" \
			"${hang_risk_entry_name_fragments[@]}"; then
			return 0  # hang-risk label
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
# NVRAM CHECKS
# =============================================================================

# Read verbose efibootmgr output into a global. Skips checks when the
# tool is missing or unreadable.
host_read_efibootmgr_output() {
	if command -v "${efibootmgr_executable_name}" >/dev/null 2>&1; then
		# efibootmgr is available; capture verbose output for later checks.
		efibootmgr_output_text="$("${efibootmgr_executable_name}" "${efibootmgr_verbose_flag}" 2>/dev/null || true)"
	else
		# efibootmgr is not on PATH; leave the output empty.
		efibootmgr_output_text=""
	fi
}

# Count hang-risk boot entries in NVRAM. A non-zero count means the
# F2 hang risk is present on Acer Insyde firmware. Fedora GRUB2 +
# shim and Windows Boot Manager are ignored.
check_hang_risk_entries_present() {
	if [[ -z "${efibootmgr_output_text}" ]]; then
		# No efibootmgr output; cannot evaluate NVRAM entries.
		report_skip "hang-risk-entries" "efibootmgr not available or unreadable"
		return 0  # skipped, not a fail
	fi

	local entry_line
	hang_risk_entry_count=0

	# Iterate over Boot#### lines and match hang-risk Limine /
	# systemd-boot entries only.
	while IFS= read -r entry_line; do
		if [[ "${entry_line}" =~ ^Boot[0-9A-Fa-f]{4} ]]; then
			if entry_line_is_hang_risk "${entry_line}"; then
				# This entry is a hang-risk bootloader entry.
				hang_risk_entry_count=$((hang_risk_entry_count + 1))
				log_info "INFO  hang-risk-entry: ${entry_line}"
			else
				# Protected or unrelated entry; skip silently.
				:
			fi
		else
			# Not a Boot#### line; skip.
			:
		fi
	done <<< "${efibootmgr_output_text}"

	if [[ "${hang_risk_entry_count}" -gt 0 ]]; then
		# Hang-risk EFI entries exist: F2 hang risk is present on Acer Insyde.
		report_fail "hang-risk-entries" "${hang_risk_entry_count} Limine/systemd-boot EFI entry/entries in NVRAM (F2 hang risk on Acer Insyde)"
		return 0
	else
		# No hang-risk entries found: F2 hang risk is not present.
		report_pass "hang-risk-entries" "no Limine or systemd-boot EFI entries in NVRAM"
		return 0
	fi
}

# Check whether the Windows Boot Manager entry is present in NVRAM.
# Acer Insyde firmware special-cases this entry; keeping it is
# recommended even when Windows is not installed.
check_windows_boot_manager_entry_present() {
	if [[ -z "${efibootmgr_output_text}" ]]; then
		# No efibootmgr output; cannot evaluate NVRAM entries.
		report_skip "windows-boot-manager-entry" "efibootmgr not available or unreadable"
		return 0  # skipped, not a fail
	fi

	if echo "${efibootmgr_output_text}" | grep -qi "${windows_entry_name_fragment}"; then
		# Windows Boot Manager entry is present; recommended state.
		windows_entry_present=1
		report_pass "windows-boot-manager-entry" "present in NVRAM (recommended on Acer Insyde)"
		return 0
	else
		# Windows Boot Manager entry is missing; may worsen the F2 hang.
		windows_entry_present=0
		report_fail "windows-boot-manager-entry" "missing from NVRAM (recommended to keep on Acer Insyde)"
		return 0
	fi
}

# Check whether the Windows Boot Manager EFI file exists on the ESP.
# Keeping this file is recommended even when Windows is not installed.
check_windows_boot_manager_file_present() {
	local candidate_mount_point
	local candidate_file_path
	local file_found=0

	for candidate_mount_point in "${esp_candidate_mount_points[@]}"; do
		candidate_file_path="${candidate_mount_point}/${windows_boot_manager_relative_path}"
		if [[ -f "${candidate_file_path}" ]]; then
			# Found the Windows Boot Manager file on this ESP mount.
			file_found=1
			break
		else
			# Not on this mount point; try the next candidate.
			:
		fi
	done

	if [[ "${file_found}" -eq 1 ]]; then
		# Windows Boot Manager file exists on the ESP; recommended state.
		report_pass "windows-boot-manager-file" "found at ${candidate_file_path}"
		return 0
	else
		# Windows Boot Manager file is missing from all candidate ESPs.
		report_fail "windows-boot-manager-file" "${windows_boot_manager_relative_path} not found on any ESP mount"
		return 0
	fi
}

# =============================================================================
# SCRIPT ENTRY
# =============================================================================

main "$@"
