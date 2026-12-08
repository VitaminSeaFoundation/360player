import Foundation
import simd
import LensKit
import MediaProbe
import RendererShared

/// Builds the GPU uniforms for one frame from the clip descriptor, lens profile and camera.
public enum UniformBuilder {
    public enum ViewMode: Int32, Sendable { case perspective = 0, littlePlanet = 1, flat = 2 }

    public static func lensMath(_ c: LensCalibration) -> LensMath {
        // Lens-to-world is the lens orientation; world-to-lens is its transpose.
        let lensToWorld = Rotation.matrix(yaw: Rotation.degrees(c.yawDegrees),
                                          pitch: Rotation.degrees(c.pitchDegrees),
                                          roll: Rotation.degrees(c.rollDegrees))
        let k = SIMD4<Float>((0..<4).map { Float($0 < c.k.count ? c.k[$0] : 0) })
        var m = LensMath(worldToLens: lensToWorld.transpose, center: SIMD2(Float(c.centerX), Float(c.centerY)),
                         radius: Float(c.radius), maxTheta: Float(c.maxTheta), k: k, inversePolyAtMax: 1)
        m.inversePolyAtMax = 1 / m.polynomial(m.maxTheta)
        return m
    }

    static func lensUniform(_ m: LensMath, uOffset: Float, uScale: Float) -> SRLensUniform {
        SRLensUniform(worldToLens: m.worldToLens, center: m.center, radius: m.radius, maxTheta: m.maxTheta,
                      kb: m.k, inversePolyAtMax: m.inversePolyAtMax, gain: 1, uOffset: uOffset, uScale: uScale)
    }

    public static func uniforms(descriptor: MediaDescriptor, profile: CameraProfile,
                                cameraToWorld: simd_float3x3, verticalFovDegrees: Double,
                                aspect: Float, viewMode: ViewMode = .perspective,
                                fullRange: Bool = false, matrix: Int32 = 0, applyLUT: Bool = false) -> SRUniforms {
        let tanY = Float(tan(verticalFovDegrees * .pi / 360))
        var layout: Int32 = 0
        var packing: Int32 = 0
        var frontOffset: Float = 0, backOffset: Float = 0, scale: Float = 1
        switch descriptor.layout {
        case .equirect: layout = 0
        case .halfEquirect: layout = 1
        case .flat: layout = 3
        case .dualFisheye(let p):
            layout = 2
            switch p {
            case .sideBySide(let frontIsLeft):
                packing = 1
                scale = 0.5
                frontOffset = frontIsLeft ? 0 : 0.5
                backOffset = frontIsLeft ? 0.5 : 0
            case .twoTracks, .twoFiles:
                packing = 0
            }
        }
        let stereo: Int32 = switch descriptor.stereo {
        case .topBottom: 1
        case .sideBySide: 2
        case .mono, .multiview: 0
        }
        let front = lensUniform(lensMath(profile.front), uOffset: frontOffset, uScale: scale)
        let back = lensUniform(lensMath(profile.back), uOffset: backOffset, uScale: scale)
        return SRUniforms(cameraToWorld: cameraToWorld, tanHalfFov: SIMD2(tanY * aspect, tanY),
                          viewMode: viewMode.rawValue, layout: layout, stereo: stereo, fisheyePacking: packing,
                          lens: (front, back), blendHalfWidth: Float(profile.blendBandDegrees * .pi / 360),
                          fullRange: fullRange ? 1 : 0, matrix: matrix, applyLUT: applyLUT ? 1 : 0)
    }
}
