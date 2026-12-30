import Foundation
import UserNotifications

/// macOS bildirimleri. `swift run` ile .app paketi olmadan çalışırken bildirim merkezi
/// kullanılamaz (erişmek çökertir); o durumda sessizce devre dışı kalır.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    static let enabledKey = "notify.enabled"

    static var available: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    static var enabled: Bool { available && UserDefaults.standard.bool(forKey: enabledKey) }
    /// Ayarlar → Bildirimler: servis sorunu başlayınca ve bitince (varsayılan açık).
    static let incidentsKey = "notify.incidents"
    /// Ayarlar → Bildirimler: şimdiki hızla bir limit 1 saatten kısa sürede dolacaksa (varsayılan açık).
    static let runOutKey = "notify.runOut"
    /// Ayarlar → Bildirimler: haftalık limit sıfırlanmadan 10 ve 5 saat önce hatırlat (varsayılan açık).
    static let weekEndKey = "notify.weekEnd"
    /// En son bildirilen servis sorunları ("Claude", "OpenAI"): her açılışta yeniden bildirilmesin.
    static let incidentsStateKey = "notify.incidents.state"
    /// "Yakında dolacak" uyarısının eşiği.
    static let runOutLead: TimeInterval = 3600

    func start() {
        guard Self.available else { return }
        UNUserNotificationCenter.current().delegate = self
        if Self.enabled { Task { await requestPermission() } }
    }

    @discardableResult
    func requestPermission() async -> Bool {
        guard Self.available else { return false }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func post(title: String, body: String) {
        guard Self.available else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// Menü çubuğu uygulaması hep "ön planda" sayıldığından, bildirimi yine de göster.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
