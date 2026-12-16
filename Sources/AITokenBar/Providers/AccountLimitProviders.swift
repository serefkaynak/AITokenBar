import Foundation

// Bu kaynaklar token kaydı vermez; hesabın plan limitlerini canlı sorar.
// İkisi de kullanıcının kendi araçlarının bu Mac'te bıraktığı oturumu okur ve yalnızca
// o oturumun ait olduğu servise gönderir. Uç noktalar resmi değildir; ayar açılmadıkça hiçbir şey okunmaz.

// MARK: - ChatGPT

/// ChatGPT plan limitleri (5 saat / hafta): Codex CLI'ın `~/.codex/auth.json` oturumuyla
/// `chatgpt.com/backend-api/wham/usage` sorulur. Belirteç yenilenmez (Codex'in oturumunu bozmamak için).
struct ChatGPTProvider: UsageProvider {
    var id: ProviderID { .chatgpt }

    func fetch(since: Date, secret: String?) async throws -> [UsageRecord] { [] }

    func extras(secret: String?) async throws -> ProviderExtras {
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        guard let data = try? Data(contentsOf: home.appendingPathComponent("auth.json")),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any],
              let access = tokens["access_token"] as? String, !access.isEmpty else {
            throw ProviderError.notFound(L("Codex oturumu bulunamadı. Codex CLI'a ChatGPT hesabınla giriş yap.", "Codex session not found. Sign in to Codex CLI with your ChatGPT account.", es: "No se encontró la sesión de Codex. Inicia sesión en Codex CLI con tu cuenta de ChatGPT.", fr: "Session Codex introuvable. Connectez-vous à Codex CLI avec votre compte ChatGPT.", de: "Codex-Sitzung nicht gefunden. Mit dem ChatGPT-Konto bei der Codex CLI anmelden.", zh: "找不到 Codex 会话。请用 ChatGPT 账户登录 Codex CLI。"))
        }
        var headers = ["Authorization": "Bearer \(access)", "Accept": "application/json", "User-Agent": "AITokenBar"]
        if let account = tokens["account_id"] as? String, !account.isEmpty { headers["ChatGPT-Account-Id"] = account }

        let body: Data
        do {
            body = try await HTTP.get(URL(string: "https://chatgpt.com/backend-api/wham/usage")!, headers: headers)
        } catch ProviderError.http(401, _) {
            throw ProviderError.notFound(L("ChatGPT oturumunun süresi dolmuş. Codex'i bir kez çalıştır, sonra yenile.", "The ChatGPT session has expired. Run Codex once, then refresh.", es: "La sesión de ChatGPT ha caducado. Ejecuta Codex una vez y luego actualiza.", fr: "La session ChatGPT a expiré. Lancez Codex une fois, puis actualisez.", de: "Die ChatGPT-Sitzung ist abgelaufen. Codex einmal starten, dann aktualisieren.", zh: "ChatGPT 会话已过期。请运行一次 Codex，然后刷新。"))
        }
        guard let limits = Self.parse(body) else {
            throw ProviderError.parse(L("limit verisi beklenen biçimde değil", "limit data is not in the expected format", es: "los datos de límite no tienen el formato esperado", fr: "les données de limite n'ont pas le format attendu", de: "Limitdaten haben nicht das erwartete Format", zh: "限额数据格式不符合预期"))
        }
        return ProviderExtras(limits: limits)
    }

    /// `rate_limit.primary_window` (5 saat) ve `secondary_window` (hafta). Yanıt çözülemiyorsa nil;
    /// çözülüyor ama etkin pencere yoksa boş dizi.
    static func parse(_ data: Data, now: Date = Date()) -> [PlanUsage.ModelWindow]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let limit = root["rate_limit"] as? [String: Any] else { return nil }
        return ["primary_window", "secondary_window"].compactMap { name in
            guard let w = limit[name] as? [String: Any],
                  let used = (w["used_percent"] as? NSNumber)?.doubleValue else { return nil }
            let seconds = (w["limit_window_seconds"] as? NSNumber)?.intValue ?? (name == "primary_window" ? 18_000 : 604_800)
            let reset: Date?
            if let at = (w["reset_at"] as? NSNumber)?.doubleValue, at > 0 {
                reset = Date(timeIntervalSince1970: at)
            } else if let after = (w["reset_after_seconds"] as? NSNumber)?.doubleValue {
                reset = now.addingTimeInterval(after)
            } else {
                reset = nil
            }
            return PlanUsage.ModelWindow(name: PlanUsage.windowTitle(minutes: seconds / 60),
                                         window: .init(fraction: used / 100, resetsAt: reset),
                                         length: TimeInterval(seconds))
        }
    }
}

// MARK: - GitHub Copilot

/// Copilot'un aylık "premium istek" kotası: editör eklentisinin `~/.config/github-copilot/` altına
/// bıraktığı oturumla `api.github.com/copilot_internal/user` sorulur.
struct CopilotProvider: UsageProvider {
    var id: ProviderID { .copilot }

    func fetch(since: Date, secret: String?) async throws -> [UsageRecord] { [] }

    func extras(secret: String?) async throws -> ProviderExtras {
        guard let token = Self.localToken() else {
            throw ProviderError.notFound(L("Copilot oturumu bulunamadı. Editöründeki Copilot eklentisinde giriş yap.", "Copilot session not found. Sign in to the Copilot plugin in your editor.", es: "No se encontró la sesión de Copilot. Inicia sesión en el complemento de Copilot de tu editor.", fr: "Session Copilot introuvable. Connectez-vous au module Copilot de votre éditeur.", de: "Copilot-Sitzung nicht gefunden. Im Copilot-Plugin des Editors anmelden.", zh: "找不到 Copilot 会话。请在编辑器的 Copilot 插件中登录。"))
        }
        let body: Data
        do {
            body = try await HTTP.get(URL(string: "https://api.github.com/copilot_internal/user")!, headers: [
                "Authorization": "token \(token)",
                "Accept": "application/json",
                "Editor-Version": "vscode/1.96.2",
                "Editor-Plugin-Version": "copilot-chat/0.26.7",
                "User-Agent": "GitHubCopilotChat/0.26.7",
                "X-Github-Api-Version": "2025-04-01",
            ])
        } catch ProviderError.http(401, _) {
            throw ProviderError.notFound(L("Bu Mac'teki Copilot oturumu geçersiz ya da eski. Editöründeki Copilot eklentisinde çıkış yapıp yeniden giriş yap.", "The Copilot session on this Mac is invalid or outdated. Sign out and back in to the Copilot plugin in your editor.", es: "La sesión de Copilot en este Mac no es válida o está caducada. Cierra sesión y vuelve a iniciarla en el complemento de Copilot de tu editor.", fr: "La session Copilot sur ce Mac est invalide ou périmée. Déconnectez-vous puis reconnectez-vous au module Copilot de votre éditeur.", de: "Die Copilot-Sitzung auf diesem Mac ist ungültig oder veraltet. Im Copilot-Plugin des Editors ab- und wieder anmelden.", zh: "这台 Mac 上的 Copilot 会话无效或已过期。请在编辑器的 Copilot 插件中退出后重新登录。"))
        }
        guard let limits = Self.parse(body) else {
            throw ProviderError.parse(L("kota verisi beklenen biçimde değil", "quota data is not in the expected format", es: "los datos de cuota no tienen el formato esperado", fr: "les données de quota n'ont pas le format attendu", de: "Kontingentdaten haben nicht das erwartete Format", zh: "配额数据格式不符合预期"))
        }
        return ProviderExtras(limits: limits)
    }

    /// `hosts.json` (eski) ya da `apps.json` (yeni) içindeki ilk `oauth_token`.
    static func localToken() -> String? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/github-copilot")
        for name in ["apps.json", "hosts.json"] {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let token = root.values.compactMap({ ($0 as? [String: Any])?["oauth_token"] as? String }).first(where: { !$0.isEmpty }) {
                return token
            }
        }
        return nil
    }

    /// `quota_snapshots.premium_interactions.percent_remaining` → kullanılan oran. Sınırsız kotalar gösterilmez.
    static func parse(_ data: Data) -> [PlanUsage.ModelWindow]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let snapshots = (root["quota_snapshots"] ?? root["quotaSnapshots"]) as? [String: Any] else { return nil }
        let reset = ((root["quota_reset_date_utc"] ?? root["quota_reset_date"]) as? String).flatMap(Dates.parse)
        guard let premium = (snapshots["premium_interactions"] ?? snapshots["premiumInteractions"]) as? [String: Any],
              (premium["unlimited"] as? Bool) != true,
              let remaining = ((premium["percent_remaining"] ?? premium["percentRemaining"]) as? NSNumber)?.doubleValue else { return [] }
        return [PlanUsage.ModelWindow(name: PlanUsage.windowTitle(minutes: 43200), window: .init(fraction: max(0, 1 - remaining / 100), resetsAt: reset))]
    }
}
