import SwiftUI

struct SettingsPopoverView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var soundAlerts: SoundAlertManager

    init(appState: AppState) {
        self.appState = appState
        self.soundAlerts = appState.soundAlerts
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sectionCard("运行模式") {
                    Toggle(isOn: $appState.useDesktopSyncMode) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("桌面端实时同步模式（推荐）")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("复用 Antigravity 原生界面，与大窗口 100% 毫秒级双向同步；关闭后可回退为独立 agy CLI 轻量界面。")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                }

                sectionCard("通知提示音（始终播放）") {
                    Toggle(isOn: $soundAlerts.isEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("启用音频提示")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("大窗口或小窗出现 /grill-me 提问、权限审批或任务完成时播放提示音")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)

                    if soundAlerts.isEnabled {
                        Divider().opacity(0.35)
                        soundPickerRow(
                            title: "等待回答 / 审批",
                            subtitle: "/grill-me 提问或需要操作",
                            selection: $soundAlerts.needsInputSoundName,
                            customPath: soundAlerts.needsInputCustomPath,
                            kind: .needsInput
                        )

                        Divider().opacity(0.35)
                        soundPickerRow(
                            title: "任务执行完成",
                            subtitle: "对话回复结束时",
                            selection: $soundAlerts.completedSoundName,
                            customPath: soundAlerts.completedCustomPath,
                            kind: .completed
                        )
                    }
                }

                sectionCard("通用与快捷键") {
                    HStack {
                        Text("全局呼出快捷键")
                            .font(.system(size: 12.5))
                        Spacer()
                        Picker("", selection: $appState.hotKeyPresetId) {
                            ForEach(GlobalHotKey.Preset.all) { preset in
                                Text(preset.title).tag(preset.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 120)
                    }

                    Divider().opacity(0.35)

                    Toggle(isOn: $appState.launchAtLogin) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("开机自动启动")
                                .font(.system(size: 12.5))
                            Text("通过 LaunchAgent 在登录 macOS 时自动常驻状态栏")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                }

                sectionCard("Antigravity 后端连接") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("agy 可执行文件路径（留空自动探测）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        TextField("/opt/homebrew/bin/agy", text: $appState.agyPath)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("对话数据目录（--app-data-dir）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Picker("", selection: $appState.appDataDir) {
                            Text("与 Antigravity 桌面端共享 (antigravity)").tag("antigravity")
                            Text("仅使用 CLI 独立记录 (antigravity-cli)").tag("antigravity-cli")
                        }
                        .labelsHidden()
                    }

                    HStack {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(appState.isConnected ? Color.green : Color.red)
                                .frame(width: 7, height: 7)
                            Text(appState.isConnected ? "已连接到 agy acp" : "未连接")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("保存并重连") {
                            Task { await appState.reconnect() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.top, 4)
                }

                sectionCard("关于") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Antigravity Bar")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("原生 macOS 菜单栏悬浮 Agent 伴侣应用")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("退出应用") {
                            NSApp.terminate(nil)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .padding(14)
        }
    }

    private func soundPickerRow(
        title: String,
        subtitle: String,
        selection: Binding<String>,
        customPath: String,
        kind: SoundAlertManager.AlertKind
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: selection) {
                    ForEach(SoundAlertManager.systemSounds, id: \.self) { name in
                        Text(name).tag(name)
                    }
                    if !customPath.isEmpty {
                        Text("自定义: \(URL(fileURLWithPath: customPath).lastPathComponent)").tag("custom")
                    }
                }
                .labelsHidden()
                .frame(width: 112)

                Button {
                    soundAlerts.play(kind, forcePreview: true)
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("试听提示音")

                Button {
                    soundAlerts.chooseCustomAudioFile(for: kind) { presenting in
                        appState.isPresentingModal = presenting
                    }
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("选择自定义音频文件")
            }
        }
    }

    private func sectionCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(12)
            .background(Color.primary.opacity(0.045))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.6)
            )
        }
    }
}
