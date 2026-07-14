# MCP (Model Context Protocol) 使用指南

## 概述

MCP 是 Anthropic 推出的开放协议，允许 AI 模型通过标准化接口访问外部工具和数据源。

ai-dev-server 预配置了 5 个 MCP Server，可用于 Claude Code、Continue、Cursor 等客户端。

## 已配置的 MCP Server

| 名称 | 状态 | 命令 | 说明 |
|------|------|------|------|
| `filesystem` | ✅ 启用 | `npx` | 文件系统读写（根目录: `/home/weiquan`） |
| `git` | ✅ 启用 | `uvx` | Git 仓库操作 |
| `sqlite` | ✅ 启用 | `uvx` | SQLite 数据库查询 |
| `fetch` | ✅ 启用 | `uvx` | HTTP 内容获取 |
| `playwright` | ❌ 禁用 | `npx` | 浏览器自动化（需额外安装） |

## 管理命令

```bash
# 查看所有 MCP 服务器
/opt/ai-dev-server/scripts/mcp-list.sh

# 检查依赖是否就绪
/opt/ai-dev-server/scripts/mcp-status.sh

# 安装 MCP 依赖
/opt/ai-dev-server/scripts/mcp-install.sh              # 安装所有启用的
/opt/ai-dev-server/scripts/mcp-install.sh filesystem   # 安装特定

# 测试 MCP 能否启动
/opt/ai-dev-server/scripts/mcp-test.sh
```

## 前置依赖

MCP Server 需要以下运行时：

```bash
# Node.js (for npx-based servers: filesystem, playwright)
sudo apt install nodejs npm

# uv (for uvx-based servers: git, sqlite, fetch)
curl -LsSf https://astral.sh/uv/install.sh | sh
source ~/.cargo/env  # or restart shell
```

## 生成 Claude Code 配置

```bash
# 生成配置到 /opt/ai-dev-server/mcp/
/opt/ai-dev-server/scripts/claude-config.sh

# 查看配置内容
/opt/ai-dev-server/scripts/claude-config.sh --show

# 安装到具体项目
/opt/ai-dev-server/scripts/claude-config.sh --install /path/to/project
```

这会自动生成：
- `settings.json` — API 配置（指向 LiteLLM 网关）
- `mcp.json` — MCP 服务器配置

## 客户端配置详情

### Claude Code

方式一：使用 claude-config.sh 安装

```bash
/opt/ai-dev-server/scripts/claude-config.sh --install ~/my-project
cd ~/my-project
claude
```

方式二：手动创建 `.claude/settings.json`

```json
{
  "apiKey": "sk-local-ai-server",
  "model": "claude-sonnet",
  "baseURL": "http://192.168.2.166:4000/v1"
}
```

手动创建 `.claude/mcp.json`

```json
{
  "mcpServers": {
    "filesystem": {
      "command": "npx",
      "args": ["-y", "@anthropic-ai/mcp-server-filesystem", "/home/weiquan"]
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
```

### Continue (VS Code / JetBrains)

在 `~/.continue/config.json` 中，MCP 配置作为 Context Provider：

```json
{
  "contextProviders": [
    {
      "name": "mcp",
      "params": {
        "mcpServers": {
          "filesystem": {
            "command": "npx",
            "args": ["-y", "@anthropic-ai/mcp-server-filesystem", "/home/weiquan"]
          }
        }
      }
    }
  ],
  "models": [
    {
      "title": "ai-dev-server",
      "provider": "openai",
      "model": "claude-sonnet",
      "apiBase": "http://192.168.2.166:4000/v1",
      "apiKey": "sk-local-ai-server"
    }
  ]
}
```

### Cursor

Cursor 通过 `.cursor/mcp.json` 支持 MCP：

```json
{
  "mcpServers": {
    "filesystem": {
      "command": "npx",
      "args": ["-y", "@anthropic-ai/mcp-server-filesystem", "/home/weiquan"]
    }
  }
}
```

模型设置：
- Provider: `OpenAI`
- API Key: `sk-local-ai-server`
- Base URL: `http://192.168.2.166:4000/v1`
- Model: `claude-sonnet`

## 配置文件位置

| 文件 | 路径 | 用途 |
|------|------|------|
| MCP 注册表 | `/opt/ai-dev-server/config/mcp.yaml` | 定义所有 MCP Server |
| Claude Code 模板 | `/opt/ai-dev-server/config/claude-code.yaml` | API 和 MCP 列表配置 |
| 生成的 settings.json | `/opt/ai-dev-server/mcp/claude-settings.json` | 用户复制使用 |
| 生成的 mcp.json | `/opt/ai-dev-server/mcp/claude-mcp.json` | 用户复制使用 |

## 安全说明

- `filesystem` MCP 的根目录设置为 `/home/weiquan`，AI 可以读写此路径下的所有文件
- 如需限制权限，编辑 `config/mcp.yaml` 修改 `filesystem` 的路径参数
- `fetch` 允许 AI 从互联网获取内容
- 在生产环境中，建议只启用需要的 MCP Server
