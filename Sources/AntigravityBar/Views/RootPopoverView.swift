import AppKit
import SwiftUI

struct RootPopoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var appState: AppState
    @ObservedObject var desktopHub: DesktopHubMonitor
    @State private var showRunningPopover: Bool = false
    let onSnapBack: () -> Void
    let onClose: () -> Void

    init(appState: AppState, onSnapBack: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.appState = appState
        self.desktopHub = appState.desktopHub
        self.onSnapBack = onSnapBack
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if !appState.useDesktopSyncMode || appState.screen == .settings {
                Divider().opacity(0.4)
            }

            if !appState.useDesktopSyncMode, let error = appState.connectionError, !appState.isConnected {
                connectionBanner(error)
            }

            Group {
                if appState.screen == .settings {
                    SettingsPopoverView(appState: appState)
                } else if appState.useDesktopSyncMode {
                    desktopSyncContent
                } else {
                    switch appState.screen {
                    case .projectPicker:
                        ProjectPickerView(appState: appState)
                    case .chat:
                        ChatView(appState: appState)
                    case .history:
                        HistoryDrawerView(appState: appState)
                    case .settings:
                        SettingsPopoverView(appState: appState)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.clear)
    }

    @ViewBuilder
    private var desktopSyncContent: some View {
        if desktopHub.isHubAlive, let originURL = desktopHub.webOriginURL {
            DesktopWebView(
                url: originURL,
                csrfToken: desktopHub.csrfToken,
                reloadToken: appState.webReloadToken,
                navigateTarget: appState.webNavigateTarget,
                navigateTick: appState.webNavigateTick,
                onModalStateChange: { presenting in
                    appState.isPresentingModal = presenting
                }
            )
        } else {
            VStack(spacing: 14) {
                Spacer()
                if desktopHub.isLaunchingDesktop {
                    ProgressView()
                        .controlSize(.regular)
                    Text("正在拉起 Antigravity 桌面引擎...")
                        .font(.system(size: 14, weight: .semibold))
                    Text("启动完成后将自动进入实时同步小窗")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "bolt.horizontal.circle")
                        .font(.system(size: 34))
                        .foregroundStyle(Color.accentColor)
                    Text("Antigravity 主程序未运行")
                        .font(.system(size: 14.5, weight: .semibold))
                    Text("点击下方按钮拉起 Antigravity 后，小窗将与大窗口 100% 实时双向同步。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)

                    HStack(spacing: 10) {
                        Button("启动 Antigravity") {
                            desktopHub.launchDesktopAppIfNeeded()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)

                        Button("切到离线 CLI 模式") {
                            appState.useDesktopSyncMode = false
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }
                    .padding(.top, 4)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var topBar: some View {
        ZStack {
            // Draggable title bar background (drag to move & auto-pin; double-click to snap back)
            TitleBarDragHandle(onDoubleClick: onSnapBack)

            HStack(spacing: 8) {
                // Status dot + current context title
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                        .help(statusTooltip)

                    if appState.useDesktopSyncMode && appState.screen != .settings {
                        if desktopHub.runningCount > 0 {
                            Button {
                                if desktopHub.runningConversations.count == 1,
                                   let only = desktopHub.runningConversations.first {
                                    appState.openDesktopConversation(only)
                                } else {
                                    showRunningPopover.toggle()
                                }
                            } label: {
                                Text("运行中 \(desktopHub.runningCount)")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(
                                        LinearGradient(
                                            colors: colorScheme == .dark
                                                ? [Color(red: 1.0, green: 0.72, blue: 0.76), Color(red: 0.99, green: 0.84, blue: 0.56)]
                                                : [Color(red: 0.80, green: 0.32, blue: 0.38), Color(red: 0.76, green: 0.48, blue: 0.10)],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(
                                        LinearGradient(
                                            colors: [
                                                Color(red: 0.97, green: 0.58, blue: 0.56).opacity(colorScheme == .dark ? 0.24 : 0.18),
                                                Color(red: 0.96, green: 0.75, blue: 0.44).opacity(colorScheme == .dark ? 0.24 : 0.18)
                                            ],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule()
                                            .stroke(Color(red: 0.98, green: 0.72, blue: 0.58).opacity(colorScheme == .dark ? 0.48 : 0.55), lineWidth: 0.65)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(desktopHub.runningCount == 1 ? "点击直接进入正在运行的任务" : "点击查看并切换正在运行的任务")
                            .popover(isPresented: $showRunningPopover, arrowEdge: .bottom) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("正在运行的任务 (\(desktopHub.runningConversations.count))")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 4)

                                    ForEach(desktopHub.runningConversations) { conv in
                                        Button {
                                            showRunningPopover = false
                                            appState.openDesktopConversation(conv)
                                        } label: {
                                            HStack(spacing: 8) {
                                                Circle()
                                                    .fill(Color(red: 0.97, green: 0.63, blue: 0.54))
                                                    .frame(width: 6.5, height: 6.5)
                                                Text(conv.title)
                                                    .font(.system(size: 12.5, weight: .medium))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Spacer()
                                                Image(systemName: "arrow.right")
                                                    .font(.system(size: 10, weight: .semibold))
                                                    .foregroundStyle(.secondary)
                                            }
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 6)
                                            .background(Color.primary.opacity(0.055))
                                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(10)
                                .frame(minWidth: 230, maxWidth: 300)
                            }
                        }
                    } else if appState.screen == .chat, let cwd = appState.currentCwd {
                        Button {
                            appState.screen = .projectPicker
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Text(URL(fileURLWithPath: cwd).lastPathComponent)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Color.primary.opacity(0.07))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("当前工作区：\(cwd)\n点击切换或新建项目对话")
                    } else {
                        Text(headerTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                    }
                }

                // Visual spacer that passes clicks down to TitleBarDragHandle
                Color.clear
                    .frame(maxWidth: .infinity, minHeight: 24)
                    .allowsHitTesting(false)

                // Action toolbar
                HStack(spacing: 4) {
                    if appState.isDetachedFromMenuBar {
                        iconButton(
                            systemName: "arrow.up.to.line.compact",
                            isActive: true,
                            help: "归位到状态栏图标下方（也可双击标题栏）"
                        ) {
                            onSnapBack()
                        }
                    }

                    if appState.useDesktopSyncMode && appState.screen != .settings {
                        iconButton(
                            systemName: "arrow.clockwise",
                            help: "重新加载界面"
                        ) {
                            appState.webReloadToken &+= 1
                            Task { await desktopHub.pollOnce() }
                        }
                    } else {
                        if appState.screen == .chat && appState.currentSessionId != nil {
                            iconButton(
                                systemName: "arrow.clockwise",
                                help: "刷新当前对话（同步 Antigravity 磁盘最新记录）"
                            ) {
                                Task { await appState.refreshCurrentSession() }
                            }
                        }

                        if appState.screen != .projectPicker {
                            iconButton(systemName: "square.and.pencil", help: "新建对话（先选项目）") {
                                appState.screen = .projectPicker
                            }
                        }

                        iconButton(
                            systemName: "clock.arrow.circlepath",
                            isActive: appState.screen == .history,
                            help: "历史对话"
                        ) {
                            if appState.screen == .history {
                                appState.screen = appState.currentSessionId != nil ? .chat : .projectPicker
                            } else {
                                appState.screen = .history
                                Task { await appState.refreshSessions() }
                            }
                        }
                    }

                    iconButton(systemName: "arrow.up.forward.app", help: "在 Antigravity 主窗口中打开") {
                        appState.openInAntigravityDesktop()
                    }

                    iconButton(
                        systemName: appState.isPinned ? "pin.fill" : "pin",
                        isActive: appState.isPinned,
                        help: appState.isPinned ? "取消钉住（点外部自动收起）" : "钉住窗口（保持置顶不收起）"
                    ) {
                        appState.isPinned.toggle()
                    }

                    iconButton(
                        systemName: "gearshape",
                        isActive: appState.screen == .settings,
                        help: "设置"
                    ) {
                        if appState.screen == .settings {
                            appState.screen = appState.currentSessionId != nil ? .chat : .projectPicker
                        } else {
                            appState.screen = .settings
                        }
                    }

                    iconButton(systemName: "xmark", help: "收起窗口") {
                        onClose()
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
        }
        .frame(height: appState.useDesktopSyncMode && appState.screen != .settings ? 32 : 42)
        .background(topBarBackground)
    }

    private var topBarBackground: Color {
        if appState.useDesktopSyncMode && appState.screen != .settings {
            // Solid unified surface matching Antigravity's native header below (no wallpaper bleed-through)
            return colorScheme == .dark
                ? Color(red: 0.082, green: 0.086, blue: 0.098)
                : Color(red: 0.975, green: 0.976, blue: 0.982)
        }
        return .clear
    }

    private var headerTitle: String {
        switch appState.screen {
        case .projectPicker: return "Antigravity"
        case .chat: return appState.currentTitle
        case .history: return "历史对话"
        case .settings: return "设置"
        }
    }

    private var statusTooltip: String {
        if appState.useDesktopSyncMode {
            if desktopHub.runningCount > 0 { return "Antigravity 正在执行 \(desktopHub.runningCount) 个任务" }
            if desktopHub.isHubAlive { return "已与 Antigravity 桌面端实时同步" }
            return "Antigravity 桌面端未运行"
        }
        return appState.isConnected ? "已连接 Antigravity CLI 引擎" : (appState.isConnecting ? "正在连接..." : "未连接")
    }

    private var statusDotColor: Color {
        if appState.hasPendingPermission || appState.pendingAskQuestion != nil || desktopHub.isWaitingForInput {
            return Color(red: 0.96, green: 0.65, blue: 0.14)
        }
        if appState.isGenerating || desktopHub.runningCount > 0 {
            return Color(red: 0.97, green: 0.63, blue: 0.54)
        }
        if appState.useDesktopSyncMode {
            return desktopHub.isHubAlive ? .accentColor : .red
        }
        if appState.isConnected { return .accentColor }
        if appState.isConnecting { return .yellow }
        return .red
    }

    private func iconButton(
        systemName: String,
        isActive: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isActive ? Color.accentColor : Color.primary.opacity(0.75))
                .frame(width: 26, height: 26)
                .background(isActive ? Color.accentColor.opacity(0.15) : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func connectionBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 12))
            Text(message)
                .font(.system(size: 11.5))
                .lineLimit(2)
            Spacer()
            Button("重试") {
                Task { await appState.reconnect() }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.12))
    }
}

/// Native AppKit drag surface for the title bar: supports smooth OS-level window dragging and double-click snap-back.
private struct TitleBarDragHandle: NSViewRepresentable {
    let onDoubleClick: () -> Void

    func makeNSView(context: Context) -> DragSurfaceView {
        let view = DragSurfaceView()
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ nsView: DragSurfaceView, context: Context) {
        nsView.onDoubleClick = onDoubleClick
    }

    final class DragSurfaceView: NSView {
        var onDoubleClick: (() -> Void)?

        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                onDoubleClick?()
                return
            }
            window?.performDrag(with: event)
        }
    }
}
