// Frame governor: an even rhythm matters more than a high one.
//
// The native version of src/pacer.js. A frame that sometimes makes the next display refresh
// and sometimes misses it is shown for uneven lengths of time, and everything that moves
// goes fast-slow-fast-slow. So the renderer draws on every k-th refresh at some internal
// resolution and rests on the best combination that holds. The web version had to guess
// from requestAnimationFrame timestamps; natively Metal reports the GPU time of every frame
// and the display link reports the refresh period, so this governor also knows *why* a
// level does not hold, and can predict whether a better one would.
//
// This is a pure state machine: no clocks, no threads. The app feeds it one call per drawn
// frame and applies the level it returns.
//
// THE LADDER (as in pacer.js). For a refresh period P, the first divisor k0 is the smallest
// that keeps frames at least 11 ms apart (a 120 Hz display is driven at 60 fps, 144 Hz at
// 72). Then, best first: (k0, 100 %), (k0, 85 %), (k0+1, 100 %), (k0+1, 85 %), … ending with
// the first divisor whose frame period is 25 ms or more. At 60 Hz: 60 fps full, 60 fps at
// 85 %, 30 fps full, 30 fps at 85 %. At 120 Hz: 60, 60 at 85 %, 40, 40 at 85 %.
// If the refresh period changes by more than 12 % (the window moved to another display)
// the ladder is rebuilt and the governor starts again from the top.
//
// WINDOWS. Frames are judged in windows of at least 1.2 s and at least 12 frames. For each
// window: the share of late frames, and the median and 85th percentile of the GPU time,
// compared with the level's frame budget = P · k.
//
// STEPPING DOWN (the frame cannot be held):
//  · at once, if more than 35 % of the window's frames were late, or the median GPU time
//    is over the whole budget;
//  · after two windows in a row with more than 20 % late frames, or with the 85th
//    percentile GPU time over 80 % of the budget.
// It goes down to the first level below whose predicted GPU time (see below) fits within
// 80 % of that level's budget, or to the bottom if none does. With no GPU cause (lateness
// only), that is simply the next level down.
//
// STEPPING UP (one level at a time) needs all of:
//  · clean running at the current level for `climbWait` (30 s at first): every window in
//    that stretch with at most 10 % late frames and no strike, and at most 5 % late on average;
//  · in every one of those windows, the GPU time predicts the level above fits: its 85th
//    percentile, rescaled to the candidate (GPU time ∝ scale²; the budget ∝ divisor),
//    is at most 70 % of the candidate's budget. The gap between this 70 % and the 80 % that
//    makes a level fail is the hysteresis: a level reached by climbing is expected to hold
//    with margin, so the governor never flips between two neighbours.
// If a climb fails (the governor steps down again within 20 s of it), the wait before the
// next climb doubles: 30 s, 1 min, 2 min, … up to 10 min. A level reached by climbing that
// has held for 60 s resets the wait to 30 s.
//
// QUIET PERIODS. Nothing is judged for 1.5 s after every change of level (switching itself
// stalls a few frames: new render targets), after reset() (resize, hidden window), and after
// the first frame ever.
//
// NOT OURS TO FIX. If the bottom of the ladder still misses more than 20 % of its frames
// while the GPU time says the frame fits easily, the lateness comes from elsewhere (the
// CPU starved by other processes, the window server). Stepping down only loses frames there,
// so after four such windows in a row it goes back to the top and stops adapting for twice
// the current climb wait (which then doubles), as pacer.js does. When the GPU *is* the
// cause, the bottom is simply the best there is and it stays there.
//
// NO GPU TIME. Frames reported with a GPU time that is not a positive finite number count for
// lateness only. A window with GPU times for fewer than half its frames is judged by
// lateness alone, and then climbing needs no prediction (as in pacer.js).
import Foundation

public struct FrameGovernor {
    public struct Level: Equatable, CustomStringConvertible {
        public var divisor: Int      // draw on every divisor-th refresh (1 = every refresh)
        public var scale: Double     // internal resolution relative to the display's (1 or less)
        public init(divisor: Int, scale: Double) { self.divisor = divisor; self.scale = scale }
        public static let full = Level(divisor: 1, scale: 1)
        public var description: String { "÷\(divisor) @\(Int((scale * 100).rounded()))%" }
    }

    /// What the last judged window measured (for the HUD and for tests).
    public struct WindowStats: Equatable {
        public var frames: Int
        public var lateShare: Double
        public var gpuMedian: Double?   // s; nil when the window had too few GPU times
        public var gpu85: Double?       // s
        public var budget: Double       // s, refresh period × divisor
    }

    // the rules (see the top of the file)
    public static let minPeriod = 0.011          // s: never draw faster than ~90 fps
    public static let slowEnough = 0.025         // s: the ladder ends with the first frame period this long
    public static let lowScale = 0.85
    public static let window = 1.2               // s of frames per judgement…
    public static let windowFrames = 12          // …and at least this many
    public static let missed = 0.20              // late share that counts as a strike…
    public static let missedNow = 0.35           // …and the share that steps down at once
    public static let cleanWindow = 0.10         // most late frames in a window of a clean stretch
    public static let clean = 0.05               // most late frames on average over the clean stretch
    public static let downLoad = 0.80            // 85th pct GPU time over this share of the budget: a strike
    public static let overrun = 1.00             // median GPU time over this share of the budget: down at once
    public static let upLoad = 0.70              // predicted 85th pct GPU time must be within this to climb
    public static let settle = 1.5               // s of quiet after a change of level, a reset, the first frame
    public static let climbAfter = 30.0          // s of clean running before a climb; doubles after a failed one…
    public static let climbMax = 600.0           // …up to this
    public static let failedClimb = 20.0         // s: a step down this soon after a climb means the climb failed
    public static let heldClimb = 60.0           // s: a climbed level that held this long resets the climb wait
    public static let futileWindows = 4          // windows at the bottom, late without GPU cause, before giving up
    public static let periodChange = 0.12        // relative change of the refresh period that rebuilds the ladder
    static let recentFrames = 120                // frames behind `lateShare`

    public private(set) var level: Level
    /// When false: always Level(divisor: 1, scale: 1). Changing it changes `level` at once.
    public var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            index = 0
            level = enabled ? ladder[0] : .full
            quietUntil = nil               // judge only after a quiet period from the next frame
            clearWindow(); strikes = 0; cleanSince = nil; futile = 0; climbedAt = nil
        }
    }

    /// The levels for the current refresh period, best first, and the one in use.
    public private(set) var ladder: [Level]
    public private(set) var index: Int = 0
    /// The refresh period the ladder was built for (s).
    public private(set) var refreshPeriod: Double
    /// s of clean running needed before the next climb.
    public private(set) var climbWait: Double = FrameGovernor.climbAfter
    /// The last judged window.
    public private(set) var lastWindow: WindowStats?

    // the current window
    var gpu: [Double] = []
    var frames = 0, lateFrames = 0
    var windowStart = 0.0
    // judging state
    var quietUntil: Double? = nil          // nil until the first frame
    var pauseUntil = -Double.infinity
    var strikes = 0
    var cleanSince: Double? = nil, cleanLateSum = 0.0, cleanWindows = 0
    var climbedAt: Double? = nil
    var futile = 0
    // for the HUD
    var recent: [Bool] = []
    var recentNext = 0

    public init(enabled: Bool = true) {
        self.enabled = enabled
        refreshPeriod = 1.0 / 60
        ladder = FrameGovernor.ladder(refreshPeriod: 1.0 / 60)
        level = enabled ? ladder[0] : .full
    }

    /// The ladder for a refresh period (s), best first.
    public static func ladder(refreshPeriod p: Double) -> [Level] {
        let k0 = max(1, Int((minPeriod / p - 0.05).rounded(.up)))
        var levels: [Level] = []
        var k = k0
        while k == k0 || Double(k - 1) * p < slowEnough {
            levels.append(Level(divisor: k, scale: 1))
            levels.append(Level(divisor: k, scale: lowScale))
            k += 1
        }
        return levels
    }

    /// Share of recently drawn frames that were late (the last 120, quiet periods included).
    public var lateShare: Double {
        recent.isEmpty ? 0 : Double(recent.lazy.filter { $0 }.count) / Double(recent.count)
    }

    /// Feed one drawn frame: its GPU time (s), the display refresh period (s), and whether it
    /// was presented late (missed its refresh). Returns the new level when it changed.
    public mutating func record(gpuTime: Double, refreshPeriod period: Double, late: Bool, now: Double) -> Level? {
        let before = level
        if recent.count < FrameGovernor.recentFrames { recent.append(late) } else { recent[recentNext] = late }
        recentNext = (recentNext + 1) % FrameGovernor.recentFrames

        if period.isFinite, period > 0 {
            let p = min(0.05, max(0.002, period))
            if abs(p - refreshPeriod) / refreshPeriod > FrameGovernor.periodChange {
                refreshPeriod = p
                ladder = FrameGovernor.ladder(refreshPeriod: p)
                index = 0
                if enabled { level = ladder[0] }
                hold(now: now, seconds: FrameGovernor.settle)
            }
        }
        if quietUntil == nil { hold(now: now, seconds: FrameGovernor.settle) }
        guard enabled, now >= quietUntil! else { return level != before ? level : nil }

        frames += 1
        if late { lateFrames += 1 }
        if gpuTime.isFinite, gpuTime > 0 { gpu.append(gpuTime) }
        if now - windowStart >= FrameGovernor.window, frames >= FrameGovernor.windowFrames { judge(now: now) }
        return level != before ? level : nil
    }

    /// The window/drawable changed size, or we were hidden: forget the measurements, keep the
    /// level, wait a moment before judging again.
    public mutating func reset(now: Double) {
        recent.removeAll(keepingCapacity: true); recentNext = 0
        futile = 0
        hold(now: now, seconds: FrameGovernor.settle)
    }

    /// Judge nothing until `now + seconds` (never shortens a quiet period already running).
    /// E.g. a longer hold right after loading, when the first seconds run slow at any level.
    public mutating func hold(now: Double, seconds: Double) {
        quietUntil = max(quietUntil ?? -Double.infinity, now + seconds)
        clearWindow()
        windowStart = quietUntil!
        strikes = 0
        cleanSince = nil
    }

    mutating func clearWindow() { gpu.removeAll(keepingCapacity: true); frames = 0; lateFrames = 0 }

    static func quantile(_ sorted: [Double], _ q: Double) -> Double {
        sorted[min(sorted.count - 1, Int(q * Double(sorted.count)))]
    }

    /// The 85th percentile GPU time measured at the current level, rescaled to level `i`.
    func predictedGPU(_ g85: Double, at i: Int) -> Double {
        let s = ladder[i].scale / ladder[index].scale
        return g85 * s * s
    }
    func budget(_ i: Int) -> Double { refreshPeriod * Double(ladder[i].divisor) }

    mutating func judge(now: Double) {
        let n = frames
        let late = Double(lateFrames) / Double(n)
        let sorted = gpu.sorted()
        let hasGPU = sorted.count * 2 >= n
        let g50 = hasGPU ? FrameGovernor.quantile(sorted, 0.5) : nil
        let g85 = hasGPU ? FrameGovernor.quantile(sorted, 0.85) : nil
        let budget = self.budget(index)
        lastWindow = WindowStats(frames: n, lateShare: late, gpuMedian: g50, gpu85: g85, budget: budget)
        let windowBegan = windowStart
        clearWindow(); windowStart = now
        if now < pauseUntil { return }

        let last = ladder.count - 1
        let heavy = g85.map { $0 > FrameGovernor.downLoad * budget } ?? false
        let overrun = g50.map { $0 > FrameGovernor.overrun * budget } ?? false

        // the bottom of the ladder and still late, with the GPU well within its budget:
        // this is not ours to fix
        futile = index == last && late > FrameGovernor.missed && !heavy ? futile + 1 : 0
        if futile >= FrameGovernor.futileWindows {
            futile = 0
            pauseUntil = now + 2 * climbWait
            climbWait = min(climbWait * 2, FrameGovernor.climbMax)
            climbedAt = nil
            go(0, now: now)
            return
        }

        // a GPU near its budget is a warning only when frames are in fact being missed: the
        // presentation times are measured, and a full GPU that keeps every refresh is fine
        let strike = late > FrameGovernor.missed || (heavy && late > FrameGovernor.clean)
        strikes = strike ? strikes + 1 : 0
        if (late > FrameGovernor.missedNow || overrun || strikes >= 2) && index < last {
            // straight back down after a climb: wait twice as long before the next one
            if let c = climbedAt, now - c < FrameGovernor.failedClimb {
                climbWait = min(climbWait * 2, FrameGovernor.climbMax)
            }
            climbedAt = nil
            var target = index + 1
            if let g = g85 {
                while target < last && predictedGPU(g, at: target) > FrameGovernor.downLoad * self.budget(target) { target += 1 }
            }
            go(target, now: now)
            return
        }

        // a level reached by climbing has held for a good while: the next climb need not wait long
        if let c = climbedAt, now - c >= FrameGovernor.heldClimb {
            climbedAt = nil
            climbWait = FrameGovernor.climbAfter
        }

        // clean running below the top, with the level above predicted to fit: count toward a climb
        let fits = index > 0 && (g85.map { predictedGPU($0, at: index - 1) <= FrameGovernor.upLoad * self.budget(index - 1) } ?? true)
        if late > FrameGovernor.cleanWindow || strike || !fits { cleanSince = nil; return }
        if cleanSince == nil { cleanSince = windowBegan; cleanLateSum = 0; cleanWindows = 0 }
        cleanLateSum += late; cleanWindows += 1
        if now - cleanSince! >= climbWait {
            if cleanLateSum / Double(cleanWindows) <= FrameGovernor.clean {
                climbedAt = now
                go(index - 1, now: now)
            } else {
                cleanSince = nil
            }
        }
    }

    mutating func go(_ i: Int, now: Double) {
        let i = min(ladder.count - 1, max(0, i))
        guard i != index else { return }
        index = i
        level = enabled ? ladder[i] : .full
        hold(now: now, seconds: FrameGovernor.settle)
    }
}
