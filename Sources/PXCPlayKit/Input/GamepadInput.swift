import GameController

/// Reads the first connected gamepad (DualSense, DualShock, Xbox…) through GameController.framework.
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

    public init(onChange: @escaping @MainActor (Change) -> Void) {
        self.onChange = onChange
        GCController.shouldMonitorBackgroundEvents = true // keep playing when the terminal, not our window, is focused
        let center = NotificationCenter.default
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.attachFirst() }
            })
        }
        attachFirst()
    }

    private func attachFirst() {
        let controller = GCController.controllers().first { $0.extendedGamepad != nil }
        guard controller !== current else { return }
        current?.extendedGamepad?.valueChangedHandler = nil
        current = controller

        guard let controller, let pad = controller.extendedGamepad else {
            onChange(.disconnected)
            onChange(.state(PadState())) // release everything that was held
            return
        }
        // macOS reserves PS (Games overlay) and Create (screenshot); hand them to the console instead
        for element in controller.physicalInputProfile.allElements where element.isBoundToSystemGesture {
            element.preferredSystemGestureState = .disabled
        }
        onChange(.connected(name: controller.vendorName ?? "controller"))
        pad.valueChangedHandler = { [weak self] pad, _ in // delivered on the main queue (handlerQueue default)
            MainActor.assumeIsolated { self?.onChange(.state(PadState(pad))) }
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
