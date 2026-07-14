#!/bin/bash
# =============================================================================
# ai-dev-server create-ai-project.sh
# =============================================================================
# Description:
#   Creates a new AI project directory with Claude Code configuration,
#   MCP servers, and API settings. Uses templates from templates/claude-project/.
#   Does NOT modify existing projects — only creates new ones.
#
# Usage:
#   /opt/ai-dev-server/scripts/create-ai-project.sh <project_path>
#   /opt/ai-dev-server/scripts/create-ai-project.sh <project_path> --type python
#   /opt/ai-dev-server/scripts/create-ai-project.sh <project_path> --type node
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${PROJECT_ROOT}/bin/common.sh"
load_config

readonly TEMPLATES_DIR="${PROJECT_ROOT}/templates/claude-project"

# --- Create project skeleton -----------------------------------------------
create_project() {
    local target="$1"
    local proj_type="${2:-generic}"

    # Check if target already exists
    if [[ -d "${target}" ]]; then
        die "Directory already exists: ${target}" 2
    fi

    log_section "Creating AI Project"
    log_info "Path: ${target}"
    log_info "Type: ${proj_type}"

    # Create directory structure
    ensure_dir "${target}"
    ensure_dir "${target}/.claude"
    ensure_dir "${target}/src"
    ensure_dir "${target}/docs"

    # --- Copy Claude Code templates ---
    if [[ -f "${TEMPLATES_DIR}/.claude/settings.json" ]]; then
        cp "${TEMPLATES_DIR}/.claude/settings.json" "${target}/.claude/settings.json"
        log_info "  Created: .claude/settings.json  (API config -> LiteLLM)"
    else
        log_warn "Template not found: settings.json — generating inline"
        cat > "${target}/.claude/settings.json" << 'SETEOF'
{
  "apiKey": "sk-local-ai-server",
  "model": "claude-sonnet",
  "baseURL": "http://192.168.2.166:4000/v1"
}
SETEOF
    fi

    if [[ -f "${TEMPLATES_DIR}/.claude/mcp.json" ]]; then
        cp "${TEMPLATES_DIR}/.claude/mcp.json" "${target}/.claude/mcp.json"
        log_info "  Created: .claude/mcp.json        (4 MCP servers: filesystem, git, sqlite, fetch)"
    else
        log_warn "Template not found: mcp.json — generating inline"
        cat > "${target}/.claude/mcp.json" << 'MCPEOF'
{
  "mcpServers": {
    "filesystem": {
      "command": "npx",
      "args": ["-y", "@anthropic-ai/mcp-server-filesystem", "/home/weiquan/projects"]
    },
    "git": {
      "command": "uvx",
      "args": ["mcp-server-git"]
    },
    "sqlite": {
      "command": "uvx",
      "args": ["mcp-server-sqlite", "--db-path", "/opt/ai-dev-server/mcp/sqlite.db"]
    },
    "fetch": {
      "command": "uvx",
      "args": ["mcp-server-fetch"]
    }
  }
}
MCPEOF
    fi

    # --- Create .gitignore ---
    cat > "${target}/.gitignore" << 'GIEOF'
# ai-dev-server
.claude/settings.json

# Python
__pycache__/
*.py[cod]
*.egg-info/
.venv/
venv/
.env

# Node
node_modules/

# IDE
.idea/
.vscode/
*.swp
*.swo
GIEOF

    # --- Create README.md ---
    cat > "${target}/README.md" << READEOF
# $(basename "${target}")

AI-powered project using ai-dev-server.

## Setup

\`\`\`bash
# API connection is pre-configured in .claude/
# Start using Claude Code:
cd ${target}
claude
\`\`\`

## API

- Endpoint: http://192.168.2.166:4000/v1
- Auth: Bearer sk-local-ai-server
- Model: claude-sonnet (Qwen3-Coder 30B backend)

## MCP Tools

This project has 4 MCP servers pre-configured:
- **filesystem** - Read/write files within allowed paths
- **git** - Git repository operations
- **sqlite** - SQLite database queries
- **fetch** - HTTP content retrieval
READEOF

    # --- Copy CLAUDE.md template ---
    if [[ -f "${TEMPLATES_DIR}/CLAUDE.md" ]]; then
        # Replace template variables
        sed "s/{{PROJECT_NAME}}/$(basename "${target}")/g" \
            "${TEMPLATES_DIR}/CLAUDE.md" > "${target}/CLAUDE.md"
        log_info "  Created: CLAUDE.md              (project rules + code standards)"
    fi

    # --- Type-specific setup ---
    case "${proj_type}" in
        python)
            ensure_dir "${target}/src/$(basename "${target}")"
            cat > "${target}/src/$(basename "${target}")/__init__.py" << 'PYEOF'
"""AI-generated project."""
PYEOF
            cat > "${target}/requirements.txt" << 'PYEOF'
# Add project dependencies here
PYEOF
            log_info "  Created: Python project skeleton"
            ;;
        node)
            ensure_dir "${target}/src"
            cat > "${target}/package.json" << 'NODEEOF'
{
  "name": "$(basename "${target}")",
  "version": "1.0.0",
  "description": "AI-generated project",
  "main": "src/index.js",
  "scripts": {
    "start": "node src/index.js"
  },
  "private": true
}
NODEEOF
            log_info "  Created: Node.js project skeleton"
            ;;
    esac

    # --- Summary ---
    log_section "Project Created"
    log_ok "Project ready at: ${target}"
    echo ""
    echo "  Next steps:"
    echo "    cd ${target}"
    echo "    claude                           # Start Claude Code with MCP tools"
    echo ""
    echo "  To use in Continue (VS Code):"
    echo "    Add to ~/.continue/config.json:"
    echo "    { \"models\": [{ \"model\": \"claude-sonnet\","
    echo "      \"apiBase\": \"http://192.168.2.166:4000/v1\","
    echo "      \"apiKey\": \"sk-local-ai-server\" }] }"
}

# --- Main ------------------------------------------------------------------
main() {
    if [[ $# -lt 1 ]]; then
        log_error "Usage: ${0} <project_path> [--type python|node]"
        log_error "Example: ${0} ~/my-ai-project --type python"
        exit 1
    fi

    local target proj_type="generic"
    target="$(resolve_path "$1")"

    shift
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --type|-t) proj_type="$2"; shift 2 ;;
            *) shift ;;
        esac
    done

    create_project "${target}" "${proj_type}"
}

main "$@"
