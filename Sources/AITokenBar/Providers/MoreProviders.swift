import Foundation

// MARK: - Ollama

/// Yerel Ollama sunucusu (`127.0.0.1:11434`): kurulu ve şu an bellekte çalışan modeller.
/// Ollama token sayısı tutmaz; burada yalnızca durum gösterilir. Hiçbir şey bu Mac'in dışına gitmez.
struct OllamaProvider: UsageProvider {
    var id: ProviderID { .ollama }
    static let base = "http://127.0.0.1:11434"

    func fetch(since: Date, secret: String?) async throws -> [UsageRecord] { [] }

    func extras(secret: String?) async throws -> ProviderExtras {
        let tags: Data
        do {
            tags = try await HTTP.get(URL(string: "\(Self.base)/api/tags")!, headers: ["Accept": "application/json"])
        } catch is ProviderError {
            throw ProviderError.parse(L("Ollama beklenmeyen bir yanıt verdi", "Ollama returned an unexpected response", es: "Ollama devolvió una respuesta inesperada", fr: "Ollama a renvoyé une réponse inattendue", de: "Ollama hat unerwartet geantwortet", zh: "Ollama 返回了意外的响应"))
        } catch {
            throw ProviderError.notFound(L("Ollama çalışmıyor (127.0.0.1:11434 yanıt vermiyor).", "Ollama is not running (127.0.0.1:11434 does not respond).", es: "Ollama no está en ejecución (127.0.0.1:11434 no responde).", fr: "Ollama n'est pas lancé (127.0.0.1:11434 ne répond pas).", de: "Ollama läuft nicht (127.0.0.1:11434 antwortet nicht).", zh: "Ollama 未运行（127.0.0.1:11434 无响应）。"))
        }
        let running = (try? await HTTP.get(URL(string: "\(Self.base)/api/ps")!, headers: ["Accept": "application/json"])) ?? Data()
        return ProviderExtras(balance: Self.status(installed: Self.names(tags), running: Self.names(running)))
    }

    /// `{"models":[{"name":"qwen3:8b",…}]}` → adlar.
    static func names(_ data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else { return [] }
        return models.compactMap { ($0["name"] ?? $0["model"]) as? String }
    }

    /// "qwen3:8b çalışıyor · 7 model" ya da "boşta · 7 model".
    static func status(installed: [String], running: [String]) -> String {
        let count = L("\(installed.count) model", "\(installed.count) models", es: "\(installed.count) modelos", fr: "\(installed.count) modèles", de: "\(installed.count) Modelle", zh: "\(installed.count) 个模型")
        guard let first = running.first else {
            return L("boşta", "idle", es: "inactivo", fr: "inactif", de: "inaktiv", zh: "空闲") + " · " + count
        }
        let more = running.count > 1 ? " +\(running.count - 1)" : ""
        return "\(first)\(more) · \(count)"
    }
}

// MARK: - OpenRouter

/// OpenRouter: API anahtarıyla kalan kredi ve bugünkü harcama (`GET /api/v1/key`, olursa `/api/v1/credits`).
struct OpenRouterProvider: UsageProvider {
    var id: ProviderID { .openrouter }

    func fetch(since: Date, secret: String?) async throws -> [UsageRecord] { [] }

    func extras(secret: String?) async throws -> ProviderExtras {
        guard let key = secret, !key.isEmpty else { throw ProviderError.missingSecret }
        let headers = ["Authorization": "Bearer \(key)", "Accept": "application/json"]
        let keyData = try await HTTP.get(URL(string: "https://openrouter.ai/api/v1/key")!, headers: headers)
        // Hesabın toplam kredisi yalnızca bazı anahtarlarla okunabilir; okunamazsa anahtarın kendi bilgisi yeter.
        let credits = try? await HTTP.get(URL(string: "https://openrouter.ai/api/v1/credits")!, headers: headers)
        guard let info = Self.parse(key: keyData, credits: credits) else {
            throw ProviderError.parse(L("kredi verisi beklenen biçimde değil", "credit data is not in the expected format", es: "los datos de crédito no tienen el formato esperado", fr: "les données de crédit n'ont pas le format attendu", de: "Guthabendaten haben nicht das erwartete Format", zh: "额度数据格式不符合预期"))
        }
        return ProviderExtras(balance: info.text, balanceValue: info.remaining)
    }

    struct Info: Equatable { var text: String; var remaining: Double? }

    /// Kalan tutar: hesabın kredisi (toplam − kullanılan), yoksa anahtarın harcama sınırından kalan.
    /// İkisi de yoksa yalnızca harcama gösterilir.
    static func parse(key: Data, credits: Data?) -> Info? {
        func object(_ d: Data?) -> [String: Any]? {
            guard let d, let root = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
            return root["data"] as? [String: Any] ?? root
        }
        func num(_ d: [String: Any]?, _ k: String) -> Double? { (d?[k] as? NSNumber)?.doubleValue }
        guard let k = object(key), k["error"] == nil else { return nil }
        let c = object(credits)

        var remaining: Double?
        if let total = num(c, "total_credits"), let used = num(c, "total_usage") { remaining = total - used }
        if remaining == nil { remaining = num(k, "limit_remaining") ?? num(k["effective_budget"] as? [String: Any], "remaining_usd") }

        let today = num(k, "usage_daily")
        let used = num(k, "usage") ?? num(c, "total_usage")
        guard remaining != nil || today != nil || used != nil else { return nil }

        var parts: [String] = []
        if let remaining { parts.append(Fmt.usd(remaining)) }
        if let today, today > 0 {
            parts.append(L("bugün \(Fmt.usd(today))", "\(Fmt.usd(today)) today", es: "hoy \(Fmt.usd(today))", fr: "\(Fmt.usd(today)) aujourd'hui", de: "heute \(Fmt.usd(today))", zh: "今天 \(Fmt.usd(today))"))
        } else if remaining == nil, let used {
            parts.append(L("\(Fmt.usd(used)) harcandı", "\(Fmt.usd(used)) spent", es: "\(Fmt.usd(used)) gastado", fr: "\(Fmt.usd(used)) dépensés", de: "\(Fmt.usd(used)) ausgegeben", zh: "已花费 \(Fmt.usd(used))"))
        }
        return Info(text: parts.joined(separator: " · "), remaining: remaining)
    }
}
