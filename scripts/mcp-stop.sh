#!/bin/bash
# =============================================================================
# ai-dev-server mcp-stop.sh
# =============================================================================
# Description:
#   Stops running MCP server processes. Reads PID files from runtime/mcp/.
#   Falls back to pgrep if PID file is missing.
#
# Usage:
#   /opt/ai-dev-server/scripts/mcp-stop.sh                    # Stop all
#   /opt/ai-dev-server/scripts/mcp-stop.sh <server_name>      # Stop specific
#   /opt/ai-dev-server/scripts/mcp-stop.sh --force            # Force kill all
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${PROJECT_ROOT}/bin/common.sh"
load_config

readonly MCP_RUNTIME_DIR="${RUNTIME_DIR}/mcp"

# --- Stop a single MCP server ----------------------------------------------
stop_mcp_server() {
    local name="$1"
    local force="${2:-}"
    local pid_file="${MCP_RUNTIME_DIR}/${name}.pid"
    local log_file="${MCP_RUNTIME_DIR}/${name}.log"

    if [[ ! -f "${pid_file}" ]]; then
        log_info "MCP '${name}' is not running (no PID file)"
        return 0
    fi

    local pid
    pid="$(cat "${pid_file}")"

    if ! kill -0 "${pid}" 2>/dev/null; then
        log_info "MCP '${name}' PID ${pid} is already dead (stale PID)"
        rm -f "${pid_file}"
        return 0
    fi

    log_info "Stopping MCP '${name}' (PID: ${pid})..."
    kill -TERM "${pid}" 2>/dev/null || true

    # Wait for cleanup
    local waited=0
    while [[ ${waited} -lt 5 ]]; do
        sleep 1
        waited=$((waited + 1))
        if ! kill -0 "${pid}" 2>/dev/null; then
            log_ok "MCP '${name}' stopped"
            rm -f "${pid_file}"
            return 0
        fi
    done

    if [[ "${force}" == "--force" ]] || [[ "${force}" == "-f" ]]; then
        log_warn "Force killing MCP '${name}' (PID: ${pid})..."
        kill -9 "${pid}" 2>/dev/null || true
        sleep 1
    fi

    rm -f "${pid_file}"
    log_ok "MCP '${name}' stopped"
}

stop_all() {
    local force="${1:-}"
    log_section "Stopping MCP Servers"

    local count=0
    for pid_file in "${MCP_RUNTIME_DIR}"/*.pid; do
        if [[ -f "${pid_file}" ]]; then
            local name
            name="$(basename "${pid_file}" .pid)"
            stop_mcp_server "${name}" "${force}"
            count=$((count + 1))
        fi
    done

    if [[ ${count} -eq 0 ]]; then
        log_info "No MCP servers running"
    else
        log_info "Stopped ${count} MCP server(s)"
    fi
}

main() {
    ensure_dir "${MCP_RUNTIME_DIR}"

    if [[ -z "${1:-}" ]]; then
        stop_all
    elif [[ "$1" == "--force" ]] || [[ "$1" == "-f" ]]; then
        stop_all "--force"
    else
        stop_mcp_server "$1" "${2:-}"
    fi
}

main "$@"
