import Foundation
import Security
import SQLite3
import Testing
@testable import AITokenBar

/// Her test kendi geçici klasöründe çalışır; kullanıcının gerçek dosyalarına dokunulmaz.
private func tempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aitb-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func append(_ text: String, to url: URL) throws {
    if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
    let h = try FileHandle(forWritingTo: url)
    try h.seekToEnd()
    try h.write(contentsOf: Data(text.utf8))
    try h.close()
}

private func usageLine(id: String, input: Int, at date: Date, cwd: String? = nil) -> String {
    let dir = cwd.map { #""cwd":"\#($0)","# } ?? ""
    return #"{"timestamp":"\#(Dates.isoString(date))",\#(dir)"requestId":"r-\#(id)","message":{"id":"\#(id)","model":"claude-opus-5-5","usage":{"input_tokens":\#(input),"output_tokens":1}}}"# + "\n"
}

@Suite struct JSONLTailTests {
    @Test func readsOnlyWhatWasAppended() throws {
        let file = try tempDir().appendingPathComponent("a.jsonl")
        try append("one\ntwo\n", to: file)
        let first = try #require(JSONLTail.read(file, after: nil))
        #expect(!first.incremental && String(decoding: first.chunk, as: UTF8.self) == "one\ntwo\n")
        #expect(first.state.offset == 8)

        try append("three\n", to: file)
        let second = try #require(JSONLTail.read(file, after: first.state))
        #expect(second.incremental && String(decoding: second.chunk, as: UTF8.self) == "three\n")
        #expect(second.state.offset == 14)

        // Değişiklik yokken: boş parça, konum aynı.
        let third = try #require(JSONLTail.read(file, after: second.state))
        #expect(third.incremental && third.chunk.isEmpty && third.state == second.state)
    }

    @Test func halfWrittenLineWaitsForItsNewline() throws {
        let file = try tempDir().appendingPathComponent("a.jsonl")
        try append("one\ntw", to: file)
        let first = try #require(JSONLTail.read(file, after: nil))
        #expect(String(decoding: first.chunk, as: UTF8.self) == "one\n" && first.state.offset == 4)
        try append("o\n", to: file)
        let second = try #require(JSONLTail.read(file, after: first.state))
        #expect(second.incremental && String(decoding: second.chunk, as: UTF8.self) == "two\n")
    }

    @Test func rewrittenOrTruncatedFileIsReadFromTheStart() throws {
        let file = try tempDir().appendingPathComponent("a.jsonl")
        try append("alpha\nbeta\n", to: file)
        let first = try #require(JSONLTail.read(file, after: nil))

        // Aynı uzunlukta ama içeriği farklı: baştan okunmalı.
        try Data("ALPHA\nBETA\ngamma\n".utf8).write(to: file)
        let rewritten = try #require(JSONLTail.read(file, after: first.state))
        #expect(!rewritten.incremental && String(decoding: rewritten.chunk, as: UTF8.self) == "ALPHA\nBETA\ngamma\n")

        // Kısalmış dosya: baştan okunmalı.
        try Data("x\n".utf8).write(to: file)
        let truncated = try #require(JSONLTail.read(file, after: rewritten.state))
        #expect(!truncated.incremental && String(decoding: truncated.chunk, as: UTF8.self) == "x\n")
    }

    @Test func claudeCodeReaderAddsAppendedRecordsWithoutRereading() async throws {
        let root = try tempDir()
        let dir = root.appendingPathComponent("proj")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("s.jsonl")
        let now = Date()
        let big = String(repeating: "x", count: 4000)
        try append(#"{"type":"user","note":"\#(big)"}"# + "\n" + usageLine(id: "m1", input: 10, at: now, cwd: "/Users/someone/work/alpha"), to: file)

        let provider = ClaudeCodeProvider(roots: [root])
        let since = now.addingTimeInterval(-3600)
        let first = try await provider.fetch(since: since, secret: nil)
        #expect(first.count == 1 && first[0].project == "alpha")
        let firstBytes = await provider.lastBytesRead
        #expect(firstBytes > 4000)

        // Eklenen satırda klasör yazmıyor: proje adı dosyanın daha önce okunan kısmından sürmeli.
        let line = usageLine(id: "m2", input: 20, at: now)
        try append(line, to: file)
        let second = try await provider.fetch(since: since, secret: nil)
        #expect(second.map(\.tokens.input).sorted() == [10, 20])
        #expect(second.allSatisfy { $0.project == "alpha" })
        #expect(await provider.lastBytesRead == line.utf8.count)

        // Aynı mesaj yinelenirse (resume) bir kez sayılır.
        try append(usageLine(id: "m2", input: 20, at: now), to: file)
        #expect(try await provider.fetch(since: since, secret: nil).count == 2)

        // Dosya baştan yazılırsa eski kayıtlar atılır.
        try Data(usageLine(id: "n1", input: 7, at: now).utf8).write(to: file)
        let rewritten = try await provider.fetch(since: since, secret: nil)
        #expect(rewritten.map(\.tokens.input) == [7])
    }
}

@Suite struct SecurityToolTests {
    private let blob = Data(#"{"claudeAiOauth":{"accessToken":"tok-123"}}"#.utf8) + Data("\n".utf8)

    @Test func readsThroughTheToolWithoutListing() {
        var asked: [String] = []
        let (data, status) = PlanLimits.toolBlob(run: { asked.append($0); return (0, self.blob) }, listed: { Issue.record("liste gerekmemeliydi"); return [] })
        #expect(status == errSecSuccess && asked == ["Claude Code-credentials"])
        #expect(data.flatMap(PlanLimits.token(in:)) == "tok-123")
    }

    @Test func fallsBackToSuffixedRecordName() {
        var asked: [String] = []
        let (data, status) = PlanLimits.toolBlob(
            run: { name in asked.append(name); return name.hasSuffix("-ab12") ? (0, self.blob) : (44, Data()) },
            listed: { [("Other", nil), ("Claude Code-credentials-ab12", Date()), ("Claude Code-credentials-old", .distantPast)] })
        #expect(status == errSecSuccess && data != nil)
        #expect(asked == ["Claude Code-credentials", "Claude Code-credentials-ab12"])
    }

    @Test func tellsMissingFromDenied() {
        let missing = PlanLimits.toolBlob(run: { _ in (44, Data()) }, listed: { [] })
        #expect(missing.0 == nil && PlanLimits.problem(keychainStatus: missing.1, foundRecord: false) == .missing)
        let denied = PlanLimits.toolBlob(run: { _ in (51, Data()) }, listed: { Issue.record("reddedilince liste gerekmemeliydi"); return [] })
        #expect(denied.0 == nil && PlanLimits.problem(keychainStatus: denied.1, foundRecord: false) == .denied)
        // Reddedilme mesajı çözümü de söyler.
        #expect(PlanLimits.SessionProblem.denied.message.count > PlanLimits.SessionProblem.missing.message.count)
    }
}

@Suite struct StatusBridgeTests {
    /// Claude Code belgelerindeki örnek girdinin ilgili kısmı.
    private func input(five: Double?, fiveReset: Double = 1_800_018_000, week: Double? = 41.2, weekReset: Double = 1_800_450_000) -> [String: Any] {
        var limits: [String: Any] = [:]
        if let five { limits["five_hour"] = ["used_percentage": five, "resets_at": fiveReset] }
        if let week { limits["seven_day"] = ["used_percentage": week, "resets_at": weekReset] }
        return ["model": ["display_name": "Opus"], "rate_limits": limits]
    }
    private let now = 1_800_000_000.0

    @Test func readsRateLimitsFromStatusLineInput() throws {
        let json = #"{"session_id":"abc","rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1800018000},"seven_day":{"used_percentage":41.2,"resets_at":1800450000}}}"#
        let parsed = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        let obj = try #require(parsed)
        let s = try #require(StatusBridge.merged(nil, input: obj, now: now))
        #expect(s.fiveHour == .init(used: 23.5, resetsAt: 1_800_018_000) && s.week == .init(used: 41.2, resetsAt: 1_800_450_000) && s.updated == now)

        let plan = StatusBridge.planUsage(s, now: Date(timeIntervalSince1970: now))
        #expect(abs(plan.fiveHour.fraction - 0.235) < 1e-9 && plan.fiveHour.resetsAt == Date(timeIntervalSince1970: 1_800_018_000))
        #expect(abs(plan.week.fraction - 0.412) < 1e-9 && plan.models.isEmpty)
    }

    @Test func inputWithoutLimitsKeepsWhatWeHave() {
        // API kullanıcıları ve oturumun ilk yanıtından önce: rate_limits yok.
        #expect(StatusBridge.merged(nil, input: ["model": ["id": "x"]], now: now) == nil)
        #expect(StatusBridge.merged(nil, input: ["rate_limits": [String: Any]()], now: now) == nil)
        // Yalnızca bir pencere geldiyse diğeri eldeki değerde kalır.
        let old = StatusBridge.merged(nil, input: input(five: 30), now: now)
        let next = StatusBridge.merged(old, input: input(five: 35, week: nil), now: now + 60)
        #expect(next?.fiveHour?.used == 35 && next?.week?.used == 41.2)
    }

    @Test func parallelSessionsDoNotMakeTheNumberJumpBack() {
        let a = StatusBridge.merged(nil, input: input(five: 40), now: now)
        // Başka bir oturum biraz eski (düşük) yüzdeyi bildiriyor: yüksek olan kalır.
        let b = StatusBridge.merged(a, input: input(five: 37, fiveReset: 1_800_018_030), now: now + 30)
        #expect(b?.fiveHour?.used == 40)
        // Uzun süre sonra gelen düşük değer kabul edilir (limit gerçekten değişmiş olabilir).
        let c = StatusBridge.merged(b, input: input(five: 12), now: now + 30 + 3600)
        #expect(c?.fiveHour?.used == 12)
        // Yeni pencere (sıfırlanma anı ileride): yeni değer, düşük olsa da.
        let d = StatusBridge.merged(a, input: input(five: 3, fiveReset: 1_800_036_000), now: now + 60)
        #expect(d?.fiveHour == .init(used: 3, resetsAt: 1_800_036_000))
        // Bitmiş bir pencerenin eski verisi yenisini ezmez.
        let e = StatusBridge.merged(d, input: input(five: 90), now: now + 90)
        #expect(e?.fiveHour == .init(used: 3, resetsAt: 1_800_036_000))
    }

    @Test func finishedWindowShowsAsIdle() {
        let s = StatusBridge.Snapshot(fiveHour: .init(used: 80, resetsAt: now - 1), week: .init(used: 50, resetsAt: now + 1000), updated: now - 500)
        let plan = StatusBridge.planUsage(s, now: Date(timeIntervalSince1970: now))
        #expect(plan.fiveHour == .init(fraction: 0, resetsAt: nil) && plan.week.fraction == 0.5)
        // Satırda yalnızca süren pencereler görünür.
        let line = StatusBridge.line(s, now: now)
        #expect(line?.contains("50") == true && line?.contains("80") == false)
        #expect(StatusBridge.line(.init(fiveHour: nil, week: nil, updated: now), now: now) == nil)
    }

    @Test func ourTextJoinsTheUsersOwnStatusLine() {
        #expect(StatusBridge.compose(previous: nil, ours: "5h 42%") == "5h 42%")
        #expect(StatusBridge.compose(previous: "main ✓\n", ours: nil) == "main ✓")
        #expect(StatusBridge.compose(previous: "main ✓\nline two\n", ours: "5h 42%") == "main ✓  5h 42%\nline two")
        #expect(StatusBridge.compose(previous: "", ours: nil) == "")
    }

    @Test func previousCommandGetsTheSameInput() {
        let out = StatusBridge.runPrevious("read line; printf 'got:%s' \"$line\"", input: Data("hello\n".utf8))
        #expect(out == "got:hello")
        // Girdiyi okumayan komut da sorun çıkarmaz.
        #expect(StatusBridge.runPrevious("echo plain", input: Data(repeating: 65, count: 200_000)) == "plain\n")
        // Takılan komut süre dolunca bırakılır.
        let started = Date()
        _ = StatusBridge.runPrevious("sleep 30", input: Data(), timeout: 0.5)
        #expect(Date().timeIntervalSince(started) < 5)
    }

    private let exe = "/Applications/AITokenBar.app/Contents/MacOS/AITokenBar"

    private func object(_ data: Data?) throws -> [String: Any] {
        let data = try #require(data)
        let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return try #require(parsed)
    }

    @Test func installKeepsOtherSettingsAndRemembersTheUsersLine() throws {
        // Ayar dosyası yokken.
        let fresh = try StatusBridge.installing(executable: exe, in: nil)
        #expect(fresh.previous == .none)
        let created = try object(fresh.settings)
        #expect((created["statusLine"] as? [String: Any])?["command"] as? String == "\"\(exe)\" --statusline")
        #expect(StatusBridge.isInstalled(in: fresh.settings))

        // Kullanıcının kendi durum satırı ve başka ayarları varken.
        let mine = Data(#"{"model":"opus","hooks":{"Stop":[]},"statusLine":{"type":"command","command":"~/.claude/line.sh","padding":2}}"#.utf8)
        #expect(!StatusBridge.isInstalled(in: mine))
        let r = try StatusBridge.installing(executable: exe, in: mine)
        let root = try object(r.settings)
        #expect(root["model"] as? String == "opus" && root["hooks"] != nil)
        let line = try #require(root["statusLine"] as? [String: Any])
        #expect(line["type"] as? String == "command" && line["padding"] as? Int == 2)
        guard case .entry(let saved) = r.previous else { Issue.record("önceki girdi saklanmalıydı"); return }
        #expect(try object(saved)["command"] as? String == "~/.claude/line.sh")

        // Zaten kuruluyken: değişiklik yok, saklanan girdiye dokunulmaz.
        let again = try StatusBridge.installing(executable: exe, in: r.settings)
        #expect(again.settings == nil && again.previous == .keep)
        // Uygulama taşınmışsa yalnızca yol güncellenir.
        let moved = try StatusBridge.installing(executable: "/Users/x/Apps/AITokenBar.app/Contents/MacOS/AITokenBar", in: r.settings)
        #expect(moved.previous == .keep)
        #expect((try object(moved.settings)["statusLine"] as? [String: Any])?["command"] as? String == "\"/Users/x/Apps/AITokenBar.app/Contents/MacOS/AITokenBar\" --statusline")

        // Kaldırınca kullanıcının girdisi aynen geri gelir.
        let restored = try object(try StatusBridge.removing(in: r.settings, previous: saved))
        #expect((restored["statusLine"] as? NSDictionary) == (try object(mine)["statusLine"] as? NSDictionary))
        #expect(restored["model"] as? String == "opus")
        // Saklanan girdi yoksa anahtar silinir.
        #expect(try object(try StatusBridge.removing(in: fresh.settings, previous: nil))["statusLine"] == nil)
        // Kullanıcı sonradan kendi satırını koyduysa dokunulmaz.
        #expect(try StatusBridge.removing(in: mine, previous: saved) == nil)
        // Bozuk dosya değiştirilmez.
        #expect(throws: (any Error).self) { try StatusBridge.installing(executable: self.exe, in: Data("[1,2]".utf8)) }
    }

    @Test func installAndUninstallOnDiskAreReversible() throws {
        let dir = try tempDir()
        let settings = dir.appendingPathComponent("settings.json"), previous = dir.appendingPathComponent("previous.json")
        let original = Data(#"{"effortLevel":"high","statusLine":{"command":"echo hi","type":"command"}}"#.utf8)
        try original.write(to: settings)

        try StatusBridge.install(settings: settings, previousFile: previous, executable: exe)
        #expect(StatusBridge.isInstalled(in: try Data(contentsOf: settings)))
        #expect(StatusBridge.previousCommand(from: previous) == "echo hi")
        // İlk değişiklikten önce yedek alınır.
        #expect(try Data(contentsOf: dir.appendingPathComponent("settings.json.aitokenbar-backup")) == original)

        // İkinci kurulum saklanan girdiyi bozmaz.
        try StatusBridge.install(settings: settings, previousFile: previous, executable: exe)
        #expect(StatusBridge.previousCommand(from: previous) == "echo hi")

        try StatusBridge.uninstall(settings: settings, previousFile: previous)
        let after = try object(try Data(contentsOf: settings))
        #expect((after["statusLine"] as? [String: Any])?["command"] as? String == "echo hi" && after["effortLevel"] as? String == "high")
        #expect(!FileManager.default.fileExists(atPath: previous.path))
    }

    @Test func bridgeIsOnlyInstalledFromAPermanentLocation() {
        #expect(StatusBridge.isStableLocation(exe, readOnlyVolume: false))
        #expect(!StatusBridge.isStableLocation("/Volumes/AITokenBar/AITokenBar.app/Contents/MacOS/AITokenBar", readOnlyVolume: true))                       // disk imajı
        #expect(!StatusBridge.isStableLocation("/private/var/folders/x/T/AppTranslocation/1234/d/AITokenBar.app/Contents/MacOS/AITokenBar", readOnlyVolume: false))
        #expect(!StatusBridge.isStableLocation("/Users/x/AITokenBar/.build/debug/AITokenBar", readOnlyVolume: false))                                        // paket değil
    }

    @Test func snapshotRoundTrip() throws {
        let file = try tempDir().appendingPathComponent("statusline.json")
        #expect(StatusBridge.readSnapshot(from: file) == nil)
        let s = StatusBridge.Snapshot(fiveHour: .init(used: 12.5, resetsAt: now + 100), week: nil, updated: now)
        StatusBridge.writeSnapshot(s, to: file)
        #expect(StatusBridge.readSnapshot(from: file) == s)
    }
}

@Suite struct UsageArchiveTests {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return c
    }
    private func at(_ day: Int, hour: Int = 12) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
    private func rec(_ date: Date, _ model: String = "claude-opus-5-5", input: Int, project: String? = "alpha") -> (id: ProviderID, record: UsageRecord) {
        (.claudeCode, UsageRecord(date: date, model: model, tokens: TokenBreakdown(input: input, output: 1), costUSD: 0.5, project: project))
    }

    @Test func sumsPerDaySourceModelAndProject() {
        let rows = UsageArchive.totals([rec(at(10, hour: 1), input: 10), rec(at(10, hour: 23), input: 5), rec(at(10), "claude-haiku-5-5", input: 2),
                                        rec(at(11, hour: 0), input: 7), rec(at(10), input: 3, project: "beta")], calendar: cal)
        #expect(rows.count == 4)
        let main = rows.first { $0.day == "2026-12-10" && $0.model == "claude-opus-5-5" && $0.project == "alpha" }
        #expect(main?.input == 15 && main?.output == 2 && main?.cost == 1.0 && main?.source == "claudeCode")
        // Gece yarısından sonraki kayıt ertesi güne yazılır (yerel saatle).
        #expect(rows.contains { $0.day == "2026-12-11" && $0.input == 7 })
    }

    @Test func keepsTheLargerTotalAndDropsVeryOldDays() {
        let today = at(17)
        let old = [DayTotal(day: "2026-12-10", source: "claudeCode", model: "m", project: nil, input: 100),
                   DayTotal(day: "2026-12-11", source: "claudeCode", model: "m", project: nil, input: 40),
                   DayTotal(day: "2025-10-01", source: "claudeCode", model: "m", project: nil, input: 9)]
        // 10 Aralık'ın dosyaları kısmen silinmiş (taze toplam küçük), 11 Aralık büyümüş, 12 Aralık yeni.
        let fresh = [DayTotal(day: "2026-12-10", source: "claudeCode", model: "m", project: nil, input: 30),
                     DayTotal(day: "2026-12-11", source: "claudeCode", model: "m", project: nil, input: 55),
                     DayTotal(day: "2026-12-12", source: "claudeCode", model: "m", project: nil, input: 1)]
        let merged = UsageArchive.merged(old, fresh: fresh, today: today, calendar: cal)
        #expect(merged.map(\.day) == ["2026-12-10", "2026-12-11", "2026-12-12"])
        #expect(merged.map(\.input) == [100, 55, 1])
        // Değişiklik yoksa sonuç aynı kalır (gereksiz yazma olmasın).
        #expect(UsageArchive.merged(merged, fresh: fresh, today: today, calendar: cal) == merged)
    }

    @Test func archivedDaysComeBackAsRecordsInRange() throws {
        let rows = [DayTotal(day: "2026-10-01", source: "claudeCode", model: "m", project: "alpha", input: 5, output: 1, cost: 2),
                    DayTotal(day: "2026-11-17", source: "codex", model: "g", project: nil, input: 7),
                    DayTotal(day: "2026-11-18", source: "claudeCode", model: "m", project: nil, input: 9),
                    DayTotal(day: "2026-11-01", source: "gone", model: "m", project: nil, input: 1)]
        let got = UsageArchive.records(rows, from: at(1).addingTimeInterval(-90 * 86400), before: cal.date(from: DateComponents(year: 2026, month: 11, day: 18))!, calendar: cal)
        #expect(got.map(\.record.tokens.input).sorted() == [5, 7])   // bitiş günü dahil değil, tanınmayan kaynak atlanır
        let first = try #require(got.first { $0.id == .claudeCode })
        #expect(first.record.costUSD == 2 && first.record.project == "alpha" && UsageArchive.dayString(first.record.date, calendar: cal) == "2026-10-01")

        let file = try tempDir().appendingPathComponent("usage-history.json")
        UsageArchive.save(rows, to: file)
        #expect(UsageArchive.load(from: file) == rows)
        #expect(UsageArchive.load(from: file.appendingPathExtension("missing")).isEmpty)
    }

    @MainActor @Test func historyUsesArchiveOnlyBeforeTheLiveWindow() {
        let today = Date()
        let live = UsageRecord(date: today, model: "claude-opus-5-5", tokens: TokenBreakdown(input: 11), costUSD: nil)
        let day = { (back: Int) in UsageArchive.dayString(Calendar.current.date(byAdding: .day, value: -back, to: today)!) }
        let archive = [DayTotal(day: day(60), source: "claudeCode", model: "m", project: nil, input: 500),
                       DayTotal(day: day(5), source: "claudeCode", model: "m", project: nil, input: 999),     // canlı pencerede: arşivden alınmaz
                       DayTotal(day: day(60), source: "qwen", model: "q", project: nil, input: 70)]           // kapalı kaynak
        let store = UsageStore(previewPlan: nil, snapshots: [.claudeCode: ProviderSnapshot(records: [live])], archive: archive)
        let far = Calendar.current.date(byAdding: .day, value: -89, to: store.todayStart)!
        #expect(store.historyEntries(since: far).map(\.record.tokens.input).sorted() == [11, 500])
        #expect(store.historyEntries(since: store.historyStart).map(\.record.tokens.input) == [11])
    }

    @Test func planValueReadsAsAMultiple() {
        #expect(UsageStore.PlanValue(spent: 2140, price: 100).text == "≈$2140.00 · 21×")
        #expect(UsageStore.PlanValue(spent: 68, price: 20).text == "≈$68.00 · 3.4×")
        #expect(UsageStore.PlanValue(spent: 5, price: 0).multiple == 0)
    }
}

@Suite struct OpenCodeTests {
    /// OpenCode 1.18'in yazdığı gerçek bir asistan mesajının biçimi.
    private let assistant = #"{"parentID":"msg_1","role":"assistant","mode":"build","agent":"build","path":{"cwd":"/Users/someone/work/alpha","root":"/"},"cost":0.0123,"tokens":{"total":11167,"input":11151,"output":3,"reasoning":13,"cache":{"write":5,"read":7}},"modelID":"big-pickle","providerID":"opencode","time":{"created":1797494157319,"completed":1797494160973},"finish":"stop"}"#

    @Test func readsAssistantMessageTokens() throws {
        let r = try #require(OpenCodeProvider.record(created: 1, data: Data(assistant.utf8)))
        #expect(r.model == "big-pickle" && r.project == "alpha" && r.costUSD == 0.0123)
        #expect(r.tokens == TokenBreakdown(input: 11151, output: 16, cacheRead: 7, cacheWrite: 5))
        #expect(abs(r.date.timeIntervalSince1970 - 1_797_494_157.319) < 0.001)
        // Kullanıcı mesajı, tokensiz mesaj ve bozuk veri sayılmaz.
        #expect(OpenCodeProvider.record(created: 1, data: Data(#"{"role":"user","time":{"created":5}}"#.utf8)) == nil)
        #expect(OpenCodeProvider.record(created: 1, data: Data(#"{"role":"assistant","tokens":{"input":0,"output":0}}"#.utf8)) == nil)
        #expect(OpenCodeProvider.record(created: 1, data: Data("not json".utf8)) == nil)
    }

    private func makeDatabase(_ url: URL, sql: String) throws {
        var db: OpaquePointer?
        #expect(sqlite3_open(url.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &err)
        if rc != SQLITE_OK { Issue.record("sqlite: \(err.map { String(cString: $0) } ?? "?")") }
    }

    @Test func readsMessagesFromTheDatabaseSinceADate() async throws {
        let db = try tempDir().appendingPathComponent("opencode.db")
        let quoted = assistant.replacingOccurrences(of: "'", with: "''")
        try makeDatabase(db, sql: """
        CREATE TABLE message (id text PRIMARY KEY, session_id text NOT NULL, time_created integer NOT NULL, time_updated integer NOT NULL, data text NOT NULL);
        INSERT INTO message VALUES ('m0', 's', 1797494157084, 1797494157084, '{"role":"user","time":{"created":1797494157084}}');
        INSERT INTO message VALUES ('m1', 's', 1797494157319, 1797494160973, '\(quoted)');
        INSERT INTO message VALUES ('old', 's', 1700000000000, 1700000000000, '\(quoted)');
        """)
        let provider = OpenCodeProvider(url: db)
        let records = try await provider.fetch(since: Date(timeIntervalSince1970: 1_797_000_000), secret: nil)
        #expect(records.count == 1 && records[0].tokens.total == 11151 + 16 + 7 + 5)
        // Daha geniş aralık istenince önbellek yanıltmaz.
        #expect(try await provider.fetch(since: Date(timeIntervalSince1970: 1_600_000_000), secret: nil).count == 2)
    }

    @Test func explainsMissingOrUnknownDatabase() async throws {
        let dir = try tempDir()
        await #expect(throws: (any Error).self) { try await OpenCodeProvider(url: dir.appendingPathComponent("none.db")).fetch(since: .distantPast, secret: nil) }
        let other = dir.appendingPathComponent("other.db")
        try makeDatabase(other, sql: "CREATE TABLE something (id integer);")
        await #expect(throws: (any Error).self) { try await OpenCodeProvider(url: other).fetch(since: .distantPast, secret: nil) }
    }
}

/// Oturumun ne zaman okunduğu: macOS izin penceresi gereğinden sık çıkmasın.
/// Gerçek Keychain'e dokunulmaz; kayıt, dosya ve sorgu sahte kapanışlarla verilir.
@Suite struct PlanSessionTests {
    private final class World: @unchecked Sendable {
        var record: PlanSession.Record = (Data(#"{"claudeAiOauth":{"accessToken":"t1"}}"#.utf8), errSecSuccess)
        var file: Data?
        var stamp: Date? = Date(timeIntervalSince1970: 1_000)
        /// Uç noktanın kabul ettiği belirteçler.
        var valid: Set<String> = ["t1"]
        var asked: [String] = []

        func set(token: String) {
            record = (Data("{\"claudeAiOauth\":{\"accessToken\":\"\(token)\"}}".utf8), errSecSuccess)
            stamp = stamp.map { $0.addingTimeInterval(60) }
        }
    }

    private func fetch(_ s: PlanSession, _ w: World, userInitiated: Bool = false) async throws -> String {
        try await s.fetch(userInitiated: userInitiated, record: { w.record }, file: { w.file }, stamp: { w.stamp }) { token in
            w.asked.append(token)
            guard w.valid.contains(token) else { throw ProviderError.http(401, "") }
            return "ok:\(token)"
        }
    }

    /// Hiç dokunulmamış bir kurulumda kayıt Claude Code'un aracıyla okunur: macOS parola penceresi çıkmaz.
    @MainActor @Test func claudeCodeToolIsTheDefaultReadPath() {
        UsageStore.registerDefaults()
        #expect(UserDefaults.standard.object(forKey: PlanLimits.securityToolKey) as? Bool == true)
    }

    @Test func tokenIsReadOnceAndReused() async throws {
        let s = PlanSession(), w = World()
        for _ in 0..<5 { #expect(try await fetch(s, w) == "ok:t1") }
        #expect(s.reads == 1)                       // eskiden her sorguda okunuyordu
        #expect(w.asked == ["t1", "t1", "t1", "t1", "t1"])
    }

    @Test func renewedSessionIsPickedUpWithOneMoreRead() async throws {
        let s = PlanSession(), w = World()
        _ = try await fetch(s, w)
        // Claude Code oturumu yeniledi: kayıt değişti, eski belirteç artık geçmiyor.
        w.set(token: "t2")
        w.valid = ["t2"]
        #expect(try await fetch(s, w) == "ok:t2")
        #expect(s.reads == 2)
        #expect(try await fetch(s, w) == "ok:t2")
        #expect(s.reads == 2)
    }

    @Test func expiredSessionIsNotReadAgainUntilTheRecordChanges() async throws {
        let s = PlanSession(), w = World()
        _ = try await fetch(s, w)
        w.valid = []                                // süresi doldu, Claude Code çalışmıyor: kayıt aynı
        for _ in 0..<4 { await #expect(throws: (any Error).self) { try await self.fetch(s, w) } }
        #expect(s.reads == 1)                       // aynı belirteci verecek kaydı yeniden okumak boşuna pencere çıkarırdı
        #expect(w.asked.count == 2)                 // reddedilen belirteçle yeniden de sorulmaz
        w.set(token: "t2")
        w.valid = ["t2"]
        #expect(try await fetch(s, w) == "ok:t2")   // Claude Code çalışınca kendiliğinden düzelir
        #expect(s.reads == 2)
    }

    @Test func freshlyReadTokenThatIsRejectedIsNotReadTwice() async throws {
        let s = PlanSession(), w = World()
        w.valid = []
        await #expect(throws: (any Error).self) { try await self.fetch(s, w) }
        #expect(s.reads == 1)
        await #expect(throws: (any Error).self) { try await self.fetch(s, w) }
        #expect(s.reads == 1)
        // Kullanıcı Yenile'ye basarsa bir kez daha denenir.
        await #expect(throws: (any Error).self) { try await self.fetch(s, w, userInitiated: true) }
        #expect(s.reads == 2)
    }

    @Test func refusalIsNotAskedAgainUntilTheUserRefreshes() async throws {
        let s = PlanSession(), w = World()
        w.record = (nil, errSecAuthFailed)          // pencere reddedildi
        await #expect(throws: (any Error).self) { try await self.fetch(s, w) }
        #expect(s.isRefused)
        for _ in 0..<10 { await #expect(throws: (any Error).self) { try await self.fetch(s, w) } }
        #expect(s.reads == 1)                       // eskiden dakikada bir yeniden soruluyordu
        #expect(w.asked.isEmpty)
        // Kullanıcı Yenile'ye bastı ve bu kez izin verdi.
        w.record = (Data(#"{"claudeAiOauth":{"accessToken":"t1"}}"#.utf8), errSecSuccess)
        #expect(try await fetch(s, w, userInitiated: true) == "ok:t1")
        #expect(s.reads == 2)
        #expect(!s.isRefused)
    }

    @Test func refusalAfterRenewalAlsoStopsAsking() async throws {
        let s = PlanSession(), w = World()
        _ = try await fetch(s, w)
        // Oturum yenilendi, macOS izni sıfırladı ve kullanıcı bu kez pencereyi reddetti.
        w.valid = ["t2"]
        w.stamp = w.stamp.map { $0.addingTimeInterval(60) }
        w.record = (nil, errSecUserCanceled)
        await #expect(throws: (any Error).self) { try await self.fetch(s, w) }
        #expect(s.reads == 2)
        for _ in 0..<5 { await #expect(throws: (any Error).self) { try await self.fetch(s, w) } }
        #expect(s.reads == 2)
    }

    @Test func dialogThatCouldNotBeShownIsRetried() async throws {
        let s = PlanSession(), w = World()
        w.record = (nil, errSecInteractionNotAllowed)   // ekran kilitliyken: kullanıcı reddetmedi
        await #expect(throws: (any Error).self) { try await self.fetch(s, w) }
        #expect(!s.isRefused)
        #expect(PlanLimits.problem(keychainStatus: errSecInteractionNotAllowed, foundRecord: false) == .blocked)
        w.record = (Data(#"{"claudeAiOauth":{"accessToken":"t1"}}"#.utf8), errSecSuccess)
        #expect(try await fetch(s, w) == "ok:t1")       // sonraki yenilemede kendiliğinden düzelir
        #expect(s.reads == 2)
    }

    @Test func unknownRecordDateDoesNotBlockRecovery() async throws {
        let s = PlanSession(), w = World()
        w.stamp = nil                               // kaydın tarihi okunamıyor
        w.valid = []
        await #expect(throws: (any Error).self) { try await self.fetch(s, w) }
        w.record = (Data(#"{"claudeAiOauth":{"accessToken":"t2"}}"#.utf8), errSecSuccess)
        w.valid = ["t2"]
        #expect(try await fetch(s, w) == "ok:t2")   // "değişmedi" sayılıp sonsuza dek beklenmez
    }

    @Test func toolReportsADialogThatCouldNotBeShownAsBlocked() {
        let blocked = PlanLimits.toolBlob(run: { _ in (36, Data()) }, listed: { [] })
        #expect(blocked.1 == errSecInteractionNotAllowed)
        let refused = PlanLimits.toolBlob(run: { _ in (128, Data()) }, listed: { [] })
        #expect(PlanLimits.problem(keychainStatus: refused.1, foundRecord: false) == .denied)
    }

    @Test func missingRecordIsNotARefusal() async throws {
        let s = PlanSession(), w = World()
        w.record = (nil, errSecItemNotFound)        // Claude Code'da hiç giriş yapılmamış: pencere çıkmaz, denemek serbest
        await #expect(throws: (any Error).self) { try await self.fetch(s, w) }
        #expect(!s.isRefused)
        w.record = (Data(#"{"claudeAiOauth":{"accessToken":"t1"}}"#.utf8), errSecSuccess)
        #expect(try await fetch(s, w) == "ok:t1")   // giriş yapılınca kendiliğinden bulunur
    }

    @Test func credentialsFileIsUsedWithoutTouchingARefusedKeychain() async throws {
        let s = PlanSession(), w = World()
        w.record = (nil, errSecAuthFailed)
        await #expect(throws: (any Error).self) { try await self.fetch(s, w) }
        w.file = Data(#"{"claudeAiOauth":{"accessToken":"t1"}}"#.utf8)
        #expect(try await fetch(s, w) == "ok:t1")
        #expect(s.reads == 1)
    }

    @Test func changingTheSettingForgetsEverything() async throws {
        let s = PlanSession(), w = World()
        w.record = (nil, errSecAuthFailed)
        await #expect(throws: (any Error).self) { try await self.fetch(s, w) }
        s.reset()
        #expect(!s.isRefused)
        w.record = (Data(#"{"claudeAiOauth":{"accessToken":"t1"}}"#.utf8), errSecSuccess)
        #expect(try await fetch(s, w) == "ok:t1")   // yeni okuma yolu hemen denenir
    }

    @Test func otherErrorsKeepTheToken() async throws {
        let s = PlanSession(), w = World()
        _ = try await fetch(s, w)
        // Ağ hatası ya da 429: belirteç hâlâ geçerli, kayıt yeniden okunmaz.
        await #expect(throws: (any Error).self) {
            try await s.fetch(userInitiated: false, record: { w.record }, file: { w.file }, stamp: { w.stamp }) { _ -> String in
                throw ProviderError.http(429, "")
            }
        }
        #expect(try await fetch(s, w) == "ok:t1")
        #expect(s.reads == 1)
    }
}
