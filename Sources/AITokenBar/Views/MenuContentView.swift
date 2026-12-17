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

struct MenuBarLabel: View {
    @EnvironmentObject var store: UsageStore
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system.rawValue
    @AppStorage(MenuBarAnimator.modeKey) private var motion = MenuBarAnimator.Mode.refresh.rawValue
    @ObservedObject private var animator = MenuBarAnimator.shared
    /// Ayarlar → "Menü çubuğunda sıfırlanmaya kalan süre" (varsayılan kapalı).
    @AppStorage(MenuBarLabel.showResetKey) private var showReset = false
    /// Kalan süre açıkken etiketi dakikada bir yeniden çizdirir.
    @State private var minute = 0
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
    }
    @AppStorage(MenuBarLabel.contentKey) private var content = Content.both.rawValue
    private static let clock = Timer.publish(every: 60, tolerance: 10, on: .main, in: .common).autoconnect()

    var body: some View {
        let _ = language  // dil değişince etiketi yeniden çiz
        let _ = minute
        // Üstte gösterilen ilk kaynağın ilk iki limiti (varsayılan: Claude'un 5 saat ve hafta limiti).
        let group = store.menuBarGroup
        let shown = Array((group?.windows ?? []).prefix(2))
        let five = shown.first?.window.fraction, week = shown.dropFirst().first?.window.fraction
        let tip = shown.map { "\($0.name) \(Pct.text($0.window.fraction))" }.joined(separator: " · ")
        let style: RingImage.Style = motion != MenuBarAnimator.Mode.off.rawValue
            ? .color(phase: animator.phase, dark: MenuBarAnimator.menuBarIsDark)
            : .template
        let left = showReset ? Pct.compactRemaining(until: shown.first?.window.resetsAt) : nil
        let numbers = (Content(rawValue: content) ?? .both).numbers(first: five, second: week, single: shown.count == 1)
        Image(nsImage: RingImage.label(outer: five, inner: week, single: shown.count == 1, style: style, note: left,
                                       numbers: numbers, dim: store.menuBarStale))
            .help(group.map { "\($0.name): \(tip)" } ?? "AI Token Bar")
            // Dakikada bir: kalan süre ilerlesin, bayatlayan veri soluklaşsın.
            .onReceive(Self.clock) { _ in minute &+= 1 }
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
    static func label(outer: Double?, inner: Double?, single: Bool = false, style: Style = .template, note: String? = nil,
                      numbers: [Double?]? = nil, dim: Bool = false) -> NSImage {
        let ink: NSColor
        switch style {
        case .template: ink = .black
        case .color(_, let dark): ink = dark ? .white : .black
        }
        let ringSize: CGFloat = 18, gap: CGFloat = 5
        let text = NSMutableAttributedString()
        // Tür açıkça yazılı: eski Swift derleyicileri (CI) bu ifadeyi kendisi çözemiyor.
        let shown: [Double?] = numbers ?? (single ? [outer] : [outer, inner])
        let textInk = dim ? ink.withAlphaComponent(0.45) : ink
        for (i, f) in shown.enumerated() {
            if i > 0 { text.append(NSAttributedString(string: "  ", attributes: [.font: NSFont.systemFont(ofSize: 13)])) }
            text.append(value(f, ink: textInk))
        }
        if let note {
            text.append(NSAttributedString(string: (shown.isEmpty ? "" : "  ") + note, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                .foregroundColor: ink.withAlphaComponent(0.6),
                .baselineOffset: 1,
            ]))
        }
        let textSize = text.size()
        let size = NSSize(width: text.length == 0 ? ringSize : ringSize + gap + ceil(textSize.width), height: ringSize)
        // Halkalarda iç = ilk limit (5 saat), dış = ikinci (hafta). Tek limit varsa dış halkada gösterilir.
        let ringOuter = single ? outer : inner, ringInner = single ? nil : outer
        let rings = make(outer: ringOuter ?? 0, inner: ringInner ?? 0, diameter: ringSize)
        let image = NSImage(size: size, flipped: false) { _ in
            if case .color(let phase, _) = style {
                let lineWidth: CGFloat = 2.4, ringGap: CGFloat = 1.2
                let center = NSPoint(x: ringSize / 2, y: ringSize / 2)
                let outerRadius = (ringSize - lineWidth) / 2
                colorRing(center: center, radius: outerRadius, lineWidth: lineWidth, fraction: ringOuter ?? 0, phase: phase, ink: ink)
                colorRing(center: center, radius: outerRadius - lineWidth - ringGap, lineWidth: lineWidth, fraction: ringInner ?? 0, phase: 1 - phase, ink: ink)
            } else {
                rings.draw(in: NSRect(x: 0, y: 0, width: ringSize, height: ringSize))
            }
            text.draw(at: NSPoint(x: ringSize + gap, y: (ringSize - textSize.height) / 2))
            return true
        }
        if case .template = style { image.isTemplate = true }
        return image
    }

    /// Renk geçişli yay: saat 12'den saat yönünde. Geçiş `phase` kadar döndürülmüştür.
    private static func colorRing(center: NSPoint, radius: CGFloat, lineWidth: CGFloat, fraction: Double, phase: Double, ink: NSColor) {
        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        track.lineWidth = lineWidth
        ink.withAlphaComponent(0.22).setStroke()
        track.stroke()

        let p = min(max(fraction, 0), 1)
        guard p > 0 else { return }
        func color(at t: Double) -> NSColor { Ring.color(at: (p * t + phase).truncatingRemainder(dividingBy: 1)) }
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
    }

    private static func value(_ fraction: Double?, ink: NSColor = .black) -> NSAttributedString {
        let big = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        guard let n = Pct.number(fraction) else {
            return NSAttributedString(string: "—", attributes: [.font: big, .foregroundColor: ink])
        }
        let sign = NSAttributedString(string: "%", attributes: [
            .font: NSFont.systemFont(ofSize: 7, weight: .medium),
            .baselineOffset: 5.5,
            .foregroundColor: ink.withAlphaComponent(0.55),
        ])
        let number = NSAttributedString(string: n, attributes: [.font: big, .foregroundColor: ink, .kern: 0.2])
        // Türkçede "%12", İngilizcede "12%".
        let s = NSMutableAttributedString()
        for part in AppLanguage.current == .tr ? [sign, number] : [number, sign] { s.append(part) }
        return s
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
                        Text(store.topLabel(group, compact: groups.count > 1))
                            .font(.system(size: groups.count > 1 ? 11 : 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: groups.count > 1 ? size * scale + gap : .infinity)
                            .help(L("Limitler planın tamamı içindir; yazan model şu an kullanılan modeldir.", "Limits apply to the whole plan; the model shown is the one in use now.", es: "Los límites son de todo el plan; el modelo mostrado es el que se usa ahora.", fr: "Les limites concernent tout le forfait ; le modèle affiché est celui utilisé actuellement.", de: "Die Limits gelten für den ganzen Plan; angezeigt wird das aktuell verwendete Modell.", zh: "限额针对整个套餐；显示的是当前使用的模型。"))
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

    /// Limit sorgusu hatası, verinin yaşı ve servis kesintileri — varsa, sessiz satırlar.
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
        lines += store.issues.map { issue in
            L("\(issue.service) servisinde sorun bildirildi: \(issue.detail)", "\(issue.service) reports an incident: \(issue.detail)", es: "\(issue.service) informa de una incidencia: \(issue.detail)", fr: "\(issue.service) signale un incident : \(issue.detail)", de: "\(issue.service) meldet eine Störung: \(issue.detail)", zh: "\(issue.service) 报告了故障：\(issue.detail)")
        }
        return lines
    }

    @ViewBuilder
    private var notices: some View {
        let lines = noticeLines
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines, id: \.self) { line in
                    Text(line).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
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

    private var footer: some View {
        HStack(spacing: 16) {
            Button(store.isRefreshing ? L("Yenileniyor", "Refreshing", es: "Actualizando", fr: "Actualisation", de: "Lädt", zh: "正在刷新") : L("Yenile", "Refresh", es: "Actualizar", fr: "Actualiser", de: "Neu laden", zh: "刷新")) {
                Task { await store.refresh(force: true) }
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
            Button(L("Ayarlar", "Settings", es: "Ajustes", fr: "Réglages", de: "Einstellungen", zh: "设置")) { SettingsWindowController.shared.show(store: store) }
            Button(L("Çık", "Quit", es: "Salir", fr: "Quitter", de: "Beenden", zh: "退出")) { NSApp.terminate(nil) }
        }
        .buttonStyle(.plain)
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
