#if os(iOS) && canImport(CoreMotion)
import CoreMotion
import simd

/// Gyro "magic window": feeds device attitude, relative to a reference taken on start or
/// recentre, into a LookController. Uses xArbitraryZVertical (no magnetometer, fast start).
@MainActor
public final class GyroSource {
    private let motion = CMMotionManager()
    private let controller: LookController
    private var reference: simd_quatf?

    public init(controller: LookController) {
        self.controller = controller
    }

    public var isAvailable: Bool { motion.isDeviceMotionAvailable }

    public func start(updateHz: Double = 60) {
        guard motion.isDeviceMotionAvailable else { return }
        reference = nil
        motion.deviceMotionUpdateInterval = 1 / updateHz
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] data, _ in
            MainActor.assumeIsolated {
                guard let self, let a = data?.attitude.quaternion else { return }
                // Core Motion: Z up. Our world: Y up, -Z forward. Axis remap is a (guess) to verify on device;
                // interface-orientation compensation is still to do.
                let q = simd_quatf(ix: Float(a.x), iy: Float(a.z), iz: Float(-a.y), r: Float(a.w))
                if self.reference == nil { self.reference = q }
                let relative = self.reference!.inverse * q
                self.controller.setDeviceRotation(relative)
            }
        }
    }

    public func recentre() { reference = nil }

    public func stop() {
        motion.stopDeviceMotionUpdates()
        controller.setDeviceRotation(simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))
    }
}
#endif
