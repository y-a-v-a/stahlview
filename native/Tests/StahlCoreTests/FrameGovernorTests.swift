import XCTest
@testable import StahlCore

/// A simulated display and GPU. Each drawn frame costs `cost(now)` seconds of GPU time at full
/// resolution, times scale² (± 5 % noise); the frame occupies max(divisor, ⌈gpu / P⌉) refreshes
/// and is late if that is more than the divisor. `extraLate(level)` adds lateness that is not the
/// GPU's (a starved CPU): with that probability a frame slips by one refresh.
private struct Sim {
    typealias Level = FrameGovernor.Level
    var gov: FrameGovernor
    var period: Double
    var now = 0.0
    var rng = LCG(seed: 7)
    var changes: [(t: Double, level: Level)] = []

    init(period: Double = 1.0 / 60, enabled: Bool = true) {
        self.period = period
        gov = FrameGovernor(enabled: enabled)
    }

    mutating func run(for seconds: Double, gpuTime: Bool = true,
                      cost: (Double) -> Double, extraLate: (Level) -> Double = { _ in 0 }) {
        let end = now + seconds
        while now < end {
            let l = gov.level
            let gpu = cost(now) * l.scale * l.scale * (1 + 0.1 * (rng.next() - 0.5))
            var refreshes = max(l.divisor, Int((gpu / period - 1e-9).rounded(.up)))
            if rng.next() < extraLate(l) { refreshes += 1 }
            let late = refreshes > l.divisor
            now += Double(refreshes) * period
            if let changed = gov.record(gpuTime: gpuTime ? gpu : 0, refreshPeriod: period, late: late, now: now) {
                XCTAssertEqual(changed, gov.level)
                changes.append((now, changed))
            }
        }
    }
    func changes(after t: Double) -> [(t: Double, level: Level)] { changes.filter { $0.t > t } }
}

final class FrameGovernorTests: XCTestCase {
    typealias Level = FrameGovernor.Level
    let P = 1.0 / 60

    func testLaddersAsPacerJS() {
        func L(_ k: Int, _ s: Double) -> Level { Level(divisor: k, scale: s) }
        XCTAssertEqual(FrameGovernor.ladder(refreshPeriod: 1.0 / 60), [L(1, 1), L(1, 0.85), L(2, 1), L(2, 0.85)])
        XCTAssertEqual(FrameGovernor.ladder(refreshPeriod: 1.0 / 70), [L(1, 1), L(1, 0.85), L(2, 1), L(2, 0.85)])
        XCTAssertEqual(FrameGovernor.ladder(refreshPeriod: 1.0 / 120), [L(2, 1), L(2, 0.85), L(3, 1), L(3, 0.85)])
        XCTAssertEqual(FrameGovernor.ladder(refreshPeriod: 1.0 / 144),
                       [L(2, 1), L(2, 0.85), L(3, 1), L(3, 0.85), L(4, 1), L(4, 0.85)])
        XCTAssertEqual(FrameGovernor.ladder(refreshPeriod: 1.0 / 30), [L(1, 1), L(1, 0.85)])
        let g = FrameGovernor()
        XCTAssertEqual(g.level, .full)
        XCTAssertEqual(g.ladder.count, 4)
    }

    func testLightSceneStaysFull() {
        var s = Sim()
        s.run(for: 300) { _ in 0.4 * self.P }
        XCTAssertTrue(s.changes.isEmpty)
        XCTAssertEqual(s.gov.level, .full)
        XCTAssertEqual(s.gov.lateShare, 0)
        XCTAssertEqual(s.gov.lastWindow!.lateShare, 0)
        XCTAssertEqual(s.gov.lastWindow!.budget, P, accuracy: 1e-12)
    }

    /// 1.3× the budget at full: 85 % resolution would still need 94 % of it, so the first
    /// level that holds is every 2nd refresh at full resolution (65 % of its budget).
    func testHeavySceneSettlesQuicklyAndNeverOscillates() {
        var s = Sim()
        s.run(for: 300) { _ in 1.3 * self.P }
        XCTAssertEqual(s.changes.count, 1, "\(s.changes)")
        XCTAssertEqual(s.gov.level, Level(divisor: 2, scale: 1))
        XCTAssertLessThan(s.changes[0].t, 4)
        XCTAssertEqual(s.gov.lastWindow!.lateShare, 0)
        // the step up it does not take: 85 % at every refresh would need ~94 % of the budget
        XCTAssertGreaterThan(s.gov.lastWindow!.gpu85! * 0.85 * 0.85, FrameGovernor.upLoad * P)
    }

    /// Just over the budget at full: only resolution is given up, and it stays there.
    func testSceneJustOverBudgetGivesUpOnlyResolution() {
        var s = Sim()
        s.run(for: 300) { _ in 1.0 * self.P }
        XCTAssertEqual(s.gov.level, Level(divisor: 1, scale: 0.85))
        XCTAssertEqual(s.changes.count, 1, "\(s.changes)")
    }

    /// A scene that settles one rung lower when it is just over the threshold at 85 %.
    func testSceneNearThresholdSettlesWithoutFlipping() {
        for load in [0.75, 0.8, 0.85, 0.9, 1.1, 1.15, 1.2, 1.5, 1.6, 1.8, 2.2] {
            var s = Sim()
            s.run(for: 300) { _ in load * self.P }
            XCTAssertLessThanOrEqual(s.changes.count, 2, "load \(load): \(s.changes)")
            XCTAssertTrue(s.changes(after: 10).isEmpty, "load \(load) still changing: \(s.changes)")
            // whatever it rests on holds: no late frames, GPU within its budget (a GPU that is
            // nearly full but misses no refresh is left alone)
            XCTAssertEqual(s.gov.lastWindow!.lateShare, 0, "load \(load)")
            if s.gov.index < s.gov.ladder.count - 1 {
                XCTAssertLessThanOrEqual(s.gov.lastWindow!.gpu85!, FrameGovernor.overrun * s.gov.lastWindow!.budget)
            }
        }
    }

    func testLoadThatDisappearsClimbsBackToFull() {
        var s = Sim()
        s.run(for: 60) { _ in 1.3 * self.P }
        XCTAssertEqual(s.gov.level, Level(divisor: 2, scale: 1))
        s.run(for: 240) { _ in 0.3 * self.P }
        guard let back = s.changes(after: 60).first(where: { $0.level == .full }) else {
            return XCTFail("never back at full: \(s.changes)")
        }
        let after = back.t - 60
        XCTAssertGreaterThanOrEqual(after, 35, "\(s.changes)")
        XCTAssertLessThanOrEqual(after, 70, "\(s.changes)")
        // one level at a time: 2 → (1, 85 %) → full, and it stays there
        XCTAssertEqual(s.changes(after: 60).map(\.level), [Level(divisor: 1, scale: 0.85), .full])
        XCTAssertEqual(s.gov.level, .full)
    }

    func testHopelessSceneEndsOnTheBottomAndStays() {
        var s = Sim()
        s.run(for: 300) { _ in 5 * self.P }
        XCTAssertEqual(s.gov.level, Level(divisor: 2, scale: 0.85))
        XCTAssertEqual(s.gov.index, s.gov.ladder.count - 1)
        // straight there in one step: nothing above was predicted to fit
        XCTAssertEqual(s.changes.count, 1, "\(s.changes)")
        XCTAssertLessThan(s.changes[0].t, 4)
        // the frames are late, but the GPU is the cause: no giving up and going back to the top
        XCTAssertGreaterThan(s.gov.lastWindow!.lateShare, 0.9)
    }

    func testDisabledIsAlwaysFull() {
        var s = Sim(period: 1.0 / 120, enabled: false)
        s.run(for: 120) { _ in 5 * self.P }
        XCTAssertTrue(s.changes.isEmpty)
        XCTAssertEqual(s.gov.level, .full)
        // the ladder followed the display regardless
        XCTAssertEqual(s.gov.ladder.first, Level(divisor: 2, scale: 1))
        // switching on starts at the top of the ladder and then adapts
        s.gov.enabled = true
        XCTAssertEqual(s.gov.level, Level(divisor: 2, scale: 1))
        s.run(for: 30) { _ in 5 * self.P }
        XCTAssertEqual(s.gov.level, Level(divisor: 3, scale: 0.85))
        // and switching off is immediate
        s.gov.enabled = false
        XCTAssertEqual(s.gov.level, .full)
        let n = s.changes.count
        s.run(for: 30) { _ in 5 * self.P }
        XCTAssertEqual(s.changes.count, n)
    }

    func testQuietPeriodsSuppressJudging() {
        // from the first frame: nothing before 1.5 s + one window
        var a = Sim()
        a.run(for: 10) { _ in 3 * self.P }
        XCTAssertGreaterThanOrEqual(a.changes[0].t, FrameGovernor.settle + FrameGovernor.window)

        // after reset(): settled and light, then reset, then heavy at once
        var s = Sim()
        s.run(for: 20) { _ in 0.3 * self.P }
        XCTAssertTrue(s.changes.isEmpty)
        let t0 = s.now
        s.gov.reset(now: t0)
        s.run(for: 1.45) { _ in 3 * self.P }
        XCTAssertTrue(s.changes.isEmpty, "judged during the quiet period: \(s.changes)")
        s.run(for: 5) { _ in 3 * self.P }
        XCTAssertEqual(s.changes.count, 1)
        XCTAssertGreaterThanOrEqual(s.changes[0].t, t0 + FrameGovernor.settle + FrameGovernor.window)
        XCTAssertLessThan(s.changes[0].t, t0 + FrameGovernor.settle + FrameGovernor.window + 0.1)
        // reset keeps the level
        let level = s.gov.level
        s.gov.reset(now: s.now)
        XCTAssertEqual(s.gov.level, level)

        // and after every change of level: the step after the first is no sooner than 1.5 s + a window
        var c = Sim()
        c.run(for: 20) { _ in 0.95 * self.P } extraLate: { l in l.divisor == 1 ? 0.5 : 0 }
        XCTAssertGreaterThanOrEqual(c.changes.count, 2)
        for (a, b) in zip(c.changes, c.changes.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b.t - a.t, FrameGovernor.settle + FrameGovernor.window - 1e-9)
        }
    }

    func testRestartFromAHiddenWindowDoesNotPunishTheGap() {
        // a long gap between frames (hidden) followed by reset(): no judgement over the gap
        var s = Sim()
        s.run(for: 10) { _ in 0.3 * self.P }
        s.now += 30
        s.gov.reset(now: s.now)
        s.run(for: 60) { _ in 0.3 * self.P }
        XCTAssertTrue(s.changes.isEmpty)
    }

    /// The CPU, not the GPU, misses refreshes at every refresh; every 2nd holds. The GPU time says
    /// the level above fits, so climbs are tried — and when they fail, the waits double up to 10 min.
    func testFailedClimbsWaitTwiceAsLong() {
        var s = Sim()
        s.run(for: 3600) { _ in 0.3 * self.P } extraLate: { l in l.divisor == 1 ? 0.3 : 0 }
        let climbs = s.changes.enumerated().filter { i, c in
            i > 0 && s.gov.ladder.firstIndex(of: c.level)! < s.gov.ladder.firstIndex(of: s.changes[i - 1].level)!
        }.map { $0.element }
        let landings = s.changes.filter { $0.level == Level(divisor: 2, scale: 1) }
        XCTAssertGreaterThanOrEqual(climbs.count, 5)
        // the time spent resting at every 2nd refresh before each climb
        var waits: [Double] = []
        for c in climbs {
            if let l = landings.last(where: { $0.t < c.t }) { waits.append(c.t - l.t) }
        }
        let expected = [30.0, 60, 120, 240, 480, 600, 600]
        for (w, e) in zip(waits, expected) {
            XCTAssertGreaterThanOrEqual(w, e, "\(waits)")
            XCTAssertLessThanOrEqual(w, e + FrameGovernor.settle + 2 * FrameGovernor.window + 0.1, "\(waits)")
        }
        XCTAssertEqual(s.gov.climbWait, FrameGovernor.climbMax)
        // most of the hour was spent at the level that holds
        XCTAssertEqual(s.gov.level, Level(divisor: 2, scale: 1))
    }

    /// A climb that holds resets the wait: after a failed try (wait 60 s), a later successful
    /// climb that holds for 60 s brings the next wait back to 30 s.
    func testHeldClimbResetsTheWait() {
        var s = Sim()
        // the CPU is busy for 100 s: down to every 2nd refresh, and the first climb (~40 s) fails
        s.run(for: 100) { _ in 0.3 * self.P } extraLate: { l in l.divisor == 1 ? 0.3 : 0 }
        XCTAssertEqual(s.gov.climbWait, 60)
        XCTAssertEqual(s.gov.level, Level(divisor: 2, scale: 1))
        // then it is not: climbs back, and once a climbed level has held 60 s the wait is 30 s again
        s.run(for: 200) { _ in 0.3 * self.P }
        XCTAssertEqual(s.gov.level, .full)
        XCTAssertEqual(s.gov.climbWait, FrameGovernor.climbAfter)
    }

    /// Late at every level although the GPU has time to spare: not the renderer's to fix.
    /// Back to the top, and no adapting for twice the climb wait.
    func testLatenessThatIsNotOursGoesBackToTheTopAndPauses() {
        var s = Sim()
        s.run(for: 30) { _ in 0.3 * self.P } extraLate: { _ in 0.3 }
        let backToTop = s.changes.filter { $0.level == .full }
        XCTAssertEqual(backToTop.count, 1, "\(s.changes)")
        XCTAssertEqual(s.changes.dropLast().last?.level, Level(divisor: 2, scale: 0.85)) // it had reached the bottom
        let t = backToTop[0].t
        XCTAssertEqual(s.gov.climbWait, 60)
        // paused for 2 × 30 s: nothing changes, however late
        s.run(for: t + 59.5 - s.now) { _ in 0.3 * self.P } extraLate: { _ in 0.3 }
        XCTAssertTrue(s.changes(after: t).isEmpty, "adapted during the pause: \(s.changes)")
        XCTAssertEqual(s.gov.level, .full)
        XCTAssertEqual(s.gov.lateShare, 0.3, accuracy: 0.15)
        // after the pause it adapts again (and the next pause will be 2 × 60 s)
        s.run(for: 30) { _ in 0.3 * self.P } extraLate: { _ in 0.3 }
        XCTAssertFalse(s.changes(after: t).isEmpty)
    }

    func testRefreshPeriodChangeRebuildsTheLadder() {
        var s = Sim()
        s.run(for: 20) { _ in 1.3 * self.P }
        XCTAssertEqual(s.gov.level, Level(divisor: 2, scale: 1))
        s.period = 1.0 / 120 // moved to a 120 Hz display
        s.run(for: 0.1) { _ in 1.3 * self.P }
        XCTAssertEqual(s.changes.last?.level, Level(divisor: 2, scale: 1)) // top of the 120 Hz ladder…
        XCTAssertEqual(s.gov.ladder, FrameGovernor.ladder(refreshPeriod: 1.0 / 120))
        XCTAssertEqual(s.gov.index, 0)
        // …where 1.3/60 s needs 130 % of a ÷2 budget, 94 % at 85 %, 87 % of a ÷3 budget, and 63 % at
        // ÷3 and 85 %: the first that fits
        s.run(for: 30) { _ in 1.3 * self.P }
        XCTAssertEqual(s.gov.level, Level(divisor: 3, scale: 0.85))
        // small jitter in the reported period does not rebuild anything
        var j = Sim()
        j.run(for: 5) { _ in 0.3 * self.P }
        j.period = 1.0 / 59.94
        j.run(for: 60) { _ in 0.3 * self.P }
        XCTAssertTrue(j.changes.isEmpty)
    }

    func testWithoutGPUTimesItGoesByLatenessAlone() {
        var s = Sim()
        s.run(for: 60, gpuTime: false) { _ in 0.3 * self.P }
        XCTAssertTrue(s.changes.isEmpty)
        XCTAssertNil(s.gov.lastWindow!.gpu85)
        // GPU-bound and late (1.5× at full, 1.08× at 85 %), but the governor cannot see the GPU:
        // one level at a time, by the late frames
        s.run(for: 30, gpuTime: false) { _ in 1.5 * self.P }
        XCTAssertEqual(s.changes.map(\.level), [Level(divisor: 1, scale: 0.85), Level(divisor: 2, scale: 1)])
        XCTAssertEqual(s.gov.lastWindow!.lateShare, 0)
    }

    func testLateShareCountsRecentFrames() {
        var g = FrameGovernor()
        for i in 0..<240 { _ = g.record(gpuTime: 0.005, refreshPeriod: P, late: i % 4 == 0 && i >= 120, now: Double(i) * P) }
        XCTAssertEqual(g.lateShare, 0.25, accuracy: 1e-12)
        g.reset(now: 4)
        XCTAssertEqual(g.lateShare, 0)
    }

    func testDeterministic() {
        func run() -> [Double] {
            var s = Sim()
            s.run(for: 120) { t in t < 40 ? 1.3 * self.P : 0.4 * self.P }
            return s.changes.map(\.t)
        }
        XCTAssertEqual(run(), run())
    }
}
