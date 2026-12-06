import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Domain Models

struct SessionSummary: Identifiable, Hashable {
    let id: String
    let cwd: String
    let title: String
    let updatedAt: Date?

    var projectName: String {
        URL(fileURLWithPath: cwd).lastPathComponent
    }
}

struct ProjectItem: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let name: String
    let lastUsed: Date?
    let sessionCount: Int
}

struct ConfigOptionChoice: Identifiable, Hashable {
    var id: String { value }
    let value: String
    let name: String
    let description: String?
}

struct ConfigOptionGroup: Identifiable, Hashable {
    let id: String
    let name: String
    let category: String
    var currentValue: String
    let options: [ConfigOptionChoice]

    var currentChoiceName: String {
        options.first(where: { $0.value == currentValue })?.name ?? currentValue
    }
}

struct SlashCommandItem: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let description: String
}

struct ToolCallItem: Identifiable, Equatable {
    let id: String
    var title: String
    var kind: String
    var status: String // pending, in_progress, completed, failed
    var inputSummary: String
    var outputSummary: String
    var isExpanded: Bool = false
}

struct ChatMessage: Identifiable, Equatable {
    enum Role: Equatable {
        case user
        case assistant
        case system
    }

    let id: UUID
    let role: Role
    var text: String
    var slashCommandName: String?
    var thought: String
    var toolCalls: [ToolCallItem]
    var attachmentNames: [String]
    let timestamp: Date
    var finishedAt: Date?

    init(
        id: UUID = UUID(),
        role: Role,
        text: String = "",
        slashCommandName: String? = nil,
        thought: String = "",
        toolCalls: [ToolCallItem] = [],
        attachmentNames: [String] = [],
        timestamp: Date = Date(),
        finishedAt: Date? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.slashCommandName = slashCommandName
        self.thought = thought
        self.toolCalls = toolCalls
        self.attachmentNames = attachmentNames
        self.timestamp = timestamp
        self.finishedAt = finishedAt
    }
}

struct AskQuestionItem: Identifiable, Equatable {
    let id: Int
    let question: String
    let options: [String]
    let isMultiSelect: Bool
}

struct PendingAskQuestion: Identifiable, Equatable {
    let id: String
    let questions: [AskQuestionItem]
}

struct QueuedPrompt: Identifiable {
    let id = UUID()
    let text: String
    let slashCommand: SlashCommandItem?
    let attachments: [AttachmentItem]

    var preview: String {
        if let cmd = slashCommand {
            return text.isEmpty ? "/\(cmd.name)" : "/\(cmd.name) \(text)"
        }
        return text.isEmpty ? "[\(attachments.count) 个附件]" : text
    }
}

struct PermissionOption: Identifiable, Hashable {
    let id: String
    let name: String
    let kind: String // allow_once, allow_always, reject_once, reject_always
}

struct PendingPermission: Identifiable, Equatable {
    var id: Int { requestId }
    let requestId: Int
    let sessionId: String
    let toolCallId: String
    let title: String
    let detail: String
    let options: [PermissionOption]
}

struct AttachmentItem: Identifiable {
    enum Kind {
        case image(data: Data, mimeType: String, thumbnail: NSImage)
        case file(url: URL)
    }

    let id = UUID()
    let name: String
    let kind: Kind
}

enum ActiveScreen: Equatable {
    case projectPicker
    case chat
    case history
    case settings
}

// MARK: - AppState

@MainActor
final class AppState: ObservableObject {
    // Navigation & Window flags
    @Published var screen: ActiveScreen = .projectPicker
    @Published var isPinned: Bool = false
    @Published var isDetachedFromMenuBar: Bool = false
    @Published var isPresentingModal: Bool = false
    @Published var focusComposerTick: Int = 0
    @Published var isCompletionPopupVisible: Bool = false
    @Published var completionDismissTick: Int = 0

    // Engine connection
    @Published var isConnected: Bool = false
    @Published var isConnecting: Bool = false
    @Published var connectionError: String?

    // Sessions & Projects
    @Published var sessions: [SessionSummary] = []
    @Published var projects: [ProjectItem] = []
    @Published var currentSessionId: String?
    @Published var currentCwd: String?
    @Published var currentTitle: String = "新对话"

    // Conversation content
    @Published var messages: [ChatMessage] = []
    @Published var isLoadingSession: Bool = false
    @Published var isGenerating: Bool = false
    @Published var pendingPermissions: [PendingPermission] = []
    @Published var pendingAskQuestion: PendingAskQuestion? = nil
    @Published var hasPendingPermission: Bool = false
    @Published var hasUnreadCompletion: Bool = false

    // Config options (model / thought_level / mode) & slash commands
    @Published var configOptions: [ConfigOptionGroup] = []
    @Published var slashCommands: [SlashCommandItem] = []

    // Composer state
    @Published var inputText: String = ""
    @Published var activeSlashCommand: SlashCommandItem? = nil
    @Published var attachments: [AttachmentItem] = []
    @Published var queuedPrompts: [QueuedPrompt] = []

    // Desktop live sync mode (same-origin native Web UI + global shamrock pulse)
    let desktopHub = DesktopHubMonitor()
    let soundAlerts = SoundAlertManager()
    @Published var useDesktopSyncMode: Bool {
        didSet {
            UserDefaults.standard.set(useDesktopSyncMode, forKey: "AntigravityBar.useDesktopSyncMode")
            if !useDesktopSyncMode && !isConnected {
                Task { await bootstrap() }
            }
        }
    }
    @Published var isCompactSidebarCollapsed: Bool = true
    @Published var webReloadToken: Int = 0
    @Published var webNavigateTarget: RunningConversation? = nil
    @Published var webNavigateTick: Int = 0

    func openDesktopConversation(_ conv: RunningConversation) {
        webNavigateTarget = conv
        webNavigateTick &+= 1
        if screen == .settings {
            screen = .chat
        }
    }

    // Settings
    @Published var hotKeyPresetId: String {
        didSet { UserDefaults.standard.set(hotKeyPresetId, forKey: "AntigravityBar.hotKeyPresetId") }
    }
    @Published var agyPath: String {
        didSet { UserDefaults.standard.set(agyPath, forKey: "AntigravityBar.agyPath") }
    }
    @Published var appDataDir: String {
        didSet { UserDefaults.standard.set(appDataDir, forKey: "AntigravityBar.appDataDir") }
    }
    @Published var launchAtLogin: Bool {
        didSet { LaunchAgentManager.setEnabled(launchAtLogin) }
    }

    var hotKeyPreset: GlobalHotKey.Preset {
        GlobalHotKey.Preset.preset(for: hotKeyPresetId)
    }

    var onBackgroundEvent: ((_ title: String, _ body: String) -> Void)?

    private let client = ACPClient()
    private var savedProjectPaths: [String] {
        get { UserDefaults.standard.stringArray(forKey: "AntigravityBar.savedProjects") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "AntigravityBar.savedProjects") }
    }

    init() {
        if UserDefaults.standard.object(forKey: "AntigravityBar.useDesktopSyncMode") == nil {
            self.useDesktopSyncMode = true
        } else {
            self.useDesktopSyncMode = UserDefaults.standard.bool(forKey: "AntigravityBar.useDesktopSyncMode")
        }
        self.hotKeyPresetId = UserDefaults.standard.string(forKey: "AntigravityBar.hotKeyPresetId") ?? "opt_space"
        self.agyPath = UserDefaults.standard.string(forKey: "AntigravityBar.agyPath") ?? ""
        self.appDataDir = UserDefaults.standard.string(forKey: "AntigravityBar.appDataDir") ?? "antigravity"
        self.launchAtLogin = LaunchAgentManager.isEnabled

        wireClientCallbacks()
        desktopHub.startMonitoring()
    }

    func clearUnreadBadge() {
        hasUnreadCompletion = false
        desktopHub.clearUnreadCompletion()
    }

    func requestComposerFocus() {
        focusComposerTick &+= 1
    }

    func dismissCompletions() {
        isCompletionPopupVisible = false
        completionDismissTick &+= 1
    }

    func shutdown() {
        desktopHub.stopMonitoring()
        client.stop()
    }

    // MARK: - Engine Lifecycle

    func bootstrap() async {
        guard !isConnecting else { return }
        isConnecting = true
        connectionError = nil

        do {
            try await client.start(agyPath: agyPath, appDataDir: appDataDir)
            isConnected = true
            isConnecting = false
            await refreshSessions()
        } catch {
            isConnected = false
            isConnecting = false
            connectionError = error.localizedDescription
        }
    }

    func reconnect() async {
        client.stop()
        isConnected = false
        isGenerating = false
        pendingPermissions.removeAll()
        hasPendingPermission = false
        await bootstrap()
    }

    func refreshSessions() async {
        guard isConnected else { return }
        do {
            let raw = try await client.listSessions()
            let isoFull = ISO8601DateFormatter()
            isoFull.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let isoBasic = ISO8601DateFormatter()

            let parsed: [SessionSummary] = raw.compactMap { item in
                guard let id = item["sessionId"] as? String else { return nil }
                let rawCwd = item["cwd"] as? String ?? FileManager.default.homeDirectoryForCurrentUser.path
                let cwd = Self.normalizePath(rawCwd)
                let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let dateStr = item["updatedAt"] as? String ?? ""
                let date = isoFull.date(from: dateStr) ?? isoBasic.date(from: dateStr)
                return SessionSummary(
                    id: id,
                    cwd: cwd,
                    title: (title?.isEmpty == false) ? title! : "未命名对话",
                    updatedAt: date
                )
            }
            .sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }

            self.sessions = parsed
            rebuildProjectList()
        } catch {
            // Keep existing sessions on transient error
        }
    }

    private static func normalizePath(_ raw: String) -> String {
        var path = raw
        if path.hasPrefix("file://"), let url = URL(string: path) {
            path = url.path
        }
        if let decoded = path.removingPercentEncoding {
            path = decoded
        }
        return path
    }

    private func rebuildProjectList() {
        var map: [String: (lastUsed: Date?, count: Int)] = [:]
        for s in sessions {
            let existing = map[s.cwd]
            let latest = [existing?.lastUsed, s.updatedAt].compactMap { $0 }.max()
            map[s.cwd] = (latest, (existing?.count ?? 0) + 1)
        }
        for path in savedProjectPaths {
            if map[path] == nil {
                map[path] = (nil, 0)
            }
        }

        let fm = FileManager.default
        let list: [ProjectItem] = map.compactMap { path, info in
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return nil }
            let name = URL(fileURLWithPath: path).lastPathComponent
            return ProjectItem(path: path, name: name.isEmpty ? path : name, lastUsed: info.lastUsed, sessionCount: info.count)
        }
        .sorted { a, b in
            if let da = a.lastUsed, let db = b.lastUsed, da != db {
                return da > db
            }
            if a.lastUsed != nil && b.lastUsed == nil { return true }
            if a.lastUsed == nil && b.lastUsed != nil { return false }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        self.projects = list
    }

    // MARK: - Project & Session Management

    func startNewSession(inDirectory path: String) async {
        if !isConnected {
            await bootstrap()
            guard isConnected else { return }
        }

        // Remember chosen directory
        var saved = savedProjectPaths.filter { $0 != path }
        saved.insert(path, at: 0)
        savedProjectPaths = Array(saved.prefix(20))

        do {
            let res = try await client.newSession(cwd: path)
            guard let sid = res["sessionId"] as? String else { return }
            currentSessionId = sid
            currentCwd = path
            currentTitle = URL(fileURLWithPath: path).lastPathComponent
            messages = []
            pendingPermissions = []
            pendingAskQuestion = nil
            hasPendingPermission = false
            isGenerating = false
            activeSlashCommand = nil
            attachments = []
            queuedPrompts = []
            applySessionMetadata(res)
            screen = .chat
            requestComposerFocus()
            rebuildProjectList()
        } catch {
            connectionError = "创建会话失败：\(error.localizedDescription)"
        }
    }

    func openHistoricalSession(_ summary: SessionSummary) async {
        if !isConnected {
            await bootstrap()
            guard isConnected else { return }
        }

        currentSessionId = summary.id
        currentCwd = summary.cwd
        currentTitle = summary.title
        messages = []
        pendingPermissions = []
        pendingAskQuestion = nil
        hasPendingPermission = false
        isGenerating = false
        activeSlashCommand = nil
        queuedPrompts = []
        isLoadingSession = true
        screen = .chat

        do {
            let res = try await client.loadSession(sessionId: summary.id, cwd: summary.cwd)
            applySessionMetadata(res)
        } catch {
            messages.append(ChatMessage(role: .system, text: "加载历史对话失败：\(error.localizedDescription)"))
        }
        isLoadingSession = false
        requestComposerFocus()
    }

    func refreshCurrentSession() async {
        guard let sid = currentSessionId, let cwd = currentCwd, !isGenerating else { return }
        let summary = SessionSummary(id: sid, cwd: cwd, title: currentTitle, updatedAt: Date())
        await openHistoricalSession(summary)
    }

    func chooseLocalFolderAndStart() {
        isPresentingModal = true
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "选择项目目录"
        panel.message = "选择要绑定到此 Antigravity 对话的工作区目录"

        let response = panel.runModal()
        isPresentingModal = false

        if response == .OK, let url = panel.url {
            Task {
                await startNewSession(inDirectory: url.path)
            }
        }
    }

    // MARK: - Messaging & Attachments

    func sendCurrentPrompt() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let cmd = activeSlashCommand
        guard !trimmed.isEmpty || cmd != nil || !attachments.isEmpty else { return }
        guard currentSessionId != nil else {
            screen = .projectPicker
            return
        }

        let currentAttachments = attachments
        inputText = ""
        activeSlashCommand = nil
        attachments = []

        // If Agent is currently running, queue the message cleanly instead of blocking input!
        if isGenerating {
            queuedPrompts.append(QueuedPrompt(text: trimmed, slashCommand: cmd, attachments: currentAttachments))
            return
        }

        pendingAskQuestion = nil
        hasPendingPermission = !pendingPermissions.isEmpty
        sendPrompt(text: trimmed, slashCommand: cmd, attachments: currentAttachments)
    }

    func removeQueuedPrompt(id: UUID) {
        queuedPrompts.removeAll { $0.id == id }
    }

    func sendQueuedPromptNow(id: UUID) {
        guard let idx = queuedPrompts.firstIndex(where: { $0.id == id }) else { return }
        let item = queuedPrompts.remove(at: idx)
        if isGenerating, let sessionId = currentSessionId {
            client.cancel(sessionId: sessionId)
            isGenerating = false
            markLastAssistantFinished()
        }
        // Small yield so ACP server finishes cancelling the previous turn cleanly
        Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !isGenerating else {
                queuedPrompts.insert(item, at: 0)
                return
            }
            sendPrompt(text: item.text, slashCommand: item.slashCommand, attachments: item.attachments)
        }
    }

    private func drainNextQueuedPromptIfNeeded() {
        guard !isGenerating, !queuedPrompts.isEmpty else { return }
        let next = queuedPrompts.removeFirst()
        sendPrompt(text: next.text, slashCommand: next.slashCommand, attachments: next.attachments)
    }

    func submitAskQuestionAnswer(_ answerText: String) {
        let trimmed = answerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, currentSessionId != nil, !isGenerating else { return }
        pendingAskQuestion = nil
        hasPendingPermission = !pendingPermissions.isEmpty
        sendPrompt(text: trimmed, slashCommand: nil, attachments: [])
    }

    private func sendPrompt(text promptText: String, slashCommand: SlashCommandItem?, attachments currentAttachments: [AttachmentItem]) {
        guard let sessionId = currentSessionId else { return }

        // If user typed a leading /command manually without picking the chip, split it for clean display
        var displayCommand = slashCommand?.name
        var displayBody = promptText
        if displayCommand == nil, promptText.hasPrefix("/") {
            let parts = promptText.dropFirst().split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            if let first = parts.first, !first.isEmpty {
                let candidate = String(first)
                if slashCommands.contains(where: { $0.name == candidate }) {
                    displayCommand = candidate
                    displayBody = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
                }
            }
        }

        // Full prompt string sent to ACP
        let wirePrompt: String
        if let cmd = slashCommand {
            wirePrompt = promptText.isEmpty ? "/\(cmd.name)" : "/\(cmd.name) \(promptText)"
        } else {
            wirePrompt = promptText
        }

        // Append user message
        messages.append(
            ChatMessage(
                role: .user,
                text: displayBody,
                slashCommandName: displayCommand,
                attachmentNames: currentAttachments.map(\.name)
            )
        )
        // Prepare assistant placeholder turn
        messages.append(ChatMessage(role: .assistant))
        isGenerating = true
        hasUnreadCompletion = false

        // Build ACP prompt content blocks
        var blocks: [[String: Any]] = []
        var textParts: [String] = []
        if !wirePrompt.isEmpty {
            textParts.append(wirePrompt)
        }

        for att in currentAttachments {
            switch att.kind {
            case .image(let data, let mimeType, _):
                blocks.append([
                    "type": "image",
                    "mimeType": mimeType,
                    "data": data.base64EncodedString()
                ])
            case .file(let url):
                if let fileText = try? String(contentsOf: url, encoding: .utf8), fileText.utf8.count < 120_000 {
                    blocks.append([
                        "type": "resource",
                        "resource": [
                            "uri": url.absoluteString,
                            "mimeType": "text/plain",
                            "text": fileText
                        ]
                    ])
                } else {
                    textParts.append("[附加文件路径: \(url.path)]")
                }
            }
        }

        if !textParts.isEmpty {
            blocks.insert([
                "type": "text",
                "text": textParts.joined(separator: "\n")
            ], at: 0)
        }

        Task {
            do {
                _ = try await client.prompt(sessionId: sessionId, contentBlocks: blocks)
                isGenerating = false
                markLastAssistantFinished()
                if !queuedPrompts.isEmpty {
                    drainNextQueuedPromptIfNeeded()
                } else if pendingAskQuestion != nil {
                    hasPendingPermission = true
                } else {
                    hasUnreadCompletion = true
                    onBackgroundEvent?("Antigravity 已完成回复", currentTitle)
                }
                await refreshSessions()
            } catch {
                isGenerating = false
                markLastAssistantFinished()
                appendSystemNote("执行中断：\(error.localizedDescription)")
            }
        }
    }

    func cancelCurrentTurn() {
        guard let sessionId = currentSessionId, isGenerating else { return }
        client.cancel(sessionId: sessionId)
        isGenerating = false
        markLastAssistantFinished()
    }

    private func markLastAssistantFinished() {
        if let lastIdx = messages.indices.last, messages[lastIdx].role == .assistant {
            messages[lastIdx].finishedAt = Date()
        }
    }

    func setConfigOption(configId: String, value: String) {
        guard let sessionId = currentSessionId else { return }
        if let idx = configOptions.firstIndex(where: { $0.id == configId }) {
            configOptions[idx].currentValue = value
        }
        Task {
            do {
                let res = try await client.setConfigOption(sessionId: sessionId, configId: configId, value: value)
                if let opts = res["configOptions"] as? [[String: Any]] {
                    parseConfigOptions(opts)
                }
            } catch {
                // Fallback for mode
                if configId == "mode" {
                    _ = try? await client.setMode(sessionId: sessionId, modeId: value)
                }
            }
        }
    }

    func respondToPermission(_ permission: PendingPermission, optionId: String?) {
        client.respondToPermission(requestId: permission.requestId, optionId: optionId)
        pendingPermissions.removeAll { $0.requestId == permission.requestId }
        hasPendingPermission = !pendingPermissions.isEmpty
    }

    // MARK: - Attachments Helpers

    func addFilesFromPicker() {
        isPresentingModal = true
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "添加附件"

        let response = panel.runModal()
        isPresentingModal = false

        if response == .OK {
            for url in panel.urls {
                addAttachment(url: url)
            }
        }
    }

    func addAttachment(url: URL) {
        if let type = UTType(filenameExtension: url.pathExtension),
           type.conforms(to: .image),
           let data = try? Data(contentsOf: url),
           let img = NSImage(data: data) {
            let mime = type.preferredMIMEType ?? "image/png"
            attachments.append(AttachmentItem(name: url.lastPathComponent, kind: .image(data: data, mimeType: mime, thumbnail: img)))
        } else {
            attachments.append(AttachmentItem(name: url.lastPathComponent, kind: .file(url: url)))
        }
    }

    func pasteFromClipboardIfAvailable() -> Bool {
        let pb = NSPasteboard.general

        // 1. Check local file URLs first (Finder Cmd+C puts both fileURL and file icon NSImage on pasteboard)
        if let urls = pb.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty {
            for url in urls {
                addAttachment(url: url)
            }
            return true
        }

        if let urlString = pb.string(forType: .fileURL),
           let url = URL(string: urlString),
           url.isFileURL {
            addAttachment(url: url)
            return true
        }

        // 2. Fallback to clipboard image (e.g., screenshots)
        if let img = NSImage(pasteboard: pb),
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let pngData = rep.representation(using: .png, properties: [:]) {
            let name = "截图-\(Int(Date().timeIntervalSince1970) % 10000).png"
            attachments.append(AttachmentItem(name: name, kind: .image(data: pngData, mimeType: "image/png", thumbnail: img)))
            return true
        }
        return false
    }

    func removeAttachment(id: UUID) {
        attachments.removeAll { $0.id == id }
    }

    func listWorkspaceFiles(matching query: String) -> [String] {
        guard let cwd = currentCwd else { return [] }
        let rootURL = URL(fileURLWithPath: cwd)
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        let lower = query.lowercased()
        var results: [String] = []
        var visited = 0
        for case let fileURL as URL in enumerator {
            visited += 1
            if visited > 400 { break }
            let rel = fileURL.path.replacingOccurrences(of: cwd + "/", with: "")
            if rel.hasPrefix(".git") || rel.hasPrefix("node_modules") || rel.hasPrefix(".build") {
                enumerator.skipDescendants()
                continue
            }
            if lower.isEmpty || rel.lowercased().contains(lower) {
                results.append(rel)
                if results.count >= 12 { break }
            }
        }
        return results
    }

    // MARK: - Open in Antigravity Desktop

    func openInAntigravityDesktop() {
        if let sid = currentSessionId,
           let deepLink = URL(string: "antigravity://conversation/\(sid)") {
            NSWorkspace.shared.open(deepLink)
        }
        let appURL = URL(fileURLWithPath: "/Applications/Antigravity.app")
        if FileManager.default.fileExists(atPath: appURL.path) {
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    // MARK: - ACP Callbacks & Streaming Updates

    private func wireClientCallbacks() {
        client.onSessionUpdate = { [weak self] sessionId, update in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.handleSessionUpdate(sessionId: sessionId, update: update)
                }
            }
        }

        client.onPermissionRequest = { [weak self] requestId, params in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.handlePermissionRequest(requestId: requestId, params: params)
                }
            }
        }

        client.onProcessTerminated = { [weak self] status, stderrTail in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isConnected = false
                    self.isGenerating = false
                    self.isLoadingSession = false
                    if status != 0 && !stderrTail.isEmpty {
                        self.connectionError = "Antigravity 后台进程退出（code \(status)）"
                    }
                }
            }
        }
    }

    private func applySessionMetadata(_ res: [String: Any]) {
        if let opts = res["configOptions"] as? [[String: Any]] {
            parseConfigOptions(opts)
        } else {
            // Fallback: build from models/modes if configOptions absent
            var fallback: [ConfigOptionGroup] = []
            if let modes = res["modes"] as? [String: Any],
               let current = modes["currentModeId"] as? String,
               let avail = modes["availableModes"] as? [[String: Any]] {
                let choices = avail.compactMap { m -> ConfigOptionChoice? in
                    guard let id = m["id"] as? String, let name = m["name"] as? String else { return nil }
                    return ConfigOptionChoice(value: id, name: name, description: m["description"] as? String)
                }
                fallback.append(ConfigOptionGroup(id: "mode", name: "Mode", category: "mode", currentValue: current, options: choices))
            }
            if !fallback.isEmpty {
                configOptions = fallback
            }
        }
    }

    private func parseConfigOptions(_ raw: [[String: Any]]) {
        var groups: [ConfigOptionGroup] = []
        for item in raw {
            guard let id = item["id"] as? String,
                  let name = item["name"] as? String,
                  let currentValue = item["currentValue"] as? String,
                  let optionsRaw = item["options"] as? [[String: Any]] else { continue }
            let category = item["category"] as? String ?? id
            let choices: [ConfigOptionChoice] = optionsRaw.compactMap { opt in
                guard let val = opt["value"] as? String, let label = opt["name"] as? String else { return nil }
                return ConfigOptionChoice(value: val, name: label, description: opt["description"] as? String)
            }
            groups.append(ConfigOptionGroup(id: id, name: name, category: category, currentValue: currentValue, options: choices))
        }
        if !groups.isEmpty {
            configOptions = groups
        }
    }

    private func handleSessionUpdate(sessionId: String, update: [String: Any]) {
        guard sessionId == currentSessionId else { return }
        guard let kind = update["sessionUpdate"] as? String else { return }

        switch kind {
        case "user_message_chunk":
            let text = extractText(from: update["content"])
            guard !text.isEmpty else { return }
            if let last = messages.last, last.role == .user {
                messages[messages.count - 1].text += text
            } else {
                // Split leading /command if present on replayed user message
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("/") {
                    let parts = trimmed.dropFirst().split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
                    if let first = parts.first, !first.isEmpty {
                        let cmd = String(first)
                        let rest = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
                        messages.append(ChatMessage(role: .user, text: rest, slashCommandName: cmd))
                        return
                    }
                }
                messages.append(ChatMessage(role: .user, text: text))
            }

        case "agent_message_chunk":
            let text = extractText(from: update["content"])
            guard !text.isEmpty else { return }
            ensureTrailingAssistantMessage()
            messages[messages.count - 1].text += text

        case "agent_thought_chunk":
            let text = extractText(from: update["content"])
            guard !text.isEmpty else { return }
            ensureTrailingAssistantMessage()
            messages[messages.count - 1].thought += text

        case "tool_call":
            ensureTrailingAssistantMessage()
            let callId = update["toolCallId"] as? String ?? UUID().uuidString
            let toolName = update["name"] as? String ?? ""
            let title = (update["title"] as? String).flatMap({ $0.isEmpty ? nil : $0 })
                ?? (toolName.isEmpty ? "工具调用" : toolName)
            let toolKind = update["kind"] as? String ?? "other"
            let status = update["status"] as? String ?? "in_progress"
            let inputSummary = summarizeJSON(update["rawInput"] ?? update["args"])
            let item = ToolCallItem(
                id: callId,
                title: title,
                kind: toolKind,
                status: status,
                inputSummary: inputSummary,
                outputSummary: ""
            )
            upsertToolCall(item)
            maybeCaptureAskQuestion(callId: callId, toolName: toolName, status: status, update: update)

        case "tool_call_update":
            ensureTrailingAssistantMessage()
            let callId = update["toolCallId"] as? String ?? ""
            guard !callId.isEmpty else { return }
            let toolName = update["name"] as? String ?? ""
            let status = update["status"] as? String ?? ""
            let idx = messages.count - 1
            if let tIdx = messages[idx].toolCalls.firstIndex(where: { $0.id == callId }) {
                if let title = update["title"] as? String, !title.isEmpty {
                    messages[idx].toolCalls[tIdx].title = title
                }
                if !status.isEmpty {
                    messages[idx].toolCalls[tIdx].status = status
                }
                let out = summarizeToolOutput(update)
                if !out.isEmpty {
                    messages[idx].toolCalls[tIdx].outputSummary = out
                }
            } else {
                let item = ToolCallItem(
                    id: callId,
                    title: update["title"] as? String ?? (toolName.isEmpty ? "工具调用" : toolName),
                    kind: update["kind"] as? String ?? "other",
                    status: status.isEmpty ? "in_progress" : status,
                    inputSummary: summarizeJSON(update["rawInput"] ?? update["args"]),
                    outputSummary: summarizeToolOutput(update)
                )
                messages[idx].toolCalls.append(item)
            }
            maybeCaptureAskQuestion(callId: callId, toolName: toolName, status: status, update: update)

        case "available_commands_update":
            if let cmds = update["availableCommands"] as? [[String: Any]] {
                slashCommands = cmds.compactMap { c in
                    guard let name = c["name"] as? String else { return nil }
                    return SlashCommandItem(name: name, description: c["description"] as? String ?? "")
                }
            }

        case "config_option_update":
            if let opts = update["configOptions"] as? [[String: Any]] {
                parseConfigOptions(opts)
            }

        case "current_mode_update":
            if let modeId = update["currentModeId"] as? String,
               let idx = configOptions.firstIndex(where: { $0.id == "mode" }) {
                configOptions[idx].currentValue = modeId
            }

        default:
            break
        }
    }

    private func handlePermissionRequest(requestId: Int, params: [String: Any]) {
        let sessionId = params["sessionId"] as? String ?? (currentSessionId ?? "")
        let toolCall = params["toolCall"] as? [String: Any] ?? [:]
        let toolCallId = toolCall["toolCallId"] as? String ?? UUID().uuidString
        let title = toolCall["title"] as? String ?? "Agent 请求执行操作"
        let detail = summarizeJSON(toolCall["rawInput"])

        let rawOpts = params["options"] as? [[String: Any]] ?? []
        let options: [PermissionOption] = rawOpts.compactMap { o in
            guard let id = o["optionId"] as? String, let name = o["name"] as? String else { return nil }
            let kind = o["kind"] as? String ?? "allow_once"
            return PermissionOption(id: id, name: name, kind: kind)
        }

        let perm = PendingPermission(
            requestId: requestId,
            sessionId: sessionId,
            toolCallId: toolCallId,
            title: title,
            detail: detail,
            options: options
        )
        pendingPermissions.append(perm)
        hasPendingPermission = true
        onBackgroundEvent?("需要你的权限审批", title)
    }

    private func maybeCaptureAskQuestion(callId: String, toolName: String, status: String, update: [String: Any]) {
        guard !isLoadingSession else { return }
        let title = (update["title"] as? String ?? "").lowercased()
        let isAskQuestion = toolName == "ask_question" || title.contains("ask_question")
        guard isAskQuestion else { return }

        if status == "completed" || status == "failed" {
            if pendingAskQuestion?.id == callId {
                pendingAskQuestion = nil
                hasPendingPermission = !pendingPermissions.isEmpty
            }
            return
        }

        let inputDict = (update["rawInput"] as? [String: Any]) ?? (update["args"] as? [String: Any])
        guard let rawQuestions = inputDict?["questions"] as? [[String: Any]], !rawQuestions.isEmpty else {
            return
        }

        var items: [AskQuestionItem] = []
        for (idx, q) in rawQuestions.enumerated() {
            guard let qText = q["question"] as? String else { continue }
            let opts = q["options"] as? [String] ?? []
            let multi = q["is_multi_select"] as? Bool ?? false
            items.append(AskQuestionItem(id: idx, question: qText, options: opts, isMultiSelect: multi))
        }
        guard !items.isEmpty else { return }

        let isNew = pendingAskQuestion?.id != callId
        pendingAskQuestion = PendingAskQuestion(id: callId, questions: items)
        hasPendingPermission = true
        if isNew {
            onBackgroundEvent?("Antigravity 向你提问", items[0].question)
        }
    }

    private func ensureTrailingAssistantMessage() {
        if messages.last?.role != .assistant {
            messages.append(ChatMessage(role: .assistant))
        }
    }

    private func upsertToolCall(_ item: ToolCallItem) {
        let idx = messages.count - 1
        if let existingIdx = messages[idx].toolCalls.firstIndex(where: { $0.id == item.id }) {
            messages[idx].toolCalls[existingIdx] = item
        } else {
            messages[idx].toolCalls.append(item)
        }
    }

    private func appendSystemNote(_ text: String) {
        messages.append(ChatMessage(role: .system, text: text))
    }

    private func extractText(from content: Any?) -> String {
        if let dict = content as? [String: Any] {
            if let text = dict["text"] as? String { return text }
        } else if let arr = content as? [[String: Any]] {
            return arr.compactMap { $0["text"] as? String }.joined()
        }
        return ""
    }

    private func summarizeToolOutput(_ update: [String: Any]) -> String {
        if let contentArr = update["content"] as? [[String: Any]] {
            let texts = contentArr.compactMap { item -> String? in
                if let inner = item["content"] as? [String: Any], let t = inner["text"] as? String {
                    return t
                }
                return item["text"] as? String
            }
            if !texts.isEmpty {
                return String(texts.joined(separator: "\n").prefix(1500))
            }
        }
        return summarizeJSON(update["rawOutput"])
    }

    private func summarizeJSON(_ value: Any?) -> String {
        guard let value else { return "" }
        if let str = value as? String { return String(str.prefix(1000)) }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted]),
           let str = String(data: data, encoding: .utf8) {
            return String(str.prefix(1200))
        }
        return ""
    }
}
