import SwiftUI

/// Ayarlar → Genel: menü çubuğu simgesinin hangi olaylarda hareket edeceği.
/// Her satırın sonundaki düğme o animasyonu gerçek simgede bir kez oynatır.
struct IconAnimationSection: View {
    @AppStorage(MenuBarAnimator.modeKey) private var motion = MenuBarAnimator.Mode.refresh.rawValue
    @AppStorage(MenuBarAnimator.changeKey) private var change = true
    @AppStorage(MenuBarAnimator.levelsKey) private var levels = true
    @AppStorage(MenuBarAnimator.colorsKey) private var colors = true
    @AppStorage(MenuBarAnimator.resetKey) private var reset = true
    @AppStorage(MenuBarAnimator.progressKey) private var progress = true
    @AppStorage(MenuBarAnimator.errorKey) private var error = true
    @AppStorage(MenuBarAnimator.badgeKey) private var badge = true
    @AppStorage(MenuBarAnimator.workingKey) private var working = false
    @AppStorage(MenuBarAnimator.doneKey) private var done = false
    @AppStorage(MenuBarAnimator.modelKey) private var model = false
    @AppStorage(MenuBarAnimator.repeatKey) private var repeats = IconClip.defaultRepeats
    @AppStorage(MenuBarAnimator.styleKey) private var style = MenuBarAnimator.styleBold

    private var monochrome: Bool { motion == MenuBarAnimator.Mode.off.rawValue }

    var body: some View {
        Section(L("Menü çubuğu animasyonları", "Menu bar animations", es: "Animaciones de la barra de menús", fr: "Animations de la barre des menus", de: "Animationen in der Menüleiste", zh: "菜单栏动画")) {
            if monochrome {
                note(L("İkon \"Tek renk\" seçiliyken animasyon oynamaz; yalnızca köşe rozeti gösterilir. Animasyonlar için yukarıdan renkli ikonu seç.",
                       "With the \"Monochrome\" icon nothing animates; only the corner badge is shown. Choose a colorful icon above to use animations.",
                       es: "Con el icono \"Monocromo\" no hay animaciones; solo se muestra el distintivo de la esquina. Elige arriba un icono en color para usarlas.",
                       fr: "Avec l'icône « Monochrome », rien n'est animé ; seule la pastille d'angle s'affiche. Choisissez une icône en couleur ci-dessus pour les animations.",
                       de: "Beim Symbol „Einfarbig“ wird nichts animiert; nur der Punkt in der Ecke erscheint. Wähle oben ein farbiges Symbol, um Animationen zu nutzen.",
                       zh: "选择“单色”图标时不会播放动画，只显示角标。要使用动画，请在上方选择彩色图标。"))
            }

            Picker(L("Görünüm", "Look", es: "Aspecto", fr: "Apparence", de: "Darstellung", zh: "外观"), selection: $style) {
                Text(L("Belirgin", "Bold", es: "Llamativo", fr: "Marqué", de: "Auffällig", zh: "醒目")).tag(MenuBarAnimator.styleBold)
                Text(L("Sade", "Subtle", es: "Discreto", fr: "Discret", de: "Dezent", zh: "低调")).tag(MenuBarAnimator.styleSubtle)
            }
            .pickerStyle(.segmented)
            .disabled(monochrome)
            note(L("Belirgin: sayılar da canlanır. Değişen sayının arkasında renkli bir şerit belirir, rakamlar sayaç gibi döner, halka boşalıp bir ışıkla baştan dolar, sonra sayı ve ikon zıplar; AI durduğunda ikonun yerini yeşil bir onay dairesi alır. Sade: yalnızca halkalar hareket eder (yay kayar, halka nabız atar).",
                   "Bold: the numbers animate too. A colored strip appears behind the number that changed, the digits roll like a counter, the ring empties and a light fills it up again, then the number and the icon bounce; when the AI tool stops, a green check disc takes the icon's place. Subtle: only the rings move (the arc glides, the ring pulses).",
                   es: "Llamativo: los números también se animan. Aparece una franja de color detrás del número que cambió, las cifras giran como un contador, el anillo se vacía y una luz lo vuelve a llenar, y después el número y el icono rebotan; cuando la herramienta de IA se detiene, un disco verde con una marca ocupa el lugar del icono. Discreto: solo se mueven los anillos (el arco se desliza, el anillo late).",
                   fr: "Marqué : les nombres s'animent aussi. Une bande colorée apparaît derrière le nombre qui a changé, les chiffres défilent comme un compteur, l'anneau se vide puis une lumière le remplit à nouveau, ensuite le nombre et l'icône rebondissent ; quand l'outil d'IA s'arrête, un disque vert avec une coche remplace l'icône. Discret : seuls les anneaux bougent (l'arc glisse, l'anneau pulse).",
                   de: "Auffällig: Auch die Zahlen bewegen sich. Hinter der geänderten Zahl erscheint ein farbiger Streifen, die Ziffern rollen wie bei einem Zählwerk, der Ring leert sich und ein Licht füllt ihn neu, danach hüpfen Zahl und Symbol; stoppt das KI-Werkzeug, tritt eine grüne Scheibe mit Häkchen an die Stelle des Symbols. Dezent: Nur die Ringe bewegen sich (der Bogen gleitet, der Ring pulsiert).",
                   zh: "醒目：数字也会动。发生变化的数字后面会出现彩色底条，数字像计数器一样滚动，圆环先清空再由一道光重新填满，随后数字和图标弹跳；AI 工具停止时，图标位置会出现带对勾的绿色圆盘。低调：只有圆环在动（圆弧滑动、圆环跳动）。"))

            Picker(L("Tekrar sayısı", "Repeats", es: "Repeticiones", fr: "Répétitions", de: "Wiederholungen", zh: "重复次数"), selection: $repeats) {
                ForEach(Array(IconClip.repeatRange), id: \.self) { n in Text("\(n)×").tag(n) }
            }
            .pickerStyle(.segmented)
            .disabled(monochrome)
            note(L("Her animasyonun vurgusu (nabız, parıltı, sarsıntı, onay işareti) art arda kaç kez oynar. Çok tekrar daha kolay fark edilir ama daha uzun sürer ve biraz daha çok işlemci kullanır. 2× seçiliyken bir animasyon belirgin görünümde yaklaşık 2–5 saniye, sade görünümde 2–4 saniye sürer.",
                   "How many times in a row each animation plays its emphasis (pulse, sparkle, shake, check mark). More repeats are easier to notice but take longer and use a little more CPU. At 2× an animation lasts about 2–5 seconds in the Bold look and 2–4 seconds in the Subtle look.",
                   es: "Cuántas veces seguidas reproduce cada animación su énfasis (latido, destello, sacudida, marca de verificación). Más repeticiones se notan mejor, pero duran más y usan algo más de CPU. Con 2×, una animación dura unos 2–5 segundos en el aspecto llamativo y 2–4 segundos en el discreto.",
                   fr: "Combien de fois de suite chaque animation joue son accent (pulsation, étincelle, secousse, coche). Plus de répétitions se remarquent mieux, mais durent plus longtemps et utilisent un peu plus le processeur. Avec 2×, une animation dure environ 2 à 5 secondes en apparence marquée et 2 à 4 secondes en apparence discrète.",
                   de: "Wie oft hintereinander jede Animation ihre Betonung (Puls, Funkeln, Schütteln, Häkchen) abspielt. Mehr Wiederholungen fallen eher auf, dauern aber länger und brauchen etwas mehr CPU. Bei 2× dauert eine Animation in der auffälligen Darstellung etwa 2–5 Sekunden, in der dezenten 2–4 Sekunden.",
                   zh: "每个动画的强调部分（跳动、闪烁、抖动、对勾）连续播放的次数。次数越多越容易注意到，但时间更长、占用处理器略多。选择 2× 时，一个动画在醒目外观下约 2–5 秒，在低调外观下约 2–4 秒。"))

            row($change, .change,
                L("Veri değişince", "When the data changes", es: "Cuando cambian los datos", fr: "Quand les données changent", de: "Wenn sich die Daten ändern", zh: "数据变化时"),
                L("Bir yüzde değiştiğinde oynar: değişen sayı ve halkası canlanır. Yalnızca yeni kullanım geldiyse renkler bir kez döner. Değişen bir şey yoksa ikon kıpırdamaz.",
                  "Plays when a percentage changes: the number that changed and its ring come alive. If only new usage arrived the colors turn once. If nothing changed the icon stays still.",
                  es: "Se reproduce cuando cambia un porcentaje: el número que cambió y su anillo cobran vida. Si solo llegó uso nuevo, los colores giran una vez. Si nada cambió, el icono no se mueve.",
                  fr: "Se joue quand un pourcentage change : le nombre concerné et son anneau s'animent. Si seule une nouvelle utilisation est arrivée, les couleurs tournent une fois. Sans changement, l'icône reste immobile.",
                  de: "Wird abgespielt, wenn sich ein Prozentwert ändert: Die betroffene Zahl und ihr Ring werden lebendig. Kam nur neue Nutzung hinzu, drehen sich die Farben einmal. Ohne Änderung bleibt das Symbol ruhig.",
                  zh: "百分比变化时播放：发生变化的数字和它的圆环会动起来。只有新用量时颜色转动一次。没有变化时图标保持不动。"))

            row($levels, .levels,
                L("Limit eşiklerinde uyar (%80, %95, %100)", "Warn at limit thresholds (80%, 95%, 100%)", es: "Avisar en los umbrales (80 %, 95 %, 100 %)", fr: "Alerter aux seuils (80 %, 95 %, 100 %)", de: "An Schwellen warnen (80 %, 95 %, 100 %)", zh: "到达阈值时提醒（80%、95%、100%）"),
                L("Bir limit eşiği aştığında halkası art arda nabız atar. Önizleme düğmesi sırayla üç eşiği gösterir.",
                  "When a limit crosses a threshold its ring pulses several times. The preview button cycles through the three thresholds.",
                  es: "Cuando un límite cruza un umbral, su anillo late varias veces. El botón de vista previa recorre los tres umbrales.",
                  fr: "Quand une limite franchit un seuil, son anneau pulse plusieurs fois. Le bouton d'aperçu parcourt les trois seuils.",
                  de: "Überschreitet ein Limit eine Schwelle, pulsiert sein Ring mehrmals. Die Vorschau zeigt die drei Schwellen nacheinander.",
                  zh: "限额越过阈值时，对应圆环连续跳动几次。预览按钮依次演示三个阈值。"))

            plain($colors,
                  L("Dolan halkayı renklendir", "Tint a ring as it fills up", es: "Teñir el anillo al llenarse", fr: "Teinter l'anneau qui se remplit", de: "Ring beim Füllen einfärben", zh: "圆环变满时着色"),
                  L("%80'den sonra turuncu, %95'ten sonra kırmızı kalır; limit dolunca soluk kırmızı olur. Animasyon değil, ikonun duran hali.",
                    "Stays amber from 80% and red from 95%; faded red once the limit is used up. Not an animation, just how the icon rests.",
                    es: "Queda ámbar desde el 80 % y rojo desde el 95 %; rojo apagado cuando el límite se agota. No es una animación, sino el aspecto en reposo.",
                    fr: "Reste ambre à partir de 80 % et rouge à partir de 95 % ; rouge estompé quand la limite est épuisée. Pas une animation, juste l'aspect au repos.",
                    de: "Bleibt ab 80 % gelb und ab 95 % rot; blasses Rot, wenn das Limit aufgebraucht ist. Keine Animation, sondern der Ruhezustand.",
                    zh: "80% 起保持琥珀色，95% 起保持红色；限额用完后变为淡红色。这不是动画，而是图标的静止外观。"))

            row($reset, .reset,
                L("Limit sıfırlanınca", "When a limit resets", es: "Cuando un límite se reinicia", fr: "Quand une limite se réinitialise", de: "Wenn ein Limit zurückgesetzt wird", zh: "限额重置时"),
                L("Yay yavaşça geri sarılır, ardından parıltı çıkar. Her pencere için yalnızca bir kez, sıfırlanma saati gerçekten geçtiyse.",
                  "The arc slowly unwinds, then sparkles. Only once per window, and only after the reset time has really passed.",
                  es: "El arco se rebobina lentamente y luego destella. Solo una vez por ventana, y solo cuando la hora de reinicio ya pasó de verdad.",
                  fr: "L'arc se rembobine lentement, puis scintille. Une seule fois par fenêtre, et seulement quand l'heure de réinitialisation est vraiment passée.",
                  de: "Der Bogen spult langsam zurück und funkelt dann. Nur einmal pro Fenster und nur, wenn die Rücksetzzeit wirklich vorbei ist.",
                  zh: "圆弧缓慢回卷，然后闪烁。每个窗口只播放一次，且仅在重置时间确实已过时。"))

            row($progress, .progress,
                L("İş sürerken dönen ışık", "Spinner while something is in progress", es: "Indicador giratorio mientras algo está en curso", fr: "Indicateur tournant pendant une opération", de: "Laufanzeige, während etwas läuft", zh: "操作进行时显示转动光点"),
                L("Elle yenileme, pencere başlatma ve güncelleme kurulumu sırasında; en çok 5 saniye.",
                  "During a manual refresh, starting a window and installing an update; 5 seconds at most.",
                  es: "Durante una actualización manual, al iniciar una ventana y al instalar una actualización; 5 segundos como máximo.",
                  fr: "Pendant une actualisation manuelle, le démarrage d'une fenêtre et l'installation d'une mise à jour ; 5 secondes au plus.",
                  de: "Beim manuellen Aktualisieren, beim Starten eines Fensters und bei der Update-Installation; höchstens 5 Sekunden.",
                  zh: "在手动刷新、启动窗口和安装更新期间显示；最多 5 秒。"))

            row($error, .error,
                L("Hata olunca sarsıl", "Shake on an error", es: "Sacudir ante un error", fr: "Secouer en cas d'erreur", de: "Bei einem Fehler schütteln", zh: "出错时抖动"),
                L("Çalışmakta olan bir kaynak art arda iki yenilemede (ya da elle yenilemede) okunamazsa ikon sarsılır. Aynı hata sürdükçe yeniden oynamaz; hiç kurulmamış kaynaklar sayılmaz.",
                  "If a source that was working cannot be read on two refreshes in a row (or on a manual refresh) the icon shakes. It does not play again while the same error lasts; sources that were never set up do not count.",
                  es: "Si una fuente que funcionaba no puede leerse en dos actualizaciones seguidas (o en una manual), el icono se sacude. No vuelve a reproducirse mientras dure el mismo error; las fuentes nunca configuradas no cuentan.",
                  fr: "Si une source qui fonctionnait est illisible lors de deux actualisations de suite (ou d'une actualisation manuelle), l'icône se secoue. Elle ne rejoue pas tant que l'erreur dure ; les sources jamais configurées ne comptent pas.",
                  de: "Kann eine zuvor funktionierende Quelle bei zwei Aktualisierungen hintereinander (oder bei einer manuellen) nicht gelesen werden, schüttelt sich das Symbol. Es läuft nicht erneut, solange der Fehler anhält; nie eingerichtete Quellen zählen nicht.",
                  zh: "原本正常的来源连续两次刷新（或手动刷新）都无法读取时，图标抖动。同一错误持续期间不会再次播放；从未设置好的来源不计入。"))

            row($badge, .badge,
                L("Köşe rozeti", "Corner badge", es: "Distintivo en la esquina", fr: "Pastille d'angle", de: "Punkt in der Ecke", zh: "角标"),
                L("Kırmızı: çalışan bir kaynak bozuldu · turuncu: servis sorunu · mavi: yeni sürüm var. Ne olduğu açılır pencerede aynı renkli noktanın yanında yazar; sorun geçince kendiliğinden kaybolur.",
                  "Red: a source stopped working · amber: service incident · blue: an update is available. The popover names it next to a dot of the same color; it disappears on its own when the issue is over.",
                  es: "Rojo: una fuente dejó de funcionar · ámbar: incidencia del servicio · azul: hay una actualización. La ventana lo explica junto a un punto del mismo color; desaparece solo cuando el problema termina.",
                  fr: "Rouge : une source ne fonctionne plus · ambre : incident de service · bleu : mise à jour disponible. La fenêtre l'explique à côté d'une pastille de la même couleur ; elle disparaît d'elle-même une fois le problème réglé.",
                  de: "Rot: eine Quelle funktioniert nicht mehr · gelb: Störung beim Dienst · blau: Update verfügbar. Das Fenster erklärt es neben einem Punkt in derselben Farbe; er verschwindet von selbst, wenn das Problem vorbei ist.",
                  zh: "红色：某个来源不再正常 · 琥珀色：服务故障 · 蓝色：有新版本。弹出窗口会在同色圆点旁说明原因；问题解决后自动消失。"))

            row($working, .working,
                L("AI çalışırken göster", "Show while an AI tool is working", es: "Mostrar mientras una herramienta de IA trabaja", fr: "Montrer quand un outil d'IA travaille", de: "Anzeigen, während ein KI-Tool arbeitet", zh: "AI 工具运行时提示"),
                L("Claude Code, Codex, Gemini gibi bir araç işlemci kullanırken: belirgin görünümde dış halkada 15 saniyede bir ışık bir tur atar; sade görünümde halkalar yavaşça soluklaşıp geri gelir. Araç çalıştığı sürece yaklaşık %3 işlemci kullanır; araçlar 10 saniyede bir yoklanır.",
                  "While a tool such as Claude Code, Codex or Gemini is using the CPU: in the Bold look a light runs once around the outer ring every 15 seconds; in the Subtle look the rings slowly fade and return. It uses about 3% CPU while a tool is working; tools are checked every 10 seconds.",
                  es: "Mientras una herramienta como Claude Code, Codex o Gemini usa la CPU: en el aspecto llamativo, una luz da una vuelta al anillo exterior cada 15 segundos; en el discreto, los anillos se atenúan y vuelven lentamente. Usa alrededor de un 3 % de CPU mientras la herramienta trabaja; se comprueba cada 10 segundos.",
                  fr: "Pendant qu'un outil comme Claude Code, Codex ou Gemini utilise le processeur : en apparence marquée, une lumière fait un tour de l'anneau extérieur toutes les 15 secondes ; en apparence discrète, les anneaux s'estompent et reviennent lentement. Environ 3 % du processeur tant que l'outil travaille ; vérification toutes les 10 secondes.",
                  de: "Während ein Tool wie Claude Code, Codex oder Gemini die CPU nutzt: In der auffälligen Darstellung läuft alle 15 Sekunden ein Licht einmal um den äußeren Ring; in der dezenten verblassen die Ringe langsam und kehren zurück. Braucht etwa 3 % CPU, solange das Tool arbeitet; geprüft wird alle 10 Sekunden.",
                  zh: "Claude Code、Codex、Gemini 等工具占用处理器时：醒目外观下，每 15 秒有一道光绕外圈一周；低调外观下，圆环缓慢变淡再恢复。工具运行期间约占用 3% 的处理器；每 10 秒检查一次。"))
                .onChange(of: working) { _, _ in KeepAwake.shared.apply() }

            row($done, .done,
                L("AI durunca onay işareti", "Check mark when the AI tool stops", es: "Marca de verificación cuando la IA se detiene", fr: "Coche quand l'outil d'IA s'arrête", de: "Häkchen, wenn das KI-Tool stoppt", zh: "AI 工具停止时显示对勾"),
                L("Araç en az yarım dakika çalışıp durduğunda gösterilir; 10–20 saniye gecikir. Aracın işi bitirdiğini değil, durduğunu gösterir (soru sormak için de durmuş olabilir).",
                  "Shown after a tool has worked for at least half a minute and then stops; it lags by 10–20 seconds. It means the tool stopped, not that the job is finished (it may be waiting for your answer).",
                  es: "Se muestra cuando una herramienta ha trabajado al menos medio minuto y se detiene; tarda 10–20 segundos. Indica que se detuvo, no que terminó (puede estar esperando tu respuesta).",
                  fr: "Affichée quand un outil a travaillé au moins une demi-minute puis s'arrête ; avec 10 à 20 secondes de retard. Elle signale l'arrêt, pas la fin du travail (l'outil attend peut-être votre réponse).",
                  de: "Erscheint, wenn ein Tool mindestens eine halbe Minute gearbeitet hat und dann stoppt; 10–20 Sekunden verzögert. Es bedeutet „gestoppt“, nicht „fertig“ (vielleicht wartet es auf deine Antwort).",
                  zh: "工具至少运行半分钟后停止时显示；有 10–20 秒延迟。它表示工具已停止，而不是任务已完成（也可能在等待你的回答）。"))
                .onChange(of: done) { _, _ in KeepAwake.shared.apply() }

            row($model, .model,
                L("Model değişince dön", "Flip when the model changes", es: "Girar cuando cambia el modelo", fr: "Pivoter quand le modèle change", de: "Drehen, wenn das Modell wechselt", zh: "模型切换时翻转"),
                L("Model kuralları Claude Code'un modelini değiştirdiğinde halkalar kendi ekseninde döner.",
                  "When the model rules switch Claude Code's model the rings flip around their axis.",
                  es: "Cuando las reglas de modelo cambian el modelo de Claude Code, los anillos giran sobre su eje.",
                  fr: "Quand les règles de modèle changent le modèle de Claude Code, les anneaux pivotent sur leur axe.",
                  de: "Wenn die Modellregeln das Modell von Claude Code wechseln, drehen sich die Ringe um ihre Achse.",
                  zh: "模型规则切换 Claude Code 的模型时，圆环绕自身轴翻转。"))

            note(L("Her animasyon bir olaya bağlıdır ve olay başına bir kez oynar; fark edilsin diye yavaştır ve vurgusu yukarıda seçilen sayıda tekrarlanır. Ekran uyurken, düşük güç modunda ve macOS'ta \"Hareketi azalt\" açıkken hiçbiri oynamaz; renk ve rozet yine de doğru durumu gösterir.",
                   "Every animation is tied to an event and plays once per event; it is slow on purpose so you can notice it, and its emphasis repeats as many times as chosen above. None play while the display sleeps, in Low Power Mode or with \"Reduce motion\" on in macOS; the color and badge still show the right state.",
                   es: "Cada animación va ligada a un evento y se reproduce una vez por evento; es lenta a propósito para que se note, y su énfasis se repite tantas veces como se elija arriba. Ninguna se reproduce con la pantalla en reposo, en modo de bajo consumo o con \"Reducir movimiento\" activado en macOS; el color y el distintivo siguen mostrando el estado correcto.",
                   fr: "Chaque animation est liée à un événement et joue une fois par événement ; elle est volontairement lente pour être remarquée, et son accent se répète autant de fois que choisi ci-dessus. Aucune ne joue quand l'écran est en veille, en mode économie d'énergie ou avec « Réduire les animations » dans macOS ; la couleur et la pastille indiquent toujours le bon état.",
                   de: "Jede Animation gehört zu einem Ereignis und läuft einmal pro Ereignis; sie ist absichtlich langsam, damit man sie bemerkt, und ihre Betonung wiederholt sich so oft wie oben gewählt. Keine läuft bei ruhendem Display, im Stromsparmodus oder mit „Bewegung reduzieren“ in macOS; Farbe und Punkt zeigen trotzdem den richtigen Zustand.",
                   zh: "每个动画都对应一个事件，每个事件播放一次；动画特意放慢以便看清，强调部分按上方选择的次数重复。显示器休眠、低电量模式或 macOS 开启“减弱动态效果”时都不会播放；颜色和角标仍显示正确状态。"))
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Seçenek + açıklama + önizleme düğmesi.
    private func row(_ value: Binding<Bool>, _ preview: MenuBarAnimator.Preview, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                note(detail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                MenuBarAnimator.shared.preview(preview)
            } label: {
                Image(systemName: "play.circle")
                    .font(.system(size: 15))
            }
            .buttonStyle(.borderless)
            .disabled(monochrome)
            .help(L("Menü çubuğunda önizle", "Preview in the menu bar", es: "Vista previa en la barra de menús", fr: "Aperçu dans la barre des menus", de: "Vorschau in der Menüleiste", zh: "在菜单栏中预览"))
            .accessibilityLabel(L("Önizle: \(title)", "Preview: \(title)", es: "Vista previa: \(title)", fr: "Aperçu : \(title)", de: "Vorschau: \(title)", zh: "预览：\(title)"))
            Toggle(title, isOn: value)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    /// Önizlemesi olmayan seçenek.
    private func plain(_ value: Binding<Bool>, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                note(detail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle(title, isOn: value)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}
