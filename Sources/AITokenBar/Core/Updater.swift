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

    var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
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
                  let tag = root["tag_name"] as? String else { throw Failure(message: "Sürüm bilgisi okunamadı.") }
            let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            let dmg = (root["assets"] as? [[String: Any]])?
                .first { ($0["name"] as? String)?.hasSuffix(".dmg") == true }
                .flatMap { $0["browser_download_url"] as? String }
                .flatMap(URL.init(string:))

            if Self.isNewer(latest, than: current), let dmg {
                available = latest
                downloadURL = dmg
                status = "Yeni sürüm: \(latest)"
            } else {
                available = nil
                status = manual ? "Güncel (\(current))." : nil
            }
        } catch {
            if manual { status = "Denetlenemedi: \(error.localizedDescription)" }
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
        status = "İndiriliyor…"
        do {
            let staged = try await Self.stage(from: url, expecting: version)
            try Self.swapAndRelaunch(with: staged)
            NSApp.terminate(nil)
        } catch {
            status = "Güncellenemedi: \(error.localizedDescription)"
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
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(message: "İndirme başarısız.") }
        let dmg = work.appendingPathComponent("update.dmg")
        try fm.moveItem(at: tmp, to: dmg)

        try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-mountpoint", mount.path])
        defer { try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }

        let name = Bundle.main.bundleURL.lastPathComponent
        let source = mount.appendingPathComponent(name)
        guard let info = NSDictionary(contentsOf: source.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info["CFBundleShortVersionString"] as? String == version else {
            throw Failure(message: "İndirilen paket beklenen uygulama değil.")
        }
        let staged = work.appendingPathComponent(name)
        try run("/usr/bin/ditto", [source.path, staged.path])
        return staged
    }

    /// Uygulama kapandıktan sonra eski paketi yenisiyle değiştirip yeniden açan küçük bir betik bırakır.
    /// Kopyalama başarısız olursa eski paket geri konur.
    private static func swapAndRelaunch(with staged: URL) throws {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app" else { throw Failure(message: "Uygulama .app paketi olarak çalışmıyor.") }
        guard FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            throw Failure(message: "Uygulamanın bulunduğu klasöre yazılamıyor.")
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
            throw Failure(message: "\((tool as NSString).lastPathComponent) hata verdi (\(p.terminationStatus)).")
        }
    }
}
