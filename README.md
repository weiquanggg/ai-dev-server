# ai-dev-server

局域网 AI 大模型 API 服务器 — 基于 llama.cpp 的统一 LLM 推理服务。

## 版本

1.0.0

## 项目用途

为整个局域网提供统一的 OpenAI 兼容 API，后端使用 llama.cpp 加载 GGUF 量化模型进行推理。项目化、可维护、可扩展。

## 目录结构

```
/opt/ai-dev-server/
├── backups/          # 备份存档
├── bin/              # 公共函数库 (common.sh)
├── config/           # 配置文件 (server.conf)
├── docs/             # 文档
├── logs/             # 运行日志
├── models/           # GGUF 模型文件
├── runtime/          # PID 文件等运行时数据
├── scripts/          # 管理脚本
├── services/         # systemd 服务文件
├── VERSION           # 版本号
└── README.md         # 本文件
```

## 快速开始

### 环境要求

- Ubuntu 24.04 LTS
- NVIDIA GPU + Driver (595+)
- CUDA Toolkit 13.2
- llama.cpp (CUDA 编译)

### 启动

```bash
sudo /opt/ai-dev-server/scripts/start.sh
```

### 停止

```bash
sudo /opt/ai-dev-server/scripts/stop.sh
```

### 重启

```bash
sudo /opt/ai-dev-server/scripts/restart.sh
```

### 查看状态

```bash
/opt/ai-dev-server/scripts/status.sh
```

### 切换模型

```bash
/opt/ai-dev-server/scripts/switch-model.sh              # 列出所有模型
/opt/ai-dev-server/scripts/switch-model.sh model.gguf   # 切换到指定模型
```

### 下载模型

```bash
# 从 HuggingFace 下载
/opt/ai-dev-server/scripts/download-model.sh repo/name filename.gguf

# 从直链下载
/opt/ai-dev-server/scripts/download-model.sh https://example.com/model.gguf
```

### 性能测试

```bash
/opt/ai-dev-server/scripts/benchmark.sh
```

### 备份与恢复

```bash
# 备份配置
/opt/ai-dev-server/scripts/backup.sh

# 完整备份（含模型）
/opt/ai-dev-server/scripts/backup.sh --full

# 查看可用备份
/opt/ai-dev-server/scripts/restore.sh

# 恢复最新备份
/opt/ai-dev-server/scripts/restore.sh --latest
```

## API 地址

```
http://<服务器IP>:8080/v1
```

## 配置文件

编辑 `/opt/ai-dev-server/config/server.conf` 修改端口、上下文长度等参数。

## systemd 管理（可选）

```bash
# 安装服务
sudo cp /opt/ai-dev-server/services/ai-dev-server.service /etc/systemd/system/
sudo systemctl daemon-reload

# 启用开机自启
sudo systemctl enable ai-dev-server

# 启动/停止/状态
sudo systemctl start ai-dev-server
sudo systemctl stop ai-dev-server
sudo systemctl status ai-dev-server
```

## 后续规划

- [ ] LiteLLM 集成 — 统一多模型接入和代理
- [ ] MCP 支持 — Model Context Protocol
- [ ] Nginx 反向代理 — 生产级 HTTP 服务
- [ ] 多模型管理 — 同时运行多个模型
- [ ] Web UI — Open WebUI 集成
- [ ] 自动升级 — 更新 llama.cpp 和驱动
- [ ] 监控告警 — Prometheus + Grafana
- [ ] 访问控制 — API Key 认证
