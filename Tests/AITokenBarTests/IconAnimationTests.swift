import AppKit
import Foundation
import Testing
@testable import AITokenBar

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func input(_ first: Double, _ second: Double, usage: Int = 100, group: String? = "claude",
                   firstReset: Date? = now.addingTimeInterval(7_200), secondReset: Date? = now.addingTimeInterval(300_000),
                   errors: Set<String> = []) -> IconEvents.Input {
    IconEvents.Input(group: group, slots: [.init(fraction: first, resetsAt: firstReset), .init(fraction: second, resetsAt: secondReset)],
                     usage: usage, errors: errors)
}

@Suite struct IconEventsTests {
    @Test func firstDataTurnsOnceAndEmptyDataDoesNothing() {
        #expect(IconEvents.diff(old: nil, new: input(0.4, 0.6), now: now) == [.dataChanged])
        #expect(IconEvents.diff(old: nil, new: .init(group: nil, slots: [], usage: 0, errors: []), now: now).isEmpty)
    }

    @Test func nothingChangedMeansNoAnimation() {
        #expect(IconEvents.diff(old: input(0.4, 0.6), new: input(0.4, 0.6), now: now).isEmpty)
        // Yüzde yuvarlanınca aynıysa hareket yok.
        #expect(IconEvents.diff(old: input(0.421, 0.6), new: input(0.423, 0.6), now: now).isEmpty)
    }

    @Test func newUsageWithoutPercentChangeTurnsColors() {
        #expect(IconEvents.diff(old: input(0.4, 0.6, usage: 100), new: input(0.4, 0.6, usage: 180), now: now) == [.dataChanged])
        // Gün dönümünde bugünkü toplam düşer: yeni veri sayılmaz.
        #expect(IconEvents.diff(old: input(0.4, 0.6, usage: 900), new: input(0.4, 0.6, usage: 0), now: now).isEmpty)
    }

    @Test func percentChangeMovesThatSlotOnly() {
        let events = IconEvents.diff(old: input(0.40, 0.60), new: input(0.43, 0.60, usage: 500), now: now)
        #expect(events == [.moved(.init(slot: 0, from: 0.40, to: 0.43))])
        let both = IconEvents.diff(old: input(0.40, 0.60), new: input(0.43, 0.61), now: now)
        #expect(both == [.moved(.init(slot: 0, from: 0.40, to: 0.43)), .moved(.init(slot: 1, from: 0.60, to: 0.61))])
    }

    @Test func thresholdsFireOnlyWhenCrossedUpward() {
        func events(_ from: Double, _ to: Double) -> [IconEvents.Event] {
            IconEvents.diff(old: input(from, 0.1), new: input(to, 0.1), now: now)
        }
        #expect(events(0.78, 0.81) == [.threshold(.init(slot: 0, from: 0.78, to: 0.81), level: 80)])
        #expect(events(0.81, 0.84) == [.moved(.init(slot: 0, from: 0.81, to: 0.84))])   // zaten eşiğin üstünde
        #expect(events(0.90, 0.96) == [.threshold(.init(slot: 0, from: 0.90, to: 0.96), level: 95)])
        #expect(events(0.70, 0.97) == [.threshold(.init(slot: 0, from: 0.70, to: 0.97), level: 95)])   // en yüksek eşik
        #expect(events(0.97, 1.0) == [.threshold(.init(slot: 0, from: 0.97, to: 1.0), level: 100)])
        #expect(events(0.84, 0.79) == [.moved(.init(slot: 0, from: 0.84, to: 0.79))])   // aşağı inmek uyarı değil
    }

    @Test func resetNeedsAnEndedWindowAndARealDrop() {
        let ended = now.addingTimeInterval(-30)
        let move = IconClip.Move(slot: 0, from: 0.9, to: 0.02)
        #expect(IconEvents.diff(old: input(0.9, 0.3, firstReset: ended), new: input(0.02, 0.3), now: now) == [.reset(move)])
        // Bitiş saati henüz gelmemişken düşüş (hesap değişimi gibi): sıfırlanma kutlaması yok.
        #expect(IconEvents.diff(old: input(0.9, 0.3), new: input(0.02, 0.3), now: now) == [.moved(move)])
        // Bitiş saati geçmiş ama değer neredeyse aynı: sıfırlanma değil.
        #expect(IconEvents.diff(old: input(0.05, 0.3, firstReset: ended), new: input(0.03, 0.3), now: now)
                == [.moved(.init(slot: 0, from: 0.05, to: 0.03))])
        // Yalnızca bitiş saatinin kayması hiçbir şey oynatmaz.
        let slid = input(0.5, 0.3, firstReset: now.addingTimeInterval(9_000))
        #expect(IconEvents.diff(old: input(0.5, 0.3), new: slid, now: now).isEmpty)
        // Aynı pencere için ikinci kez tetiklenmez: yeni pencerenin bitişi ileridedir.
        #expect(IconEvents.diff(old: input(0.02, 0.3), new: input(0.02, 0.3), now: now).isEmpty)
    }

    @Test func switchingSourceComparesNothing() {
        #expect(IconEvents.diff(old: input(0.9, 0.3, group: "claude"), new: input(0.1, 0.2, group: "codex"), now: now).isEmpty)
        let one = IconEvents.Input(group: "claude", slots: [.init(fraction: 0.1, resetsAt: nil)], usage: 100, errors: [])
        #expect(IconEvents.diff(old: input(0.9, 0.3), new: one, now: now).isEmpty)
    }

    @Test func errorFiresOncePerNewError() {
        let failing = input(0.4, 0.6, errors: ["plan"])
        #expect(IconEvents.diff(old: input(0.4, 0.6), new: failing, now: now) == [.error])
        #expect(IconEvents.diff(old: failing, new: failing, now: now).isEmpty)
        #expect(IconEvents.diff(old: failing, new: input(0.4, 0.6, errors: ["plan", "codex"]), now: now) == [.error])
        #expect(IconEvents.diff(old: failing, new: input(0.4, 0.6), now: now).isEmpty)   // hata geçince hareket yok
    }

    @Test func mostImportantEventPicksTheClip() {
        let on = IconEvents.Options()
        let small = IconEvents.Event.moved(.init(slot: 1, from: 0.60, to: 0.61))
        let critical = IconEvents.Event.threshold(.init(slot: 0, from: 0.9, to: 0.96), level: 95)
        #expect(IconEvents.clip(for: [.dataChanged], options: on)?.kind == .rotate)
        #expect(IconEvents.clip(for: [small], options: on)?.kind == .sweep)
        #expect(IconEvents.clip(for: [small, critical], options: on)?.kind == .critical)
        #expect(IconEvents.clip(for: [.threshold(.init(slot: 0, from: 0.7, to: 0.8), level: 80)], options: on)?.kind == .warn)
        #expect(IconEvents.clip(for: [.error, small], options: on)?.kind == .shake)
        #expect(IconEvents.clip(for: [.error, .threshold(.init(slot: 0, from: 0.9, to: 1), level: 100)], options: on)?.kind == .full)
        #expect(IconEvents.clip(for: [.reset(.init(slot: 0, from: 0.9, to: 0))], options: on)?.kind == .reset)
        #expect(IconEvents.clip(for: [], options: on) == nil)
    }

    @Test func switchedOffEventsFallBackOrStaySilent() {
        var o = IconEvents.Options()
        o.levels = false
        o.reset = false
        #expect(IconEvents.clip(for: [.threshold(.init(slot: 0, from: 0.9, to: 0.96), level: 95)], options: o)?.kind == .sweep)
        #expect(IconEvents.clip(for: [.reset(.init(slot: 0, from: 0.9, to: 0))], options: o)?.kind == .sweep)
        o.change = false
        o.error = false
        #expect(IconEvents.clip(for: [.threshold(.init(slot: 0, from: 0.9, to: 0.96), level: 95)], options: o) == nil)
        #expect(IconEvents.clip(for: [.dataChanged, .error, .moved(.init(slot: 0, from: 0.1, to: 0.2))], options: o) == nil)
    }
}

@Suite struct IconClipTests {
    private func rest(_ first: Double, _ second: Double, colors: Bool = true, badge: IconTint? = nil) -> IconFrame {
        IconFrame(first: first, second: second, look: IconLook.rest(first: first, second: second, colors: colors, badge: badge))
    }

    @Test func levelsAndRestingColors() {
        #expect(IconLook.level(nil) == 0)
        #expect(IconLook.level(0.799) == 0)
        #expect(IconLook.level(0.80) == 80)
        #expect(IconLook.level(0.95) == 95)
        #expect(IconLook.level(0.995) == 100)
        #expect(IconLook.ring(for: 0.5, colors: true) == IconLook.Ring())
        #expect(IconLook.ring(for: 0.85, colors: true) == IconLook.Ring(tint: .amber, tintMix: 1))
        #expect(IconLook.ring(for: 0.97, colors: true) == IconLook.Ring(tint: .red, tintMix: 1))
        #expect(IconLook.ring(for: 1.0, colors: true) == IconLook.Ring(tint: .red, tintMix: 1, fade: 0.45))
        #expect(IconLook.ring(for: 1.0, colors: false) == IconLook.Ring())
    }

    /// Her klip eski değerden başlar ve tam olarak duran halde biter: animasyon hiçbir zaman yanlış bir
    /// değer ya da renk bırakmaz.
    @Test(arguments: [true, false]) func clipsStartAtTheOldValueAndEndAtRest(colors: Bool) {
        for n in IconClip.repeatRange {
            let cases: [(IconClip, Double, Double)] = [
                (.sweep([.init(slot: 0, from: 0.40, to: 0.47)], colors: colors, repeats: n), 0.40, 0.47),
                (.threshold(.init(slot: 0, from: 0.74, to: 0.82), level: 80, colors: colors, repeats: n), 0.74, 0.82),
                (.threshold(.init(slot: 0, from: 0.90, to: 0.96), level: 95, colors: colors, repeats: n), 0.90, 0.96),
                (.threshold(.init(slot: 0, from: 0.96, to: 1.0), level: 100, colors: colors, repeats: n), 0.96, 1.0),
                (.reset(.init(slot: 0, from: 0.97, to: 0.03), colors: colors, repeats: n), 0.97, 0.03),
            ]
            for (clip, from, to) in cases {
                let end = rest(to, 0.63, colors: colors)
                var first = end
                clip.apply(0, &first)
                #expect(first.first == from, "\(clip.kind) x\(n)")
                #expect(first.look.first == IconLook.ring(for: from, colors: colors), "\(clip.kind) x\(n)")
                var last = end
                clip.apply(clip.duration, &last)
                last.phase = 0
                #expect(last == end, "\(clip.kind) x\(n)")
                // Bittikten sonra da (önizlemede son kare tutulurken) aynı kalır.
                var after = end
                clip.apply(clip.duration + 0.5, &after)
                after.phase = 0
                #expect(after == end, "\(clip.kind) x\(n)")
            }
        }
    }

    @Test func secondLimitMovesAlongWithTheMainEvent() {
        let clip = IconClip.threshold(.init(slot: 0, from: 0.9, to: 0.96), level: 95, others: [.init(slot: 1, from: 0.30, to: 0.36)], colors: true)
        var f = rest(0.96, 0.36)
        clip.apply(0, &f)
        #expect(f.second == 0.30)
        clip.apply(clip.duration, &f)
        #expect(f.second == 0.36)
    }

    @Test func gesturesReturnToRest() {
        for n in IconClip.repeatRange {
            for clip in [IconClip.shake(repeats: n), .badge(repeats: n), .done(repeats: n), .flip(repeats: n), .rotate(), .breath(seconds: 8)] {
                let end = rest(0.42, 0.63, badge: .red)
                var f = end
                clip.apply(clip.duration, &f)
                f.phase = 0
                #expect(f == end, "\(clip.kind) x\(n)")
            }
        }
        // Sarsıntı sırasında simge yana kayar ve rozet sonradan belirir.
        var mid = rest(0.42, 0.63, badge: .red)
        IconClip.shake().apply(0.04, &mid)
        #expect(mid.look.shift != 0)
        #expect(mid.look.badgeScale == 0)
        // Önizlemede gerçek hata yokken gösterilen rozet, animasyon dışında kalıcı değildir.
        var demo = rest(0.42, 0.63)
        IconClip.shake(demoBadge: .red).apply(0.7, &demo)
        #expect(demo.look.badge == .red)
    }

    /// Kare bütçesi: maliyeti kare sayısı belirlediği için her klibin üst sınırı sabit (varsayılan iki tekrar).
    @Test func frameBudgets() {
        let withBadge = IconFrame(first: 0.42, second: 0.63, look: IconLook(badge: .red))
        #expect(IconClip.rotate().frameCount() == 24)
        #expect(IconClip.sweep([.init(slot: 0, from: 0.40, to: 0.47)], colors: true).frameCount() <= 25)
        #expect(IconClip.threshold(.init(slot: 0, from: 0.74, to: 0.82), level: 80, colors: true).frameCount() <= 36)
        #expect(IconClip.threshold(.init(slot: 0, from: 0.90, to: 0.96), level: 95, colors: true).frameCount() <= 33)
        #expect(IconClip.threshold(.init(slot: 0, from: 0.96, to: 1.0), level: 100, colors: true).frameCount() <= 35)
        #expect(IconClip.reset(.init(slot: 0, from: 0.97, to: 0.03), colors: true).frameCount() <= 35)
        #expect(IconClip.shake().frameCount(from: withBadge) <= 28)
        #expect(IconClip.badge().frameCount(from: withBadge) <= 13)
        #expect(IconClip.done().frameCount() <= 20)   // işaretin durduğu anlar kare harcamaz
        #expect(IconClip.flip().frameCount() <= 28)
        #expect(IconClip.breath(seconds: 8).frameCount() <= 4)   // iki saniyede bir kare
        // En sık oynayan klip en ucuzu olmalı: tek tekrarda 15 kareyi geçmez.
        #expect(IconClip.sweep([.init(slot: 0, from: 0.40, to: 0.47)], colors: true, repeats: 1).frameCount() <= 15)
    }

    /// Animasyonlar fark edilecek kadar uzun sürer: varsayılan ayarda en az iki saniye (rozet hariç), en çok dört.
    @Test func clipsAreSlowEnoughToBeNoticed() {
        let clips: [IconClip] = [
            .sweep([.init(slot: 0, from: 0.40, to: 0.47)], colors: true),
            .threshold(.init(slot: 0, from: 0.74, to: 0.82), level: 80, colors: true),
            .threshold(.init(slot: 0, from: 0.90, to: 0.96), level: 95, colors: true),
            .threshold(.init(slot: 0, from: 0.96, to: 1.0), level: 100, colors: true),
            .reset(.init(slot: 0, from: 0.97, to: 0.03), colors: true),
            .shake(), .done(), .flip(),
        ]
        for clip in clips {
            #expect(clip.duration >= 2.0 && clip.duration <= 4.0, "\(clip.kind): \(clip.duration)")
        }
        #expect(IconClip.badge().duration >= 1.2)
    }

    /// Bir klipte halkanın kaç kez kabardığını sayar (kabarmanın 1'in üstüne çıkıp geri inmesi = bir vuruş).
    private func pulses(_ clip: IconClip, rest: IconFrame, value: (IconFrame) -> Double) -> Int {
        var count = 0
        var up = false
        var t = 0.0
        while t <= clip.duration {
            var f = rest
            clip.apply(t, &f)
            let high = value(f) > 0.5
            if high, !up { count += 1 }
            up = high
            t += 0.01
        }
        return count
    }

    /// Vurgu, ayardaki sayı kadar tekrarlanır; küçük bir değişiklikte bile (yay neredeyse oynamazken) görünür.
    @Test func emphasisRepeatsAsManyTimesAsAsked() {
        for n in IconClip.repeatRange {
            let small = IconClip.sweep([.init(slot: 0, from: 0.46, to: 0.47)], colors: true, repeats: n)
            #expect(pulses(small, rest: rest(0.47, 0.63)) { ($0.look.first.swell - 1) / 0.5 } == n, "sweep x\(n)")
            let warn = IconClip.threshold(.init(slot: 0, from: 0.74, to: 0.82), level: 80, colors: true, repeats: n)
            #expect(pulses(warn, rest: rest(0.82, 0.63)) { ($0.look.first.swell - 1) / 0.40 } == n + 1, "warn x\(n)")
            let critical = IconClip.threshold(.init(slot: 0, from: 0.90, to: 0.96), level: 95, colors: true, repeats: n)
            #expect(pulses(critical, rest: rest(0.96, 0.63)) { ($0.look.first.swell - 1) / 0.48 } == n + 2, "critical x\(n)")
            let full = IconClip.threshold(.init(slot: 0, from: 0.96, to: 1.0), level: 100, colors: true, repeats: n)
            #expect(pulses(full, rest: rest(1.0, 0.63)) { $0.look.first.hot } == n + 1, "full x\(n)")
            let reset = IconClip.reset(.init(slot: 0, from: 0.97, to: 0.03), colors: true, repeats: n)
            #expect(pulses(reset, rest: rest(0.03, 0.63)) { $0.look.sparkle == nil ? 0 : 1 } == n, "reset x\(n)")
            #expect(pulses(.shake(repeats: n), rest: rest(0.42, 0.63)) { abs($0.look.shift) > 0.05 ? 1 : 0 } >= n, "shake x\(n)")
            #expect(pulses(.done(repeats: n), rest: rest(0.42, 0.63)) { $0.look.check } == n, "done x\(n)")
            #expect(pulses(.flip(repeats: n), rest: rest(0.42, 0.63)) { $0.look.flip < 0 ? 1 : 0 } == n, "flip x\(n)")
            #expect(pulses(.badge(repeats: n), rest: rest(0.42, 0.63, badge: .blue)) { ($0.look.badgeScale - 1) / 0.25 } == n, "badge x\(n)")
        }
        // Yalnızca değişen halka kabarır.
        var f = rest(0.47, 0.63)
        IconClip.sweep([.init(slot: 0, from: 0.46, to: 0.47)], colors: true).apply(0.7, &f)
        #expect(f.look.first.swell > 1.3)
        #expect(f.look.second.swell == 1)
        // Ayar aralığın dışına taşamaz.
        #expect(IconClip.clamped(0) == 1)
        #expect(IconClip.clamped(9) == 3)
        #expect(IconClip.flip(repeats: 9).duration == IconClip.flip(repeats: 3).duration)
        // Olaylardan klip seçilirken tekrar sayısı ayardan gelir.
        var o = IconEvents.Options()
        o.repeats = 1
        let once = IconEvents.clip(for: [.moved(.init(slot: 0, from: 0.40, to: 0.47))], options: o)
        o.repeats = 3
        let thrice = IconEvents.clip(for: [.moved(.init(slot: 0, from: 0.40, to: 0.47))], options: o)
        #expect((once?.duration ?? 0) < (thrice?.duration ?? 0))
    }

    @Test func activityTrackerFindsStartAndStop() {
        var t = ActivityTracker()
        #expect(t.feed(busy: false) == nil)
        #expect(t.feed(busy: true) == .started)
        #expect(t.feed(busy: true) == nil)
        #expect(t.feed(busy: false) == nil)          // tek boş örnek: belki düşünüyor
        #expect(t.active)
        #expect(t.feed(busy: true) == nil)
        #expect(t.feed(busy: false) == nil)
        #expect(t.feed(busy: false) == .finished(busySamples: 3))
        #expect(!t.active)
        #expect(t.feed(busy: false) == nil)
        #expect(t.feed(busy: true) == .started)
        #expect(t.feed(busy: false) == nil)
        #expect(t.feed(busy: false) == .finished(busySamples: 1))   // kısa kıpırtı
    }

    @Test func errorsNeedTwoRefreshesUnlessManual() {
        var streaks = UsageStore.errorStreaks([:], failing: ["plan"])
        #expect(streaks == ["plan": 1])
        #expect(UsageStore.confirmedErrors(streaks, previous: [], immediately: false).isEmpty)
        #expect(UsageStore.confirmedErrors(streaks, previous: [], immediately: true) == ["plan"])
        streaks = UsageStore.errorStreaks(streaks, failing: ["plan", "codex"])
        #expect(streaks == ["plan": 2, "codex": 1])
        #expect(UsageStore.confirmedErrors(streaks, previous: [], immediately: false) == ["plan"])
        // Elle yenilemede doğrulanan hata, sonraki otomatik yenilemede de doğrulanmış kalır.
        #expect(UsageStore.confirmedErrors(["codex": 1], previous: ["codex"], immediately: false) == ["codex"])
        #expect(UsageStore.errorStreaks(streaks, failing: []).isEmpty)
        // Hiç veri vermemiş (kurulmamış) kaynak simgeyi uyarmaz; çalışırken bozulan uyarır.
        #expect(!UsageStore.isBroken(error: "not signed in", lastSuccess: nil))
        #expect(UsageStore.isBroken(error: "timeout", lastSuccess: now))
        #expect(!UsageStore.isBroken(error: nil, lastSuccess: now))
    }

    @MainActor @Test func badgePrecedenceAndDefaults() {
        #expect(MenuBarLabel.badge(error: true, incident: true, update: true) == .red)
        #expect(MenuBarLabel.badge(error: false, incident: true, update: true) == .amber)
        #expect(MenuBarLabel.badge(error: false, incident: false, update: true) == .blue)
        #expect(MenuBarLabel.badge(error: false, incident: false, update: false) == nil)
        let d = MenuBarAnimator.defaults
        for key in [MenuBarAnimator.changeKey, MenuBarAnimator.levelsKey, MenuBarAnimator.colorsKey, MenuBarAnimator.resetKey,
                    MenuBarAnimator.progressKey, MenuBarAnimator.errorKey, MenuBarAnimator.badgeKey] {
            #expect(d[key] as? Bool == true, "\(key)")
        }
        for key in [MenuBarAnimator.workingKey, MenuBarAnimator.doneKey, MenuBarAnimator.modelKey] {
            #expect(d[key] as? Bool == false, "\(key)")
        }
        #expect(d[MenuBarAnimator.repeatKey] as? Int == 2)
    }
}

@MainActor @Suite struct MenuBarAnimatorTests {
    private final class Clock { var t: TimeInterval = 1_000 }

    private func animator(_ clock: Clock, rest: IconFrame = IconFrame(first: 0.47, second: 0.63)) -> MenuBarAnimator {
        let a = MenuBarAnimator(observing: false)
        a.allowed = { true }
        a.clock = { clock.t }
        a.attach(rest: rest)
        return a
    }

    private let sweep = IconClip.sweep([.init(slot: 0, from: 0.40, to: 0.47)], colors: true)
    private let warn = IconClip.threshold(.init(slot: 0, from: 0.74, to: 0.82), level: 80, colors: true)

    @Test func clipPlaysThenTheIconRests() {
        let clock = Clock()
        let a = animator(clock)
        a.play(sweep)
        #expect(a.playing == .sweep)
        #expect(a.current().first == 0.40)
        clock.t += 0.7
        a.step()
        let mid = a.current().first ?? 0
        #expect(mid > 0.40 && mid < 0.47)
        #expect(a.current().look.first.swell > 1)   // değişen halka kabarıyor
        clock.t += sweep.duration
        a.step()
        #expect(a.playing == nil)
        #expect(a.current().first == 0.47)
        #expect(abs(a.current().phase - 0.05) < 1e-9)   // dönüş kaldığı yerde durur
    }

    @Test func importantClipInterruptsAndLesserOneWaits() {
        let clock = Clock()
        let a = animator(clock)
        a.play(sweep)
        a.play(warn)
        #expect(a.playing == .warn)
        #expect(a.queued == nil)
        a.play(sweep)
        #expect(a.playing == .warn)
        #expect(a.queued == .sweep)
        a.play(.rotate())                     // renk dönüşü araya girmez, sıraya da girmez
        #expect(a.queued == .sweep)
        clock.t += warn.duration + 0.1
        a.step()
        #expect(a.playing == .sweep)
        #expect(a.queued == nil)
        clock.t += sweep.duration + 0.1
        a.step()
        #expect(a.playing == nil)
    }

    @Test func spinnerShowsAtLeastBrieflyAndAtMostFiveSeconds() {
        let clock = Clock()
        let a = animator(clock)
        a.setProgress("refresh", true, preview: true)
        #expect(a.inProgress)
        #expect(a.current().look.comet != nil)
        clock.t += 0.1
        a.setProgress("refresh", false)       // iş hemen bitti: ışık yine de kısa bir süre görünür
        a.step()
        #expect(a.inProgress)
        clock.t += MenuBarAnimator.progressMin - 0.2
        a.step()
        #expect(a.inProgress)                 // en kısa süre dolmadan sönmez
        clock.t += 0.2
        a.step()
        #expect(!a.inProgress)
        #expect(a.current().look.comet == nil)

        a.setProgress("update", true, preview: true)
        clock.t += MenuBarAnimator.progressMax + 0.1
        a.step()
        #expect(!a.inProgress)                // iş sürse de ışık 5 saniyede söner
    }

    @Test func clipWaitsForTheSpinnerAndKeepsTheOldValueMeanwhile() {
        let clock = Clock()
        let a = animator(clock)
        a.setProgress("refresh", true, preview: true)
        a.play(sweep)
        #expect(a.playing == nil)
        #expect(a.queued == .sweep)
        #expect(a.current().first == 0.40)    // yeni değere sıçrayıp geri dönmez
        a.setProgress("refresh", false)
        clock.t += MenuBarAnimator.progressMin + 0.1
        a.step()
        #expect(a.playing == .sweep)
        #expect(a.current().first == 0.40)
        clock.t += sweep.duration + 0.1
        a.step()
        #expect(a.current().first == 0.47)
    }

    @Test func nothingPlaysWhenMotionIsNotAllowed() {
        let clock = Clock()
        let a = animator(clock, rest: IconFrame(first: 0.82, second: 0.63, look: IconLook.rest(first: 0.82, second: 0.63, colors: true, badge: .red)))
        a.allowed = { false }
        a.play(warn)
        a.setProgress("refresh", true, preview: true)
        a.preview(.reset)
        #expect(a.playing == nil)
        #expect(!a.inProgress)
        // Duran hal yine de doğru bilgiyi taşır: uyarı rengi ve rozet.
        let f = a.current()
        #expect(f.first == 0.82)
        #expect(f.look.first.tint == .amber)
        #expect(f.look.badge == .red)
    }

    @Test func previewOverridesAndThenReturnsToRealData() {
        let clock = Clock()
        let a = animator(clock)
        a.play(warn)
        a.preview(.reset)
        #expect(a.playing == .reset)
        clock.t += IconClip.reset(.init(slot: 0, from: 0.86, to: 0.47), colors: true, bold: MenuBarAnimator.bold).duration + 0.1
        a.step()
        #expect(a.playing == .reset)           // son kare kısa bir süre tutulur
        clock.t += 1.0
        a.step()
        #expect(a.playing == nil)
        #expect(a.current().first == 0.47)
    }
}

@MainActor @Suite struct IconDrawingTests {
    private func bitmap(_ image: NSImage, scale: CGFloat = 2) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(image.size.width * scale), pixelsHigh: Int(image.size.height * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// Görseldeki (punto, alttan) bir noktanın rengi.
    private func color(_ rep: NSBitmapImageRep, x: CGFloat, y: CGFloat, scale: CGFloat = 2) -> NSColor? {
        rep.colorAt(x: Int(x * scale), y: rep.pixelsHigh - 1 - Int(y * scale))?.usingColorSpace(.sRGB)
    }

    private let ringLeft = RingImage.inset, ringBottom = (RingImage.barHeight - 18) / 2

    @Test func sizeIsStableWhateverTheAnimationDraws() {
        let plain = RingImage.label(outer: 0.42, inner: 0.63, style: .color(phase: 0, dark: true))
        var look = IconLook(first: .init(tint: .red, tintMix: 1, swell: 1.45, hot: 1), fade: 0.5, shift: 1.7, comet: 1, sparkle: 0.5, check: 1, badge: .red, flip: -0.4)
        look.second = .init(tint: .amber, tintMix: 0.5)
        let busy = RingImage.label(outer: 0.42, inner: 0.63, style: .color(phase: 0.3, dark: true), look: look)
        #expect(plain.size == busy.size)
        #expect(plain.size.height == RingImage.barHeight)
        // Yalnızca halkalar: iki yanda eşit pay.
        let rings = RingImage.label(outer: 0.42, inner: 0.63, style: .color(phase: 0, dark: true), numbers: [])
        #expect(rings.size.width == 18 + 2 * RingImage.inset)
    }

    @Test func badgeAndLevelTintAreDrawn() throws {
        // İlk limit (iç halka) %97: kırmızı. Rozet: sağ üst köşede mavi nokta.
        let look = IconLook.rest(first: 0.97, second: 0.30, colors: true, badge: .blue)
        let rep = bitmap(RingImage.label(outer: 0.97, inner: 0.30, style: .color(phase: 0, dark: true), look: look))
        let badge = try #require(color(rep, x: ringLeft + 15.3, y: ringBottom + 15.1))
        #expect(badge.blueComponent > 0.8 && badge.redComponent < 0.5)
        // İç halkanın saat 6 yönündeki noktası (yarıçap 4,2) kırmızı olmalı.
        let inner = try #require(color(rep, x: ringLeft + 9, y: ringBottom + 9 - 4.2))
        #expect(inner.redComponent > 0.8 && inner.blueComponent < 0.45)
        // Renkler kapalıyken aynı nokta renk geçişinde kalır (kırmızıya boyanmaz).
        let free = bitmap(RingImage.label(outer: 0.97, inner: 0.30, style: .color(phase: 0, dark: true)))
        let gradient = try #require(color(free, x: ringLeft + 9, y: ringBottom + 9 - 4.2))
        #expect(gradient.blueComponent > 0.6)
    }

    @Test func monochromeIconStaysATemplateWithABadgeCutOut() throws {
        let image = RingImage.label(outer: 0.42, inner: 0.63, style: .template, look: IconLook(badge: .red))
        #expect(image.isTemplate)
        let rep = bitmap(image)
        let dot = try #require(color(rep, x: ringLeft + 15.3, y: ringBottom + 15.1))
        #expect(dot.alphaComponent > 0.9)
        // Rozetin çevresindeki boşluk: noktanın 3,2 punto solunda saydam.
        let gap = try #require(color(rep, x: ringLeft + 15.3 - 3.2, y: ringBottom + 15.1))
        #expect(gap.alphaComponent < 0.2)
    }
}

/// Belirgin görünüm: sayılar da canlanır. Kullanıcı ince vurguları fark etmediği için eklendi.
@Suite struct BoldAnimationTests {
    private let up = IconClip.Move(slot: 0, from: 0.13, to: 0.14)
    private let week = IconClip.Move(slot: 1, from: 0.70, to: 0.71)

    private func rest(_ first: Double, _ second: Double, colors: Bool = true) -> IconFrame {
        IconFrame(first: first, second: second, look: IconLook.rest(first: first, second: second, colors: colors, badge: nil))
    }

    private func frame(_ clip: IconClip, at t: Double, from rest: IconFrame) -> IconFrame {
        var f = rest
        clip.apply(t, &f)
        return f
    }

    /// Her klibin (ad, duran hal, klip) üçlüsü; her tekrar sayısı için.
    private func clips(_ n: Int) -> [(String, IconFrame, IconClip)] {
        [
            ("sweep", rest(0.14, 0.70), .sweep([up], colors: true, repeats: n, bold: true)),
            ("sweep-both", rest(0.14, 0.71), .sweep([up, week], colors: true, repeats: n, bold: true)),
            ("warn", rest(0.82, 0.70), .threshold(.init(slot: 0, from: 0.78, to: 0.82), level: 80, colors: true, repeats: n, bold: true)),
            ("critical", rest(0.96, 0.70), .threshold(.init(slot: 0, from: 0.93, to: 0.96), level: 95, colors: true, repeats: n, bold: true)),
            ("full", rest(1.0, 0.70), .threshold(.init(slot: 0, from: 0.97, to: 1.0), level: 100, colors: true, repeats: n, bold: true)),
            ("warn-plain", rest(0.82, 0.70, colors: false), .threshold(.init(slot: 0, from: 0.78, to: 0.82), level: 80, colors: false, repeats: n, bold: true)),
            ("reset", rest(0.02, 0.70), .reset(.init(slot: 0, from: 0.86, to: 0.02), colors: true, repeats: n, bold: true)),
            ("shake", rest(0.42, 0.70), .shake(repeats: n, bold: true)),
            ("done", rest(0.42, 0.70), .done(repeats: n, bold: true)),
            ("flip", rest(0.42, 0.70), .flip(repeats: n, bold: true)),
            ("orbit", rest(0.42, 0.70), .orbit(laps: n)),
        ]
    }

    @Test func everyClipEndsExactlyAtRest() {
        for n in IconClip.repeatRange {
            for (name, rest, clip) in clips(n) {
                var end = frame(clip, at: clip.duration, from: rest)
                // Renk geçişinin kalıcı ilerlemesi ayrıca tutulur; görsel katman duran halle birebir aynı olmalı.
                end.phase = rest.phase
                #expect(end == rest, "\(name) \(n)×")
                var late = frame(clip, at: clip.duration + 3, from: rest)
                late.phase = rest.phase
                #expect(late == rest, "\(name) \(n)×")
            }
        }
    }

    @Test func valueClipsStartFromTheOldValueWithNothingAdded() {
        for (name, rest, clip) in clips(2) where ["sweep", "warn", "critical", "full", "reset"].contains(name) {
            let start = frame(clip, at: 0, from: rest)
            #expect(start.look.firstNumber == IconLook.Number(), "\(name)")
            #expect(start.look.zoom == 1 && start.look.halo == nil, "\(name)")
            #expect(start.first != rest.first, "\(name): eski değerden başlamalı")
        }
    }

    @Test func theNumberGetsAStripRollsAndBounces() {
        let clip = IconClip.sweep([up], colors: true, repeats: 2, bold: true)
        let rest = rest(0.14, 0.70)
        // Şerit hareketin neredeyse tamamında görünür.
        let mid = frame(clip, at: 1.0, from: rest)
        #expect(mid.look.firstNumber.glow == .blue)
        #expect(mid.look.firstNumber.glowAlpha == 1)
        // Rakamlar eski tam sayıdan yenisine döner: 13 → 14, hiç geri gitmeden.
        var last = 13.0, rolling = 0
        for i in 0...Int(clip.duration * 30) {
            guard let roll = frame(clip, at: Double(i) / 30, from: rest).look.firstNumber.roll else { continue }
            #expect(roll >= last - 1e-9 && roll > 13 && roll < 14)
            last = roll
            rolling += 1
        }
        #expect(rolling >= 40)                      // en az 1,3 saniye döner: göz yakalayabilsin
        // Değişmeyen sayıya dokunulmaz.
        #expect(mid.look.secondNumber == IconLook.Number())
        // Yerine oturduktan sonra sayı ve halkalar zıplar.
        let scales = (0...Int(clip.duration * 30)).map { frame(clip, at: Double($0) / 30, from: rest).look }
        #expect((scales.map(\.firstNumber.scale).max() ?? 1) > 1.2)
        #expect((scales.map(\.zoom).max() ?? 1) > 1.1)
    }

    @Test func bouncesRepeatAsManyTimesAsAsked() {
        for n in IconClip.repeatRange {
            let clip = IconClip.sweep([up], colors: true, repeats: n, bold: true)
            let rest = rest(0.14, 0.70)
            var peaks = 0, rising = false, previous = 1.0
            for i in 0...Int(clip.duration * 60) {
                let s = frame(clip, at: Double(i) / 60, from: rest).look.firstNumber.scale
                if s > previous + 1e-9 { rising = true } else if s < previous - 1e-9, rising { peaks += 1; rising = false }
                previous = s
            }
            #expect(peaks == n)
        }
    }

    @Test func aOnePointChangeGetsTheSameShowAsABigOne() {
        // İnce vurgunun sorunu buydu: küçük değişimde hareket de küçüktü.
        let small = IconClip.sweep([up], colors: true, repeats: 2, bold: true)
        let big = IconClip.sweep([.init(slot: 0, from: 0.08, to: 0.47)], colors: true, repeats: 2, bold: true)
        #expect(small.duration == big.duration)
        #expect(small.frameCount(from: rest(0.14, 0.70)) >= 50)
        // Halka tam bir tur atan ışıkla baştan dolar: değer %14 olsa da ışık halkanın tamamını dolaşır.
        let angles = (0...Int(small.duration * 30)).compactMap { frame(small, at: Double($0) / 30, from: rest(0.14, 0.70)).look.first.orbit }
        #expect((angles.max() ?? 0) > 2 * Double.pi)
        let arcs = (0...Int(small.duration * 30)).compactMap { frame(small, at: Double($0) / 30, from: rest(0.14, 0.70)).look.first.arc }
        #expect((arcs.min() ?? 1) < 0.01 && (arcs.max() ?? 0) <= 0.14 + 1e-9)
    }

    @Test func stripColorFollowsTheMeaning() {
        func tint(_ clip: IconClip, _ rest: IconFrame) -> IconTint? { frame(clip, at: 1.0, from: rest).look.firstNumber.glow }
        #expect(tint(.sweep([up], colors: true, bold: true), rest(0.14, 0.70)) == .blue)
        #expect(tint(.sweep([.init(slot: 0, from: 0.30, to: 0.28)], colors: true, bold: true), rest(0.28, 0.70)) == .green)
        #expect(tint(.sweep([.init(slot: 0, from: 0.83, to: 0.85)], colors: true, bold: true), rest(0.85, 0.70)) == .amber)
        #expect(tint(.sweep([.init(slot: 0, from: 0.83, to: 0.85)], colors: false, bold: true), rest(0.85, 0.70, colors: false)) == .blue)
        #expect(tint(.threshold(.init(slot: 0, from: 0.93, to: 0.96), level: 95, colors: true, bold: true), rest(0.96, 0.70)) == .red)
        #expect(tint(.reset(.init(slot: 0, from: 0.86, to: 0.02), colors: true, bold: true), rest(0.02, 0.70)) == .green)
    }

    @Test func resetRollsTheDigitsDown() {
        let clip = IconClip.reset(.init(slot: 0, from: 0.86, to: 0.02), colors: true, bold: true)
        let rolls = (0...Int(clip.duration * 30)).compactMap { frame(clip, at: Double($0) / 30, from: rest(0.02, 0.70)).look.firstNumber.roll }
        #expect(rolls.first! > 80 && rolls.last! < 3)
        #expect(zip(rolls, rolls.dropFirst()).allSatisfy { $0 >= $1 })
    }

    @Test func doneShowsASolidDiscWithACheck() {
        for n in IconClip.repeatRange {
            let clip = IconClip.done(repeats: n, bold: true)
            let looks = (0...Int(clip.duration * 60)).map { frame(clip, at: Double($0) / 60, from: rest(0.42, 0.70)).look }
            #expect((looks.map(\.disc).max() ?? 0) > 1 && (looks.map(\.disc).max() ?? 9) <= 1.2)   // menü çubuğuna sığar
            // İşaret her gösterimde baştan çizilir.
            var draws = 0, previous = 0.0
            for look in looks {
                if look.check >= 0.999, previous < 0.999 { draws += 1 }
                previous = look.check
            }
            #expect(draws == n)
        }
    }

    @Test func durationsAreLongEnoughToSeeAndBounded() {
        for (name, _, clip) in clips(2) where name != "orbit" {
            #expect(clip.duration >= 2 && clip.duration <= 5.6, "\(name): \(clip.duration)")
        }
        for (name, rest, clip) in clips(3) {
            #expect(clip.frameCount(from: rest) <= 110, "\(name)")
        }
    }

    @Test func nothingIsDrawnOutsideTheMenuBar() {
        // Büyüyen halka (zıplama × kalınlaşma) 22 puntoluk çubuğa sığmalı: yarıçap 9, çubuğun yarısı 11.
        for n in IconClip.repeatRange {
            for (name, rest, clip) in clips(n) {
                for i in 0...Int(clip.duration * 30) {
                    let look = frame(clip, at: Double(i) / 30, from: rest).look
                    let swell = max(look.first.swell, look.second.swell)
                    #expect((9 + 1.2 * (swell - 1)) * look.zoom <= 11, "\(name)")
                    #expect(abs(look.shift) <= 2, "\(name)")
                }
            }
        }
    }

    @Test func eventsUseTheBoldClipsWhenAsked() {
        var options = IconEvents.Options()
        let events: [IconEvents.Event] = [.moved(up)]
        let subtle = IconEvents.clip(for: events, options: options)
        options.bold = true
        let bold = IconEvents.clip(for: events, options: options)
        #expect(subtle?.kind == .sweep && bold?.kind == .sweep)
        #expect((bold?.duration ?? 0) > (subtle?.duration ?? 9))
    }

    @Test func labelKeepsItsWidthWhileANumberAnimates() {
        let clip = IconClip.sweep([up, week], colors: true, repeats: 2, bold: true)
        let rest = rest(0.14, 0.71)
        func width(_ f: IconFrame) -> CGFloat {
            RingImage.label(outer: f.first, inner: f.second, style: .color(phase: f.phase, dark: true), look: f.look).size.width
        }
        let still = width(rest)
        for i in 0...Int(clip.duration * 15) {
            #expect(width(frame(clip, at: Double(i) / 15, from: rest)) == still)
        }
        // Tek renk görünümde de aynı genişlik (animasyon katmanı yok sayılır).
        var busy = rest
        busy.look.firstNumber = IconLook.Number(glow: .blue, glowAlpha: 1, scale: 1.2, roll: 13.5)
        #expect(RingImage.label(outer: busy.first, inner: busy.second, style: .template, look: busy.look).size.width == still)
    }

    @Test func numbersBelongToTheRightLimit() {
        #expect(MenuBarLabel.Content.both.slots(single: false) == [0, 1])
        #expect(MenuBarLabel.Content.both.slots(single: true) == [0])
        #expect(MenuBarLabel.Content.first.slots(single: false) == [0])
        #expect(MenuBarLabel.Content.second.slots(single: false) == [1])
        #expect(MenuBarLabel.Content.second.slots(single: true) == [0])
        #expect(MenuBarLabel.Content.rings.slots(single: false).isEmpty)
        for content in MenuBarLabel.Content.allCases {
            for single in [false, true] {
                #expect(content.slots(single: single).count == content.numbers(first: 0.1, second: 0.2, single: single).count)
            }
        }
    }

    @Test func workingLightRunsOneLapThenWaits() {
        #expect(MenuBarAnimator.workOrbit(at: 0) == 0)
        let lap = (1..<10).map { MenuBarAnimator.workOrbit(at: Double($0) / 10 * MenuBarAnimator.workLap) ?? -1 }
        #expect(zip(lap, lap.dropFirst()).allSatisfy { $0 < $1 } && lap.last! < 2 * Double.pi)
        #expect(MenuBarAnimator.workOrbit(at: MenuBarAnimator.workLap + 0.01) == nil)
        #expect(MenuBarAnimator.workOrbit(at: MenuBarAnimator.workEvery - 0.5) == nil)
        #expect(MenuBarAnimator.workOrbit(at: MenuBarAnimator.workEvery + 0.5) != nil)
        // Işığın açık olduğu süre toplamın küçük bir parçası: sürekli dönen ışık işlemcinin üçte birini harcardı.
        #expect(MenuBarAnimator.workLap / MenuBarAnimator.workEvery <= 0.1)
    }
}

/// Kareler ekrana nasıl ulaşıyor: her değişen kare SwiftUI üzerinden yayınlanır. 1.25–1.27'de kareler düğmeye
/// doğrudan yazılıyordu ve birden çok ekranda SwiftUI bunları 20 ms içinde eski görüntüyle eziyordu.
@MainActor @Suite struct FramePublishingTests {
    private final class Clock { var t: TimeInterval = 1_000 }

    @Test func everyChangedFrameIsPublished() {
        let clock = Clock()
        let a = MenuBarAnimator(observing: false)
        a.allowed = { true }
        a.clock = { clock.t }
        a.attach(rest: IconFrame(first: 0.14, second: 0.70))
        let clip = IconClip.sweep([.init(slot: 0, from: 0.13, to: 0.14)], colors: true, repeats: 2, bold: true)
        let before = a.tick
        a.play(clip)
        var changed = 0, previous = a.current()
        for _ in 0..<Int(clip.duration * 15) {
            clock.t += 1.0 / 15
            let ticked = a.tick
            a.step()
            let now = a.current()
            if now != previous {
                changed += 1
                #expect(a.tick != ticked)           // değişen kare yayınlandı
            } else {
                #expect(a.tick == ticked)           // değişmeyen kare yayınlanmadı (bekleme anları bedava)
            }
            previous = now
        }
        #expect(changed >= 50)
        #expect(a.tick != before)
    }
}
