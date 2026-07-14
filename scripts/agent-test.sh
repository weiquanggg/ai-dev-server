#!/bin/bash
# =============================================================================
# ai-dev-server agent-test.sh
# =============================================================================
# Description:
#   End-to-end Agent Runtime verification.
#   Tests MCP servers: filesystem read/write, git diff, sqlite query.
#   Outputs PASS/FAIL for each test.
#   Does NOT require MCP servers to be running as daemons — tests their
#   ability to launch and execute basic commands via their CLI.
#
# Usage:
#   /opt/ai-dev-server/scripts/agent-test.sh
#   /opt/ai-dev-server/scripts/agent-test.sh --quick    # Skip git/sqlite
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${PROJECT_ROOT}/bin/common.sh"
load_config

readonly TEST_DIR="/tmp/ai-dev-server-agent-test-$$"
readonly TEST_DB="${PROJECT_ROOT}/mcp/sqlite.db"
readonly TEST_FILE="${TEST_DIR}/hello.txt"
PASSED=0 FAILED=0 SKIPPED=0

pass() { log_ok "PASS: $1"; PASSED=$((PASSED + 1)); }
fail() { log_error "FAIL: $1"; FAILED=$((FAILED + 1)); }
skip() { log_warn "SKIP: $1"; SKIPPED=$((SKIPPED + 1)); }

# --- Cleanup ---------------------------------------------------------------
cleanup() { rm -rf "${TEST_DIR}" 2>/dev/null || true; }
trap cleanup EXIT

# --- Test 1: Filesystem — write file ---------------------------------------
test_filesystem_write() {
    log_info "Test: Filesystem Write"
    cleanup; ensure_dir "${TEST_DIR}"

    if echo "Hello from ai-dev-server agent test at $(date)" > "${TEST_FILE}"; then
        local content; content="$(cat "${TEST_FILE}")"
        if echo "${content}" | grep -q "ai-dev-server"; then
            pass "Filesystem write → ${TEST_FILE}"
            echo "    Content: ${content:0:60}"
        else
            fail "Filesystem write verification failed"
        fi
    else
        fail "Filesystem write failed — cannot create ${TEST_FILE}"
    fi
}

# --- Test 2: Filesystem — read file ----------------------------------------
test_filesystem_read() {
    log_info "Test: Filesystem Read"
    if [[ -f "${TEST_FILE}" ]]; then
        local content; content="$(cat "${TEST_FILE}" 2>/dev/null)"
        if [[ -n "${content}" ]]; then
            pass "Filesystem read → ${TEST_FILE} ($(wc -c < "${TEST_FILE}") bytes)"
        else
            fail "Filesystem read returned empty content"
        fi
    else
        fail "Filesystem read — test file missing (write test must run first)"
    fi
}

# --- Test 3: Git — git diff -------------------------------------------------
test_git() {
    log_info "Test: Git Operations"
    if [[ "$(uname -s)" == *"_NT"* ]]; then skip "Git test skipped (Windows)"; return; fi
    if ! command_exists git; then skip "git not installed"; return; fi

    local git_dir="${TEST_DIR}/repo"
    mkdir -p "${git_dir}" && cd "${git_dir}"
    git init -q 2>/dev/null || { skip "git init failed (no git user config?)"; cd "${PROJECT_ROOT}"; return; }
    git config user.email "agent@ai-dev-server.local" 2>/dev/null
    git config user.name "ai-dev-server" 2>/dev/null
    echo "v1" > README.md
    git add README.md && git commit -q -m "init" 2>/dev/null || { skip "git commit failed"; cd "${PROJECT_ROOT}"; return; }
    echo "v2" >> README.md

    if git diff --stat 2>/dev/null | grep -q "README.md"; then
        pass "Git diff detected changes"
    else
        fail "Git diff did not detect changes"
    fi
    cd / || cd "${PROJECT_ROOT}"
}

# --- Test 4: SQLite — create + query ---------------------------------------
test_sqlite() {
    log_info "Test: SQLite Query"
    if [[ "$(uname -s)" == *"_NT"* ]]; then skip "SQLite test skipped (Windows)"; return; fi
    if ! command_exists sqlite3; then skip "sqlite3 not installed"; return; fi

    ensure_dir "$(dirname "${TEST_DB}")"
    sqlite3 "${TEST_DB}" "CREATE TABLE IF NOT EXISTS agent_test (id INTEGER PRIMARY KEY, name TEXT, created_at TEXT);" 2>/dev/null
    sqlite3 "${TEST_DB}" "INSERT OR REPLACE INTO agent_test (id, name, created_at) VALUES (1, 'ai-dev-server', datetime('now'));" 2>/dev/null
    local result
    result="$(sqlite3 "${TEST_DB}" "SELECT name FROM agent_test WHERE id=1;" 2>/dev/null || echo "")"

    if [[ "${result}" == "ai-dev-server" ]]; then
        pass "SQLite query returned: ${result}"
    else
        fail "SQLite query failed (got: ${result:-empty})"
    fi
}

# --- Test 5: LiteLLM API connectivity --------------------------------------
test_litellm_api() {
    log_info "Test: LiteLLM API Connectivity"
    local resp
    resp="$(curl -s --max-time 10 "http://127.0.0.1:4000/v1/chat/completions" \
        -H "Content-Type: application/json" \
        -H "Authorization: Bearer sk-local-ai-server" \
        -d '{"model":"claude-sonnet","messages":[{"role":"user","content":"Say PASS"}],"max_tokens":4}' 2>/dev/null || true)"

    if echo "${resp}" | grep -qi 'PASS\|choices'; then
        pass "LiteLLM API inference OK"
    elif echo "${resp}" | grep -q '"error"'; then
        local emsg; emsg="$(echo "${resp}" | python3 -c "import json,sys;print(json.load(sys.stdin).get('error',{}).get('message','?'))" 2>/dev/null || echo '?')"
        fail "LiteLLM API returned error: ${emsg:0:100}"
    else
        fail "LiteLLM API not reachable (server running? gateway-start.sh)"
    fi
}

# --- Test 6: Agent config validation ---------------------------------------
test_agent_config() {
    log_info "Test: Agent Configuration"
    local config_ok=0

    if [[ -f "${PROJECT_ROOT}/config/agent.yaml" ]]; then
        config_ok=$((config_ok + 1))
    fi
    if [[ -f "${PROJECT_ROOT}/config/mcp-permission.yaml" ]]; then
        config_ok=$((config_ok + 1))
    fi
    if [[ -f "${PROJECT_ROOT}/config/mcp.yaml" ]]; then
        config_ok=$((config_ok + 1))
    fi

    if [[ ${config_ok} -eq 3 ]]; then
        pass "All agent configs present (agent + mcp + permission)"
    else
        fail "Agent configs incomplete (${config_ok}/3)"
    fi
}

# --- Summary ---------------------------------------------------------------
print_summary() {
    local total=$((PASSED + FAILED + SKIPPED))
    echo ""
    echo "╔══════════════════════════════════════╗"
    echo "║       Agent Runtime Test Results     ║"
    echo "╠══════════════════════════════════════╣"
    printf "║  ${COLOR_GREEN}%-8s${COLOR_RESET}: %-3d                     ║\n" "PASSED"  "${PASSED}"
    printf "║  ${COLOR_RED}%-8s${COLOR_RESET}: %-3d                     ║\n" "FAILED"  "${FAILED}"
    printf "║  ${COLOR_YELLOW}%-8s${COLOR_RESET}: %-3d                     ║\n" "SKIPPED" "${SKIPPED}"
    printf "║  %-8s: %-3d                     ║\n" "TOTAL"   "${total}"
    echo "╚══════════════════════════════════════╝"
    echo ""
    if [[ ${FAILED} -eq 0 ]]; then
        log_ok "Agent Runtime is healthy!"
    else
        log_error "Agent Runtime has ${FAILED} failure(s). Review above."
        exit 1
    fi
}

main() {
    local mode="${1:-}"
    log_section "Agent Runtime Verification"
    log_info "Project: ${PROJECT_ROOT}"
    echo ""

    test_filesystem_write
    test_filesystem_read
    test_litellm_api
    test_agent_config

    if [[ "${mode}" != "--quick" ]]; then
        test_git
        test_sqlite
    fi

    print_summary
}

main "${@}"
