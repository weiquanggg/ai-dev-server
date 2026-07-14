# ai-dev-server Global Memory
# Persistent knowledge shared across sessions and projects.

## Server Info
- **Host**: weiquan-CVN-Z590-GAMING-PRO (192.168.2.166)
- **OS**: Ubuntu 24.04.4 LTS
- **GPU**: NVIDIA GeForce RTX 2080 Ti 22GB
- **Driver**: 595.71.05 / CUDA 13.2
- **llama.cpp**: CUDA build (commit 91c631b)

## API
- **LiteLLM Gateway**: http://192.168.2.166:4000/v1
- **llama-server**: http://127.0.0.1:8080 (internal)
- **Master Key**: sk-local-ai-server

## Models
- **Default**: Qwen3-Coder-30B-A3B-Instruct IQ4_XS (15.4G, Context 32768)

## MCP Tools
- filesystem (npx) — /home/weiquan/projects
- git (uvx)
- sqlite (uvx) — /opt/ai-dev-server/mcp/sqlite.db
- fetch (uvx)
