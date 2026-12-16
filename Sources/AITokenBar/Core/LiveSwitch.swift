import Foundation

/// Deneysel: açık Claude Code oturumlarına `/model` ve `/effort` komutlarını iTerm2 üzerinden yazar.
/// Claude Code çalışan oturumun modelini dışarıdan değiştirtmediği için tek otomatik yol budur.
/// Yanlış yere yazmamak için yalnızca şu koşullarda yazar: sekmede ön planda `claude` çalışıyor,
/// oturum bir iş yapmıyor ve giriş satırı boş. Koşullar sağlanana kadar bekler, süre dolunca vazgeçer.
@MainActor
final class LiveSwitch {
    static let shared = LiveSwitch()
    static let key = "modelRules.live"
    /// Bir kural değişikliği için en çok bu kadar beklenir.
    static let patience: TimeInterval = 30 * 60

    private var pending: Set<String> = []     // "/dev/ttys003"
    private var rule: ModelRule?
    private var deadline = Date.distantPast
    private var timer: Timer?

    // MARK: Saf yardımcılar

    /// `ps -axo tty,stat,comm` çıktısından, ön planda `claude` çalışan terminal aygıtları.
    nonisolated static func claudeTTYs(ps output: String) -> Set<String> {
        var out: Set<String> = []
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, parts[0].hasPrefix("ttys"), parts[1].contains("+") else { continue }
            let name = parts[2].trimmingCharacters(in: .whitespaces).split(separator: "/").last.map(String.init) ?? ""
            if name == "claude" { out.insert("/dev/" + parts[0]) }
        }
        return out
    }

    /// Ekranın son satırlarına bakarak oturumun komut almaya hazır olup olmadığı:
    /// boş bir giriş satırı (yalnızca "❯") görünmeli ve çalışan bir iş olmamalı.
    nonisolated static func isReady(tail: String) -> Bool {
        let lines = tail.split(separator: "\n", omittingEmptySubsequences: false).suffix(12)
        if lines.contains(where: { $0.contains("esc to interrupt") }) { return false }
        return lines.contains { line in
            let t = line.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{00A0}")))
            return t == "❯" || t == ">"
        }
    }

    /// Yalnızca bilinen model ve efor adları yazılır (komut metnine serbest metin girmez).
    nonisolated static func commands(for rule: ModelRule) -> [String]? {
        guard ModelRules.models.contains(rule.model), ModelRules.efforts.contains(rule.effort) else { return nil }
        return ["/model \(rule.model)", "/effort \(rule.effort)"]
    }

    /// iTerm2 oturumlarını listeler: her oturum için aygıt adı ve ekranın son 12 satırı.
    nonisolated static let listScript = """
    if application "iTerm2" is not running then return ""
    set out to ""
    tell application "iTerm2"
      repeat with w in windows
        repeat with t in tabs of w
          repeat with s in sessions of t
            set txt to contents of s
            set n to count of paragraphs of txt
            set a to n - 11
            if a < 1 then set a to 1
            set out to out & (tty of s) & (character id 31)
            repeat with i from a to n
              set out to out & (paragraph i of txt) & linefeed
            end repeat
            set out to out & (character id 30)
          end repeat
        end repeat
      end repeat
    end tell
    return out
    """

    nonisolated static func parseList(_ output: String) -> [String: String] {
        var out: [String: String] = [:]
        for record in output.split(separator: "\u{1E}") {
            let parts = record.split(separator: "\u{1F}", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            out[parts[0].trimmingCharacters(in: .whitespacesAndNewlines)] = String(parts[1])
        }
        return out
    }

    /// Verilen aygıttaki oturuma satırları yazar (her biri Enter ile).
    nonisolated static func sendScript(tty: String, lines: [String]) -> String {
        let writes = lines.map { "tell s to write text \"\($0)\"" }.joined(separator: "\n            delay 1.5\n            ")
        return """
        tell application "iTerm2"
          repeat with w in windows
            repeat with t in tabs of w
              repeat with s in sessions of t
                if (tty of s) is "\(tty)" then
                    \(writes)
                    return "ok"
                end if
              end repeat
            end repeat
          end repeat
        end tell
        return "yok"
        """
    }

    nonisolated private static func run(_ tool: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }

    nonisolated static func currentClaudeTTYs() -> Set<String> {
        claudeTTYs(ps: run("/bin/ps", ["-axo", "tty,stat,comm"]))
    }

    // MARK: Akış

    /// Kural değişti: o an açık olan oturumlar sıraya alınır ve hazır oldukça komut yazılır.
    func schedule(_ rule: ModelRule) {
        guard UserDefaults.standard.bool(forKey: Self.key), Self.commands(for: rule) != nil else { return }
        self.rule = rule
        deadline = Date().addingTimeInterval(Self.patience)
        Task {
            pending = await Task.detached { Self.currentClaudeTTYs() }.value
            tick()
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        }
    }

    func cancel() {
        timer?.invalidate(); timer = nil
        pending = []
    }

    private func tick() {
        guard let rule, let lines = Self.commands(for: rule), !pending.isEmpty, Date() < deadline,
              UserDefaults.standard.bool(forKey: Self.key) else { cancel(); return }
        let waiting = pending
        Task {
            let done = await Task.detached { () -> Set<String> in
                // Kapanmış oturumlar düşer; kalanlardan hazır olanlara yazılır.
                let alive = Self.currentClaudeTTYs()
                var finished = waiting.subtracting(alive)
                let screens = Self.parseList(Self.run("/usr/bin/osascript", ["-e", Self.listScript]))
                for tty in waiting.intersection(alive) {
                    guard let tail = screens[tty], Self.isReady(tail: tail) else { continue }
                    let result = Self.run("/usr/bin/osascript", ["-e", Self.sendScript(tty: tty, lines: lines)])
                    if result.contains("ok") { finished.insert(tty) }
                }
                return finished
            }.value
            pending.subtract(done)
            if pending.isEmpty { cancel() }
        }
    }
}
