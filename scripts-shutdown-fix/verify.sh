#!/usr/bin/env bash
# Check that the Acer Swift SF514-52T ACPI S5 shutdown-hang mitigation
# is installed and active: helper scripts and units are present, the
# TPM hwrng source is disabled without removing TPM devices, the
# poweroff-time TPM unbind unit is enabled, and the previous boot
# journal shows the unbind marker when a poweroff test has run.
# Read-only; needs no root. Re-execs on the host from distrobox so it
# reads the host's sysfs and journal.

set -euo pipefail

# =============================================================================
# CONFIGURATION
# =============================================================================

# --- Installed helper paths ---
installed_helper_directory="/var/lib/sf514-shutdown-fix"
installed_hwrng_script_path="${installed_helper_directory}/disable-tpm-hwrng.sh"
installed_unbind_script_path="${installed_helper_directory}/unbind-tpm-at-shutdown.sh"

# --- Installed systemd unit paths and names ---
systemd_unit_directory="/etc/systemd/system"
tpm_hwrng_unit_name="sf514-shutdown-tpm-hwrng-off.service"
tpm_unbind_unit_name="sf514-shutdown-tpm-unbind.service"
installed_hwrng_unit_path="${systemd_unit_directory}/${tpm_hwrng_unit_name}"
installed_unbind_unit_path="${systemd_unit_directory}/${tpm_unbind_unit_name}"

# --- TPM runtime state ---
hwrng_current_path="/sys/class/misc/hw_random/rng_current"
expected_hwrng_current="none"
tpm_version_path="/sys/class/tpm/tpm0/tpm_version_major"
expected_tpm_version="2"
tpm_device_path="/dev/tpm0"
tpm_resource_manager_device_path="/dev/tpmrm0"
unbind_journal_marker_lower="unbound tpm device"

# --- Log prefix ---
verify_log_name="sf514-shutdown-fix-verify"

# =============================================================================
# LOGGER AND CHECK COUNTERS
# =============================================================================

check_pass_count=0
check_fail_count=0
check_skip_count=0
file_io_last_read_text=""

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

# Run the shutdown-fix checks and exit 0 only when every required
# check passed or was skipped as not applicable.
main() {
	path_reexec_on_host_if_container "$@"
	check_path_executable "hwrng-helper" "${installed_hwrng_script_path}"
	check_path_executable "unbind-helper" "${installed_unbind_script_path}"
	check_path_exists "hwrng-unit-file" "${installed_hwrng_unit_path}"
	check_path_exists "unbind-unit-file" "${installed_unbind_unit_path}"
	check_unit_runs_helper_via_bash \
		"hwrng-unit-bash" \
		"${installed_hwrng_unit_path}" \
		"${installed_hwrng_script_path}"
	check_unit_runs_helper_via_bash \
		"unbind-unit-bash" \
		"${installed_unbind_unit_path}" \
		"${installed_unbind_script_path}"
	check_systemd_unit_state "hwrng-unit-enabled" "${tpm_hwrng_unit_name}" "is-enabled" "enabled"
	check_systemd_unit_state "hwrng-unit-active" "${tpm_hwrng_unit_name}" "is-active" "active"
	check_runtime_parameter_equals \
		"hwrng-disabled" \
		"${hwrng_current_path}" \
		"${expected_hwrng_current}"
	check_runtime_parameter_equals \
		"tpm-version" \
		"${tpm_version_path}" \
		"${expected_tpm_version}"
	check_tpm_char_devices_present
	check_systemd_unit_state "unbind-unit-enabled" "${tpm_unbind_unit_name}" "is-enabled" "enabled"
	check_previous_boot_unbind_marker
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

# Run one queued filesystem job.
# read-text stores file contents in file_io_last_read_text.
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
# CHECKS
# =============================================================================

# Require an installed path to be executable.
# Inputs: check_name, path.
check_path_executable() {
	local check_name="$1"
	local path="$2"
	if [[ -x "${path}" ]]; then
		report_pass "${check_name}" "${path} is executable"
	else
		report_fail "${check_name}" "${path} is missing or not executable"
	fi
}

# Require an installed path to exist as a regular file.
# Inputs: check_name, path.
check_path_exists() {
	local check_name="$1"
	local path="$2"
	if [[ -f "${path}" ]]; then
		report_pass "${check_name}" "${path} exists"
	else
		report_fail "${check_name}" "${path} is missing"
	fi
}

# Require a unit file to execute its helper script through
# /usr/bin/bash. SELinux init_t cannot direct-exec a var_lib_t script
# under enforcing policy; bash is shell_exec_t and reads it as data.
# Inputs: check_name, unit_path, helper_path.
check_unit_runs_helper_via_bash() {
	local check_name="$1"
	local unit_path="$2"
	local helper_path="$3"
	local expected_exec_start="ExecStart=/usr/bin/bash ${helper_path}"
	if [[ -r "${unit_path}" ]]; then
		file_io_queue_enqueue \
			"${unit_path}" \
			"${unit_path}" \
			"read-text"
		file_io_queue_drain
		if [[ "${file_io_last_read_text}" == *"${expected_exec_start}"* ]]; then
			report_pass "${check_name}" "${unit_path} runs ${helper_path} via /usr/bin/bash"
		else
			report_fail "${check_name}" "${unit_path} lacks '${expected_exec_start}'"
		fi
	else
		report_fail "${check_name}" "cannot read ${unit_path}"
	fi
}

# Require a systemd unit command to return expected_state.
# Inputs: check_name, unit_name, systemctl_verb, expected_state.
check_systemd_unit_state() {
	local check_name="$1"
	local unit_name="$2"
	local systemctl_verb="$3"
	local expected_state="$4"
	local actual_state
	if ! command -v systemctl >/dev/null 2>&1; then
		report_skip "${check_name}" "systemctl is not available"
	else
		if actual_state="$(systemctl "${systemctl_verb}" "${unit_name}" 2>/dev/null)"; then
			if [[ "${actual_state}" == "${expected_state}" ]]; then
				report_pass "${check_name}" "${unit_name} is ${expected_state}"
			else
				report_fail "${check_name}" "${unit_name} is '${actual_state}', expected '${expected_state}'"
			fi
		else
			report_fail "${check_name}" "${unit_name} is not ${expected_state}"
		fi
	fi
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
			report_fail "${check_name}" "${parameter_path} is '${file_io_last_read_text}', expected '${expected_value}'"
		fi
	else
		report_fail "${check_name}" "cannot read ${parameter_path}"
	fi
}

# Require both TPM character devices to remain available so TPM
# features stay usable during the session.
check_tpm_char_devices_present() {
	if [[ -e "${tpm_device_path}" && -e "${tpm_resource_manager_device_path}" ]]; then
		report_pass "tpm-devices" "${tpm_device_path} and ${tpm_resource_manager_device_path} exist"
	else
		report_fail "tpm-devices" "expected ${tpm_device_path} and ${tpm_resource_manager_device_path}; check TPM enablement in firmware"
	fi
}

# Report whether the previous boot journal contains the TPM unbind
# marker from the poweroff unit. Skip when no marker has been recorded
# yet or the journal cannot be read.
check_previous_boot_unbind_marker() {
	local previous_boot_log
	if ! command -v journalctl >/dev/null 2>&1; then
		report_skip "previous-boot-unbind" "journalctl is not available"
	else
		if previous_boot_log="$(journalctl -b -1 -u "${tpm_unbind_unit_name}" --no-pager 2>/dev/null)"; then
			if [[ "${previous_boot_log,,}" == *"${unbind_journal_marker_lower}"* ]]; then
				report_pass "previous-boot-unbind" "previous boot journal has the TPM unbind marker"
			else
				report_skip "previous-boot-unbind" "no TPM unbind marker in previous boot journal yet; run a poweroff test, boot, and re-run verify"
			fi
		else
			report_skip "previous-boot-unbind" "cannot read previous boot journal for ${tpm_unbind_unit_name}"
		fi
	fi
}

# =============================================================================
# PATH HELPERS
# =============================================================================

# When started inside distrobox, re-exec on the host as the same user
# so runtime sysfs and journal files are the host's.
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
