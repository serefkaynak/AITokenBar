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
