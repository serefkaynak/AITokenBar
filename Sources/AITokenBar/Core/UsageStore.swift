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
    /// Limit sorgusu gerçekten başarısız mı? (Geçici hız sınırı ve köprünün bilgi notları sayılmaz.)
    private var planFailing = false
    /// Hata veren etkin kaynaklar ve limit sorgusu ("plan"): art arda iki yenilemede ya da elle yenilemede doğrulanmış.
    /// Menü çubuğu simgesinin köşesindeki kırmızı rozetin kaynağı; açılır pencere bunları adıyla yazar (`IconStatus`).
    @Published private(set) var iconErrors: [String] = []
    var iconError: Bool { !iconErrors.isEmpty }
    private var errorStreak: [String: Int] = [:]
    private var confirmedErrors: Set<String> = []
    private var iconInput: IconEvents.Input?
    private var manualRefresh = false
    /// Durum sayfaları kendi zamanlayıcısıyla sorulur (`scheduleStatusTimer`).
    private var statusTimer: Timer?
    private var checkingStatus = false
    /// Her servisin durum sayfasından en son yanıt alınan an.
    private var statusAnswered: [String: Date] = [:]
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
        .opencode: OpenCodeProvider(),
        .deepseek: DeepSeekProvider(),
        .openrouter: OpenRouterProvider(),
        .ollama: OllamaProvider(),
    ]

    static func registerDefaults() {
        var d: [String: Any] = [
            "refreshMinutes": 5,
            AppLanguage.key: AppLanguage.en.rawValue,   // ilk kurulumda İngilizce; Ayarlar'dan değiştirilir
            PlanLimits.enabledKey: true,
            // Varsayılan açık (1.27): doğrudan okumada macOS izin penceresi birkaç saatte bir geri geliyordu.
            PlanLimits.securityToolKey: true,
            StatusBridge.sourceKey: StatusBridge.sourceQuery,
            StatusBridge.showInLineKey: true,
            UsageStore.planPriceKey: 0.0,
            Notifier.enabledKey: true,
            Notifier.incidentsKey: true,
            Notifier.runOutKey: true,
            Notifier.weekEndKey: true,
            UsageStore.balanceAlertKey: 2.0,
            Pricing.liveKey: true,
            Hotkey.key: Hotkey.Preset.off.rawValue,
            KeepAwake.key: false,
            ModelRules.enabledKey: false,
            ModelRules.metricKey: "five",
            ModelRules.remindKey: true,
            LiveSwitch.key: false,
            KeepAwake.displayKey: false,
            KeepAwake.modeKey: KeepAwake.modeAlways,
            ServiceStatus.enabledKey: true,
            ServiceStatus.minutesKey: ServiceStatus.defaultMinutes,
            Ring.colorfulKey: true,
            Ring.paceKey: false,
            MenuBarLabel.showResetKey: false,
            MenuBarLabel.contentKey: MenuBarLabel.Content.both.rawValue,
            UsageStore.topKey(UsageStore.claudeGroup): true,
            MenuBarAnimator.modeKey: MenuBarAnimator.Mode.refresh.rawValue,
            Updater.autoKey: false,
            WindowStarter.enabledKey: false,
            WindowStarter.messageKey: WindowStarter.defaultMessage,
        ]
        for id in ProviderID.allCases { d["enabled.\(id.rawValue)"] = (id == .claudeCode) }
        for (key, value) in MenuBarAnimator.defaults { d[key] = value }

        // Varsayılan dil İngilizce olmadan önce kurulmuş ve dili hiç seçmemiş kullanıcılar sistem dilinde
        // kullanıyordu; onların dili değişmesin diye bu seçim bir kez kalıcı yazılır.
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppLanguage.key) == nil,
           let domain = Bundle.main.bundleIdentifier.flatMap({ defaults.persistentDomain(forName: $0) }), !domain.isEmpty {
            defaults.set(AppLanguage.system.rawValue, forKey: AppLanguage.key)
        }
        UserDefaults.standard.register(defaults: d)
    }

    init() {
        Self.registerDefaults()
        Pricing.loadCached()
        limitSamples = LimitHistory.load()
        archive = UsageArchive.load()
        // Köprü kuruluysa ve uygulama taşındıysa komutun yolunu güncelle (kurulu değilse hiçbir şey yazılmaz).
        if StatusBridge.stableLocation, StatusBridge.installed { try? StatusBridge.install() }
        watchBridge()
        scheduleTimer()
        scheduleStatusTimer()
        Task { await refresh() }
        Task { await checkStatus() }
        // Mac uykudan uyanınca veriler bayattır: ağ gelsin diye kısa bir bekleyişten sonra hemen yenile.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                Task { await self?.checkStatus() }
                await self?.refresh()
            }
        }
    }

    private var wakeObserver: NSObjectProtocol?

    /// Veri "bayat" mı? Yenileme aralığının üç katından (en az 15 dakika) eskiyse evet; hiç gelmediyse hayır
    /// (o durumda zaten "—" görünür).
    nonisolated static func isStale(updated: Date?, refreshMinutes: Int, now: Date = Date()) -> Bool {
        guard let updated else { return false }
        return now.timeIntervalSince(updated) > Double(max(15, refreshMinutes * 3)) * 60
    }

    /// Menü çubuğunda gösterilen limitlerin verisi bayat mı? (Sayılar soluk çizilir.)
    var menuBarStale: Bool {
        guard let group = menuBarGroup else { return false }
        // Köprüde veri Claude Code kullanıldıkça gelir; kullanılmadığında eski olması bayat olduğunu göstermez.
        if group.id == Self.claudeGroup, StatusBridge.isSelected { return false }
        let updated = group.id == Self.claudeGroup ? planUpdated
            : Self.providers(forGroup: group.id).compactMap { snapshots[$0]?.lastUpdated }.max()
        return Self.isStale(updated: updated, refreshMinutes: UserDefaults.standard.integer(forKey: "refreshMinutes"))
    }

    /// Limit yüzdelerinin 30 günlük geçmişi.
    @Published private(set) var limitSamples: [LimitSample] = []

    /// Örnek veriyle mi kuruldu? (Görsel üretimi; o durumda anahtar zinciri okunmaz.)
    private(set) var isPreview = false

    #if DEBUG
    /// Görünüm testleri için hazır veriyle kurulur: zamanlayıcı yok, ağ yok.
    init(previewPlan: PlanUsage?, snapshots: [ProviderID: ProviderSnapshot], limitSamples: [LimitSample] = [], archive: [DayTotal] = [],
         issues: [ServiceIssue] = [], iconErrors: [String] = []) {
        Self.registerDefaults()
        isPreview = true
        self.limitSamples = limitSamples
        self.archive = archive
        self.issues = issues
        self.iconErrors = iconErrors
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

    /// Durum sayfalarını Ayarlar'da seçilen aralıkla sorar; veri yenilemesinin aralığına bağlı değildir.
    /// (1.29'a kadar sorgu yenilemenin içindeydi: seçilen yenileme aralığının katlarına yuvarlanıyordu.)
    func scheduleStatusTimer() {
        statusTimer?.invalidate()
        statusTimer = nil
        guard !isPreview, UserDefaults.standard.bool(forKey: ServiceStatus.enabledKey) else { return }
        let interval = ServiceStatus.interval
        let t = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.checkStatus() }
        }
        t.tolerance = interval / 20
        statusTimer = t
    }

    /// Durum sayfalarını şimdi sorar (zamanlayıcı, açılış, uyanış, elle yenileme). Kapalıysa bilinen sorunları temizler.
    func checkStatus() async {
        let defaults = UserDefaults.standard
        guard !isPreview else { return }
        guard defaults.bool(forKey: ServiceStatus.enabledKey) else {
            statusAnswered = [:]
            if !issues.isEmpty { issues = [] }
            return
        }
        guard !checkingStatus else { return }
        checkingStatus = true
        defer { checkingStatus = false }

        let ids = enabledIDs
        let answers = await ServiceStatus.fetch(
            claude: defaults.bool(forKey: PlanLimits.enabledKey) || ids.contains(.claudeCode) || ids.contains(.anthropic),
            openAI: ids.contains(.openai) || ids.contains(.codex))   // DeepSeek, Gemini ve Qwen'in durum sayfası bu biçimde değil
        // Sorgu sürerken kapatıldıysa sonucu yazma.
        guard defaults.bool(forKey: ServiceStatus.enabledKey) else { return }
        let now = Date()
        let found = ServiceStatus.merge(known: issues, answers: answers, lastAnswer: statusAnswered, now: now,
                                        keep: ServiceStatus.keep(interval: ServiceStatus.interval))
        for (name, answer) in answers where answer != .unreachable { statusAnswered[name] = now }
        if issues != found { issues = found }
        notifyIncidents()
        if ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG"] != nil {
            let line = ServiceStatus.services.compactMap { name in answers[name].map { "\(name)=\($0)" } }.joined(separator: " ")
            FileHandle.standardError.write(Data("durum sayfası: \(line) aralık=\(Int(ServiceStatus.interval)) sn sorun=\(issues.count) t=\(Int(now.timeIntervalSince1970))\n".utf8))
        }
    }

    // MARK: Zaman aralıkları

    var todayStart: Date { Calendar.current.startOfDay(for: Date()) }

    var monthStart: Date {
        let cal = Calendar.current
        return cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? todayStart
    }

    var weekStart: Date { Calendar.current.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart }

    /// Geçmiş penceresinin en eski günü (bugün dahil 30 gün).
    var historyStart: Date { Calendar.current.date(byAdding: .day, value: -29, to: todayStart) ?? todayStart }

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
        let bridge = planOn && StatusBridge.isSelected
        let askPlan = planOn && !bridge && throttle.shouldFetch(now: now, force: force || windowEnded || plan == nil)
        async let planResult = fetchPlan(askPlan, userInitiated: manualRefresh)

        // Ay başı ya da 30 gün öncesi (hangisi eskiyse; geçmiş penceresi için), UTC bucket kayması için 1 gün tampon
        let base = min(monthStart, historyStart)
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
                // Simgedeki limit bu kaynaktan geliyorsa animasyon, yeni değer ekrana yansımadan başlasın.
                updateIcon()
            }
        }

        for id in ProviderID.allCases where !ids.contains(id) { snapshots[id] = nil }

        // Sorun giderme: AITOKENBAR_DEBUG=1 ile başlatılırsa her kaynağın sonucu stderr'e yazılır.
        if ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG"] != nil {
            for id in ids {
                let s = snapshots[id]
                FileHandle.standardError.write(Data("refresh \(id.rawValue): kayıt=\(s?.records.count ?? -1) limit=\(s?.extras.limits.count ?? 0) durum=\(s?.extras.balance ?? "-") maliyet=\(self.cost(id, since: self.historyStart).map { Fmt.usd($0) } ?? "-") proje=\(Set((s?.records ?? []).compactMap(\.project)).count) model=\(Self.currentModel(in: snapshots[id]?.records ?? []) ?? "-") hata=\(s?.error ?? "-")\n".utf8))
            }
        }

        // Fiyat listesi eskiyse yenile (yalnızca fiyat dosyası indirilir).
        if await Pricing.refreshIfDue() { objectWillChange.send() }

        let planOutcome = await planResult

        if !planOn {
            plan = nil; planError = nil; planUpdated = nil
            planFailing = false
        } else if bridge {
            applyBridge()
            planFailing = false
        } else if let planOutcome {
            switch planOutcome {
            case .success(let p):
                plan = p; planError = nil; planUpdated = Date()
                planFailing = false
                throttle.succeeded(now: Date())
            case .failure(let error):   // eski değer ekranda kalsın
                if case ProviderError.http(429, _) = error {
                    planFailing = false
                    throttle.rateLimited(now: Date())
                    let mins = Int((throttle.backoff / 60).rounded())
                    planError = L("Anthropic limit sorgusunu geçici olarak kısıtladı. \(mins) dk sonra yeniden denenecek.", "Anthropic is rate-limiting the limit query. Retrying in \(mins) min.", es: "Anthropic está limitando la consulta de límites. Se reintentará en \(mins) min.", fr: "Anthropic limite temporairement la requête de limites. Nouvel essai dans \(mins) min.", de: "Anthropic drosselt die Limitabfrage vorübergehend. Neuer Versuch in \(mins) Min.", zh: "Anthropic 暂时限制了限额查询。\(mins) 分钟后重试。")
                } else {
                    planFailing = true
                    throttle.failed(now: Date())
                    planError = error.localizedDescription
                }
            }
        }

        notifyLimits()
        notifyBudgets()
        applyModelRules()
        recordLimits()
        recordUsage()
        scheduleAutoStart()
        confirmErrors(immediately: manualRefresh)
        updateIcon()
    }

    /// Kullanıcının "Yenile" düğmesi: iş sürerken simgede dönen ışık gösterilir, hatalar beklemeden rozete yansır.
    func refreshManually() async {
        guard !isRefreshing else { return }
        MenuBarAnimator.shared.setProgress("refresh", true)
        manualRefresh = true
        // Durum sayfası ayrı görevde sorulur: yanıtı gecikirse "elle yenileme" hali uzamasın.
        Task { await checkStatus() }
        await refresh(force: true)
        manualRefresh = false
        MenuBarAnimator.shared.setProgress("refresh", false)
    }

    // MARK: Menü çubuğu simgesinin olayları

    /// Hata veren kaynakları sayar. Tek seferlik aksaklıklar (uykudan uyanış, anlık ağ kesintisi) simgeye
    /// yansımasın diye bir hata ancak art arda iki yenilemede görülünce doğrulanmış sayılır;
    /// elle yenilemede beklenmez.
    private func confirmErrors(immediately: Bool) {
        var failing = Set(enabledIDs.filter { Self.isBroken(error: snapshots[$0]?.error, lastSuccess: snapshots[$0]?.lastUpdated) }.map(\.rawValue))
        if planFailing, planUpdated != nil { failing.insert("plan") }
        errorStreak = Self.errorStreaks(errorStreak, failing: failing)
        confirmedErrors = Self.confirmedErrors(errorStreak, previous: confirmedErrors, immediately: immediately)
        let keys = Self.errorKeys(confirmedErrors)
        if iconErrors != keys { iconErrors = keys }
    }

    /// Doğrulanmış hataların gösterim sırası: önce limit sorgusu, sonra kaynaklar listedeki sırasıyla.
    nonisolated static func errorKeys(_ confirmed: Set<String>) -> [String] {
        let known = ["plan"] + ProviderID.allCases.map(\.rawValue)
        return known.filter(confirmed.contains) + confirmed.subtracting(known).sorted()
    }

    /// Hata veren kaynağın kullanıcıya gösterilen adı ("plan" → Claude limitleri).
    nonisolated static func errorName(_ key: String) -> String {
        if key == "plan" {
            return L("Claude limitleri", "Claude limits", es: "Límites de Claude", fr: "Limites Claude", de: "Claude-Limits", zh: "Claude 限额")
        }
        return ProviderID(rawValue: key)?.displayName ?? key
    }

    /// Simge yalnızca "çalışıyordu, bozuldu" durumunda uyarır: uygulama açıldığından beri hiç veri vermemiş
    /// (kurulmamış, oturum açılmamış) bir kaynağın hatası pencerede görünür ama simgeyi sürekli kırmızı tutmaz.
    nonisolated static func isBroken(error: String?, lastSuccess: Date?) -> Bool { error != nil && lastSuccess != nil }

    nonisolated static func errorStreaks(_ streaks: [String: Int], failing: Set<String>) -> [String: Int] {
        var out: [String: Int] = [:]
        for key in failing { out[key] = (streaks[key] ?? 0) + 1 }
        return out
    }

    /// Doğrulanmış hatalar: iki yenilemedir süren (ya da elle yenilemede görülen) ve daha önce doğrulanıp hâlâ süren hatalar.
    nonisolated static func confirmedErrors(_ streaks: [String: Int], previous: Set<String>, immediately: Bool) -> Set<String> {
        Set(streaks.filter { $0.value >= (immediately ? 1 : 2) || previous.contains($0.key) }.keys)
    }

    /// Simgede gösterilen verinin önceki haliyle farkından olayları çıkarır ve animasyona verir.
    private func updateIcon(now: Date = Date()) {
        guard !isPreview else { return }
        let group = menuBarGroup
        let slots = (group?.windows ?? []).prefix(2).map { IconEvents.Slot(fraction: $0.window.fraction, resetsAt: $0.window.resetsAt) }
        let input = IconEvents.Input(group: group?.id, slots: Array(slots), usage: tokens(nil, since: todayStart).total, errors: confirmedErrors)
        let events = IconEvents.diff(old: iconInput, new: input, now: now)
        iconInput = input
        MenuBarAnimator.shared.handle(events)
    }

    // MARK: Durum satırı köprüsü

    /// Köprünün yazdığı kaydı okur ve limitleri ondan kurar. Ağ ve Keychain kullanılmaz.
    private func applyBridge(now: Date = Date()) {
        let installed = StatusBridge.installed
        let missing = installed ? nil : L("Durum satırı köprüsü kurulu değil: Ayarlar → Kaynaklar → \"Köprüyü kur\".", "The status line bridge is not installed: Settings → Sources → \"Install bridge\".", es: "El puente de la línea de estado no está instalado: Ajustes → Fuentes → \"Instalar puente\".", fr: "Le pont de la ligne d'état n'est pas installé : Réglages → Sources → « Installer le pont ».", de: "Die Statuszeilen-Brücke ist nicht installiert: Einstellungen → Quellen → „Brücke installieren“.", zh: "状态栏桥接尚未安装：设置 → 来源 → “安装桥接”。")
        guard let snapshot = StatusBridge.readSnapshot() else {
            plan = nil; planUpdated = nil
            planError = missing ?? L("Köprü kurulu. Claude Code'da bir mesaj gönderdiğinde limitler burada görünür.", "The bridge is installed. Your limits show up here once you send a message in Claude Code.", es: "El puente está instalado. Los límites aparecerán aquí cuando envíes un mensaje en Claude Code.", fr: "Le pont est installé. Vos limites apparaîtront ici dès que vous enverrez un message dans Claude Code.", de: "Die Brücke ist installiert. Die Limits erscheinen hier, sobald du in Claude Code eine Nachricht sendest.", zh: "桥接已安装。在 Claude Code 中发送一条消息后，限额会显示在这里。")
            return
        }
        plan = StatusBridge.planUsage(snapshot, now: now)
        planUpdated = Date(timeIntervalSince1970: snapshot.updated)
        planError = missing
    }

    private var bridgeWatch: DispatchSourceFileSystemObject?
    private var bridgeDebounce: DispatchWorkItem?

    /// Uygulamanın veri klasörünü izler: köprü yeni limit yazınca (Claude Code'un her yanıtından sonra)
    /// yenileme aralığını beklemeden ekrana yansır.
    private func watchBridge() {
        let fd = open(AppFiles.directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.bridgeDebounce?.cancel()
                let work = DispatchWorkItem { [weak self] in Task { @MainActor in self?.bridgeChanged() } }
                self.bridgeDebounce = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        bridgeWatch = source
    }

    private func bridgeChanged() {
        guard StatusBridge.isSelected, UserDefaults.standard.bool(forKey: PlanLimits.enabledKey), !isRefreshing else { return }
        let before = plan
        applyBridge()
        guard plan != before else { return }
        notifyLimits()
        applyModelRules()
        recordLimits()
        scheduleAutoStart()
        updateIcon()
    }

    // MARK: Günlük toplamların arşivi

    /// Günlük kullanım toplamları (kaynak dosyalar silinse de kalır); geçmiş penceresinin 30 günden eski kısmı buradan gelir.
    private(set) var archive: [DayTotal] = []
    private var archiveSaved = Date.distantPast

    /// Yüklü kayıtların günlük toplamlarını arşive işler. Diske en çok 10 dakikada bir, ya da yeni bir gün eklenince yazılır.
    private func recordUsage(now: Date = Date()) {
        guard !isPreview else { return }
        let fresh = UsageArchive.totals(entries(since: .distantPast))
        let updated = UsageArchive.merged(archive, fresh: fresh, today: now)
        guard updated != archive else { return }
        let newDay = Set(updated.map(\.day)) != Set(archive.map(\.day))
        archive = updated
        if newDay || now.timeIntervalSince(archiveSaved) > 600 {
            UsageArchive.save(updated)
            archiveSaved = now
        }
    }

    /// Geçmiş penceresi için kayıtlar: son 30 gün canlı kayıtlardan, daha eskisi arşivden.
    func historyEntries(since: Date) -> [(id: ProviderID, record: UsageRecord)] {
        let live = historyStart
        var out = entries(since: max(since, live))
        if since < live {
            let enabled = Set(enabledIDs)
            out += UsageArchive.records(archive, from: since, before: live).filter { enabled.contains($0.id) }
        }
        return out
    }

    // MARK: Abonelik karşılığı

    /// Ayarlar → "Claude abonelik ücreti (aylık $)"; 0 = kapalı.
    static let planPriceKey = "plan.price.claude"

    /// Bu ayki Claude Code kullanımının API fiyatıyla karşılığı ve abonelik ücretinin kaç katı olduğu.
    struct PlanValue: Equatable {
        let spent: Double
        let price: Double
        var multiple: Double { price > 0 ? spent / price : 0 }
        /// "≈$2140.00 · 21×"; 10 kattan azsa bir ondalık ("3.4×").
        var text: String {
            let m = multiple
            return "≈\(Fmt.usd(spent)) · \(m >= 10 ? String(format: "%.0f", m) : String(format: "%.1f", m))×"
        }
    }

    var planValue: PlanValue? {
        let price = UserDefaults.standard.double(forKey: Self.planPriceKey)
        guard price > 0, let spent = cost(.claudeCode, since: monthStart), spent > 0 else { return nil }
        return PlanValue(spent: spent, price: price)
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
        // Köprüde pencere yalnızca Claude Code'un bildirdiği veriden bilinir; gönderilen mesajın yeni pencereyi
        // başlattığı görülemez. Yinelenen mesaj atmamak için otomatik başlatma yalnızca sorgu modunda çalışır.
        guard !StatusBridge.isSelected else { return }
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
        MenuBarAnimator.shared.setProgress("window", true)
        defer {
            isStartingWindow = false
            MenuBarAnimator.shared.setProgress("window", false)
        }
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

    private nonisolated func fetchPlan(_ ask: Bool, userInitiated: Bool) async -> Result<PlanUsage, Error>? {
        guard ask else { return nil }
        do { return .success(try await PlanLimits.fetch(userInitiated: userInitiated)) } catch { return .failure(error) }
    }

    // MARK: Bildirimler

    /// Eşik aşımı ve sıfırlanma olaylarını izler; durum her zaman güncellenir, bildirim yalnızca açıksa gider.
    static let balanceAlertKey = "notify.balanceBelow"

    /// Açık olan bütçeler: ad, harcanan (tahmini), sınır.
    struct BudgetLine: Identifiable {
        let id: String
        let name: String
        let spent: Double
        let budget: Double
        var fraction: Double { budget > 0 ? spent / budget : 0 }
    }

    var budgets: [BudgetLine] {
        let d = UserDefaults.standard
        var out: [BudgetLine] = []
        let daily = d.double(forKey: Budget.dailyKey), monthly = d.double(forKey: Budget.monthlyKey)
        if daily > 0 {
            out.append(BudgetLine(id: "daily", name: L("Günlük bütçe", "Daily budget", es: "Presupuesto diario", fr: "Budget quotidien", de: "Tagesbudget", zh: "每日预算"),
                                  spent: cost(nil, since: todayStart) ?? 0, budget: daily))
        }
        if monthly > 0 {
            out.append(BudgetLine(id: "monthly", name: L("Aylık bütçe", "Monthly budget", es: "Presupuesto mensual", fr: "Budget mensuel", de: "Monatsbudget", zh: "每月预算"),
                                  spent: cost(nil, since: monthStart) ?? 0, budget: monthly))
        }
        return out
    }

    /// Model kurallarının son durumu (Ayarlar'da gösterilir).
    @Published private(set) var modelRuleError: String?

    /// Kuralların baktığı doluluk yüzdesi; plan verisi yoksa nil.
    var modelRulePercent: Double? {
        // Deneme için: AITOKENBAR_DEBUG_PERCENT=62 doluluğu elle verir.
        if let forced = ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG_PERCENT"].flatMap(Double.init) { return forced }
        guard let plan else { return nil }
        let window = UserDefaults.standard.string(forKey: ModelRules.metricKey) == "week" ? plan.week : plan.fiveHour
        // Süresi dolmuş pencere sıfırlanmış sayılır.
        if let reset = window.resetsAt, reset < Date() { return 0 }
        return window.fraction * 100
    }

    /// Limit doluluğuna göre Claude Code'un modelini ve eforunu ayar dosyasına yazar; değişince bildirir.
    func applyModelRules() {
        if ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG"] != nil {
            FileHandle.standardError.write(Data("model kuralı: açık=\(UserDefaults.standard.bool(forKey: ModelRules.enabledKey)) yüzde=\(modelRulePercent.map { String(Int($0)) } ?? "yok")\n".utf8))
        }
        guard !isPreview, UserDefaults.standard.bool(forKey: ModelRules.enabledKey) else { modelRuleError = nil; return }
        guard let percent = modelRulePercent else { return }
        defer {
            if ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG"] != nil {
                FileHandle.standardError.write(Data("model kuralı: yüzde=\(Int(percent)) uygulanan=\(UserDefaults.standard.string(forKey: ModelRules.appliedKey) ?? "-") hata=\(modelRuleError ?? "-")\n".utf8))
            }
        }
        do {
            try ModelRules.syncHook()
            let changed = try ModelRules.evaluate(percent: percent)
            if let changed { LiveSwitch.shared.schedule(changed) }
            if changed != nil { MenuBarAnimator.shared.modelChanged() }
            if let rule = changed, Notifier.enabled {
                Notifier.shared.post(
                    title: L("Claude Code modeli: \(rule.model) · \(rule.effort)", "Claude Code model: \(rule.model) · \(rule.effort)", es: "Modelo de Claude Code: \(rule.model) · \(rule.effort)", fr: "Modèle Claude Code : \(rule.model) · \(rule.effort)", de: "Claude-Code-Modell: \(rule.model) · \(rule.effort)", zh: "Claude Code 模型：\(rule.model) · \(rule.effort)"),
                    body: L("Limit %\(Int(percent.rounded())). Yeni oturumlar bu ayarla başlar; açık oturumda /model \(rule.model) yaz.", "Limit at \(Int(percent.rounded()))%. New sessions start with this; in an open session type /model \(rule.model).", es: "Límite al \(Int(percent.rounded())) %. Las sesiones nuevas empiezan así; en una sesión abierta escribe /model \(rule.model).", fr: "Limite à \(Int(percent.rounded())) %. Les nouvelles sessions démarrent ainsi ; dans une session ouverte, tapez /model \(rule.model).", de: "Limit bei \(Int(percent.rounded())) %. Neue Sitzungen starten so; in einer offenen Sitzung /model \(rule.model) eingeben.", zh: "限额 \(Int(percent.rounded()))%。新会话将使用此设置；在已打开的会话中输入 /model \(rule.model)。"))
            }
            modelRuleError = nil
        } catch {
            modelRuleError = error.localizedDescription
        }
    }

    /// Kurallar kapatılınca hook'u kaldırır.
    func modelRulesChanged() {
        UserDefaults.standard.removeObject(forKey: ModelRules.appliedKey)
        if UserDefaults.standard.bool(forKey: ModelRules.enabledKey) { applyModelRules() }
        else if !isPreview { LiveSwitch.shared.cancel(); do { try ModelRules.syncHook(); modelRuleError = nil } catch { modelRuleError = error.localizedDescription } }
        objectWillChange.send()
    }

    /// Bütçenin %80'i ve %100'ü geçilince, dönem başına birer kez bildirir.
    private func notifyBudgets(now: Date = Date()) {
        let defaults = UserDefaults.standard
        let all: [(id: String, name: String, key: String, since: Date, period: String)] = [
            ("daily", L("Günlük bütçe", "Daily budget", es: "Presupuesto diario", fr: "Budget quotidien", de: "Tagesbudget", zh: "每日预算"), Budget.dailyKey, todayStart, Budget.dayPeriod(now)),
            ("monthly", L("Aylık bütçe", "Monthly budget", es: "Presupuesto mensual", fr: "Budget mensuel", de: "Monatsbudget", zh: "每月预算"), Budget.monthlyKey, monthStart, Budget.monthPeriod(now)),
        ]
        for b in all {
            let limit = defaults.double(forKey: b.key)
            let spent = cost(nil, since: b.since) ?? 0
            let stateKey = "budget.state.\(b.id)"
            var state = defaults.data(forKey: stateKey).flatMap { try? JSONDecoder().decode(Budget.State.self, from: $0) } ?? Budget.State()
            let crossed = Budget.evaluate(spent: spent, budget: limit, period: b.period, state: &state)
            defaults.set(try? JSONEncoder().encode(state), forKey: stateKey)
            guard let crossed, Notifier.enabled else { continue }
            Notifier.shared.post(
                title: crossed >= 100
                    ? L("\(b.name) aşıldı", "\(b.name) exceeded", es: "\(b.name) superado", fr: "\(b.name) dépassé", de: "\(b.name) überschritten", zh: "\(b.name)已超出")
                    : L("\(b.name): %\(crossed) harcandı", "\(b.name): \(crossed)% spent", es: "\(b.name): \(crossed) % gastado", fr: "\(b.name) : \(crossed) % dépensés", de: "\(b.name): \(crossed) % ausgegeben", zh: "\(b.name)：已花费 \(crossed)%"),
                body: "≈\(Fmt.usd(spent)) / \(Fmt.usd(limit))")
        }
    }

    /// Bütün limit grupları (Claude, ChatGPT, Copilot…) için eşik ve sıfırlanma bildirimleri; düşük bakiye uyarısı.
    /// Servis sorunu başlayınca ve bitince bir kez bildirir (Ayarlar → Bildirimler). Bildirilen sorunlar saklanır:
    /// uygulama yeniden açılınca süren bir sorun yeniden bildirilmez.
    private func notifyIncidents() {
        let defaults = UserDefaults.standard
        let notified = defaults.stringArray(forKey: Notifier.incidentsStateKey) ?? []
        let change = ServiceStatus.changes(notified: notified, now: issues)
        guard !change.started.isEmpty || !change.ended.isEmpty else { return }
        defaults.set(issues.map(\.service), forKey: Notifier.incidentsStateKey)
        guard Notifier.enabled, defaults.bool(forKey: Notifier.incidentsKey) else { return }
        for issue in change.started {
            Notifier.shared.post(
                title: L("\(issue.service) servisinde sorun", "\(issue.service) incident", es: "Incidencia en \(issue.service)", fr: "Incident chez \(issue.service)", de: "Störung bei \(issue.service)", zh: "\(issue.service) 服务故障"),
                body: issue.detail)
        }
        for service in change.ended {
            Notifier.shared.post(
                title: L("\(service) servisindeki sorun bitti", "\(service) incident is over", es: "La incidencia de \(service) ha terminado", fr: "L'incident chez \(service) est terminé", de: "Störung bei \(service) behoben", zh: "\(service) 服务故障已结束"),
                body: L("Durum sayfası artık sorun bildirmiyor.", "The status page no longer reports a problem.", es: "La página de estado ya no informa de ningún problema.", fr: "La page d'état ne signale plus de problème.", de: "Die Statusseite meldet kein Problem mehr.", zh: "状态页不再报告问题。"))
        }
    }

    private func notifyLimits() {
        let defaults = UserDefaults.standard
        for group in limitGroups {
            for (index, item) in group.windows.enumerated() {
                // Claude'un ilk iki penceresi eski anahtarlarını korur (bildirim durumu sürsün).
                let legacy = group.id == Self.claudeGroup && index < 2 ? ["five", "week"][index] : "\(group.id).\(index)"
                let key = "notify.state.\(legacy)"
                var state = defaults.data(forKey: key)
                    .flatMap { try? JSONDecoder().decode(LimitAlerts.State.self, from: $0) } ?? LimitAlerts.State()
                let events = LimitAlerts.evaluate(item.window, state: &state)
                defaults.set(try? JSONEncoder().encode(state), forKey: key)
                guard Notifier.enabled else { continue }
                let what = "\(group.name) · \(item.name)"
                // Haftalık limit: sıfırlanmaya 10 ve 5 saat kala (son iki 5 saatlik dilim) ne kadar kaldığını hatırlat.
                let endKey = "notify.weekEnd.\(legacy)"
                let sent = defaults.dictionary(forKey: endKey)
                if index < 2, (item.length ?? 0) >= 6 * 86400, defaults.bool(forKey: Notifier.weekEndKey),
                   let mark = Projection.weekEndMark(resetsAt: item.window.resetsAt, sentFor: sent?["reset"] as? Double, sentMark: sent?["mark"] as? Int) {
                    defaults.set(["reset": item.window.resetsAt?.timeIntervalSince1970 ?? 0, "mark": mark], forKey: endKey)
                    let used = Int((item.window.fraction * 100).rounded()), free = max(0, 100 - used)
                    let advice = item.window.fraction >= 0.85
                        ? L("Limit dolmak üzere; yavaşla.", "The limit is almost used up; slow down.", es: "El límite está casi agotado; reduce el ritmo.", fr: "La limite est presque épuisée ; ralentissez.", de: "Das Limit ist fast aufgebraucht; langsamer.", zh: "限额即将用完，请放慢。")
                        : L("Kullanılmayan kısım sonraki haftaya devretmez; hızlanabilirsin.", "Unused capacity does not carry over; you can speed up.", es: "Lo no usado no se acumula; puedes acelerar.", fr: "Le reste n'est pas reporté ; vous pouvez accélérer.", de: "Ungenutztes verfällt; du kannst Tempo machen.", zh: "未用部分不会结转，可以加快使用。")
                    Notifier.shared.post(
                        title: L("\(what): sıfırlanmaya \(mark) saat kaldı", "\(what): resets in \(mark) hours", es: "\(what): se reinicia en \(mark) horas", fr: "\(what) : réinitialisation dans \(mark) heures", de: "\(what): Reset in \(mark) Stunden", zh: "\(what)：\(mark) 小时后重置"),
                        body: L("%\(used) kullanıldı, %\(free) kaldı. \(advice)", "\(used)% used, \(free)% left. \(advice)", es: "\(used) % usado, \(free) % libre. \(advice)", fr: "\(used) % utilisés, \(free) % restants. \(advice)", de: "\(used) % genutzt, \(free) % frei. \(advice)", zh: "已用 \(used)%，剩余 \(free)%。\(advice)"))
                }
                // Şimdiki hızla 1 saatten kısa sürede dolacaksa: pencere başına bir kez.
                let soonKey = "notify.runOut.\(legacy)"
                if defaults.bool(forKey: Notifier.runOutKey),
                   let full = Projection.runOutAlert(fraction: item.window.fraction, resetsAt: item.window.resetsAt, length: item.length,
                                                     alreadyFor: defaults.object(forKey: soonKey) as? Double, lead: Notifier.runOutLead) {
                    defaults.set(item.window.resetsAt?.timeIntervalSince1970, forKey: soonKey)
                    let at = full.formatted(date: .omitted, time: .shortened)
                    Notifier.shared.post(
                        title: L("\(what): bu hızla \(at) civarında dolacak", "\(what): at this pace it runs out around \(at)", es: "\(what): a este ritmo se agota hacia las \(at)", fr: "\(what) : à ce rythme, épuisé vers \(at)", de: "\(what): bei diesem Tempo gegen \(at) aufgebraucht", zh: "\(what)：按此速度约 \(at) 用完"),
                        body: L("Şu an %\(Int(item.window.fraction * 100)). \(Pct.resetText(until: item.window.resetsAt) ?? "")", "Now at \(Int(item.window.fraction * 100))%. \(Pct.resetText(until: item.window.resetsAt) ?? "")", es: "Ahora al \(Int(item.window.fraction * 100)) %. \(Pct.resetText(until: item.window.resetsAt) ?? "")", fr: "Actuellement \(Int(item.window.fraction * 100)) %. \(Pct.resetText(until: item.window.resetsAt) ?? "")", de: "Aktuell \(Int(item.window.fraction * 100)) %. \(Pct.resetText(until: item.window.resetsAt) ?? "")", zh: "当前 \(Int(item.window.fraction * 100))%。\(Pct.resetText(until: item.window.resetsAt) ?? "")"))
                }
                for event in events {
                    switch event {
                    case .threshold(let t):
                        Notifier.shared.post(
                            title: L("\(what): limitin %\(t) kadarı kullanıldı", "\(what): \(t)% of the limit used", es: "\(what): \(t) % del límite usado", fr: "\(what) : \(t) % de la limite utilisés", de: "\(what): \(t) % des Limits verbraucht", zh: "\(what)：限额已使用 \(t)%"),
                            body: Pct.resetText(until: item.window.resetsAt) ?? "")
                    case .reset:
                        Notifier.shared.post(
                            title: L("\(what): limit sıfırlandı", "\(what): the limit has reset", es: "\(what): el límite se ha reiniciado", fr: "\(what) : la limite est réinitialisée", de: "\(what): Limit zurückgesetzt", zh: "\(what)：限额已重置"),
                            body: L("Yeniden tam kapasite kullanabilirsin.", "You have full capacity again.", es: "Vuelves a tener toda la capacidad.", fr: "Vous disposez à nouveau de toute la capacité.", de: "Die volle Kapazität steht wieder bereit.", zh: "已恢复全部额度。"))
                    }
                }
            }
        }

        // Bakiye: eşiğin altına ilk inişte bir kez; yeniden üstüne çıkınca sıfırlanır.
        let floor = defaults.double(forKey: Self.balanceAlertKey)
        for id in enabledIDs {
            guard let value = snapshots[id]?.extras.balanceValue else { continue }
            let key = "notify.balance.\(id.rawValue)"
            let low = floor > 0 && value < floor
            if low, !defaults.bool(forKey: key), Notifier.enabled {
                Notifier.shared.post(
                    title: L("\(id.displayName): bakiye azaldı", "\(id.displayName): balance is low", es: "\(id.displayName): saldo bajo", fr: "\(id.displayName) : solde faible", de: "\(id.displayName): Guthaben niedrig", zh: "\(id.displayName)：余额不足"),
                    body: L("Kalan: \(Fmt.usd(value))", "Remaining: \(Fmt.usd(value))", es: "Restante: \(Fmt.usd(value))", fr: "Restant : \(Fmt.usd(value))", de: "Verbleibend: \(Fmt.usd(value))", zh: "剩余：\(Fmt.usd(value))"))
            }
            defaults.set(low, forKey: key)
        }
    }

    /// O anki limit değerlerini geçmişe yazar.
    private func recordLimits(now: Date = Date()) {
        // Claude limiti okunamadıysa ekrandaki eski değer geçmişe yeniden yazılmaz.
        let new = limitGroups.filter { !($0.id == Self.claudeGroup && planError != nil) }.flatMap { group in
            group.windows.enumerated().map { index, item in
                LimitSample(t: now, group: group.id, index: index, name: item.name, fraction: item.window.fraction, resetsAt: item.window.resetsAt)
            }
        }
        let updated = LimitHistory.appended(limitSamples, new: new, now: now)
        guard updated != limitSamples else { return }
        limitSamples = updated
        LimitHistory.save(updated)
    }

    // MARK: Limit grupları ve "üstte göster"

    /// Bir hesabın plan limitleri: Claude, ChatGPT, Copilot…
    struct LimitGroup: Identifiable {
        let id: String
        let name: String
        let windows: [PlanUsage.ModelWindow]
    }

    nonisolated static let claudeGroup = "claude"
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

    /// Tahmini maliyet: kaynağın bildirdiği, yoksa model fiyat listesinden hesaplanan.
    func cost(_ id: ProviderID?, since: Date) -> Double? {
        let c = records(id).filter { $0.date >= since }.compactMap(\.estimatedCost)
        return c.isEmpty ? nil : c.reduce(0, +)
    }

    /// Bütün kayıtlar, kaynağıyla birlikte (geçmiş penceresi için).
    /// Kayıtlardan "şu an kullanılan" model: son 24 saatteki en yeni kaydın modeli
    /// (aynı ana düşen kayıtlarda en çok token harcayan). Sondaki tarih eki atılır.
    nonisolated static func currentModel(in records: [UsageRecord], now: Date = Date()) -> String? {
        let recent = records.filter {
            $0.tokens.total > 0 && !$0.model.isEmpty && !$0.model.hasPrefix("<")
                && $0.date > now.addingTimeInterval(-86400) && $0.date <= now.addingTimeInterval(3600)
        }
        guard let last = recent.max(by: { ($0.date, $0.tokens.total) < ($1.date, $1.tokens.total) }) else { return nil }
        return shortModel(last.model)
    }

    /// "claude-opus-5-5-20261101" → "claude-opus-5-5".
    nonisolated static func shortModel(_ name: String) -> String {
        guard let dash = name.lastIndex(of: "-") else { return name }
        let tail = name[name.index(after: dash)...]
        return tail.count == 8 && tail.allSatisfy(\.isNumber) ? String(name[..<dash]) : name
    }

    func currentModel(_ id: ProviderID) -> String? {
        Self.currentModel(in: snapshots[id]?.records ?? [])
    }

    /// Bir limit grubunun (üstteki halkalar) beslendiği kaynaklar: Claude planı Claude Code kayıtlarından,
    /// ChatGPT planı Codex CLI kayıtlarından model adını alır.
    nonisolated static func providers(forGroup group: String) -> [ProviderID] {
        if group == claudeGroup { return [.claudeCode] }
        guard let id = ProviderID(rawValue: group) else { return [] }
        return id == .chatgpt ? [.chatgpt, .codex] : [id]
    }

    /// Üstteki halkaların başlığı: "Claude Opus 5.5". Model bilinmiyorsa yalnızca kaynak adı.
    /// `compact`: yan yana dar halkalarda yalnızca model (kaynak adı aşağıdaki satırlarda zaten yazar).
    func topLabel(_ group: LimitGroup, compact: Bool = false) -> String {
        let records = Self.providers(forGroup: group.id).flatMap { snapshots[$0]?.records ?? [] }
        return Self.topLabel(name: group.name, model: Self.currentModel(in: records), compact: compact)
    }

    /// Kullanılan modelin ayrı tutulan haftalık limiti (ör. Fable): planın model satırları arasında adı modelin
    /// ailesiyle eşleşen. Yoksa nil (ortak limit kullanılıyordur).
    func modelLimit(_ group: LimitGroup) -> PlanUsage.ModelWindow? {
        guard group.id == Self.claudeGroup, let plan else { return nil }
        let records = Self.providers(forGroup: group.id).flatMap { snapshots[$0]?.records ?? [] }
        return Self.modelLimit(model: Self.currentModel(in: records), in: plan.models)
    }

    nonisolated static func modelLimit(model: String?, in windows: [PlanUsage.ModelWindow]) -> PlanUsage.ModelWindow? {
        guard let model = model?.lowercased() else { return nil }
        let families = ["fable", "opus", "sonnet", "haiku"]
        guard let family = families.first(where: { model.contains($0) }) else { return nil }
        return windows.first { $0.name.lowercased().split(separator: " ").contains(Substring(family)) }
    }

    nonisolated static func topLabel(name: String, model: String?, compact: Bool = false) -> String {
        guard let model else { return name }
        let pretty = prettyModel(model)
        if compact { return pretty }
        let brand = name.split(separator: " ").first.map(String.init) ?? name
        return pretty != model && pretty.lowercased().hasPrefix(brand.lowercased()) ? pretty : "\(name) · \(pretty)"
    }

    /// "claude-opus-5-5" → "Claude Opus 5.5", "gpt-5-codex" → "GPT 5 Codex". Tanımadığı adlara dokunmaz.
    nonisolated static func prettyModel(_ name: String) -> String {
        let parts = name.split(separator: "-").map(String.init)
        guard parts.count > 1, ["claude", "gpt"].contains(parts[0].lowercased()) else { return name }
        var words: [String] = []
        var lastWasNumber = false
        for part in parts {
            let isNumber = part.allSatisfy(\.isNumber)
            if isNumber, lastWasNumber, let last = words.popLast() {
                words.append("\(last).\(part)")
            } else {
                words.append(part.lowercased() == "gpt" ? "GPT" : part.prefix(1).uppercased() + part.dropFirst())
            }
            lastWasNumber = isNumber
        }
        return words.joined(separator: " ")
    }

    func entries(since: Date) -> [(id: ProviderID, record: UsageRecord)] {
        enabledIDs.flatMap { id in (snapshots[id]?.records ?? []).filter { $0.date >= since }.map { (id, $0) } }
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
