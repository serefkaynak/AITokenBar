import Foundation
import Security
import Testing
@testable import AITokenBar

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

@Suite struct FormatTests {
    @Test func tokens() {
        #expect(Fmt.tokens(999) == "999")
        #expect(Fmt.tokens(1_500) == "1.5K")
        #expect(Fmt.tokens(2_340_000) == "2.3M")
        #expect(Fmt.tokens(1_250_000_000) == "1.25B")
    }

    @Test func csvHandlesQuotedFields() {
        let rows = CSV.parse("a,b\n\"x, y\",\"he said \"\"hi\"\"\"\n")
        #expect(rows == [["a", "b"], ["x, y", "he said \"hi\""]])
    }

    @MainActor @Test func versionComparison() {
        #expect(Updater.isNewer("1.10", than: "1.9"))
        #expect(Updater.isNewer("2.0", than: "1.99"))
        #expect(!Updater.isNewer("1.2", than: "1.2"))
        #expect(!Updater.isNewer("1.1", than: "1.2"))
    }
}

@Suite struct PlanThrottleTests {
    @Test func respectsMinimumIntervalUnlessForced() {
        var t = PlanThrottle()
        #expect(t.shouldFetch(now: t0, force: false))
        t.succeeded(now: t0)
        #expect(!t.shouldFetch(now: t0 + 60, force: false))
        #expect(t.shouldFetch(now: t0 + 60, force: true))
        #expect(t.shouldFetch(now: t0 + PlanThrottle.minInterval, force: false))
    }

    @Test func backsOffExponentiallyOnRateLimit() {
        var t = PlanThrottle()
        t.rateLimited(now: t0)
        #expect(t.backoff == 300)
        #expect(!t.shouldFetch(now: t0 + 299, force: true))   // force hız sınırını aşamaz
        #expect(t.shouldFetch(now: t0 + 300, force: false))
        t.rateLimited(now: t0)
        #expect(t.backoff == 600)
        for _ in 0..<10 { t.rateLimited(now: t0) }
        #expect(t.backoff == PlanThrottle.maxBackoff)
        t.succeeded(now: t0)
        #expect(t.backoff == 0)
    }
}

@Suite struct LimitAlertTests {
    private func window(_ fraction: Double, reset: Date?) -> PlanUsage.Window {
        .init(fraction: fraction, resetsAt: reset)
    }

    @Test func notifiesEachThresholdOncePerWindow() {
        var s = LimitAlerts.State()
        let reset = t0 + 3600
        #expect(LimitAlerts.evaluate(window(0.5, reset: reset), state: &s) == [])
        #expect(LimitAlerts.evaluate(window(0.81, reset: reset), state: &s) == [.threshold(80)])
        #expect(LimitAlerts.evaluate(window(0.9, reset: reset), state: &s) == [])
        #expect(LimitAlerts.evaluate(window(0.97, reset: reset + 30), state: &s) == [.threshold(95)])
        #expect(LimitAlerts.evaluate(window(1.2, reset: reset), state: &s) == [])
    }

    @Test func jumpsStraightToHighestThreshold() {
        var s = LimitAlerts.State()
        #expect(LimitAlerts.evaluate(window(0.99, reset: t0), state: &s) == [.threshold(95)])
    }

    @Test func announcesResetOnlyAfterAWarning() {
        var quiet = LimitAlerts.State()
        _ = LimitAlerts.evaluate(window(0.4, reset: t0), state: &quiet)
        #expect(LimitAlerts.evaluate(window(0.0, reset: nil), state: &quiet) == [])

        var warned = LimitAlerts.State()
        _ = LimitAlerts.evaluate(window(0.85, reset: t0), state: &warned)
        #expect(LimitAlerts.evaluate(window(0.02, reset: t0 + 18_000), state: &warned) == [.reset])
        #expect(LimitAlerts.evaluate(window(0.02, reset: t0 + 18_000), state: &warned) == [])
    }
}

@Suite struct ProjectionTests {
    @Test func projectsExhaustionBeforeReset() {
        // 5 saatlik pencerenin 1. saatinde %50 → 2. saatin sonunda dolar.
        let reset = t0 + Projection.fiveHours
        let full = Projection.exhaustion(fraction: 0.5, resetsAt: reset, length: Projection.fiveHours, now: t0 + 3600)
        #expect(full == t0 + 7200)
    }

    @Test func staysQuietWhenTheLimitWillNotRunOut() {
        let reset = t0 + Projection.fiveHours
        #expect(Projection.exhaustion(fraction: 0.2, resetsAt: reset, length: Projection.fiveHours, now: t0 + 3 * 3600) == nil)
        #expect(Projection.exhaustion(fraction: 0.3, resetsAt: reset, length: Projection.fiveHours, now: t0 + 60) == nil)   // çok erken
        #expect(Projection.exhaustion(fraction: 1.1, resetsAt: reset, length: Projection.fiveHours, now: t0 + 3600) == nil) // zaten dolu
        #expect(Projection.exhaustion(fraction: 0.5, resetsAt: nil, length: Projection.fiveHours, now: t0) == nil)
    }
}

@Suite struct PlanLimitsTests {
    @Test func parsesWindowsAndModelLimits() throws {
        let json = """
        {"five_hour":{"utilization":12.5,"resets_at":"2026-12-16T15:00:00Z"},
         "seven_day":{"utilization":40,"resets_at":"2026-12-20T09:00:00Z"},
         "seven_day_opus":{"utilization":66,"resets_at":"2026-12-20T09:00:00Z"},
         "seven_day_sonnet":null,
         "seven_day_oauth_apps":{"utilization":1,"resets_at":null}}
        """
        let plan = try PlanLimits.parse(Data(json.utf8))
        #expect(plan.fiveHour.fraction == 0.125)
        #expect(plan.fiveHour.resetsAt != nil)
        #expect(plan.week.fraction == 0.4)
        #expect(plan.models.map(\.name) == ["Opus"])
        #expect(plan.models.first?.window.fraction == 0.66)
    }

    @Test func treatsMissingWindowAsIdle() throws {
        let plan = try PlanLimits.parse(Data(#"{"five_hour":null,"seven_day":{"utilization":3,"resets_at":null}}"#.utf8))
        #expect(plan.fiveHour == .init(fraction: 0, resetsAt: nil))
        #expect(plan.models.isEmpty)
    }

    @Test func rejectsUnexpectedPayload() {
        #expect(throws: (any Error).self) { try PlanLimits.parse(Data(#"{"error":"nope"}"#.utf8)) }
    }
}

@Suite struct CodexParserTests {
    private func count(_ ts: String, _ total: [Int], last: [Int]? = nil) -> String {
        func usage(_ v: [Int]) -> String {
            #"{"input_tokens":\#(v[0]),"cached_input_tokens":\#(v[1]),"cache_write_input_tokens":0,"output_tokens":\#(v[2]),"total_tokens":\#(v[0] + v[2])}"#
        }
        return #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":\#(usage(total)),"last_token_usage":\#(usage(last ?? total))}}}"#
    }

    @Test func buildsRecordsFromRunningTotals() {
        let lines = [
            #"{"timestamp":"2026-09-29T15:36:00.000Z","type":"turn_context","payload":{"model":"gpt-test"}}"#,
            count("2026-09-29T15:36:52.000Z", [1000, 400, 50]),
            count("2026-09-29T15:36:52.500Z", [1000, 400, 50]),     // yinelenen olay sayılmaz
            count("2026-09-29T15:37:10.000Z", [2500, 1400, 80]),
            #"{"timestamp":"2026-09-29T15:37:11.000Z","type":"event_msg","payload":{"type":"token_count","info":null}}"#,
        ]
        let records = CodexProvider.parse(Data(lines.joined(separator: "\n").utf8))
        #expect(records.count == 2)
        #expect(records.allSatisfy { $0.model == "gpt-test" })
        #expect(records[0].tokens == TokenBreakdown(input: 600, output: 50, cacheRead: 400, cacheWrite: 0))
        #expect(records[1].tokens == TokenBreakdown(input: 500, output: 30, cacheRead: 1000, cacheWrite: 0))
        #expect(records.reduce(0) { $0 + $1.tokens.total } == 2500 + 80)
    }

    @Test func fallsBackToLastStepWhenTotalsRestart() {
        let lines = [
            count("2026-09-29T15:36:52Z", [5000, 0, 100]),
            count("2026-09-29T15:40:00Z", [300, 100, 20], last: [300, 100, 20]),
        ]
        let records = CodexProvider.parse(Data(lines.joined(separator: "\n").utf8))
        #expect(records.count == 2)
        #expect(records[1].tokens == TokenBreakdown(input: 200, output: 20, cacheRead: 100, cacheWrite: 0))
    }
}

@Suite struct ServiceStatusTests {
    @Test func reportsOnlyActiveIncidents() {
        #expect(ServiceStatus.parse(Data(#"{"status":{"indicator":"none","description":"All Systems Operational"}}"#.utf8)) == nil)
        #expect(ServiceStatus.parse(Data(#"{"status":{"indicator":"minor","description":"Partially Degraded Service"}}"#.utf8)) == "Partially Degraded Service")
        #expect(ServiceStatus.parse(Data("oops".utf8)) == nil)
    }
}

@Suite struct QwenParserTests {
    @Test func readsAssistantUsageAndSkipsOtherLines() {
        let lines = [
            #"{"uuid":"u1","type":"user","timestamp":"2026-12-01T10:00:00.000Z","message":{}}"#,
            #"{"uuid":"a1","type":"assistant","timestamp":"2026-12-01T10:00:05.000Z","model":"qwen3-coder","usageMetadata":{"promptTokenCount":1200,"cachedContentTokenCount":800,"candidatesTokenCount":90,"thoughtsTokenCount":10,"totalTokenCount":1300}}"#,
            #"{"uuid":"a2","type":"assistant","timestamp":"2026-12-01T10:01:00.000Z","model":"qwen3-coder"}"#,
            #"{"uuid":"s1","type":"system","timestamp":"2026-12-01T10:01:01.000Z","usageMetadata":{"promptTokenCount":5}}"#,
        ]
        let entries = QwenProvider.parse(Data(lines.joined(separator: "\n").utf8))
        #expect(entries.count == 1)
        #expect(entries[0].key == "a1")
        #expect(entries[0].record.model == "qwen3-coder")
        #expect(entries[0].record.tokens == TokenBreakdown(input: 400, output: 100, cacheRead: 800, cacheWrite: 0))
    }
}

@Suite struct GeminiParserTests {
    private let message = #"{"id":"m1","timestamp":"2025-11-30T10:29:00.015Z","type":"gemini","content":"...","tokens":{"input":64754,"output":509,"cached":58371,"thoughts":20,"tool":0,"total":65283},"model":"gemini-2.5-flash"}"#

    @Test func readsSingleJSONDocument() {
        let json = #"{"sessionId":"s1","projectHash":"h","messages":[{"id":"u1","type":"user","timestamp":"2025-11-30T10:28:00.000Z","content":"hi"},\#(message)]}"#
        let entries = GeminiProvider.parse(Data(json.utf8))
        #expect(entries.count == 1)
        #expect(entries[0].key == "s1:m1")
        #expect(entries[0].record.model == "gemini-2.5-flash")
        #expect(entries[0].record.tokens == TokenBreakdown(input: 6383, output: 529, cacheRead: 58371, cacheWrite: 0))
    }

    /// Gemini CLI 0.74'ün yazdığı günlük: oturum satırı, aynı mesajın tokensiz ve tokenlı iki kaydı,
    /// yama, geri alma ve mesaj listesi kayıtları.
    @Test func readsSessionLogWithRepeatsPatchesAndRewinds() {
        let lines = [
            #"{"sessionId":"s9","projectHash":"h","startTime":"2026-12-16T09:00:00.000Z","lastUpdated":"2026-12-16T09:00:00.000Z","kind":"main"}"#,
            #"{"id":"u1","timestamp":"2026-12-16T09:00:01.000Z","type":"user","content":[{"text":"hi"}]}"#,
            #"{"id":"g1","timestamp":"2026-12-16T09:00:02.000Z","type":"gemini","content":"","model":"gemini-3-pro"}"#,
            #"{"id":"g1","timestamp":"2026-12-16T09:00:02.000Z","type":"gemini","content":"hello","model":"gemini-3-pro","tokens":{"input":1000,"output":50,"cached":400,"thoughts":10,"tool":20,"total":1080}}"#,
            #"{"id":"g2","timestamp":"2026-12-16T09:01:00.000Z","type":"gemini","content":"x","model":"gemini-3-flash"}"#,
            #"{"$patch":{"updates":[{"id":"g2","tokens":{"input":300,"output":30,"cached":0,"thoughts":0,"tool":0,"total":330}}]}}"#,
            #"{"$rewindTo":"g2"}"#,
            #"{"$set":{"lastUpdated":"2026-12-16T09:05:00.000Z"}}"#,
            #"{"$set":{"messages":[{"id":"g3","timestamp":"2026-12-16T09:06:00.000Z","type":"gemini","content":"y","model":"gemini-3-pro","tokens":{"input":10,"output":5,"cached":0,"thoughts":0,"tool":0,"total":15}}]}}"#,
            "{bozuk satır",
        ]
        let entries = GeminiProvider.parse(Data(lines.joined(separator: "\n").utf8))
        #expect(entries.map(\.key) == ["s9:g1", "s9:g2", "s9:g3"])
        // g1: istem 1000 + araç 20, önbellek 400; çıktı 50 + düşünme 10.
        #expect(entries[0].record.tokens == TokenBreakdown(input: 620, output: 60, cacheRead: 400, cacheWrite: 0))
        // g2: tokenı yamayla geldi; geri alınsa da harcanmıştır.
        #expect(entries[1].record.tokens.total == 330)
        #expect(entries[1].record.model == "gemini-3-flash")
        #expect(entries[2].record.tokens.total == 15)
    }

    @Test func messageWithoutTokensIsNotCounted() {
        let lines = [
            #"{"sessionId":"s1","projectHash":"h"}"#,
            #"{"id":"g1","timestamp":"2026-12-16T09:00:02.000Z","type":"gemini","content":"..."}"#,
            #"{"id":"e1","timestamp":"2026-12-16T09:00:03.000Z","type":"error","content":"quota","tokens":{"input":5,"output":5}}"#,
        ]
        #expect(GeminiProvider.parse(Data(lines.joined(separator: "\n").utf8)).isEmpty)
    }
}

@Suite struct DeepSeekTests {
    @Test func formatsBalances() {
        let one = #"{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"12.34","granted_balance":"0.00","topped_up_balance":"12.34"}]}"#
        #expect(DeepSeekProvider.parseBalance(Data(one.utf8)) == "$12.34")
        let two = #"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"110.00"},{"currency":"USD","total_balance":"1.50"}]}"#
        #expect(DeepSeekProvider.parseBalance(Data(two.utf8)) == "¥110.00 · $1.50")
        #expect(DeepSeekProvider.parseBalance(Data(#"{"error":"unauthorized"}"#.utf8)) == nil)
    }
}

@Suite struct CodexLimitTests {
    @Test func readsLatestPlanLimits() {
        let lines = [
            #"{"timestamp":"2026-11-27T10:00:00Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"primary":{"used_percent":5.0,"window_minutes":300,"resets_at":1790165578},"secondary":{"used_percent":1.0,"window_minutes":10080,"resets_at":1790752378}}}}"#,
            #"{"timestamp":"2026-11-27T11:00:00Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"primary":{"used_percent":42.5,"window_minutes":300,"resets_at":1790165578},"secondary":null}}}"#,
        ]
        let limits = CodexProvider.parseLimits(Data(lines.joined(separator: "\n").utf8))
        #expect(limits?.windows.count == 1)
        #expect(limits?.windows.first?.usedPercent == 42.5)
        #expect(limits?.windows.first?.minutes == 300)
        #expect(limits?.windows.first?.resetsAt == Date(timeIntervalSince1970: 1790165578))
    }
}

@Suite struct AccountLimitTests {
    @Test func parsesChatGPTWindows() {
        let json = #"{"plan_type":"plus","rate_limit":{"allowed":true,"limit_reached":false,"primary_window":{"used_percent":26,"limit_window_seconds":18000,"reset_after_seconds":3600,"reset_at":1800003600},"secondary_window":{"used_percent":34,"limit_window_seconds":604800,"reset_after_seconds":86400}}}"#
        let limits = ChatGPTProvider.parse(Data(json.utf8), now: t0)
        #expect(limits?.count == 2)
        #expect(limits?[0].window.fraction == 0.26)
        #expect(limits?[0].window.resetsAt == Date(timeIntervalSince1970: 1_800_003_600))
        #expect(limits?[1].window.fraction == 0.34)
        #expect(limits?[1].window.resetsAt == t0 + 86400)
        #expect(limits?[0].name != limits?[1].name)
    }

    @Test func chatGPTHandlesIdleAndUnexpectedPayloads() {
        #expect(ChatGPTProvider.parse(Data(#"{"rate_limit":{"primary_window":null,"secondary_window":null}}"#.utf8)) == [])
        #expect(ChatGPTProvider.parse(Data(#"{"detail":"Unauthorized"}"#.utf8)) == nil)
    }

    @Test func parsesCopilotPremiumQuota() {
        let json = #"{"copilot_plan":"individual","quota_reset_date":"2027-01-01","quota_snapshots":{"chat":{"unlimited":true,"percent_remaining":100.0},"premium_interactions":{"entitlement":300,"remaining":225,"percent_remaining":75.0,"unlimited":false}}}"#
        let limits = CopilotProvider.parse(Data(json.utf8))
        #expect(limits?.count == 1)
        #expect(limits?.first?.name == PlanUsage.windowTitle(minutes: 43200))
        #expect(limits?.first?.window.fraction == 0.25)
        #expect(limits?.first?.window.resetsAt != nil)
    }

    @Test func copilotHidesUnlimitedAndRejectsUnexpected() {
        #expect(CopilotProvider.parse(Data(#"{"quota_snapshots":{"premium_interactions":{"unlimited":true,"percent_remaining":100}}}"#.utf8)) == [])
        #expect(CopilotProvider.parse(Data(#"{"message":"Bad credentials"}"#.utf8)) == nil)
    }
}

@Suite struct WindowTitleTests {
    @Test func commonWindowsGetDistinctReadableNames() {
        let names = [300, 10080, 43200, 20160, 60].map(PlanUsage.windowTitle(minutes:))
        #expect(Set(names).count == names.count)
        // 30 günlük pencere (ChatGPT'nin 720 saati) saat olarak yazılmaz.
        #expect(!PlanUsage.windowTitle(minutes: 43200).contains("720"))
        #expect(PlanUsage.windowTitle(minutes: 20160).contains("14"))
    }
}

@Suite struct SourceFixTests {
    @Test func everySourceHasAFix() {
        for id in ProviderID.allCases { #expect(!SourceFix.fix(for: id).label.isEmpty) }
        #expect(SourceFix.fix(for: .gemini) == .terminal(tool: "Gemini CLI", command: "gemini", package: "@google/gemini-cli", brew: "brew install gemini-cli"))
    }

    /// Betiği sahte `npm` ve boş bir kabuk ayarıyla gerçekten çalıştırır; ne yazdığını ve neyi çağırdığını döndürür.
    private func run(answer: String, toolInstalled: Bool, npmAvailable: Bool = true, package: String? = "@fake/tool", brew: String? = nil) throws -> (output: String, npmCalls: String) {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("aitokenbar-fix-\(UUID().uuidString)")
        let bin = dir.appendingPathComponent("bin")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        func tool(_ name: String, _ body: String) throws {
            let f = bin.appendingPathComponent(name)
            try ("#!/bin/sh\n" + body + "\n").write(to: f, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
        }
        let log = dir.appendingPathComponent("npm.log").path
        let fake = "echo FAKETOOL-STARTED"
        if toolInstalled { try tool("faketool", fake) }
        // Sahte npm: çağrıyı kaydeder ve aracı "kurar".
        if npmAvailable {
            try tool("npm", "echo \"$@\" >> '\(log)'\nprintf '#!/bin/sh\\n\(fake)\\n' > '\(bin.path)/faketool'\nchmod +x '\(bin.path)/faketool'")
        }
        let script = dir.appendingPathComponent("fix.command")
        try SourceFix.script(tool: "Fake Tool", command: "faketool", package: package, brew: brew).write(to: script, atomically: true, encoding: .utf8)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [script.path]
        p.environment = ["PATH": "\(bin.path):/usr/bin:/bin", "HOME": dir.path, "ZDOTDIR": dir.path]
        let input = Pipe(), output = Pipe()
        p.standardInput = input; p.standardOutput = output; p.standardError = output
        try p.run()
        input.fileHandleForWriting.write(Data((answer + "\n").utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), (try? String(contentsOfFile: log, encoding: .utf8)) ?? "")
    }

    @Test func installedToolStartsDirectly() throws {
        let r = try run(answer: "", toolInstalled: true)
        #expect(r.output.contains("FAKETOOL-STARTED"))
        #expect(r.npmCalls.isEmpty)
    }

    @Test func missingToolIsNotInstalledWithoutConsent() throws {
        for answer in ["h", "n", ""] {
            let r = try run(answer: answer, toolInstalled: false)
            #expect(r.npmCalls.isEmpty)
            #expect(!r.output.contains("FAKETOOL-STARTED"))
            #expect(r.output.contains("npm install -g @fake/tool"))   // komut gösterilir
        }
    }

    @Test func consentInstallsThenStartsTool() throws {
        for answer in ["e", "y", "Evet"] {
            let r = try run(answer: answer, toolInstalled: false)
            #expect(r.npmCalls.trimmingCharacters(in: .whitespacesAndNewlines) == "install -g @fake/tool")
            #expect(r.output.contains("FAKETOOL-STARTED"))
        }
    }

    /// npm paketi olmayan araç (Ollama gibi) npm ile kurulmaz; kurucu yoksa indirme adresi gösterilir.
    @Test func toolWithoutNpmPackageNeverCallsNpm() throws {
        let r = try run(answer: "e", toolInstalled: false, package: nil)
        #expect(r.npmCalls.isEmpty)
        #expect(r.output.contains("ollama.com/download"))
    }

    @Test func withoutNodeItExplainsInsteadOfInstalling() throws {
        let r = try run(answer: "e", toolInstalled: false, npmAvailable: false)
        #expect(r.output.contains("nodejs.org"))
        #expect(!r.output.contains("FAKETOOL-STARTED"))
    }
}

@Suite struct PricingTests {
    private let list = Pricing.parsePriceList(Data(#"""
    {"sample_spec":{"input_cost_per_token":0,"litellm_provider":"x"},
     "gpt-6-astra":{"input_cost_per_token":1e-05,"output_cost_per_token":5e-05,"cache_read_input_token_cost":1e-06,"cache_creation_input_token_cost":1.25e-05,"litellm_provider":"openai","mode":"chat"},
     "gpt-6-astra-mini":{"input_cost_per_token":1e-06,"output_cost_per_token":4e-06,"litellm_provider":"openai"},
     "azure/gpt-6-astra":{"input_cost_per_token":9e-05,"output_cost_per_token":9e-05,"litellm_provider":"azure"},
     "gemini/gemini-3-pro":{"input_cost_per_token":2e-06,"output_cost_per_token":1.2e-05,"cache_read_input_token_cost":2e-07,"litellm_provider":"gemini"},
     "claude-opus-5-5":{"input_cost_per_token":5e-06,"output_cost_per_token":2.5e-05,"cache_read_input_token_cost":5e-07,"cache_creation_input_token_cost":6.25e-06,"litellm_provider":"anthropic"}}
    """#.utf8))

    @Test func keepsOnlyFirstPartyModelsPerMillion() {
        #expect(list.count == 4)   // azure ve örnek kayıt alınmaz
        #expect(list["gpt-6-astra"] == Pricing.Rate(input: 10, output: 50, cacheWrite: 12.5, cacheRead: 1))
        // Önbellek fiyatı yoksa girdi fiyatı kullanılır; sağlayıcı öneki atılır.
        #expect(list["gemini-3-pro"]?.cacheWrite == 2)
        #expect(list["gpt-6-astra-mini"]?.cacheRead == 1)
    }

    @Test func matchesExactThenDatedThenBuiltIn() {
        #expect(Pricing.lookup("gpt-6-astra", in: list)?.input == 10)
        #expect(Pricing.lookup("claude-opus-5-5-20261101", in: list)?.output == 25)
        // Başka bir modele kaymaz: "-mini" bir sürüm eki değildir.
        #expect(Pricing.lookup("gpt-6-astra-mini", in: list)?.input == 1)
        #expect(Pricing.lookup("gpt-6-astra-nano", in: list) == nil)
        // Listede yoksa yerleşik tablo.
        #expect(Pricing.lookup("claude-sonnet-4-6", in: list)?.input == 3)
        #expect(Pricing.lookup("qwen3.8", in: list) == nil)
    }
}

@Suite struct LimitHistoryTests {
    private func s(_ minutes: Double, _ f: Double, reset: Double = 18_000, group: String = "claude", index: Int = 0) -> LimitSample {
        LimitSample(t: t0 + minutes * 60, group: group, index: index, name: "5h", fraction: f, resetsAt: t0 + reset)
    }

    @Test func skipsUnchangedSamplesAndDropsOldOnes() {
        var all = LimitHistory.appended([], new: [s(0, 0.10)], now: t0)
        all = LimitHistory.appended(all, new: [s(5, 0.10)], now: t0 + 300)            // değişmedi, 15 dk dolmadı
        #expect(all.count == 1)
        all = LimitHistory.appended(all, new: [s(6, 0.12)], now: t0 + 360)            // değişti
        all = LimitHistory.appended(all, new: [s(30, 0.12)], now: t0 + 1800)          // değişmedi ama 15 dk geçti
        #expect(all.count == 3)
        all = LimitHistory.appended(all, new: [s(60 * 24 * 31, 0.5)], now: t0 + 31 * 86400)
        #expect(all.count == 1)                                                        // 30 günden eskiler atıldı
    }

    @Test func countsWindowsThatReachedThreshold() {
        let samples = [s(0, 0.5), s(60, 0.96), s(120, 0.99),                           // 1. pencere: ulaştı (bir kez sayılır)
                       s(400, 0.2, reset: 36_000), s(500, 0.7, reset: 36_000),         // 2. pencere: ulaşmadı
                       s(700, 1.0, reset: 54_000),                                     // 3. pencere: ulaştı
                       s(60, 0.99, group: "chatgpt")]                                  // başka grup
        #expect(LimitHistory.timesReached(samples, group: "claude", index: 0, threshold: 0.95, since: t0 - 1) == 2)
        #expect(LimitHistory.timesReached(samples, group: "chatgpt", index: 0, threshold: 0.95, since: t0 - 1) == 1)
        #expect(LimitHistory.timesReached(samples, group: "claude", index: 0, threshold: 0.95, since: t0 + 600 * 60) == 1)
    }

    @Test func findsHourWithMostGrowth() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let hour0 = cal.component(.hour, from: t0)
        // t0 saatinde +%5, iki saat sonra +%40; pencere değişimindeki düşüş sayılmaz.
        let samples = [s(0, 0.10), s(10, 0.15), s(120, 0.20), s(130, 0.60), s(400, 0.05, reset: 36_000)]
        #expect(LimitHistory.peakHour(samples, group: "claude", index: 0, since: t0 - 1, calendar: cal) == (hour0 + 2) % 24)
        #expect(LimitHistory.peakHour([], group: "claude", index: 0, since: t0, calendar: cal) == nil)
    }
}

@Suite struct MoreProviderTests {
    @Test func openRouterPrefersAccountCredits() {
        let key = Data(#"{"data":{"label":"sk-or-…","usage":12.5,"usage_daily":0.75,"limit":null,"limit_remaining":null,"is_free_tier":false}}"#.utf8)
        let credits = Data(#"{"data":{"total_credits":50.0,"total_usage":12.5}}"#.utf8)
        let info = OpenRouterProvider.parse(key: key, credits: credits)
        #expect(info?.remaining == 37.5)
        #expect(info?.text.hasPrefix("$37.50") == true)
        #expect(info?.text.contains("$0.75") == true)
    }

    @Test func openRouterFallsBackToKeyLimitOrSpend() {
        let limited = Data(#"{"data":{"usage":3.0,"usage_daily":0,"limit":10,"limit_remaining":7}}"#.utf8)
        #expect(OpenRouterProvider.parse(key: limited, credits: nil)?.remaining == 7)
        // Kredi okunamadı (403 gövdesi) ve anahtarın sınırı yok: yalnızca harcama.
        let open = Data(#"{"data":{"usage":3.0,"usage_daily":0,"limit":null,"limit_remaining":null}}"#.utf8)
        let info = OpenRouterProvider.parse(key: open, credits: Data(#"{"error":{"code":403}}"#.utf8))
        #expect(info?.remaining == nil)
        #expect(info?.text.contains("$3.00") == true)
        #expect(OpenRouterProvider.parse(key: Data(#"{"error":{"code":401,"message":"No auth"}}"#.utf8), credits: nil) == nil)
    }

    @Test func ollamaStatusListsRunningModels() {
        let tags = Data(#"{"models":[{"name":"qwen3:8b","size":1},{"name":"llama3.3:latest"},{"name":"nomic-embed-text"}]}"#.utf8)
        let ps = Data(#"{"models":[{"name":"qwen3:8b","expires_at":"2026-12-16T18:00:00Z"}]}"#.utf8)
        #expect(OllamaProvider.names(tags).count == 3)
        #expect(OllamaProvider.status(installed: OllamaProvider.names(tags), running: OllamaProvider.names(ps)).hasPrefix("qwen3:8b · 3"))
        #expect(!OllamaProvider.status(installed: ["a"], running: []).contains("a"))
        #expect(OllamaProvider.names(Data("nope".utf8)).isEmpty)
    }

    @Test func deepSeekBalanceValueIsUSDOnly() {
        let two = #"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"110.00"},{"currency":"USD","total_balance":"1.50"}]}"#
        #expect(DeepSeekProvider.balanceValue(Data(two.utf8)) == 1.5)
        #expect(DeepSeekProvider.balanceValue(Data(#"{"balance_infos":[{"currency":"CNY","total_balance":"9"}]}"#.utf8)) == nil)
    }

    @Test func recordsFallBackToEstimatedCost() {
        Pricing.install(["gpt-6-astra": Pricing.Rate(input: 10, output: 50, cacheWrite: 12.5, cacheRead: 1)])
        defer { Pricing.install([:]) }
        let tokens = TokenBreakdown(input: 1_000_000, output: 100_000, cacheRead: 2_000_000, cacheWrite: 0)
        #expect(UsageRecord(date: t0, model: "gpt-6-astra", tokens: tokens, costUSD: nil).estimatedCost == 17)
        // Kaynağın bildirdiği maliyet (ücretsiz yerel kullanım dahil) tahminin önüne geçer.
        #expect(UsageRecord(date: t0, model: "gpt-6-astra", tokens: tokens, costUSD: 0).estimatedCost == 0)
        #expect(UsageRecord(date: t0, model: "yerel-model", tokens: tokens, costUSD: nil).estimatedCost == nil)
    }
}

@Suite struct BudgetTests {
    @Test func notifiesEachThresholdOncePerPeriod() {
        var state = Budget.State()
        #expect(Budget.evaluate(spent: 5, budget: 10, period: "d1", state: &state) == nil)
        #expect(Budget.evaluate(spent: 8, budget: 10, period: "d1", state: &state) == 80)
        #expect(Budget.evaluate(spent: 9, budget: 10, period: "d1", state: &state) == nil)
        #expect(Budget.evaluate(spent: 10, budget: 10, period: "d1", state: &state) == 100)
        #expect(Budget.evaluate(spent: 30, budget: 10, period: "d1", state: &state) == nil)
        // Yeni gün: yeniden bildirir.
        #expect(Budget.evaluate(spent: 9, budget: 10, period: "d2", state: &state) == 80)
    }

    @Test func jumpPastBothThresholdsNotifiesOnce() {
        var state = Budget.State()
        #expect(Budget.evaluate(spent: 25, budget: 10, period: "d1", state: &state) == 100)
        #expect(state.notified == [80, 100])
        #expect(Budget.evaluate(spent: 26, budget: 10, period: "d1", state: &state) == nil)
    }

    @Test func disabledBudgetNeverNotifiesAndResets() {
        var state = Budget.State(period: "d1", notified: [80])
        #expect(Budget.evaluate(spent: 999, budget: 0, period: "d1", state: &state) == nil)
        #expect(state == Budget.State())
    }

    @Test func periodsAreStablePerDayAndMonth() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let d = Date(timeIntervalSince1970: 1_797_400_000)   // 2026-12-16 UTC
        #expect(Budget.dayPeriod(d, calendar: cal) == "d-2026-12-16")
        #expect(Budget.monthPeriod(d, calendar: cal) == "m-2026-12")
        #expect(Budget.dayPeriod(d + 86400, calendar: cal) != Budget.dayPeriod(d, calendar: cal))
    }
}

@Suite struct KeepAwakeTests {
    @Test func workingModeHoldsOnlyWhileBusy() {
        #expect(!KeepAwake.shouldHold(enabled: false, mode: "working", working: true))
        #expect(KeepAwake.shouldHold(enabled: true, mode: "always", working: false))
        #expect(!KeepAwake.shouldHold(enabled: true, mode: "working", working: false))
        #expect(KeepAwake.shouldHold(enabled: true, mode: "working", working: true))
    }

    @Test func parsesProcessTimes() {
        #expect(KeepAwake.cpuSeconds("0:00.79") == 0.79)
        #expect(KeepAwake.cpuSeconds("21:50.81") == 21 * 60 + 50.81)
        #expect(KeepAwake.cpuSeconds("1:02:03") == 3723)
        #expect(KeepAwake.cpuSeconds("2-01:00:00") == 176_400.0)
        #expect(KeepAwake.cpuSeconds("abc") == nil)
    }

    @Test func recognisesAIToolProcesses() {
        #expect(KeepAwake.isAITool("claude"))
        #expect(KeepAwake.isAITool("/Users/x/.local/bin/claude --continue"))
        #expect(KeepAwake.isAITool("node /opt/homebrew/bin/gemini -p hi"))
        #expect(KeepAwake.isAITool("/usr/local/bin/ollama runner --model x"))
        #expect(!KeepAwake.isAITool("/Applications/Claude.app/Contents/MacOS/Claude"))
        #expect(!KeepAwake.isAITool("grep claude"))
        #expect(!KeepAwake.isAITool("/Applications/AITokenBar.app/Contents/MacOS/AITokenBar"))
        let ps = "  6047  10:10.97 claude\n 39613   5:48.67 claude --resume\n   501   0:01.00 /bin/zsh -l\n"
        #expect(KeepAwake.aiCPU(ps: ps) == [6047: 610.97, 39613: 348.67])
    }

    @Test func busyNeedsEnoughProcessorShare() {
        // Boşta: 20 sn'de 0,05 sn; çalışırken: 0,5 sn.
        #expect(!KeepAwake.anyBusy(previous: [1: 10], current: [1: 10.05], interval: 20))
        #expect(KeepAwake.anyBusy(previous: [1: 10, 2: 5], current: [1: 10.05, 2: 5.5], interval: 20))
        #expect(!KeepAwake.anyBusy(previous: [:], current: [3: 99], interval: 20))   // yeni süreç: önceki örnek yok
        #expect(!KeepAwake.anyBusy(previous: [1: 10], current: [1: 11], interval: 0))
    }

    @Test func picksTheRightAssertion() {
        #expect(KeepAwake.assertionType(enabled: false, display: false) == nil)
        #expect(KeepAwake.assertionType(enabled: false, display: true) == nil)
        #expect(KeepAwake.assertionType(enabled: true, display: false) == "PreventUserIdleSystemSleep")
        #expect(KeepAwake.assertionType(enabled: true, display: true) == "PreventUserIdleDisplaySleep")
    }

    @Test func readsSleepDisabledFlag() {
        #expect(KeepAwake.parseSleepDisabled("System-wide power settings:\n SleepDisabled\t\t1\nCurrently in use:\n sleep 1\n"))
        #expect(!KeepAwake.parseSleepDisabled("System-wide power settings:\n SleepDisabled\t\t0\n sleep 1 (sleep prevented by caffeinate)\n"))
        #expect(!KeepAwake.parseSleepDisabled(" Sleep On Power Button 1\n sleep 1\n"))
    }

    @Test func lidCommandOnlyTogglesTheFlag() {
        #expect(KeepAwake.lidCommand(on: true) == "/usr/bin/pmset -a disablesleep 1")
        #expect(KeepAwake.lidCommand(on: false) == "/usr/bin/pmset -a disablesleep 0")
    }
}

@Suite struct ModelRulesTests {
    let rules = [ModelRule(threshold: 0, model: "fable", effort: "high"), ModelRule(threshold: 60, model: "opus", effort: "low"), ModelRule(threshold: 90, model: "haiku", effort: "low")]

    private func object(_ data: Data?) -> [String: Any] {
        (data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
    }

    @Test func picksHighestPassedThreshold() {
        #expect(ModelRules.pick(rules, percent: 0)?.model == "fable")
        #expect(ModelRules.pick(rules, percent: 59.9)?.model == "fable")
        #expect(ModelRules.pick(rules, percent: 60)?.model == "opus")
        #expect(ModelRules.pick(rules, percent: 97)?.model == "haiku")
        #expect(ModelRules.pick([ModelRule(threshold: 50, model: "opus", effort: "low")], percent: 10) == nil)
    }

    @Test func writesOnlyModelAndEffortAndKeepsTheRest() throws {
        let original = Data(#"{"model":"fable","theme":"dark","hooks":{"Stop":[{"hooks":[{"type":"command","command":"x"}]}]},"modelSettings":{"claude-fable-5-2":{"effortLevel":"medium"},"claude-opus-5-5":{"effortLevel":"high","autoCompactWindow":200000}}}"#.utf8)
        let out = try #require(try ModelRules.applying(rules[1], to: original))
        let o = object(out)
        #expect(o["model"] as? String == "opus")
        #expect(o["effortLevel"] as? String == "low")
        #expect(o["theme"] as? String == "dark")
        #expect((o["hooks"] as? [String: Any])?["Stop"] != nil)
        let per = o["modelSettings"] as? [String: [String: Any]]
        #expect(per?["claude-opus-5-5"]?["effortLevel"] as? String == "low")
        #expect(per?["claude-opus-5-5"]?["autoCompactWindow"] as? Int == 200000)
        #expect(per?["claude-fable-5-2"]?["effortLevel"] as? String == "medium")   // başka modele dokunulmaz
        // Aynı kural ikinci kez: değişiklik yok.
        #expect(try ModelRules.applying(rules[1], to: out) == nil)
    }

    @Test func missingFileAndBrokenFile() throws {
        let created = try #require(try ModelRules.applying(rules[0], to: nil))
        #expect(object(created)["model"] as? String == "fable")
        #expect(object(created)["modelSettings"] == nil)
        #expect(throws: (any Error).self) { try ModelRules.applying(rules[0], to: Data("[1,2]".utf8)) }
        #expect(throws: (any Error).self) { try ModelRules.applying(rules[0], to: Data("{bozuk".utf8)) }
    }

    @Test func hookInstallKeepsOtherHooksAndIsReversible() throws {
        let original = Data(#"{"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"command","command":"\"/x/it2\" handle-agent-hook"}]}],"Stop":[{"hooks":[{"type":"command","command":"s"}]}]}}"#.utf8)
        let installed = try #require(try ModelRules.settingHook(install: true, executable: "/Applications/AITokenBar.app/Contents/MacOS/AITokenBar", in: original))
        let groups = (object(installed)["hooks"] as? [String: Any])?["UserPromptSubmit"] as? [[String: Any]]
        #expect(groups?.count == 2)
        let commands = groups?.flatMap { ($0["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String } }
        #expect(commands == ["\"/x/it2\" handle-agent-hook", "\"/Applications/AITokenBar.app/Contents/MacOS/AITokenBar\" --model-hook"])
        // İkinci kurulum bir şey değiştirmez; uygulama başka yere taşınırsa eskisi yenisiyle değişir.
        #expect(try ModelRules.settingHook(install: true, executable: "/Applications/AITokenBar.app/Contents/MacOS/AITokenBar", in: installed) == nil)
        let moved = try #require(try ModelRules.settingHook(install: true, executable: "/tmp/AITokenBar", in: installed))
        #expect(String(data: moved, encoding: .utf8)?.components(separatedBy: "--model-hook").count == 2)
        // Kaldırınca yalnızca bizimki gider.
        let removed = try #require(try ModelRules.settingHook(install: false, executable: "/tmp/AITokenBar", in: moved))
        #expect((object(removed) as NSDictionary).isEqual(object(original) as NSDictionary))
        #expect(try ModelRules.settingHook(install: false, executable: "/tmp/AITokenBar", in: original) == nil)
    }

    @Test func remindsOnlySessionsOlderThanTheSwitchAndOnlyOnce() {
        var sessions: [String: [Double]] = [:]
        let before = ModelRules.State(model: "fable", effort: "high", percent: 10, changed: 100)
        // Oturum 200'de başlıyor: kural 100'de değişmişti, ayarı zaten okudu.
        #expect(ModelRules.hookReply(sessionID: "a", state: before, sessions: &sessions, now: 200) == nil)
        #expect(ModelRules.hookReply(sessionID: "a", state: before, sessions: &sessions, now: 210) == nil)
        // 300'de kural değişti: açık oturuma bir kez hatırlat.
        let after = ModelRules.State(model: "opus", effort: "low", percent: 62, changed: 300)
        let reply = ModelRules.hookReply(sessionID: "a", state: after, sessions: &sessions, now: 310)
        #expect(reply?.contains("/model opus") == true && reply?.contains("/effort low") == true && reply?.contains("62%") == true)
        #expect(reply.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }?["systemMessage"] != nil)
        #expect(ModelRules.hookReply(sessionID: "a", state: after, sessions: &sessions, now: 320) == nil)
        // Değişiklikten sonra açılan oturuma hatırlatma yok.
        #expect(ModelRules.hookReply(sessionID: "b", state: after, sessions: &sessions, now: 330) == nil)
        #expect(ModelRules.hookReply(sessionID: "b", state: after, sessions: &sessions, now: 340) == nil)
        // Durum dosyası yoksa sessiz.
        #expect(ModelRules.hookReply(sessionID: "c", state: nil, sessions: &sessions, now: 350) == nil)
    }

    @Test func rewriteBacksUpOnceAndWritesAtomically() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("modelrules-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        try Data(#"{"model":"fable","theme":"dark"}"#.utf8).write(to: url)
        #expect(try ModelRules.rewrite(url) { try ModelRules.applying(self.rules[1], to: $0) })
        #expect(try !ModelRules.rewrite(url) { try ModelRules.applying(self.rules[1], to: $0) })
        #expect(try ModelRules.rewrite(url) { try ModelRules.applying(self.rules[0], to: $0) })
        let backup = try String(contentsOf: dir.appendingPathComponent("settings.json.aitokenbar-backup"), encoding: .utf8)
        #expect(backup == #"{"model":"fable","theme":"dark"}"#)   // yedek ilk hâli tutar
        #expect(object(try Data(contentsOf: url))["effortLevel"] as? String == "high")
    }
}

@Suite struct LiveSwitchTests {
    @Test func findsForegroundClaudeSessions() {
        let ps = """
        TTY      STAT COMM
        ??       S    claude
        ttys000  S+   claude
        ttys001  S    -zsh
        ttys001  S+   /Users/x/.local/bin/claude
        ttys002  S+   vim
        ttys003  S    claude
        """
        #expect(LiveSwitch.claudeTTYs(ps: ps) == ["/dev/ttys000", "/dev/ttys001"])
    }

    @Test func readyOnlyWithEmptyPromptAndNoRunningTurn() {
        let rule = String(repeating: "─", count: 40)
        let idle = "⏺ Done.\n\(rule)\n❯\u{00A0} \n\(rule)\n  ⏵⏵ auto mode on (shift+tab to cycle) \n"
        let busy = "✶ Calculating… (43s)\n\(rule)\n❯\u{00A0} \n\(rule)\n  ⏵⏵ auto mode on (shift+tab to cycle) · esc to interrupt \n"
        let typing = "⏺ Done.\n\(rule)\n❯\u{00A0}yarım kalmış bir cümle\n\(rule)\n  ⏵⏵ auto mode on \n"
        let dialog = "Do you want to proceed?\n❯ 1. Yes\n  2. No\n"
        let shell = "sk@mac ~ % \n"
        #expect(LiveSwitch.isReady(tail: idle))
        #expect(!LiveSwitch.isReady(tail: busy))
        #expect(!LiveSwitch.isReady(tail: typing))
        #expect(!LiveSwitch.isReady(tail: dialog))
        #expect(!LiveSwitch.isReady(tail: shell))
        #expect(!LiveSwitch.isReady(tail: ""))
    }

    @Test func onlyKnownModelsAndEffortsBecomeCommands() {
        #expect(LiveSwitch.commands(for: ModelRule(threshold: 60, model: "opus", effort: "low")) == ["/model opus", "/effort low"])
        #expect(LiveSwitch.commands(for: ModelRule(threshold: 60, model: "opus\"; rm -rf", effort: "low")) == nil)
        #expect(LiveSwitch.commands(for: ModelRule(threshold: 60, model: "opus", effort: "max")) == nil)
    }

    @Test func parsesSessionList() {
        let out = "/dev/ttys003\u{1F}satır 1\n❯ \n\u{1E}/dev/ttys004\u{1F}başka\n\u{1E}"
        let parsed = LiveSwitch.parseList(out)
        #expect(parsed.count == 2)
        #expect(parsed["/dev/ttys003"] == "satır 1\n❯ \n")
        #expect(LiveSwitch.parseList("").isEmpty)
    }

    @Test func sendScriptTargetsOneSession() {
        let s = LiveSwitch.sendScript(tty: "/dev/ttys003", lines: ["/model opus", "/effort low"])
        #expect(s.contains("if (tty of s) is \"/dev/ttys003\" then"))
        #expect(s.contains("write text \"/model opus\"") && s.contains("write text \"/effort low\""))
    }
}

/// Elle deneme: LIVE_SEND_TTY verilirse gerçek iTerm2'de o aygıta yazar (normal test koşusunda çalışmaz).
@Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE_SEND_TTY"] != nil))
func liveSendToGivenTTY() throws {
    let tty = ProcessInfo.processInfo.environment["LIVE_SEND_TTY"]!
    func osa(_ script: String) throws -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-e", script]
        let pipe = Pipe(); p.standardOutput = pipe; try p.run()
        let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return String(data: d, encoding: .utf8) ?? ""
    }
    let screens = LiveSwitch.parseList(try osa(LiveSwitch.listScript))
    print("LIVE oturum sayısı=\(screens.count) hedef listede=\(screens[tty] != nil)")
    for (t, tail) in screens.sorted(by: { $0.key < $1.key }) { print("LIVE \(t) hazır=\(LiveSwitch.isReady(tail: tail))") }
    let lines = try #require(LiveSwitch.commands(for: ModelRule(threshold: 60, model: "opus", effort: "low")))
    print("LIVE gönderim=\(try osa(LiveSwitch.sendScript(tty: tty, lines: lines)).trimmingCharacters(in: .whitespacesAndNewlines))")
}

@Suite struct CurrentModelTests {
    let now = Date(timeIntervalSince1970: 1_797_400_000)
    private func rec(_ ago: TimeInterval, _ model: String, _ n: Int = 100) -> UsageRecord {
        UsageRecord(date: now.addingTimeInterval(-ago), model: model, tokens: TokenBreakdown(input: n), costUSD: nil)
    }

    @Test func newestRecordOfTheLastDayWins() {
        let records = [rec(7200, "claude-opus-5-5"), rec(60, "claude-fable-5-2"), rec(3600, "claude-haiku-5-5", 99999)]
        #expect(UsageStore.currentModel(in: records, now: now) == "claude-fable-5-2")
    }

    @Test func oldEmptyAndSyntheticRecordsAreIgnored() {
        #expect(UsageStore.currentModel(in: [rec(2 * 86400, "claude-opus-5-5")], now: now) == nil)
        #expect(UsageStore.currentModel(in: [rec(60, "<synthetic>"), rec(60, ""), rec(60, "gpt-6", 0)], now: now) == nil)
        #expect(UsageStore.currentModel(in: [], now: now) == nil)
    }
    @Test func staleAfterThreeMissedRefreshes() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(!UsageStore.isStale(updated: nil, refreshMinutes: 5, now: now))
        #expect(!UsageStore.isStale(updated: now.addingTimeInterval(-14 * 60), refreshMinutes: 5, now: now))
        #expect(UsageStore.isStale(updated: now.addingTimeInterval(-16 * 60), refreshMinutes: 5, now: now))
        #expect(!UsageStore.isStale(updated: now.addingTimeInterval(-40 * 60), refreshMinutes: 15, now: now))
        #expect(UsageStore.isStale(updated: now.addingTimeInterval(-46 * 60), refreshMinutes: 15, now: now))
    }

    @Test func menuBarContentChoices() {
        typealias C = MenuBarLabel.Content
        #expect(C.both.numbers(first: 0.1, second: 0.2, single: false) == [0.1, 0.2])
        #expect(C.both.numbers(first: 0.1, second: nil, single: true) == [0.1])
        #expect(C.first.numbers(first: 0.1, second: 0.2, single: false) == [0.1])
        #expect(C.second.numbers(first: 0.1, second: 0.2, single: false) == [0.2])
        #expect(C.second.numbers(first: 0.1, second: nil, single: true) == [0.1])
        #expect(C.rings.numbers(first: 0.1, second: 0.2, single: false).isEmpty)
    }

    @Test func extraUsageRowOnlyWhenEnabled() throws {
        let on = try PlanLimits.parse(Data(#"{"five_hour":{"utilization":10,"resets_at":null},"seven_day":{"utilization":20,"resets_at":null},"extra_usage":{"is_enabled":true,"utilization":37.5,"monthly_limit":5000,"used_credits":1875}}"#.utf8))
        #expect(on.models.count == 1)
        #expect(on.models.first?.window.fraction == 0.375)
        let off = try PlanLimits.parse(Data(#"{"five_hour":{"utilization":10,"resets_at":null},"extra_usage":{"is_enabled":false,"utilization":null}}"#.utf8))
        #expect(off.models.isEmpty)
        let missing = try PlanLimits.parse(Data(#"{"five_hour":{"utilization":10,"resets_at":null},"extra_usage":{"is_enabled":true,"utilization":null}}"#.utf8))
        #expect(missing.models.isEmpty)
    }

    @Test func sessionProblemsAreToldApart() {
        #expect(PlanLimits.token(in: Data(#"{"claudeAiOauth":{"accessToken":"abc"}}"#.utf8)) == "abc")
        #expect(PlanLimits.token(in: Data(#"{"mcpOAuth":{"x":1}}"#.utf8)) == nil)
        #expect(PlanLimits.token(in: Data(#"{"claudeAiOauth":{"accessToken":""}}"#.utf8)) == nil)
        #expect(PlanLimits.token(in: Data("{\"claudeAiOauth\":{\"acc".utf8)) == nil)
        #expect(PlanLimits.problem(keychainStatus: errSecItemNotFound, foundRecord: false) == .missing)
        #expect(PlanLimits.problem(keychainStatus: errSecAuthFailed, foundRecord: false) == .denied)
        #expect(PlanLimits.problem(keychainStatus: errSecUserCanceled, foundRecord: false) == .denied)
        #expect(PlanLimits.problem(keychainStatus: errSecSuccess, foundRecord: true) == .noLogin)
    }

    @Test func keychainServiceWithSuffixIsFound() {
        let old = Date(timeIntervalSince1970: 1000), new = Date(timeIntervalSince1970: 2000)
        #expect(PlanLimits.pickService(from: [("Other", new), ("Claude Code-credentials", old), ("Claude Code-credentials-ab12", new)]) == "Claude Code-credentials")
        #expect(PlanLimits.pickService(from: [("Claude Code-credentials-old", old), ("Claude Code-credentials-new", new)]) == "Claude Code-credentials-new")
        #expect(PlanLimits.pickService(from: [("Claude Code", new), ("Chrome Safe Storage", new)]) == nil)
        #expect(PlanLimits.pickService(from: []) == nil)
    }

    @Test func paceIsElapsedShareOfWindow() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(Projection.pace(resetsAt: now.addingTimeInterval(3 * 3600), length: 5 * 3600, now: now) == 0.4)
        #expect(Projection.pace(resetsAt: now.addingTimeInterval(5 * 3600), length: 5 * 3600, now: now) == 0)
        #expect(Projection.pace(resetsAt: now.addingTimeInterval(-60), length: 5 * 3600, now: now) == nil)
        #expect(Projection.pace(resetsAt: now.addingTimeInterval(6 * 3600), length: 5 * 3600, now: now) == nil)
        #expect(Projection.pace(resetsAt: nil, length: 5 * 3600, now: now) == nil)
        #expect(Projection.pace(resetsAt: now.addingTimeInterval(60), length: nil, now: now) == nil)
    }

    @Test func popoverAndMenuBarAgreeOnRemainingTime() {
        // Aynı "şimdi" ile ikisi de aynı dakikayı göstermeli: 3 sa 7 dk ↔ 3:07.
        let now = Date(timeIntervalSince1970: 1_000_000), reset = now.addingTimeInterval(3 * 3600 + 7 * 60 + 40)
        #expect(Pct.compactRemaining(until: reset, now: now) == "3:07")
        #expect(Pct.remaining(until: reset, now: now) == Pct.span(minutes: 187))
        #expect(Pct.remaining(until: reset, now: now.addingTimeInterval(11 * 60)) == Pct.span(minutes: 176))
        #expect(Pct.remaining(until: now.addingTimeInterval(-5), now: now) == nil)
    }

    @Test func compactRemainingTime() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(Pct.compact(minutes: 134) == "2:14")
        #expect(Pct.compact(minutes: 5) == "0:05")
        #expect(Pct.compact(minutes: 1439) == "23:59")
        #expect(Pct.compactRemaining(until: now.addingTimeInterval(4 * 3600 + 30), now: now) == "4:00")
        #expect(Pct.compactRemaining(until: now.addingTimeInterval(-10), now: now) == nil)
        #expect(Pct.compactRemaining(until: nil, now: now) == nil)
    }

    @Test func prettyModelNames() {
        #expect(UsageStore.prettyModel("claude-opus-5-5") == "Claude Opus 5.5")
        #expect(UsageStore.prettyModel("claude-fable-5-2") == "Claude Fable 5.2")
        #expect(UsageStore.prettyModel("claude-3-5-sonnet") == "Claude 3.5 Sonnet")
        #expect(UsageStore.prettyModel("gpt-5-codex") == "GPT 5 Codex")
        #expect(UsageStore.prettyModel("qwen3-coder") == "qwen3-coder")
        #expect(UsageStore.prettyModel("llama3") == "llama3")
    }

    @Test func topLabelCombinesSourceAndModel() {
        #expect(UsageStore.topLabel(name: "Claude", model: "claude-opus-5-5") == "Claude Opus 5.5")
        #expect(UsageStore.topLabel(name: "Claude", model: nil) == "Claude")
        #expect(UsageStore.topLabel(name: "ChatGPT", model: "gpt-5-codex") == "ChatGPT · GPT 5 Codex")
        #expect(UsageStore.topLabel(name: "Gemini CLI", model: "gemini-3-pro") == "Gemini CLI · gemini-3-pro")
        #expect(UsageStore.topLabel(name: "ChatGPT", model: "gpt-5-codex", compact: true) == "GPT 5 Codex")
        #expect(UsageStore.topLabel(name: "ChatGPT", model: nil, compact: true) == "ChatGPT")
        #expect(UsageStore.providers(forGroup: "claude") == [.claudeCode])
        #expect(UsageStore.providers(forGroup: "chatgpt") == [.chatgpt, .codex])
        #expect(UsageStore.providers(forGroup: "nope").isEmpty)
    }


    @Test func sameMomentPrefersTheHeavierModelAndDropsDateSuffix() {
        let records = [rec(0, "gpt-6-mini", 10), rec(0, "claude-sonnet-5-5-20261101", 500)]
        #expect(UsageStore.currentModel(in: records, now: now) == "claude-sonnet-5-5")
        #expect(UsageStore.shortModel("gpt-6-astra") == "gpt-6-astra")
        #expect(UsageStore.shortModel("qwen3-coder") == "qwen3-coder")
    }
}

@Suite struct DistributionTests {
    /// Homebrew cask'ındaki sürüm, uygulamanın sürümüyle aynı olmalı; yoksa `brew install` eski DMG'yi indirir.
    @Test func caskVersionMatchesApp() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let cask = try String(contentsOf: root.appendingPathComponent("Casks/aitokenbar.rb"), encoding: .utf8)
        let plist = try String(contentsOf: root.appendingPathComponent("Support/Info.plist"), encoding: .utf8)
        func between(_ text: String, _ start: String, _ end: String) -> String? {
            guard let a = text.range(of: start), let b = text.range(of: end, range: a.upperBound..<text.endIndex) else { return nil }
            return String(text[a.upperBound..<b.lowerBound])
        }
        let caskVersion = between(cask, "version \"", "\"")
        let appVersion = between(plist, "CFBundleShortVersionString</key>", "</string>")?
            .components(separatedBy: "<string>").last
        #expect(caskVersion != nil)
        #expect(caskVersion == appVersion)
    }
}
