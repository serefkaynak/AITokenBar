import AppKit
import Carbon.HIToolbox
import SwiftUI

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

    /// Kısayol paneli şu an ekranda mı?
    static var popoverIsOpen: Bool { QuickPanel.shared.isOpen }

    /// Kısayolla açılan paneli açar ya da kapatır. macOS, SwiftUI'nin menü çubuğu penceresini programla
    /// açtırmadığından, aynı içerik menü çubuğu öğesinin hemen altında ayrı bir panelde gösterilir.
    static func togglePopover() { QuickPanel.shared.toggle() }

    /// Menü çubuğu öğesinin ekrandaki çerçevesi (paneli altına hizalamak için).
    static var statusItemFrame: NSRect? {
        if let window = StatusItemController.shared.button?.window { return window.frame }
        return NSApp.windows.first { $0.className.contains("NSStatusBarWindow") && statusButton(in: $0.contentView) != nil }?.frame
    }

    private static func statusButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let button = view as? NSStatusBarButton { return button }
        for sub in view.subviews { if let found = statusButton(in: sub) { return found } }
        return nil
    }
}

/// Kısayolla açılan panel: açılır pencereyle aynı içerik, menü çubuğu öğesinin altında.
/// Dışına tıklanınca, Esc'e basılınca ya da kısayola yeniden basılınca kapanır.
@MainActor
final class QuickPanel {
    static let shared = QuickPanel()
    /// İçeriği çizecek veri; uygulama açılırken verilir.
    weak var store: UsageStore?

    private var panel: Panel?
    private var monitors: [Any] = []

    var isOpen: Bool { panel?.isVisible ?? false }

    func toggle() { isOpen ? close() : open() }

    /// Menü çubuğu öğesine tıklama: açıksa kapatır, kapalıysa açar. Aynı tıklama paneli az önce kapattıysa
    /// (dışarı tıklama ya da odağın gitmesi olarak da algılanır) yeniden açmaz.
    func statusItemClicked() {
        if isOpen { close() } else if Date().timeIntervalSince(lastClosed) > 0.35 { open() }
    }
    private var lastClosed = Date.distantPast
    private var resignObserver: NSObjectProtocol?

    private final class Panel: NSPanel {
        var onCancel: (() -> Void)?
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { onCancel?() }
    }

    private func trace(_ m: String) { if ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG_OPEN"] != nil { FileHandle.standardError.write(Data("panel: \(m)\n".utf8)) } }

    private func open() {
        guard let store else { trace("veri yok"); return }
        // İçeriğin kendi yüksekliği ölçülür ve panele bildirilir (bkz. `onResize`).
        let reporter = SizeReporter()
        let host = FittingHost(rootView: AnyView(
            MenuContentView().environmentObject(store)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { reporter.report(g.size) }
                        .onChange(of: g.size) { _, size in reporter.report(size) }
                })
                .frame(maxHeight: .infinity, alignment: .top)))
        let size = host.fittingSize

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .popover
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true
        host.frame = effect.bounds
        host.autoresizingMask = [.width, .height]
        effect.addSubview(host)

        let p = Panel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary, .moveToActiveSpace]
        p.isReleasedWhenClosed = false
        p.contentView = effect
        p.onCancel = { [weak self] in self?.close() }

        // Menü çubuğu öğesinin altına, ekranın içinde kalacak şekilde.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var anchor = Hotkey.statusItemFrame
        if let a = anchor, !(screen?.frame.intersects(a) ?? false) { anchor = nil }   // öğe başka ekrandaysa sağ üst köşe
        let midX = anchor?.midX ?? (visible.maxX - size.width / 2 - 12)
        let x = min(max(midX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        let top = anchor?.minY ?? visible.maxY
        p.setFrameOrigin(NSPoint(x: x, y: max(top - size.height - 6, visible.minY + 8)))

        panel = p
        reporter.onChange = { [weak p, weak self] size in
            // İçerik büyüyüp küçülünce (ör. "Bugün" ayrıntısı) panel üst kenarı yerinde kalarak boyutlanır.
            guard let p, size.height > 0, abs(size.height - p.frame.height) > 0.5 else { return }
            p.setFrame(NSRect(x: p.frame.minX, y: p.frame.maxY - size.height, width: p.frame.width, height: size.height), display: true)
            self?.trace("boyut \(Int(size.width))x\(Int(size.height)) üst=\(Int(p.frame.maxY))")
        }
        StatusItemController.shared.setHighlighted(true)
        p.makeKeyAndOrderFront(nil)
        // Panel odağı kaybedince kapanır (başka pencereye, masaüstüne, başka uygulamaya tıklama). Fare izleyicileri
        // her tıklamayı yakalamayabilir; odak kaybı güvenilir işarettir.
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        trace("açıldı \(Int(size.width))x\(Int(size.height)) konum=\(Int(p.frame.minX)),\(Int(p.frame.minY)) odakta=\(p.isKeyWindow)")

        // Panelin dışına tıklanınca kapat (başka uygulamalardaki tıklamalar dahil).
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            DispatchQueue.main.async { self?.close() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            // Menü çubuğu öğesine tıklama kendi eylemiyle kapatır (burada kapatılırsa hemen yeniden açılırdı).
            if event.window !== self?.panel, event.window !== StatusItemController.shared.button?.window {
                DispatchQueue.main.async { self?.close() }
            }
            return event
        }) { monitors.append(m) }
    }

    /// Ölçüm için: paneldeki halkaların o anki dönüş açıları.
    var debugAngles: [Double?] {
        func rings(_ v: NSView?) -> [RingLayerView.RingNSView] {
            guard let v else { return [] }
            return (v as? RingLayerView.RingNSView).map { [$0] } ?? v.subviews.flatMap(rings)
        }
        return rings(panel?.contentView).map(\.debugAngle)
    }

    func close() {
        guard panel != nil else { return }
        trace("kapandı")
        lastClosed = Date()
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel?.orderOut(nil)
        panel = nil
        StatusItemController.shared.setHighlighted(false)
    }
}

typealias FittingHost = NSHostingView<AnyView>

/// Panel içeriğinin ölçülen boyutunu panele iletir.
@MainActor
final class SizeReporter {
    var onChange: ((NSSize) -> Void)?
    private var last: CGSize = .zero
    func report(_ size: CGSize) {
        guard size != last else { return }
        last = size
        DispatchQueue.main.async { [weak self] in self?.onChange?(NSSize(width: size.width, height: size.height)) }
    }
}
