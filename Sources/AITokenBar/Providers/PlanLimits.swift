import Foundation
import Security

/// Claude planının gerçek kullanım limitleri: 5 saatlik pencere ve 7 günlük pencere.
/// Claude Code'un `/usage` ekranıyla aynı veri.
struct PlanUsage: Equatable {
    struct Window: Equatable {
        /// 0…1 (limit aşılırsa 1'in üstü)
        var fraction: Double
        var resetsAt: Date?
    }
    /// Modele özel haftalık limit (ör. Opus, Sonnet); hesapta varsa gelir.
    struct ModelWindow: Equatable, Identifiable {
        var name: String
        var window: Window
        /// Pencerenin uzunluğu (saniye); biliniyorsa tükenme tahmini yapılabilir.
        var length: TimeInterval? = nil
        var id: String { name }
    }

    /// Pencere uzunluğuna göre satır adı: "5 Saat", "Hafta", "Ay", "30 gün"…
    static func windowTitle(minutes: Int) -> String {
        switch minutes {
        case 300: return L("5 Saat", "5 Hours", es: "5 h", fr: "5 h", de: "5 Std.", zh: "5 小时")
        case 10080: return L("Hafta", "Week", es: "Semana", fr: "Semaine", de: "Woche", zh: "本周")
        case 40320...44640: return L("Ay", "Month", es: "Mes", fr: "Mois", de: "Monat", zh: "本月")
        case 1440...:
            let d = minutes / 1440
            return L("\(d) gün", "\(d) days", es: "\(d) días", fr: "\(d) j", de: "\(d) Tage", zh: "\(d) 天")
        default:
            let h = max(1, minutes / 60)
            return L("\(h) sa", "\(h)h", es: "\(h) h", fr: "\(h) h", de: "\(h) Std.", zh: "\(h) 小时")
        }
    }
    var fiveHour: Window
    var week: Window
    var models: [ModelWindow] = []
}

/// Claude Code'un yerel oturumunu (Keychain'deki OAuth erişim belirteci) okur ve
/// Anthropic'in **resmi olmayan** kullanım uç noktasına sorar.
/// - Belirteç yalnızca api.anthropic.com'a gönderilir, hiçbir yere yazılmaz; uygulama çalışırken bellekte tutulur.
/// - Belirteç yenilenmez: yenilemek Claude Code'un kendi oturumunu bozabilir.
///   Süresi dolmuşsa Claude Code'u bir kez çalıştırmak yeterli.
/// - Keychain her sorguda okunmaz (bkz. `PlanSession`): macOS'in izin penceresi gereğinden sık çıkmasın.
enum PlanLimits {
    static let enabledKey = "enabled.planLimits"
    /// Ayarlar → "Oturumu Claude Code'un kendi aracıyla oku" (varsayılan açık).
    static let securityToolKey = "planLimits.viaSecurityTool"
    private static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    /// Oturumun durumu: bellekteki belirteç ve "yeniden sorma" kararı.
    static let session = PlanSession()

    /// `userInitiated`: kullanıcı Yenile'ye bastı. Daha önce reddedilmiş bir Keychain izni yalnızca o zaman yeniden sorulur.
    static func fetch(userInitiated: Bool = false) async throws -> PlanUsage {
        try await session.fetch(userInitiated: userInitiated, record: readRecord, file: fileBlob, stamp: recordStamp, query: query)
    }

    /// Belirteçle uç noktaya sorar; belirteç artık geçmiyorsa `ProviderError.http(401, _)` fırlatır.
    private static func query(_ token: String) async throws -> PlanUsage {
        let data = try await HTTP.get(endpoint, headers: [
            "Authorization": "Bearer \(token)",
            "anthropic-beta": "oauth-2025-04-20",
            "Accept": "application/json",
        ])
        return try parse(data)
    }

    static var expired: ProviderError {
        .notFound(L("Oturum süresi dolmuş. Claude Code'u bir kez çalıştır; limitler kendiliğinden geri gelir.", "The session has expired. Run Claude Code once; the limits come back on their own.", es: "La sesión ha caducado. Ejecuta Claude Code una vez; los límites vuelven solos.", fr: "La session a expiré. Lancez Claude Code une fois ; les limites reviennent d'elles-mêmes.", de: "Die Sitzung ist abgelaufen. Claude Code einmal starten; die Limits kommen von selbst zurück.", zh: "会话已过期。请运行一次 Claude Code，限额会自动恢复。"))
    }

    /// Uç noktanın yanıtını çözer.
    static func parse(_ data: Data) throws -> PlanUsage {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["five_hour"] != nil || root["seven_day"] != nil else {
            throw ProviderError.parse(L("limit verisi beklenen biçimde değil", "limit data is not in the expected format", es: "los datos de límite no tienen el formato esperado", fr: "les données de limite n'ont pas le format attendu", de: "Limitdaten haben nicht das erwartete Format", zh: "限额数据格式不符合预期"))
        }
        // Etkin pencere yokken alan null gelebilir: %0, bitiş saati yok.
        let idle = PlanUsage.Window(fraction: 0, resetsAt: nil)
        // "seven_day_opus" → "Opus". Yalnızca değeri dolu olanlar; model dışı alanlar atlanır.
        let prefix = "seven_day_"
        let models: [PlanUsage.ModelWindow] = root.keys.sorted().compactMap { key in
            guard key.hasPrefix(prefix), !key.contains("oauth"), let w = window(root[key]) else { return nil }
            let name = key.dropFirst(prefix.count).split(separator: "_").map { $0.capitalized }.joined(separator: " ")
            return PlanUsage.ModelWindow(name: name, window: w)
        }
        // Sorun giderme: yanıttaki alan adları (değerler değil). Model limitlerinin hangi adla geldiğini görmek için.
        if ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG"] != nil {
            let filled = root.keys.sorted().map { root[$0] is NSNull ? "\($0)(boş)" : $0 }
            FileHandle.standardError.write(Data("limit alanları: \(filled.joined(separator: ", ")) → model satırları: \((models + scopedLimits(root["limits"])).map(\.name))\n".utf8))
        }
        // Modele özel haftalık limitler `limits` listesinde gelir (1.36'da gerçek yanıtta görüldü; ör. Fable):
        // {"kind":"weekly_scoped","percent_precise":18.9,"resets_at":"…","scope":{"model":{"display_name":"Fable"}}}
        let scoped = scopedLimits(root["limits"]).filter { s in !models.contains { $0.name.caseInsensitiveCompare(s.name) == .orderedSame } }
        return PlanUsage(fiveHour: window(root["five_hour"]) ?? idle, week: window(root["seven_day"]) ?? idle, models: models + scoped + extraUsage(root["extra_usage"]))
    }

    /// Ek kullanım (plan limitinin üstünde, ücretli): hesapta açıksa ve yüzdesi geliyorsa küçük bir satır.
    private static func extraUsage(_ any: Any?) -> [PlanUsage.ModelWindow] {
        guard let d = any as? [String: Any], (d["is_enabled"] as? Bool) == true,
              let pct = (d["utilization"] as? NSNumber)?.doubleValue else { return [] }
        let name = L("Ek kullanım", "Extra usage", es: "Uso adicional", fr: "Usage supplémentaire", de: "Zusatznutzung", zh: "额外用量")
        return [.init(name: name, window: .init(fraction: pct / 100, resetsAt: (d["resets_at"] as? String).flatMap(Dates.parse)))]
    }

    /// `limits` listesindeki modele özel haftalık limitler.
    static func scopedLimits(_ any: Any?) -> [PlanUsage.ModelWindow] {
        guard let list = any as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard item["kind"] as? String == "weekly_scoped",
                  let scope = item["scope"] as? [String: Any], let model = scope["model"] as? [String: Any],
                  let name = (model["display_name"] as? String) ?? (item["scope_key"] as? String).map({ $0.capitalized }), !name.isEmpty,
                  let pct = ((item["percent_precise"] ?? item["percent"]) as? NSNumber)?.doubleValue else { return nil }
            return PlanUsage.ModelWindow(name: name, window: .init(fraction: pct / 100, resetsAt: (item["resets_at"] as? String).flatMap(Dates.parse)),
                                         length: Projection.week)
        }
    }

    private static func window(_ any: Any?) -> PlanUsage.Window? {
        guard let d = any as? [String: Any], let pct = (d["utilization"] as? NSNumber)?.doubleValue else { return nil }
        return .init(fraction: pct / 100, resetsAt: (d["resets_at"] as? String).flatMap(Dates.parse))
    }

    // MARK: Oturum

    /// Oturum neden okunamadı? Her biri kullanıcıya ayrı, yapılacak işi söyleyen bir mesajla gösterilir.
    enum SessionProblem: Equatable {
        /// Keychain'de ve dosyada kayıt yok: Claude Code'da hiç giriş yapılmamış.
        case missing
        /// Kullanıcı Keychain izin penceresini reddetti ya da kapattı. Yeniden sormak ona bırakılır.
        case denied
        /// macOS pencereyi gösteremedi (ör. ekran kilitliyken): kullanıcının kararı değil, sonra yeniden denenir.
        case blocked
        /// Kayıt var ama içinde giriş bilgisi yok (ör. yalnızca MCP oturumları) ya da bozuk.
        case noLogin

        var message: String {
            guard self == .denied else { return baseMessage }
            // Kayıt zaten Claude Code'un aracıyla okunuyorsa önerilecek tek şey köprüdür.
            if UserDefaults.standard.bool(forKey: PlanLimits.securityToolKey) {
                return baseMessage + " " + L("Sorun sürerse Ayarlar → Kaynaklar'da durum satırı köprüsüne geçebilirsin; o Keychain'e hiç dokunmaz.", "If it keeps happening, switch to the status line bridge in Settings → Sources; it never touches the Keychain.", es: "Si sigue ocurriendo, cambia al puente de la línea de estado en Ajustes → Fuentes; nunca toca el llavero.", fr: "Si cela persiste, passez au pont de la ligne d'état dans Réglages → Sources ; il ne touche jamais au trousseau.", de: "Wenn es weiter passiert, wechsle unter Einstellungen → Quellen zur Statuszeilen-Brücke; sie rührt den Schlüsselbund nie an.", zh: "如果仍然出现，请在“设置 → 来源”中改用状态栏桥接；它完全不接触钥匙串。")
            }
            return baseMessage + " " + L("Pencere sık sık yeniden çıkıyorsa Ayarlar → Kaynaklar'da \"Claude Code'un kendi aracıyla oku\" seçeneğini aç ya da durum satırı köprüsüne geç.", "If the dialog keeps coming back, turn on \"Read with Claude Code's own tool\" in Settings → Sources, or switch to the status line bridge.", es: "Si el aviso vuelve a aparecer a menudo, activa \"Leer con la herramienta de Claude Code\" en Ajustes → Fuentes o cambia al puente de la línea de estado.", fr: "Si la fenêtre revient souvent, activez « Lire avec l'outil de Claude Code » dans Réglages → Sources ou passez au pont de la ligne d'état.", de: "Wenn der Dialog immer wieder erscheint, aktiviere „Mit dem Werkzeug von Claude Code lesen“ unter Einstellungen → Quellen oder wechsle zur Statuszeilen-Brücke.", zh: "如果该窗口反复出现，请在“设置 → 来源”中打开“用 Claude Code 自己的工具读取”，或改用状态栏桥接。")
        }

        private var baseMessage: String {
            switch self {
            case .missing:
                return L("Claude Code oturumu bulunamadı. Terminalde `claude` çalıştırıp giriş yap, sonra yenile.", "No Claude Code session found. Run `claude` in a terminal and sign in, then refresh.", es: "No se encontró ninguna sesión de Claude Code. Ejecuta `claude` en un terminal, inicia sesión y actualiza.", fr: "Aucune session Claude Code trouvée. Lancez `claude` dans un terminal, connectez-vous, puis actualisez.", de: "Keine Claude-Code-Sitzung gefunden. Führe `claude` im Terminal aus, melde dich an und aktualisiere.", zh: "未找到 Claude Code 会话。请在终端运行 `claude` 并登录，然后刷新。")
            case .denied:
                return L("macOS Keychain erişimine izin vermedi; sen Yenile'ye basana kadar yeniden sorulmayacak. Yenile'ye basıp çıkan pencerede \"Her Zaman İzin Ver\" diyebilirsin.", "macOS did not allow Keychain access; it will not ask again until you press Refresh. Press Refresh and choose \"Always Allow\" in the dialog.", es: "macOS no permitió el acceso al Llavero; no volverá a preguntar hasta que pulses Actualizar. Pulsa Actualizar y elige \"Permitir siempre\" en el cuadro de diálogo.", fr: "macOS n'a pas autorisé l'accès au trousseau ; la question ne sera pas reposée tant que vous n'aurez pas cliqué sur Actualiser. Cliquez sur Actualiser et choisissez « Toujours autoriser ».", de: "macOS hat den Schlüsselbundzugriff nicht erlaubt; es wird erst wieder gefragt, wenn du auf Aktualisieren klickst. Klicke auf Aktualisieren und wähle \"Immer erlauben\".", zh: "macOS 未允许访问钥匙串；在你点击刷新之前不会再次询问。请点击刷新，并在对话框中选择“始终允许”。")
            case .blocked:
                return L("macOS şu an Keychain izin penceresini gösteremedi (ekran kilitli olabilir). Bir sonraki yenilemede yeniden denenecek.", "macOS could not show the Keychain permission dialog right now (the screen may be locked). It will be tried again on the next refresh.", es: "macOS no pudo mostrar ahora el aviso de permiso del Llavero (puede que la pantalla esté bloqueada). Se volverá a intentar en la próxima actualización.", fr: "macOS n'a pas pu afficher la fenêtre d'autorisation du trousseau pour l'instant (l'écran est peut-être verrouillé). Nouvel essai à la prochaine actualisation.", de: "macOS konnte den Schlüsselbund-Dialog gerade nicht anzeigen (vielleicht ist der Bildschirm gesperrt). Beim nächsten Aktualisieren wird es erneut versucht.", zh: "macOS 目前无法显示钥匙串授权窗口（屏幕可能已锁定）。下次刷新时会重试。")
            case .noLogin:
                return L("Claude Code kaydı bulundu ama içinde giriş bilgisi yok. Terminalde `claude` çalıştırıp `/login` ile giriş yap.", "A Claude Code record was found but it holds no login. Run `claude` in a terminal and sign in with `/login`.", es: "Se encontró un registro de Claude Code, pero no contiene un inicio de sesión. Ejecuta `claude` e inicia sesión con `/login`.", fr: "Un enregistrement Claude Code existe mais ne contient pas de connexion. Lancez `claude` et connectez-vous avec `/login`.", de: "Ein Claude-Code-Eintrag wurde gefunden, enthält aber keine Anmeldung. Führe `claude` aus und melde dich mit `/login` an.", zh: "找到了 Claude Code 记录，但其中没有登录信息。请运行 `claude` 并用 `/login` 登录。")
            }
        }
    }

    private static let service = "Claude Code-credentials"

    /// Oturum kaydını ayarda seçili yoldan okur. Doğrudan Keychain yolunda macOS izin penceresi gösterebilir.
    private static func readRecord() -> PlanSession.Record {
        UserDefaults.standard.bool(forKey: securityToolKey)
            ? toolBlob(run: runSecurityTool, listed: listedServices)
            : keychainBlob()
    }

    /// Kaydın en son ne zaman değiştiği (Keychain kaydı ya da kimlik dosyası). Yalnızca öznitelik okunur:
    /// izin penceresi çıkarmaz, içeriğe dokunmaz. Claude Code oturumu yenileyince bu tarih değişir.
    private static func recordStamp() -> Date? {
        let item = modified(of: service) ?? listedServices().filter { $0.service.hasPrefix(service) }.compactMap(\.modified).max()
        let file = (try? FileManager.default.attributesOfItem(atPath: credentialsFile.path))?[.modificationDate] as? Date
        return [item, file].compactMap { $0 }.max()
    }

    private static func modified(of name: String) -> Date? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: name,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let found = item as? [String: Any] else { return nil }
        return found[kSecAttrModificationDate as String] as? Date
    }

    /// Kayıttaki erişim belirteci; kayıt bozuksa ya da giriş bilgisi içermiyorsa nil.
    static func token(in data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else { return nil }
        return token
    }

    static func problem(keychainStatus: OSStatus, foundRecord: Bool) -> SessionProblem {
        if foundRecord { return .noLogin }
        switch keychainStatus {
        case errSecSuccess, errSecItemNotFound: return .missing
        case errSecInteractionNotAllowed: return .blocked
        default: return .denied   // errSecAuthFailed, errSecUserCanceled…
        }
    }

    /// Claude Code'un yeni sürümleri kaydı sonekli adla yazabiliyor ("Claude Code-credentials-…").
    /// Tam ad yoksa bu önekle başlayanlardan en son değişeni seçilir.
    static func pickService(from found: [(service: String, modified: Date?)]) -> String? {
        if found.contains(where: { $0.service == service }) { return service }
        return found.filter { $0.service.hasPrefix(service) }
            .max { ($0.modified ?? .distantPast) < ($1.modified ?? .distantPast) }?.service
    }

    /// Kaydı macOS'in `security` aracıyla okur. Claude Code kaydı bu araçla yazıp okuduğu için araç kaydın erişim
    /// listesindedir. Claude Code oturumu her yenilediğinde kayıt yeniden yazılır ve başka uygulamalara verilmiş
    /// "Her Zaman İzin Ver" silinir; bu yolla okununca izin penceresi yeniden çıkmaz.
    /// Varsayılan yol budur (1.27'den beri); kullanıcı Ayarlar'dan kapatırsa kayıt doğrudan okunur.
    /// `run`: aracın çıkış kodu ve çıktısı.
    static func toolBlob(run: (String) -> (status: Int32, output: Data),
                         listed: () -> [(service: String, modified: Date?)]) -> (Data?, OSStatus) {
        func read(_ name: String) -> (Data?, OSStatus) {
            let result = run(name)
            switch result.status {
            case 0: return result.output.isEmpty ? (nil, errSecItemNotFound) : (result.output, errSecSuccess)
            // security, OSStatus'un son 8 bitini çıkış kodu yapar: -25300 → 44, -25308 → 36.
            case 44: return (nil, errSecItemNotFound)            // kayıt bulunamadı
            case 36: return (nil, errSecInteractionNotAllowed)   // pencere gösterilemedi: sonra yeniden denenir
            default: return (nil, errSecAuthFailed)              // reddedildi ya da yanıtsız kaldı (zaman aşımı)
            }
        }
        let direct = read(service)
        guard direct.1 == errSecItemNotFound, let name = pickService(from: listed()), name != service else { return direct }
        return read(name)
    }

    /// `/usr/bin/security find-generic-password -s <kayıt adı> -w`. Çıktı (kaydın içeriği) yalnızca bellekte tutulur.
    static func runSecurityTool(service: String) -> (status: Int32, output: Data) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", service, "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, Data()) }
        // Bir izin penceresi açılıp yanıtsız kalırsa sonsuza dek bekleme.
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        return (p.terminationStatus, data)
    }

    /// Keychain'deki genel parola kayıtlarının adları (yalnızca öznitelikler; izin penceresi çıkarmaz).
    static func listedServices() -> [(service: String, modified: Date?)] {
        let list: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var items: CFTypeRef?
        guard SecItemCopyMatching(list as CFDictionary, &items) == errSecSuccess, let all = items as? [[String: Any]] else { return [] }
        return all.compactMap { item in
            guard let name = item[kSecAttrService as String] as? String else { return nil }
            return (name, item[kSecAttrModificationDate as String] as? Date)
        }
    }

    /// macOS burada kullanıcıya bir Keychain izin penceresi gösterebilir.
    private static func keychainBlob() -> (Data?, OSStatus) {
        func read(_ name: String) -> (Data?, OSStatus) {
            let q: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: name,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var item: CFTypeRef?
            let status = SecItemCopyMatching(q as CFDictionary, &item)
            return (status == errSecSuccess ? item as? Data : nil, status)
        }
        let direct = read(service)
        guard direct.1 == errSecItemNotFound else { return direct }
        // Tam adla yok: kayıt adlarını listele.
        guard let name = pickService(from: listedServices()) else { return direct }
        return read(name)
    }

    private static var credentialsFile: URL {
        let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        return dir.appendingPathComponent(".credentials.json")
    }

    private static func fileBlob() -> Data? { try? Data(contentsOf: credentialsFile) }
}

/// Claude Code oturumunun (erişim belirtecinin) ne zaman okunacağına karar verir. Amaç, macOS'in Keychain izin
/// penceresinin gereğinden sık çıkmaması:
/// - Okunan belirteç yalnızca bellekte tutulur ve uç nokta onu reddedene kadar yeniden kullanılır. Eskiden kayıt
///   her sorguda (3 dakikada bir) okunuyordu; pencerede "Her Zaman İzin Ver" yerine "İzin Ver" diyen kullanıcıya
///   3 dakikada bir yeniden parola soruluyordu.
/// - Belirteç reddedilince kayıt yalnızca o arada değiştiyse (Claude Code oturumu yenilediyse) yeniden okunur;
///   değişmediyse aynı belirteci verecektir, okumak boşuna pencere çıkarır.
/// - Okuma reddedildiyse (pencere kapatıldı ya da "Reddet" dendi) arka plandaki yenilemeler kayda bir daha
///   dokunmaz; yalnızca kullanıcının başlattığı yenileme yeniden sorar.
final class PlanSession: @unchecked Sendable {
    typealias Record = (blob: Data?, status: OSStatus)

    private let lock = NSLock()
    private var token: String?
    /// Uç noktanın en son reddettiği belirteç ve kaydın o okunduğundaki değişme tarihi.
    private var rejected: String?
    private var readStamp: Date?
    private var refused = false
    private var readCount = 0

    /// Kayıt kaç kez okundu (testler ve sorun giderme).
    var reads: Int { lock.withLock { readCount } }
    /// Son okuma reddedildi mi? Öyleyse yalnızca kullanıcı başlatınca yeniden sorulur.
    var isRefused: Bool { lock.withLock { refused } }

    /// Ayar değişti (limitler açıldı, okuma yolu ya da kaynak değişti): her şeyi unut, yeniden dene.
    func reset() {
        lock.withLock { token = nil; rejected = nil; readStamp = nil; refused = false }
    }

    /// `record`: oturum kaydını okur (izin penceresi çıkarabilir). `file`: kimlik dosyası. `stamp`: kaydın değişme
    /// tarihi (pencere çıkarmaz). `query`: belirteçle sorar, geçmiyorsa `ProviderError.http(401, _)` fırlatır.
    func fetch<T>(userInitiated: Bool, record: () -> Record, file: () -> Data?, stamp: () -> Date?,
                  query: (String) async throws -> T) async throws -> T {
        let first = try accessToken(userInitiated: userInitiated, record: record, file: file, stamp: stamp)
        do {
            let result = try await query(first.token)
            lock.withLock { rejected = nil }
            return result
        } catch ProviderError.http(401, _) {
            reject(first.token)
            // Kayıttan az önce okunan belirteç reddedildiyse yeniden okumak bir şey değiştirmez.
            guard first.cached else { throw PlanLimits.expired }
        }
        // Bellekteki belirteç eskimiş: Claude Code oturumu yenilemiş olabilir.
        let fresh = try accessToken(userInitiated: userInitiated, record: record, file: file, stamp: stamp)
        do {
            let result = try await query(fresh.token)
            lock.withLock { rejected = nil }
            return result
        } catch ProviderError.http(401, _) {
            reject(fresh.token)
            throw PlanLimits.expired
        }
    }

    private func reject(_ value: String) {
        lock.withLock {
            if token == value { token = nil }
            rejected = value
        }
    }

    private func accessToken(userInitiated: Bool, record: () -> Record, file: () -> Data?, stamp: () -> Date?) throws -> (token: String, cached: Bool) {
        let state = lock.withLock { (token, rejected, readStamp, refused) }
        if let cached = state.0 { return (cached, true) }
        let now = stamp()
        if !userInitiated {
            if state.3 {
                // Kullanıcı izin vermedi: kayda dokunma. Kimlik dosyası varsa (pencere çıkarmaz) onu dene.
                if let fromFile = file().flatMap(PlanLimits.token(in:)), fromFile != state.1 {
                    lock.withLock { token = fromFile }
                    return (fromFile, false)
                }
                throw ProviderError.notFound(PlanLimits.SessionProblem.denied.message)
            }
            // Reddedilen belirteçten beri kayıt değişmemiş: yeniden okumak aynı belirteci verir.
            // Tarih okunamıyorsa (kayıt yok) değişip değişmediği bilinemez: okumayı dene, pencere çıkarmaz.
            if state.1 != nil, let now, now == state.2 { throw PlanLimits.expired }
        }
        let (blob, status) = record()
        if ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG"] != nil {
            FileHandle.standardError.write(Data("oturum: kayıt okundu, durum=\(status), kullanıcı başlattı=\(userInitiated)\n".utf8))
        }
        let blobs = [blob, file()].compactMap { $0 }
        let found = blobs.lazy.compactMap(PlanLimits.token(in:)).first
        let problem = PlanLimits.problem(keychainStatus: status, foundRecord: !blobs.isEmpty)
        lock.withLock {
            readCount += 1
            readStamp = now
            token = found
            refused = found == nil && problem == .denied
        }
        guard let found else { throw ProviderError.notFound(problem.message) }
        return (found, false)
    }
}
