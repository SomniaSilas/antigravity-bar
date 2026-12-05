# Antigravity Bar

原生 Swift 编写的 macOS 顶部状态栏悬浮 Agent 应用 + 配套 Antigravity 插件包（含官方 Sidecar）。

点击状态栏酢浆草图标或按下全局快捷键（默认 `⌥ Space`），即可随时呼出原生毛玻璃矩形浮窗；点击窗口外部自动收起，支持 Pin 置顶、拖拽拆出、边缘缩放记忆尺寸，**关闭 Antigravity 大窗口后依然随时可用**，并与桌面端 **100% 毫秒级实时双向同步**。

## 核心特性

- **零侵入 100% 实时双向同步**：通过同源 `WKWebView` 直连 Antigravity 桌面端本地 Hub（无需修改 `/Applications/Antigravity.app`，不怕官方升级覆盖），与大窗口共用同一个 Language Server 和内存会话态；同时保留独立 `agy acp` 离线 CLI 模式可在设置页自由切换。
- **原生 macOS 菜单栏与毛玻璃浮窗**：`NSStatusItem` + `NSPanel` + `NSVisualEffectView`，支持点击外部自动收起、Pin 置顶、标题栏拖拽拆出（双击归位）、拖拽边缘缩放并记住尺寸、开机自启（LaunchAgent）。
- **Oxalis 酢浆草 30fps 呼吸状态灯**：
  - 待机空闲：素雅自适应系统浅/深色状态栏；
  - 任务运行中（大窗口或小窗任意任务）：绽放为珊瑚粉花瓣（`#F59B82`）+ 金黄花蕊（`#F5A623`）正弦波丝滑呼吸；
  - 等待回答 / 审批（含 `/grill-me` 提问）：暖琥珀金（`#F5A623`）快节奏呼吸提醒；
  - 任务刚完成未查看：清透天蓝（`#38BDF8`）常亮。
- **双场景音频提示**：支持「等待回答 / 审批（默认 `Ping`）」与「任务执行完成（默认 `Glass`）」两种独立提示音，设置页支持试听、切换 12 种 macOS 系统音效或选择自定义本地音频文件。
- **小窗专属紧凑排版**：输入框上方上下文选项自动压缩为单行彩色短标签胶囊；展开侧边栏时自动以 100% 宽度平铺小窗，点选对话/插件/新建对话后自动收起。

## 傻瓜式安装（推荐，无需 Xcode）

### 方式一：一行命令全自动安装（App + 插件 + 自动启动）

打开 macOS「终端」，粘贴执行：

```bash
curl -fsSL https://raw.githubusercontent.com/SomniaSilas/antigravity-bar/main/scripts/install-from-release.sh | bash
```

### 方式二：下载 DMG 拖拽安装

1. 前往 [Releases 页面](https://github.com/SomniaSilas/antigravity-bar/releases/latest) 下载 **`AntigravityBar-v1.0.0-macOS-arm64.dmg`**；
2. 双击打开 DMG，把 **`AntigravityBar.app`** 拖入右侧 **`Applications`** 文件夹；
3. 首次打开若 macOS 提示“无法验证开发者”（因未购 Apple Developer 付费签名），在终端执行一次：
   ```bash
   xattr -cr /Applications/AntigravityBar.app && open /Applications/AntigravityBar.app
   ```

---

## 从源码构建（开发者）

- macOS 14.0+（Apple Silicon / Intel）
- Xcode Command Line Tools（内置 `swift`）
- [Google Antigravity](https://antigravity.google) 桌面端（及可选 `agy` CLI）

```bash
# 1. 编译 release 版本并安装到 /Applications 后自动启动
./scripts/build-app.sh --install --launch

# 2. 安装配套 Antigravity 插件（含官方 Sidecar 状态同步桥接）
./scripts/install-plugin.sh
```

## 目录结构

```text
.
├── Package.swift                                 # SwiftPM 配置 (macOS 14+)
├── Resources/Info.plist                          # LSUIElement 常驻菜单栏应用配置
├── Sources/AntigravityBar/
│   ├── main.swift                                # 应用入口
│   ├── AppDelegate.swift                         # 菜单栏 1:1 酢浆草呼吸图标、快捷键、通知
│   ├── FloatingPanelController.swift             # 毛玻璃 NSPanel、失焦收起、拖拽拆出与尺寸记忆
│   ├── DesktopHubMonitor.swift                   # 桌面端 Hub 监听与 /grill-me 待回答检测
│   ├── ACPClient.swift                           # 独立 agy acp JSON-RPC 客户端（CLI 模式）
│   ├── AppState.swift                            # 全局状态与偏好存储
│   ├── Utilities/
│   │   ├── GlobalHotKey.swift                    # Carbon 全局快捷键
│   │   ├── LaunchAgentManager.swift              # macOS LaunchAgent 开机自启
│   │   ├── SoundAlertManager.swift               # 双场景系统/自定义音频提示
│   │   └── MarkdownRenderer.swift                # CLI 模式完整块级 Markdown 渲染器
│   └── Views/
│       ├── RootPopoverView.swift                 # 精简顶栏与模式路由
│       ├── DesktopWebView.swift                  # 同源原生前端、单行色块与满宽侧边栏注入
│       ├── ChatView.swift                        # CLI 模式聊天与思维链视图
│       ├── ProjectPickerView.swift               # CLI 模式项目选择器
│       ├── HistoryDrawerView.swift               # CLI 模式历史记录
│       └── SettingsPopoverView.swift             # 模式、音效、快捷键与自启设置
├── plugin/                                       # 标准 Antigravity 插件包
│   ├── plugin.json
│   ├── assets/logo.svg
│   ├── sidecars/menubar_bridge/                  # 官方 Sidecar 状态桥接
│   └── skills/antigravity-menubar/SKILL.md       # 插件管理 Skill
└── scripts/
    ├── build-app.sh                              # 编译打包并安装 .app
    └── install-plugin.sh                         # 安装配套插件到 ~/.gemini/config/plugins/
```

## License

MIT
