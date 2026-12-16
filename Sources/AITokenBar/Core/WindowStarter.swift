import Foundation

/// 5 saatlik pencere bittiğinde yenisini başlatmak için Claude Code'a kısa bir mesaj gönderir.
/// Pencere ilk mesajla başladığından, bu sayaç erkenden işlemeye başlar.
/// Mesaj kullanıcının kendi `claude` komutuyla (kendi oturumuyla) gider; uygulama belirtece dokunmaz.
enum WindowStarter {
    static let enabledKey = "autoStart.enabled"
    static let messageKey = "autoStart.message"
    static let lastSentKey = "autoStart.lastSent"
    static let defaultMessage = "merhaba"
    /// Art arda denemeler arasındaki en kısa süre (hata döngüsüne karşı).
    static let minInterval: TimeInterval = 15 * 60

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Menü çubuğu uygulamasının PATH'i dardır; yaygın kurulum yerlerine doğrudan bak.
    static func claudePath() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
                "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// `claude -p <mesaj>` çalıştırır. Mesaj ayrı bir argüman olarak geçer, kabuk komutuna gömülmez.
    static func send(_ message: String) async throws {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AITokenBar-ping", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let p = Process()
        var env = ProcessInfo.processInfo.environment
        env["AITB_MESSAGE"] = text.isEmpty ? defaultMessage : text
        // En ucuz model yeterli: amaç yalnızca pencereyi başlatmak.
        if let claude = claudePath() {
            p.executableURL = URL(fileURLWithPath: claude)
            p.arguments = ["-p", env["AITB_MESSAGE"]!, "--model", "haiku"]
            let extra = "\((claude as NSString).deletingLastPathComponent):/opt/homebrew/bin:/usr/local/bin"
            env["PATH"] = extra + ":" + (env["PATH"] ?? "/usr/bin:/bin")
        } else {
            // Bilinen yerlerde yoksa kullanıcının kabuğuna sor (PATH .zshrc'de tanımlı olabilir).
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-lic", #"exec claude -p "$AITB_MESSAGE" --model haiku"#]
        }
        p.environment = env
        p.currentDirectoryURL = dir
        p.standardInput = FileHandle.nullDevice
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out

        let status: Int32 = try await withCheckedThrowingContinuation { cont in
            p.terminationHandler = { cont.resume(returning: $0.terminationStatus) }
            do { try p.run() } catch { cont.resume(throwing: error); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + 120) { if p.isRunning { p.terminate() } }
        }
        guard status == 0 else {
            let data = (try? out.fileHandleForReading.readToEnd()) ?? nil
            let tail = String(data: data ?? Data(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines).suffix(160) ?? ""
            throw Failure(message: status == 127 ? L("claude komutu bulunamadı.", "claude command not found.", es: "No se encontró el comando claude.", fr: "Commande claude introuvable.", de: "Befehl „claude“ nicht gefunden.", zh: "找不到 claude 命令。") : L("claude hata verdi (\(status)). \(tail)", "claude failed (\(status)). \(tail)", es: "claude ha fallado (\(status)). \(tail)", fr: "claude a échoué (\(status)). \(tail)", de: "claude ist fehlgeschlagen (\(status)). \(tail)", zh: "claude 执行失败 (\(status))。\(tail)"))
        }
    }
}
