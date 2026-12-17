import AppKit
import Combine
import QuartzCore

/// Menü çubuğu simgesinin hareketini yönetir.
///
/// Her kare, simgenin görüntüsünün bütün ekranların menü çubuğuna yeniden gönderilmesi demektir (üç ekranlı
/// bir Mac'te kare başına 25–60 ms işlemci). Bu yüzden hareket bir olaya bağlıdır ve birkaç saniyede biter;
/// süren hareketler (soluk alma, sürekli dönüş) seyrek karelidir:
/// - Veri değişince, limit eşiklerinde, sıfırlanmada, hata ve rozetlerde olay başına bir klip (`IconClip`):
///   iki-dört saniye sürer, vurgusu ayarlanan sayıda (varsayılan iki kez) tekrarlanır ki fark edilsin.
/// - Süren bir iş için dönen ışık (`setProgress`), en çok 5 saniye.
/// - İsteğe bağlı sürekli hareket: "sürekli hareketli" modunda yavaş renk dönüşü, "AI çalışıyor" soluk alışı.
/// Aynı anda tek klip oynar. Ekran uyurken, "Hareketi azalt" açıkken ve düşük güç modunda hiçbir şey oynamaz;
/// simge o durumda yalnızca duran haliyle (renk, rozet) bilgi verir.
@MainActor
final class MenuBarAnimator: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case off, refresh, always
        var id: String { rawValue }
    }

    /// Ayarlar'daki "Önizle" düğmeleri.
    enum Preview: String, CaseIterable {
        case change, levels, reset, progress, error, badge, working, done, model
    }

    static let shared = MenuBarAnimator()
    static let modeKey = "menuBarMotion"
    /// Renk geçişinin bir tam turu, saniye.
    nonisolated static let period: Double = 8

    // Ayarlar → Menü çubuğu animasyonları
    static let changeKey = "anim.change"
    static let levelsKey = "anim.levels"
    static let colorsKey = "anim.levelColors"
    static let resetKey = "anim.reset"
    static let progressKey = "anim.progress"
    static let errorKey = "anim.error"
    static let badgeKey = "anim.badge"
    static let workingKey = "anim.working"
    static let doneKey = "anim.done"
    static let modelKey = "anim.model"
    /// Vurgunun (nabız, parıltı, sarsıntı, onay işareti, dönüş) kaç kez tekrarlanacağı: 1…3.
    static let repeatKey = "anim.repeat"

    static let defaults: [String: Any] = [
        changeKey: true, levelsKey: true, colorsKey: true, resetKey: true, progressKey: true,
        errorKey: true, badgeKey: true, workingKey: false, doneKey: false, modelKey: false,
        repeatKey: IconClip.defaultRepeats,
    ]

    static var repeats: Int {
        let stored = UserDefaults.standard.integer(forKey: repeatKey)
        return stored == 0 ? IconClip.defaultRepeats : IconClip.clamped(stored)
    }

    /// Dönen ışığın en kısa ve en uzun gösterim süresi, saniye. En kısa süre, çabuk biten bir işte de
    /// ışığın fark edilebilmesi içindir.
    static let progressMin: TimeInterval = 1.5
    static let progressMax: TimeInterval = 5
    static let progressFPS: Double = 10

    /// Sürekli moddaki kare hızı. Gizli ayar: `defaults write local.aitokenbar menuBarFPS -float 2`
    static var steadyFPS: Double {
        let custom = UserDefaults.standard.double(forKey: "menuBarFPS")
        return custom > 0 ? min(max(custom, 0.5), 15) : 1
    }

    static var mode: Mode {
        UserDefaults.standard.string(forKey: modeKey).flatMap(Mode.init(rawValue:)) ?? .refresh
    }

    static var options: IconEvents.Options {
        let d = UserDefaults.standard
        return IconEvents.Options(change: d.bool(forKey: changeKey), levels: d.bool(forKey: levelsKey), reset: d.bool(forKey: resetKey),
                                  error: d.bool(forKey: errorKey), colors: d.bool(forKey: colorsKey), repeats: repeats)
    }

    /// "AI çalışıyor" soluk alışı: 8 saniyede bir tur, iki saniyede bir kare. Seyrek olması bilinçli: tek tek
    /// çizilen kareler pahalıdır (üç ekranlı Mac'te ölçülen: kare başına ~50 ms), araç saatlerce çalışabilir.
    nonisolated static let breathPeriod: TimeInterval = 8
    nonisolated static let breathStep: TimeInterval = 2
    nonisolated static func breath(at t: TimeInterval) -> Double { 0.5 * (0.5 - 0.5 * cos(2 * Double.pi * t / breathPeriod)) }

    /// Etiketin SwiftUI tarafından yeniden çizilmesi gerektiğinde artar. Simgenin düğmesine doğrudan
    /// ulaşılabiliyorsa kareler oraya yazılır ve bu sayı yalnızca hareket bittiğinde değişir.
    @Published private(set) var tick = 0

    private var clip: IconClip?
    private var clipStart: TimeInterval = 0
    private var pending: IconClip?
    private var progressKeys: Set<String> = []
    private var progressStart: TimeInterval?
    private var progressEnd: TimeInterval?
    private var workingStart: TimeInterval?
    private var phase: Double = 0

    private var timer: Timer?
    private var interval: TimeInterval = 0
    private var screenAsleep = false
    private var observers: [NSObjectProtocol] = []

    /// Etiketin son verdiği duran hal ve bir kareyi görüntüye çeviren kapanış.
    private var rest = IconFrame()
    private var render: ((IconFrame) -> NSImage)?
    private var shown: IconFrame?
    private weak var button: NSStatusBarButton?
    /// Son kareler düğmeye doğrudan mı yazıldı? Öyleyse hareket bitince SwiftUI'nin elindeki görüntü eskidir.
    private var wroteDirectly = false
    private var levelsPreview = 0

    /// Çizilen kare sayısı (ölçüm ve testler).
    private(set) var framesDrawn = 0
    /// Şu an oynayan ve sırada bekleyen klip (testler).
    var playing: IconClip.Kind? { clip?.kind }
    var queued: IconClip.Kind? { pending?.kind }
    var inProgress: Bool { progressStart != nil }
    /// Testler için: saat ve "hareket serbest mi" kararı dışarıdan verilebilir.
    var clock: () -> TimeInterval = { CACurrentMediaTime() }
    var allowed: (() -> Bool)?
    /// Sorun giderme: AITOKENBAR_DEBUG_PUBLISH=1 kareleri her zaman SwiftUI üzerinden çizdirir.
    private let publishOnly = ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG_PUBLISH"] != nil
    private let debug = ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG"] != nil

    /// `observing: false` testler içindir: sistem bildirimleri dinlenmez, zamanlayıcı kurulmaz.
    init(observing: Bool = true) {
        self.observing = observing
        guard observing else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenAsleep = true; self?.environmentChanged() }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenAsleep = false; self?.environmentChanged() }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.environmentChanged() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.environmentChanged() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.environmentChanged() }
        })
        reschedule()
        playDebugClips()
    }

    private let observing: Bool

    /// Hareket şu an serbest mi?
    var canAnimate: Bool {
        if let allowed { return allowed() }
        return Self.mode != .off && !screenAsleep
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    // MARK: Etiketle bağlantı

    /// Etiket her çizildiğinde duran hali ve çizim kapanışını bildirir.
    func attach(rest: IconFrame, render: @escaping (IconFrame) -> NSImage) {
        let before = self.rest.look.badge
        self.rest = rest
        self.render = render
        // Köşe rozeti yeni belirdiyse (hata sarsıntısı zaten göstermiyorsa) bir kez belirsin.
        if let badge = rest.look.badge, badge != before, clip?.kind != .shake {
            DispatchQueue.main.async { [weak self] in self?.play(.badge(repeats: Self.repeats)) }
        }
    }

    /// Etiketin şu an çizmesi gereken kare.
    func current() -> IconFrame {
        let f = frame(from: rest, at: clock())
        shown = f
        return f
    }

    /// Duran halin üstüne o anki hareketi uygular.
    func frame(from rest: IconFrame, at t: TimeInterval) -> IconFrame {
        var f = rest
        f.phase = phase
        // Sırada bekleyen klibin başlangıç duruşu: animasyon başlayana kadar eski değer ekranda kalsın,
        // yoksa sayı önce yeni değere sıçrar, sonra geri dönüp kayar.
        pending?.apply(0, &f)
        if let clip {
            clip.apply(min(max(0, t - clipStart), clip.duration), &f)
        } else if let start = progressStart {
            let tau = max(0, t - start)
            f.look.fade = max(f.look.fade, 0.5 * min(1, tau / 0.2))
            f.look.comet = 2 * Double.pi * tau
        } else if let start = workingStart, canAnimate {
            f.look.fade = max(f.look.fade, Self.breath(at: max(0, t - start)))
        }
        return f
    }

    // MARK: Olaylar

    /// Veri değişikliğinden çıkan olayları (ayarlarda açık olanları) oynatır.
    func handle(_ events: [IconEvents.Event]) {
        guard !events.isEmpty, canAnimate, let clip = IconEvents.clip(for: events, options: Self.options) else { return }
        play(clip)
    }

    /// Kural tablosu modeli değiştirdi.
    func modelChanged() {
        guard UserDefaults.standard.bool(forKey: Self.modelKey) else { return }
        play(.flip(repeats: Self.repeats))
    }

    /// Çalışan AI aracı durdu.
    func workFinished() {
        guard UserDefaults.standard.bool(forKey: Self.doneKey) else { return }
        play(.done(repeats: Self.repeats))
    }

    /// Bir AI aracı çalışıyor mu? (Açıksa halkalar yavaşça soluk alır.)
    func setWorking(_ on: Bool) {
        let wanted = on && UserDefaults.standard.bool(forKey: Self.workingKey)
        guard wanted != (workingStart != nil) else { return }
        workingStart = wanted ? clock() : nil
        present()
        reschedule()
    }

    func play(_ new: IconClip) {
        guard canAnimate else { return }
        // Renk dönüşü bilgi taşımaz: başka bir şey oynarken ya da sıradayken araya girmez, üst üste de binmez.
        if new.kind == .rotate, clip != nil || pending != nil || progressStart != nil { return }
        let now = clock()
        if progressStart != nil {
            queue(new)
        } else if let playing = clip {
            if new.priority > playing.priority { begin(new, at: now) } else { queue(new) }
        } else {
            begin(new, at: now)
        }
    }

    private func queue(_ new: IconClip) {
        if let waiting = pending, waiting.priority > new.priority { return }
        pending = new
    }

    private func begin(_ new: IconClip, at now: TimeInterval) {
        if let playing = clip {
            // Yarıda kesilen klibin dönüşü kaldığı yerden sürsün.
            let done = playing.duration > 0 ? min(1, max(0, (now - clipStart) / playing.duration)) : 1
            phase = (phase + playing.phaseAdvance * done).truncatingRemainder(dividingBy: 1)
        }
        clip = new
        clipStart = now
        measure(new.kind.rawValue, for: new.duration + new.hold)
        present()
        reschedule()
    }

    /// Sorun giderme (AITOKENBAR_DEBUG=1): bir hareketin kaç kare çizdiğini ve ne kadar işlemci harcadığını yazar.
    private func measure(_ name: String, for seconds: TimeInterval) {
        guard debug else { return }
        let frames = framesDrawn, cpu = Self.cpuSeconds()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.4) { [weak self] in
            guard let self else { return }
            let drawn = self.framesDrawn - frames
            let ms = (Self.cpuSeconds() - cpu) * 1000
            let line = String(format: "animasyon %@: %d kare, %.0f ms işlemci (%.1f ms/kare), doğrudan=%@\n", name, drawn, ms,
                              drawn > 0 ? ms / Double(drawn) : 0, self.button != nil && !self.publishOnly ? "evet" : "hayır")
            FileHandle.standardError.write(Data(line.utf8))
        }
    }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    /// Süren bir işi (elle yenileme, pencere başlatma, güncelleme) dönen ışıkla gösterir.
    func setProgress(_ key: String, _ on: Bool, preview: Bool = false) {
        let now = clock()
        if on {
            guard canAnimate, preview || UserDefaults.standard.bool(forKey: Self.progressKey) else { return }
            progressKeys.insert(key)
            if progressStart == nil {
                progressStart = now
                progressEnd = now + Self.progressMax
                measure("progress", for: Self.progressMax)
                present()
                reschedule()
            }
        } else {
            progressKeys.remove(key)
            guard progressKeys.isEmpty, let start = progressStart else { return }
            progressEnd = min(progressEnd ?? now, max(now, start + Self.progressMin))
            reschedule()
        }
    }

    /// Ayarlar'daki önizleme: olayı şimdiki değerlerle canlandırır, sonra simge gerçek haline döner.
    func preview(_ what: Preview) {
        guard canAnimate else { return }
        let value = rest.first ?? 0.42
        let colors = UserDefaults.standard.bool(forKey: Self.colorsKey)
        let repeats = Self.repeats
        var demo: IconClip
        switch what {
        case .change:
            demo = .sweep([.init(slot: 0, from: max(0, value - 0.08), to: value)], colors: colors, repeats: repeats)
        case .levels:
            let steps: [(Double, Double, Int)] = [(0.74, 0.81, 80), (0.91, 0.96, 95), (0.96, 1.0, 100)]
            let step = steps[levelsPreview % steps.count]
            levelsPreview += 1
            demo = .threshold(.init(slot: 0, from: step.0, to: step.1), level: step.2, colors: true, repeats: repeats)
        case .reset:
            demo = .reset(.init(slot: 0, from: max(value, 0.86), to: value), colors: colors, repeats: repeats)
        case .progress:
            setProgress("preview", true, preview: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.setProgress("preview", false) }
            return
        case .error: demo = .shake(demoBadge: .red, repeats: repeats)
        case .badge: demo = .badge(demo: .blue, repeats: repeats)
        case .working: demo = .breath(seconds: 8)
        case .done: demo = .done(repeats: repeats)
        case .model: demo = .flip(repeats: repeats)
        }
        demo.hold = what == .working ? 0 : 1.0
        // Önizleme her şeyin önüne geçer.
        let front = IconClip(kind: demo.kind, duration: demo.duration, fps: demo.fps, priority: 10, hold: demo.hold,
                             phaseAdvance: demo.phaseAdvance, apply: demo.apply)
        progressStart = nil
        progressEnd = nil
        begin(front, at: clock())
    }

    // MARK: Zamanlama

    private func environmentChanged() {
        if !canAnimate {
            clip = nil
            pending = nil
            progressStart = nil
            progressEnd = nil
            progressKeys.removeAll()
        }
        present()
        reschedule()
    }

    /// Şu anki duruma göre zamanlayıcının olması gereken aralığı; 0 = durmalı.
    private var wantedInterval: TimeInterval {
        guard canAnimate else { return 0 }
        if let clip { return 1 / clip.fps }
        if progressStart != nil { return 1 / Self.progressFPS }
        if workingStart != nil { return Self.breathStep }
        return Self.mode == .always ? 1 / Self.steadyFPS : 0
    }

    private func reschedule() {
        guard observing else { return }
        let wanted = wantedInterval
        guard wanted != interval else { return }
        timer?.invalidate()
        timer = nil
        interval = wanted
        guard wanted > 0 else { return }
        let t = Timer(timeInterval: wanted, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        t.tolerance = wanted * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Bir zaman adımı: biten klibi kapatır, sıradakini başlatır, kareyi çizer.
    func step() {
        let now = clock()
        if let playing = clip, now - clipStart >= playing.duration + playing.hold {
            phase = (phase + playing.phaseAdvance).truncatingRemainder(dividingBy: 1)
            clip = nil
        }
        if let end = progressEnd, now >= end {
            progressStart = nil
            progressEnd = nil
        }
        if clip == nil, progressStart == nil {
            if let next = pending {
                pending = nil
                clip = next
                clipStart = now
            } else if Self.mode == .always, canAnimate, interval > 0 {
                phase = (phase + interval / Self.period).truncatingRemainder(dividingBy: 1)
            }
        }
        present()
        reschedule()
    }

    /// Şu an bir hareket sürüyor mu?
    private var animating: Bool {
        guard canAnimate else { return false }
        return clip != nil || progressStart != nil || workingStart != nil || Self.mode == .always
    }

    /// O anki kareyi ekrana verir. Değişmeyen kare yeniden çizilmez (bekleme anları bedavadır).
    /// Hareket sürerken kare doğrudan düğmeye yazılır; hareket bittiğinde son hal SwiftUI üzerinden çizilir ki
    /// SwiftUI'nin elindeki görüntü de güncel kalsın (yoksa sonradan eski bir kareyi geri koyabilir).
    private func present() {
        let f = frame(from: rest, at: clock())
        if animating, !publishOnly, let render, let button = statusButton() {
            guard f != shown else { return }
            shown = f
            framesDrawn += 1
            button.image = render(f)
            wroteDirectly = true
            capture(button)
        } else {
            guard f != shown || wroteDirectly else { return }
            wroteDirectly = false
            shown = f
            framesDrawn += 1
            tick &+= 1
            if let button { DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.capture(button) } }
        }
    }

    /// Sorun giderme (yalnızca hata ayıklama derlemesi): AITOKENBAR_DEBUG_ICONSHOTS=<klasör> verilirse
    /// düğmenin ekranda gösterdiği her kare PNG olarak o klasöre yazılır.
    private func capture(_ button: NSStatusBarButton) {
        #if DEBUG
        guard let folder = ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG_ICONSHOTS"],
              let rep = button.bitmapImageRepForCachingDisplay(in: button.bounds) else { return }
        button.cacheDisplay(in: button.bounds, to: rep)
        let name = String(format: "%04d-%@.png", framesDrawn, clip?.kind.rawValue ?? (progressStart != nil ? "progress" : "rest"))
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
        #endif
    }

    /// Durum çubuğundaki düğmemiz. SwiftUI etiketi görüntüyü buna yazar; animasyon kareleri de doğrudan buna
    /// yazılır, böylece her karede SwiftUI'nin yeniden hesaplaması atlanır.
    private func statusButton() -> NSStatusBarButton? {
        guard observing else { return nil }
        if let button, button.window != nil { return button }
        for window in NSApp.windows where window.className.contains("StatusBar") {
            if let found = Self.findButton(in: window.contentView) {
                button = found
                return found
            }
        }
        return nil
    }

    private static func findButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let found = view as? NSStatusBarButton { return found }
        for sub in view.subviews {
            if let found = findButton(in: sub) { return found }
        }
        return nil
    }

    /// Ölçüm için: AITOKENBAR_DEBUG_CLIPS=change,levels,reset… açılıştan 6 saniye sonra önizlemeleri 5 saniye arayla oynatır.
    private func playDebugClips() {
        guard let list = ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG_CLIPS"] else { return }
        let names = list.split(separator: ",").compactMap { Preview(rawValue: String($0)) }
        for (index, name) in names.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6 + Double(index) * 5) { [weak self] in self?.preview(name) }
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
