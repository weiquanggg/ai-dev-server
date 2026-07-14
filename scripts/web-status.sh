#!/bin/bash
# =============================================================================
# ai-dev-server web-status.sh
# =============================================================================
# Description:
#   Displays Web Control Plane status: PID, port, health.
#
# Usage:
#   /opt/ai-dev-server/scripts/web-status.sh
#   /opt/ai-dev-server/scripts/web-status.sh [--json]
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${PROJECT_ROOT}/bin/common.sh"
load_config

readonly WEB_PORT="${WEB_PORT:-8088}"
readonly WEB_PID_FILE="${RUNTIME_DIR}/web.pid"

main() {
    local pid=""
    if [[ -f "${WEB_PID_FILE}" ]]; then
        pid="$(cat "${WEB_PID_FILE}")"
        kill -0 "${pid}" 2>/dev/null || pid=""
    fi

    if [[ "${1:-}" == "--json" ]]; then
        local port_open="false"; is_port_in_use "${WEB_PORT}" && port_open="true"
        local health="N/A"
        [[ "${port_open}" == "true" ]] && health="$(curl -s --max-time 3 "http://127.0.0.1:${WEB_PORT}/api/status" >/dev/null 2>&1 && echo 'ok' || echo 'error')"
        echo "{\"status\":\"$([[ -n \"${pid}\" ]] && echo 'running' || echo 'stopped')\",\"pid\":${pid:-null},\"port\":${WEB_PORT},\"port_open\":${port_open},\"health\":\"${health}\",\"url\":\"http://$(get_primary_ip):${WEB_PORT}\"}"
    else
        log_section "Web Control Plane"
        if [[ -n "${pid}" ]]; then
            log_ok "Status: RUNNING (PID: ${pid})"; local lt; lt="$(ps -o etimes= -p "${pid}" 2>/dev/null | tr -d ' ' || echo 0)"; log_info "Uptime: $(format_duration "${lt}")"
        else
            log_info "Status: STOPPED"
        fi
        if is_port_in_use "${WEB_PORT}"; then log_ok "Port ${WEB_PORT}: LISTENING"; else log_info "Port ${WEB_PORT}: CLOSED"; fi
        log_info "URL: http://$(get_primary_ip):${WEB_PORT}"
    fi
}

main "$@"
