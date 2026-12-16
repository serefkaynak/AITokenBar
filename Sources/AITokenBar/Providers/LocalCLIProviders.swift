import Foundation

/// Dosya başına önbellekli log okuyucu: değişmeyen dosyalar yeniden ayrıştırılmaz,
/// aynı anahtarlı kayıtlar (aynı mesajın yinelenen satırları) bir kez sayılır.
struct LogCache {
    typealias Entry = (key: String?, record: UsageRecord)
    private var cache: [String: (key: LogScan.FileKey, entries: [Entry])] = [:]

    mutating func records(
        roots: [URL], extensions: Set<String>, since: Date,
        include: (URL) -> Bool, project: (URL) -> String? = { _ in nil },
        parse: (Data) -> [Entry]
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
                    let name = project(url)
                    entries = parse((try? Data(contentsOf: url, options: .mappedIfSafe)) ?? Data()).map { e in
                        var r = e.record; r.project = name
                        return (e.key, r)
                    }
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
        // Qwen Code yerel bir sunucuya (Ollama gibi) bağlıysa kullanım ücretsizdir.
        let free = Self.usesLocalServer()
        return cache.records(roots: [root], extensions: ["jsonl"], since: since,
                             include: { $0.path.contains("/chats/") },
                             project: { Self.folder(after: "projects", in: $0).map { String($0.split(separator: "-").last ?? Substring($0)) } },
                             parse: Self.parse)
            .map { free ? UsageRecord(date: $0.date, model: $0.model, tokens: $0.tokens, costUSD: 0, project: $0.project) : $0 }
    }

    /// `~/.qwen/settings.json` içindeki sunucu adresi bu Mac'i mi gösteriyor?
    static func usesLocalServer() -> Bool {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".qwen/settings.json")
        guard let data = try? Data(contentsOf: file),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let url = ((root["security"] as? [String: Any])?["auth"] as? [String: Any])?["baseUrl"] as? String else { return false }
        return url.contains("127.0.0.1") || url.contains("localhost")
    }

    /// Yolda `marker` klasöründen hemen sonraki klasörün adı.
    static func folder(after marker: String, in url: URL) -> String? {
        let parts = url.pathComponents
        guard let i = parts.lastIndex(of: marker), i + 1 < parts.count - 1 else { return nil }
        return parts[i + 1]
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

/// Gemini CLI'ın yerel oturum dosyalarını okur: `~/.gemini/tmp/<proje>/chats/`.
/// Biçim, Gemini CLI 0.74 kaynağındaki `chatRecordingService`'e göredir:
/// - Ana oturum `session-<zaman>-<kimlik>.jsonl`, alt ajanlar `chats/<üst oturum>/<kimlik>.jsonl`.
/// - Dosya ek yazılan bir günlüktür: ilk satır oturum bilgisi (`sessionId`), sonra mesaj kayıtları.
///   Aynı mesaj (aynı `id`) önce tokensiz, sonra `tokens` ile yeniden yazılır; ayrıca
///   `$patch` (mesaj güncellemesi), `$set` (mesaj listesi) ve `$rewindTo` kayıtları olabilir.
/// - Eski sürümler tek bir JSON belgesi (`session-*.json`, `messages` dizisi) yazardı.
/// Her mesaj kimliği bir kez, görülen son token değeriyle sayılır. Geri alınan mesajlar da sayılır:
/// o tokenlar harcanmıştır.
actor GeminiProvider: UsageProvider {
    nonisolated var id: ProviderID { .gemini }
    private var cache = LogCache()

    func fetch(since: Date, secret: String?) async throws -> [UsageRecord] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/tmp")
        guard FileManager.default.fileExists(atPath: root.path) else {
            throw ProviderError.notFound(L("~/.gemini/tmp bulunamadı. Gemini CLI ile hiç oturum açılmamış.", "~/.gemini/tmp not found. No Gemini CLI session has been run yet.", es: "No se encontró ~/.gemini/tmp. Aún no se ha usado Gemini CLI.", fr: "~/.gemini/tmp introuvable. Aucune session Gemini CLI n'a encore été lancée.", de: "~/.gemini/tmp nicht gefunden. Es wurde noch keine Gemini-CLI-Sitzung gestartet.", zh: "找不到 ~/.gemini/tmp。尚未运行过 Gemini CLI 会话。"))
        }
        return cache.records(roots: [root], extensions: ["json", "jsonl"], since: since,
                             include: { $0.path.contains("/chats/") },
                             project: { QwenProvider.folder(after: "tmp", in: $0) },
                             parse: Self.parse)
    }

    private struct Message {
        var date: Date?
        var model: String?
        var tokens: [String: Any]?
        var isGemini = false
    }

    static func parse(_ data: Data) -> [LogCache.Entry] {
        var session = ""
        var order: [String] = []
        var messages: [String: Message] = [:]

        // Bir mesaj kaydını ya da yamasını uygular: sonra gelen alanlar öncekilerin üstüne yazar.
        func upsert(_ m: [String: Any]) {
            guard let id = m["id"] as? String else { return }
            var cur = messages[id] ?? Message()
            if messages[id] == nil { order.append(id) }
            if let type = m["type"] as? String { cur.isGemini = type == "gemini" }
            if let ts = m["timestamp"] as? String, let d = Dates.parse(ts) { cur.date = d }
            if let model = m["model"] as? String, !model.isEmpty { cur.model = model }
            if let t = m["tokens"] as? [String: Any] { cur.tokens = t }
            messages[id] = cur
        }

        func apply(_ record: [String: Any]) {
            if let patch = record["$patch"] as? [String: Any] {
                upsert(patch)
                for u in patch["updates"] as? [[String: Any]] ?? [] { upsert(u) }
            } else if let set = record["$set"] as? [String: Any] {
                for m in set["messages"] as? [[String: Any]] ?? [] { upsert(m) }
            } else if record["$rewindTo"] != nil {
                // Geri alma: tokenlar harcandı, sayım değişmez.
            } else if record["sessionId"] is String, record["type"] == nil {
                if session.isEmpty { session = record["sessionId"] as? String ?? "" }
                for m in record["messages"] as? [[String: Any]] ?? [] { upsert(m) }
            } else {
                upsert(record)
            }
        }

        if let whole = try? JSONSerialization.jsonObject(with: data) {
            // Eski tek belgeli biçim (ya da tek satırlık günlük).
            if let dict = whole as? [String: Any] { apply(dict) }
            else if let list = whole as? [[String: Any]] { list.forEach(upsert) }
        } else {
            for line in data.split(separator: 0x0A) {
                if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { apply(obj) }
            }
        }

        var out: [LogCache.Entry] = []
        for id in order {
            guard let m = messages[id], m.isGemini, let t = m.tokens, let date = m.date else { continue }
            // `input` önbellekten okunanı içerir; araç istemi tokenları ayrıca sayılır.
            let tokens = geminiStyle(prompt: int(t, "input") + int(t, "tool"), cached: int(t, "cached"),
                                     output: int(t, "output"), thoughts: int(t, "thoughts"))
            guard tokens.total > 0 else { continue }
            out.append(("\(session):\(id)", UsageRecord(date: date, model: m.model ?? "gemini", tokens: tokens, costUSD: nil)))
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
        return ProviderExtras(balance: balance, balanceValue: Self.balanceValue(data))
    }

    /// Dolar bakiyesi (yoksa nil; başka para birimi dolar eşiğiyle kıyaslanmaz).
    static func balanceValue(_ data: Data) -> Double? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let infos = root["balance_infos"] as? [[String: Any]],
              let usd = infos.first(where: { $0["currency"] as? String == "USD" }) else { return nil }
        return (usd["total_balance"] as? String).flatMap(Double.init) ?? (usd["total_balance"] as? NSNumber)?.doubleValue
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
