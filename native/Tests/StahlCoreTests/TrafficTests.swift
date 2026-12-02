import XCTest
import simd
@testable import StahlCore

/// Tests of the traffic port (Traffic.swift ← src/traffic.js).
///
/// The reference numbers below come from running the real web module in node (v24):
/// `createTraffic(decodePaths(meta, paths.bin), new Terrain(meta, …))` from src/traffic.js and
/// src/data.js on the repository's data/ (files read with fs, 'three' mapped to
/// vendor/three/three.module.js by a module resolve hook), reading back the path texture
/// (`material.uniforms.uPathTex.value.image.data`) and the attributes aPath, aCar, aWave, aStep.
/// Hashes are FNV-1a over the float32 bit patterns as 32-bit words:
/// `h = 2166136261; for (w of words) h = Math.imul(h ^ w, 16777619) >>> 0`.
/// If data/ changes, these constants must be regenerated.
final class TrafficTests: XCTestCase {
    static let data: DataSet? = DataSet.locate().flatMap { try? DataSet.load(directory: $0, withBuildings: false) }
    /// The app's system: StahlCore's own terrain.
    static let system: TrafficSystem? = data.map { TrafficSystem(paths: $0.paths, terrain: $0.terrain) }
    /// The same on a terrain decoded bit for bit as data.js does it (see `jsExactTerrain`).
    static let jsTerrain: Terrain? = data.flatMap { try? jsExactTerrain($0.meta) }
    static let jsSystem: TrafficSystem? = data.flatMap { d in jsTerrain.map { TrafficSystem(paths: d.paths, terrain: $0) } }

    /// The terrain decoded as data.js does it: `u16 / 20 − 200` in double, then stored as float32.
    /// StahlCore's HeightGrid does this division in float32, which is off by up to ~1.5e-5 m
    /// (most visible near sea level, where the float32 grid is finest), so for bit-exact
    /// comparisons with JS the tests use this decode.
    static func jsExactTerrain(_ meta: Meta) throws -> Terrain {
        let dir = try XCTUnwrap(DataSet.locate())
        func grid(_ info: Meta.TerrainLevel, _ step: Int) throws -> HeightGrid {
            let data = try Data(contentsOf: dir.appendingPathComponent(info.file))
            let w = (info.width - 1) / step + 1, h = (info.height - 1) / step + 1
            var z = [Float](repeating: 0, count: w * h)
            data.withUnsafeBytes { raw in
                for j in 0..<h {
                    for i in 0..<w {
                        let o = (j * step * info.width + i * step) * 2
                        z[j * w + i] = Float(Double(UInt16(raw[o]) | UInt16(raw[o + 1]) << 8) / 20 - 200)
                    }
                }
            }
            let dx = (info.eMax - info.eMin) / Double(info.width), dy = (info.nMax - info.nMin) / Double(info.height)
            return HeightGrid(w: w, h: h, z: z, e0: info.eMin + 0.5 * dx, de: dx * Double(step), n0: info.nMax - 0.5 * dy, dn: dy * Double(step))
        }
        let t = meta.terrain
        return Terrain(near: try grid(t.near, 1), mid: try grid(t.mid, t.mid.width * t.mid.height > 900000 ? 2 : 1),
                       far: try grid(t.far, t.far.width * t.far.height > 600000 ? 2 : 1))
    }

    static func fnv<S: Sequence>(_ words: S) -> UInt32 where S.Element == UInt32 {
        var h: UInt32 = 2166136261
        for w in words { h = (h ^ w) &* 16777619 }
        return h
    }
    static func carWords(_ c: CarVertex) -> (path: [UInt32], car: [UInt32], wave: [UInt32]) {
        ([c.start, c.count, c.length, c.dir].map(\.bitPattern),
         [c.phase, c.speed, c.lane, c.classRand].map(\.bitPattern),
         [c.waves, c.wavePhase, c.waveAmp, c.fade].map(\.bitPattern))
    }
    /// |a − b| of two 32-bit cycle fractions, the short way round the circle.
    static func stepDiff(_ a: UInt32, _ b: UInt32) -> Int64 { abs(Int64(Int32(bitPattern: a &- b))) }

    func realSystem() throws -> TrafficSystem {
        guard let s = Self.system else { throw XCTSkip("data/ not found") }
        return s
    }
    func jsSystem() throws -> TrafficSystem {
        guard let s = Self.jsSystem else { throw XCTSkip("data/ not found") }
        return s
    }

    // MARK: - Reference values from the JS run

    static let jsTotalPoints = 164815
    static let jsCarCount = 154841
    static let jsHashTex: UInt32 = 951750877     // the first totalPoints × 4 floats of the texture
    static let jsHashPath: UInt32 = 929685457
    static let jsHashCar: UInt32 = 115087249
    static let jsHashWave: UInt32 = 2672731359
    /// The same run with CONFIG.traffic.maxCars set to 100000 (exercises the uniform thinning).
    static let jsThinned = (count: 100000, path: UInt32(2304545591), car: UInt32(3182381370), wave: UInt32(147269323))

    /// Path texture texels [x, y, z, len] as float32 bit patterns, by point index.
    static let jsPathPoints: [(Int, [UInt32])] = [
        (0, [0x463e7f29, 0x42ae36c6, 0x459e8445, 0x00000000]),
        (4226, [0x46dd4156, 0x40e37728, 0x470db030, 0x44f00bad]),
        (8452, [0xc61a273b, 0x436c1583, 0x43c9264e, 0x4433ff0c]),
        (12678, [0x46c40365, 0x42220268, 0x468c5ae4, 0x469fcda6]),
        (16904, [0x46486358, 0x41e103ca, 0x46956f67, 0x46340624]),
        (21130, [0x46444783, 0x4051b444, 0x470c7d09, 0x45554720]),
        (25356, [0x46baa78f, 0x423262dd, 0x4678db83, 0x46829011]),
        (29582, [0x463b7dc4, 0x42916004, 0x460456c2, 0x46c00104]),
        (33808, [0x46b90b45, 0x41113ebb, 0x47011095, 0x45a6033f]),
        (38034, [0x46b5b3d8, 0x40ab49f7, 0x470fe69c, 0x450dc880]),
        (42260, [0x45b0311e, 0x41ad597e, 0x46f61c28, 0x45520cff]),
        (46486, [0xc5bae586, 0x430f5d6c, 0x4506206d, 0x456a8da9]),
        (50712, [0x44cc9ed8, 0x41df5fcf, 0x46eb5076, 0x465feb32]),
        (54938, [0x4708ef4e, 0x4129b859, 0x471f184e, 0x4699c5e0]),
        (59164, [0x4681f353, 0x42e9b5a6, 0x4581c902, 0x4495b31e]),
        (63390, [0x457526c2, 0x42e56d4d, 0x470e620d, 0x44e55f1e]),
        (67616, [0xc514114e, 0x42538b15, 0x46c47a00, 0x43b36994]),
        (71842, [0xc5d2a942, 0x425ea709, 0x4611c0db, 0x4571e091]),
        (76068, [0x45fbd915, 0x414b5cd9, 0x46bcbb87, 0x45fa5db8]),
        (80294, [0x45e103b8, 0x4188fd60, 0x46b1c56b, 0x46140105]),
        (84520, [0x4675271a, 0x418e1a84, 0x46cd79fe, 0x41e5dc00]),
        (88746, [0x47003c48, 0x41ac7c05, 0x46d1eaf0, 0x4355cb79]),
        (92972, [0x46270956, 0x41f04748, 0x469fee7b, 0x41f04bef]),
        (97198, [0x45ff2ba3, 0x4113ccbd, 0x46cfa834, 0x45a9ad65]),
        (101424, [0x46d89ec7, 0x426cca59, 0x4622b1f1, 0x4335f232]),
        (105650, [0x46c2f931, 0x4124d32b, 0x46f2a2d9, 0x44593f47]),
        (109876, [0x46f56676, 0x41927bfa, 0x46d1ff76, 0x45662b7f]),
        (114102, [0x462bd7b8, 0x430cb577, 0x4545b421, 0x4499e089]),
        (118328, [0xc610dba1, 0x4176c349, 0x462980fc, 0x44e134b4]),
        (122554, [0x45fbb89e, 0x423824e7, 0x46648c7b, 0x43702566]),
        (126780, [0x46b4e5b3, 0x40c6667c, 0x47043f53, 0x43e13ffd]),
        (131006, [0x4705b788, 0x41fb7ffc, 0x46b9986a, 0x439fac93]),
        (135232, [0x467ddd5f, 0x40b8855b, 0x4707ba00, 0x43515400]),
        (139458, [0x4690e1f3, 0x419ccb20, 0x46c007b0, 0x43c08752]),
        (143684, [0x4636b2a1, 0x428ab636, 0x460fe4bc, 0x43a489dc]),
        (147910, [0x46929eb5, 0x41fc55c7, 0x468f18c2, 0x44172666]),
        (152136, [0xc540db8e, 0x42a2beab, 0x4553ba32, 0x43b80096]),
        (156362, [0x46db7459, 0x424385de, 0x4661daed, 0x43b5d0c2]),
        (160588, [0x46f155fe, 0x42afb147, 0x4544a27f, 0x442d4cb1]),
        (164814, [0xc5a7abff, 0x416e917e, 0x4633d18b, 0x43973421]),
        (1, [0x463ef0c8, 0x42adfdab, 0x459ed0e3, 0x41efcf8f]),
        (2, [0x463f41f1, 0x42add44a, 0x459f8003, 0x426f4bd3]),
        (3, [0x463fa695, 0x42ade4a0, 0x459ffde2, 0x42b2ff5d]),
        (12345, [0x46c67792, 0x4175017a, 0x46d89668, 0x46238a6e]),
    ]
    /// Cars by index: [aPath (start, count, length, dir), aCar (phase, speed, lane, cls + rand),
    /// aWave (waves, wavePhase, waveAmp, fade)] as float32 bit patterns, then JS' aStep (flow, wave).
    static let jsCars: [(Int, [UInt32], [UInt32])] = [
        (0, [0x00000000, 0x444cc000, 0x46bfc544, 0x3f800000, 0x3f68f7b2, 0x41a8ff37, 0x400ccccd, 0x3efde537, 0x41500000, 0x3c878f5a, 0x437069d5, 0x42700000], [236557520, 727882496]),
        (3970, [0x444cc000, 0x444cc000, 0x46bfc998, 0x3f800000, 0x3ef27a0a, 0x41adc566, 0xc0a00000, 0x3eb2911c, 0x40c00000, 0x3c847514, 0x44023c44, 0x42700000], [243218816, 335916128]),
        (7940, [0x44ccc000, 0x45115000, 0x4788328f, 0x3f800000, 0x3f65d6bc, 0x41e46e9f, 0x40b9999a, 0x3ec19d01, 0x41a80000, 0x3ebd524d, 0x43d365c5, 0x42700000], [112555816, 413894880]),
        (11910, [0x4577b000, 0x43470000, 0x45b9cfba, 0x3f800000, 0x3f2c5944, 0x41ae5f65, 0xc0a00000, 0x3e954e6c, 0x3f800000, 0x3f6e33c0, 0x443d4417, 0x42700000], [1007640832, 231146544]),
        (15881, [0x45b3e000, 0x44144000, 0x468ac024, 0x3f800000, 0x3e4a8b92, 0x41a16cee, 0xc0a00000, 0x3e40e36a, 0x41000000, 0x3dc0f363, 0x438d5485, 0x42700000], [312303840, 619091904]),
        (19851, [0x45c9a800, 0x44a3a000, 0x47195475, 0x3f800000, 0x3ec10954, 0x41ce5b44, 0x40b9999a, 0x3f2fdbbd, 0x41880000, 0x3e97fa7a, 0x4392fe54, 0x42700000], [180634688, 595239744]),
        (23821, [0x4603b000, 0x450d4000, 0x47845a25, 0x3f800000, 0x3ea4e25c, 0x41a17f44, 0x400ccccd, 0x3f069fda, 0x41b00000, 0x3dd60876, 0x43c41760, 0x42700000], [81886776, 446202112]),
        (27791, [0x4603b000, 0x450d4000, 0x47845a25, 0x3f800000, 0x3f56b8cf, 0x41ec25b0, 0xbfb33333, 0x3f6d59b4, 0x41b00000, 0x3dd60876, 0x43c41760, 0x42700000], [119737936, 446202112]),
        (31762, [0x4603b000, 0x450d4000, 0x47845a25, 0x3f800000, 0x3f452bda, 0x41a31cd9, 0xbfb33333, 0x3f311e39, 0x41b00000, 0x3dd60876, 0x43c41760, 0x42700000], [82705944, 446202112]),
        (35732, [0x46270000, 0x44a38000, 0x47192e35, 0x3f800000, 0x3e09db69, 0x41d426bc, 0xc0a00000, 0x3f027258, 0x41400000, 0x3d8ec98e, 0x43d009af, 0x42700000], [185888320, 420579072]),
        (39702, [0x463b7000, 0x44b08000, 0x47254ee4, 0x3f800000, 0x3f5a72e7, 0x41d7cbff, 0x400ccccd, 0x3f6f4114, 0x41700000, 0x3f084b6d, 0x43b39b61, 0x42700000], [175210720, 487154624]),
        (43672, [0x46518000, 0x44afa000, 0x47247e93, 0x3f800000, 0x3f266321, 0x41bed468, 0xbfb33333, 0x3edb35b2, 0x41a80000, 0x3f64b114, 0x437f517e, 0x42700000], [155705744, 685390272]),
        (47643, [0x46677400, 0x44448000, 0x46b8102a, 0x3f800000, 0x3f25afb7, 0x41ce65e6, 0x400ccccd, 0x3f7e287d, 0x40e00000, 0x3f2ff9c6, 0x43d644ce, 0x42700000], [301008416, 408348640]),
        (51613, [0x4673bc00, 0x44664000, 0x46d7b6e4, 0x3f800000, 0x3e9dfd2a, 0x41b3e7c5, 0x400ccccd, 0x3e0eec02, 0x41700000, 0x3f3dc0d9, 0x436a5f8b, 0x42700000], [223874592, 746641216]),
        (55583, [0x46811000, 0x44668000, 0x46d7e3eb, 0x3f800000, 0x3e1dc12c, 0x41b829ee, 0x40b9999a, 0x3ee1b647, 0x41000000, 0x3e94949e, 0x43dbe770, 0x42700000], [228987072, 397884224]),
        (59553, [0x468db800, 0x44454000, 0x46b8a7ef, 0x3f800000, 0x3e382f19, 0x41d1e61a, 0x400ccccd, 0x3ef605bb, 0x41000000, 0x3f544c9d, 0x43bc16cc, 0x42700000], [305131104, 465185792]),
        (63524, [0x469c8800, 0x44750000, 0x46e57cbb, 0x3f800000, 0x3a522dc4, 0x41dff7a4, 0xbfb33333, 0x3f73d4d3, 0x41200000, 0x3f3711e7, 0x43bb00c6, 0x42700000], [261978752, 467887392]),
        (67494, [0x46a8fe00, 0x44a6a000, 0x471c0a2b, 0x3f800000, 0x3f60c34f, 0x41b1fb71, 0x40b9999a, 0x3f6c6a67, 0x41400000, 0x3eb1175c, 0x43d3ebc7, 0x42700000], [153091568, 412872480]),
        (71464, [0x46a8fe00, 0x44a6a000, 0x471c0a2b, 0x3f800000, 0x3f578bf3, 0x41d283a3, 0xc0a00000, 0x3e6901f4, 0x41400000, 0x3eb1175c, 0x43d3ebc7, 0x42700000], [181074016, 412872480]),
        (75434, [0x46c1be00, 0x44a5a000, 0x471b2acb, 0x3f800000, 0x3ddbd48b, 0x41d4dcf0, 0x40b9999a, 0x3e2ad6f1, 0x41300000, 0x3f0778ec, 0x43e5e4ce, 0x42700000], [184123968, 380594720]),
        (79405, [0x46d9ae00, 0x43cd0000, 0x463fdaed, 0x3f800000, 0x3f5ae8cd, 0x41a93501, 0xc0a00000, 0x3dffb699, 0x40a00000, 0x3f43a47e, 0x439c5671, 0x42700000], [473494336, 559662656]),
        (83375, [0x46e9a000, 0x43c38000, 0x4636d4dd, 0x3f800000, 0x3f096796, 0x41ac31d8, 0x400ccccd, 0x3e4aeb56, 0x40c00000, 0x3ecb4e77, 0x43784eb9, 0x42700000], [505636800, 704741952]),
        (87345, [0x46f72400, 0x42a80000, 0x451bf970, 0x3f800000, 0x3e683004, 0x41a5aa3e, 0x400ccccd, 0x3f2c56f9, 0x3f800000, 0x3dd44363, 0x439edfcb, 0x42700000], [2280906240, 550727296]),
        (91315, [0x47019100, 0x43e70000, 0x4657ee19, 0x3f800000, 0x3f572302, 0x41b48082, 0xc0a00000, 0x3f7b9f3d, 0x40800000, 0x3e7364c4, 0x43dbf1cf, 0x42700000], [448785408, 397810944]),
        (95286, [0x47061500, 0x447e0000, 0x46ededd5, 0x3f800000, 0x3b4e326a, 0x41bc8b6c, 0x40b9999a, 0x3eed7b12, 0x41200000, 0x3f19e4c0, 0x43c1e1cb, 0x42700000], [212719152, 451286624]),
        (99256, [0x470ee700, 0x438a0000, 0x4600aa59, 0x3f800000, 0x3dfbdfde, 0x414eab77, 0x40b9999a, 0x403c2897, 0x40000000, 0x3f678ec7, 0x44030eba, 0x42700000], [431176416, 333808960]),
        (103226, [0x471cb700, 0x42e80000, 0x4557fc8c, 0x3f800000, 0x3f3d2d3e, 0x41546bdf, 0xbfb33333, 0x40295735, 0x40000000, 0x3f762c22, 0x435c0087, 0x42700000], [1056018304, 795413952]),
        (107196, [0x473b5d00, 0x43220000, 0x45969550, 0x3f800000, 0x3ed3f783, 0x41e36629, 0xbfb33333, 0x3f7dd6a3, 0x40000000, 0x3f65ba4d, 0x43996202, 0x42700000], [1621481088, 570444224]),
        (111167, [0x475b8a00, 0x429a0000, 0x450f1323, 0x3f800000, 0x3db82cc1, 0x41c73c52, 0x400ccccd, 0x3f3ae573, 0x3f800000, 0x3f1c0f53, 0x4391bc18, 0x42700000], [2990431488, 600380864]),
        (115137, [0x47792a00, 0x42a40000, 0x4517d46a, 0x3f800000, 0x3f0aa8b0, 0x4140c5dc, 0x40b9999a, 0x4024c2ba, 0x3f800000, 0x3e5efe08, 0x439aa70b, 0x42700000], [1363292288, 565760960]),
        (119107, [0x47907d80, 0x432f0000, 0x45a35169, 0x3f800000, 0x3f7442df, 0x4107da27, 0x400ccccd, 0x40099124, 0x40000000, 0x3dbfdc44, 0x43a65ab8, 0x42700000], [446583136, 525963680]),
        (123077, [0x47a37c80, 0x42fe0000, 0x456b7b5a, 0xbf800000, 0x3f0f7839, 0x414f0c24, 0x400ccccd, 0x4059202d, 0x40000000, 0x3ee64137, 0x436fdc1e, 0x42700000], [944087552, 729562368]),
        (127048, [0x47b7a880, 0x43030000, 0x457330b6, 0xbf800000, 0x3f214f3a, 0x414138a9, 0x400ccccd, 0x4034d640, 0x3f800000, 0x3bf45a52, 0x43f7b62a, 0x42700000], [853117248, 353218688]),
        (131018, [0x47cb7b80, 0x431c0000, 0x4591023a, 0xbf800000, 0x3f405d5a, 0x41004835, 0x400ccccd, 0x4042b7ac, 0x40000000, 0x3f2f0f24, 0x4393b464, 0x42700000], [474943296, 592373760]),
        (134988, [0x47e0e980, 0x43400000, 0x45b33000, 0x3f800000, 0x3d85f656, 0x4156cbdb, 0x400ccccd, 0x40146c12, 0x40000000, 0x3f0b055a, 0x43b684d6, 0x42700000], [643559936, 479382464]),
        (138958, [0x47f33c00, 0x42a80000, 0x451c51de, 0x3f800000, 0x3f681311, 0x411dbdd0, 0x400ccccd, 0x401f8404, 0x3f800000, 0x3d0b0377, 0x439f39dd, 0x42700000], [1083507072, 549510336]),
        (142929, [0x48035d80, 0x42a00000, 0x45146c54, 0x3f800000, 0x3f561a3d, 0x4134817b, 0x40b9999a, 0x402f7df1, 0x3f800000, 0x3f2c6f90, 0x43972ebe, 0x42700000], [1305838208, 578746304]),
        (146899, [0x480cc880, 0x43070000, 0x457bc09c, 0xbf800000, 0x3ebf73e5, 0x414459d9, 0x400ccccd, 0x40767cd3, 0x40000000, 0x3f3a6cff, 0x43803768, 0x42700000], [837450816, 682411392]),
        (150869, [0x481797c0, 0x41b80000, 0x4422aeb6, 0xbf800000, 0x3f2af550, 0x41225c1d, 0x400ccccd, 0x407a40a1, 0x3f800000, 0x3f0f2842, 0x42a5b4fe, 0x42700000], [4286448896, 2112073856]),
        (154840, [0x4820f100, 0x41300000, 0x43973421, 0x3f800000, 0x3f6364d6, 0x4141b79c, 0x3ecccccd, 0x406f29ac, 0x00000000, 0x3f7c956e, 0x00000000, 0x423571c1], [2415212544, 0]),
        (1, [0x00000000, 0x444cc000, 0x46bfc544, 0x3f800000, 0x3f189a04, 0x41dead11, 0x400ccccd, 0x3d233e48, 0x41500000, 0x3c878f5a, 0x437069d5, 0x42700000], [311696128, 727882496]),
        (2, [0x00000000, 0x444cc000, 0x46bfc544, 0x3f800000, 0x3f773f48, 0x41a5e4b6, 0x400ccccd, 0x3f331971, 0x41500000, 0x3c878f5a, 0x437069d5, 0x42700000], [232213280, 727882496]),
        (3, [0x00000000, 0x444cc000, 0x46bfc544, 0x3f800000, 0x3ecaffe3, 0x41ecc2ff, 0xbfb33333, 0x3ecfefa8, 0x41500000, 0x3c878f5a, 0x437069d5, 0x42700000], [331412864, 727882496]),
        (777, [0x00000000, 0x444cc000, 0x46bfc544, 0x3f800000, 0x3f4d3013, 0x41d5a2d8, 0xc0a00000, 0x3e830a18, 0x41500000, 0x3c878f5a, 0x437069d5, 0x42700000], [299042272, 727882496]),
    ]

    // MARK: - Equality with the JS run

    func testCountsAndHashesMatchJavaScript() throws {
        let s = try jsSystem()
        XCTAssertEqual(s.pathPoints.count, Self.jsTotalPoints)
        XCTAssertEqual(s.cars.count, Self.jsCarCount)
        XCTAssertEqual(Self.fnv(s.pathPoints.lazy.flatMap { [$0.x, $0.y, $0.z, $0.len].map(\.bitPattern) }), Self.jsHashTex)
        XCTAssertEqual(Self.fnv(s.cars.lazy.flatMap { Self.carWords($0).path }), Self.jsHashPath)
        XCTAssertEqual(Self.fnv(s.cars.lazy.flatMap { Self.carWords($0).car }), Self.jsHashCar)
        XCTAssertEqual(Self.fnv(s.cars.lazy.flatMap { Self.carWords($0).wave }), Self.jsHashWave)
    }

    func testThinningMatchesJavaScript() throws {
        guard let d = Self.data, let t = Self.jsTerrain else { throw XCTSkip("data/ not found") }
        let s = TrafficSystem(paths: d.paths, terrain: t, density: 1, maxCars: Self.jsThinned.count)
        XCTAssertEqual(s.cars.count, Self.jsThinned.count)
        XCTAssertEqual(Self.fnv(s.cars.lazy.flatMap { Self.carWords($0).path }), Self.jsThinned.path)
        XCTAssertEqual(Self.fnv(s.cars.lazy.flatMap { Self.carWords($0).car }), Self.jsThinned.car)
        XCTAssertEqual(Self.fnv(s.cars.lazy.flatMap { Self.carWords($0).wave }), Self.jsThinned.wave)
    }

    func testSampledPathPointsMatchJavaScript() throws {
        let js = try jsSystem(), real = try realSystem()
        for (i, w) in Self.jsPathPoints {
            let p = js.pathPoints[i]
            XCTAssertEqual([p.x, p.y, p.z, p.len].map(\.bitPattern), w, "point \(i)")
            // with the app's own terrain decode: x, z, len exact, y within the decode's rounding
            let q = real.pathPoints[i]
            XCTAssertEqual([q.x, q.z, q.len].map(\.bitPattern), [w[0], w[2], w[3]], "point \(i)")
            XCTAssertEqual(q.y, Float(bitPattern: w[1]), accuracy: 1e-4, "point \(i)")
        }
    }

    func testSampledCarsMatchJavaScript() throws {
        let js = try jsSystem(), real = try realSystem()
        var maxFlow: Int64 = 0, maxWave: Int64 = 0
        for (i, w, step) in Self.jsCars {
            for s in [js, real] {
                let c = Self.carWords(s.cars[i])
                XCTAssertEqual(c.path + c.car + c.wave, w, "car \(i)")
            }
            // aStep deviates by design (float32 rates, see Traffic.swift): a few ulp of the rate
            let c = js.cars[i]
            maxFlow = max(maxFlow, Self.stepDiff(c.stepFlow, step[0]))
            maxWave = max(maxWave, Self.stepDiff(c.stepWave, step[1]))
        }
        XCTAssertLessThanOrEqual(maxFlow, 4096)
        XCTAssertLessThanOrEqual(maxWave, 4096)
    }

    /// The shader's remainder term and the block step agree: 64 s of remainder in block b is
    /// the same place as 0 s in block b + 1 — to float32 rounding, for every car.
    func testStepsMatchTheShaderRates() throws {
        let s = try realSystem()
        for c in s.cars {
            let flow = c.speed / c.length, wave = c.waves * Float(CONFIG.traffic.waveSpeed) / c.length
            let ef = 64 * Double(flow), ew = 64 * Double(wave)
            XCTAssertEqual(Double(c.stepFlow) / 4294967296, ef - ef.rounded(.down), accuracy: 1.2e-10)
            XCTAssertEqual(Double(c.stepWave) / 4294967296, ew - ew.rounded(.down), accuracy: 1.2e-10)
        }
    }

    /// Full comparison with binary dumps of the JS arrays, when available
    /// (STAHL_JS_DUMP = a directory with tex.bin, aPath.bin, aCar.bin, aWave.bin, aStep.bin as
    /// written from the node run; STAHL_JS_MAXCARS for a run with a lowered maxCars).
    func testFullDumpComparison() throws {
        guard let dir = ProcessInfo.processInfo.environment["STAHL_JS_DUMP"] else { throw XCTSkip("STAHL_JS_DUMP not set") }
        guard let d = Self.data, let t = Self.jsTerrain else { throw XCTSkip("data/ not found") }
        let maxCars = Int(ProcessInfo.processInfo.environment["STAHL_JS_MAXCARS"] ?? "") ?? CONFIG.traffic.maxCars
        let sys = TrafficSystem(paths: d.paths, terrain: t, density: 1, maxCars: maxCars)
        let real = TrafficSystem(paths: d.paths, terrain: d.terrain, density: 1, maxCars: maxCars)
        func load(_ name: String) throws -> [UInt32] {
            let data = try Data(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent(name))
            return data.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
        }
        let tex = try load("tex.bin"), aPath = try load("aPath.bin"), aCar = try load("aCar.bin")
        let aWave = try load("aWave.bin"), aStep = try load("aStep.bin")
        XCTAssertEqual(tex.count, sys.pathPoints.count * 4)
        XCTAssertEqual(aPath.count, sys.cars.count * 4)
        var texBad = 0, yBad = 0, yMax: Float = 0
        for (i, p) in sys.pathPoints.enumerated() where i * 4 + 3 < tex.count {
            if [p.x, p.y, p.z, p.len].map(\.bitPattern) != Array(tex[i * 4..<i * 4 + 4]) { texBad += 1 }
            let dy = abs(real.pathPoints[i].y - Float(bitPattern: tex[i * 4 + 1]))
            if dy > 0 { yBad += 1 }
            yMax = max(yMax, dy)
        }
        var carBad = 0, stepsDiffer = 0
        var maxFlow: Int64 = 0, maxWave: Int64 = 0
        for (i, c) in sys.cars.enumerated() where i * 4 + 3 < aPath.count {
            let w = Self.carWords(c)
            if w.path + w.car + w.wave != Array(aPath[i * 4..<i * 4 + 4] + aCar[i * 4..<i * 4 + 4] + aWave[i * 4..<i * 4 + 4]) { carBad += 1 }
            let df = Self.stepDiff(c.stepFlow, aStep[i * 2]), dw = Self.stepDiff(c.stepWave, aStep[i * 2 + 1])
            if df != 0 || dw != 0 { stepsDiffer += 1 }
            maxFlow = max(maxFlow, df); maxWave = max(maxWave, dw)
        }
        print("""
            JS dump comparison: points \(sys.pathPoints.count) vs \(tex.count / 4), cars \(sys.cars.count) vs \(aPath.count / 4); \
            texels differing \(texBad), cars differing \(carBad); \
            aStep: \(stepsDiffer) cars differ, max |Δ| flow \(maxFlow), wave \(maxWave) (units of 2^-32); \
            with StahlCore's terrain decode y differs at \(yBad) points, by at most \(yMax) m
            """)
        XCTAssertEqual(texBad, 0)
        XCTAssertEqual(carBad, 0)
    }

    // MARK: - Motion (the CPU reference of the vertex shader)

    /// A clock in seconds as the renderer passes it: whole 64 s blocks + remainder.
    static func clock(_ t: Double) -> (UInt32, Float) {
        let b = (t / CONFIG.traffic.clockBlock).rounded(.down)
        return (UInt32(b), Float(t - b * CONFIG.traffic.clockBlock))
    }

    /// Is the car within `m` metres of either end of an open path (where it fades and may wrap)?
    static func nearEnd(_ s: TrafficSystem, _ i: Int, _ blk: UInt32, _ rem: Float, _ m: Float = 2) -> Bool {
        let c = s.cars[i]
        if c.fade == 0 { return false }
        let f = s.flow(ofCar: i, clockBlock: blk, clockRem: rem)
        return f.s < c.fade + m || f.s > c.length - c.fade - m
    }

    /// (a) No jump at a clock-block boundary: (b, 63.999 s) → (b + 1, 0 s) moves a car no
    /// further than its own travel in 1 ms plus a few centimetres.
    func testContinuityAcrossClockBlocks() throws {
        let s = try realSystem()
        let stride = max(1, s.cars.count / 500)
        var checked = 0, worstExcess: Float = 0
        for b: UInt32 in [0, 56, 1000, 70000] { // 0 s, ~1 h, ~18 h, ~52 days of clock
            for i in Swift.stride(from: 0, to: s.cars.count, by: stride) {
                if Self.nearEnd(s, i, b, 63.999) || Self.nearEnd(s, i, b + 1, 0) { continue }
                let p0 = s.position(ofCar: i, clockBlock: b, clockRem: 63.999)
                let p1 = s.position(ofCar: i, clockBlock: b + 1, clockRem: 0)
                let p64 = s.position(ofCar: i, clockBlock: b, clockRem: 64)
                // travel in 1 ms, at up to 1 + 0.6·jam of the nominal speed plus the waves' drift
                let travel = s.cars[i].speed * 0.001 * 1.5 + 0.005
                let excess = simd_distance(p0, p1) - travel
                worstExcess = max(worstExcess, excess)
                XCTAssertLessThan(excess, 0.03, "car \(i) at block \(b)")
                // and the same instant written two ways is the same place
                XCTAssertLessThan(simd_distance(p64, p1), 0.03, "car \(i) at block \(b)")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 1500)
        print("block continuity: \(checked) checks, worst excess over own travel \(worstExcess) m")
    }

    /// (b) Frame-to-frame steps at 70 Hz are even. For a sample of cars on long paths, over 200
    /// frames (which cross a clock-block boundary):
    ///  · after taking out a straight-line trend (a car leaving or entering a traffic-wave jam
    ///    speeds up or slows down smoothly — by design), std-dev / mean of the step < 15 %;
    ///  · no step differs from the mean of its four neighbours by more than 15 % of the mean
    ///    or 2.5 cm, whichever is larger (the float32 floor — positions 30–45 km out have a
    ///    resolution of ~4 mm, and `waves · u` in the shader carries a few mm more; the README
    ///    puts the median car's frame-to-frame jolt at 0.8 cm);
    ///  · no step is longer than 3× the mean;
    ///  · even without the trend removed, std-dev / mean < 25 %.
    func testFrameStepsAreEven() throws {
        let s = try realSystem()
        let long = s.cars.indices.filter { s.cars[$0].length > 3000 }
        XCTAssertGreaterThan(long.count, 1000)
        let stride = max(1, long.count / 300)
        let t0 = 56 * 64 - 1.3 // the frames cross the block boundary at 3584 s
        var tested = 0, worstCV = 0.0, worstDetrended = 0.0, worstRatio = 0.0
        var jolts: [Double] = [] // per car: the largest deviation of a step from its neighbours (m)
        for i in Swift.stride(from: 0, to: long.count, by: stride).map({ long[$0] }) {
            var pts: [SIMD3<Float>] = [], skip = false
            for k in 0...200 {
                let (b, r) = Self.clock(t0 + Double(k) / 70)
                if Self.nearEnd(s, i, b, r, 5) { skip = true; break }
                pts.append(s.position(ofCar: i, clockBlock: b, clockRem: r))
            }
            if skip { continue }
            let steps = (1..<pts.count).map { Double(simd_distance(pts[$0], pts[$0 - 1])) }
            let n = Double(steps.count)
            let mean = steps.reduce(0, +) / n
            let sd = (steps.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / n).squareRoot()
            // least-squares line through the steps, and the spread around it
            let km = (n - 1) / 2
            var sxy = 0.0, sxx = 0.0
            for (k, v) in steps.enumerated() { sxy += (Double(k) - km) * (v - mean); sxx += (Double(k) - km) * (Double(k) - km) }
            let slope = sxy / sxx
            var rss = 0.0
            for (k, v) in steps.enumerated() { let r = v - (mean + slope * (Double(k) - km)); rss += r * r }
            let detrended = (rss / n).squareRoot() / mean
            var jolt = 0.0
            for k in 2..<steps.count - 2 {
                let around: Double = (steps[k - 2] + steps[k - 1] + steps[k + 1] + steps[k + 2]) / 4
                jolt = max(jolt, abs(steps[k] - around))
            }
            jolts.append(jolt)
            let ratio = steps.max()! / mean
            worstCV = max(worstCV, sd / mean); worstDetrended = max(worstDetrended, detrended)
            worstRatio = max(worstRatio, ratio)
            XCTAssertGreaterThan(mean, 0.02, "car \(i)")
            XCTAssertLessThan(detrended, 0.15, "car \(i): mean step \(mean) m")
            XCTAssertLessThan(jolt, max(0.15 * mean, 0.025), "car \(i): mean step \(mean) m")
            XCTAssertLessThan(ratio, 3, "car \(i)")
            XCTAssertLessThan(sd / mean, 0.25, "car \(i): mean step \(mean) m, sd \(sd)")
            tested += 1
        }
        XCTAssertGreaterThan(tested, 200)
        jolts.sort()
        let median = jolts[jolts.count / 2]
        XCTAssertLessThan(median, 0.012)
        print("frame steps: \(tested) cars; worst sd/mean \(worstCV), after the trend \(worstDetrended); worst max/mean \(worstRatio); largest deviation of a step from its neighbours: median car \(median) m, worst car \(jolts.last!) m")
    }

    /// (c) Every car stays on its own road: within its lane offset + 3 m of the path's polyline.
    func testCarsStayOnTheirPath() throws {
        let s = try realSystem()
        let stride = max(1, s.cars.count / 400)
        var worst: Float = 0
        for i in Swift.stride(from: 0, to: s.cars.count, by: stride) {
            let c = s.cars[i]
            let pts = s.pathPoints[Int(c.start)..<Int(c.start + c.count)].map { SIMD2($0.x, $0.z) }
            for t in [0.0, 17.3, 600.25, 3599.9, 86400.5] {
                let (b, r) = Self.clock(t)
                let p = s.position(ofCar: i, clockBlock: b, clockRem: r)
                let q = SIMD2(p.x, p.z)
                var d = Float.infinity
                for k in 1..<pts.count {
                    let a = pts[k - 1], ab = pts[k] - a
                    let l2 = simd_length_squared(ab)
                    let f = l2 > 0 ? min(max(simd_dot(q - a, ab) / l2, 0), 1) : 0
                    d = min(d, simd_distance(q, a + f * ab))
                }
                worst = max(worst, d - abs(c.lane))
                XCTAssertLessThan(d, abs(c.lane) + 3, "car \(i) at t = \(t)")
            }
        }
        print("path adherence: worst distance beyond the lane offset \(worst) m")
    }

    // MARK: - Synthetic paths

    /// Flat ground at 0 m: path points sit at y = 1.2.
    static let flat = Terrain(near: flatGrid, mid: flatGrid, far: flatGrid)
    static var flatGrid: HeightGrid { HeightGrid(w: 2, h: 2, z: [0, 0, 0, 0], e0: -1e6, de: 2e6, n0: 1e6, dn: 2e6) }

    /// Replays the LCG for one path to predict JS' car counts per direction.
    static func expectedCounts(len: Double, cls: Int, dirs: Int, density: Double = 1, rng: inout LCG) -> [Int] {
        let spec = CONFIG.traffic.classes[cls]
        return (0..<dirs).map { _ in
            _ = rng.next(); _ = rng.next() // lam, wavePhase
            let n = Int(((len / 1000) * spec.density * density * (0.7 + 0.6 * rng.next())).rounded(.toNearestOrAwayFromZero))
            for _ in 0..<(n * 4) { _ = rng.next() } // lane, phase, speed, rand per car
            return n
        }
    }

    func testStraightTwoWayPath() {
        let len = 2000.0
        let s = TrafficSystem(paths: [TrafficPath(cls: 1, flags: 0, pts: [0, 0, Float(len), 0])], terrain: Self.flat)
        XCTAssertEqual(s.pathPoints, [PathPoint(x: 0, y: 1.2, z: -0, len: 0), PathPoint(x: 2000, y: 1.2, z: -0, len: 2000)])
        var rng = LCG(seed: 12345)
        let counts = Self.expectedCounts(len: len, cls: 1, dirs: 2, rng: &rng)
        XCTAssertEqual(s.cars.filter { $0.dir == 1 }.count, counts[0])
        XCTAssertEqual(s.cars.filter { $0.dir == -1 }.count, counts[1])
        XCTAssertEqual(s.cars.count, counts[0] + counts[1])
        XCTAssertGreaterThanOrEqual(counts[0], Int(2 * 13 * 0.7)); XCTAssertLessThanOrEqual(counts[0], Int(2 * 13 * 1.3) + 1)
        // the forward cars come first, as in JS
        XCTAssertEqual(s.cars.prefix(counts[0]).allSatisfy { $0.dir == 1 }, true)
        let spec = CONFIG.traffic.classes[1]
        for c in s.cars {
            XCTAssertEqual(c.start, 0); XCTAssertEqual(c.count, 2); XCTAssertEqual(c.length, 2000)
            XCTAssertTrue([Float(2.2 + 0 * 3.6), Float(2.2 + 1 * 3.6)].contains(c.lane), "lane \(c.lane)") // 2 lanes, 3.6 m apart
            XCTAssertTrue(c.speed >= Float(spec.speed.0) && c.speed <= Float(spec.speed.1))
            XCTAssertEqual(c.classRand.rounded(.down), 1)
            XCTAssertEqual(c.fade, 60)                  // min(endFade, 0.15·len)
            XCTAssertGreaterThanOrEqual(c.waves, 1)     // ≥ waveMinPath: at least one wave
            XCTAssertEqual(c.waveAmp, Float(2000 / (2 * Double.pi * Double(c.waves)) / 1.25))
            XCTAssertEqual(c.stepFlow, TrafficSystem.blockStep(c.speed / c.length))
        }
        // Lane offsets: heading east (+x) the right-hand side is +z (south); heading west, −z.
        for (i, c) in s.cars.enumerated() where !Self.nearEnd(s, i, 0, 0, 1) {
            let p = s.position(ofCar: i, clockBlock: 0, clockRem: 0)
            XCTAssertEqual(p.z, c.dir * c.lane, accuracy: 1e-3)
            XCTAssertEqual(p.y, 1.2, accuracy: 1e-4)
            XCTAssertTrue(p.x >= 0 && p.x <= 2000)
        }
    }

    func testOneWayPathAndClassClamp() {
        // class 7 in the data is treated as secondary (min(cls, 3)); one-way: one direction only
        let s = TrafficSystem(paths: [TrafficPath(cls: 0, flags: 1, pts: [0, 0, 0, 3000]),
                                      TrafficPath(cls: 7, flags: 1, pts: [0, 0, 0, 5000])], terrain: Self.flat)
        var rng = LCG(seed: 12345)
        let c0 = Self.expectedCounts(len: 3000, cls: 0, dirs: 1, rng: &rng)[0]
        let c1 = Self.expectedCounts(len: 5000, cls: 3, dirs: 1, rng: &rng)[0]
        XCTAssertEqual(s.cars.count, c0 + c1)
        XCTAssertTrue(s.cars.allSatisfy { $0.dir == 1 })
        let motorway = s.cars.prefix(c0), secondary = s.cars.suffix(c1)
        // 4 lanes shifted left by 1.8·lanes: the carriageway is centred on a one-way centreline
        XCTAssertEqual(Set(motorway.map(\.lane)), Set((0..<4).map { Float(2.2 + Double($0) * 3.6 + -1.8 * 4) }))
        XCTAssertTrue(motorway.allSatisfy { $0.classRand >= 0 && $0.classRand < 1 })
        XCTAssertTrue(secondary.allSatisfy { $0.lane == Float(2.2 + 0 * 3.6 + -1.8 * 1) && $0.classRand >= 3 && $0.classRand < 4 })
        XCTAssertTrue(secondary.allSatisfy { $0.start == 2 && $0.count == 2 && $0.length == 5000 })
        // heading north (−z), the right-hand side is +x (east)
        for (i, c) in s.cars.enumerated() where !Self.nearEnd(s, i, 0, 0, 1) {
            XCTAssertEqual(s.position(ofCar: i, clockBlock: 0, clockRem: 0).x, c.lane, accuracy: 1e-3)
        }
    }

    func testDensityScalesCounts() {
        let path = [TrafficPath(cls: 0, flags: 0, pts: [0, 0, 10000, 0])]
        let s = TrafficSystem(paths: path, terrain: Self.flat, density: 0.25)
        var rng = LCG(seed: 12345)
        let counts = Self.expectedCounts(len: 10000, cls: 0, dirs: 2, density: 0.25, rng: &rng)
        XCTAssertEqual(s.cars.count, counts.reduce(0, +))
        let nominal: Double = 2 * 10 * 110 * 0.25 // two directions × 10 km × 110 cars/km × density
        XCTAssertEqual(Double(s.cars.count), nominal, accuracy: nominal * 0.3)
    }

    func testClosedRingHasNoFade() {
        // a 16-gon of radius 500 m, closed (last point = first point)
        var pts: [Float] = []
        for k in 0...16 {
            let a = Double(k % 16) / 16 * 2 * Double.pi
            pts += [Float(500 * cos(a)), Float(500 * sin(a))]
        }
        let ring = TrafficSystem(paths: [TrafficPath(cls: 2, flags: 1, pts: pts)], terrain: Self.flat)
        XCTAssertFalse(ring.cars.isEmpty)
        XCTAssertTrue(ring.cars.allSatisfy { $0.fade == 0 })
        XCTAssertEqual(Double(ring.pathPoints.last!.len), 16 * 2 * 500 * sin(Double.pi / 16), accuracy: 0.01)
        // an open arc: fade = min(60, 0.15·len)
        let arc = TrafficSystem(paths: [TrafficPath(cls: 2, flags: 1, pts: Array(pts.prefix(8)))], terrain: Self.flat)
        let len = Double(arc.pathPoints.last!.len)
        XCTAssertTrue(arc.cars.allSatisfy { $0.fade == Float(min(60, 0.15 * len)) })
        // a short open path fades over 15 % of its length
        let short = TrafficSystem(paths: [TrafficPath(cls: 0, flags: 1, pts: [0, 0, 100, 0])], terrain: Self.flat)
        XCTAssertTrue(short.cars.allSatisfy { $0.fade == 15 })
        // On the ring the centre line is followed continuously, also through the closing point.
        // With a lane offset there is one jump, at the closing point: the shader (as in JS) does
        // not wrap the tangent of a closed path, so the heading turns there at once and the
        // offset point jumps by up to 2·|lane|·sin(turn / 2). (The current data/ has no closed paths.)
        var centre = ring
        for k in centre.cars.indices { centre.cars[k].lane = 0 }
        let first = SIMD2(ring.pathPoints[0].x, ring.pathPoints[0].z)
        let turn = 2 * Float.pi / 16
        for i in [0, ring.cars.count - 1] {
            let c = ring.cars[i]
            let bound = c.speed * 1.5 / 70 + 0.05
            var last = ring.position(ofCar: i, clockBlock: 0, clockRem: 0)
            var lastCentre = centre.position(ofCar: i, clockBlock: 0, clockRem: 0)
            var jumps = 0
            for k in 1...Int(Double(c.length / c.speed) * 70 * 1.2) {
                let (b, r) = Self.clock(Double(k) / 70)
                let p = ring.position(ofCar: i, clockBlock: b, clockRem: r)
                let q = centre.position(ofCar: i, clockBlock: b, clockRem: r)
                XCTAssertLessThan(simd_distance(q, lastCentre), bound, "car \(i), frame \(k)")
                if simd_distance(p, last) > bound {
                    jumps += 1
                    XCTAssertLessThan(simd_distance(SIMD2(q.x, q.z), first), 1, "car \(i), frame \(k)")
                    XCTAssertLessThan(simd_distance(p, last), 2 * abs(c.lane) * sin(turn / 2) + bound, "car \(i), frame \(k)")
                }
                last = p; lastCentre = q
            }
            XCTAssertLessThanOrEqual(jumps, 2) // at most once per lap (1.2 laps)
        }
    }

    func testShortPathGetsPointsButNoCars() {
        let s = TrafficSystem(paths: [TrafficPath(cls: 0, flags: 0, pts: [0, 0, 30, 0, 50, 0]),
                                      TrafficPath(cls: 0, flags: 1, pts: [0, 100, 1000, 100])], terrain: Self.flat)
        XCTAssertEqual(s.pathPoints.count, 5)
        XCTAssertEqual(s.pathPoints.map(\.len), [0, 30, 50, 0, 1000])
        XCTAssertEqual(s.pathPoints[3].z, -100)
        // the short path draws no random numbers: the second path's cars are as if it were alone
        var rng = LCG(seed: 12345)
        XCTAssertEqual(s.cars.count, Self.expectedCounts(len: 1000, cls: 0, dirs: 1, rng: &rng)[0])
        XCTAssertTrue(s.cars.allSatisfy { $0.start == 3 && $0.count == 2 })
    }

    func testPathShorterThanWaveMinimumHasNoWaves() {
        let s = TrafficSystem(paths: [TrafficPath(cls: 0, flags: 0, pts: [0, 0, 500, 0])], terrain: Self.flat)
        XCTAssertFalse(s.cars.isEmpty)
        XCTAssertTrue(s.cars.allSatisfy { $0.waves == 0 && $0.waveAmp == 0 && $0.stepWave == 0 })
        // without waves a car moves at exactly its speed along a straight road
        for (i, c) in s.cars.enumerated() {
            let f0 = s.flow(ofCar: i, clockBlock: 3, clockRem: 10), f1 = s.flow(ofCar: i, clockBlock: 3, clockRem: 11)
            if f1.u < f0.u { continue } // wrapped round the end
            let d = s.position(ofCar: i, clockBlock: 3, clockRem: 11) - s.position(ofCar: i, clockBlock: 3, clockRem: 10)
            XCTAssertEqual(d.x, c.dir * c.speed, accuracy: 2e-3)
        }
    }

    func testBlockStep() {
        XCTAssertEqual(TrafficSystem.blockStep(0), 0)
        XCTAssertEqual(TrafficSystem.blockStep(0.25 / 64), 1 << 30)
        XCTAssertEqual(TrafficSystem.blockStep(1.0 / 64), 0)          // a whole cycle per block
        XCTAssertEqual(TrafficSystem.blockStep(1.5 / 64), 1 << 31)
        // 20 m/s on 1 km: 1.28 cycles per block
        let r: Float = 20 / 1000
        XCTAssertEqual(Double(TrafficSystem.blockStep(r)), (64 * Double(r) - 1) * 4294967296, accuracy: 0.5)
    }
}
