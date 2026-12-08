import Foundation
import simd

public enum Rotation {
    public static func degrees(_ d: Double) -> Float { Float(d * .pi / 180) }

    /// Yaw about +Y (positive turns left), then pitch about +X (positive looks up), then roll about -Z.
    public static func matrix(yaw: Float, pitch: Float, roll: Float) -> simd_float3x3 {
        let q = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
            * simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0))
            * simd_quatf(angle: roll, axis: SIMD3(0, 0, -1))
        return simd_float3x3(q)
    }
}
