// swift-tools-version: 6.2
import PackageDescription

// All player logic lives here, one library target per module from the
// engineering design. The app targets in App/ are thin SwiftUI shells.
let package = Package(
    name: "PlayerKit",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "MediaSource", targets: ["MediaSource"]),
        .library(name: "MediaProbe", targets: ["MediaProbe"]),
        .library(name: "LensKit", targets: ["LensKit"]),
        .library(name: "ProjectionMath", targets: ["ProjectionMath"]),
        .library(name: "ViewControl", targets: ["ViewControl"]),
        .library(name: "PlaybackEngine", targets: ["PlaybackEngine"]),
        .library(name: "SphereRenderer", targets: ["SphereRenderer"]),
        .executable(name: "spike", targets: ["Spike"]),
    ],
    targets: [
        // Where bytes come from. Only this module touches paths and FileManager.
        .target(name: "MediaSource"),
        // MP4 box parsing and format detection -> MediaDescriptor.
        .target(name: "MediaProbe", dependencies: ["MediaSource"]),
        // Per-model lens profiles (bundled JSON) and the fisheye lens model.
        .target(name: "LensKit", dependencies: ["MediaProbe"], resources: [.process("Profiles")]),
        // C header shared by Swift and the Metal shader so both use one layout.
        .target(name: "RendererShared"),
        // Pure-Swift mirror of the shader maths, unit tested without a GPU.
        .target(name: "ProjectionMath", dependencies: ["LensKit", "MediaProbe", "RendererShared"]),
        // Camera state, drag/pinch/keys, inertia, gyro.
        .target(name: "ViewControl"),
        // Clock, decode back-ends A, B1, B2, decode benchmark.
        .target(name: "PlaybackEngine", dependencies: ["MediaSource", "MediaProbe"]),
        // MTKView host and the projection shader.
        .target(
            name: "SphereRenderer",
            dependencies: ["ProjectionMath", "ViewControl", "PlaybackEngine", "RendererShared"],
            resources: [.process("Shaders")]
        ),
        // Phase 0 command-line spike: probe files and benchmark dual-lens decode.
        .executableTarget(name: "Spike", dependencies: ["MediaSource", "MediaProbe", "PlaybackEngine", "LensKit"]),

        .testTarget(name: "MediaSourceTests", dependencies: ["MediaSource"]),
        .testTarget(name: "MediaProbeTests", dependencies: ["MediaProbe", "MediaSource"]),
        .testTarget(name: "LensKitTests", dependencies: ["LensKit"]),
        .testTarget(name: "ProjectionMathTests", dependencies: ["ProjectionMath", "LensKit"]),
        .testTarget(name: "ViewControlTests", dependencies: ["ViewControl"]),
    ],
    swiftLanguageModes: [.v6]
)
