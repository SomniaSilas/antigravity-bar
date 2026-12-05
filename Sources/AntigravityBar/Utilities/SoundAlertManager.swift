import AppKit
import Foundation

/// Plays macOS system sounds or custom local audio files for Agent events
/// (waiting for user input / /grill-me / permission approval, and task completion).
@MainActor
final class SoundAlertManager: ObservableObject {
    enum AlertKind {
        case needsInput
        case completed
    }

    static let systemSounds: [String] = [
        "Ping",
        "Glass",
        "Pop",
        "Tink",
        "Hero",
        "Purr",
        "Submarine",
        "Bottle",
        "Blow",
        "Funk",
        "Morse",
        "Sosumi"
    ]

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: "AntigravityBar.soundEnabled") }
    }
    @Published var needsInputSoundName: String {
        didSet { UserDefaults.standard.set(needsInputSoundName, forKey: "AntigravityBar.needsInputSoundName") }
    }
    @Published var needsInputCustomPath: String {
        didSet { UserDefaults.standard.set(needsInputCustomPath, forKey: "AntigravityBar.needsInputCustomPath") }
    }
    @Published var completedSoundName: String {
        didSet { UserDefaults.standard.set(completedSoundName, forKey: "AntigravityBar.completedSoundName") }
    }
    @Published var completedCustomPath: String {
        didSet { UserDefaults.standard.set(completedCustomPath, forKey: "AntigravityBar.completedCustomPath") }
    }

    private var lastPlayedAt: [AlertKind: Date] = [:]
    private var activeSound: NSSound?

    init() {
        if UserDefaults.standard.object(forKey: "AntigravityBar.soundEnabled") == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = UserDefaults.standard.bool(forKey: "AntigravityBar.soundEnabled")
        }
        self.needsInputSoundName = UserDefaults.standard.string(forKey: "AntigravityBar.needsInputSoundName") ?? "Ping"
        self.needsInputCustomPath = UserDefaults.standard.string(forKey: "AntigravityBar.needsInputCustomPath") ?? ""
        self.completedSoundName = UserDefaults.standard.string(forKey: "AntigravityBar.completedSoundName") ?? "Glass"
        self.completedCustomPath = UserDefaults.standard.string(forKey: "AntigravityBar.completedCustomPath") ?? ""
    }

    func play(_ kind: AlertKind, forcePreview: Bool = false) {
        if !forcePreview {
            guard isEnabled else { return }
            let now = Date()
            if let last = lastPlayedAt[kind], now.timeIntervalSince(last) < 1.5 {
                return
            }
            lastPlayedAt[kind] = now
        }

        let soundName: String
        let customPath: String
        switch kind {
        case .needsInput:
            soundName = needsInputSoundName
            customPath = needsInputCustomPath
        case .completed:
            soundName = completedSoundName
            customPath = completedCustomPath
        }

        if soundName == "custom", !customPath.isEmpty, FileManager.default.fileExists(atPath: customPath) {
            if let sound = NSSound(contentsOfFile: customPath, byReference: true) {
                activeSound?.stop()
                activeSound = sound
                sound.play()
                return
            }
        }

        if let sysSound = NSSound(named: NSSound.Name(soundName)) {
            activeSound?.stop()
            activeSound = sysSound
            sysSound.play()
        } else {
            NSSound.beep()
        }
    }

    func chooseCustomAudioFile(for kind: AlertKind, onModalStateChange: (Bool) -> Void) {
        onModalStateChange(true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio]
        panel.prompt = "选择音频"
        panel.message = "选择提示音文件（支持 .mp3 / .wav / .aiff / .m4a）"
        let res = panel.runModal()
        onModalStateChange(false)

        if res == .OK, let url = panel.url {
            switch kind {
            case .needsInput:
                needsInputCustomPath = url.path
                needsInputSoundName = "custom"
            case .completed:
                completedCustomPath = url.path
                completedSoundName = "custom"
            }
            play(kind, forcePreview: true)
        }
    }
}
