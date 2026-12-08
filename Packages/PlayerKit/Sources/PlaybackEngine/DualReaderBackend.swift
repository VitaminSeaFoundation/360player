import AVFoundation
import CoreVideo
import QuartzCore

/// Engine B2: one AVAssetReader with an output per lens track, decoded on a background thread
/// into a small ring of paired frames, played against our own host-time clock.
/// Spike scope: no audio yet (AVSampleBufferAudioRenderer + render synchronizer come after the gate).
@MainActor
public final class DualReaderBackend: FrameProvider {
    public let kind = BackendKind.dualReader
    public let duration: CMTime
    public private(set) var droppedFrames = 0
    private let asset: AVURLAsset
    private let trackIDs: (Int32, Int32)
    private var decoder: PairDecoder?
    // Clock: media time = anchorMedia + (host - anchorHost) while playing.
    private var anchorHost: CFTimeInterval = 0
    private var anchorMedia: Double = 0
    public private(set) var isPlaying = false
    private var lastShown: Double = -1
    private let frameInterval: Double

    public init(asset: AVURLAsset, lensTrackIDs: (Int32, Int32)) async throws {
        self.asset = asset
        self.trackIDs = lensTrackIDs
        self.duration = try await asset.load(.duration)
        guard let track = try await asset.loadTrack(withTrackID: lensTrackIDs.0) else { throw EngineError.missingTrack }
        let rate = try await track.load(.nominalFrameRate)
        frameInterval = 1 / Double(rate > 0 ? rate : 30)
        try await restart(at: .zero)
    }

    public var currentTime: CMTime { CMTime(seconds: mediaTime(at: CACurrentMediaTime()), preferredTimescale: 600) }

    private func mediaTime(at host: CFTimeInterval) -> Double {
        isPlaying ? anchorMedia + (host - anchorHost) : anchorMedia
    }

    public func play() {
        guard !isPlaying else { return }
        anchorHost = CACurrentMediaTime()
        isPlaying = true
    }

    public func pause() {
        guard isPlaying else { return }
        anchorMedia = mediaTime(at: CACurrentMediaTime())
        isPlaying = false
    }

    public func seek(to time: CMTime, exact: Bool) async {
        anchorMedia = CMTimeGetSeconds(time)
        anchorHost = CACurrentMediaTime()
        lastShown = -1
        try? await restart(at: time)
    }

    private func restart(at time: CMTime) async throws {
        decoder?.stop()
        let tracks = try await (asset.loadTrack(withTrackID: trackIDs.0), asset.loadTrack(withTrackID: trackIDs.1))
        guard let a = tracks.0, let b = tracks.1 else { throw EngineError.missingTrack }
        let d = try PairDecoder(asset: asset, front: a, back: b, start: time, capacity: 6)
        d.start()
        decoder = d
    }

    public func frame(forHostTime hostTime: CFTimeInterval) -> DecodedFrame? {
        guard let decoder else { return nil }
        let now = mediaTime(at: hostTime)
        guard let frame = decoder.take(upTo: now) else {
            if isPlaying, lastShown >= 0, now - lastShown > 1.5 * frameInterval { droppedFrames += 1 }
            return nil
        }
        let pts = CMTimeGetSeconds(frame.presentationTime)
        if pts == lastShown { return nil }
        lastShown = pts
        return frame
    }
}

/// Background decode loop for two lens tracks. Thread-safe ring buffer of paired frames.
final class PairDecoder: @unchecked Sendable {
    private let reader: AVAssetReader
    private let frontOut: AVAssetReaderTrackOutput
    private let backOut: AVAssetReaderTrackOutput
    private let capacity: Int
    private let condition = NSCondition()
    private var ring: [DecodedFrame] = []
    private var stopped = false
    private var thread: Thread?

    init(asset: AVAsset, front: AVAssetTrack, back: AVAssetTrack, start: CMTime, capacity: Int) throws {
        reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: start, duration: .positiveInfinity)
        let settings = PixelFormat.attributes() as [String: Any]
        frontOut = AVAssetReaderTrackOutput(track: front, outputSettings: settings)
        backOut = AVAssetReaderTrackOutput(track: back, outputSettings: settings)
        frontOut.alwaysCopiesSampleData = false
        backOut.alwaysCopiesSampleData = false
        reader.add(frontOut)
        reader.add(backOut)
        self.capacity = capacity
    }

    func start() {
        guard reader.startReading() else { return }
        let t = Thread { [self] in run() }
        t.name = "PairDecoder"
        t.qualityOfService = .userInteractive
        thread = t
        t.start()
    }

    func stop() {
        condition.lock()
        stopped = true
        condition.broadcast()
        condition.unlock()
        reader.cancelReading()
    }

    private func run() {
        while true {
            condition.lock()
            while ring.count >= capacity && !stopped { condition.wait() }
            let done = stopped
            condition.unlock()
            if done { return }
            guard let a = frontOut.copyNextSampleBuffer(), let b = backOut.copyNextSampleBuffer(),
                  let pa = CMSampleBufferGetImageBuffer(a), let pb = CMSampleBufferGetImageBuffer(b) else { return }
            // Both lenses come from one camera clock; PTS should match exactly. Log if not (spike check).
            let ta = CMSampleBufferGetPresentationTimeStamp(a), tb = CMSampleBufferGetPresentationTimeStamp(b)
            if CMTimeCompare(ta, tb) != 0 {
                NSLog("PairDecoder: lens PTS mismatch %.4f vs %.4f", CMTimeGetSeconds(ta), CMTimeGetSeconds(tb))
            }
            condition.lock()
            ring.append(DecodedFrame(buffers: [pa, pb], presentationTime: ta))
            condition.unlock()
        }
    }

    /// Newest frame with PTS <= `time`, dropping older ones. Nil when the next frame is still in the future.
    func take(upTo time: Double) -> DecodedFrame? {
        condition.lock()
        defer { condition.unlock() }
        var result: DecodedFrame?
        while let first = ring.first, CMTimeGetSeconds(first.presentationTime) <= time + 0.002 {
            result = ring.removeFirst()
        }
        if result != nil { condition.broadcast() }
        return result
    }
}
