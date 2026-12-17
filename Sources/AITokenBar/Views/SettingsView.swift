import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @EnvironmentObject var store: UsageStore
    @AppStorage("refreshMinutes") private var refreshMinutes = 5
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system.rawValue
    @AppStorage(PlanLimits.enabledKey) private var planEnabled = true
    @AppStorage(UsageStore.topKey(UsageStore.claudeGroup)) private var claudeOnTop = true
    @AppStorage(Notifier.enabledKey) private var notify = true
    @AppStorage(UsageStore.balanceAlertKey) private var balanceAlert = 2.0
    @AppStorage(Pricing.liveKey) private var livePrices = true
    @AppStorage(Hotkey.key) private var hotkey = Hotkey.Preset.off.rawValue
    /// Açık sekme: 0 Genel, 1 Kaynaklar, 2 Bildirimler ve bütçe.
    @AppStorage("settings.tab") private var tab = 0
    @AppStorage(Budget.dailyKey) private var dailyBudget = 0.0
    @AppStorage(KeepAwake.key) private var keepAwake = false
    @ObservedObject private var awake = KeepAwake.shared
    @State private var lidBusy = false
    @AppStorage(KeepAwake.displayKey) private var keepDisplayOn = false
    @AppStorage(KeepAwake.modeKey) private var keepAwakeMode = KeepAwake.modeAlways
    @AppStorage(Budget.monthlyKey) private var monthlyBudget = 0.0
    @AppStorage(ServiceStatus.enabledKey) private var showStatus = true
    @AppStorage(Ring.colorfulKey) private var colorful = true
    @AppStorage(Ring.paceKey) private var showPace = false
    @AppStorage(MenuBarLabel.showResetKey) private var showReset = false
    @AppStorage(MenuBarLabel.contentKey) private var menuBarContent = MenuBarLabel.Content.both.rawValue
    @AppStorage(MenuBarAnimator.modeKey) private var menuBarMotion = MenuBarAnimator.Mode.refresh.rawValue
    @AppStorage(Updater.autoKey) private var autoUpdate = false
    @ObservedObject private var updater = Updater.shared
    @AppStorage(WindowStarter.enabledKey) private var autoStart = false
    @AppStorage(WindowStarter.messageKey) private var autoStartMessage = WindowStarter.defaultMessage
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text(L("Genel", "General", es: "General", fr: "Général", de: "Allgemein", zh: "通用")).tag(0)
                Text(L("Kaynaklar", "Sources", es: "Fuentes", fr: "Sources", de: "Quellen", zh: "来源")).tag(1)
                Text(L("Bildirimler ve bütçe", "Notifications & budget", es: "Avisos y presupuesto", fr: "Notifications et budget", de: "Mitteilungen & Budget", zh: "通知与预算")).tag(2)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 2)

            switch tab {
            case 0:
            Form {
                Section(L("Genel", "General", es: "General", fr: "Général", de: "Allgemein", zh: "通用")) {
                    Picker(L("Dil", "Language", es: "Idioma", fr: "Langue", de: "Sprache", zh: "语言"), selection: $language) {
                        Text(L("Sistem", "System", es: "Sistema", fr: "Système", de: "System", zh: "跟随系统")).tag(AppLanguage.system.rawValue)
                        ForEach(AppLanguage.allCases.filter { $0 != .system }) { lang in
                            Text(lang.nativeName).tag(lang.rawValue)
                        }
                    }

                    Picker(L("Yenileme aralığı", "Refresh interval", es: "Intervalo de actualización", fr: "Intervalle d'actualisation", de: "Aktualisierungsintervall", zh: "刷新间隔"), selection: $refreshMinutes) {
                        Text(L("1 dakika", "1 minute", es: "1 minuto", fr: "1 minute", de: "1 Minute", zh: "1 分钟")).tag(1)
                        Text(L("5 dakika", "5 minutes", es: "5 minutos", fr: "5 minutes", de: "5 Minuten", zh: "5 分钟")).tag(5)
                        Text(L("15 dakika", "15 minutes", es: "15 minutos", fr: "15 minutes", de: "15 Minuten", zh: "15 分钟")).tag(15)
                        Text(L("30 dakika", "30 minutes", es: "30 minutos", fr: "30 minutes", de: "30 Minuten", zh: "30 分钟")).tag(30)
                    }
                    .onChange(of: refreshMinutes) { _, _ in store.scheduleTimer() }

                    Toggle(L("Girişte otomatik başlat", "Launch at login", es: "Abrir al iniciar sesión", fr: "Ouvrir à la connexion", de: "Bei der Anmeldung öffnen", zh: "登录时启动"), isOn: $launchAtLogin)
                        .onChange(of: launchAtLogin) { _, on in
                            do {
                                if on { try SMAppService.mainApp.register() }
                                else { try SMAppService.mainApp.unregister() }
                            } catch {
                                launchAtLogin = SMAppService.mainApp.status == .enabled
                            }
                        }

                    Toggle(L("Mac'i uyanık tut", "Keep Mac awake", es: "Mantener el Mac activo", fr: "Garder le Mac éveillé", de: "Mac wach halten", zh: "保持 Mac 唤醒"), isOn: $keepAwake)
                        .onChange(of: keepAwake) { _, _ in KeepAwake.shared.apply() }
                    if keepAwake {
                        Picker(L("Ne zaman", "When", es: "Cuándo", fr: "Quand", de: "Wann", zh: "何时"), selection: $keepAwakeMode) {
                            Text(L("Her zaman", "Always", es: "Siempre", fr: "Toujours", de: "Immer", zh: "始终")).tag(KeepAwake.modeAlways)
                            Text(L("Yalnızca AI çalışırken", "Only while AI is working", es: "Solo mientras la IA trabaja", fr: "Seulement quand l'IA travaille", de: "Nur während die KI arbeitet", zh: "仅在 AI 工作时")).tag(KeepAwake.modeWorking)
                        }
                        .onChange(of: keepAwakeMode) { _, _ in KeepAwake.shared.apply() }
                        if keepAwakeMode == KeepAwake.modeWorking {
                            Text(awake.aiWorking
                                 ? L("Şu an: AI çalışıyor, Mac uyanık tutuluyor.", "Now: AI is working, keeping the Mac awake.", es: "Ahora: la IA trabaja, el Mac se mantiene activo.", fr: "Maintenant : l'IA travaille, le Mac est gardé éveillé.", de: "Jetzt: KI arbeitet, Mac wird wach gehalten.", zh: "当前：AI 正在工作，保持 Mac 唤醒。")
                                 : L("Şu an: AI boşta, Mac normal şekilde uyuyabilir.", "Now: AI is idle, the Mac can sleep normally.", es: "Ahora: la IA está inactiva, el Mac puede entrar en reposo.", fr: "Maintenant : l'IA est inactive, le Mac peut se mettre en veille.", de: "Jetzt: KI ist inaktiv, der Mac kann normal schlafen.", zh: "当前：AI 空闲，Mac 可正常睡眠。"))
                                .font(.caption)
                            Text(L("Claude Code, Codex, Gemini, Qwen, Copilot ve Ollama süreçlerinin işlemci kullanımına bakar; iş bittikten 2 dakika sonra bırakır.",
                                   "Watches the CPU use of Claude Code, Codex, Gemini, Qwen, Copilot and Ollama processes; lets go 2 minutes after work stops.", es: "Observa el uso de CPU de los procesos de Claude Code, Codex, Gemini, Qwen, Copilot y Ollama; se libera 2 minutos después de que termine el trabajo.", fr: "Surveille l'utilisation du processeur par Claude Code, Codex, Gemini, Qwen, Copilot et Ollama ; relâche 2 minutes après la fin du travail.", de: "Beobachtet die CPU-Nutzung der Prozesse von Claude Code, Codex, Gemini, Qwen, Copilot und Ollama; gibt 2 Minuten nach Arbeitsende frei.", zh: "监测 Claude Code、Codex、Gemini、Qwen、Copilot 和 Ollama 进程的 CPU 使用；工作停止 2 分钟后释放。"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Toggle(L("Ekranı da açık tut", "Keep the display on too", es: "Mantener también la pantalla encendida", fr: "Garder aussi l'écran allumé", de: "Auch den Bildschirm anlassen", zh: "同时保持显示器开启"), isOn: $keepDisplayOn)
                            .onChange(of: keepDisplayOn) { _, _ in KeepAwake.shared.apply() }
                    }
                    Text(L("Açıkken Mac boşta kalınca uyumaz (caffeinate gibi); uzun süren AI komut satırı işleri yarıda kalmaz. Yalnızca AI Token Bar çalışırken geçerlidir; pilde şarjı daha çabuk bitirir.",
                           "While on, the Mac does not go to sleep when idle (like caffeinate), so long-running AI command-line jobs keep going. It only applies while AI Token Bar is running; on battery it drains faster.", es: "Mientras esté activado, el Mac no entra en reposo por inactividad (como caffeinate), así que los trabajos largos de las herramientas de IA siguen en marcha. Solo se aplica mientras AI Token Bar está abierto; con batería se gasta más rápido.", fr: "Lorsque c'est activé, le Mac ne se met pas en veille par inactivité (comme caffeinate) ; les longues tâches des outils IA continuent. Valable uniquement tant qu'AI Token Bar est ouvert ; sur batterie, elle se vide plus vite.", de: "Solange aktiv, geht der Mac bei Inaktivität nicht in den Ruhezustand (wie caffeinate); lange KI-Kommandozeilenjobs laufen weiter. Gilt nur, solange AI Token Bar läuft; im Akkubetrieb entlädt er sich schneller.", zh: "开启后，Mac 空闲时不会进入睡眠（类似 caffeinate），长时间运行的 AI 命令行任务不会中断。仅在 AI Token Bar 运行时有效；使用电池时耗电更快。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Toggle(L("Kapak kapalıyken de uyanık kal", "Stay awake with the lid closed", es: "Seguir activo con la tapa cerrada", fr: "Rester éveillé capot fermé", de: "Auch bei geschlossenem Deckel wach bleiben", zh: "合上盖子时也保持唤醒"),
                           isOn: Binding(get: { awake.lidAwake }, set: { on in
                               guard !lidBusy, !store.isPreview else { return }
                               lidBusy = true
                               Task { await awake.setLidAwake(on); lidBusy = false }
                           }))
                        .disabled(lidBusy)
                    Text(L("macOS yönetici parolasını sorar. Bu bir sistem ayarıdır: AI Token Bar kapansa da, Mac yeniden başlasa da sen buradan kapatana kadar Mac hiç uyumaz. Kapağı kapalı ve çalışır durumdaki Mac'i çantaya koyma; ısınır ve pili biter.",
                           "macOS asks for the administrator password. This is a system setting: the Mac will not sleep at all until you turn it off here, even if AI Token Bar quits or the Mac restarts. Do not put a running Mac with the lid closed in a bag; it gets hot and the battery drains.", es: "macOS pide la contraseña de administrador. Es un ajuste del sistema: el Mac no entrará en reposo hasta que lo desactives aquí, aunque AI Token Bar se cierre o el Mac se reinicie. No guardes en una bolsa un Mac encendido con la tapa cerrada; se calienta y la batería se agota.", fr: "macOS demande le mot de passe administrateur. C'est un réglage système : le Mac ne se mettra plus en veille tant que vous ne le désactivez pas ici, même si AI Token Bar est fermé ou si le Mac redémarre. Ne mettez pas dans un sac un Mac allumé capot fermé ; il chauffe et la batterie se vide.", de: "macOS fragt nach dem Administratorpasswort. Dies ist eine Systemeinstellung: Der Mac schläft gar nicht mehr, bis du es hier ausschaltest – auch wenn AI Token Bar beendet oder der Mac neu gestartet wird. Stecke einen laufenden Mac mit geschlossenem Deckel nicht in eine Tasche; er wird heiß und der Akku leert sich.", zh: "macOS 会要求输入管理员密码。这是系统设置：在你于此处关闭之前，即使 AI Token Bar 退出或 Mac 重新启动，Mac 都不会睡眠。不要把合盖运行中的 Mac 放进包里；它会发热并耗尽电池。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Toggle(L("Renkli, hareketli halkalar", "Colorful animated rings", es: "Anillos animados en color", fr: "Anneaux animés en couleur", de: "Farbige, animierte Ringe", zh: "彩色动态圆环"), isOn: $colorful)
                    Toggle(L("Halkalarda tempo işareti", "Pace marker on the rings", es: "Marca de ritmo en los anillos", fr: "Repère de rythme sur les anneaux", de: "Tempomarke auf den Ringen", zh: "圆环上的进度标记"), isOn: $showPace)
                    Text(L("Her halkada, sürenin ne kadarının geçtiğini gösteren küçük bir çentik çıkar. Renkli yay çentiğin ilerisindeyse limit sıfırlanmadan dolacak hızda kullanıyorsun demektir.",
                           "Each ring gets a small notch showing how much of the window has passed. If the colored arc is ahead of the notch, you are using the limit faster than it resets.", es: "Cada anillo muestra una pequeña marca con la parte del periodo ya transcurrida. Si el arco de color va por delante de la marca, consumes el límite más rápido de lo que se reinicia.", fr: "Chaque anneau affiche un petit repère indiquant la part de la période écoulée. Si l'arc coloré dépasse le repère, vous consommez la limite plus vite qu'elle ne se réinitialise.", de: "Jeder Ring erhält eine kleine Marke, die zeigt, wie viel des Zeitfensters vergangen ist. Liegt der farbige Bogen vor der Marke, verbrauchst du das Limit schneller, als es zurückgesetzt wird.", zh: "每个圆环上会出现一个小标记，表示时间窗口已过去多少。彩色弧线超过标记，说明用量消耗得比重置更快。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Picker(L("Menü çubuğunda göster", "Show in the menu bar", es: "Mostrar en la barra de menús", fr: "Afficher dans la barre des menus", de: "In der Menüleiste anzeigen", zh: "在菜单栏显示"), selection: $menuBarContent) {
                        Text(L("İki limit", "Both limits", es: "Ambos límites", fr: "Les deux limites", de: "Beide Limits", zh: "两个限额")).tag(MenuBarLabel.Content.both.rawValue)
                        Text(L("Yalnızca ilk limit (5 saat)", "First limit only (5 hours)", es: "Solo el primer límite (5 h)", fr: "Première limite seulement (5 h)", de: "Nur erstes Limit (5 Std.)", zh: "仅第一个限额（5 小时）")).tag(MenuBarLabel.Content.first.rawValue)
                        Text(L("Yalnızca ikinci limit (hafta)", "Second limit only (week)", es: "Solo el segundo límite (semana)", fr: "Deuxième limite seulement (semaine)", de: "Nur zweites Limit (Woche)", zh: "仅第二个限额（本周）")).tag(MenuBarLabel.Content.second.rawValue)
                        Text(L("Yalnızca halkalar", "Rings only", es: "Solo los anillos", fr: "Anneaux seulement", de: "Nur Ringe", zh: "仅圆环")).tag(MenuBarLabel.Content.rings.rawValue)
                    }
                    Toggle(L("Menü çubuğunda sıfırlanmaya kalan süre", "Time until reset in the menu bar", es: "Tiempo hasta el reinicio en la barra de menús", fr: "Temps avant réinitialisation dans la barre des menus", de: "Zeit bis zum Reset in der Menüleiste", zh: "在菜单栏显示距重置的时间"), isOn: $showReset)
                    Text(L("Yüzdelerin yanına ilk limitin (5 saat) sıfırlanmasına kalan süre yazılır: \"2:14\" = 2 saat 14 dakika.",
                           "Adds the time left until the first limit (5 hours) resets next to the percentages: \"2:14\" = 2 hours 14 minutes.", es: "Añade junto a los porcentajes el tiempo que falta para que se reinicie el primer límite (5 horas): \"2:14\" = 2 horas 14 minutos.", fr: "Ajoute à côté des pourcentages le temps restant avant la réinitialisation de la première limite (5 heures) : \"2:14\" = 2 heures 14 minutes.", de: "Zeigt neben den Prozentwerten die Zeit bis zum Reset des ersten Limits (5 Stunden): \"2:14\" = 2 Stunden 14 Minuten.", zh: "在百分比旁显示第一个限额（5 小时）距重置的时间：\"2:14\" = 2 小时 14 分钟。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Picker(L("Menü çubuğu ikonu", "Menu bar icon", es: "Icono de la barra de menús", fr: "Icône de la barre des menus", de: "Menüleistensymbol", zh: "菜单栏图标"), selection: $menuBarMotion) {
                        Text(L("Tek renk", "Monochrome", es: "Monocromo", fr: "Monochrome", de: "Einfarbig", zh: "单色")).tag(MenuBarAnimator.Mode.off.rawValue)
                        Text(L("Renkli, yenilenince hareketli", "Colorful, animates on refresh", es: "En color, animado al actualizar", fr: "En couleur, animé à l'actualisation", de: "Farbig, bei Aktualisierung animiert", zh: "彩色，刷新时有动画")).tag(MenuBarAnimator.Mode.refresh.rawValue)
                        Text(L("Renkli, sürekli hareketli", "Colorful, always animated", es: "En color, siempre animado", fr: "En couleur, toujours animé", de: "Farbig, immer animiert", zh: "彩色，持续动画")).tag(MenuBarAnimator.Mode.always.rawValue)
                    }
                    Text(L("Sürekli hareket yaklaşık %2 işlemci kullanır; \"yenilenince\" seçeneğinde ikon yalnızca veri yenilendiğinde birkaç saniye döner.",
                           "Always-on animation uses about 2% CPU; with \"on refresh\" the icon only turns for a few seconds when the data refreshes.", es: "La animación continua usa alrededor de un 2 % de CPU; con \"al actualizar\" el icono solo gira unos segundos cuando se actualizan los datos.", fr: "L'animation continue utilise environ 2 % du processeur ; avec « à l'actualisation », l'icône ne tourne que quelques secondes quand les données sont actualisées.", de: "Die Daueranimation braucht etwa 2 % CPU; bei „bei Aktualisierung“ dreht sich das Symbol nur einige Sekunden, wenn die Daten aktualisiert werden.", zh: "持续动画约占用 2% 的处理器；选择“刷新时”则图标只在数据刷新时转动几秒。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Toggle(L("Servis kesintilerini göster", "Show service incidents", es: "Mostrar incidencias del servicio", fr: "Afficher les incidents de service", de: "Dienststörungen anzeigen", zh: "显示服务故障"), isOn: $showStatus)
                        .onChange(of: showStatus) { _, _ in Task { await store.refresh() } }

                    Picker(L("Pencereyi açan kısayol", "Shortcut to open the popover", es: "Atajo para abrir la ventana", fr: "Raccourci pour ouvrir la fenêtre", de: "Kurzbefehl zum Öffnen", zh: "打开窗口的快捷键"), selection: $hotkey) {
                        ForEach(Hotkey.Preset.allCases) { preset in Text(preset.title).tag(preset.rawValue) }
                    }
                    .onChange(of: hotkey) { _, _ in Hotkey.shared.apply() }

                    Toggle(L("Güncel model fiyatlarını indir", "Download current model prices", es: "Descargar precios actuales de modelos", fr: "Télécharger les prix actuels des modèles", de: "Aktuelle Modellpreise laden", zh: "下载最新模型价格"), isOn: $livePrices)
                        .onChange(of: livePrices) { _, _ in Task { await store.refresh() } }
                    Text(L("Tahmini maliyet için herkese açık bir fiyat listesi (GitHub'daki LiteLLM dosyası) birkaç günde bir indirilir. Yalnızca dosya istenir; kullanım verin gönderilmez. Kapalıyken yalnızca yerleşik, daha eski fiyatlar kullanılır.",
                           "For cost estimates, a public price list (the LiteLLM file on GitHub) is downloaded every few days. Only the file is requested; none of your usage is sent. When off, only the built-in, older prices are used.", es: "Para estimar costes se descarga cada pocos días una lista pública de precios (el archivo de LiteLLM en GitHub). Solo se solicita el archivo; no se envía tu uso. Desactivado, solo se usan los precios integrados, más antiguos.", fr: "Pour estimer les coûts, une liste publique de prix (le fichier LiteLLM sur GitHub) est téléchargée tous les quelques jours. Seul le fichier est demandé ; votre utilisation n'est pas envoyée. Désactivé, seuls les prix intégrés, plus anciens, sont utilisés.", de: "Für Kostenschätzungen wird alle paar Tage eine öffentliche Preisliste (die LiteLLM-Datei auf GitHub) geladen. Es wird nur die Datei abgerufen; deine Nutzung wird nicht gesendet. Ausgeschaltet gelten nur die eingebauten, älteren Preise.", zh: "为估算费用，每隔几天会下载一份公开的价格表（GitHub 上的 LiteLLM 文件）。仅请求该文件，不会发送你的用量。关闭后只使用内置的较旧价格。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section(L("Güncelleme", "Updates", es: "Actualizaciones", fr: "Mises à jour", de: "Updates", zh: "更新")) {
                    Toggle(L("Güncellemeleri otomatik yükle", "Install updates automatically", es: "Instalar actualizaciones automáticamente", fr: "Installer les mises à jour automatiquement", de: "Updates automatisch installieren", zh: "自动安装更新"), isOn: $autoUpdate)
                        .onChange(of: autoUpdate) { _, on in if on { Task { await updater.check() } } }
                    HStack {
                        if let v = updater.available {
                            Button(L("Güncelle (\(v))", "Update (\(v))", es: "Actualizar (\(v))", fr: "Mettre à jour (\(v))", de: "Aktualisieren (\(v))", zh: "更新 (\(v))")) { Task { await updater.install() } }
                                .disabled(updater.isWorking)
                        } else {
                            Button(L("Şimdi denetle", "Check now", es: "Comprobar ahora", fr: "Vérifier maintenant", de: "Jetzt prüfen", zh: "立即检查")) { Task { await updater.check(manual: true) } }
                                .disabled(updater.isWorking)
                        }
                        Text(updater.status ?? L("Sürüm \(updater.current)", "Version \(updater.current)", es: "Versión \(updater.current)", fr: "Version \(updater.current)", de: "Version \(updater.current)", zh: "版本 \(updater.current)"))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }

                Section {
                    Link(destination: URL(string: "https://github.com/sponsors/serefkaynak")!) {
                        Label(L("Geliştirmeyi destekle", "Support development", es: "Apoyar el desarrollo", fr: "Soutenir le développement", de: "Entwicklung unterstützen", zh: "支持开发"), systemImage: "heart")
                    }
                    Text(L("AI Token Bar ücretsiz ve açık kaynak. İşine yarıyorsa GitHub Sponsors üzerinden destek olabilirsin.", "AI Token Bar is free and open source. If it is useful to you, you can support it through GitHub Sponsors.", es: "AI Token Bar es gratis y de código abierto. Si te resulta útil, puedes apoyarlo en GitHub Sponsors.", fr: "AI Token Bar est gratuit et open source. S'il vous est utile, vous pouvez le soutenir via GitHub Sponsors.", de: "AI Token Bar ist kostenlos und Open Source. Wenn es dir nützt, kannst du es über GitHub Sponsors unterstützen.", zh: "AI Token Bar 免费且开源。如果它对你有用，可以通过 GitHub Sponsors 支持它。"))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)

            case 1:
            Form {
                Section(L("Claude plan limitleri", "Claude plan limits", es: "Límites del plan de Claude", fr: "Limites du forfait Claude", de: "Limits des Claude-Plans", zh: "Claude 套餐限额")) {
                    Toggle(L("Etkin", "Enabled", es: "Activado", fr: "Activé", de: "Aktiviert", zh: "启用"), isOn: $planEnabled)
                        .onChange(of: planEnabled) { _, _ in Task { await store.refresh(force: true) } }
                    Toggle(L("Açılır pencerede en üstte göster", "Show at the top of the popover", es: "Mostrar arriba en la ventana", fr: "Afficher en haut de la fenêtre", de: "Oben im Fenster anzeigen", zh: "在弹出窗口顶部显示"), isOn: $claudeOnTop)
                        .onChange(of: claudeOnTop) { _, _ in store.layoutChanged() }
                        .disabled(!planEnabled)
                    Text(L("Menü çubuğundaki halkaların kaynağı: 5 saatlik ve haftalık limitin yüzde kaçı kullanıldı. Claude Code'un Keychain'deki oturumu okunur (macOS izin ister) ve yalnızca api.anthropic.com'a gönderilir. Resmi olmayan uç nokta, bozulabilir.",
                           "The source of the menu bar rings: how much of the 5-hour and weekly limits has been used. The Claude Code session in the Keychain is read (macOS asks for permission) and sent only to api.anthropic.com. Unofficial endpoint, may break.", es: "El origen de los anillos de la barra de menús: qué porcentaje de los límites de 5 horas y semanal se ha usado. Se lee la sesión de Claude Code del llavero (macOS pide permiso) y solo se envía a api.anthropic.com. Endpoint no oficial, puede dejar de funcionar.", fr: "La source des anneaux de la barre des menus : la part utilisée des limites de 5 heures et hebdomadaire. La session Claude Code du trousseau est lue (macOS demande l'autorisation) et envoyée uniquement à api.anthropic.com. Point d'accès non officiel, peut cesser de fonctionner.", de: "Die Quelle der Ringe in der Menüleiste: wie viel vom 5-Stunden- und vom Wochenlimit verbraucht ist. Die Claude-Code-Sitzung im Schlüsselbund wird gelesen (macOS fragt nach Erlaubnis) und nur an api.anthropic.com gesendet. Inoffizieller Endpunkt, kann ausfallen.", zh: "菜单栏圆环的数据来源：5 小时限额和每周限额已使用的百分比。会读取钥匙串中的 Claude Code 会话（macOS 会请求许可），并且只发送到 api.anthropic.com。非官方接口，可能失效。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let err = store.planError {
                        Text(err).font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section(L("5 saatlik pencereyi otomatik başlat", "Auto-start the 5-hour window", es: "Iniciar automáticamente la ventana de 5 horas", fr: "Démarrer automatiquement la fenêtre de 5 heures", de: "5-Stunden-Fenster automatisch starten", zh: "自动开始 5 小时窗口")) {
                    Toggle(L("Süre dolunca yeni pencereyi başlat", "Start a new window when the time runs out", es: "Iniciar una nueva ventana cuando se acabe el tiempo", fr: "Démarrer une nouvelle fenêtre à la fin du délai", de: "Neues Fenster starten, wenn die Zeit abgelaufen ist", zh: "时间用完后开始新窗口"), isOn: $autoStart)
                        .onChange(of: autoStart) { _, _ in store.scheduleAutoStart() }
                        .disabled(!planEnabled)
                    TextField(L("Gönderilecek mesaj", "Message to send", es: "Mensaje que se enviará", fr: "Message à envoyer", de: "Zu sendende Nachricht", zh: "要发送的消息"), text: $autoStartMessage)
                    HStack {
                        Button(store.isStartingWindow ? L("Gönderiliyor…", "Sending…", es: "Enviando…", fr: "Envoi…", de: "Wird gesendet…", zh: "正在发送…") : L("Şimdi gönder", "Send now", es: "Enviar ahora", fr: "Envoyer maintenant", de: "Jetzt senden", zh: "立即发送")) {
                            Task { await store.startWindow() }
                        }
                        .disabled(store.isStartingWindow)
                        if let status = store.autoStartStatus {
                            Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    Text(L("5 saatlik süre dolduğunda Claude Code'a (claude -p, Haiku modeli) bu kısa mesaj gönderilir; böylece yeni 5 saat hemen saymaya başlar. Her mesaj limitinden çok az bir pay harcar. Mac uyurken gönderilemez; uyanınca gönderilir. Plan limitleri açık olmalı.",
                           "When the 5-hour window ends, this short message is sent to Claude Code (claude -p, Haiku model) so the next 5 hours start counting right away. Each message uses a tiny share of your limit. It cannot be sent while the Mac is asleep; it is sent on wake. Plan limits must be enabled.", es: "Cuando termina la ventana de 5 horas, se envía este mensaje breve a Claude Code (claude -p, modelo Haiku) para que las siguientes 5 horas empiecen a contar enseguida. Cada mensaje consume una parte mínima de tu límite. No se puede enviar con el Mac en reposo; se envía al reactivarse. Los límites del plan deben estar activados.", fr: "À la fin de la fenêtre de 5 heures, ce court message est envoyé à Claude Code (claude -p, modèle Haiku) afin que les 5 heures suivantes commencent à compter aussitôt. Chaque message consomme une part infime de votre limite. Il ne peut pas être envoyé pendant la veille du Mac ; il l'est au réveil. Les limites du forfait doivent être activées.", de: "Wenn das 5-Stunden-Fenster endet, wird diese kurze Nachricht an Claude Code gesendet (claude -p, Haiku-Modell), damit die nächsten 5 Stunden sofort zu laufen beginnen. Jede Nachricht verbraucht einen winzigen Teil deines Limits. Im Ruhezustand des Mac kann nicht gesendet werden; das geschieht beim Aufwachen. Die Plan-Limits müssen aktiviert sein.", zh: "5 小时窗口结束时，会向 Claude Code（claude -p，Haiku 模型）发送这条简短消息，让下一个 5 小时立即开始计时。每条消息只占用极少的限额。Mac 睡眠时无法发送，唤醒后会发送。必须启用套餐限额。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ModelRulesSection()

                ForEach(ProviderID.allCases) { id in
                    ProviderSettingsSection(id: id)
                }
            }
            .formStyle(.grouped)

            default:
            Form {
                Section(L("Bildirimler", "Notifications", es: "Notificaciones", fr: "Notifications", de: "Mitteilungen", zh: "通知")) {
                    Toggle(L("Limit dolmak üzereyken bildir", "Notify when a limit is almost used up", es: "Avisar cuando un límite esté a punto de agotarse", fr: "Prévenir quand une limite est presque épuisée", de: "Benachrichtigen, wenn ein Limit fast aufgebraucht ist", zh: "限额即将用完时通知"), isOn: $notify)
                        .onChange(of: notify) { _, on in if on { Task { await Notifier.shared.requestPermission() } } }
                    Button(L("Deneme bildirimi gönder", "Send a test notification", es: "Enviar notificación de prueba", fr: "Envoyer une notification de test", de: "Testmitteilung senden", zh: "发送测试通知")) {
                        Task {
                            await Notifier.shared.requestPermission()
                            Notifier.shared.post(title: "AI Token Bar", body: L("Bildirimler çalışıyor.", "Notifications are working.", es: "Las notificaciones funcionan.", fr: "Les notifications fonctionnent.", de: "Mitteilungen funktionieren.", zh: "通知工作正常。"))
                        }
                    }
                    Picker(L("Bakiye şunun altına inince bildir", "Notify when a balance drops below", es: "Avisar cuando un saldo baje de", fr: "Notifier quand un solde passe sous", de: "Melden, wenn ein Guthaben fällt unter", zh: "余额低于以下金额时通知"), selection: $balanceAlert) {
                        Text(L("Kapalı", "Off", es: "Desactivado", fr: "Désactivé", de: "Aus", zh: "关闭")).tag(0.0)
                        ForEach([1.0, 2.0, 5.0, 10.0, 20.0], id: \.self) { v in Text(Fmt.usd(v)).tag(v) }
                    }
                    Text(L("Açık olan her limit (Claude, ChatGPT, Copilot) %80 ve %95'e ulaşınca, ayrıca uyarı verilmiş bir limit sıfırlanınca bildirim gelir. Bakiye uyarısı DeepSeek ve OpenRouter için geçerlidir. İlk seferde macOS izin ister.",
                           "You get a notification when any enabled limit (Claude, ChatGPT, Copilot) reaches 80% and 95%, and when a limit you were warned about resets. The balance alert applies to DeepSeek and OpenRouter. macOS asks for permission the first time.", es: "Recibirás un aviso cuando cualquier límite activo (Claude, ChatGPT, Copilot) llegue al 80 % y al 95 %, y cuando se reinicie un límite del que se te avisó. El aviso de saldo se aplica a DeepSeek y OpenRouter. macOS pide permiso la primera vez.", fr: "Vous êtes notifié quand une limite active (Claude, ChatGPT, Copilot) atteint 80 % et 95 %, et quand une limite signalée est réinitialisée. L'alerte de solde concerne DeepSeek et OpenRouter. macOS demande l'autorisation la première fois.", de: "Du wirst benachrichtigt, wenn ein aktives Limit (Claude, ChatGPT, Copilot) 80 % und 95 % erreicht und wenn ein gemeldetes Limit zurückgesetzt wird. Die Guthabenwarnung gilt für DeepSeek und OpenRouter. macOS fragt beim ersten Mal nach der Erlaubnis.", zh: "任何已启用的限额（Claude、ChatGPT、Copilot）达到 80% 和 95% 时，以及已提醒过的限额重置时，会发送通知。余额提醒适用于 DeepSeek 和 OpenRouter。首次使用时 macOS 会请求权限。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .disabled(!Notifier.available)

                Section(L("Bütçe", "Budget", es: "Presupuesto", fr: "Budget", de: "Budget", zh: "预算")) {
                    TextField(L("Günlük bütçe ($)", "Daily budget ($)", es: "Presupuesto diario ($)", fr: "Budget quotidien ($)", de: "Tagesbudget ($)", zh: "每日预算 ($)"), value: $dailyBudget, format: .number.precision(.fractionLength(0...2)))
                    TextField(L("Aylık bütçe ($)", "Monthly budget ($)", es: "Presupuesto mensual ($)", fr: "Budget mensuel ($)", de: "Monatsbudget ($)", zh: "每月预算 ($)"), value: $monthlyBudget, format: .number.precision(.fractionLength(0...2)))
                    Text(L("0 = kapalı. Bütçe, tahmini maliyetle (API karşılığı) kıyaslanır; abonelikle kullanımda bu gerçek fatura değildir. Açılır pencerede bütçenin ne kadarının harcandığı görünür; %80 ve %100'de bildirim gelir.",
                           "0 = off. The budget is compared with the estimated cost (API equivalent); with a subscription this is not your actual bill. The popover shows how much of the budget is spent; you are notified at 80% and 100%.", es: "0 = desactivado. El presupuesto se compara con el coste estimado (equivalente en API); con una suscripción no es tu factura real. La ventana muestra cuánto se ha gastado; se avisa al 80 % y al 100 %.", fr: "0 = désactivé. Le budget est comparé au coût estimé (équivalent API) ; avec un abonnement, ce n'est pas votre facture réelle. La fenêtre montre la part dépensée ; notification à 80 % et 100 %.", de: "0 = aus. Das Budget wird mit den geschätzten Kosten (API-Gegenwert) verglichen; mit einem Abo ist das nicht deine tatsächliche Rechnung. Das Fenster zeigt den verbrauchten Anteil; Meldung bei 80 % und 100 %.", zh: "0 = 关闭。预算与估算费用（按 API 价格）比较；使用订阅时这并非实际账单。弹出窗口会显示预算已用多少；达到 80% 和 100% 时通知。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)
            }
        }
        .id(language)
        .frame(width: 480, height: 640)
        .onChange(of: dailyBudget) { _, _ in store.layoutChanged() }
        .onChange(of: monthlyBudget) { _, _ in store.layoutChanged() }
        .onChange(of: language) { _, _ in
            SettingsWindowController.shared.retitle()
            updater.languageChanged()
            store.languageChanged()
        }
    }
}

struct ProviderSettingsSection: View {
    let id: ProviderID
    @EnvironmentObject var store: UsageStore
    @AppStorage private var enabled: Bool
    @AppStorage private var onTop: Bool
    @State private var secret = ""
    @State private var saved = false

    init(id: ProviderID) {
        self.id = id
        _enabled = AppStorage(wrappedValue: id == .claudeCode, "enabled.\(id.rawValue)")
        _onTop = AppStorage(wrappedValue: false, UsageStore.topKey(id.rawValue))
    }

    var body: some View {
        Section {
            Toggle(L("Etkin", "Enabled", es: "Activado", fr: "Activé", de: "Aktiviert", zh: "启用"), isOn: $enabled)
                .onChange(of: enabled) { _, _ in Task { await store.refresh() } }
            Toggle(L("Açılır pencerede en üstte göster", "Show at the top of the popover", es: "Mostrar arriba en la ventana", fr: "Afficher en haut de la fenêtre", de: "Oben im Fenster anzeigen", zh: "在弹出窗口顶部显示"), isOn: $onTop)
                .onChange(of: onTop) { _, _ in store.layoutChanged() }
                .disabled(!enabled)

            if id.needsSecret {
                SecureField(id.secretLabel, text: $secret)
                    .onChange(of: secret) { _, _ in saved = false }
                HStack {
                    Button(L("Kaydet", "Save", es: "Guardar", fr: "Enregistrer", de: "Sichern", zh: "保存")) {
                        Keychain.set(secret.trimmingCharacters(in: .whitespacesAndNewlines), for: id.rawValue)
                        saved = true
                        Task { await store.refresh() }
                    }
                    if saved {
                        Text(L("Kaydedildi", "Saved", es: "Guardado", fr: "Enregistré", de: "Gesichert", zh: "已保存")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Text(id.hint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let err = store.snapshots[id]?.error {
                VStack(alignment: .leading, spacing: 6) {
                    Text(err).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    FixButton(id: id, showsLabel: true).font(.callout)
                }
            }
        } header: {
            Text(id.displayName)
        }
        .onAppear {
            // Anahtar yalnızca anahtar isteyen kaynak için okunur.
            if id.needsSecret, !store.isPreview { secret = Keychain.get(id.rawValue) ?? "" }
        }
    }
}
