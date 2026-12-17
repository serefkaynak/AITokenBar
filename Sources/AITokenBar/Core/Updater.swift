import Foundation
import AppKit

/// GitHub Releases üzerinden güncelleme: son sürümü sorar, DMG'yi indirir,
/// çalışan .app paketini yenisiyle değiştirir ve uygulamayı yeniden açar.
/// Bağımlılık yok (Sparkle vb. kullanılmaz). İndirme HTTPS ile yalnızca bu depodan yapılır;
/// uygulama Apple onaylı olmadığı için ayrıca bir imza doğrulaması yoktur.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()
    static let autoKey = "update.auto"
    static let repo = "serefkaynak/AITokenBar"

    /// Yüklü olandan yeni bir sürüm varsa numarası.
    @Published private(set) var available: String?
    @Published private(set) var status: String?
    @Published private(set) var isWorking = false

    private var downloadURL: URL?
    private var timer: Timer?

    var current: String {
        #if DEBUG
        // Görsel üretiminde paket olmadığından sürüm ortamdan verilir (scripts/make-screenshots.sh).
        if let v = ProcessInfo.processInfo.environment["AITOKENBAR_PREVIEW_VERSION"] { return v }
        #endif
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Dil değişince eski dilde kalan durum satırını temizler.
    func languageChanged() {
        guard !isWorking else { return }
        status = available.map { L("Yeni sürüm: \($0)", "New version: \($0)", es: "Nueva versión: \($0)", fr: "Nouvelle version : \($0)", de: "Neue Version: \($0)", zh: "新版本：\($0)") }
    }

    /// Açılışta ve 6 saatte bir denetler.
    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check() }
        }
        Task { await check() }
    }

    /// Son sürümü sorar. Otomatik güncelleme açıksa ve yeni sürüm varsa hemen kurar.
    func check(manual: Bool = false) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let url = URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!
            let data = try await HTTP.get(url, headers: ["Accept": "application/vnd.github+json", "User-Agent": "AITokenBar"])
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = root["tag_name"] as? String else { throw Failure(message: L("Sürüm bilgisi okunamadı.", "Could not read the release info.", es: "No se pudo leer la información de la versión.", fr: "Impossible de lire les informations de version.", de: "Versionsinformationen konnten nicht gelesen werden.", zh: "无法读取版本信息。")) }
            let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            let dmg = (root["assets"] as? [[String: Any]])?
                .first { ($0["name"] as? String)?.hasSuffix(".dmg") == true }
                .flatMap { $0["browser_download_url"] as? String }
                .flatMap(URL.init(string:))

            if Self.isNewer(latest, than: current), let dmg {
                available = latest
                downloadURL = dmg
                status = L("Yeni sürüm: \(latest)", "New version: \(latest)", es: "Nueva versión: \(latest)", fr: "Nouvelle version : \(latest)", de: "Neue Version: \(latest)", zh: "新版本：\(latest)")
            } else {
                available = nil
                status = manual ? L("Güncel (\(current)).", "Up to date (\(current)).", es: "Actualizado (\(current)).", fr: "À jour (\(current)).", de: "Aktuell (\(current)).", zh: "已是最新版本 (\(current))。") : nil
            }
        } catch {
            if manual { status = L("Denetlenemedi: \(error.localizedDescription)", "Check failed: \(error.localizedDescription)", es: "No se pudo comprobar: \(error.localizedDescription)", fr: "Vérification impossible : \(error.localizedDescription)", de: "Prüfung fehlgeschlagen: \(error.localizedDescription)", zh: "检查失败：\(error.localizedDescription)") }
            return
        }
        if available != nil, UserDefaults.standard.bool(forKey: Self.autoKey) {
            isWorking = false
            await install()
        }
    }

    /// Yeni sürümü indirir, kurar ve uygulamayı yeniden başlatır.
    func install() async {
        guard !isWorking, let version = available, let url = downloadURL else { return }
        isWorking = true
        MenuBarAnimator.shared.setProgress("update", true)
        defer { MenuBarAnimator.shared.setProgress("update", false) }
        status = L("İndiriliyor…", "Downloading…", es: "Descargando…", fr: "Téléchargement…", de: "Wird geladen…", zh: "正在下载…")
        do {
            let staged = try await Self.stage(from: url, expecting: version)
            try Self.swapAndRelaunch(with: staged)
            NSApp.terminate(nil)
        } catch {
            status = L("Güncellenemedi: \(error.localizedDescription)", "Update failed: \(error.localizedDescription)", es: "No se pudo actualizar: \(error.localizedDescription)", fr: "Échec de la mise à jour : \(error.localizedDescription)", de: "Aktualisierung fehlgeschlagen: \(error.localizedDescription)", zh: "更新失败：\(error.localizedDescription)")
            isWorking = false
        }
    }

    // MARK: Adımlar

    static func isNewer(_ a: String, than b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedDescending
    }

    /// DMG'yi indirir, bağlar, içindeki uygulamayı doğrulayıp geçici bir klasöre kopyalar.
    private nonisolated static func stage(from url: URL, expecting version: String) async throws -> URL {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("AITokenBar-update-\(UUID().uuidString)", isDirectory: true)
        let mount = work.appendingPathComponent("mnt", isDirectory: true)
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)

        let (tmp, resp) = try await URLSession.shared.download(from: url)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(message: L("İndirme başarısız.", "Download failed.", es: "La descarga ha fallado.", fr: "Échec du téléchargement.", de: "Download fehlgeschlagen.", zh: "下载失败。")) }
        let dmg = work.appendingPathComponent("update.dmg")
        try fm.moveItem(at: tmp, to: dmg)

        try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-mountpoint", mount.path])
        defer { try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }

        let name = Bundle.main.bundleURL.lastPathComponent
        let source = mount.appendingPathComponent(name)
        guard let info = NSDictionary(contentsOf: source.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info["CFBundleShortVersionString"] as? String == version else {
            throw Failure(message: L("İndirilen paket beklenen uygulama değil.", "The downloaded package is not the expected app.", es: "El paquete descargado no es la app esperada.", fr: "Le paquet téléchargé n'est pas l'app attendue.", de: "Das geladene Paket ist nicht die erwartete App.", zh: "下载的安装包不是预期的应用。"))
        }
        let staged = work.appendingPathComponent(name)
        try run("/usr/bin/ditto", [source.path, staged.path])
        return staged
    }

    /// Uygulama kapandıktan sonra eski paketi yenisiyle değiştirip yeniden açan küçük bir betik bırakır.
    /// Kopyalama başarısız olursa eski paket geri konur.
    private static func swapAndRelaunch(with staged: URL) throws {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app" else { throw Failure(message: L("Uygulama .app paketi olarak çalışmıyor.", "The app is not running as an .app bundle.", es: "La app no se está ejecutando como paquete .app.", fr: "L'app ne s'exécute pas en tant que paquet .app.", de: "Die App läuft nicht als .app-Paket.", zh: "应用未以 .app 包的形式运行。")) }
        guard FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            throw Failure(message: L("Uygulamanın bulunduğu klasöre yazılamıyor.", "Cannot write to the folder that contains the app.", es: "No se puede escribir en la carpeta que contiene la app.", fr: "Impossible d'écrire dans le dossier qui contient l'app.", de: "In den Ordner der App kann nicht geschrieben werden.", zh: "无法写入应用所在的文件夹。"))
        }
        let script = """
        while kill -0 "$PID" 2>/dev/null; do sleep 0.2; done
        mv "$APP" "$APP.old" || exit 1
        if ditto "$NEW" "$APP"; then rm -rf "$APP.old"; else rm -rf "$APP"; mv "$APP.old" "$APP"; fi
        rm -rf "$WORK"
        open "$APP"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        p.environment = [
            "PATH": "/usr/bin:/bin",
            "PID": String(ProcessInfo.processInfo.processIdentifier),
            "APP": app.path,
            "NEW": staged.path,
            "WORK": staged.deletingLastPathComponent().path,
        ]
        try p.run()
    }

    private nonisolated static func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw Failure(message: L("\((tool as NSString).lastPathComponent) hata verdi (\(p.terminationStatus)).", "\((tool as NSString).lastPathComponent) failed (\(p.terminationStatus)).", es: "\((tool as NSString).lastPathComponent) ha fallado (\(p.terminationStatus)).", fr: "\((tool as NSString).lastPathComponent) a échoué (\(p.terminationStatus)).", de: "\((tool as NSString).lastPathComponent) ist fehlgeschlagen (\(p.terminationStatus)).", zh: "\((tool as NSString).lastPathComponent) 执行失败 (\(p.terminationStatus))。"))
        }
    }
}
