# ai-dev-server

企业级局域网 LLM 服务平台 — 基于 llama.cpp 的统一 AI 推理服务。

## 版本

1.9.0

## 架构

```
  浏览器 / 客户端
       │
  ┌────┴──────────────────────────────────────────┐
  │  Web Control Plane :8088 (FastAPI)            │
  │  Dashboard │ Models │ Agents │ Logs │ Security│
  │  RBAC: admin / developer / viewer             │
  └────┬──────────────────────┬───────────────────┘
       │                      │
  ┌────┴────────┐    ┌────────┴──────────┐
  │ LiteLLM     │    │ llama-server      │
  │ :4000       │    │ :8080 (CUDA)      │
  │ OpenAI+     │    │ Qwen3-Coder 30B   │
  │ Anthropic   │    │ A3B IQ4_XS 15.4G  │
  └────┬────────┘    └────────┬──────────┘
       │                      │
  ┌────┴──────────────────────┴───────────────────┐
  │  MCP Servers: filesystem git sqlite fetch     │
  │  Agent Runtime: 3 roles (coder/analyst/reviewer)│
  │  Production: metrics | audit | benchmarks     │
  └───────────────────────────────────────────────┘
```

## 核心能力

| 层 | 功能 | 版本状态 |
|---|------|---------|
| **推理层** | llama.cpp CUDA + GGUF 模型管理 + 多模型切换 | ✅ |
| **网关层** | LiteLLM Gateway (OpenAI + Anthropic API) + 客户端 Key | ✅ |
| **工具层** | MCP Servers (filesystem/git/sqlite/fetch) 生命周期管理 | ✅ |
| **Agent 层** | 3 角色 (coder/analyst/reviewer) + CLAUDE.md 生成 | ✅ |
| **Web 层** | FastAPI Control Plane + 5 页面 + WebSocket 实时监控 | ✅ |
| **安全层** | RBAC (3 角色) + 审计日志 + API Key 管理 | ✅ |
| **运维层** | 依赖检查 + 性能基准 + 备份恢复 + 监控面板 | ✅ |
| **生产层** | systemd 服务 + 日志轮转 + metrics + statistics | ✅ |

## 端口

| 端口 | 服务 | 用途 |
|------|------|------|
| 8080 | llama-server | 内部推理（仅 localhost） |
| 4000 | LiteLLM Gateway | 统一 API（OpenAI + Anthropic） |
| 8088 | Web Control Plane | Web 管理面板 + REST API |

## 目录结构

```
/opt/ai-dev-server/
├── bin/common.sh              # 公共函数库（821行）
├── config/                    # 7个 YAML 配置文件
│   ├── server.conf            # 服务器主配置
│   ├── models.yaml            # 模型注册表
│   ├── litellm.yaml           # LiteLLM 网关配置
│   ├── mcp.yaml               # MCP Server 注册
│   ├── mcp-permission.yaml    # MCP 权限控制
│   ├── agent.yaml             # Agent 角色定义
│   ├── auth.yaml              # 用户认证（敏感）
│   ├── api-keys.yaml          # API Key（敏感）
│   └── web.yaml               # Web 配置
├── docs/                      # 架构文档
├── memory/                    # 持久化知识库
├── runtime/                   # 运行时数据
│   ├── audit/                 # 审计日志 (JSONL)
│   ├── statistics/            # 统计计数器
│   ├── benchmarks/            # 性能历史
│   └── metrics.json           # GPU 指标
├── scripts/                   # 30 个管理脚本
├── services/                  # 3 个 systemd 服务
├── templates/                 # Claude Code 项目模板
├── web/                       # Web Control Plane
│   ├── app.py                 # FastAPI 应用
│   └── templates/             # 5 个 HTML 页面
└── VERSION
```

## 快速开始

### 环境要求

- Ubuntu 24.04 LTS
- NVIDIA GPU + Driver (595+)
- CUDA Toolkit 13.2
- llama.cpp (CUDA 编译)
- Python 3.12 + FastAPI
- Node.js + npm (MCP 运行时)
- uv / uvx (MCP 运行时)

### 安装

```bash
# 一键环境检查
/opt/ai-dev-server/scripts/check-deps.sh

# 安装 MCP 运行时
/opt/ai-dev-server/scripts/mcp-install.sh --all
```

### 服务管理

```bash
# 启动核心服务
/opt/ai-dev-server/scripts/start.sh          # llama-server
/opt/ai-dev-server/scripts/gateway-start.sh  # LiteLLM
/opt/ai-dev-server/scripts/web-start.sh      # Web Control Plane
/opt/ai-dev-server/scripts/mcp-start.sh      # MCP Servers

# 查看状态
/opt/ai-dev-server/scripts/status.sh
/opt/ai-dev-server/scripts/dashboard.sh
```

### Web 控制台

```
http://<服务器IP>:8088
```

默认账户（见 `config/auth.yaml`）：
- admin（全部权限）
- developer（开发权限）
- viewer（只读）

### API 地址

| 端点 | 地址 |
|------|------|
| LiteLLM (推荐) | `http://192.168.2.166:4000/v1` |
| llama-server | `http://192.168.2.166:8080/v1` |
| Web REST API | `http://192.168.2.166:8088/api/status` |

### 客户端配置

```bash
# Claude Code
export ANTHROPIC_BASE_URL=http://192.168.2.166:4000/v1
export ANTHROPIC_API_KEY=<your-api-key>

# Continue / Cursor / Cherry Studio
# API Base: http://192.168.2.166:4000/v1
# API Key: see config/api-keys.yaml
# Model: claude-sonnet
```

## 管理脚本速查

| 类别 | 脚本 | 功能 |
|------|------|------|
| 核心 | `start.sh` `stop.sh` `restart.sh` | llama-server 生命周期 |
| 网关 | `gateway-start/stop/status/test.sh` | LiteLLM 管理 |
| Web | `web-start/stop/status.sh` | Web Control Plane |
| MCP | `mcp-start/stop/status/list/install/test.sh` | MCP 管理 |
| 模型 | `switch-model.sh` `download-model.sh` `model-info.sh` | 模型管理 |
| 监控 | `status.sh` `dashboard.sh` `check-deps.sh` | 系统状态 |
| 测试 | `agent-test.sh` `benchmark.sh` | 质量保证 |
| 运维 | `backup.sh` `restore.sh` | 备份恢复 |
| AI项目 | `create-ai-project.sh` `claude-config.sh` | 项目生成 |

## GitHub

https://github.com/weiquanggg/ai-dev-server
