// Vertex layouts shared by the geometry builders (StahlCore) and the Metal shaders
// (StahlRender). The shaders read these straight out of buffers by vertex id, with
// packed MSL structs of exactly these layouts — the sizes are asserted in the tests.
import Foundation

/// One city light. 20 bytes.
public struct LightVertex: Equatable {
    public var x, y, z: Float              // scene position (x = e, y = up, z = −n), before earth curvature
    public var kind, weight, r1, r2: UInt8 // kind 0…16, weight (16 = 1.0), two random bytes
    public var cr, cg, cb, ca: UInt8       // sqrt-encoded linear rgb; a = bit7 sodium | 7-bit random
    public init(x: Float, y: Float, z: Float, kind: UInt8, weight: UInt8, r1: UInt8, r2: UInt8, cr: UInt8, cg: UInt8, cb: UInt8, ca: UInt8) {
        self.x = x; self.y = y; self.z = z; self.kind = kind; self.weight = weight; self.r1 = r1; self.r2 = r2
        self.cr = cr; self.cg = cg; self.cb = cb; self.ca = ca
    }
}

/// Terrain: position only. 12 bytes. y is the raw elevation (the shader clamps the sea to 0).
public struct TerrainVertex: Equatable {
    public var x, y, z: Float
    public init(x: Float, y: Float, z: Float) { self.x = x; self.y = y; self.z = z }
}

/// Building body. 20 bytes.
public struct BuildingVertex: Equatable {
    public var x, y, z: Float
    public var nx, ny, nz: Int8            // normal × 127
    public var tone: Int8                  // per-building tone 0…127
    public var ground: Float               // lowest ground elevation under the building
    public init(x: Float, y: Float, z: Float, nx: Int8, ny: Int8, nz: Int8, tone: Int8, ground: Float) {
        self.x = x; self.y = y; self.z = z; self.nx = nx; self.ny = ny; self.nz = nz; self.tone = tone; self.ground = ground
    }
}

/// The house (house-local frame). 28 bytes.
public struct HouseVertex: Equatable {
    public var x, y, z: Float
    public var nx, ny, nz: Float
    public var material: Float             // HouseMaterial raw value
    public init(x: Float, y: Float, z: Float, nx: Float, ny: Float, nz: Float, material: Float) {
        self.x = x; self.y = y; self.z = z; self.nx = nx; self.ny = ny; self.nz = nz; self.material = material
    }
}

/// A point of a traffic path. 16 bytes: scene position and cumulative length along the path.
public struct PathPoint: Equatable {
    public var x, y, z, len: Float
    public init(x: Float, y: Float, z: Float, len: Float) { self.x = x; self.y = y; self.z = z; self.len = len }
}

/// One car. 56 bytes.
public struct CarVertex: Equatable {
    public var start, count, length, dir: Float        // first path point index, point count, path length (m), ±1
    public var phase, speed, lane, classRand: Float    // phase 0…1, m/s, lane offset (m), class + rand (rand in the fraction)
    public var waves, wavePhase, waveAmp, fade: Float  // waves along the path (0 = none), phase (cycles), m per unit jam, end fade (m)
    public var stepFlow, stepWave: UInt32              // cycles gained per clock block as 32-bit fractions
    public init(start: Float, count: Float, length: Float, dir: Float, phase: Float, speed: Float, lane: Float, classRand: Float,
                waves: Float, wavePhase: Float, waveAmp: Float, fade: Float, stepFlow: UInt32, stepWave: UInt32) {
        self.start = start; self.count = count; self.length = length; self.dir = dir
        self.phase = phase; self.speed = speed; self.lane = lane; self.classRand = classRand
        self.waves = waves; self.wavePhase = wavePhase; self.waveAmp = waveAmp; self.fade = fade
        self.stepFlow = stepFlow; self.stepWave = stepWave
    }
}

/// An aircraft light. 28 bytes: position, HDR color, glow size (m).
public struct AircraftVertex: Equatable {
    public var x, y, z: Float
    public var r, g, b: Float
    public var sigma: Float
    public init(x: Float, y: Float, z: Float, r: Float, g: Float, b: Float, sigma: Float) {
        self.x = x; self.y = y; self.z = z; self.r = r; self.g = g; self.b = b; self.sigma = sigma
    }
    public static let off = AircraftVertex(x: 0, y: 0, z: 0, r: 0, g: 0, b: 0, sigma: 1)
}

/// A star. 20 bytes: unit direction, visual magnitude, a random number.
public struct StarVertex: Equatable {
    public var x, y, z: Float
    public var mag, rnd: Float
    public init(x: Float, y: Float, z: Float, mag: Float, rnd: Float) { self.x = x; self.y = y; self.z = z; self.mag = mag; self.rnd = rnd }
}

/// A contiguous range of a draw (vertices for points, indices for meshes) with its bounds, for culling.
public struct DrawRange: Equatable {
    public var start: Int
    public var count: Int
    public var bounds: BoundingSphere
    public init(start: Int, count: Int, bounds: BoundingSphere) { self.start = start; self.count = count; self.bounds = bounds }
}

/// Position-only vertices (glass panes, the pool surface).
public typealias PositionVertex = TerrainVertex
