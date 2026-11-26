import Testing
@testable import PXCPlayKit

@Suite struct PadStateTests {
    @Test func idleStateIsNeutral() {
        let s = PadState().chiakiState
        #expect(s.buttons == 0 && s.l2_state == 0 && s.r2_state == 0)
        #expect(s.left_x == 0 && s.left_y == 0 && s.right_x == 0 && s.right_y == 0)
        #expect(s.touches.0.id == -1 && s.touches.1.id == -1)
    }

    @Test func buttonsUseChiakiBits() {
        var pad = PadState()
        pad.buttons = [.cross, .ps, .touchpad]
        #expect(pad.chiakiState.buttons == (1 << 0) | (1 << 15) | (1 << 14))
    }

    @Test func sticksAreFlippedAndClamped() {
        var pad = PadState()
        pad.leftStick = [1, 1]     // right + up
        pad.rightStick = [-2, -0.5] // out of range left, half down
        let s = pad.chiakiState
        #expect(s.left_x == 32767 && s.left_y == -32767) // up is negative on PlayStation
        #expect(s.right_x == -32767 && s.right_y == 16384)
    }

    @Test func triggersMapToByteRange() {
        var pad = PadState()
        pad.l2 = 0.5
        pad.r2 = 3
        let s = pad.chiakiState
        #expect(s.l2_state == 128 && s.r2_state == 255)
    }
}
