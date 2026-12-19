import CoreHaptics
import Foundation
import GameController

final class GameControllerInput: @unchecked Sendable {
    private let lock = NSLock()
    private var slots: [ObjectIdentifier: UInt8] = [:]
    private var controllersBySlot: [UInt8: GCController] = [:]
    private var hapticEngines: [UInt8: CHHapticEngine] = [:]
    private var tokens: [NSObjectProtocol] = []
    private var isActive = false

    func start() {
        lock.lock()
        guard !isActive else {
            lock.unlock()
            return
        }
        isActive = true
        lock.unlock()

        let center = NotificationCenter.default
        let connectToken = center.addObserver(
            forName: .GCControllerDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            if let controller = notification.object as? GCController {
                self?.attach(controller: controller)
            }
        }
        let disconnectToken = center.addObserver(
            forName: .GCControllerDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            if let controller = notification.object as? GCController {
                self?.detach(controller: controller)
            }
        }

        lock.lock()
        tokens = [connectToken, disconnectToken]
        lock.unlock()

        for controller in GCController.controllers() {
            attach(controller: controller)
        }
    }

    func stop() {
        lock.lock()
        guard isActive else {
            lock.unlock()
            return
        }
        isActive = false
        let existingTokens = tokens
        tokens.removeAll()
        let controllers = Array(controllersBySlot.values)
        controllersBySlot.removeAll()
        slots.removeAll()
        let engines = Array(hapticEngines.values)
        hapticEngines.removeAll()
        lock.unlock()

        for token in existingTokens {
            NotificationCenter.default.removeObserver(token)
        }
        for controller in controllers {
            controller.extendedGamepad?.valueChangedHandler = nil
        }
        for engine in engines {
            engine.stop(completionHandler: nil)
        }
    }

    func rumble(controllerNumber: UInt16, lowFreqMotor: UInt16, highFreqMotor: UInt16) {
        guard controllerNumber < 16 else { return }
        let slot = UInt8(controllerNumber)

        lock.lock()
        guard isActive, let controller = controllersBySlot[slot] else {
            lock.unlock()
            return
        }
        let existingEngine = hapticEngines[slot]
        lock.unlock()

        let intensity = max(Float(lowFreqMotor), Float(highFreqMotor)) / Float(UInt16.max)
        let sharpness = Float(highFreqMotor) / Float(UInt16.max)

        let engine: CHHapticEngine
        if let existingEngine {
            engine = existingEngine
        } else if let created = controller.haptics?.createEngine(withLocality: .default) {
            do {
                try created.start()
                lock.lock()
                hapticEngines[slot] = created
                lock.unlock()
                engine = created
            } catch {
                return
            }
        } else {
            return
        }

        guard intensity > 0.01 else {
            engine.stop(completionHandler: nil)
            return
        }

        do {
            try engine.start()
            let event = CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: min(1.0, intensity)),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: min(1.0, sharpness))
                ],
                relativeTime: 0,
                duration: 0.25
            )
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            // Haptics are optional; ignore transient controller engine failures.
        }
    }

    private func attach(controller: GCController) {
        guard let gamepad = controller.extendedGamepad else { return }
        let key = ObjectIdentifier(controller)

        lock.lock()
        guard isActive else {
            lock.unlock()
            return
        }
        let slot: UInt8
        if let existing = slots[key] {
            slot = existing
        } else if let nextFree = (UInt8(0)..<UInt8(16)).first(where: { controllersBySlot[$0] == nil }) {
            slot = nextFree
            slots[key] = slot
            controllersBySlot[slot] = controller
        } else {
            lock.unlock()
            return
        }
        let activeMask = activeGamepadMaskLocked()
        lock.unlock()

        let controllerType = Self.controllerType(for: controller)
        var capabilities: UInt16 = UInt16(LI_CCAP_ANALOG_TRIGGERS)
        if controller.haptics != nil {
            capabilities |= UInt16(LI_CCAP_RUMBLE)
        }
        let supportedButtons: UInt32 =
            UInt32(A_FLAG | B_FLAG | X_FLAG | Y_FLAG |
                   UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG |
                   LB_FLAG | RB_FLAG | PLAY_FLAG | BACK_FLAG |
                   LS_CLK_FLAG | RS_CLK_FLAG | SPECIAL_FLAG)

        LiSendControllerArrivalEvent(slot, activeMask, controllerType, supportedButtons, capabilities)

        gamepad.valueChangedHandler = { [weak self] pad, _ in
            self?.sendState(pad: pad, slot: slot)
        }
    }

    private func detach(controller: GCController) {
        let key = ObjectIdentifier(controller)
        controller.extendedGamepad?.valueChangedHandler = nil

        lock.lock()
        guard let slot = slots.removeValue(forKey: key) else {
            lock.unlock()
            return
        }
        controllersBySlot.removeValue(forKey: slot)
        let engine = hapticEngines.removeValue(forKey: slot)
        let activeMask = activeGamepadMaskLocked()
        lock.unlock()

        engine?.stop(completionHandler: nil)
        LiSendMultiControllerEvent(slot, activeMask, 0, 0, 0, 0, 0, 0, 0)
    }

    private func sendState(pad: GCExtendedGamepad, slot: UInt8) {
        lock.lock()
        guard isActive else {
            lock.unlock()
            return
        }
        let activeMask = activeGamepadMaskLocked()
        lock.unlock()

        var flags: Int32 = 0
        if pad.buttonA.isPressed { flags |= Int32(A_FLAG) }
        if pad.buttonB.isPressed { flags |= Int32(B_FLAG) }
        if pad.buttonX.isPressed { flags |= Int32(X_FLAG) }
        if pad.buttonY.isPressed { flags |= Int32(Y_FLAG) }
        if pad.dpad.up.isPressed { flags |= Int32(UP_FLAG) }
        if pad.dpad.down.isPressed { flags |= Int32(DOWN_FLAG) }
        if pad.dpad.left.isPressed { flags |= Int32(LEFT_FLAG) }
        if pad.dpad.right.isPressed { flags |= Int32(RIGHT_FLAG) }
        if pad.leftShoulder.isPressed { flags |= Int32(LB_FLAG) }
        if pad.rightShoulder.isPressed { flags |= Int32(RB_FLAG) }
        if pad.buttonMenu.isPressed { flags |= Int32(PLAY_FLAG) }
        if pad.buttonOptions?.isPressed == true { flags |= Int32(BACK_FLAG) }
        if pad.leftThumbstickButton?.isPressed == true { flags |= Int32(LS_CLK_FLAG) }
        if pad.rightThumbstickButton?.isPressed == true { flags |= Int32(RS_CLK_FLAG) }
        if pad.buttonHome?.isPressed == true { flags |= Int32(SPECIAL_FLAG) }

        if let dualSense = pad as? GCDualSenseGamepad, dualSense.touchpadButton.isPressed {
            flags |= Int32(TOUCHPAD_FLAG)
        }

        let leftTrigger = UInt8(clamping: Int((pad.leftTrigger.value * 255.0).rounded()))
        let rightTrigger = UInt8(clamping: Int((pad.rightTrigger.value * 255.0).rounded()))

        let leftX = Self.axisToInt16(pad.leftThumbstick.xAxis.value)
        let leftY = Self.axisToInt16(pad.leftThumbstick.yAxis.value)
        let rightX = Self.axisToInt16(pad.rightThumbstick.xAxis.value)
        let rightY = Self.axisToInt16(pad.rightThumbstick.yAxis.value)

        LiSendMultiControllerEvent(
            slot,
            activeMask,
            flags,
            leftTrigger,
            rightTrigger,
            leftX,
            leftY,
            rightX,
            rightY
        )
    }

    private func activeGamepadMaskLocked() -> UInt16 {
        var mask: UInt16 = 0
        for slot in controllersBySlot.keys where slot < 16 {
            mask |= (1 << slot)
        }
        return mask
    }

    private static func axisToInt16(_ value: Float) -> Int16 {
        let clamped = max(-1.0, min(1.0, value))
        if clamped < 0 {
            return Int16(clamping: Int((clamped * 32768.0).rounded()))
        }
        return Int16(clamping: Int((clamped * 32767.0).rounded()))
    }

    private static func controllerType(for controller: GCController) -> UInt8 {
        if controller.extendedGamepad is GCDualSenseGamepad || controller.extendedGamepad is GCDualShockGamepad {
            return UInt8(LI_CTYPE_PS)
        }
        if controller.extendedGamepad is GCXboxGamepad {
            return UInt8(LI_CTYPE_XBOX)
        }
        return UInt8(LI_CTYPE_UNKNOWN)
    }
}
