import Foundation

/// Menü çubuğu simgesinin köşesindeki rozetin anlattığı durum. Rozet yalnızca bir renk gösterir;
/// açılır pencere aynı renkte bir noktanın yanına bunun ne olduğunu yazar (`IconStatusRow`).
struct IconStatus: Equatable, Identifiable {
    /// Rozetin öncelik sırasıyla: birden çok durum varsa simgede ilki görünür.
    enum Kind: Int, CaseIterable {
        case error, incident, update
    }

    let kind: Kind
    /// Başlığın altındaki satırlar: hangi kaynak, hangi servis, hangi sürüm.
    let details: [String]
    var id: Kind { kind }

    /// Rozetin ve açılır penceredeki noktanın rengi.
    var tint: IconTint {
        switch kind {
        case .error: return .red
        case .incident: return .amber
        case .update: return .blue
        }
    }

    /// Noktanın yanındaki açıklama.
    var title: String {
        switch kind {
        case .error:
            return L("Kaynak hatası", "Source error", es: "Error de una fuente", fr: "Erreur d'une source", de: "Fehler bei einer Quelle", zh: "来源出错")
        case .incident:
            return L("Servis sorunu", "Service incident", es: "Incidencia del servicio", fr: "Incident de service", de: "Störung beim Dienst", zh: "服务故障")
        case .update:
            return L("Güncelleme var", "Update available", es: "Actualización disponible", fr: "Mise à jour disponible", de: "Update verfügbar", zh: "有新版本")
        }
    }

    /// İmleç üstünde durunca: durumun nereden bilindiği ve ne zaman kaybolacağı.
    var note: String {
        switch kind {
        case .error:
            return L("Çalışmakta olan bir kaynak art arda okunamadı. Yeniden okununca kaybolur.",
                     "A source that was working could not be read several times in a row. It clears once the source reads again.",
                     es: "Una fuente que funcionaba no pudo leerse varias veces seguidas. Desaparece cuando vuelve a leerse.",
                     fr: "Une source qui fonctionnait n'a pas pu être lue plusieurs fois de suite. Disparaît dès qu'elle est relue.",
                     de: "Eine zuvor funktionierende Quelle konnte mehrmals hintereinander nicht gelesen werden. Verschwindet, sobald sie wieder lesbar ist.",
                     zh: "原本正常的来源连续多次无法读取。恢复读取后自动消失。")
        case .incident:
            return L("Servisin kendi durum sayfasında bildirilen sorun. Sorun kapanınca kaybolur.",
                     "Reported on the service's own status page. It clears when the incident is closed.",
                     es: "Comunicada en la página de estado del propio servicio. Desaparece cuando la incidencia se cierra.",
                     fr: "Signalé sur la page d'état du service. Disparaît à la clôture de l'incident.",
                     de: "Auf der Statusseite des Dienstes gemeldet. Verschwindet, wenn die Störung behoben ist.",
                     zh: "来自该服务自己的状态页。故障结束后自动消失。")
        case .update:
            return L("AI Token Bar'ın yeni bir sürümü yayınlandı.", "A new version of AI Token Bar has been released.",
                     es: "Se ha publicado una nueva versión de AI Token Bar.", fr: "Une nouvelle version d'AI Token Bar est sortie.",
                     de: "Eine neue Version von AI Token Bar ist erschienen.", zh: "AI Token Bar 已发布新版本。")
        }
    }

    /// Şu an geçerli durumlar, rozetin öncelik sırasıyla (ilki rozetin rengini verir).
    /// `errors`: hata veren kaynakların adları; `update`: yayınlanan yeni sürüm.
    static func current(errors: [String], issues: [ServiceIssue], update: String?) -> [IconStatus] {
        var out: [IconStatus] = []
        if !errors.isEmpty {
            out.append(IconStatus(kind: .error, details: [errors.joined(separator: ", ")]))
        }
        if !issues.isEmpty {
            out.append(IconStatus(kind: .incident, details: issues.map { "\($0.service): \($0.detail)" }))
        }
        if let update {
            out.append(IconStatus(kind: .update, details: [
                L("Sürüm \(update) · aşağıdaki \"Güncelle\" ile kurulur", "Version \(update) · install it with \"Update\" below",
                  es: "Versión \(update) · se instala con «Instalar», abajo", fr: "Version \(update) · à installer avec « Mettre à jour », ci-dessous",
                  de: "Version \(update) · mit „Update“ unten installieren", zh: "版本 \(update) · 点下方“更新”安装"),
            ]))
        }
        return out
    }
}
