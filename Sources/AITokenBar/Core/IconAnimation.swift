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
        /// Çizilecek doluluk (nil = karedeki değer). Belirgin görünümde halka boşalıp baştan dolarken kullanılır.
        var arc: Double? = nil
        /// Yayın ucundaki parlak noktanın görünürlüğü, 0…1.
        var tip: Double = 0
        /// Bu halkanın üstünde dönen ışığın saat 12'den saat yönünde açısı (radyan).
        var orbit: Double? = nil
    }

    /// Menü çubuğundaki bir sayının animasyon katmanı (belirgin görünüm).
    struct Number: Equatable, Sendable {
        /// Sayının arkasındaki renkli şerit ve görünürlüğü (0…1).
        var glow: IconTint? = nil
        var glowAlpha: Double = 0
        /// Yazının ölçeği (1 = normal): zıplama.
        var scale: Double = 1
        /// Sayaç gibi dönen değer, yüzde olarak: 13,4 = "13" yukarı çıkarken "14" alttan giriyor. nil = düz yazı.
        var roll: Double? = nil
    }

    /// İlk limitin (5 saat) ve ikinci limitin (hafta) halkası.
    var first = Ring()
    var second = Ring()
    /// İlk ve ikinci limitin menü çubuğundaki sayısı.
    var firstNumber = Number()
    var secondNumber = Number()
    /// Halkaların ölçeği (1 = normal): zıplama.
    var zoom: Double = 1
    /// Halkaların arkasındaki renkli hale ve görünürlüğü (0…1).
    var halo: IconTint? = nil
    var haloAlpha: Double = 0
    /// Halkaları kaplayan dolu yeşil dairenin ölçeği (0 = yok); onay işareti onun üstüne beyaz çizilir.
    var disc: Double = 0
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

/// Art arda tekrarlanan vurgu: her biri `beat` saniye süren, aralarında `gap` saniye bekleme olan `count` vuruş.
/// Yavaş ve tekrarlı olması bilinçli: menü çubuğundaki 18 puntoluk bir simgede tek ve hızlı bir kıpırtı fark edilmiyor.
private struct Beats {
    let start: Double
    let beat: Double
    let gap: Double
    let count: Int

    var end: Double { start + Double(count) * beat + Double(max(0, count - 1)) * gap }

    /// t anındaki vuruşun içindeki konum (0…1); vuruşların dışında (öncesi, arası, sonrası) nil.
    func position(at t: Double) -> Double? {
        let local = t - start
        guard count > 0, local > 0, t < end else { return nil }
        let cycle = beat + gap
        let index = min(count - 1, Int(local / cycle))
        let x = (local - Double(index) * cycle) / beat
        return x > 0 && x < 1 ? x : nil
    }

    /// t anındaki tümsek: 0 → 1 → 0; vuruşların dışında tam 0.
    func bumpValue(at t: Double) -> Double {
        guard let x = position(at: t) else { return 0 }
        let v = bump(x)
        return v < 1e-6 ? 0 : v
    }
}

/// Tek bir olaya bağlı animasyon: yavaş oynar ve vurgusunu tekrarlar ki fark edilsin (varsayılan ayarda 2–4 saniye).
/// `apply`, duran halin üstüne t anındaki değişikliği yazar.
/// macOS her karede simgenin görüntüsünü her ekranın menü çubuğuna yeniden gönderir. Üç ekranlı bir Mac'te
/// ölçülen: hareket sürerken saniyede yaklaşık 0,33 saniye işlemci (8–15 kare/sn arasında kare hızından
/// neredeyse bağımsız), tek tek çizilen karelerde kare başına 40–50 ms. Bu yüzden maliyeti hareketin süresi
/// belirler; değişmeyen kareler (vuruşlar arasındaki beklemeler) bedavadır.
/// Sürenin nereye gittiği (1.28'de profil alındı): neredeyse tamamı AppKit'in öbür ekranlardaki menü çubuğu
/// kopyalarını yenilemesinde (`-[NSStatusItem _updateReplicants]`). Her kopya için düğmenin görünümü değiştirilir;
/// bu, SwiftUI'nin MenuBarExtra denetleyicisini tetikler (düğmenin görüntüsünü ve genişliğini yeniden kurar) ve
/// düğme bit eşleme olarak yeniden çizilir. Kendi çizimimiz (halkalar, yazı) bunun yanında önemsizdir.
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

    /// Vurgunun varsayılan tekrar sayısı ve ayarlanabileceği aralık (Ayarlar → Menü çubuğu animasyonları → Tekrar).
    static let defaultRepeats = 2
    static let repeatRange = 1...3
    static func clamped(_ repeats: Int) -> Int { min(max(repeats, repeatRange.lowerBound), repeatRange.upperBound) }

    /// Veri yenilendi ama yüzdeler aynı: renk geçişi 3 saniye döner.
    static func rotate() -> IconClip {
        let duration = 3.0
        return IconClip(kind: .rotate, duration: duration, fps: 8, priority: 0, phaseAdvance: duration / MenuBarAnimator.period) { t, f in
            f.phase += t / MenuBarAnimator.period
        }
    }

    /// Yüzde değişti: yay eski değerden yenisine yavaşça kayar, sayı birlikte ilerler; değişen halka `repeats` kez
    /// nabız atar. Nabız şart: yüzde bir iki puan değiştiğinde yayın ucu yarım puntodan az oynar, tek başına görünmez.
    /// `bold`: belirgin görünüm (bkz. `Spotlight`); Ayarlar'daki varsayılan budur.
    static func sweep(_ moves: [Move], colors: Bool, repeats: Int = defaultRepeats, bold: Bool = false) -> IconClip {
        if bold { return boldSweep(moves, colors: colors, repeats: repeats) }
        let glide = 1.4
        let pulse = Beats(start: 0.2, beat: 1.0, gap: 0.3, count: clamped(repeats))
        let duration = max(glide, pulse.end)
        // Kare hızını düşürmek maliyeti azaltmıyor (ölçüldü: 8 ve 10 kare/sn aynı işlemci süresini harcıyor, çünkü
        // seyrek karelerin tanesi daha pahalı); bu yüzden akıcı olan seçildi. Maliyeti hareketin süresi belirliyor.
        return IconClip(kind: .sweep, duration: duration, fps: 10, priority: 1, phaseAdvance: 0.05) { t, f in
            let x = t >= duration ? 1 : easeInOut(t / glide)
            for move in moves { place(move, progress: x, colors: colors, in: &f) }
            f.phase += 0.05 * x
            guard t < duration else { return }
            let b = pulse.bumpValue(at: t)
            guard b > 0 else { return }
            for move in moves {
                ring(move.slot, in: &f) { r in
                    r.swell = 1 + 0.5 * b
                    r.hot = 0.45 * b
                }
            }
        }
    }

    /// Bir limit %80, %95 ya da %100 düzeyine çıktı: yay yerine oturur, halka art arda nabız atar ve uyarı rengine
    /// döner. Renkler kapalıysa uyarı rengi animasyonun sonunda geri çekilir.
    static func threshold(_ main: Move, level: Int, others: [Move] = [], colors: Bool, repeats: Int = defaultRepeats, bold: Bool = false) -> IconClip {
        if bold { return boldThreshold(main, level: level, others: others, colors: colors, repeats: repeats) }
        let kind: Kind = level >= 100 ? .full : level >= 95 ? .critical : .warn
        let n = clamped(repeats)
        let settle = kind == .warn ? 0.9 : kind == .critical ? 0.7 : 0.8
        // Uyarı: sakin ve geniş nabız. Kritik: daha sık, daha çok. Doldu: beyaza parlar, sonra solar.
        let pulse: Beats
        switch kind {
        case .warn: pulse = Beats(start: settle, beat: 0.8, gap: 0.25, count: n + 1)
        case .critical: pulse = Beats(start: settle, beat: 0.6, gap: 0.2, count: n + 2)
        default: pulse = Beats(start: settle, beat: 0.6, gap: 0.25, count: n + 1)
        }
        let dim = 0.6, back = 0.4
        let duration = kind == .full ? pulse.end + dim : pulse.end
        let tint: IconTint = kind == .warn ? .amber : .red
        let priority = kind == .full ? 6 : kind == .critical ? 5 : 3
        return IconClip(kind: kind, duration: duration, fps: 10, priority: priority) { t, f in
            let x = t >= duration ? 1 : easeOut(t / settle)
            place(main, progress: x, colors: colors, in: &f)
            for move in others { place(move, progress: t >= duration ? 1 : easeInOut(t / 1.4), colors: colors, in: &f) }
            // Son kare, duran halle birebir aynıdır.
            guard t < duration else { return }
            // Renkler kapalıyken son 0,4 saniyede renk geçişine geri dön.
            let release = colors ? 1 : 1 - easeOut((t - (duration - back)) / back)
            // Halkanın animasyondan önceki rengi: %80'i aşmış bir halka kırmızıya turuncudan geçer.
            let before = colors ? IconLook.ring(for: main.from, colors: true).tint : nil
            let b = pulse.bumpValue(at: t)
            ring(main.slot, in: &f) { r in
                var mix: Double
                switch kind {
                case .warn:
                    mix = easeOut((t - settle) / 0.6) * release
                    r.swell = 1 + 0.40 * b
                    r.fade = 0
                case .critical:
                    mix = easeOut((t - settle) / 0.4) * release
                    r.swell = 1 + 0.48 * b
                    r.fade = 0
                default:
                    mix = unit(t / settle) * release
                    r.hot = b
                    r.swell = 1 + 0.25 * b
                    r.fade = 0.45 * easeInOut((t - pulse.end) / dim) * release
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

    /// Pencere sıfırlandı: yay yavaşça geri sarılır, ardından `repeats` kez parıltı çıkar.
    static func reset(_ main: Move, others: [Move] = [], colors: Bool, repeats: Int = defaultRepeats, bold: Bool = false) -> IconClip {
        if bold { return boldReset(main, others: others, colors: colors, repeats: repeats) }
        let unwind = 1.6
        let spark = Beats(start: unwind, beat: 0.8, gap: 0.25, count: clamped(repeats))
        let duration = spark.end
        return IconClip(kind: .reset, duration: duration, fps: 10, priority: 3) { t, f in
            place(main, progress: t >= duration ? 1 : easeInOut(t / unwind), colors: colors, in: &f)
            for move in others { place(move, progress: t >= duration ? 1 : easeInOut(t / 1.4), colors: colors, in: &f) }
            if t < duration, let k = spark.position(at: t) { f.look.sparkle = k }
        }
    }

    /// Bir kaynak hata verdi: simge `repeats` kez sarsılır, ardından varsa köşe rozeti belirir.
    /// `demoBadge`: önizlemede, gerçek bir hata yokken gösterilecek rozet.
    static func shake(demoBadge: IconTint? = nil, repeats: Int = defaultRepeats, bold: Bool = false) -> IconClip {
        if bold { return boldShake(demoBadge: demoBadge, repeats: repeats) }
        let wobble = Beats(start: 0, beat: 0.6, gap: 0.4, count: clamped(repeats))
        let appear = 0.5
        let duration = wobble.end + appear
        return IconClip(kind: .shake, duration: duration, fps: 15, priority: 4) { t, f in
            if f.look.badge == nil { f.look.badge = demoBadge }
            guard t < duration else { return }
            if let x = wobble.position(at: t) { f.look.shift = 1.7 * sin(2 * Double.pi * 3 * x) * (1 - x) }
            if f.look.badge != nil { f.look.badgeScale = t < wobble.end ? 0 : pop((t - wobble.end) / appear) }
        }
    }

    /// Köşe rozeti ilk kez belirdi: büyüyerek gelir, sonra dikkat çekmek için birkaç kez daha kabarır.
    static func badge(demo: IconTint? = nil, repeats: Int = defaultRepeats) -> IconClip {
        let appear = 0.6
        let pulse = Beats(start: appear + 0.3, beat: 0.6, gap: 0.3, count: clamped(repeats) - 1)
        let duration = pulse.count > 0 ? pulse.end : appear
        return IconClip(kind: .badge, duration: duration, fps: 10, priority: 2) { t, f in
            if f.look.badge == nil { f.look.badge = demo }
            guard t < duration else { return }
            f.look.badgeScale = t < appear ? pop(t / appear) : 1 + 0.4 * pulse.bumpValue(at: t)
        }
    }

    /// AI aracı durdu: halkalar geri çekilir, onay işareti `repeats` kez çizilir, simge eski haline döner.
    static func done(repeats: Int = defaultRepeats, bold: Bool = false) -> IconClip {
        if bold { return boldDone(repeats: repeats) }
        let n = clamped(repeats)
        let draw = 0.6, stay = 0.9, erase = 0.2, leave = 0.4
        let cycle = draw + stay + erase
        // Son çizimden sonra işaret silinmez, halkalarla birlikte kaybolur.
        let lastHold = Double(n - 1) * cycle + draw + stay
        let duration = lastHold + leave
        return IconClip(kind: .done, duration: duration, fps: 10, priority: 2) { t, f in
            guard t < duration else { return }
            let out = 1 - unit((t - lastHold) / leave)
            let index = min(n - 1, Int(t / cycle))
            let local = t - Double(index) * cycle
            var mark = local < draw ? easeOut(local / draw) : 1
            if index < n - 1, local > draw + stay { mark = 1 - unit((local - draw - stay) / erase) }
            f.look.check = mark * out
            f.look.fade = max(f.look.fade, 0.72 * easeOut(t / draw) * out)
        }
    }

    /// Kural tablosu modeli değiştirdi: halkalar kendi ekseninde `repeats` tur döner.
    static func flip(repeats: Int = defaultRepeats, bold: Bool = false) -> IconClip {
        let turn = Beats(start: 0, beat: 1.0, gap: 0.3, count: clamped(repeats))
        let duration = turn.end
        return IconClip(kind: .flip, duration: duration, fps: 12, priority: 2, phaseAdvance: 0.5) { t, f in
            f.phase += 0.5 * unit(t / duration)
            guard t < duration, let x = turn.position(at: t) else { return }
            f.look.flip = cos(2 * Double.pi * x)
            // Belirgin görünüm: her turda mavi hale ve zıplama.
            let hop = bold ? turn.bumpValue(at: t) : 0
            if hop > 0 {
                f.look.halo = .blue
                f.look.haloAlpha = hop
                f.look.zoom = 1 + 0.12 * hop
            }
        }
    }

    // MARK: Belirgin görünüm

    /// Menü çubuğunda yazan tam sayı yüzde.
    private static func shown(_ fraction: Double) -> Double { (fraction * 100).rounded() }

    private static func number(_ slot: Int, in f: inout IconFrame, _ change: (inout IconLook.Number) -> Void) {
        if slot == 0 { change(&f.look.firstNumber) } else { change(&f.look.secondNumber) }
    }

    /// Değişen sayının arkasındaki şeridin rengi: dolmakta olan limitte halkayla aynı uyarı rengi; yoksa artışta
    /// mavi, düşüşte yeşil.
    private static func accent(for move: Move, colors: Bool) -> IconTint {
        if colors {
            let level = IconLook.level(move.to)
            if level >= 95 { return .red }
            if level >= 80 { return .amber }
        }
        return move.to < move.from ? .green : .blue
    }

    /// Belirgin görünümün ortak katmanı. İnce bir vurgu (yayın yarım punto kayması, halkanın kalınlaşması) menü
    /// çubuğunda fark edilmiyor; bu yüzden hareketin alanı büyütüldü ve sayılar da canlandırıldı:
    /// değişen sayının arkasında renkli bir şerit belirir, rakamlar sayaç gibi eski değerden yenisine döner,
    /// halka boşalıp yeni değere baştan dolar, ardından sayı ve halkalar `beats` boyunca zıplar; sonda şerit söner.
    /// Hareketin büyüklüğü değişimin büyüklüğüne bağlı değildir: bir puanlık değişim de aynı gösteriyi alır.
    private struct Spotlight {
        /// Şeridin belirme süresi.
        let intro: Double
        /// Rakamların dönmeye (ve halkanın dolmaya) başladığı ve bittiği an.
        let rollStart: Double
        let rollEnd: Double
        /// Yerine oturduktan sonraki zıplamalar.
        let beats: Beats
        /// Şeridin sönme süresi.
        let outro: Double

        var duration: Double { beats.end + outro }

        /// Değerin eski halden yenisine ilerleyişi, 0…1.
        func progress(at t: Double) -> Double {
            t >= rollEnd ? 1 : easeInOut((t - rollStart) / (rollEnd - rollStart))
        }

        /// Sayının katmanı: şerit, dönen rakamlar, zıplama. Halkalar da sayıyla birlikte zıplar.
        func apply(_ move: Move, tint: IconTint, at t: Double, to f: inout IconFrame) {
            guard t < duration else { return }
            let alpha = min(easeOut(t / intro), 1 - easeInOut((t - beats.end) / outro))
            let x = progress(at: t)
            let from = IconClip.shown(move.from), to = IconClip.shown(move.to)
            let hop = beats.bumpValue(at: t)
            IconClip.number(move.slot, in: &f) { n in
                if alpha > 0 {
                    n.glow = tint
                    n.glowAlpha = alpha
                }
                if x > 0, x < 1, from != to { n.roll = from + (to - from) * x }
                n.scale = 1 + 0.26 * hop
            }
            f.look.zoom = max(f.look.zoom, 1 + 0.13 * hop)
        }

        /// Halka önce boşalır; sonra bir ışık halkanın çevresinde tam bir tur atıp yayın yeni ucunda durur ve geçtiği
        /// yeri doldurur. Böylece %14 gibi küçük bir değerde de halkanın tamamında hareket görülür.
        func refill(_ move: Move, at t: Double, to f: inout IconFrame) {
            guard t < duration, t > rollStart else { return }
            let span = rollEnd - rollStart, empty = 0.2 * span
            let local = t - rollStart
            IconClip.ring(move.slot, in: &f) { r in
                if local < empty {
                    let u = local / empty
                    r.arc = move.from * (1 - u * u)
                } else if t < rollEnd {
                    let turns = (1 + move.to) * easeInOut((local - empty) / (span - empty))
                    r.arc = min(turns, move.to)
                    r.orbit = 2 * Double.pi * turns
                } else {
                    r.tip = max(0, 1 - (t - rollEnd) / 0.3)
                }
            }
        }
    }

    private static func boldSweep(_ moves: [Move], colors: Bool, repeats: Int) -> IconClip {
        let spot = Spotlight(intro: 0.3, rollStart: 0.2, rollEnd: 1.9,
                             beats: Beats(start: 2.0, beat: 0.75, gap: 0.25, count: clamped(repeats)), outro: 0.45)
        let duration = spot.duration
        return IconClip(kind: .sweep, duration: duration, fps: 15, priority: 1, phaseAdvance: 0.05) { t, f in
            let x = t >= duration ? 1 : spot.progress(at: t)
            for move in moves { place(move, progress: x, colors: colors, in: &f) }
            // Renk geçişi bir tam tur döner (kalıcı ilerleme yine 0,05).
            f.phase += 1.05 * x
            guard t < duration else { return }
            let hop = spot.beats.bumpValue(at: t)
            for move in moves {
                spot.refill(move, at: t, to: &f)
                spot.apply(move, tint: accent(for: move, colors: colors), at: t, to: &f)
                if hop > 0 {
                    ring(move.slot, in: &f) { r in
                        r.swell = 1 + 0.5 * hop
                        r.hot = 0.5 * hop
                    }
                }
            }
        }
    }

    private static func boldThreshold(_ main: Move, level: Int, others: [Move], colors: Bool, repeats: Int) -> IconClip {
        let kind: Kind = level >= 100 ? .full : level >= 95 ? .critical : .warn
        let n = clamped(repeats)
        let tint: IconTint = kind == .warn ? .amber : .red
        let beats: Beats
        switch kind {
        case .warn: beats = Beats(start: 2.0, beat: 0.8, gap: 0.25, count: n + 1)
        case .critical: beats = Beats(start: 2.0, beat: 0.6, gap: 0.2, count: n + 2)
        default: beats = Beats(start: 2.0, beat: 0.65, gap: 0.25, count: n + 1)
        }
        let spot = Spotlight(intro: 0.3, rollStart: 0.2, rollEnd: 1.9, beats: beats, outro: 0.5)
        let duration = spot.duration
        let priority = kind == .full ? 6 : kind == .critical ? 5 : 3
        return IconClip(kind: kind, duration: duration, fps: 15, priority: priority) { t, f in
            let x = t >= duration ? 1 : spot.progress(at: t)
            place(main, progress: x, colors: colors, in: &f)
            for move in others { place(move, progress: x, colors: colors, in: &f) }
            // Son kare, duran halle birebir aynıdır.
            guard t < duration else { return }
            let hop = beats.bumpValue(at: t)
            // Renkler kapalıyken uyarı rengi sonda geri çekilir.
            let release = colors ? 1 : 1 - easeInOut((t - beats.end) / spot.outro)
            let before = colors ? IconLook.ring(for: main.from, colors: true).tint : nil
            spot.refill(main, at: t, to: &f)
            ring(main.slot, in: &f) { r in
                var mix = easeOut((t - spot.rollStart) / (spot.rollEnd - spot.rollStart)) * release
                if before == tint { mix = 1 }
                var next: IconLook.Ring
                if mix <= 0 {
                    next = IconLook.Ring(tint: before, tintMix: before == nil ? 0 : 1)
                } else if mix >= 1 {
                    next = IconLook.Ring(tint: tint, tintMix: 1)
                } else {
                    next = IconLook.Ring(tint: tint, tintMix: mix, under: before)
                }
                next.arc = r.arc
                next.tip = r.tip
                next.swell = 1 + 0.5 * hop
                next.hot = (kind == .full ? 1 : 0.5) * hop
                if kind == .full { next.fade = 0.45 * easeInOut((t - beats.end) / spot.outro) * release }
                r = next
            }
            spot.apply(main, tint: tint, at: t, to: &f)
            for move in others {
                spot.refill(move, at: t, to: &f)
                spot.apply(move, tint: accent(for: move, colors: colors), at: t, to: &f)
            }
            if hop > 0 {
                f.look.halo = tint
                f.look.haloAlpha = hop
            }
            // Kritik ve dolu: her vuruşta simge de sarsılır.
            if kind != .warn, let k = beats.position(at: t) { f.look.shift = 1.6 * sin(2 * Double.pi * 2 * k) * (1 - k) }
        }
    }

    private static func boldReset(_ main: Move, others: [Move], colors: Bool, repeats: Int) -> IconClip {
        let spark = Beats(start: 2.0, beat: 0.8, gap: 0.25, count: clamped(repeats))
        let spot = Spotlight(intro: 0.3, rollStart: 0.2, rollEnd: 1.9, beats: spark, outro: 0.45)
        let duration = spot.duration
        return IconClip(kind: .reset, duration: duration, fps: 15, priority: 3) { t, f in
            // Yay boşalıp dolmaz, geri sarılır; rakamlar aşağı doğru döner.
            let x = t >= duration ? 1 : spot.progress(at: t)
            place(main, progress: x, colors: colors, in: &f)
            for move in others { place(move, progress: x, colors: colors, in: &f) }
            // Renk geçişi geriye doğru bir tam tur döner.
            f.phase -= x
            guard t < duration else { return }
            if let k = spark.position(at: t) { f.look.sparkle = k }
            spot.apply(main, tint: .green, at: t, to: &f)
            for move in others { spot.apply(move, tint: accent(for: move, colors: colors), at: t, to: &f) }
            let hop = spark.bumpValue(at: t)
            if hop > 0 {
                f.look.halo = .green
                f.look.haloAlpha = hop
            }
        }
    }

    private static func boldShake(demoBadge: IconTint?, repeats: Int) -> IconClip {
        let wobble = Beats(start: 0, beat: 0.7, gap: 0.35, count: clamped(repeats))
        let appear = 0.5
        let duration = wobble.end + appear
        return IconClip(kind: .shake, duration: duration, fps: 15, priority: 4) { t, f in
            if f.look.badge == nil { f.look.badge = demoBadge }
            guard t < duration else { return }
            if let x = wobble.position(at: t) { f.look.shift = 2.0 * sin(2 * Double.pi * 3 * x) * (1 - x) }
            let flash = wobble.bumpValue(at: t)
            if flash > 0 {
                f.look.halo = .red
                f.look.haloAlpha = flash
            }
            if f.look.badge != nil { f.look.badgeScale = t < wobble.end ? 0 : pop((t - wobble.end) / appear) }
        }
    }

    /// Halkaların üstünde dolu yeşil bir daire büyüyerek gelir, içine beyaz onay işareti çizilir; `repeats` kez.
    private static func boldDone(repeats: Int) -> IconClip {
        let n = clamped(repeats)
        let grow = 0.45, draw = 0.45, stay = 0.8, shrink = 0.25, leave = 0.4
        let cycle = grow + draw + stay + shrink
        // Son gösterimde daire küçülmeden bekler, sonra yumuşakça gider.
        let lastHold = Double(n - 1) * cycle + grow + draw + stay
        let duration = lastHold + leave
        return IconClip(kind: .done, duration: duration, fps: 15, priority: 2) { t, f in
            guard t < duration else { return }
            let index = min(n - 1, Int(t / cycle))
            let local = t - Double(index) * cycle
            // Daire hafifçe taşıp yerine oturur.
            var disc = local < grow ? pop(local / grow) : 1
            if disc > 1 { disc = 1 + (disc - 1) * 0.5 }
            var mark = local < grow ? 0 : easeOut((local - grow) / draw)
            if index < n - 1, local > grow + draw + stay {
                let out = 1 - unit((local - grow - draw - stay) / shrink)
                disc *= out
                mark *= out
            }
            if t > lastHold {
                let out = 1 - easeInOut((t - lastHold) / leave)
                disc *= out
                mark *= out
            }
            f.look.disc = disc
            f.look.check = mark
        }
    }

    /// "AI çalışıyor" soluk alışının sabit süreli hali (önizleme).
    static func breath(seconds: TimeInterval) -> IconClip {
        IconClip(kind: .breath, duration: seconds, fps: 1 / MenuBarAnimator.breathStep, priority: 2) { t, f in
            f.look.fade = max(f.look.fade, t >= seconds ? 0 : MenuBarAnimator.breath(at: t))
        }
    }

    /// "AI çalışıyor" dönen ışığının önizlemesi (belirgin görünüm): dış halkada art arda `laps` tur.
    static func orbit(laps: Int) -> IconClip {
        let lap = MenuBarAnimator.workLap, pause = 0.7
        let duration = Double(laps) * lap + Double(max(0, laps - 1)) * pause
        return IconClip(kind: .breath, duration: duration, fps: MenuBarAnimator.workFPS, priority: 2) { t, f in
            guard t < duration else { return }
            let local = t.truncatingRemainder(dividingBy: lap + pause)
            if local < lap { f.look.comet = MenuBarAnimator.workOrbit(at: local) }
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
        /// Vurgunun tekrar sayısı (1…3).
        var repeats = IconClip.defaultRepeats
        /// Belirgin görünüm: sayılar da canlanır (Ayarlar → Menü çubuğu animasyonları → Görünüm).
        var bold = false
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
            return .shake(repeats: options.repeats, bold: options.bold)
        case .moved:
            return .sweep(moves, colors: options.colors, repeats: options.repeats, bold: options.bold)
        case .threshold(let main, let level):
            let others = moves.filter { $0 != main }
            return options.levels ? .threshold(main, level: level, others: others, colors: options.colors, repeats: options.repeats, bold: options.bold)
                : .sweep(moves, colors: options.colors, repeats: options.repeats, bold: options.bold)
        case .reset(let main):
            let others = moves.filter { $0 != main }
            return options.reset ? .reset(main, others: others, colors: options.colors, repeats: options.repeats, bold: options.bold)
                : .sweep(moves, colors: options.colors, repeats: options.repeats, bold: options.bold)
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
