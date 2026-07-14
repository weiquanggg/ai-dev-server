#!/bin/bash
# =============================================================================
# ai-dev-server dashboard.sh
# =============================================================================
# Description:
#   Comprehensive live dashboard showing GPU, Model, LiteLLM, MCP, and Agent
#   status in a single view.
#
# Usage:
#   /opt/ai-dev-server/scripts/dashboard.sh              # One-shot
#   /opt/ai-dev-server/scripts/dashboard.sh --watch 5    # Refresh every 5s
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${PROJECT_ROOT}/bin/common.sh"
load_config

render() {
    # GPU
    local gr; gr="$(gpu_metrics)"
    local gn mu mt ut tm pw
    gn="$(echo "${gr}" | cut -d'|' -f1)"; mu="$(echo "${gr}" | cut -d'|' -f2)"
    mt="$(echo "${gr}" | cut -d'|' -f3)"; ut="$(echo "${gr}" | cut -d'|' -f4)"
    tm="$(echo "${gr}" | cut -d'|' -f5)"; pw="$(echo "${gr}" | cut -d'|' -f6)"

    # Server
    local sp; sp="$(read_pid)"
    local su="STOPPED" sm="" sc="${CONTEXT:-32768}"
    if [[ -n "${sp}" ]] && kill -0 "${sp}" 2>/dev/null; then
        su="$(server_uptime "${sp}")"; sm="$(loaded_model "${sp}")"
    fi

    # Gateway
    local gw="STOPPED"; is_port_in_use 4000 && gw="RUNNING"

    # MCP
    local mr=0 mtc=0
    while IFS='|' read -r n e d c; do
        [[ -z "${n}" ]] && continue; mtc=$((mtc + 1))
        local mp="${RUNTIME_DIR}/mcp/${n}.pid"
        [[ -f "${mp}" ]] && kill -0 "$(cat "${mp}")" 2>/dev/null && mr=$((mr + 1))
    done < <(parse_mcp_yaml 2>/dev/null || true)

    # Agent
    local ar=0
    [[ -f "${PROJECT_ROOT}/config/agent.yaml" ]] && ar="$(grep -cE '^    [a-z]+:$' "${PROJECT_ROOT}/config/agent.yaml" 2>/dev/null || echo 0)"

    # Current model
    local cm; cm="$(current_model_name)"

    # Metrics
    local mc=0
    [[ -f "${RUNTIME_DIR}/metrics.json" ]] && mc="$(python3 -c "import json;print(len(json.load(open('${RUNTIME_DIR}/metrics.json'))))" 2>/dev/null || echo 0)"

    # Memory
    local mf=0; [[ -d "${PROJECT_ROOT}/memory" ]] && mf="$(find "${PROJECT_ROOT}/memory" -type f 2>/dev/null | wc -l)"

    # Benchmarks
    local bc=0; [[ -d "${RUNTIME_DIR}/benchmarks" ]] && bc="$(find "${RUNTIME_DIR}/benchmarks" -name '*.json' 2>/dev/null | wc -l)"

    # Output
    local ip; ip="$(get_primary_ip)"
    local v; v="$(cat "${PROJECT_ROOT}/VERSION" 2>/dev/null || echo '?')"

    echo ""
    echo "============================================================"
    echo "  ai-dev-server Dashboard  |  v${v}  |  $(date '+%H:%M:%S')"
    echo "============================================================"
    echo ""
    echo "  GPU: ${gn}"
    echo "    VRAM:  ${mu:-0} MB / ${mt:-0} MB"
    echo "    Util:  ${ut:-0}%  |  Temp: ${tm:-0}C  |  Power: ${pw:-0}W"
    echo ""
    echo "  Model: ${cm:-NOT SET}"
    echo "    File:    $(basename "${sm:-N/A}")"
    echo "    Context: ${sc}"
    echo ""
    echo "  llama-server: ${su}"
    echo "    PID: ${sp:-N/A}  |  Port: ${PORT:-8080}"
    echo ""
    echo "  LiteLLM Gateway: ${gw}  |  Port: 4000"
    echo ""
    echo "  MCP Runtime: ${mr}/${mtc} running"
    echo "  Agent Roles: ${ar} (coder/analyst/reviewer)"
    echo ""
    echo "  Memory: ${mf} files  |  Metrics: ${mc} samples  |  Benchmarks: ${bc} runs"
    echo ""
    echo "  CPU: $(cpu_usage)%  |  RAM: $(mem_usage)  |  Disk: $(disk_usage)"
    echo ""
    echo "  API: http://${ip}:4000/v1"
    echo "============================================================"
    echo ""
}

main() {
    if [[ "${1:-}" == "--watch" ]] || [[ "${1:-}" == "-w" ]]; then
        local interval="${2:-5}"
        log_info "Refreshing every ${interval}s (Ctrl+C to stop)..."
        while true; do
            render
            sleep "${interval}"
        done
    else
        render
    fi
}

main "$@"
