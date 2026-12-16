import Foundation

/// Dosya başına önbellekli log okuyucu: değişmeyen dosyalar yeniden ayrıştırılmaz,
/// aynı anahtarlı kayıtlar (aynı mesajın yinelenen satırları) bir kez sayılır.
struct LogCache {
    typealias Entry = (key: String?, record: UsageRecord)
    private var cache: [String: (key: LogScan.FileKey, entries: [Entry])] = [:]

    mutating func records(
        roots: [URL], extensions: Set<String>, since: Date,
        include: (URL) -> Bool, parse: (Data) -> [Entry]
    ) -> [UsageRecord] {
        var seen = Set<String>()
        var alive = Set<String>()
        var out: [UsageRecord] = []
        for root in roots {
            for (url, key) in LogScan.files(in: root, extensions: extensions, modifiedSince: since) where include(url) {
                alive.insert(url.path)
                let entries: [Entry]
                if let cached = cache[url.path], cached.key == key {
                    entries = cached.entries
                } else {
                    entries = parse((try? Data(contentsOf: url, options: .mappedIfSafe)) ?? Data())
                    cache[url.path] = (key, entries)
                }
                for e in entries where e.record.date >= since {
                    if let k = e.key, !seen.insert(k).inserted { continue }
                    out.append(e.record)
                }
            }
        }
        cache = cache.filter { alive.contains($0.key) }
        return out
    }
}

/// Gemini biçimli sayaçlar: istem (prompt) sayısı önbellekten okunanları içerir; düşünme tokenları çıktıya eklenir.
private func geminiStyle(prompt: Int, cached: Int, output: Int, thoughts: Int) -> TokenBreakdown {
    TokenBreakdown(input: max(0, prompt - cached), output: output + thoughts, cacheRead: cached, cacheWrite: 0)
}

private func int(_ d: [String: Any], _ k: String) -> Int { (d[k] as? NSNumber)?.intValue ?? 0 }

// MARK: - Qwen Code

/// Qwen Code'un yerel sohbet kayıtlarını okur: `~/.qwen/projects/<proje>/chats/*.jsonl`.
/// Her `assistant` satırında `usageMetadata` (promptTokenCount, candidatesTokenCount, …) bulunur.
actor QwenProvider: UsageProvider {
    nonisolated var id: ProviderID { .qwen }
    private var cache = LogCache()

    func fetch(since: Date, secret: String?) async throws -> [UsageRecord] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".qwen/projects")
        guard FileManager.default.fileExists(atPath: root.path) else {
            throw ProviderError.notFound(L("~/.qwen/projects bulunamadı. Qwen Code kurulu mu?", "~/.qwen/projects not found. Is Qwen Code installed?", es: "No se encontró ~/.qwen/projects. ¿Está instalado Qwen Code?", fr: "~/.qwen/projects introuvable. Qwen Code est-il installé ?", de: "~/.qwen/projects nicht gefunden. Ist Qwen Code installiert?", zh: "找不到 ~/.qwen/projects。是否已安装 Qwen Code？"))
        }
        return cache.records(roots: [root], extensions: ["jsonl"], since: since,
                             include: { $0.path.contains("/chats/") }, parse: Self.parse)
    }

    static func parse(_ data: Data) -> [LogCache.Entry] {
        let marker = Data("\"usageMetadata\"".utf8)
        var out: [LogCache.Entry] = []
        for line in data.split(separator: 0x0A) {
            guard line.range(of: marker) != nil,
                  let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  obj["type"] as? String == "assistant",
                  let usage = obj["usageMetadata"] as? [String: Any],
                  let ts = obj["timestamp"] as? String, let date = Dates.parse(ts) else { continue }
            let tokens = geminiStyle(prompt: int(usage, "promptTokenCount"), cached: int(usage, "cachedContentTokenCount"),
                                     output: int(usage, "candidatesTokenCount"), thoughts: int(usage, "thoughtsTokenCount"))
            guard tokens.total > 0 else { continue }
            let model = (obj["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "qwen"
            out.append((obj["uuid"] as? String, UsageRecord(date: date, model: model, tokens: tokens, costUSD: nil)))
        }
        return out
    }
}

// MARK: - Gemini CLI

/// Gemini CLI'ın yerel oturum dosyalarını okur: `~/.gemini/tmp/<proje>/chats/session-*.json` (ya da `.jsonl`).
/// `type: "gemini"` olan mesajlarda `tokens` (input, output, cached, thoughts) bulunur.
actor GeminiProvider: UsageProvider {
    nonisolated var id: ProviderID { .gemini }
    private var cache = LogCache()

    func fetch(since: Date, secret: String?) async throws -> [UsageRecord] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/tmp")
        guard FileManager.default.fileExists(atPath: root.path) else {
            throw ProviderError.notFound(L("~/.gemini/tmp bulunamadı. Gemini CLI ile hiç oturum açılmamış.", "~/.gemini/tmp not found. No Gemini CLI session has been run yet.", es: "No se encontró ~/.gemini/tmp. Aún no se ha iniciado ninguna sesión de Gemini CLI.", fr: "~/.gemini/tmp introuvable. Aucune session Gemini CLI n'a encore été lancée.", de: "~/.gemini/tmp nicht gefunden. Es wurde noch keine Gemini-CLI-Sitzung gestartet.", zh: "找不到 ~/.gemini/tmp。尚未运行过 Gemini CLI 会话。"))
        }
        return cache.records(roots: [root], extensions: ["json", "jsonl"], since: since,
                             include: { $0.path.contains("/chats/") && $0.lastPathComponent.hasPrefix("session-") },
                             parse: Self.parse)
    }

    /// Eski sürümler tek bir JSON belgesi (`messages` dizisi), yeniler satır satır JSON yazar; ikisi de okunur.
    static func parse(_ data: Data) -> [LogCache.Entry] {
        var session = ""
        var messages: [[String: Any]] = []
        if let root = try? JSONSerialization.jsonObject(with: data) {
            if let dict = root as? [String: Any] {
                session = dict["sessionId"] as? String ?? ""
                messages = dict["messages"] as? [[String: Any]] ?? [dict]
            } else if let list = root as? [[String: Any]] {
                messages = list
            }
        } else {
            let marker = Data("\"tokens\"".utf8)
            for line in data.split(separator: 0x0A) where line.range(of: marker) != nil {
                if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { messages.append(obj) }
            }
        }

        var out: [LogCache.Entry] = []
        for m in messages {
            guard m["type"] as? String == "gemini",
                  let t = m["tokens"] as? [String: Any],
                  let ts = m["timestamp"] as? String, let date = Dates.parse(ts) else { continue }
            let tokens = geminiStyle(prompt: int(t, "input"), cached: int(t, "cached"), output: int(t, "output"), thoughts: int(t, "thoughts"))
            guard tokens.total > 0 else { continue }
            let model = (m["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "gemini"
            let sid = m["sessionId"] as? String ?? session
            let key = (m["id"] as? String).map { "\(sid):\($0)" }
            out.append((key, UsageRecord(date: date, model: model, tokens: tokens, costUSD: nil)))
        }
        return out
    }
}

// MARK: - DeepSeek

/// DeepSeek'in kullanım (token) uç noktası yok; API anahtarıyla yalnızca hesap bakiyesi sorulabiliyor.
struct DeepSeekProvider: UsageProvider {
    var id: ProviderID { .deepseek }

    func fetch(since: Date, secret: String?) async throws -> [UsageRecord] { [] }

    func extras(secret: String?) async throws -> ProviderExtras {
        guard let key = secret, !key.isEmpty else { throw ProviderError.missingSecret }
        let data = try await HTTP.get(URL(string: "https://api.deepseek.com/user/balance")!, headers: [
            "Authorization": "Bearer \(key)",
            "Accept": "application/json",
        ])
        guard let balance = Self.parseBalance(data) else {
            throw ProviderError.parse(L("bakiye verisi beklenen biçimde değil", "balance data is not in the expected format", es: "los datos de saldo no tienen el formato esperado", fr: "les données de solde n'ont pas le format attendu", de: "Guthabendaten haben nicht das erwartete Format", zh: "余额数据格式不符合预期"))
        }
        return ProviderExtras(balance: balance)
    }

    /// `{"balance_infos":[{"currency":"USD","total_balance":"12.34",…}]}` → "$12.34"
    static func parseBalance(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let infos = root["balance_infos"] as? [[String: Any]], !infos.isEmpty else { return nil }
        let parts: [String] = infos.compactMap { info in
            guard let amount = info["total_balance"] as? String ?? (info["total_balance"] as? NSNumber)?.stringValue else { return nil }
            switch info["currency"] as? String {
            case "USD": return "$\(amount)"
            case "CNY": return "¥\(amount)"
            case let other?: return "\(amount) \(other)"
            default: return amount
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
