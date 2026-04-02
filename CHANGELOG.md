# Changelog

All notable changes will be documented in this file.

## [1.0.0] - 2026-04-02

### Added
- 进程监控与自动重启核心功能
- 三种重启策略支持 (`always`, `on-failure`, `never`)
- 指数退避（Exponential Backoff）机制
- 重启速率限制（滑动窗口计数器）
- Webhook 通知支持（Slack/飞书/钉钉兼容）
- Dry Run 模式
- Verbose 调试模式
- 详细日志记录（带颜色标注）
- 配置文件解析（INI 风格节段）
- PID 文件管理
- 后台运行支持
- systemd 服务示例
