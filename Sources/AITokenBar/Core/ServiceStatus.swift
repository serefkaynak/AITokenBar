import Foundation

/// Bir sağlayıcının durum sayfasında bildirilen aktif sorun.
struct ServiceIssue: Equatable, Identifiable {
    let service: String
    let detail: String
    var id: String { service }
}

/// Claude ve OpenAI'ın herkese açık durum sayfalarını (Statuspage biçimi) sorar.
/// Kimlik bilgisi gönderilmez. Sorgu kendi aralığıyla yapılır (Ayarlar → Genel), veri yenilemesinden bağımsızdır.
enum ServiceStatus {
    static let enabledKey = "status.enabled"
    /// Ayarlar → Genel → "Durum kontrol aralığı": durum sayfaları kaç dakikada bir sorulsun.
    static let minutesKey = "status.minutes"
    static let defaultMinutes = 5
    /// Ayarlar'da seçilebilen aralıklar (dakika).
    static let choices = [1, 2, 5, 10, 15, 30]

    /// Kayıtlı değer seçeneklerden biri değilse (hiç yazılmamış, elle bozulmuş) varsayılan kullanılır.
    static func minutes(_ stored: Int) -> Int { choices.contains(stored) ? stored : defaultMinutes }

    /// Seçili sorgu aralığı, saniye.
    static var interval: TimeInterval { TimeInterval(minutes(UserDefaults.standard.integer(forKey: minutesKey)) * 60) }

    /// Durum sayfası bildirilen servisler, gösterim sırasıyla.
    static let services = ["Claude", "OpenAI"]
    private static let pages: [String: URL] = [
        "Claude": URL(string: "https://status.claude.com/api/v2/summary.json")!,
        "OpenAI": URL(string: "https://status.openai.com/api/v2/summary.json")!,
    ]

    /// Bir durum sayfasından alınan yanıt.
    enum Answer: Equatable {
        case fine
        case issue(String)
        /// Sayfaya ulaşılamadı ya da yanıt anlaşılamadı: durum bilinmiyor.
        case unreachable
    }

    static func answer(_ data: Data) -> Answer {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = root["status"] as? [String: Any],
              let indicator = status["indicator"] as? String else { return .unreachable }
        return indicator == "none" ? .fine : .issue((status["description"] as? String) ?? indicator)
    }

    /// Her şey yolundaysa (ya da yanıt anlaşılamadıysa) nil, değilse durum sayfasının açıklaması (İngilizce gelir).
    static func parse(_ data: Data) -> String? {
        if case .issue(let detail) = answer(data) { return detail }
        return nil
    }

    /// İstenen servislerin yanıtları; sorulmayan servis sözlükte yer almaz.
    static func fetch(claude wantsClaude: Bool, openAI wantsOpenAI: Bool) async -> [String: Answer] {
        async let c = wantsClaude ? ask("Claude") : nil
        async let o = wantsOpenAI ? ask("OpenAI") : nil
        var out: [String: Answer] = [:]
        if let a = await c { out["Claude"] = a }
        if let a = await o { out["OpenAI"] = a }
        return out
    }

    private static func ask(_ name: String) async -> Answer {
        guard let url = pages[name], let data = try? await HTTP.get(url, headers: ["Accept": "application/json"]) else { return .unreachable }
        return summary(data, relevant: relevant[name] ?? [])
    }

    /// Bu uygulamanın izlediği araçları ilgilendiren bileşenler (adında bu parçalardan biri geçenler).
    /// Başka bir bileşendeki sorun (ör. claude.ai'de iOS girişi) rozeti yakmaz.
    static let relevant: [String: [String]] = [
        "Claude": ["Claude Code", "Claude API"],
        "OpenAI": ["Codex", "Responses", "Chat Completions"],
    ]

    /// Durum özetini (summary.json) okur: ilgili bileşenlerden biri çalışır durumda değilse sorun vardır.
    /// Açıklama, o bileşeni etkileyen açık olayın başlığıdır; olay yoksa bileşenin adı ve durumu.
    static func summary(_ data: Data, relevant: [String]) -> Answer {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let components = root["components"] as? [[String: Any]] else { return .unreachable }
        func matters(_ c: [String: Any]) -> Bool {
            guard let name = c["name"] as? String else { return false }
            return relevant.contains { name.localizedCaseInsensitiveContains($0) }
        }
        let broken = components.filter { matters($0) && ($0["status"] as? String ?? "operational") != "operational" }
        guard let first = broken.first, let name = first["name"] as? String else { return .fine }
        let incidents = root["incidents"] as? [[String: Any]] ?? []
        let title = incidents.first { incident in
            (incident["components"] as? [[String: Any]] ?? []).contains(where: matters)
        }.flatMap { $0["name"] as? String }
        let state = (first["status"] as? String ?? "").replacingOccurrences(of: "_", with: " ")
        return .issue(title ?? "\(name) (\(state))")
    }

    /// Bildirilecek değişiklikler: daha önce bildirilmemiş sorunlar ve artık olmayan (bildirilmiş) sorunların servisi.
    static func changes(notified: [String], now issues: [ServiceIssue]) -> (started: [ServiceIssue], ended: [String]) {
        let current = Set(issues.map(\.service))
        return (issues.filter { !notified.contains($0.service) }, notified.filter { !current.contains($0) })
    }

    /// Ulaşılamayan bir servisin son bilinen sorunu ne kadar geçerli sayılır: üç sorgu aralığı, en az 15 dakika
    /// (verinin "bayat" sayılma kuralıyla aynı).
    static func keep(interval: TimeInterval) -> TimeInterval { max(900, interval * 3) }

    /// Yeni yanıtları bilinen sorunlarla birleştirir. Sorulmayan servis listeden düşer. Ulaşılamayan servisin
    /// bilinen sorunu korunur (anlık bir ağ kesintisi rozeti söndürüp yeniden yakmasın); ama o servisten en son
    /// `keep` saniyeden önce yanıt alındıysa durumu artık bilinmiyor sayılır ve sorun listeden düşer.
    static func merge(known: [ServiceIssue], answers: [String: Answer], lastAnswer: [String: Date], now: Date, keep: TimeInterval) -> [ServiceIssue] {
        services.compactMap { name in
            switch answers[name] {
            case nil, .fine?:
                return nil
            case .issue(let detail)?:
                return ServiceIssue(service: name, detail: detail)
            case .unreachable?:
                guard let old = known.first(where: { $0.service == name }),
                      let at = lastAnswer[name], now.timeIntervalSince(at) <= keep else { return nil }
                return old
            }
        }
    }
}
