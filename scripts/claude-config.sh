#!/bin/bash
# =============================================================================
# ai-dev-server claude-config.sh
# =============================================================================
# Description:
#   Generates complete Claude Code configuration from agent.yaml + mcp.yaml.
#   Output: settings.json (API), mcp.json (MCP servers), agent permissions.
#
# Usage:
#   /opt/ai-dev-server/scripts/claude-config.sh                  # Generate all
#   /opt/ai-dev-server/scripts/claude-config.sh --show           # Display all
#   /opt/ai-dev-server/scripts/claude-config.sh --install <dir>  # Install to project
#   /opt/ai-dev-server/scripts/claude-config.sh --agent-json     # Agent roles JSON
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${PROJECT_ROOT}/bin/common.sh"
load_config

readonly OUTPUT_DIR="${PROJECT_ROOT}/mcp"
readonly CC_CONFIG="${PROJECT_ROOT}/config/claude-code.yaml"
readonly AGENT_CONFIG="${PROJECT_ROOT}/config/agent.yaml"

# --- Read agent.yaml field by simple grep ----------------------------------
_agent_field() {
    local section="$1" key="$2" default="${3:-}"
    local in_section=0
    while IFS='' read -r line; do
        [[ "${line}" =~ ^${section}: ]] && { in_section=1; continue; }
        [[ ${in_section} -eq 1 ]] && [[ "${line}" =~ ^[a-z] ]] && [[ ! "${line}" =~ ^[[:space:]]{2} ]] && break
        if [[ ${in_section} -eq 1 ]] && [[ "${line}" =~ ^[[:space:]]{2}${key}:[[:space:]]*(.*) ]]; then
            local val="${BASH_REMATCH[1]}"
            val="${val#\"}"; val="${val%\"}"
            echo "${val}"; return
        fi
    done < "${AGENT_CONFIG}"
    echo "${default}"
}

# --- Generate settings.json ------------------------------------------------
generate_settings_json() {
    local api_key="sk-local-ai-server"
    local base_url="http://192.168.2.166:4000/v1"
    local model="claude-sonnet"
    local temperature="0.2"
    local max_tokens="16384"

    [[ -f "${CC_CONFIG}" ]] && {
        while IFS='' read -r line; do
            [[ "${line}" =~ api_key:[[:space:]]*\"(.+)\" ]] && api_key="${BASH_REMATCH[1]}"
            [[ "${line}" =~ base_url:[[:space:]]*\"(.+)\" ]] && base_url="${BASH_REMATCH[1]}"
            [[ "${line}" =~ model:[[:space:]]*\"(.+)\" ]] && model="${BASH_REMATCH[1]}"
        done < "${CC_CONFIG}"
    }
    [[ -f "${AGENT_CONFIG}" ]] && {
        temperature="$(_agent_field "agent" "temperature" "0.2")"
        max_tokens="$(_agent_field "agent" "max_tokens" "16384")"
    }

    cat << SETTINGS_EOF
{
  "apiKey": "${api_key}",
  "model": "${model}",
  "baseURL": "${base_url}",
  "temperature": ${temperature},
  "maxTokens": ${max_tokens},
  "metadata": {
    "project": "ai-dev-server",
    "server": "http://192.168.2.166:4000"
  }
}
SETTINGS_EOF
}

# --- Generate mcp.json -----------------------------------------------------
generate_mcp_json() {
    local mcp_servers=()
    while IFS='|' read -r name enabled desc command; do
        [[ "${enabled}" == "true" ]] && mcp_servers+=("${name}")
    done < <(parse_mcp_yaml 2>/dev/null || true)
    [[ -f "${CC_CONFIG}" ]] && {
        local cc_list=() in_list=0
        while IFS='' read -r line; do
            [[ "${line}" =~ mcp_servers: ]] && { in_list=1; continue; }
            [[ ${in_list} -eq 1 ]] && [[ "${line}" =~ ^[[:space:]]*-[[:space:]]*(.+) ]] && cc_list+=("${BASH_REMATCH[1]}") || in_list=0
        done < "${CC_CONFIG}"
        [[ ${#cc_list[@]} -gt 0 ]] && mcp_servers=("${cc_list[@]}")
    }

    echo '{'
    echo '  "mcpServers": {'
    local idx=0 total=${#mcp_servers[@]}
    for server_name in "${mcp_servers[@]}"; do
        idx=$((idx + 1))
        local command=""
        while IFS='|' read -r n e d c; do [[ "${n}" == "${server_name}" ]] && { command="${c}"; break; }; done < <(parse_mcp_yaml 2>/dev/null || true)
        [[ -z "${command}" ]] && continue

        local args_json="[" in_server=0 in_args=0 arg_idx=0
        while IFS='' read -r line; do
            [[ "${line}" =~ ^[[:space:]]{2}${server_name}: ]] && { in_server=1; continue; }
            [[ ${in_server} -eq 0 ]] && continue
            [[ "${line}" =~ ^[[:space:]]{2}[a-z] ]] && [[ ! "${line}" =~ ^[[:space:]]{4} ]] && break
            [[ "${line}" =~ ^[[:space:]]{4}args: ]] && { in_args=1; continue; }
            if [[ ${in_args} -eq 1 ]] && [[ "${line}" =~ ^[[:space:]]{6}-[[:space:]]*(.+) ]]; then
                local arg="${BASH_REMATCH[1]}"; arg="${arg#\"}"; arg="${arg%\"}"
                [[ ${arg_idx} -gt 0 ]] && args_json+=", "
                args_json+="\"${arg}\""; arg_idx=$((arg_idx + 1))
            fi
        done < "${MCP_CONFIG}"
        args_json+="]"
        local comma=","; [[ ${idx} -eq ${total} ]] && comma=""
        echo "    \"${server_name}\": {"
        echo "      \"command\": \"${command}\","
        echo "      \"args\": ${args_json}"
        echo "    }${comma}"
    done
    echo '  }'
    echo '}'
}

# --- Generate agent-permission.json ----------------------------------------
generate_agent_permissions_json() {
    echo '{'
    echo '  "agent_permissions": {'
    echo '    "auto_approve": ['
    local first=1
    for tool in $(_agent_field "mcp" "auto_approve" "" | tr ',' ' '); do
        [[ -z "${tool}" ]] && continue
        local t; t="$(echo "${tool}" | xargs | sed 's/^-\s*//')"
        [[ -z "${t}" ]] && continue
        [[ ${first} -eq 0 ]] && echo ","
        printf '      "%s"' "${t}"
        first=0
    done
    echo ''
    echo '    ],'
    echo '    "require_approval": ['
    first=1
    for tool in $(grep -A20 'require_approval:' "${AGENT_CONFIG}" 2>/dev/null | grep '^\s*- "' | sed 's/.*"\(.*\)".*/\1/'); do
        [[ ${first} -eq 0 ]] && echo ","
        printf '      "%s"' "${tool}"
        first=0
    done
    echo ''
    echo '    ]'
    echo '  }'
    echo '}'
}

# --- Agent roles JSON (for tool dispatch) ----------------------------------
generate_agent_roles_json() {
    echo '{ "agent_roles": ['
    local found_roles=()
    local in_roles=0
    while IFS='' read -r line; do
        if [[ "${line}" =~ ^[[:space:]]{2}roles: ]]; then in_roles=1; continue; fi
        [[ ${in_roles} -eq 0 ]] && continue
        # Stop at next top-level key (2-space indent that is NOT a sub-field of a role)
        if [[ "${line}" =~ ^[[:space:]]{2}[a-z] ]] && [[ ! "${line}" =~ ^[[:space:]]{4} ]]; then
            in_roles=0; continue
        fi
        if [[ "${line}" =~ ^[[:space:]]{4}([a-zA-Z_]+):$ ]]; then
            local candidate="${BASH_REMATCH[1]}"
            case "${candidate}" in
                auto_approve|require_approval) ;;
                description|model|temperature|system_prompt|mcp_tools) ;;
                *) found_roles+=("${candidate}") ;;
            esac
        fi
    done < "${AGENT_CONFIG}"

    local idx=0 total=${#found_roles[@]}
    for role_name in "${found_roles[@]}"; do
        idx=$((idx + 1))
        # Read role fields by scanning the role's YAML block
        local desc="" model="" temp=""
        local in_target=0
        while IFS='' read -r rline; do
            # Enter the target role block
            if [[ "${rline}" =~ ^[[:space:]]{4}${role_name}:$ ]]; then in_target=1; continue; fi
            [[ ${in_target} -eq 0 ]] && continue
            # Exit at next role or end of roles
            if [[ "${rline}" =~ ^[[:space:]]{4}[a-zA-Z_]+: ]] && [[ ! "${rline}" =~ ^[[:space:]]{4}${role_name}: ]]; then break; fi
            # Ensure we're still indented (subfield)
            if [[ ! "${rline}" =~ ^[[:space:]]{6} ]]; then break; fi
            if [[ "${rline}" =~ ^[[:space:]]{6}description:[[:space:]]*\"(.+)\" ]]; then desc="${BASH_REMATCH[1]}"
            elif [[ "${rline}" =~ ^[[:space:]]{6}description:[[:space:]]*(.+) ]]; then desc="${BASH_REMATCH[1]}"
            elif [[ "${rline}" =~ ^[[:space:]]{6}model:[[:space:]]*\"(.+)\" ]]; then model="${BASH_REMATCH[1]}"
            elif [[ "${rline}" =~ ^[[:space:]]{6}model:[[:space:]]*(.+) ]]; then model="${BASH_REMATCH[1]}"
            elif [[ "${rline}" =~ ^[[:space:]]{6}temperature:[[:space:]]*(.+) ]]; then temp="${BASH_REMATCH[1]}"
            fi
        done < "${AGENT_CONFIG}"
        [[ -z "${model}" ]] && model="claude-sonnet"
        [[ -z "${temp}" ]] && temp="0.2"
        local comma=","; [[ ${idx} -eq ${total} ]] && comma=""
        cat << ROLEEOF
    {
      "name": "${role_name}",
      "description": "${desc}",
      "model": "${model}",
      "temperature": ${temp}
    }${comma}
ROLEEOF
    done
    echo '  ]'
    echo '}'
}

# --- Write / Show / Install ------------------------------------------------
write_configs() {
    ensure_dir "${OUTPUT_DIR}"
    generate_settings_json > "${OUTPUT_DIR}/claude-settings.json"
    log_ok "Generated: ${OUTPUT_DIR}/claude-settings.json"
    generate_mcp_json > "${OUTPUT_DIR}/claude-mcp.json"
    log_ok "Generated: ${OUTPUT_DIR}/claude-mcp.json"
    generate_agent_permissions_json > "${OUTPUT_DIR}/agent-permissions.json"
    log_ok "Generated: ${OUTPUT_DIR}/agent-permissions.json"
    generate_agent_roles_json > "${OUTPUT_DIR}/agent-roles.json"
    log_ok "Generated: ${OUTPUT_DIR}/agent-roles.json"
    echo ""
    log_info "To install into a project: ${0} --install <project_dir>"
}

show_configs() {
    log_section "settings.json"
    generate_settings_json
    echo ""
    log_section "mcp.json"
    generate_mcp_json
    echo ""
    log_section "agent-roles.json"
    generate_agent_roles_json
}

install_to_project() {
    local target="$1"
    [[ ! -d "${target}" ]] && die "Directory not found: ${target}" 3
    local cd="${target}/.claude"; ensure_dir "${cd}"
    generate_settings_json > "${cd}/settings.json"
    generate_mcp_json > "${cd}/mcp.json"
    generate_agent_permissions_json > "${cd}/agent-permissions.json"
    log_ok "Installed to: ${cd}/"
    log_info "  settings.json           — API config (LiteLLM gateway)"
    log_info "  mcp.json                — MCP servers (filesystem, git, sqlite, fetch)"
    log_info "  agent-permissions.json  — Tool auto-approve / require-approval"
    echo ""
    log_info "Run: cd ${target} && claude"
}

main() {
    case "${1:-}" in
        --show|-s)          show_configs ;;
        --install|-i)       [[ -z "${2:-}" ]] && die "Usage: ${0} --install <dir>" 1; install_to_project "$2" ;;
        --agent-json)       generate_agent_roles_json ;;
        --perm-json)        generate_agent_permissions_json ;;
        *)                  write_configs ;;
    esac
}

main "${@}"
