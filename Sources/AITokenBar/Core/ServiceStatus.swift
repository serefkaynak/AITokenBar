import Foundation

/// Bir sağlayıcının durum sayfasında bildirilen aktif sorun.
struct ServiceIssue: Equatable, Identifiable {
    let service: String
    let detail: String
    var id: String { service }
}

/// Claude ve OpenAI'ın herkese açık durum sayfalarını (Statuspage biçimi) sorar.
/// Kimlik bilgisi gönderilmez. Sayfaya ulaşılamazsa "sorun yok" sayılır.
enum ServiceStatus {
    static let enabledKey = "status.enabled"
    static let interval: TimeInterval = 600

    private static let claude = URL(string: "https://status.claude.com/api/v2/status.json")!
    private static let openAI = URL(string: "https://status.openai.com/api/v2/status.json")!

    /// Her şey yolundaysa nil, değilse durum sayfasının açıklaması (İngilizce gelir).
    static func parse(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = root["status"] as? [String: Any],
              let indicator = status["indicator"] as? String, indicator != "none" else { return nil }
        return (status["description"] as? String) ?? indicator
    }

    static func fetch(claude wantsClaude: Bool, openAI wantsOpenAI: Bool) async -> [ServiceIssue] {
        async let c = wantsClaude ? issue("Claude", claude) : nil
        async let o = wantsOpenAI ? issue("OpenAI", openAI) : nil
        return [await c, await o].compactMap { $0 }
    }

    private static func issue(_ name: String, _ url: URL) async -> ServiceIssue? {
        guard let data = try? await HTTP.get(url, headers: ["Accept": "application/json"]),
              let detail = parse(data) else { return nil }
        return ServiceIssue(service: name, detail: detail)
    }
}
