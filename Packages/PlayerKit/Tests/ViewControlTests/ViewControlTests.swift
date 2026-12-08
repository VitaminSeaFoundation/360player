import simd
import Testing
@testable import ViewControl

struct ViewControlTests {
    @Test func pitchAndFovClamp() {
        var s = CameraState(pitch: 3, fov: 4)
        s.normalise()
        #expect(s.pitch == .pi / 2)
        #expect(s.fov == CameraState.maxFov)
        s.fov = 0.01
        s.normalise()
        #expect(s.fov == CameraState.minFov)
    }

    @Test func yawWraps() {
        var s = CameraState(yaw: 3 * .pi)
        s.normalise()
        #expect(abs(abs(s.yaw) - .pi) < 1e-5)
    }

    @Test func dragRightTurnsLeftSoContentFollowsFinger() {
        let c = LookController()
        c.drag(delta: SIMD2(100, 0), viewHeight: 1000)
        #expect(c.state.yaw > 0)
        c.drag(delta: SIMD2(0, 100), viewHeight: 1000)
        #expect(c.state.pitch > 0)
    }

    @Test func dragScalesWithFov() {
        let wide = LookController(), narrow = LookController()
        narrow.setFov(CameraState.minFov)
        wide.drag(delta: SIMD2(100, 0), viewHeight: 1000)
        narrow.drag(delta: SIMD2(100, 0), viewHeight: 1000)
        #expect(wide.state.yaw > narrow.state.yaw)
    }

    @Test func inertiaDecaysAndStops() {
        let c = LookController()
        c.drag(delta: SIMD2(1, 0), viewHeight: 1000)
        c.endDrag(velocity: SIMD2(1000, 0), viewHeight: 1000)
        let before = c.state.yaw
        #expect(c.step(dt: 1 / 60).moving)
        #expect(c.state.yaw > before)
        for _ in 0..<600 { _ = c.step(dt: 1 / 60) }
        #expect(c.step(dt: 1 / 60).moving == false)
    }

    @Test func reduceMotionDisablesInertia() {
        let c = LookController()
        c.setReduceMotion(true)
        c.endDrag(velocity: SIMD2(1000, 0), viewHeight: 1000)
        #expect(c.step(dt: 1 / 60).moving == false)
    }

    @Test func pinchZoomsIn() {
        let c = LookController()
        let before = c.state.fov
        c.zoom(scale: 1.5)
        #expect(c.state.fov < before)
    }

    @Test func resetReturnsToInitial() {
        let c = LookController()
        c.setInitialView(yawDegrees: 90, pitchDegrees: 0)
        c.drag(delta: SIMD2(300, 200), viewHeight: 1000)
        c.reset()
        let m = c.step(dt: 0).cameraToWorld
        #expect(simd_distance(m * SIMD3(0, 0, -1), SIMD3(-1, 0, 0)) < 1e-5)
    }
}
