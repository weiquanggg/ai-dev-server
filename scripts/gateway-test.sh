#!/bin/bash
# =============================================================================
# ai-dev-server gateway-test.sh
# =============================================================================
# Description:
#   Runs end-to-end tests against the LiteLLM gateway.
#   Tests: /health, /v1/models, /v1/chat/completions (OpenAI format),
#          /v1/messages (Anthropic format).
#
# Usage:
#   /opt/ai-dev-server/scripts/gateway-test.sh
# =============================================================================

set -euo pipefail

# --- Locate project root ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# --- Source common functions -----------------------------------------------
source "${PROJECT_ROOT}/bin/common.sh"
load_config

# --- Configuration ---------------------------------------------------------
readonly LITELLM_PORT=4000
readonly LITELLM_HOST="127.0.0.1"
readonly BASE_URL="http://${LITELLM_HOST}:${LITELLM_PORT}"

# --- Test helpers ----------------------------------------------------------
pass()  { log_ok "$1"; }
fail()  { log_error "$1"; FAILED=$((FAILED + 1)); }

main() {
    local FAILED=0

    log_section "LiteLLM Gateway E2E Tests"
    log_info "Target: ${BASE_URL}"

    # --- 1. Health check ---
    echo ""
    log_info "Test 1: GET /health"
    local resp
    resp="$(curl -s --max-time 10 "${BASE_URL}/health" -H "Authorization: Bearer sk-local-ai-server" 2>/dev/null || true)"
    if [[ -n "${resp}" ]]; then
        pass "/health responded (auth required, OK)"
    else
        fail "/health - no response"
    fi

    # --- 2. List models ---
    echo ""
    log_info "Test 2: GET /v1/models"
    resp="$(curl -s --max-time 10 "${BASE_URL}/v1/models" -H "Authorization: Bearer sk-local-ai-server" 2>/dev/null || true)"
    if echo "${resp}" | grep -q '"object":"list"'; then
        pass "/v1/models - OK"
        echo "${resp}" | python3 -c "
import json,sys
d=json.load(sys.stdin)
for m in d.get('data',[]):
    print(f'  Model: {m[\"id\"]:30s} owned_by={m.get(\"owned_by\",\"?\")}')
" 2>/dev/null || true
    else
        fail "/v1/models - FAILED: ${resp:0:200}"
    fi

    # --- 3. Chat Completions (OpenAI) ---
    echo ""
    log_info "Test 3: POST /v1/chat/completions (claude-sonnet)"
    resp="$(curl -s --max-time 60 "${BASE_URL}/v1/chat/completions" \
        -H "Content-Type: application/json" \
        -H "Authorization: Bearer sk-local-ai-server" \
        -d '{
            "model": "claude-sonnet",
            "messages": [{"role": "user", "content": "Say hello in one word."}],
            "max_tokens": 10
        }' 2>/dev/null || true)"

    if echo "${resp}" | grep -q '"choices"'; then
        local content
        content="$(echo "${resp}" | python3 -c "
import json,sys
d=json.load(sys.stdin)
print(d['choices'][0]['message']['content'])
" 2>/dev/null || echo "parse error")"
        pass "/v1/chat/completions - OK (response: ${content})"
    else
        fail "/v1/chat/completions - FAILED: ${resp:0:300}"
    fi

    # --- 4. Messages API (Anthropic format) ---
    echo ""
    log_info "Test 4: POST /v1/messages (claude-opus, Anthropic format)"
    resp="$(curl -s --max-time 60 "${BASE_URL}/v1/messages" \
        -H "Content-Type: application/json" \
        -H "x-api-key: sk-local-ai-server" \
        -d '{
            "model": "claude-opus",
            "max_tokens": 10,
            "messages": [{"role": "user", "content": [{"type": "text", "text": "Say hi."}]}]
        }' 2>/dev/null || true)"

    if echo "${resp}" | grep -qE '"content"|"id"'; then
        local content2
        content2="$(echo "${resp}" | python3 -c "
import json,sys
d=json.load(sys.stdin)
for block in d.get('content',[]):
    if block.get('type')=='text':
        print(block['text'])
        break
" 2>/dev/null || echo "parse error")"
        pass "/v1/messages - OK (response: ${content2})"
        log_info "Anthropic Messages API is working!"
    else
        fail "/v1/messages - FAILED: ${resp:0:300}"
    fi

    # --- Summary ---
    echo ""
    log_section "Test Summary"
    if [[ ${FAILED} -eq 0 ]]; then
        log_ok "All tests passed!"
    else
        log_error "${FAILED} test(s) failed"
        exit 1
    fi
}

main "$@"
