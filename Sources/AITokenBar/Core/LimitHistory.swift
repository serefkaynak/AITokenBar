import Foundation

/// Bir limitin belirli bir andaki değeri.
struct LimitSample: Codable, Equatable {
    var t: Date
    /// Limit grubu: "claude", "chatgpt", "copilot"…
    var group: String
    /// Gruptaki sırası: 0 = ilk pencere (ör. 5 saat), 1 = ikinci (hafta).
    var index: Int
    var name: String
    var fraction: Double
    var resetsAt: Date?
}

/// Limit yüzdelerinin 30 günlük geçmişi: `~/Library/Application Support/AITokenBar/limit-history.json`.
enum LimitHistory {
    static let keep: TimeInterval = 30 * 86400
    private static let minGap: TimeInterval = 15 * 60

    /// Yeni ölçümleri ekler: değer değişmediyse en çok 15 dakikada bir yazılır; 30 günden eskiler atılır.
    static func appended(_ samples: [LimitSample], new: [LimitSample], now: Date) -> [LimitSample] {
        var out = samples.filter { now.timeIntervalSince($0.t) <= keep }
        for s in new {
            if let last = out.last(where: { $0.group == s.group && $0.index == s.index }),
               abs(last.fraction - s.fraction) < 0.005,
               window(last) == window(s),
               s.t.timeIntervalSince(last.t) < minGap { continue }
            out.append(s)
        }
        return out
    }

    /// Aynı pencereye ait ölçümleri gruplayan kimlik: sıfırlanma anı (5 dakikaya yuvarlı); yoksa gün.
    static func window(_ s: LimitSample) -> Int {
        if let r = s.resetsAt { return Int((r.timeIntervalSince1970 / 300).rounded()) }
        return -Int(s.t.timeIntervalSince1970 / 86400)
    }

    private static func series(_ samples: [LimitSample], group: String, index: Int, since: Date) -> [LimitSample] {
        samples.filter { $0.group == group && $0.index == index && $0.t >= since }.sorted { $0.t < $1.t }
    }

    /// `since`'ten beri kaç ayrı pencerede eşiğe ulaşıldı.
    static func timesReached(_ samples: [LimitSample], group: String, index: Int, threshold: Double, since: Date) -> Int {
        var peak: [Int: Double] = [:]
        for s in series(samples, group: group, index: index, since: since) {
            peak[window(s)] = max(peak[window(s)] ?? 0, s.fraction)
        }
        return peak.values.filter { $0 >= threshold }.count
    }

    /// Kullanımın en çok arttığı saat (0–23): aynı pencere içindeki ardışık ölçümlerin artışları saat saat toplanır.
    static func peakHour(_ samples: [LimitSample], group: String, index: Int, since: Date, calendar: Calendar = .current) -> Int? {
        var byHour: [Int: Double] = [:]
        let list = series(samples, group: group, index: index, since: since)
        for (a, b) in zip(list, list.dropFirst()) where window(a) == window(b) && b.fraction > a.fraction {
            byHour[calendar.component(.hour, from: b.t), default: 0] += b.fraction - a.fraction
        }
        return byHour.max { $0.value < $1.value }?.key
    }

    // MARK: Disk

    private static var file: URL { AppFiles.directory.appendingPathComponent("limit-history.json") }

    static func load() -> [LimitSample] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        return (try? decoder.decode([LimitSample].self, from: data)) ?? []
    }

    static func save(_ samples: [LimitSample]) {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
        if let data = try? encoder.encode(samples) { try? data.write(to: file, options: .atomic) }
    }
}
