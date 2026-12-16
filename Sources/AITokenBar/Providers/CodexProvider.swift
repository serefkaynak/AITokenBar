import Foundation

/// Codex CLI'ın yerel oturum loglarını okur (`~/.codex/sessions`, `~/.codex/archived_sessions`).
/// Her `token_count` olayı oturumun o ana kadarki toplamını taşır; kayıtlar ardışık
/// toplamların farkından üretilir, böylece yinelenen olaylar iki kez sayılmaz.
actor CodexProvider: UsageProvider {
    nonisolated var id: ProviderID { .codex }

    private var cache: [String: (key: LogScan.FileKey, records: [UsageRecord])] = [:]

    static func roots() -> [URL] {
        let fm = FileManager.default
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        return ["sessions", "archived_sessions"]
            .map { home.appendingPathComponent($0) }
            .filter { fm.fileExists(atPath: $0.path) }
    }

    func fetch(since: Date, secret: String?) async throws -> [UsageRecord] {
        let roots = Self.roots()
        guard !roots.isEmpty else {
            throw ProviderError.notFound(L("~/.codex/sessions bulunamadı. Codex CLI kurulu mu?", "~/.codex/sessions not found. Is Codex CLI installed?", es: "No se encontró ~/.codex/sessions. ¿Está instalado Codex CLI?", fr: "~/.codex/sessions introuvable. Codex CLI est-il installé ?", de: "~/.codex/sessions nicht gefunden. Ist Codex CLI installiert?", zh: "找不到 ~/.codex/sessions。是否已安装 Codex CLI？"))
        }

        var seenNames = Set<String>()   // arşivlenen oturum iki klasörde de görünmesin
        var alive = Set<String>()
        var out: [UsageRecord] = []

        for root in roots {
            for (url, key) in LogScan.jsonlFiles(in: root, modifiedSince: since) {
                guard seenNames.insert(url.lastPathComponent).inserted else { continue }
                alive.insert(url.path)
                let records: [UsageRecord]
                if let cached = cache[url.path], cached.key == key {
                    records = cached.records
                } else {
                    let data = (try? Data(contentsOf: url, options: .mappedIfSafe)) ?? Data()
                    records = Self.parse(data)
                    cache[url.path] = (key, records)
                }
                out.append(contentsOf: records.filter { $0.date >= since })
            }
        }
        cache = cache.filter { alive.contains($0.key) }
        return out
    }

    /// Bir oturum dosyasının içeriğinden kullanım kayıtlarını çıkarır.
    static func parse(_ data: Data) -> [UsageRecord] {
        let markers = [Data("\"token_count\"".utf8), Data("\"turn_context\"".utf8)]
        let keys = ["input_tokens", "cached_input_tokens", "cache_write_input_tokens", "output_tokens"]
        func number(_ d: [String: Any], _ k: String) -> Int { (d[k] as? NSNumber)?.intValue ?? 0 }

        var model = "codex"
        var previous: [String: Int] = [:]
        var out: [UsageRecord] = []

        for line in data.split(separator: 0x0A) {
            guard markers.contains(where: { line.range(of: $0) != nil }),
                  let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any] else { continue }

            let type = obj["type"] as? String
            if type == "turn_context" {
                if let m = payload["model"] as? String, !m.isEmpty { model = m }
                continue
            }
            guard type == "event_msg", payload["type"] as? String == "token_count",
                  let info = payload["info"] as? [String: Any],
                  let total = info["total_token_usage"] as? [String: Any],
                  let ts = obj["timestamp"] as? String,
                  let date = Dates.parse(ts) else { continue }

            var delta: [String: Int] = [:]
            for k in keys { delta[k] = number(total, k) - (previous[k] ?? 0) }
            if delta.values.contains(where: { $0 < 0 }) {
                // Toplam geriye gittiyse (sayaç sıfırlanmış) son adımın kendi değerini kullan.
                let last = info["last_token_usage"] as? [String: Any] ?? [:]
                for k in keys { delta[k] = number(last, k) }
            }
            for k in keys { previous[k] = number(total, k) }

            // Codex'te önbellekten okunan/yazılan tokenlar input_tokens'ın içindedir.
            let cached = delta["cached_input_tokens"] ?? 0
            let written = delta["cache_write_input_tokens"] ?? 0
            let tokens = TokenBreakdown(
                input: max(0, (delta["input_tokens"] ?? 0) - cached - written),
                output: delta["output_tokens"] ?? 0,
                cacheRead: cached,
                cacheWrite: written
            )
            guard tokens.total > 0 else { continue }
            out.append(UsageRecord(date: date, model: model, tokens: tokens, costUSD: nil))
        }
        return out
    }
}
