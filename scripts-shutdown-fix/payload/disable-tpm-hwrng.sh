#!/usr/bin/env bash
# Disable the TPM hwrng source on the Acer Swift SF514-52T. The Intel
# PTT/fTPM hwrng thread is associated with intermittent ACPI S5
# shutdown hangs. Writing "none" to rng_current stops the hwrng fill
# thread while leaving /dev/tpm0 and /dev/tpmrm0 available for TPM
# features.

set -euo pipefail

# =============================================================================
# CONFIGURATION
# =============================================================================

# --- TPM hwrng sysfs interface ---
hwrng_current_path="/sys/class/misc/hw_random/rng_current"
tpm_hwrng_name_prefix="tpm-rng"
disabled_hwrng_value="none"

# --- Log prefix ---
log_name="sf514-shutdown-fix-hwrng"

# --- Filled at runtime ---
file_io_last_read_text=""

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

# Disable the TPM hwrng source when the current source is tpm-rng-*.
# Exits 0 when disabled, already disabled, or the current source is not
# a TPM source. Exits 1 when rng_current cannot be read or written.
main() {
	local current_rng_name
	if [[ ! -r "${hwrng_current_path}" ]]; then
		log_info "No readable hwrng source file at ${hwrng_current_path}; nothing to disable."
		return 0  # no hwrng source to manage
	else
		file_io_queue_enqueue \
			"${hwrng_current_path}" \
			"${hwrng_current_path}" \
			"read-text"
		file_io_queue_drain
		current_rng_name="${file_io_last_read_text}"
		if [[ "${current_rng_name}" == "${disabled_hwrng_value}" ]]; then
			log_info "TPM hwrng is already disabled (${hwrng_current_path}=${disabled_hwrng_value})."
			return 0  # already disabled
		elif [[ "${current_rng_name}" == "${tpm_hwrng_name_prefix}"* ]]; then
			if [[ ! -w "${hwrng_current_path}" ]]; then
				log_error "Cannot write ${hwrng_current_path}"
				return 1  # sysfs write unavailable
			else
				file_io_queue_enqueue \
					"${disabled_hwrng_value}" \
					"${hwrng_current_path}" \
					"write-text"
				file_io_queue_drain
				log_info "Disabled TPM hwrng source: ${current_rng_name} -> ${disabled_hwrng_value}."
				return 0  # TPM hwrng disabled
			fi
		else
			log_info "Current hwrng source '${current_rng_name}' is not a TPM source; leaving it unchanged."
			return 0  # unrelated hwrng source
		fi
	fi
}

# =============================================================================
# FILE I/O QUEUE
# =============================================================================

# Parallel arrays for pending local filesystem jobs. Kind read-text
# loads the source path into file_io_last_read_text; kind write-text
# writes the source value plus a newline to the destination path.
file_io_job_source_paths=()
file_io_job_destination_paths=()
file_io_job_kinds=()

# Run one queued filesystem job.
# read-text stores file contents in file_io_last_read_text.
# write-text writes source_path text to destination_path.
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
	elif [[ "${job_kind}" == "write-text" ]]; then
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
