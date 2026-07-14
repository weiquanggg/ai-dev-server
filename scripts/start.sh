#!/bin/bash
# =============================================================================
# ai-dev-server start.sh
# =============================================================================
# Description:
#   Starts the llama-server using the current model from runtime/current-model
#   and model definitions from config/models.yaml.
#   Falls back to auto-detecting a .gguf file if current-model is not set.
#   Writes PID to runtime/llama.pid. Performs health checks after startup.
#
# Usage:
#   /opt/ai-dev-server/scripts/start.sh
# =============================================================================

set -euo pipefail

# --- Locate project root ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# --- Source common functions -----------------------------------------------
source "${PROJECT_ROOT}/bin/common.sh"
load_config

# --- Configuration ---------------------------------------------------------
readonly LLAMA_BIN="${LLAMA_SERVER}"
readonly MODEL_DIR="${MODEL_DIR}"
readonly HOST="${HOST}"
readonly PORT="${PORT}"
readonly CONTEXT_DEFAULT="${CONTEXT}"
readonly GPU_LAYERS="${GPU_LAYERS}"
readonly THREADS="${THREADS}"

# --- Resolve model to start ------------------------------------------------
resolve_start_model() {
    local model_name model_file model_context

    # 1) Try runtime/current-model + models.yaml
    model_name="$(current_model_name)"

    if [[ -n "${model_name}" ]]; then
        if ! model_file="$(resolve_model_file "${model_name}")"; then
            log_error "Model '${model_name}' not found in ${MODELS_YAML}"
            log_info "Available models:"
            parse_models_yaml 2>/dev/null | while IFS='|' read -r n f c d; do
                echo "  - ${n} (${f})"
            done
            die "Cannot start: current model '${model_name}' is not registered." 3
        fi

        log_info "Current model: ${model_name}"

        # Check for model-specific context override
        model_context="$(resolve_model_context "${model_name}" || echo "")"
        if [[ -n "${model_context}" ]]; then
            CONTEXT_TO_USE="${model_context}"
            log_info "Model context override: ${model_context}"
        else
            CONTEXT_TO_USE="${CONTEXT_DEFAULT}"
        fi
    else
        # 2) Fallback: auto-detect first .gguf
        log_warn "No current model set (${CURRENT_MODEL_FILE} is empty)"
        log_info "Falling back to auto-detection..."

        model_file="$(ls "${MODEL_DIR}"/*.gguf 2>/dev/null | head -1 || true)"
        if [[ -z "${model_file}" ]]; then
            die "No GGUF models found in ${MODEL_DIR}" 4
        fi
        CONTEXT_TO_USE="${CONTEXT_DEFAULT}"
    fi

    # Verify file exists
    if [[ ! -f "${model_file}" ]]; then
        die "Model file not found: ${model_file}" 5
    fi

    MODEL_FILE="${model_file}"
    export MODEL_FILE
    CONTEXT_TO_USE="${CONTEXT_TO_USE}"
    export CONTEXT_TO_USE
}

main() {
    log_section "Starting ai-dev-server"

    # Rotate logs before starting
    rotate_log

    # Resolve model
    resolve_start_model

    log_info "Model: ${MODEL_FILE}"
    log_info "Context: ${CONTEXT_TO_USE}"

    # Ensure directories exist
    ensure_dir "${LOG_DIR}"
    ensure_dir "${RUNTIME_DIR}"

    # Check if already running (via PID file)
    if is_pid_alive; then
        local old_pid
        old_pid="$(read_pid)"
        die "llama-server is already running (PID: ${old_pid}). Use stop.sh first." 6
    fi
    remove_pid

    # Check port conflict
    if is_port_in_use "${PORT}"; then
        log_warn "Port ${PORT} is already in use:"
        ss -tlnp | grep ":${PORT} "
        die "Port ${PORT} is occupied. Please free it before starting." 7
    fi

    # Verify llama-server binary
    if [[ ! -x "${LLAMA_BIN}" ]]; then
        die "llama-server binary not found or not executable: ${LLAMA_BIN}" 8
    fi

    # Start the server
    log_info "Starting llama-server..."
    log_info "  Host:    ${HOST}:${PORT}"
    log_info "  Context: ${CONTEXT_TO_USE}"
    log_info "  GPU:     ${GPU_LAYERS} layers"
    log_info "  Threads: ${THREADS}"
    log_info "  Log:     ${LOG_FILE}"

    nohup "${LLAMA_BIN}" \
        -m "${MODEL_FILE}" \
        --host "${HOST}" \
        --port "${PORT}" \
        -c "${CONTEXT_TO_USE}" \
        -ngl "${GPU_LAYERS}" \
        -t "${THREADS}" \
        &> "${LOG_FILE}" &
    local pid=$!

    # Write PID
    write_pid "${pid}"

    # Wait for server to become ready
    log_info "Waiting for server to become ready (PID: ${pid})..."
    local max_wait=120
    local waited=0
    local interval=3

    while [[ ${waited} -lt ${max_wait} ]]; do
        sleep "${interval}"
        waited=$((waited + interval))

        if ! kill -0 "${pid}" 2>/dev/null; then
            log_error "llama-server exited unexpectedly. Last 20 lines of log:"
            tail -20 "${LOG_FILE}"
            remove_pid
            exit 9
        fi

        if health_check_quick "${PORT}"; then
            log_ok "llama-server is ready (PID: ${pid})"
            log_info "API URL: http://$(get_primary_ip):${PORT}/v1"

            log_info "Running full health check..."
            health_check "${PORT}" || log_warn "Some health checks failed, server may need attention"
            return 0
        fi
    done

    log_error "Timeout waiting for server. Last 20 lines of log:"
    tail -20 "${LOG_FILE}"
    die "Server did not become ready within ${max_wait} seconds" 10
}

main "$@"
