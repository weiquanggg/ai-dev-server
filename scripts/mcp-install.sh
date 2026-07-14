#!/bin/bash
# =============================================================================
# ai-dev-server mcp-install.sh
# =============================================================================
# Description:
#   Installs MCP runtime dependencies (node, npm, npx, uv, uvx) and MCP
#   server packages from config/mcp.yaml. Supports individual runtime install
#   with version verification.
#
# Usage:
#   /opt/ai-dev-server/scripts/mcp-install.sh                  # Install all enabled servers
#   /opt/ai-dev-server/scripts/mcp-install.sh <server_name>     # Install specific server
#   /opt/ai-dev-server/scripts/mcp-install.sh --check           # Check runtimes only
#   /opt/ai-dev-server/scripts/mcp-install.sh --all             # Install ALL runtimes + servers
#   /opt/ai-dev-server/scripts/mcp-install.sh --install-node    # Install Node.js + npm + npx
#   /opt/ai-dev-server/scripts/mcp-install.sh --install-uv      # Install uv + uvx
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${PROJECT_ROOT}/bin/common.sh"
load_config

# --- Runtime version table (for display) -----------------------------------
RUNTIME_TABLE=(
    "node|Node.js|sudo apt install nodejs npm"
    "npm|NPM|sudo apt install nodejs npm"
    "npx|NPX Runner|sudo apt install nodejs npm"
    "uv|UV Package Manager|curl -LsSf https://astral.sh/uv/install.sh | sh"
    "uvx|UVX Runner|curl -LsSf https://astral.sh/uv/install.sh | sh"
    "python3|Python3|sudo apt install python3"
)

_single_runtime_check() {
    local cmd="$1" label="$2"
    if command_exists "${cmd}"; then
        local ver; ver="$(${cmd} --version 2>&1 | head -1 || echo '?')"
        log_ok "${label}: ${ver:0:80}"
        return 0
    else
        log_error "${label}: NOT INSTALLED"
        return 1
    fi
}

# --- Enhanced check (used by --check and post-install verify) --------------
check_runtimes() {
    log_section "MCP Runtime Check"
    local ok=0 missing=0

    for entry in "${RUNTIME_TABLE[@]}"; do
        local cmd label install_hint
        cmd="$(echo "${entry}" | cut -d'|' -f1)"
        label="$(echo "${entry}" | cut -d'|' -f2)"
        install_hint="$(echo "${entry}" | cut -d'|' -f3)"

        if command_exists "${cmd}"; then
            local ver; ver="$(${cmd} --version 2>&1 | head -1 || echo '?')"
            printf "  ${COLOR_GREEN}%-8s${COLOR_RESET} %-20s %s\n" "[OK]" "${label}" "${ver:0:60}"
            ok=$((ok + 1))
        else
            printf "  ${COLOR_RED}%-8s${COLOR_RESET} %-20s -> %s\n" "[MISSING]" "${label}" "${install_hint}"
            missing=$((missing + 1))
        fi
    done

    echo ""
    log_info "OK: ${ok}, Missing: ${missing}"
    return 0
}

# --- Install Node.js runtime (node + npm + npx) ----------------------------
install_nodejs() {
    log_section "Installing Node.js Runtime"

    if command_exists node && command_exists npm && command_exists npx; then
        log_ok "Node.js runtime already installed"
        _single_runtime_check "node" "Node.js"
        _single_runtime_check "npm" "npm"
        _single_runtime_check "npx" "npx"
        return 0
    fi

    log_info "Installing via apt..."
    if sudo apt update -qq 2>/dev/null && sudo apt install -y nodejs npm 2>&1 | tail -5; then
        :
    else
        log_error "apt install failed. Try manually: sudo apt install nodejs npm"
        return 1
    fi

    echo ""
    log_info "Verifying installation..."
    local all_ok=0
    _single_runtime_check "node"  "Node.js" && all_ok=$((all_ok + 1))
    _single_runtime_check "npm"   "npm"      && all_ok=$((all_ok + 1))
    _single_runtime_check "npx"   "npx"      && all_ok=$((all_ok + 1))

    if [[ ${all_ok} -eq 3 ]]; then
        log_ok "Node.js runtime fully installed (node + npm + npx)"
        return 0
    else
        log_warn "Node.js runtime partially installed (${all_ok}/3)"
        return 1
    fi
}

# --- Install uv runtime (uv + uvx) -----------------------------------------
install_uv() {
    log_section "Installing uv Runtime"

    if command_exists uv && command_exists uvx; then
        log_ok "uv runtime already installed"
        _single_runtime_check "uv" "uv"
        _single_runtime_check "uvx" "uvx"
        return 0
    fi

    log_info "Installing via official installer..."
    if curl -LsSf https://astral.sh/uv/install.sh 2>/dev/null | bash 2>&1 | tail -5; then
        export PATH="${HOME}/.local/bin:${PATH}"
        # Also add to ~/.bashrc if not already there
        if ! grep -q '.local/bin' "${HOME}/.bashrc" 2>/dev/null; then
            echo 'export PATH="${HOME}/.local/bin:${PATH}"' >> "${HOME}/.bashrc"
        fi
    else
        log_warn "Could not auto-install uv"
        return 1
    fi

    echo ""
    log_info "Verifying installation..."
    export PATH="${HOME}/.local/bin:${PATH}"
    local all_ok=0
    _single_runtime_check "uv"  "uv"  && all_ok=$((all_ok + 1))
    _single_runtime_check "uvx" "uvx" && all_ok=$((all_ok + 1))

    if [[ ${all_ok} -eq 2 ]]; then
        log_ok "uv runtime fully installed (uv + uvx)"
        return 0
    else
        log_warn "uv runtime partially installed (${all_ok}/2)"
        return 1
    fi
}

# --- Install all runtimes --------------------------------------------------
install_all_runtimes() {
    log_section "Installing All MCP Runtimes"
    local ok=0
    install_nodejs && ok=$((ok + 1)) || log_warn "Node.js install had issues"
    install_uv && ok=$((ok + 1)) || log_warn "uv install had issues"
    echo ""
    check_runtimes || true
    log_info "Runtimes installed: ${ok}/2"
}

# --- Install a specific MCP server package (post-runtime) ------------------
install_server() {
    local entry="$1"
    local name enabled desc command
    name="$(echo "${entry}" | cut -d'|' -f1)"
    enabled="$(echo "${entry}" | cut -d'|' -f2)"
    command="$(echo "${entry}" | cut -d'|' -f4)"

    if [[ "${enabled}" != "true" ]]; then
        log_warn "MCP '${name}' is disabled"
        return 1
    fi

    log_section "Installing MCP: ${name}"
    log_info "Runtime: ${command}"

    if [[ "${command}" == "npx" ]]; then
        if ! command_exists npx; then
            log_error "npx not available. Run: ${0} --install-node"
            return 1
        fi
        local pkg; pkg="$(grep -A10 "^  ${name}:" "${MCP_CONFIG}" 2>/dev/null | grep -oP '"\K[^"]+(?=")' | grep -E '^@|mcp-server' | head -1 || true)"
        if [[ -n "${pkg}" ]]; then
            log_info "Pre-downloading: ${pkg}..."
            npx -y "${pkg}" --version 2>/dev/null || true
            log_ok "MCP '${name}' ✓ (npx: ${pkg})"
        fi
    elif [[ "${command}" == "uvx" ]]; then
        if ! command_exists uvx; then
            log_error "uvx not available. Run: ${0} --install-uv"
            return 1
        fi
        local pkg; pkg="$(grep -A10 "^  ${name}:" "${MCP_CONFIG}" 2>/dev/null | grep -oP '"\K[^"]+(?=")' | grep 'mcp-server' | head -1 || true)"
        if [[ -n "${pkg}" ]]; then
            log_info "Verifying: ${pkg}..."
            uvx "${pkg}" --version 2>/dev/null || true
            log_ok "MCP '${name}' ✓ (uvx: ${pkg})"
        fi
    else
        log_info "No extra install needed"
    fi
}

install_all_servers() {
    log_section "Installing All Enabled MCP Servers"
    "${SCRIPT_DIR}/mcp-list.sh" 2>/dev/null || true
    local installed=0 skipped=0
    while IFS='|' read -r name enabled desc command; do
        [[ -z "${name}" ]] && continue
        if [[ "${enabled}" == "true" ]]; then
            install_server "${name}|${enabled}|${desc}|${command}" && installed=$((installed + 1)) || true
        else
            skipped=$((skipped + 1))
        fi
    done < <(parse_mcp_yaml 2>/dev/null || true)
    log_info "Installed: ${installed}, Skipped: ${skipped}"
}

# --- Main ------------------------------------------------------------------
main() {
    case "${1:-}" in
        --check|-c)            check_runtimes ;;
        --all|-a)              install_all_runtimes; install_all_servers ;;
        --install-node|-n)     install_nodejs ;;
        --install-uv|-u)       install_uv ;;
        "")
            if command_exists npx || command_exists uvx; then
                install_all_servers
            else
                log_warn "No runtimes found. Running check..."
                check_runtimes
                echo ""
                log_info "Install runtimes first:"
                log_info "  ${0} --all          # Install everything"
                log_info "  ${0} --install-node # Node.js only"
                log_info "  ${0} --install-uv   # uv only"
            fi
            ;;
        *)
            local entry=""
            while IFS='|' read -r n e d c; do
                [[ "${n}" == "$1" ]] && entry="${n}|${e}|${d}|${c}" && break
            done < <(parse_mcp_yaml 2>/dev/null || true)
            if [[ -z "${entry}" ]]; then
                die "MCP server '$1' not found" 3
            fi
            install_server "${entry}"
            ;;
    esac
}

main "$@"
