# ai-dev-server 架构设计

## 概述

ai-dev-server 是一个局域网 LLM 服务平台的架构设计文档。
目标是构建一个可扩展、可维护的本地 AI 服务集群，为开发团队提供统一的大模型 API。

## 当前架构 (v1.0.0)

```
┌──────────────────────────────────────────────┐
│                   局域网                       │
│                                              │
│  ┌──────────┐     ┌──────────────────┐       │
│  │ 客户端     │────▶│  ai-dev-server   │       │
│  │ (Cherry   │     │  :8080/v1        │       │
│  │  Studio,  │     │                  │       │
│  │  Continue,│     │  llama.cpp       │       │
│  │  Cursor)  │     │  ┌─────────────┐ │       │
│  │           │     │  │ GGUF Model  │ │       │
│  └──────────┘     │  │ (GPU推理)    │ │       │
│                   │  └─────────────┘ │       │
│                   └──────────────────┘       │
└──────────────────────────────────────────────┘
```

## 未来架构 (v2.0+)

```
┌──────────────────────────────────────────────────────────────┐
│                          局域网                                │
│                                                               │
│  ┌──────────────────────────────────────────────────────┐    │
│  │                    Nginx (:80/:443)                    │    │
│  │                  (反向代理 + HTTPS)                    │    │
│  └──────┬───────────────────────┬───────────────────────┘    │
│         │                       │                             │
│         ▼                       ▼                             │
│  ┌──────────────┐    ┌──────────────────────┐                │
│  │  Open WebUI  │    │     LiteLLM           │                │
│  │  (Web 界面)   │    │  (统一 API 网关)       │                │
│  │  :3000       │    │  :4000                │                │
│  └──────────────┘    └──┬───────┬───────┬───┘                │
│                         │       │       │                     │
│              ┌──────────┘       │       └──────────┐          │
│              ▼                  ▼                  ▼          │
│  ┌─────────────────┐ ┌──────────────┐ ┌──────────────────┐   │
│  │ llama.cpp #1    │ │ llama.cpp #2 │ │  Claude Code      │   │
│  │ Qwen3-Coder     │ │ DeepSeek     │ │  (MCP Client)     │   │
│  │ :8081           │ │ :8082        │ │                   │   │
│  └─────────────────┘ └──────────────┘ └──────────────────┘   │
│                                                               │
│  ┌──────────────────────────────────────────────────────┐    │
│  │                     MCP Server                        │    │
│  │           (Model Context Protocol)                    │    │
│  │   提供工具/上下文给 Continue、Cursor、Claude Code      │    │
│  └──────────────────────────────────────────────────────┘    │
│                                                               │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐  ┌──────────┐     │
│  │ Cherry   │  │ Continue │  │ Cursor   │  │ Claude   │     │
│  │ Studio   │  │ (VS Code)│  │ (IDE)    │  │ Code     │     │
│  └──────────┘  └──────────┘  └──────────┘  └──────────┘     │
│      桌面客户端         IDE 插件           CLI 工具           │
└──────────────────────────────────────────────────────────────┘
```

## 组件关系说明

### llama.cpp
- **角色**: 推理引擎核心
- **功能**: 加载 GGUF 模型，用 GPU 进行推理，提供 OpenAI Compatible API
- **关系**: LiteLLM 的下游服务，被 LiteLLM 代理

### LiteLLM
- **角色**: 统一 API 网关
- **功能**: 
  - 聚合多个后端（多个 llama.cpp 实例、云端 API 等）
  - 统一的 OpenAI API 格式
  - 负载均衡、速率限制
  - API Key 管理
- **关系**: 位于 llama.cpp 之上，客户端之下

### Claude Code
- **角色**: AI 编程助手 CLI
- **功能**: 在终端中提供 AI 辅助编程
- **关系**: 
  - 作为 MCP Client，通过 MCP 协议获取自定义工具
  - 可直接调用 LiteLLM API 进行对话

### Continue
- **角色**: VS Code/JetBrains IDE AI 插件
- **功能**: 代码补全、对话、内联编辑
- **关系**: 
  - 通过 LiteLLM 调用本地模型
  - 支持 MCP 协议接入自定义工具

### Cursor
- **角色**: AI-first IDE
- **功能**: 深度集成 AI 的代码编辑器
- **关系**: 
  - 通过 LiteLLM 使用本地模型
  - 支持自定义 API endpoint

### Cherry Studio
- **角色**: 桌面端 AI 聊天客户端
- **功能**: 多模型对话、文件管理、知识库
- **关系**: 
  - 通过 LiteLLM 或直接连接 llama.cpp API
  - 支持多个模型同时使用

### MCP (Model Context Protocol)
- **角色**: AI 模型与外部工具的桥接协议
- **功能**:
  - 为 AI 模型提供文件系统访问
  - 数据库查询
  - API 调用
  - 自定义工具
- **关系**: 
  - MCP Server 提供工具
  - Claude Code、Continue、Cursor 等作为 MCP Client 消费工具

### Open WebUI
- **角色**: Web 聊天界面
- **功能**: 
  - 类 ChatGPT 的 Web 界面
  - 多用户管理
  - 对话历史
- **关系**: 通过 LiteLLM 调用后端模型

## 数据流

```
用户请求 (HTTP/WebSocket)
      │
      ▼
  Nginx (TLS 终止、静态文件)
      │
      ▼
  LiteLLM (路由、认证、限流)
      │
      ├──▶ llama.cpp #1 ──▶ GPU #1
      ├──▶ llama.cpp #2 ──▶ GPU #2  
      ├──▶ 云端 API (备用)
      │
      ▼
  响应 ──▶ 客户端
```

## 扩展性设计

- **水平扩展**: 通过 LiteLLM 添加更多 llama.cpp 后端
- **模型切换**: switch-model.sh 热切换模型
- **多 GPU**: llama.cpp 支持多 GPU 张量并行
- **混合云**: LiteLLM 支持本地 + 云端混合使用

## 目录规划 (v2.0)

```
/opt/ai-dev-server/
├── backups/
├── bin/
├── config/
│   ├── server.conf         # 主配置
│   ├── litellm.conf        # LiteLLM 配置 (未来)
│   ├── mcp/                # MCP Server 配置 (未来)
│   └── nginx/              # Nginx 配置 (未来)
├── docs/
├── logs/
│   ├── server.log
│   ├── litellm.log         (未来)
│   └── nginx/              (未来)
├── models/
├── runtime/
├── scripts/
├── services/
│   ├── ai-dev-server.service
│   ├── litellm.service     (未来)
│   └── mcp.service         (未来)
├── VERSION
└── README.md
```
