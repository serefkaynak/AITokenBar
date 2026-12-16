import SwiftUI

/// Ayarlar → Kaynaklar: Claude Code model kuralları tablosu.
struct ModelRulesSection: View {
    @EnvironmentObject private var store: UsageStore
    @AppStorage(ModelRules.enabledKey) private var enabled = false
    @AppStorage(ModelRules.metricKey) private var metric = "five"
    @AppStorage(ModelRules.remindKey) private var remind = true
    @AppStorage(LiveSwitch.key) private var live = false
    @State private var rules = ModelRules.load()

    private var sorted: [ModelRule] { rules.sorted { $0.threshold < $1.threshold } }

    var body: some View {
        Section(L("Claude Code model kuralları", "Claude Code model rules", es: "Reglas de modelo de Claude Code", fr: "Règles de modèle Claude Code", de: "Modellregeln für Claude Code", zh: "Claude Code 模型规则")) {
            Toggle(L("Modeli limite göre otomatik seç", "Choose the model automatically by limit", es: "Elegir el modelo automáticamente según el límite", fr: "Choisir le modèle automatiquement selon la limite", de: "Modell automatisch nach Limit wählen", zh: "根据限额自动选择模型"), isOn: $enabled)
                .onChange(of: enabled) { _, _ in store.modelRulesChanged() }

            if enabled {
                Picker(L("Bakılan limit", "Limit to watch", es: "Límite observado", fr: "Limite surveillée", de: "Beobachtetes Limit", zh: "参考限额"), selection: $metric) {
                    Text(L("5 saatlik", "5-hour", es: "5 horas", fr: "5 heures", de: "5 Stunden", zh: "5 小时")).tag("five")
                    Text(L("Haftalık", "Weekly", es: "Semanal", fr: "Hebdomadaire", de: "Wöchentlich", zh: "每周")).tag("week")
                }
                .onChange(of: metric) { _, _ in store.modelRulesChanged() }

                ForEach(sorted) { rule in
                    HStack(spacing: 8) {
                        Text(L("%", "from", es: "desde", fr: "dès", de: "ab", zh: "从")).foregroundStyle(.secondary)
                        TextField("", value: binding(rule, \.threshold), format: .number)
                            .labelsHidden().frame(width: 44).multilineTextAlignment(.trailing)
                            .disabled(rule.threshold == 0 && sorted.first?.id == rule.id)
                        Text(L("'den itibaren", "%", es: "%", fr: "%", de: "%", zh: "% 起")).foregroundStyle(.secondary)
                        Spacer()
                        Picker("", selection: binding(rule, \.model)) {
                            ForEach(ModelRules.models, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().frame(width: 96)
                        Picker("", selection: binding(rule, \.effort)) {
                            ForEach(ModelRules.efforts, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().frame(width: 96)
                        Button { remove(rule.id) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                            .disabled(sorted.first?.id == rule.id)
                            .accessibilityLabel(L("Kuralı sil", "Remove rule", es: "Eliminar regla", fr: "Supprimer la règle", de: "Regel entfernen", zh: "删除规则"))
                    }
                }
                Button(L("Kural ekle", "Add rule", es: "Añadir regla", fr: "Ajouter une règle", de: "Regel hinzufügen", zh: "添加规则")) {
                    let next = min(95, (sorted.last?.threshold ?? 0) + 20)
                    rules.append(ModelRule(threshold: next, model: "sonnet", effort: "low"))
                    commit()
                }

                Toggle(L("Açık oturumlarda hatırlat", "Remind running sessions", es: "Avisar en las sesiones abiertas", fr: "Rappeler dans les sessions ouvertes", de: "In offenen Sitzungen erinnern", zh: "在已打开的会话中提醒"), isOn: $remind)
                    .onChange(of: remind) { _, _ in store.modelRulesChanged() }

                Toggle(L("Açık iTerm2 oturumlarını otomatik geçir (deneysel)", "Switch running iTerm2 sessions automatically (experimental)", es: "Cambiar automáticamente las sesiones abiertas de iTerm2 (experimental)", fr: "Basculer automatiquement les sessions iTerm2 ouvertes (expérimental)", de: "Offene iTerm2-Sitzungen automatisch umschalten (experimentell)", zh: "自动切换已打开的 iTerm2 会话（实验性）"), isOn: $live)
                if live {
                    Text(L("Kural değişince, o an açık olan Claude Code oturumlarına iTerm2 üzerinden /model ve /effort yazılır. Yalnızca oturum boştayken ve giriş satırı boşken yazar; meşgulse ya da bir şey yazıyorsan 30 dakikaya kadar bekler, sonra vazgeçer. macOS ilk seferde iTerm2'yi denetleme izni sorar. Ekrandaki metne bakarak karar verdiği için yanılabilir; yalnızca iTerm2'de çalışır.",
                           "When the rule changes, /model and /effort are typed into the Claude Code sessions open at that moment, through iTerm2. It only types while a session is idle and its input line is empty; if it is busy or you are typing it waits up to 30 minutes, then gives up. macOS asks for permission to control iTerm2 the first time. It decides by looking at the text on screen, so it can be wrong; it works in iTerm2 only.", es: "Cuando cambia la regla, se escribe /model y /effort en las sesiones de Claude Code abiertas en ese momento, a través de iTerm2. Solo escribe si la sesión está inactiva y la línea de entrada vacía; si está ocupada o estás escribiendo espera hasta 30 minutos y luego desiste. macOS pide permiso para controlar iTerm2 la primera vez. Decide mirando el texto en pantalla, así que puede equivocarse; solo funciona en iTerm2.", fr: "Quand la règle change, /model et /effort sont saisis dans les sessions Claude Code ouvertes à ce moment-là, via iTerm2. La saisie n'a lieu que si la session est inactive et la ligne de saisie vide ; si elle est occupée ou si vous tapez, l'app attend jusqu'à 30 minutes puis abandonne. macOS demande l'autorisation de contrôler iTerm2 la première fois. La décision repose sur le texte à l'écran et peut donc être erronée ; iTerm2 uniquement.", de: "Ändert sich die Regel, werden /model und /effort über iTerm2 in die gerade offenen Claude-Code-Sitzungen getippt. Nur wenn eine Sitzung untätig und die Eingabezeile leer ist; ist sie beschäftigt oder tippst du gerade, wird bis zu 30 Minuten gewartet und dann aufgegeben. macOS fragt beim ersten Mal nach der Erlaubnis, iTerm2 zu steuern. Die Entscheidung beruht auf dem Bildschirmtext und kann falsch sein; funktioniert nur in iTerm2.", zh: "规则变化时，会通过 iTerm2 向当时已打开的 Claude Code 会话输入 /model 和 /effort。仅在会话空闲且输入行为空时输入；若会话忙碌或你正在输入，则最多等待 30 分钟后放弃。macOS 首次会请求控制 iTerm2 的权限。它根据屏幕文字判断，可能出错；仅支持 iTerm2。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let percent = store.modelRulePercent, let now = ModelRules.pick(rules, percent: percent) {
                    Text(L("Şu an: %\(Int(percent.rounded())) → \(now.model) · \(now.effort)", "Now: \(Int(percent.rounded()))% → \(now.model) · \(now.effort)", es: "Ahora: \(Int(percent.rounded())) % → \(now.model) · \(now.effort)", fr: "Maintenant : \(Int(percent.rounded())) % → \(now.model) · \(now.effort)", de: "Jetzt: \(Int(percent.rounded())) % → \(now.model) · \(now.effort)", zh: "当前：\(Int(percent.rounded()))% → \(now.model) · \(now.effort)"))
                        .font(.caption)
                }
                if let error = store.modelRuleError {
                    Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }

            Text(L("Limit eşiği geçince ~/.claude/settings.json içindeki model ve effortLevel değiştirilir (ilk değişiklikten önce settings.json.aitokenbar-backup yedeği alınır); limit sıfırlanınca ilk kurala dönülür. Claude Code bu ayarı yalnızca oturum başlarken okur: yeni oturumlar kendiliğinden geçer, açık oturumda /model ve /effort yazman gerekir. \"Açık oturumlarda hatırlat\" bunu bir sonraki mesajında oturumun içinde gösterir (Claude Code'a bir UserPromptSubmit hook'u eklenir).",
                   "When the limit passes a threshold, model and effortLevel in ~/.claude/settings.json are changed (a settings.json.aitokenbar-backup copy is made before the first change); when the limit resets, the first rule applies again. Claude Code reads this only when a session starts: new sessions switch by themselves, in an open session you have to type /model and /effort. \"Remind running sessions\" shows that inside the session on your next message (it adds a UserPromptSubmit hook to Claude Code).", es: "Cuando el límite supera un umbral, se cambian model y effortLevel en ~/.claude/settings.json (antes del primer cambio se guarda una copia settings.json.aitokenbar-backup); al reiniciarse el límite vuelve la primera regla. Claude Code solo lo lee al iniciar una sesión: las sesiones nuevas cambian solas; en una abierta debes escribir /model y /effort. \"Avisar en las sesiones abiertas\" lo muestra dentro de la sesión en tu siguiente mensaje (añade un hook UserPromptSubmit a Claude Code).", fr: "Quand la limite dépasse un seuil, model et effortLevel sont modifiés dans ~/.claude/settings.json (une copie settings.json.aitokenbar-backup est faite avant le premier changement) ; à la réinitialisation, la première règle revient. Claude Code ne lit ce réglage qu'au démarrage d'une session : les nouvelles sessions basculent seules, dans une session ouverte il faut taper /model et /effort. « Rappeler dans les sessions ouvertes » l'affiche dans la session à votre prochain message (ajoute un hook UserPromptSubmit à Claude Code).", de: "Überschreitet das Limit eine Schwelle, werden model und effortLevel in ~/.claude/settings.json geändert (vor der ersten Änderung wird settings.json.aitokenbar-backup angelegt); nach dem Zurücksetzen gilt wieder die erste Regel. Claude Code liest dies nur beim Start einer Sitzung: Neue Sitzungen wechseln von selbst, in einer offenen musst du /model und /effort eingeben. „In offenen Sitzungen erinnern“ zeigt das bei deiner nächsten Nachricht in der Sitzung an (fügt Claude Code einen UserPromptSubmit-Hook hinzu).", zh: "限额超过阈值时，会修改 ~/.claude/settings.json 中的 model 和 effortLevel（首次修改前会备份为 settings.json.aitokenbar-backup）；限额重置后恢复第一条规则。Claude Code 仅在会话启动时读取该设置：新会话会自动切换，已打开的会话需要手动输入 /model 和 /effort。“在已打开的会话中提醒”会在你下一条消息时于会话内显示提示（会向 Claude Code 添加一个 UserPromptSubmit hook）。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func binding<T>(_ rule: ModelRule, _ path: WritableKeyPath<ModelRule, T>) -> Binding<T> {
        let id = rule.id
        return Binding(get: { (rules.first { $0.id == id } ?? rule)[keyPath: path] },
                set: { value in
                    guard let i = rules.firstIndex(where: { $0.id == id }) else { return }
                    rules[i][keyPath: path] = value
                    rules[i].threshold = min(max(rules[i].threshold, 0), 100)
                    commit()
                })
    }

    private func remove(_ id: UUID) {
        rules.removeAll { $0.id == id }
        commit()
    }

    private func commit() {
        ModelRules.save(rules)
        store.modelRulesChanged()
    }
}
