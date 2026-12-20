import XCTest
@testable import Starlight

@MainActor
final class OnScreenGamepadTests: XCTestCase {
    private enum Call: Equatable {
        case arrival(slot: UInt8, mask: UInt16, type: UInt8, buttons: UInt32, capabilities: UInt16)
        case state(slot: UInt8, mask: UInt16, OnScreenGamepadState)
    }

    private final class Recorder: ControllerEventSink, @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [Call] = []

        var calls: [Call] { lock.withLock { recorded } }

        func arrival(slot: UInt8, activeMask: UInt16, type: UInt8, supportedButtons: UInt32, capabilities: UInt16) {
            lock.withLock {
                recorded.append(.arrival(slot: slot, mask: activeMask, type: type, buttons: supportedButtons, capabilities: capabilities))
            }
        }

        func state(slot: UInt8, activeMask: UInt16, state: OnScreenGamepadState) {
            lock.withLock { recorded.append(.state(slot: slot, mask: activeMask, state)) }
        }
    }

    private func make() -> (OnScreenGamepad, Recorder) {
        let recorder = Recorder()
        return (OnScreenGamepad(sink: recorder), recorder)
    }

    private func arrival(slot: UInt8, mask: UInt16) -> Call {
        .arrival(
            slot: slot,
            mask: mask,
            type: OnScreenGamepad.controllerType,
            buttons: OnScreenGamepad.supportedButtons,
            capabilities: OnScreenGamepad.capabilities
        )
    }

    private func removal(slot: UInt8, mask: UInt16) -> Call {
        .state(slot: slot, mask: mask, .released)
    }

    func testArrivalIsSentWhenTheConnectionGoesLiveWithThePadOnScreen() {
        let (pad, recorder) = make()
        pad.viewDidAppear()
        XCTAssertEqual(recorder.calls, [])
        pad.connectionDidStart()
        XCTAssertEqual(recorder.calls, [arrival(slot: 0, mask: 1)])
    }

    func testArrivalDescribesAnXboxPadWithTheFullButtonSetAndNoMotionOrRumble() {
        XCTAssertEqual(OnScreenGamepad.controllerType, UInt8(LI_CTYPE_XBOX))
        let expected = UInt32(
            A_FLAG | B_FLAG | X_FLAG | Y_FLAG | UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG |
            LB_FLAG | RB_FLAG | PLAY_FLAG | BACK_FLAG | LS_CLK_FLAG | RS_CLK_FLAG | SPECIAL_FLAG
        )
        XCTAssertEqual(OnScreenGamepad.supportedButtons, expected)
        XCTAssertEqual(OnScreenGamepad.capabilities, UInt16(LI_CCAP_ANALOG_TRIGGERS))
    }

    func testArrivalComesWhicheverOfViewAndConnectionComesSecond() {
        let (pad, recorder) = make()
        pad.connectionDidStart()
        XCTAssertEqual(recorder.calls, [])
        pad.viewDidAppear()
        XCTAssertEqual(recorder.calls, [arrival(slot: 0, mask: 1)])
    }

    func testArrivalIsSentAgainAfterAResumeFromBackground() {
        let (pad, recorder) = make()
        pad.viewDidAppear()
        pad.connectionDidStart()
        pad.connectionDidStop()
        pad.connectionDidStart()
        XCTAssertEqual(recorder.calls, [
            arrival(slot: 0, mask: 1),
            removal(slot: 0, mask: 0),
            arrival(slot: 0, mask: 1)
        ])
    }

    func testArrivalIsSentAgainWhenTheViewComesBackAfterAResume() {
        let (pad, recorder) = make()
        pad.viewDidAppear()
        pad.connectionDidStart()
        pad.connectionDidStop()
        pad.viewDidDisappear()
        pad.connectionDidStart()
        pad.viewDidAppear()
        XCTAssertEqual(recorder.calls, [
            arrival(slot: 0, mask: 1),
            removal(slot: 0, mask: 0),
            arrival(slot: 0, mask: 1)
        ])
    }

    func testHidingThePadSendsTheRemovalOnce() {
        let (pad, recorder) = make()
        pad.viewDidAppear()
        pad.connectionDidStart()
        pad.viewDidDisappear()
        pad.viewDidDisappear()
        pad.connectionDidStop()
        XCTAssertEqual(recorder.calls, [arrival(slot: 0, mask: 1), removal(slot: 0, mask: 0)])
    }

    func testStoppingTheStreamSendsTheRemovalOnceEvenWhenTheViewDisappearsAfterwards() {
        let (pad, recorder) = make()
        pad.viewDidAppear()
        pad.connectionDidStart()
        pad.connectionDidStop()
        pad.viewDidDisappear()
        XCTAssertEqual(recorder.calls, [arrival(slot: 0, mask: 1), removal(slot: 0, mask: 0)])
    }

    func testNoUpdateIsSentForASlotBeforeItsArrival() {
        let (pad, recorder) = make()
        var pressed = OnScreenGamepadState()
        pressed.buttons = Int32(A_FLAG)

        pad.send(pressed)
        pad.viewDidAppear()
        pad.send(pressed)
        XCTAssertEqual(recorder.calls, [])

        pad.connectionDidStart()
        pad.send(pressed)
        XCTAssertEqual(recorder.calls, [arrival(slot: 0, mask: 1), .state(slot: 0, mask: 1, pressed)])
    }

    func testNoUpdateIsSentAfterTheRemoval() {
        let (pad, recorder) = make()
        pad.viewDidAppear()
        pad.connectionDidStart()
        pad.viewDidDisappear()
        var pressed = OnScreenGamepadState()
        pressed.leftTrigger = 255
        pad.send(pressed)
        XCTAssertEqual(recorder.calls, [arrival(slot: 0, mask: 1), removal(slot: 0, mask: 0)])
    }

    func testThePadTakesTheFirstSlotNoPhysicalPadHolds() {
        let (pad, recorder) = make()
        pad.setPhysicalMask(0b101)
        pad.viewDidAppear()
        pad.connectionDidStart()
        XCTAssertEqual(pad.registeredSlot, 1)
        XCTAssertEqual(recorder.calls, [arrival(slot: 1, mask: 0b111)])
    }

    func testAPhysicalPadTakingTheSlotMovesThePadWithoutAnUnplugOfThePhysicalOne() {
        let (pad, recorder) = make()
        pad.viewDidAppear()
        pad.connectionDidStart()
        pad.setPhysicalMask(0b1)
        XCTAssertEqual(pad.registeredSlot, 1)
        XCTAssertEqual(recorder.calls, [arrival(slot: 0, mask: 1), arrival(slot: 1, mask: 0b11)])
    }

    func testThePadKeepsItsSlotWhenAPhysicalPadComesAndGoesElsewhere() {
        let (pad, recorder) = make()
        pad.viewDidAppear()
        pad.connectionDidStart()
        pad.setPhysicalMask(0b10)
        pad.setPhysicalMask(0)
        XCTAssertEqual(pad.registeredSlot, 0)
        XCTAssertEqual(recorder.calls, [arrival(slot: 0, mask: 1)])
    }

    func testRemovalKeepsThePhysicalPadsInTheMask() {
        let (pad, recorder) = make()
        pad.setPhysicalMask(0b1)
        pad.viewDidAppear()
        pad.connectionDidStart()
        pad.viewDidDisappear()
        XCTAssertEqual(recorder.calls, [arrival(slot: 1, mask: 0b11), removal(slot: 1, mask: 0b1)])
    }

    func testTheSlotIsReservedAgainstPhysicalPadsWhileThePadIsRegistered() {
        let (pad, _) = make()
        var reported: [UInt16] = []
        pad.onReservedSlotsChanged = { reported.append($0) }
        pad.viewDidAppear()
        pad.connectionDidStart()
        pad.viewDidDisappear()
        XCTAssertEqual(reported, [0b1, 0])
    }

    func testSingleControllerModeSharesSlotZeroWithAPhysicalPadAndLeavesTheArrivalAndRemovalToIt() {
        let (pad, recorder) = make()
        pad.setMultiController(false)
        pad.setPhysicalMask(0b1)
        pad.viewDidAppear()
        pad.connectionDidStart()
        var pressed = OnScreenGamepadState()
        pressed.buttons = Int32(B_FLAG)
        pad.send(pressed)
        pad.viewDidDisappear()
        XCTAssertEqual(recorder.calls, [.state(slot: 0, mask: 1, pressed)])
    }

    func testSingleControllerModeWithNoPhysicalPadRegistersSlotZero() {
        let (pad, recorder) = make()
        pad.setMultiController(false)
        pad.viewDidAppear()
        pad.connectionDidStart()
        XCTAssertEqual(recorder.calls, [arrival(slot: 0, mask: 1)])
    }

    func testAPhysicalMaskFromTheEarlierConnectionIsForgottenOnTheNextStart() {
        let (pad, recorder) = make()
        pad.setPhysicalMask(0b1)
        pad.viewDidAppear()
        pad.connectionDidStart()
        pad.connectionDidStop()
        pad.connectionDidStart()
        XCTAssertEqual(recorder.calls, [
            arrival(slot: 1, mask: 0b11),
            removal(slot: 1, mask: 0b1),
            arrival(slot: 0, mask: 1)
        ])
    }

    func testPhysicalSlotAssignmentSkipsReservedSlots() {
        var table = ControllerSlotTable<String>()
        XCTAssertEqual(table.attach("a", multiController: true, reservedSlots: 0b1)?.slot, 1)
        XCTAssertEqual(table.attach("b", multiController: true, reservedSlots: 0b1)?.slot, 2)
        XCTAssertEqual(table.attach("c", multiController: true)?.slot, 0)
    }
}
