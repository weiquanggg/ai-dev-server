#!/bin/bash
# =============================================================================
# ai-dev-server web-stop.sh
# =============================================================================
# Description:
#   Stops the Web Control Plane process (FastAPI on port 8088).
#
# Usage:
#   /opt/ai-dev-server/scripts/web-stop.sh
#   /opt/ai-dev-server/scripts/web-stop.sh --force
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${PROJECT_ROOT}/bin/common.sh"
load_config

readonly WEB_PID_FILE="${RUNTIME_DIR}/web.pid"

main() {
    local force="${1:-}"
    log_section "Stopping Web Control Plane"

    local pid=""
    if [[ -f "${WEB_PID_FILE}" ]]; then
        pid="$(cat "${WEB_PID_FILE}")"
        if ! kill -0 "${pid}" 2>/dev/null; then
            log_info "Stale PID, removing"; rm -f "${WEB_PID_FILE}"; pid=""
        fi
    fi

    if [[ -z "${pid}" ]]; then
        pid="$(pgrep -f 'web/app.py' 2>/dev/null | head -1 || true)"
    fi

    if [[ -z "${pid}" ]]; then
        log_info "Web Control Plane is not running"; return 0
    fi

    log_info "Stopping PID ${pid}..."
    kill -TERM "${pid}" 2>/dev/null || true

    local waited=0
    while [[ ${waited} -lt 5 ]]; do
        sleep 1; waited=$((waited + 1))
        if ! kill -0 "${pid}" 2>/dev/null; then
            log_ok "Web Control Plane stopped"; rm -f "${WEB_PID_FILE}"; return 0
        fi
    done

    if [[ "${force}" == "--force" ]] || [[ "${force}" == "-f" ]]; then
        kill -9 "${pid}" 2>/dev/null || true; sleep 1
    fi
    rm -f "${WEB_PID_FILE}"
    log_ok "Web Control Plane stopped"
}

main "$@"
