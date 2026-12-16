import Foundation
import SwiftUI

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var snapshots: [ProviderID: ProviderSnapshot] = [:]
    @Published private(set) var isRefreshing = false
    /// Claude planının 5 saatlik ve haftalık limit kullanımı (yoksa nil).
    @Published private(set) var plan: PlanUsage?
    @Published private(set) var planError: String?
    /// Otomatik pencere başlatmanın son durumu (Ayarlar'da gösterilir).
    @Published private(set) var autoStartStatus: String?
    @Published private(set) var isStartingWindow = false
    private var autoStartTimer: Timer?

    private var timer: Timer?
    private let providers: [ProviderID: any UsageProvider] = [
        .claudeCode: ClaudeCodeProvider(),
        .anthropic: AnthropicAdminProvider(),
        .openai: OpenAIProvider(),
        .cursor: CursorProvider(),
    ]

    static func registerDefaults() {
        var d: [String: Any] = [
            "refreshMinutes": 5,
            AppLanguage.key: AppLanguage.system.rawValue,
            PlanLimits.enabledKey: true,
            Updater.autoKey: false,
            WindowStarter.enabledKey: false,
            WindowStarter.messageKey: WindowStarter.defaultMessage,
        ]
        for id in ProviderID.allCases { d["enabled.\(id.rawValue)"] = (id == .claudeCode) }
        UserDefaults.standard.register(defaults: d)
    }

    init() {
        Self.registerDefaults()
        scheduleTimer()
        Task { await refresh() }
    }

    // MARK: Ayarlar

    var enabledIDs: [ProviderID] {
        ProviderID.allCases.filter { UserDefaults.standard.bool(forKey: "enabled.\($0.rawValue)") }
    }

    func scheduleTimer() {
        timer?.invalidate()
        let mins = max(1, UserDefaults.standard.integer(forKey: "refreshMinutes"))
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(mins * 60), repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
    }

    // MARK: Zaman aralıkları

    var todayStart: Date { Calendar.current.startOfDay(for: Date()) }

    var monthStart: Date {
        let cal = Calendar.current
        return cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? todayStart
    }

    var weekStart: Date { Calendar.current.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart }

    var lastUpdated: Date? { snapshots.values.compactMap(\.lastUpdated).max() }

    // MARK: Yenileme

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        async let planResult = fetchPlan()
        let ids = enabledIDs
        // Ay başı ya da 7 gün öncesi (hangisi eskiyse), UTC bucket kayması için 1 gün tampon
        let base = min(monthStart, weekStart)
        let since = Calendar.current.date(byAdding: .day, value: -1, to: base) ?? base

        await withTaskGroup(of: (ProviderID, Result<[UsageRecord], Error>).self) { group in
            for id in ids {
                guard let p = providers[id] else { continue }
                let secret = id.needsSecret ? Keychain.get(id.rawValue) : nil
                group.addTask {
                    do { return (id, .success(try await p.fetch(since: since, secret: secret))) }
                    catch { return (id, .failure(error)) }
                }
            }
            for await (id, result) in group {
                var s = snapshots[id] ?? ProviderSnapshot()
                switch result {
                case .success(let records):
                    s.records = records
                    s.error = nil
                    s.lastUpdated = Date()
                case .failure(let error):
                    s.error = error.localizedDescription
                }
                snapshots[id] = s
            }
        }

        for id in ProviderID.allCases where !ids.contains(id) { snapshots[id] = nil }

        switch await planResult {
        case .success(let p)?: plan = p; planError = nil
        case .failure(let e)?: planError = e.localizedDescription   // eski değer ekranda kalsın
        case nil: plan = nil; planError = nil
        }
        scheduleAutoStart()
    }

    // MARK: 5 saatlik pencereyi otomatik başlatma

    /// Pencere sürüyorsa bitişine bir zamanlayıcı kurar; bitmişse yenisini başlatır.
    func scheduleAutoStart() {
        autoStartTimer?.invalidate()
        autoStartTimer = nil
        guard UserDefaults.standard.bool(forKey: WindowStarter.enabledKey),
              UserDefaults.standard.bool(forKey: PlanLimits.enabledKey),
              let plan else { return }   // limit verisi hiç okunamadıysa körlemesine mesaj atma

        if let reset = plan.fiveHour.resetsAt, reset > Date() {
            // Bitişten biraz sonra yeniden sor; pencere gerçekten bittiyse aşağıdaki dal çalışır.
            let t = Timer(fire: reset.addingTimeInterval(20), interval: 0, repeats: false) { [weak self] _ in
                Task { @MainActor in await self?.refresh() }
            }
            RunLoop.main.add(t, forMode: .common)
            autoStartTimer = t
            return
        }
        // Etkin pencere yok (ya da bitiş saati geçti ve taze veri alınamıyor).
        let last = UserDefaults.standard.double(forKey: WindowStarter.lastSentKey)
        guard Date().timeIntervalSince1970 - last >= WindowStarter.minInterval else { return }
        Task { await startWindow() }
    }

    /// Dil değişince saklanan durum ve hata metinlerini yeni dilde yeniden üretir.
    func languageChanged() {
        autoStartStatus = nil
        Task { await refresh() }
    }

    /// Yeni 5 saatlik pencereyi başlatmak için Claude Code'a mesaj gönderir.
    func startWindow() async {
        guard !isStartingWindow else { return }
        isStartingWindow = true
        defer { isStartingWindow = false }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: WindowStarter.lastSentKey)
        let message = UserDefaults.standard.string(forKey: WindowStarter.messageKey) ?? WindowStarter.defaultMessage
        let time = Date().formatted(date: .omitted, time: .shortened)
        do {
            try await WindowStarter.send(message)
            autoStartStatus = L("Son mesaj \(time) — gönderildi.", "Last message \(time) — sent.", es: "Último mensaje \(time): enviado.", fr: "Dernier message \(time) — envoyé.", de: "Letzte Nachricht \(time) – gesendet.", zh: "上次消息 \(time)——已发送。")
        } catch {
            autoStartStatus = L("Son deneme \(time) — \(error.localizedDescription)", "Last attempt \(time) — \(error.localizedDescription)", es: "Último intento \(time): \(error.localizedDescription)", fr: "Dernière tentative \(time) — \(error.localizedDescription)", de: "Letzter Versuch \(time) – \(error.localizedDescription)", zh: "上次尝试 \(time)——\(error.localizedDescription)")
        }
        try? await Task.sleep(for: .seconds(5))
        await refresh()
    }

    private nonisolated func fetchPlan() async -> Result<PlanUsage, Error>? {
        guard UserDefaults.standard.bool(forKey: PlanLimits.enabledKey) else { return nil }
        do { return .success(try await PlanLimits.fetch()) } catch { return .failure(error) }
    }

    // MARK: Toplamlar

    private func records(_ id: ProviderID?) -> [UsageRecord] {
        if let id { return snapshots[id]?.records ?? [] }
        return snapshots.values.flatMap(\.records)
    }

    func tokens(_ id: ProviderID?, since: Date) -> TokenBreakdown {
        records(id).lazy.filter { $0.date >= since }.reduce(.zero) { $0 + $1.tokens }
    }

    func cost(_ id: ProviderID?, since: Date) -> Double? {
        let c = records(id).filter { $0.date >= since }.compactMap(\.costUSD)
        return c.isEmpty ? nil : c.reduce(0, +)
    }

    func byModel(_ id: ProviderID?, since: Date) -> [ModelUsage] {
        var m: [String: TokenBreakdown] = [:]
        for r in records(id) where r.date >= since && r.tokens.total > 0 {
            m[r.model, default: .zero] += r.tokens
        }
        return m.map { ModelUsage(model: $0.key, tokens: $0.value) }
            .sorted { $0.tokens.total > $1.tokens.total }
    }

    func dailyPoints() -> [DailyPoint] {
        let cal = Calendar.current
        let start = weekStart
        var out: [DailyPoint] = []
        for id in enabledIDs {
            var buckets: [Date: Int] = [:]
            for r in snapshots[id]?.records ?? [] where r.date >= start {
                buckets[cal.startOfDay(for: r.date), default: 0] += r.tokens.total
            }
            for (day, total) in buckets where total > 0 {
                out.append(DailyPoint(id: "\(id.rawValue)-\(day.timeIntervalSince1970)", day: day, provider: id, total: total))
            }
        }
        return out.sorted { $0.day < $1.day }
    }
}
