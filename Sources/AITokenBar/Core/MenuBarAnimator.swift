import AppKit
import Combine

/// Menü çubuğundaki renkli halkaların renk geçişini döndürür.
///
/// Her kare, menü çubuğunun bütün ekran/masaüstü kopyalarını yeniden çizdirir; ölçülen maliyet
/// saniyede 8 karede yaklaşık %10–14, 1 karede yaklaşık %2 işlemci. Bu yüzden iki hareket modu var:
/// - `.refresh`: ikon durur, yalnızca veri yenilenince birkaç saniye akıcı döner (ortalama maliyet sıfıra yakın).
/// - `.always`: sürekli ama yavaş (saniyede 1 kare) döner.
/// Ekran uyurken ve "Hareketi azalt" açıkken hiç dönmez.
@MainActor
final class MenuBarAnimator: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case off, refresh, always
        var id: String { rawValue }
    }

    static let shared = MenuBarAnimator()
    static let modeKey = "menuBarMotion"
    /// Renk geçişinin bir tam turu, saniye.
    static let period: Double = 8
    static let burstFPS: Double = 8
    static let burstLength: TimeInterval = 3

    /// Sürekli moddaki kare hızı. Gizli ayar: `defaults write local.aitokenbar menuBarFPS -float 2`
    static var steadyFPS: Double {
        let custom = UserDefaults.standard.double(forKey: "menuBarFPS")
        return custom > 0 ? min(max(custom, 0.5), 15) : 1
    }

    static var mode: Mode {
        UserDefaults.standard.string(forKey: modeKey).flatMap(Mode.init(rawValue:)) ?? .refresh
    }

    /// 0…1: renk geçişinin o anki dönüşü.
    @Published private(set) var phase: Double = 0

    private var timer: Timer?
    private var interval: TimeInterval = 0
    private var burstUntil: Date?
    private var screenAsleep = false
    private var observers: [NSObjectProtocol] = []

    private init() {
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenAsleep = true; self?.update() }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenAsleep = false; self?.update() }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        })
        update()
    }

    /// Veri yenilendiğinde çağrılır: ikon birkaç saniye akıcı döner.
    func pulse() {
        guard Self.mode != .off else { return }
        burstUntil = Date().addingTimeInterval(Self.burstLength)
        update()
    }

    /// Şu anki duruma göre zamanlayıcının olması gereken aralığı; 0 = durmalı.
    private var wantedInterval: TimeInterval {
        guard Self.mode != .off, !screenAsleep,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return 0 }
        if let burstUntil, burstUntil > Date() { return 1 / Self.burstFPS }
        return Self.mode == .always ? 1 / Self.steadyFPS : 0
    }

    private func update() {
        let wanted = wantedInterval
        guard wanted != interval else { return }
        timer?.invalidate()
        timer = nil
        interval = wanted
        guard wanted > 0 else { return }
        let t = Timer(timeInterval: wanted, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = wanted * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        phase = (phase + interval / Self.period).truncatingRemainder(dividingBy: 1)
        if let burstUntil, burstUntil <= Date() {
            self.burstUntil = nil
            update()
        }
    }

    /// Menü çubuğu şu an koyu mu (yazı açık renk mi olmalı)? Duvar kâğıdına göre değişebildiği için
    /// sistem görünümüne değil, durum çubuğu penceresinin kendi görünümüne bakılır.
    static var menuBarIsDark: Bool {
        let window = NSApp.windows.first { $0.className.contains("StatusBar") }
        let appearance = window?.contentView?.effectiveAppearance ?? window?.effectiveAppearance ?? NSApp.effectiveAppearance
        let match = appearance.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark])
        return match == .darkAqua || match == .vibrantDark
    }
}
