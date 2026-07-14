#!/bin/bash
# =============================================================================
# ai-dev-server web-start.sh
# =============================================================================
# Description:
#   Starts the Web Control Plane (FastAPI) on 0.0.0.0:8088.
#   Writes PID to runtime/web.pid.
#
# Usage:
#   /opt/ai-dev-server/scripts/web-start.sh
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${PROJECT_ROOT}/bin/common.sh"
load_config

readonly WEB_PORT="${WEB_PORT:-8088}"
readonly WEB_PID_FILE="${RUNTIME_DIR}/web.pid"
readonly WEB_LOG="${LOG_DIR}/web.log"
readonly WEB_APP="${PROJECT_ROOT}/web/app.py"

main() {
    log_section "Starting Web Control Plane"

    ensure_dir "${LOG_DIR}"
    ensure_dir "${RUNTIME_DIR}"

    # Already running?
    if [[ -f "${WEB_PID_FILE}" ]]; then
        local old_pid; old_pid="$(cat "${WEB_PID_FILE}")"
        if kill -0 "${old_pid}" 2>/dev/null; then
            die "Web Control Plane already running (PID: ${old_pid})" 2
        fi
        rm -f "${WEB_PID_FILE}"
    fi

    # Port check
    if is_port_in_use "${WEB_PORT}"; then
        die "Port ${WEB_PORT} already in use" 3
    fi

    if [[ ! -f "${WEB_APP}" ]]; then
        die "Web app not found: ${WEB_APP}" 4
    fi

    log_info "Starting FastAPI on 0.0.0.0:${WEB_PORT}..."
    log_info "  App:  ${WEB_APP}"
    log_info "  Log:  ${WEB_LOG}"

    nohup python3 "${WEB_APP}" &> "${WEB_LOG}" &
    local pid=$!
    echo "${pid}" > "${WEB_PID_FILE}"

    # Wait for readiness
    local max_wait=15 waited=0
    while [[ ${waited} -lt ${max_wait} ]]; do
        sleep 1; waited=$((waited + 1))
        if ! kill -0 "${pid}" 2>/dev/null; then
            log_error "Web app exited. Last 10 lines:"; tail -10 "${WEB_LOG}"
            rm -f "${WEB_PID_FILE}"; exit 5
        fi
        if curl -s --max-time 2 "http://127.0.0.1:${WEB_PORT}/api/status" > /dev/null 2>&1; then
            log_ok "Web Control Plane ready (PID: ${pid})"
            log_info "URL: http://$(get_primary_ip):${WEB_PORT}"
            return 0
        fi
    done
    log_ok "Web Control Plane started (PID: ${pid}) — may still be loading"
    log_info "URL: http://$(get_primary_ip):${WEB_PORT}"
}

main "$@"
