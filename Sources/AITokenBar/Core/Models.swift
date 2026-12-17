import Foundation

enum ProviderID: String, CaseIterable, Identifiable, Codable {
    case claudeCode, anthropic, openai, cursor, codex, chatgpt, copilot, gemini, qwen, opencode, deepseek, openrouter, ollama

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .anthropic: return "Anthropic API"
        case .openai: return "OpenAI API"
        case .cursor: return "Cursor"
        case .codex: return "ChatGPT (Codex CLI)"
        case .chatgpt: return L("ChatGPT (plan limitleri)", "ChatGPT (plan limits)", es: "ChatGPT (límites del plan)", fr: "ChatGPT (limites du forfait)", de: "ChatGPT (Planlimits)", zh: "ChatGPT（套餐限额）")
        case .copilot: return "GitHub Copilot"
        case .gemini: return "Gemini CLI"
        case .qwen: return "Qwen Code"
        case .opencode: return "OpenCode"
        case .deepseek: return "DeepSeek"
        case .openrouter: return "OpenRouter"
        case .ollama: return L("Ollama (yerel modeller)", "Ollama (local models)", es: "Ollama (modelos locales)", fr: "Ollama (modèles locaux)", de: "Ollama (lokale Modelle)", zh: "Ollama（本地模型）")
        }
    }

    var symbol: String {
        switch self {
        case .claudeCode: return "terminal"
        case .anthropic: return "a.circle"
        case .openai: return "o.circle"
        case .cursor: return "cursorarrow.rays"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .chatgpt: return "gauge"
        case .copilot: return "airplane"
        case .gemini: return "sparkle"
        case .qwen: return "q.circle"
        case .opencode: return "curlybraces"
        case .deepseek: return "d.circle"
        case .openrouter: return "arrow.triangle.branch"
        case .ollama: return "desktopcomputer"
        }
    }

    /// Token kaydı ya da bakiye vermeyen, yalnızca plan limiti gösteren kaynaklar.
    var limitsOnly: Bool { self == .chatgpt || self == .copilot }

    var needsSecret: Bool { [.anthropic, .openai, .cursor, .deepseek, .openrouter].contains(self) }

    var secretLabel: String {
        switch self {
        case .claudeCode, .codex, .chatgpt, .copilot, .gemini, .qwen, .opencode, .ollama: return ""
        case .openrouter: return L("API anahtarı (sk-or-…)", "API key (sk-or-…)", es: "Clave de API (sk-or-…)", fr: "Clé API (sk-or-…)", de: "API-Schlüssel (sk-or-…)", zh: "API 密钥 (sk-or-…)")
        case .deepseek: return L("API anahtarı (sk-…)", "API key (sk-…)", es: "Clave de API (sk-…)", fr: "Clé API (sk-…)", de: "API-Schlüssel (sk-…)", zh: "API 密钥 (sk-…)")
        case .anthropic: return L("Admin API anahtarı (sk-ant-admin…)", "Admin API key (sk-ant-admin…)", es: "Clave de API de administrador (sk-ant-admin…)", fr: "Clé API d'administration (sk-ant-admin…)", de: "Admin-API-Schlüssel (sk-ant-admin…)", zh: "管理员 API 密钥 (sk-ant-admin…)")
        case .openai: return L("Admin API anahtarı (sk-admin-…)", "Admin API key (sk-admin-…)", es: "Clave de API de administrador (sk-admin-…)", fr: "Clé API d'administration (sk-admin-…)", de: "Admin-API-Schlüssel (sk-admin-…)", zh: "管理员 API 密钥 (sk-admin-…)")
        case .cursor: return L("WorkosCursorSessionToken (opsiyonel)", "WorkosCursorSessionToken (optional)", es: "WorkosCursorSessionToken (opcional)", fr: "WorkosCursorSessionToken (facultatif)", de: "WorkosCursorSessionToken (optional)", zh: "WorkosCursorSessionToken（可选）")
        }
    }

    var hint: String {
        switch self {
        case .claudeCode:
            return L("~/.claude/projects ve ~/.config/claude/projects altındaki JSONL loglarını okur. Anahtar gerekmez. Maliyet, model fiyat tablosundan tahminidir.",
                     "Reads the JSONL logs under ~/.claude/projects and ~/.config/claude/projects. No key needed. Cost is an estimate from the model price table.", es: "Lee los registros JSONL de ~/.claude/projects y ~/.config/claude/projects. No necesita clave. El coste es una estimación basada en la tabla de precios de los modelos.", fr: "Lit les journaux JSONL dans ~/.claude/projects et ~/.config/claude/projects. Aucune clé requise. Le coût est une estimation d'après la grille tarifaire des modèles.", de: "Liest die JSONL-Protokolle unter ~/.claude/projects und ~/.config/claude/projects. Kein Schlüssel nötig. Die Kosten sind eine Schätzung anhand der Modellpreistabelle.", zh: "读取 ~/.claude/projects 和 ~/.config/claude/projects 下的 JSONL 日志。无需密钥。费用根据模型价格表估算。")
        case .anthropic:
            return L("Console → Settings → Admin Keys. Sadece organizasyon hesaplarında var. Claude Code'u API anahtarıyla kullanıyorsan aynı tokenlar burada da görünür (toplamda çift sayılabilir).",
                     "Console → Settings → Admin Keys. Only available for organization accounts. If you use Claude Code with an API key, the same tokens show up here too (and may be counted twice in the total).", es: "Console → Settings → Admin Keys. Solo disponible para cuentas de organización. Si usas Claude Code con una clave de API, los mismos tokens aparecen también aquí (y pueden contarse dos veces en el total).", fr: "Console → Settings → Admin Keys. Réservé aux comptes d'organisation. Si vous utilisez Claude Code avec une clé API, les mêmes tokens apparaissent aussi ici (et peuvent être comptés deux fois dans le total).", de: "Console → Settings → Admin Keys. Nur für Organisationskonten verfügbar. Wenn du Claude Code mit einem API-Schlüssel nutzt, erscheinen dieselben Tokens auch hier (und werden in der Summe eventuell doppelt gezählt).", zh: "Console → Settings → Admin Keys。仅适用于组织账户。如果你用 API 密钥使用 Claude Code，相同的 Token 也会出现在这里（总数中可能重复计算）。")
        case .openai:
            return L("platform.openai.com → Settings → Organization → Admin keys. Tokenlar Usage API'den, maliyet Costs API'den gelir.",
                     "platform.openai.com → Settings → Organization → Admin keys. Tokens come from the Usage API, cost from the Costs API.", es: "platform.openai.com → Settings → Organization → Admin keys. Los tokens vienen de la Usage API y el coste de la Costs API.", fr: "platform.openai.com → Settings → Organization → Admin keys. Les tokens viennent de la Usage API, le coût de la Costs API.", de: "platform.openai.com → Settings → Organization → Admin keys. Tokens stammen aus der Usage API, Kosten aus der Costs API.", zh: "platform.openai.com → Settings → Organization → Admin keys。Token 来自 Usage API，费用来自 Costs API。")
        case .cursor:
            return L("Boş bırakırsan Cursor uygulamasının yerel oturumu (state.vscdb) otomatik okunur. Olmazsa cursor.com → DevTools → Cookies'ten WorkosCursorSessionToken değerini yapıştır. Resmi olmayan uç nokta, bozulabilir.",
                     "Leave empty to read the Cursor app's local session (state.vscdb) automatically. If that fails, paste the WorkosCursorSessionToken value from cursor.com → DevTools → Cookies. Unofficial endpoint, may break.", es: "Déjalo vacío para leer automáticamente la sesión local de la app Cursor (state.vscdb). Si no funciona, pega el valor de WorkosCursorSessionToken desde cursor.com → DevTools → Cookies. Endpoint no oficial, puede dejar de funcionar.", fr: "Laissez vide pour lire automatiquement la session locale de l'app Cursor (state.vscdb). Si cela échoue, collez la valeur de WorkosCursorSessionToken depuis cursor.com → DevTools → Cookies. Point d'accès non officiel, peut cesser de fonctionner.", de: "Leer lassen, um die lokale Sitzung der Cursor-App (state.vscdb) automatisch zu lesen. Falls das nicht klappt, den Wert von WorkosCursorSessionToken aus cursor.com → DevTools → Cookies einfügen. Inoffizieller Endpunkt, kann ausfallen.", zh: "留空则自动读取 Cursor 应用的本地会话 (state.vscdb)。如果失败，请从 cursor.com → DevTools → Cookies 粘贴 WorkosCursorSessionToken 的值。非官方接口，可能失效。")
        case .codex:
            return L("~/.codex/sessions altındaki Codex CLI oturum loglarını okur. Anahtar gerekmez. Maliyet gösterilmez.",
                     "Reads the Codex CLI session logs under ~/.codex/sessions. No key needed. Cost is not shown.", es: "Lee los registros de sesión de Codex CLI en ~/.codex/sessions. No necesita clave. No se muestra el coste.", fr: "Lit les journaux de session de Codex CLI dans ~/.codex/sessions. Aucune clé requise. Le coût n'est pas affiché.", de: "Liest die Sitzungsprotokolle der Codex CLI unter ~/.codex/sessions. Kein Schlüssel nötig. Kosten werden nicht angezeigt.", zh: "读取 ~/.codex/sessions 下的 Codex CLI 会话日志。无需密钥。不显示费用。")
                + " " + L("Codex'i ChatGPT hesabınla kullanıyorsan, son oturumdaki ChatGPT plan limitleri de (5 saat / hafta) gösterilir.", "If you use Codex with your ChatGPT account, the ChatGPT plan limits (5-hour / weekly) from the latest session are shown too.", es: "Si usas Codex con tu cuenta de ChatGPT, también se muestran los límites del plan de ChatGPT (5 horas / semanal) de la última sesión.", fr: "Si vous utilisez Codex avec votre compte ChatGPT, les limites du forfait ChatGPT (5 heures / hebdomadaire) de la dernière session sont aussi affichées.", de: "Wenn du Codex mit deinem ChatGPT-Konto nutzt, werden auch die ChatGPT-Planlimits (5 Stunden / Woche) der letzten Sitzung angezeigt.", zh: "如果你用 ChatGPT 账户使用 Codex，还会显示最近一次会话中的 ChatGPT 套餐限额（5 小时 / 每周）。")
        case .chatgpt:
            return L("ChatGPT planının 5 saatlik ve haftalık limitini canlı sorar. Codex CLI'ın bu Mac'teki oturumu (~/.codex/auth.json) okunur ve yalnızca chatgpt.com'a gönderilir. Resmi olmayan uç nokta, bozulabilir. Oturum yenilenmez; süresi dolarsa Codex'i bir kez çalıştır.",
                     "Queries your ChatGPT plan's 5-hour and weekly limits live. Codex CLI's session on this Mac (~/.codex/auth.json) is read and sent only to chatgpt.com. Unofficial endpoint, may break. The session is not refreshed; if it expires, run Codex once.", es: "Consulta en vivo los límites de 5 horas y semanal de tu plan de ChatGPT. Se lee la sesión de Codex CLI en este Mac (~/.codex/auth.json) y solo se envía a chatgpt.com. Endpoint no oficial, puede dejar de funcionar. La sesión no se renueva; si caduca, ejecuta Codex una vez.", fr: "Interroge en direct les limites de 5 heures et hebdomadaire de votre forfait ChatGPT. La session de Codex CLI sur ce Mac (~/.codex/auth.json) est lue et envoyée uniquement à chatgpt.com. Point d'accès non officiel, peut cesser de fonctionner. La session n'est pas renouvelée ; si elle expire, lancez Codex une fois.", de: "Fragt das 5-Stunden- und das Wochenlimit deines ChatGPT-Plans live ab. Die Sitzung der Codex CLI auf diesem Mac (~/.codex/auth.json) wird gelesen und nur an chatgpt.com gesendet. Inoffizieller Endpunkt, kann ausfallen. Die Sitzung wird nicht erneuert; läuft sie ab, Codex einmal starten.", zh: "实时查询 ChatGPT 套餐的 5 小时限额和每周限额。会读取这台 Mac 上 Codex CLI 的会话 (~/.codex/auth.json)，并且只发送到 chatgpt.com。非官方接口，可能失效。会话不会自动续期；过期后请运行一次 Codex。")
        case .copilot:
            return L("Copilot'un aylık premium istek kotasını canlı sorar. Editör eklentisinin bu Mac'teki oturumu (~/.config/github-copilot) okunur ve yalnızca api.github.com'a gönderilir. Resmi olmayan uç nokta, bozulabilir.",
                     "Queries Copilot's monthly premium request quota live. The editor plugin's session on this Mac (~/.config/github-copilot) is read and sent only to api.github.com. Unofficial endpoint, may break.", es: "Consulta en vivo la cuota mensual de solicitudes premium de Copilot. Se lee la sesión del complemento del editor en este Mac (~/.config/github-copilot) y solo se envía a api.github.com. Endpoint no oficial, puede dejar de funcionar.", fr: "Interroge en direct le quota mensuel de requêtes premium de Copilot. La session du module de l'éditeur sur ce Mac (~/.config/github-copilot) est lue et envoyée uniquement à api.github.com. Point d'accès non officiel, peut cesser de fonctionner.", de: "Fragt das monatliche Kontingent an Premium-Anfragen von Copilot live ab. Die Sitzung des Editor-Plugins auf diesem Mac (~/.config/github-copilot) wird gelesen und nur an api.github.com gesendet. Inoffizieller Endpunkt, kann ausfallen.", zh: "实时查询 Copilot 每月的高级请求配额。会读取这台 Mac 上编辑器插件的会话 (~/.config/github-copilot)，并且只发送到 api.github.com。非官方接口，可能失效。")
        case .gemini:
            return L("~/.gemini/tmp altındaki Gemini CLI oturum dosyalarını okur. Anahtar gerekmez. Yalnızca Gemini CLI kullanımını görür; gemini.google.com ve Antigravity kullanımı okunamaz.",
                     "Reads the Gemini CLI session files under ~/.gemini/tmp. No key needed. It only sees Gemini CLI usage; gemini.google.com and Antigravity usage cannot be read.", es: "Lee los archivos de sesión de Gemini CLI en ~/.gemini/tmp. No necesita clave. Solo ve el uso de Gemini CLI; el uso de gemini.google.com y Antigravity no se puede leer.", fr: "Lit les fichiers de session de Gemini CLI dans ~/.gemini/tmp. Aucune clé requise. Seule l'utilisation de Gemini CLI est visible ; celle de gemini.google.com et d'Antigravity ne peut pas être lue.", de: "Liest die Sitzungsdateien der Gemini CLI unter ~/.gemini/tmp. Kein Schlüssel nötig. Erfasst nur die Nutzung der Gemini CLI; gemini.google.com und Antigravity können nicht gelesen werden.", zh: "读取 ~/.gemini/tmp 下的 Gemini CLI 会话文件。无需密钥。只能看到 Gemini CLI 的用量，无法读取 gemini.google.com 和 Antigravity 的用量。")
        case .qwen:
            return L("~/.qwen/projects altındaki Qwen Code sohbet kayıtlarını okur. Anahtar gerekmez. Yalnızca Qwen Code kullanımını görür; chat.qwen.ai kullanımı okunamaz.",
                     "Reads the Qwen Code chat logs under ~/.qwen/projects. No key needed. It only sees Qwen Code usage; chat.qwen.ai usage cannot be read.", es: "Lee los registros de chat de Qwen Code en ~/.qwen/projects. No necesita clave. Solo ve el uso de Qwen Code; el uso de chat.qwen.ai no se puede leer.", fr: "Lit les journaux de discussion de Qwen Code dans ~/.qwen/projects. Aucune clé requise. Seule l'utilisation de Qwen Code est visible ; celle de chat.qwen.ai ne peut pas être lue.", de: "Liest die Chatprotokolle von Qwen Code unter ~/.qwen/projects. Kein Schlüssel nötig. Erfasst nur die Nutzung von Qwen Code; chat.qwen.ai kann nicht gelesen werden.", zh: "读取 ~/.qwen/projects 下的 Qwen Code 聊天记录。无需密钥。只能看到 Qwen Code 的用量，无法读取 chat.qwen.ai 的用量。")
        case .opencode:
            return L("OpenCode'un yerel veritabanını (~/.local/share/opencode/opencode.db) salt okunur açar: her yanıtın token sayısı ve OpenCode'un hesapladığı maliyet. Anahtar gerekmez; mesaj içeriği okunmaz.",
                     "Opens OpenCode's local database (~/.local/share/opencode/opencode.db) read-only: token counts per reply and the cost OpenCode calculated. No key needed; message content is not read.", es: "Abre la base de datos local de OpenCode (~/.local/share/opencode/opencode.db) en modo de solo lectura: tokens por respuesta y el coste calculado por OpenCode. No necesita clave; no se lee el contenido de los mensajes.", fr: "Ouvre la base de données locale d'OpenCode (~/.local/share/opencode/opencode.db) en lecture seule : tokens par réponse et coût calculé par OpenCode. Aucune clé requise ; le contenu des messages n'est pas lu.", de: "Öffnet die lokale OpenCode-Datenbank (~/.local/share/opencode/opencode.db) nur lesend: Tokens pro Antwort und die von OpenCode berechneten Kosten. Kein Schlüssel nötig; Nachrichteninhalte werden nicht gelesen.", zh: "以只读方式打开 OpenCode 的本地数据库 (~/.local/share/opencode/opencode.db)：每次回复的 Token 数和 OpenCode 计算的费用。无需密钥；不读取消息内容。")
        case .deepseek:
            return L("platform.deepseek.com → API keys. DeepSeek token kullanımını sorgulatmıyor; yalnızca hesap bakiyesi gösterilir.",
                     "platform.deepseek.com → API keys. DeepSeek offers no token usage query; only the account balance is shown.", es: "platform.deepseek.com → API keys. DeepSeek no permite consultar el uso de tokens; solo se muestra el saldo de la cuenta.", fr: "platform.deepseek.com → API keys. DeepSeek ne permet pas d'interroger l'utilisation des tokens ; seul le solde du compte est affiché.", de: "platform.deepseek.com → API keys. DeepSeek bietet keine Abfrage des Token-Verbrauchs; angezeigt wird nur das Kontoguthaben.", zh: "platform.deepseek.com → API keys。DeepSeek 不提供 Token 用量查询，仅显示账户余额。")
        case .openrouter:
            return L("openrouter.ai → Settings → Keys. Kalan kredi ve bugünkü harcama gösterilir; OpenRouter anahtarla token dökümü vermiyor.",
                     "openrouter.ai → Settings → Keys. Shows remaining credit and today's spend; OpenRouter gives no token breakdown for a key.", es: "openrouter.ai → Settings → Keys. Muestra el crédito restante y el gasto de hoy; OpenRouter no ofrece desglose de tokens por clave.", fr: "openrouter.ai → Settings → Keys. Affiche le crédit restant et la dépense du jour ; OpenRouter ne fournit pas le détail des tokens par clé.", de: "openrouter.ai → Settings → Keys. Zeigt Restguthaben und heutige Ausgaben; OpenRouter liefert keine Token-Aufschlüsselung pro Schlüssel.", zh: "openrouter.ai → Settings → Keys。显示剩余额度和今日花费；OpenRouter 不按密钥提供 Token 明细。")
        case .ollama:
            return L("Bu Mac'teki Ollama sunucusuna (127.0.0.1:11434) sorar: kurulu ve şu an bellekte çalışan modeller. Ollama token sayısı tutmaz; Qwen Code gibi bir aracı Ollama ile kullanıyorsan tokenlar o aracın satırında görünür.",
                     "Asks the Ollama server on this Mac (127.0.0.1:11434): installed models and those currently loaded. Ollama keeps no token counts; if you use a tool like Qwen Code with Ollama, the tokens appear on that tool's row.", es: "Consulta el servidor Ollama de este Mac (127.0.0.1:11434): modelos instalados y cargados ahora. Ollama no cuenta tokens; si usas una herramienta como Qwen Code con Ollama, los tokens aparecen en la fila de esa herramienta.", fr: "Interroge le serveur Ollama de ce Mac (127.0.0.1:11434) : modèles installés et actuellement chargés. Ollama ne compte pas les tokens ; avec un outil comme Qwen Code, ils apparaissent sur la ligne de cet outil.", de: "Fragt den Ollama-Server auf diesem Mac (127.0.0.1:11434): installierte und gerade geladene Modelle. Ollama zählt keine Tokens; mit einem Tool wie Qwen Code erscheinen sie in dessen Zeile.", zh: "查询这台 Mac 上的 Ollama 服务 (127.0.0.1:11434)：已安装和当前已加载的模型。Ollama 不统计 Token；若通过 Qwen Code 等工具使用 Ollama，Token 会显示在该工具所在行。")
        }
    }
}

struct TokenBreakdown: Equatable {
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite = 0

    var total: Int { input + output + cacheRead + cacheWrite }

    static let zero = TokenBreakdown()

    static func + (l: TokenBreakdown, r: TokenBreakdown) -> TokenBreakdown {
        TokenBreakdown(
            input: l.input + r.input,
            output: l.output + r.output,
            cacheRead: l.cacheRead + r.cacheRead,
            cacheWrite: l.cacheWrite + r.cacheWrite
        )
    }

    static func += (l: inout TokenBreakdown, r: TokenBreakdown) { l = l + r }
}

struct UsageRecord {
    let date: Date
    let model: String
    let tokens: TokenBreakdown
    /// Kaynağın kendi bildirdiği maliyet; yoksa fiyat listesinden tahmin edilir (`estimatedCost`).
    let costUSD: Double?
    /// Kullanımın yapıldığı proje klasörünün adı (biliniyorsa).
    var project: String? = nil

    /// Bildirilen maliyet, yoksa model fiyatından tahmin.
    var estimatedCost: Double? { costUSD ?? Pricing.estimate(model: model, tokens: tokens) }
}

/// Token kayıtları dışında bir kaynağın verebildikleri.
struct ProviderExtras {
    /// Hesap bakiyesi ya da durum metni (ör. "$12.34"); token kullanımı vermeyen kaynaklar için.
    var balance: String?
    /// Bakiyenin dolar değeri (biliniyorsa); düşük bakiye bildirimi için.
    var balanceValue: Double? = nil
    /// Kaynağın kendi plan limitleri (ör. ChatGPT 5 saat / hafta).
    var limits: [PlanUsage.ModelWindow] = []
}

struct ProviderSnapshot {
    var extras = ProviderExtras()
    var records: [UsageRecord] = []
    var lastUpdated: Date?
    var error: String?
}

struct ModelUsage {
    let model: String
    let tokens: TokenBreakdown
}

struct DailyPoint: Identifiable {
    let id: String
    let day: Date
    let provider: ProviderID
    let total: Int
}

protocol UsageProvider: Sendable {
    var id: ProviderID { get }
    func fetch(since: Date, secret: String?) async throws -> [UsageRecord]
    /// `fetch`'ten sonra çağrılır.
    func extras(secret: String?) async throws -> ProviderExtras
}

extension UsageProvider {
    func extras(secret: String?) async throws -> ProviderExtras { ProviderExtras() }
}

enum ProviderError: LocalizedError {
    case missingSecret
    case http(Int, String)
    case notFound(String)
    case parse(String)

    var errorDescription: String? {
        switch self {
        case .missingSecret: return L("Anahtar girilmemiş (Ayarlar).", "No key entered (Settings).", es: "No se ha introducido ninguna clave (Ajustes).", fr: "Aucune clé saisie (Réglages).", de: "Kein Schlüssel eingegeben (Einstellungen).", zh: "未输入密钥（设置）。")
        case .http(let code, let body):
            let hint: String
            switch code {
            case 401, 403: hint = L("Yetkisiz — anahtarı kontrol et.", "Unauthorized — check the key.", es: "No autorizado: revisa la clave.", fr: "Non autorisé — vérifiez la clé.", de: "Nicht autorisiert – Schlüssel prüfen.", zh: "未授权——请检查密钥。")
            case 429: hint = L("Hız sınırı — biraz sonra tekrar dene.", "Rate limited — try again in a moment.", es: "Límite de solicitudes: inténtalo de nuevo en un momento.", fr: "Limite de débit — réessayez dans un instant.", de: "Ratenlimit – gleich noch einmal versuchen.", zh: "请求过于频繁——请稍后重试。")
            default: hint = ""
            }
            return "HTTP \(code) \(hint) \(body.prefix(140))"
        case .notFound(let s): return s
        case .parse(let s): return L("Yanıt okunamadı: \(s)", "Could not read the response: \(s)", es: "No se pudo leer la respuesta: \(s)", fr: "Réponse illisible : \(s)", de: "Antwort konnte nicht gelesen werden: \(s)", zh: "无法读取响应：\(s)")
        }
    }
}
