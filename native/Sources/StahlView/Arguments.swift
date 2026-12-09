// Launch arguments: the native counterparts of the web version's URL parameters.
//   --t 0..1            timeline position (0 = sun +2°, 1 = −18°)
//   --paused            don't advance the timeline
//   --speed x|real      sunset speed, 1 = the 90 s default
//   --drift             start with the slow automatic pan and zoom on
//   --heading deg  --pitch deg  --fov deg
//   --time s            freeze the animation clock (twinkle, traffic, aircraft)
//   --no-ui  --no-house  --no-buildings  --no-lights  --no-traffic  --no-aircraft  --no-helicopters  --no-police  --no-reflections
//   --no-bloom  --no-grain  --no-sway  --no-pace  --quality 0..1  --scale 0.25..1
//   --extinction        redden and dim the lights with distance (configured in the web version, but never applied there)
//   --data dir          data directory (default: the bundled data, or ./data)
//   --fullscreen        start in full screen
//   --windowed          start in a window (overrides a remembered full screen)
//   --snapshot out.png  render one frame offscreen and exit; with --size WxH (default 1920x1080)
import Foundation
import StahlCore

struct Arguments {
    var t: Double?
    var paused = false
    var speed: Double?
    var drift: Bool?
    var heading: Double?
    var pitch: Double?
    var fov: Double?
    var time: Double?
    var ui = true
    var house = true, buildings = true, lights = true, traffic = true, aircraft = true, helicopters = true, police = true, reflections = true
    var bloom = true, grain = true, sway = true, pace = true
    var extinction = false
    var quality: Double?
    var scale: Double?
    var data: String?
    var fullscreen: Bool?
    var snapshot: String?
    var size = (w: 1920, h: 1080)
    var benchmark: Int?
    var exitAfter: Double?
    var showPanel = false, showCredits = false
    var unknown: [String] = []

    init(_ argv: [String] = Array(CommandLine.arguments.dropFirst())) {
        var i = 0
        func value() -> String? { i + 1 < argv.count ? { i += 1; return argv[i] }() : nil }
        func number() -> Double? { value().flatMap(Double.init) }
        while i < argv.count {
            switch argv[i] {
            case "--t": t = number().map { min(1, max(0, $0)) }
            case "--paused": paused = true
            case "--speed":
                if let v = value() { speed = v == "real" ? Timeline.realSpeed : Double(v).map { min(8, max(Timeline.realSpeed, $0)) } }
            case "--drift": drift = true
            case "--heading": heading = number()
            case "--pitch": pitch = number()
            case "--fov": fov = number()
            case "--time": time = number()
            case "--no-ui": ui = false
            case "--no-house": house = false
            case "--no-buildings": buildings = false
            case "--no-lights": lights = false
            case "--no-traffic": traffic = false
            case "--no-aircraft": aircraft = false
            case "--no-helicopters": helicopters = false
            case "--no-police": police = false
            case "--no-reflections": reflections = false
            case "--no-bloom": bloom = false
            case "--no-grain": grain = false
            case "--no-sway": sway = false
            case "--no-pace": pace = false
            case "--exit-after": exitAfter = number()
            case "--controls": showPanel = true
            case "--credits": showCredits = true
            case "--extinction": extinction = true
            case "--quality": quality = number().map { min(1, max(0.05, $0)) }
            case "--scale": scale = number().map { min(1, max(0.25, $0)) }
            case "--data": data = value()
            case "--fullscreen": fullscreen = true
            case "--windowed": fullscreen = false
            case "--snapshot": snapshot = value()
            case "--benchmark": benchmark = number().map { Int($0) }
            case "--size":
                if let v = value() {
                    let p = v.lowercased().split(separator: "x").compactMap { Int($0) }
                    if p.count == 2, p[0] > 0, p[1] > 0 { size = (min(p[0], 16384), min(p[1], 16384)) }
                }
            default:
                // (AppKit passes its own -NS… / -Apple… defaults through the command line)
                if !argv[i].hasPrefix("-NS") && !argv[i].hasPrefix("-Apple") { unknown.append(argv[i]) } else { i += 1 }
            }
            i += 1
        }
    }
}
