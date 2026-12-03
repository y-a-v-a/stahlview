// swift-tools-version: 5.10
import PackageDescription

// Case Study House Nº 22 — the native macOS build.
//   StahlCore    everything that is not GPU: config, data decoding, timeline, geometry builders
//   StahlRender  the Metal renderer (shaders are compiled from source at launch: no resource bundle)
//   StahlView    the AppKit application
let package = Package(
    name: "StahlView",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "StahlView", targets: ["StahlView"]),
        .library(name: "StahlCore", targets: ["StahlCore"]),
        .library(name: "StahlRender", targets: ["StahlRender"]),
    ],
    targets: [
        .target(name: "StahlCore"),
        .target(name: "StahlRender", dependencies: ["StahlCore"]),
        .executableTarget(name: "StahlView", dependencies: ["StahlCore", "StahlRender"]),
        .testTarget(name: "StahlCoreTests", dependencies: ["StahlCore"]),
        .testTarget(name: "StahlRenderTests", dependencies: ["StahlCore", "StahlRender"]),
    ]
)
