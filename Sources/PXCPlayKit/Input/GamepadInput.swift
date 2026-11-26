import CoreHaptics
import Foundation
import GameController
internal import CChiaki

/// Reads the first connected gamepad (DualSense, DualShock, Xbox…) through GameController.framework, and plays the
/// console's feedback on it: rumble, DualSense adaptive triggers and light bar.
@MainActor
public final class GamepadInput {
    public enum Change: Sendable {
        case connected(name: String)
        case disconnected
        case state(PadState)
    }

    private let onChange: @MainActor (Change) -> Void
    private var observers: [NSObjectProtocol] = []
    private weak var current: GCController?
    private var state = PadState()
    // touchpad: an id per finger slot (primary, secondary) while it's down
    private var touchIDs: [Int8?] = [nil, nil]
    private var nextTouchID: Int8 = 0
    // motion: libchiaki's tracker turns gyro + accelerometer into the orientation the console expects
    // nonisolated(unsafe): only used on the main actor; deinit just frees them
    nonisolated(unsafe) private let tracker = UnsafeMutablePointer<ChiakiOrientationTracker>.allocate(capacity: 1)
    nonisolated(unsafe) private let accelZero = UnsafeMutablePointer<ChiakiAccelNewZero>.allocate(capacity: 1)
    private var motors: [HapticMotor] = [] // left (low frequency), right (high frequency)

    public init(onChange: @escaping @MainActor (Change) -> Void) {
        self.onChange = onChange
        chiaki_accel_new_zero_set_inactive(accelZero, false)
        GCController.shouldMonitorBackgroundEvents = true // keep playing when the terminal, not our window, is focused
        let center = NotificationCenter.default
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.attachFirst() }
            })
        }
        attachFirst()
    }

    deinit {
        tracker.deallocate()
        accelZero.deallocate()
    }

    // MARK: Feedback from the console

    /// Rumble motors, 0…1.
    public func rumble(left: Float, right: Float) {
        guard motors.count == 2 else { return }
        motors[0].set(intensity: left)
        motors[1].set(intensity: right)
    }

    public func setTriggers(left: TriggerEffect, right: TriggerEffect) {
        guard let pad = current?.extendedGamepad as? GCDualSenseGamepad else { return }
        Self.apply(left, to: pad.leftTrigger)
        Self.apply(right, to: pad.rightTrigger)
    }

    public func setLight(red: Float, green: Float, blue: Float) {
        current?.light?.color = GCColor(red: red, green: green, blue: blue)
    }

    /// Stops rumble and frees the triggers, e.g. when the stream ends.
    public func resetFeedback() {
        rumble(left: 0, right: 0)
        setTriggers(left: .off, right: .off)
    }

    // MARK: Input

    private func attachFirst() {
        let controller = GCController.controllers().first { $0.extendedGamepad != nil }
        guard controller !== current else { return }
        current?.extendedGamepad?.valueChangedHandler = nil
        current?.motion?.valueChangedHandler = nil
        current = controller
        state = PadState()
        touchIDs = [nil, nil]
        motors = []
        chiaki_orientation_tracker_init(tracker)

        guard let controller, let pad = controller.extendedGamepad else {
            onChange(.disconnected)
            onChange(.state(state)) // release everything that was held
            return
        }
        // macOS reserves PS (Games overlay) and Create (screenshot); hand them to the console instead
        for element in controller.physicalInputProfile.allElements where element.isBoundToSystemGesture {
            element.preferredSystemGestureState = .disabled
        }
        motors = [GCHapticsLocality.leftHandle, .rightHandle].compactMap { HapticMotor(controller: controller, locality: $0) }
        onChange(.connected(name: controller.vendorName ?? "controller"))

        // handlers are delivered on the main queue (handlerQueue default)
        pad.valueChangedHandler = { [weak self] pad, _ in
            MainActor.assumeIsolated { self?.padChanged(pad) }
        }
        if let motion = controller.motion {
            if motion.sensorsRequireManualActivation { motion.sensorsActive = true }
            motion.valueChangedHandler = { [weak self] motion in
                MainActor.assumeIsolated { self?.motionChanged(motion) }
            }
        }
    }

    private func padChanged(_ pad: GCExtendedGamepad) {
        var new = PadState(pad)
        new.motion = state.motion
        new.touches = touches(of: pad)
        state = new
        onChange(.state(state))
    }

    private func touches(of pad: GCExtendedGamepad) -> [PadState.Touch] {
        let surfaces: [GCControllerDirectionPad]
        if let ds = pad as? GCDualSenseGamepad { surfaces = [ds.touchpadPrimary, ds.touchpadSecondary] }
        else if let ds4 = pad as? GCDualShockGamepad { surfaces = [ds4.touchpadPrimary, ds4.touchpadSecondary] }
        else { return [] }

        var touches: [PadState.Touch] = []
        for (slot, surface) in surfaces.enumerated() {
            let x = surface.xAxis.value, y = surface.yAxis.value
            // shortcut: GameController reports a lifted finger as (0, 0), so a touch exactly at the center reads as
            // "no touch"; use a touch-state API if Apple adds one
            guard x != 0 || y != 0 else { touchIDs[slot] = nil; continue }
            if touchIDs[slot] == nil {
                touchIDs[slot] = nextTouchID
                nextTouchID = (nextTouchID + 1) & 0x7F
            }
            touches.append(.init(id: touchIDs[slot]!, x: (x + 1) / 2, y: (1 - y) / 2)) // to top-left origin
        }
        return touches
    }

    private func motionChanged(_ motion: GCMotion) {
        let r = motion.rotationRate, a = motion.acceleration
        // shortcut: assumes GameController's DualSense axes match SDL's (x right, y up, z toward the player, which is
        // what chiaki-ng feeds the tracker) and that acceleration has CoreMotion's sign (−1 g up at rest);
        // check with a game that aims with the gyro and flip axes here if needed
        let now = UInt32(truncatingIfNeeded: DispatchTime.now().uptimeNanoseconds / 1_000)
        chiaki_orientation_tracker_update(tracker, Float(r.x), Float(r.y), Float(r.z),
                                          Float(-a.x), Float(-a.y), Float(-a.z), accelZero, false, now)
        var s = ChiakiControllerState()
        chiaki_orientation_tracker_apply_to_controller_state(tracker, &s)
        state.motion = .init(gyro: [s.gyro_x, s.gyro_y, s.gyro_z], accel: [s.accel_x, s.accel_y, s.accel_z],
                             orientation: [s.orient_x, s.orient_y, s.orient_z, s.orient_w])
        onChange(.state(state))
    }

    private static func apply(_ effect: TriggerEffect, to trigger: GCDualSenseAdaptiveTrigger) {
        switch effect {
        case .off:
            trigger.setModeOff()
        case .feedback(let strengths):
            var p = GCDualSenseAdaptiveTrigger.PositionalResistiveStrengths()
            fill(&p.values, with: strengths)
            trigger.setModeFeedback(resistiveStrengths: p)
        case .weapon(let start, let end, let strength):
            trigger.setModeWeaponWithStartPosition(start, endPosition: end, resistiveStrength: strength)
        case .vibration(let amplitudes, let frequency):
            var p = GCDualSenseAdaptiveTrigger.PositionalAmplitudes()
            fill(&p.values, with: amplitudes)
            trigger.setModeVibration(amplitudes: p, frequency: frequency)
        }
    }

    /// Copies up to 10 zone values into one of GameController's fixed-size C arrays.
    private static func fill<T>(_ tuple: inout T, with values: [Float]) {
        withUnsafeMutableBytes(of: &tuple) { raw in
            let zones = raw.bindMemory(to: Float.self)
            for i in zones.indices { zones[i] = i < values.count ? values[i] : 0 }
        }
    }
}

/// One rumble motor of the controller, driven at a variable intensity through Core Haptics.
@MainActor
private final class HapticMotor {
    private let engine: CHHapticEngine
    private var player: CHHapticAdvancedPatternPlayer?

    init?(controller: GCController, locality: GCHapticsLocality) {
        guard let haptics = controller.haptics, haptics.supportedLocalities.contains(locality),
              let engine = haptics.createEngine(withLocality: locality)
        else { return nil }
        self.engine = engine
    }

    func set(intensity: Float) {
        guard intensity > 0 else {
            try? player?.stop(atTime: CHHapticTimeImmediate)
            player = nil
            return
        }
        if player == nil {
            // a looping full-strength buzz; the intensity control below scales it
            let buzz = CHHapticEvent(eventType: .hapticContinuous,
                                     parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: 1)],
                                     relativeTime: 0, duration: 30)
            guard let pattern = try? CHHapticPattern(events: [buzz], parameters: []),
                  (try? engine.start()) != nil,
                  let p = try? engine.makeAdvancedPlayer(with: pattern)
            else { return }
            p.loopEnabled = true
            guard (try? p.start(atTime: CHHapticTimeImmediate)) != nil else { return }
            player = p
        }
        do {
            try player?.sendParameters([CHHapticDynamicParameter(parameterID: .hapticIntensityControl,
                                                                  value: intensity, relativeTime: 0)],
                                       atTime: CHHapticTimeImmediate)
        } catch {
            player = nil // the engine was reset or stopped: start a fresh player next time
        }
    }
}

extension PadState {
    init(_ pad: GCExtendedGamepad) {
        self.init()
        let map: [(GCControllerButtonInput?, Buttons)] = [
            (pad.buttonA, .cross), (pad.buttonB, .circle), (pad.buttonX, .square), (pad.buttonY, .triangle),
            (pad.dpad.left, .dpadLeft), (pad.dpad.right, .dpadRight), (pad.dpad.up, .dpadUp), (pad.dpad.down, .dpadDown),
            (pad.leftShoulder, .l1), (pad.rightShoulder, .r1),
            (pad.leftThumbstickButton, .l3), (pad.rightThumbstickButton, .r3),
            (pad.buttonMenu, .options), (pad.buttonOptions, .create), (pad.buttonHome, .ps),
            ((pad as? GCDualSenseGamepad)?.touchpadButton ?? (pad as? GCDualShockGamepad)?.touchpadButton, .touchpad),
        ]
        for (input, button) in map where input?.isPressed == true { buttons.insert(button) }
        leftStick = [pad.leftThumbstick.xAxis.value, pad.leftThumbstick.yAxis.value]
        rightStick = [pad.rightThumbstick.xAxis.value, pad.rightThumbstick.yAxis.value]
        l2 = pad.leftTrigger.value
        r2 = pad.rightTrigger.value
    }
}
