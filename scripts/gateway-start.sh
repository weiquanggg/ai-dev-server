#!/bin/bash
# =============================================================================
# ai-dev-server gateway-start.sh
# =============================================================================
# Description:
#   Starts the LiteLLM proxy gateway on 0.0.0.0:4000.
#   Proxies requests to llama-server on 127.0.0.1:8080.
#   Writes PID to runtime/litellm.pid.
#
# Usage:
#   /opt/ai-dev-server/scripts/gateway-start.sh
# =============================================================================

set -euo pipefail

# --- Locate project root ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# --- Source common functions -----------------------------------------------
source "${PROJECT_ROOT}/bin/common.sh"
load_config

# --- Configuration ---------------------------------------------------------
readonly LITELLM_CONFIG="${PROJECT_ROOT}/config/litellm.yaml"
readonly LITELLM_PORT=4000
readonly LITELLM_HOST="0.0.0.0"
readonly LITELLM_LOG="${LOG_DIR}/litellm.log"
readonly LITELLM_PID_FILE="${RUNTIME_DIR}/litellm.pid"

# LiteLLM binary (installed via pip to ~/.local/bin)
LITELLM_BIN=""
_find_litellm() {
    for candidate in \
        "${HOME}/.local/bin/litellm" \
        /usr/local/bin/litellm \
        /usr/bin/litellm; do
        if [[ -x "${candidate}" ]]; then
            echo "${candidate}"
            return
        fi
    done
    # Fallback: use PATH
    if command_exists litellm; then
        echo "litellm"
        return
    fi
    echo ""
}

main() {
    log_section "Starting LiteLLM Gateway"

    LITELLM_BIN="$(_find_litellm)"
    if [[ -z "${LITELLM_BIN}" ]]; then
        die "litellm binary not found. Install: pip install 'litellm[proxy]'" 2
    fi
    log_info "LiteLLM binary: ${LITELLM_BIN}"

    # Check config
    if [[ ! -f "${LITELLM_CONFIG}" ]]; then
        die "LiteLLM config not found: ${LITELLM_CONFIG}" 3
    fi

    # Ensure llama-server is running
    if ! is_port_in_use "${PORT:-8080}"; then
        log_warn "llama-server is not running on port ${PORT:-8080}"
        log_info "Start it first: /opt/ai-dev-server/scripts/start.sh"
    fi

    # Check if already running
    if [[ -f "${LITELLM_PID_FILE}" ]]; then
        local old_pid
        old_pid="$(cat "${LITELLM_PID_FILE}")"
        if kill -0 "${old_pid}" 2>/dev/null; then
            die "LiteLLM is already running (PID: ${old_pid}). Use gateway-stop.sh first." 4
        fi
        log_warn "Stale PID file, removing..."
        rm -f "${LITELLM_PID_FILE}"
    fi

    # Check port
    if is_port_in_use "${LITELLM_PORT}"; then
        log_warn "Port ${LITELLM_PORT} is already in use:"
        ss -tlnp | grep ":${LITELLM_PORT} "
        die "Port ${LITELLM_PORT} is occupied." 5
    fi

    # Ensure directories
    ensure_dir "${LOG_DIR}"
    ensure_dir "${RUNTIME_DIR}"

    log_info "Starting LiteLLM proxy..."
    log_info "  Host:   ${LITELLM_HOST}:${LITELLM_PORT}"
    log_info "  Config: ${LITELLM_CONFIG}"
    log_info "  Log:    ${LITELLM_LOG}"

    nohup "${LITELLM_BIN}" \
        --config "${LITELLM_CONFIG}" \
        --host "${LITELLM_HOST}" \
        --port "${LITELLM_PORT}" \
        &> "${LITELLM_LOG}" &
    local pid=$!

    echo "${pid}" > "${LITELLM_PID_FILE}"
    log_info "LiteLLM started (PID: ${pid})"

    # Wait for readiness
    log_info "Waiting for LiteLLM to become ready..."
    local max_wait=30
    local waited=0
    local interval=2

    while [[ ${waited} -lt ${max_wait} ]]; do
        sleep "${interval}"
        waited=$((waited + interval))

        if ! kill -0 "${pid}" 2>/dev/null; then
            log_error "LiteLLM exited unexpectedly. Last 20 lines:"
            tail -20 "${LITELLM_LOG}"
            rm -f "${LITELLM_PID_FILE}"
            exit 6
        fi

        if curl -s --max-time 3 "http://127.0.0.1:${LITELLM_PORT}/health" > /dev/null 2>&1; then
            log_ok "LiteLLM is ready (PID: ${pid})"
            log_info "API URL: http://$(get_primary_ip):${LITELLM_PORT}"
            return 0
        fi
    done

    log_error "Timeout waiting for LiteLLM. Last 20 lines:"
    tail -20 "${LITELLM_LOG}"
    die "LiteLLM did not become ready within ${max_wait} seconds" 7
}

main "$@"
