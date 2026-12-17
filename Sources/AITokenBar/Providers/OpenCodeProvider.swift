import Foundation
import SQLite3

/// OpenCode'un yerel veritabanını salt okunur açar: `~/.local/share/opencode/opencode.db`.
/// Her asistan mesajının `data` alanı bir JSON nesnesidir:
/// `{"role":"assistant","modelID":"…","cost":0.0,"tokens":{"input":…,"output":…,"reasoning":…,"cache":{"read":…,"write":…}},
///   "time":{"created":<ms>},"path":{"cwd":"…"}}`.
/// Biçim OpenCode 1.18 ile doğrulandı. Mesaj metni bu tabloda değildir ve okunmaz.
actor OpenCodeProvider: UsageProvider {
    nonisolated var id: ProviderID { .opencode }

    private let fixedURL: URL?
    private var cached: (key: [LogScan.FileKey], since: Date, records: [UsageRecord])?

    /// `url`: testler için; verilmezse OpenCode'un olağan veri klasörü.
    init(url: URL? = nil) { fixedURL = url }

    static func databaseURL() -> URL {
        let base = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
        return base.appendingPathComponent("opencode/opencode.db")
    }

    func fetch(since: Date, secret: String?) async throws -> [UsageRecord] {
        let url = fixedURL ?? Self.databaseURL()
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ProviderError.notFound(L("OpenCode veritabanı bulunamadı (~/.local/share/opencode). OpenCode kurulu mu?", "OpenCode database not found (~/.local/share/opencode). Is OpenCode installed?", es: "No se encontró la base de datos de OpenCode (~/.local/share/opencode). ¿Está instalado OpenCode?", fr: "Base de données OpenCode introuvable (~/.local/share/opencode). OpenCode est-il installé ?", de: "OpenCode-Datenbank nicht gefunden (~/.local/share/opencode). Ist OpenCode installiert?", zh: "未找到 OpenCode 数据库 (~/.local/share/opencode)。是否已安装 OpenCode？"))
        }
        // Veritabanı ve yazma günlüğü (WAL) değişmediyse yeniden sorgulama.
        let key = Self.fileKeys(url)
        if let cached, cached.key == key, cached.since == since { return cached.records }
        let records = try Self.rows(url, since: since).compactMap { Self.record(created: $0.created, data: $0.data) }
        cached = (key, since, records)
        return records
    }

    private static func fileKeys(_ url: URL) -> [LogScan.FileKey] {
        [url, URL(fileURLWithPath: url.path + "-wal")].map { file in
            let v = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return LogScan.FileKey(mtime: v?.contentModificationDate ?? .distantPast, size: v?.fileSize ?? 0)
        }
    }

    /// `since`'ten beri oluşturulmuş mesaj satırları (oluşturulma anı milisaniye).
    private static func rows(_ url: URL, since: Date) throws -> [(created: Int64, data: Data)] {
        let unsupported = ProviderError.notFound(L("OpenCode veritabanı okunamadı; biçimi bu sürümün tanıdığından farklı olabilir.", "Could not read the OpenCode database; its format may differ from what this version knows.", es: "No se pudo leer la base de datos de OpenCode; su formato puede ser distinto del que conoce esta versión.", fr: "Impossible de lire la base de données OpenCode ; son format diffère peut-être de celui connu par cette version.", de: "Die OpenCode-Datenbank konnte nicht gelesen werden; ihr Format weicht möglicherweise von dem ab, das diese Version kennt.", zh: "无法读取 OpenCode 数据库；其格式可能与此版本所知的不同。"))
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            throw unsupported
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 1000)

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT time_created, data FROM message WHERE time_created >= ?1", -1, &stmt, nil) == SQLITE_OK else {
            throw unsupported
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, Int64(since.timeIntervalSince1970 * 1000))

        var out: [(created: Int64, data: Data)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let bytes = sqlite3_column_blob(stmt, 1) else { continue }
            let count = Int(sqlite3_column_bytes(stmt, 1))
            out.append((sqlite3_column_int64(stmt, 0), Data(bytes: bytes, count: count)))
        }
        return out
    }

    /// Bir mesaj satırını kayda çevirir; asistan mesajı değilse ya da token yoksa nil.
    static func record(created: Int64, data: Data) -> UsageRecord? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["role"] as? String == "assistant",
              let tokens = obj["tokens"] as? [String: Any] else { return nil }
        func n(_ d: [String: Any], _ k: String) -> Int { (d[k] as? NSNumber)?.intValue ?? 0 }
        let cache = tokens["cache"] as? [String: Any] ?? [:]
        // Düşünme (reasoning) tokenları çıktı olarak ücretlendirilir.
        let t = TokenBreakdown(input: n(tokens, "input"), output: n(tokens, "output") + n(tokens, "reasoning"),
                               cacheRead: n(cache, "read"), cacheWrite: n(cache, "write"))
        guard t.total > 0 else { return nil }
        let ms = ((obj["time"] as? [String: Any])?["created"] as? NSNumber)?.doubleValue ?? Double(created)
        let model = (obj["modelID"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "unknown"
        let cwd = (obj["path"] as? [String: Any])?["cwd"] as? String
        let project = cwd.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0).lastPathComponent }
        // Maliyeti OpenCode kendisi hesaplar (ücretsiz modellerde 0).
        return UsageRecord(date: Date(timeIntervalSince1970: ms / 1000), model: model, tokens: t,
                           costUSD: (obj["cost"] as? NSNumber)?.doubleValue, project: project)
    }
}
