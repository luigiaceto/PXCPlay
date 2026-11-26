internal import CChiaki

/// Controller state in PlayStation terms, independent of where it comes from (gamepad, keyboard, touch).
public struct PadState: Sendable, Equatable {
    public struct Buttons: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }

        public static let cross = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_CROSS.rawValue)
        public static let circle = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_MOON.rawValue)
        public static let square = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_BOX.rawValue)
        public static let triangle = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_PYRAMID.rawValue)
        public static let dpadLeft = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_DPAD_LEFT.rawValue)
        public static let dpadRight = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT.rawValue)
        public static let dpadUp = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_DPAD_UP.rawValue)
        public static let dpadDown = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_DPAD_DOWN.rawValue)
        public static let l1 = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_L1.rawValue)
        public static let r1 = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_R1.rawValue)
        public static let l3 = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_L3.rawValue)
        public static let r3 = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_R3.rawValue)
        public static let options = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_OPTIONS.rawValue)
        public static let create = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_SHARE.rawValue)
        public static let touchpad = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_TOUCHPAD.rawValue)
        public static let ps = Buttons(rawValue: CHIAKI_CONTROLLER_BUTTON_PS.rawValue)
    }

    public var buttons: Buttons = []
    /// -1…1, y up positive (GameController convention).
    public var leftStick = SIMD2<Float>.zero
    public var rightStick = SIMD2<Float>.zero
    /// 0…1
    public var l2: Float = 0
    public var r2: Float = 0
    /// Fingers on the touchpad (at most 2).
    public var touches: [Touch] = []
    /// Gyro/accelerometer in PlayStation terms, nil when the controller has no motion sensors.
    public var motion: Motion?

    public struct Touch: Sendable, Equatable {
        /// Changes for every new finger, so the console can tell a new touch from a moving one.
        public var id: Int8
        /// 0…1 from the top-left corner.
        public var x: Float, y: Float
    }

    /// Values as the console expects them: gyro in rad/s, acceleration in g, orientation as a quaternion (x, y, z, w).
    public struct Motion: Sendable, Equatable {
        public var gyro: SIMD3<Float>
        public var accel: SIMD3<Float>
        public var orientation: SIMD4<Float>
    }

    public init() {}
}

extension PadState {
    /// - Parameter touchpad: the console's touchpad resolution (PS5: 1920×1080, PS4: 1920×943).
    func chiakiState(touchpad: SIMD2<Float> = [1919, 1079]) -> ChiakiControllerState {
        func axis(_ v: Float) -> Int16 { Int16((min(max(v, -1), 1) * 32767).rounded()) }
        func trigger(_ v: Float) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }

        var s = ChiakiControllerState()
        chiaki_controller_state_set_idle(&s)
        s.buttons = buttons.rawValue
        s.l2_state = trigger(l2)
        s.r2_state = trigger(r2)
        s.left_x = axis(leftStick.x)
        s.left_y = axis(-leftStick.y) // PlayStation axes point down
        s.right_x = axis(rightStick.x)
        s.right_y = axis(-rightStick.y)

        for (i, t) in touches.prefix(Int(CHIAKI_CONTROLLER_TOUCHES_MAX)).enumerated() {
            let touch = ChiakiControllerTouch(x: UInt16((min(max(t.x, 0), 1) * touchpad.x).rounded()),
                                              y: UInt16((min(max(t.y, 0), 1) * touchpad.y).rounded()), id: t.id)
            if i == 0 { s.touches.0 = touch } else { s.touches.1 = touch }
        }
        if let m = motion {
            (s.gyro_x, s.gyro_y, s.gyro_z) = (m.gyro.x, m.gyro.y, m.gyro.z)
            (s.accel_x, s.accel_y, s.accel_z) = (m.accel.x, m.accel.y, m.accel.z)
            (s.orient_x, s.orient_y, s.orient_z, s.orient_w) = (m.orientation.x, m.orientation.y, m.orientation.z, m.orientation.w)
        }
        return s
    }
}
