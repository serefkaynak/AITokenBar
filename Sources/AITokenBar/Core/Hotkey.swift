import AppKit
import Carbon.HIToolbox

/// Açılır pencereyi her yerden açıp kapatan genel klavye kısayolu.
/// Carbon'un kısayol kaydı kullanılır; Erişilebilirlik izni gerektirmez.
@MainActor
final class Hotkey {
    static let shared = Hotkey()
    static let key = "hotkey"

    enum Preset: String, CaseIterable, Identifiable {
        case off, controlOptionT, controlOptionCommandT, optionCommandU
        var id: String { rawValue }

        var title: String {
            switch self {
            case .off: return L("Kapalı", "Off", es: "Desactivado", fr: "Désactivé", de: "Aus", zh: "关闭")
            case .controlOptionT: return "⌃⌥T"
            case .controlOptionCommandT: return "⌃⌥⌘T"
            case .optionCommandU: return "⌥⌘U"
            }
        }

        var combo: (keyCode: UInt32, modifiers: UInt32)? {
            switch self {
            case .off: return nil
            case .controlOptionT: return (UInt32(kVK_ANSI_T), UInt32(controlKey | optionKey))
            case .controlOptionCommandT: return (UInt32(kVK_ANSI_T), UInt32(controlKey | optionKey | cmdKey))
            case .optionCommandU: return (UInt32(kVK_ANSI_U), UInt32(optionKey | cmdKey))
            }
        }
    }

    private var ref: EventHotKeyRef?
    private var handlerInstalled = false

    /// Ayardaki kısayolu (yeniden) kaydeder.
    func apply() {
        if let ref { UnregisterEventHotKey(ref); self.ref = nil }
        let preset = Preset(rawValue: UserDefaults.standard.string(forKey: Self.key) ?? "") ?? .off
        guard let combo = preset.combo else { return }
        installHandler()
        let id = EventHotKeyID(signature: OSType(0x4149_5442) /* 'AITB' */, id: 1)
        RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { Hotkey.togglePopover() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// Menü çubuğu öğesine tıklamış gibi yapar: pencere kapalıysa açılır, açıksa kapanır.
    static func togglePopover() {
        for window in NSApp.windows where window.className.contains("NSStatusBarWindow") {
            if let button = statusButton(in: window.contentView) {
                button.performClick(nil)
                return
            }
        }
    }

    private static func statusButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let button = view as? NSStatusBarButton { return button }
        for sub in view.subviews { if let found = statusButton(in: sub) { return found } }
        return nil
    }
}
