import Foundation

/// Plan limiti sorgusunun sıklığını sınırlar. Uç nokta resmi değil ve sık sorulunca
/// kalıcı 429 döndürebiliyor; o yüzden en az `minInterval` aralıkla sorulur,
/// 429 gelince bekleme süresi katlanarak artar.
struct PlanThrottle {
    static let minInterval: TimeInterval = 180
    static let firstBackoff: TimeInterval = 300
    static let maxBackoff: TimeInterval = 3600

    private(set) var nextAllowed = Date.distantPast
    /// 0 değilse hız sınırına takılmışız demektir; `force` bile bunu aşamaz.
    private(set) var backoff: TimeInterval = 0

    func shouldFetch(now: Date, force: Bool) -> Bool {
        if backoff > 0 { return now >= nextAllowed }
        return force || now >= nextAllowed
    }

    mutating func succeeded(now: Date) {
        backoff = 0
        nextAllowed = now.addingTimeInterval(Self.minInterval)
    }

    mutating func rateLimited(now: Date) {
        backoff = min(max(backoff * 2, Self.firstBackoff), Self.maxBackoff)
        nextAllowed = now.addingTimeInterval(backoff)
    }

    mutating func failed(now: Date) {
        backoff = 0
        nextAllowed = now.addingTimeInterval(60)
    }
}

/// Limit eşikleri (%80, %95) aşılınca ve uyarı verilmiş bir pencere sıfırlanınca olay üretir.
/// Aynı pencerede aynı eşik için yalnızca bir kez.
enum LimitAlerts {
    static let thresholds = [80, 95]

    struct State: Codable, Equatable {
        var level = 0
        var reset: Double?
    }

    enum Event: Equatable {
        case threshold(Int)
        case reset
    }

    static func evaluate(_ window: PlanUsage.Window, state: inout State) -> [Event] {
        var events: [Event] = []
        let reset = window.resetsAt?.timeIntervalSince1970
        let sameWindow: Bool
        switch (reset, state.reset) {
        case let (a?, b?): sameWindow = abs(a - b) < 300
        case (nil, nil): sameWindow = true
        default: sameWindow = false
        }
        if !sameWindow {
            if state.level > 0 { events.append(.reset) }
            state = State(level: 0, reset: reset)
        }
        let percent = window.fraction * 100
        let level = thresholds.last { percent >= Double($0) } ?? 0
        if level > state.level {
            state.level = level
            events.append(.threshold(level))
        }
        return events
    }
}

enum Projection {
    static let fiveHours: TimeInterval = 5 * 3600
    static let week: TimeInterval = 7 * 86400

    /// Şimdiki hızla limitin dolacağı an. Pencere sıfırlanmadan dolmayacaksa
    /// ya da tahmin için henüz çok erkense nil.
    static func exhaustion(fraction: Double, resetsAt: Date?, length: TimeInterval, now: Date = Date()) -> Date? {
        guard let resetsAt, fraction >= 0.05, fraction < 1 else { return nil }
        let start = resetsAt.addingTimeInterval(-length)
        let elapsed = now.timeIntervalSince(start)
        guard elapsed >= length * 0.05, now < resetsAt else { return nil }
        let full = start.addingTimeInterval(elapsed / fraction)
        return full < resetsAt ? full : nil
    }

    /// "Bu hızla yakında dolacak" uyarısı verilmeli mi? Dolma anı `lead` saniyeden yakınsa ve bu pencere için
    /// (sıfırlanma anıyla tanınır) daha önce uyarılmadıysa dolma anını döndürür.
    static func runOutAlert(fraction: Double, resetsAt: Date?, length: TimeInterval?, alreadyFor: Double?,
                            lead: TimeInterval, now: Date = Date()) -> Date? {
        guard let resetsAt, let length,
              let full = exhaustion(fraction: fraction, resetsAt: resetsAt, length: length, now: now),
              full.timeIntervalSince(now) <= lead else { return nil }
        if let alreadyFor, abs(alreadyFor - resetsAt.timeIntervalSince1970) < 300 { return nil }
        return full
    }

    /// Haftalık pencerenin son iki 5 saatlik diliminin başı: sıfırlanmaya 10 ve 5 saat kala.
    static let weekEndMarks = [10, 5]

    /// Haftalık limit bitmeden hatırlatma: sıfırlanmaya 10 saatten az kaldıysa geçerli işaret (10 ya da 5).
    /// Aynı pencere için (sıfırlanma anıyla tanınır) o işaret ya da daha yakını bildirildiyse nil.
    static func weekEndMark(resetsAt: Date?, sentFor: Double?, sentMark: Int?, now: Date = Date()) -> Int? {
        guard let resetsAt else { return nil }
        let left = resetsAt.timeIntervalSince(now)
        guard left > 0, left <= 10 * 3600 else { return nil }
        let mark = left <= 5 * 3600 ? 5 : 10
        if let sentFor, let sentMark, abs(sentFor - resetsAt.timeIntervalSince1970) < 300, sentMark <= mark { return nil }
        return mark
    }

    /// Pencerenin ne kadarı geçti (0…1): "tempo" işaretinin halkadaki yeri. Kullanım bunun
    /// ilerisindeyse limit sıfırlanmadan dolacak demektir. Sıfırlanma anı ya da uzunluk bilinmiyorsa nil.
    static func pace(resetsAt: Date?, length: TimeInterval?, now: Date = Date()) -> Double? {
        guard let resetsAt, let length, length > 0, now < resetsAt else { return nil }
        let elapsed = length - resetsAt.timeIntervalSince(now)
        guard elapsed >= 0 else { return nil }
        return min(elapsed / length, 1)
    }
}
