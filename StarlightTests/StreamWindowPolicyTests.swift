import CoreGraphics
import XCTest
@testable import Starlight

final class StreamWindowPolicyTests: XCTestCase {
    private let windowA = UUID()
    private let windowB = UUID()
    private let hostA = UUID()
    private let hostB = UUID()

    private var monitor: ExternalDisplayDescriptor {
        ExternalDisplayDescriptor(
            isExternalNonInteractiveRole: true,
            isMirroring: false,
            pixelSize: CGSize(width: 2560, height: 1440),
            scale: 1,
            maxFPS: 60,
            supportsHDR: false
        )
    }

    // MARK: one stream at a time

    func testStartsWhenNoStreamIsActive() {
        let decision = StreamConcurrencyPolicy.decision(
            active: nil,
            requestedFromWindowID: windowA,
            hostID: hostA,
            appID: 101
        )
        XCTAssertEqual(decision, .start)
    }

    func testAnotherWindowAsksToEndTheActiveStreamFirst() {
        let current = StreamSummary(
            windowID: windowA,
            hostID: hostA,
            hostName: "Desk PC",
            appID: 101,
            appTitle: "Steam Big Picture"
        )
        let decision = StreamConcurrencyPolicy.decision(
            active: current,
            requestedFromWindowID: windowB,
            hostID: hostB,
            appID: 202
        )
        XCTAssertEqual(decision, .askToEndCurrent(current))
    }

    func testSameHostOrSameWindowStillAsksWhileAStreamIsActive() {
        let current = StreamSummary(
            windowID: windowA,
            hostID: hostA,
            hostName: "Desk PC",
            appID: 101,
            appTitle: "Steam Big Picture"
        )
        XCTAssertEqual(
            StreamConcurrencyPolicy.decision(active: current, requestedFromWindowID: windowB, hostID: hostA, appID: 101),
            .askToEndCurrent(current)
        )
        XCTAssertEqual(
            StreamConcurrencyPolicy.decision(active: current, requestedFromWindowID: windowA, hostID: hostA, appID: 102),
            .askToEndCurrent(current)
        )
    }

    // MARK: external display routing

    func testIPadRoutesToNonMirroringExternalDisplay() {
        let target = ExternalDisplayRoutingPolicy.target(
            isPad: true,
            hasHinge: false,
            originWindowID: windowA,
            externalDisplay: monitor
        )
        XCTAssertEqual(target, .externalDisplay)
    }

    func testIPadStaysInWindowWithoutExternalDisplay() {
        let target = ExternalDisplayRoutingPolicy.target(
            isPad: true,
            hasHinge: false,
            originWindowID: windowA,
            externalDisplay: nil
        )
        XCTAssertEqual(target, .window(windowA))
    }

    func testIPadStaysInWindowWhenExternalDisplayIsMirroring() {
        let mirrored = ExternalDisplayDescriptor(
            isExternalNonInteractiveRole: true,
            isMirroring: true,
            pixelSize: CGSize(width: 1920, height: 1080),
            scale: 1,
            maxFPS: 60,
            supportsHDR: false
        )
        let target = ExternalDisplayRoutingPolicy.target(
            isPad: true,
            hasHinge: false,
            originWindowID: windowA,
            externalDisplay: mirrored
        )
        XCTAssertEqual(target, .window(windowA))
    }

    func testIPadIgnoresNonExternalSceneRolesAndZeroSizedDisplays() {
        let interactiveScene = ExternalDisplayDescriptor(
            isExternalNonInteractiveRole: false,
            isMirroring: false,
            pixelSize: CGSize(width: 2560, height: 1440),
            scale: 2,
            maxFPS: 60,
            supportsHDR: true
        )
        let zeroSized = ExternalDisplayDescriptor(
            isExternalNonInteractiveRole: true,
            isMirroring: false,
            pixelSize: .zero,
            scale: 1,
            maxFPS: 60,
            supportsHDR: false
        )
        XCTAssertEqual(
            ExternalDisplayRoutingPolicy.target(isPad: true, hasHinge: false, originWindowID: windowA, externalDisplay: interactiveScene),
            .window(windowA)
        )
        XCTAssertEqual(
            ExternalDisplayRoutingPolicy.target(isPad: true, hasHinge: false, originWindowID: windowA, externalDisplay: zeroSized),
            .window(windowA)
        )
    }

    func testIPhoneAndDuoNeverRouteToExternalDisplay() {
        XCTAssertEqual(
            ExternalDisplayRoutingPolicy.target(isPad: false, hasHinge: false, originWindowID: windowA, externalDisplay: monitor),
            .window(windowA)
        )
        XCTAssertEqual(
            ExternalDisplayRoutingPolicy.target(isPad: false, hasHinge: true, originWindowID: windowA, externalDisplay: monitor),
            .window(windowA)
        )
        XCTAssertEqual(
            ExternalDisplayRoutingPolicy.target(isPad: true, hasHinge: true, originWindowID: windowA, externalDisplay: monitor),
            .window(windowA)
        )
    }

    // MARK: plug and unplug transitions

    func testUnplugMovesStreamBackToOriginWindow() {
        let action = ExternalDisplayRoutingPolicy.onExternalDisplayDisconnected(
            currentTarget: .externalDisplay,
            originWindowID: windowA,
            openWindowIDs: [windowB, windowA],
            sessionActive: true
        )
        XCTAssertEqual(action, .moveToWindow(windowA))
    }

    func testUnplugFallsBackToAnotherOpenWindowWhenOriginClosed() {
        let action = ExternalDisplayRoutingPolicy.onExternalDisplayDisconnected(
            currentTarget: .externalDisplay,
            originWindowID: windowA,
            openWindowIDs: [windowB],
            sessionActive: true
        )
        XCTAssertEqual(action, .moveToWindow(windowB))
    }

    func testUnplugEndsWithMessageWhenNoIPadWindowRemains() {
        let action = ExternalDisplayRoutingPolicy.onExternalDisplayDisconnected(
            currentTarget: .externalDisplay,
            originWindowID: windowA,
            openWindowIDs: [],
            sessionActive: true
        )
        XCTAssertEqual(action, .endWithMessage)
    }

    func testUnplugDoesNothingWhenStreamingInWindowOrIdle() {
        XCTAssertEqual(
            ExternalDisplayRoutingPolicy.onExternalDisplayDisconnected(
                currentTarget: .window(windowA),
                originWindowID: windowA,
                openWindowIDs: [windowA],
                sessionActive: true
            ),
            .none
        )
        XCTAssertEqual(
            ExternalDisplayRoutingPolicy.onExternalDisplayDisconnected(
                currentTarget: .externalDisplay,
                originWindowID: windowA,
                openWindowIDs: [windowA],
                sessionActive: false
            ),
            .none
        )
    }

    func testPluggingMonitorMidStreamMovesIPadStreamToExternalDisplay() {
        XCTAssertEqual(
            ExternalDisplayRoutingPolicy.onExternalDisplayConnected(
                isPad: true,
                hasHinge: false,
                currentTarget: .window(windowA),
                externalDisplay: monitor,
                sessionActive: true
            ),
            .externalDisplay
        )
        XCTAssertEqual(
            ExternalDisplayRoutingPolicy.onExternalDisplayConnected(
                isPad: false,
                hasHinge: true,
                currentTarget: .window(windowA),
                externalDisplay: monitor,
                sessionActive: true
            ),
            .window(windowA)
        )
    }

    // MARK: presentation ownership

    func testOnlyTheOwningWindowShowsAnInWindowStream() {
        XCTAssertTrue(ExternalDisplayRoutingPolicy.showsInWindow(target: .window(windowA), windowID: windowA))
        XCTAssertFalse(ExternalDisplayRoutingPolicy.showsInWindow(target: .window(windowA), windowID: windowB))
        XCTAssertTrue(ExternalDisplayRoutingPolicy.showsInWindow(target: .window(nil), windowID: windowA))
        XCTAssertFalse(ExternalDisplayRoutingPolicy.showsInWindow(target: .externalDisplay, windowID: windowA))
    }

    func testExternalPanelShowsOnlyOnIPadWhileStreamingExternally() {
        XCTAssertTrue(ExternalDisplayRoutingPolicy.showsExternalPanel(isPad: true, hasHinge: false, sessionActive: true, target: .externalDisplay))
        XCTAssertFalse(ExternalDisplayRoutingPolicy.showsExternalPanel(isPad: true, hasHinge: false, sessionActive: true, target: .window(windowA)))
        XCTAssertFalse(ExternalDisplayRoutingPolicy.showsExternalPanel(isPad: true, hasHinge: false, sessionActive: false, target: .externalDisplay))
        XCTAssertFalse(ExternalDisplayRoutingPolicy.showsExternalPanel(isPad: false, hasHinge: false, sessionActive: true, target: .externalDisplay))
        XCTAssertFalse(ExternalDisplayRoutingPolicy.showsExternalPanel(isPad: false, hasHinge: true, sessionActive: true, target: .externalDisplay))
    }
}
