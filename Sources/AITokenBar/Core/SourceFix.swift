import AppKit
import SwiftUI
import Foundation

/// Bir kaynak veri veremediğinde kullanıcıyı çözüme götüren tek adım:
/// aracı Terminal'de açmak, uygulamayı açmak ya da anahtar sayfasına gitmek.
enum SourceFix: Equatable {
    /// Komut satırı aracını Terminal'de açar; kurulu değilse orada sorar ve onay verilirse kurup açar.
    /// `package`: npm paketi. `brew`: npm yoksa kullanılabilecek Homebrew komutu (varsa).
    /// `package` yoksa araç npm ile kurulmaz (ör. Ollama). `launch`: araç kuruluyken çalıştırılacak komut (varsayılan: `command`).
    case terminal(tool: String, command: String, package: String?, brew: String? = nil, launch: String? = nil)
    /// Uygulamayı açar; kurulu değilse web sayfasına gider.
    case app(name: String, fallback: String)
    /// Tarayıcıda sayfa açar (API anahtarı, hesap ayarı).
    case url(title: String, address: String)

    static func fix(for id: ProviderID) -> SourceFix {
        switch id {
        case .claudeCode:
            return .terminal(tool: "Claude Code", command: "claude", package: "@anthropic-ai/claude-code")
        case .codex, .chatgpt:
            return .terminal(tool: "Codex", command: "codex", package: "@openai/codex")
        case .gemini:
            return .terminal(tool: "Gemini CLI", command: "gemini", package: "@google/gemini-cli", brew: "brew install gemini-cli")
        case .qwen:
            return .terminal(tool: "Qwen Code", command: "qwen", package: "@qwen-code/qwen-code")
        case .opencode:
            return .terminal(tool: "OpenCode", command: "opencode", package: "opencode-ai")
        case .cursor:
            return .app(name: "Cursor", fallback: "https://cursor.com")
        case .copilot:
            return .url(title: L("Copilot ayarlarını aç", "Open Copilot settings", es: "Abrir ajustes de Copilot", fr: "Ouvrir les réglages Copilot", de: "Copilot-Einstellungen öffnen", zh: "打开 Copilot 设置"),
                        address: "https://github.com/settings/copilot")
        case .anthropic:
            return .url(title: Self.keyPage, address: "https://console.anthropic.com/settings/admin-keys")
        case .openai:
            return .url(title: Self.keyPage, address: "https://platform.openai.com/settings/organization/admin-keys")
        case .deepseek:
            return .url(title: Self.keyPage, address: "https://platform.deepseek.com/api_keys")
        case .openrouter:
            return .url(title: Self.keyPage, address: "https://openrouter.ai/settings/keys")
        case .ollama:
            return .terminal(tool: "Ollama", command: "ollama", package: nil, brew: "brew install ollama", launch: "ollama serve")
        }
    }

    private static var keyPage: String {
        L("Anahtar sayfasını aç", "Open the key page", es: "Abrir la página de claves", fr: "Ouvrir la page des clés", de: "Schlüsselseite öffnen", zh: "打开密钥页面")
    }

    /// Düğmenin adı / ipucu.
    var label: String {
        switch self {
        case .terminal(let tool, _, _, _, _):
            return L("\(tool) aracını Terminal'de aç ya da kur", "Open or install \(tool) in Terminal", es: "Abrir o instalar \(tool) en Terminal", fr: "Ouvrir ou installer \(tool) dans Terminal", de: "\(tool) im Terminal öffnen oder installieren", zh: "在终端中打开或安装 \(tool)")
        case .app(let name, _):
            return L("\(name) uygulamasını aç", "Open \(name)", es: "Abrir \(name)", fr: "Ouvrir \(name)", de: "\(name) öffnen", zh: "打开 \(name)")
        case .url(let title, _):
            return title
        }
    }

    /// Terminal'de çalışacak betik. Kullanıcının kendi kabuğuyla açılır ki PATH'i (nvm, Homebrew…) geçerli olsun.
    /// Araç kuruluysa onu başlatır. Değilse kurulum komutunu gösterir ve sorar; yalnızca "e"/"y" yanıtıyla kurar,
    /// kurulum bitince aracı açar.
    static func script(tool: String, command: String, package: String?, brew: String? = nil, launch: String? = nil) -> String {
        let note = L("AI Token Bar, \(tool) ile bir oturum yaptıktan sonra kullanımı kendiliğinden görür.",
                     "AI Token Bar picks up the usage on its own once you have run a session in \(tool).",
                     es: "AI Token Bar verá el uso automáticamente cuando hayas usado \(tool).",
                     fr: "AI Token Bar verra l'utilisation automatiquement après une session dans \(tool).",
                     de: "AI Token Bar erkennt die Nutzung von selbst, sobald du \(tool) benutzt hast.",
                     zh: "在 \(tool) 中完成一次会话后，AI Token Bar 会自动读取用量。")
        let missing = L("\(tool) bu Mac'te kurulu değil. Kurulum komutu:", "\(tool) is not installed on this Mac. Install command:",
                        es: "\(tool) no está instalado en este Mac. Comando de instalación:", fr: "\(tool) n'est pas installé sur ce Mac. Commande d'installation :",
                        de: "\(tool) ist auf diesem Mac nicht installiert. Installationsbefehl:", zh: "这台 Mac 上未安装 \(tool)。安装命令：")
        let ask = L("Şimdi kurulsun mu? [e/h] ", "Install it now? [y/n] ", es: "¿Instalar ahora? [y/n] ", fr: "L'installer maintenant ? [y/n] ", de: "Jetzt installieren? [y/n] ", zh: "现在安装吗？[y/n] ")
        let skipped = L("Kurulmadı. İstediğinde yukarıdaki komutu kendin çalıştırabilirsin.", "Not installed. You can run the command above yourself whenever you like.",
                        es: "No se instaló. Puedes ejecutar el comando de arriba cuando quieras.", fr: "Non installé. Vous pouvez lancer la commande ci-dessus quand vous voulez.",
                        de: "Nicht installiert. Du kannst den Befehl oben jederzeit selbst ausführen.", zh: "未安装。你可以随时自行运行上面的命令。")
        let failed = L("Kurulum tamamlanamadı; yukarıdaki hataya bak.", "The installation did not complete; see the error above.",
                       es: "La instalación no se completó; revisa el error de arriba.", fr: "L'installation n'a pas abouti ; voir l'erreur ci-dessus.",
                       de: "Die Installation wurde nicht abgeschlossen; siehe Fehler oben.", zh: "安装未完成；请查看上面的错误。")
        let noNode = L("Kurmak için Node.js 20 ya da üstü gerekiyor: https://nodejs.org — kurduktan sonra bu düğmeye yeniden bas.",
                       "Installing it needs Node.js 20 or later: https://nodejs.org — after installing, press this button again.",
                       es: "Para instalarlo hace falta Node.js 20 o posterior: https://nodejs.org — después, pulsa este botón otra vez.",
                       fr: "L'installation nécessite Node.js 20 ou plus : https://nodejs.org — ensuite, appuyez de nouveau sur ce bouton.",
                       de: "Für die Installation wird Node.js 20 oder neuer benötigt: https://nodejs.org — danach diese Taste erneut drücken.",
                       zh: "安装需要 Node.js 20 或更高版本：https://nodejs.org — 安装后请再次点击此按钮。")
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let start = launch ?? command
        // Kurucu seçimi: npm paketi varsa npm, yoksa (ya da npm yoksa) Homebrew.
        var choose: [String] = []
        if let package { choose.append("if command -v npm >/dev/null 2>&1; then\n  installer=\(q("npm install -g \(package)"))") }
        if let brew { choose.append("\(choose.isEmpty ? "if" : "elif") command -v brew >/dev/null 2>&1; then\n  installer=\(q(brew))") }
        let chooser = choose.isEmpty ? "" : choose.joined(separator: "\n") + "\nfi"
        let unavailable = package != nil ? noNode : L("Kurmak için: https://ollama.com/download", "To install: https://ollama.com/download", es: "Para instalar: https://ollama.com/download", fr: "Pour installer : https://ollama.com/download", de: "Zum Installieren: https://ollama.com/download", zh: "安装地址：https://ollama.com/download")
        return """
        #!/bin/zsh -il
        cd ~
        echo \(q(note))
        echo
        if command -v \(command) >/dev/null 2>&1; then
          exec \(start)
        fi
        installer=""
        \(chooser)
        if [[ -z "$installer" ]]; then
          echo \(q(unavailable))
          exec zsh -il
        fi
        echo \(q(missing))
        echo
        echo "  $installer"
        echo
        printf '%s' \(q(ask))
        read -r reply
        if [[ "$reply" == [eEyY]* ]]; then
          if eval "$installer" && rehash && command -v \(command) >/dev/null 2>&1; then
            exec \(start)
          fi
          echo \(q(failed))
        else
          echo \(q(skipped))
        fi
        exec zsh -il

        """
    }

    /// Çözüm adımını uygular.
    @MainActor func run() {
        switch self {
        case .terminal(let tool, let command, let package, let brew, let launch):
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("AITokenBar-\(command).command")
            do {
                try Self.script(tool: tool, command: command, package: package, brew: brew, launch: launch).write(to: file, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
                NSWorkspace.shared.open(file)
            } catch {
                NSSound.beep()
            }
        case .app(let name, let fallback):
            let found = ["/Applications/\(name).app", NSHomeDirectory() + "/Applications/\(name).app"].first { FileManager.default.fileExists(atPath: $0) }
            if let found {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: found), configuration: .init())
            } else if let url = URL(string: fallback) {
                NSWorkspace.shared.open(url)
            }
        case .url(_, let address):
            if let url = URL(string: address) { NSWorkspace.shared.open(url) }
        }
    }
}

/// Ünlem düğmesi: kaynağın sorununu çözecek adımı açar, ardından veriyi birkaç kez yeniden dener.
struct FixButton: View {
    @EnvironmentObject var store: UsageStore
    let id: ProviderID
    /// Açılır pencerede anahtar isteyen kaynak için önce Ayarlar açılır (anahtar oraya girilir).
    var opensSettings = false
    var showsLabel = false

    var body: some View {
        let fix = SourceFix.fix(for: id)
        let toSettings = opensSettings && id.needsSecret
        let title = toSettings ? L("Ayarlar'ı aç", "Open Settings", es: "Abrir Ajustes", fr: "Ouvrir les réglages", de: "Einstellungen öffnen", zh: "打开设置") : fix.label
        Button {
            if toSettings {
                SettingsWindowController.shared.show(store: store)
            } else {
                fix.run()
                store.retrySoon(until: id)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                if showsLabel { Text(title) }
            }
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}
