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

    private var assertion: IOPMAssertionID = 0
    private var holdsDisplay = false

    /// Hangi isteğin tutulacağı: kapalıysa nil; ekran da açık kalacaksa ekran isteği (sistemi de uyanık tutar).
    nonisolated static func assertionType(enabled: Bool, display: Bool) -> String? {
        guard enabled else { return nil }
        return display ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
    }

    /// Ayarı okuyup isteği alır, değiştirir ya da bırakır.
    func apply() {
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
