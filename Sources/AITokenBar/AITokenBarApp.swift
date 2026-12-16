import SwiftUI
import AppKit

@main
struct AITokenBarApp: App {
    @StateObject private var store = UsageStore()

    init() {
        UsageStore.registerDefaults()
        // `swift run` ile .app paketi olmadan çalışırken Dock ikonunu gizle
        NSApplication.shared.setActivationPolicy(.accessory)
        Updater.shared.start()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContentView()
                .environmentObject(store)
        } label: {
            MenuBarLabel()
                .environmentObject(store)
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
            w.title = "AI Token Bar — Ayarlar"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
