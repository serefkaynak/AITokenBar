import Foundation
import SwiftUI

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var snapshots: [ProviderID: ProviderSnapshot] = [:]
    @Published private(set) var isRefreshing = false
    /// Claude planının 5 saatlik ve haftalık limit kullanımı (yoksa nil).
    @Published private(set) var plan: PlanUsage?
    @Published private(set) var planError: String?
    /// Limit verisinin en son başarıyla alındığı an.
    @Published private(set) var planUpdated: Date?
    /// Durum sayfalarında bildirilen aktif sorunlar.
    @Published private(set) var issues: [ServiceIssue] = []
    private var throttle = PlanThrottle()
    private var statusChecked = Date.distantPast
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
        .codex: CodexProvider(),
        .chatgpt: ChatGPTProvider(),
        .copilot: CopilotProvider(),
        .gemini: GeminiProvider(),
        .qwen: QwenProvider(),
        .deepseek: DeepSeekProvider(),
    ]

    static func registerDefaults() {
        var d: [String: Any] = [
            "refreshMinutes": 5,
            AppLanguage.key: AppLanguage.system.rawValue,
            PlanLimits.enabledKey: true,
            Notifier.enabledKey: true,
            ServiceStatus.enabledKey: true,
            Ring.colorfulKey: true,
            UsageStore.topKey(UsageStore.claudeGroup): true,
            MenuBarAnimator.modeKey: MenuBarAnimator.Mode.refresh.rawValue,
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

    /// Örnek veriyle mi kuruldu? (Görsel üretimi; o durumda anahtar zinciri okunmaz.)
    private(set) var isPreview = false

    #if DEBUG
    /// Görünüm testleri için hazır veriyle kurulur: zamanlayıcı yok, ağ yok.
    init(previewPlan: PlanUsage?, snapshots: [ProviderID: ProviderSnapshot]) {
        Self.registerDefaults()
        isPreview = true
        plan = previewPlan
        self.snapshots = snapshots
    }
    #endif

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

    /// Kullanıcı bir sorunu çözmeye gitti (araç kuruluyor, giriş yapılıyor): o kaynak veri verene kadar,
    /// en çok 15 dakika boyunca, yarım dakikada bir kendiliğinden yeniden dener.
    func retrySoon(until id: ProviderID) {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            for _ in 0..<30 {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self else { return }
                await self.refresh()
                if let s = self.snapshots[id], s.error == nil { return }
            }
        }
    }
    private var retryTask: Task<Void, Never>?

    /// Bir kaynağın yükleme sonucu, hangi kaynağa ait olduğuyla birlikte.
    private struct Loaded: Sendable {
        let id: ProviderID
        let result: Result<([UsageRecord], ProviderExtras), Error>
    }

    /// Kaynağı okur. Kimlik parametre olarak taşınır: görev kapanışının içinde yakalanıp
    /// demet olarak döndürüldüğünde, optimize derlemede sonuçlar yanlış kaynağa yazılıyordu
    /// (Codex/Qwen sonucu Claude Code'un üstüne).
    private nonisolated static func load(_ id: ProviderID, from provider: any UsageProvider, since: Date, secret: String?) async -> Loaded {
        do {
            let records = try await provider.fetch(since: since, secret: secret)
            return Loaded(id: id, result: .success((records, try await provider.extras(secret: secret))))
        } catch {
            return Loaded(id: id, result: .failure(error))
        }
    }

    /// `force`: plan limitini en kısa aralığı beklemeden sor (elle yenileme, pencere bitişi).
    /// Hız sınırına takılmışken `force` da beklemeyi aşamaz.
    func refresh(force: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let defaults = UserDefaults.standard
        let now = Date()
        let ids = enabledIDs

        let planOn = defaults.bool(forKey: PlanLimits.enabledKey)
        let windowEnded = plan?.fiveHour.resetsAt.map { $0 <= now } ?? false
        let askPlan = planOn && throttle.shouldFetch(now: now, force: force || windowEnded || plan == nil)
        async let planResult = fetchPlan(askPlan)

        let statusOn = defaults.bool(forKey: ServiceStatus.enabledKey)
        let statusDue = statusOn && now.timeIntervalSince(statusChecked) >= ServiceStatus.interval
        if statusDue { statusChecked = now }
        async let statusResult = fetchStatus(
            statusDue,
            claude: planOn || ids.contains(.claudeCode) || ids.contains(.anthropic),
            openAI: ids.contains(.openai) || ids.contains(.codex))   // DeepSeek, Gemini ve Qwen'in durum sayfası bu biçimde değil

        // Ay başı ya da 7 gün öncesi (hangisi eskiyse), UTC bucket kayması için 1 gün tampon
        let base = min(monthStart, weekStart)
        let since = Calendar.current.date(byAdding: .day, value: -1, to: base) ?? base

        await withTaskGroup(of: Loaded.self) { group in
            for id in ids {
                guard let p = providers[id] else { continue }
                let secret = id.needsSecret ? Keychain.get(id.rawValue) : nil
                group.addTask { await Self.load(id, from: p, since: since, secret: secret) }
            }
            for await loaded in group {
                let id = loaded.id, result = loaded.result
                var s = snapshots[id] ?? ProviderSnapshot()
                switch result {
                case .success(let (records, extras)):
                    s.records = records
                    s.extras = extras
                    s.error = nil
                    s.lastUpdated = Date()
                case .failure(let error):
                    s.error = error.localizedDescription
                }
                snapshots[id] = s
            }
        }

        for id in ProviderID.allCases where !ids.contains(id) { snapshots[id] = nil }

        // Sorun giderme: AITOKENBAR_DEBUG=1 ile başlatılırsa her kaynağın sonucu stderr'e yazılır.
        if ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG"] != nil {
            for id in ids {
                let s = snapshots[id]
                FileHandle.standardError.write(Data("refresh \(id.rawValue): kayıt=\(s?.records.count ?? -1) limit=\(s?.extras.limits.count ?? 0) hata=\(s?.error ?? "-")\n".utf8))
            }
        }

        let planOutcome = await planResult
        let statusOutcome = await statusResult

        if !planOn {
            plan = nil; planError = nil; planUpdated = nil
        } else if let planOutcome {
            switch planOutcome {
            case .success(let p):
                plan = p; planError = nil; planUpdated = Date()
                throttle.succeeded(now: Date())
                notifyLimits(p)
            case .failure(let error):   // eski değer ekranda kalsın
                if case ProviderError.http(429, _) = error {
                    throttle.rateLimited(now: Date())
                    let mins = Int((throttle.backoff / 60).rounded())
                    planError = L("Anthropic limit sorgusunu geçici olarak kısıtladı. \(mins) dk sonra yeniden denenecek.", "Anthropic is rate-limiting the limit query. Retrying in \(mins) min.", es: "Anthropic está limitando la consulta de límites. Se reintentará en \(mins) min.", fr: "Anthropic limite temporairement la requête de limites. Nouvel essai dans \(mins) min.", de: "Anthropic drosselt die Limitabfrage vorübergehend. Neuer Versuch in \(mins) Min.", zh: "Anthropic 暂时限制了限额查询。\(mins) 分钟后重试。")
                } else {
                    throttle.failed(now: Date())
                    planError = error.localizedDescription
                }
            }
        }

        if !statusOn {
            issues = []; statusChecked = .distantPast
        } else if let statusOutcome {
            issues = statusOutcome
        }
        scheduleAutoStart()
        MenuBarAnimator.shared.pulse()
    }

    // MARK: 5 saatlik pencerenin bitişi ve otomatik başlatma

    /// Pencere sürüyorsa bitişine bir zamanlayıcı kurar (taze veri ve sıfırlanma bildirimi için);
    /// bitmişse ve otomatik başlatma açıksa yenisini başlatır.
    func scheduleAutoStart() {
        autoStartTimer?.invalidate()
        autoStartTimer = nil
        guard UserDefaults.standard.bool(forKey: PlanLimits.enabledKey),
              let plan else { return }   // limit verisi hiç okunamadıysa körlemesine mesaj atma

        if let reset = plan.fiveHour.resetsAt, reset > Date() {
            // Bitişten biraz sonra yeniden sor; pencere gerçekten bittiyse aşağıdaki dal çalışır.
            let t = Timer(fire: reset.addingTimeInterval(20), interval: 0, repeats: false) { [weak self] _ in
                Task { @MainActor in await self?.refresh(force: true) }
            }
            RunLoop.main.add(t, forMode: .common)
            autoStartTimer = t
            return
        }
        guard UserDefaults.standard.bool(forKey: WindowStarter.enabledKey) else { return }
        // Etkin pencere yok (ya da bitiş saati geçti ve taze veri alınamıyor).
        let last = UserDefaults.standard.double(forKey: WindowStarter.lastSentKey)
        guard Date().timeIntervalSince1970 - last >= WindowStarter.minInterval else { return }
        Task { await startWindow() }
    }

    /// Dil değişince saklanan durum ve hata metinlerini yeni dilde yeniden üretir.
    func languageChanged() {
        autoStartStatus = nil
        Task { await refresh(force: true) }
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
        await refresh(force: true)
    }

    private nonisolated func fetchPlan(_ ask: Bool) async -> Result<PlanUsage, Error>? {
        guard ask else { return nil }
        do { return .success(try await PlanLimits.fetch()) } catch { return .failure(error) }
    }

    private nonisolated func fetchStatus(_ due: Bool, claude: Bool, openAI: Bool) async -> [ServiceIssue]? {
        guard due else { return nil }
        return await ServiceStatus.fetch(claude: claude, openAI: openAI)
    }

    // MARK: Bildirimler

    /// Eşik aşımı ve sıfırlanma olaylarını izler; durum her zaman güncellenir, bildirim yalnızca açıksa gider.
    private func notifyLimits(_ plan: PlanUsage) {
        let windows: [(key: String, window: PlanUsage.Window, weekly: Bool)] = [
            ("five", plan.fiveHour, false),
            ("week", plan.week, true),
        ]
        for w in windows {
            let key = "notify.state.\(w.key)"
            var state = UserDefaults.standard.data(forKey: key)
                .flatMap { try? JSONDecoder().decode(LimitAlerts.State.self, from: $0) } ?? LimitAlerts.State()
            let events = LimitAlerts.evaluate(w.window, state: &state)
            UserDefaults.standard.set(try? JSONEncoder().encode(state), forKey: key)
            guard Notifier.enabled else { continue }
            for event in events {
                switch event {
                case .threshold(let t):
                    let title = w.weekly
                        ? L("Haftalık limitin %\(t) kadarı kullanıldı", "Weekly limit is \(t)% used", es: "Límite semanal: \(t) % usado", fr: "Limite hebdomadaire : \(t) % utilisés", de: "Wochenlimit zu \(t) % verbraucht", zh: "每周限额已使用 \(t)%")
                        : L("5 saatlik limitin %\(t) kadarı kullanıldı", "5-hour limit is \(t)% used", es: "Límite de 5 horas: \(t) % usado", fr: "Limite de 5 heures : \(t) % utilisés", de: "5-Stunden-Limit zu \(t) % verbraucht", zh: "5 小时限额已使用 \(t)%")
                    Notifier.shared.post(title: title, body: Pct.resetText(until: w.window.resetsAt) ?? "")
                case .reset:
                    let title = w.weekly
                        ? L("Haftalık limit sıfırlandı", "Weekly limit has reset", es: "El límite semanal se ha reiniciado", fr: "La limite hebdomadaire est réinitialisée", de: "Wochenlimit zurückgesetzt", zh: "每周限额已重置")
                        : L("5 saatlik limit sıfırlandı", "5-hour limit has reset", es: "El límite de 5 horas se ha reiniciado", fr: "La limite de 5 heures est réinitialisée", de: "5-Stunden-Limit zurückgesetzt", zh: "5 小时限额已重置")
                    Notifier.shared.post(title: title, body: L("Yeniden tam kapasite kullanabilirsin.", "You have full capacity again.", es: "Vuelves a tener toda la capacidad.", fr: "Vous disposez à nouveau de toute la capacité.", de: "Die volle Kapazität steht wieder bereit.", zh: "已恢复全部额度。"))
                }
            }
        }
    }

    // MARK: Limit grupları ve "üstte göster"

    /// Bir hesabın plan limitleri: Claude, ChatGPT, Copilot…
    struct LimitGroup: Identifiable {
        let id: String
        let name: String
        let windows: [PlanUsage.ModelWindow]
    }

    static let claudeGroup = "claude"
    static func topKey(_ id: String) -> String { "top.\(id)" }

    /// Bu kaynak açılır pencerenin en üstünde mi gösterilecek? (Ayarlar'dan seçilir; varsayılan yalnızca Claude.)
    func isTop(_ id: String) -> Bool { UserDefaults.standard.bool(forKey: Self.topKey(id)) }

    /// Ayarlar'da "üstte göster" değişince görünümleri yeniden çizdirir.
    func layoutChanged() { objectWillChange.send() }

    /// Verisi olan bütün limit grupları: önce Claude, sonra kaynak sırasıyla diğerleri.
    var limitGroups: [LimitGroup] {
        var groups: [LimitGroup] = []
        if let plan {
            let main = [
                PlanUsage.ModelWindow(name: PlanUsage.windowTitle(minutes: 300), window: plan.fiveHour, length: Projection.fiveHours),
                PlanUsage.ModelWindow(name: PlanUsage.windowTitle(minutes: 10080), window: plan.week, length: Projection.week),
            ]
            groups.append(LimitGroup(id: Self.claudeGroup, name: "Claude", windows: main + plan.models))
        }
        // Canlı ChatGPT limiti varsa, Codex kaydından okunan (daha eski) aynı limit gösterilmez.
        let live = !(snapshots[.chatgpt]?.extras.limits.isEmpty ?? true)
        for id in ProviderID.allCases where !(live && id == .codex) {
            guard let windows = snapshots[id]?.extras.limits, !windows.isEmpty else { continue }
            let name: String
            switch id {
            case .chatgpt, .codex: name = "ChatGPT"
            case .copilot: name = "Copilot"
            default: name = id.displayName
            }
            groups.append(LimitGroup(id: id.rawValue, name: name, windows: windows))
        }
        return groups
    }

    var topGroups: [LimitGroup] { limitGroups.filter { isTop($0.id) } }
    var lowerGroups: [LimitGroup] { limitGroups.filter { !isTop($0.id) } }

    /// Üstte gösterilmeyen bir kaynağın limitleri, kaynak listesindeki satırı için: "5 Saat %40 · Hafta %36".
    func lowerLimits(_ id: ProviderID) -> String? {
        let groupID = id == .claudeCode ? Self.claudeGroup : id.rawValue
        guard let group = lowerGroups.first(where: { $0.id == groupID }) else { return nil }
        return group.windows.map { "\($0.name) \(Pct.text($0.window.fraction))" }.joined(separator: " · ")
    }

    /// Menü çubuğundaki iki halkanın kaynağı: üstte gösterilen ilk grup, yoksa Claude.
    var menuBarGroup: LimitGroup? {
        topGroups.first ?? limitGroups.first { $0.id == Self.claudeGroup }
    }

    /// Kaynağın ilk verisi henüz gelmedi mi? (Açılışta "0" yerine "…" göstermek için.)
    func isLoading(_ id: ProviderID) -> Bool { snapshots[id] == nil }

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
