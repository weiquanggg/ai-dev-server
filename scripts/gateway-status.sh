#!/bin/bash
# =============================================================================
# ai-dev-server gateway-status.sh
# =============================================================================
# Description:
#   Displays LiteLLM gateway status including PID, port, and health.
#
# Usage:
#   /opt/ai-dev-server/scripts/gateway-status.sh
#   /opt/ai-dev-server/scripts/gateway-status.sh [--json]
# =============================================================================

set -euo pipefail

# --- Locate project root ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# --- Source common functions -----------------------------------------------
source "${PROJECT_ROOT}/bin/common.sh"
load_config

# --- Configuration ---------------------------------------------------------
readonly LITELLM_PORT=4000
readonly LITELLM_PID_FILE="${RUNTIME_DIR}/litellm.pid"

# --- JSON output -----------------------------------------------------------
output_json() {
    local status="stopped"
    local pid="null"

    if [[ -f "${LITELLM_PID_FILE}" ]]; then
        pid="$(cat "${LITELLM_PID_FILE}")"
        if kill -0 "${pid}" 2>/dev/null; then
            status="running"
        else
            status="stale_pid"
        fi
    fi

    local port_open="false"
    is_port_in_use "${LITELLM_PORT}" && port_open="true"

    local health="N/A"
    if [[ "${port_open}" == "true" ]]; then
        local h
        h="$(curl -s --max-time 3 "http://127.0.0.1:${LITELLM_PORT}/health" 2>/dev/null || echo '')"
        [[ -n "${h}" ]] && health="${h}"
    fi

    local ip
    ip="$(get_primary_ip)"

    cat << EOF
{
  "service": "litellm",
  "status": "${status}",
  "pid": ${pid},
  "port": ${LITELLM_PORT},
  "port_open": ${port_open},
  "health": "${health}",
  "api_url": "http://${ip}:${LITELLM_PORT}"
}
EOF
}

# --- Human output ----------------------------------------------------------
output_human() {
    log_section "LiteLLM Gateway Status"

    # Process
    if [[ -f "${LITELLM_PID_FILE}" ]]; then
        local pid
        pid="$(cat "${LITELLM_PID_FILE}")"
        if kill -0 "${pid}" 2>/dev/null; then
            log_ok "Status: RUNNING (PID: ${pid})"
            local lt
            lt="$(ps -o etimes= -p "${pid}" 2>/dev/null | tr -d ' ' || echo 0)"
            log_info "Uptime: $(format_duration "${lt}")"
        else
            log_warn "Status: STALE PID (${pid})"
        fi
    else
        log_info "Status: STOPPED"
    fi

    # Port
    if is_port_in_use "${LITELLM_PORT}"; then
        log_ok "Port ${LITELLM_PORT}: LISTENING"
    else
        log_info "Port ${LITELLM_PORT}: CLOSED"
    fi

    # Health
    if is_port_in_use "${LITELLM_PORT}"; then
        local health_resp
        health_resp="$(curl -s --max-time 5 "http://127.0.0.1:${LITELLM_PORT}/health" 2>/dev/null || echo "unreachable")"
        log_info "Health: ${health_resp}"

        # Test /v1/models
        local models_resp
        models_resp="$(curl -s --max-time 5 "http://127.0.0.1:${LITELLM_PORT}/v1/models" 2>/dev/null || echo "")"
        if echo "${models_resp}" | grep -q '"object"'; then
            log_ok "/v1/models: accessible"
            echo "${models_resp}" | python3 -c "
import json,sys
d=json.load(sys.stdin)
for m in d.get('data',[]):
    print(f'  - {m[\"id\"]:30s} (owned by: {m.get(\"owned_by\",\"?\")})')
" 2>/dev/null || echo "${models_resp}"
        else
            log_warn "/v1/models: not available"
        fi
    fi

    local ip
    ip="$(get_primary_ip)"
    log_info "API URL: http://${ip}:${LITELLM_PORT}"
}

main() {
    if [[ "${1:-}" == "--json" ]] || [[ "${1:-}" == "-j" ]]; then
        output_json
    else
        output_human
    fi
}

main "$@"
