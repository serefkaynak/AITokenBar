import Foundation

/// Tahmini maliyet: model adına göre $ / 1M token.
/// Güncel fiyatlar herkese açık bir listeden (LiteLLM'in model fiyat dosyası) birkaç günde bir indirilir;
/// liste yoksa ya da model orada bulunmazsa aşağıdaki küçük yerleşik tablo kullanılır.
/// Abonelikle (Claude, ChatGPT planı) kullanımda bu gerçek fatura değil, API karşılığıdır.
enum Pricing {
    struct Rate: Codable, Equatable {
        var input, output, cacheWrite, cacheRead: Double
        /// Kademeli fiyat: istem (girdi + önbellek) bu kadar tokenı aşınca geçerli fiyatlar (yoksa tek fiyat).
        var aboveTokens: Int? = nil
        var aboveInput: Double? = nil, aboveOutput: Double? = nil, aboveCacheWrite: Double? = nil, aboveCacheRead: Double? = nil

        init(input: Double, output: Double, cacheWrite: Double, cacheRead: Double) {
            self.input = input; self.output = output; self.cacheWrite = cacheWrite; self.cacheRead = cacheRead
        }

        /// Bu istem büyüklüğünde geçerli fiyatlar.
        func applying(prompt: Int) -> Rate {
            guard let limit = aboveTokens, prompt > limit else { return self }
            return Rate(input: aboveInput ?? input, output: aboveOutput ?? output,
                        cacheWrite: aboveCacheWrite ?? cacheWrite, cacheRead: aboveCacheRead ?? cacheRead)
        }

        func tiered(above tokens: Int, input: Double, output: Double, cacheWrite: Double, cacheRead: Double) -> Rate {
            var r = self
            r.aboveTokens = tokens; r.aboveInput = input; r.aboveOutput = output; r.aboveCacheWrite = cacheWrite; r.aboveCacheRead = cacheRead
            return r
        }
    }

    static let liveKey = "prices.live"
    static let listURL = URL(string: "https://raw.githubusercontent.com/BerriAI/litellm/main/model_prices_and_context_window.json")!
    private static let maxAge: TimeInterval = 3 * 86400

    /// Sıra önemli: daha spesifik eşleşmeler önce.
    static let builtIn: [(match: String, rate: Rate)] = [
        ("opus-4-1", Rate(input: 15, output: 75, cacheWrite: 18.75, cacheRead: 1.5)),
        ("opus-4-2025", Rate(input: 15, output: 75, cacheWrite: 18.75, cacheRead: 1.5)),
        // 5.6 ve güncel modeller (platform.claude.com fiyat tablosu, Aralık 2026). Haiku 5.5: 100K token üstü istem 5 kat.
        ("opus-5-6", Rate(input: 4, output: 20, cacheWrite: 5, cacheRead: 0.2)),
        ("sonnet-5-6", Rate(input: 2, output: 10, cacheWrite: 2.5, cacheRead: 0.1)),
        ("fable-5-2", Rate(input: 8, output: 40, cacheWrite: 10, cacheRead: 0.2)),
        ("fable", Rate(input: 10, output: 50, cacheWrite: 12.5, cacheRead: 1)),
        ("haiku-5-5", Rate(input: 0.1, output: 0.5, cacheWrite: 0.125, cacheRead: 0.01)
            .tiered(above: 100_000, input: 0.5, output: 2.5, cacheWrite: 0.625, cacheRead: 0.05)),
        ("opus", Rate(input: 5, output: 25, cacheWrite: 6.25, cacheRead: 0.5)),
        ("sonnet", Rate(input: 3, output: 15, cacheWrite: 3.75, cacheRead: 0.3)),
        ("haiku-3-5", Rate(input: 0.8, output: 4, cacheWrite: 1, cacheRead: 0.08)),
        ("haiku", Rate(input: 1, output: 5, cacheWrite: 1.25, cacheRead: 0.1)),
        ("gpt-5-mini", Rate(input: 0.25, output: 2, cacheWrite: 0.25, cacheRead: 0.025)),
        ("gpt-5", Rate(input: 1.25, output: 10, cacheWrite: 1.25, cacheRead: 0.125)),
        ("gemini-2.5-flash", Rate(input: 0.3, output: 2.5, cacheWrite: 0.3, cacheRead: 0.03)),
        ("gemini-2.5-pro", Rate(input: 1.25, output: 10, cacheWrite: 1.25, cacheRead: 0.125)),
        ("deepseek", Rate(input: 0.28, output: 0.42, cacheWrite: 0.28, cacheRead: 0.028)),
    ]

    private static let lock = NSLock()
    private static var live: [String: Rate] = [:]
    private static var memo: [String: Rate?] = [:]

    // MARK: Hesap

    static func rate(for model: String) -> Rate? {
        let m = model.lowercased()
        lock.lock(); defer { lock.unlock() }
        if let hit = memo[m] { return hit }
        let found = lookup(m, in: live)
        memo[m] = found
        return found
    }

    /// Önce tam ad; sonra model adının başıyla eşleşen en uzun liste adı (tarihli sürümler için:
    /// "claude-opus-5-5-20261101" → "claude-opus-5-5"); son olarak yerleşik tablo.
    static func lookup(_ m: String, in list: [String: Rate]) -> Rate? {
        if let exact = list[m] { return exact }
        var best: (key: String, rate: Rate)?
        for (key, rate) in list where key.count >= 6 && m.hasPrefix(key) {
            // Yalnızca sürüm/tarih eki kalan eşleşmeler: "gpt-5" → "gpt-5-mini" gibi başka bir modele kaymasın.
            let rest = m.dropFirst(key.count)
            guard rest.first == "-" || rest.first == "@" || rest.first == ":",
                  rest.dropFirst().allSatisfy({ $0.isNumber || $0 == "-" || $0 == "v" || $0 == "." || $0 == ":" || $0 == "0" }) else { continue }
            if key.count > (best?.key.count ?? 0) { best = (key, rate) }
        }
        if let best { return best.rate }
        return builtIn.first(where: { m.contains($0.match) })?.rate
    }

    static func estimate(model: String, tokens t: TokenBreakdown) -> Double? {
        guard let base = rate(for: model) else { return nil }
        // İstem büyüklüğü: bu istekte modele giden tüm girdi (önbellekten okunan ve yazılan dahil).
        let rate = base.applying(prompt: t.input + t.cacheRead + t.cacheWrite)
        return (Double(t.input) * rate.input
              + Double(t.output) * rate.output
              + Double(t.cacheWrite) * rate.cacheWrite
              + Double(t.cacheRead) * rate.cacheRead) / 1_000_000
    }

    // MARK: Güncel liste

    private static let providers: Set<String> = ["openai", "anthropic", "gemini", "vertex_ai-language-models", "deepseek", "xai", "dashscope", "mistral"]

    /// Fiyat dosyasını sadeleştirir: yalnızca asıl sağlayıcıların sohbet modelleri, ad → $ / 1M token.
    static func parsePriceList(_ data: Data) -> [String: Rate] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: Rate] = [:]
        // Önce sağlayıcı öneki olmayan adlar; önekliler ("gemini/gemini-2.5-pro") yalnızca boşluğu doldurur.
        for prefixed in [false, true] {
            for (key, value) in root {
                guard key.contains("/") == prefixed,
                      let v = value as? [String: Any],
                      let provider = v["litellm_provider"] as? String, providers.contains(provider),
                      let input = (v["input_cost_per_token"] as? NSNumber)?.doubleValue, input > 0,
                      let output = (v["output_cost_per_token"] as? NSNumber)?.doubleValue else { continue }
                let name = (key.split(separator: "/").last.map(String.init) ?? key).lowercased()
                guard out[name] == nil else { continue }
                let read = (v["cache_read_input_token_cost"] as? NSNumber)?.doubleValue ?? input
                let write = (v["cache_creation_input_token_cost"] as? NSNumber)?.doubleValue ?? input
                var rate = Rate(input: input * 1e6, output: output * 1e6, cacheWrite: (write > 0 ? write : input) * 1e6, cacheRead: read * 1e6)
                // Kademeli fiyat ("input_cost_per_token_above_200k_tokens" gibi): en düşük eşik alınır.
                let tiers = v.keys.compactMap { key -> Int? in
                    guard key.hasPrefix("input_cost_per_token_above_"), key.hasSuffix("k_tokens") else { return nil }
                    return Int(key.dropFirst("input_cost_per_token_above_".count).dropLast("k_tokens".count))
                }
                if let k = tiers.min() {
                    func num(_ field: String) -> Double? { (v["\(field)_above_\(k)k_tokens"] as? NSNumber)?.doubleValue }
                    if let hi = num("input_cost_per_token") {
                        rate = rate.tiered(above: k * 1000, input: hi * 1e6, output: (num("output_cost_per_token") ?? output) * 1e6,
                                           cacheWrite: (num("cache_creation_input_token_cost") ?? hi) * 1e6,
                                           cacheRead: (num("cache_read_input_token_cost") ?? read) * 1e6)
                    }
                }
                out[name] = rate
            }
        }
        return out
    }

    private static var cacheFile: URL {
        AppFiles.directory.appendingPathComponent("prices.json")
    }

    private static var hasLive: Bool { lock.lock(); defer { lock.unlock() }; return !live.isEmpty }

    static func install(_ list: [String: Rate]) {
        lock.lock(); live = list; memo = [:]; lock.unlock()
    }

    /// Diskteki son listeyi yükler (açılışta).
    static func loadCached() {
        guard UserDefaults.standard.bool(forKey: liveKey),
              let data = try? Data(contentsOf: cacheFile),
              let list = try? JSONDecoder().decode([String: Rate].self, from: data) else { return }
        install(list)
    }

    /// Liste eskiyse yeniden indirir. Yalnızca fiyat dosyası istenir; hiçbir kullanım verisi gönderilmez.
    /// - Returns: liste değiştiyse true.
    @discardableResult
    static func refreshIfDue(now: Date = Date()) async -> Bool {
        guard UserDefaults.standard.bool(forKey: liveKey) else {
            let had = hasLive
            if had { install([:]) }
            return had
        }
        let age = (try? cacheFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            .map { now.timeIntervalSince($0) } ?? .infinity
        let empty = !hasLive
        guard age > maxAge || (empty && age == .infinity) else { return false }
        guard let data = try? await HTTP.get(listURL, headers: ["Accept": "application/json"]) else { return false }
        let list = parsePriceList(data)
        guard list.count > 20 else { return false }
        install(list)
        if let encoded = try? JSONEncoder().encode(list) { try? encoded.write(to: cacheFile, options: .atomic) }
        return true
    }
}

/// Uygulamanın kendi dosyaları: `~/Library/Application Support/AITokenBar/`.
enum AppFiles {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("AITokenBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
