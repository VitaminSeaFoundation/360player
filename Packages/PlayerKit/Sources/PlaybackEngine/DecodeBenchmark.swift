import AVFoundation
import Darwin
import QuartzCore

/// Phase 0 spike: decode a clip as fast as possible through one back-end's decode path and
/// report sustained throughput. Real-time factor >= 1 means the device keeps up with playback.
public struct BenchmarkResult: Sendable, CustomStringConvertible {
    public var kind: BackendKind
    public var frames: Int
    public var seconds: Double
    public var nominalFrameRate: Double
    public var firstFrameSeconds: Double
    public var peakResidentMB: Double
    public var width: Int
    public var height: Int
    public var lensPTSMismatches: Int

    public var fps: Double { seconds > 0 ? Double(frames) / seconds : 0 }
    public var realtimeFactor: Double { nominalFrameRate > 0 ? fps / nominalFrameRate : 0 }

    public var description: String {
        String(format: "%@  %dx%d  %d frames in %.2fs = %.1f fps (%.2fx real time @ %.2f fps)  first frame %.0f ms  peak RSS %.0f MB  PTS mismatches %d",
               kind.label, width, height, frames, seconds, fps, realtimeFactor, nominalFrameRate,
               firstFrameSeconds * 1000, peakResidentMB, lensPTSMismatches)
    }
}

public enum DecodeBenchmark {
    /// - Parameters:
    ///   - kind: `.singleTrack` decodes the first video track; `.dualReader` both lens tracks with
    ///     two track outputs (B2); `.compositor` both through the B1 packing compositor.
    ///   - maxSeconds: stop after this much media time.
    public static func run(url: URL, kind: BackendKind, maxSeconds: Double = 10,
                           lensTrackIDs: (Int32, Int32)? = nil) async throws -> BenchmarkResult {
        let opened = CACurrentMediaTime()
        let asset = MediaAsset.make(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let first = tracks.first else { throw EngineError.noVideoTrack }
        let (size, rate) = try await first.load(.naturalSize, .nominalFrameRate)
        let ids = lensTrackIDs ?? (tracks.count >= 2 ? (tracks[0].trackID, tracks[1].trackID) : (first.trackID, first.trackID))

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: maxSeconds, preferredTimescale: 600))
        let settings = PixelFormat.attributes() as [String: Any]
        var outputs: [AVAssetReaderOutput] = []
        var width = Int(size.width), height = Int(size.height)

        switch kind {
        case .singleTrack:
            outputs = [AVAssetReaderTrackOutput(track: first, outputSettings: settings)]
        case .dualReader:
            guard let a = try await asset.loadTrack(withTrackID: ids.0),
                  let b = try await asset.loadTrack(withTrackID: ids.1), a != b else { throw EngineError.missingTrack }
            outputs = [AVAssetReaderTrackOutput(track: a, outputSettings: settings),
                       AVAssetReaderTrackOutput(track: b, outputSettings: settings)]
        case .compositor:
            guard let a = try await asset.loadTrack(withTrackID: ids.0),
                  let b = try await asset.loadTrack(withTrackID: ids.1), a != b else { throw EngineError.missingTrack }
            let out = AVAssetReaderVideoCompositionOutput(videoTracks: [a, b], videoSettings: settings)
            out.videoComposition = try await DualLensComposition.make(asset: asset, front: ids.0, back: ids.1)
            outputs = [out]
            width *= 2
        }
        for o in outputs {
            o.alwaysCopiesSampleData = false
            reader.add(o)
        }
        guard reader.startReading() else {
            throw EngineError.readerFailed(reader.error?.localizedDescription ?? "startReading failed")
        }

        let boxed = UncheckedBox(value: (reader, outputs))
        return try await Task.detached(priority: .userInitiated) {
            let (reader, outputs) = boxed.value
            var frames = 0
            var firstFrame: Double = 0
            var mismatches = 0
            var peak = residentMB()
            let start = CACurrentMediaTime()
            loop: while true {
                var pts: [CMTime] = []
                for o in outputs {
                    guard let sample = o.copyNextSampleBuffer() else { break loop }
                    if CMSampleBufferGetImageBuffer(sample) == nil { continue loop }
                    pts.append(CMSampleBufferGetPresentationTimeStamp(sample))
                }
                if pts.count == 2, CMTimeCompare(pts[0], pts[1]) != 0 { mismatches += 1 }
                if frames == 0 { firstFrame = CACurrentMediaTime() - opened }
                frames += 1
                if frames % 30 == 0 { peak = max(peak, residentMB()) }
            }
            if reader.status == .failed {
                throw EngineError.readerFailed(reader.error?.localizedDescription ?? "reader failed")
            }
            let seconds = CACurrentMediaTime() - start
            return BenchmarkResult(kind: kind, frames: frames, seconds: seconds, nominalFrameRate: Double(rate),
                                   firstFrameSeconds: firstFrame, peakResidentMB: max(peak, residentMB()),
                                   width: width, height: height, lensPTSMismatches: mismatches)
        }.value
    }

    /// Current resident memory of this process, MB.
    public static func residentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }
}

private func residentMB() -> Double { DecodeBenchmark.residentMB() }
