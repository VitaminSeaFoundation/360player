import AVFoundation
import CoreVideo
import QuartzCore

/// Back-ends A and B1: AVPlayer owns the clock, audio, seeking and (later) network buffering.
/// For B1 a custom compositor packs both lens tracks into one side-by-side frame.
@MainActor
public final class PlayerBackend: FrameProvider {
    public let kind: BackendKind
    public let player: AVPlayer
    private let item: AVPlayerItem
    private let output: AVPlayerItemVideoOutput
    public private(set) var droppedFrames = 0
    private var lastPTS: CMTime = .invalid

    /// Opens a clip. For `.compositor`, `lensTrackIDs` names the front and back lens tracks.
    public init(asset: AVURLAsset, kind: BackendKind, lensTrackIDs: (Int32, Int32)? = nil) async throws {
        precondition(kind != .dualReader)
        self.kind = kind
        let item = AVPlayerItem(asset: asset)
        if kind == .compositor, let ids = lensTrackIDs {
            item.videoComposition = try await DualLensComposition.make(asset: asset, front: ids.0, back: ids.1)
            // Seeking waits for the compositor so it never shows a stale pack (forum-reported nil frames).
            item.seekingWaitsForVideoCompositionRendering = true
        }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: PixelFormat.attributes())
        item.add(output)
        self.item = item
        self.output = output
        self.player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = false
    }

    public var duration: CMTime { item.duration }
    public var currentTime: CMTime { player.currentTime() }
    public var isPlaying: Bool { player.rate != 0 }

    public func play() { player.play() }
    public func pause() { player.pause() }

    public func seek(to time: CMTime, exact: Bool) async {
        let tolerance: CMTime = exact ? .zero : .positiveInfinity
        await player.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance)
    }

    public func frame(forHostTime hostTime: CFTimeInterval) -> DecodedFrame? {
        let itemTime = output.itemTime(forHostTime: hostTime)
        guard output.hasNewPixelBuffer(forItemTime: itemTime) else {
            if isPlaying, lastPTS.isValid, CMTimeCompare(itemTime, lastPTS) > 0,
               CMTimeGetSeconds(CMTimeSubtract(itemTime, lastPTS)) > 1.5 / max(1, nominalFrameRate) {
                droppedFrames += 1
            }
            return nil
        }
        var displayTime = CMTime.invalid
        guard let buffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: &displayTime) else { return nil }
        lastPTS = displayTime
        return DecodedFrame(buffers: [buffer], presentationTime: displayTime)
    }

    /// Set by the owner after loading the track; used only for the dropped-frame estimate.
    public var nominalFrameRate: Double = 30
}
