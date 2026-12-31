#!/usr/bin/env bash
# Unbind the TPM platform driver during the ACPI S5 poweroff transition
# on the Acer Swift SF514-52T. The TPM stays usable during the session;
# it is unbound on the poweroff.target path before systemd's final
# poweroff and remains unbound through device_shutdown and S5. The
# unbind marker also goes to /dev/kmsg so the capture pstore can record
# that this path ran before "reboot: Power down".

set -euo pipefail

# =============================================================================
# CONFIGURATION
# =============================================================================

# --- TPM sysfs paths ---
tpm_class_device_path="/sys/class/tpm/tpm0"
tpm_device_path="${tpm_class_device_path}/device"
tpm_driver_link_path="${tpm_device_path}/driver"
kernel_log_path="/dev/kmsg"

# --- Log prefix ---
log_name="sf514-shutdown-fix"
unbind_marker_prefix="sf514-shutdown-fix: unbound TPM device"

# =============================================================================
# LOGGER
# =============================================================================

# Print an error line to stderr.
log_error() {
	local log_message="$1"
	echo "${log_name}: ${log_message}" >&2
}

# Print an informational line to stdout.
log_info() {
	local log_message="$1"
	echo "${log_name}: ${log_message}"
}

# =============================================================================
# ENTRY POINT
# =============================================================================

# Resolve the TPM platform device and driver, write the device name to
# the driver unbind file, and log the unbind marker to /dev/kmsg.
# Exits 0 when unbound or no TPM device is present. Exits 1 when the
# device or driver paths cannot be resolved or unbind cannot be written.
main() {
	local tpm_device_resolved_path
	local tpm_device_name
	local tpm_driver_resolved_path
	local tpm_driver_name
	local tpm_driver_unbind_path
	local unbind_marker_text
	if [[ ! -e "${tpm_class_device_path}" ]]; then
		log_info "No TPM class device at ${tpm_class_device_path}; nothing to unbind."
		return 0  # no TPM device to unbind
	else
		if tpm_device_resolved_path="$(readlink -f "${tpm_device_path}" 2>/dev/null)"; then
			:
		else
			log_error "Cannot resolve TPM device path ${tpm_device_path}"
			return 1  # device path unresolved
		fi
		if [[ -z "${tpm_device_resolved_path}" || ! -e "${tpm_device_resolved_path}" ]]; then
			log_error "Resolved TPM device path is missing: ${tpm_device_resolved_path}"
			return 1  # device path missing
		else
			:
		fi
		if tpm_driver_resolved_path="$(readlink -f "${tpm_driver_link_path}" 2>/dev/null)"; then
			:
		else
			log_error "Cannot resolve TPM driver path ${tpm_driver_link_path}"
			return 1  # driver path unresolved
		fi
		if [[ -z "${tpm_driver_resolved_path}" || ! -d "${tpm_driver_resolved_path}" ]]; then
			log_error "Resolved TPM driver path is missing: ${tpm_driver_resolved_path}"
			return 1  # driver path missing
		else
			:
		fi
		tpm_device_name="$(basename "${tpm_device_resolved_path}")"
		tpm_driver_name="$(basename "${tpm_driver_resolved_path}")"
		tpm_driver_unbind_path="${tpm_driver_resolved_path}/unbind"
		if [[ ! -w "${tpm_driver_unbind_path}" ]]; then
			log_error "Cannot write TPM driver unbind file ${tpm_driver_unbind_path}"
			return 1  # unbind write unavailable
		else
			file_io_queue_enqueue \
				"${tpm_device_name}" \
				"${tpm_driver_unbind_path}" \
				"write-text"
			file_io_queue_drain
			log_info "Unbound TPM device ${tpm_device_name} from driver ${tpm_driver_name}."
			unbind_marker_text="${unbind_marker_prefix} ${tpm_device_name} from ${tpm_driver_name}"
			if [[ -w "${kernel_log_path}" ]]; then
				file_io_queue_enqueue \
					"${unbind_marker_text}" \
					"${kernel_log_path}" \
					"write-text"
				file_io_queue_drain
			else
				log_info "Kernel log ${kernel_log_path} is not writable; unbind marker not written."
			fi
			return 0  # TPM driver unbound
		fi
	fi
}

# =============================================================================
# FILE I/O QUEUE
# =============================================================================

# Parallel arrays for pending local filesystem jobs. Kind write-text
# writes the source value plus a newline to the destination path.
file_io_job_source_paths=()
file_io_job_destination_paths=()
file_io_job_kinds=()

# Run one queued filesystem job.
# write-text writes source_path text to destination_path.
# Inputs: source_path, destination_path, job_kind.
file_io_queue_apply_one_job() {
	local source_path="$1"
	local destination_path="$2"
	local job_kind="$3"
	if [[ "${job_kind}" == "write-text" ]]; then
		printf '%s\n' "${source_path}" > "${destination_path}"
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

main "$@"
