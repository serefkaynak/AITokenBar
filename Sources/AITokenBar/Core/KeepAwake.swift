import Foundation
import IOKit.pwr_mgt

/// Mac'i uyanık tutar (`caffeinate` ile aynı sistem mekanizması): açıkken Mac boşta kalınca uyumaz,
/// böylece uzun süren AI komut satırı işleri yarıda kalmaz. Uygulama kapanınca sistem kendiliğinden bırakır.
/// Dizüstünde kapağı kapatmak ya da elle "Uyut" demek yine uyutur.
@MainActor
final class KeepAwake: ObservableObject {
    static let shared = KeepAwake()
    static let key = "keepAwake"
    static let displayKey = "keepAwake.display"
    /// "always": hep uyanık; "working": yalnızca bir AI komut satırı aracı çalışırken.
    static let modeKey = "keepAwake.mode"
    static let modeAlways = "always"
    static let modeWorking = "working"

    /// İzlenen komut satırı araçları (çalıştırılabilir dosyanın ya da betiğin adı).
    nonisolated static let aiTools: Set<String> = {
        // Sınama için: AITOKENBAR_DEBUG_TOOLS=ad1,ad2 izlenen adları değiştirir.
        if let custom = ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG_TOOLS"] {
            return Set(custom.split(separator: ",").map(String.init))
        }
        return ["claude", "codex", "gemini", "qwen", "opencode", "copilot", "ollama"]
    }()
    /// Örnekleme aralığı ve son etkinlikten sonra uyanık kalınan süre (saniye).
    nonisolated static let sampleInterval: TimeInterval = 20
    /// Menü çubuğu animasyonları ("AI çalışıyor", "AI bitirdi") açıkken daha sık örneklenir.
    nonisolated static let fastInterval: TimeInterval = 10
    /// "AI bitirdi" işareti için çalışmanın en az bu kadar meşgul örnek sürmüş olması gerekir (kısa kıpırtılar sayılmaz).
    nonisolated static let minBusySamples = 3
    nonisolated static let grace: TimeInterval = 120
    /// Bir sürecin "çalışıyor" sayılması için gereken işlemci payı. Boştaki oturum ~%0,25,
    /// yanıt üreten ya da araç bekleyen (dönen gösterge) oturum ~%2,5 kullanır.
    nonisolated static let busyShare = 0.01

    /// Şu an bir AI aracı çalışıyor mu (yalnızca "working" modunda izlenir)?
    @Published private(set) var aiWorking = false

    /// Şu an sistemden uyanık kalma isteği tutuluyor mu?
    @Published private(set) var isActive = false

    /// Sistem genelinde uyku kapalı mı (`pmset disablesleep`)? Açıkken kapak kapansa da Mac uyumaz.
    /// Bu bir sistem ayarıdır: uygulama kapansa da, Mac yeniden başlasa da kapatılana kadar kalır.
    @Published private(set) var lidAwake = false

    private var assertion: IOPMAssertionID = 0
    private var holdsDisplay = false
    private var monitor: Timer?
    private var monitorInterval: TimeInterval = 0
    private var activity = ActivityTracker()
    private var lastSample: (at: Date, cpu: [Int: Double])?
    private var lastBusy: Date?

    /// İstek tutulmalı mı: kapalıysa hayır; "working" modunda yalnızca AI çalışırken.
    nonisolated static func shouldHold(enabled: Bool, mode: String, working: Bool) -> Bool {
        enabled && (mode != modeWorking || working)
    }

    /// `ps` süresi ("21:50.81", "1:02:03.45", "2-01:02:03") → saniye.
    nonisolated static func cpuSeconds(_ text: String) -> Double? {
        var days = 0.0
        var rest = Substring(text)
        if let dash = rest.firstIndex(of: "-") {
            guard let d = Double(rest[..<dash]) else { return nil }
            days = d
            rest = rest[rest.index(after: dash)...]
        }
        var total = 0.0
        for part in rest.split(separator: ":", omittingEmptySubsequences: false) {
            guard let v = Double(part) else { return nil }
            total = total * 60 + v
        }
        return days * 86_400 + total
    }

    /// Komut satırı bir AI aracına mı ait? Çalıştırılabilir dosyaya, o bir yorumlayıcıysa
    /// (node, bun…) betiğin adına bakar: "claude", "node /…/gemini".
    nonisolated static func isAITool(_ command: String) -> Bool {
        func name(_ word: Substring) -> String {
            var n = String(word.split(separator: "/").last ?? "")
            if n.hasSuffix(".js") { n.removeLast(3) }
            return n
        }
        let words = command.split(separator: " ").prefix(2)
        guard let first = words.first.map(name) else { return false }
        if aiTools.contains(first) { return true }
        guard ["node", "bun", "deno"].contains(first), words.count == 2 else { return false }
        return aiTools.contains(name(words[words.startIndex + 1]))
    }

    /// `ps -axo pid=,time=,args=` çıktısından AI araçlarının süreç başına işlemci süresi.
    nonisolated static func aiCPU(ps output: String) -> [Int: Double] {
        var result: [Int: Double] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = Int(parts[0]), let cpu = cpuSeconds(String(parts[1])),
                  isAITool(String(parts[2])) else { continue }
            result[pid] = cpu
        }
        return result
    }

    /// İki örnek arasında işlemci payı eşiği aşan bir AI süreci var mı?
    nonisolated static func anyBusy(previous: [Int: Double], current: [Int: Double], interval: TimeInterval) -> Bool {
        guard interval > 0 else { return false }
        return current.contains { pid, cpu in
            guard let before = previous[pid] else { return false }
            return (cpu - before) / interval >= busyShare
        }
    }

    private func startMonitor(every interval: TimeInterval) {
        if monitor != nil, monitorInterval == interval { return }
        let fresh = monitor == nil
        monitor?.invalidate()
        monitorInterval = interval
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        t.tolerance = interval / 4
        RunLoop.main.add(t, forMode: .common)
        monitor = t
        guard fresh else { return }
        lastSample = nil
        sample()
        // İlk karar için kısa aralıklı ikinci örnek; sonrası düzenli.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.sample() }
    }

    private func stopMonitor() {
        monitor?.invalidate()
        monitor = nil
        monitorInterval = 0
        lastSample = nil
        lastBusy = nil
        activity = ActivityTracker()
        MenuBarAnimator.shared.setWorking(false)
        if aiWorking { aiWorking = false }
    }

    private func sample() {
        guard monitor != nil || lastSample == nil else { return }
        Task {
            let out = await Task.detached { Self.run("/bin/ps", ["-axo", "pid=,time=,args="]).output }.value
            guard monitor != nil else { return }
            let now = Date()
            let cpu = Self.aiCPU(ps: out)
            if let last = lastSample {
                let busy = Self.anyBusy(previous: last.cpu, current: cpu, interval: now.timeIntervalSince(last.at))
                if busy { lastBusy = now }
                // Menü çubuğu simgesi: çalışırken soluk alır, durunca onay işareti gösterir (ikisi de isteğe bağlı).
                let event = activity.feed(busy: busy)
                MenuBarAnimator.shared.setWorking(activity.active)
                if case .finished(let samples) = event, samples >= Self.minBusySamples { MenuBarAnimator.shared.workFinished() }
            }
            lastSample = (now, cpu)
            let working = lastBusy.map { now.timeIntervalSince($0) < Self.grace } ?? false
            if ProcessInfo.processInfo.environment["AITOKENBAR_DEBUG"] != nil {
                print("uyanık: \(cpu.count) AI süreci, çalışıyor=\(working)")
            }
            if working != aiWorking {
                aiWorking = working
                apply()
            }
        }
    }

    /// Hangi isteğin tutulacağı: kapalıysa nil; ekran da açık kalacaksa ekran isteği (sistemi de uyanık tutar).
    nonisolated static func assertionType(enabled: Bool, display: Bool) -> String? {
        guard enabled else { return nil }
        return display ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
    }

    /// `pmset -g` çıktısındaki "SleepDisabled 1" satırı.
    nonisolated static func parseSleepDisabled(_ output: String) -> Bool {
        output.split(separator: "\n").contains { line in
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            return parts.count == 2 && parts[0] == "SleepDisabled" && parts[1] == "1"
        }
    }

    /// Kapak ayarını değiştirecek komut (yönetici yetkisiyle çalıştırılır).
    nonisolated static func lidCommand(on: Bool) -> String { "/usr/bin/pmset -a disablesleep \(on ? 1 : 0)" }

    nonisolated private static func run(_ tool: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    /// Sistemdeki güncel durumu okur (yetki gerekmez).
    func refreshLid() {
        Task {
            let on = await Task.detached { Self.parseSleepDisabled(Self.run("/usr/bin/pmset", ["-g"]).output) }.value
            if lidAwake != on { lidAwake = on }
        }
    }

    /// Kapak kapalıyken uyanık kalmayı açar ya da kapatır. macOS yönetici parolasını sorar;
    /// vazgeçilirse hiçbir şey değişmez. Sonuçta sistemdeki gerçek durum döner.
    @discardableResult
    func setLidAwake(_ on: Bool) async -> Bool {
        let script = "do shell script \"\(Self.lidCommand(on: on))\" with administrator privileges"
        let now = await Task.detached { () -> Bool in
            _ = Self.run("/usr/bin/osascript", ["-e", script])
            return Self.parseSleepDisabled(Self.run("/usr/bin/pmset", ["-g"]).output)
        }.value
        lidAwake = now
        return now
    }

    /// Ayarı okuyup isteği alır, değiştirir ya da bırakır.
    func apply() {
        refreshLid()
        let d = UserDefaults.standard
        let display = d.bool(forKey: Self.displayKey)
        let enabled = d.bool(forKey: Self.key)
        let mode = d.string(forKey: Self.modeKey) ?? Self.modeAlways
        // AI araçları iki nedenle izlenir: "yalnızca AI çalışırken uyanık tut" ve menü çubuğu animasyonları.
        let animated = d.bool(forKey: MenuBarAnimator.workingKey) || d.bool(forKey: MenuBarAnimator.doneKey)
        if animated { startMonitor(every: Self.fastInterval) }
        else if enabled, mode == Self.modeWorking { startMonitor(every: Self.sampleInterval) }
        else { stopMonitor() }
        if !d.bool(forKey: MenuBarAnimator.workingKey) { MenuBarAnimator.shared.setWorking(false) }
        let wanted = Self.assertionType(enabled: Self.shouldHold(enabled: enabled, mode: mode, working: aiWorking), display: display)
        if isActive, wanted != nil, display == holdsDisplay { return }
        release()
        guard let wanted else { return }
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(wanted as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "AI Token Bar: keep awake" as CFString, &id)
        guard result == kIOReturnSuccess else { return }
        assertion = id
        holdsDisplay = display
        isActive = true
    }

    private func release() {
        guard isActive else { return }
        IOPMAssertionRelease(assertion)
        assertion = 0
        isActive = false
    }
}
