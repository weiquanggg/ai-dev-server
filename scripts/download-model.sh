#!/bin/bash
# =============================================================================
# ai-dev-server download-model.sh
# =============================================================================
# Description:
#   Downloads a GGUF model from HuggingFace or a direct URL.
#   Supports huggingface-cli and hf CLI for HuggingFace repos,
#   and wget/curl for direct URLs.
#
# Usage:
#   /opt/ai-dev-server/scripts/download-model.sh <repo/model> <filename>
#   /opt/ai-dev-server/scripts/download-model.sh <direct_url>
#
# Examples:
#   download-model.sh mradermacher/Qwen3-Coder-30B-A3B-Instruct-GGUF Qwen3-Coder-30B-A3B-Instruct.IQ4_XS.gguf
#   download-model.sh https://example.com/model.gguf
# =============================================================================

set -euo pipefail

# --- Locate project root ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# --- Source common functions -----------------------------------------------
source "${PROJECT_ROOT}/bin/common.sh"
load_config

# --- Configuration ---------------------------------------------------------
readonly MODEL_DIR="${MODEL_DIR}"

# --- Download from HuggingFace ---------------------------------------------
download_from_hf() {
    local repo="$1"
    local filename="$2"

    ensure_dir "${MODEL_DIR}"
    cd "${MODEL_DIR}"

    # Prefer the newer 'hf' CLI
    if command_exists hf; then
        log_info "Using 'hf' CLI to download from HuggingFace..."
        log_info "Repo: ${repo}"
        log_info "File: ${filename}"
        hf download "${repo}" "${filename}" --local-dir .
        log_ok "Download complete: ${MODEL_DIR}/${filename}"
    elif command_exists huggingface-cli; then
        log_info "Using 'huggingface-cli' to download..."
        huggingface-cli download "${repo}" "${filename}" --local-dir .
        log_ok "Download complete: ${MODEL_DIR}/${filename}"
    else
        # Fallback to wget via HF direct link
        log_warn "huggingface-cli not available, using wget..."
        local url="https://huggingface.co/${repo}/resolve/main/${filename}"
        wget --continue --show-progress "${url}" -O "${filename}"
        log_ok "Download complete: ${MODEL_DIR}/${filename}"
    fi
}

# --- Download from direct URL ----------------------------------------------
download_from_url() {
    local url="$1"
    local filename
    filename="$(basename "${url}")"

    ensure_dir "${MODEL_DIR}"
    cd "${MODEL_DIR}"

    log_info "Downloading from URL: ${url}"
    log_info "Saving as: ${MODEL_DIR}/${filename}"

    if command_exists wget; then
        wget --continue --show-progress "${url}" -O "${filename}"
    elif command_exists curl; then
        curl -C - -L --progress-bar "${url}" -o "${filename}"
    else
        die "Neither wget nor curl is available." 6
    fi

    log_ok "Download complete: ${MODEL_DIR}/${filename}"
}

# --- Main ------------------------------------------------------------------
main() {
    if [[ $# -lt 1 ]]; then
        log_error "Usage:"
        log_error "  ${0} <huggingface_repo> <filename>"
        log_error "  ${0} <direct_url>"
        log_error ""
        log_error "Examples:"
        log_error "  ${0} mradermacher/Qwen3-Coder-30B-A3B-Instruct-GGUF Qwen3-Coder-30B-A3B-Instruct.IQ4_XS.gguf"
        log_error "  ${0} https://example.com/model.gguf"
        exit 1
    fi

    log_section "Download Model"

    if [[ $# -eq 2 ]]; then
        # HuggingFace repo + filename
        download_from_hf "$1" "$2"
    elif [[ "$1" =~ ^https?:// ]]; then
        # Direct URL
        download_from_url "$1"
    else
        die "Invalid arguments. Provide either a URL or a repo+filename pair." 1
    fi
}

main "$@"
