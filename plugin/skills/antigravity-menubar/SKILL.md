---
name: antigravity-menubar
description: 管理与控制 macOS 顶部状态栏悬浮窗应用 Antigravity Bar（构建 .app、安装到 /Applications、启动/重启/停止、配置开机自启与快捷键排查）。当用户提到状态栏浮窗、Antigravity Bar、菜单栏图标、顶部悬浮窗安装或启动时使用。
---

# Antigravity Bar (macOS 菜单栏浮窗) 管理指南

Antigravity Bar 是一个原生 Swift 编写的 macOS 状态栏常驻应用，底层通过 `agy acp --app-data-dir antigravity` 与本机 Antigravity 引擎通信，即使关闭 Antigravity 主窗口也可随时呼出完整 Agent 对话窗。

## 常用操作

### 1. 构建并安装到 `/Applications`
在源码仓库根目录执行：
```bash
./scripts/build-app.sh --install --launch
```

### 2. 检查运行状态 / 启动 / 重启
```bash
# 检查进程
pgrep -fl AntigravityBar

# 启动
open /Applications/AntigravityBar.app

# 重启
pkill -x AntigravityBar || true
open /Applications/AntigravityBar.app
```

### 3. 快捷键与数据目录
- 默认全局呼出快捷键：`⌥ Space`（可在浮窗右上角齿轮设置中修改为 `⌘ ⇧ A`、`⌥ A` 等）。
- 默认使用 `--app-data-dir antigravity` 与 Antigravity 桌面端共享历史对话与项目列表。
- 开机自启通过 `~/Library/LaunchAgents/com.antigravity.menubar.plist` 管理，可在应用内设置页直接开关。
