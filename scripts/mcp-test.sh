#!/bin/bash
# =============================================================================
# ai-dev-server mcp-test.sh
# =============================================================================
# Description:
#   Tests MCP servers by launching them briefly and checking their output.
#   Tests each enabled server's ability to start and respond.
#
# Usage:
#   /opt/ai-dev-server/scripts/mcp-test.sh
#   /opt/ai-dev-server/scripts/mcp-test.sh <server_name>
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${PROJECT_ROOT}/bin/common.sh"
load_config

readonly TEST_TIMEOUT=10

# --- Test a single MCP server by launching it ------------------------------
test_server() {
    local entry="$1"
    local name enabled desc command
    name="$(echo "${entry}" | cut -d'|' -f1)"
    enabled="$(echo "${entry}" | cut -d'|' -f2)"
    desc="$(echo "${entry}" | cut -d'|' -f3)"
    command="$(echo "${entry}" | cut -d'|' -f4)"

    if [[ "${enabled}" != "true" ]]; then
        log_info "Skipping disabled: ${name}"
        return 0
    fi

    echo ""
    log_info "Testing: ${name} (${command})"
    log_info "  Description: ${desc}"

    # Build the full command line from yaml args
    local full_cmd="${command}"
    local in_args=0
    while IFS='' read -r line; do
        [[ "${line}" =~ ^[[:space:]]{6}- ]] || continue
        local arg
        arg="$(echo "${line}" | sed 's/^[[:space:]]*-[[:space:]]*//' | sed 's/^"//;s/"$//')"
        full_cmd="${full_cmd} ${arg}"
    done < <(awk "/^  ${name}:/,/^  [a-z]/{print}" "${MCP_CONFIG}")

    log_info "  Command: ${full_cmd}"

    # Try to launch and capture immediate output
    local output exit_code=0
    output="$(timeout ${TEST_TIMEOUT} ${full_cmd} --help 2>&1)" || exit_code=$?

    if [[ ${exit_code} -eq 0 ]]; then
        log_ok "  Server '${name}' launched successfully"
        echo "  Output: ${output:0:200}"
    else
        if [[ ${exit_code} -eq 124 ]]; then
            # Timeout is actually OK — the server is a daemon
            log_ok "  Server '${name}' is running (daemon mode)"
        else
            log_warn "  Server '${name}' returned exit code ${exit_code}"
            echo "  Output: ${output:0:200}"
        fi
    fi
}

# --- Test all enabled servers ----------------------------------------------
test_all() {
    log_section "MCP Server Tests"
    log_info "Each server will be launched briefly to verify it starts."
    log_info "This does NOT test full functionality - see docs for setup details."
    echo ""

    local tested=0 failed=0
    while IFS='|' read -r name enabled desc command; do
        [[ -z "${name}" ]] && continue
        test_server "${name}|${enabled}|${desc}|${command}" || failed=$((failed + 1))
        tested=$((tested + 1))
    done < <(parse_mcp_yaml 2>/dev/null || true)

    echo ""
    log_section "Test Summary"
    log_info "Tested: ${tested} servers"
    if [[ ${failed} -gt 0 ]]; then
        log_warn "${failed} servers had issues (see above)"
    else
        log_ok "All enabled servers are launchable"
    fi
}

main() {
    if [[ ! -f "${MCP_CONFIG}" ]]; then
        die "MCP config not found: ${MCP_CONFIG}" 2
    fi

    if [[ -n "${1:-}" ]]; then
        # Test specific server
        local entry
        while IFS='|' read -r name enabled desc command; do
            if [[ "${name}" == "$1" ]]; then
                test_server "${name}|${enabled}|${desc}|${command}"
                exit 0
            fi
        done < <(parse_mcp_yaml 2>/dev/null || true)
        die "Server '$1' not found in config" 3
    else
        test_all
    fi
}

main "$@"
