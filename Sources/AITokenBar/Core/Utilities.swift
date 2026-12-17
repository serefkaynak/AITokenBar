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

// MARK: - Artımlı JSONL okuma

/// Ek yazılan (append-only) bir JSONL dosyasını artımlı okur: dosya yalnızca büyüdüyse baştan değil,
/// kalınan yerden okunur. Uzun bir oturumun onlarca megabaytlık kaydı her yenilemede yeniden çözülmez.
enum JSONLTail {
    /// Dosyanın okunmuş kısmı: tam satırların bittiği konum ve o konumdan hemen önceki son baytlar.
    /// Baytlar tutmuyorsa dosya baştan yazılmıştır; o zaman tamamı yeniden okunur.
    struct State: Equatable {
        var offset: UInt64
        var anchor: Data
    }

    static let anchorLength = 64

    /// `state` hâlâ geçerliyse yalnızca sonradan eklenen tam satırları, değilse dosyanın bütün tam satırlarını döndürür.
    /// `incremental == false` ise çağıran, o dosyadan daha önce çıkardıklarını atmalıdır.
    /// Yarım kalmış son satır (yazılmakta olan) okunmaz; bir sonraki çağrıya kalır.
    static func read(_ url: URL, after state: State?) -> (chunk: Data, state: State, incremental: Bool)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }

        var start: UInt64 = 0
        if let state, state.offset > 0, state.offset <= size, !state.anchor.isEmpty,
           UInt64(state.anchor.count) <= state.offset,
           (try? handle.seek(toOffset: state.offset - UInt64(state.anchor.count))) != nil,
           (try? handle.read(upToCount: state.anchor.count)) == state.anchor {
            start = state.offset
        }
        let incremental = start > 0

        let chunk: Data
        if incremental {
            guard (try? handle.seek(toOffset: start)) != nil else { return nil }
            chunk = (try? handle.readToEnd()) ?? Data()
        } else {
            chunk = (try? Data(contentsOf: url, options: .mappedIfSafe)) ?? Data()
        }
        guard let newline = chunk.lastIndex(of: 0x0A) else {
            // Tam satır yok: konum olduğu yerde kalır.
            return (Data(), incremental ? state! : State(offset: 0, anchor: Data()), incremental)
        }
        let complete = chunk[chunk.startIndex...newline]
        let before = incremental ? state!.anchor : Data()
        let anchor = Data((before + complete.suffix(anchorLength)).suffix(anchorLength))
        return (complete, State(offset: start + UInt64(complete.count), anchor: anchor), incremental)
    }
}

/// Büyük bir okumadan sonra boşalan belleği sisteme geri verir (yoksa "kullanılan bellek" yüksek görünmeye devam eder).
enum Memory {
    static func releaseUnused() { malloc_zone_pressure_relief(nil, 0) }
}
