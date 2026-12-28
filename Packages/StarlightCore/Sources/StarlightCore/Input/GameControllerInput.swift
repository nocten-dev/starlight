import CoreHaptics
import Foundation
import GameController

public struct ControllerSlotTable<ID: Hashable> {
    public private(set) var slotById: [ID: UInt8] = [:]
    public private(set) var membersBySlot: [UInt8: [ID]] = [:]

    public init() {}

    public mutating func attach(_ id: ID, multiController: Bool, reservedSlots: UInt16 = 0) -> (slot: UInt8, isFirstInSlot: Bool)? {
        if let existing = slotById[id] {
            return (existing, false)
        }
        let slot: UInt8
        if !multiController {
            slot = 0
        } else if let nextFree = (UInt8(0)..<UInt8(16)).first(where: {
            (membersBySlot[$0]?.isEmpty ?? true) && (reservedSlots & (1 << $0)) == 0
        }) {
            slot = nextFree
        } else {
            return nil
        }
        let wasEmpty = membersBySlot[slot]?.isEmpty ?? true
        slotById[id] = slot
        membersBySlot[slot, default: []].append(id)
        return (slot, wasEmpty)
    }

    public mutating func detach(_ id: ID) -> (slot: UInt8, slotEmptied: Bool, newPrimary: ID?)? {
        guard let slot = slotById.removeValue(forKey: id) else { return nil }
        var members = membersBySlot[slot] ?? []
        members.removeAll { $0 == id }
        if members.isEmpty {
            membersBySlot.removeValue(forKey: slot)
            return (slot, true, nil)
        } else {
            membersBySlot[slot] = members
            return (slot, false, members.first)
        }
    }

    public func primaryId(for slot: UInt8) -> ID? {
        membersBySlot[slot]?.first
    }

    public var activeMask: UInt16 {
        var mask: UInt16 = 0
        for (slot, members) in membersBySlot where !members.isEmpty && slot < 16 {
            mask |= (1 << slot)
        }
        return mask
    }

    public var connectedCount: Int {
        slotById.count
    }

    public mutating func removeAll() {
        slotById.removeAll()
        membersBySlot.removeAll()
    }
}

public final class GameControllerInput: @unchecked Sendable {
    public init() {}

    private enum HapticLocalityKey: Hashable {
        case primary
        case leftTrigger
        case rightTrigger

        var gcLocality: GCHapticsLocality {
            switch self {
            case .primary: return .default
            case .leftTrigger: return .leftTrigger
            case .rightTrigger: return .rightTrigger
            }
        }
    }

    private struct HapticChannelKey: Hashable {
        let slot: UInt8
        let locality: HapticLocalityKey
    }

    private final class HapticChannel: @unchecked Sendable {
        let engine: CHHapticEngine
        let player: CHHapticAdvancedPatternPlayer
        private let channelLock = NSLock()
        private var engineRunning = false
        private var playerPlaying = false

        init(controller: GCController, locality: GCHapticsLocality) throws {
            guard let engine = controller.haptics?.createEngine(withLocality: locality) else {
                throw NSError(domain: "Starlight.Haptics", code: 1)
            }
            let event = CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.0)
                ],
                relativeTime: 0,
                duration: 30.0
            )
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            let player = try engine.makeAdvancedPlayer(with: pattern)
            player.loopEnabled = true
            player.loopEnd = 30.0

            self.engine = engine
            self.player = player

            engine.resetHandler = { [weak self] in
                self?.markStopped()
            }
            engine.stoppedHandler = { [weak self] _ in
                self?.markStopped()
            }
        }

        private func markStopped() {
            channelLock.lock()
            engineRunning = false
            playerPlaying = false
            channelLock.unlock()
        }

        func update(intensity: Float, sharpness: Float) {
            channelLock.lock()
            defer { channelLock.unlock() }

            let clampedIntensity = max(0, min(1, intensity))
            let clampedSharpness = max(0, min(1, sharpness))

            if clampedIntensity <= 0.01 {
                if playerPlaying {
                    try? player.stop(atTime: CHHapticTimeImmediate)
                    playerPlaying = false
                }
                return
            }

            do {
                if !engineRunning {
                    try engine.start()
                    engineRunning = true
                }
                let params = [
                    CHHapticDynamicParameter(
                        parameterID: .hapticIntensityControl,
                        value: clampedIntensity,
                        relativeTime: 0
                    ),
                    CHHapticDynamicParameter(
                        parameterID: .hapticSharpnessControl,
                        value: clampedSharpness,
                        relativeTime: 0
                    )
                ]
                if !playerPlaying {
                    try player.start(atTime: CHHapticTimeImmediate)
                    playerPlaying = true
                }
                try player.sendParameters(params, atTime: CHHapticTimeImmediate)
            } catch {
                engineRunning = false
                playerPlaying = false
            }
        }

        func shutdown() {
            channelLock.lock()
            if playerPlaying {
                try? player.stop(atTime: CHHapticTimeImmediate)
                playerPlaying = false
            }
            engineRunning = false
            channelLock.unlock()
            engine.stop(completionHandler: nil)
        }
    }

    private let lock = NSLock()
    private var slotTable = ControllerSlotTable<ObjectIdentifier>()
    private var controllersById: [ObjectIdentifier: GCController] = [:]
    private var hapticChannels: [HapticChannelKey: HapticChannel] = [:]
    private var accelTimers: [UInt8: Timer] = [:]
    private var gyroTimers: [UInt8: Timer] = [:]
    private var touchpadDown: [UInt8: (Bool, Bool)] = [:]
    private var batteryTimer: Timer?
    private var tokens: [NSObjectProtocol] = []
    private var isActive = false
    private var exitComboFired = false

    private var multiController = true
    private var swapABXY = false
    private var reservedSlots: UInt16 = 0

    public func setReservedSlots(_ mask: UInt16) {
        lock.lock()
        reservedSlots = mask
        lock.unlock()
    }

    public var onExitCombo: (@Sendable () -> Void)?
    public var onControllerCountChanged: (@Sendable (Int, UInt16) -> Void)?
    public var onGamepadInputActivity: (@Sendable () -> Void)?

    public func configure(multiController: Bool, swapABXY: Bool) {
        lock.lock()
        self.multiController = multiController
        self.swapABXY = swapABXY
        lock.unlock()
    }

    public func start() {
        lock.lock()
        guard !isActive else {
            lock.unlock()
            return
        }
        isActive = true
        exitComboFired = false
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
        notifyControllerCount()

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.batteryTimer?.invalidate()
            self.batteryTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
                self?.reportAllBatteryStates()
            }
        }
    }

    public func stop() {
        lock.lock()
        guard isActive else {
            lock.unlock()
            return
        }
        isActive = false
        let existingTokens = tokens
        tokens.removeAll()
        let controllers = Array(controllersById.values)
        controllersById.removeAll()
        slotTable.removeAll()
        touchpadDown.removeAll()
        let allChannels = Array(hapticChannels.values)
        hapticChannels.removeAll()
        let allTimers = Array(accelTimers.values) + Array(gyroTimers.values)
        accelTimers.removeAll()
        gyroTimers.removeAll()
        lock.unlock()

        for token in existingTokens {
            NotificationCenter.default.removeObserver(token)
        }
        for controller in controllers {
            controller.extendedGamepad?.valueChangedHandler = nil
            Self.clearExtraHandlers(on: controller)
            if let ds = controller.extendedGamepad as? GCDualSenseGamepad {
                ds.touchpadPrimary.valueChangedHandler = nil
                ds.touchpadSecondary.valueChangedHandler = nil
                ds.leftTrigger.setModeOff()
                ds.rightTrigger.setModeOff()
            }
        }
        for channel in allChannels {
            channel.shutdown()
        }
        DispatchQueue.main.async { [weak self] in
            self?.batteryTimer?.invalidate()
            self?.batteryTimer = nil
            for timer in allTimers {
                timer.invalidate()
            }
        }
    }

    public func rumble(controllerNumber: UInt16, lowFreqMotor: UInt16, highFreqMotor: UInt16) {
        guard controllerNumber < 16 else { return }
        let slot = UInt8(controllerNumber)

        let intensity = max(Float(lowFreqMotor), Float(highFreqMotor)) / Float(UInt16.max)
        let sharpness = Float(highFreqMotor) / Float(UInt16.max)
        playHaptic(slot: slot, locality: .primary, intensity: intensity, sharpness: sharpness)
    }

    public func rumbleTriggers(controllerNumber: UInt16, leftTriggerMotor: UInt16, rightTriggerMotor: UInt16) {
        guard controllerNumber < 16 else { return }
        let slot = UInt8(controllerNumber)

        let leftIntensity = Float(leftTriggerMotor) / Float(UInt16.max)
        let rightIntensity = Float(rightTriggerMotor) / Float(UInt16.max)
        playHaptic(slot: slot, locality: .leftTrigger, intensity: leftIntensity, sharpness: 0.6)
        playHaptic(slot: slot, locality: .rightTrigger, intensity: rightIntensity, sharpness: 0.6)
    }

    public func setMotionEventState(controllerNumber: UInt16, motionType: UInt8, reportRateHz: UInt16) {
        guard controllerNumber < 16 else { return }
        let slot = UInt8(controllerNumber)

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard self.isActive, let controller = self.primaryControllerLocked(for: slot), let motion = controller.motion else {
                self.lock.unlock()
                return
            }

            if motionType == UInt8(LI_MOTION_TYPE_ACCEL) {
                self.accelTimers[slot]?.invalidate()
                self.accelTimers.removeValue(forKey: slot)
            } else if motionType == UInt8(LI_MOTION_TYPE_GYRO) {
                self.gyroTimers[slot]?.invalidate()
                self.gyroTimers.removeValue(forKey: slot)
            }
            self.lock.unlock()

            guard reportRateHz > 0 else { return }
            let interval = 1.0 / Double(min(reportRateHz, 250))

            if motionType == UInt8(LI_MOTION_TYPE_ACCEL), motion.hasGravityAndUserAcceleration {
                motion.sensorsActive = true
                let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.lock.lock()
                    let currentMotion = self.primaryControllerLocked(for: slot)?.motion
                    self.lock.unlock()
                    guard let currentMotion else { return }
                    let g = currentMotion.gravity
                    let u = currentMotion.userAcceleration
                    let scale: Float = 9.80665
                    let x = Float(-(g.x + u.x)) * scale
                    let y = Float((g.y + u.y)) * scale
                    let z = Float(-(g.z + u.z)) * scale
                    LiSendControllerMotionEvent(slot, UInt8(LI_MOTION_TYPE_ACCEL), x, y, z)
                }
                self.lock.lock()
                self.accelTimers[slot] = timer
                self.lock.unlock()
            } else if motionType == UInt8(LI_MOTION_TYPE_GYRO), motion.hasRotationRate {
                motion.sensorsActive = true
                let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.lock.lock()
                    let currentMotion = self.primaryControllerLocked(for: slot)?.motion
                    self.lock.unlock()
                    guard let currentMotion else { return }
                    let r = currentMotion.rotationRate
                    let radToDeg: Float = 180.0 / .pi
                    LiSendControllerMotionEvent(
                        slot,
                        UInt8(LI_MOTION_TYPE_GYRO),
                        Float(r.x) * radToDeg,
                        Float(r.z) * radToDeg,
                        Float(-r.y) * radToDeg
                    )
                }
                self.lock.lock()
                self.gyroTimers[slot] = timer
                self.lock.unlock()
            }
        }
    }

    public func setControllerLED(controllerNumber: UInt16, r: UInt8, g: UInt8, b: UInt8) {
        guard controllerNumber < 16 else { return }
        let slot = UInt8(controllerNumber)

        lock.lock()
        let controller = primaryControllerLocked(for: slot)
        lock.unlock()

        controller?.light?.color = GCColor(
            red: Float(r) / 255.0,
            green: Float(g) / 255.0,
            blue: Float(b) / 255.0
        )
    }

    func setAdaptiveTriggers(
        controllerNumber: UInt16,
        eventFlags: UInt8,
        typeLeft: UInt8,
        typeRight: UInt8,
        left: [UInt8],
        right: [UInt8]
    ) {
        guard controllerNumber < 16 else { return }
        let slot = UInt8(controllerNumber)

        lock.lock()
        let controller = isActive ? primaryControllerLocked(for: slot) : nil
        lock.unlock()

        guard let dualSense = controller?.extendedGamepad as? GCDualSenseGamepad else { return }
        let update = DualSenseTriggerEffect.Update(eventFlags: eventFlags)
        if update.left {
            DualSenseTriggerEffect.decode(type: typeLeft, payload: left).apply(to: dualSense.leftTrigger)
        }
        if update.right {
            DualSenseTriggerEffect.decode(type: typeRight, payload: right).apply(to: dualSense.rightTrigger)
        }
    }

    private func playHaptic(slot: UInt8, locality: HapticLocalityKey, intensity: Float, sharpness: Float) {
        let key = HapticChannelKey(slot: slot, locality: locality)
        lock.lock()
        guard isActive, let controller = primaryControllerLocked(for: slot) else {
            lock.unlock()
            return
        }
        let existingChannel = hapticChannels[key]
        lock.unlock()

        let channel: HapticChannel
        if let existingChannel {
            channel = existingChannel
        } else {
            guard intensity > 0.01 else { return }
            guard let created = try? HapticChannel(controller: controller, locality: locality.gcLocality) else {
                return
            }
            lock.lock()
            if isActive, primaryControllerLocked(for: slot) === controller {
                if let raced = hapticChannels[key] {
                    channel = raced
                } else {
                    hapticChannels[key] = created
                    channel = created
                }
            } else {
                lock.unlock()
                created.shutdown()
                return
            }
            lock.unlock()
            if channel !== created {
                created.shutdown()
            }
        }

        channel.update(intensity: intensity, sharpness: sharpness)
    }

    private func attach(controller: GCController) {
        guard let gamepad = controller.extendedGamepad else { return }
        let key = ObjectIdentifier(controller)

        lock.lock()
        guard isActive else {
            lock.unlock()
            return
        }
        guard let assigned = slotTable.attach(key, multiController: multiController, reservedSlots: reservedSlots) else {
            lock.unlock()
            return
        }
        let slot = assigned.slot
        controllersById[key] = controller
        let activeMask = activeGamepadMaskLocked()
        lock.unlock()

        let controllerType = Self.controllerType(for: controller)
        var capabilities: UInt16 = UInt16(LI_CCAP_ANALOG_TRIGGERS)
        if let haptics = controller.haptics {
            capabilities |= UInt16(LI_CCAP_RUMBLE)
            if haptics.supportedLocalities.contains(.leftTrigger) || haptics.supportedLocalities.contains(.rightTrigger) {
                capabilities |= UInt16(LI_CCAP_TRIGGER_RUMBLE)
            }
        }
        if let motion = controller.motion {
            if motion.hasGravityAndUserAcceleration {
                capabilities |= UInt16(LI_CCAP_ACCEL)
            }
            if motion.hasRotationRate {
                capabilities |= UInt16(LI_CCAP_GYRO)
            }
        }
        if controller.light != nil {
            capabilities |= UInt16(LI_CCAP_RGB_LED)
        }
        if controller.battery != nil {
            capabilities |= UInt16(LI_CCAP_BATTERY_STATE)
        }
        if gamepad is GCDualSenseGamepad {
            capabilities |= UInt16(LI_CCAP_TOUCHPAD)
        }

        var supportedButtons: UInt32 =
            UInt32(A_FLAG | B_FLAG | X_FLAG | Y_FLAG |
                   UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG |
                   LB_FLAG | RB_FLAG | PLAY_FLAG | BACK_FLAG |
                   LS_CLK_FLAG | RS_CLK_FLAG | SPECIAL_FLAG)
        if gamepad is GCDualSenseGamepad {
            supportedButtons |= UInt32(TOUCHPAD_FLAG)
        }
        let extras = ExtraControllerButton.inputs(of: controller.physicalInputProfile)
        supportedButtons |= ExtraControllerButton.supportedFlags(present: Set(extras.keys))

        LiSendControllerArrivalEvent(slot, activeMask, controllerType, supportedButtons, capabilities)
        reportBattery(controller: controller, slot: slot)

        gamepad.valueChangedHandler = { [weak self] pad, _ in
            self?.sendState(pad: pad, slot: slot, extras: extras)
        }
        // paddles and the misc button are not elements of the extended gamepad, so its handler
        // does not fire for them
        for input in extras.values.joined() {
            input.valueChangedHandler = { [weak self, weak gamepad] _, _, _ in
                guard let self, let gamepad else { return }
                self.sendState(pad: gamepad, slot: slot, extras: extras)
            }
        }
        // the share button is a system screenshot gesture unless the app takes it
        for input in extras[.misc] ?? [] {
            input.preferredSystemGestureState = .disabled
        }

        if let dualSense = gamepad as? GCDualSenseGamepad {
            dualSense.touchpadPrimary.valueChangedHandler = { [weak self] _, x, y in
                self?.handleDualSenseTouch(slot: slot, fingerIndex: 0, x: x, y: y)
            }
            dualSense.touchpadSecondary.valueChangedHandler = { [weak self] _, x, y in
                self?.handleDualSenseTouch(slot: slot, fingerIndex: 1, x: x, y: y)
            }
        }

        notifyControllerCount()
    }

    private func detach(controller: GCController) {
        let key = ObjectIdentifier(controller)
        controller.extendedGamepad?.valueChangedHandler = nil
        Self.clearExtraHandlers(on: controller)
        if let ds = controller.extendedGamepad as? GCDualSenseGamepad {
            ds.touchpadPrimary.valueChangedHandler = nil
            ds.touchpadSecondary.valueChangedHandler = nil
        }

        lock.lock()
        let wasPrimary = slotTable.slotById[key].flatMap { slotTable.primaryId(for: $0) } == key
        guard let detached = slotTable.detach(key) else {
            lock.unlock()
            return
        }
        controllersById.removeValue(forKey: key)
        let slot = detached.slot
        var removedChannels: [HapticChannel] = []
        var t1: Timer?
        var t2: Timer?
        if detached.slotEmptied || wasPrimary {
            removedChannels = [
                hapticChannels.removeValue(forKey: HapticChannelKey(slot: slot, locality: .primary)),
                hapticChannels.removeValue(forKey: HapticChannelKey(slot: slot, locality: .leftTrigger)),
                hapticChannels.removeValue(forKey: HapticChannelKey(slot: slot, locality: .rightTrigger))
            ].compactMap { $0 }
        }
        if detached.slotEmptied {
            t1 = accelTimers.removeValue(forKey: slot)
            t2 = gyroTimers.removeValue(forKey: slot)
            touchpadDown.removeValue(forKey: slot)
        }
        let activeMask = activeGamepadMaskLocked()
        lock.unlock()

        for channel in removedChannels {
            channel.shutdown()
        }
        if t1 != nil || t2 != nil {
            DispatchQueue.main.async {
                t1?.invalidate()
                t2?.invalidate()
            }
        }
        if detached.slotEmptied {
            LiSendMultiControllerEvent(slot, activeMask, 0, 0, 0, 0, 0, 0, 0)
        }
        notifyControllerCount()
    }

    private func handleDualSenseTouch(slot: UInt8, fingerIndex: Int, x: Float, y: Float) {
        let normalizedX = (x + 1.0) * 0.5
        let normalizedY = (1.0 - y) * 0.5
        let isTouching = (x != 0 || y != 0)

        lock.lock()
        var current = touchpadDown[slot] ?? (false, false)
        let wasDown = (fingerIndex == 0) ? current.0 : current.1
        if fingerIndex == 0 {
            current.0 = isTouching
        } else {
            current.1 = isTouching
        }
        touchpadDown[slot] = current
        lock.unlock()

        let pointerId = UInt32(fingerIndex)
        if isTouching {
            let eventType: UInt8 = wasDown ? UInt8(LI_TOUCH_EVENT_MOVE) : UInt8(LI_TOUCH_EVENT_DOWN)
            LiSendControllerTouchEvent(slot, eventType, pointerId, normalizedX, normalizedY, 1.0)
        } else if wasDown {
            LiSendControllerTouchEvent(slot, UInt8(LI_TOUCH_EVENT_UP), pointerId, normalizedX, normalizedY, 0.0)
        }
    }

    private func reportAllBatteryStates() {
        lock.lock()
        var snapshot: [(UInt8, GCController)] = []
        for slot in slotTable.membersBySlot.keys {
            if let controller = primaryControllerLocked(for: slot) {
                snapshot.append((slot, controller))
            }
        }
        lock.unlock()
        for (slot, controller) in snapshot {
            reportBattery(controller: controller, slot: slot)
        }
    }

    private func reportBattery(controller: GCController, slot: UInt8) {
        guard let battery = controller.battery else { return }
        let state: UInt8
        switch battery.batteryState {
        case .discharging: state = UInt8(LI_BATTERY_STATE_DISCHARGING)
        case .charging: state = UInt8(LI_BATTERY_STATE_CHARGING)
        case .full: state = UInt8(LI_BATTERY_STATE_FULL)
        default: state = UInt8(LI_BATTERY_STATE_UNKNOWN)
        }
        let percentage: UInt8
        if battery.batteryLevel >= 0 {
            percentage = UInt8(clamping: Int((battery.batteryLevel * 100.0).rounded()))
        } else {
            percentage = UInt8(LI_BATTERY_PERCENTAGE_UNKNOWN)
        }
        LiSendControllerBatteryEvent(slot, state, percentage)
    }

    private func sendState(
        pad: GCExtendedGamepad,
        slot: UInt8,
        extras: [ExtraControllerButton: [GCControllerButtonInput]] = [:]
    ) {
        lock.lock()
        guard isActive else {
            lock.unlock()
            return
        }
        let activeMask = activeGamepadMaskLocked()
        let swap = swapABXY
        let alreadyFiredExit = exitComboFired
        let activityCallback = onGamepadInputActivity
        lock.unlock()

        var flags: Int32 = 0
        if pad.buttonA.isPressed { flags |= Int32(swap ? B_FLAG : A_FLAG) }
        if pad.buttonB.isPressed { flags |= Int32(swap ? A_FLAG : B_FLAG) }
        if pad.buttonX.isPressed { flags |= Int32(swap ? Y_FLAG : X_FLAG) }
        if pad.buttonY.isPressed { flags |= Int32(swap ? X_FLAG : Y_FLAG) }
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
        flags |= ExtraControllerButton.flags(pressed: ExtraControllerButton.pressed(in: extras))

        // Exit stream button combo (Start + Select + L1 + R1), matching Moonlight iOS.
        let exitMask = Int32(PLAY_FLAG | BACK_FLAG | LB_FLAG | RB_FLAG)
        if (flags & exitMask) == exitMask && !alreadyFiredExit {
            lock.lock()
            exitComboFired = true
            let exitHandler = onExitCombo
            lock.unlock()
            exitHandler?()
            return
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

        if flags != 0 || leftTrigger > 10 || rightTrigger > 10 ||
            abs(Int(leftX)) > 4000 || abs(Int(leftY)) > 4000 ||
            abs(Int(rightX)) > 4000 || abs(Int(rightY)) > 4000 {
            activityCallback?()
        }
    }

    private static func clearExtraHandlers(on controller: GCController) {
        for input in ExtraControllerButton.inputs(of: controller.physicalInputProfile).values.joined() {
            input.valueChangedHandler = nil
            input.preferredSystemGestureState = .enabled
        }
    }

    private func notifyControllerCount() {
        lock.lock()
        let count = slotTable.connectedCount
        let mask = slotTable.activeMask
        let cb = onControllerCountChanged
        lock.unlock()
        cb?(count, mask)
    }

    private func primaryControllerLocked(for slot: UInt8) -> GCController? {
        guard let id = slotTable.primaryId(for: slot) else { return nil }
        return controllersById[id]
    }

    private func activeGamepadMaskLocked() -> UInt16 {
        slotTable.activeMask | reservedSlots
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
