import Foundation

// MARK: - Anthropic Admin API

/// GET /v1/organizations/usage_report/messages (günlük bucket, modele göre gruplu)
struct AnthropicAdminProvider: UsageProvider {
    var id: ProviderID { .anthropic }

    private struct Response: Decodable {
        let data: [Bucket]
        let has_more: Bool?
        let next_page: String?
    }

    private struct Bucket: Decodable {
        let starting_at: String
        let results: [Result]
    }

    private struct Result: Decodable {
        let uncached_input_tokens: Int?
        let cache_read_input_tokens: Int?
        let output_tokens: Int?
        let model: String?
        let cache_creation: CacheCreation?

        struct CacheCreation: Decodable {
            let ephemeral_1h_input_tokens: Int?
            let ephemeral_5m_input_tokens: Int?
        }
    }

    func fetch(since: Date, secret: String?) async throws -> [UsageRecord] {
        guard let key = secret, !key.isEmpty else { throw ProviderError.missingSecret }

        var out: [UsageRecord] = []
        var page: String?
        var guardCount = 0

        repeat {
            var c = URLComponents(string: "https://api.anthropic.com/v1/organizations/usage_report/messages")!
            var q = [
                URLQueryItem(name: "starting_at", value: Dates.isoString(since)),
                URLQueryItem(name: "bucket_width", value: "1d"),
                URLQueryItem(name: "group_by[]", value: "model"),
                URLQueryItem(name: "limit", value: "31"),
            ]
            if let page { q.append(URLQueryItem(name: "page", value: page)) }
            c.queryItems = q

            let data = try await HTTP.get(c.url!, headers: [
                "x-api-key": key,
                "anthropic-version": "2023-06-01",
            ])
            let resp: Response
            do { resp = try JSONDecoder().decode(Response.self, from: data) }
            catch { throw ProviderError.parse(error.localizedDescription) }

            for b in resp.data {
                guard let date = Dates.parse(b.starting_at) else { continue }
                for r in b.results {
                    let cw = (r.cache_creation?.ephemeral_1h_input_tokens ?? 0) + (r.cache_creation?.ephemeral_5m_input_tokens ?? 0)
                    let t = TokenBreakdown(
                        input: r.uncached_input_tokens ?? 0,
                        output: r.output_tokens ?? 0,
                        cacheRead: r.cache_read_input_tokens ?? 0,
                        cacheWrite: cw
                    )
                    guard t.total > 0 else { continue }
                    out.append(UsageRecord(date: date, model: r.model ?? "unknown", tokens: t, costUSD: nil))
                }
            }
            page = (resp.has_more ?? false) ? resp.next_page : nil
            guardCount += 1
        } while page != nil && guardCount < 20

        return out
    }
}

// MARK: - OpenAI Admin API

/// GET /v1/organization/usage/completions + /v1/organization/costs
struct OpenAIProvider: UsageProvider {
    var id: ProviderID { .openai }

    private struct Response<R: Decodable>: Decodable {
        let data: [Bucket<R>]
        let has_more: Bool?
        let next_page: String?
    }

    private struct Bucket<R: Decodable>: Decodable {
        let start_time: Int
        let results: [R]
    }

    private struct UsageResult: Decodable {
        let input_tokens: Int?
        let output_tokens: Int?
        let input_cached_tokens: Int?
        let model: String?
    }

    private struct CostResult: Decodable {
        let amount: Amount?
        struct Amount: Decodable { let value: Double? }
    }

    private func paged<R: Decodable>(_ path: String, extra: [URLQueryItem], since: Date, key: String) async throws -> [Bucket<R>] {
        var all: [Bucket<R>] = []
        var page: String?
        var guardCount = 0
        repeat {
            var c = URLComponents(string: "https://api.openai.com/v1/organization/" + path)!
            var q = [
                URLQueryItem(name: "start_time", value: String(Int(since.timeIntervalSince1970))),
                URLQueryItem(name: "bucket_width", value: "1d"),
                URLQueryItem(name: "limit", value: "31"),
            ] + extra
            if let page { q.append(URLQueryItem(name: "page", value: page)) }
            c.queryItems = q

            let data = try await HTTP.get(c.url!, headers: ["Authorization": "Bearer \(key)"])
            let resp: Response<R>
            do { resp = try JSONDecoder().decode(Response<R>.self, from: data) }
            catch { throw ProviderError.parse(error.localizedDescription) }
            all += resp.data
            page = (resp.has_more ?? false) ? resp.next_page : nil
            guardCount += 1
        } while page != nil && guardCount < 20
        return all
    }

    func fetch(since: Date, secret: String?) async throws -> [UsageRecord] {
        guard let key = secret, !key.isEmpty else { throw ProviderError.missingSecret }

        let usage: [Bucket<UsageResult>] = try await paged(
            "usage/completions",
            extra: [URLQueryItem(name: "group_by", value: "model")],
            since: since, key: key
        )

        var out: [UsageRecord] = []
        for b in usage {
            let date = Date(timeIntervalSince1970: TimeInterval(b.start_time))
            for r in b.results {
                let input = r.input_tokens ?? 0
                let cached = r.input_cached_tokens ?? 0
                // OpenAI'de input_tokens cache'li tokenları da içerir
                let t = TokenBreakdown(
                    input: max(0, input - cached),
                    output: r.output_tokens ?? 0,
                    cacheRead: cached,
                    cacheWrite: 0
                )
                guard t.total > 0 else { continue }
                out.append(UsageRecord(date: date, model: r.model ?? "unknown", tokens: t, costUSD: nil))
            }
        }

        // Maliyet ayrı uç noktada; yetki yoksa token verisini bozmasın
        if let costs: [Bucket<CostResult>] = try? await paged("costs", extra: [], since: since, key: key) {
            for b in costs {
                let date = Date(timeIntervalSince1970: TimeInterval(b.start_time))
                let total = b.results.compactMap { $0.amount?.value }.reduce(0, +)
                if total > 0 {
                    out.append(UsageRecord(date: date, model: "", tokens: .zero, costUSD: total))
                }
            }
        }
        return out
    }
}
