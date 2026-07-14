#!/bin/bash
# =============================================================================
# ai-dev-server status.sh
# =============================================================================
# Description:
#   Displays comprehensive server status including:
#   - Server: PID, uptime, version
#   - Current model: name, file, context, description
#   - GPU: temperature, utilization, memory, power
#   - System: CPU, RAM, Disk
#   - Network: IP, port
#   - Health: /health, /v1/models, /v1/chat/completions
#   - Recent logs
#
# Usage:
#   /opt/ai-dev-server/scripts/status.sh
#   /opt/ai-dev-server/scripts/status.sh [--json]
# =============================================================================

set -euo pipefail

# --- Locate project root ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# --- Source common functions -----------------------------------------------
source "${PROJECT_ROOT}/bin/common.sh"
load_config

# --- Collect metrics -------------------------------------------------------
collect_metrics() {
    # GPU
    local gpu_raw
    gpu_raw="$(gpu_metrics)"
    if [[ -n "${gpu_raw}" ]]; then
        GPU_NAME="$(echo "${gpu_raw}" | cut -d'|' -f1)"
        GPU_MEM_USED="$(echo "${gpu_raw}" | cut -d'|' -f2)"
        GPU_MEM_TOTAL="$(echo "${gpu_raw}" | cut -d'|' -f3)"
        GPU_UTIL="$(echo "${gpu_raw}" | cut -d'|' -f4)"
        GPU_TEMP="$(echo "${gpu_raw}" | cut -d'|' -f5)"
        GPU_POWER="$(echo "${gpu_raw}" | cut -d'|' -f6)"
    else
        GPU_NAME="N/A"; GPU_MEM_USED="0"; GPU_MEM_TOTAL="0"
        GPU_UTIL="0"; GPU_TEMP="0"; GPU_POWER="0"
    fi

    # Process
    local pid
    pid="$(read_pid)"
    if [[ -n "${pid}" ]] && kill -0 "${pid}" 2>/dev/null; then
        SERVER_STATUS="running"
        SERVER_PID="${pid}"
    elif pgrep -f 'llama-server' > /dev/null 2>&1; then
        SERVER_STATUS="running_no_pid"
        SERVER_PID="$(pgrep -f 'llama-server' | head -1)"
    elif [[ -n "${pid}" ]]; then
        SERVER_STATUS="stale_pid"
        SERVER_PID="${pid}"
    else
        SERVER_STATUS="stopped"
        SERVER_PID=""
    fi

    # Model and context from running process
    if [[ -n "${SERVER_PID:-}" ]] && [[ "${SERVER_STATUS}" != "stale_pid" ]]; then
        LOADED_MODEL_PATH="$(loaded_model "${SERVER_PID}")"
        LOADED_CONTEXT="$(loaded_context "${SERVER_PID}")"
        SERVER_UPTIME="$(server_uptime "${SERVER_PID}")"
    else
        LOADED_MODEL_PATH=""; LOADED_CONTEXT=""; SERVER_UPTIME="N/A"
    fi

    # Current model from registry
    CURRENT_NAME="$(current_model_name)"
    if [[ -n "${CURRENT_NAME}" ]]; then
        # Look up description from YAML
        local entries
        mapfile -t entries < <(parse_models_yaml 2>/dev/null || true)
        CURRENT_DESC=""
        CURRENT_FILE=""
        CURRENT_CONTEXT=""
        for entry in "${entries[@]}"; do
            local n
            n="$(echo "${entry}" | cut -d'|' -f1)"
            if [[ "${n}" == "${CURRENT_NAME}" ]]; then
                CURRENT_FILE="$(echo "${entry}" | cut -d'|' -f2)"
                CURRENT_CONTEXT="$(echo "${entry}" | cut -d'|' -f3)"
                CURRENT_DESC="$(echo "${entry}" | cut -d'|' -f4)"
                break
            fi
        done
    else
        CURRENT_NAME=""; CURRENT_DESC=""; CURRENT_FILE=""; CURRENT_CONTEXT=""
    fi

    # CPU / RAM / Disk
    CPU_PCT="$(cpu_usage)"
    MEM_USAGE="$(mem_usage)"
    DISK_INFO="$(disk_usage)"

    # Port
    if is_port_in_use "${PORT}"; then
        PORT_STATUS="listening"
    else
        PORT_STATUS="closed"
    fi

    # Health
    if [[ "${PORT_STATUS}" == "listening" ]]; then
        if health_check_quick "${PORT}"; then
            HEALTH_STATUS="healthy"
        else
            HEALTH_STATUS="unhealthy"
        fi
    else
        HEALTH_STATUS="N/A"
    fi

    # LiteLLM gateway
    LITELLM_PORT=4000
    LITELLM_PID_FILE="${RUNTIME_DIR}/litellm.pid"
    if is_port_in_use "${LITELLM_PORT}"; then
        LITELLM_PORT_STATUS="listening"
        if curl -s --max-time 3 "http://127.0.0.1:${LITELLM_PORT}/health" > /dev/null 2>&1; then
            LITELLM_HEALTH="healthy"
        else
            LITELLM_HEALTH="unhealthy"
        fi
        if [[ -f "${LITELLM_PID_FILE}" ]]; then
            LITELLM_PID="$(cat "${LITELLM_PID_FILE}")"
            if kill -0 "${LITELLM_PID}" 2>/dev/null; then
                LITELLM_STATUS="running"
            else
                LITELLM_STATUS="stale_pid"
            fi
        else
            LITELLM_PID=""
            LITELLM_STATUS="running_no_pid"
        fi
    else
        LITELLM_PORT_STATUS="closed"
        LITELLM_HEALTH="N/A"
        LITELLM_STATUS="stopped"
        LITELLM_PID=""
    fi

    # MCP Runtime status
    MCP_RUNTIME_DIR="${RUNTIME_DIR}/mcp"
    MCP_RUNNING=0
    MCP_TOTAL=0
    MCP_STOPPED=0
    if [[ -d "${MCP_RUNTIME_DIR}" ]]; then
        while IFS='|' read -r name enabled desc command; do
            [[ -z "${name}" ]] && continue
            MCP_TOTAL=$((MCP_TOTAL + 1))
            local mp="${MCP_RUNTIME_DIR}/${name}.pid"
            if [[ -f "${mp}" ]]; then
                local mpid
                mpid="$(cat "${mp}" 2>/dev/null || true)"
                if [[ -n "${mpid}" ]] && kill -0 "${mpid}" 2>/dev/null; then
                    MCP_RUNNING=$((MCP_RUNNING + 1))
                else
                    MCP_STOPPED=$((MCP_STOPPED + 1))
                fi
            else
                MCP_STOPPED=$((MCP_STOPPED + 1))
            fi
        done < <(parse_mcp_yaml 2>/dev/null || true)
    fi

    # Primary IP
    PRIMARY_IP="$(get_primary_ip)"
}

# --- JSON output -----------------------------------------------------------
output_json() {
    collect_metrics

    cat << EOF
{
  "version": "$(cat "${PROJECT_ROOT}/VERSION" 2>/dev/null || echo "unknown")",
  "timestamp": "$(date -Iseconds)",
  "server": {
    "status": "${SERVER_STATUS}",
    "pid": ${SERVER_PID:-null},
    "uptime": "${SERVER_UPTIME}",
    "loaded_model": "${LOADED_MODEL_PATH:-null}",
    "context": "${LOADED_CONTEXT:-0}"
  },
  "current_model": {
    "name": "${CURRENT_NAME:-null}",
    "file": "${CURRENT_FILE:-null}",
    "context": "${CURRENT_CONTEXT:-null}",
    "description": "${CURRENT_DESC:-null}"
  },
  "gpu": {
    "name": "${GPU_NAME}",
    "memory_used_mb": ${GPU_MEM_USED},
    "memory_total_mb": ${GPU_MEM_TOTAL},
    "utilization_pct": ${GPU_UTIL},
    "temperature_c": ${GPU_TEMP},
    "power_watts": ${GPU_POWER}
  },
  "system": {
    "cpu_usage_pct": "${CPU_PCT}",
    "memory": "${MEM_USAGE}",
    "disk": "${DISK_INFO}"
  },
  "network": {
    "primary_ip": "${PRIMARY_IP}",
    "port": ${PORT},
    "port_status": "${PORT_STATUS}"
  },
  "health": {
    "status": "${HEALTH_STATUS}",
    "api_url": "http://${PRIMARY_IP}:${PORT}/v1"
  },
  "litellm": {
    "status": "${LITELLM_STATUS}",
    "pid": ${LITELLM_PID:-null},
    "port": ${LITELLM_PORT},
    "port_status": "${LITELLM_PORT_STATUS}",
    "health": "${LITELLM_HEALTH}",
    "api_url": "http://${PRIMARY_IP}:${LITELLM_PORT}"
  },
  "mcp_runtime": {
    "total_servers": ${MCP_TOTAL},
    "running": ${MCP_RUNNING},
    "stopped": ${MCP_STOPPED}
  }
}
EOF
}

# --- Human-readable output -------------------------------------------------
output_human() {
    collect_metrics

    echo ""
    echo "╔══════════════════════════════════════════════════════╗"
    echo "║          ai-dev-server Status                        ║"
    echo "╠══════════════════════════════════════════════════════╣"

    # Server section
    echo "║  Server                                              ║"
    printf "║  %-14s: %-35s ║\n" "Version" "$(cat "${PROJECT_ROOT}/VERSION" 2>/dev/null || echo "N/A")"

    case "${SERVER_STATUS}" in
        running|running_no_pid)
            printf "║  ${COLOR_GREEN}%-14s${COLOR_RESET}: %-35s ║\n" "Status" "RUNNING"
            printf "║  %-14s: %-35s ║\n" "PID" "${SERVER_PID}"
            printf "║  %-14s: %-35s ║\n" "Uptime" "${SERVER_UPTIME}"
            ;;
        stopped)
            printf "║  ${COLOR_YELLOW}%-14s${COLOR_RESET}: %-35s ║\n" "Status" "STOPPED"
            ;;
        stale_pid)
            printf "║  ${COLOR_RED}%-14s${COLOR_RESET}: %-35s ║\n" "Status" "STALE PID"
            ;;
    esac

    # Current model section
    echo "╠══════════════════════════════════════════════════════╣"
    echo "║  Current Model                                       ║"
    if [[ -n "${CURRENT_NAME}" ]]; then
        printf "║  %-14s: %-35s ║\n" "Name" "${CURRENT_NAME}"
        printf "║  %-14s: %-35s ║\n" "File" "${CURRENT_FILE:-N/A}"
        printf "║  %-14s: %-35s ║\n" "Context" "${CURRENT_CONTEXT:-default}"
        printf "║  %-14s: %-35s ║\n" "Description" "${CURRENT_DESC:-N/A}"
    else
        printf "║  %-14s: %-35s ║\n" "Name" "(not set)"
    fi

    # Running model info (if different)
    if [[ -n "${LOADED_MODEL_PATH:-}" ]]; then
        printf "║  %-14s: %-35s ║\n" "Loaded" "$(basename "${LOADED_MODEL_PATH}")"
        printf "║  %-14s: %-35s ║\n" "Ctx (loaded)" "${LOADED_CONTEXT:-N/A}"
    fi

    # GPU section
    echo "╠══════════════════════════════════════════════════════╣"
    echo "║  GPU                                                 ║"
    printf "║  %-14s: %-35s ║\n" "Device" "${GPU_NAME}"
    printf "║  %-14s: %-8s / %-21s ║\n" "Memory" "${GPU_MEM_USED}MB" "${GPU_MEM_TOTAL}MB"
    printf "║  %-14s: %-35s ║\n" "Utilization" "${GPU_UTIL}%"
    printf "║  %-14s: %-35s ║\n" "Temperature" "${GPU_TEMP}°C"
    printf "║  %-14s: %-35s ║\n" "Power" "${GPU_POWER}W"

    # System section
    echo "╠══════════════════════════════════════════════════════╣"
    echo "║  System                                              ║"
    printf "║  %-14s: %-35s ║\n" "CPU" "${CPU_PCT}%"
    printf "║  %-14s: %-35s ║\n" "RAM" "${MEM_USAGE}"
    printf "║  %-14s: %-35s ║\n" "Disk" "${DISK_INFO}"

    # Network section
    echo "╠══════════════════════════════════════════════════════╣"
    echo "║  Network                                             ║"
    printf "║  %-14s: %-35s ║\n" "IP" "${PRIMARY_IP}"
    printf "║  %-14s: %-35s ║\n" "Port" "${PORT}"
    case "${PORT_STATUS}" in
        listening) printf "║  ${COLOR_GREEN}%-14s${COLOR_RESET}: %-35s ║\n" "Port Status" "LISTENING" ;;
        *)         printf "║  ${COLOR_RED}%-14s${COLOR_RESET}: %-35s ║\n" "Port Status" "CLOSED" ;;
    esac

    # Health section
    echo "╠══════════════════════════════════════════════════════╣"
    echo "║  Health                                              ║"
    case "${HEALTH_STATUS}" in
        healthy)   printf "║  ${COLOR_GREEN}%-14s${COLOR_RESET}: %-35s ║\n" "API Health" "HEALTHY" ;;
        unhealthy) printf "║  ${COLOR_RED}%-14s${COLOR_RESET}: %-35s ║\n" "API Health" "UNHEALTHY" ;;
        *)         printf "║  %-14s: %-35s ║\n" "API Health" "${HEALTH_STATUS}" ;;
    esac
    printf "║  %-14s: %-35s ║\n" "API URL" "http://${PRIMARY_IP}:${PORT}/v1"

    # LiteLLM section
    echo "╠══════════════════════════════════════════════════════╣"
    echo "║  LiteLLM Gateway                                     ║"
    case "${LITELLM_STATUS}" in
        running|running_no_pid)
            printf "║  ${COLOR_GREEN}%-14s${COLOR_RESET}: %-35s ║\n" "Status" "RUNNING"
            printf "║  %-14s: %-35s ║\n" "PID" "${LITELLM_PID:-unknown}"
            ;;
        stopped) printf "║  ${COLOR_YELLOW}%-14s${COLOR_RESET}: %-35s ║\n" "Status" "STOPPED" ;;
        *)       printf "║  %-14s: %-35s ║\n" "Status" "${LITELLM_STATUS}" ;;
    esac
    printf "║  %-14s: %-35s ║\n" "Port" "${LITELLM_PORT}"
    case "${LITELLM_PORT_STATUS}" in
        listening) printf "║  ${COLOR_GREEN}%-14s${COLOR_RESET}: %-35s ║\n" "Port Status" "LISTENING" ;;
        *)         printf "║  ${COLOR_RED}%-14s${COLOR_RESET}: %-35s ║\n" "Port Status" "CLOSED" ;;
    esac
    case "${LITELLM_HEALTH}" in
        healthy)   printf "║  ${COLOR_GREEN}%-14s${COLOR_RESET}: %-35s ║\n" "Health" "HEALTHY" ;;
        unhealthy) printf "║  ${COLOR_RED}%-14s${COLOR_RESET}: %-35s ║\n" "Health" "UNHEALTHY" ;;
        *)         printf "║  %-14s: %-35s ║\n" "Health" "${LITELLM_HEALTH}" ;;
    esac
    printf "║  %-14s: %-35s ║\n" "API URL" "http://${PRIMARY_IP}:${LITELLM_PORT}"

    # MCP Runtime section
    echo "╠══════════════════════════════════════════════════════╣"
    echo "║  MCP Runtime                                         ║"
    printf "║  %-14s: %-35s ║\n" "Servers" "${MCP_TOTAL}"
    printf "║  ${COLOR_GREEN}%-14s${COLOR_RESET}: %-35s ║\n" "Running" "${MCP_RUNNING}"
    printf "║  ${COLOR_YELLOW}%-14s${COLOR_RESET}: %-35s ║\n" "Stopped" "${MCP_STOPPED}"

    # Agent Runtime section
    AGENT_CONFIG="${PROJECT_ROOT}/config/agent.yaml"
    AGENT_ROLES=0
    if [[ -f "${AGENT_CONFIG}" ]]; then
        AGENT_ROLES="$(grep -cE '^    [a-z]+:$' "${AGENT_CONFIG}" 2>/dev/null || echo 0)"
    fi
    AGENT_RUNTIME_OK=0
    [[ $(pgrep -c -f 'llama-server' 2>/dev/null || echo 0) -gt 0 ]] && AGENT_RUNTIME_OK=$((AGENT_RUNTIME_OK + 1))
    is_port_in_use 4000 && AGENT_RUNTIME_OK=$((AGENT_RUNTIME_OK + 1))

    echo "╠══════════════════════════════════════════════════════╣"
    echo "║  Agent Runtime                                       ║"
    printf "║  %-14s: %-35s ║\n" "Roles Defined" "${AGENT_ROLES} (coder/analyst/reviewer)"
    printf "║  %-14s: %-35s ║\n" "Inference" "llama-server :8080"
    printf "║  %-14s: %-35s ║\n" "Gateway" "LiteLLM :4000"
    printf "║  %-14s: %-35s ║\n" "Components OK" "${AGENT_RUNTIME_OK}/2"

    # Memory section
    local mem_files=0 mem_projects=0 mem_sessions=0
    local mem_dir="${PROJECT_ROOT}/memory"
    [[ -d "${mem_dir}" ]] && mem_files="$(find "${mem_dir}" -type f 2>/dev/null | wc -l)"
    [[ -d "${mem_dir}/projects" ]] && mem_projects="$(find "${mem_dir}/projects" -type f 2>/dev/null | wc -l)"
    [[ -d "${mem_dir}/sessions" ]] && mem_sessions="$(find "${mem_dir}/sessions" -type f 2>/dev/null | wc -l)"
    echo "╠══════════════════════════════════════════════════════╣"
    echo "║  Memory                                              ║"
    printf "║  %-14s: %-35s ║\n" "Total Files" "${mem_files}"
    printf "║  %-14s: %-35s ║\n" "Projects" "${mem_projects}"
    printf "║  %-14s: %-35s ║\n" "Sessions" "${mem_sessions}"

    # Metrics section
    local metric_total=0 metric_gpu=0
    if [[ -f "${RUNTIME_DIR}/metrics.json" ]]; then
        local msummary; msummary="$(metrics_summary_json)"
        metric_total="$(echo "${msummary}" | python3 -c "import json,sys;print(json.load(sys.stdin)['total'])" 2>/dev/null || echo 0)"
        metric_gpu="$(echo "${msummary}" | python3 -c "import json,sys;print(json.load(sys.stdin)['gpu_samples'])" 2>/dev/null || echo 0)"
    fi
    local req_log_count=0
    [[ -f "${RUNTIME_DIR}/logs/requests.jsonl" ]] && req_log_count="$(wc -l < "${RUNTIME_DIR}/logs/requests.jsonl" 2>/dev/null || echo 0)"
    echo "╠══════════════════════════════════════════════════════╣"
    echo "║  Metrics                                             ║"
    printf "║  %-14s: %-35s ║\n" "Samples" "${metric_total} (GPU: ${metric_gpu})"
    printf "║  %-14s: %-35s ║\n" "Requests Logged" "${req_log_count}"

    # Benchmarks section
    local bench_dir="${RUNTIME_DIR}/benchmarks"
    local bench_count=0
    [[ -d "${bench_dir}" ]] && bench_count="$(find "${bench_dir}" -name '*.json' 2>/dev/null | wc -l)"
    echo "╠══════════════════════════════════════════════════════╣"
    echo "║  Benchmarks                                          ║"
    printf "║  %-14s: %-35s ║\n" "Runs Saved" "${bench_count}"
    printf "║  %-14s: %-35s ║\n" "Location" "${bench_dir}"

    # Web Control Plane
    local web_port="${WEB_PORT:-8088}"
    local web_pid_file="${RUNTIME_DIR}/web.pid"
    local web_status="stopped" web_pid=""
    if [[ -f "${web_pid_file}" ]]; then
        web_pid="$(cat "${web_pid_file}")"
        kill -0 "${web_pid}" 2>/dev/null && web_status="running" || web_status="stale"
    fi
    is_port_in_use "${web_port}" && web_status="running"
    echo "╠══════════════════════════════════════════════════════╣"
    echo "║  Web Control Plane                                   ║"
    case "${web_status}" in
        running) printf "║  ${COLOR_GREEN}%-14s${COLOR_RESET}: %-35s ║\n" "Status" "RUNNING" ;;
        *)       printf "║  ${COLOR_YELLOW}%-14s${COLOR_RESET}: %-35s ║\n" "Status" "${web_status^^}" ;;
    esac
    printf "║  %-14s: %-35s ║\n" "Port" "${web_port}"
    printf "║  %-14s: %-35s ║\n" "URL" "http://${PRIMARY_IP}:${web_port}"

    echo "╚══════════════════════════════════════════════════════╝"
    echo ""

    # Detailed health check if running
    if [[ "${PORT_STATUS}" == "listening" ]]; then
        log_section "Detailed Health Check"
        health_check "${PORT}" || true
    fi

    # Recent logs
    log_section "Recent Logs (last 20 lines)"
    if [[ -f "${LOG_FILE}" ]]; then
        tail -20 "${LOG_FILE}"
    else
        log_info "No log file found at ${LOG_FILE}"
    fi
    echo ""
}

# --- Main ------------------------------------------------------------------
main() {
    if [[ "${1:-}" == "--json" ]] || [[ "${1:-}" == "-j" ]]; then
        output_json
    else
        output_human
    fi
}

main "$@"
