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

    public init() {}
}

extension PadState {
    /// shortcut: no touchpad positions or motion (gyro/accel) yet; add them for games that need them.
    var chiakiState: ChiakiControllerState {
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
        return s
    }
}
