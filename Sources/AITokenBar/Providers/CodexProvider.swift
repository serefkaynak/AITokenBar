import Foundation

/// Codex CLI'ın yerel oturum loglarını okur (`~/.codex/sessions`, `~/.codex/archived_sessions`).
/// Her `token_count` olayı oturumun o ana kadarki toplamını taşır; kayıtlar ardışık
/// toplamların farkından üretilir, böylece yinelenen olaylar iki kez sayılmaz.
actor CodexProvider: UsageProvider {
    nonisolated var id: ProviderID { .codex }

    private var cache: [String: (key: LogScan.FileKey, records: [UsageRecord], limits: RateLimits?)] = [:]
    /// En son `token_count` olayındaki ChatGPT plan limitleri.
    private var latestLimits: RateLimits?

    struct RateLimits: Equatable {
        struct Window: Equatable { var minutes: Int; var usedPercent: Double; var resetsAt: Date }
        var at: Date
        var windows: [Window]
    }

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
        var newest: RateLimits?

        for root in roots {
            for (url, key) in LogScan.jsonlFiles(in: root, modifiedSince: since) {
                guard seenNames.insert(url.lastPathComponent).inserted else { continue }
                alive.insert(url.path)
                let records: [UsageRecord]
                let limits: RateLimits?
                if let cached = cache[url.path], cached.key == key {
                    records = cached.records
                    limits = cached.limits
                } else {
                    let data = (try? Data(contentsOf: url, options: .mappedIfSafe)) ?? Data()
                    records = Self.parse(data)
                    limits = Self.parseLimits(data)
                    cache[url.path] = (key, records, limits)
                }
                out.append(contentsOf: records.filter { $0.date >= since })
                if let limits, limits.at > (newest?.at ?? .distantPast) { newest = limits }
            }
        }
        cache = cache.filter { alive.contains($0.key) }
        latestLimits = newest
        return out
    }

    /// Hâlâ süren pencereler; süresi dolmuş olanın yüzdesi artık geçersiz olduğundan gösterilmez.
    func extras(secret: String?) async throws -> ProviderExtras {
        let now = Date()
        let windows = (latestLimits?.windows ?? []).filter { $0.resetsAt > now }.map { w in
            PlanUsage.ModelWindow(name: Self.title(minutes: w.minutes),
                                  window: .init(fraction: w.usedPercent / 100, resetsAt: w.resetsAt))
        }
        return ProviderExtras(limits: windows)
    }

    static func title(minutes: Int) -> String {
        switch minutes {
        case 300: return L("GPT 5 sa", "GPT 5h", es: "GPT 5 h", fr: "GPT 5 h", de: "GPT 5 Std", zh: "GPT 5小时")
        case 10080: return L("GPT hafta", "GPT week", es: "GPT sem.", fr: "GPT sem.", de: "GPT Woche", zh: "GPT 本周")
        default: return "GPT \(minutes / 60)h"
        }
    }

    /// Dosyadaki son `rate_limits` bloğu (primary = 5 saat, secondary = hafta).
    static func parseLimits(_ data: Data) -> RateLimits? {
        let marker = Data("\"rate_limits\"".utf8)
        var latest: RateLimits?
        for line in data.split(separator: 0x0A) {
            guard line.range(of: marker) != nil,
                  let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any],
                  let limits = payload["rate_limits"] as? [String: Any],
                  let ts = obj["timestamp"] as? String, let at = Dates.parse(ts) else { continue }
            let windows: [RateLimits.Window] = ["primary", "secondary"].compactMap { name in
                guard let w = limits[name] as? [String: Any],
                      let used = (w["used_percent"] as? NSNumber)?.doubleValue,
                      let minutes = (w["window_minutes"] as? NSNumber)?.intValue,
                      let reset = (w["resets_at"] as? NSNumber)?.doubleValue else { return nil }
                return .init(minutes: minutes, usedPercent: used, resetsAt: Date(timeIntervalSince1970: reset))
            }
            if !windows.isEmpty { latest = RateLimits(at: at, windows: windows) }
        }
        return latest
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
