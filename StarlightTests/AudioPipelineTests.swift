import XCTest
@testable import Starlight

final class AudioPipelineTests: XCTestCase {
    private final class MockAudioBackend: AudioOutputBackend, @unchecked Sendable {
        var errorToThrow: Error?
        private(set) var startCalls = 0
        private(set) var stopCalls = 0
        private(set) var receivedPackets = 0

        func start(parameters: AudioStreamParameters) throws {
            startCalls += 1
            if let errorToThrow {
                throw errorToThrow
            }
        }

        func enqueueOpusPacket(_ data: Data?) {
            receivedPackets += 1
        }

        func stop() {
            stopCalls += 1
        }
    }

    private final class StateRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var states: [AudioPipelineState] = []

        func append(_ state: AudioPipelineState) {
            lock.lock()
            states.append(state)
            lock.unlock()
        }

        var last: AudioPipelineState? {
            lock.lock()
            defer { lock.unlock() }
            return states.last
        }
    }

    private final class FailureToggle: @unchecked Sendable {
        private let lock = NSLock()
        private var fail = true

        var shouldFail: Bool {
            get {
                lock.lock()
                defer { lock.unlock() }
                return fail
            }
            set {
                lock.lock()
                fail = newValue
                lock.unlock()
            }
        }
    }

    func testInitFailureReturnsZeroAndContinuesMutedWithNotice() {
        let backend = MockAudioBackend()
        backend.errorToThrow = AudioBackendError.sessionActivationFailed("Another app holds audio — streaming muted.")

        let recorder = StateRecorder()
        let pipeline = AudioPipeline(backendFactory: { backend })
        pipeline.onStateChange = { state in
            recorder.append(state)
        }

        let initReturnCode = pipeline.initialize(parameters: AudioStreamParameters(), observeSession: false)

        // moonlight-common-c aborts the entire stream if audio init returns non-zero.
        XCTAssertEqual(initReturnCode, 0)
        XCTAssertTrue(pipeline.state.isDegraded)
        XCTAssertEqual(pipeline.state.noticeMessage, "Another app holds audio — streaming muted.")
        XCTAssertEqual(recorder.last, .degraded(reason: "Another app holds audio — streaming muted."))

        // Packets arriving while muted must be dropped cleanly without hitting the failed backend.
        pipeline.decodeAndPlay(packet: Data([0xF8, 0x01, 0x02]))
        pipeline.decodeAndPlay(packet: nil)
        XCTAssertEqual(backend.receivedPackets, 0)

        pipeline.stop()
        XCTAssertEqual(pipeline.state, .idle)
    }

    func testRetryRecoversAudioAfterDeviceBecomesAvailable() {
        let toggle = FailureToggle()
        let activeBackend = MockAudioBackend()

        let pipeline = AudioPipeline(backendFactory: {
            if toggle.shouldFail {
                let failing = MockAudioBackend()
                failing.errorToThrow = AudioBackendError.engineStartFailed("Bluetooth switching")
                return failing
            }
            return activeBackend
        })

        XCTAssertEqual(pipeline.initialize(parameters: AudioStreamParameters(), observeSession: false), 0)
        XCTAssertTrue(pipeline.state.isDegraded)

        toggle.shouldFail = false

        XCTAssertTrue(pipeline.retryAudio())
        XCTAssertEqual(pipeline.state, .active)

        pipeline.decodeAndPlay(packet: Data([0xF8, 0x10]))
        XCTAssertEqual(activeBackend.receivedPackets, 1)

        pipeline.stop()
    }

    func testAudioInterruptionDegradesAndResumesWithoutFailingStream() {
        let backend = MockAudioBackend()
        let pipeline = AudioPipeline(backendFactory: { backend })

        XCTAssertEqual(pipeline.initialize(parameters: AudioStreamParameters(), observeSession: false), 0)
        XCTAssertEqual(pipeline.state, .active)

        pipeline.handleAudioInterruptionBegan()
        XCTAssertTrue(pipeline.state.isDegraded)
        XCTAssertNotNil(pipeline.state.noticeMessage)

        pipeline.decodeAndPlay(packet: Data([0x01, 0x02]))
        XCTAssertEqual(backend.receivedPackets, 0)

        pipeline.handleAudioInterruptionEnded(shouldResume: true)
        XCTAssertEqual(pipeline.state, .active)

        pipeline.decodeAndPlay(packet: Data([0x01, 0x02]))
        XCTAssertEqual(backend.receivedPackets, 1)

        pipeline.stop()
    }
}
