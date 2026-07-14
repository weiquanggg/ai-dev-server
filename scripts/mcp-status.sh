#!/bin/bash
# =============================================================================
# ai-dev-server mcp-status.sh
# =============================================================================
# Description:
#   Displays MCP server runtime status: process state, PID, uptime, log size.
#   Reads from runtime/mcp/ PID files and config/mcp.yaml.
#
# Usage:
#   /opt/ai-dev-server/scripts/mcp-status.sh
#   /opt/ai-dev-server/scripts/mcp-status.sh [--json]
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${PROJECT_ROOT}/bin/common.sh"
load_config

readonly MCP_RUNTIME_DIR="${RUNTIME_DIR}/mcp"

# --- Check a single server's runtime state ---------------------------------
server_state() {
    local name="$1"
    local pid_file="${MCP_RUNTIME_DIR}/${name}.pid"
    local log_file="${MCP_RUNTIME_DIR}/${name}.log"

    local status="stopped" pid="" uptime="N/A" log_size="0"

    if [[ -f "${pid_file}" ]]; then
        pid="$(cat "${pid_file}")"
        if [[ -n "${pid}" ]] && kill -0 "${pid}" 2>/dev/null; then
            status="running"
            local etimes
            etimes="$(ps -o etimes= -p "${pid}" 2>/dev/null | tr -d ' ' || echo 0)"
            uptime="$(format_duration "${etimes}")"
        else
            status="stale_pid"
        fi
    fi

    if [[ -f "${log_file}" ]]; then
        log_size="$(stat -c%s "${log_file}" 2>/dev/null || echo 0)"
    fi

    echo "${name}|${status}|${pid}|${uptime}|${log_size}"
}

# --- JSON output -----------------------------------------------------------
output_json() {
    echo "{ \"mcp_servers\": ["
    local first=1
    while IFS='|' read -r name enabled desc command; do
        [[ -z "${name}" ]] && continue
        local state_info
        state_info="$(server_state "${name}")"
        local status pid uptime log_size
        status="$(echo "${state_info}" | cut -d'|' -f2)"
        pid="$(echo "${state_info}" | cut -d'|' -f3)"
        uptime="$(echo "${state_info}" | cut -d'|' -f4)"
        log_size="$(echo "${state_info}" | cut -d'|' -f5)"
        [[ ${first} -eq 0 ]] && echo ","
        printf '  {"name":"%s","enabled":%s,"runtime_status":"%s","pid":%s,"uptime":"%s","log_bytes":%s}'
            "${name}" "${enabled}" "${status}" "${pid:-null}" "${uptime}" "${log_size}"
        first=0
    done < <(parse_mcp_yaml 2>/dev/null || true)
    echo ""
    echo "] }"
}

# --- Human output ----------------------------------------------------------
output_human() {
    log_section "MCP Server Status"

    local running=0 total=0
    while IFS='|' read -r name enabled desc command; do
        [[ -z "${name}" ]] && continue
        total=$((total + 1))
        local state_info
        state_info="$(server_state "${name}")"
        local status pid uptime log_size
        status="$(echo "${state_info}" | cut -d'|' -f2)"
        pid="$(echo "${state_info}" | cut -d'|' -f3)"
        uptime="$(echo "${state_info}" | cut -d'|' -f4)"
        log_size="$(echo "${state_info}" | cut -d'|' -f5)"

        local status_icon=""
        case "${status}" in
            running)    status_icon="${COLOR_GREEN}RUNNING${COLOR_RESET}"; running=$((running + 1)) ;;
            stopped)    status_icon="${COLOR_YELLOW}STOPPED${COLOR_RESET}" ;;
            stale_pid)  status_icon="${COLOR_RED}STALE${COLOR_RESET}" ;;
        esac

        local enabled_icon
        [[ "${enabled}" == "true" ]] && enabled_icon="${COLOR_GREEN}yes${COLOR_RESET}" || enabled_icon="${COLOR_RED}no${COLOR_RESET}"

        printf "  %-16s enabled=%-3b runtime=%-12b pid=%-7s uptime=%-10s log=%s\n" \
            "${name}" "${enabled_icon}" "${status_icon}" "${pid:-N/A}" "${uptime}" "$(format_bytes "${log_size}")"
    done < <(parse_mcp_yaml 2>/dev/null || true)

    echo ""
    log_info "Running: ${running}/${total}"

    # Runtime versions
    echo ""
    log_info "Runtime Versions:"
    echo -n "  node:  "; node --version 2>/dev/null || echo "N/A"
    echo -n "  npm:   "; npm --version 2>/dev/null || echo "N/A"
    echo -n "  npx:   "; npx --version 2>/dev/null || echo "N/A"
    echo -n "  uv:    "; uv --version 2>/dev/null || echo "N/A"
    echo -n "  uvx:   "; uvx --version 2>/dev/null || echo "N/A"
}

main() {
    ensure_dir "${MCP_RUNTIME_DIR}"

    if [[ "${1:-}" == "--json" ]] || [[ "${1:-}" == "-j" ]]; then
        output_json
    else
        output_human
    fi
}

main "$@"
