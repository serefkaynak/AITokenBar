import Foundation

/// Arayüz dili. "system" macOS'un tercih edilen dillerinden desteklenen ilkine uyar (yoksa İngilizce).
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, tr, en, es, fr, de, zh

    static let key = "language"

    var id: String { rawValue }

    /// Dilin kendi dilindeki adı (seçicide böyle görünür).
    var nativeName: String {
        switch self {
        case .system: return "System"
        case .tr: return "Türkçe"
        case .en: return "English"
        case .es: return "Español"
        case .fr: return "Français"
        case .de: return "Deutsch"
        case .zh: return "中文"
        }
    }

    /// Tarih ve saat biçimi için yerel ayar.
    var locale: Locale { Locale(identifier: self == .system ? "en" : rawValue) }

    /// Ayarlar'daki seçimin çözülmüş hali: hiçbir zaman `.system` değildir.
    static var current: AppLanguage {
        let stored = UserDefaults.standard.string(forKey: key).flatMap(AppLanguage.init(rawValue:)) ?? .system
        guard stored == .system else { return stored }
        for preferred in Locale.preferredLanguages {
            let code = String(preferred.prefix(2)).lowercased()
            if let match = AppLanguage(rawValue: code), match != .system { return match }
        }
        return .en
    }
}

/// Seçili dile göre metni döndürür. Çeviriler kullanıldıkları yerde, yan yana durur;
/// yeni bir dil eklenince derleyici eksik çevirileri tek tek gösterir.
func L(
    _ tr: @autoclosure () -> String,
    _ en: @autoclosure () -> String,
    es: @autoclosure () -> String,
    fr: @autoclosure () -> String,
    de: @autoclosure () -> String,
    zh: @autoclosure () -> String
) -> String {
    switch AppLanguage.current {
    case .tr: return tr()
    case .es: return es()
    case .fr: return fr()
    case .de: return de()
    case .zh: return zh()
    case .en, .system: return en()
    }
}
