import SwiftUI
import AppKit

// Tasarım ilkesi: iki halka, gerisi sessiz. Renk yok, ikon yok, çizgi yok —
// hiyerarşi yalnızca boyut, ağırlık ve boşlukla kurulur.
// Dış halka = 5 saatlik limit, iç halka = haftalık limit (Apple Watch etkinlik halkaları gibi).

enum Pct {
    /// Yalnızca sayı; "%" işareti ayrı, küçük ve sol üstte çizilir.
    static func number(_ fraction: Double?) -> String? {
        fraction.map { "\(Int(($0 * 100).rounded()))" }
    }

    static func text(_ fraction: Double?) -> String {
        number(fraction).map { "%\($0)" } ?? "—"
    }

    /// "2 sa 14 dk" / "3 gün 5 sa"
    static func remaining(until date: Date?) -> String? {
        guard let date else { return nil }
        let mins = Int(date.timeIntervalSinceNow / 60)
        guard mins > 0 else { return nil }
        let d = mins / 1440, h = (mins % 1440) / 60, m = mins % 60
        if d > 0 { return "\(d) gün \(h) sa" }
        if h > 0 { return "\(h) sa \(m) dk" }
        return "\(m) dk"
    }
}

struct MenuBarLabel: View {
    @EnvironmentObject var store: UsageStore

    var body: some View {
        let five = store.plan?.fiveHour.fraction, week = store.plan?.week.fraction
        Image(nsImage: RingImage.label(outer: five, inner: week))
            .help("5 saat \(Pct.text(five)) · Hafta \(Pct.text(week))")
    }
}

/// Menü çubuğu için iç içe iki halka. SwiftUI şekilleri orada güvenilir çizilmediğinden
/// şablon (template) NSImage olarak üretilir; açık/koyu menü çubuğuna kendisi uyar.
enum RingImage {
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
    static func label(outer: Double?, inner: Double?) -> NSImage {
        let ringSize: CGFloat = 18, gap: CGFloat = 5
        let text = NSMutableAttributedString()
        for (i, f) in [outer, inner].enumerated() {
            if i > 0 { text.append(NSAttributedString(string: "  ", attributes: [.font: NSFont.systemFont(ofSize: 13)])) }
            text.append(value(f))
        }
        let textSize = text.size()
        let size = NSSize(width: ringSize + gap + ceil(textSize.width), height: ringSize)
        let rings = make(outer: outer ?? 0, inner: inner ?? 0, diameter: ringSize)
        let image = NSImage(size: size, flipped: false) { _ in
            rings.draw(in: NSRect(x: 0, y: 0, width: ringSize, height: ringSize))
            text.draw(at: NSPoint(x: ringSize + gap, y: (ringSize - textSize.height) / 2))
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func value(_ fraction: Double?) -> NSAttributedString {
        let big = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        guard let n = Pct.number(fraction) else {
            return NSAttributedString(string: "—", attributes: [.font: big, .foregroundColor: NSColor.black])
        }
        let s = NSMutableAttributedString(string: "%", attributes: [
            .font: NSFont.systemFont(ofSize: 7, weight: .medium),
            .baselineOffset: 5.5,
            .foregroundColor: NSColor.black.withAlphaComponent(0.55),
        ])
        s.append(NSAttributedString(string: n, attributes: [.font: big, .foregroundColor: NSColor.black, .kern: 0.2]))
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
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        let plan = store.plan
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Ring(fraction: plan?.fiveHour.fraction ?? 0)
                Ring(fraction: plan?.week.fraction ?? 0).padding(Ring.lineWidth + 4)
            }
            .frame(width: 148, height: 148)
            .frame(maxWidth: .infinity)

            VStack(spacing: 10) {
                LimitRow(title: "5 Saat", window: plan?.fiveHour)
                LimitRow(title: "Hafta", window: plan?.week)
            }
            .padding(.top, 24)

            if let err = store.planError {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }

            WeekBars(values: weekTotals).padding(.top, 24)
            HStack {
                Text("Bugün").foregroundStyle(.secondary)
                Spacer()
                Text("\(Fmt.tokens(store.tokens(nil, since: store.todayStart).total)) token").monospacedDigit()
            }
            .font(.system(size: 12))
            .padding(.top, 10)

            sources
            footer.padding(.top, 24)
        }
        .padding(24)
        .frame(width: 280)
    }

    // MARK: Parçalar

    @ViewBuilder
    private var sources: some View {
        let ids = store.enabledIDs
        if ids.isEmpty {
            EmptyView()
        } else if ids.count > 1 || ids.contains(where: { store.snapshots[$0]?.error != nil }) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(ids) { id in
                    SourceRow(id: id, since: store.todayStart)
                }
            }
            .padding(.top, 8)
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            Button(store.isRefreshing ? "Yenileniyor" : "Yenile") {
                Task { await store.refresh() }
            }
            .disabled(store.isRefreshing)
            if updater.available != nil {
                Button("Güncelle") { Task { await updater.install() } }
                    .disabled(updater.isWorking)
                    .foregroundStyle(.primary)
            }
            Spacer()
            Button("Ayarlar") { SettingsWindowController.shared.show(store: store) }
            Button("Çık") { NSApp.terminate(nil) }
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

/// "5 Saat  %12                2 sa 14 dk kaldı"
struct LimitRow: View {
    let title: String
    let window: PlanUsage.Window?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .leading)
            value
            Spacer()
            if let left = Pct.remaining(until: window?.resetsAt) {
                Text("\(left) sonra sıfırlanır")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .monospacedDigit()
        .animation(.default, value: window)
    }

    /// Sayı önde; "%" küçük, soluk ve sayının sol üstünde.
    private var value: Text {
        let big = Font.system(size: 26, weight: .light)
        guard let n = Pct.number(window?.fraction) else { return Text("—").font(big) }
        return Text("%").font(.system(size: 10, weight: .medium)).baselineOffset(11).foregroundStyle(.secondary)
            + Text(n).font(big)
    }
}

/// Tek satır: ad solda, bugünkü sayı sağda. Hata varsa altında sessiz bir not.
struct SourceRow: View {
    @EnvironmentObject var store: UsageStore
    let id: ProviderID
    let since: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(id.displayName).foregroundStyle(.secondary)
                Spacer()
                Text(Fmt.tokens(store.tokens(id, since: since).total)).monospacedDigit()
            }
            .font(.system(size: 12))
            if let err = store.snapshots[id]?.error {
                Text(err)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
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
struct Ring: View {
    static let lineWidth: CGFloat = 13
    let fraction: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.12), lineWidth: Self.lineWidth)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(Color.primary, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(Self.lineWidth / 2)
        .animation(.easeOut(duration: 0.6), value: fraction)
    }
}
