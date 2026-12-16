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
        guard let token = accessToken() else {
            throw ProviderError.notFound(L("Claude Code oturumu okunamadı. Keychain izni ver ya da Claude Code'da giriş yap.", "Could not read the Claude Code session. Allow Keychain access or sign in to Claude Code.", es: "No se pudo leer la sesión de Claude Code. Permite el acceso al llavero o inicia sesión en Claude Code.", fr: "Impossible de lire la session Claude Code. Autorisez l'accès au trousseau ou connectez-vous à Claude Code.", de: "Claude-Code-Sitzung konnte nicht gelesen werden. Schlüsselbundzugriff erlauben oder bei Claude Code anmelden.", zh: "无法读取 Claude Code 会话。请允许访问钥匙串，或登录 Claude Code。"))
        }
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
        return PlanUsage(fiveHour: window(root["five_hour"]) ?? idle, week: window(root["seven_day"]) ?? idle, models: models)
    }

    private static func window(_ any: Any?) -> PlanUsage.Window? {
        guard let d = any as? [String: Any], let pct = (d["utilization"] as? NSNumber)?.doubleValue else { return nil }
        return .init(fraction: pct / 100, resetsAt: (d["resets_at"] as? String).flatMap(Dates.parse))
    }

    // MARK: Oturum

    private static func accessToken() -> String? {
        for data in [keychainBlob(), fileBlob()].compactMap({ $0 }) {
            if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let oauth = root["claudeAiOauth"] as? [String: Any],
               let token = oauth["accessToken"] as? String, !token.isEmpty {
                return token
            }
        }
        return nil
    }

    /// macOS burada kullanıcıya bir Keychain izin penceresi gösterir.
    private static func keychainBlob() -> Data? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Claude Code-credentials",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    private static func fileBlob() -> Data? {
        let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        return try? Data(contentsOf: dir.appendingPathComponent(".credentials.json"))
    }
}
