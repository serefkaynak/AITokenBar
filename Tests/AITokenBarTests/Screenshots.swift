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
        _ = saved
    }
    for id in ProviderID.allCases { d.set(shownIDs.contains(id), forKey: "enabled.\(id.rawValue)") }

    for lang in ["tr", "en"] {
        d.set(lang, forKey: AppLanguage.key)
        let now = Date()
        let plan = PlanUsage(fiveHour: .init(fraction: 0.42, resetsAt: now + 2 * 3600 + 840),
                             week: .init(fraction: 0.63, resetsAt: now + 3 * 86400 + 5 * 3600), models: [])
        // Son 7 güne yayılmış örnek kullanım.
        func records(_ model: String, _ millions: [Double]) -> [UsageRecord] {
            millions.enumerated().map { i, m in
                let day = Calendar.current.date(byAdding: .day, value: i - 6, to: now) ?? now
                let total = Int(m * 1_000_000)
                return UsageRecord(date: day, model: model,
                                   tokens: TokenBreakdown(input: total / 20, output: total / 25, cacheRead: total * 8 / 10, cacheWrite: total / 9),
                                   costUSD: nil)
            }
        }
        var claude = ProviderSnapshot(); claude.records = records("claude-opus", [31, 48, 12, 0.4, 57, 39, 44.2]); claude.lastUpdated = now
        var codex = ProviderSnapshot(); codex.records = records("gpt-5-codex", [2, 0, 6.5, 1, 0, 3, 5.1]); codex.lastUpdated = now
        var qwen = ProviderSnapshot(); qwen.records = records("qwen3-coder", [0, 0.3, 0, 0, 1.2, 0, 0.8]); qwen.lastUpdated = now
        var gpt = ProviderSnapshot(); gpt.lastUpdated = now
        gpt.extras = ProviderExtras(limits: [
            .init(name: PlanUsage.windowTitle(minutes: 300), window: .init(fraction: 0.28, resetsAt: now + 3 * 3600 + 300), length: 18_000),
            .init(name: PlanUsage.windowTitle(minutes: 10080), window: .init(fraction: 0.17, resetsAt: now + 5 * 86400), length: 604_800),
        ])
        let store = UsageStore(previewPlan: plan, snapshots: [.claudeCode: claude, .codex: codex, .qwen: qwen, .chatgpt: gpt])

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
        try snapshot(settings, to: "\(out)/settings-\(lang).png")

        // Menü çubuğu etiketi: koyu bir menü çubuğu şeridi üzerinde.
        let label = RingImage.label(outer: 0.42, inner: 0.63, style: .color(phase: 0.15, dark: true))
        let strip = HStack { Spacer(); Image(nsImage: label); Spacer() }
            .frame(width: 150, height: 26)
            .background(Color(red: 0.16, green: 0.17, blue: 0.20))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        try snapshot(strip, to: "\(out)/menubar-\(lang).png")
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
