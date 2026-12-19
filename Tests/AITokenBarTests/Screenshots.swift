import AppKit
import SwiftUI
import Testing
@testable import AITokenBar

/// README görselleri. Yalnızca `SCREENSHOT_OUT` verilince çalışır (`scripts/make-screenshots.sh`).
/// Veriler örnektir; gerçek hesap ya da kayıt okunmaz.
@MainActor @Test func screenshots() throws {
    guard let out = ProcessInfo.processInfo.environment["SCREENSHOT_OUT"] else { return }
    _ = NSApplication.shared
    let d = UserDefaults.standard
    let shownIDs: [ProviderID] = [.claudeCode, .codex, .chatgpt, .qwen]
    let saved = d.dictionaryRepresentation()
    defer {
        for id in ProviderID.allCases { d.removeObject(forKey: "enabled.\(id.rawValue)") }
        for id in ["claude", "chatgpt"] { d.removeObject(forKey: UsageStore.topKey(id)) }
        d.removeObject(forKey: AppLanguage.key)
        d.removeObject(forKey: "showDetails")
        d.removeObject(forKey: Ring.paceKey); d.removeObject(forKey: MenuBarLabel.showResetKey)
        d.removeObject(forKey: Budget.dailyKey)
        d.removeObject(forKey: UsageStore.planPriceKey)
        d.removeObject(forKey: "history.days"); d.removeObject(forKey: "history.cost")
        Pricing.install([:])
        _ = saved
    }
    for id in ProviderID.allCases { d.set(shownIDs.contains(id), forKey: "enabled.\(id.rawValue)") }
    d.set(150.0, forKey: Budget.dailyKey)
    // İsteğe bağlı görünümleri denemek için: SCREENSHOT_EXTRAS=1 (tempo işareti ve menü çubuğunda kalan süre açık).
    let extras = ProcessInfo.processInfo.environment["SCREENSHOT_EXTRAS"] != nil
    d.set(extras, forKey: Ring.paceKey); d.set(extras, forKey: MenuBarLabel.showResetKey)
    if extras { d.set(100.0, forKey: UsageStore.planPriceKey) }

    // GitHub görselleri İngilizce arayüzle üretilir (iki README de bunları kullanır).
    // README için yalnızca İngilizce; çevirileri gözle denetlemek için: SCREENSHOT_LANGS=tr,en,es,fr,de,zh
    let langs = ProcessInfo.processInfo.environment["SCREENSHOT_LANGS"]?.split(separator: ",").map(String.init) ?? ["en"]
    for lang in langs {
        d.set(lang, forKey: AppLanguage.key)
        let now = Date()
        let plan = PlanUsage(fiveHour: .init(fraction: 0.42, resetsAt: now + 2 * 3600 + 840),
                             week: .init(fraction: 0.63, resetsAt: now + 3 * 86400 + 5 * 3600), models: [])
        // Son 7 güne yayılmış örnek kullanım.
        // Son günler `millions` ile verilir; ondan önceki günler (30 güne kadar) aynı örüntüyle doldurulur.
        func records(_ model: String, _ millions: [Double], projects: [String]) -> [UsageRecord] {
            (0..<30).compactMap { back in
                let m = back < 7 ? millions[6 - back] : millions[(back * 3) % 7] * (back % 5 == 0 ? 0 : 0.8)
                guard m > 0 else { return nil }
                let day = Calendar.current.date(byAdding: .day, value: -back, to: now) ?? now
                let total = Int(m * 1_000_000)
                return UsageRecord(date: day, model: model,
                                   tokens: TokenBreakdown(input: total / 20, output: total / 25, cacheRead: total * 8 / 10, cacheWrite: total / 9),
                                   costUSD: nil, project: projects[back % projects.count])
            }
        }
        var claude = ProviderSnapshot(); claude.records = records("claude-opus", [31, 48, 12, 0.4, 57, 39, 44.2], projects: ["web-app", "web-app", "api-server", "notes"]); claude.lastUpdated = now
        var codex = ProviderSnapshot(); codex.records = records("gpt-5-codex", [2, 0, 6.5, 1, 0, 3, 5.1], projects: ["api-server", "scripts"]); codex.lastUpdated = now
        var qwen = ProviderSnapshot(); qwen.records = records("qwen3-coder", [0, 0.3, 0, 0, 1.2, 0, 0.8], projects: ["notes"]); qwen.lastUpdated = now
        var gpt = ProviderSnapshot(); gpt.lastUpdated = now
        gpt.extras = ProviderExtras(limits: [
            .init(name: PlanUsage.windowTitle(minutes: 300), window: .init(fraction: 0.28, resetsAt: now + 3 * 3600 + 300), length: 18_000),
            .init(name: PlanUsage.windowTitle(minutes: 10080), window: .init(fraction: 0.17, resetsAt: now + 5 * 86400), length: 604_800),
        ])
        // Limit geçmişi: 7 gün boyunca dolup sıfırlanan 5 saatlik pencereler ve yavaş artan haftalık limit.
        var samples: [LimitSample] = []
        for step in 0..<(7 * 24 * 2) {
            let t = now.addingTimeInterval(Double(step - 7 * 24 * 2) * 1800)
            let hour = Calendar.current.component(.hour, from: t)
            let slot = step % 10                                   // 5 saatlik pencere = 10 yarım saat
            let busy = (9...19).contains(hour) ? 1.0 : 0.15
            let reset = t.addingTimeInterval(Double(10 - slot) * 1800)
            let peak = [0.55, 1.0, 0.7, 0.98, 0.4, 0.85, 0.62][(step / 10) % 7]
            samples.append(LimitSample(t: t, group: "claude", index: 0, name: PlanUsage.windowTitle(minutes: 300),
                                       fraction: peak * busy * Double(slot + 1) / 10, resetsAt: reset))
            samples.append(LimitSample(t: t, group: "claude", index: 1, name: PlanUsage.windowTitle(minutes: 10080),
                                       fraction: 0.63 * Double(step) / Double(7 * 24 * 2), resetsAt: now + 3 * 86400))
        }
        // 30 günden eski günler arşivden gelir (90 günlük ve yıllık görünüm için örnek).
        let archive: [DayTotal] = (30..<85).compactMap { back in
            guard back % 6 != 0, let day = Calendar.current.date(byAdding: .day, value: -back, to: now) else { return nil }
            let total = Int([22, 35, 9, 41, 28, 15, 33][back % 7] * 1_000_000)
            return DayTotal(day: UsageArchive.dayString(day), source: ProviderID.claudeCode.rawValue, model: "claude-opus", project: ["web-app", "api-server"][back % 2],
                            input: total / 20, output: total / 25, cacheRead: total * 8 / 10, cacheWrite: total / 9, cost: Double(total) / 1_000_000 * 2.4)
        }
        let store = UsageStore(previewPlan: plan, snapshots: [.claudeCode: claude, .codex: codex, .qwen: qwen, .chatgpt: gpt], limitSamples: samples, archive: archive)
        Pricing.install(["claude-opus": .init(input: 5, output: 25, cacheWrite: 6.25, cacheRead: 0.5),
                         "gpt-5-codex": .init(input: 1.25, output: 10, cacheWrite: 1.25, cacheRead: 0.125)])

        for (name, tops, details) in [("popover", ["claude"], true), ("popover-multi", ["claude", "chatgpt"], false)] {
            for id in ["claude", "chatgpt"] { d.set(tops.contains(id), forKey: UsageStore.topKey(id)) }
            d.set(details, forKey: "showDetails")
            let view = MenuContentView().environmentObject(store)
                .background(Color(red: 0.11, green: 0.11, blue: 0.12))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .environment(\.colorScheme, .dark)
            try snapshot(view, to: "\(out)/\(name)-\(lang).png")
        }

        // Ayarlar penceresi (üst bölümü).
        for id in ["claude", "chatgpt"] { d.set(id == "claude", forKey: UsageStore.topKey(id)) }
        let settings = SettingsView().environmentObject(store)
            .background(Color(red: 0.13, green: 0.13, blue: 0.14))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .environment(\.colorScheme, .dark)
        d.set(0, forKey: "settings.tab")
        try snapshot(settings, to: "\(out)/settings-\(lang).png")
        // Diğer sekmeler yalnızca gözle denetim için (README'de kullanılmaz).
        if let extra = ProcessInfo.processInfo.environment["SCREENSHOT_EXTRA"] {
            d.set(true, forKey: ModelRules.enabledKey)
            defer { d.removeObject(forKey: ModelRules.enabledKey) }
            for tab in [1, 2] {
                d.set(tab, forKey: "settings.tab")
                try snapshot(SettingsView().environmentObject(store), to: "\(extra)/settings-tab\(tab).png")
            }
        }
        // Durum sayfası satırları (Genel sekmesinin altında kalır): gözle denetim için.
        if let extra = ProcessInfo.processInfo.environment["SCREENSHOT_EXTRA"] {
            let rows = Form { ServiceStatusRows() }.formStyle(.grouped)
                .frame(width: 480, height: 230)
                .environmentObject(store)
                .environment(\.colorScheme, .dark)
            try snapshot(rows, to: "\(extra)/status-settings-\(lang).png")
        }
        // Rozetin açılır penceredeki açıklaması: gözle denetim için. Güncelleme satırı gerçek sürüm sorgusuna
        // bağlı olduğundan üç satır ayrıca, yan yana da çizilir.
        if let extra = ProcessInfo.processInfo.environment["SCREENSHOT_EXTRA"] {
            let issues = [ServiceIssue(service: "Claude", detail: "Partially Degraded Service")]
            for (name, errors) in [("status", [String]()), ("status-error", ["plan", ProviderID.codex.rawValue])] {
                let flagged = UsageStore(previewPlan: plan, snapshots: [.claudeCode: claude, .codex: codex, .qwen: qwen, .chatgpt: gpt],
                                         issues: issues, iconErrors: errors)
                d.set(false, forKey: "showDetails")
                let view = MenuContentView().environmentObject(flagged)
                    .background(Color(red: 0.11, green: 0.11, blue: 0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .environment(\.colorScheme, .dark)
                try snapshot(view, to: "\(extra)/\(name)-\(lang).png")
            }
            let rows = IconStatus.current(errors: ["Claude limits", "Codex"], issues: issues + [ServiceIssue(service: "OpenAI", detail: "Elevated error rates")], update: "1.30")
            for scheme in [ColorScheme.dark, .light] {
                let strip = VStack(alignment: .leading, spacing: 8) { ForEach(rows) { IconStatusRow(status: $0) } }
                    .font(.system(size: 11))
                    .frame(width: 232, alignment: .leading)
                    .padding(24)
                    .background(scheme == .dark ? Color(red: 0.11, green: 0.11, blue: 0.12) : Color(white: 0.96))
                    .environment(\.colorScheme, scheme)
                try snapshot(strip, to: "\(extra)/status-rows-\(scheme == .dark ? "dark" : "light")-\(lang).png")
            }
        }
        // Menü çubuğu animasyonları bölümü: gözle denetim için (uzun bölüm, Genel sekmesinin altında kalır).
        if let extra = ProcessInfo.processInfo.environment["SCREENSHOT_EXTRA"] {
            for (key, value) in MenuBarAnimator.defaults { d.set(value, forKey: key) }
            defer { for key in MenuBarAnimator.defaults.keys { d.removeObject(forKey: key) } }
            let section = Form { IconAnimationSection() }.formStyle(.grouped)
                .frame(width: 480, height: 1220)
                .environment(\.colorScheme, .dark)
            try snapshot(section, to: "\(extra)/anim-\(lang).png")
        }
        d.removeObject(forKey: "settings.tab")

        // Geçmiş penceresi.
        d.set(30, forKey: "history.days"); d.set(false, forKey: "history.cost")
        let history = HistoryView().environmentObject(store)
            .background(Color(red: 0.13, green: 0.13, blue: 0.14))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .environment(\.colorScheme, .dark)
        try snapshot(history, to: "\(out)/history-\(lang).png")
        if extras {
            for range in [90, 365] {
                d.set(range, forKey: "history.days")
                let long = HistoryView().environmentObject(store)
                    .background(Color(red: 0.13, green: 0.13, blue: 0.14))
                    .environment(\.colorScheme, .dark)
                try snapshot(long, to: "\(out)/history-\(range)-\(lang).png")
            }
            d.set(30, forKey: "history.days")
        }

        // Menü çubuğu etiketi: koyu bir menü çubuğu şeridi üzerinde.
        let label = RingImage.label(outer: 0.42, inner: 0.63, style: .color(phase: 0.15, dark: true), note: extras ? Pct.compact(minutes: 134) : nil)
        let strip = HStack { Spacer(); Image(nsImage: label); Spacer() }
            .frame(width: extras ? 180 : 150, height: 26)
            .background(Color(red: 0.16, green: 0.17, blue: 0.20))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        try snapshot(strip, to: "\(out)/menubar-\(lang).png")
        // İkonun durumları: normal, %80 uyarısı, %95, dolu, sıfırlanma parıltısı, hata rozeti, süren iş.
        let looks: [(Double, Double, IconLook)] = [
            (0.42, 0.63, IconLook()),
            (0.83, 0.64, IconLook.rest(first: 0.83, second: 0.64, colors: true, badge: nil)),
            (0.96, 0.65, IconLook.rest(first: 0.96, second: 0.65, colors: true, badge: nil)),
            (1.00, 0.66, IconLook.rest(first: 1.00, second: 0.66, colors: true, badge: nil)),
            (0.02, 0.66, IconLook(sparkle: 0.35)),
            (0.42, 0.63, IconLook(badge: .red)),
            (0.42, 0.63, IconLook(fade: 0.5, comet: 2.2)),
        ]
        let states = HStack(spacing: 14) {
            ForEach(Array(looks.enumerated()), id: \.offset) { _, item in
                Image(nsImage: RingImage.label(outer: item.0, inner: item.1, style: .color(phase: 0.15, dark: true), numbers: [item.0], look: item.2))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 26)
        .background(Color(red: 0.16, green: 0.17, blue: 0.20))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        try snapshot(states, to: "\(out)/menubar-states-\(lang).png")
        if extras {
            // Menü çubuğu seçenekleri: yalnızca hafta, yalnızca halkalar, bayat veri (soluk).
            let variants: [(String, [Double?]?, Bool)] = [("second", [0.63], false), ("rings", [], false), ("stale", nil, true)]
            for (name, numbers, dim) in variants {
                let image = RingImage.label(outer: 0.42, inner: 0.63, style: .color(phase: 0.15, dark: true), numbers: numbers, dim: dim)
                let view = HStack { Spacer(); Image(nsImage: image); Spacer() }
                    .frame(width: 150, height: 26)
                    .background(Color(red: 0.16, green: 0.17, blue: 0.20))
                try snapshot(view, to: "\(out)/menubar-\(name)-\(lang).png")
            }
        }
    }
}

/// Görünümü ekran dışı bir pencerede çizer (AppKit temsilcileri ve bulanıklık dahil) ve PNG yazar.
@MainActor private func snapshot<V: View>(_ view: V, to path: String) throws {
    let host = NSHostingView(rootView: view)
    host.frame = NSRect(origin: .zero, size: host.fittingSize)
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.backgroundColor = .clear
    window.isOpaque = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date() + 0.3)
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
    host.cacheDisplay(in: host.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    window.close()
}
