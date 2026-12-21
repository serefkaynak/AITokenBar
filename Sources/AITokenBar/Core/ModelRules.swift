import Foundation

/// Claude Code'un modelini ve eforunu limit doluluğuna göre seçen kural tablosu.
/// Örnek: %0'dan itibaren fable · high, %60'tan itibaren opus · low.
///
/// Claude Code model ve eforu yalnızca oturum başlarken okur; bu yüzden iki ayrı yol var:
///  - yeni oturumlar: `~/.claude/settings.json` içindeki `model` ve `effortLevel` yazılır;
///  - açık oturumlar: isteğe bağlı bir UserPromptSubmit hook'u, bir sonraki mesajda
///    "/model … ve /effort … yaz" hatırlatmasını oturumun içinde gösterir.
struct ModelRule: Codable, Identifiable, Equatable {
    var id = UUID()
    /// Bu yüzdeden itibaren geçerli (0…100).
    var threshold: Int
    var model: String
    var effort: String
}

enum ModelRules {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let enabledKey = "modelRules.enabled"
    static let rulesKey = "modelRules.rules"
    static let metricKey = "modelRules.metric"       // "five" | "week"
    static let remindKey = "modelRules.remind"
    static let appliedKey = "modelRules.applied"     // son yazılan "model/effort"

    static let models = ["fable", "opus", "sonnet", "haiku"]
    static let efforts = ["low", "medium", "high", "xhigh"]
    /// `modelSettings` anahtarları tam model adıyla tutulur.
    static let canonical = ["fable": "claude-fable-5-2", "opus": "claude-opus-5-6", "sonnet": "claude-sonnet-5-6", "haiku": "claude-haiku-5-5"]
    /// Model başına effort ayarı eski sürüm adıyla da durabilir; kural onları da günceller.
    static let older = ["opus": ["claude-opus-5-5"], "sonnet": ["claude-sonnet-5-5"]]
    static let defaults = [ModelRule(threshold: 0, model: "fable", effort: "high"), ModelRule(threshold: 60, model: "opus", effort: "low")]

    static var settingsURL: URL {
        let base = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        return base.appendingPathComponent("settings.json")
    }
    static var stateURL: URL { AppFiles.directory.appendingPathComponent("model-rule.json") }
    static var sessionsURL: URL { AppFiles.directory.appendingPathComponent("model-rule-sessions.json") }

    // MARK: Kurallar

    static func load() -> [ModelRule] {
        guard let data = UserDefaults.standard.data(forKey: rulesKey),
              let rules = try? JSONDecoder().decode([ModelRule].self, from: data), !rules.isEmpty else { return defaults }
        return rules
    }

    static func save(_ rules: [ModelRule]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(rules), forKey: rulesKey)
    }

    /// Verilen dolulukta geçerli kural: eşiği aşılmış olanların en yükseği.
    static func pick(_ rules: [ModelRule], percent: Double) -> ModelRule? {
        rules.filter { Double($0.threshold) <= percent }.max { $0.threshold < $1.threshold }
    }

    // MARK: settings.json

    /// Ayar dosyasına kuralı işler; değişiklik gerekmiyorsa nil döner. Diğer anahtarlara dokunmaz.
    /// Dosyada o model için `modelSettings` kaydı varsa oradaki efor da güncellenir (yoksa eklenmez).
    static func applying(_ rule: ModelRule, to data: Data?) throws -> Data? {
        var root: [String: Any] = [:]
        if let data, !data.isEmpty {
            guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw Failure(message: "settings.json bir JSON nesnesi değil")
            }
            root = parsed
        }
        var changed = false
        if root["model"] as? String != rule.model { root["model"] = rule.model; changed = true }
        if root["effortLevel"] as? String != rule.effort { root["effortLevel"] = rule.effort; changed = true }
        if var perModel = root["modelSettings"] as? [String: Any] {
            for key in ([rule.model, canonical[rule.model]].compactMap({ $0 }) + (older[rule.model] ?? [])) {
                if var entry = perModel[key] as? [String: Any], entry["effortLevel"] as? String != rule.effort {
                    entry["effortLevel"] = rule.effort
                    perModel[key] = entry
                    changed = true
                }
            }
            root["modelSettings"] = perModel
        }
        return changed ? try serialize(root) : nil
    }

    // MARK: Hook kurulumu

    /// Hook komutu: uygulamanın kendisi `--model-hook` ile çağrılır.
    static func hookCommand(executable: String) -> String { "\"\(executable)\" --model-hook" }
    private static func isOurs(_ command: String?) -> Bool { command?.hasSuffix("--model-hook") ?? false }

    /// UserPromptSubmit hook'unu ekler (`install`) ya da kaldırır; değişiklik yoksa nil. Başkasının hook'larına dokunmaz.
    static func settingHook(install: Bool, executable: String, in data: Data?) throws -> Data? {
        var root: [String: Any] = [:]
        if let data, !data.isEmpty {
            guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw Failure(message: "settings.json bir JSON nesnesi değil")
            }
            root = parsed
        }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        let before = hooks["UserPromptSubmit"] as? [[String: Any]] ?? []
        // Bizim girdimizi çıkar; içinde başka komut da olan gruplarda yalnızca bizimki silinir.
        var groups: [[String: Any]] = before.compactMap { group in
            guard let list = group["hooks"] as? [[String: Any]] else { return group }
            let kept = list.filter { !isOurs($0["command"] as? String) }
            if kept.count == list.count { return group }
            if kept.isEmpty { return nil }
            var g = group; g["hooks"] = kept; return g
        }
        if install { groups.append(["hooks": [["type": "command", "command": hookCommand(executable: executable)]]]) }
        if (groups as NSArray).isEqual(before as NSArray) { return nil }
        if groups.isEmpty { hooks.removeValue(forKey: "UserPromptSubmit") } else { hooks["UserPromptSubmit"] = groups }
        if hooks.isEmpty { root.removeValue(forKey: "hooks") } else { root["hooks"] = hooks }
        return try serialize(root)
    }

    static func serialize(_ root: [String: Any]) throws -> Data {
        var out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        out.append(0x0A)
        return out
    }

    /// Dosyayı okuyup dönüştürür ve değiştiyse yazar; ilk değişiklikten önce bir kez yedek alır.
    @discardableResult
    static func rewrite(_ url: URL = settingsURL, _ transform: (Data?) throws -> Data?) throws -> Bool {
        let fm = FileManager.default
        let old = fm.contents(atPath: url.path)
        guard let new = try transform(old) else { return false }
        if let old {
            let backup = url.deletingLastPathComponent().appendingPathComponent("settings.json.aitokenbar-backup")
            if !fm.fileExists(atPath: backup.path) { try old.write(to: backup) }
        } else {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try new.write(to: url, options: .atomic)
        return true
    }

    // MARK: Açık oturumlara hatırlatma (hook)

    /// Uygulamanın hook'a bıraktığı durum.
    struct State: Codable, Equatable {
        var model: String
        var effort: String
        var percent: Int
        /// Kuralın en son değiştiği an (saniye).
        var changed: Double
    }

    /// Hook'un vereceği yanıt. Oturum kural değişmeden önce başladıysa ve bu değişiklik için henüz
    /// hatırlatılmadıysa bir kez mesaj döner; `sessions` oturum başına (ilk görülme, son hatırlatma) tutar.
    static func hookReply(sessionID: String, state: State?, sessions: inout [String: [Double]], now: Double) -> String? {
        let seen = sessions[sessionID]
        guard let state else { if seen == nil { sessions[sessionID] = [now, 0] }; return nil }
        guard let seen, seen.count == 2 else {
            // İlk mesaj: oturum şimdi başladı, ayarı zaten güncel haliyle okudu.
            sessions[sessionID] = [now, state.changed]
            return nil
        }
        guard state.changed > seen[0], state.changed > seen[1] else { return nil }
        sessions[sessionID] = [seen[0], state.changed]
        let text = "AI Token Bar: limit \(state.percent)% → \(state.model) · \(state.effort). To switch this session type /model \(state.model) and then /effort \(state.effort). New sessions already start with it."
        let reply: [String: Any] = ["systemMessage": text]
        return (try? JSONSerialization.data(withJSONObject: reply, options: [.withoutEscapingSlashes])).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// `AITokenBar --model-hook`: Claude Code her mesajda çağırır. Hiçbir koşulda mesajı engellemez.
    static func runHook() {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard UserDefaults.standard.bool(forKey: enabledKey), UserDefaults.standard.bool(forKey: remindKey),
              let json = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
              let session = json["session_id"] as? String else { return }
        let state = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        var sessions = (try? Data(contentsOf: sessionsURL)).flatMap { try? JSONDecoder().decode([String: [Double]].self, from: $0) } ?? [:]
        let now = Date().timeIntervalSince1970
        let reply = hookReply(sessionID: session, state: state, sessions: &sessions, now: now)
        // Bir haftadan eski oturum kayıtlarını at.
        sessions = sessions.filter { now - ($0.value.first ?? 0) < 7 * 86400 }
        try? FileManager.default.createDirectory(at: AppFiles.directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(sessions).write(to: sessionsURL, options: .atomic)
        if let reply { print(reply) }
    }

    // MARK: Uygulama tarafı

    /// Kurallar açıkken hook'u kurar, kapalıyken kaldırır.
    static func syncHook() throws {
        let d = UserDefaults.standard
        let want = d.bool(forKey: enabledKey) && d.bool(forKey: remindKey)
        guard let exe = Bundle.main.executablePath else { return }
        try rewrite { try settingHook(install: want, executable: exe, in: $0) }
    }

    /// Yenilemeden sonra çağrılır: geçerli kuralı ayar dosyasına yazar. Değiştiyse yazılan kural döner.
    @discardableResult
    static func evaluate(percent: Double, now: Date = Date()) throws -> ModelRule? {
        let d = UserDefaults.standard
        guard d.bool(forKey: enabledKey), let rule = pick(load(), percent: percent) else { return nil }
        let tag = "\(rule.model)/\(rule.effort)"
        let ruleChanged = d.string(forKey: appliedKey) != tag
        try rewrite { try applying(rule, to: $0) }
        guard ruleChanged else { return nil }
        d.set(tag, forKey: appliedKey)
        let state = State(model: rule.model, effort: rule.effort, percent: Int(percent.rounded()), changed: now.timeIntervalSince1970)
        try FileManager.default.createDirectory(at: AppFiles.directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
        return rule
    }
}
