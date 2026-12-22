import SwiftUI
import AppKit

// Tasarım ilkesi: iki halka, gerisi sessiz. Renk yalnızca halkalarda (Ayarlar'dan kapatılabilir);
// gerisinde ikon yok, çizgi yok — hiyerarşi boyut, ağırlık ve boşlukla kurulur.
// Dış halka = 5 saatlik limit, iç halka = haftalık limit (Apple Watch etkinlik halkaları gibi).

enum Pct {
    /// Yalnızca sayı; "%" işareti ayrı, küçük ve sol üstte çizilir.
    static func number(_ fraction: Double?) -> String? {
        fraction.map { "\(Int(($0 * 100).rounded()))" }
    }

    static func text(_ fraction: Double?) -> String {
        number(fraction).map { L("%\($0)", "\($0)%", es: "\($0) %", fr: "\($0) %", de: "\($0) %", zh: "\($0)%") } ?? "—"
    }

    /// "2 sa 14 dk" / "3 gün 5 sa"
    static func span(minutes mins: Int) -> String {
        let d = mins / 1440, h = (mins % 1440) / 60, m = mins % 60
        if d > 0 { return L("\(d) gün \(h) sa", "\(d)d \(h)h", es: "\(d) d \(h) h", fr: "\(d) j \(h) h", de: "\(d) T. \(h) Std.", zh: "\(d)天\(h)小时") }
        if h > 0 { return L("\(h) sa \(m) dk", "\(h)h \(m)m", es: "\(h) h \(m) min", fr: "\(h) h \(m) min", de: "\(h) Std. \(m) Min.", zh: "\(h)小时\(m)分") }
        return L("\(m) dk", "\(m)m", es: "\(m) min", fr: "\(m) min", de: "\(m) Min.", zh: "\(m)分钟")
    }

    /// Menü çubuğu için kısa süre: bir günden azsa "2:14" (saat:dakika), fazlaysa "2 gün 18 sa".
    static func compact(minutes mins: Int) -> String {
        mins >= 1440 ? span(minutes: mins) : "\(mins / 60):" + String(format: "%02d", mins % 60)
    }

    static func compactRemaining(until date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let mins = Int(date.timeIntervalSince(now) / 60)
        return mins > 0 ? compact(minutes: mins) : nil
    }

    static func remaining(until date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let mins = Int(date.timeIntervalSince(now) / 60)
        return mins > 0 ? span(minutes: mins) : nil
    }

    /// Geçen süre; bir dakikadan azsa nil.
    static func age(since date: Date) -> String? {
        let mins = Int(-date.timeIntervalSinceNow / 60)
        return mins > 0 ? span(minutes: mins) : nil
    }

    /// "2 sa 14 dk sonra sıfırlanır"
    static func resetText(until date: Date?, now: Date = Date()) -> String? {
        remaining(until: date, now: now).map { left in L("\(left) sonra sıfırlanır", "resets in \(left)", es: "se reinicia en \(left)", fr: "réinit. dans \(left)", de: "Reset in \(left)", zh: "\(left)后重置") }
    }
}

/// Menü çubuğu öğesinin görüntüsü: halkalar, sayılar, rozet ve o anki animasyon karesi.
/// Görüntü `StatusItemController` tarafından doğrudan düğmeye yazılır (SwiftUI `MenuBarExtra` kullanılmaz; bkz. orada).
@MainActor
enum MenuBarLabel {
    static let showResetKey = "menubar.showReset"
    static let contentKey = "menubar.content"
    /// Menü çubuğunda halkaların yanında hangi sayılar yazsın? (Ayarlar → Genel)
    enum Content: String, CaseIterable {
        case both, first, second, rings

        /// Yazılacak sayılar. Kaynağın tek limiti varsa "ikinci" seçimi de onu gösterir.
        func numbers(first: Double?, second: Double?, single: Bool) -> [Double?] {
            switch self {
            case .both: return single ? [first] : [first, second]
            case .first: return [first]
            case .second: return [single ? first : second]
            case .rings: return []
            }
        }

        /// Yazılan sayıların hangi limite ait olduğu (0 = ilk, 1 = ikinci); `numbers` ile aynı sırada.
        func slots(single: Bool) -> [Int] {
            switch self {
            case .both: return single ? [0] : [0, 1]
            case .first: return [0]
            case .second: return [single ? 0 : 1]
            case .rings: return []
            }
        }
    }
    /// Köşe rozeti: kırmızı = bir kaynak hata veriyor, turuncu = servis kesintisi, mavi = yeni sürüm var.
    static func badge(error: Bool, incident: Bool, update: Bool) -> IconTint? {
        error ? .red : incident ? .amber : update ? .blue : nil
    }

    /// O anki görüntü ve imleç üstü yazısı. Ayarlar doğrudan UserDefaults'tan okunur.
    static func render(store: UsageStore, updater: Updater, animator: MenuBarAnimator) -> (image: NSImage, tip: String) {
        let d = UserDefaults.standard
        let motion = d.string(forKey: MenuBarAnimator.modeKey) ?? MenuBarAnimator.Mode.refresh.rawValue
        let levelColors = d.object(forKey: MenuBarAnimator.colorsKey) as? Bool ?? true
        let showBadge = d.object(forKey: MenuBarAnimator.badgeKey) as? Bool ?? true
        let showReset = d.bool(forKey: showResetKey)
        // Üstte gösterilen ilk kaynağın ilk iki limiti (varsayılan: Claude'un 5 saat ve hafta limiti).
        let group = store.menuBarGroup
        let shown = Array((group?.windows ?? []).prefix(2))
        let five = shown.first?.window.fraction, week = shown.dropFirst().first?.window.fraction
        let single = shown.count == 1
        let tip = shown.map { "\($0.name) \(Pct.text($0.window.fraction))" }.joined(separator: " · ")
        let colored = motion != MenuBarAnimator.Mode.off.rawValue
        let dark = colored && MenuBarAnimator.menuBarIsDark
        let left = showReset ? Pct.compactRemaining(until: shown.first?.window.resetsAt) : nil
        let mode = Content(rawValue: d.string(forKey: contentKey) ?? "") ?? .both
        let stale = store.menuBarStale
        let badge = showBadge ? Self.badge(error: store.iconError, incident: !store.issues.isEmpty, update: updater.available != nil) : nil
        // Duran hal: değerler, doluluk rengi ve rozet. Animasyon bunun üstüne eklenir.
        let rest = IconFrame(first: five, second: week,
                             look: IconLook.rest(first: five, second: week, colors: colored && levelColors, badge: badge))
        animator.attach(rest: rest)
        let f = animator.current()
        let image = RingImage.label(outer: f.first, inner: f.second, single: single,
                                    style: colored ? .color(phase: f.phase, dark: dark) : .template, note: left,
                                    numbers: mode.numbers(first: f.first, second: f.second, single: single),
                                    slots: mode.slots(single: single), dim: stale, look: f.look)
        return (image, group.map { "\($0.name): \(tip)" } ?? "AI Token Bar")
    }
}

/// Menü çubuğu için iç içe iki halka. SwiftUI şekilleri orada güvenilir çizilmediğinden
/// şablon (template) NSImage olarak üretilir; açık/koyu menü çubuğuna kendisi uyar.
enum RingImage {
    /// `.template`: tek renk, menü çubuğu rengine kendisi uyar.
    /// `.color`: halkalar renk geçişli; yazı rengi menü çubuğunun koyu/açık olmasına göre seçilir.
    enum Style {
        case template
        case color(phase: Double, dark: Bool)
    }

    static func make(outer: Double, inner: Double, diameter: CGFloat = 18) -> NSImage {
        let lineWidth: CGFloat = 2.4, gap: CGFloat = 1.2
        let image = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let outerRadius = (diameter - lineWidth) / 2
            ring(center: center, radius: outerRadius, lineWidth: lineWidth, fraction: outer)
            ring(center: center, radius: outerRadius - lineWidth - gap, lineWidth: lineWidth, fraction: inner)
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Halkalar + iki sayı, tek şablon görsel. Sayı önde; "%" küçük, soluk ve sol üstte.
    /// (Menü çubuğu etiketinde karışık yazı boyutu güvenilir olmadığından metin de burada çizilir.)
    /// `outer`: ilk limit (5 saat), `inner`: ikinci (hafta) — yazı bu sırayla; halkalarda ise ilk limit içte çizilir.
    /// `single`: kaynağın tek limiti varsa ikinci sayı yazılmaz.
    /// `note`: sayılardan sonra küçük ve soluk yazılır (ilk limitin sıfırlanmasına kalan süre).
    /// `numbers`: yazılacak sayılar (nil ise ikisi de; boşsa yalnızca halkalar). `dim`: veri bayat, yazı soluk çizilir.
    /// `look`: uyarı rengi, nabız, rozet gibi görsel katman (animasyon ve duran hal).
    /// Görsel her zaman 22 punto yüksekliğindedir (menü çubuğunun tamamı) ve solda 2 punto pay bırakır:
    /// sarsıntı, parıltı ve kalınlaşan halka kırpılmaz, animasyon sırasında genişlik de değişmez.
    /// `slots`: yazılan sayıların hangi limite ait olduğu (0 = ilk, 1 = ikinci); sayıların animasyonu buna göre seçilir.
    static func label(outer: Double?, inner: Double?, single: Bool = false, style: Style = .template, note: String? = nil,
                      numbers: [Double?]? = nil, slots: [Int]? = nil, dim: Bool = false, look: IconLook = IconLook()) -> NSImage {
        let ink: NSColor
        switch style {
        case .template: ink = .black
        case .color(_, let dark): ink = dark ? .white : .black
        }
        let ringSize: CGFloat = 18, gap: CGFloat = 5
        // Tür açıkça yazılı: eski Swift derleyicileri (CI) bu ifadeyi kendisi çözemiyor.
        let shown: [Double?] = numbers ?? (single ? [outer] : [outer, inner])
        let owners: [Int] = slots ?? (single ? [0] : [0, 1])
        let textInk = dim ? ink.withAlphaComponent(0.45) : ink
        let noteInk = ink.withAlphaComponent(0.6)
        // Her sayının animasyon katmanı. Tek renk (şablon) görünümde animasyon yoktur.
        var layers: [IconLook.Number] = []
        for i in shown.indices {
            var layer = IconLook.Number()
            if case .color = style, i < owners.count, shown[i] != nil { layer = owners[i] == 0 ? look.firstNumber : look.secondNumber }
            layers.append(layer)
        }
        // Yerleşimi belirleyen rakamlar: sayaç dönerken en yakın tam sayı.
        var strings: [String?] = []
        for i in shown.indices {
            if let roll = layers[i].roll { strings.append("\(Int(roll.rounded()))") } else { strings.append(Pct.number(shown[i])) }
        }
        let plain = caption(strings, inks: Array(repeating: textInk, count: strings.count), note: note, noteInk: noteInk)
        let text = plain.text
        let textSize = text.size()
        // Sayı varsa sağda da pay bırakılır: renkli şerit ve büyüyen sayı kırpılmasın.
        let width: CGFloat = inset + ringSize + (text.length == 0 ? inset : gap + ceil(textSize.width) + (shown.isEmpty ? 0 : trail))
        let size = NSSize(width: width, height: barHeight)
        // Halkalarda iç = ilk limit (5 saat), dış = ikinci (hafta). Tek limit varsa dış halkada gösterilir.
        let ringOuter = single ? outer : inner, ringInner = single ? nil : outer
        let lookOuter = single ? look.first : look.second
        let lookInner = single ? IconLook.Ring() : look.first
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let lineWidth: CGFloat = 2.4, ringGap: CGFloat = 1.2
            let box = NSPoint(x: inset, y: (barHeight - ringSize) / 2)
            let home = NSPoint(x: box.x + ringSize / 2, y: box.y + ringSize / 2)
            let center = NSPoint(x: home.x + CGFloat(look.shift), y: home.y)
            let outerRadius = (ringSize - lineWidth) / 2
            if case .color = style, let halo = look.halo, look.haloAlpha > 0 {
                // Halkaların arkasındaki renkli hale.
                halo.color.withAlphaComponent(CGFloat(0.4 * min(1, look.haloAlpha))).setFill()
                NSBezierPath(ovalIn: NSRect(x: center.x - 10.5, y: center.y - 10.5, width: 21, height: 21)).fill()
            }
            ctx.saveGState()
            if look.zoom != 1 {
                // Zıplama: halkalar merkezinden büyür.
                let k = CGFloat(look.zoom)
                ctx.translateBy(x: center.x, y: center.y)
                ctx.scaleBy(x: k, y: k)
                ctx.translateBy(x: -center.x, y: -center.y)
            }
            if look.flip != 1 {
                // Kendi ekseninde dönüş: yatay ölçek 1 → -1 → 1 (tam sıfırda çizgi kaybolmasın).
                let scale = CGFloat(abs(look.flip) < 0.06 ? 0.06 : look.flip)
                ctx.translateBy(x: center.x, y: 0)
                ctx.scaleBy(x: scale, y: 1)
                ctx.translateBy(x: -center.x, y: 0)
            }
            if case .color(let rawPhase, _) = style {
                let phase = rawPhase - floor(rawPhase)
                colorRing(ctx, center: center, radius: outerRadius, lineWidth: lineWidth, fraction: lookOuter.arc ?? ringOuter ?? 0, phase: phase, ink: ink, look: lookOuter, fade: look.fade)
                colorRing(ctx, center: center, radius: outerRadius - lineWidth - ringGap, lineWidth: lineWidth, fraction: lookInner.arc ?? ringInner ?? 0, phase: 1 - phase, ink: ink, look: lookInner, fade: look.fade)
                if let angle = look.comet { comet(center: center, radius: outerRadius, lineWidth: lineWidth, angle: angle) }
                if let angle = lookOuter.orbit { comet(center: center, radius: outerRadius, lineWidth: lineWidth, angle: angle) }
                if let angle = lookInner.orbit { comet(center: center, radius: outerRadius - lineWidth - ringGap, lineWidth: lineWidth, angle: angle) }
            } else {
                ring(center: center, radius: outerRadius, lineWidth: lineWidth, fraction: ringOuter ?? 0)
                ring(center: center, radius: outerRadius - lineWidth - ringGap, lineWidth: lineWidth, fraction: ringInner ?? 0)
            }
            ctx.restoreGState()
            if case .color = style {
                if let k = look.sparkle { sparkle(center: home, progress: k) }
                if look.disc > 0 {
                    // Dolu yeşil daire: onay işareti onun üstüne beyaz çizilir.
                    let r = 9 * CGFloat(min(look.disc, 1.2))
                    IconTint.green.color.setFill()
                    NSBezierPath(ovalIn: NSRect(x: home.x - r, y: home.y - r, width: r * 2, height: r * 2)).fill()
                }
                if look.check > 0 { check(box: box, progress: look.check, color: look.disc > 0 ? white : IconTint.green.color) }
            }
            if let tint = look.badge, look.badgeScale > 0 {
                let template: Bool
                if case .template = style { template = true } else { template = false }
                badge(ctx, box: box, color: template ? .black : tint.color, scale: CGFloat(look.badgeScale))
            }
            let origin = NSPoint(x: inset + ringSize + gap, y: (barHeight - textSize.height) / 2)
            if layers.allSatisfy({ $0 == IconLook.Number() }) {
                text.draw(at: origin)
            } else {
                drawNumbers(ctx, plain: plain, strings: strings, layers: layers, ink: textInk, note: note, noteInk: noteInk,
                            origin: origin, canvas: CGRect(origin: .zero, size: size))
            }
            return true
        }
        if case .template = style { image.isTemplate = true }
        return image
    }

    /// Etiketin yazısı ve her sayının yazı içindeki yeri.
    private struct Caption {
        let text: NSAttributedString
        /// Her sayının tamamı (rakamlar ve "%") ve yalnızca rakamları.
        let spans: [NSRange]
        let digits: [NSRange]

        /// Yazının başından `index`inci karaktere kadarki genişlik.
        func x(_ index: Int) -> CGFloat {
            index <= 0 ? 0 : text.attributedSubstring(from: NSRange(location: 0, length: index)).size().width
        }
    }

    /// Sayılar, aralarındaki boşluk ve sondaki not. `strings[i]` nil ise "—" yazılır.
    private static func caption(_ strings: [String?], inks: [NSColor], note: String?, noteInk: NSColor) -> Caption {
        let text = NSMutableAttributedString()
        var spans: [NSRange] = [], digits: [NSRange] = []
        for (i, string) in strings.enumerated() {
            if i > 0 { text.append(NSAttributedString(string: "  ", attributes: [.font: NSFont.systemFont(ofSize: 13)])) }
            let piece = value(string, ink: inks[i])
            spans.append(NSRange(location: text.length, length: piece.text.length))
            digits.append(NSRange(location: text.length + piece.digits.location, length: piece.digits.length))
            text.append(piece.text)
        }
        if let note {
            text.append(NSAttributedString(string: (strings.isEmpty ? "" : "  ") + note, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                .foregroundColor: noteInk,
                .baselineOffset: 1,
            ]))
        }
        return Caption(text: text, spans: spans, digits: digits)
    }

    /// Animasyonlu sayılar (belirgin görünüm): arkada renkli şerit, sayaç gibi dönen rakamlar ve zıplama.
    /// Hareket etmeyen her şey (öbür sayı, not) duran haldeki gibi tek seferde çizilir; animasyonlu sayının sütunu
    /// ayrı çizilir. Dönen rakamlar için aynı yazının iki hali (alt ve üst değer) sütuna kırpılıp kaydırılır;
    /// böylece yerleşim duran halle birebir aynı kalır.
    private static func drawNumbers(_ ctx: CGContext, plain: Caption, strings: [String?], layers: [IconLook.Number], ink: NSColor,
                                    note: String?, noteInk: NSColor, origin: NSPoint, canvas: CGRect) {
        func band(_ range: NSRange, in c: Caption) -> CGRect {
            let x0 = c.x(range.location), x1 = c.x(range.location + range.length)
            return CGRect(x: origin.x + x0, y: 0, width: x1 - x0, height: canvas.height)
        }
        let active = layers.indices.filter { layers[$0] != IconLook.Number() }
        ctx.saveGState()
        ctx.addRect(canvas)
        for i in active { ctx.addRect(band(plain.spans[i], in: plain)) }
        ctx.clip(using: .evenOdd)
        plain.text.draw(at: origin)
        ctx.restoreGState()

        // Dönen rakamların göründüğü yatay bant: şeridin yüksekliği.
        let window = CGRect(x: 0, y: (canvas.height - pillHeight) / 2, width: canvas.width, height: pillHeight)
        for i in active {
            let layer = layers[i]
            let box = band(plain.spans[i], in: plain)
            let alpha = CGFloat(min(max(layer.glowAlpha, 0), 1))
            var own = ink
            if let tint = layer.glow, alpha > 0 {
                let pill = CGRect(x: box.minX - pillPad, y: window.minY, width: box.width + 2 * pillPad, height: pillHeight)
                tint.color.withAlphaComponent(0.92 * alpha).setFill()
                NSBezierPath(roundedRect: pill, xRadius: 5.5, yRadius: 5.5).fill()
                // Renkli zeminde yazı beyaza döner.
                own = (ink.usingColorSpace(.sRGB) ?? ink).blended(withFraction: alpha, of: white) ?? ink
            }
            var inks = Array(repeating: ink, count: strings.count)
            inks[i] = own
            func variant(_ digits: String?) -> Caption {
                var s = strings
                s[i] = digits
                return caption(s, inks: inks, note: note, noteInk: noteInk)
            }
            ctx.saveGState()
            if layer.scale != 1 {
                let k = CGFloat(layer.scale)
                ctx.translateBy(x: box.midX, y: box.midY)
                ctx.scaleBy(x: k, y: k)
                ctx.translateBy(x: -box.midX, y: -box.midY)
            }
            let roll = layer.roll ?? 0
            let low = roll.rounded(.down), part = roll - low
            if layer.roll == nil || part < 0.002 || part > 0.998 {
                // Tam sayının üstünde: düz yazı (yalnızca rengi ya da ölçeği farklı).
                ctx.clip(to: box)
                variant(strings[i]).text.draw(at: origin)
            } else {
                // `low` yukarı çıkarken `low + 1` alttan girer (değer azalırken tersine akar).
                let a = variant("\(Int(low))"), b = variant("\(Int(low) + 1)")
                let up = CGFloat(part) * rollHeight, down = CGFloat(1 - part) * rollHeight
                let da = a.digits[i], db = b.digits[i]
                if da.length == db.length, da.length == plain.digits[i].length {
                    // "%" işareti yerinde durur.
                    ctx.saveGState()
                    ctx.addRect(box)
                    ctx.addRect(band(da, in: a))
                    ctx.clip(using: .evenOdd)
                    a.text.draw(at: origin)
                    ctx.restoreGState()
                    // Yalnızca değişen basamaklar döner.
                    let sa = a.text.string as NSString, sb = b.text.string as NSString
                    for j in 0..<da.length {
                        let column = band(NSRange(location: da.location + j, length: 1), in: a)
                        ctx.saveGState()
                        if sa.character(at: da.location + j) == sb.character(at: db.location + j) {
                            ctx.clip(to: column)
                            a.text.draw(at: origin)
                        } else {
                            ctx.clip(to: column.intersection(window))
                            a.text.draw(at: NSPoint(x: origin.x, y: origin.y + up))
                            b.text.draw(at: NSPoint(x: origin.x, y: origin.y - down))
                        }
                        ctx.restoreGState()
                    }
                } else {
                    // Basamak sayısı değişiyor (9 → 10, 99 → 100): sayının tamamı döner.
                    ctx.clip(to: box.intersection(window))
                    a.text.draw(at: NSPoint(x: origin.x, y: origin.y + up))
                    b.text.draw(at: NSPoint(x: origin.x, y: origin.y - down))
                }
            }
            ctx.restoreGState()
        }
    }

    /// Menü çubuğunun yüksekliği ve halkanın solundaki pay (punto).
    static let barHeight: CGFloat = 22
    static let inset: CGFloat = 2
    /// Sayıların sağındaki pay, sayının arkasındaki şeridin yan payı ve yüksekliği, dönen rakamın kat ettiği yol.
    static let trail: CGFloat = 3
    private static let pillPad: CGFloat = 3
    private static let pillHeight: CGFloat = 17
    private static let rollHeight: CGFloat = 15

    private static let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    /// Renk geçişli yay: saat 12'den saat yönünde. Geçiş `phase` kadar döndürülmüştür.
    /// `look`: uyarı rengine boyama, kalınlaşma (nabız), parlama ve soluklaşma.
    private static func colorRing(_ ctx: CGContext, center: NSPoint, radius: CGFloat, lineWidth base: CGFloat, fraction: Double, phase: Double,
                                  ink: NSColor, look: IconLook.Ring, fade: Double) {
        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        track.lineWidth = base
        ink.withAlphaComponent(0.22).setStroke()
        track.stroke()

        let p = min(max(fraction, 0), 1)
        guard p > 0 else { return }
        let lineWidth = base * CGFloat(max(0.5, look.swell))
        func color(at t: Double) -> NSColor {
            var c = look.under?.color ?? Ring.color(at: (p * t + phase).truncatingRemainder(dividingBy: 1))
            if let tint = look.tint, look.tintMix > 0 { c = c.blended(withFraction: CGFloat(min(1, look.tintMix)), of: tint.color) ?? c }
            if look.hot > 0 { c = c.blended(withFraction: CGFloat(0.8 * min(1, look.hot)), of: white) ?? c }
            return c
        }
        // Soluklaşma yayın tamamına tek katman olarak uygulanır; dilimlerin üst üste bindiği yerde iz kalmaz.
        let alpha = CGFloat((1 - min(max(look.fade, 0), 1)) * (1 - min(max(fade, 0), 1)))
        ctx.saveGState()
        if alpha < 0.999 {
            ctx.setAlpha(alpha)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        let segments = max(6, Int((40 * p).rounded()))
        for i in 0..<segments {
            let t0 = Double(i) / Double(segments), t1 = Double(i + 1) / Double(segments)
            let arc = NSBezierPath()
            // Dikiş görünmesin diye dilimler azıcık üst üste biner.
            arc.appendArc(withCenter: center, radius: radius, startAngle: 90 - 360 * p * t0 + 1.5,
                          endAngle: 90 - 360 * p * t1 - 1.5, clockwise: true)
            arc.lineWidth = lineWidth
            color(at: t0).setStroke()
            arc.stroke()
        }
        // Yuvarlak uçlar.
        for t in [0.0, 1.0] {
            let a = (90 - 360 * p * t) * .pi / 180
            let dot = NSRect(x: center.x + cos(a) * radius - lineWidth / 2, y: center.y + sin(a) * radius - lineWidth / 2, width: lineWidth, height: lineWidth)
            color(at: t).setFill()
            NSBezierPath(ovalIn: dot).fill()
        }
        if look.tip > 0 {
            // Dolarken yayın ucunda parlayan nokta.
            let a = (90 - 360 * p) * .pi / 180
            let k = CGFloat(min(1, look.tip))
            let at = NSPoint(x: center.x + cos(a) * radius, y: center.y + sin(a) * radius)
            let bright = color(at: 1).blended(withFraction: 0.75, of: white) ?? white
            for (r, strength) in [(lineWidth / 2 + 1.7, CGFloat(0.35)), (lineWidth / 2 + 0.6, CGFloat(1))] {
                bright.withAlphaComponent(strength * k).setFill()
                NSBezierPath(ovalIn: NSRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2)).fill()
            }
        }
        if alpha < 0.999 { ctx.endTransparencyLayer() }
        ctx.restoreGState()
    }

    /// Dış halkada dönen ışık: parlak bir baş ve arkasında sönen kuyruk. `angle`: saat 12'den saat yönünde, radyan.
    private static func comet(center: NSPoint, radius: CGFloat, lineWidth: CGFloat, angle: Double) {
        let tail = 1.7, steps = 14
        for i in 0..<steps {
            let near = angle - tail * Double(i) / Double(steps), far = angle - tail * Double(i + 1) / Double(steps)
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: radius, startAngle: 90 - far * 180 / .pi + 1,
                          endAngle: 90 - near * 180 / .pi - 1, clockwise: true)
            arc.lineWidth = lineWidth
            Ring.color(at: 0.05 + 0.4 * Double(i) / Double(steps)).withAlphaComponent(CGFloat(pow(1 - Double(i) / Double(steps), 1.6))).setStroke()
            arc.stroke()
        }
        let a = Double.pi / 2 - angle
        let r = lineWidth / 2 + 0.25
        (Ring.color(at: 0.05).blended(withFraction: 0.55, of: white) ?? white).setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x + CGFloat(cos(a)) * radius - r, y: center.y + CGFloat(sin(a)) * radius - r, width: r * 2, height: r * 2)).fill()
    }

    /// Sıfırlanma parıltısı: halkadan dışarı açılıp sönen altı nokta.
    private static func sparkle(center: NSPoint, progress k: Double) {
        let eased = 1 - pow(1 - min(max(k, 0), 1), 3)
        let distance = CGFloat(6.4 + 3.6 * eased)
        let r = CGFloat(1.3 * (1 - 0.4 * k))
        for i in 0..<6 {
            let a = Double.pi / 2 + Double(i) * Double.pi / 3 + 0.3
            // Önce parlak kalır, sonda hızla söner.
            Ring.color(at: Double(i) / 6).withAlphaComponent(CGFloat(1 - k * k)).setFill()
            NSBezierPath(ovalIn: NSRect(x: center.x + CGFloat(cos(a)) * distance - r, y: center.y + CGFloat(sin(a)) * distance - r, width: r * 2, height: r * 2)).fill()
        }
    }

    /// Onay işareti, `progress` oranında çizilmiş.
    private static func check(box: NSPoint, progress k: Double, color: NSColor) {
        let points = [NSPoint(x: 5.0, y: 8.6), NSPoint(x: 7.9, y: 5.8), NSPoint(x: 13.1, y: 11.7)].map { NSPoint(x: box.x + $0.x, y: box.y + $0.y) }
        let first = hypot(points[1].x - points[0].x, points[1].y - points[0].y), second = hypot(points[2].x - points[1].x, points[2].y - points[1].y)
        var left = CGFloat(min(max(k, 0), 1)) * (first + second)
        let path = NSBezierPath()
        path.lineWidth = 2.1
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: points[0])
        let f1 = min(1, left / first)
        path.line(to: NSPoint(x: points[0].x + (points[1].x - points[0].x) * f1, y: points[0].y + (points[1].y - points[0].y) * f1))
        left -= first
        if left > 0 {
            let f2 = min(1, left / second)
            path.line(to: NSPoint(x: points[1].x + (points[2].x - points[1].x) * f2, y: points[1].y + (points[2].y - points[1].y) * f2))
        }
        color.setStroke()
        path.stroke()
    }

    /// Halkanın sağ üst köşesindeki rozet: önce altı boşaltılır (halkadan ayrılsın), sonra nokta çizilir.
    private static func badge(_ ctx: CGContext, box: NSPoint, color: NSColor, scale: CGFloat) {
        let center = NSPoint(x: box.x + 15.3, y: box.y + 15.1)
        ctx.saveGState()
        ctx.setBlendMode(.clear)
        let hole = 3.6 * scale
        ctx.fillEllipse(in: CGRect(x: center.x - hole, y: center.y - hole, width: hole * 2, height: hole * 2))
        ctx.restoreGState()
        let r = 2.7 * scale
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)).fill()
    }

    /// Bir sayının yazısı ve rakamlarının o yazı içindeki yeri. `digits` nil ise "—" yazılır.
    private static func value(_ digits: String?, ink: NSColor = .black) -> (text: NSAttributedString, digits: NSRange) {
        let big = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        guard let n = digits else {
            return (NSAttributedString(string: "—", attributes: [.font: big, .foregroundColor: ink]), NSRange(location: 0, length: 0))
        }
        let sign = NSAttributedString(string: "%", attributes: [
            .font: NSFont.systemFont(ofSize: 7, weight: .medium),
            .baselineOffset: 5.5,
            .foregroundColor: ink.withAlphaComponent(0.55),
        ])
        let number = NSAttributedString(string: n, attributes: [.font: big, .foregroundColor: ink, .kern: 0.2])
        // Türkçede "%12", İngilizcede "12%".
        let s = NSMutableAttributedString()
        let signFirst = AppLanguage.current == .tr
        for part in signFirst ? [sign, number] : [number, sign] { s.append(part) }
        return (s, NSRange(location: signFirst ? sign.length : 0, length: number.length))
    }

    private static func ring(center: NSPoint, radius: CGFloat, lineWidth: CGFloat, fraction: Double) {
        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        track.lineWidth = lineWidth
        NSColor.black.withAlphaComponent(0.25).setStroke()
        track.stroke()

        let p = min(max(fraction, 0), 1)
        guard p > 0 else { return }
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: 90 - 360 * p, clockwise: true)
        arc.lineWidth = lineWidth
        arc.lineCapStyle = .round
        NSColor.black.setStroke()
        arc.stroke()
    }
}

struct MenuContentView: View {
    @EnvironmentObject var store: UsageStore
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system.rawValue
    @AppStorage("showDetails") private var showDetails = false
    /// Ayarlar → "Halkalarda tempo işareti" (varsayılan kapalı).
    @AppStorage(Ring.paceKey) private var showPace = false
    /// Açılır pencere ekranda mı? Halkalar yalnızca o zaman hareket eder.
    @State private var visible = false
    /// Açılır pencerenin "şimdi"si: pencere her açıldığında ve açıkken yarım dakikada bir yenilenir ki
    /// kalan süreler, tempo işareti ve tükenme tahmini menü çubuğuyla aynı anı göstersin.
    @State private var now = Date()
    private static let clock = Timer.publish(every: 30, tolerance: 5, on: .main, in: .common).autoconnect()
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            notices

            WeekBars(values: weekTotals).padding(.top, 24)
            Button { showDetails.toggle() } label: {
                HStack {
                    Text(L("Bugün", "Today", es: "Hoy", fr: "Aujourd'hui", de: "Heute", zh: "今天") + (showDetails ? " ⌄" : " ›"))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(amount(store.tokens(nil, since: store.todayStart).total, store.cost(nil, since: store.todayStart)))
                        .monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .padding(.top, 10)
            .help(Self.costNote)

            ForEach(store.budgets) { BudgetRow(line: $0) }
            if let value = store.planValue {
                HStack {
                    Text(L("Plan karşılığı (bu ay)", "Plan value (this month)", es: "Valor del plan (este mes)", fr: "Valeur du forfait (ce mois-ci)", de: "Planwert (dieser Monat)", zh: "套餐价值（本月）"))
                    Spacer()
                    Text(value.text).monospacedDigit()
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.top, 8)
                .accessibilityElement(children: .combine)
                .help(L("Bu ayki Claude Code kullanımının API liste fiyatıyla karşılığı ve aylık abonelik ücretinin kaç katı olduğu. Fatura değildir.", "What this month's Claude Code usage would cost at API list prices, and how many times your monthly subscription price that is. Not a bill.", es: "Lo que costaría a precios de lista de la API el uso de Claude Code de este mes y cuántas veces supera tu cuota mensual. No es una factura.", fr: "Ce que coûterait l'usage de Claude Code de ce mois aux tarifs publics de l'API, et combien de fois cela représente votre mensualité. Ce n'est pas une facture.", de: "Was die Claude-Code-Nutzung dieses Monats zu API-Listenpreisen kosten würde und dem Wievielfachen deines Monatspreises das entspricht. Keine Rechnung.", zh: "本月 Claude Code 用量按 API 标价计算的金额，以及它是月订阅费的多少倍。这不是账单。"))
            }

            if showDetails { details }

            sources
            footer.padding(.top, 24)
        }
        .padding(24)
        .frame(width: 280)
        .id(language)
        .onChange(of: visible) { _, shown in if shown { now = Date() } }
        .onReceive(Self.clock) { _ in if visible { now = Date() } }
    }

    // MARK: Limitler

    /// En üstte gösterilecek kaynaklar (Ayarlar → "üstte göster"). Claude seçili ama verisi henüz yoksa boş yer tutar.
    private var topGroups: [UsageStore.LimitGroup] {
        var groups = store.topGroups
        if store.plan == nil, store.isTop(UsageStore.claudeGroup), UserDefaults.standard.bool(forKey: PlanLimits.enabledKey) {
            groups.insert(.init(id: UsageStore.claudeGroup, name: "Claude", windows: []), at: 0)
        }
        return groups
    }

    /// Üstteki bölüm: seçili her kaynak için halka çifti (iç: ilk limit, dış: ikinci) ve büyük satırlar.
    @ViewBuilder
    private var top: some View {
        let groups = topGroups
        if !groups.isEmpty {
            // Tek kaynakta halkalar tam boy; birden çoksa yan yana sığacak kadar küçülür.
            let size: CGFloat = 148, gap: CGFloat = 16
            let scale = min(1, (232 - gap * CGFloat(groups.count - 1)) / CGFloat(groups.count) / size)
            // Tek kaynakta ad zaten halkanın altında yazıyor; satırların üstünde yinelenmez.
            let named = groups.count > 1
            HStack(alignment: .top, spacing: gap) {
                ForEach(groups) { group in
                    VStack(spacing: 6) {
                        // İç halka ilk limit (5 saat), dış halka ikinci (hafta). Tek limit varsa dış halkada.
                        let first = group.windows.first?.window.fraction ?? 0
                        let second = group.windows.dropFirst().first?.window.fraction
                        let width = Ring.lineWidth * scale
                        // Tempo işareti (Ayarlar'dan açılır): pencerenin geçen kısmı. Yay işaretin ilerisindeyse hızlı tüketiliyor.
                        let paces = showPace ? group.windows.prefix(2).map { Projection.pace(resetsAt: $0.window.resetsAt, length: $0.length, now: now) } : []
                        let firstPace = paces.first ?? nil, secondPace = paces.dropFirst().first ?? nil
                        ZStack {
                            Ring(fraction: second ?? first, width: width, pace: second == nil ? firstPace : secondPace, animated: visible)
                            Ring(fraction: second == nil ? 0 : first, width: width, pace: second == nil ? nil : firstPace, reversed: true, animated: visible)
                                .padding(width + 4 * scale)
                        }
                        .frame(width: size * scale, height: size * scale)
                        // Halkaların hangi yapay zekâya ve modele ait olduğu: "Claude Opus 5.5".
                        // Kullanılan modelin ayrı limiti varsa (ör. Fable) adın hemen sağında yüzdesi.
                        let own = store.modelLimit(group)
                        HStack(spacing: 6) {
                            Text(store.topLabel(group, compact: groups.count > 1))
                                .font(.system(size: groups.count > 1 ? 11 : 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(L("Limitler planın tamamı içindir; yazan model şu an kullanılan modeldir.", "Limits apply to the whole plan; the model shown is the one in use now.", es: "Los límites son de todo el plan; el modelo mostrado es el que se usa ahora.", fr: "Les limites concernent tout le forfait ; le modèle affiché est celui utilisé actuellement.", de: "Die Limits gelten für den ganzen Plan; angezeigt wird das aktuell verwendete Modell.", zh: "限额针对整个套餐；显示的是当前使用的模型。"))
                            if let own {
                                Text(Pct.text(own.window.fraction))
                                    .font(.system(size: groups.count > 1 ? 11 : 12, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(own.window.fraction >= 0.8 ? Color.orange : Color.primary)
                                    .help(L("\(own.name) modelinin ayrı tutulan haftalık limitinin kullanılan kısmı.", "Used share of the separate weekly limit for \(own.name).", es: "Parte usada del límite semanal propio de \(own.name).", fr: "Part utilisée de la limite hebdomadaire propre à \(own.name).", de: "Genutzter Anteil des eigenen Wochenlimits für \(own.name).", zh: "\(own.name) 单独周限额的已用比例。"))
                            }
                        }
                        .frame(maxWidth: groups.count > 1 ? size * scale + gap : .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .background(VisibilityReader(visible: $visible))

            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 10) {
                    if named { groupName(group.name) }
                    if group.windows.isEmpty {
                        LimitRow(title: PlanUsage.windowTitle(minutes: 300), window: nil, now: now)
                        LimitRow(title: PlanUsage.windowTitle(minutes: 10080), window: nil, now: now)
                    }
                    ForEach(Array(group.windows.enumerated()), id: \.element.id) { index, item in
                        LimitRow(title: item.name, window: item.window, length: item.length, compact: index >= 2, now: now)
                    }
                }
                .padding(.top, 24)
            }
        }
    }

    private func groupName(_ name: String) -> some View {
        Text(name)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    /// "≈" ile gösterilen tutarların ne olduğu (imleç üstünde durunca).
    static var costNote: String {
        L("≈ ile gösterilen tutar, kullanımın API liste fiyatıyla tahmini karşılığıdır; abonelikte ödediğin tutar değildir.", "Amounts marked ≈ estimate what the usage would cost at API list prices; with a subscription this is not what you pay.", es: "Los importes con ≈ estiman lo que costaría el uso a precios de lista de la API; con una suscripción no es lo que pagas.", fr: "Les montants marqués ≈ estiment ce que coûterait l'usage aux tarifs publics de l'API ; avec un abonnement, ce n'est pas ce que vous payez.", de: "Mit ≈ markierte Beträge schätzen, was die Nutzung zu API-Listenpreisen kosten würde; mit einem Abo zahlst du das nicht.", zh: "带 ≈ 的金额是按 API 标价估算的用量费用；使用订阅时，这并不是你实际支付的金额。")
    }

    /// "12.3M token · ≈$4.12" — maliyet yalnızca biliniyorsa (Claude Code'da tahmini).
    private func amount(_ tokens: Int, _ cost: Double?) -> String {
        let text = "\(Fmt.tokens(tokens)) \(L("token", "tokens", es: "tokens", fr: "tokens", de: "Tokens", zh: "Token"))"
        guard let cost, cost > 0 else { return text }
        return "\(text) · ≈\(Fmt.usd(cost))"
    }

    /// Limit sorgusu hatası ve verinin yaşı — varsa, sessiz satırlar. (Servis sorunları `statuses` içinde.)
    private var noticeLines: [String] {
        var lines: [String] = []
        if let err = store.planError {
            lines.append(err)
            if store.plan != nil, let updated = store.planUpdated, let age = Pct.age(since: updated) {
                lines.append(L("Gösterilen limit verisi \(age) önceye ait.", "The limits shown are from \(age) ago.", es: "Los límites mostrados son de hace \(age).", fr: "Les limites affichées datent d'il y a \(age).", de: "Die angezeigten Limits sind \(age) alt.", zh: "显示的限额数据来自 \(age)前。"))
            }
        }
        // Köprüde veri yalnızca Claude Code kullanıldıkça gelir: bir saatten eskiyse yaşını söyle.
        if store.planError == nil, StatusBridge.isSelected, store.plan != nil, let updated = store.planUpdated,
           now.timeIntervalSince(updated) > 3600, let age = Pct.age(since: updated) {
            lines.append(L("Limitler \(age) önce güncellendi; Claude Code'da mesaj gönderilince yenilenir.", "Limits were updated \(age) ago; they refresh when you send a message in Claude Code.", es: "Los límites se actualizaron hace \(age); se renuevan cuando envías un mensaje en Claude Code.", fr: "Limites mises à jour il y a \(age) ; elles se rafraîchissent quand vous envoyez un message dans Claude Code.", de: "Die Limits wurden vor \(age) aktualisiert; sie erneuern sich, wenn du in Claude Code eine Nachricht sendest.", zh: "限额更新于 \(age) 前；在 Claude Code 中发送消息后会刷新。"))
        }
        return lines
    }

    /// Menü çubuğu simgesinin köşesindeki rozetin ne anlattığı (rozet kapalı olsa da durum burada yazar).
    private var statuses: [IconStatus] {
        IconStatus.current(errors: store.iconErrors.map(UsageStore.errorName), issues: store.issues, update: updater.available)
    }

    @ViewBuilder
    private var notices: some View {
        let statuses = statuses, lines = noticeLines
        if !statuses.isEmpty || !lines.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(statuses) { IconStatusRow(status: $0) }
                if !lines.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(lines, id: \.self) { line in
                            Text(line).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11))
            .padding(.top, 12)
        }
    }

    /// Bugünün dökümü, ay toplamı ve en çok kullanılan modeller.
    private var details: some View {
        let today = store.tokens(nil, since: store.todayStart)
        let month = store.tokens(nil, since: store.monthStart)
        let models = Array(store.byModel(nil, since: store.todayStart).prefix(4))
        return VStack(alignment: .leading, spacing: 6) {
            DetailRow(label: L("Girdi", "Input", es: "Entrada", fr: "Entrée", de: "Eingabe", zh: "输入"), value: Fmt.tokens(today.input))
            DetailRow(label: L("Çıktı", "Output", es: "Salida", fr: "Sortie", de: "Ausgabe", zh: "输出"), value: Fmt.tokens(today.output))
            DetailRow(label: L("Önbellek", "Cache", es: "Caché", fr: "Cache", de: "Cache", zh: "缓存"), value: Fmt.tokens(today.cacheRead + today.cacheWrite))
            ForEach(models, id: \.model) { m in
                DetailRow(label: m.model, value: Fmt.tokens(m.tokens.total))
            }
            DetailRow(label: L("Bu ay", "This month", es: "Este mes", fr: "Ce mois-ci", de: "Dieser Monat", zh: "本月"), value: amount(month.total, store.cost(nil, since: store.monthStart)))
        }
        .font(.system(size: 11))
        .padding(.top, 8)
    }

    // MARK: Parçalar

    @ViewBuilder
    private var sources: some View {
        // Yalnızca limit gösteren kaynakların token satırı olmaz; hata verirlerse satır yine çıkar.
        // Üstte gösterilmeyen limitler de burada, kendi kaynağının satırında durur.
        let ids = store.enabledIDs.filter { !$0.limitsOnly || store.snapshots[$0]?.error != nil || store.lowerLimits($0) != nil }
        if ids.isEmpty {
            EmptyView()
        } else if ids.count > 1 || ids.contains(where: { store.snapshots[$0]?.error != nil || store.lowerLimits($0) != nil }) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(ids) { id in
                    SourceRow(id: id, since: store.todayStart)
                }
            }
            .padding(.top, 8)
        }
    }

    @ObservedObject private var awake = KeepAwake.shared

    /// Alt düğmeler tek satır. Sığmazsa (uzun çeviriler: "Einstellungen", "Actualisation") önce aralık daralır,
    /// sonra Ayarlar ve Çık simgeye döner; yazılar hiçbir zaman kelime ortasından bölünmez.
    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            footerRow(spacing: 16, icons: false)
            footerRow(spacing: 10, icons: false)
            footerRow(spacing: 10, icons: true)
        }
    }

    private func footerRow(spacing: CGFloat, icons: Bool) -> some View {
        HStack(spacing: spacing) {
            Button(store.isRefreshing ? L("Yenileniyor", "Refreshing", es: "Actualizando", fr: "Actualisation", de: "Lädt", zh: "正在刷新") : L("Yenile", "Refresh", es: "Actualizar", fr: "Actualiser", de: "Neu laden", zh: "刷新")) {
                Task { await store.refreshManually() }
            }
            .disabled(store.isRefreshing)
            Button(L("Geçmiş", "History", es: "Historial", fr: "Historique", de: "Verlauf", zh: "历史")) { HistoryWindowController.shared.show(store: store) }
            if updater.available != nil {
                Button(L("Güncelle", "Update", es: "Instalar", fr: "Mettre à jour", de: "Update", zh: "更新")) { Task { await updater.install() } }
                    .disabled(updater.isWorking)
                    .foregroundStyle(.primary)
            }
            Spacer()
            if awake.isActive || awake.lidAwake {
                Image(systemName: "cup.and.saucer.fill")
                    .help(L("Mac uyanık tutuluyor", "Keeping the Mac awake", es: "Manteniendo el Mac activo", fr: "Le Mac est gardé éveillé", de: "Mac wird wach gehalten", zh: "正在保持 Mac 唤醒"))
                    .accessibilityLabel(L("Mac uyanık tutuluyor", "Keeping the Mac awake", es: "Manteniendo el Mac activo", fr: "Le Mac est gardé éveillé", de: "Mac wird wach gehalten", zh: "正在保持 Mac 唤醒"))
            }
            let settingsTitle = L("Ayarlar", "Settings", es: "Ajustes", fr: "Réglages", de: "Einstellungen", zh: "设置")
            Button { SettingsWindowController.shared.show(store: store) } label: {
                if icons { Image(systemName: "gearshape") } else { Text(settingsTitle) }
            }
            .help(settingsTitle)
            .accessibilityLabel(settingsTitle)
            let quitTitle = L("Çık", "Quit", es: "Salir", fr: "Quitter", de: "Beenden", zh: "退出")
            Button { NSApp.terminate(nil) } label: {
                if icons { Image(systemName: "power") } else { Text(quitTitle) }
            }
            .help(quitTitle)
            .accessibilityLabel(quitTitle)
        }
        .buttonStyle(.plain)
        .lineLimit(1)
        .font(.system(size: 11))
        .foregroundStyle(.tertiary)
    }

    /// Son 7 günün (bugün dahil) günlük toplamları, eskiden yeniye.
    private var weekTotals: [Int] {
        let cal = Calendar.current
        var byDay: [Date: Int] = [:]
        for p in store.dailyPoints() { byDay[cal.startOfDay(for: p.day), default: 0] += p.total }
        return (0..<7).map { i in
            let day = cal.date(byAdding: .day, value: i, to: store.weekStart) ?? store.weekStart
            return byDay[cal.startOfDay(for: day)] ?? 0
        }
    }
}

/// Rozetin açıklama satırı: menü çubuğu simgesinin köşesindeki noktayla aynı renkte bir nokta,
/// yanında ne olduğu, altında ayrıntısı (hangi kaynak, hangi servis, hangi sürüm).
struct IconStatusRow: View {
    let status: IconStatus
    /// Menü çubuğundaki rozet 5,4 pt; burada yazıyla birlikte okunacağı için biraz daha büyük.
    static let dot: CGFloat = 7

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(Color(nsColor: status.tint.color))
                .frame(width: Self.dot, height: Self.dot)
                // Nokta satırın tabanına değil, küçük harflerin ortasına otursun.
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 0.5 }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(status.title).fontWeight(.medium)
                ForEach(status.details, id: \.self) { line in
                    Text(line).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .help(L("Menü çubuğu ikonunun köşesindeki nokta bu renkteyken bunu gösterir. \(status.note)",
                "A dot of this color on the corner of the menu bar icon means this. \(status.note)",
                es: "Un punto de este color en la esquina del icono de la barra de menús indica esto. \(status.note)",
                fr: "Une pastille de cette couleur dans l'angle de l'icône de la barre des menus indique ceci. \(status.note)",
                de: "Ein Punkt dieser Farbe in der Ecke des Menüleistensymbols zeigt dies an. \(status.note)",
                zh: "菜单栏图标角上出现这种颜色的圆点时，表示此状态。\(status.note)"))
    }
}

/// Bütçe satırı: "Günlük bütçe  ≈$3.20 / $10.00" ve ince bir doluluk çubuğu. Aşılınca turuncu.
struct BudgetRow: View {
    let line: UsageStore.BudgetLine

    var body: some View {
        let over = line.fraction >= 1
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(line.name).foregroundStyle(.secondary)
                Spacer()
                Text("≈\(Fmt.usd(line.spent)) / \(Fmt.usd(line.budget))")
                    .foregroundStyle(over ? Color.orange : Color.secondary)
                    .monospacedDigit()
            }
            .font(.system(size: 11))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule().fill(over ? Color.orange : Color.primary.opacity(0.55))
                        .frame(width: geo.size.width * min(max(line.fraction, 0), 1))
                }
            }
            .frame(height: 3)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }
}

/// Ayrıntı dökümündeki sessiz satır: ad solda, değer sağda.
struct DetailRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(value).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

/// "5 Saat  %12                2 sa 14 dk sonra sıfırlanır"
struct LimitRow: View {
    let title: String
    let window: PlanUsage.Window?
    /// Pencere uzunluğu verilirse "bu hızla ne zaman tükenir" tahmini de gösterilir.
    var length: TimeInterval? = nil
    /// Modele özel limitler için küçük satır.
    var compact = false
    /// Sürelerin hesaplandığı an; değişince satır yeniden çizilir.
    var now = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(width: 54, alignment: .leading)
                value
                Spacer()
                if let reset = Pct.resetText(until: window?.resetsAt, now: now) {
                    Text(reset)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            if let pace {
                Text(pace)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)   // tahmin satırı olmayan satır da tam genişlikte dursun
        .monospacedDigit()
        .animation(.default, value: window)
    }

    /// Şimdiki hızla limit sıfırlanmadan tükenecekse, tükeneceği an.
    private var pace: String? {
        guard let length, let window,
              let full = Projection.exhaustion(fraction: window.fraction, resetsAt: window.resetsAt, length: length, now: now) else { return nil }
        let locale = AppLanguage.current.locale
        let t = Calendar.current.isDateInToday(full)
            ? full.formatted(.dateTime.hour().minute().locale(locale))
            : full.formatted(.dateTime.weekday(.abbreviated).hour().minute().locale(locale))
        return L("Bu hızla tükenir: \(t)", "At this pace, runs out: \(t)", es: "A este ritmo se agota: \(t)", fr: "À ce rythme, épuisé : \(t)", de: "Bei diesem Tempo aufgebraucht: \(t)", zh: "按此速度用完时间：\(t)")
    }

    /// Sayı önde; "%" küçük ve soluk. Türkçede sayının solunda, diğer dillerde sağında.
    private var value: Text {
        let big = Font.system(size: compact ? 15 : 26, weight: .light)
        guard let n = Pct.number(window?.fraction) else { return Text("—").font(big) }
        let sign = Text("%").font(.system(size: compact ? 8 : 10, weight: .medium)).baselineOffset(compact ? 5 : 11).foregroundStyle(.secondary)
        return AppLanguage.current == .tr ? sign + Text(n).font(big) : Text(n).font(big) + sign
    }
}

/// Tek satır: ad solda, bugünkü sayı sağda. Hata varsa altında sessiz bir not.
struct SourceRow: View {
    @EnvironmentObject var store: UsageStore
    let id: ProviderID
    let since: Date

    /// Sağdaki değer: bakiye ya da bugünkü token; yalnızca limit veren kaynakta limitin kendisi.
    private var value: String {
        if store.isLoading(id) { return "…" }
        if id.limitsOnly { return store.lowerLimits(id) ?? "" }
        return store.snapshots[id]?.extras.balance ?? Fmt.tokens(store.tokens(id, since: since).total)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(id.displayName).foregroundStyle(.secondary)
                    .layoutPriority(1)
                // Bu kaynakta şu an kullanılan model (son 24 saatin en yeni kaydı).
                if let model = store.currentModel(id) {
                    Text(model)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(L("Şu an kullanılan model", "Model currently in use", es: "Modelo en uso", fr: "Modèle utilisé actuellement", de: "Aktuell verwendetes Modell", zh: "当前使用的模型"))
                }
                Spacer()
                // İlk veri gelene kadar "0" değil "…": okunmamış kaynak boş sanılmasın.
                Text(value).monospacedDigit()
            }
            .font(.system(size: 12))
            if !id.limitsOnly, let limits = store.lowerLimits(id) {
                Text(limits)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .monospacedDigit()
            }
            if let err = store.snapshots[id]?.error {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    FixButton(id: id, opensSettings: true).font(.system(size: 10))
                    Text(err)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
            }
        }
    }
}

/// Eksensiz, etiketsiz yedi çubuk. Bugün tam ton, önceki günler soluk.
struct WeekBars: View {
    let values: [Int]
    private let height: CGFloat = 36

    var body: some View {
        let peak = max(values.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                Capsule()
                    .fill(Color.primary.opacity(i == values.count - 1 ? 0.85 : 0.14))
                    .frame(height: max(3, height * CGFloat(v) / CGFloat(peak)))
                    .frame(maxWidth: .infinity)
                    .help(Fmt.tokens(v))
            }
        }
        .frame(height: height, alignment: .bottom)
        .animation(.default, value: values)
    }
}

/// Etkinlik halkası: soluk iz + saat 12'den başlayan yuvarlak uçlu yay.
/// %100 aşılınca halka dolu kalır; aşım yüzdede görünür.
/// Renkli modda yay, uygulama ikonundaki renk geçişini taşır; geçiş yavaşça döner ve yayın altında
/// yumuşak bir hale vardır. "Hareketi azalt" açıksa renkler durur.
struct Ring: View {
    static let lineWidth: CGFloat = 13
    static let colorfulKey = "colorRings"
    static let paceKey = "ring.pace"
    /// Camgöbeği → mavi → mor → pembe ve aynı yoldan geri: dönerken dikiş de, bulanık ara ton da olmaz.
    static let stops: [(r: Double, g: Double, b: Double)] = {
        let cyan = (r: 0.13, g: 0.86, b: 0.95), blue = (r: 0.25, g: 0.50, b: 1.00)
        let violet = (r: 0.58, g: 0.36, b: 0.98), pink = (r: 0.98, g: 0.30, b: 0.62)
        return [cyan, blue, violet, pink, violet, blue, cyan]
    }()
    static let palette: [Color] = stops.map { Color(red: $0.r, green: $0.g, blue: $0.b) }

    /// Geçiş üzerinde 0…1 konumundaki renk (menü çubuğu ikonu elle çizildiği için gerekir).
    static func color(at t: Double) -> NSColor {
        let x = min(max(t, 0), 1) * Double(stops.count - 1)
        let i = min(Int(x), stops.count - 2)
        let f = x - Double(i)
        let a = stops[i], b = stops[i + 1]
        return NSColor(srgbRed: a.r + (b.r - a.r) * f, green: a.g + (b.g - a.g) * f, blue: a.b + (b.b - a.b) * f, alpha: 1)
    }
    /// Renk geçişinin bir tam turu, saniye.
    static let period: Double = 9

    let fraction: Double
    /// Çizgi kalınlığı (yan yana küçük halkalarda incelir).
    var width: CGFloat = Ring.lineWidth
    /// Tempo işaretinin yeri (0…1, pencerenin geçen kısmı); nil ise çizilmez.
    var pace: Double? = nil
    /// İç halka ters yöne döner.
    var reversed = false
    /// Pencere görünmüyorken false: renkler durur.
    var animated = true

    @AppStorage(Ring.colorfulKey) private var colorful = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var progress: Double { min(max(fraction, 0), 1) }

    var body: some View {
        arc.overlay {
            if let pace {
                GeometryReader { geo in
                    // Yayın tam üstünde, halkayı enine kesen ince çentik: saat 12'den saat yönünde.
                    let radius = min(geo.size.width, geo.size.height) / 2 - width / 2
                    let angle = 2 * Double.pi * min(max(pace, 0), 1) - Double.pi / 2
                    Capsule()
                        .fill(Color.primary)
                        .frame(width: max(2, width * 0.2), height: width + 3)
                        .shadow(color: .black.opacity(0.6), radius: 1)
                        .rotationEffect(.radians(angle + Double.pi / 2))
                        .position(x: geo.size.width / 2 + cos(angle) * radius, y: geo.size.height / 2 + sin(angle) * radius)
                }
                .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var arc: some View {
        if colorful {
            // Dönüş Core Animation'da: uygulama her karede yeniden çizmez.
            RingLayerView(fraction: fraction, lineWidth: width, reversed: reversed, spinning: animated && !reduceMotion)
        } else {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: width)
                Circle().trim(from: 0, to: progress)
                    .stroke(Color.primary, style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(width / 2)
            .animation(.easeOut(duration: 0.6), value: fraction)
        }
    }
}

/// İçinde bulunduğu pencerenin ekranda görünüp görünmediğini bildirir.
/// Menü çubuğu penceresi kapanınca içeriği yaşamaya devam ettiğinden, animasyonu durdurmak için gerekir.
struct VisibilityReader: NSViewRepresentable {
    @Binding var visible: Bool

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onChange = { now in
            if visible != now { visible = now }
        }
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) {}

    final class TrackingView: NSView {
        var onChange: ((Bool) -> Void)?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let window else { report(false); return }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.report(self?.window?.occlusionState.contains(.visible) ?? false) }
            }
            report(window.occlusionState.contains(.visible))
        }

        private func report(_ value: Bool) {
            // Görünüm güncellemesinin ortasında durum değiştirmemek için bir sonraki tura bırak.
            DispatchQueue.main.async { [weak self] in self?.onChange?(value) }
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
    }
}
