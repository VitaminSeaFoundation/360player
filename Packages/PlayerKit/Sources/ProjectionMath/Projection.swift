import Foundation
import simd

/// Pure-Swift mirror of the shader's maths. Conventions:
/// world is right-handed, +Y up, forward is -Z. Equirect u grows to the right
/// (longitude +), v grows downward (latitude -).
public enum Projection {
    // MARK: View projections (screen -> direction)

    /// Perspective: `ndc` in -1...1 (y up) to a camera-space direction.
    public static func perspectiveDirection(ndc: SIMD2<Float>, tanHalfFov: SIMD2<Float>) -> SIMD3<Float> {
        simd_normalize(SIMD3(ndc.x * tanHalfFov.x, ndc.y * tanHalfFov.y, -1))
    }

    /// Flat preview: the whole sphere as a 2:1 frame.
    public static func flatDirection(ndc: SIMD2<Float>) -> SIMD3<Float> {
        let lon = ndc.x * .pi
        let lat = ndc.y * (.pi / 2)
        return direction(longitude: lon, latitude: lat)
    }

    /// Little planet: inverse stereographic projection centred on the nadir.
    public static func littlePlanetDirection(ndc: SIMD2<Float>, scale: Float) -> SIMD3<Float> {
        let p = ndc * scale
        let r2 = simd_length_squared(p)
        // Stereographic from the zenith onto the plane tangent at the nadir.
        let d = SIMD3<Float>(2 * p.x, -(1 - r2) * 1, 2 * -p.y) / (1 + r2)
        return simd_normalize(SIMD3(d.x, d.y, d.z))
    }

    // MARK: Spherical helpers

    public static func direction(longitude: Float, latitude: Float) -> SIMD3<Float> {
        SIMD3(cos(latitude) * sin(longitude), sin(latitude), -cos(latitude) * cos(longitude))
    }

    public static func longitude(_ d: SIMD3<Float>) -> Float { atan2(d.x, -d.z) }
    public static func latitude(_ d: SIMD3<Float>) -> Float { asin(max(-1, min(1, d.y))) }

    // MARK: Source lookups (direction -> texture coordinates)

    public static func equirectUV(_ d: SIMD3<Float>) -> SIMD2<Float> {
        SIMD2(longitude(d) / (2 * .pi) + 0.5, 0.5 - latitude(d) / .pi)
    }

    /// VR180: longitude limited to ±90°. Returns nil for directions behind the viewer.
    public static func halfEquirectUV(_ d: SIMD3<Float>) -> SIMD2<Float>? {
        let lon = longitude(d)
        // Small tolerance: atan2 at exactly ±90° can round just past Float.pi / 2.
        guard abs(lon) <= .pi / 2 + 1e-5 else { return nil }
        return SIMD2(max(0, min(1, lon / .pi + 0.5)), 0.5 - latitude(d) / .pi)
    }

    /// Restricts a full-frame UV to the left (or top) eye of a stereo frame.
    public static func leftEye(_ uv: SIMD2<Float>, stereo: Int32) -> SIMD2<Float> {
        switch stereo {
        case 1: SIMD2(uv.x, uv.y * 0.5)   // top-bottom: top half
        case 2: SIMD2(uv.x * 0.5, uv.y)   // side-by-side: left half
        default: uv
        }
    }

    /// Fisheye: a world direction to this lens's image (0...1 square, y down) and the angle off axis.
    public static func fisheyeUV(_ d: SIMD3<Float>, lens: LensMath) -> (uv: SIMD2<Float>, theta: Float) {
        let l = lens.worldToLens * d
        let theta = acos(max(-1, min(1, -l.z)))
        let phi = atan2(l.y, l.x)
        let r = lens.radius * lens.polynomial(theta) * lens.inversePolyAtMax
        return (lens.center + r * SIMD2(cos(phi), -sin(phi)), theta)
    }

    /// Seam weights for the front and back lens. `alpha` is the angle off the front axis
    /// (0...π); the blend band of half-width `h` is centred on 90°. Weights sum to 1.
    public static func seamWeights(alpha: Float, halfWidth h: Float, frontMaxTheta: Float, backMaxTheta: Float) -> (front: Float, back: Float) {
        let edge = Float.pi / 2
        var front = 1 - smoothstep(edge - h, edge + h, alpha)
        // Never sample a lens outside its image circle.
        if alpha > frontMaxTheta { front = 0 }
        if (.pi - alpha) > backMaxTheta { front = 1 }
        return (front, 1 - front)
    }

    public static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = max(0, min(1, (x - e0) / (e1 - e0)))
        return t * t * (3 - 2 * t)
    }
}

/// Float version of one lens, as the shader sees it.
public struct LensMath: Sendable, Equatable {
    public var worldToLens: simd_float3x3
    public var center: SIMD2<Float>
    public var radius: Float
    public var maxTheta: Float
    public var k: SIMD4<Float>
    public var inversePolyAtMax: Float

    public func polynomial(_ theta: Float) -> Float {
        let t2 = theta * theta
        let t3 = theta * t2, t5 = t3 * t2, t7 = t5 * t2, t9 = t7 * t2
        return theta + k.x * t3 + k.y * t5 + k.z * t7 + k.w * t9
    }
}
