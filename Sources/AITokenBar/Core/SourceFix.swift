import AppKit
import SwiftUI
import Foundation

/// Bir kaynak veri veremediğinde kullanıcıyı çözüme götüren tek adım:
/// aracı Terminal'de açmak, uygulamayı açmak ya da anahtar sayfasına gitmek.
enum SourceFix: Equatable {
    /// Komut satırı aracını Terminal'de açar; kurulu değilse nasıl kurulacağını orada yazar.
    case terminal(tool: String, command: String, install: String)
    /// Uygulamayı açar; kurulu değilse web sayfasına gider.
    case app(name: String, fallback: String)
    /// Tarayıcıda sayfa açar (API anahtarı, hesap ayarı).
    case url(title: String, address: String)

    static func fix(for id: ProviderID) -> SourceFix {
        switch id {
        case .claudeCode:
            return .terminal(tool: "Claude Code", command: "claude", install: "npm install -g @anthropic-ai/claude-code")
        case .codex, .chatgpt:
            return .terminal(tool: "Codex", command: "codex", install: "npm install -g @openai/codex")
        case .gemini:
            return .terminal(tool: "Gemini CLI", command: "gemini", install: "npm install -g @google/gemini-cli")
        case .qwen:
            return .terminal(tool: "Qwen Code", command: "qwen", install: "npm install -g @qwen-code/qwen-code")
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
        }
    }

    private static var keyPage: String {
        L("Anahtar sayfasını aç", "Open the key page", es: "Abrir la página de claves", fr: "Ouvrir la page des clés", de: "Schlüsselseite öffnen", zh: "打开密钥页面")
    }

    /// Düğmenin adı / ipucu.
    var label: String {
        switch self {
        case .terminal(let tool, _, _):
            return L("\(tool) aracını Terminal'de aç", "Open \(tool) in Terminal", es: "Abrir \(tool) en Terminal", fr: "Ouvrir \(tool) dans Terminal", de: "\(tool) im Terminal öffnen", zh: "在终端中打开 \(tool)")
        case .app(let name, _):
            return L("\(name) uygulamasını aç", "Open \(name)", es: "Abrir \(name)", fr: "Ouvrir \(name)", de: "\(name) öffnen", zh: "打开 \(name)")
        case .url(let title, _):
            return title
        }
    }

    /// Terminal'de çalışacak betik. Kullanıcının kendi kabuğuyla açılır ki PATH'i (nvm, Homebrew…) geçerli olsun.
    /// Araç kuruluysa onu başlatır; değilse hiçbir şey kurmaz, yalnızca kurulum komutunu gösterir.
    static func script(tool: String, command: String, install: String) -> String {
        let missing = L("\(tool) bu Mac'te kurulu değil. Kurmak için şu komutu çalıştır, sonra \(command) yaz:",
                        "\(tool) is not installed on this Mac. To install it, run this command, then type \(command):",
                        es: "\(tool) no está instalado en este Mac. Para instalarlo, ejecuta este comando y luego escribe \(command):",
                        fr: "\(tool) n'est pas installé sur ce Mac. Pour l'installer, lancez cette commande, puis tapez \(command) :",
                        de: "\(tool) ist auf diesem Mac nicht installiert. Zum Installieren diesen Befehl ausführen, dann \(command) eingeben:",
                        zh: "这台 Mac 上未安装 \(tool)。请运行以下命令安装，然后输入 \(command)：")
        let note = L("AI Token Bar, \(tool) ile bir oturum yaptıktan sonra kullanımı kendiliğinden görür.",
                     "AI Token Bar picks up the usage on its own once you have run a session in \(tool).",
                     es: "AI Token Bar verá el uso automáticamente cuando hayas usado \(tool).",
                     fr: "AI Token Bar verra l'utilisation automatiquement après une session dans \(tool).",
                     de: "AI Token Bar erkennt die Nutzung von selbst, sobald du \(tool) benutzt hast.",
                     zh: "在 \(tool) 中完成一次会话后，AI Token Bar 会自动读取用量。")
        func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return """
        #!/bin/zsh -il
        cd ~
        echo \(quoted(note))
        echo
        if command -v \(command) >/dev/null 2>&1; then
          exec \(command)
        else
          echo \(quoted(missing))
          echo
          echo \(quoted("  " + install))
          echo
          exec zsh -il
        fi

        """
    }

    /// Çözüm adımını uygular.
    @MainActor func run() {
        switch self {
        case .terminal(let tool, let command, let install):
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("AITokenBar-\(command).command")
            do {
                try Self.script(tool: tool, command: command, install: install).write(to: file, atomically: true, encoding: .utf8)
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
                store.retrySoon()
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
