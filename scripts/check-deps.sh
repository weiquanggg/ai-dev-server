#!/bin/bash
# =============================================================================
# ai-dev-server check-deps.sh
# =============================================================================
# Description:
#   Comprehensive dependency check for the entire ai-dev-server stack.
#   Checks: CUDA, GPU, nvidia-driver, llama-server, python, node, npm, npx,
#   uv, uvx, sqlite3, git, curl, jq. Outputs PASS/FAIL with version info.
#
# Usage:
#   /opt/ai-dev-server/scripts/check-deps.sh
#   /opt/ai-dev-server/scripts/check-deps.sh --json
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${PROJECT_ROOT}/bin/common.sh"
load_config

PASSED=0; FAILED=0; WARNED=0
declare -A RESULTS

check() {
    local name="$1" cmd="$2" hint="${3:-}"
    if command_exists "${cmd}"; then
        local ver; ver="$(${cmd} --version 2>&1 | head -1 || echo '?')"
        RESULTS["${name}"]="PASS|${ver:0:80}"
        PASSED=$((PASSED + 1))
    else
        RESULTS["${name}"]="FAIL|${hint:-not installed}"
        FAILED=$((FAILED + 1))
    fi
}

check_nvidia() {
    local name="nvidia-smi"
    if command_exists nvidia-smi; then
        local driver; driver="$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -1 || echo '?')"
        local gpu; gpu="$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -1 || echo '?')"
        RESULTS["${name}"]="PASS|Driver=${driver}, GPU=${gpu}"
        PASSED=$((PASSED + 1))
    else
        RESULTS["${name}"]="FAIL|nvidia-smi not found"
        FAILED=$((FAILED + 1))
    fi
}

check_cuda() {
    local name="CUDA"
    if [[ -d /usr/local/cuda ]] && [[ -f /usr/local/cuda/bin/nvcc ]]; then
        local ver; ver="$(/usr/local/cuda/bin/nvcc --version 2>&1 | grep 'release' | awk '{print $NF}' | tr -d ',' || echo '?')"
        RESULTS["${name}"]="PASS|${ver}"
        PASSED=$((PASSED + 1))
    elif command_exists nvcc; then
        local ver; ver="$(nvcc --version 2>&1 | grep 'release' | awk '{print $NF}' | tr -d ',' || echo '?')"
        RESULTS["${name}"]="PASS|${ver} (PATH)"
        PASSED=$((PASSED + 1))
    else
        RESULTS["${name}"]="FAIL|CUDA toolkit not found"
        FAILED=$((FAILED + 1))
    fi
}

check_llama_server() {
    local name="llama-server"
    local bin="${LLAMA_SERVER:-}"
    if [[ -z "${bin}" ]] || [[ ! -x "${bin}" ]]; then
        bin="$(find /home /opt -name 'llama-server' -type f 2>/dev/null | head -1 || true)"
    fi
    if [[ -n "${bin}" ]] && [[ -x "${bin}" ]]; then
        local ver; ver="$(${bin} --version 2>&1 | head -1 || echo '?')"
        RESULTS["${name}"]="PASS|${ver:0:80} (${bin})"
        PASSED=$((PASSED + 1))
    else
        RESULTS["${name}"]="FAIL|llama-server binary not found"
        FAILED=$((FAILED + 1))
    fi
}

output_human() {
    log_section "ai-dev-server Dependency Check"
    log_info "Project: ${PROJECT_ROOT}"
    log_info "Version: $(cat "${PROJECT_ROOT}/VERSION" 2>/dev/null || echo '?')"
    echo ""

    check_nvidia
    check_cuda
    check_llama_server

    check "Python3"    "python3"  "sudo apt install python3"
    check "Node.js"    "node"     "sudo apt install nodejs"
    check "npm"        "npm"      "sudo apt install npm"
    check "npx"        "npx"      "sudo apt install nodejs npm"
    check "uv"         "uv"       "curl -LsSf https://astral.sh/uv/install.sh | sh"
    check "uvx"        "uvx"      "curl -LsSf https://astral.sh/uv/install.sh | sh"
    check "sqlite3"    "sqlite3"  "sudo apt install sqlite3"
    check "git"        "git"      "sudo apt install git"
    check "curl"       "curl"     "sudo apt install curl"
    check "jq"         "jq"       "sudo apt install jq"

    echo ""
    printf "  %-18s %-6s %s\n" "COMPONENT" "STATUS" "DETAILS"
    printf "  %-18s %-6s %s\n" "-----------------" "------" "-------"

    local order=(
        "nvidia-smi" "CUDA" "llama-server" "Python3" "Node.js" "npm" "npx"
        "uv" "uvx" "sqlite3" "git" "curl" "jq"
    )

    for name in "${order[@]}"; do
        local val="${RESULTS[${name}]}"
        local status detail
        status="$(echo "${val}" | cut -d'|' -f1)"
        detail="$(echo "${val}" | cut -d'|' -f2-)"

        case "${status}" in
            PASS) printf "  %-18s ${COLOR_GREEN}%-6s${COLOR_RESET} %s\n" "${name}" "PASS" "${detail}" ;;
            FAIL) printf "  %-18s ${COLOR_RED}%-6s${COLOR_RESET} %s\n" "${name}" "FAIL" "${detail}" ;;
            WARN) printf "  %-18s ${COLOR_YELLOW}%-6s${COLOR_RESET} %s\n" "${name}" "WARN" "${detail}" ;;
        esac
    done

    echo ""
    printf "  ${COLOR_GREEN}PASS${COLOR_RESET}: %d  ${COLOR_RED}FAIL${COLOR_RESET}: %d\n" "${PASSED}" "${FAILED}"

    if [[ ${FAILED} -eq 0 ]]; then
        log_ok "All dependencies satisfied!"
    else
        log_warn "${FAILED} dependency(s) missing — see install hints above"
        exit 1
    fi
}

output_json() {
    check_nvidia; check_cuda; check_llama_server
    check "Python3" "python3" ""; check "Node.js" "node" ""; check "npm" "npm" ""
    check "npx" "npx" ""; check "uv" "uv" ""; check "uvx" "uvx" ""
    check "sqlite3" "sqlite3" ""; check "git" "git" ""; check "curl" "curl" ""; check "jq" "jq" ""

    echo '{ "dependencies": ['
    local first=1
    for name in nvidia-smi CUDA llama-server Python3 "Node.js" npm npx uv uvx sqlite3 git curl jq; do
        local val="${RESULTS[${name}]}"
        local status detail
        status="$(echo "${val}" | cut -d'|' -f1)"
        detail="$(echo "${val}" | cut -d'|' -f2-)"
        [[ ${first} -eq 0 ]] && echo ","
        printf '  {"component":"%s","status":"%s","detail":"%s"}' "${name}" "${status}" "${detail}"
        first=0
    done
    echo ""
    echo "],"
    echo "  \"summary\": { \"passed\": ${PASSED}, \"failed\": ${FAILED} }"
    echo "}"
}

main() {
    if [[ "${1:-}" == "--json" ]] || [[ "${1:-}" == "-j" ]]; then
        output_json
    else
        output_human
    fi
}

main "$@"
