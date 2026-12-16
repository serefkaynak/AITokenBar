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
    var fiveHour: Window
    var week: Window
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
            throw ProviderError.notFound("Claude Code oturumu okunamadı. Keychain izni ver ya da Claude Code'da giriş yap.")
        }
        let data: Data
        do {
            data = try await HTTP.get(endpoint, headers: [
                "Authorization": "Bearer \(token)",
                "anthropic-beta": "oauth-2025-04-20",
                "Accept": "application/json",
            ])
        } catch ProviderError.http(401, _) {
            throw ProviderError.notFound("Oturum süresi dolmuş. Claude Code'u bir kez çalıştır, sonra yenile.")
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["five_hour"] != nil || root["seven_day"] != nil else {
            throw ProviderError.parse("limit verisi beklenen biçimde değil")
        }
        // Etkin pencere yokken alan null gelebilir: %0, bitiş saati yok.
        let idle = PlanUsage.Window(fraction: 0, resetsAt: nil)
        return PlanUsage(fiveHour: window(root["five_hour"]) ?? idle, week: window(root["seven_day"]) ?? idle)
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
