import Foundation
import simd
import Synchronization

/// Owns the camera state. Gestures write into it from the main actor; the renderer
/// reads a snapshot on the render thread at the display link's target time.
///
/// Final rotation = R_initial · R_device · R_user (R_level for horizon levelling comes later).
public final class LookController: Sendable {
    struct Inner {
        var state = CameraState()
        var initial = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        var device = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        // Inertia, radians per second.
        var velocity = SIMD2<Float>(0, 0)
        var dragging = false
        var reduceMotion = false
    }

    private let inner = Mutex(Inner())
    /// Fraction of inertial speed left after one second.
    public static let inertiaRetainedPerSecond: Float = 0.02

    public init() {}

    public var state: CameraState { inner.withLock { $0.state } }

    public func setInitialView(yawDegrees: Double, pitchDegrees: Double) {
        let q = simd_quatf(angle: Float(yawDegrees * .pi / 180), axis: SIMD3(0, 1, 0))
            * simd_quatf(angle: Float(pitchDegrees * .pi / 180), axis: SIMD3(1, 0, 0))
        inner.withLock { $0.initial = q }
    }

    public func setReduceMotion(_ on: Bool) { inner.withLock { $0.reduceMotion = on } }

    /// Device attitude relative to the recentre reference (gyro "magic window"); identity when off.
    public func setDeviceRotation(_ q: simd_quatf) { inner.withLock { $0.device = q } }

    // MARK: Gestures

    /// Drag by `delta` points (x right, y down) in a view `viewHeight` points tall.
    /// Angular speed scales with FOV so the image tracks the finger.
    public func drag(delta: SIMD2<Float>, viewHeight: Float) {
        inner.withLock { s in
            let radiansPerPoint = s.state.fov / max(1, viewHeight)
            s.state.yaw += delta.x * radiansPerPoint
            s.state.pitch += delta.y * radiansPerPoint
            s.state.normalise()
            s.dragging = true
        }
    }

    /// End of a drag with the gesture's final velocity in points per second.
    public func endDrag(velocity: SIMD2<Float>, viewHeight: Float) {
        inner.withLock { s in
            s.dragging = false
            guard !s.reduceMotion else { s.velocity = .zero; return }
            let radiansPerPoint = s.state.fov / max(1, viewHeight)
            s.velocity = velocity * radiansPerPoint
        }
    }

    /// Multiplies the FOV (pinch scale > 1 zooms in).
    public func zoom(scale: Float) {
        guard scale > 0 else { return }
        inner.withLock { s in
            s.state.fov /= scale
            s.state.normalise()
        }
    }

    public func setFov(_ fov: Float) {
        inner.withLock { s in
            s.state.fov = fov
            s.state.normalise()
        }
    }

    /// Keyboard and arrow-key panning, radians.
    public func pan(yaw: Float, pitch: Float) {
        inner.withLock { s in
            s.state.yaw += yaw
            s.state.pitch += pitch
            s.state.normalise()
            s.velocity = .zero
        }
    }

    /// Back to the initial view (double-tap / double-click).
    public func reset() {
        inner.withLock { s in
            s.state = CameraState()
            s.velocity = .zero
        }
    }

    // MARK: Per frame

    /// Advances inertia by `dt` seconds and returns camera-to-world for this frame.
    /// Returns whether the view is still moving, so the renderer can idle when nothing changes.
    public func step(dt: Float) -> (cameraToWorld: simd_float3x3, fov: Float, moving: Bool) {
        inner.withLock { s in
            var moving = s.dragging
            if !s.dragging, simd_length(s.velocity) > 0.001 {
                s.state.yaw += s.velocity.x * dt
                s.state.pitch += s.velocity.y * dt
                s.state.normalise()
                s.velocity *= pow(Self.inertiaRetainedPerSecond, dt)
                moving = true
            } else if !s.dragging {
                s.velocity = .zero
            }
            let q = s.initial * s.device * s.state.userRotation
            return (simd_float3x3(q), s.state.fov, moving)
        }
    }
}
