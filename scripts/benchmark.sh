#!/bin/bash
# =============================================================================
# ai-dev-server benchmark.sh
# =============================================================================
# Description:
#   Runs a comprehensive inference benchmark against the running server.
#   Measures: total time, TTFT (Time-To-First-Token), prompt TPS, generation TPS.
#   Displays current model name before benchmarking.
#   Saves full results as JSON to logs/ directory.
#
# Usage:
#   /opt/ai-dev-server/scripts/benchmark.sh
#   /opt/ai-dev-server/scripts/benchmark.sh [num_tokens]
# =============================================================================

set -euo pipefail

# --- Locate project root ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# --- Source common functions -----------------------------------------------
source "${PROJECT_ROOT}/bin/common.sh"
load_config

# --- Constants -------------------------------------------------------------
readonly DEFAULT_TOKENS="128"
readonly BENCHMARK_PROMPT="Write a detailed explanation of what machine learning is and how it works, including examples."

main() {
    local num_tokens="${1:-${DEFAULT_TOKENS}}"

    log_section "Inference Benchmark"

    # --- Show current model ---
    local current
    current="$(current_model_name)"
    if [[ -n "${current}" ]]; then
        log_info "Current model: ${current}"

        # Look up description
        local entries
        mapfile -t entries < <(parse_models_yaml 2>/dev/null || true)
        for entry in "${entries[@]}"; do
            local n
            n="$(echo "${entry}" | cut -d'|' -f1)"
            if [[ "${n}" == "${current}" ]]; then
                local d
                d="$(echo "${entry}" | cut -d'|' -f4)"
                if [[ -n "${d}" ]]; then
                    log_info "Description: ${d}"
                fi
                break
            fi
        done
    else
        log_warn "No current model set in registry"
        # Try to get from running process
        local pid
        pid="$(read_pid)"
        if [[ -n "${pid}" ]]; then
            local lm
            lm="$(loaded_model "${pid}")"
            if [[ -n "${lm}" ]]; then
                log_info "Running model: $(basename "${lm}")"
            fi
        fi
    fi

    # Check if server is running
    if ! is_port_in_use "${PORT}"; then
        die "Server is not running on port ${PORT}. Start it with start.sh" 7
    fi

    local api_url="http://127.0.0.1:${PORT}/v1/chat/completions"
    local result_file="${LOG_DIR}/benchmark-${current:-unknown}-$(date +%Y%m%d-%H%M%S).json"
    local history_dir="${RUNTIME_DIR}/benchmarks"
    ensure_dir "${history_dir}"

    log_info "Target tokens: ${num_tokens}"
    log_info "API URL: ${api_url}"
    echo ""

    # --- Stage 1: /health check ---
    log_info "Pre-flight health check..."
    if ! health_check_quick "${PORT}"; then
        die "Server health check failed" 8
    fi
    log_ok "Server is healthy"

    # --- Stage 2: /v1/models check ---
    log_info "Checking model list..."
    local models_resp
    models_resp="$(curl -s --max-time 10 "${api_url%/*}/models" 2>/dev/null || true)"
    if echo "${models_resp}" | grep -q '"object"'; then
        log_ok "Model endpoint: OK"
    else
        log_warn "Model endpoint check failed"
    fi

    # --- Stage 3: Inference benchmark ---
    log_section "Running Inference Benchmark"
    log_info "Prompt: '${BENCHMARK_PROMPT}'"
    log_info "Max tokens requested: ${num_tokens}"
    echo ""

    local start_time
    start_time="$(date +%s%3N)"

    # Capture response + timing
    local response_header_file
    response_header_file="$(mktemp)"

    local response
    response="$(curl -s -w '\n%{time_total}\n%{time_starttransfer}\n%{size_download}' \
        -o "${response_header_file}" \
        --max-time 300 \
        "${api_url}" \
        -H "Content-Type: application/json" \
        -d "{
            \"model\": \"gpt-3.5-turbo\",
            \"messages\": [{\"role\": \"user\", \"content\": \"${BENCHMARK_PROMPT}\"}],
            \"max_tokens\": ${num_tokens},
            \"stream\": false
        }" 2>&1)"

    local end_time
    end_time="$(date +%s%3N)"

    # Parse timing metadata
    local total_wall_ms=$((end_time - start_time))
    local curl_total_sec
    curl_total_sec="$(echo "${response}" | tail -3 | head -1)"
    local curl_ttfb_sec
    curl_ttfb_sec="$(echo "${response}" | tail -3 | head -2 | tail -1)"
    local download_bytes
    download_bytes="$(echo "${response}" | tail -1)"

    # Parse JSON response for token-level timing
    local response_body
    response_body="$(cat "${response_header_file}")"
    rm -f "${response_header_file}"

    local prompt_tokens completion_tokens total_tokens
    local prompt_ms predicted_ms prompt_tps predicted_tps

    prompt_tokens="$(echo "${response_body}" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    print(d.get('usage',{}).get('prompt_tokens','N/A'))
except: print('N/A')" 2>/dev/null || echo "N/A")"

    completion_tokens="$(echo "${response_body}" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    print(d.get('usage',{}).get('completion_tokens','N/A'))
except: print('N/A')" 2>/dev/null || echo "N/A")"

    total_tokens="$(echo "${response_body}" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    print(d.get('usage',{}).get('total_tokens','N/A'))
except: print('N/A')" 2>/dev/null || echo "N/A")"

    prompt_ms="$(echo "${response_body}" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    print(d.get('timings',{}).get('prompt_ms','N/A'))
except: print('N/A')" 2>/dev/null || echo "N/A")"

    predicted_ms="$(echo "${response_body}" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    print(d.get('timings',{}).get('predicted_ms','N/A'))
except: print('N/A')" 2>/dev/null || echo "N/A")"

    prompt_tps="$(echo "${response_body}" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    print(d.get('timings',{}).get('prompt_per_second','N/A'))
except: print('N/A')" 2>/dev/null || echo "N/A")"

    predicted_tps="$(echo "${response_body}" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    print(d.get('timings',{}).get('predicted_per_second','N/A'))
except: print('N/A')" 2>/dev/null || echo "N/A")"

    # --- Display results ---
    log_section "Benchmark Results"

    printf "  %-30s %s\n" "Model:" "${current:-unknown}"
    echo ""
    printf "  %-30s %s\n" "Total wall time:"           "${total_wall_ms} ms"
    printf "  %-30s %s\n" "cURL total time:"           "${curl_total_sec}s"
    printf "  %-30s %s\n" "TTFT (Time-To-First-Token):" "${curl_ttfb_sec}s"
    printf "  %-30s %s\n" "Download size:"             "${download_bytes} bytes"
    echo ""

    echo -e "  ${COLOR_CYAN}${COLOR_BOLD}--- Token Statistics ---${COLOR_RESET}"
    echo ""
    printf "  %-30s %s\n" "Prompt tokens:"     "${prompt_tokens}"
    printf "  %-30s %s\n" "Completion tokens:" "${completion_tokens}"
    printf "  %-30s %s\n" "Total tokens:"      "${total_tokens}"
    echo ""

    echo -e "  ${COLOR_CYAN}${COLOR_BOLD}--- Speed ---${COLOR_RESET}"
    echo ""
    printf "  %-30s %s ms\n"   "Prompt eval time:"    "${prompt_ms}"
    printf "  %-30s %s tok/s\n" "Prompt TPS:"         "${prompt_tps}"
    printf "  %-30s %s ms\n"   "Generation time:"     "${predicted_ms}"
    printf "  %-30s %s tok/s\n" "Generation TPS:"     "${predicted_tps}"
    echo ""

    # --- Save results ---
    cat > "${result_file}" << SAVEEOF
{
  "timestamp": "$(date -Iseconds)",
  "model": "${current:-unknown}",
  "server": "http://${PRIMARY_IP:-127.0.0.1}:${PORT}",
  "max_tokens_requested": ${num_tokens},
  "prompt": "${BENCHMARK_PROMPT}",
  "results": {
    "total_wall_ms": ${total_wall_ms},
    "ttft_sec": ${curl_ttfb_sec},
    "prompt_tokens": "${prompt_tokens}",
    "completion_tokens": "${completion_tokens}",
    "total_tokens": "${total_tokens}",
    "prompt_eval_ms": "${prompt_ms}",
    "prompt_tps": "${prompt_tps}",
    "generation_ms": "${predicted_ms}",
    "generation_tps": "${predicted_tps}"
  }
}
SAVEEOF

    # Also save to history
    cp "${result_file}" "${history_dir}/$(basename "${result_file}")"
    log_ok "Results saved to: ${result_file}"
    log_info "History saved to: ${history_dir}/"
}

main "$@"
