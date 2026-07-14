#!/bin/bash
# =============================================================================
# ai-dev-server restore.sh
# =============================================================================
# Description:
#   Restores configuration, scripts, and models from a previous backup.
#   Lists available backups if no specific backup is provided.
#
# Usage:
#   /opt/ai-dev-server/scripts/restore.sh                       # List backups
#   /opt/ai-dev-server/scripts/restore.sh <backup_file>         # Restore specific backup
#   /opt/ai-dev-server/scripts/restore.sh --latest              # Restore latest backup
# =============================================================================

set -euo pipefail

# --- Locate project root ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# --- Source common functions -----------------------------------------------
source "${PROJECT_ROOT}/bin/common.sh"
load_config

# --- Configuration ---------------------------------------------------------
readonly BACKUP_DIR="${PROJECT_ROOT}/backups"

# --- List available backups ------------------------------------------------
list_backups() {
    log_section "Available Backups"
    log_info "Backup directory: ${BACKUP_DIR}"

    local count=0
    for backup in "${BACKUP_DIR}"/*.tar.gz; do
        if [[ -f "${backup}" ]]; then
            count=$((count + 1))
            local name size
            name="$(basename "${backup}")"
            size="$(du -h "${backup}" 2>/dev/null | cut -f1 || echo "unknown")"
            echo -e "  ${COLOR_GREEN}[${count}]${COLOR_RESET} ${name} (${size})"
        fi
    done

    if [[ ${count} -eq 0 ]]; then
        log_warn "No backups found in ${BACKUP_DIR}"
        exit 2
    fi

    echo ""
    log_info "To restore: ${0} <backup_filename>"
    log_info "To restore latest: ${0} --latest"
}

# --- Perform restore -------------------------------------------------------
do_restore() {
    local backup_file="$1"

    if [[ ! -f "${backup_file}" ]]; then
        die "Backup file not found: ${backup_file}" 3
    fi

    log_section "Restoring from Backup"
    log_info "Backup file: ${backup_file}"
    log_info "Size: $(du -h "${backup_file}" | cut -f1)"

    # Warn about overwriting
    log_warn "This will overwrite existing files in:"
    log_warn "  - ${PROJECT_ROOT}/config"
    log_warn "  - ${PROJECT_ROOT}/scripts"
    log_warn "  - ${PROJECT_ROOT}/bin"
    log_warn "  - ${PROJECT_ROOT}/docs"
    log_warn "  - ${PROJECT_ROOT}/services"

    echo ""
    read -r -p "Proceed with restore? [y/N] " confirm
    if [[ "${confirm}" != "y" ]] && [[ "${confirm}" != "Y" ]]; then
        log_info "Restore cancelled."
        exit 0
    fi

    # Stop server if running
    if pgrep -f 'llama-server' > /dev/null 2>&1; then
        log_info "Stopping running server..."
        "${SCRIPT_DIR}/stop.sh" --force || true
    fi

    # Extract
    log_info "Extracting backup..."
    if tar -xzf "${backup_file}" -C / 2>/dev/null; then
        log_ok "Restore complete from: ${backup_file}"
    else
        die "Failed to extract backup." 4
    fi
}

# --- Main ------------------------------------------------------------------
main() {
    ensure_dir "${BACKUP_DIR}"

    if [[ -z "${1:-}" ]]; then
        list_backups
        exit 0
    fi

    local target="$1"
    if [[ "${target}" == "--latest" ]] || [[ "${target}" == "-l" ]]; then
        target="$(ls -t "${BACKUP_DIR}"/*.tar.gz 2>/dev/null | head -1)"
        if [[ -z "${target}" ]]; then
            die "No backups found." 5
        fi
        do_restore "${target}"
    elif [[ -f "${target}" ]]; then
        do_restore "${target}"
    elif [[ -f "${BACKUP_DIR}/${target}" ]]; then
        do_restore "${BACKUP_DIR}/${target}"
    else
        die "Backup not found: ${target}" 6
    fi
}

main "$@"
