import Foundation

/// How the source frame maps onto the sphere. The renderer only reads this.
public enum SourceLayout: Sendable, Equatable {
    /// Full 360x180 equirectangular frame.
    case equirect
    /// 180x180 half-equirect (VR180); left eye only per Suki's decision.
    case halfEquirect
    /// Two fisheye lenses, back to back.
    case dualFisheye(FisheyePacking)
    /// Not a 360 file: shown flat on a plane.
    case flat
}

public enum FisheyePacking: Sendable, Equatable {
    /// One video track per lens in the same file (DJI .OSV, Insta360 X4+ .INSV).
    case twoTracks(frontTrackID: Int32, backTrackID: Int32)
    /// Both lens circles side by side in one frame (Insta360 .LRV, or our B1 compositor output).
    case sideBySide(frontIsLeft: Bool)
    /// One file per lens (Insta360 X3 and older).
    case twoFiles
}

public enum StereoMode: Sendable, Equatable {
    case mono
    case topBottom
    case sideBySide
    /// MV-HEVC: base layer is the left eye.
    case multiview
}

/// Cameras we ship profiles for. Models without test footage are still listed
/// (Suki: ship them in 1.0 with untested profiles).
public enum CameraModel: String, Sendable, Codable, CaseIterable {
    case djiAvata360 = "dji-avata-360"
    case djiOsmo360 = "dji-osmo-360"
    case insta360X5 = "insta360-x5"
    case insta360X6 = "insta360-x6"
    case insta360X4 = "insta360-x4"
    case insta360X3 = "insta360-x3"
    case insta360OneX2 = "insta360-one-x2"
    case genericInsta360 = "insta360-generic"
    case genericDJI = "dji-generic"
    case genericDualFisheye = "generic-dual-fisheye"

    public var displayName: String {
        switch self {
        case .djiAvata360: "DJI Avata 360"
        case .djiOsmo360: "DJI Osmo 360"
        case .insta360X5: "Insta360 X5"
        case .insta360X6: "Insta360 X6"
        case .insta360X4: "Insta360 X4"
        case .insta360X3: "Insta360 X3"
        case .insta360OneX2: "Insta360 ONE X2"
        case .genericInsta360: "Insta360"
        case .genericDJI: "DJI"
        case .genericDualFisheye: "Dual fisheye"
        }
    }
}

public struct VideoTrackInfo: Sendable, Equatable {
    public var trackID: Int32
    public var codec: String            // four-char code, e.g. "hvc1"
    public var width: Int
    public var height: Int
    public var timescale: UInt32
    public var duration: UInt64
    public var sphericalV2: SphericalV2?
    public var stereo3D: StereoMode?
    public var hasMultiviewExtension: Bool
    public var appleProjection: String?  // APMP 'prji' projection kind, when present

    public var durationSeconds: Double {
        timescale == 0 ? 0 : Double(duration) / Double(timescale)
    }
}

/// Google Spherical Video V2 metadata (sv3d box).
public struct SphericalV2: Sendable, Equatable {
    public enum Projection: Sendable, Equatable { case equirect, cubemap, mesh, unknown(String) }
    public var projection: Projection
    public var yawDegrees: Double
    public var pitchDegrees: Double
    public var rollDegrees: Double
    /// Equirect crop bounds as fractions (top, bottom, left, right).
    public var bounds: (Double, Double, Double, Double)

    public static func == (a: SphericalV2, b: SphericalV2) -> Bool {
        a.projection == b.projection && a.yawDegrees == b.yawDegrees && a.pitchDegrees == b.pitchDegrees
            && a.rollDegrees == b.rollDegrees && a.bounds == b.bounds
    }
}

/// Everything downstream needs to know about a clip.
public struct MediaDescriptor: Sendable, Equatable {
    public var layout: SourceLayout
    public var stereo: StereoMode
    public var camera: CameraModel?
    public var videoTracks: [VideoTrackInfo]
    public var durationSeconds: Double
    public var captureDate: Date?
    /// Initial view rotation in degrees (from file metadata, or 0).
    public var initialYawDegrees: Double
    public var initialPitchDegrees: Double
    public var isProxy: Bool
    /// Human-readable trail of why detection picked this layout (shown in file info, logged in the spike).
    public var reason: String

    public init(layout: SourceLayout, stereo: StereoMode = .mono, camera: CameraModel? = nil,
                videoTracks: [VideoTrackInfo] = [], durationSeconds: Double = 0, captureDate: Date? = nil,
                initialYawDegrees: Double = 0, initialPitchDegrees: Double = 0, isProxy: Bool = false,
                reason: String) {
        self.layout = layout
        self.stereo = stereo
        self.camera = camera
        self.videoTracks = videoTracks
        self.durationSeconds = durationSeconds
        self.captureDate = captureDate
        self.initialYawDegrees = initialYawDegrees
        self.initialPitchDegrees = initialPitchDegrees
        self.isProxy = isProxy
        self.reason = reason
    }
}
