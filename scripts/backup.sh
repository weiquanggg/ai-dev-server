#!/bin/bash
# =============================================================================
# ai-dev-server backup.sh
# =============================================================================
# Description:
#   Creates a backup of configuration files, scripts, and optionally models.
#   Archives are stored in /opt/ai-dev-server/backups/.
#
# Usage:
#   /opt/ai-dev-server/scripts/backup.sh              # Backup config + scripts only
#   /opt/ai-dev-server/scripts/backup.sh --full       # Backup everything including models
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
readonly MODEL_DIR="${MODEL_DIR}"
readonly TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
readonly BACKUP_NAME="ai-dev-server-backup-${TIMESTAMP}"

main() {
    local mode="${1:-config}"

    log_section "Creating Backup"

    ensure_dir "${BACKUP_DIR}"

    local tar_file="${BACKUP_DIR}/${BACKUP_NAME}.tar.gz"
    local sources=(
        "${PROJECT_ROOT}/config"
        "${PROJECT_ROOT}/scripts"
        "${PROJECT_ROOT}/bin"
        "${PROJECT_ROOT}/docs"
        "${PROJECT_ROOT}/services"
        "${PROJECT_ROOT}/templates"
        "${PROJECT_ROOT}/mcp"
        "${PROJECT_ROOT}/memory"
        "${PROJECT_ROOT}/web"
        "${PROJECT_ROOT}/runtime/audit"
        "${PROJECT_ROOT}/runtime/statistics"
        "${PROJECT_ROOT}/VERSION"
        "${PROJECT_ROOT}/README.md"
    )

    if [[ "${mode}" == "--full" ]] || [[ "${mode}" == "-f" ]]; then
        log_info "Full backup mode: including models"
        sources+=("${MODEL_DIR}")
    else
        log_info "Config-only backup mode. Use --full to include models."
    fi

    log_info "Backup file: ${tar_file}"
    log_info "Included paths:"

    # Build list of existing paths
    local existing=()
    for src in "${sources[@]}"; do
        if [[ -e "${src}" ]]; then
            log_info "  - ${src}"
            existing+=("${src}")
        else
            log_warn "  - ${src} (skipped, does not exist)"
        fi
    done

    if [[ ${#existing[@]} -eq 0 ]]; then
        die "Nothing to backup." 10
    fi

    # Create tarball
    if tar -czf "${tar_file}" -C / "${existing[@]#/}" 2>/dev/null; then
        log_ok "Backup created: ${tar_file}"
        log_info "Size: $(du -h "${tar_file}" | cut -f1)"
    else
        die "Failed to create backup archive." 11
    fi
}

main "$@"
