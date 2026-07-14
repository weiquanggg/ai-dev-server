#!/bin/bash
# =============================================================================
# ai-dev-server model-info.sh
# =============================================================================
# Description:
#   Displays detailed information about the current model and all registered
#   models from config/models.yaml.
#
# Usage:
#   /opt/ai-dev-server/scripts/model-info.sh              # Current model info
#   /opt/ai-dev-server/scripts/model-info.sh --all        # All registered models
#   /opt/ai-dev-server/scripts/model-info.sh <name>       # Specific model info
# =============================================================================

set -euo pipefail

# --- Locate project root ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# --- Source common functions -----------------------------------------------
source "${PROJECT_ROOT}/bin/common.sh"
load_config

# --- Display single model detail -------------------------------------------
show_model_detail() {
    local entry="$1"
    local label="${2:-}"

    local name file context desc
    name="$(echo "${entry}" | cut -d'|' -f1)"
    file="$(echo "${entry}" | cut -d'|' -f2)"
    context="$(echo "${entry}" | cut -d'|' -f3)"
    desc="$(echo "${entry}" | cut -d'|' -f4)"

    # Resolve actual file path
    local model_path
    if [[ "${file}" =~ ^/ ]]; then
        model_path="${file}"
    else
        model_path="${MODEL_DIR}/${file}"
    fi

    local size_human status
    if [[ -f "${model_path}" ]]; then
        local real_size_path="${model_path}"
        # Resolve symlink for size calculation
        if [[ -L "${model_path}" ]]; then
            real_size_path="$(readlink -f "${model_path}" 2>/dev/null || echo "${model_path}")"
        fi
        if [[ -f "${real_size_path}" ]]; then
            size_human="$(format_bytes "$(stat -c%s "${real_size_path}" 2>/dev/null || echo 0)")"
        else
            size_human="-"
        fi
        if [[ -L "${model_path}" ]]; then
            status="${COLOR_GREEN}present (symlink)${COLOR_RESET}"
        else
            status="${COLOR_GREEN}present${COLOR_RESET}"
        fi
    elif [[ -L "${model_path}" ]]; then
        local real_path
        real_path="$(readlink -f "${model_path}" 2>/dev/null || echo "")"
        if [[ -n "${real_path}" ]] && [[ -f "${real_path}" ]]; then
            size_human="$(format_bytes "$(stat -c%s "${real_path}" 2>/dev/null || echo 0)")"
            status="${COLOR_GREEN}present (symlink)${COLOR_RESET}"
        else
            size_human="-"
            status="${COLOR_RED}broken symlink${COLOR_RESET}"
        fi
    else
        size_human="-"
        status="${COLOR_RED}missing${COLOR_RESET}"
    fi

    if [[ -n "${label}" ]]; then
        echo -e "${COLOR_CYAN}${COLOR_BOLD}--- ${label} ---${COLOR_RESET}"
    fi

    echo ""
    printf "  %-16s: %s\n" "Name"        "${name}"
    printf "  %-16s: %s\n" "File"        "${file}"
    printf "  %-16s: %s\n" "Path"        "${model_path}"
    printf "  %-16s: %s\n" "Size"        "${size_human}"
    printf "  %-16s: %s\n" "Status"      "${status}"
    printf "  %-16s: %s\n" "Context"     "${context:-N/A (default)}"
    printf "  %-16s: %s\n" "Description" "${desc:-N/A}"
    echo ""
}

# --- Display all models ----------------------------------------------------
show_all_models() {
    log_section "All Registered Models"

    if [[ ! -f "${MODELS_YAML}" ]]; then
        die "models.yaml not found: ${MODELS_YAML}" 2
    fi

    local current
    current="$(current_model_name)"

    local entries
    mapfile -t entries < <(parse_models_yaml 2>/dev/null || true)

    if [[ ${#entries[@]} -eq 0 ]]; then
        log_warn "No models registered in ${MODELS_YAML}"
        exit 3
    fi

    for entry in "${entries[@]}"; do
        local name
        name="$(echo "${entry}" | cut -d'|' -f1)"
        local label="Model: ${name}"
        [[ "${name}" == "${current}" ]] && label="${label} [CURRENT]"
        show_model_detail "${entry}" "${label}"
    done
}

# --- Show current model ----------------------------------------------------
show_current_model() {
    log_section "Current Model"

    local current
    current="$(current_model_name)"

    if [[ -z "${current}" ]]; then
        log_warn "No current model set (${CURRENT_MODEL_FILE} is empty or missing)"
        log_info "Set one with: switch-model.sh <name>"
        exit 4
    fi

    # Also show if process is running with a different model
    if is_pid_alive; then
        local pid
        pid="$(read_pid)"
        local running_model
        running_model="$(loaded_model "${pid}")"
        if [[ -n "${running_model}" ]]; then
            local running_basename
            running_basename="$(basename "${running_model}")"
            # Find the registered file for current model
            local reg_file=""
            for entry in "${entries[@]}"; do
                local n
                n="$(echo "${entry}" | cut -d'|' -f1)"
                if [[ "${n}" == "${current}" ]]; then
                    reg_file="$(echo "${entry}" | cut -d'|' -f2)"
                    break
                fi
            done
            # Compare: running basename vs registered filename
            if [[ -n "${reg_file}" ]] && [[ "${running_basename}" != "${reg_file}" ]]; then
                log_warn "Running model differs from current-model setting!"
                log_info "  current-model says: ${current} (${reg_file})"
                log_info "  Running process has: ${running_basename}"
            fi
        fi
    fi

    # Find in registry
    local entries
    mapfile -t entries < <(parse_models_yaml 2>/dev/null || true)
    local found_entry=""

    for entry in "${entries[@]}"; do
        local name
        name="$(echo "${entry}" | cut -d'|' -f1)"
        if [[ "${name}" == "${current}" ]]; then
            found_entry="${entry}"
            break
        fi
    done

    if [[ -n "${found_entry}" ]]; then
        show_model_detail "${found_entry}" "Current Model"
    else
        log_warn "Current model '${current}' not found in ${MODELS_YAML}"
        echo ""
        echo "  Name: ${current}"
        echo ""
    fi
}

# --- Main ------------------------------------------------------------------
main() {
    if [[ -z "${1:-}" ]]; then
        show_current_model
    elif [[ "$1" == "--all" ]] || [[ "$1" == "-a" ]]; then
        show_all_models
    else
        # Show specific model by name
        local entries
        mapfile -t entries < <(parse_models_yaml 2>/dev/null || true)
        local found_entry=""

        for entry in "${entries[@]}"; do
            local name
            name="$(echo "${entry}" | cut -d'|' -f1)"
            if [[ "${name}" == "$1" ]]; then
                found_entry="${entry}"
                break
            fi
        done

        if [[ -n "${found_entry}" ]]; then
            show_model_detail "${found_entry}" "Model: $1"
        else
            die "Model '$1' not found in ${MODELS_YAML}" 5
        fi
    fi
}

main "$@"
