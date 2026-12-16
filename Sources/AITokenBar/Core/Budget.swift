import Foundation

/// Kullanıcının kendi koyduğu harcama sınırı (tahmini maliyet üzerinden, dolar).
enum Budget {
    static let dailyKey = "budget.daily"
    static let monthlyKey = "budget.monthly"
    static let thresholds = [80, 100]

    /// Bir dönem (gün ya da ay) için hangi eşiklerin bildirildiği.
    struct State: Codable, Equatable {
        var period = ""
        var notified: [Int] = []
    }

    /// Yeni geçilen eşiği döndürür (birden çok eşik aynı anda geçildiyse yalnızca en yükseği).
    /// Dönem değişince ya da bütçe kapatılınca durum sıfırlanır.
    static func evaluate(spent: Double, budget: Double, period: String, state: inout State) -> Int? {
        guard budget > 0 else { state = State(); return nil }
        if state.period != period { state = State(period: period) }
        let percent = spent / budget * 100
        let crossed = thresholds.filter { percent >= Double($0) && !state.notified.contains($0) }
        guard let highest = crossed.max() else { return nil }
        // Alttaki eşikler de bildirilmiş sayılır.
        state.notified = thresholds.filter { $0 <= highest }
        return highest
    }

    static func dayPeriod(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "d-%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func monthPeriod(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month], from: date)
        return String(format: "m-%04d-%02d", c.year ?? 0, c.month ?? 0)
    }
}
