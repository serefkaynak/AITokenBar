import SwiftUI
import AppKit

@main
struct AITokenBarApp: App {
    @StateObject private var store = UsageStore()

    init() {
        // Claude Code hook'u olarak çağrıldıysa yalnızca yanıtı yaz ve çık (pencere, ağ, zamanlayıcı yok).
        // Claude Code'un durum satırı komutu olarak çağrıldıysa: limit verisini kaydet, satırı yaz, çık.
        if CommandLine.arguments.contains("--statusline") {
            UsageStore.registerDefaults()
            StatusBridge.run()
            exit(0)
        }
        if CommandLine.arguments.contains("--model-hook") {
            ModelRules.runHook()
            exit(0)
        }
        UsageStore.registerDefaults()
        // `swift run` ile .app paketi olmadan çalışırken Dock ikonunu gizle
        NSApplication.shared.setActivationPolicy(.accessory)
        Updater.shared.start()
        Notifier.shared.start()
        Hotkey.shared.apply()
        KeepAwake.shared.apply()
        // Ölçüm için: AITOKENBAR_DEBUG_OPEN=1 ile başlatılırsa kısayol paneli kendiliğinden açılır.
        if ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG_OPEN"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { Hotkey.togglePopover() }
            for delay in [7.0, 8.0, 9.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    let angles = QuickPanel.shared.debugAngles.map { $0.map { String(format: "%.2f", $0) } ?? "yok" }
                    FileHandle.standardError.write(Data("t=\(delay) panel açık=\(Hotkey.popoverIsOpen) halka açıları=\(angles)\n".utf8))
                }
            }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContentView()
                .environmentObject(store)
        } label: {
            MenuBarLabel()
                .environmentObject(store)
                .onAppear { QuickPanel.shared.store = store }
        }
        .menuBarExtraStyle(.window)
    }
}

/// Ayarlar penceresini AppKit ile açar — accessory (Dock'suz) uygulamalarda
/// SwiftUI `Settings` sahnesinden daha güvenilir.
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(store: UsageStore) {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView().environmentObject(store))
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        retitle()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func retitle() {
        window?.title = L("AI Token Bar — Ayarlar", "AI Token Bar — Settings", es: "AI Token Bar — Ajustes", fr: "AI Token Bar — Réglages", de: "AI Token Bar — Einstellungen", zh: "AI Token Bar — 设置")
    }
}
