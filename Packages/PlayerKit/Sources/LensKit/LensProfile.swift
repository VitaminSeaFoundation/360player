import Foundation
import MediaProbe

/// One fisheye lens. Kannala–Brandt model: image radius r(θ) ∝ θ + k1θ³ + k2θ⁵ + k3θ⁷ + k4θ⁹,
/// normalised so that r(maxTheta) == `radius`.
public struct LensCalibration: Codable, Sendable, Equatable {
    /// Image-circle centre in the lens's own square image, 0...1 (x right, y down).
    public var centerX: Double
    public var centerY: Double
    /// Image-circle radius at `fovDegrees / 2`, as a fraction of the lens image width.
    public var radius: Double
    /// Full field of view covered by the image circle.
    public var fovDegrees: Double
    /// Kannala–Brandt coefficients k1...k4 (all zero = equidistant fisheye).
    public var k: [Double]
    /// Lens orientation relative to the camera body, degrees (yaw about up, pitch, roll about optical axis).
    public var yawDegrees: Double
    public var pitchDegrees: Double
    public var rollDegrees: Double

    public init(centerX: Double = 0.5, centerY: Double = 0.5, radius: Double = 0.5, fovDegrees: Double,
                k: [Double] = [0, 0, 0, 0], yawDegrees: Double, pitchDegrees: Double = 0, rollDegrees: Double = 0) {
        self.centerX = centerX
        self.centerY = centerY
        self.radius = radius
        self.fovDegrees = fovDegrees
        self.k = k
        self.yawDegrees = yawDegrees
        self.pitchDegrees = pitchDegrees
        self.rollDegrees = rollDegrees
    }

    public var maxTheta: Double { fovDegrees * .pi / 360 }

    /// Unnormalised Kannala–Brandt polynomial.
    public func polynomial(_ theta: Double) -> Double {
        let t2 = theta * theta
        var term = theta
        var sum = theta
        for coefficient in k.prefix(4) {
            term *= t2
            sum += coefficient * term
        }
        return sum
    }

    /// Image radius (fraction of lens image width) for a ray `theta` radians off the optical axis.
    public func imageRadius(theta: Double) -> Double {
        radius * polynomial(theta) / polynomial(maxTheta)
    }
}

/// Lens set for one camera model.
public struct CameraProfile: Codable, Sendable, Equatable {
    public var model: String
    /// True once the numbers are fitted against real footage; false for placeholders.
    public var verified: Bool
    public var notes: String
    public var front: LensCalibration
    public var back: LensCalibration
    /// Width of the seam cross-fade, degrees.
    public var blendBandDegrees: Double

    /// Fallback for unknown cameras: two equidistant 190° lenses, centred, back to back.
    public static let genericDualFisheye = CameraProfile(
        model: CameraModel.genericDualFisheye.rawValue, verified: false,
        notes: "Auto-fit fallback: equidistant 190° lenses. Seam will show.",
        front: LensCalibration(fovDegrees: 190, yawDegrees: 0),
        back: LensCalibration(fovDegrees: 190, yawDegrees: 180),
        blendBandDegrees: 8)
}

public enum LensProfiles {
    /// Bundled profile for a camera, or the generic fallback.
    public static func profile(for model: CameraModel?) -> CameraProfile {
        guard let model,
              let url = Bundle.module.url(forResource: model.rawValue, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let profile = try? JSONDecoder().decode(CameraProfile.self, from: data) else {
            return .genericDualFisheye
        }
        return profile
    }
}
