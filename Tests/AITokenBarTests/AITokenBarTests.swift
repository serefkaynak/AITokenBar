import Foundation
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
