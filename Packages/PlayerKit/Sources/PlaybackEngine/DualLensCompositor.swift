import AVFoundation
import CoreVideo
import Metal

/// Engine B1: an AVVideoComposition that hands both lens frames, time-aligned by AVFoundation,
/// to `DualLensCompositor`, which packs them side by side (front left, back right) with a Metal blit.
public enum DualLensComposition {
    public static func make(asset: AVAsset, front: Int32, back: Int32) async throws -> AVVideoComposition {
        guard let frontTrack = try await asset.loadTrack(withTrackID: front),
              let backTrack = try await asset.loadTrack(withTrackID: back) else {
            throw EngineError.missingTrack
        }
        let (size, rate) = try await frontTrack.load(.naturalSize, .nominalFrameRate)
        _ = backTrack
        let duration = try await asset.load(.duration)

        let composition = AVMutableVideoComposition()
        composition.customVideoCompositorClass = DualLensCompositor.self
        composition.renderSize = CGSize(width: size.width * 2, height: size.height)
        let fps = rate > 0 ? rate : 30
        composition.frameDuration = CMTime(value: 1000, timescale: CMTimeScale((fps * 1000).rounded()))
        composition.instructions = [DualLensInstruction(timeRange: CMTimeRange(start: .zero, duration: duration),
                                                        front: front, back: back)]
        return composition
    }
}

public enum EngineError: Error, Sendable {
    case missingTrack
    case noVideoTrack
    case readerFailed(String)
    case metalUnavailable
}

final class DualLensInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let front: CMPersistentTrackID
    let back: CMPersistentTrackID

    init(timeRange: CMTimeRange, front: CMPersistentTrackID, back: CMPersistentTrackID) {
        self.timeRange = timeRange
        self.front = front
        self.back = back
        self.requiredSourceTrackIDs = [NSNumber(value: front), NSNumber(value: back)]
    }
}

final class DualLensCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let device = MTLCreateSystemDefaultDevice()
    private lazy var queue = device?.makeCommandQueue()
    private var textureCache: CVMetalTextureCache?
    private let lock = NSLock()
    /// Last good pack, reused when a source frame is missing during seeks.
    private var lastOutput: CVPixelBuffer?

    override init() {
        super.init()
        if let device {
            CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)
        }
    }

    var sourcePixelBufferAttributes: [String: any Sendable]? { PixelFormat.attributes() }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { PixelFormat.attributes() }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? DualLensInstruction else {
            request.finish(with: NSError(domain: "DualLensCompositor", code: 1))
            return
        }
        guard let front = request.sourceFrame(byTrackID: instruction.front),
              let back = request.sourceFrame(byTrackID: instruction.back),
              let out = request.renderContext.newPixelBuffer() else {
            lock.lock(); let last = lastOutput; lock.unlock()
            if let last {
                request.finish(withComposedVideoFrame: last)
            } else {
                request.finish(with: NSError(domain: "DualLensCompositor", code: 2))
            }
            return
        }
        guard let queue, let cache = textureCache, let commandBuffer = queue.makeCommandBuffer(),
              let blit = commandBuffer.makeBlitCommandEncoder() else {
            request.finish(with: NSError(domain: "DualLensCompositor", code: 3))
            return
        }
        var keepAlive: [CVMetalTexture] = []
        func texture(_ buffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat) -> MTLTexture? {
            let w = CVPixelBufferGetWidthOfPlane(buffer, plane)
            let h = CVPixelBufferGetHeightOfPlane(buffer, plane)
            var cv: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, format, w, h, plane, &cv)
            guard let cv else { return nil }
            keepAlive.append(cv)
            return CVMetalTextureGetTexture(cv)
        }
        for (plane, format) in [(0, MTLPixelFormat.r8Unorm), (1, MTLPixelFormat.rg8Unorm)] {
            guard let f = texture(front, plane: plane, format: format),
                  let b = texture(back, plane: plane, format: format),
                  let o = texture(out, plane: plane, format: format) else { continue }
            let size = MTLSize(width: min(f.width, o.width / 2), height: min(f.height, o.height), depth: 1)
            blit.copy(from: f, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: size,
                      to: o, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            blit.copy(from: b, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: size,
                      to: o, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: o.width / 2, y: 0, z: 0))
        }
        blit.endEncoding()
        let boxed = UncheckedBox(value: (request, out, keepAlive))
        commandBuffer.addCompletedHandler { [weak self] _ in
            let (request, out, _) = boxed.value
            if let self { self.lock.lock(); self.lastOutput = out; self.lock.unlock() }
            request.finish(withComposedVideoFrame: out)
        }
        commandBuffer.commit()
    }

    func cancelAllPendingVideoCompositionRequests() {}
}
