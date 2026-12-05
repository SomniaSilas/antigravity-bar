import AppKit
import Combine
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: NSStatusItem!
    private var panelController: FloatingPanelController!
    private var hotKey: GlobalHotKey?
    private let appState = AppState()
    private var cancellables = Set<AnyCancellable>()
    private var breatheTimer: Timer?
    private var breatheStartTime: Date = Date()
    private var breatheAlpha: CGFloat = 1.0
    private var breatheWave: CGFloat = 1.0

    // Pre-built 1:1 Oxalis vector paths for smooth 30fps breathing with minimal CPU
    private lazy var oxalisPaths: (petals: NSBezierPath, center: NSBezierPath) = Self.buildOxalisPaths()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Strict single-instance guard so two menu bar icons never appear
        if let bundleId = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                for other in others {
                    other.terminate()
                }
            }
        }

        NSApp.setActivationPolicy(.accessory)
        setupNotifications()
        setupStatusItem()
        panelController = FloatingPanelController(statusItem: statusItem, appState: appState)
        setupHotKey()
        observeAppState()

        // In standalone CLI mode, connect agy ACP immediately; in Desktop Sync mode, DesktopHubMonitor handles live sync
        if !appState.useDesktopSyncMode {
            Task {
                await appState.bootstrap()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.shutdown()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = "Antigravity Bar (\(appState.hotKeyPreset.title))"
        updateStatusIcon()
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            panelController.toggle()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            panelController.toggle()
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()
        let openItem = NSMenuItem(title: "打开 / 收起悬浮窗 (\(appState.hotKeyPreset.title))", action: #selector(togglePanelFromMenu), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let openMainItem = NSMenuItem(title: "打开 Antigravity 主窗口", action: #selector(openMainAntigravity), keyEquivalent: "")
        openMainItem.target = self
        menu.addItem(openMainItem)

        menu.addItem(.separator())

        let restartItem = NSMenuItem(title: "重连 Antigravity 后台引擎", action: #selector(reconnectEngine), keyEquivalent: "")
        restartItem.target = self
        menu.addItem(restartItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 Antigravity Bar", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func togglePanelFromMenu() {
        panelController.toggle()
    }

    @objc private func openMainAntigravity() {
        appState.openInAntigravityDesktop()
    }

    @objc private func reconnectEngine() {
        Task { await appState.reconnect() }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func setupHotKey() {
        hotKey = GlobalHotKey(preset: appState.hotKeyPreset) { [weak self] in
            self?.panelController.toggle()
        }
    }

    private func observeAppState() {
        appState.$hotKeyPresetId
            .dropFirst()
            .sink { [weak self] presetId in
                guard let self else { return }
                let preset = GlobalHotKey.Preset.preset(for: presetId)
                self.hotKey?.register(preset: preset)
                self.statusItem.button?.toolTip = "Antigravity Bar (\(preset.title))"
            }
            .store(in: &cancellables)

        Publishers.CombineLatest4(
            appState.$isGenerating,
            appState.$hasPendingPermission,
            appState.$hasUnreadCompletion,
            appState.desktopHub.$runningCount
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _, _, _ in
            self?.syncBreatheAndIcon()
        }
        .store(in: &cancellables)

        Publishers.CombineLatest(
            appState.desktopHub.$hasUnreadDesktopCompletion,
            appState.desktopHub.$isWaitingForInput
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _ in
            self?.syncBreatheAndIcon()
        }
        .store(in: &cancellables)

        appState.desktopHub.onDesktopRunStateChanged = { [weak self] _, justFinished in
            guard let self else { return }
            if justFinished {
                self.appState.soundAlerts.play(.completed)
            }
        }

        appState.desktopHub.onDesktopNeedsUserInput = { [weak self] in
            self?.appState.soundAlerts.play(.needsInput)
        }

        appState.onBackgroundEvent = { [weak self] title, body in
            guard let self else { return }
            let isInputNeeded = title.contains("审批") || title.contains("回答") || title.contains("选择")
            self.appState.soundAlerts.play(isInputNeeded ? .needsInput : .completed)
            if !self.panelController.isVisible {
                self.postNotification(title: title, body: body)
            }
        }
    }

    private func syncBreatheAndIcon() {
        let isWaitingInput = appState.hasPendingPermission || appState.desktopHub.isWaitingForInput
        let isRunning = appState.isGenerating || appState.desktopHub.runningCount > 0
        updateBreatheTimer(active: isWaitingInput || isRunning)
        updateStatusIcon()
    }

    private func updateBreatheTimer(active: Bool) {
        if active {
            if breatheTimer == nil {
                breatheStartTime = Date()
                let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                    Task { @MainActor in
                        guard let self else { return }
                        let isWaitingInput = self.appState.hasPendingPermission || self.appState.desktopHub.isWaitingForInput
                        let period: Double = isWaitingInput ? 1.4 : 2.2
                        let elapsed = Date().timeIntervalSince(self.breatheStartTime)
                        // Smooth cosine breathing curve: 0.0 -> 1.0 -> 0.0
                        let wave = CGFloat(0.5 - 0.5 * cos(2.0 * .pi * elapsed / period))
                        self.breatheWave = wave
                        self.breatheAlpha = 0.35 + 0.65 * wave
                        self.updateStatusIcon()
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
                breatheTimer = timer
            }
        } else {
            breatheTimer?.invalidate()
            breatheTimer = nil
            breatheWave = 1.0
            breatheAlpha = 1.0
        }
    }

    private static func buildOxalisPaths() -> (petals: NSBezierPath, center: NSBezierPath) {
        // 1:1 vector reproduction of gemini-svg.svg (viewBox 0 0 100 100) centered cleanly in 18x18
        let scale: CGFloat = 0.172
        let offsetX: CGFloat = 0.4
        let offsetY: CGFloat = 0.4
        func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            NSPoint(x: offsetX + x * scale, y: offsetY + y * scale)
        }

        let petals = NSBezierPath()

        let p1 = NSBezierPath()
        p1.move(to: pt(50.1, 43.5))
        p1.curve(to: pt(36.8, 27.1), controlPoint1: pt(47.6, 43.3), controlPoint2: pt(44.2, 33.6))
        p1.curve(to: pt(52.2, 8.2), controlPoint1: pt(29.8, 20.9), controlPoint2: pt(39.5, 8.0))
        p1.curve(to: pt(66.0, 29.6), controlPoint1: pt(64.8, 8.4), controlPoint2: pt(74.5, 25.4))
        p1.curve(to: pt(50.1, 43.5), controlPoint1: pt(57.5, 33.8), controlPoint2: pt(52.4, 43.7))
        p1.close()
        petals.append(p1)

        let p2 = NSBezierPath()
        p2.move(to: pt(56.9, 49.6))
        p2.curve(to: pt(68.4, 31.8), controlPoint1: pt(57.2, 47.1), controlPoint2: pt(59.0, 35.6))
        p2.curve(to: pt(91.4, 43.5), controlPoint1: pt(77.2, 28.2), controlPoint2: pt(89.2, 32.0))
        p2.curve(to: pt(75.0, 60.3), controlPoint1: pt(93.4, 54.5), controlPoint2: pt(81.0, 67.4))
        p2.curve(to: pt(56.9, 49.6), controlPoint1: pt(68.0, 52.0), controlPoint2: pt(56.6, 52.1))
        p2.close()
        petals.append(p2)

        let p3 = NSBezierPath()
        p3.move(to: pt(53.4, 57.4))
        p3.curve(to: pt(73.6, 63.4), controlPoint1: pt(55.7, 56.0), controlPoint2: pt(67.1, 54.8))
        p3.curve(to: pt(70.0, 90.0), controlPoint1: pt(79.9, 71.8), controlPoint2: pt(80.4, 84.0))
        p3.curve(to: pt(49.0, 78.1), controlPoint1: pt(60.9, 95.2), controlPoint2: pt(44.2, 85.7))
        p3.curve(to: pt(53.4, 57.4), controlPoint1: pt(54.4, 69.6), controlPoint2: pt(51.2, 58.7))
        p3.close()
        petals.append(p3)

        let p4 = NSBezierPath()
        p4.move(to: pt(44.6, 56.7))
        p4.curve(to: pt(45.3, 77.7), controlPoint1: pt(47.1, 58.8), controlPoint2: pt(51.4, 68.9))
        p4.curve(to: pt(22.8, 84.2), controlPoint1: pt(39.9, 85.5), controlPoint2: pt(32.2, 92.1))
        p4.curve(to: pt(23.7, 59.1), controlPoint1: pt(14.0, 76.8), controlPoint2: pt(15.5, 63.9))
        p4.curve(to: pt(44.6, 56.7), controlPoint1: pt(32.4, 54.0), controlPoint2: pt(42.3, 54.7))
        p4.close()
        petals.append(p4)

        let p5 = NSBezierPath()
        p5.move(to: pt(42.5, 48.2))
        p5.curve(to: pt(22.9, 55.5), controlPoint1: pt(41.5, 50.8), controlPoint2: pt(31.3, 50.8))
        p5.curve(to: pt(10.2, 34.8), controlPoint1: pt(15.5, 59.6), controlPoint2: pt(5.8, 45.8))
        p5.curve(to: pt(33.6, 29.1), controlPoint1: pt(14.5, 24.1), controlPoint2: pt(25.8, 22.8))
        p5.curve(to: pt(42.5, 48.2), controlPoint1: pt(41.2, 35.2), controlPoint2: pt(43.5, 45.6))
        p5.close()
        petals.append(p5)

        let centerR: CGFloat = 3.7 * scale
        let centerPt = pt(49.5, 51.0)
        let center = NSBezierPath(ovalIn: NSRect(
            x: centerPt.x - centerR,
            y: centerPt.y - centerR,
            width: centerR * 2,
            height: centerR * 2
        ))

        return (petals, center)
    }

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        let isWaitingInput = appState.hasPendingPermission || appState.desktopHub.isWaitingForInput
        let isRunning = appState.isGenerating || appState.desktopHub.runningCount > 0
        let hasCompletion = appState.hasUnreadCompletion || appState.desktopHub.hasUnreadDesktopCompletion

        let size = NSSize(width: 18, height: 18)
        let paths = oxalisPaths
        let alpha = breatheAlpha
        let centerAlpha = 0.55 + 0.45 * breatheWave

        let image = NSImage(size: size, flipped: true) { _ in
            if isWaitingInput {
                // Waiting for user answer / approval (/grill-me): Warm Amber Gold breathing
                NSColor(calibratedRed: 0.96, green: 0.65, blue: 0.14, alpha: alpha).setFill()
                paths.petals.fill()
                NSColor(calibratedRed: 1.00, green: 0.85, blue: 0.40, alpha: centerAlpha).setFill()
                paths.center.fill()
            } else if isRunning {
                // Running: Oxalis Coral-Peach Pink (#F59B82) petals + Golden Amber (#F5A623) center breathing
                NSColor(calibratedRed: 0.96, green: 0.61, blue: 0.51, alpha: alpha).setFill()
                paths.petals.fill()
                NSColor(calibratedRed: 0.96, green: 0.65, blue: 0.14, alpha: centerAlpha).setFill()
                paths.center.fill()
            } else if hasCompletion {
                // Unread completion: Clear Sky Blue (#38BDF8) steady glow
                NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 0.96).setFill()
                paths.petals.fill()
                NSColor(calibratedRed: 0.73, green: 0.90, blue: 0.99, alpha: 1.0).setFill()
                paths.center.fill()
            } else {
                // Idle: clean monochrome template adapting to macOS Light / Dark menu bar
                NSColor.labelColor.setFill()
                paths.petals.fill()
                paths.center.fill()
            }
            return true
        }
        // Only mark as template when idle so macOS renders the Oxalis colors cleanly in active states
        image.isTemplate = !(isWaitingInput || isRunning || hasCompletion)
        button.image = image
    }

    // MARK: - Notifications

    private func setupNotifications() {
        // UNUserNotificationCenter requires a valid app bundle identifier
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func postNotification(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            self.panelController.show()
        }
        completionHandler()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
