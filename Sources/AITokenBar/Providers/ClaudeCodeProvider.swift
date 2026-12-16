import Foundation

/// Claude Code'un yerel JSONL oturum loglarını okur.
/// Her assistant mesajında `message.usage` alanı bulunur.
actor ClaudeCodeProvider: UsageProvider {
    nonisolated var id: ProviderID { .claudeCode }

    private typealias FileKey = LogScan.FileKey
    private struct Entry { let dedupKey: String?; let record: UsageRecord }
    private var cache: [String: (key: FileKey, entries: [Entry])] = [:]

    private struct Line: Decodable {
        let timestamp: String?
        let requestId: String?
        let costUSD: Double?
        let cwd: String?
        let message: Message?

        struct Message: Decodable {
            let id: String?
            let model: String?
            let usage: Usage?
        }

        struct Usage: Decodable {
            let input_tokens: Int?
            let output_tokens: Int?
            let cache_creation_input_tokens: Int?
            let cache_read_input_tokens: Int?
        }
    }

    static func roots() -> [URL] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var result: [URL] = []
        if let env = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] {
            for p in env.split(separator: ",") {
                result.append(URL(fileURLWithPath: String(p)).appendingPathComponent("projects"))
            }
        }
        result.append(home.appendingPathComponent(".claude/projects"))
        result.append(home.appendingPathComponent(".config/claude/projects"))
        return result.filter { fm.fileExists(atPath: $0.path) }
    }

    func fetch(since: Date, secret: String?) async throws -> [UsageRecord] {
        let roots = Self.roots()
        guard !roots.isEmpty else {
            throw ProviderError.notFound(L("~/.claude/projects bulunamadı. Claude Code kurulu mu?", "~/.claude/projects not found. Is Claude Code installed?", es: "No se encontró ~/.claude/projects. ¿Está instalado Claude Code?", fr: "~/.claude/projects introuvable. Claude Code est-il installé ?", de: "~/.claude/projects nicht gefunden. Ist Claude Code installiert?", zh: "找不到 ~/.claude/projects。是否已安装 Claude Code？"))
        }

        var seen = Set<String>()
        var alive = Set<String>()
        var out: [UsageRecord] = []

        for root in roots {
            for (url, key) in LogScan.jsonlFiles(in: root, modifiedSince: since) {
                alive.insert(url.path)
                let entries: [Entry]
                if let cached = cache[url.path], cached.key == key {
                    entries = cached.entries
                } else {
                    entries = Self.parse(url)
                    cache[url.path] = (key, entries)
                }
                for e in entries where e.record.date >= since {
                    if let k = e.dedupKey, !seen.insert(k).inserted { continue }
                    out.append(e.record)
                }
            }
        }
        cache = cache.filter { alive.contains($0.key) }
        return out
    }

    private static func parse(_ url: URL) -> [Entry] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        let decoder = JSONDecoder()
        let marker = Data("\"usage\"".utf8)
        var out: [Entry] = []
        var project: String?

        for line in data.split(separator: 0x0A) {
            guard line.range(of: marker) != nil,
                  let l = try? decoder.decode(Line.self, from: line),
                  let u = l.message?.usage,
                  let ts = l.timestamp,
                  let date = Dates.parse(ts) else { continue }

            let model = l.message?.model ?? "unknown"
            if model == "<synthetic>" { continue }

            let t = TokenBreakdown(
                input: u.input_tokens ?? 0,
                output: u.output_tokens ?? 0,
                cacheRead: u.cache_read_input_tokens ?? 0,
                cacheWrite: u.cache_creation_input_tokens ?? 0
            )
            guard t.total > 0 else { continue }

            // Aynı mesaj streaming/resume nedeniyle birden çok satırda tekrar edebilir
            let key = l.message?.id.map { "\($0):\(l.requestId ?? "")" }
            if let cwd = l.cwd, !cwd.isEmpty { project = URL(fileURLWithPath: cwd).lastPathComponent }
            out.append(Entry(dedupKey: key, record: UsageRecord(date: date, model: model, tokens: t, costUSD: l.costUSD, project: project)))
        }
        return out
    }
}
