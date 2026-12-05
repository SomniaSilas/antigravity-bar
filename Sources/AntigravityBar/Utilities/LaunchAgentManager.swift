import Foundation

/// Manages a per-user macOS LaunchAgent so the menu bar app starts automatically at login.
enum LaunchAgentManager {
    private static let label = "com.antigravity.menubar"

    private static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func setEnabled(_ enabled: Bool) {
        if enabled {
            install()
        } else {
            uninstall()
        }
    }

    private static func executablePath() -> String {
        let appPath = "/Applications/AntigravityBar.app/Contents/MacOS/AntigravityBar"
        if FileManager.default.isExecutableFile(atPath: appPath) {
            return appPath
        }
        return Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments[0]
    }

    private static func install() {
        let dir = plistURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executablePath()],
            "RunAtLoad": true,
            "KeepAlive": false
        ]
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: plistURL, options: .atomic)
        }
    }

    private static func uninstall() {
        try? FileManager.default.removeItem(at: plistURL)
    }
}
