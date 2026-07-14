#!/bin/bash
# =============================================================================
# ai-dev-server mcp-list.sh
# =============================================================================
# Description:
#   Lists all MCP servers registered in config/mcp.yaml with their status.
#
# Usage:
#   /opt/ai-dev-server/scripts/mcp-list.sh
#   /opt/ai-dev-server/scripts/mcp-list.sh [--json]
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${PROJECT_ROOT}/bin/common.sh"
load_config

# --- Parse MCP YAML --------------------------------------------------------
parse_mcp_yaml() {
    local yaml_file="${1:-${MCP_CONFIG}}"

    if [[ ! -f "${yaml_file}" ]]; then
        log_error "MCP config not found: ${yaml_file}"
        return 1
    fi

    local in_servers=0
    local current_name=""
    local current_enabled=""
    local current_desc=""
    local current_command=""
    local in_args=0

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
            in_args=0
            continue
        fi

        # Parse keys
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

# --- Check if a command is available ---------------------------------------
check_command() {
    local cmd="$1"
    # If the command starts with "npx" or "uvx", check the launcher
    if [[ "${cmd}" == "npx" ]]; then
        command_exists npx || npx --version >/dev/null 2>&1 || echo "missing"
    elif [[ "${cmd}" == "uvx" ]]; then
        command_exists uvx || uvx --version >/dev/null 2>&1 || echo "missing"
    else
        command_exists "${cmd}" && echo "available" || echo "missing"
    fi
}

# --- JSON output -----------------------------------------------------------
output_json() {
    echo "{ \"servers\": ["
    local first=1
    while IFS='|' read -r name enabled desc command; do
        [[ -z "${name}" ]] && continue
        local status
        status="$(check_command "${command}")"
        [[ ${first} -eq 0 ]] && echo ","
        printf '  {"name":"%s","enabled":%s,"description":"%s","command":"%s","status":"%s"}' \
            "${name}" "${enabled}" "${desc}" "${command}" "${status}"
        first=0
    done < <(parse_mcp_yaml)
    echo ""
    echo "] }"
}

# --- Human output ----------------------------------------------------------
output_human() {
    log_section "MCP Server Registry"
    log_info "Config: ${MCP_CONFIG}"
    echo ""

    printf "  %-3s %-16s %-8s %-12s %s\n" "#" "NAME" "ENABLED" "STATUS" "DESCRIPTION"
    printf "  %-3s %-16s %-8s %-12s %s\n" "---" "----------------" "-------" "------------" "-----------"

    local idx=0
    while IFS='|' read -r name enabled desc command; do
        [[ -z "${name}" ]] && continue
        idx=$((idx + 1))
        local status icon
        status="$(check_command "${command}")"

        if [[ "${enabled}" == "true" ]]; then
            if [[ "${status}" == "available" ]]; then
                icon="${COLOR_GREEN}READY${COLOR_RESET}"
            else
                icon="${COLOR_YELLOW}NEED_INSTALL${COLOR_RESET}"
            fi
        else
            icon="${COLOR_RED}DISABLED${COLOR_RESET}"
        fi

        printf "  ${COLOR_GREEN}%-3s${COLOR_RESET} %-16s %-8s %-12b %s\n" \
            "${idx}" "${name}" "${enabled}" "${icon}" "${desc:-N/A}"
    done < <(parse_mcp_yaml)

    echo ""
    log_info "To install: /opt/ai-dev-server/scripts/mcp-install.sh <name>"
    log_info "To check:   /opt/ai-dev-server/scripts/mcp-status.sh"
}

main() {
    if [[ ! -f "${MCP_CONFIG}" ]]; then
        die "MCP config not found: ${MCP_CONFIG}" 2
    fi

    if [[ "${1:-}" == "--json" ]] || [[ "${1:-}" == "-j" ]]; then
        output_json
    else
        output_human
    fi
}

main "$@"
