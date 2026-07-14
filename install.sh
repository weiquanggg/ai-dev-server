#!/bin/bash
# =============================================================================
# ai-dev-server install.sh
# =============================================================================
# Description:
#   System check and configuration script.
#   Detects the environment and creates the initial project layout.
#   Does NOT install any software packages.
#
# Usage:
#   sudo /opt/ai-dev-server/scripts/../install.sh   (from project root)
#   or
#   sudo bash ./install.sh
# =============================================================================

set -euo pipefail

# --- Locate project root ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
cd "${SCRIPT_DIR}"

# (During first install, common.sh may not exist yet.
#  Source it if available, otherwise define minimal utilities inline.)
COMMON_LIB="${SCRIPT_DIR}/bin/common.sh"
if [[ -f "${COMMON_LIB}" ]]; then
    source "${COMMON_LIB}"
else
    # Minimal inline utilities for first install
    readonly COLOR_RED='\033[0;31m'
    readonly COLOR_GREEN='\033[0;32m'
    readonly COLOR_YELLOW='\033[0;33m'
    readonly COLOR_CYAN='\033[0;36m'
    readonly COLOR_RESET='\033[0m'
    log_info()  { echo -e "${COLOR_CYAN}[INFO]${COLOR_RESET}  $*"; }
    log_ok()    { echo -e "${COLOR_GREEN}[OK]${COLOR_RESET}    $*"; }
    log_warn()  { echo -e "${COLOR_YELLOW}[WARN]${COLOR_RESET}  $*"; }
    log_error() { echo -e "${COLOR_RED}[ERROR]${COLOR_RESET} $*"; }
    log_section() { echo ""; echo -e "${COLOR_CYAN}--- $* ---${COLOR_RESET}"; echo ""; }
fi

# -----------------------------------------------------------------------------
# System Check Functions
# -----------------------------------------------------------------------------

check_os() {
    log_section "1. Operating System"

    if [[ -f /etc/os-release ]]; then
        source /etc/os-release
        log_info "OS: ${NAME} ${VERSION_ID}"
        log_info "Kernel: $(uname -r)"
    else
        log_warn "Unable to detect OS distribution."
    fi
}

check_gpu() {
    log_section "2. GPU"

    if command -v nvidia-smi >/dev/null 2>&1; then
        log_ok "nvidia-smi found"
        nvidia-smi --query-gpu=name,memory.total,driver_version,cuda_version --format=csv 2>/dev/null || nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv
    else
        log_error "nvidia-smi not found - GPU may not be available"
    fi
}

check_cuda() {
    log_section "3. CUDA"

    if [[ -d /usr/local/cuda ]]; then
        log_ok "CUDA installation found: /usr/local/cuda"
        if [[ -f /usr/local/cuda/version.json ]]; then
            python3 -c "import json; d=json.load(open('/usr/local/cuda/version.json')); print(f'CUDA {d[\"cuda\"][\"version\"]}')" 2>/dev/null || true
        fi
    else
        log_warn "CUDA not found at /usr/local/cuda"
    fi

    if command -v nvcc >/dev/null 2>&1; then
        log_ok "nvcc found"
        nvcc --version 2>&1 | grep "release" || true
    else
        log_warn "nvcc not in PATH (check /usr/local/cuda/bin)"
    fi
}

check_llama_server() {
    log_section "4. llama-server"

    local found=""
    # Search common locations
    for path in \
        "/opt/ai-dev-server/llama.cpp/build/bin/llama-server" \
        "/home/weiquan/AI/llama.cpp/build/bin/llama-server" \
        "$(which llama-server 2>/dev/null || true)" \
        "$(find /home -name 'llama-server' -type f 2>/dev/null | head -1)" \
        "$(find /opt -name 'llama-server' -type f 2>/dev/null | head -1)"; do
        if [[ -n "${path}" ]] && [[ -x "${path}" ]]; then
            found="${path}"
            break
        fi
    done

    if [[ -n "${found}" ]]; then
        log_ok "llama-server found: ${found}"
        "${found}" --version 2>&1 | head -1 || true
    else
        log_warn "llama-server not found"
        log_info "Build it from source: https://github.com/ggerganov/llama.cpp"
    fi
}

check_python() {
    log_section "5. Python"

    if command -v python3 >/dev/null 2>&1; then
        log_ok "python3: $(python3 --version 2>&1)"
    else
        log_warn "python3 not found"
    fi

    if command -v pip3 >/dev/null 2>&1; then
        log_ok "pip3: $(pip3 --version 2>&1)"
    else
        log_warn "pip3 not found"
    fi

    # Check for hf CLI
    if command -v hf >/dev/null 2>&1; then
        log_ok "hf CLI available"
    fi
}

check_git() {
    log_section "6. Git"

    if command -v git >/dev/null 2>&1; then
        log_ok "git: $(git --version 2>&1)"
    else
        log_warn "git not found"
    fi
}

check_cmake() {
    log_section "7. CMake"

    if command -v cmake >/dev/null 2>&1; then
        log_ok "cmake: $(cmake --version 2>&1 | head -1)"
    else
        log_warn "cmake not found"
    fi
}

check_gcc() {
    log_section "8. GCC"

    if command -v gcc >/dev/null 2>&1; then
        log_ok "gcc: $(gcc --version 2>&1 | head -1)"
    else
        log_warn "gcc not found"
    fi
}

check_disk() {
    log_section "9. Disk Space"

    df -h /opt/ai-dev-server 2>/dev/null || df -h /
    echo ""
    log_info "Models directory free space:"
    df -h /opt/ai-dev-server/models 2>/dev/null || log_warn "models directory not yet created"
}

check_ram() {
    log_section "10. Memory"

    free -h
}

check_network() {
    log_section "11. Network"

    log_info "Primary IP: $(hostname -I 2>/dev/null | awk '{print $1}' || echo 'unknown')"
    log_info "Hostname: $(hostname)"
}

# -----------------------------------------------------------------------------
# Config Generation
# -----------------------------------------------------------------------------

generate_config() {
    log_section "Generating Config"

    local config_file="/opt/ai-dev-server/config/server.conf"

    if [[ -f "${config_file}" ]]; then
        log_info "Config already exists: ${config_file}"
        log_info "To regenerate, delete it first: rm ${config_file}"
        return
    fi

    # Auto-detect llama-server
    local llama_bin=""
    for path in \
        "/home/weiquan/AI/llama.cpp/build/bin/llama-server" \
        "$(which llama-server 2>/dev/null || true)"; do
        if [[ -n "${path}" ]] && [[ -x "${path}" ]]; then
            llama_bin="${path}"
            break
        fi
    done

    if [[ -z "${llama_bin}" ]]; then
        llama_bin="/path/to/llama-server"
        log_warn "Could not auto-detect llama-server. Please edit config manually."
    fi

    cat > "${config_file}" << EOF
# ai-dev-server Configuration
# Generated: $(date)

MODEL_DIR=/opt/ai-dev-server/models
LLAMA_SERVER=${llama_bin}
HOST=0.0.0.0
PORT=8080
CONTEXT=32768
GPU_LAYERS=999
THREADS=8
LOG_DIR=/opt/ai-dev-server/logs
RUNTIME_DIR=/opt/ai-dev-server/runtime
EOF

    log_ok "Config generated: ${config_file}"
    log_info "Review and edit as needed."
}

# -----------------------------------------------------------------------------
# Create Directories
# -----------------------------------------------------------------------------

create_dirs() {
    log_section "Creating Directories"

    local dirs=(
        "/opt/ai-dev-server/backups"
        "/opt/ai-dev-server/bin"
        "/opt/ai-dev-server/config"
        "/opt/ai-dev-server/docs"
        "/opt/ai-dev-server/logs"
        "/opt/ai-dev-server/models"
        "/opt/ai-dev-server/runtime"
        "/opt/ai-dev-server/scripts"
        "/opt/ai-dev-server/services"
    )

    for dir in "${dirs[@]}"; do
        if [[ ! -d "${dir}" ]]; then
            mkdir -p "${dir}"
            log_info "Created: ${dir}"
        else
            log_info "Exists: ${dir}"
        fi
    done

    # Set ownership if running as root
    if [[ "${EUID:-0}" -eq 0 ]]; then
        local target_user="${SUDO_USER:-weiquan}"
        chown -R "${target_user}:${target_user}" /opt/ai-dev-server 2>/dev/null || true
        log_info "Ownership set to ${target_user}"
    fi
}

# -----------------------------------------------------------------------------
# Summary
# -----------------------------------------------------------------------------

print_summary() {
    log_section "Installation Complete"

    echo "Project root: /opt/ai-dev-server"
    echo ""
    echo "Next steps:"
    echo "  1. Review config:  vim /opt/ai-dev-server/config/server.conf"
    echo "  2. Download model: /opt/ai-dev-server/scripts/download-model.sh <repo> <file>"
    echo "  3. Start server:   /opt/ai-dev-server/scripts/start.sh"
    echo "  4. Check status:   /opt/ai-dev-server/scripts/status.sh"
    echo ""
    echo "Optional:"
    echo "  5. Enable systemd: sudo cp /opt/ai-dev-server/services/ai-dev-server.service /etc/systemd/system/"
    echo "     sudo systemctl daemon-reload"
    echo "     sudo systemctl enable ai-dev-server"
}

# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------

main() {
    echo ""
    echo "╔══════════════════════════════════════════════╗"
    echo "║       ai-dev-server System Check             ║"
    echo "║       Version: $(cat "${SCRIPT_DIR}/VERSION" 2>/dev/null || echo '1.0.0')                         ║"
    echo "╚══════════════════════════════════════════════╝"

    create_dirs

    check_os
    check_gpu
    check_cuda
    check_llama_server
    check_python
    check_git
    check_cmake
    check_gcc
    check_disk
    check_ram
    check_network

    generate_config

    print_summary
}

main "$@"
