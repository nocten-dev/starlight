import XCTest
@testable import Starlight

final class MoonlightSessionLifecycleTests: XCTestCase {
    private final class FakeDriver: NativeConnectionDriver, @unchecked Sendable {
        enum Event: Equatable {
            case startBegin
            case startEnd(Int32)
            case interrupt
            case stopBegin
            case stopEnd
        }

        private let lock = NSLock()
        private(set) var events: [Event] = []
        private(set) var concurrentStopDuringStartDetected = false
        private(set) var concurrentStartDuringStopDetected = false

        private var inStart = false
        private var inStop = false

        var startReturnCode: Int32 = 0
        var startGate: DispatchSemaphore?
        var onStartEntered: (() -> Void)?
        var stopDelaySeconds: TimeInterval = 0

        func startConnection(_ params: NativeStartParameters) -> Int32 {
            lock.withLock {
                if inStop {
                    concurrentStartDuringStopDetected = true
                }
                inStart = true
                events.append(.startBegin)
            }
            onStartEntered?()
            startGate?.wait()

            let rc = lock.withLock {
                let code = startReturnCode
                inStart = false
                events.append(.startEnd(code))
                return code
            }
            return rc
        }

        func interruptConnection() {
            lock.withLock {
                events.append(.interrupt)
            }
            // Unblock a waiting startConnection just as LiInterruptConnection wakes up sockets.
            startGate?.signal()
        }

        func stopConnection() {
            lock.withLock {
                if inStart {
                    concurrentStopDuringStartDetected = true
                }
                inStop = true
                events.append(.stopBegin)
            }
            if stopDelaySeconds > 0 {
                Thread.sleep(forTimeInterval: stopDelaySeconds)
            }
            lock.withLock {
                inStop = false
                events.append(.stopEnd)
            }
        }

        func snapshotEvents() -> [Event] {
            lock.withLock { events }
        }
    }

    private func sampleParams() -> NativeStartParameters {
        NativeStartParameters(
            address: "127.0.0.1",
            appVersion: "7.1.431.-1",
            gfeVersion: nil,
            rtspSessionURL: "rtsp://127.0.0.1:48010",
            serverCodecModeSupport: 259,
            width: 1920,
            height: 1080,
            fps: 60,
            bitrateKbps: 20_000,
            audioConfiguration: AudioChannelConfiguration.stereo.moonlightAudioConfiguration,
            supportedVideoFormats: Int32(VIDEO_FORMAT_H264),
            colorSpace: Int32(COLORSPACE_REC_709),
            colorRange: Int32(COLOR_RANGE_LIMITED),
            encryptionFlags: Int32(ENCFLG_AUDIO),
            riKey: Data(repeating: 0xAA, count: 16),
            riKeyId: 1
        )
    }

    func testStopDuringInFlightStartInterruptsFirstAndNeverRacesWithStart() async {
        let driver = FakeDriver()
        driver.startGate = DispatchSemaphore(value: 0)
        driver.startReturnCode = 0
        let entered = expectation(description: "start entered")
        driver.onStartEntered = { entered.fulfill() }

        let coordinator = NativeConnectionCoordinator(driver: driver)
        let cleanupCount = LockedCounter()

        let params = sampleParams()
        let startTask = Task {
            await coordinator.start(
                params,
                onBeforeStart: {},
                onCleanedUp: { cleanupCount.increment() }
            )
        }

        await fulfillment(of: [entered], timeout: 2.0)

        let stopTask = Task {
            await coordinator.stop {
                cleanupCount.increment()
            }
        }

        _ = await startTask.value
        await stopTask.value

        XCTAssertFalse(driver.concurrentStopDuringStartDetected)
        XCTAssertFalse(driver.concurrentStartDuringStopDetected)
        XCTAssertEqual(cleanupCount.value, 1)
        XCTAssertEqual(
            driver.snapshotEvents(),
            [.startBegin, .interrupt, .startEnd(0), .stopBegin, .stopEnd]
        )
    }

    func testFailedStartDoesNotDoubleStopAndStillRunsCleanup() async {
        let driver = FakeDriver()
        driver.startReturnCode = -1

        let coordinator = NativeConnectionCoordinator(driver: driver)
        let cleanupCount = LockedCounter()

        let rc = await coordinator.start(
            sampleParams(),
            onBeforeStart: {},
            onCleanedUp: { cleanupCount.increment() }
        )
        XCTAssertEqual(rc, -1)
        XCTAssertEqual(cleanupCount.value, 1)

        // Calling stop after a failed start must be a safe no-op.
        await coordinator.stop { cleanupCount.increment() }
        XCTAssertEqual(cleanupCount.value, 1)
        XCTAssertEqual(driver.snapshotEvents(), [.startBegin, .startEnd(-1)])
    }

    func testNewStartWaitsForPriorStopToFinish() async {
        let driver = FakeDriver()
        driver.stopDelaySeconds = 0.08
        let coordinator = NativeConnectionCoordinator(driver: driver)
        let cleanupCount = LockedCounter()

        let rc1 = await coordinator.start(sampleParams(), onBeforeStart: {}, onCleanedUp: { cleanupCount.increment() })
        XCTAssertEqual(rc1, 0)

        // Kick off stop (simulating backgrounding or termination) and immediately start again (Resume).
        let params2 = sampleParams()
        let stopTask = Task {
            await coordinator.stop { cleanupCount.increment() }
        }
        for _ in 0..<200 where !driver.snapshotEvents().contains(.stopBegin) {
            try? await Task.sleep(for: .milliseconds(5))
        }
        let start2Task = Task {
            await coordinator.start(params2, onBeforeStart: {}, onCleanedUp: { cleanupCount.increment() })
        }

        await stopTask.value
        let rc2 = await start2Task.value
        XCTAssertEqual(rc2, 0)
        XCTAssertFalse(driver.concurrentStartDuringStopDetected)
        XCTAssertFalse(driver.concurrentStopDuringStartDetected)
        XCTAssertEqual(
            driver.snapshotEvents(),
            [.startBegin, .startEnd(0), .interrupt, .stopBegin, .stopEnd, .startBegin, .startEnd(0)]
        )

        await coordinator.stop { cleanupCount.increment() }
        XCTAssertEqual(cleanupCount.value, 2)
    }

    func testTerminationStopCleansUpBeforeNextStreamStarts() async {
        let driver = FakeDriver()
        let coordinator = NativeConnectionCoordinator(driver: driver)
        let cleanupCount = LockedCounter()

        _ = await coordinator.start(sampleParams(), onBeforeStart: {}, onCleanedUp: { cleanupCount.increment() })
        // Host/network terminates the session -> stop must run and clean up.
        await coordinator.stop { cleanupCount.increment() }
        XCTAssertEqual(cleanupCount.value, 1)

        // Second stream in the same app session starts cleanly over fresh state.
        let rc2 = await coordinator.start(sampleParams(), onBeforeStart: {}, onCleanedUp: { cleanupCount.increment() })
        XCTAssertEqual(rc2, 0)
        await coordinator.stop { cleanupCount.increment() }
        XCTAssertEqual(cleanupCount.value, 2)
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() {
        lock.withLock { count += 1 }
    }

    var value: Int {
        lock.withLock { count }
    }
}
