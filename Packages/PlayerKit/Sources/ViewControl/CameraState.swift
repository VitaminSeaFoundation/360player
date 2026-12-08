import Foundation
import simd

/// Where the virtual camera looks. Angles in radians.
public struct CameraState: Sendable, Equatable {
    public var yaw: Float = 0
    public var pitch: Float = 0
    public var roll: Float = 0
    /// Vertical field of view, radians.
    public var fov: Float = CameraState.defaultFov

    public static let defaultFov: Float = 75 * .pi / 180
    public static let minFov: Float = 30 * .pi / 180
    public static let maxFov: Float = 120 * .pi / 180

    public init(yaw: Float = 0, pitch: Float = 0, roll: Float = 0, fov: Float = CameraState.defaultFov) {
        self.yaw = yaw
        self.pitch = pitch
        self.roll = roll
        self.fov = fov
    }

    /// Clamps pitch to ±90°, FOV to its range, and wraps yaw to -π...π.
    public mutating func normalise() {
        pitch = max(-.pi / 2, min(.pi / 2, pitch))
        fov = max(Self.minFov, min(Self.maxFov, fov))
        yaw = yaw.remainder(dividingBy: 2 * .pi)
    }

    /// User rotation: yaw about world up, then pitch about the camera's right axis, then roll.
    public var userRotation: simd_quatf {
        simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
            * simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0))
            * simd_quatf(angle: roll, axis: SIMD3(0, 0, -1))
    }
}
