import Foundation
import Testing
@testable import AITokenBar

/// Durum sayfası sorgusu: aralık ayarı ve yanıtların birleştirilmesi.
@MainActor @Suite(.serialized) struct StatusIntervalTests {
    private let claude = ServiceIssue(service: "Claude", detail: "Partially Degraded Service")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func intervalDefaultsToFiveMinutesAndFollowsTheSetting() {
        let d = UserDefaults.standard
        let saved = d.object(forKey: ServiceStatus.minutesKey)
        defer { if let saved { d.set(saved, forKey: ServiceStatus.minutesKey) } else { d.removeObject(forKey: ServiceStatus.minutesKey) } }

        #expect(ServiceStatus.defaultMinutes == 5)
        #expect(ServiceStatus.choices.contains(ServiceStatus.defaultMinutes))
        #expect(ServiceStatus.choices == ServiceStatus.choices.sorted())
        #expect(ServiceStatus.choices.first == 1)

        // Hiç seçilmemişken: kayıtlı varsayılan 5 dakika.
        d.removeObject(forKey: ServiceStatus.minutesKey)
        UsageStore.registerDefaults()
        #expect(d.integer(forKey: ServiceStatus.minutesKey) == 5)
        #expect(ServiceStatus.interval == 300)

        // Kullanıcı ne seçerse o.
        for minutes in ServiceStatus.choices {
            d.set(minutes, forKey: ServiceStatus.minutesKey)
            #expect(ServiceStatus.interval == TimeInterval(minutes * 60))
        }
        // Seçeneklerde olmayan (bozuk) değer varsayılana döner; sıfır ya da eksi aralık olmaz.
        for bad in [0, -3, 7, 10_000] {
            d.set(bad, forKey: ServiceStatus.minutesKey)
            #expect(ServiceStatus.interval == 300)
        }
    }

    @Test func answersTellFineIssueAndUnknownApart() {
        #expect(ServiceStatus.answer(Data(#"{"status":{"indicator":"none","description":"All Systems Operational"}}"#.utf8)) == .fine)
        #expect(ServiceStatus.answer(Data(#"{"status":{"indicator":"minor","description":"Partially Degraded Service"}}"#.utf8)) == .issue("Partially Degraded Service"))
        #expect(ServiceStatus.answer(Data(#"{"status":{"indicator":"major"}}"#.utf8)) == .issue("major"))
        #expect(ServiceStatus.answer(Data("oops".utf8)) == .unreachable)
        #expect(ServiceStatus.answer(Data(#"{"status":{}}"#.utf8)) == .unreachable)
    }

    /// Yalnızca izlenen araçları ilgilendiren bileşenler sayılır; açıklama olayın başlığıdır.
    @Test func onlyRelevantComponentsCount() {
        let relevant = ServiceStatus.relevant["Claude"] ?? []
        func json(_ components: String, _ incidents: String = "[]") -> Data {
            Data(#"{"status":{"indicator":"minor","description":"Partially Degraded Service"},"components":\#(components),"incidents":\#(incidents)}"#.utf8)
        }
        // Gerçek örnek: yalnızca claude.ai etkilenmiş (iOS girişi) → Claude Code kullanıcısı için sorun yok.
        let other = json(#"[{"name":"claude.ai","status":"degraded_performance"},{"name":"Claude Code","status":"operational"},{"name":"Claude API (api.anthropic.com)","status":"operational"}]"#,
                         #"[{"name":"Some users unable to sign in with Apple","components":[{"name":"claude.ai"}]}]"#)
        #expect(ServiceStatus.summary(other, relevant: relevant) == .fine)
        // Claude Code etkilenmiş ve olayı var → olayın başlığı.
        let code = json(#"[{"name":"claude.ai","status":"degraded_performance"},{"name":"Claude Code","status":"partial_outage"}]"#,
                        #"[{"name":"iOS sign-in","components":[{"name":"claude.ai"}]},{"name":"Elevated errors in Claude Code","components":[{"name":"Claude Code"}]}]"#)
        #expect(ServiceStatus.summary(code, relevant: relevant) == .issue("Elevated errors in Claude Code"))
        // Olay listesi yoksa bileşenin adı ve durumu.
        let api = Data(#"{"components":[{"name":"Claude API (api.anthropic.com)","status":"major_outage"}]}"#.utf8)
        #expect(ServiceStatus.summary(api, relevant: relevant) == .issue("Claude API (api.anthropic.com) (major outage)"))
        #expect(ServiceStatus.summary(json("[]"), relevant: relevant) == .fine)
        #expect(ServiceStatus.summary(Data("oops".utf8), relevant: relevant) == .unreachable)
        #expect(ServiceStatus.summary(Data(#"{"status":{"indicator":"none"}}"#.utf8), relevant: relevant) == .unreachable)
        let codex = Data(#"{"components":[{"name":"Images","status":"partial_outage"},{"name":"Codex in ChatGPT Desktop","status":"degraded_performance"}]}"#.utf8)
        #expect(ServiceStatus.summary(codex, relevant: ServiceStatus.relevant["OpenAI"] ?? []) == .issue("Codex in ChatGPT Desktop (degraded performance)"))
    }

    @Test func mergeShowsNewIssuesAndClearsSolvedOnes() {
        let keep = ServiceStatus.keep(interval: 300)
        let found = ServiceStatus.merge(known: [], answers: ["OpenAI": .issue("Elevated error rates"), "Claude": .issue("Partially Degraded Service")],
                                        lastAnswer: [:], now: now, keep: keep)
        #expect(found.map(\.service) == ["Claude", "OpenAI"])   // sıra sabit
        #expect(found.first == claude)
        #expect(ServiceStatus.merge(known: found, answers: ["Claude": .fine, "OpenAI": .fine], lastAnswer: [:], now: now, keep: keep).isEmpty)
        // Artık sorulmayan servis (kaynağı kapatıldı) listeden düşer.
        #expect(ServiceStatus.merge(known: found, answers: ["OpenAI": .issue("Elevated error rates")], lastAnswer: [:], now: now, keep: keep).map(\.service) == ["OpenAI"])
    }

    /// Sayfaya ulaşılamaması "sorun bitti" demek değildir: bilinen sorun bir süre korunur.
    @Test func unreachablePageKeepsTheKnownIssueForAWhile() {
        let keep = ServiceStatus.keep(interval: 60)
        #expect(keep == 900)
        #expect(ServiceStatus.keep(interval: 1800) == 5400)
        let recent = ["Claude": now.addingTimeInterval(-120)], old = ["Claude": now.addingTimeInterval(-901)]
        #expect(ServiceStatus.merge(known: [claude], answers: ["Claude": .unreachable], lastAnswer: recent, now: now, keep: keep) == [claude])
        #expect(ServiceStatus.merge(known: [claude], answers: ["Claude": .unreachable], lastAnswer: old, now: now, keep: keep).isEmpty)
        // Bilinen bir sorun yokken ulaşılamayan sayfa sorun üretmez.
        #expect(ServiceStatus.merge(known: [], answers: ["Claude": .unreachable], lastAnswer: recent, now: now, keep: keep).isEmpty)
        // Hiç yanıt alınmamışsa (kayıt yok) korunacak bir şey de yoktur.
        #expect(ServiceStatus.merge(known: [claude], answers: ["Claude": .unreachable], lastAnswer: [:], now: now, keep: keep).isEmpty)
    }

    @Test func settingsLabelsTheChoicesInMinutes() {
        let labels = ServiceStatus.choices.map(SettingsView.minutes)
        #expect(Set(labels).count == ServiceStatus.choices.count)
        #expect(labels.allSatisfy { !$0.isEmpty })
    }
}

@Suite struct Models56Tests {
    @Test func newModelsAreKnown() {
        #expect(ModelRules.canonical["opus"] == "claude-opus-5-6")
        #expect(ModelRules.canonical["sonnet"] == "claude-sonnet-5-6")
        let opus = ModelRule(threshold: 0, model: "opus", effort: "low")
        let data = Data(#"{"modelSettings":{"claude-opus-5-5":{"effortLevel":"high"},"claude-opus-5-6":{"effortLevel":"high"}}}"#.utf8)
        let out = try! ModelRules.applying(opus, to: data)!
        let root = try! JSONSerialization.jsonObject(with: out) as! [String: Any]
        let per = root["modelSettings"] as! [String: [String: Any]]
        #expect(per["claude-opus-5-6"]?["effortLevel"] as? String == "low")
        #expect(per["claude-opus-5-5"]?["effortLevel"] as? String == "low")
        #expect(UsageStore.prettyModel("claude-opus-5-6") == "Claude Opus 5.6")
        #expect(Pricing.rate(for: "claude-opus-5-6")?.input == 4)
        #expect(Pricing.rate(for: "claude-sonnet-5-6")?.output == 10)
        #expect(Pricing.rate(for: "claude-fable-5-2")?.input == 8)
    }
}

@Suite struct ModelLimitLabelTests {
    @Test func currentModelFindsItsOwnLimit() {
        let w = PlanUsage.Window(fraction: 0.37, resetsAt: nil)
        let rows = [PlanUsage.ModelWindow(name: "Opus", window: w), PlanUsage.ModelWindow(name: "Fable", window: .init(fraction: 0.12, resetsAt: nil))]
        #expect(UsageStore.modelLimit(model: "claude-fable-5-2", in: rows)?.window.fraction == 0.12)
        #expect(UsageStore.modelLimit(model: "claude-opus-5-6", in: rows)?.name == "Opus")
        #expect(UsageStore.modelLimit(model: "claude-haiku-5-5", in: rows) == nil)
        #expect(UsageStore.modelLimit(model: nil, in: rows) == nil)
        #expect(UsageStore.modelLimit(model: "gpt-5-codex", in: rows) == nil)
    }
}

@Suite struct TieredPriceTests {
    @Test func haikuCostsMoreAboveTheThreshold() {
        let small = TokenBreakdown(input: 1_000, output: 1_000_000, cacheRead: 50_000, cacheWrite: 0)
        let big = TokenBreakdown(input: 1_000, output: 1_000_000, cacheRead: 150_000, cacheWrite: 0)
        let low = Pricing.estimate(model: "claude-haiku-5-5", tokens: small) ?? 0
        let high = Pricing.estimate(model: "claude-haiku-5-5", tokens: big) ?? 0
        #expect(abs(low - (0.001 * 0.1 + 0.5 + 0.05 * 0.01)) < 1e-9)
        #expect(abs(high - (0.001 * 0.5 + 2.5 + 0.15 * 0.05)) < 1e-9)
        // Tek fiyatlı model etkilenmez.
        #expect(Pricing.estimate(model: "claude-opus-5-6", tokens: big) == Pricing.estimate(model: "claude-opus-5-6", tokens: small).map { $0 + 0.1 * 0.2 })
    }

    @Test func liveListTiersAreRead() {
        let json = #"{"claude-x":{"litellm_provider":"anthropic","input_cost_per_token":0.000003,"output_cost_per_token":0.000015,"input_cost_per_token_above_200k_tokens":0.000006,"output_cost_per_token_above_200k_tokens":0.0000225}}"#
        let rate = Pricing.parsePriceList(Data(json.utf8))["claude-x"]
        #expect(rate?.aboveTokens == 200_000)
        #expect(rate?.applying(prompt: 250_000).input == 6)
        #expect(rate?.applying(prompt: 250_000).output == 22.5)
        #expect(rate?.applying(prompt: 10_000).input == 3)
    }

    @Test func cachedRatesWithoutTiersStillDecode() throws {
        let old = #"{"input":1,"output":2,"cacheWrite":3,"cacheRead":4}"#
        let r = try JSONDecoder().decode(Pricing.Rate.self, from: Data(old.utf8))
        #expect(r.aboveTokens == nil && r.input == 1)
    }
}

@Suite struct NewNotificationTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func incidentChangesAreReportedOnce() {
        let claude = ServiceIssue(service: "Claude", detail: "Elevated errors on Claude Code")
        var c = ServiceStatus.changes(notified: [], now: [claude])
        #expect(c.started == [claude] && c.ended.isEmpty)
        c = ServiceStatus.changes(notified: ["Claude"], now: [claude])          // sürüyor: yeniden yok
        #expect(c.started.isEmpty && c.ended.isEmpty)
        c = ServiceStatus.changes(notified: ["Claude"], now: [])                // bitti
        #expect(c.started.isEmpty && c.ended == ["Claude"])
    }

    @Test func runOutAlertFiresOncePerWindowWithinTheLead() {
        let length = Projection.fiveHours
        let reset = now.addingTimeInterval(2 * 3600)                            // 3 saat geçti
        // %80'de: 3 saatte %80 → 3,75 saatte dolar → 45 dk sonra: uyarı.
        let full = Projection.runOutAlert(fraction: 0.8, resetsAt: reset, length: length, alreadyFor: nil, lead: 3600, now: now)
        #expect(full.map { Int($0.timeIntervalSince(now)) } == 45 * 60)
        // Aynı pencere için ikinci kez yok; yeni pencerede yine var.
        #expect(Projection.runOutAlert(fraction: 0.8, resetsAt: reset, length: length, alreadyFor: reset.timeIntervalSince1970, lead: 3600, now: now) == nil)
        #expect(Projection.runOutAlert(fraction: 0.8, resetsAt: reset, length: length, alreadyFor: reset.timeIntervalSince1970 - length, lead: 3600, now: now) != nil)
        // %50'de: 6 saatte dolar, pencere 2 saat sonra biter → uyarı yok.
        #expect(Projection.runOutAlert(fraction: 0.5, resetsAt: reset, length: length, alreadyFor: nil, lead: 3600, now: now) == nil)
        // %65'te: 4,6 saatte dolar → 1,6 saat sonra: henüz yok.
        #expect(Projection.runOutAlert(fraction: 0.65, resetsAt: reset, length: length, alreadyFor: nil, lead: 3600, now: now) == nil)
        #expect(Projection.runOutAlert(fraction: 0.8, resetsAt: reset, length: nil, alreadyFor: nil, lead: 3600, now: now) == nil)
    }
}
