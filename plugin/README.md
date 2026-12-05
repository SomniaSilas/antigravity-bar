# Antigravity Bar (macOS 菜单栏悬浮 Agent)

原生 Swift 编写的 macOS 顶部状态栏常驻应用 + 配套 Antigravity 插件包。点击状态栏图标或按下全局快捷键（默认 `⌥ Space`）即可呼出原生毛玻璃矩形浮窗，点击窗口外部自动收起；关闭 Antigravity 主窗口后依然完全可用。

## 核心特性

- **独立常驻**：底层直连本机 `agy acp --app-data-dir antigravity`，与 Antigravity 主客户端共享历史对话与项目，不依赖主窗口存活。
- **原生毛玻璃浮窗**：`NSVisualEffectView` 自适应 macOS 浅色/深色主题；失焦自动收起，支持 **Pin 置顶**、拖拽边缘缩放并记住尺寸。
- **完整 Agent 能力**：每次新建对话先绑定项目/工作区；内置 Markdown/代码高亮、折叠式思考过程、工具调用卡片与交互式权限审批。
- **后台保活与通知**：窗口收起不中断 Agent 执行；状态栏图标实时显示运行态与待审批/完成徽标，并推送 macOS 系统通知。
- **高效输入与联动**：支持模型/思考深度/执行模式切换、历史对话接续、`/` 快捷指令、`@` 文件引用、拖拽文件与 `⌘V` 粘贴截图，以及一键在 Antigravity 主窗口中打开。

## 快速构建与安装

```bash
# 1. 编译 .app、安装到 /Applications 并启动
./scripts/build-app.sh --install --launch

# 2. 安装配套 Antigravity 插件
./scripts/install-plugin.sh
```
