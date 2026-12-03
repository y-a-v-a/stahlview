// The stars: the CPU part of src/sky.js `createStars` (the brightest stars and Venus as
// directions on the sky for the clock time of a sun elevation).
import Foundation

public enum Stars {
    /// The brightest stars (RA hours, Dec deg, visual magnitude). It's LA: only these survive.
    /// The STARS table of sky.js, verbatim.
    public static let catalog: [(ra: Double, dec: Double, mag: Double)] = [
        (6.752, -16.72, -1.46), (5.278, 46.0, 0.08), (5.242, -8.2, 0.13), (7.655, 5.22, 0.34), (5.919, 7.41, 0.5),
        (19.846, 8.87, 0.76), (4.599, 16.51, 0.86), (18.616, 38.78, 0.03), (7.755, 28.03, 1.14), (22.961, -29.62, 1.16),
        (20.69, 45.28, 1.25), (10.14, 11.97, 1.35), (6.977, -28.97, 1.5), (7.577, 31.89, 1.58), (5.419, 6.35, 1.64),
        (5.438, 28.61, 1.65), (5.604, -1.2, 1.69), (5.679, -1.94, 1.77), (5.533, -0.3, 2.23), (22.137, -46.96, 1.74),
        (12.9, 55.96, 1.77), (11.062, 61.75, 1.79), (3.405, 49.86, 1.79), (7.14, -26.39, 1.83), (13.792, 49.31, 1.86),
        (5.992, 44.95, 1.9), (6.629, 16.4, 1.92), (2.53, 89.26, 1.98), (6.378, -17.96, 1.98), (9.46, -8.66, 1.98),
        (2.12, 23.46, 2.0), (0.727, -17.99, 2.04), (18.921, -26.3, 2.05), (5.796, -9.67, 2.06), (0.14, 29.09, 2.06),
        (1.162, 35.62, 2.05), (14.845, 74.16, 2.08), (17.582, 12.56, 2.08), (3.136, 40.96, 2.1), (2.065, 42.33, 2.1),
        (11.818, 14.57, 2.13), (0.675, 56.54, 2.24), (0.153, 59.15, 2.28), (20.37, 40.26, 2.23), (17.943, 51.49, 2.24),
        (13.399, 54.93, 2.23), (21.736, 9.88, 2.39), (23.063, 28.08, 2.42), (23.079, 15.21, 2.49), (0.221, 15.18, 2.83),
        (0.945, 60.72, 2.15), (0.438, -42.31, 2.4), (3.038, 4.09, 2.54), (3.791, 24.11, 2.87), (21.526, -5.57, 2.9),
        (22.096, -0.32, 2.95), (21.784, -16.13, 2.87), (19.512, 27.96, 3.05), (19.771, 10.61, 2.72), (18.403, -34.38, 1.85),
        (14.848, -16.04, 2.75), (15.738, 6.43, 2.63), (15.578, 26.71, 2.23), (20.77, 33.97, 2.48), (1.43, 60.24, 2.68),
        (2.971, -40.3, 2.88), (3.967, -13.51, 2.95), (22.711, -46.88, 2.1), (17.244, 14.39, 3.1), (16.49, -26.43, 0.96),
        (14.261, 19.18, -0.05), (13.42, -11.16, 0.97), (19.162, -21.02, 2.6), (18.35, -29.83, 2.7), (20.188, -0.82, 3.2),
        (22.36, -1.39, 3.6), (23.29, 3.28, 3.7), (1.524, 15.35, 3.6), (21.31, 62.59, 2.45), (20.35, -14.78, 3.05),
    ]

    static let venusMag: Float = -4.3

    /// A fixed per-star random number in [0, 1). (The web version draws it with Math.random()
    /// at load; here it is deterministic.) Venus gets 0.5, as in JS.
    static func rnd(_ i: Int) -> Float { Float(hashU32(UInt32(i) &+ 1000) & 0xffff) / 65536 }

    /// Unit directions (scene frame: x east, y up, z south) for the sun elevation's clock time,
    /// one per catalog star and Venus last (mag −4.3, rnd 0.5). sky.js `pts.update` without the
    /// `camPos + R ·` placement: the renderer puts them on its own sky sphere.
    public static func vertices(sunElevation: Double) -> [StarVertex] {
        let D2R = Double.pi / 180
        let phi = CONFIG.timeline.latitude * D2R
        let lst = siderealHours(minutesPST: clockMinutes(forElevation: sunElevation))
        var out: [StarVertex] = []
        out.reserveCapacity(catalog.count + 1)
        for (i, s) in catalog.enumerated() {
            let H = (lst - s.ra) * 15 * D2R, d = s.dec * D2R
            let sinAlt = sin(phi) * sin(d) + cos(phi) * cos(d) * cos(H)
            let alt = asin(sinAlt)
            let az = atan2(sin(H), cos(H) * sin(phi) - tan(d) * cos(phi)) + Double.pi
            out.append(StarVertex(x: Float(sin(az) * cos(alt)), y: Float(sinAlt), z: Float(-cos(az) * cos(alt)),
                                  mag: Float(s.mag), rnd: rnd(i)))
        }
        let v = SkyState(sunElevation: sunElevation).venusDir
        out.append(StarVertex(x: v.x, y: v.y, z: v.z, mag: venusMag, rnd: 0.5))
        return out
    }
}
