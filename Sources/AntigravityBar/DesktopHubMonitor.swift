import AppKit
import Foundation

struct RunningConversation: Identifiable, Equatable {
    let id: String
    let title: String
}

/// Monitors the running Antigravity Desktop Hub (via official plugin sidecar status.json
/// with direct hub discovery fallback) to provide:
/// 1. Same-origin live web UI URL + CSRF token for 100% real-time bidirectional sync
/// 2. Real-time running state across ALL desktop + mini-window conversations for shamrock icon pulsing
@MainActor
final class DesktopHubMonitor: ObservableObject {
    @Published var isHubAlive: Bool = false
    @Published var isLaunchingDesktop: Bool = false
    @Published var webOriginURL: URL?
    @Published var httpAddress: String = ""
    @Published var csrfToken: String = ""
    @Published var runningCount: Int = 0
    @Published var runningTitles: [String] = []
    @Published var runningConversations: [RunningConversation] = []
    @Published var isWaitingForInput: Bool = false
    @Published var hasUnreadDesktopCompletion: Bool = false

    var onDesktopRunStateChanged: ((_ isRunning: Bool, _ justFinished: Bool) -> Void)?
    var onDesktopNeedsUserInput: (() -> Void)?

    private var pollTimer: Timer?
    private var previousRunningCount: Int = 0
    private var isPolling: Bool = false
    private var alertedQuestionTokens: Set<String> = []

    private static var agyRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity", isDirectory: true)
    }

    private static var sidecarStatusFile: URL {
        agyRoot.appendingPathComponent("plugin_data/antigravity-menubar/status.json")
    }

    private static var daemonDir: URL {
        agyRoot.appendingPathComponent("daemon", isDirectory: true)
    }

    func startMonitoring() {
        stopMonitoring()
        Task { await pollOnce() }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.pollOnce()
            }
        }
    }

    func stopMonitoring() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func clearUnreadCompletion() {
        hasUnreadDesktopCompletion = false
    }

    func launchDesktopAppIfNeeded() {
        guard !isHubAlive else { return }
        let appURL = URL(fileURLWithPath: "/Applications/Antigravity.app")
        guard FileManager.default.fileExists(atPath: appURL.path) else { return }

        isLaunchingDesktop = true
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { [weak self] _, _ in
            Task { @MainActor in
                // Poll faster while waiting for hub to boot
                for _ in 0..<20 {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    await self?.pollOnce()
                    if self?.isHubAlive == true {
                        break
                    }
                }
                self?.isLaunchingDesktop = false
            }
        }
    }

    func pollOnce() async {
        guard !isPolling else { return }
        isPolling = true
        defer { isPolling = false }

        // 1. Prefer fresh status written by our official plugin Sidecar (< 5s old)
        if let sidecar = readFreshSidecarStatus() {
            applyStatus(
                alive: sidecar.reachable,
                httpAddress: sidecar.httpAddress,
                httpsPort: sidecar.httpsPort,
                csrfToken: sidecar.csrfToken,
                runningCount: sidecar.runningCount,
                runningIds: sidecar.runningIds,
                runningTitles: sidecar.runningTitles
            )
            return
        }

        // 2. Fallback: read active hub_*.json from ~/.gemini/antigravity/daemon and query ConversationService directly
        guard let hub = discoverActiveHub() else {
            applyStatus(alive: false, httpAddress: "", httpsPort: 0, csrfToken: "", runningCount: 0, runningIds: [], runningTitles: [])
            return
        }

        let httpAddr = "127.0.0.1:\(hub.httpPort)"
        let (reachable, ids, titles) = await queryRunningConversations(httpAddress: httpAddr, token: hub.csrfToken)
        applyStatus(
            alive: reachable,
            httpAddress: httpAddr,
            httpsPort: hub.httpsPort,
            csrfToken: hub.csrfToken,
            runningCount: ids.count,
            runningIds: ids,
            runningTitles: titles
        )
    }

    private func applyStatus(
        alive: Bool,
        httpAddress: String,
        httpsPort: Int,
        csrfToken: String,
        runningCount: Int,
        runningIds: [String],
        runningTitles: [String]
    ) {
        if self.isHubAlive != alive { self.isHubAlive = alive }
        if alive {
            if self.isLaunchingDesktop { self.isLaunchingDesktop = false }
            if self.httpAddress != httpAddress { self.httpAddress = httpAddress }
            if self.csrfToken != csrfToken { self.csrfToken = csrfToken }
            let targetURL: URL?
            if httpsPort > 0 {
                targetURL = URL(string: "https://127.0.0.1:\(httpsPort)/")
            } else if !httpAddress.isEmpty {
                targetURL = URL(string: "http://\(httpAddress)/")
            } else {
                targetURL = nil
            }
            if self.webOriginURL != targetURL {
                self.webOriginURL = targetURL
            }
        } else if self.webOriginURL != nil {
            self.webOriginURL = nil
        }

        let prev = self.previousRunningCount
        let paired = zip(runningIds, runningTitles).map { RunningConversation(id: $0.0, title: $0.1) }
        if self.runningCount != runningCount { self.runningCount = runningCount }
        if self.runningTitles != runningTitles { self.runningTitles = runningTitles }
        if self.runningConversations != paired { self.runningConversations = paired }
        self.previousRunningCount = runningCount

        // Detect pending ask_question (e.g. /grill-me) while conversation is running
        if alive && !runningIds.isEmpty {
            checkTranscriptsForPendingQuestion(runningIds: runningIds)
        } else if isWaitingForInput {
            isWaitingForInput = false
        }

        let justFinished = (prev > 0 && runningCount == 0 && alive)
        if justFinished {
            self.hasUnreadDesktopCompletion = true
        }
        if (prev > 0) != (runningCount > 0) || justFinished {
            onDesktopRunStateChanged?(runningCount > 0, justFinished)
        }
    }

    /// Reads only the tail (~6KB) of running conversations' transcript.jsonl to detect
    /// an unanswered `ask_question` tool call (such as during /grill-me interviews).
    private func checkTranscriptsForPendingQuestion(runningIds: [String]) {
        var anyWaiting = false
        for convId in runningIds where !convId.isEmpty {
            let logURL = Self.agyRoot
                .appendingPathComponent("brain/\(convId)/.system_generated/logs/transcript.jsonl")
            guard let handle = try? FileHandle(forReadingFrom: logURL) else { continue }
            defer { try? handle.close() }

            let fileSize = (try? handle.seekToEnd()) ?? 0
            let readSize: UInt64 = min(fileSize, 6144)
            guard readSize > 0 else { continue }
            try? handle.seek(toOffset: fileSize - readSize)
            guard let data = try? handle.read(upToCount: Int(readSize)),
                  let text = String(data: data, encoding: .utf8) else { continue }

            let lines = text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            guard let lastLine = lines.last else { continue }
            if lastLine.contains("\"ask_question\"") && !lastLine.contains("\"functionResponse\"") {
                anyWaiting = true
                let token = "\(convId):\(fileSize)"
                if !alertedQuestionTokens.contains(token) {
                    alertedQuestionTokens.insert(token)
                    if alertedQuestionTokens.count > 40 {
                        alertedQuestionTokens.removeAll()
                        alertedQuestionTokens.insert(token)
                    }
                    onDesktopNeedsUserInput?()
                }
            }
        }
        if isWaitingForInput != anyWaiting {
            isWaitingForInput = anyWaiting
        }
    }

    // MARK: - Discovery & Official ConversationService Query

    private struct SidecarStatus {
        let httpAddress: String
        let httpsPort: Int
        let csrfToken: String
        let reachable: Bool
        let runningCount: Int
        let runningIds: [String]
        let runningTitles: [String]
    }

    private func readFreshSidecarStatus() -> SidecarStatus? {
        guard let data = try? Data(contentsOf: Self.sidecarStatusFile),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ts = json["timestamp"] as? Double else {
            return nil
        }
        // Only trust sidecar status if updated within the last 5 seconds
        guard Date().timeIntervalSince1970 - ts < 5.0 else { return nil }
        let httpAddr = json["httpAddress"] as? String ?? ""
        let httpsPort = json["httpsPort"] as? Int ?? 0
        let token = json["csrfToken"] as? String ?? ""
        let reachable = json["reachable"] as? Bool ?? false
        let count = json["runningCount"] as? Int ?? 0
        let convs = json["runningConversations"] as? [[String: Any]] ?? []
        let ids = convs.compactMap { $0["id"] as? String }
        let titles = convs.compactMap { $0["title"] as? String }
        return SidecarStatus(
            httpAddress: httpAddr,
            httpsPort: httpsPort,
            csrfToken: token,
            reachable: reachable,
            runningCount: count,
            runningIds: ids,
            runningTitles: titles
        )
    }

    private struct HubInfo {
        let pid: Int32
        let httpPort: Int
        let httpsPort: Int
        let csrfToken: String
    }

    private func discoverActiveHub() -> HubInfo? {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: Self.daemonDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let hubFiles = entries
            .filter { $0.lastPathComponent.hasPrefix("hub_") && $0.pathExtension == "json" }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da > db
            }

        for file in hubFiles {
            guard let data = try? Data(contentsOf: file),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let httpPort = obj["httpPort"] as? Int,
                  let token = obj["csrfToken"] as? String,
                  !token.isEmpty else { continue }
            let pid = Int32(obj["pid"] as? Int ?? 0)
            if pid > 0 && kill(pid, 0) != 0 {
                continue // stale hub file from exited process
            }
            let httpsPort = obj["httpsPort"] as? Int ?? 0
            return HubInfo(pid: pid, httpPort: httpPort, httpsPort: httpsPort, csrfToken: token)
        }
        return nil
    }

    private func queryRunningConversations(httpAddress: String, token: String) async -> (Bool, [String], [String]) {
        guard let url = URL(string: "http://\(httpAddress)/product.v1.ConversationService/ListConversations") else {
            return (false, [], [])
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 2.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        req.setValue(token, forHTTPHeaderField: "x-antigravity-csrf-token")
        req.setValue(token, forHTTPHeaderField: "x-codeium-csrf-token")
        req.httpBody = #"{"pageSize":25,"includeArchived":false}"#.data(using: .utf8)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let httpResp = resp as? HTTPURLResponse, httpResp.statusCode == 200 else {
                return (false, [], [])
            }
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let convs = obj["conversations"] as? [[String: Any]] else {
                return (true, [], [])
            }
            var ids: [String] = []
            var titles: [String] = []
            for c in convs {
                if let state = c["state"] as? [String: Any],
                   let runState = state["runState"] as? String,
                   runState == "RUN_STATE_RUNNING" {
                    let ann = c["annotations"] as? [String: Any]
                    let id = c["id"] as? String ?? ""
                    let title = (ann?["title"] as? String) ?? (state["summary"] as? String) ?? "运行中对话"
                    ids.append(id)
                    titles.append(title)
                }
            }
            return (true, ids, titles)
        } catch {
            return (false, [], [])
        }
    }
}
