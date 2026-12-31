#!/usr/bin/env bash
# Install the Acer Swift SF514-52T ACPI S5 shutdown-hang mitigation.
#
# Keeps the TPM usable during the session while removing the two TPM
# paths associated with post-kernel ACPI S5 hangs:
#   1. Disable the TPM hwrng source at boot (rng_current=none).
#   2. Unbind the TPM platform driver at poweroff, before systemd
#      enters the final ACPI S5 transition.
#
# Helper scripts are installed under /var/lib/sf514-shutdown-fix and
# systemd units under /etc/systemd/system. /usr is never modified. Must
# run as root on the host.

set -euo pipefail

# =============================================================================
# CONFIGURATION
# =============================================================================

# --- Repo layout ---
repository_shutdown_scripts_directory_name="scripts-shutdown-fix"
repository_payload_directory_name="payload"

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

# --- Log prefix ---
install_log_name="sf514-shutdown-fix-install"

# --- Filled at runtime ---
repository_payload_directory=""

# =============================================================================
# LOGGER
# =============================================================================

# Print an error line to stderr.
log_error() {
	local log_message="$1"
	echo "${install_log_name}: ${log_message}" >&2
}

# Print an informational line to stdout.
log_info() {
	local log_message="$1"
	echo "${install_log_name}: ${log_message}"
}

# =============================================================================
# ENTRY POINT
# =============================================================================

# Install helper scripts and systemd units, reload systemd, enable the
# boot-time hwrng-off unit, and enable the poweroff-time TPM unbind
# unit without starting it. Exits 0 on success, 1 on failure.
main() {
	path_reexec_on_host_if_container "$@"
	path_require_root
	path_resolve_payload_directory
	host_verify_repository_files
	host_enqueue_install_copies
	file_io_queue_drain
	host_enqueue_selinux_restore
	file_io_queue_drain
	host_reload_systemd_daemon
	host_enable_hwrng_unit
	host_enable_unbind_unit
	log_info "Install complete. TPM hwrng-off unit is active; TPM devices remain available."
	log_info "The TPM driver unbind unit is enabled for poweroff only."
	log_info "Run ${repository_shutdown_scripts_directory_name}/verify.sh as your regular user, then test several shutdowns and check the keyboard LED stays off."
}

# =============================================================================
# FILE I/O QUEUE
# =============================================================================

# Parallel arrays for pending local filesystem jobs. Kinds are
# copy-executable, copy-file, create-directory, and
# restore-selinux-context. Copy operations use install(1) so the
# destination receives the policy default SELinux type.
file_io_job_source_paths=()
file_io_job_destination_paths=()
file_io_job_kinds=()

# Run one queued filesystem job.
# Inputs: source_path, destination_path, job_kind.
file_io_queue_apply_one_job() {
	local source_path="$1"
	local destination_path="$2"
	local job_kind="$3"
	local restorecon_executable_path
	if [[ "${job_kind}" == "copy-executable" ]]; then
		install -D -m 0755 "${source_path}" "${destination_path}"
	elif [[ "${job_kind}" == "copy-file" ]]; then
		install -D -m 0644 "${source_path}" "${destination_path}"
	elif [[ "${job_kind}" == "create-directory" ]]; then
		if [[ "${source_path}" == "${destination_path}" ]]; then
			mkdir -p "${destination_path}"
		else
			log_error "create-directory source and destination must be the same path"
			exit 1
		fi
	elif [[ "${job_kind}" == "restore-selinux-context" ]]; then
		if [[ "${source_path}" != "${destination_path}" ]]; then
			log_error "restore-selinux-context source and destination must be the same path"
			exit 1
		else
			if command -v restorecon >/dev/null 2>&1; then
				restorecon_executable_path="$(command -v restorecon)"
			elif [[ -x /usr/sbin/restorecon ]]; then
				restorecon_executable_path="/usr/sbin/restorecon"
			else
				restorecon_executable_path=""
			fi
			if [[ -n "${restorecon_executable_path}" ]]; then
				"${restorecon_executable_path}" -FR "${destination_path}"
			else
				log_info "restorecon not installed; skip SELinux relabel of ${destination_path}"
			fi
		fi
	else
		log_error "Unknown file I/O job kind ${job_kind}"
		exit 1
	fi
}

# Run every queued job in parallel and wait. Exits 1 if any job fails.
file_io_queue_drain() {
	local job_index
	local background_process_ids=()
	local background_process_id
	local drain_failed=0
	if [[ "${#file_io_job_kinds[@]}" -eq 0 ]]; then
		return 0  # nothing queued
	else
		for job_index in "${!file_io_job_kinds[@]}"; do
			file_io_queue_apply_one_job \
				"${file_io_job_source_paths[job_index]}" \
				"${file_io_job_destination_paths[job_index]}" \
				"${file_io_job_kinds[job_index]}" &
			background_process_ids+=("$!")
		done
		for background_process_id in "${background_process_ids[@]}"; do
			if wait "${background_process_id}"; then
				:
			else
				drain_failed=1
			fi
		done
		file_io_job_source_paths=()
		file_io_job_destination_paths=()
		file_io_job_kinds=()
		if [[ "${drain_failed}" -ne 0 ]]; then
			log_error "One or more filesystem jobs failed"
			exit 1
		else
			return 0  # every queued job succeeded
		fi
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
# HOST HELPERS
# =============================================================================

# Queue copies of the helper scripts and systemd units.
host_enqueue_install_copies() {
	file_io_queue_enqueue \
		"${repository_payload_directory}/${installed_hwrng_script_name}" \
		"${installed_hwrng_script_path}" \
		"copy-executable"
	file_io_queue_enqueue \
		"${repository_payload_directory}/${installed_unbind_script_name}" \
		"${installed_unbind_script_path}" \
		"copy-executable"
	file_io_queue_enqueue \
		"${repository_payload_directory}/${tpm_hwrng_unit_name}" \
		"${installed_hwrng_unit_path}" \
		"copy-file"
	file_io_queue_enqueue \
		"${repository_payload_directory}/${tpm_unbind_unit_name}" \
		"${installed_unbind_unit_path}" \
		"copy-file"
}

# Queue SELinux context restoration for the helper directory and units.
host_enqueue_selinux_restore() {
	file_io_queue_enqueue \
		"${installed_helper_directory}" \
		"${installed_helper_directory}" \
		"restore-selinux-context"
	file_io_queue_enqueue \
		"${installed_hwrng_unit_path}" \
		"${installed_hwrng_unit_path}" \
		"restore-selinux-context"
	file_io_queue_enqueue \
		"${installed_unbind_unit_path}" \
		"${installed_unbind_unit_path}" \
		"restore-selinux-context"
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

# Enable and restart the boot-time TPM hwrng-off unit so the current
# boot also has the TPM hwrng source disabled.
host_enable_hwrng_unit() {
	if systemctl enable "${tpm_hwrng_unit_name}"; then
		log_info "Enabled ${tpm_hwrng_unit_name}"
	else
		log_error "Failed to enable ${tpm_hwrng_unit_name}"
		exit 1
	fi
	if systemctl restart "${tpm_hwrng_unit_name}"; then
		log_info "Started ${tpm_hwrng_unit_name}"
	else
		log_error "Failed to start ${tpm_hwrng_unit_name}"
		exit 1
	fi
}

# Enable the poweroff-time TPM unbind unit. Never start it manually:
# starting it now would unbind the TPM during the running session.
host_enable_unbind_unit() {
	if systemctl enable "${tpm_unbind_unit_name}"; then
		log_info "Enabled ${tpm_unbind_unit_name} (poweroff target only)"
	else
		log_error "Failed to enable ${tpm_unbind_unit_name}"
		exit 1
	fi
}

# Verify that all repository payload files are present.
host_verify_repository_files() {
	local payload_path
	for payload_path in \
		"${repository_payload_directory}/${installed_hwrng_script_name}" \
		"${repository_payload_directory}/${installed_unbind_script_name}" \
		"${repository_payload_directory}/${tpm_hwrng_unit_name}" \
		"${repository_payload_directory}/${tpm_unbind_unit_name}"; do
		if [[ -f "${payload_path}" ]]; then
			:
		else
			log_error "Missing repository payload file: ${payload_path}"
			exit 1
		fi
	done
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
			log_error "Run this installer on the host, not inside a container."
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

# Resolve the payload directory from this script's directory.
path_resolve_payload_directory() {
	local script_directory
	script_directory="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
	repository_payload_directory="${script_directory}/${repository_payload_directory_name}"
	if [[ -d "${repository_payload_directory}" ]]; then
		return 0  # payload directory resolved
	else
		log_error "Cannot find payload directory ${repository_payload_directory}"
		exit 1
	fi
}

main "$@"
