import Foundation

/// Claude limitlerinin ikinci kaynağı: Claude Code'un durum satırı (statusLine) komutuna verdiği `rate_limits` verisi.
///
/// Claude Code her yanıttan sonra durum satırı komutunu çalıştırır ve ona bir JSON verir; abonelerde içinde
/// `rate_limits.five_hour` ve `rate_limits.seven_day` (`used_percentage`, `resets_at`) bulunur
/// (https://code.claude.com/docs/en/statusline). Köprü kurulunca komut olarak uygulamanın kendisi
/// (`AITokenBar --statusline`) çağrılır: veriyi küçük bir dosyaya yazar, kullanıcının önceki durum satırı
/// komutunu (varsa) aynen çalıştırır ve istenirse limitleri satıra ekler.
/// Bu yolda Keychain'e ve oturum belirtecine dokunulmaz, ağ isteği yapılmaz.
enum StatusBridge {
    static let sourceKey = "planLimits.source"
    static let sourceQuery = "query"
    static let sourceStatusLine = "statusline"
    static let showInLineKey = "statusline.showLimits"

    /// Claude limitleri köprüden mi okunuyor? (Ayarlar → Kaynaklar → "Limit kaynağı")
    static var isSelected: Bool { UserDefaults.standard.string(forKey: sourceKey) == sourceStatusLine }

    struct Window: Codable, Equatable {
        /// 0…100 (limit aşılırsa üstü).
        var used: Double
        /// Sıfırlanma anı (Unix saniyesi).
        var resetsAt: Double
    }

    struct Snapshot: Codable, Equatable {
        var fiveHour: Window?
        var week: Window?
        /// Verinin Claude Code'dan en son geldiği an (Unix saniyesi).
        var updated: Double
    }

    static var snapshotURL: URL { AppFiles.directory.appendingPathComponent("statusline.json") }
    static var previousURL: URL { AppFiles.directory.appendingPathComponent("statusline-previous.json") }

    // MARK: Veri

    /// Sıfırlanma anları birbirine bu kadar yakınsa aynı pencere sayılır.
    private static let sameWindow: Double = 300
    /// Eski değer bu kadar tazeyken aynı pencere için daha düşük gelen değer yok sayılır: yan yana açık
    /// oturumların her biri kendi son yanıtındaki (biraz eski) yüzdeyi bildirir; sayı ileri geri oynamasın.
    private static let settle: Double = 600

    static func window(_ any: Any?) -> Window? {
        guard let d = any as? [String: Any],
              let used = (d["used_percentage"] as? NSNumber)?.doubleValue,
              let reset = (d["resets_at"] as? NSNumber)?.doubleValue else { return nil }
        return Window(used: used, resetsAt: reset)
    }

    /// Durum satırı girdisini eldeki kayıtla birleştirir. Girdide limit verisi yoksa nil (eldeki kalır):
    /// veri yalnızca abonelerde ve oturumun ilk yanıtından sonra gelir.
    static func merged(_ old: Snapshot?, input: [String: Any], now: Double) -> Snapshot? {
        guard let limits = input["rate_limits"] as? [String: Any] else { return nil }
        let five = window(limits["five_hour"]), week = window(limits["seven_day"])
        guard five != nil || week != nil else { return nil }
        let recent = old.map { now - $0.updated < settle } ?? false
        func pick(_ o: Window?, _ n: Window?) -> Window? {
            guard let n else { return o }
            guard let o, recent else { return n }
            if abs(n.resetsAt - o.resetsAt) < sameWindow { return Window(used: max(o.used, n.used), resetsAt: n.resetsAt) }
            return n.resetsAt > o.resetsAt ? n : o
        }
        return Snapshot(fiveHour: pick(old?.fiveHour, five), week: pick(old?.week, week), updated: now)
    }

    /// Kaydı limit görünümüne çevirir. Sıfırlanma anı geçmiş pencere bitmiştir: %0, bitiş saati yok.
    static func planUsage(_ s: Snapshot, now: Date = Date()) -> PlanUsage {
        func window(_ w: Window?) -> PlanUsage.Window {
            guard let w, w.resetsAt > now.timeIntervalSince1970 else { return .init(fraction: 0, resetsAt: nil) }
            return .init(fraction: w.used / 100, resetsAt: Date(timeIntervalSince1970: w.resetsAt))
        }
        return PlanUsage(fiveHour: window(s.fiveHour), week: window(s.week))
    }

    static func readSnapshot(from url: URL? = nil) -> Snapshot? {
        (try? Data(contentsOf: url ?? snapshotURL)).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
    }

    static func writeSnapshot(_ s: Snapshot, to url: URL? = nil) {
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: url ?? snapshotURL, options: .atomic) }
    }

    // MARK: Durum satırı komutu

    /// Claude Code'un durum satırına eklenecek kısa metin: "5 Hours 42% · Week 63%". Etkin pencere yoksa nil.
    static func line(_ s: Snapshot, now: Double) -> String? {
        var parts: [String] = []
        if let w = s.fiveHour, w.resetsAt > now { parts.append("\(PlanUsage.windowTitle(minutes: 300)) \(Pct.text(w.used / 100))") }
        if let w = s.week, w.resetsAt > now { parts.append("\(PlanUsage.windowTitle(minutes: 10080)) \(Pct.text(w.used / 100))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Kullanıcının önceki komutunun çıktısıyla kendi metnimizi birleştirir: bizimki ilk satırın sonuna eklenir.
    static func compose(previous: String?, ours: String?) -> String {
        let prev = (previous ?? "").trimmingCharacters(in: .newlines)
        guard let ours, !ours.isEmpty else { return prev }
        guard !prev.isEmpty else { return ours }
        var lines = prev.components(separatedBy: "\n")
        lines[0] += "  \(ours)"
        return lines.joined(separator: "\n")
    }

    /// `AITokenBar --statusline`: Claude Code her yanıttan sonra çağırır. Hiçbir koşulda hata vermez;
    /// en kötü durumda boş satır yazar.
    static func run() {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let json = ((try? JSONSerialization.jsonObject(with: input)) as? [String: Any]) ?? [:]
        let now = Date().timeIntervalSince1970
        var snapshot = readSnapshot()
        if let new = merged(snapshot, input: json, now: now) {
            snapshot = new
            writeSnapshot(new)
        }
        let previous = previousCommand().flatMap { runPrevious($0, input: input) }
        let show = UserDefaults.standard.object(forKey: showInLineKey) as? Bool ?? true
        print(compose(previous: previous, ours: show ? snapshot.flatMap { line($0, now: now) } : nil))
    }

    /// Köprü kurulurken yerine geçtiğimiz durum satırı komutu (varsa).
    static func previousCommand(from url: URL? = nil) -> String? {
        guard let data = try? Data(contentsOf: url ?? previousURL),
              let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = entry["command"] as? String, !command.isEmpty else { return nil }
        return command
    }

    /// Önceki komutu aynı girdiyle çalıştırır ve çıktısını döndürür (Claude Code'un yaptığı gibi kabukta).
    static func runPrevious(_ command: String, input: Data, timeout: TimeInterval = 5) -> String? {
        signal(SIGPIPE, SIG_IGN)   // komut girdiyi okumadan çıkarsa yazma hatası bu süreci düşürmesin
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", command]
        let stdin = Pipe(), stdout = Pipe()
        p.standardInput = stdin
        p.standardOutput = stdout
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        DispatchQueue.global().async {
            try? stdin.fileHandleForWriting.write(contentsOf: input)
            try? stdin.fileHandleForWriting.close()
        }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        return String(data: data, encoding: .utf8)
    }

    // MARK: Kurulum (~/.claude/settings.json içindeki statusLine)

    static func command(executable: String) -> String { "\"\(executable)\" --statusline" }

    static func isOurs(_ entry: Any?) -> Bool {
        guard let command = (entry as? [String: Any])?["command"] as? String else { return false }
        return command.hasSuffix("--statusline") && command.contains("AITokenBar")
    }

    /// Kurulumda yerine geçilen kullanıcı girdisine ne olacağı.
    enum Previous: Equatable {
        /// Köprü zaten kuruluydu: saklanan girdi olduğu gibi kalır.
        case keep
        /// Kullanıcının durum satırı yoktu.
        case none
        /// Kullanıcının girdisi (JSON); saklanır, kaldırınca geri konur.
        case entry(Data)
    }

    private static func object(_ data: Data?) throws -> [String: Any] {
        guard let data, !data.isEmpty else { return [:] }
        guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ModelRules.Failure(message: "settings.json bir JSON nesnesi değil")
        }
        return parsed
    }

    /// Köprüyü ayar dosyasına işler. `settings`: yazılacak yeni içerik (değişiklik yoksa nil). Diğer anahtarlara dokunmaz.
    static func installing(executable: String, in data: Data?) throws -> (settings: Data?, previous: Previous) {
        var root = try object(data)
        let current = root["statusLine"] as? [String: Any]
        let ours = command(executable: executable)
        if var entry = current, isOurs(entry) {
            guard entry["command"] as? String != ours else { return (nil, .keep) }
            entry["command"] = ours   // uygulama taşınmış: yalnızca yol güncellenir
            root["statusLine"] = entry
            return (try ModelRules.serialize(root), .keep)
        }
        var entry: [String: Any] = ["type": "command", "command": ours]
        if let padding = current?["padding"] { entry["padding"] = padding }
        root["statusLine"] = entry
        let previous: Previous = try current.map { .entry(try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys, .withoutEscapingSlashes])) } ?? .none
        return (try ModelRules.serialize(root), previous)
    }

    /// Köprüyü kaldırır: saklanan kullanıcı girdisi varsa geri konur, yoksa anahtar silinir.
    /// Durum satırı bizim değilse (kullanıcı sonradan değiştirmişse) dokunulmaz ve nil döner.
    static func removing(in data: Data?, previous: Data?) throws -> Data? {
        var root = try object(data)
        guard isOurs(root["statusLine"]) else { return nil }
        if let previous, let entry = try? JSONSerialization.jsonObject(with: previous) as? [String: Any] {
            root["statusLine"] = entry
        } else {
            root.removeValue(forKey: "statusLine")
        }
        return try ModelRules.serialize(root)
    }

    static func isInstalled(in data: Data?) -> Bool {
        ((try? object(data)).map { isOurs($0["statusLine"]) }) ?? false
    }

    /// Köprü şu an kurulu mu? (Ayar dosyası yalnızca okunur.)
    static var installed: Bool { isInstalled(in: FileManager.default.contents(atPath: ModelRules.settingsURL.path)) }

    /// Köprü komutu uygulamanın yolunu içerir. Yol kalıcı değilse (uygulama disk imajından ya da macOS'in geçici
    /// kopyasından çalışıyorsa, ya da bir uygulama paketi değilse) komut sonradan çalışmaz: kurulmaz, yolu güncellenmez.
    static func isStableLocation(_ executable: String, readOnlyVolume: Bool) -> Bool {
        executable.contains(".app/Contents/MacOS/") && !executable.contains("/AppTranslocation/") && !readOnlyVolume
    }

    static var stableLocation: Bool {
        guard let path = Bundle.main.executablePath else { return false }
        let readOnly = (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? false
        return isStableLocation(path, readOnlyVolume: readOnly)
    }

    /// Köprüyü kurar (ya da uygulama taşındıysa yolunu günceller). İlk değişiklikten önce ayar dosyasının yedeği alınır.
    static func install(settings: URL = ModelRules.settingsURL, previousFile: URL? = nil, executable: String? = Bundle.main.executablePath) throws {
        guard let executable else { return }
        let file = previousFile ?? previousURL
        // Önce yerine geçilen girdiyi sakla; ayar dosyası ondan sonra değişir.
        switch try installing(executable: executable, in: FileManager.default.contents(atPath: settings.path)).previous {
        case .keep: break
        case .none: try? FileManager.default.removeItem(at: file)
        case .entry(let data): try data.write(to: file, options: .atomic)
        }
        try ModelRules.rewrite(settings) { try installing(executable: executable, in: $0).settings }
    }

    static func uninstall(settings: URL = ModelRules.settingsURL, previousFile: URL? = nil) throws {
        let file = previousFile ?? previousURL
        let previous = try? Data(contentsOf: file)
        if try ModelRules.rewrite(settings, { try removing(in: $0, previous: previous) }) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
