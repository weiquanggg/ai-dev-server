# CLAUDE.md

## Project: {{PROJECT_NAME}}

AI-powered project managed by ai-dev-server.

## Environment

- **API**: http://192.168.2.166:4000/v1 (LiteLLM Gateway)
- **Model**: claude-sonnet (Qwen3-Coder 30B A3B backend)
- **Auth**: Bearer sk-local-ai-server
- **MCP Tools**: filesystem, git, sqlite, fetch

## Code Standards

### General
- Use meaningful variable and function names
- Keep functions small and focused (max 50 lines)
- Write comments for complex logic, not obvious code
- Prefer composition over inheritance
- Use absolute paths in shell scripts

### Python Standards
- Follow PEP 8
- Use type hints for all function signatures
- Prefer `pathlib.Path` over `os.path`
- Use `subprocess.run()` not `os.system()`
- Format docstrings with triple quotes

### Shell Standards
- Always use `set -euo pipefail`
- Quote all variable expansions: `"${VAR}"`
- Use `[[ ]]` not `[ ]` for conditions
- Use `printf` not `echo -e` for formatted output
- Source common functions from `bin/common.sh`

### JavaScript/Node Standards
- Use ES modules (`import`/`export`)
- Prefer `const` over `let`, no `var`
- Use async/await for async operations
- Add JSDoc comments for public APIs

## Testing Standards

### All Projects
- Write tests before bug fixes
- Test happy path AND error cases
- Keep test files next to source or in a `tests/` directory
- One test file per module
- Test names should describe the scenario

### Python
- Use `pytest` as the test runner
- Test files: `test_*.py`
- Use fixtures for common setup

### Shell
- Test manually with the ai-dev-server scripts
- Verify exit codes: `if command; then ... fi`
- Use `agent-test.sh` for integration tests

### Node.js
- Use `vitest` or `jest` as test runner
- Test files: `*.test.js`

## Commands

```bash
# Check server status
/opt/ai-dev-server/scripts/status.sh

# Run agent tests
/opt/ai-dev-server/scripts/agent-test.sh

# Benchmark inference
/opt/ai-dev-server/scripts/benchmark.sh 128

# View model info
/opt/ai-dev-server/scripts/model-info.sh
```

## Project Rules

1. **No API keys in code**: Use environment variables or config files
2. **No hardcoded paths**: Use `${PROJECT_ROOT}` or relative paths
3. **Log everything**: Use `log_info`/`log_warn`/`log_error` from common.sh
4. **Handle errors**: Check exit codes, use `die()` for fatal errors
5. **Keep it simple**: Default to the simplest solution that works
6. **Document decisions**: Add comments explaining WHY, not just WHAT
7. **Idempotent scripts**: Scripts should be safe to run multiple times
