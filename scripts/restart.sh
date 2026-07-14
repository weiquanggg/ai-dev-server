#!/bin/bash
# =============================================================================
# ai-dev-server restart.sh
# =============================================================================
# Description:
#   Stops and then starts the llama-server.
#
# Usage:
#   /opt/ai-dev-server/scripts/restart.sh
#   /opt/ai-dev-server/scripts/restart.sh [model_path]
# =============================================================================

set -euo pipefail

# --- Locate project root ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# --- Source common functions -----------------------------------------------
source "${PROJECT_ROOT}/bin/common.sh"
load_config

main() {
    log_section "Restarting ai-dev-server"

    log_info "Stopping current server..."
    "${SCRIPT_DIR}/stop.sh" --force || log_warn "Stop returned non-zero, continuing..."

    # Small delay to ensure port is freed
    sleep 2

    log_info "Starting server..."
    "${SCRIPT_DIR}/start.sh" "$@"
}

main "$@"
