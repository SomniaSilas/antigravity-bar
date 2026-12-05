import AppKit
import SwiftUI

/// Custom NSPanel that can become key even when borderless, with frosted-glass appearance.
final class KeyableFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Manages the menu-bar-anchored frosted-glass floating panel, tear-off dragging, auto-pin, snap-back, and size persistence.
@MainActor
final class FloatingPanelController: NSObject, NSWindowDelegate {
    private let panel: KeyableFloatingPanel
    private weak var statusItem: NSStatusItem?
    private let appState: AppState
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var isProgrammaticMove: Bool = false

    private static let widthKey = "AntigravityBar.panelWidth"
    private static let heightKey = "AntigravityBar.panelHeight"
    private static let defaultWidth: CGFloat = 430
    private static let defaultHeight: CGFloat = 620
    private static let minSize = NSSize(width: 360, height: 460)
    private static let maxSize = NSSize(width: 900, height: 1000)

    var isVisible: Bool { panel.isVisible }

    init(statusItem: NSStatusItem, appState: AppState) {
        self.statusItem = statusItem
        self.appState = appState

        let savedW = UserDefaults.standard.double(forKey: Self.widthKey)
        let savedH = UserDefaults.standard.double(forKey: Self.heightKey)
        let initialSize = NSSize(
            width: savedW >= Self.minSize.width ? savedW : Self.defaultWidth,
            height: savedH >= Self.minSize.height ? savedH : Self.defaultHeight
        )

        let styleMask: NSWindow.StyleMask = [
            .nonactivatingPanel,
            .resizable,
            .fullSizeContentView,
            .borderless
        ]
        self.panel = KeyableFloatingPanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )

        super.init()

        panel.delegate = self
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.minSize = Self.minSize
        panel.maxSize = Self.maxSize
        panel.isMovable = true
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .utilityWindow

        // Native macOS frosted glass container
        let visualEffect = NSVisualEffectView(frame: NSRect(origin: .zero, size: initialSize))
        visualEffect.material = .popover
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 16
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderWidth = 0.75
        visualEffect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        visualEffect.autoresizingMask = [.width, .height]

        let rootView = RootPopoverView(
            appState: appState,
            onSnapBack: { [weak self] in self?.snapBackToMenuBar() },
            onClose: { [weak self] in self?.hide() }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = visualEffect.bounds
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        visualEffect.addSubview(hostingView)
        panel.contentView = visualEffect

        installMonitors()
    }

    deinit {
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
    }

    func toggle() {
        if panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        if !appState.isDetachedFromMenuBar {
            positionBelowStatusItem(animated: false)
        }
        appState.clearUnreadBadge()
        if appState.useDesktopSyncMode && !appState.desktopHub.isHubAlive && !appState.desktopHub.isLaunchingDesktop {
            appState.desktopHub.launchDesktopAppIfNeeded()
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        appState.requestComposerFocus()
    }

    func hide() {
        guard panel.isVisible else { return }
        saveFrameSize()
        panel.orderOut(nil)
    }

    func snapBackToMenuBar() {
        appState.isDetachedFromMenuBar = false
        appState.isPinned = false
        positionBelowStatusItem(animated: true)
    }

    func windowDidMove(_ notification: Notification) {
        guard !isProgrammaticMove, panel.isVisible else { return }
        // User manually dragged the panel -> tear off & auto-pin
        if !appState.isDetachedFromMenuBar {
            appState.isDetachedFromMenuBar = true
            appState.isPinned = true
        }
    }

    func windowDidResize(_ notification: Notification) {
        saveFrameSize()
    }

    func windowDidResignKey(_ notification: Notification) {
        // Don't hide if pinned or if an NSOpenPanel modal sheet is active
        if appState.isPinned || appState.isPresentingModal {
            return
        }
        hide()
    }

    private func saveFrameSize() {
        let size = panel.frame.size
        if size.width >= Self.minSize.width && size.height >= Self.minSize.height {
            UserDefaults.standard.set(Double(size.width), forKey: Self.widthKey)
            UserDefaults.standard.set(Double(size.height), forKey: Self.heightKey)
        }
    }

    private func positionBelowStatusItem(animated: Bool) {
        let panelSize = panel.frame.size
        var targetOrigin = panel.frame.origin

        if let button = statusItem?.button,
           let buttonWindow = button.window {
            let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            let screen = buttonWindow.screen ?? NSScreen.main ?? NSScreen.screens.first
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

            var x = buttonFrame.midX - panelSize.width / 2
            let margin: CGFloat = 10
            if x + panelSize.width > visible.maxX - margin {
                x = visible.maxX - panelSize.width - margin
            }
            if x < visible.minX + margin {
                x = visible.minX + margin
            }
            var y = buttonFrame.minY - panelSize.height - 6
            if y < visible.minY + margin {
                y = visible.minY + margin
            }
            targetOrigin = NSPoint(x: round(x), y: round(y))
        } else if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            let x = visible.maxX - panelSize.width - 16
            let y = visible.maxY - panelSize.height - 10
            targetOrigin = NSPoint(x: round(x), y: round(y))
        }

        isProgrammaticMove = true
        let targetFrame = NSRect(origin: targetOrigin, size: panelSize)
        panel.setFrame(targetFrame, display: true, animate: animated)
        DispatchQueue.main.async { [weak self] in
            self?.isProgrammaticMove = false
        }
    }

    private func installMonitors() {
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.panel.isVisible else { return }
                if self.appState.isPinned || self.appState.isPresentingModal { return }
                // Check if click landed on status item button itself (button handles toggle)
                let mouseLoc = NSEvent.mouseLocation
                if let button = self.statusItem?.button,
                   let buttonWin = button.window {
                    let btnRect = buttonWin.convertToScreen(button.convert(button.bounds, to: nil))
                    if btnRect.contains(mouseLoc) {
                        return
                    }
                }
                if !self.panel.frame.contains(mouseLoc) {
                    self.hide()
                }
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Graded Escape handling
                guard let self else { return event }
                var consumed = false
                MainActor.assumeIsolated {
                    guard self.panel.isVisible else { return }
                    if self.appState.isCompletionPopupVisible {
                        self.appState.dismissCompletions()
                        consumed = true
                    } else if self.appState.screen == .history || self.appState.screen == .settings {
                        self.appState.screen = self.appState.currentSessionId != nil ? .chat : .projectPicker
                        consumed = true
                    } else if !self.appState.isPinned && !self.appState.isPresentingModal {
                        self.hide()
                        consumed = true
                    }
                }
                return consumed ? nil : event
            }
            return event
        }
    }
}
