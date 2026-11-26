import Testing
@testable import PXCPlayKit

@Suite struct PadStateTests {
    @Test func idleStateIsNeutral() {
        let s = PadState().chiakiState()
        #expect(s.buttons == 0 && s.l2_state == 0 && s.r2_state == 0)
        #expect(s.left_x == 0 && s.left_y == 0 && s.right_x == 0 && s.right_y == 0)
        #expect(s.touches.0.id == -1 && s.touches.1.id == -1)
    }

    @Test func buttonsUseChiakiBits() {
        var pad = PadState()
        pad.buttons = [.cross, .ps, .touchpad]
        #expect(pad.chiakiState().buttons == (1 << 0) | (1 << 15) | (1 << 14))
    }

    @Test func sticksAreFlippedAndClamped() {
        var pad = PadState()
        pad.leftStick = [1, 1]     // right + up
        pad.rightStick = [-2, -0.5] // out of range left, half down
        let s = pad.chiakiState()
        #expect(s.left_x == 32767 && s.left_y == -32767) // up is negative on PlayStation
        #expect(s.right_x == -32767 && s.right_y == 16384)
    }

    @Test func touchesScaleToTouchpadAndKeepTheirID() {
        var pad = PadState()
        pad.touches = [.init(id: 7, x: 1, y: 0.5), .init(id: 8, x: -1, y: 2)] // second one out of range
        let s = pad.chiakiState(touchpad: [1919, 1079])
        #expect(s.touches.0.id == 7 && s.touches.0.x == 1919 && s.touches.0.y == 540)
        #expect(s.touches.1.id == 8 && s.touches.1.x == 0 && s.touches.1.y == 1079)
    }

    @Test func motionIsCopiedAndIdleWithoutSensors() {
        var pad = PadState()
        #expect(pad.chiakiState().accel_y == 1) // chiaki's idle: 1 g pointing up
        pad.motion = .init(gyro: [0.1, 0.2, 0.3], accel: [0, 0, -1], orientation: [0, 0, 0, 1])
        let s = pad.chiakiState()
        #expect(s.gyro_y == 0.2 && s.accel_z == -1 && s.orient_w == 1)
    }

    @Test func triggersMapToByteRange() {
        var pad = PadState()
        pad.l2 = 0.5
        pad.r2 = 3
        let s = pad.chiakiState()
        #expect(s.l2_state == 128 && s.r2_state == 255)
    }
}

@Suite struct HapticRumbleTests {
    func rumble(_ stereo: [Int16]) -> (Float, Float) {
        stereo.withUnsafeBytes { StreamSession.rumble(fromHaptics: $0) }
    }

    @Test func quietHapticsAreIgnored() {
        #expect(rumble([10, -10, 40, 0]) == (0, 0)) // below chiaki-ng's noise threshold
        #expect(rumble([]) == (0, 0))
    }

    @Test func loudnessPerSide() {
        let (l, r) = rumble([32767, 0, -32767, 0, 16384, 1000, -16384, -1000])
        #expect(abs(l - 0.75) < 0.001) // mean |a| = 24575 of 32767
        #expect(abs(r - 500.0 / 32767) < 0.0001)
    }
}
