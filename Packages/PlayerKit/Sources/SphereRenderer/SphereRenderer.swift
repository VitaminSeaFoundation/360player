import CoreVideo
import LensKit
import MediaProbe
import Metal
import MetalKit
import PlaybackEngine
import ProjectionMath
import QuartzCore
import RendererShared
import ViewControl

/// Draws the current frame through the projection shader, once per display tick.
/// Spike: runs as an MTKView delegate on the main thread. The design moves this to the
/// display link's render thread once the gate is passed.
@MainActor
public final class SphereRenderer: NSObject, @preconcurrency MTKViewDelegate {
    public let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var textureCache: CVMetalTextureCache?

    public var frameProvider: (any FrameProvider)?
    public var descriptor: MediaDescriptor?
    public var profile: CameraProfile = .genericDualFisheye
    public var viewMode: UniformBuilder.ViewMode = .perspective
    public let look: LookController

    private var currentFrame: DecodedFrame?
    private var lastDraw: CFTimeInterval = 0

    /// Rolling stats for the spike overlay.
    public private(set) var stats = RenderStats()

    public init?(look: LookController) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = try? device.makeDefaultLibrary(bundle: .module) else { return nil }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "sphere_vertex")
        desc.fragmentFunction = library.makeFunction(name: "sphere_fragment")
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: desc) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        self.look = look
        super.init()
        CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)
    }

    public func configure(_ view: MTKView) {
        view.device = device
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 120
        view.clearColor = MTLClearColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1)
        view.delegate = self
    }

    /// Forget the current frame (new clip opened).
    public func reset() {
        currentFrame = nil
        stats = RenderStats()
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = lastDraw == 0 ? 1.0 / 60 : min(0.1, now - lastDraw)
        lastDraw = now

        if let provider = frameProvider, let next = provider.frame(forHostTime: now) {
            currentFrame = next
            stats.framesShown += 1
        }
        stats.droppedFrames = frameProvider?.droppedFrames ?? 0
        stats.tick(now: now)

        let camera = look.step(dt: Float(dt))
        guard let frame = currentFrame, let descriptor,
              let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commandBuffer = queue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            // Nothing to show yet: just clear.
            if let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
               let cb = queue.makeCommandBuffer(), let enc = cb.makeRenderCommandEncoder(descriptor: pass) {
                enc.endEncoding()
                cb.present(drawable)
                cb.commit()
            }
            return
        }

        var keepAlive: [CVMetalTexture] = []
        func planes(_ buffer: CVPixelBuffer) -> (MTLTexture, MTLTexture)? {
            let tenBit = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            guard let y = texture(buffer, plane: 0, format: tenBit ? .r16Unorm : .r8Unorm, keep: &keepAlive),
                  let c = texture(buffer, plane: 1, format: tenBit ? .rg16Unorm : .rg8Unorm, keep: &keepAlive) else { return nil }
            return (y, c)
        }
        guard let a = planes(frame.buffers[0]) else { encoder.endEncoding(); commandBuffer.commit(); return }
        let b = frame.buffers.count > 1 ? planes(frame.buffers[1]) : nil

        let size = view.drawableSize
        var uniforms = UniformBuilder.uniforms(
            descriptor: descriptor, profile: profile, cameraToWorld: camera.cameraToWorld,
            verticalFovDegrees: Double(camera.fov) * 180 / .pi,
            aspect: Float(size.width / max(1, size.height)), viewMode: viewMode,
            matrix: Self.matrixCode(frame.buffers[0]))

        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(a.0, index: 0)
        encoder.setFragmentTexture(a.1, index: 1)
        encoder.setFragmentTexture((b ?? a).0, index: 2)
        encoder.setFragmentTexture((b ?? a).1, index: 3)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SRUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        let boxed = UncheckedSendable(keepAlive)
        commandBuffer.addCompletedHandler { _ in _ = boxed }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func texture(_ buffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat, keep: inout [CVMetalTexture]) -> MTLTexture? {
        guard let cache = textureCache else { return nil }
        var cv: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, format,
                                                  CVPixelBufferGetWidthOfPlane(buffer, plane),
                                                  CVPixelBufferGetHeightOfPlane(buffer, plane), plane, &cv)
        guard let cv else { return nil }
        keep.append(cv)
        return CVMetalTextureGetTexture(cv)
    }

    /// Colour matrix from the buffer's attachment: 0 BT.709, 1 BT.2020, 2 BT.601.
    static func matrixCode(_ buffer: CVPixelBuffer) -> Int32 {
        guard let m = CVBufferCopyAttachment(buffer, kCVImageBufferYCbCrMatrixKey, nil) as? String else { return 0 }
        if m == (kCVImageBufferYCbCrMatrix_ITU_R_2020 as String) { return 1 }
        if m == (kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String) { return 2 }
        return 0
    }
}

struct UncheckedSendable<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

public struct RenderStats: Sendable {
    public var framesShown = 0
    public var droppedFrames = 0
    /// Frames shown per second over the last second.
    public var videoFPS: Double = 0
    private var windowStart: CFTimeInterval = 0
    private var windowFrames = 0

    mutating func tick(now: CFTimeInterval) {
        if windowStart == 0 { windowStart = now; windowFrames = framesShown }
        if now - windowStart >= 1 {
            videoFPS = Double(framesShown - windowFrames) / (now - windowStart)
            windowStart = now
            windowFrames = framesShown
        }
    }
}
