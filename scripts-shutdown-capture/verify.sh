#!/usr/bin/env bash
# Check that the shutdown-capture kernel arguments (including the
# shutdown-Plymouth masks) are staged and live, that the retired
# plymouth.enable=0 argument is gone, that the shutdown Plymouth units
# are masked at runtime, and that the EFI pstore and lockup-panic
# runtime controls are active. Plumbing needs no root. Staged
# bootloader kargs are checked when rpm-ostree or grubby can be read.

set -euo pipefail

# =============================================================================
# CONFIGURATION
# =============================================================================

# --- Kernel arguments added by this diagnostic layer ---
capture_kernel_arguments=(
	"systemd.show_status=1"
	"systemd.log_target=console"
	"systemd.log_level=info"
	"ignore_loglevel"
	"printk.always_kmsg_dump=Y"
	"efi_pstore.pstore_disable=N"
	"nmi_watchdog=1,panic"
	"softlockup_panic=1"
	"systemd.mask=plymouth-poweroff.service"
	"systemd.mask=plymouth-reboot.service"
	"systemd.mask=plymouth-halt.service"
	"systemd.mask=plymouth-kexec.service"
)

# --- Kernel arguments retired from older capture deployments ---
retired_capture_kernel_arguments=(
	"plymouth.enable=0"
)

# --- Shutdown Plymouth units masked at runtime by systemd.mask= ---
plymouth_shutdown_unit_names=(
	"plymouth-poweroff.service"
	"plymouth-reboot.service"
	"plymouth-halt.service"
	"plymouth-kexec.service"
)
systemd_early_generator_directory="/run/systemd/generator.early"
systemd_runtime_unit_directory="/run/systemd/system"

# --- Live vs staged kargs ---
proc_cmdline_path="/proc/cmdline"
ostree_root_directory="/ostree"

# --- Bootloader backends (immutable ostree vs mutable Fedora) ---
bootloader_backend_rpm_ostree_name="rpm-ostree"
bootloader_backend_grubby_name="grubby"
rpm_ostree_executable_name="rpm-ostree"
grubby_executable_name="grubby"

# --- Runtime capture state ---
pstore_backend_parameter_path="/sys/module/pstore/parameters/backend"
efi_pstore_disable_parameter_path="/sys/module/efi_pstore/parameters/pstore_disable"
printk_always_kmsg_dump_parameter_path="/sys/module/printk/parameters/always_kmsg_dump"
hardlockup_panic_sysctl_path="/proc/sys/kernel/hardlockup_panic"
softlockup_panic_sysctl_path="/proc/sys/kernel/softlockup_panic"
nmi_watchdog_sysctl_path="/proc/sys/kernel/nmi_watchdog"
systemd_pstore_unit_name="systemd-pstore.service"

# --- Log prefix ---
verify_log_name="sf514-shutdown-capture-verify"

# =============================================================================
# LOGGER AND CHECK COUNTERS
# =============================================================================

check_pass_count=0
check_fail_count=0
check_skip_count=0
bootloader_backend_name=""
live_kernel_arguments_text=""
staged_kernel_arguments_text=""
staged_kernel_arguments_readable=0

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

# Run live, staged, and runtime capture checks. Exits 0 only when
# every required check passed.
main() {
	path_reexec_on_host_if_container "$@"
	host_detect_bootloader_backend
	host_read_live_kernel_arguments
	host_try_read_staged_kernel_arguments
	check_live_capture_kernel_arguments
	check_live_retired_capture_arguments_absent
	check_staged_capture_kernel_arguments
	check_staged_retired_capture_arguments_absent
	check_plymouth_shutdown_units_masked
	check_runtime_parameter_equals \
		"pstore-backend" \
		"${pstore_backend_parameter_path}" \
		"efi_pstore"
	check_runtime_parameter_equals \
		"efi-pstore-enabled" \
		"${efi_pstore_disable_parameter_path}" \
		"N"
	check_runtime_parameter_equals \
		"always-kmsg-dump" \
		"${printk_always_kmsg_dump_parameter_path}" \
		"Y"
	check_runtime_parameter_equals \
		"hardlockup-panic" \
		"${hardlockup_panic_sysctl_path}" \
		"1"
	check_runtime_parameter_equals \
		"softlockup-panic" \
		"${softlockup_panic_sysctl_path}" \
		"1"
	check_runtime_parameter_equals \
		"nmi-watchdog" \
		"${nmi_watchdog_sysctl_path}" \
		"1"
	check_systemd_pstore_unit_enabled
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

# Print totals and exit 1 when any required check failed.
report_summarize() {
	log_info "Summary: ${check_pass_count} passed, ${check_fail_count} failed, ${check_skip_count} skipped"
	if [[ "${check_fail_count}" -ne 0 ]]; then
		exit 1
	else
		exit 0  # every required check passed
	fi
}

# =============================================================================
# FILE I/O QUEUE
# =============================================================================

# Parallel arrays for pending local filesystem jobs. Kind read-text
# loads the source path into file_io_last_read_text.
file_io_job_source_paths=()
file_io_job_destination_paths=()
file_io_job_kinds=()
file_io_last_read_text=""

# Run one queued filesystem job.
# read-text stores the file contents in file_io_last_read_text.
# Inputs: source_path, destination_path, job_kind.
file_io_queue_apply_one_job() {
	local source_path="$1"
	local destination_path="$2"
	local job_kind="$3"
	if [[ "${job_kind}" == "read-text" ]]; then
		if [[ "${source_path}" != "${destination_path}" ]]; then
			log_error "read-text source and destination must be the same path"
			exit 1
		elif [[ -r "${source_path}" ]]; then
			file_io_last_read_text="$(<"${source_path}")"
		else
			log_error "Cannot read ${source_path}"
			exit 1
		fi
	else
		log_error "Unknown file I/O job kind ${job_kind}"
		exit 1
	fi
}

# Apply every queued job in order, then clear the arrays.
file_io_queue_drain() {
	local job_index
	if [[ "${#file_io_job_kinds[@]}" -eq 0 ]]; then
		return 0  # nothing queued
	else
		for job_index in "${!file_io_job_kinds[@]}"; do
			file_io_queue_apply_one_job \
				"${file_io_job_source_paths[job_index]}" \
				"${file_io_job_destination_paths[job_index]}" \
				"${file_io_job_kinds[job_index]}"
		done
		file_io_job_source_paths=()
		file_io_job_destination_paths=()
		file_io_job_kinds=()
		return 0  # queue emptied
	fi
}

# Append one filesystem job.
# Inputs: source_path, destination_path, job_kind.
file_io_queue_enqueue() {
	local source_path="$1"
	local destination_path="$2"
	local job_kind="$3"
	file_io_job_source_paths+=("${source_path}")
	file_io_job_destination_paths+=("${destination_path}")
	file_io_job_kinds+=("${job_kind}")
}

# =============================================================================
# KERNEL ARGUMENT TOKENS
# =============================================================================

# Return 0 when kernel_argument_text contains kernel_argument_token
# as a whole space-separated word.
# Inputs: kernel_argument_text, kernel_argument_token.
karg_text_contains_token() {
	local kernel_argument_text="$1"
	local kernel_argument_token="$2"
	local padded_kernel_argument_text=" ${kernel_argument_text} "
	if [[ "${padded_kernel_argument_text}" == *" ${kernel_argument_token} "* ]]; then
		return 0  # token is present as a whole word
	else
		return 1  # token is absent
	fi
}

# =============================================================================
# BOOTLOADER (rpm-ostree or grubby)
# =============================================================================

# Choose rpm-ostree when /ostree exists and the tool is installed,
# otherwise grubby. Exits 1 when neither backend is available.
# Sets bootloader_backend_name.
host_detect_bootloader_backend() {
	if [[ -d "${ostree_root_directory}" ]] && command -v "${rpm_ostree_executable_name}" >/dev/null 2>&1; then
		bootloader_backend_name="${bootloader_backend_rpm_ostree_name}"
		log_info "Bootloader backend: ${bootloader_backend_name} (immutable ostree)."
		return 0  # ostree host
	else
		if command -v "${grubby_executable_name}" >/dev/null 2>&1; then
			bootloader_backend_name="${bootloader_backend_grubby_name}"
			log_info "Bootloader backend: ${bootloader_backend_name} (mutable Fedora)."
			return 0  # grubby host
		else
			log_error "Need ${rpm_ostree_executable_name} on ostree or ${grubby_executable_name} on a mutable Fedora root."
			exit 1
		fi
	fi
}

# Read DEFAULT kernel args from grubby --info. Sets
# staged_kernel_arguments_text from the first args= or options= line.
host_read_grubby_default_arguments() {
	local grubby_info_text
	local info_line
	local parsed_arguments=""
	if grubby_info_text="$("${grubby_executable_name}" --info=DEFAULT)"; then
		:
	else
		return 1  # grubby --info=DEFAULT failed
	fi
	while IFS= read -r info_line; do
		if [[ "${info_line}" == args=* ]]; then
			if [[ -z "${parsed_arguments}" ]]; then
				parsed_arguments="${info_line#args=}"
			else
				:
			fi
		elif [[ "${info_line}" == options=* ]]; then
			if [[ -z "${parsed_arguments}" ]]; then
				parsed_arguments="${info_line#options=}"
			else
				:
			fi
		else
			:
		fi
	done <<< "${grubby_info_text}"
	parsed_arguments="${parsed_arguments#\"}"
	parsed_arguments="${parsed_arguments%\"}"
	staged_kernel_arguments_text="${parsed_arguments}"
	return 0  # DEFAULT args parsed
}

# Load /proc/cmdline into live_kernel_arguments_text through the
# file I/O queue.
host_read_live_kernel_arguments() {
	file_io_queue_enqueue \
		"${proc_cmdline_path}" \
		"${proc_cmdline_path}" \
		"read-text"
	file_io_queue_drain
	live_kernel_arguments_text="${file_io_last_read_text}"
}

# Load staged kernel arguments when the bootloader tool is readable
# without root. Sets staged_kernel_arguments_readable to 1 on
# success. Does not exit when the tool fails (verify is unprivileged).
host_try_read_staged_kernel_arguments() {
	if [[ "${bootloader_backend_name}" == "${bootloader_backend_rpm_ostree_name}" ]]; then
		if staged_kernel_arguments_text="$("${rpm_ostree_executable_name}" kargs 2>/dev/null)"; then
			staged_kernel_arguments_readable=1
			return 0  # rpm-ostree kargs listed
		else
			staged_kernel_arguments_readable=0
			staged_kernel_arguments_text=""
			return 0  # recorded as unreadable
		fi
	else
		if host_read_grubby_default_arguments 2>/dev/null; then
			staged_kernel_arguments_readable=1
			return 0  # grubby DEFAULT parsed
		else
			staged_kernel_arguments_readable=0
			staged_kernel_arguments_text=""
			return 0  # recorded as unreadable
		fi
	fi
}

# =============================================================================
# CHECKS
# =============================================================================

# Require every capture kernel argument to be present in /proc/cmdline.
check_live_capture_kernel_arguments() {
	local kernel_argument_token
	for kernel_argument_token in "${capture_kernel_arguments[@]}"; do
		if karg_text_contains_token \
			"${live_kernel_arguments_text}" \
			"${kernel_argument_token}"; then
			report_pass "live-${kernel_argument_token}" "${proc_cmdline_path} has ${kernel_argument_token}"
		else
			report_fail "live-${kernel_argument_token}" "${proc_cmdline_path} lacks ${kernel_argument_token} (reboot after install.sh if staged kargs already have it)"
		fi
	done
}

# Require every retired capture kernel argument to be absent from
# /proc/cmdline.
check_live_retired_capture_arguments_absent() {
	local kernel_argument_token
	for kernel_argument_token in "${retired_capture_kernel_arguments[@]}"; do
		if karg_text_contains_token \
			"${live_kernel_arguments_text}" \
			"${kernel_argument_token}"; then
			report_fail "live-no-${kernel_argument_token}" "${proc_cmdline_path} still has ${kernel_argument_token}; reboot after install.sh"
		else
			report_pass "live-no-${kernel_argument_token}" "${proc_cmdline_path} omits ${kernel_argument_token}"
		fi
	done
}

# Require every capture kernel argument to be present in staged
# bootloader kargs. Skip when the bootloader tool is unreadable.
check_staged_capture_kernel_arguments() {
	local kernel_argument_token
	if [[ "${staged_kernel_arguments_readable}" -ne 1 ]]; then
		report_skip "staged-kargs" "cannot read ${bootloader_backend_name} kargs as this user"
		return 0  # skipped
	else
		for kernel_argument_token in "${capture_kernel_arguments[@]}"; do
			if karg_text_contains_token \
				"${staged_kernel_arguments_text}" \
				"${kernel_argument_token}"; then
				report_pass "staged-${kernel_argument_token}" "${bootloader_backend_name} has ${kernel_argument_token}"
			else
				report_fail "staged-${kernel_argument_token}" "${bootloader_backend_name} lacks ${kernel_argument_token}; run install.sh"
			fi
		done
		return 0  # staged checks recorded
	fi
}

# Require every retired capture kernel argument to be absent from
# staged bootloader kargs. Skip when unreadable.
check_staged_retired_capture_arguments_absent() {
	local kernel_argument_token
	if [[ "${staged_kernel_arguments_readable}" -ne 1 ]]; then
		report_skip "staged-no-retired" "cannot read ${bootloader_backend_name} kargs as this user"
		return 0  # skipped
	else
		for kernel_argument_token in "${retired_capture_kernel_arguments[@]}"; do
			if karg_text_contains_token \
				"${staged_kernel_arguments_text}" \
				"${kernel_argument_token}"; then
				report_fail "staged-no-${kernel_argument_token}" "${bootloader_backend_name} still has ${kernel_argument_token}; run install.sh"
			else
				report_pass "staged-no-${kernel_argument_token}" "${bootloader_backend_name} omits ${kernel_argument_token}"
			fi
		done
		return 0  # staged checks recorded
	fi
}

# Require every shutdown Plymouth unit to be masked at runtime by
# systemd.mask=. Prefer systemd LoadState (masked) and fall back to the
# generator.early/runtime symlink to /dev/null (systemd 262's
# systemd-debug-generator writes masks under /run/systemd/generator.early).
check_plymouth_shutdown_units_masked() {
	local unit_name
	local load_state
	local mask_path
	local mask_target
	local mask_found
	for unit_name in "${plymouth_shutdown_unit_names[@]}"; do
		mask_found=0
		if command -v systemctl >/dev/null 2>&1; then
			if load_state="$(systemctl show -p LoadState --value "${unit_name}" 2>/dev/null)"; then
				if [[ "${load_state}" == "masked" ]]; then
					mask_found=1
				else
					:
				fi
			else
				load_state=""
			fi
		else
			load_state=""
		fi
		if [[ "${mask_found}" -eq 1 ]]; then
			report_pass "runtime-mask-${unit_name}" "${unit_name} LoadState is masked"
		else
			for mask_path in \
				"${systemd_early_generator_directory}/${unit_name}" \
				"${systemd_runtime_unit_directory}/${unit_name}"; do
				if [[ -L "${mask_path}" ]]; then
					mask_target="$(readlink "${mask_path}")"
					if [[ "${mask_target}" == "/dev/null" ]]; then
						mask_found=1
						report_pass "runtime-mask-${unit_name}" "${mask_path} masks ${unit_name}"
						break
					else
						:
					fi
				else
					:
				fi
			done
			if [[ "${mask_found}" -eq 0 ]]; then
				report_fail "runtime-mask-${unit_name}" "${unit_name} LoadState is '${load_state:-unknown}' and no /dev/null mask exists under ${systemd_early_generator_directory} or ${systemd_runtime_unit_directory}"
			else
				:
			fi
		fi
	done
}

# Require a runtime parameter file to equal expected_value.
# Inputs: check_name, parameter_path, expected_value.
check_runtime_parameter_equals() {
	local check_name="$1"
	local parameter_path="$2"
	local expected_value="$3"
	if [[ -r "${parameter_path}" ]]; then
		file_io_queue_enqueue \
			"${parameter_path}" \
			"${parameter_path}" \
			"read-text"
		file_io_queue_drain
		if [[ "${file_io_last_read_text}" == "${expected_value}" ]]; then
			report_pass "${check_name}" "${parameter_path} is ${expected_value}"
		else
			report_fail "${check_name}" "${parameter_path} is '${file_io_last_read_text}', expected '${expected_value}' (reboot after install.sh?)"
		fi
	else
		report_fail "${check_name}" "cannot read ${parameter_path}"
	fi
}

# Require systemd-pstore.service to be enabled so archived records
# are moved out of /sys/fs/pstore on boot.
check_systemd_pstore_unit_enabled() {
	local unit_state
	if ! command -v systemctl >/dev/null 2>&1; then
		report_skip "pstore-service" "systemctl is not available"
		return 0  # skipped
	else
		if unit_state="$(systemctl is-enabled "${systemd_pstore_unit_name}" 2>/dev/null)"; then
			if [[ "${unit_state}" == "enabled" ]]; then
				report_pass "pstore-service" "${systemd_pstore_unit_name} is enabled"
			else
				report_fail "pstore-service" "${systemd_pstore_unit_name} is '${unit_state}'"
			fi
		else
			report_fail "pstore-service" "${systemd_pstore_unit_name} is not enabled"
		fi
		return 0  # service check recorded
	fi
}

# =============================================================================
# PATH HELPERS
# =============================================================================

# When started inside distrobox, re-exec on the host as the same user
# so /proc/cmdline and runtime pstore files are the host's.
path_reexec_on_host_if_container() {
	if [[ -f /run/.containerenv || -f /.dockerenv ]]; then
		if command -v distrobox-host-exec >/dev/null 2>&1; then
			local script_absolute_path
			script_absolute_path="$(readlink -f "${BASH_SOURCE[0]}")"
			log_info "Re-running on the host via distrobox-host-exec"
			exec distrobox-host-exec bash "${script_absolute_path}" "$@"
		else
			log_error "Run verify.sh on the host, not inside a container."
			exit 1
		fi
	else
		return 0  # already on the host
	fi
}

main "$@"
