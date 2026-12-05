import Carbon
import Foundation

/// Lightweight Carbon global hotkey wrapper (no Accessibility permission required).
final class GlobalHotKey {
    struct Preset: Identifiable, Hashable {
        let id: String
        let title: String
        let keyCode: UInt32
        let modifiers: UInt32

        static let all: [Preset] = [
            Preset(id: "opt_space", title: "⌥ Space", keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)),
            Preset(id: "cmd_shift_a", title: "⌘ ⇧ A", keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(cmdKey | shiftKey)),
            Preset(id: "opt_a", title: "⌥ A", keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(optionKey)),
            Preset(id: "ctrl_opt_space", title: "⌃ ⌥ Space", keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)),
            Preset(id: "cmd_shift_g", title: "⌘ ⇧ G", keyCode: UInt32(kVK_ANSI_G), modifiers: UInt32(cmdKey | shiftKey))
        ]

        static func preset(for id: String) -> Preset {
            all.first { $0.id == id } ?? all[0]
        }
    }

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let handler: () -> Void

    init(preset: Preset, handler: @escaping () -> Void) {
        self.handler = handler
        installHandler()
        register(preset: preset)
    }

    deinit {
        unregister()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    func register(preset: Preset) {
        unregister()
        let hotKeyID = EventHotKeyID(signature: OSType(0x41475942), id: 1) // 'AGYB'
        RegisterEventHotKey(
            preset.keyCode,
            preset.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    private func installHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let instance = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    instance.handler()
                }
                return noErr
            },
            1,
            &eventType,
            userData,
            &eventHandlerRef
        )
    }
}
