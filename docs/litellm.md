# LiteLLM Gateway 使用指南

## 概述

LiteLLM 是 ai-dev-server 的统一 API 网关层，提供 OpenAI 和 Anthropic 兼容的 API 接口，将请求代理到后端的 llama-server。

## 架构

```
客户端 (Claude Code / Continue / Cursor / Cherry Studio)
        │
        ▼
┌───────────────────────────────┐
│  LiteLLM Gateway              │
│  0.0.0.0:4000                 │
│  ┌─────────────────────────┐  │
│  │ OpenAI API    /v1/*     │  │
│  │ Anthropic API /v1/messages│  │
│  └──────────┬──────────────┘  │
└─────────────┼─────────────────┘
              │ http://127.0.0.1:8080
              ▼
┌───────────────────────────────┐
│  llama-server                 │
│  127.0.0.1:8080               │
│  (GGUF 模型推理)               │
└───────────────────────────────┘
```

## API 地址

```
http://<服务器IP>:4000
```

### 可用模型

| 模型名 | API 格式 | 用途 |
|--------|---------|------|
| `claude-sonnet` | OpenAI + Anthropic | Claude Sonnet 兼容 |
| `claude-opus` | OpenAI + Anthropic | Claude Opus 兼容 |
| `qwen-coder` | OpenAI + Anthropic | Qwen Coder 原生 |

所有模型都指向同一个 GGUF 后端。提供多个名称是为了兼容不同客户端对模型名的期望。

## 客户端配置

### Claude Code

在项目根目录创建 `.claude/settings.json`：

```json
{
  "apiKey": "sk-local-ai-server",
  "model": "claude-sonnet",
  "baseURL": "http://192.168.2.166:4000/v1"
}
```

或者使用环境变量：

```bash
export ANTHROPIC_BASE_URL=http://192.168.2.166:4000/v1
export ANTHROPIC_API_KEY=sk-local-ai-server
export ANTHROPIC_MODEL=claude-sonnet
```

### Continue (VS Code / JetBrains)

在 `~/.continue/config.json` 中：

```json
{
  "models": [
    {
      "title": "ai-dev-server - Claude Sonnet",
      "provider": "openai",
      "model": "claude-sonnet",
      "apiBase": "http://192.168.2.166:4000/v1",
      "apiKey": "sk-local-ai-server"
    },
    {
      "title": "ai-dev-server - Qwen Coder",
      "provider": "openai",
      "model": "qwen-coder",
      "apiBase": "http://192.168.2.166:4000/v1",
      "apiKey": "sk-local-ai-server"
    }
  ]
}
```

### Cursor

在 Cursor 的 Model 设置中，添加自定义模型：

- Provider: `OpenAI`
- API Key: `sk-local-ai-server`
- Base URL: `http://192.168.2.166:4000/v1`
- Model: `claude-sonnet`

### Cherry Studio

在 设置 → 模型服务 → 添加：

- API 地址: `http://192.168.2.166:4000/v1`
- API Key: `sk-local-ai-server`
- 模型: `claude-sonnet`, `claude-opus`, `qwen-coder`

## 管理命令

```bash
# 启动 LiteLLM 网关
/opt/ai-dev-server/scripts/gateway-start.sh

# 停止
/opt/ai-dev-server/scripts/gateway-stop.sh

# 状态
/opt/ai-dev-server/scripts/gateway-status.sh

# 运行测试
/opt/ai-dev-server/scripts/gateway-test.sh
```

## 测试 API

### OpenAI 格式

```bash
# 聊天补全
curl http://192.168.2.166:4000/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer sk-local-ai-server" \
  -d '{
    "model": "claude-sonnet",
    "messages": [{"role": "user", "content": "Hello!"}]
  }'

# 模型列表
curl http://192.168.2.166:4000/v1/models
```

### Anthropic 格式

```bash
curl http://192.168.2.166:4000/v1/messages \
  -H "Content-Type: application/json" \
  -H "x-api-key: sk-local-ai-server" \
  -d '{
    "model": "claude-opus",
    "max_tokens": 100,
    "messages": [{"role": "user", "content": "Hello!"}]
  }'
```

## systemd 部署

```bash
sudo cp /opt/ai-dev-server/services/litellm.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable litellm
sudo systemctl start litellm
```

> 注意: `litellm.service` 依赖 `ai-dev-server.service`，确保 llama-server 已启用。

## 端口说明

| 端口 | 服务 | 监听 |
|------|------|------|
| 8080 | llama-server | 127.0.0.1 |
| 4000 | LiteLLM | 0.0.0.0 |

客户端应连接 4000 端口，不要直连 8080。
