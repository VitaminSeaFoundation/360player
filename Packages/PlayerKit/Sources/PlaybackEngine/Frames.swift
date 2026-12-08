import AVFoundation
import CoreVideo

/// One displayable frame: one pixel buffer (single track or packed) or two (one per lens).
public struct DecodedFrame: @unchecked Sendable {
    public var buffers: [CVPixelBuffer]
    public var presentationTime: CMTime

    public init(buffers: [CVPixelBuffer], presentationTime: CMTime) {
        self.buffers = buffers
        self.presentationTime = presentationTime
    }
}

/// Which decode path plays a clip. The spike compares B1 and B2 for camera originals.
public enum BackendKind: String, Sendable, CaseIterable, Identifiable {
    /// AVPlayer + AVPlayerItemVideoOutput, first video track only.
    case singleTrack = "A"
    /// AVPlayer + custom compositor packing both lens tracks side by side.
    case compositor = "B1"
    /// Own AVAssetReader for both lens tracks, own clock, no audio yet.
    case dualReader = "B2"

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .singleTrack: "A · AVPlayer"
        case .compositor: "B1 · compositor"
        case .dualReader: "B2 · own readers"
        }
    }
}

/// Pull-based frame source the renderer asks once per display tick.
@MainActor
public protocol FrameProvider: AnyObject {
    var kind: BackendKind { get }
    var duration: CMTime { get }
    var currentTime: CMTime { get }
    var isPlaying: Bool { get }
    /// Frames dropped since the last reset (the renderer asked for a new frame and none was ready).
    var droppedFrames: Int { get }
    func play()
    func pause()
    func seek(to time: CMTime, exact: Bool) async
    /// The frame to show at `hostTime` (CACurrentMediaTime clock), or nil to keep the last one.
    func frame(forHostTime hostTime: CFTimeInterval) -> DecodedFrame?
}

/// Pixel buffer settings used by every back-end: bi-planar 4:2:0 that Metal can sample directly.
public enum PixelFormat {
    public static let videoRange8: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

    public static func attributes(_ format: OSType = videoRange8) -> [String: any Sendable] {
        [
            kCVPixelBufferPixelFormatTypeKey as String: format,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: any Sendable](),
        ]
    }
}

struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
}
