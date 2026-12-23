import SwiftUI
import AppKit
import Combine

@main
struct AITokenBarApp: App {
    private let store: UsageStore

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
        let store = UsageStore()
        self.store = store
        // `swift run` ile .app paketi olmadan çalışırken Dock ikonunu gizle
        NSApplication.shared.setActivationPolicy(.accessory)
        Updater.shared.start()
        Notifier.shared.start()
        Hotkey.shared.apply()
        KeepAwake.shared.apply()
        QuickPanel.shared.store = store
        DispatchQueue.main.async { StatusItemController.shared.install(store: store) }
        // Ölçüm için: AITOKENBAR_DEBUG_OPEN=1 ile başlatılırsa kısayol paneli kendiliğinden açılır.
        if ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG_OPEN"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { Hotkey.togglePopover() }
            // Panel içerik büyüyüp küçülünce boyutlanıyor mu? ("Bugün" ayrıntısını aç, sonra kapat.)
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { UserDefaults.standard.set(true, forKey: "showDetails") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 13) { UserDefaults.standard.set(false, forKey: "showDetails") }
            // Öğeye tıklama aç/kapa yapıyor mu? (15: kapat, 16: aç, 17: kapat)
            for delay in [15.0, 16.0, 17.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    StatusItemController.shared.button?.performClick(nil)
                    FileHandle.standardError.write(Data("t=\(delay) tıklama → panel açık=\(Hotkey.popoverIsOpen)\n".utf8))
                }
            }
            for delay in [7.0, 8.0, 9.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    let angles = QuickPanel.shared.debugAngles.map { $0.map { String(format: "%.2f", $0) } ?? "yok" }
                    FileHandle.standardError.write(Data("t=\(delay) panel açık=\(Hotkey.popoverIsOpen) halka açıları=\(angles)\n".utf8))
                }
            }
        }
    }

    /// Menü çubuğu öğesi `StatusItemController` ile kurulur; burada pencere sahnesi yok.
    var body: some Scene {
        Settings { EmptyView() }
    }
}

/// Menü çubuğu öğesi: kendi `NSStatusItem`'ımız. Tıklanınca `QuickPanel` açılır.
///
/// 1.33'e kadar SwiftUI `MenuBarExtra` kullanılıyordu. Animasyon karesi başına işlemci süresinin çoğu oradan
/// geliyordu: birden çok ekran varken macOS her karede öbür ekranlardaki kopyaların görünümünü değiştirir,
/// `MenuBarExtra` bunu izleyip düğmeyi baştan kurar. Burada görüntü doğrudan düğmeye yazılır ve başka kimse yazmaz.
@MainActor
final class StatusItemController: NSObject {
    static let shared = StatusItemController()
    private var item: NSStatusItem?
    private weak var store: UsageStore?
    private var cancellables: [AnyCancellable] = []
    private var observers: [NSObjectProtocol] = []
    private var minuteTimer: Timer?
    private var scheduled = false

    var button: NSStatusBarButton? { item?.button }

    func install(store: UsageStore) {
        guard item == nil else { return }
        self.store = store
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        item.button?.imagePosition = .imageOnly
        self.item = item
        MenuBarAnimator.shared.statusButtonHint = item.button

        // Görüntüyü yeniden çizdiren her şey: veri, güncelleyici, animasyon karesi, ayarlar, dakika (kalan süre, bayatlık).
        cancellables.append(store.objectWillChange.sink { [weak self] _ in self?.setNeedsRender() })
        cancellables.append(Updater.shared.objectWillChange.sink { [weak self] _ in self?.setNeedsRender() })
        cancellables.append(MenuBarAnimator.shared.$tick.sink { [weak self] _ in self?.setNeedsRender() })
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setNeedsRender() }
        })
        // Menü çubuğu koyu/açık değişince yazı rengi değişsin.
        observers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setNeedsRender() }
        })
        let t = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.setNeedsRender() }
        }
        t.tolerance = 10
        minuteTimer = t
        render()
    }

    /// `objectWillChange` değerler değişmeden önce gelir: çizim bir sonraki ana döngü turuna bırakılır
    /// (aynı turdaki birden çok değişiklik tek çizim olur).
    private func setNeedsRender() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.render()
        }
    }

    private var lastTip = ""

    private func render() {
        guard let store, let button = item?.button else { return }
        let (image, tip) = MenuBarLabel.render(store: store, updater: Updater.shared, animator: MenuBarAnimator.shared)
        button.image = Self.rasterized(image)
        if tip != lastTip {
            lastTip = tip
            button.toolTip = tip
            button.setAccessibilityLabel(tip)
        }
    }

    /// Çizim kapanışlı görüntüyü bir kez bit eşlemeye çevirir. Kapanışlı `NSImage` her çizildiğinde kapanışı yeniden
    /// çalıştırır; macOS her karede öğeyi her ekranın menü çubuğu kopyası için ayrıca çizdiğinden bu, kare başına
    /// birkaç kez baştan çizim demekti. Ekranların en yüksek ölçeğinde çizilir; şablon (tek renk) bilgisi korunur.
    static func rasterized(_ image: NSImage) -> NSImage {
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        let size = image.size
        guard size.width > 0, size.height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((size.width * scale).rounded(.up)), pixelsHigh: Int((size.height * scale).rounded(.up)),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return image }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: size)
        out.addRepresentation(rep)
        out.isTemplate = image.isTemplate
        return out
    }

    @objc private func clicked() {
        QuickPanel.shared.statusItemClicked()
    }

    /// Panel açıkken öğe basılı görünsün (menü çubuğundaki öbür öğeler gibi).
    func setHighlighted(_ on: Bool) {
        item?.button?.highlight(on)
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
