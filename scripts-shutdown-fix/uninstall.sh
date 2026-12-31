#!/usr/bin/env bash
# Remove the Acer Swift SF514-52T ACPI S5 shutdown-hang mitigation.
#
# Stops and disables the TPM hwrng-off unit, disables the poweroff-only
# TPM unbind unit, deletes only this layer's units, helper scripts, and
# helper directory, reloads systemd, and requests a registered hwrng
# source from rng_available when rng_current is none (best-effort).
# Other fixes are left installed. Idempotent. Must run as root on the
# host.

set -euo pipefail

# =============================================================================
# CONFIGURATION
# =============================================================================

# --- Installed helper scripts ---
installed_helper_directory="/var/lib/sf514-shutdown-fix"
installed_hwrng_script_name="disable-tpm-hwrng.sh"
installed_unbind_script_name="unbind-tpm-at-shutdown.sh"
installed_hwrng_script_path="${installed_helper_directory}/${installed_hwrng_script_name}"
installed_unbind_script_path="${installed_helper_directory}/${installed_unbind_script_name}"

# --- Installed systemd units ---
systemd_unit_directory="/etc/systemd/system"
tpm_hwrng_unit_name="sf514-shutdown-tpm-hwrng-off.service"
tpm_unbind_unit_name="sf514-shutdown-tpm-unbind.service"
installed_hwrng_unit_path="${systemd_unit_directory}/${tpm_hwrng_unit_name}"
installed_unbind_unit_path="${systemd_unit_directory}/${tpm_unbind_unit_name}"

# --- TPM hwrng sysfs interface ---
hwrng_current_path="/sys/class/misc/hw_random/rng_current"
hwrng_available_path="/sys/class/misc/hw_random/rng_available"
disabled_hwrng_value="none"

# --- Log prefix ---
uninstall_log_name="sf514-shutdown-fix-uninstall"

# --- Filled at runtime ---
file_io_last_read_text=""

# =============================================================================
# LOGGER
# =============================================================================

# Print an error line to stderr.
log_error() {
	local log_message="$1"
	echo "${uninstall_log_name}: ${log_message}" >&2
}

# Print an informational line to stdout.
log_info() {
	local log_message="$1"
	echo "${uninstall_log_name}: ${log_message}"
}

# =============================================================================
# ENTRY POINT
# =============================================================================

# Stop and disable the hwrng-off unit, disable the poweroff-only unbind
# unit, delete installed files, reload systemd, and request a registered
# hwrng source when rng_current is none (best-effort). Exits 0 on
# success, 1 on failure.
main() {
	path_reexec_on_host_if_container "$@"
	path_require_root
	host_stop_and_disable_hwrng_unit
	host_disable_unbind_unit
	host_enqueue_uninstall_removes
	file_io_queue_drain
	host_enqueue_empty_directory_cleanup
	file_io_queue_drain
	host_reload_systemd_daemon
	host_restore_hwrng_selection
	log_info "Uninstall complete. TPM hwrng and poweroff-unbind units are gone."
}

# =============================================================================
# FILE I/O QUEUE
# =============================================================================

# Parallel arrays for pending local filesystem jobs. Kinds are
# remove-path, remove-empty-directory, read-text, and
# write-text-optional.
file_io_job_source_paths=()
file_io_job_destination_paths=()
file_io_job_kinds=()

# Run one queued filesystem job.
# remove-path deletes a file or tree; remove-empty-directory removes a
# directory only when empty; read-text sets file_io_last_read_text;
# write-text-optional writes the source value plus newline to the
# destination and logs but does not fail on a write error.
# Inputs: source_path, destination_path, job_kind.
file_io_queue_apply_one_job() {
	local source_path="$1"
	local destination_path="$2"
	local job_kind="$3"
	if [[ "${job_kind}" == "remove-path" ]]; then
		if [[ "${source_path}" == "${destination_path}" ]]; then
			rm -rf "${destination_path}"
		else
			log_error "remove-path source and destination must be the same path"
			exit 1
		fi
	elif [[ "${job_kind}" == "remove-empty-directory" ]]; then
		if [[ "${source_path}" != "${destination_path}" ]]; then
			log_error "remove-empty-directory source and destination must be the same path"
			exit 1
		elif [[ -d "${destination_path}" ]]; then
			rmdir "${destination_path}" 2>/dev/null || true
		else
			:
		fi
	elif [[ "${job_kind}" == "read-text" ]]; then
		if [[ "${source_path}" != "${destination_path}" ]]; then
			log_error "read-text source and destination must be the same path"
			exit 1
		elif [[ -r "${source_path}" ]]; then
			file_io_last_read_text="$(<"${source_path}")"
		else
			log_error "Cannot read ${source_path}"
			exit 1
		fi
	elif [[ "${job_kind}" == "write-text-optional" ]]; then
		if printf '%s\n' "${source_path}" > "${destination_path}"; then
			:
		else
			log_info "Optional write to ${destination_path} failed; continuing."
		fi
	else
		log_error "Unknown file I/O job kind ${job_kind}"
		exit 1
	fi
}

# Apply every queued job in order, then clear the arrays. Runs
# sequentially so read-text updates file_io_last_read_text in this
# shell instead of a background subshell.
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

# Append one filesystem job to the queue.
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
# HOST SYSTEMD HELPERS
# =============================================================================

# Stop and disable the hwrng-off unit. A missing unit is not an error.
host_stop_and_disable_hwrng_unit() {
	if systemctl stop "${tpm_hwrng_unit_name}"; then
		log_info "Stopped ${tpm_hwrng_unit_name}"
	else
		log_info "${tpm_hwrng_unit_name} was not running"
	fi
	if systemctl disable "${tpm_hwrng_unit_name}"; then
		log_info "Disabled ${tpm_hwrng_unit_name}"
	else
		log_info "${tpm_hwrng_unit_name} was not enabled"
	fi
}

# Disable the poweroff-only unbind unit. Never stop or start it here:
# it is inactive during normal operation, and starting it would unbind
# the TPM immediately.
host_disable_unbind_unit() {
	if systemctl disable "${tpm_unbind_unit_name}"; then
		log_info "Disabled ${tpm_unbind_unit_name}"
	else
		log_info "${tpm_unbind_unit_name} was not enabled"
	fi
}

# Reload systemd manager configuration.
host_reload_systemd_daemon() {
	if systemctl daemon-reload; then
		log_info "Reloaded systemd daemon"
	else
		log_error "systemctl daemon-reload failed"
		exit 1
	fi
}

# Queue removals of this layer's helper scripts, units, and helper
# directory.
host_enqueue_uninstall_removes() {
	file_io_queue_enqueue \
		"${installed_hwrng_script_path}" \
		"${installed_hwrng_script_path}" \
		"remove-path"
	file_io_queue_enqueue \
		"${installed_unbind_script_path}" \
		"${installed_unbind_script_path}" \
		"remove-path"
	file_io_queue_enqueue \
		"${installed_hwrng_unit_path}" \
		"${installed_hwrng_unit_path}" \
		"remove-path"
	file_io_queue_enqueue \
		"${installed_unbind_unit_path}" \
		"${installed_unbind_unit_path}" \
		"remove-path"
}

# Queue removal of the helper directory when it is empty.
host_enqueue_empty_directory_cleanup() {
	file_io_queue_enqueue \
		"${installed_helper_directory}" \
		"${installed_helper_directory}" \
		"remove-empty-directory"
}

# Restore a registered hwrng source when rng_current is none. Picks the
# first non-none name from rng_available (tpm-rng-0 on this host) and
# writes it best-effort; leaves nothing changed when no source is
# available. It does not track which source was selected before.
host_restore_hwrng_selection() {
	local available_names_text
	local available_hwrng_names=()
	local available_hwrng_name
	local restore_hwrng_name=""
	if [[ ! -r "${hwrng_current_path}" ]]; then
		log_info "No readable hwrng source file at ${hwrng_current_path}; nothing to restore."
	else
		file_io_queue_enqueue \
			"${hwrng_current_path}" \
			"${hwrng_current_path}" \
			"read-text"
		file_io_queue_drain
		if [[ "${file_io_last_read_text}" == "${disabled_hwrng_value}" ]]; then
			if [[ -r "${hwrng_available_path}" ]]; then
				file_io_queue_enqueue \
					"${hwrng_available_path}" \
					"${hwrng_available_path}" \
					"read-text"
				file_io_queue_drain
				available_names_text="${file_io_last_read_text}"
				if read -r -a available_hwrng_names <<< "${available_names_text}"; then
					:
				else
					:
				fi
				for available_hwrng_name in "${available_hwrng_names[@]}"; do
					if [[ -n "${available_hwrng_name}" && "${available_hwrng_name}" != "${disabled_hwrng_value}" ]]; then
						restore_hwrng_name="${available_hwrng_name}"
						break
					else
						:
					fi
				done
				if [[ -n "${restore_hwrng_name}" ]]; then
					if [[ -w "${hwrng_current_path}" ]]; then
						file_io_queue_enqueue \
							"${restore_hwrng_name}" \
							"${hwrng_current_path}" \
							"write-text-optional"
						file_io_queue_drain
						log_info "Requested restore of hwrng source to ${restore_hwrng_name}."
					else
						log_info "Cannot write ${hwrng_current_path}; hwrng selection left unchanged."
					fi
				else
					log_info "No registered hwrng source available to restore; leaving rng_current none."
				fi
			else
				log_info "Cannot read ${hwrng_available_path}; hwrng selection left unchanged."
			fi
		else
			log_info "Current hwrng source '${file_io_last_read_text}' was not set by this layer; leaving it unchanged."
		fi
	fi
}

# =============================================================================
# PATH HELPERS
# =============================================================================

# When started inside distrobox/podman, re-exec on the Fedora host.
# Inputs: original command-line arguments forwarded to the host run.
path_reexec_on_host_if_container() {
	if [[ -f /run/.containerenv || -f /.dockerenv ]]; then
		if command -v distrobox-host-exec >/dev/null 2>&1; then
			local script_absolute_path
			script_absolute_path="$(readlink -f "${BASH_SOURCE[0]}")"
			log_info "Re-running on the host via distrobox-host-exec"
			exec distrobox-host-exec sudo bash "${script_absolute_path}" "$@"
		else
			log_error "Run this uninstaller on the host, not inside a container."
			exit 1
		fi
	else
		return 0  # already on the host
	fi
}

# Exit unless the effective user is root.
path_require_root() {
	if [[ "$(id -u)" -eq 0 ]]; then
		return 0  # running as root
	else
		log_error "Run as root: sudo ${BASH_SOURCE[0]}"
		exit 1
	fi
}

main "$@"
