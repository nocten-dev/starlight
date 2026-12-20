import Foundation

protocol ControllerEventSink: Sendable {
    func arrival(slot: UInt8, activeMask: UInt16, type: UInt8, supportedButtons: UInt32, capabilities: UInt16)
    func state(slot: UInt8, activeMask: UInt16, state: OnScreenGamepadState)
}

struct LimelightControllerSink: ControllerEventSink {
    func arrival(slot: UInt8, activeMask: UInt16, type: UInt8, supportedButtons: UInt32, capabilities: UInt16) {
        LiSendControllerArrivalEvent(slot, activeMask, type, supportedButtons, capabilities)
    }

    func state(slot: UInt8, activeMask: UInt16, state: OnScreenGamepadState) {
        LiSendMultiControllerEvent(
            slot,
            activeMask,
            state.buttons,
            state.leftTrigger,
            state.rightTrigger,
            state.leftStickX,
            state.leftStickY,
            state.rightStickX,
            state.rightStickY
        )
    }
}

struct OnScreenGamepadState: Equatable, Sendable {
    var buttons: Int32 = 0
    var leftTrigger: UInt8 = 0
    var rightTrigger: UInt8 = 0
    var leftStickX: Int16 = 0
    var leftStickY: Int16 = 0
    var rightStickX: Int16 = 0
    var rightStickY: Int16 = 0

    static let released = OnScreenGamepadState()
}

@MainActor
final class OnScreenGamepad {
    private struct Registration: Equatable {
        let slot: UInt8
        let ownsArrival: Bool
    }

    static let controllerType = UInt8(LI_CTYPE_XBOX)
    static let supportedButtons = UInt32(
        A_FLAG | B_FLAG | X_FLAG | Y_FLAG |
        UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG |
        LB_FLAG | RB_FLAG | PLAY_FLAG | BACK_FLAG |
        LS_CLK_FLAG | RS_CLK_FLAG | SPECIAL_FLAG
    )
    static let capabilities = UInt16(LI_CCAP_ANALOG_TRIGGERS)

    var onReservedSlotsChanged: ((UInt16) -> Void)?

    private let sink: any ControllerEventSink
    private var presenters = 0
    private var connectionLive = false
    private var physicalMask: UInt16 = 0
    private var multiController = true
    private var registration: Registration?
    private var reportedReservedSlots: UInt16 = 0

    init(sink: any ControllerEventSink = LimelightControllerSink()) {
        self.sink = sink
    }

    var registeredSlot: UInt8? { registration?.slot }

    func viewDidAppear() {
        presenters += 1
        reconcile()
    }

    func viewDidDisappear() {
        presenters = max(0, presenters - 1)
        reconcile()
    }

    func connectionDidStart() {
        registration = nil
        connectionLive = true
        reconcile()
    }

    func connectionDidStop() {
        connectionLive = false
        reconcile()
        physicalMask = 0
    }

    func setPhysicalMask(_ mask: UInt16) {
        guard mask != physicalMask else { return }
        physicalMask = mask
        reconcile()
    }

    func setMultiController(_ enabled: Bool) {
        guard enabled != multiController else { return }
        multiController = enabled
        reconcile()
    }

    func send(_ state: OnScreenGamepadState) {
        guard let registration else { return }
        sink.state(slot: registration.slot, activeMask: physicalMask | Self.bit(registration.slot), state: state)
    }

    private func reconcile() {
        let desired = desiredRegistration()
        if desired != registration {
            if let old = registration {
                sendRemoval(old)
            }
            registration = desired
            if let new = desired, new.ownsArrival {
                sink.arrival(
                    slot: new.slot,
                    activeMask: physicalMask | Self.bit(new.slot),
                    type: Self.controllerType,
                    supportedButtons: Self.supportedButtons,
                    capabilities: Self.capabilities
                )
            }
        }
        reportReservedSlots()
    }

    private func desiredRegistration() -> Registration? {
        guard connectionLive, presenters > 0 else { return nil }
        guard multiController else {
            return Registration(slot: 0, ownsArrival: physicalMask & 1 == 0)
        }
        if let current = registration, current.ownsArrival, physicalMask & Self.bit(current.slot) == 0 {
            return current
        }
        let resolved = OnScreenControlsSlotResolver.resolve(physicalMask: physicalMask, multiController: true)
        guard physicalMask & Self.bit(resolved.slot) == 0 else { return nil }
        return Registration(slot: resolved.slot, ownsArrival: true)
    }

    private func sendRemoval(_ old: Registration) {
        guard old.ownsArrival, physicalMask & Self.bit(old.slot) == 0 else { return }
        sink.state(slot: old.slot, activeMask: physicalMask, state: .released)
    }

    private func reportReservedSlots() {
        let reserved: UInt16 = registration.map { $0.ownsArrival ? Self.bit($0.slot) : 0 } ?? 0
        guard reserved != reportedReservedSlots else { return }
        reportedReservedSlots = reserved
        onReservedSlotsChanged?(reserved)
    }

    private static func bit(_ slot: UInt8) -> UInt16 {
        slot < 16 ? 1 << UInt16(slot) : 0
    }
}
