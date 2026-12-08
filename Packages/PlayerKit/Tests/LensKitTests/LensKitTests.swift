import Foundation
import Testing
@testable import LensKit
@testable import MediaProbe

struct LensKitTests {
    @Test(arguments: CameraModel.allCases)
    func everyModelHasAProfile(model: CameraModel) {
        let p = LensProfiles.profile(for: model)
        if model == .genericDualFisheye || model == .genericDJI || model == .genericInsta360 {
            #expect(p.model == CameraModel.genericDualFisheye.rawValue)
        } else {
            #expect(p.model == model.rawValue)
            #expect(p.front.fovDegrees > 180)
            #expect(abs(p.back.yawDegrees - 180) < 1)
        }
    }

    @Test func equidistantRadiusIsLinear() {
        let lens = LensCalibration(fovDegrees: 180, yawDegrees: 0)
        #expect(abs(lens.imageRadius(theta: .pi / 2) - 0.5) < 1e-12)
        #expect(abs(lens.imageRadius(theta: .pi / 4) - 0.25) < 1e-12)
        #expect(lens.imageRadius(theta: 0) == 0)
    }

    @Test func kannalaBrandtIsMonotonic() {
        let lens = LensCalibration(fovDegrees: 200, k: [-0.02, 0.003, 0, 0], yawDegrees: 0)
        var last = -1.0
        for i in 0...100 {
            let r = lens.imageRadius(theta: lens.maxTheta * Double(i) / 100)
            #expect(r > last)
            last = r
        }
        #expect(abs(last - lens.radius) < 1e-12)
    }

    @Test func profilesRoundTripJSON() throws {
        let p = CameraProfile.genericDualFisheye
        let data = try JSONEncoder().encode(p)
        #expect(try JSONDecoder().decode(CameraProfile.self, from: data) == p)
    }
}
