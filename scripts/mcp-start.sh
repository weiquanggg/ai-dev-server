#!/bin/bash
# =============================================================================
# ai-dev-server mcp-start.sh
# =============================================================================
# Description:
#   Starts enabled MCP servers as background processes.
#   Each server gets its own PID file and log in runtime/mcp/.
#   Reads config/mcp.yaml for server definitions.
#   Verifies server is alive after launch and logs startup status.
#
# Usage:
#   /opt/ai-dev-server/scripts/mcp-start.sh                    # Start all enabled
#   /opt/ai-dev-server/scripts/mcp-start.sh <server_name>      # Start specific
#   /opt/ai-dev-server/scripts/mcp-start.sh --dry-run          # Show commands only
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${PROJECT_ROOT}/bin/common.sh"
load_config

readonly MCP_RUNTIME_DIR="${RUNTIME_DIR}/mcp"

# --- Resolve real command for status reporting -----------------------------
cmd_label() { case "$1" in npx) echo "Node.js/npx" ;; uvx) echo "UV/uvx" ;; *) echo "$1" ;; esac; }

# --- Start a single MCP server process -------------------------------------
start_mcp_server() {
    local name="$1"
    local entry command desc enabled

    while IFS='|' read -r n e d c; do
        [[ "${n}" == "${name}" ]] && { enabled="${e}"; command="${c}"; desc="${d}"; break; }
    done < <(parse_mcp_yaml 2>/dev/null || true)

    if [[ -z "${command:-}" ]]; then
        log_error "MCP server '${name}' not found in config"; return 1
    fi
    if [[ "${enabled}" != "true" ]]; then
        log_warn "MCP '${name}' is disabled, skipping"; return 0
    fi

    local pid_file="${MCP_RUNTIME_DIR}/${name}.pid"
    local log_file="${MCP_RUNTIME_DIR}/${name}.log"
    ensure_dir "${MCP_RUNTIME_DIR}"

    # Already running?
    if [[ -f "${pid_file}" ]]; then
        local old_pid; old_pid="$(cat "${pid_file}")"
        if kill -0 "${old_pid}" 2>/dev/null; then
            log_info "MCP '${name}' already running (PID: ${old_pid})"; return 0
        fi
        log_info "Removing stale PID for ${name}"; rm -f "${pid_file}"
    fi

    # Runtime availability check
    if ! command_exists "${command}"; then
        log_error "Command '${command}' not found — install runtime first:"
        [[ "${command}" == "npx" ]] && log_error "  /opt/ai-dev-server/scripts/mcp-install.sh --install-node"
        [[ "${command}" == "uvx" ]] && log_error "  /opt/ai-dev-server/scripts/mcp-install.sh --install-uv"
        return 1
    fi
    log_info "Runtime OK: $(cmd_label "${command}") ($(${command} --version 2>&1 | head -1 || echo '?'))"

    # Build full command from yaml args
    local full_cmd="${command}" in_server=0 in_args=0
    while IFS='' read -r line; do
        [[ "${line}" =~ ^[[:space:]]{2}${name}: ]] && { in_server=1; continue; }
        [[ ${in_server} -eq 0 ]] && continue
        [[ "${line}" =~ ^[[:space:]]{2}[a-z] ]] && [[ ! "${line}" =~ ^[[:space:]]{4} ]] && break
        [[ "${line}" =~ ^[[:space:]]{4}args: ]] && { in_args=1; continue; }
        if [[ ${in_args} -eq 1 ]] && [[ "${line}" =~ ^[[:space:]]{6}-[[:space:]]*(.+) ]]; then
            local arg="${BASH_REMATCH[1]}"; arg="${arg#\"}"; arg="${arg%\"}"
            full_cmd="${full_cmd} ${arg}"
        fi
    done < "${MCP_CONFIG}"

    if [[ "${2:-}" == "--dry-run" ]]; then
        log_info "[DRY-RUN] Would start: ${full_cmd}"; return 0
    fi

    log_info "Starting MCP '${name}'..."
    log_info "  Command : ${command} ($(cmd_label "${command}"))"
    log_info "  PID file: ${pid_file}"
    log_info "  Log file: ${log_file}"

    # Clear old log
    :> "${log_file}"

    nohup ${full_cmd} &> "${log_file}" &
    local pid=$!
    echo "${pid}" > "${pid_file}"

    # Wait and verify
    sleep 2
    if kill -0 "${pid}" 2>/dev/null; then
        log_ok "MCP '${name}' RUNNING (PID: ${pid})"
    else
        log_error "MCP '${name}' FAILED to start."
        log_error "Last log lines (${log_file}):"
        tail -10 "${log_file}" 2>/dev/null || true
        rm -f "${pid_file}"
        return 1
    fi
}

start_all() {
    log_section "Starting MCP Servers"
    local started=0 failed=0 skipped=0

    while IFS='|' read -r name enabled desc command; do
        [[ -z "${name}" ]] && continue
        if [[ "${enabled}" == "true" ]]; then
            if start_mcp_server "${name}" "${1:-}"; then started=$((started + 1))
            else failed=$((failed + 1)); fi
        else
            log_info "Skipping disabled: ${name}"; skipped=$((skipped + 1))
        fi
    done < <(parse_mcp_yaml 2>/dev/null || true)

    echo ""
    printf "  ${COLOR_GREEN}Started${COLOR_RESET}: %-3d  ${COLOR_RED}Failed${COLOR_RESET}: %-3d  ${COLOR_YELLOW}Skipped${COLOR_RESET}: %-3d\n" "${started}" "${failed}" "${skipped}"
}

main() {
    ensure_dir "${MCP_RUNTIME_DIR}"

    if [[ -z "${1:-}" ]]; then
        start_all
    elif [[ "$1" == "--dry-run" ]]; then
        start_all "--dry-run"
    else
        start_mcp_server "$1" "${2:-}"
    fi
}

main "$@"
