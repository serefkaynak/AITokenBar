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
/// - Belirteç yalnızca api.anthropic.com'a gönderilir, hiçbir yere yazılmaz.
/// - Belirteç yenilenmez: yenilemek Claude Code'un kendi oturumunu bozabilir.
///   Süresi dolmuşsa Claude Code'u bir kez çalıştırmak yeterli.
enum PlanLimits {
    static let enabledKey = "enabled.planLimits"
    private static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    static func fetch() async throws -> PlanUsage {
        let token = try accessToken()
        let data: Data
        do {
            data = try await HTTP.get(endpoint, headers: [
                "Authorization": "Bearer \(token)",
                "anthropic-beta": "oauth-2025-04-20",
                "Accept": "application/json",
            ])
        } catch ProviderError.http(401, _) {
            throw ProviderError.notFound(L("Oturum süresi dolmuş. Claude Code'u bir kez çalıştır, sonra yenile.", "The session has expired. Run Claude Code once, then refresh.", es: "La sesión ha caducado. Ejecuta Claude Code una vez y luego actualiza.", fr: "La session a expiré. Lancez Claude Code une fois, puis actualisez.", de: "Die Sitzung ist abgelaufen. Claude Code einmal starten, dann aktualisieren.", zh: "会话已过期。请运行一次 Claude Code，然后刷新。"))
        }
        return try parse(data)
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
        return PlanUsage(fiveHour: window(root["five_hour"]) ?? idle, week: window(root["seven_day"]) ?? idle, models: models + extraUsage(root["extra_usage"]))
    }

    /// Ek kullanım (plan limitinin üstünde, ücretli): hesapta açıksa ve yüzdesi geliyorsa küçük bir satır.
    private static func extraUsage(_ any: Any?) -> [PlanUsage.ModelWindow] {
        guard let d = any as? [String: Any], (d["is_enabled"] as? Bool) == true,
              let pct = (d["utilization"] as? NSNumber)?.doubleValue else { return [] }
        let name = L("Ek kullanım", "Extra usage", es: "Uso adicional", fr: "Usage supplémentaire", de: "Zusatznutzung", zh: "额外用量")
        return [.init(name: name, window: .init(fraction: pct / 100, resetsAt: (d["resets_at"] as? String).flatMap(Dates.parse)))]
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
        /// macOS Keychain erişimine izin vermedi (pencere reddedildi ya da gösterilemedi).
        case denied
        /// Kayıt var ama içinde giriş bilgisi yok (ör. yalnızca MCP oturumları) ya da bozuk.
        case noLogin

        var message: String {
            switch self {
            case .missing:
                return L("Claude Code oturumu bulunamadı. Terminalde `claude` çalıştırıp giriş yap, sonra yenile.", "No Claude Code session found. Run `claude` in a terminal and sign in, then refresh.", es: "No se encontró ninguna sesión de Claude Code. Ejecuta `claude` en un terminal, inicia sesión y actualiza.", fr: "Aucune session Claude Code trouvée. Lancez `claude` dans un terminal, connectez-vous, puis actualisez.", de: "Keine Claude-Code-Sitzung gefunden. Führe `claude` im Terminal aus, melde dich an und aktualisiere.", zh: "未找到 Claude Code 会话。请在终端运行 `claude` 并登录，然后刷新。")
            case .denied:
                return L("macOS Keychain erişimine izin vermedi. Yenile'ye bas ve çıkan pencerede \"Her Zaman İzin Ver\" de.", "macOS did not allow Keychain access. Press Refresh and choose \"Always Allow\" in the dialog.", es: "macOS no permitió el acceso al Llavero. Pulsa Actualizar y elige \"Permitir siempre\" en el cuadro de diálogo.", fr: "macOS n'a pas autorisé l'accès au trousseau. Cliquez sur Actualiser et choisissez « Toujours autoriser ».", de: "macOS hat den Schlüsselbundzugriff nicht erlaubt. Klicke auf Aktualisieren und wähle \"Immer erlauben\".", zh: "macOS 未允许访问钥匙串。请点击刷新，并在对话框中选择“始终允许”。")
            case .noLogin:
                return L("Claude Code kaydı bulundu ama içinde giriş bilgisi yok. Terminalde `claude` çalıştırıp `/login` ile giriş yap.", "A Claude Code record was found but it holds no login. Run `claude` in a terminal and sign in with `/login`.", es: "Se encontró un registro de Claude Code, pero no contiene un inicio de sesión. Ejecuta `claude` e inicia sesión con `/login`.", fr: "Un enregistrement Claude Code existe mais ne contient pas de connexion. Lancez `claude` et connectez-vous avec `/login`.", de: "Ein Claude-Code-Eintrag wurde gefunden, enthält aber keine Anmeldung. Führe `claude` aus und melde dich mit `/login` an.", zh: "找到了 Claude Code 记录，但其中没有登录信息。请运行 `claude` 并用 `/login` 登录。")
            }
        }
    }

    private static let service = "Claude Code-credentials"

    private static func accessToken() throws -> String {
        let (blob, status) = keychainBlob()
        let blobs = [blob, fileBlob()].compactMap { $0 }
        if let token = blobs.lazy.compactMap(token(in:)).first { return token }
        throw ProviderError.notFound(problem(keychainStatus: status, foundRecord: !blobs.isEmpty).message)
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
        default: return .denied   // errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed…
        }
    }

    /// Claude Code'un yeni sürümleri kaydı sonekli adla yazabiliyor ("Claude Code-credentials-…").
    /// Tam ad yoksa bu önekle başlayanlardan en son değişeni seçilir.
    static func pickService(from found: [(service: String, modified: Date?)]) -> String? {
        if found.contains(where: { $0.service == service }) { return service }
        return found.filter { $0.service.hasPrefix(service) }
            .max { ($0.modified ?? .distantPast) < ($1.modified ?? .distantPast) }?.service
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
        // Tam adla yok: kayıt adlarını listele (yalnızca öznitelikler; izin penceresi çıkarmaz).
        let list: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var items: CFTypeRef?
        guard SecItemCopyMatching(list as CFDictionary, &items) == errSecSuccess, let all = items as? [[String: Any]] else { return direct }
        let found = all.compactMap { item -> (service: String, modified: Date?)? in
            guard let name = item[kSecAttrService as String] as? String else { return nil }
            return (name, item[kSecAttrModificationDate as String] as? Date)
        }
        guard let name = pickService(from: found) else { return direct }
        return read(name)
    }

    private static func fileBlob() -> Data? {
        let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        return try? Data(contentsOf: dir.appendingPathComponent(".credentials.json"))
    }
}
