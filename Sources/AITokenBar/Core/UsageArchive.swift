import Foundation

/// Bir günün, bir kaynağın, bir modelin (ve projenin) token toplamı.
struct DayTotal: Codable, Equatable {
    /// Yerel takvim günü: "2026-12-17".
    var day: String
    /// `ProviderID.rawValue`.
    var source: String
    var model: String
    var project: String?
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite = 0
    /// O günün tahmini maliyeti (kaydedildiği andaki fiyatlarla); bilinmiyorsa nil.
    var cost: Double?

    var tokens: TokenBreakdown { TokenBreakdown(input: input, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite) }
    var key: String { "\(day)|\(source)|\(model)|\(project ?? "")" }
}

/// Günlük kullanım toplamlarının kalıcı arşivi: `~/Library/Application Support/AITokenBar/usage-history.json`.
///
/// Claude Code oturum dosyalarını varsayılan olarak 30 gün sonra siler; uygulama yalnızca o dosyaları
/// okuduğunda geçmiş hiçbir zaman 30 günü geçemez. Arşiv, günler dosyalardan silinmeden önce toplamlarını saklar.
/// İçinde yalnızca sayılar ve adlar vardır (gün, kaynak, model, proje klasörünün adı); mesaj içeriği yoktur.
enum UsageArchive {
    /// Bu kadar günden eski satırlar atılır.
    static let keepDays = 400

    private static func formatter(_ calendar: Calendar) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }

    static func dayString(_ date: Date, calendar: Calendar = .current) -> String {
        formatter(calendar).string(from: date)
    }

    /// Günün başlangıcı (yerel saat).
    static func date(of day: String, calendar: Calendar = .current) -> Date? {
        formatter(calendar).date(from: day).map { calendar.startOfDay(for: $0) }
    }

    /// Kayıtları gün / kaynak / model / proje toplamlarına indirger.
    static func totals(_ entries: [(id: ProviderID, record: UsageRecord)], calendar: Calendar = .current) -> [DayTotal] {
        let f = formatter(calendar)
        var out: [String: DayTotal] = [:]
        // Aynı güne düşen kayıtlar çoğunlukla art ardadır: gün metnini her kayıt için yeniden üretme.
        var lastDay: (start: Date, end: Date, text: String)?
        for e in entries where e.record.tokens.total > 0 {
            let text: String
            if let d = lastDay, e.record.date >= d.start, e.record.date < d.end {
                text = d.text
            } else {
                let start = calendar.startOfDay(for: e.record.date)
                text = f.string(from: start)
                lastDay = (start, calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400), text)
            }
            var row = DayTotal(day: text, source: e.id.rawValue, model: e.record.model, project: e.record.project)
            if let old = out[row.key] { row = old }
            let t = e.record.tokens
            row.input += t.input; row.output += t.output; row.cacheRead += t.cacheRead; row.cacheWrite += t.cacheWrite
            if let c = e.record.estimatedCost { row.cost = (row.cost ?? 0) + c }
            out[row.key] = row
        }
        return out.values.sorted { $0.key < $1.key }
    }

    /// Arşive taze toplamları işler. Aynı anahtarda token toplamı büyük (ya da eşit) olan kalır:
    /// kayıt dosyaları silindikçe taze toplam küçülür, arşivdeki korunur. `keepDays`'ten eski günler atılır.
    static func merged(_ archive: [DayTotal], fresh: [DayTotal], today: Date, calendar: Calendar = .current) -> [DayTotal] {
        let cutoff = dayString(calendar.date(byAdding: .day, value: -keepDays, to: today) ?? today, calendar: calendar)
        var rows: [String: DayTotal] = [:]
        for r in archive where r.day >= cutoff { rows[r.key] = r }
        for r in fresh where r.day >= cutoff {
            if let old = rows[r.key], old.tokens.total > r.tokens.total { continue }
            rows[r.key] = r
        }
        return rows.values.sorted { $0.key < $1.key }
    }

    /// `from` ≤ gün < `before` aralığındaki arşiv satırları, kayıt biçiminde (geçmiş penceresi için).
    /// Her satır o günün öğlenine yazılır ki gün kovasına kesin düşsün.
    static func records(_ archive: [DayTotal], from: Date, before: Date, calendar: Calendar = .current) -> [(id: ProviderID, record: UsageRecord)] {
        let lower = dayString(from, calendar: calendar), upper = dayString(before, calendar: calendar)
        return archive.compactMap { r in
            guard r.day >= lower, r.day < upper, let id = ProviderID(rawValue: r.source), let start = date(of: r.day, calendar: calendar) else { return nil }
            return (id, UsageRecord(date: start.addingTimeInterval(12 * 3600), model: r.model, tokens: r.tokens, costUSD: r.cost, project: r.project))
        }
    }

    // MARK: Disk

    private struct File: Codable {
        var version = 1
        var days: [DayTotal]
    }

    private static var file: URL { AppFiles.directory.appendingPathComponent("usage-history.json") }

    static func load(from url: URL? = nil) -> [DayTotal] {
        guard let data = try? Data(contentsOf: url ?? file) else { return [] }
        return (try? JSONDecoder().decode(File.self, from: data))?.days ?? []
    }

    static func save(_ days: [DayTotal], to url: URL? = nil) {
        if let data = try? JSONEncoder().encode(File(days: days)) { try? data.write(to: url ?? file, options: .atomic) }
    }
}
