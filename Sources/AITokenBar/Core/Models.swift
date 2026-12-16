import Foundation

enum ProviderID: String, CaseIterable, Identifiable, Codable {
    case claudeCode, anthropic, openai, cursor, codex

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .anthropic: return "Anthropic API"
        case .openai: return "OpenAI API"
        case .cursor: return "Cursor"
        case .codex: return "Codex CLI"
        }
    }

    var symbol: String {
        switch self {
        case .claudeCode: return "terminal"
        case .anthropic: return "a.circle"
        case .openai: return "o.circle"
        case .cursor: return "cursorarrow.rays"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        }
    }

    var needsSecret: Bool { self != .claudeCode && self != .codex }

    var secretLabel: String {
        switch self {
        case .claudeCode, .codex: return ""
        case .anthropic: return L("Admin API anahtarı (sk-ant-admin…)", "Admin API key (sk-ant-admin…)", es: "Clave de API de administrador (sk-ant-admin…)", fr: "Clé API d'administration (sk-ant-admin…)", de: "Admin-API-Schlüssel (sk-ant-admin…)", zh: "管理员 API 密钥 (sk-ant-admin…)")
        case .openai: return L("Admin API anahtarı (sk-admin-…)", "Admin API key (sk-admin-…)", es: "Clave de API de administrador (sk-admin-…)", fr: "Clé API d'administration (sk-admin-…)", de: "Admin-API-Schlüssel (sk-admin-…)", zh: "管理员 API 密钥 (sk-admin-…)")
        case .cursor: return L("WorkosCursorSessionToken (opsiyonel)", "WorkosCursorSessionToken (optional)", es: "WorkosCursorSessionToken (opcional)", fr: "WorkosCursorSessionToken (facultatif)", de: "WorkosCursorSessionToken (optional)", zh: "WorkosCursorSessionToken（可选）")
        }
    }

    var hint: String {
        switch self {
        case .claudeCode:
            return L("~/.claude/projects ve ~/.config/claude/projects altındaki JSONL loglarını okur. Anahtar gerekmez. Maliyet, model fiyat tablosundan tahminidir.",
                     "Reads the JSONL logs under ~/.claude/projects and ~/.config/claude/projects. No key needed. Cost is an estimate from the model price table.", es: "Lee los registros JSONL de ~/.claude/projects y ~/.config/claude/projects. No necesita clave. El coste es una estimación basada en la tabla de precios de los modelos.", fr: "Lit les journaux JSONL dans ~/.claude/projects et ~/.config/claude/projects. Aucune clé requise. Le coût est une estimation d'après la grille tarifaire des modèles.", de: "Liest die JSONL-Protokolle unter ~/.claude/projects und ~/.config/claude/projects. Kein Schlüssel nötig. Die Kosten sind eine Schätzung anhand der Modellpreistabelle.", zh: "读取 ~/.claude/projects 和 ~/.config/claude/projects 下的 JSONL 日志。无需密钥。费用根据模型价格表估算。")
        case .anthropic:
            return L("Console → Settings → Admin Keys. Sadece organizasyon hesaplarında var. Claude Code'u API anahtarıyla kullanıyorsan aynı tokenlar burada da görünür (toplamda çift sayılabilir).",
                     "Console → Settings → Admin Keys. Only available for organization accounts. If you use Claude Code with an API key, the same tokens show up here too (and may be counted twice in the total).", es: "Console → Settings → Admin Keys. Solo disponible para cuentas de organización. Si usas Claude Code con una clave de API, los mismos tokens aparecen también aquí (y pueden contarse dos veces en el total).", fr: "Console → Settings → Admin Keys. Réservé aux comptes d'organisation. Si vous utilisez Claude Code avec une clé API, les mêmes tokens apparaissent aussi ici (et peuvent être comptés deux fois dans le total).", de: "Console → Settings → Admin Keys. Nur für Organisationskonten verfügbar. Wenn du Claude Code mit einem API-Schlüssel nutzt, erscheinen dieselben Tokens auch hier (und werden in der Summe eventuell doppelt gezählt).", zh: "Console → Settings → Admin Keys。仅适用于组织账户。如果你用 API 密钥使用 Claude Code，相同的 Token 也会出现在这里（总数中可能重复计算）。")
        case .openai:
            return L("platform.openai.com → Settings → Organization → Admin keys. Tokenlar Usage API'den, maliyet Costs API'den gelir.",
                     "platform.openai.com → Settings → Organization → Admin keys. Tokens come from the Usage API, cost from the Costs API.", es: "platform.openai.com → Settings → Organization → Admin keys. Los tokens vienen de la Usage API y el coste de la Costs API.", fr: "platform.openai.com → Settings → Organization → Admin keys. Les tokens viennent de la Usage API, le coût de la Costs API.", de: "platform.openai.com → Settings → Organization → Admin keys. Tokens stammen aus der Usage API, Kosten aus der Costs API.", zh: "platform.openai.com → Settings → Organization → Admin keys。Token 来自 Usage API，费用来自 Costs API。")
        case .cursor:
            return L("Boş bırakırsan Cursor uygulamasının yerel oturumu (state.vscdb) otomatik okunur. Olmazsa cursor.com → DevTools → Cookies'ten WorkosCursorSessionToken değerini yapıştır. Resmi olmayan uç nokta, bozulabilir.",
                     "Leave empty to read the Cursor app's local session (state.vscdb) automatically. If that fails, paste the WorkosCursorSessionToken value from cursor.com → DevTools → Cookies. Unofficial endpoint, may break.", es: "Déjalo vacío para leer automáticamente la sesión local de la app Cursor (state.vscdb). Si no funciona, pega el valor de WorkosCursorSessionToken desde cursor.com → DevTools → Cookies. Endpoint no oficial, puede dejar de funcionar.", fr: "Laissez vide pour lire automatiquement la session locale de l'app Cursor (state.vscdb). Si cela échoue, collez la valeur de WorkosCursorSessionToken depuis cursor.com → DevTools → Cookies. Point d'accès non officiel, peut cesser de fonctionner.", de: "Leer lassen, um die lokale Sitzung der Cursor-App (state.vscdb) automatisch zu lesen. Falls das nicht klappt, den Wert von WorkosCursorSessionToken aus cursor.com → DevTools → Cookies einfügen. Inoffizieller Endpunkt, kann ausfallen.", zh: "留空则自动读取 Cursor 应用的本地会话 (state.vscdb)。如果失败，请从 cursor.com → DevTools → Cookies 粘贴 WorkosCursorSessionToken 的值。非官方接口，可能失效。")
        case .codex:
            return L("~/.codex/sessions altındaki Codex CLI oturum loglarını okur. Anahtar gerekmez. Maliyet gösterilmez.",
                     "Reads the Codex CLI session logs under ~/.codex/sessions. No key needed. Cost is not shown.", es: "Lee los registros de sesión de Codex CLI en ~/.codex/sessions. No necesita clave. No se muestra el coste.", fr: "Lit les journaux de session de Codex CLI dans ~/.codex/sessions. Aucune clé requise. Le coût n'est pas affiché.", de: "Liest die Sitzungsprotokolle der Codex CLI unter ~/.codex/sessions. Kein Schlüssel nötig. Kosten werden nicht angezeigt.", zh: "读取 ~/.codex/sessions 下的 Codex CLI 会话日志。无需密钥。不显示费用。")
        }
    }
}

struct TokenBreakdown: Equatable {
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite = 0

    var total: Int { input + output + cacheRead + cacheWrite }

    static let zero = TokenBreakdown()

    static func + (l: TokenBreakdown, r: TokenBreakdown) -> TokenBreakdown {
        TokenBreakdown(
            input: l.input + r.input,
            output: l.output + r.output,
            cacheRead: l.cacheRead + r.cacheRead,
            cacheWrite: l.cacheWrite + r.cacheWrite
        )
    }

    static func += (l: inout TokenBreakdown, r: TokenBreakdown) { l = l + r }
}

struct UsageRecord {
    let date: Date
    let model: String
    let tokens: TokenBreakdown
    let costUSD: Double?
}

struct ProviderSnapshot {
    var records: [UsageRecord] = []
    var lastUpdated: Date?
    var error: String?
}

struct ModelUsage {
    let model: String
    let tokens: TokenBreakdown
}

struct DailyPoint: Identifiable {
    let id: String
    let day: Date
    let provider: ProviderID
    let total: Int
}

protocol UsageProvider: Sendable {
    var id: ProviderID { get }
    func fetch(since: Date, secret: String?) async throws -> [UsageRecord]
}

enum ProviderError: LocalizedError {
    case missingSecret
    case http(Int, String)
    case notFound(String)
    case parse(String)

    var errorDescription: String? {
        switch self {
        case .missingSecret: return L("Anahtar girilmemiş (Ayarlar).", "No key entered (Settings).", es: "No se ha introducido ninguna clave (Ajustes).", fr: "Aucune clé saisie (Réglages).", de: "Kein Schlüssel eingegeben (Einstellungen).", zh: "未输入密钥（设置）。")
        case .http(let code, let body):
            let hint: String
            switch code {
            case 401, 403: hint = L("Yetkisiz — anahtarı kontrol et.", "Unauthorized — check the key.", es: "No autorizado: revisa la clave.", fr: "Non autorisé — vérifiez la clé.", de: "Nicht autorisiert – Schlüssel prüfen.", zh: "未授权——请检查密钥。")
            case 429: hint = L("Hız sınırı — biraz sonra tekrar dene.", "Rate limited — try again in a moment.", es: "Límite de solicitudes: inténtalo de nuevo en un momento.", fr: "Limite de débit — réessayez dans un instant.", de: "Ratenlimit – gleich noch einmal versuchen.", zh: "请求过于频繁——请稍后重试。")
            default: hint = ""
            }
            return "HTTP \(code) \(hint) \(body.prefix(140))"
        case .notFound(let s): return s
        case .parse(let s): return L("Yanıt okunamadı: \(s)", "Could not read the response: \(s)", es: "No se pudo leer la respuesta: \(s)", fr: "Réponse illisible : \(s)", de: "Antwort konnte nicht gelesen werden: \(s)", zh: "无法读取响应：\(s)")
        }
    }
}
