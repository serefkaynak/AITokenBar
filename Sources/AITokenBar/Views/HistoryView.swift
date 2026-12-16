import AppKit
import Charts
import SwiftUI

/// Geçmiş penceresi: günlük kullanım grafiği, kaynak / model / proje dökümü ve limit geçmişi.
struct HistoryView: View {
    @EnvironmentObject var store: UsageStore
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system.rawValue
    @AppStorage("history.days") private var days = 30
    @AppStorage("history.cost") private var showCost = false

    private struct Day: Identifiable {
        let id: String
        let day: Date
        let source: String
        let value: Double
    }

    private struct Line: Identifiable {
        let id: String
        let tokens: Int
        let cost: Double?
    }

    var body: some View {
        let since = Calendar.current.date(byAdding: .day, value: -(days - 1), to: store.todayStart) ?? store.todayStart
        let entries = store.entries(since: since)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header(entries)
                usageChart(entries, since: since)
                HStack(alignment: .top, spacing: 24) {
                    breakdown(L("Kaynak", "Source", es: "Fuente", fr: "Source", de: "Quelle", zh: "来源"), group(entries) { $0.id.displayName })
                    breakdown(L("Model", "Model", es: "Modelo", fr: "Modèle", de: "Modell", zh: "模型"), group(entries) { $0.record.model })
                }
                breakdown(L("Proje", "Project", es: "Proyecto", fr: "Projet", de: "Projekt", zh: "项目"), group(entries) { $0.record.project }, limit: 8)
                Divider()
                limits
            }
            .padding(24)
        }
        .frame(width: 620, height: 680)
        .id(language)
    }

    // MARK: Kullanım

    private func header(_ entries: [(id: ProviderID, record: UsageRecord)]) -> some View {
        let tokens = entries.reduce(0) { $0 + $1.record.tokens.total }
        let costs = entries.compactMap(\.record.estimatedCost)
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Fmt.tokens(tokens)) \(L("token", "tokens", es: "tokens", fr: "tokens", de: "Tokens", zh: "Token"))")
                    .font(.system(size: 22, weight: .light)).monospacedDigit()
                if !costs.isEmpty {
                    Text(L("Tahmini API karşılığı ≈ \(Fmt.usd(costs.reduce(0, +)))", "Estimated API equivalent ≈ \(Fmt.usd(costs.reduce(0, +)))", es: "Equivalente estimado en API ≈ \(Fmt.usd(costs.reduce(0, +)))", fr: "Équivalent API estimé ≈ \(Fmt.usd(costs.reduce(0, +)))", de: "Geschätzter API-Gegenwert ≈ \(Fmt.usd(costs.reduce(0, +)))", zh: "按 API 价格估算 ≈ \(Fmt.usd(costs.reduce(0, +)))"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Picker("", selection: $showCost) {
                Text(L("Token", "Tokens", es: "Tokens", fr: "Tokens", de: "Tokens", zh: "Token")).tag(false)
                Text(L("Maliyet", "Cost", es: "Coste", fr: "Coût", de: "Kosten", zh: "费用")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Picker("", selection: $days) {
                Text(L("7 gün", "7 days", es: "7 días", fr: "7 j", de: "7 Tage", zh: "7 天")).tag(7)
                Text(L("30 gün", "30 days", es: "30 días", fr: "30 j", de: "30 Tage", zh: "30 天")).tag(30)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }

    @ViewBuilder
    private func usageChart(_ entries: [(id: ProviderID, record: UsageRecord)], since: Date) -> some View {
        let cal = Calendar.current
        let points = daily(entries)
        if points.isEmpty {
            Text(L("Bu aralıkta kayıt yok.", "No records in this range.", es: "No hay registros en este intervalo.", fr: "Aucun enregistrement sur cette période.", de: "Keine Einträge in diesem Zeitraum.", zh: "此时间段内没有记录。"))
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 180)
        } else {
            let dailyBudget = UserDefaults.standard.double(forKey: Budget.dailyKey)
            Chart {
                ForEach(points) { p in
                    BarMark(x: .value("day", p.day, unit: .day), y: .value("value", p.value))
                        .foregroundStyle(by: .value("source", p.source))
                }
                if showCost, dailyBudget > 0 {
                    RuleMark(y: .value("budget", dailyBudget))
                        .foregroundStyle(.orange)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .annotation(position: .top, alignment: .leading) {
                            Text(L("Günlük bütçe", "Daily budget", es: "Presupuesto diario", fr: "Budget quotidien", de: "Tagesbudget", zh: "每日预算"))
                                .font(.system(size: 10)).foregroundStyle(.orange)
                        }
                }
            }
            .chartXScale(domain: since...(cal.date(byAdding: .day, value: 1, to: store.todayStart) ?? Date()))
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(showCost ? Fmt.usd(v) : Fmt.tokens(Int(v))) }
                    }
                }
            }
            .environment(\.locale, AppLanguage.current.locale)
            .frame(height: 200)
        }
    }

    /// Gün ve kaynak başına toplam (token ya da tahmini maliyet).
    private func daily(_ entries: [(id: ProviderID, record: UsageRecord)]) -> [Day] {
        let cal = Calendar.current
        var buckets: [String: Day] = [:]
        for e in entries {
            let value = showCost ? (e.record.estimatedCost ?? 0) : Double(e.record.tokens.total)
            guard value > 0 else { continue }
            let day = cal.startOfDay(for: e.record.date)
            let key = "\(e.id.rawValue)-\(day.timeIntervalSince1970)"
            buckets[key] = Day(id: key, day: day, source: e.id.displayName, value: (buckets[key]?.value ?? 0) + value)
        }
        return buckets.values.sorted { $0.day < $1.day }
    }

    private func group(_ entries: [(id: ProviderID, record: UsageRecord)], by key: ((id: ProviderID, record: UsageRecord)) -> String?) -> [Line] {
        var tokens: [String: Int] = [:], cost: [String: Double] = [:]
        for e in entries where e.record.tokens.total > 0 {
            guard let k = key(e), !k.isEmpty else { continue }
            tokens[k, default: 0] += e.record.tokens.total
            if let c = e.record.estimatedCost { cost[k, default: 0] += c }
        }
        return tokens.map { Line(id: $0.key, tokens: $0.value, cost: cost[$0.key]) }.sorted { $0.tokens > $1.tokens }
    }

    private func breakdown(_ title: String, _ lines: [Line], limit: Int = 6) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            if lines.isEmpty {
                Text("—").font(.system(size: 12)).foregroundStyle(.tertiary)
            }
            ForEach(lines.prefix(limit)) { line in
                HStack {
                    Text(line.id).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if let c = line.cost, c > 0 { Text("≈\(Fmt.usd(c))").foregroundStyle(.secondary) }
                    Text(Fmt.tokens(line.tokens)).frame(minWidth: 54, alignment: .trailing)
                }
                .font(.system(size: 12)).monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Limit geçmişi

    @ViewBuilder
    private var limits: some View {
        let since = Date().addingTimeInterval(-7 * 86400)
        let groups = store.limitGroups
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Limit geçmişi · son 7 gün", "Limit history · last 7 days", es: "Historial de límites · últimos 7 días", fr: "Historique des limites · 7 derniers jours", de: "Limitverlauf · letzte 7 Tage", zh: "限额历史 · 最近 7 天"))
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            let recent = store.limitSamples.filter { $0.t >= since }
            if recent.count < 2 {
                Text(L("Geçmiş birikiyor; uygulama çalıştıkça burada limitlerin zaman içindeki seyri görünecek.", "History is still building up; as the app runs, this shows how your limits move over time.", es: "El historial se está acumulando; con el uso de la app aquí verás la evolución de tus límites.", fr: "L'historique se constitue ; au fil du temps, l'évolution de vos limites s'affichera ici.", de: "Der Verlauf baut sich noch auf; mit der Zeit erscheint hier die Entwicklung deiner Limits.", zh: "历史记录正在积累；应用运行一段时间后，这里会显示限额的变化。"))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Chart(recent, id: \.t) { s in
                    LineMark(x: .value("time", s.t), y: .value("used", min(s.fraction, 1.2) * 100),
                             series: .value("series", "\(s.group)-\(s.index)-\(LimitHistory.window(s))"))
                        .foregroundStyle(by: .value("limit", label(s, groups)))
                        .interpolationMethod(.stepEnd)
                }
                .chartYScale(domain: 0...100)
                .chartYAxis { AxisMarks(values: [0, 50, 100]) { v in AxisGridLine(); AxisValueLabel { if let n = v.as(Int.self) { Text(Pct.text(Double(n) / 100)) } } } }
                .environment(\.locale, AppLanguage.current.locale)
                .frame(height: 150)

                ForEach(groups) { group in
                    ForEach(Array(group.windows.enumerated()), id: \.offset) { index, item in
                        let hits = LimitHistory.timesReached(store.limitSamples, group: group.id, index: index, threshold: 0.95, since: since)
                        let hour = LimitHistory.peakHour(store.limitSamples, group: group.id, index: index, since: since)
                        HStack {
                            Text("\(group.name) · \(item.name)").foregroundStyle(.secondary)
                            Spacer()
                            Text(summary(hits: hits, hour: hour))
                        }
                        .font(.system(size: 12)).monospacedDigit()
                    }
                }
            }
        }
    }

    private func label(_ s: LimitSample, _ groups: [UsageStore.LimitGroup]) -> String {
        let name = groups.first { $0.id == s.group }?.name ?? s.group
        return "\(name) · \(s.name)"
    }

    private func summary(hits: Int, hour: Int?) -> String {
        var parts = [L("\(hits) kez %95'i geçti", "reached 95% \(hits)×", es: "llegó al 95 % \(hits)×", fr: "95 % atteints \(hits)×", de: "\(hits)× 95 % erreicht", zh: "\(hits) 次达到 95%")]
        if let hour {
            let h = String(format: "%02d:00", hour)
            parts.append(L("en yoğun saat \(h)", "busiest hour \(h)", es: "hora punta \(h)", fr: "heure de pointe \(h)", de: "stärkste Stunde \(h)", zh: "最忙时段 \(h)"))
        }
        return parts.joined(separator: " · ")
    }
}

@MainActor
final class HistoryWindowController {
    static let shared = HistoryWindowController()
    private var window: NSWindow?

    func show(store: UsageStore) {
        if window == nil {
            let host = NSHostingController(rootView: HistoryView().environmentObject(store))
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        window?.title = L("AI Token Bar — Geçmiş", "AI Token Bar — History", es: "AI Token Bar — Historial", fr: "AI Token Bar — Historique", de: "AI Token Bar — Verlauf", zh: "AI Token Bar — 历史")
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
