#!/usr/bin/env bash
# Stage shutdown-capture kernel arguments for the Acer Swift
# SF514-52T. Adds verbose-console, pstore shutdown dump, lockup panic,
# and shutdown-Plymouth mask arguments. Keeps boot Plymouth enabled so
# the LUKS passphrase prompt stays visible, and restores stock rhgb and
# quiet if an older capture deployment removed them. Leaves other fix
# kargs (including i915.enable_dc=0) untouched. Applies all changes in
# one bootloader transaction: one rpm-ostree kargs call on ostree or
# one grubby call on a mutable Fedora root. Must run as root on the
# host.

set -euo pipefail

# =============================================================================
# CONFIGURATION
# =============================================================================

# --- Repo layout ---
repository_shutdown_scripts_directory_name="scripts-shutdown-capture"

# --- Kernel arguments added by this diagnostic layer ---
# Verbose console: show systemd status, send systemd logs to the
# console, and show every kernel message. Pstore: always dump the
# kernel log on shutdown, activate the EFI pstore backend (Fedora
# disables it by default), and panic on hard or soft lockups so a
# kernel stall writes a pstore record. Plymouth masks: keep boot
# Plymouth alive for the LUKS passphrase prompt, but mask the shutdown
# Plymouth splash units so they cannot cover the shutdown console.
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

# --- Stock console kernel arguments restored when missing ---
# Older capture deployments removed rhgb and quiet. Restore them so
# the boot path matches Fedora's stock console setup.
stock_console_kernel_arguments=(
	"rhgb"
	"quiet"
)

# --- Kernel arguments retired from older capture deployments ---
# plymouth.enable=0 hides the LUKS passphrase prompt when i915 takes
# over the framebuffer. Delete it if an older deployment staged it.
retired_capture_kernel_arguments=(
	"plymouth.enable=0"
)

# --- Live vs staged kargs ---
proc_cmdline_path="/proc/cmdline"
ostree_root_directory="/ostree"

# --- Bootloader backends (immutable ostree vs mutable Fedora) ---
bootloader_backend_rpm_ostree_name="rpm-ostree"
bootloader_backend_grubby_name="grubby"
rpm_ostree_executable_name="rpm-ostree"
grubby_executable_name="grubby"
grubby_update_kernel_selector="ALL"
rpm_ostree_status_busy_marker="State: busy"

# --- Log prefix ---
install_log_name="sf514-shutdown-capture-install"

# --- Filled at runtime ---
bootloader_backend_name=""
live_kernel_arguments_text=""
staged_kernel_arguments_text=""
pending_append_kernel_arguments=()
pending_delete_kernel_arguments=()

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

# Detect ostree vs grubby, stage the capture kargs, restore stock
# console kargs, and delete retired capture kargs in one bootloader
# transaction. Exits 0 on success, 1 on failure. A reboot is required
# before the live kernel runs the capture setup.
main() {
	path_reexec_on_host_if_container "$@"
	path_require_root
	host_detect_bootloader_backend
	host_require_bootloader_idle
	host_read_staged_kernel_arguments
	host_read_live_kernel_arguments
	host_plan_capture_kernel_argument_changes
	host_kernel_arguments_apply_changes
	host_read_staged_kernel_arguments
	host_read_live_kernel_arguments
	host_report_reboot_if_live_mismatch
	log_info "Install complete. Shutdown capture kernel arguments are staged (${bootloader_backend_name})."
	log_info "Reboot, run ./${repository_shutdown_scripts_directory_name}/verify.sh, then reproduce a shutdown."
	log_info "On a hang, hold the power button, boot, then inspect: sudo find /var/lib/systemd/pstore -type f"
	log_info "If systemd-pstore did not archive the record, also check: sudo ls -la /sys/fs/pstore"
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

# Apply pending_append_kernel_arguments and
# pending_delete_kernel_arguments in one bootloader operation. One
# rpm-ostree kargs call creates one deployment transaction. No-op
# when both change sets are empty.
host_kernel_arguments_apply_changes() {
	local kernel_argument_token
	local rpm_ostree_kargs_options=()
	local grubby_update_options=()
	local append_arguments_text=""
	local delete_arguments_text=""
	if [[ "${#pending_append_kernel_arguments[@]}" -eq 0 && "${#pending_delete_kernel_arguments[@]}" -eq 0 ]]; then
		log_info "Staged kernel arguments already match. No bootloader transaction needed."
		return 0  # nothing to change
	else
		if [[ "${bootloader_backend_name}" == "${bootloader_backend_rpm_ostree_name}" ]]; then
			for kernel_argument_token in "${pending_append_kernel_arguments[@]}"; do
				rpm_ostree_kargs_options+=("--append-if-missing=${kernel_argument_token}")
			done
			for kernel_argument_token in "${pending_delete_kernel_arguments[@]}"; do
				rpm_ostree_kargs_options+=("--delete-if-present=${kernel_argument_token}")
			done
			log_info "Applying kernel argument changes in one rpm-ostree kargs transaction."
			"${rpm_ostree_executable_name}" kargs "${rpm_ostree_kargs_options[@]}"
			return 0  # rpm-ostree transaction finished
		else
			for kernel_argument_token in "${pending_append_kernel_arguments[@]}"; do
				if [[ -z "${append_arguments_text}" ]]; then
					append_arguments_text="${kernel_argument_token}"
				else
					append_arguments_text="${append_arguments_text} ${kernel_argument_token}"
				fi
			done
			for kernel_argument_token in "${pending_delete_kernel_arguments[@]}"; do
				if [[ -z "${delete_arguments_text}" ]]; then
					delete_arguments_text="${kernel_argument_token}"
				else
					delete_arguments_text="${delete_arguments_text} ${kernel_argument_token}"
				fi
			done
			grubby_update_options=("--update-kernel=${grubby_update_kernel_selector}")
			if [[ -n "${append_arguments_text}" ]]; then
				grubby_update_options+=("--args=${append_arguments_text}")
			else
				:
			fi
			if [[ -n "${delete_arguments_text}" ]]; then
				grubby_update_options+=("--remove-args=${delete_arguments_text}")
			else
				:
			fi
			log_info "Applying kernel argument changes in one grubby update."
			"${grubby_executable_name}" "${grubby_update_options[@]}"
			return 0  # grubby update finished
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
		log_error "${grubby_executable_name} --info=DEFAULT failed."
		exit 1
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

# Load staged (next-boot) kernel arguments into
# staged_kernel_arguments_text from rpm-ostree or grubby.
host_read_staged_kernel_arguments() {
	if [[ "${bootloader_backend_name}" == "${bootloader_backend_rpm_ostree_name}" ]]; then
		staged_kernel_arguments_text="$("${rpm_ostree_executable_name}" kargs)"
		return 0  # rpm-ostree kargs listed
	else
		host_read_grubby_default_arguments
		return 0  # grubby DEFAULT parsed
	fi
}

# Refuse to proceed while rpm-ostreed reports a busy transaction.
# Runs before staged-karg planning, so even a no-op rerun exits 1.
# Grubby has no daemon transaction state.
host_require_bootloader_idle() {
	local rpm_ostree_status_text
	if [[ "${bootloader_backend_name}" == "${bootloader_backend_rpm_ostree_name}" ]]; then
		if rpm_ostree_status_text="$("${rpm_ostree_executable_name}" status 2>/dev/null)"; then
			if [[ "${rpm_ostree_status_text}" == *"${rpm_ostree_status_busy_marker}"* ]]; then
				log_error "${rpm_ostree_executable_name} is busy (${rpm_ostree_status_busy_marker}). Wait for the active transaction to finish, then retry."
				exit 1
			else
				return 0  # rpm-ostree is idle
			fi
		else
			log_error "${rpm_ostree_executable_name} status failed."
			exit 1
		fi
	else
		return 0  # grubby backend has no daemon transaction
	fi
}

# =============================================================================
# CAPTURE ACTIONS
# =============================================================================

# Build the pending append and delete lists for the capture setup.
# Uses staged_kernel_arguments_text and logs the planned changes
# without touching the bootloader.
host_plan_capture_kernel_argument_changes() {
	pending_append_kernel_arguments=()
	pending_delete_kernel_arguments=()
	local kernel_argument_token
	for kernel_argument_token in "${capture_kernel_arguments[@]}"; do
		if karg_text_contains_token \
			"${staged_kernel_arguments_text}" \
			"${kernel_argument_token}"; then
			log_info "Capture kernel argument already staged: ${kernel_argument_token}."
		else
			log_info "Will add capture kernel argument: ${kernel_argument_token}."
			pending_append_kernel_arguments+=("${kernel_argument_token}")
		fi
	done
	for kernel_argument_token in "${stock_console_kernel_arguments[@]}"; do
		if karg_text_contains_token \
			"${staged_kernel_arguments_text}" \
			"${kernel_argument_token}"; then
			log_info "Stock console kernel argument already staged: ${kernel_argument_token}."
		else
			log_info "Will restore stock console kernel argument: ${kernel_argument_token}."
			pending_append_kernel_arguments+=("${kernel_argument_token}")
		fi
	done
	for kernel_argument_token in "${retired_capture_kernel_arguments[@]}"; do
		if karg_text_contains_token \
			"${staged_kernel_arguments_text}" \
			"${kernel_argument_token}"; then
			log_info "Will remove retired capture kernel argument: ${kernel_argument_token}."
			pending_delete_kernel_arguments+=("${kernel_argument_token}")
		else
			log_info "Retired capture kernel argument already absent: ${kernel_argument_token}."
		fi
	done
}

# Tell the user to reboot when live cmdline does not yet have every
# capture argument, lacks a stock console argument, or still has a
# retired capture argument.
host_report_reboot_if_live_mismatch() {
	local live_arguments_match=1
	local kernel_argument_token
	for kernel_argument_token in "${capture_kernel_arguments[@]}"; do
		if karg_text_contains_token \
			"${live_kernel_arguments_text}" \
			"${kernel_argument_token}"; then
			:
		else
			live_arguments_match=0
		fi
	done
	for kernel_argument_token in "${stock_console_kernel_arguments[@]}"; do
		if karg_text_contains_token \
			"${live_kernel_arguments_text}" \
			"${kernel_argument_token}"; then
			:
		else
			live_arguments_match=0
		fi
	done
	for kernel_argument_token in "${retired_capture_kernel_arguments[@]}"; do
		if karg_text_contains_token \
			"${live_kernel_arguments_text}" \
			"${kernel_argument_token}"; then
			live_arguments_match=0
		else
			:
		fi
	done
	if [[ "${live_arguments_match}" -eq 1 ]]; then
		log_info "Live kernel arguments already match. No reboot needed for this capture setup."
		return 0  # live already applied
	else
		log_info "Reboot required before all capture kernel arguments are live, stock console arguments are present, and retired capture arguments are gone."
		return 0  # staged changed; reboot still needed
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

main "$@"
