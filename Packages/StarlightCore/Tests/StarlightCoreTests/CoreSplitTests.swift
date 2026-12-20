import XCTest
@testable import StarlightCore

final class CoreSplitTests: XCTestCase {
    func testBackgroundExecutionRunsAndReturnsValue() async throws {
        let result = try await BackgroundExecution.run("TestTask") {
            42
        }
        XCTAssertEqual(result, 42)
    }

    func testEphemeralIdentityGeneratesValidCertificate() throws {
        let material = try ClientIdentityStore.generateEphemeral(uniqueId: "FEDCBA9876543210")
        XCTAssertEqual(material.uniqueId, "FEDCBA9876543210")
        XCTAssertFalse(material.certificateDER.isEmpty)
        XCTAssertTrue(material.certificatePEM.contains("BEGIN CERTIFICATE"))
        XCTAssertFalse(material.certificateSignature.isEmpty)
    }

    func testAudioPipelineDegradesGracefullyWhenBackendFails() {
        final class FailingBackend: AudioOutputBackend, @unchecked Sendable {
            func start(parameters: AudioStreamParameters) throws {
                throw AudioBackendError.engineStartFailed("no device")
            }
            func enqueueOpusPacket(_ data: Data?) {}
            func stop() {}
        }

        let pipeline = AudioPipeline(backendFactory: { FailingBackend() })
        let rc = pipeline.initialize(parameters: AudioStreamParameters(), observeSession: false)
        XCTAssertEqual(rc, 0)
        XCTAssertTrue(pipeline.state.isDegraded)
        pipeline.stop()
        XCTAssertEqual(pipeline.state, .idle)
    }

    func testSpecialKeyShortcutsEmitKeyStrokes() {
        var emitted: [Int16] = []
        SpecialKeyShortcut.ctrlAltDelete.send { vk, _, _ in emitted.append(vk) }
        XCTAssertEqual(emitted, [0xA2, 0xA4, 0x2E, 0x2E, 0xA4, 0xA2])
    }

    @MainActor
    func testAppModelInitializesWithInjectedStore() {
        let suite = UserDefaults(suiteName: "StarlightCoreTests.\(UUID().uuidString)")!
        let model = AppModel(settingsStore: SettingsStore(defaults: suite))
        XCTAssertTrue(model.hosts.isEmpty)
        XCTAssertNil(model.boxArtCGImage(hostID: UUID(), appID: 1))
    }
}
