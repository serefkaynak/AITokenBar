import Foundation

enum ProviderID: String, CaseIterable, Identifiable, Codable {
    case claudeCode, anthropic, openai, cursor

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .anthropic: return "Anthropic API"
        case .openai: return "OpenAI API"
        case .cursor: return "Cursor"
        }
    }

    var symbol: String {
        switch self {
        case .claudeCode: return "terminal"
        case .anthropic: return "a.circle"
        case .openai: return "o.circle"
        case .cursor: return "cursorarrow.rays"
        }
    }

    var needsSecret: Bool { self != .claudeCode }

    var secretLabel: String {
        switch self {
        case .claudeCode: return ""
        case .anthropic: return "Admin API anahtarı (sk-ant-admin…)"
        case .openai: return "Admin API anahtarı (sk-admin-…)"
        case .cursor: return "WorkosCursorSessionToken (opsiyonel)"
        }
    }

    var hint: String {
        switch self {
        case .claudeCode:
            return "~/.claude/projects ve ~/.config/claude/projects altındaki JSONL loglarını okur. Anahtar gerekmez. Maliyet, model fiyat tablosundan tahminidir."
        case .anthropic:
            return "Console → Settings → Admin Keys. Sadece organizasyon hesaplarında var. Claude Code'u API anahtarıyla kullanıyorsan aynı tokenlar burada da görünür (toplamda çift sayılabilir)."
        case .openai:
            return "platform.openai.com → Settings → Organization → Admin keys. Tokenlar Usage API'den, maliyet Costs API'den gelir."
        case .cursor:
            return "Boş bırakırsan Cursor uygulamasının yerel oturumu (state.vscdb) otomatik okunur. Olmazsa cursor.com → DevTools → Cookies'ten WorkosCursorSessionToken değerini yapıştır. Resmi olmayan uç nokta, bozulabilir."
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
        case .missingSecret: return "Anahtar girilmemiş (Ayarlar)."
        case .http(let code, let body):
            let hint: String
            switch code {
            case 401, 403: hint = "Yetkisiz — anahtarı kontrol et."
            case 429: hint = "Hız sınırı — biraz sonra tekrar dene."
            default: hint = ""
            }
            return "HTTP \(code) \(hint) \(body.prefix(140))"
        case .notFound(let s): return s
        case .parse(let s): return "Yanıt okunamadı: \(s)"
        }
    }
}
