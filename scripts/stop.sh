#!/bin/bash
# =============================================================================
# ai-dev-server stop.sh
# =============================================================================
# Description:
#   Gracefully stops the running llama-server instance.
#   Reads PID from runtime/llama.pid, falls back to pgrep.
#   Falls back to SIGKILL if SIGTERM doesn't work.
#
# Usage:
#   /opt/ai-dev-server/scripts/stop.sh
#   /opt/ai-dev-server/scripts/stop.sh [--force]
# =============================================================================

set -euo pipefail

# --- Locate project root ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# --- Source common functions -----------------------------------------------
source "${PROJECT_ROOT}/bin/common.sh"
load_config

main() {
    local force="${1:-}"

    log_section "Stopping ai-dev-server"

    # Try PID file first, then fall back to pgrep
    local pids=""
    local pid_from_file
    pid_from_file="$(read_pid)"

    if [[ -n "${pid_from_file}" ]] && kill -0 "${pid_from_file}" 2>/dev/null; then
        pids="${pid_from_file}"
        log_info "Found PID from ${PID_FILE}: ${pid_from_file}"
    else
        if [[ -n "${pid_from_file}" ]]; then
            log_warn "Stale PID in ${PID_FILE}: ${pid_from_file}"
        fi
        # Fallback to pgrep
        pids="$(pgrep -f 'llama-server' 2>/dev/null || true)"
        if [[ -n "${pids}" ]]; then
            log_info "Found llama-server via pgrep: ${pids}"
        fi
    fi

    if [[ -z "${pids}" ]]; then
        log_info "No llama-server processes found."
        remove_pid
        return 0
    fi

    # Try graceful shutdown via SIGTERM
    for pid in ${pids}; do
        log_info "Sending SIGTERM to PID ${pid}..."
        kill -TERM "${pid}" 2>/dev/null || true
    done

    # Wait up to 10 seconds for graceful exit
    local waited=0
    while [[ ${waited} -lt 10 ]]; do
        sleep 1
        waited=$((waited + 1))
        if ! pgrep -f 'llama-server' > /dev/null 2>&1; then
            log_ok "All llama-server processes stopped gracefully."
            remove_pid
            return 0
        fi
    done

    # Force kill
    if [[ "${force}" == "--force" ]] || [[ "${force}" == "-f" ]]; then
        pids="$(pgrep -f 'llama-server' 2>/dev/null || true)"
        if [[ -n "${pids}" ]]; then
            log_warn "Force killing remaining processes..."
            for pid in ${pids}; do
                kill -9 "${pid}" 2>/dev/null || true
            done
            sleep 1

            if pgrep -f 'llama-server' > /dev/null 2>&1; then
                die "Failed to stop all llama-server processes." 9
            fi
        fi
    else
        log_warn "Processes did not stop gracefully. Use --force to force kill:"
        log_warn "  ${0} --force"
        return 1
    fi

    remove_pid
    log_ok "All llama-server processes stopped."
}

main "$@"
