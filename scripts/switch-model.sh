#!/bin/bash
# =============================================================================
# ai-dev-server switch-model.sh
# =============================================================================
# Description:
#   Lists all registered models from config/models.yaml.
#   Switches to a different model: stops server, updates current-model, restarts.
#   Performs full health check after switching.
#
# Usage:
#   /opt/ai-dev-server/scripts/switch-model.sh                 # List models
#   /opt/ai-dev-server/scripts/switch-model.sh <model_name>    # Switch
# =============================================================================

set -euo pipefail

# --- Locate project root ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# --- Source common functions -----------------------------------------------
source "${PROJECT_ROOT}/bin/common.sh"
load_config

# --- List models from YAML registry ----------------------------------------
list_models_from_yaml() {
    log_section "Registered Models"
    log_info "Config: ${MODELS_YAML}"

    if [[ ! -f "${MODELS_YAML}" ]]; then
        log_warn "models.yaml not found at ${MODELS_YAML}"
        log_info "Create one with format:"
        echo ""
        echo "  models:"
        echo "    my-model:"
        echo '      file: "model.gguf"'
        echo "      context: 32768"
        echo '      description: "My model"'
        exit 2
    fi

    local entries
    mapfile -t entries < <(parse_models_yaml 2>/dev/null || true)

    if [[ ${#entries[@]} -eq 0 ]]; then
        log_warn "No models defined in ${MODELS_YAML}"
        exit 3
    fi

    local current
    current="$(current_model_name)"

    printf "  %-4s %-22s %-48s %8s  %s\n" "IDX" "NAME" "FILE" "CTX" "DESC"
    printf "  %-4s %-22s %-48s %8s  %s\n" "---" "----" "----" "---" "----"

    local idx=0
    for entry in "${entries[@]}"; do
        idx=$((idx + 1))
        local name file context desc size_human
        name="$(echo "${entry}" | cut -d'|' -f1)"
        file="$(echo "${entry}" | cut -d'|' -f2)"
        context="$(echo "${entry}" | cut -d'|' -f3)"
        desc="$(echo "${entry}" | cut -d'|' -f4)"

        # Resolve actual file and get size
        local real_path
        if [[ "${file}" =~ ^/ ]]; then
            real_path="${file}"
        else
            real_path="${MODEL_DIR}/${file}"
        fi

        if [[ -f "${real_path}" ]]; then
            size_human="$(format_bytes "$(stat -c%s "${real_path}" 2>/dev/null || echo 0)")"
        elif [[ -f "$(readlink -f "${real_path}" 2>/dev/null || true)" ]]; then
            real_path="$(readlink -f "${real_path}")"
            size_human="$(format_bytes "$(stat -c%s "${real_path}" 2>/dev/null || echo 0)")"
        else
            size_human="MISSING"
        fi

        # Mark current model
        local marker=" "
        [[ "${name}" == "${current}" ]] && marker="*"

        printf "  ${COLOR_GREEN}%-4s${COLOR_RESET}${marker}%-21s %-48s %6s  %s\n" \
            "${idx}" "${name}" "(${file})" "${context}" "${desc}"

        if [[ "${size_human}" == "MISSING" ]]; then
            echo -e "       ${COLOR_YELLOW}[WARN] File not found: ${real_path}${COLOR_RESET}"
        fi
    done

    echo ""
    log_info "(*) = currently loaded model"
    log_info "To switch: ${0} <model_name>"
}

# --- Switch to model -------------------------------------------------------
switch_to_model() {
    local target="$1"
    local entries
    mapfile -t entries < <(parse_models_yaml 2>/dev/null || true)

    # Find the model by name (exact match first, then partial)
    local found_entry=""
    for entry in "${entries[@]}"; do
        local name
        name="$(echo "${entry}" | cut -d'|' -f1)"
        if [[ "${name}" == "${target}" ]]; then
            found_entry="${entry}"
            break
        fi
    done

    # Partial match
    if [[ -z "${found_entry}" ]]; then
        local matches=0
        for entry in "${entries[@]}"; do
            local name
            name="$(echo "${entry}" | cut -d'|' -f1)"
            if [[ "${name}" == *"${target}"* ]]; then
                found_entry="${entry}"
                matches=$((matches + 1))
            fi
        done
        if [[ ${matches} -gt 1 ]]; then
            log_error "Multiple models match '${target}'. Please be more specific."
            return 3
        fi
    fi

    if [[ -z "${found_entry}" ]]; then
        log_error "Model '${target}' not found in ${MODELS_YAML}"
        echo ""
        log_info "Registered models:"
        parse_models_yaml 2>/dev/null | while IFS='|' read -r n f c d; do
            echo "  - ${n}"
        done
        return 4
    fi

    local new_name new_file
    new_name="$(echo "${found_entry}" | cut -d'|' -f1)"
    new_file="$(echo "${found_entry}" | cut -d'|' -f2)"

    # Resolve file path
    local model_path
    if [[ "${new_file}" =~ ^/ ]]; then
        model_path="${new_file}"
    else
        model_path="${MODEL_DIR}/${new_file}"
    fi

    if [[ ! -f "${model_path}" ]]; then
        log_error "Model file not found: ${model_path}"
        log_info "Download it first: /opt/ai-dev-server/scripts/download-model.sh"
        return 5
    fi

    log_section "Switching Model"
    log_info "From: $(current_model_name)"
    log_info "To:   ${new_name}"
    log_info "File: ${model_path}"

    # Stop current server
    log_info "Stopping current server..."
    "${SCRIPT_DIR}/stop.sh" --force || log_warn "Stop returned non-zero, continuing..."
    sleep 2

    # Update current-model
    write_current_model "${new_name}"

    # Start with new model
    log_info "Starting server with new model..."
    "${SCRIPT_DIR}/start.sh"
}

# --- Main ------------------------------------------------------------------
main() {
    if [[ -z "${1:-}" ]]; then
        list_models_from_yaml
        exit 0
    fi

    switch_to_model "$1"
}

main "$@"
