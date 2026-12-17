import AppKit

/// Menü çubuğu simgesindeki uyarı ve rozet renkleri.
enum IconTint: Equatable, Sendable {
    case amber, red, blue, green

    var color: NSColor {
        switch self {
        case .amber: return NSColor(srgbRed: 0.97, green: 0.66, blue: 0.14, alpha: 1)
        case .red: return NSColor(srgbRed: 0.95, green: 0.27, blue: 0.29, alpha: 1)
        case .blue: return NSColor(srgbRed: 0.25, green: 0.55, blue: 1.00, alpha: 1)
        case .green: return NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1)
        }
    }
}

/// Simgenin halkalarına ve köşesine uygulanan görsel katman: uyarı rengi, nabız, rozet…
/// Varsayılan değerler "hiçbir şey eklenmemiş" halidir.
struct IconLook: Equatable, Sendable {
    struct Ring: Equatable, Sendable {
        var tint: IconTint? = nil
        /// 0 = renk geçişi, 1 = tamamen uyarı rengi.
        var tintMix: Double = 0
        /// `tint`in altındaki renk: bir uyarı renginden diğerine (turuncudan kırmızıya) geçerken kullanılır.
        var under: IconTint? = nil
        /// Çizgi kalınlığı çarpanı (nabız).
        var swell: Double = 1
        /// 0…1 beyaza parlama.
        var hot: Double = 0
        /// 0…1 soluklaşma.
        var fade: Double = 0
    }

    /// İlk limitin (5 saat) ve ikinci limitin (hafta) halkası.
    var first = Ring()
    var second = Ring()
    /// Bütün halkaların soluklaşması, 0…1.
    var fade: Double = 0
    /// Yatay kayma (punto): hata sarsıntısı.
    var shift: Double = 0
    /// Dış halkada dönen ışığın saat 12'den saat yönünde açısı (radyan).
    var comet: Double? = nil
    /// Sıfırlanma parıltısının ilerleyişi, 0…1.
    var sparkle: Double? = nil
    /// Onay işaretinin çizilme oranı, 0…1.
    var check: Double = 0
    var badge: IconTint? = nil
    var badgeScale: Double = 1
    /// Halkaların yatay ölçeği (1 → -1 → 1 = kendi ekseninde bir tur).
    var flip: Double = 1

    /// Doluluğun uyarı düzeyi: 0, 80, 95 ya da 100.
    static func level(_ fraction: Double?) -> Int {
        guard let f = fraction else { return 0 }
        return f >= 0.995 ? 100 : f >= 0.95 ? 95 : f >= 0.80 ? 80 : 0
    }

    /// Bir halkanın duran hali: %80'den sonra turuncu, %95'ten sonra kırmızı, dolunca soluk kırmızı.
    static func ring(for fraction: Double?, colors: Bool) -> Ring {
        guard colors else { return Ring() }
        switch level(fraction) {
        case 100: return Ring(tint: .red, tintMix: 1, fade: 0.45)
        case 95: return Ring(tint: .red, tintMix: 1)
        case 80: return Ring(tint: .amber, tintMix: 1)
        default: return Ring()
        }
    }

    static func rest(first: Double?, second: Double?, colors: Bool, badge: IconTint?) -> IconLook {
        IconLook(first: ring(for: first, colors: colors), second: ring(for: second, colors: colors), badge: badge)
    }
}

/// Simgenin bir andaki hali: gösterilen iki değer, renk geçişinin dönüşü ve görsel katman.
struct IconFrame: Equatable, Sendable {
    var first: Double? = nil
    var second: Double? = nil
    var phase: Double = 0
    var look = IconLook()
}

private func unit(_ x: Double) -> Double { min(1, max(0, x)) }
private func easeOut(_ x: Double) -> Double { 1 - pow(1 - unit(x), 3) }
private func easeInOut(_ x: Double) -> Double {
    let v = unit(x)
    return v < 0.5 ? 4 * v * v * v : 1 - pow(-2 * v + 2, 3) / 2
}
/// 0 → 1 → 0 yumuşak tümsek.
private func bump(_ x: Double) -> Double { pow(sin(Double.pi * unit(x)), 2) }
/// Rozetin belirişi: 0 → 1,3 → 1.
private func pop(_ x: Double) -> Double {
    let v = unit(x)
    return v < 0.6 ? 1.3 * easeOut(v / 0.6) : 1.3 - 0.3 * easeOut((v - 0.6) / 0.4)
}

/// Tek bir olaya bağlı kısa animasyon. `apply`, duran halin üstüne t anındaki değişikliği yazar.
/// Kare hızı düşük tutulur: macOS her karede simgenin görüntüsünü her ekranın menü çubuğuna yeniden
/// gönderir (kare başına on milisaniyeler), bu yüzden maliyeti kare sayısı belirler.
struct IconClip {
    enum Kind: String, CaseIterable, Sendable {
        case rotate, sweep, warn, critical, full, reset, shake, badge, done, flip, breath
    }

    /// Bir limitin eski değerden yenisine geçişi. `slot`: 0 = ilk limit, 1 = ikinci.
    struct Move: Equatable, Sendable {
        let slot: Int
        let from: Double
        let to: Double
    }

    let kind: Kind
    let duration: TimeInterval
    let fps: Double
    /// Büyük olan çalmakta olanın yerine geçer; küçük ya da eşit olan sıraya girer.
    let priority: Int
    /// Bittikten sonra son karenin ekranda tutulacağı süre (önizleme).
    var hold: TimeInterval = 0
    /// Klip bitince renk geçişinin kalıcı olarak ilerlediği miktar.
    var phaseAdvance: Double = 0
    let apply: (TimeInterval, inout IconFrame) -> Void

    /// Değeri ve (renkler açıksa) o değere karşılık gelen halka rengini yazar.
    private static func place(_ move: Move, progress x: Double, colors: Bool, in f: inout IconFrame) {
        // Sonda tam hedef değer: son kare, duran halle birebir aynı olsun.
        let v = x >= 1 ? move.to : move.from + (move.to - move.from) * x
        if move.slot == 0 {
            f.first = v
            f.look.first = IconLook.ring(for: v, colors: colors)
        } else {
            f.second = v
            f.look.second = IconLook.ring(for: v, colors: colors)
        }
    }

    private static func ring(_ slot: Int, in f: inout IconFrame, _ change: (inout IconLook.Ring) -> Void) {
        if slot == 0 { change(&f.look.first) } else { change(&f.look.second) }
    }

    /// Veri yenilendi ama yüzdeler aynı: renk geçişi 3 saniye döner.
    static func rotate() -> IconClip {
        let duration = 3.0
        return IconClip(kind: .rotate, duration: duration, fps: 8, priority: 0, phaseAdvance: duration / MenuBarAnimator.period) { t, f in
            f.phase += t / MenuBarAnimator.period
        }
    }

    /// Yüzde değişti: yay eski değerden yenisine kayar, sayı birlikte ilerler.
    static func sweep(_ moves: [Move], colors: Bool) -> IconClip {
        let duration = 0.8
        return IconClip(kind: .sweep, duration: duration, fps: 12, priority: 1, phaseAdvance: 0.05) { t, f in
            let x = easeOut(t / duration)
            for move in moves { place(move, progress: x, colors: colors, in: &f) }
            f.phase += 0.05 * x
        }
    }

    /// Bir limit %80, %95 ya da %100 düzeyine çıktı: yay yerine oturur, halka nabız atar ve uyarı rengine döner.
    /// Renkler kapalıysa uyarı rengi animasyonun sonunda geri çekilir.
    static func threshold(_ main: Move, level: Int, others: [Move] = [], colors: Bool) -> IconClip {
        let kind: Kind = level >= 100 ? .full : level >= 95 ? .critical : .warn
        let settle = kind == .warn ? 0.5 : kind == .critical ? 0.3 : 0.4
        let duration = kind == .warn ? 1.7 : kind == .critical ? 1.5 : 1.4
        let tint: IconTint = kind == .warn ? .amber : .red
        let priority = kind == .full ? 6 : kind == .critical ? 5 : 3
        return IconClip(kind: kind, duration: duration, fps: 12, priority: priority) { t, f in
            let x = easeOut(t / settle)
            place(main, progress: x, colors: colors, in: &f)
            for move in others { place(move, progress: easeOut(t / 0.8), colors: colors, in: &f) }
            // Renkler kapalıyken son 0,3 saniyede renk geçişine geri dön.
            let release = colors ? 1 : 1 - easeOut((t - (duration - 0.3)) / 0.3)
            // Halkanın animasyondan önceki rengi: %80'i aşmış bir halka kırmızıya turuncudan geçer.
            let before = colors ? IconLook.ring(for: main.from, colors: true).tint : nil
            ring(main.slot, in: &f) { r in
                var mix: Double
                switch kind {
                case .warn:
                    mix = easeOut((t - settle) / 0.4) * release
                    let p = unit((t - settle) / 1.2)
                    r.swell = 1 + 0.38 * bump((p * 2).truncatingRemainder(dividingBy: 1))
                    r.fade = 0
                case .critical:
                    mix = easeOut((t - settle) / 0.3) * release
                    let p = unit((t - settle) / 1.2)
                    r.swell = 1 + 0.45 * bump((p * 3).truncatingRemainder(dividingBy: 1))
                    r.fade = 0
                default:
                    mix = unit(t / settle) * release
                    let p = unit((t - settle) / 0.6)
                    r.hot = t > settle && t < 1.0 ? bump((p * 2).truncatingRemainder(dividingBy: 1)) : 0
                    r.fade = 0.45 * easeInOut((t - 1.0) / 0.4) * release
                }
                // Uç değerlerde kare, duran halle birebir aynı yazılır (gereksiz kare çizilmesin).
                if before == tint { mix = 1 }
                if mix <= 0 {
                    r = IconLook.Ring(tint: before, tintMix: before == nil ? 0 : 1, swell: r.swell, hot: r.hot, fade: r.fade)
                } else if mix >= 1 {
                    r = IconLook.Ring(tint: tint, tintMix: 1, swell: r.swell, hot: r.hot, fade: r.fade)
                } else {
                    r = IconLook.Ring(tint: tint, tintMix: mix, under: before, swell: r.swell, hot: r.hot, fade: r.fade)
                }
            }
        }
    }

    /// Pencere sıfırlandı: yay geri sarılır, ardından kısa bir parıltı çıkar.
    static func reset(_ main: Move, others: [Move] = [], colors: Bool) -> IconClip {
        let unwind = 0.9, duration = 1.5
        return IconClip(kind: .reset, duration: duration, fps: 12, priority: 3) { t, f in
            place(main, progress: easeInOut(t / unwind), colors: colors, in: &f)
            for move in others { place(move, progress: easeOut(t / 0.8), colors: colors, in: &f) }
            if t > unwind, t < duration { f.look.sparkle = unit((t - unwind) / (duration - unwind)) }
        }
    }

    /// Bir kaynak hata verdi: simge kısa bir kez sarsılır, varsa köşe rozeti belirir.
    /// `demoBadge`: önizlemede, gerçek bir hata yokken gösterilecek rozet.
    static func shake(demoBadge: IconTint? = nil) -> IconClip {
        let wobble = 0.45
        return IconClip(kind: .shake, duration: 0.8, fps: 15, priority: 4) { t, f in
            f.look.shift = t < wobble ? 1.7 * sin(2 * Double.pi * 3 * t / wobble) * (1 - t / wobble) : 0
            if f.look.badge == nil { f.look.badge = demoBadge }
            if f.look.badge != nil { f.look.badgeScale = t < wobble ? 0 : pop((t - wobble) / 0.35) }
        }
    }

    /// Köşe rozeti ilk kez belirdi.
    static func badge(demo: IconTint? = nil) -> IconClip {
        IconClip(kind: .badge, duration: 0.4, fps: 12, priority: 2) { t, f in
            if f.look.badge == nil { f.look.badge = demo }
            f.look.badgeScale = pop(t / 0.4)
        }
    }

    /// AI aracı durdu: halkalar geri çekilir, onay işareti çizilir, simge eski haline döner.
    static func done() -> IconClip {
        IconClip(kind: .done, duration: 1.7, fps: 12, priority: 2) { t, f in
            let k = t < 1.4 ? easeOut(t / 0.35) : 1 - unit((t - 1.4) / 0.3)
            f.look.check = k
            f.look.fade = max(f.look.fade, 0.72 * k)
        }
    }

    /// Kural tablosu modeli değiştirdi: halkalar kendi ekseninde bir tur döner.
    static func flip() -> IconClip {
        let duration = 0.5
        return IconClip(kind: .flip, duration: duration, fps: 14, priority: 2, phaseAdvance: 0.5) { t, f in
            f.look.flip = t < duration ? cos(2 * Double.pi * t / duration) : 1
            f.phase += 0.5 * unit(t / duration)
        }
    }

    /// "AI çalışıyor" soluk alışının sabit süreli hali (önizleme).
    static func breath(seconds: TimeInterval) -> IconClip {
        IconClip(kind: .breath, duration: seconds, fps: 1, priority: 2) { t, f in
            f.look.fade = max(f.look.fade, t >= seconds ? 0 : MenuBarAnimator.breath(at: t))
        }
    }

    /// Klibin gerçekten değişen kare sayısı (bekleme anları sayılmaz).
    func frameCount(from rest: IconFrame = IconFrame(first: 0.42, second: 0.63)) -> Int {
        var count = 0
        var previous = rest
        let steps = Int((duration * fps).rounded(.up))
        guard steps > 0 else { return 0 }
        for i in 1...steps {
            var f = rest
            apply(min(Double(i) / fps, duration), &f)
            if f != previous { count += 1 }
            previous = f
        }
        return count
    }
}

/// Simgede gösterilen verinin bir önceki ve şimdiki halinden oynatılacak olayları çıkarır.
enum IconEvents {
    struct Slot: Equatable, Sendable {
        var fraction: Double
        var resetsAt: Date?
    }

    /// Simgenin beslendiği veri: gösterilen limit grubu, ilk iki penceresi, bugünkü toplam token ve doğrulanmış hatalar.
    struct Input: Equatable, Sendable {
        var group: String?
        var slots: [Slot]
        var usage: Int
        var errors: Set<String>
    }

    enum Event: Equatable, Sendable {
        /// Yeni kullanım kaydı geldi ama yüzdeler aynı.
        case dataChanged
        case moved(IconClip.Move)
        case threshold(IconClip.Move, level: Int)
        case reset(IconClip.Move)
        /// Yeni bir kaynak hatası doğrulandı.
        case error
    }

    /// Hangi olayların animasyonu açık (Ayarlar → Menü çubuğu animasyonları).
    struct Options: Equatable, Sendable {
        var change = true
        var levels = true
        var reset = true
        var error = true
        var colors = true
    }

    private static func percent(_ fraction: Double) -> Int { Int((fraction * 100).rounded()) }

    /// Sıfırlanma sayılması için değerin en az bu kadar düşmüş olması gerekir.
    static let resetDrop = 0.10

    static func diff(old: Input?, new: Input, now: Date) -> [Event] {
        guard let old else {
            // İlk veri: bir kez dönsün.
            return new.slots.isEmpty && new.usage == 0 ? [] : [.dataChanged]
        }
        var events: [Event] = []
        if !new.errors.subtracting(old.errors).isEmpty { events.append(.error) }
        // Başka bir kaynağa geçildiyse eski değerlerle karşılaştırmak anlamsız.
        if old.group == new.group, old.slots.count == new.slots.count {
            for (index, slot) in new.slots.enumerated() {
                let before = old.slots[index]
                let move = IconClip.Move(slot: index, from: before.fraction, to: slot.fraction)
                // Sıfırlanma: eski pencerenin bitiş saati geçmiş ve değer belirgin biçimde düşmüş olmalı.
                // Yalnızca bitiş saatinin kayması ya da hesap değişimi sıfırlanma sayılmaz.
                let ended = before.resetsAt.map { $0 <= now.addingTimeInterval(60) } ?? false
                if ended, slot.fraction <= before.fraction - resetDrop {
                    events.append(.reset(move))
                } else if IconLook.level(slot.fraction) > IconLook.level(before.fraction) {
                    events.append(.threshold(move, level: IconLook.level(slot.fraction)))
                } else if percent(slot.fraction) != percent(before.fraction) {
                    events.append(.moved(move))
                }
            }
        }
        // Gün dönümünde bugünkü toplam sıfırlanır; bu yeni veri değildir, yalnızca artış sayılır.
        let slotEvents = events.contains { if case .error = $0 { return false } else { return true } }
        if !slotEvents, new.usage > old.usage { events.append(.dataChanged) }
        return events
    }

    /// Olaylardan tek bir klip: en önemlisi ana hareket olur, diğer halkadaki değişiklik ona eşlik eder.
    static func clip(for events: [Event], options: Options) -> IconClip? {
        var moves: [IconClip.Move] = []
        var best: (rank: Int, event: Event)?
        for event in events {
            let rank: Int
            switch event {
            case .dataChanged: rank = options.change ? 0 : -1
            case .moved(let m): rank = options.change ? 1 : -1; moves.append(m)
            case .threshold(let m, let level):
                moves.append(m)
                rank = options.levels ? (level >= 100 ? 6 : level >= 95 ? 5 : 3) : (options.change ? 1 : -1)
            case .reset(let m):
                moves.append(m)
                rank = options.reset ? 3 : (options.change ? 1 : -1)
            case .error: rank = options.error ? 4 : -1
            }
            if rank >= 0, rank > (best?.rank ?? -1) { best = (rank, event) }
        }
        guard let best else { return nil }
        switch best.event {
        case .dataChanged:
            return .rotate()
        case .error:
            return .shake()
        case .moved:
            return .sweep(moves, colors: options.colors)
        case .threshold(let main, let level):
            let others = moves.filter { $0 != main }
            return options.levels ? .threshold(main, level: level, others: others, colors: options.colors) : .sweep(moves, colors: options.colors)
        case .reset(let main):
            let others = moves.filter { $0 != main }
            return options.reset ? .reset(main, others: others, colors: options.colors) : .sweep(moves, colors: options.colors)
        }
    }
}

/// Ham "meşgul" örneklerinden bir AI aracının çalışmaya başladığını ve durduğunu çıkarır:
/// ilk meşgul örnek = başladı, art arda iki boş örnek = durdu.
struct ActivityTracker: Equatable, Sendable {
    enum Event: Equatable, Sendable {
        case started
        /// `busySamples`: çalışma boyunca görülen meşgul örnek sayısı (kısa kıpırtıları ayırmak için).
        case finished(busySamples: Int)
    }

    private(set) var active = false
    private var idleStreak = 0
    private var busySamples = 0

    mutating func feed(busy: Bool) -> Event? {
        if busy {
            idleStreak = 0
            busySamples += 1
            guard !active else { return nil }
            active = true
            return .started
        }
        guard active else { return nil }
        idleStreak += 1
        guard idleStreak >= 2 else { return nil }
        let worked = busySamples
        active = false
        idleStreak = 0
        busySamples = 0
        return .finished(busySamples: worked)
    }
}
