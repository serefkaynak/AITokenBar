import Foundation
import SQLite3

/// Cursor'ın web dashboard'unun kullandığı (resmi olmayan) CSV export uç noktası.
/// GET https://cursor.com/api/dashboard/export-usage-events-csv?strategy=tokens
struct CursorProvider: UsageProvider {
    var id: ProviderID { .cursor }

    func fetch(since: Date, secret: String?) async throws -> [UsageRecord] {
        let token: String
        if let s = secret?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            var v = s
            if v.hasPrefix("WorkosCursorSessionToken=") { v = String(v.dropFirst("WorkosCursorSessionToken=".count)) }
            token = v.replacingOccurrences(of: "::", with: "%3A%3A")
        } else if let auto = CursorAuth.sessionTokenFromLocalDB() {
            token = auto
        } else {
            throw ProviderError.notFound("Cursor oturumu bulunamadı. Cursor'a giriş yap ya da çerezi Ayarlar'a yapıştır.")
        }

        let url = URL(string: "https://cursor.com/api/dashboard/export-usage-events-csv?strategy=tokens")!
        let data = try await HTTP.get(url, headers: [
            "Cookie": "WorkosCursorSessionToken=\(token)",
            "Accept": "text/csv,*/*",
            "Referer": "https://cursor.com/dashboard",
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
        ])

        guard let text = String(data: data, encoding: .utf8) else { throw ProviderError.parse("UTF-8 değil") }
        let head = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if head.hasPrefix("<") || head.hasPrefix("{") {
            throw ProviderError.parse("CSV yerine HTML/JSON döndü — oturum token'ı geçersiz olabilir.")
        }

        let rows = CSV.parse(text)
        guard let header = rows.first?.map({ $0.lowercased().trimmingCharacters(in: .whitespaces) }) else { return [] }

        // Sütunları isimle bul (Cursor zamanla sütun ekliyor)
        func col(_ pred: (String) -> Bool) -> Int? { header.firstIndex(where: pred) }
        guard let iDate = col({ $0 == "date" || $0.hasPrefix("date") }) else {
            throw ProviderError.parse("Date sütunu yok. Başlık: \(header.joined(separator: ", "))")
        }
        let iModel = col { $0 == "model" }
        let iInput = col { $0.contains("w/o cache write") }
        let iCacheWrite = col { $0.contains("w/ cache write") }
        let iCacheRead = col { $0.contains("cache read") }
        let iOutput = col { $0.contains("output") }
        let iCost = col { $0 == "cost" || $0.hasPrefix("cost") }

        func int(_ row: [String], _ i: Int?) -> Int {
            guard let i, i < row.count else { return 0 }
            return Int(row[i].replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)) ?? 0
        }
        func dbl(_ row: [String], _ i: Int?) -> Double? {
            guard let i, i < row.count else { return nil }
            return Double(row[i].replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces))
        }

        var out: [UsageRecord] = []
        for row in rows.dropFirst() where row.count > iDate {
            guard let date = Dates.parse(row[iDate]), date >= since else { continue }
            let t = TokenBreakdown(
                input: int(row, iInput),
                output: int(row, iOutput),
                cacheRead: int(row, iCacheRead),
                cacheWrite: int(row, iCacheWrite)
            )
            guard t.total > 0 else { continue }
            let model = iModel.flatMap { $0 < row.count ? row[$0] : nil } ?? "unknown"
            out.append(UsageRecord(date: date, model: model, tokens: t, costUSD: dbl(row, iCost)))
        }
        return out
    }
}

/// Cursor masaüstü uygulamasının yerel SQLite deposundan erişim token'ını okur.
enum CursorAuth {
    static func sessionTokenFromLocalDB() -> String? {
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb").path
        guard FileManager.default.fileExists(atPath: path) else { return nil }

        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        let sql = "SELECT value FROM ItemTable WHERE key = 'cursorAuth/accessToken' LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) else { return nil }
        let jwt = String(cString: c).trimmingCharacters(in: CharacterSet(charactersIn: "\" \n\r"))
        guard let sub = jwtSub(jwt) else { return nil }
        // sub genelde "auth0|user_XXXX" biçiminde; çerez "user_XXXX::<jwt>" bekliyor
        let userId = sub.split(separator: "|").last.map(String.init) ?? sub
        return "\(userId)%3A%3A\(jwt)"
    }

    static func jwtSub(_ jwt: String) -> String? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let d = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return obj["sub"] as? String
    }
}
