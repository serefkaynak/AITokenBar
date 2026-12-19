import Foundation
import Testing
@testable import AITokenBar

/// Menü çubuğu rozetinin açılır penceredeki açıklaması.
@MainActor @Suite struct IconStatusTests {
    private let claude = ServiceIssue(service: "Claude", detail: "Partially Degraded Service")
    private let openai = ServiceIssue(service: "OpenAI", detail: "Elevated error rates")

    /// Açılır penceredeki ilk satır her zaman simgedeki rozetle aynı renktedir; rozet yoksa satır da yoktur.
    @Test func firstRowHasTheBadgeColor() {
        for error in [false, true] {
            for incident in [false, true] {
                for update in [false, true] {
                    let rows = IconStatus.current(errors: error ? ["Codex"] : [], issues: incident ? [claude] : [], update: update ? "1.30" : nil)
                    #expect(rows.first?.tint == MenuBarLabel.badge(error: error, incident: incident, update: update))
                    // Rozet tek renk gösterir; pencere geçerli durumların hepsini yazar.
                    #expect(rows.count == [error, incident, update].filter { $0 }.count)
                }
            }
        }
    }

    @Test func rowsAreOrderedLikeTheBadgePriority() {
        let rows = IconStatus.current(errors: ["Codex"], issues: [claude], update: "1.30")
        #expect(rows.map(\.kind) == [.error, .incident, .update])
        #expect(rows.map(\.tint) == [.red, .amber, .blue])
        #expect(rows.map(\.kind) == IconStatus.Kind.allCases)
    }

    @Test func rowsNameWhatIsWrong() {
        let rows = IconStatus.current(errors: ["Claude limits", "Codex"], issues: [claude, openai], update: "1.30")
        #expect(rows[0].details == ["Claude limits, Codex"])
        #expect(rows[1].details == ["Claude: Partially Degraded Service", "OpenAI: Elevated error rates"])
        #expect(rows[2].details.count == 1)
        #expect(rows[2].details[0].contains("1.30"))
    }

    /// Her durumun kendi başlığı ve açıklaması var; hiçbiri boş değil.
    @Test func everyKindHasItsOwnWords() {
        let rows = IconStatus.current(errors: ["Codex"], issues: [claude], update: "1.30")
        #expect(Set(rows.map(\.title)).count == 3)
        #expect(Set(rows.map(\.note)).count == 3)
        #expect(rows.allSatisfy { !$0.title.isEmpty && !$0.note.isEmpty })
    }

    @Test func failingSourcesAreListedInAStableOrderWithReadableNames() {
        #expect(UsageStore.errorKeys(["codex", "plan", "claudeCode"]) == ["plan"] + ProviderID.allCases.map(\.rawValue).filter { ["codex", "claudeCode"].contains($0) })
        #expect(UsageStore.errorKeys(["zzz", "plan", "aaa"]) == ["plan", "aaa", "zzz"])
        #expect(UsageStore.errorKeys([]).isEmpty)
        #expect(UsageStore.errorName("codex") == ProviderID.codex.displayName)
        #expect(UsageStore.errorName("plan") != "plan")
        #expect(UsageStore.errorName("unknown") == "unknown")
    }

    /// Örnek veriyle kurulan mağaza hataları dışarı verir (açılır pencere bunları okur).
    @Test func previewStoreCarriesErrorsAndIssues() {
        let store = UsageStore(previewPlan: nil, snapshots: [:], issues: [claude], iconErrors: ["plan"])
        #expect(store.iconError)
        #expect(store.iconErrors == ["plan"])
        #expect(store.issues == [claude])
        #expect(!UsageStore(previewPlan: nil, snapshots: [:]).iconError)
    }
}
