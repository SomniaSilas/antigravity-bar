import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ChatView: View {
    @ObservedObject var appState: AppState
    @State private var isDropTargeted = false
    @State private var atFiles: [String] = []
    @State private var selectedCompletionIndex: Int = 0
    @State private var completionDismissedForInput: String? = nil
    @State private var composerHeight: CGFloat = 34
    @State private var isPinnedToBottom: Bool = true

    private var slashQuery: String? {
        guard appState.activeSlashCommand == nil else { return nil }
        guard completionDismissedForInput != appState.inputText else { return nil }
        let t = appState.inputText
        guard t.hasPrefix("/"), !t.contains(" "), !t.contains("\n") else { return nil }
        return String(t.dropFirst())
    }

    private var atQuery: String? {
        guard completionDismissedForInput != appState.inputText else { return nil }
        guard let lastAt = appState.inputText.lastIndex(of: "@") else { return nil }
        let after = String(appState.inputText[appState.inputText.index(after: lastAt)...])
        if after.contains(" ") || after.contains("\n") { return nil }
        if lastAt != appState.inputText.startIndex {
            let before = appState.inputText[appState.inputText.index(before: lastAt)]
            if !before.isWhitespace { return nil }
        }
        return after
    }

    private var filteredSlashCommands: [SlashCommandItem] {
        guard let q = slashQuery else { return [] }
        if q.isEmpty { return Array(appState.slashCommands.prefix(8)) }
        let lower = q.lowercased()
        return appState.slashCommands
            .filter { $0.name.lowercased().contains(lower) || $0.description.lowercased().contains(lower) }
            .sorted { a, b in
                let aPrefix = a.name.lowercased().hasPrefix(lower)
                let bPrefix = b.name.lowercased().hasPrefix(lower)
                if aPrefix != bPrefix { return aPrefix }
                return a.name < b.name
            }
            .prefix(8)
            .map { $0 }
    }

    private var activeCompletionCount: Int {
        if !filteredSlashCommands.isEmpty { return filteredSlashCommands.count }
        if atQuery != nil && !atFiles.isEmpty { return atFiles.count }
        return 0
    }

    var body: some View {
        VStack(spacing: 0) {
            // Message stream, loading state, or welcome state
            if appState.isLoadingSession && appState.messages.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在加载历史对话...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if appState.messages.isEmpty {
                emptyChatWelcome
            } else {
                messageStream
            }

            // Interactive AskQuestion card (for /grill-me and multi-choice prompts)
            if let askQ = appState.pendingAskQuestion, !appState.isGenerating {
                Divider().opacity(0.4)
                AskQuestionCardView(pending: askQ) { answer in
                    appState.submitAskQuestionAnswer(answer)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.07))
            }

            // Sticky interactive permission approval cards
            if !appState.pendingPermissions.isEmpty {
                Divider().opacity(0.4)
                VStack(spacing: 8) {
                    ForEach(appState.pendingPermissions) { perm in
                        PermissionCardView(permission: perm) { optionId in
                            appState.respondToPermission(perm, optionId: optionId)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.08))
            }

            // Autocomplete popups (/ slash commands or @ workspace files)
            if !filteredSlashCommands.isEmpty {
                slashCompletionBar
            } else if atQuery != nil && !atFiles.isEmpty {
                atCompletionBar
            }

            Divider().opacity(0.35)

            // Bottom composer
            composerArea
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.accentColor, lineWidth: isDropTargeted ? 2 : 0)
                .padding(6)
                .allowsHitTesting(false)
        )
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .onChange(of: appState.inputText) { _, newValue in
            if completionDismissedForInput != nil && completionDismissedForInput != newValue {
                completionDismissedForInput = nil
            }
            if let q = atQuery {
                atFiles = appState.listWorkspaceFiles(matching: q)
            } else if !atFiles.isEmpty {
                atFiles = []
            }
            selectedCompletionIndex = 0
            syncCompletionVisibility()
        }
        .onChange(of: appState.activeSlashCommand) { _, _ in
            selectedCompletionIndex = 0
            syncCompletionVisibility()
        }
        .onChange(of: appState.completionDismissTick) { _, _ in
            completionDismissedForInput = appState.inputText
            syncCompletionVisibility()
        }
        .onAppear {
            appState.requestComposerFocus()
        }
    }

    private func syncCompletionVisibility() {
        let visible = activeCompletionCount > 0
        if appState.isCompletionPopupVisible != visible {
            appState.isCompletionPopupVisible = visible
        }
    }

    private func moveCompletionSelection(delta: Int) {
        let count = activeCompletionCount
        guard count > 0 else { return }
        selectedCompletionIndex = (selectedCompletionIndex + delta + count) % count
    }

    private func acceptSelectedCompletion() -> Bool {
        if !filteredSlashCommands.isEmpty {
            let idx = min(max(0, selectedCompletionIndex), filteredSlashCommands.count - 1)
            selectSlashCommand(filteredSlashCommands[idx])
            return true
        }
        if atQuery != nil && !atFiles.isEmpty {
            let idx = min(max(0, selectedCompletionIndex), atFiles.count - 1)
            insertAtMention(atFiles[idx])
            return true
        }
        return false
    }

    private func selectSlashCommand(_ cmd: SlashCommandItem) {
        appState.activeSlashCommand = cmd
        appState.inputText = ""
        selectedCompletionIndex = 0
        syncCompletionVisibility()
        appState.requestComposerFocus()
    }

    // MARK: - Welcome State

    private var emptyChatWelcome: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "sparkles")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(Color.accentColor)

            VStack(spacing: 4) {
                Text("想在这个项目里做什么？")
                    .font(.system(size: 16, weight: .semibold))
                if let cwd = appState.currentCwd {
                    Text(cwd)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 24)
                }
            }

            VStack(spacing: 7) {
                starterChip("梳理这个项目的目录结构与核心入口")
                starterChip("检查最近改动的 git diff 并做代码审查")
                starterChip("帮我排查一个 Bug 或写一段脚本")
            }
            .padding(.top, 4)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 16)
    }

    private func starterChip(_ prompt: String) -> some View {
        Button {
            appState.inputText = prompt
            appState.sendCurrentPrompt()
        } label: {
            HStack {
                Text(prompt)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.055))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.09), lineWidth: 0.6)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Message Stream with Smart Auto-Scroll

    private var messageStream: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(appState.messages) { msg in
                            MessageRowView(
                                message: msg,
                                isGenerating: appState.isGenerating && msg.id == appState.messages.last?.id
                            )
                            .id(msg.id)
                        }
                        // Bottom visibility sentinel for smart auto-scroll
                        Color.clear
                            .frame(height: 6)
                            .id("bottom_anchor")
                            .onAppear { isPinnedToBottom = true }
                            .onDisappear { isPinnedToBottom = false }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .onAppear {
                    DispatchQueue.main.async {
                        proxy.scrollTo("bottom_anchor", anchor: .bottom)
                    }
                }
                .onChange(of: appState.isLoadingSession) { _, loading in
                    if !loading {
                        isPinnedToBottom = true
                        DispatchQueue.main.async {
                            proxy.scrollTo("bottom_anchor", anchor: .bottom)
                        }
                    }
                }
                .onChange(of: appState.messages.count) { _, _ in
                    if isPinnedToBottom || appState.isLoadingSession {
                        DispatchQueue.main.async {
                            proxy.scrollTo("bottom_anchor", anchor: .bottom)
                        }
                    }
                }
                .onChange(of: appState.messages.last?.text) { _, _ in
                    if isPinnedToBottom {
                        proxy.scrollTo("bottom_anchor", anchor: .bottom)
                    }
                }
                .onChange(of: appState.messages.last?.thought) { _, _ in
                    if isPinnedToBottom {
                        proxy.scrollTo("bottom_anchor", anchor: .bottom)
                    }
                }
                .onChange(of: appState.messages.last?.toolCalls.count) { _, _ in
                    if isPinnedToBottom {
                        proxy.scrollTo("bottom_anchor", anchor: .bottom)
                    }
                }

                // Floating "Scroll to bottom" button when scrolled up
                if !isPinnedToBottom {
                    Button {
                        isPinnedToBottom = true
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo("bottom_anchor", anchor: .bottom)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 10, weight: .bold))
                            Text("回到底部")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(Color.primary.opacity(0.16), lineWidth: 0.7)
                        )
                        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 14)
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
        }
    }

    // MARK: - Autocomplete Bars

    private var slashCompletionBar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(filteredSlashCommands.enumerated()), id: \.element.id) { idx, cmd in
                let isSelected = idx == min(selectedCompletionIndex, filteredSlashCommands.count - 1)
                Button {
                    selectSlashCommand(cmd)
                } label: {
                    HStack(spacing: 8) {
                        Text("/\(cmd.name)")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                        Text(cmd.description)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        if isSelected {
                            Text("Tab")
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.accentColor.opacity(0.16))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.05))
    }

    private var atCompletionBar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(atFiles.enumerated()), id: \.element) { idx, relPath in
                let isSelected = idx == min(selectedCompletionIndex, atFiles.count - 1)
                Button {
                    insertAtMention(relPath)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 11))
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        Text(relPath)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.85))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        if isSelected {
                            Text("Tab")
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.accentColor.opacity(0.16))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.05))
    }

    private func insertAtMention(_ relPath: String) {
        if let lastAt = appState.inputText.lastIndex(of: "@") {
            let prefix = String(appState.inputText[..<lastAt])
            appState.inputText = "\(prefix)@\(relPath) "
        }
        atFiles = []
        selectedCompletionIndex = 0
        syncCompletionVisibility()
        appState.requestComposerFocus()
    }

    // MARK: - Composer

    private var composerArea: some View {
        VStack(spacing: 7) {
            // Queued messages strip (sent while Agent is running)
            if !appState.queuedPrompts.isEmpty {
                VStack(spacing: 4) {
                    ForEach(appState.queuedPrompts) { item in
                        HStack(spacing: 6) {
                            Image(systemName: "clock.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                            Text("待发送：\(item.preview)")
                                .font(.system(size: 11))
                                .foregroundStyle(.primary.opacity(0.9))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Button("立即插队") {
                                appState.sendQueuedPromptNow(id: item.id)
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14))
                            .clipShape(Capsule())

                            Button {
                                appState.removeQueuedPrompt(id: item.id)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("取消此排队消息")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color.orange.opacity(0.28), lineWidth: 0.6)
                        )
                    }
                }
            }

            // Attachments preview strip
            if !appState.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(appState.attachments) { att in
                            HStack(spacing: 5) {
                                switch att.kind {
                                case .image(_, _, let thumb):
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 20, height: 20)
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                case .file:
                                    Image(systemName: "doc")
                                        .font(.system(size: 11))
                                }
                                Text(att.name)
                                    .font(.system(size: 11))
                                    .lineLimit(1)
                                Button {
                                    appState.removeAttachment(id: att.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.07))
                            .clipShape(Capsule())
                        }
                    }
                }
            }

            // Input container with active slash-command pill + adaptive height NSTextView
            VStack(alignment: .leading, spacing: 4) {
                if let activeCmd = appState.activeSlashCommand {
                    HStack(spacing: 5) {
                        Image(systemName: "command")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("/\(activeCmd.name)")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        Button {
                            appState.activeSlashCommand = nil
                            appState.requestComposerFocus()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .opacity(0.75)
                        }
                        .buttonStyle(.plain)
                        .help("移除此斜杠命令（空文本按退格也可删除）")
                    }
                    .foregroundStyle(Color.indigo)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.indigo.opacity(0.18))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(Color.indigo.opacity(0.4), lineWidth: 0.7)
                    )
                    .padding(.leading, 4)
                    .padding(.top, 4)
                }

                ComposerTextEditor(
                    text: $appState.inputText,
                    measuredHeight: $composerHeight,
                    focusTick: appState.focusComposerTick,
                    placeholder: appState.activeSlashCommand != nil
                        ? "继续输入 /\(appState.activeSlashCommand!.name) 的具体内容..."
                        : (appState.isGenerating
                            ? "任务运行中，可直接发消息加入待发队列..."
                            : "输入消息，/ 快捷指令，@ 引用文件，⌘V 粘贴文件或截图..."),
                    hasActiveCompletion: { activeCompletionCount > 0 },
                    hasActiveSlashChip: { appState.activeSlashCommand != nil },
                    onCompletionMove: { delta in moveCompletionSelection(delta: delta) },
                    onCompletionAccept: { acceptSelectedCompletion() },
                    onRemoveSlashChip: {
                        appState.activeSlashCommand = nil
                    },
                    onSubmit: {
                        appState.sendCurrentPrompt()
                    },
                    onPasteAttachment: {
                        appState.pasteFromClipboardIfAvailable()
                    }
                )
                .frame(height: min(max(composerHeight, 34), 120))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(
                        appState.activeSlashCommand != nil
                        ? Color.indigo.opacity(0.45)
                        : Color.primary.opacity(0.12),
                        lineWidth: appState.activeSlashCommand != nil ? 1.0 : 0.6
                    )
            )

            // Bottom controls: attach + colored pill config pickers (zero dropdown arrows) + send/stop
            HStack(spacing: 6) {
                Button {
                    appState.addFilesFromPicker()
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 16))
                        .foregroundStyle(.primary.opacity(0.75))
                }
                .buttonStyle(.plain)
                .help("添加文件或图片附件（也支持拖拽与 ⌘V 粘贴本机文件/截图）")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(appState.configOptions) { group in
                            Menu {
                                ForEach(group.options) { choice in
                                    Button {
                                        appState.setConfigOption(configId: group.id, value: choice.value)
                                    } label: {
                                        HStack {
                                            Text(choice.name)
                                            if choice.value == group.currentValue {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                }
                            } label: {
                                Text(shortConfigLabel(group))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.primary.opacity(0.92))
                                    .lineLimit(1)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(configPillTint(group).opacity(0.22))
                                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .stroke(configPillTint(group).opacity(0.35), lineWidth: 0.6)
                                    )
                            }
                            .buttonStyle(.plain)
                            .menuIndicator(.hidden)
                            .fixedSize()
                        }
                    }
                }

                Spacer(minLength: 4)

                if appState.isGenerating {
                    Button {
                        appState.cancelCurrentTurn()
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 19))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                    .help("停止当前生成")
                }

                Button {
                    appState.sendCurrentPrompt()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(canSend ? (appState.isGenerating ? Color.orange : Color.accentColor) : Color.secondary.opacity(0.4))
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .help(appState.isGenerating ? "加入待发队列 (Enter)" : "发送 (Enter)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.03))
    }

    private var canSend: Bool {
        !appState.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || appState.activeSlashCommand != nil
            || !appState.attachments.isEmpty
    }

    private func shortConfigLabel(_ group: ConfigOptionGroup) -> String {
        let name = group.currentChoiceName
        if group.id == "thought_level" {
            return "思考: \(name)"
        }
        return name
    }

    private func configPillTint(_ group: ConfigOptionGroup) -> Color {
        switch group.id {
        case "model": return .blue
        case "thought_level": return .purple
        case "mode": return .teal
        default: return .accentColor
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let data = item as? Data,
                       let url = URL(dataRepresentation: data, relativeTo: nil) {
                        Task { @MainActor in
                            appState.addAttachment(url: url)
                        }
                    }
                }
            }
        }
        return handled
    }
}

// MARK: - Interactive AskQuestion Card (for /grill-me & multi-choice prompts)

private struct AskQuestionCardView: View {
    let pending: PendingAskQuestion
    let onSubmit: (String) -> Void

    @State private var selections: [Int: Set<Int>] = [:]
    @State private var customText: String = ""

    private var isSingleSimpleQuestion: Bool {
        pending.questions.count == 1 && !pending.questions[0].isMultiSelect
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.circle.fill")
                    .foregroundStyle(Color.accentColor)
                    .font(.system(size: 13))
                Text(pending.questions.count > 1 ? "请选择以下问题的回答" : (pending.questions.first?.isMultiSelect == true ? "请选择（可多选）" : "请点击选择一个选项"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Spacer()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(pending.questions) { q in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(q.question)
                                .font(.system(size: 12.5, weight: .medium))
                                .fixedSize(horizontal: false, vertical: true)

                            VStack(spacing: 5) {
                                ForEach(Array(q.options.enumerated()), id: \.offset) { idx, opt in
                                    let isSelected = selections[q.id]?.contains(idx) ?? false
                                    Button {
                                        handleOptionTap(question: q, optionIndex: idx, optionText: opt)
                                    } label: {
                                        HStack(alignment: .top, spacing: 8) {
                                            ZStack {
                                                RoundedRectangle(cornerRadius: q.isMultiSelect ? 4 : 9, style: .continuous)
                                                    .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.08))
                                                    .frame(width: 18, height: 18)
                                                if isSelected {
                                                    Image(systemName: "checkmark")
                                                        .font(.system(size: 10, weight: .bold))
                                                        .foregroundStyle(.white)
                                                } else {
                                                    Text("\(idx + 1)")
                                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                            .padding(.top, 1)

                                            Text(opt)
                                                .font(.system(size: 12))
                                                .foregroundStyle(.primary)
                                                .multilineTextAlignment(.leading)
                                                .fixedSize(horizontal: false, vertical: true)

                                            Spacer(minLength: 0)
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 7)
                                        .background(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.045))
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .stroke(
                                                    isSelected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.09),
                                                    lineWidth: isSelected ? 1 : 0.6
                                                )
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 240)

            // Custom answer row + submit button for multi-select / multi-question
            HStack(spacing: 6) {
                TextField("或输入其他自定义回答...", text: $customText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .onSubmit {
                        submitCollectedAnswers()
                    }

                if !isSingleSimpleQuestion || !customText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button(submitButtonTitle) {
                        submitCollectedAnswers()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canSubmitCollected)
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.accentColor.opacity(0.35), lineWidth: 0.9)
        )
    }

    private var canSubmitCollected: Bool {
        let hasSelection = selections.values.contains { !$0.isEmpty }
        let hasCustom = !customText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasSelection || hasCustom
    }

    private var submitButtonTitle: String {
        let count = selections.values.reduce(0) { $0 + $1.count }
        if count > 0 {
            return "提交 (\(count))"
        }
        return "发送"
    }

    private func handleOptionTap(question: AskQuestionItem, optionIndex: Int, optionText: String) {
        if isSingleSimpleQuestion {
            // Single question, single select -> click immediately submits!
            onSubmit(optionText)
            return
        }
        var set = selections[question.id] ?? []
        if question.isMultiSelect {
            if set.contains(optionIndex) {
                set.remove(optionIndex)
            } else {
                set.insert(optionIndex)
            }
        } else {
            set = [optionIndex]
        }
        selections[question.id] = set
    }

    private func submitCollectedAnswers() {
        var parts: [String] = []
        for q in pending.questions {
            if let set = selections[q.id], !set.isEmpty {
                let chosen = set.sorted().compactMap { idx -> String? in
                    guard idx < q.options.count else { return nil }
                    return q.options[idx]
                }
                if pending.questions.count > 1 {
                    parts.append("Q\(q.id + 1): \(chosen.joined(separator: "; "))")
                } else {
                    parts.append(chosen.joined(separator: ", "))
                }
            }
        }
        let custom = customText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            parts.append(custom)
        }
        guard !parts.isEmpty else { return }
        onSubmit(parts.joined(separator: "\n"))
    }
}

// MARK: - Message Row

private struct MessageRowView: View {
    let message: ChatMessage
    let isGenerating: Bool
    @State private var copiedReply = false

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 36)
                VStack(alignment: .trailing, spacing: 5) {
                    if !message.attachmentNames.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(message.attachmentNames, id: \.self) { name in
                                Label(name, systemImage: "paperclip")
                                    .font(.system(size: 10.5))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.08))
                                    .clipShape(Capsule())
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        if let cmd = message.slashCommandName, !cmd.isEmpty {
                            HStack(spacing: 4) {
                                Image(systemName: "command")
                                    .font(.system(size: 9, weight: .bold))
                                Text("/\(cmd)")
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            }
                            .foregroundStyle(Color.indigo)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Color.indigo.opacity(0.2))
                            .clipShape(Capsule())
                        }

                        if !message.text.isEmpty {
                            Text(highlightedUserAttributedString(message.text))
                                .font(.system(size: 13))
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.18))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }

        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                // Unified agy-beautify style live thinking + steps card
                if !message.thought.isEmpty || !message.toolCalls.isEmpty || (isGenerating && message.text.isEmpty) {
                    ThinkingAndStepsCardView(
                        message: message,
                        isGenerating: isGenerating
                    )
                }

                // Assistant Markdown response + copy-full-reply action
                if !message.text.isEmpty {
                    MarkdownContentView(markdown: message.text)

                    if !isGenerating {
                        HStack(spacing: 10) {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(message.text, forType: .string)
                                copiedReply = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    copiedReply = false
                                }
                            } label: {
                                Label(copiedReply ? "已复制" : "复制回复", systemImage: copiedReply ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(copiedReply ? Color.green : Color.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.primary.opacity(0.05))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)

                            Spacer()
                        }
                        .padding(.top, 1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .system:
            Text(message.text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    /// Highlights `@file` mentions inside sent user bubbles.
    private func highlightedUserAttributedString(_ text: String) -> AttributedString {
        var attr = AttributedString(text)
        let nsText = text as NSString
        guard let regex = try? NSRegularExpression(pattern: "(?:^|\\s)(@[^\\s]+)", options: []) else {
            return attr
        }
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        for match in matches {
            let tokenNSRange = match.range(at: 1)
            if let swiftRange = Range(tokenNSRange, in: text),
               let lower = AttributedString.Index(swiftRange.lowerBound, within: attr),
               let upper = AttributedString.Index(swiftRange.upperBound, within: attr) {
                attr[lower..<upper].foregroundColor = .accentColor
                attr[lower..<upper].backgroundColor = Color.accentColor.opacity(0.18)
                attr[lower..<upper].font = .system(size: 12.5, weight: .medium, design: .monospaced)
            }
        }
        return attr
    }
}

// MARK: - Unified Live Thinking & Steps Card (agy-beautify style)

private struct ThinkingAndStepsCardView: View {
    let message: ChatMessage
    let isGenerating: Bool

    @State private var expandFullThought = false
    @State private var showStepDetails = false
    @State private var expandedToolIds: Set<String> = []

    private var activeToolCall: ToolCallItem? {
        message.toolCalls.last(where: { $0.status != "completed" && $0.status != "failed" })
    }

    private var headerActionText: String {
        if let active = activeToolCall {
            return "正在执行：\(active.title)"
        }
        if isGenerating {
            return message.thought.isEmpty ? "正在深度推理..." : "深度思考中..."
        }
        if !message.toolCalls.isEmpty {
            return "已完成 \(message.toolCalls.count) 个执行步骤"
        }
        return "思考过程"
    }

    private var thoughtPreview: String {
        let cleaned = message.thought
            .replacingOccurrences(of: "\n\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.count <= 220 { return cleaned }
        if isGenerating {
            return "…" + String(cleaned.suffix(210))
        }
        return String(cleaned.prefix(210)) + "…"
    }

    var body: some View {
        Group {
            if isGenerating {
                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    cardBody(now: context.date)
                }
            } else {
                cardBody(now: message.finishedAt ?? message.timestamp)
            }
        }
    }

    @ViewBuilder
    private func cardBody(now: Date) -> some View {
        let elapsed = Int(max(0, (message.finishedAt ?? now).timeIntervalSince(message.timestamp)))

            VStack(alignment: .leading, spacing: 9) {
                // Header row: status dot + current action + elapsed timer + heartbeat pill
                HStack(spacing: 6) {
                    Circle()
                        .fill(isGenerating ? Color.orange : Color.green)
                        .frame(width: 7, height: 7)

                    Image(systemName: activeToolCall != nil ? toolIconName(activeToolCall!.kind) : "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)

                    Text(headerActionText)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if elapsed > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "stopwatch")
                                .font(.system(size: 10))
                            Text(formatDuration(elapsed))
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        }
                        .foregroundStyle(.secondary)
                    }

                    // Status pill badge
                    HStack(spacing: 4) {
                        Circle()
                            .fill(isGenerating ? Color.orange : Color.green)
                            .frame(width: 5.5, height: 5.5)
                        Text(isGenerating ? (activeToolCall != nil ? "执行中" : "深度推理中") : "已完成")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(isGenerating ? Color.orange : Color.green)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background((isGenerating ? Color.orange : Color.green).opacity(0.14))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke((isGenerating ? Color.orange : Color.green).opacity(0.35), lineWidth: 0.6)
                    )
                }

                // Inner live thinking preview box
                if !message.thought.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "sparkle")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 20, height: 20)
                            .background(Color.accentColor.opacity(0.14))
                            .clipShape(Circle())
                            .overlay(
                                Circle()
                                    .stroke(Color.accentColor.opacity(0.3), lineWidth: 0.6)
                            )

                        Group {
                            if expandFullThought {
                                ScrollView {
                                    Text(message.thought)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.primary.opacity(0.88))
                                        .lineSpacing(2.5)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(maxHeight: 200)
                            } else {
                                Text(thoughtPreview)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.primary.opacity(0.85))
                                    .lineSpacing(2.5)
                                    .lineLimit(3)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
                    .background(Color.primary.opacity(0.045))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.primary.opacity(0.09), lineWidth: 0.6)
                    )
                }

                // Compact steps list
                if !message.toolCalls.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(message.toolCalls) { call in
                            let isCallExpanded = showStepDetails || expandedToolIds.contains(call.id)
                            VStack(alignment: .leading, spacing: 4) {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        if expandedToolIds.contains(call.id) {
                                            expandedToolIds.remove(call.id)
                                        } else {
                                            expandedToolIds.insert(call.id)
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        stepStatusIcon(call.status)
                                        Image(systemName: toolIconName(call.kind))
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                        Text(call.title)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(call.status == "failed" ? Color.red : Color.accentColor.opacity(0.92))
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if isCallExpanded && (!call.inputSummary.isEmpty || !call.outputSummary.isEmpty) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        if !call.inputSummary.isEmpty {
                                            Text(call.inputSummary)
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .textSelection(.enabled)
                                                .lineLimit(6)
                                        }
                                        if !call.outputSummary.isEmpty {
                                            Divider().opacity(0.3)
                                            Text(call.outputSummary)
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .textSelection(.enabled)
                                                .lineLimit(8)
                                        }
                                    }
                                    .padding(7)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.primary.opacity(0.04))
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .padding(.leading, 18)
                                }
                            }
                        }
                    }
                }

                // Footer action row
                if !message.thought.isEmpty || !message.toolCalls.isEmpty {
                    HStack(spacing: 12) {
                        Spacer()
                        if !message.thought.isEmpty {
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    expandFullThought.toggle()
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text(expandFullThought ? "收起思维链" : "展开完整思维链")
                                    Image(systemName: expandFullThought ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 8.5, weight: .semibold))
                                }
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.plain)
                        }

                        if !message.toolCalls.isEmpty {
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    showStepDetails.toggle()
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text(showStepDetails ? "收起步骤详情" : "查看步骤详情")
                                    Image(systemName: showStepDetails ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 8.5, weight: .semibold))
                                }
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.accentColor.opacity(0.85))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(11)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.accentColor.opacity(isGenerating ? 0.32 : 0.16), lineWidth: 0.8)
            )
    }

    @ViewBuilder
    private func stepStatusIcon(_ status: String) -> some View {
        switch status {
        case "completed":
            Image(systemName: "checkmark")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.green)
                .frame(width: 13)
        case "failed":
            Image(systemName: "xmark")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.red)
                .frame(width: 13)
        default:
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.75)
                .frame(width: 13, height: 13)
        }
    }

    private func toolIconName(_ kind: String) -> String {
        switch kind.lowercased() {
        case "read": return "book"
        case "edit", "write": return "pencil"
        case "execute", "command", "bash", "shell": return "terminal"
        case "search", "grep", "find": return "magnifyingglass"
        default: return "wrench"
        }
    }

    private func formatDuration(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds)s" }
        return "\(seconds / 60)m \(seconds % 60)s"
    }
}

// MARK: - Interactive Permission Approval Card

private struct PermissionCardView: View {
    let permission: PendingPermission
    let onRespond: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(.orange)
                    .font(.system(size: 13))
                Text(permission.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(2)
            }

            if !permission.detail.isEmpty {
                ScrollView {
                    Text(permission.detail)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 80)
                .padding(6)
                .background(Color.primary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            HStack(spacing: 6) {
                ForEach(permission.options) { opt in
                    let isPrimary = opt.kind.hasPrefix("allow")
                    let isReject = opt.kind.hasPrefix("reject")
                    if isPrimary {
                        Button(opt.name) {
                            onRespond(opt.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        Button(opt.name) {
                            onRespond(opt.id)
                        }
                        .buttonStyle(.bordered)
                        .tint(isReject ? .red : nil)
                        .controlSize(.small)
                    }
                }
                if permission.options.isEmpty {
                    Button("取消") {
                        onRespond(nil)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.orange.opacity(0.45), lineWidth: 1)
        )
    }
}

// MARK: - NSTextView-backed Composer (Tab/Arrows completion, @ highlighting, adaptive height, auto-focus)

private struct ComposerTextEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    let focusTick: Int
    let placeholder: String
    let hasActiveCompletion: () -> Bool
    let hasActiveSlashChip: () -> Bool
    let onCompletionMove: (Int) -> Void
    let onCompletionAccept: () -> Bool
    let onRemoveSlashChip: () -> Void
    let onSubmit: () -> Void
    let onPasteAttachment: () -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        let textView = InterceptingTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.textColor = NSColor.labelColor
        textView.insertionPointColor = NSColor.labelColor
        textView.textContainerInset = NSSize(width: 2, height: 7)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        applyCallbacks(to: textView)
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? InterceptingTextView else { return }
        context.coordinator.parent = self
        applyCallbacks(to: textView)

        if textView.string != text {
            textView.string = text
            textView.applyInlineHighlighting()
            textView.needsDisplay = true
            context.coordinator.recalculateHeight(for: textView)
        }

        if context.coordinator.lastFocusTick != focusTick {
            context.coordinator.lastFocusTick = focusTick
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }
    }

    private func applyCallbacks(to textView: InterceptingTextView) {
        textView.placeholderString = placeholder
        textView.hasActiveCompletion = hasActiveCompletion
        textView.hasActiveSlashChip = hasActiveSlashChip
        textView.onCompletionMove = onCompletionMove
        textView.onCompletionAccept = onCompletionAccept
        textView.onRemoveSlashChip = onRemoveSlashChip
        textView.onSubmit = onSubmit
        textView.onPasteAttachment = onPasteAttachment
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextEditor
        var lastFocusTick: Int = -1

        init(_ parent: ComposerTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? InterceptingTextView else { return }
            parent.text = tv.string
            tv.applyInlineHighlighting()
            tv.needsDisplay = true
            recalculateHeight(for: tv)
        }

        func recalculateHeight(for tv: NSTextView) {
            guard let layoutManager = tv.layoutManager,
                  let textContainer = tv.textContainer else { return }
            layoutManager.ensureLayout(for: textContainer)
            let used = layoutManager.usedRect(for: textContainer)
            let target = max(34, min(120, ceil(used.height + tv.textContainerInset.height * 2 + 2)))
            if abs(parent.measuredHeight - target) > 1 {
                DispatchQueue.main.async {
                    self.parent.measuredHeight = target
                }
            }
        }
    }
}

private final class InterceptingTextView: NSTextView {
    var placeholderString: String = ""
    var hasActiveCompletion: (() -> Bool)?
    var hasActiveSlashChip: (() -> Bool)?
    var onCompletionMove: ((Int) -> Void)?
    var onCompletionAccept: (() -> Bool)?
    var onRemoveSlashChip: (() -> Void)?
    var onSubmit: (() -> Void)?
    var onPasteAttachment: (() -> Bool)?

    private static let mentionRegex = try? NSRegularExpression(pattern: "(?:^|\\s)(@[^\\s]+)", options: [])

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderString.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.labelColor.withAlphaComponent(0.62)
            ]
            let inset = textContainerInset
            let rect = NSRect(
                x: inset.width + 5,
                y: inset.height,
                width: bounds.width - inset.width * 2 - 10,
                height: bounds.height - inset.height * 2
            )
            (placeholderString as NSString).draw(in: rect, withAttributes: attrs)
        }
    }

    func applyInlineHighlighting() {
        // Avoid altering attributes mid-IME composition
        guard !hasMarkedText(), let storage = textStorage else { return }
        let fullRange = NSRange(location: 0, length: storage.length)
        let baseFont = NSFont.systemFont(ofSize: 13)
        let mentionFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .medium)

        storage.beginEditing()
        storage.setAttributes([
            .font: baseFont,
            .foregroundColor: NSColor.labelColor
        ], range: fullRange)

        // Highlight leading /command if typed manually before chip conversion
        let nsStr = string as NSString
        if string.hasPrefix("/") {
            let spaceRange = nsStr.rangeOfCharacter(from: .whitespacesAndNewlines)
            let cmdLen = spaceRange.location == NSNotFound ? nsStr.length : spaceRange.location
            if cmdLen > 1 {
                let cmdRange = NSRange(location: 0, length: cmdLen)
                storage.addAttributes([
                    .font: mentionFont,
                    .foregroundColor: NSColor.systemIndigo,
                    .backgroundColor: NSColor.systemIndigo.withAlphaComponent(0.18)
                ], range: cmdRange)
            }
        }

        // Highlight @file mentions inline
        if let regex = Self.mentionRegex {
            let matches = regex.matches(in: string, range: fullRange)
            for match in matches {
                let range = match.range(at: 1)
                storage.addAttributes([
                    .font: mentionFont,
                    .foregroundColor: NSColor.controlAccentColor,
                    .backgroundColor: NSColor.controlAccentColor.withAlphaComponent(0.16)
                ], range: range)
            }
        }
        storage.endEditing()

        // Ensure typing after a highlighted token returns to normal text styling
        typingAttributes = [
            .font: baseFont,
            .foregroundColor: NSColor.labelColor
        ]
    }

    override func keyDown(with event: NSEvent) {
        let completionOpen = hasActiveCompletion?() ?? false

        if !hasMarkedText() {
            // Up / Down arrows navigate completion list
            if completionOpen && event.keyCode == 126 { // Up
                onCompletionMove?(-1)
                return
            }
            if completionOpen && event.keyCode == 125 { // Down
                onCompletionMove?(1)
                return
            }

            // Tab accepts highlighted completion item
            if completionOpen && event.keyCode == 48 { // Tab
                if onCompletionAccept?() == true {
                    return
                }
            }

            // Backspace when input is empty removes active slash command chip
            if event.keyCode == 51 && string.isEmpty && (hasActiveSlashChip?() ?? false) {
                onRemoveSlashChip?()
                return
            }

            // Enter: accept completion if open, otherwise send message (without Shift/Option)
            if event.keyCode == 36 || event.keyCode == 76 {
                let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if mods.isEmpty {
                    if completionOpen && (onCompletionAccept?() == true) {
                        return
                    }
                    onSubmit?()
                    return
                }
            }
        }

        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "v":
                paste(nil)
                return true
            case "c":
                copy(nil)
                return true
            case "x":
                cut(nil)
                return true
            case "a":
                selectAll(nil)
                return true
            case "z":
                undoManager?.undo()
                return true
            default:
                break
            }
        } else if mods == [.command, .shift],
                  event.charactersIgnoringModifiers?.lowercased() == "z" {
            undoManager?.redo()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func paste(_ sender: Any?) {
        if let onPasteAttachment, onPasteAttachment() {
            return
        }
        super.paste(sender)
    }
}
