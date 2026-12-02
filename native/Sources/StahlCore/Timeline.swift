// t ∈ [0,1] → sun elevation → sun/moon/planet directions, sky colors, clock.
import Foundation
import simd

private let D2R = Double.pi / 180
private typealias TL = CONFIG.timeline
private let sinPhi = sin(TL.latitude * D2R), cosPhi = cos(TL.latitude * D2R)

public func sunElevation(at t: Double) -> Double {
    let k = TL.keys
    for i in 1..<k.count where t <= k[i].t {
        let f = (t - k[i - 1].t) / (k[i].t - k[i - 1].t)
        return k[i - 1].el + (k[i].el - k[i - 1].el) * f
    }
    return k[k.count - 1].el
}

/// Afternoon hour angle (deg) at which a body of declination `decl` reaches elevation `el`.
public func hourAngle(forElevation el: Double, declination decl: Double = CONFIG.timeline.declination) -> Double {
    let d = decl * D2R
    let c = (sin(el * D2R) - sinPhi * sin(d)) / (cosPhi * cos(d))
    return acos(max(-1, min(1, c))) / D2R
}

/// Direction of a body (scene frame: x east, y up, z south) from its hour angle and declination (deg).
public func direction(hourAngle H: Double, declination decl: Double) -> SIMD3<Double> {
    let h = H * D2R, d = decl * D2R
    let sinAlt = sinPhi * sin(d) + cosPhi * cos(d) * cos(h)
    let alt = asin(sinAlt)
    let A = atan2(sin(h), cos(h) * sinPhi - tan(d) * cosPhi) // from south, westward
    let az = A + Double.pi // from north, clockwise
    let ca = cos(alt)
    return SIMD3(sin(az) * ca, sinAlt, -cos(az) * ca)
}

public func clockMinutes(forElevation el: Double) -> Double {
    TL.solarNoonMinutes + hourAngle(forElevation: el) * 4
}

public func clockString(forElevation el: Double) -> String {
    let m = clockMinutes(forElevation: el)
    var hh = Int(floor(m / 60)) % 24
    let mm = Int(floor(m.truncatingRemainder(dividingBy: 60)))
    let ap = hh >= 12 ? "PM" : "AM"
    hh = hh % 12 == 0 ? 12 : hh % 12
    return "\(hh):\(mm < 10 ? "0" : "")\(mm) \(ap)"
}

/// Local sidereal time (hours) on Dec 1 2026 at the house for a clock time (minutes, PST).
public func siderealHours(minutesPST: Double) -> Double {
    let utHours = minutesPST / 60 + 8                     // PST = UT − 8
    let jd = 2461375.5 + utHours / 24                     // JD of 2026-12-01 00:00 UT
    let gmst = 18.697374558 + 24.06570982441908 * (jd - 2451545.0)
    let x = (gmst + TL.longitude / 15).truncatingRemainder(dividingBy: 24)
    return (x + 24).truncatingRemainder(dividingBy: 24)
}

/// Piecewise-linear interpolation over keys sorted by *descending* x (as the sun sets).
public func interpDescending(_ keys: [(Double, Double)], _ x: Double) -> Double {
    if x >= keys[0].0 { return keys[0].1 }
    for i in 1..<keys.count where x >= keys[i].0 {
        let a = keys[i - 1], b = keys[i]
        return a.1 + (b.1 - a.1) * (x - a.0) / (b.0 - a.0)
    }
    return keys[keys.count - 1].1
}

/// Everything the shaders need to know about the sky at one sun elevation.
public struct SkyState {
    public var sunEl: Double
    public var zenith, horizon, sunGlow, belt, shadow, pollution, teal: V3
    public var shadowH: Float
    public var sunDir, moonDir, venusDir: V3
    public var lightsVisibility: Float
    public var hazeLength: Float
    /// limiting stellar magnitude: grows as the sky darkens; LA's sky caps it near 3
    public var magLimit: Float

    public init(sunElevation el: Double) {
        let keys = CONFIG.sky.keys
        var a = keys[0], b = keys[0]
        var f: Float = 0
        if el < keys[0].el {
            a = keys[keys.count - 1]; b = a
            for i in 1..<keys.count where el >= keys[i].el {
                a = keys[i - 1]; b = keys[i]
                f = Float((el - a.el) / (b.el - a.el))
                break
            }
        }
        func mix(_ x: V3, _ y: V3) -> V3 { x + (y - x) * f }
        sunEl = el
        zenith = mix(a.zenith, b.zenith); horizon = mix(a.horizon, b.horizon)
        sunGlow = mix(a.sunGlow, b.sunGlow); belt = mix(a.belt, b.belt)
        shadow = mix(a.shadow, b.shadow); pollution = mix(a.pollution, b.pollution)
        shadowH = a.shadowH + (b.shadowH - a.shadowH) * f
        teal = CONFIG.sky.teal
        let H = hourAngle(forElevation: el)
        sunDir = V3(direction(hourAngle: H, declination: TL.declination))
        moonDir = V3(direction(hourAngle: H - TL.moonLag, declination: TL.moonDeclination))
        venusDir = V3(direction(hourAngle: H - TL.venusLag, declination: TL.venusDeclination))
        lightsVisibility = Float(interpDescending(CONFIG.lightsVisibility, el))
        let night = min(1, max(0, (-el - 4) / 10))
        hazeLength = Float(CONFIG.atmosphere.hazeLength + (CONFIG.atmosphere.nightHazeLength - CONFIG.atmosphere.hazeLength) * night)
        magLimit = Float(interpDescending([(-1, -6), (-3, -4.4), (-5, -1.6), (-7, 0.2), (-9, 1.3), (-12, 2.3), (-15, 2.9), (-18, 3.25)], el))
    }
}

/// Playback state.
public struct Timeline {
    public var t: Double
    public var playing: Bool
    public var speed: Double

    /// Sunset speeds offered in the panel; 1 is the 90 s piece, `realSpeed` the pace of the real dusk.
    public static let realSpeed: Double = TL.duration / (60 * (clockMinutes(forElevation: sunElevation(at: 1)) - clockMinutes(forElevation: sunElevation(at: 0))))
    public static let speeds: [Double] = [realSpeed, 0.25, 0.5, 1, 2, 4]
    public static let speedLabels = ["real", "¼", "½", "1×", "2×", "4×"]

    public init(t: Double = 0, paused: Bool = false, speed: Double = 1) {
        self.t = t; playing = !paused; self.speed = speed
    }
    public mutating func update(_ dt: Double) {
        if playing && t < 1 { t = min(1, t + dt * speed / TL.duration) }
    }
    public var sunEl: Double { sunElevation(at: t) }

    public mutating func togglePlay() {
        if t >= 1 && !playing { t = 0 }
        playing.toggle()
    }
    public mutating func replay() { t = 0; playing = true }
    /// Index into `speeds` of the entry closest (in ratio) to the current speed.
    public var speedIndex: Int {
        var best = 0
        for (j, s) in Timeline.speeds.enumerated() where abs(log(s / speed)) < abs(log(Timeline.speeds[best] / speed)) { best = j }
        return best
    }
    public mutating func stepSpeed(_ delta: Int) {
        speed = Timeline.speeds[min(Timeline.speeds.count - 1, max(0, speedIndex + delta))]
    }
}
