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

    /// Şu an sistemden uyanık kalma isteği tutuluyor mu?
    @Published private(set) var isActive = false

    /// Sistem genelinde uyku kapalı mı (`pmset disablesleep`)? Açıkken kapak kapansa da Mac uyumaz.
    /// Bu bir sistem ayarıdır: uygulama kapansa da, Mac yeniden başlasa da kapatılana kadar kalır.
    @Published private(set) var lidAwake = false

    private var assertion: IOPMAssertionID = 0
    private var holdsDisplay = false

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
        let wanted = Self.assertionType(enabled: d.bool(forKey: Self.key), display: display)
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
