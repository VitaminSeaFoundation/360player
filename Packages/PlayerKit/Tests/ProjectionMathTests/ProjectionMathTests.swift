import Foundation
import simd
import Testing
@testable import LensKit
@testable import ProjectionMath

struct ProjectionMathTests {
    let forward = SIMD3<Float>(0, 0, -1)

    @Test func equirectCentreIsForward() {
        let uv = Projection.equirectUV(forward)
        #expect(abs(uv.x - 0.5) < 1e-6 && abs(uv.y - 0.5) < 1e-6)
        let right = Projection.equirectUV(SIMD3(1, 0, 0))
        #expect(abs(right.x - 0.75) < 1e-6)
        let up = Projection.equirectUV(SIMD3(0, 1, 0))
        #expect(abs(up.y) < 1e-6)
    }

    @Test func equirectRoundTrip() {
        for lon in stride(from: Float(-3.1), through: 3.1, by: 0.37) {
            for lat in stride(from: Float(-1.5), through: 1.5, by: 0.29) {
                let d = Projection.direction(longitude: lon, latitude: lat)
                #expect(abs(simd_length(d) - 1) < 1e-5)
                #expect(abs(Projection.longitude(d) - lon) < 1e-4)
                #expect(abs(Projection.latitude(d) - lat) < 1e-4)
            }
        }
    }

    @Test func halfEquirectRejectsBehind() {
        #expect(Projection.halfEquirectUV(SIMD3(0, 0, 1)) == nil)
        let uv = Projection.halfEquirectUV(SIMD3(1, 0, 0))
        #expect(uv.map { abs($0.x - 1) < 1e-6 } == true)
    }

    @Test func leftEyeSelection() {
        #expect(Projection.leftEye(SIMD2(0.8, 0.6), stereo: 1) == SIMD2(0.8, 0.3))
        #expect(Projection.leftEye(SIMD2(0.8, 0.6), stereo: 2) == SIMD2(0.4, 0.6))
        #expect(Projection.leftEye(SIMD2(0.8, 0.6), stereo: 0) == SIMD2(0.8, 0.6))
    }

    @Test func frontLensCentreAndBackLensCentre() {
        let p = CameraProfile.genericDualFisheye
        let front = UniformBuilder.lensMath(p.front)
        let back = UniformBuilder.lensMath(p.back)
        let f = Projection.fisheyeUV(forward, lens: front)
        #expect(simd_distance(f.uv, SIMD2(0.5, 0.5)) < 1e-5)
        #expect(f.theta < 1e-3)
        let b = Projection.fisheyeUV(-forward, lens: back)
        #expect(simd_distance(b.uv, SIMD2(0.5, 0.5)) < 1e-5)
        // Straight up is 90° off both axes: on the 180° circle, inside a 190° image circle.
        let up = Projection.fisheyeUV(SIMD3(0, 1, 0), lens: front)
        #expect(abs(up.theta - .pi / 2) < 1e-5)
        #expect(up.uv.y < 0.5) // up in the world is up (smaller y) in the image
        #expect(simd_distance(up.uv, SIMD2(0.5, 0.5)) < 0.5)
    }

    @Test func fisheyeRightIsRightInImage() {
        let front = UniformBuilder.lensMath(CameraProfile.genericDualFisheye.front)
        let right = Projection.fisheyeUV(simd_normalize(SIMD3(1, 0, -1)), lens: front)
        #expect(right.uv.x > 0.5)
        // For the back lens, world +X is on the image's left (the lens faces the other way).
        let back = UniformBuilder.lensMath(CameraProfile.genericDualFisheye.back)
        let r2 = Projection.fisheyeUV(simd_normalize(SIMD3(1, 0, 1)), lens: back)
        #expect(r2.uv.x < 0.5)
    }

    @Test func seamWeightsSumToOne() {
        let maxTheta: Float = 95 * .pi / 180
        for alpha in stride(from: Float(0), through: .pi, by: 0.01) {
            let w = Projection.seamWeights(alpha: alpha, halfWidth: 4 * .pi / 180, frontMaxTheta: maxTheta, backMaxTheta: maxTheta)
            #expect(abs(w.front + w.back - 1) < 1e-6)
            #expect(w.front >= 0 && w.front <= 1)
            if alpha < .pi / 2 - 0.1 { #expect(w.front == 1) }
            if alpha > .pi / 2 + 0.1 { #expect(w.back == 1) }
        }
    }

    @Test func perspectiveCentreIsMinusZ() {
        let d = Projection.perspectiveDirection(ndc: .zero, tanHalfFov: SIMD2(1, 1))
        #expect(simd_distance(d, forward) < 1e-6)
    }

    @Test func positiveYawTurnsLeft() {
        let m = Rotation.matrix(yaw: .pi / 2, pitch: 0, roll: 0)
        #expect(simd_distance(m * forward, SIMD3(-1, 0, 0)) < 1e-5)
        let up = Rotation.matrix(yaw: 0, pitch: .pi / 2, roll: 0)
        #expect(simd_distance(up * forward, SIMD3(0, 1, 0)) < 1e-5)
    }

    @Test func littlePlanetCentreIsNadir() {
        let d = Projection.littlePlanetDirection(ndc: .zero, scale: 1)
        #expect(simd_distance(d, SIMD3(0, -1, 0)) < 1e-6)
    }
}
