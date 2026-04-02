# process-guardian 🛡️

> 轻量级进程监护与自动重启工具

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Shell](https://img.shields.io/badge/Shell-Bash-green.svg)](https://www.gnu.org/software/bash/)
[![Platform](https://img.shields.io/badge/Platform-Linux%20%7C%20macOS-blue.svg)](https://github.com/chensu1234/process-guardian)

一个简单可靠的进程监护工具，当被监控的进程意外退出时，自动执行重启，并内置指数退避（Exponential Backoff）机制防止"螺旋式死亡"。

## ✨ 特性

- 🛡️ **进程保活** — 监控进程状态，异常退出自动重启
- ⏱️ **指数退避** — 重启间隔指数增长，避免资源耗尽
- 📊 **速率限制** — 统计窗口内重启次数，防止"螺旋式死亡"
- 🔔 **Webhook 通知** — Slack/飞书等 Webhook 告警
- 📝 **详细日志** — 每个事件都有完整的时间戳记录
- 🔧 **灵活配置** — 支持多进程、自定义策略、热配置
- 🎯 **零依赖** — 纯 Bash 实现，macOS/Linux 双平台支持
- 🔍 **Dry Run 模式** — 模拟运行，不实际执行危险操作

## 🏃 快速开始

### 安装

```bash
# 克隆项目
git clone https://github.com/chensu1234/process-guardian.git
cd process-guardian

# 添加执行权限
chmod +x bin/process-guardian.sh
```

### 运行

```bash
# 使用默认配置
./bin/process-guardian.sh

# 指定配置文件
./bin/process-guardian.sh -c /path/to/processes.conf

# 设置检查间隔为 5 秒
./bin/process-guardian.sh -i 5

# 启用 Slack Webhook 通知
./bin/process-guardian.sh --webhook "https://hooks.slack.com/services/xxx"

# 模拟模式 (不实际执行)
./bin/process-guardian.sh --dry-run -v
```

### 后台运行

```bash
# 使用 nohup 后台运行
nohup ./bin/process-guardian.sh -c ./config/processes.conf >> ./log/guardian.log 2>&1 &

# 使用 systemd (Linux)
sudo ln -s $(pwd)/bin/process-guardian.sh /usr/local/bin/process-guardian
sudo cat > /etc/systemd/system/process-guardian.service << 'EOF'
[Unit]
Description=Process Guardian
After=network.target

[Service]
ExecStart=/usr/local/bin/process-guardian -c /etc/guardian/processes.conf
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable process-guardian
sudo systemctl start process-guardian
```

## ⚙️ 配置

编辑 `config/processes.conf` 文件：

```bash
# 定义一个进程
[process:myapp]
command         = python3 /opt/myapp/server.py
restart_policy  = always

# 另一个进程
[process:redis]
command         = redis-server /etc/redis.conf
restart_policy  = on-failure
```

### 重启策略

| 策略 | 说明 |
|------|------|
| `always` | 进程退出后总是重启（默认） |
| `on-failure` | 仅在异常退出时重启 |
| `never` | 不自动重启 |

### 环境变量

| 变量 | 说明 | 默认值 |
|------|------|--------|
| `CONFIG_FILE` | 配置文件路径 | `./config/processes.conf` |
| `LOG_FILE` | 日志文件路径 | `./log/process-guardian.log` |
| `PID_DIR` | PID 文件目录 | `./var` |
| `INTERVAL` | 健康检查间隔 | `10` |
| `MAX_RESTARTS` | 窗口内最大重启次数 | `10` |
| `WINDOW_SECS` | 重启统计窗口秒数 | `60` |
| `NOTIFY_WEBHOOK` | Webhook 通知地址 | 空（不通知） |

## 📋 命令行选项

| 选项 | 说明 | 默认值 |
|------|------|--------|
| `-c, --config FILE` | 配置文件路径 | `./config/processes.conf` |
| `-i, --interval SEC` | 健康检查间隔（秒） | `10` |
| `-t, --timeout SEC` | 进程启动超时（秒） | `5` |
| `-m, --max-restarts N` | 窗口内最大重启次数 | `10` |
| `-w, --window SEC` | 重启统计窗口（秒） | `60` |
| `--webhook URL` | 告警 Webhook URL | 空 |
| `-d, --dry-run` | 模拟模式，不实际执行 | false |
| `-v, --verbose` | 输出详细调试信息 | false |
| `-h, --help` | 显示帮助信息 | — |

## 📁 项目结构

```
process-guardian/
├── bin/
│   └── process-guardian.sh      # 主脚本
├── config/
│   └── processes.conf           # 进程配置
├── log/                         # 日志目录
│   └── .gitkeep
├── var/                         # PID 文件目录
│   └── .gitkeep
├── README.md
├── CHANGELOG.md
└── LICENSE
```

## 🔔 Webhook 通知

支持所有兼容 Slack Webhook 格式的服务（Slack、飞书、钉钉等）。

```bash
# Slack 示例
./bin/process-guardian.sh --webhook "https://hooks.slack.com/services/T00000000/B00000000/XXXXXXXXXXXX"

# 飞书自定义机器人
./bin/process-guardian.sh --webhook "https://open.feishu.cn/open-apis/bot/v2/hook/xxx"
```

通知内容包括：
- 进程异常退出事件
- 自动重启成功事件
- 重启失败告警
- 速率限制触发事件

## ⏱️ 指数退避机制

为防止进程持续崩溃导致资源耗尽，guardian 实现了指数退避：

```
第1次重启 → 等待 1s
第2次重启 → 等待 2s
第3次重启 → 等待 4s
第4次重启 → 等待 8s
... (上限 300s = 5分钟)
超过限制 → 暂停监控并告警
```

## 📝 日志

日志文件默认保存在 `./log/process-guardian.log`，包含：

```
[2026-04-02 09:00:00] [INFO] ========== 进程监护启动 ==========
[2026-04-02 09:00:00] [INFO] 配置文件: ./config/processes.conf
[2026-04-02 09:00:01] [INFO] 进程启动成功: myapp (PID: 12345)
[2026-04-02 09:05:23] [WARN] 进程异常退出: myapp (曾 PID: 12345)
[2026-04-02 09:05:23] [WARN] 进程 myapp 退避 1s 后重启
[2026-04-02 09:05:24] [INFO] 进程启动成功: myapp (PID: 12346)
```

## 🔧 扩展方向

- [ ] 支持进程健康检查 HTTP 端点
- [ ] 添加 Prometheus 指标导出
- [ ] 支持进程优先级（nice/renice）管理
- [ ] 添加 Web 界面
- [ ] 支持邮件通知
- [ ] 支持 Docker 容器监控

## 📄 许可证

MIT License - 详见 [LICENSE](LICENSE) 文件

## 👤 作者

Chen Su

## 🤝 贡献

欢迎提交 Issue 和 Pull Request！
