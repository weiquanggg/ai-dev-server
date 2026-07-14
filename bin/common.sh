#!/bin/bash
# =============================================================================
# ai-dev-server - Common Functions Library
# =============================================================================
# Description:
#   Shared utility functions sourced by all scripts in this project.
#   Provides unified logging, color output, error handling, and config loading.
#
# Usage:
#   source "$(dirname "$(readlink -f "$0")")/../bin/common.sh"
#   or
#   source "/opt/ai-dev-server/bin/common.sh"
# =============================================================================

set -euo pipefail

# -----------------------------------------------------------------------------
# ANSI Color Codes
# -----------------------------------------------------------------------------
readonly COLOR_RESET='\033[0m'
readonly COLOR_RED='\033[0;31m'
readonly COLOR_GREEN='\033[0;32m'
readonly COLOR_YELLOW='\033[0;33m'
readonly COLOR_BLUE='\033[0;34m'
readonly COLOR_CYAN='\033[0;36m'
readonly COLOR_BOLD='\033[1m'

# -----------------------------------------------------------------------------
# Project Root Detection
# -----------------------------------------------------------------------------
# Determine the project root directory.
# Priority: PROJECT_ROOT env var > git root > script-relative > hardcoded path.
_detect_project_root() {
    if [[ -n "${PROJECT_ROOT:-}" ]]; then
        echo "${PROJECT_ROOT}"
        return
    fi

    # Try to find project root relative to this file's location
    local script_dir
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    local candidate
    candidate="$(cd "${script_dir}/.." && pwd)"

    if [[ -f "${candidate}/config/server.conf" ]]; then
        echo "${candidate}"
        return
    fi

    # Fallback to default install location
    if [[ -f "/opt/ai-dev-server/config/server.conf" ]]; then
        echo "/opt/ai-dev-server"
        return
    fi

    # Last resort: use current directory
    echo "$(pwd)"
}

readonly PROJECT_ROOT="$(_detect_project_root)"
export PROJECT_ROOT

# -----------------------------------------------------------------------------
# Config File
# -----------------------------------------------------------------------------
readonly CONFIG_FILE="${PROJECT_ROOT}/config/server.conf"

# -----------------------------------------------------------------------------
# Constants
# -----------------------------------------------------------------------------
readonly PID_FILE="${PROJECT_ROOT}/runtime/llama.pid"
readonly LOG_FILE="${PROJECT_ROOT}/logs/server.log"
readonly MAX_LOG_SIZE_MB=100
readonly MAX_LOG_FILES=5

# -----------------------------------------------------------------------------
# Logging Functions
# -----------------------------------------------------------------------------

# Print an informational message.
# Args:
#   $1 - Message to print
log_info() {
    echo -e "${COLOR_BLUE}[INFO]${COLOR_RESET}  ${*}"
}

# Print a success message.
# Args:
#   $1 - Message to print
log_ok() {
    echo -e "${COLOR_GREEN}[OK]${COLOR_RESET}    ${*}"
}

# Print a warning message.
# Args:
#   $1 - Message to print
log_warn() {
    echo -e "${COLOR_YELLOW}[WARN]${COLOR_RESET}  ${*}" >&2
}

# Print an error message.
# Args:
#   $1 - Message to print
log_error() {
    echo -e "${COLOR_RED}[ERROR]${COLOR_RESET} ${*}" >&2
}

# Print a section header.
# Args:
#   $1 - Section title
log_section() {
    echo ""
    echo -e "${COLOR_CYAN}${COLOR_BOLD}--- ${1} ---${COLOR_RESET}"
    echo ""
}

# Print a fatal error and exit.
# Args:
#   $1 - Message to print
#   $2 - Exit code (default: 1)
die() {
    local msg="${1:-Unknown error}"
    local code="${2:-1}"
    log_error "${msg}"
    exit "${code}"
}

# -----------------------------------------------------------------------------
# Config Loading
# -----------------------------------------------------------------------------

# Load configuration from config/server.conf.
# Exports all KEY=VALUE pairs as environment variables.
# Only called once; subsequent calls are no-ops.
load_config() {
    # Prevent double-loading
    if [[ -n "${_CONFIG_LOADED:-}" ]]; then
        return 0
    fi

    if [[ ! -f "${CONFIG_FILE}" ]]; then
        die "Config file not found: ${CONFIG_FILE}" 2
    fi

    # Read config file line by line
    # Skip empty lines and comments
    local key value
    while IFS='=' read -r key value; do
        # Skip empty lines and comments
        [[ -z "${key}" ]] && continue
        [[ "${key}" =~ ^[[:space:]]*# ]] && continue

        # Trim whitespace
        key="${key## }"
        key="${key%% }"
        value="${value## }"
        value="${value%% }"

        # Skip malformed lines
        [[ -z "${key}" ]] && continue

        # Export variable (only if not already set in environment)
        if [[ -z "${!key:-}" ]]; then
            export "${key}=${value}"
        fi
    done < "${CONFIG_FILE}"

    readonly _CONFIG_LOADED="true"
    log_info "Config loaded from: ${CONFIG_FILE}"
}

# -----------------------------------------------------------------------------
# PID File Management
# -----------------------------------------------------------------------------

# Write the current process PID to the PID file.
# Args:
#   $1 - PID to write (defaults to the last background process: $!)
write_pid() {
    local pid="${1:-$!}"
    ensure_dir "$(dirname "${PID_FILE}")"
    echo "${pid}" > "${PID_FILE}"
    log_info "PID ${pid} written to ${PID_FILE}"
}

# Read the PID from the PID file.
# Returns:
#   PID value, or empty string if the file does not exist.
read_pid() {
    if [[ -f "${PID_FILE}" ]]; then
        cat "${PID_FILE}"
    else
        echo ""
    fi
}

# Check if the PID in the PID file corresponds to a running process.
# Returns:
#   0 if the PID file exists and the process is alive, 1 otherwise.
is_pid_alive() {
    local pid
    pid="$(read_pid)"
    if [[ -z "${pid}" ]]; then
        return 1
    fi
    kill -0 "${pid}" 2>/dev/null
}

# Remove the PID file.
remove_pid() {
    if [[ -f "${PID_FILE}" ]]; then
        rm -f "${PID_FILE}"
        log_info "PID file removed: ${PID_FILE}"
    fi
}

# -----------------------------------------------------------------------------
# Health Check Functions
# -----------------------------------------------------------------------------

# Perform a comprehensive health check against the running server.
# Checks: /health, /v1/models, and /v1/chat/completions endpoints.
# Args:
#   $1 - Server port (default: read from config or 8080)
# Returns:
#   0 if all checks pass, 1 if any check fails.
health_check() {
    local port="${1:-${PORT:-8080}}"
    local base_url="http://127.0.0.1:${port}"
    local failed=0

    # 1. Basic health endpoint
    log_info "Health check: GET ${base_url}/health"
    local health_response
    health_response="$(curl -s --max-time 10 "${base_url}/health" 2>/dev/null || true)"
    if echo "${health_response}" | grep -q '"status":"ok"'; then
        log_ok "  /health: OK"
    else
        log_error "  /health: FAILED (response: ${health_response:-timeout})"
        failed=1
    fi

    # 2. Models list endpoint
    log_info "Health check: GET ${base_url}/v1/models"
    local models_response
    models_response="$(curl -s --max-time 10 "${base_url}/v1/models" 2>/dev/null || true)"
    if echo "${models_response}" | grep -q '"object"'; then
        log_ok "  /v1/models: OK"
    else
        log_error "  /v1/models: FAILED (response: ${models_response:-timeout})"
        failed=1
    fi

    # 3. Inference check
    log_info "Health check: POST ${base_url}/v1/chat/completions"
    local chat_response
    chat_response="$(curl -s --max-time 30 "${base_url}/v1/chat/completions" \
        -H "Content-Type: application/json" \
        -d '{"model":"gpt-3.5-turbo","messages":[{"role":"user","content":"Hi"}],"max_tokens":1}' 2>/dev/null || true)"
    if echo "${chat_response}" | grep -q '"choices"'; then
        log_ok "  /v1/chat/completions: OK"
    else
        log_error "  /v1/chat/completions: FAILED (response: ${chat_response:-timeout})"
        failed=1
    fi

    if [[ ${failed} -eq 0 ]]; then
        log_ok "All health checks passed"
        return 0
    else
        log_error "Some health checks failed"
        return 1
    fi
}

# Quick health check (just /health endpoint). Returns success/failure.
# Args:
#   $1 - Server port (default: read from config or 8080)
# Returns:
#   0 if healthy, 1 if not.
health_check_quick() {
    local port="${1:-${PORT:-8080}}"
    local response
    response="$(curl -s --max-time 5 "http://127.0.0.1:${port}/health" 2>/dev/null || true)"
    echo "${response}" | grep -q '"status":"ok"'
}

# -----------------------------------------------------------------------------
# Log Rotation
# -----------------------------------------------------------------------------

# Rotate server.log if it exceeds MAX_LOG_SIZE_MB.
# Keeps MAX_LOG_FILES rotated copies.
rotate_log() {
    local log_file="${1:-${LOG_FILE}}"
    local max_size="${2:-${MAX_LOG_SIZE_MB}}"
    local max_files="${3:-${MAX_LOG_FILES}}"

    # Skip if log file does not exist or is under size limit
    if [[ ! -f "${log_file}" ]]; then
        return 0
    fi

    local size_mb
    size_mb="$(du -m "${log_file}" 2>/dev/null | cut -f1 || echo 0)"

    if [[ ${size_mb} -lt ${max_size} ]]; then
        return 0
    fi

    log_info "Log file ${log_file} is ${size_mb}MB (>${max_size}MB), rotating..."

    # Remove oldest rotated file
    if [[ -f "${log_file}.${max_files}" ]]; then
        rm -f "${log_file}.${max_files}"
    fi

    # Shift existing rotated files
    for ((i = max_files - 1; i >= 1; i--)); do
        if [[ -f "${log_file}.${i}" ]]; then
            mv "${log_file}.${i}" "${log_file}.$((i + 1))"
        fi
    done

    # Rotate current log
    cp "${log_file}" "${log_file}.1"
    :> "${log_file}"  # Truncate (don't delete, in case server has open handle)

    log_info "Log rotated. Truncated ${log_file}, backup: ${log_file}.1"
}

# -----------------------------------------------------------------------------
# System Metrics Functions
# -----------------------------------------------------------------------------

# Get GPU metrics as a parsed string.
# Outputs: gpu_name|mem_used_mb|mem_total_mb|gpu_util_pct|temp_c|power_w
gpu_metrics() {
    if ! command_exists nvidia-smi; then
        echo ""
        return
    fi
    nvidia-smi --query-gpu=name,memory.used,memory.total,utilization.gpu,temperature.gpu,power.draw \
        --format=csv,noheader,nounits 2>/dev/null | head -1 | \
        awk -F', ' '{printf "%s|%s|%s|%s|%s|%s", $1, $2, $3, $4, $5, $6}'
}

# Get CPU usage percentage.
cpu_usage() {
    local idle
    idle="$(top -bn1 2>/dev/null | grep 'Cpu(s)' | awk '{print $8}' | cut -d'%' -f1 || echo "100")"
    if [[ -n "${idle}" ]]; then
        printf "%.1f" "$(echo "100 - ${idle}" | bc 2>/dev/null || echo "N/A")"
    else
        echo "N/A"
    fi
}

# Get memory usage in a human-readable format.
mem_usage() {
    free -h 2>/dev/null | awk '/^(Mem|内存)：/{print $3"/"$2}'
}

# Get disk usage for the project root filesystem.
disk_usage() {
    df -h "${PROJECT_ROOT}" 2>/dev/null | awk 'NR==2{print $3"/"$2" ("$5")"}'
}

# Get server uptime in a readable format.
# Args:
#   $1 - PID of the server process
server_uptime() {
    local pid="${1}"
    if [[ -z "${pid}" ]] || ! kill -0 "${pid}" 2>/dev/null; then
        echo "N/A"
        return
    fi
    local elapsed
    elapsed="$(ps -o etimes= -p "${pid}" 2>/dev/null | tr -d ' ' || echo 0)"
    format_duration "${elapsed}"
}

# Format seconds into human-readable duration.
# Args:
#   $1 - Seconds
format_duration() {
    local seconds="${1:-0}"
    local days=$((seconds / 86400))
    local hours=$(((seconds % 86400) / 3600))
    local minutes=$(((seconds % 3600) / 60))
    local secs=$((seconds % 60))

    local result=""
    [[ ${days} -gt 0 ]] && result="${days}d "
    [[ ${hours} -gt 0 ]] && result="${result}${hours}h "
    [[ ${minutes} -gt 0 ]] && result="${result}${minutes}m "
    result="${result}${secs}s"
    echo "${result}"
}

# Get the loaded model path from a running server process.
# Args:
#   $1 - PID of the server process (optional, auto-detects)
loaded_model() {
    local pid="${1:-$(pgrep -f 'llama-server' | head -1)}"
    if [[ -z "${pid}" ]]; then
        echo ""
        return
    fi
    ps -fp "${pid}" 2>/dev/null | grep -oP '\-m\s+\K\S+' || echo ""
}

# Get the context size from a running server process.
# Args:
#   $1 - PID of the server process (optional, auto-detects)
loaded_context() {
    local pid="${1:-$(pgrep -f 'llama-server' | head -1)}"
    if [[ -z "${pid}" ]]; then
        echo ""
        return
    fi
    ps -fp "${pid}" 2>/dev/null | grep -oP '\-c\s+\K\S+' || echo ""
}

# -----------------------------------------------------------------------------
# Model Discovery
# -----------------------------------------------------------------------------

# Scan the models directory and list all GGUF files with sizes.
# Args:
#   $1 - Models directory (default: MODEL_DIR from config)
# Returns:
#   Newline-separated list: index|name|path|size_bytes
scan_models() {
    local model_dir="${1:-${MODEL_DIR:-/opt/ai-dev-server/models}}"
    local count=0

    if [[ ! -d "${model_dir}" ]]; then
        return
    fi

    for model in "${model_dir}"/*.gguf; do
        if [[ -f "${model}" ]]; then
            count=$((count + 1))
            local name size_bytes
            name="$(basename "${model}")"
            # Resolve symlink and get real file size
            local real_path
            real_path="$(readlink -f "${model}" 2>/dev/null || echo "${model}")"
            size_bytes="$(stat -c%s "${real_path}" 2>/dev/null || stat -c%s "${model}" 2>/dev/null || echo 0)"
            echo "${count}|${name}|${model}|${size_bytes}"
        fi
    done

    if [[ ${count} -eq 0 ]]; then
        log_warn "No .gguf models found in ${model_dir}" >&2
    fi
}

# -----------------------------------------------------------------------------
# YAML Model Registry
# -----------------------------------------------------------------------------

readonly MODELS_YAML="${PROJECT_ROOT}/config/models.yaml"
readonly CURRENT_MODEL_FILE="${PROJECT_ROOT}/runtime/current-model"

# Parse models.yaml and output a pipe-delimited list:
#   model_name|file|context|description
# Uses awk/sed only — no Python dependency.
# Args:
#   $1 - Path to models.yaml (default: MODELS_YAML)
parse_models_yaml() {
    local yaml_file="${1:-${MODELS_YAML}}"

    if [[ ! -f "${yaml_file}" ]]; then
        log_error "Models config not found: ${yaml_file}"
        return 1
    fi

    local in_models=0
    local current_name=""
    local current_file=""
    local current_context=""
    local current_desc=""

    while IFS='' read -r line; do
        # Skip blank lines and full-line comments
        [[ -z "${line}" ]] && continue
        [[ "${line}" =~ ^[[:space:]]*# ]] && continue

        # Detect "models:" section start
        if [[ "${line}" =~ ^models: ]]; then
            in_models=1
            continue
        fi

        # If we're not in the models section, skip
        [[ ${in_models} -eq 0 ]] && continue

        # Detect a new model entry: "  <name>:"
        if [[ "${line}" =~ ^[[:space:]]{2}([a-zA-Z0-9_\.-]+):$ ]]; then
            # Output the previous entry if we have one
            if [[ -n "${current_name}" ]]; then
                echo "${current_name}|${current_file}|${current_context}|${current_desc}"
            fi
            current_name="${BASH_REMATCH[1]}"
            current_file=""
            current_context=""
            current_desc=""
            continue
        fi

        # Parse key: "value" lines
        if [[ "${line}" =~ ^[[:space:]]{4}file:[[:space:]]*\"(.+)\" ]]; then
            current_file="${BASH_REMATCH[1]}"
        elif [[ "${line}" =~ ^[[:space:]]{4}file:[[:space:]]*(.+) ]]; then
            current_file="${BASH_REMATCH[1]}"
            # Strip trailing comment
            current_file="$(echo "${current_file}" | sed 's/[[:space:]]*#.*//')"
        elif [[ "${line}" =~ ^[[:space:]]{4}context:[[:space:]]*([0-9]+) ]]; then
            current_context="${BASH_REMATCH[1]}"
        elif [[ "${line}" =~ ^[[:space:]]{4}description:[[:space:]]*\"(.+)\" ]]; then
            current_desc="${BASH_REMATCH[1]}"
        elif [[ "${line}" =~ ^[[:space:]]{4}description:[[:space:]]*(.+) ]]; then
            current_desc="${BASH_REMATCH[1]}"
            current_desc="$(echo "${current_desc}" | sed 's/[[:space:]]*#.*//')"
        fi
    done < "${yaml_file}"

    # Output the last entry
    if [[ -n "${current_name}" ]]; then
        echo "${current_name}|${current_file}|${current_context}|${current_desc}"
    fi
}

# Resolve a model's GGUF file path from models.yaml by name.
# Args:
#   $1 - Model name
# Returns:
#   Absolute path to GGUF file, or empty string if not found.
resolve_model_file() {
    local model_name="$1"
    local entries
    mapfile -t entries < <(parse_models_yaml 2>/dev/null || true)

    for entry in "${entries[@]}"; do
        local name file
        name="$(echo "${entry}" | cut -d'|' -f1)"
        file="$(echo "${entry}" | cut -d'|' -f2)"

        if [[ "${name}" == "${model_name}" ]]; then
            # If absolute path
            if [[ "${file}" =~ ^/ ]]; then
                echo "${file}"
            else
                echo "${MODEL_DIR}/${file}"
            fi
            return 0
        fi
    done

    return 1
}

# Get model context override from models.yaml.
# Args:
#   $1 - Model name
# Returns:
#   Context size, or empty string if not set.
resolve_model_context() {
    local model_name="$1"
    local entries
    mapfile -t entries < <(parse_models_yaml 2>/dev/null || true)

    for entry in "${entries[@]}"; do
        local name context
        name="$(echo "${entry}" | cut -d'|' -f1)"
        context="$(echo "${entry}" | cut -d'|' -f3)"

        if [[ "${name}" == "${model_name}" ]]; then
            echo "${context}"
            return 0
        fi
    done

    return 1
}

# Read the current model name from runtime/current-model.
# Returns:
#   Model name string, or empty string if not set.
current_model_name() {
    if [[ -f "${CURRENT_MODEL_FILE}" ]]; then
        cat "${CURRENT_MODEL_FILE}"
    else
        echo ""
    fi
}

# Write the current model name to runtime/current-model.
# Args:
#   $1 - Model name
write_current_model() {
    local model_name="$1"
    ensure_dir "$(dirname "${CURRENT_MODEL_FILE}")"
    echo "${model_name}" > "${CURRENT_MODEL_FILE}"
    log_info "Current model set to: ${model_name}"
}

# -----------------------------------------------------------------------------
# MCP Config YAML Parser
# -----------------------------------------------------------------------------

readonly MCP_CONFIG="${PROJECT_ROOT}/config/mcp.yaml"

# Parse config/mcp.yaml and output a pipe-delimited list:
#   server_name|enabled|description|command
# Uses pure bash — no Python dependency.
# Args:
#   $1 - Path to mcp.yaml (default: MCP_CONFIG)
parse_mcp_yaml() {
    local yaml_file="${1:-${MCP_CONFIG}}"

    if [[ ! -f "${yaml_file}" ]]; then
        return 1
    fi

    local in_servers=0
    local current_name=""
    local current_enabled="false"
    local current_desc=""
    local current_command=""

    while IFS='' read -r line; do
        [[ -z "${line}" ]] && continue
        [[ "${line}" =~ ^[[:space:]]*# ]] && continue

        if [[ "${line}" =~ ^servers: ]]; then
            in_servers=1
            continue
        fi

        [[ ${in_servers} -eq 0 ]] && continue

        # New server: "  <name>:"
        if [[ "${line}" =~ ^[[:space:]]{2}([a-zA-Z0-9_\.-]+):$ ]]; then
            if [[ -n "${current_name}" ]]; then
                echo "${current_name}|${current_enabled}|${current_desc}|${current_command}"
            fi
            current_name="${BASH_REMATCH[1]}"
            current_enabled="false"
            current_desc=""
            current_command=""
            continue
        fi

        if [[ "${line}" =~ ^[[:space:]]{4}enabled:[[:space:]]*(true|false) ]]; then
            current_enabled="${BASH_REMATCH[1]}"
        elif [[ "${line}" =~ ^[[:space:]]{4}description:[[:space:]]*\"(.+)\" ]]; then
            current_desc="${BASH_REMATCH[1]}"
        elif [[ "${line}" =~ ^[[:space:]]{4}description:[[:space:]]*(.+) ]]; then
            current_desc="${BASH_REMATCH[1]}"
        elif [[ "${line}" =~ ^[[:space:]]{4}command:[[:space:]]*\"(.+)\" ]]; then
            current_command="${BASH_REMATCH[1]}"
        elif [[ "${line}" =~ ^[[:space:]]{4}command:[[:space:]]*(.+) ]]; then
            current_command="${BASH_REMATCH[1]}"
        fi
    done < "${yaml_file}"

    if [[ -n "${current_name}" ]]; then
        echo "${current_name}|${current_enabled}|${current_desc}|${current_command}"
    fi
}

# -----------------------------------------------------------------------------
# Utility Functions
# -----------------------------------------------------------------------------

# Check if a command exists in PATH.
# Args:
#   $1 - Command name
# Returns:
#   0 if found, 1 if not found
command_exists() {
    command -v "$1" >/dev/null 2>&1
}

# Check if a process with the given name pattern is running.
# Args:
#   $1 - Pattern to grep for
# Returns:
#   0 if running, 1 if not
is_process_running() {
    pgrep -f "$1" >/dev/null 2>&1
}

# Check if a TCP port is in use.
# Args:
#   $1 - Port number
# Returns:
#   0 if in use, 1 if free
is_port_in_use() {
    ss -tlnp 2>/dev/null | grep -q ":$1 " || false
}

# Get the primary IP address of this machine.
get_primary_ip() {
    hostname -I 2>/dev/null | awk '{print $1}'
}

# Get absolute path, resolving symlinks.
# Args:
#   $1 - Path to resolve
# Returns:
#   Absolute resolved path
resolve_path() {
    readlink -f "$1" 2>/dev/null || realpath "$1" 2>/dev/null || echo "$1"
}

# Ensure a directory exists, creating it if necessary.
# Args:
#   $1 - Directory path
ensure_dir() {
    if [[ ! -d "$1" ]]; then
        mkdir -p "$1"
        log_info "Created directory: $1"
    fi
}

# Human-readable size from bytes.
# Args:
#   $1 - Bytes
format_bytes() {
    local bytes="${1:-0}"
    if ((bytes >= 1073741824)); then
        printf "%.1fG" "$(echo "${bytes}/1073741824" | bc -l 2>/dev/null || echo "0")"
    elif ((bytes >= 1048576)); then
        printf "%.1fM" "$(echo "${bytes}/1048576" | bc -l 2>/dev/null || echo "0")"
    elif ((bytes >= 1024)); then
        printf "%.1fK" "$(echo "${bytes}/1024" | bc -l 2>/dev/null || echo "0")"
    else
        echo "${bytes}B"
    fi
}

# -----------------------------------------------------------------------------
# Metrics Collection
# -----------------------------------------------------------------------------

readonly METRICS_FILE="${PROJECT_ROOT}/runtime/metrics.json"
readonly REQUESTS_LOG="${PROJECT_ROOT}/runtime/logs/requests.jsonl"

# Record a metric data point to runtime/metrics.json.
record_metric() {
    local json_data="$1"
    ensure_dir "$(dirname "${METRICS_FILE}")"
    if [[ ! -f "${METRICS_FILE}" ]]; then echo "[]" > "${METRICS_FILE}"; fi
    python3 -c "
import json, sys
data = json.loads('${json_data}')
data['timestamp'] = '$(date -Iseconds)'
with open('${METRICS_FILE}', 'r+') as f:
    arr = json.load(f) if f.read(1) else []
    f.seek(0)
    arr.append(data)
    if len(arr) > 1000: arr = arr[-1000:]
    f.seek(0); f.truncate()
    json.dump(arr, f, indent=2)
" 2>/dev/null || true
}

# Record a request log entry to runtime/logs/requests.jsonl.
log_request() {
    local model="${1:-unknown}" prompt_tokens="${2:-0}" completion_tokens="${3:-0}"
    local prompt_ms="${4:-0}" predicted_ms="${5:-0}"
    ensure_dir "$(dirname "${REQUESTS_LOG}")"
    if [[ -f "${REQUESTS_LOG}" ]]; then
        local sz; sz="$(stat -c%s "${REQUESTS_LOG}" 2>/dev/null || echo 0)"
        if [[ ${sz} -gt 52428800 ]]; then
            mv "${REQUESTS_LOG}" "${REQUESTS_LOG}.$(date +%Y%m%d-%H%M%S).old"
        fi
    fi
    cat >> "${REQUESTS_LOG}" << JSONLEOF
{"ts":"$(date -Iseconds)","model":"${model}","prompt_tok":${prompt_tokens},"compl_tok":${completion_tokens},"prompt_ms":${prompt_ms},"pred_ms":${predicted_ms},"total_ms":$((prompt_ms + predicted_ms))}
JSONLEOF
}

# Snapshot current GPU/server state to metrics.json.
snapshot_metrics() {
    local gpu_raw; gpu_raw="$(gpu_metrics)"
    [[ -z "${gpu_raw}" ]] && return
    local mem_u; mem_u="$(echo "${gpu_raw}" | cut -d'|' -f2)"
    local mem_t; mem_t="$(echo "${gpu_raw}" | cut -d'|' -f3)"
    local util; util="$(echo "${gpu_raw}" | cut -d'|' -f4)"
    local temp; temp="$(echo "${gpu_raw}" | cut -d'|' -f5)"
    local pwr; pwr="$(echo "${gpu_raw}" | cut -d'|' -f6)"
    local srv="stopped"; is_pid_alive && srv="running"
    record_metric "{\"type\":\"gpu\",\"gpu_util\":${util},\"gpu_temp\":${temp},\"vram_used\":${mem_u},\"vram_total\":${mem_t},\"power\":${pwr},\"server\":\"${srv}\"}"
}

metrics_summary_json() {
    if [[ -f "${METRICS_FILE}" ]]; then
        python3 -c "
import json
with open('${METRICS_FILE}') as f: data = json.load(f)
gpu = [d for d in data if d.get('type')=='gpu']
print(json.dumps({'total':len(data),'gpu_samples':len(gpu)}))
" 2>/dev/null || echo '{"total":0,"gpu_samples":0}'
    else
        echo '{"total":0,"gpu_samples":0}'
    fi
}

# -----------------------------------------------------------------------------
# Initialization
# -----------------------------------------------------------------------------
# Auto-load config if this script is the entry point (not being sourced).
# Scripts that source this file should call load_config explicitly.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    load_config
fi
