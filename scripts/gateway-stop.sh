#!/bin/bash
# =============================================================================
# ai-dev-server gateway-stop.sh
# =============================================================================
# Description:
#   Gracefully stops the running LiteLLM proxy gateway.
#   Reads PID from runtime/litellm.pid, falls back to pgrep.
#
# Usage:
#   /opt/ai-dev-server/scripts/gateway-stop.sh
#   /opt/ai-dev-server/scripts/gateway-stop.sh [--force]
# =============================================================================

set -euo pipefail

# --- Locate project root ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# --- Source common functions -----------------------------------------------
source "${PROJECT_ROOT}/bin/common.sh"
load_config

# --- Configuration ---------------------------------------------------------
readonly LITELLM_PID_FILE="${RUNTIME_DIR}/litellm.pid"

main() {
    local force="${1:-}"

    log_section "Stopping LiteLLM Gateway"

    local pids=""

    # Try PID file first
    if [[ -f "${LITELLM_PID_FILE}" ]]; then
        local pid_from_file
        pid_from_file="$(cat "${LITELLM_PID_FILE}")"
        if kill -0 "${pid_from_file}" 2>/dev/null; then
            pids="${pid_from_file}"
            log_info "Found PID from ${LITELLM_PID_FILE}: ${pid_from_file}"
        else
            log_warn "Stale PID in ${LITELLM_PID_FILE}: ${pid_from_file}"
        fi
    fi

    # Fallback to pgrep
    if [[ -z "${pids}" ]]; then
        pids="$(pgrep -f 'litellm.*--config' 2>/dev/null || true)"
        if [[ -n "${pids}" ]]; then
            log_info "Found litellm via pgrep: ${pids}"
        fi
    fi

    if [[ -z "${pids}" ]]; then
        log_info "No LiteLLM processes found."
        rm -f "${LITELLM_PID_FILE}"
        return 0
    fi

    # SIGTERM
    for pid in ${pids}; do
        log_info "Sending SIGTERM to PID ${pid}..."
        kill -TERM "${pid}" 2>/dev/null || true
    done

    # Wait
    local waited=0
    while [[ ${waited} -lt 10 ]]; do
        sleep 1
        waited=$((waited + 1))
        if ! pgrep -f 'litellm.*--config' > /dev/null 2>&1; then
            log_ok "LiteLLM stopped gracefully."
            rm -f "${LITELLM_PID_FILE}"
            return 0
        fi
    done

    # Force kill
    if [[ "${force}" == "--force" ]] || [[ "${force}" == "-f" ]]; then
        pids="$(pgrep -f 'litellm.*--config' 2>/dev/null || true)"
        if [[ -n "${pids}" ]]; then
            log_warn "Force killing..."
            for pid in ${pids}; do
                kill -9 "${pid}" 2>/dev/null || true
            done
            sleep 1
        fi
    else
        log_warn "Use --force to force kill"
        return 1
    fi

    rm -f "${LITELLM_PID_FILE}"
    log_ok "LiteLLM stopped."
}

main "$@"
