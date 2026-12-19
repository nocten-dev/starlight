import XCTest
@testable import Starlight

@MainActor
final class PairingAttemptControllerTests: XCTestCase {
    nonisolated private static let outcome = PairingOutcome(
        serverInfo: ServerInfo(
            hostname: "Gaming Rig",
            appVersion: "7.1.431.-1",
            gfeVersion: nil,
            uniqueId: "RIG0000000000001",
            macAddress: nil,
            pairStatus: true,
            currentGameId: 0,
            httpsPort: 47984,
            externalPort: nil,
            state: nil,
            serverCodecModeSupport: 1,
            maxLumaPixelsHEVC: 0
        ),
        serverCertPEM: "PEM"
    )

    private final class FakePairer: @unchecked Sendable {
        enum Step {
            case succeed
            case fail(StreamError)
            case hold
        }

        private let lock = NSLock()
        private var steps: [Step]
        private var held: CheckedContinuation<PairingOutcome, Error>?
        private var _pins: [String] = []

        init(_ steps: [Step]) {
            self.steps = steps
        }

        var pins: [String] { lock.withLock { _pins } }
        var isHolding: Bool { lock.withLock { held != nil } }

        func pair(host: Host, pin: String) async throws -> PairingOutcome {
            let step: Step = lock.withLock {
                _pins.append(pin)
                return steps.isEmpty ? .succeed : steps.removeFirst()
            }
            switch step {
            case .succeed:
                return PairingAttemptControllerTests.outcome
            case .fail(let error):
                throw error
            case .hold:
                return try await withCheckedThrowingContinuation { continuation in
                    lock.withLock { held = continuation }
                }
            }
        }

        func failHeld(_ error: Error) {
            let continuation = lock.withLock { () -> CheckedContinuation<PairingOutcome, Error>? in
                defer { held = nil }
                return held
            }
            continuation?.resume(throwing: error)
        }
    }

    private func makeController(
        _ pairer: FakePairer,
        pins: [String] = ["1111", "2222", "3333"],
        onPaired: @escaping @MainActor (PairingOutcome) -> Void = { _ in }
    ) -> PairingAttemptController {
        var queue = pins
        return PairingAttemptController(
            host: Host(name: "Gaming Rig", address: "10.0.0.10"),
            makePIN: { queue.isEmpty ? "0000" : queue.removeFirst() },
            pair: { host, pin in try await pairer.pair(host: host, pin: pin) },
            onPaired: onPaired
        )
    }

    private func waitUntil(_ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<400 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    func testTryAgainReusesThePinAndNewPinMakesAnother() async {
        let pairer = FakePairer([.fail(.hostOffline(hostName: "Gaming Rig")), .fail(.hostOffline(hostName: "Gaming Rig")), .succeed])
        let controller = makeController(pairer)
        XCTAssertEqual(controller.pin, "1111")

        controller.start()
        await waitUntil { if case .failed = controller.phase { return true } else { return false } }

        controller.retry()
        await waitUntil { pairer.pins.count == 2 }
        XCTAssertEqual(pairer.pins, ["1111", "1111"])
        XCTAssertEqual(controller.pin, "1111")
        await waitUntil { if case .failed = controller.phase { return true } else { return false } }

        controller.newPIN()
        await waitUntil { controller.phase == .paired }
        XCTAssertEqual(controller.pin, "2222")
        XCTAssertEqual(pairer.pins, ["1111", "1111", "2222"])
    }

    func testPinStaysTheSameAcrossAFailureAndAnAutomaticRestart() async {
        let pairer = FakePairer([.hold, .succeed])
        let controller = makeController(pairer)

        controller.start()
        await waitUntil { pairer.isHolding }
        controller.setSceneActive(false)
        pairer.failHeld(StreamError.hostOffline(hostName: "Gaming Rig"))
        await waitUntil { !controller.isAttempting }

        XCTAssertEqual(controller.phase, .waitingForHost, "a failure in the background must not show")

        controller.setSceneActive(true)
        await waitUntil { controller.phase == .paired }
        XCTAssertEqual(pairer.pins, ["1111", "1111"])
        XCTAssertEqual(controller.errorCount, 0)
    }

    func testAFailureThatLandsAfterComingBackIsStillRestartedOnce() async {
        let pairer = FakePairer([.hold, .succeed])
        let controller = makeController(pairer)

        controller.start()
        await waitUntil { pairer.isHolding }
        controller.setSceneActive(false)
        controller.setSceneActive(true)
        pairer.failHeld(StreamError.hostOffline(hostName: "Gaming Rig"))

        await waitUntil { controller.phase == .paired }
        XCTAssertEqual(pairer.pins, ["1111", "1111"])
    }

    func testARestartThatFailsOnItsOwnIsShownInsteadOfLooping() async {
        let pairer = FakePairer([.hold, .fail(.hostOffline(hostName: "Gaming Rig"))])
        let controller = makeController(pairer)

        controller.start()
        await waitUntil { pairer.isHolding }
        controller.setSceneActive(false)
        controller.setSceneActive(true)
        pairer.failHeld(StreamError.hostOffline(hostName: "Gaming Rig"))

        await waitUntil { if case .failed = controller.phase { return true } else { return false } }
        XCTAssertEqual(pairer.pins.count, 2)
        XCTAssertEqual(controller.errorCount, 1)
    }

    func testAFailureWhileTheAppStaysInTheForegroundIsShownRightAway() async {
        let pairer = FakePairer([.fail(.hostOffline(hostName: "Gaming Rig"))])
        let controller = makeController(pairer)

        controller.start()
        await waitUntil { if case .failed = controller.phase { return true } else { return false } }
        XCTAssertEqual(pairer.pins, ["1111"])
    }

    func testCancelStopsAnyRestartAndKeepsThePhase() async {
        let pairer = FakePairer([.hold])
        let controller = makeController(pairer)

        controller.start()
        await waitUntil { pairer.isHolding }
        controller.setSceneActive(false)
        controller.cancel()
        pairer.failHeld(CancellationError())
        controller.setSceneActive(true)
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(pairer.pins, ["1111"])
        XCTAssertFalse(controller.isAttempting)
    }

    func testSuccessReportsTheOutcomeOnce() async {
        let pairer = FakePairer([.succeed])
        var delivered: [PairingOutcome] = []
        let controller = makeController(pairer, onPaired: { delivered.append($0) })

        controller.start()
        await waitUntil { controller.phase == .paired }
        XCTAssertEqual(delivered, [Self.outcome])
        XCTAssertEqual(controller.successCount, 1)
    }
}
