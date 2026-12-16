import Foundation
import Security

// MARK: - Biçimlendirme

enum Fmt {
    static func tokens(_ n: Int) -> String {
        let d = Double(n)
        switch d {
        case 1_000_000_000...: return String(format: "%.2fB", d / 1e9)
        case 1_000_000...: return String(format: "%.1fM", d / 1e6)
        case 1_000...: return String(format: "%.1fK", d / 1e3)
        default: return "\(n)"
        }
    }

    static func usd(_ v: Double?) -> String {
        guard let v else { return "—" }
        if v > 0 && v < 0.01 { return "<$0.01" }
        return String(format: "$%.2f", v)
    }
}

// MARK: - Tarih

enum Dates {
    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let iso = ISO8601DateFormatter()
    private static let fallbacks: [DateFormatter] = {
        ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "MMM d, yyyy, h:mm a", "MMM d, yyyy h:mm a", "yyyy-MM-dd"].map {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = $0
            return f
        }
    }()

    static func parse(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let d = isoFrac.date(from: t) ?? iso.date(from: t) { return d }
        if let n = Double(t) { return Date(timeIntervalSince1970: n > 10_000_000_000 ? n / 1000 : n) }
        for f in fallbacks { if let d = f.date(from: t) { return d } }
        return nil
    }

    static func isoString(_ d: Date) -> String { iso.string(from: d) }
}

// MARK: - HTTP

enum HTTP {
    static func get(_ url: URL, headers: [String: String]) async throws -> Data {
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw ProviderError.parse(L("HTTP yanıtı yok", "no HTTP response", es: "sin respuesta HTTP", fr: "pas de réponse HTTP", de: "keine HTTP-Antwort", zh: "没有 HTTP 响应")) }
        guard (200..<300).contains(http.statusCode) else {
            throw ProviderError.http(http.statusCode, String(data: data.prefix(300), encoding: .utf8) ?? "")
        }
        return data
    }
}

// MARK: - Keychain

enum Keychain {
    static let service = "local.aitokenbar"

    private static func base(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func get(_ account: String) -> String? {
        var q = base(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String?, for account: String) {
        SecItemDelete(base(account) as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base(account)
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

// MARK: - CSV (tırnaklı alanları destekler)

enum CSV {
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = String.UnicodeScalarView()
        var inQuotes = false
        let s = Array(text.unicodeScalars)
        var i = 0
        while i < s.count {
            let c = s[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < s.count && s[i + 1] == "\"" { field.append("\""); i += 1 }
                    else { inQuotes = false }
                } else {
                    field.append(c)
                }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",": row.append(String(field)); field = String.UnicodeScalarView()
                case "\n":
                    row.append(String(field)); rows.append(row)
                    row = []; field = String.UnicodeScalarView()
                case "\r", "\u{FEFF}": break
                default: field.append(c)
                }
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(String(field)); rows.append(row) }
        return rows
    }
}

// MARK: - Fiyat tablosu (Claude Code tahmini maliyet, $ / 1M token)

enum Pricing {
    struct Rate { let input, output, cacheWrite, cacheRead: Double }

    /// Sıra önemli: daha spesifik eşleşmeler önce. Fiyatlar değişirse burayı güncelle.
    static let table: [(match: String, rate: Rate)] = [
        ("opus-4-1", Rate(input: 15, output: 75, cacheWrite: 18.75, cacheRead: 1.5)),
        ("opus-4-2025", Rate(input: 15, output: 75, cacheWrite: 18.75, cacheRead: 1.5)),
        ("opus", Rate(input: 5, output: 25, cacheWrite: 6.25, cacheRead: 0.5)),
        ("sonnet", Rate(input: 3, output: 15, cacheWrite: 3.75, cacheRead: 0.3)),
        ("haiku-3-5", Rate(input: 0.8, output: 4, cacheWrite: 1, cacheRead: 0.08)),
        ("haiku", Rate(input: 1, output: 5, cacheWrite: 1.25, cacheRead: 0.1)),
    ]

    static func estimate(model: String, tokens t: TokenBreakdown) -> Double? {
        let m = model.lowercased()
        guard let rate = table.first(where: { m.contains($0.match) })?.rate else { return nil }
        return (Double(t.input) * rate.input
              + Double(t.output) * rate.output
              + Double(t.cacheWrite) * rate.cacheWrite
              + Double(t.cacheRead) * rate.cacheRead) / 1_000_000
    }
}

// MARK: - Log taraması

/// Yerel oturum loglarını (JSONL) bulur; Claude Code ve Codex kaynakları ortak kullanır.
enum LogScan {
    struct FileKey: Equatable { let mtime: Date; let size: Int }

    /// Senkron enumerator (async bağlamda NSEnumerator iterasyonu kullanılamıyor).
    static func jsonlFiles(in root: URL, modifiedSince since: Date) -> [(URL, FileKey)] {
        files(in: root, extensions: ["jsonl"], modifiedSince: since)
    }

    static func files(in root: URL, extensions: Set<String>, modifiedSince since: Date) -> [(URL, FileKey)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return [] }
        var out: [(URL, FileKey)] = []
        while let url = en.nextObject() as? URL {
            guard extensions.contains(url.pathExtension),
                  let v = try? url.resourceValues(forKeys: Set(keys)),
                  v.isRegularFile == true,
                  let mtime = v.contentModificationDate,
                  mtime >= since else { continue }
            out.append((url, FileKey(mtime: mtime, size: v.fileSize ?? 0)))
        }
        return out
    }
}
