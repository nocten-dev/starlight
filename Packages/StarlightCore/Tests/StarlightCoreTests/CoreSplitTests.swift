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

    func testSceneMetricsSubtractsVerticalInsetsAndDecodesLegacyPayload() throws {
        let notched = StreamSceneMetrics(
            nativePixels: CGSize(width: 3024, height: 1964),
            leadingInsetPixels: 0,
            trailingInsetPixels: 0,
            topInsetPixels: 74,
            scale: 2
        )
        let safe = notched.safeRect(screen: nil)
        XCTAssertEqual(safe.rect, CGRect(x: 0, y: 74, width: 3024, height: 1890))
        XCTAssertEqual(notched.safeAreaPixels(cornerRadiusPixels: 0), CGSize(width: 3024, height: 1890))

        let roundTripped = try JSONDecoder().decode(StreamSceneMetrics.self, from: JSONEncoder().encode(notched))
        XCTAssertEqual(roundTripped, notched)

        let legacy = Data(#"{"nativePixels":[1920,1080],"leadingInsetPixels":0,"trailingInsetPixels":0,"scale":2}"#.utf8)
        let decoded = try JSONDecoder().decode(StreamSceneMetrics.self, from: legacy)
        XCTAssertEqual(decoded.topInsetPixels, 0)
        XCTAssertEqual(decoded.bottomInsetPixels, 0)
        XCTAssertEqual(decoded.safeRect(screen: nil).rect, CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    func testDefaultVideoScalingMatchesPlatform() {
        #if os(macOS)
        XCTAssertEqual(StreamSettings.default.videoScaling, .fit)
        #else
        XCTAssertEqual(StreamSettings.default.videoScaling, .fill)
        #endif
    }

    func testOpenStreamInNewWindowDefaultsOffAndDecodesLegacyPayload() throws {
        XCTAssertFalse(StreamSettings.default.openStreamInNewWindow)

        var updated = StreamSettings.default
        updated.openStreamInNewWindow = true
        let encoded = try JSONEncoder().encode(updated)
        let roundTripped = try JSONDecoder().decode(StreamSettings.self, from: encoded)
        XCTAssertTrue(roundTripped.openStreamInNewWindow)

        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        raw.removeValue(forKey: "openStreamInNewWindow")
        let legacyData = try JSONSerialization.data(withJSONObject: raw)
        let legacyDecoded = try JSONDecoder().decode(StreamSettings.self, from: legacyData)
        XCTAssertFalse(legacyDecoded.openStreamInNewWindow)
    }

    @MainActor
    func testDisconnectAndWaitCompletesCleanlyOnIdleSession() async {
        let session = MoonlightSession()
        await session.disconnectAndWait()
        XCTAssertEqual(session.state, .ended(nil))
    }

    func testFrameRateDecodesLegacyClampsAndScalesBitrate() throws {
        XCTAssertEqual(try JSONDecoder().decode(FrameRateOption.self, from: Data("30".utf8)), .fps30)
        XCTAssertEqual(try JSONDecoder().decode(FrameRateOption.self, from: Data("60".utf8)), .fps60)
        XCTAssertEqual(try JSONDecoder().decode(FrameRateOption.self, from: Data("120".utf8)), .fps120)
        XCTAssertEqual(try JSONDecoder().decode(FrameRateOption.self, from: Data("144".utf8)), .fps144)

        XCTAssertEqual(FrameRateOption(0).rawValue, FrameRateOption.minFPS)
        XCTAssertEqual(FrameRateOption(999).rawValue, FrameRateOption.maxFPS)
        XCTAssertEqual(try JSONDecoder().decode(FrameRateOption.self, from: Data("5".utf8)).rawValue, FrameRateOption.minFPS)
        XCTAssertEqual(try JSONDecoder().decode(FrameRateOption.self, from: Data("800".utf8)).rawValue, FrameRateOption.maxFPS)

        XCTAssertEqual(FrameRateOption.supported(maxDisplayFPS: 60).map(\.rawValue), [30, 40, 48, 60])
        XCTAssertEqual(FrameRateOption.supported(maxDisplayFPS: 120).map(\.rawValue), [30, 40, 48, 60, 90, 120])
        XCTAssertEqual(FrameRateOption.supported(maxDisplayFPS: 144).map(\.rawValue), [30, 40, 48, 60, 90, 120, 144])
        XCTAssertEqual(FrameRateOption.supported(maxDisplayFPS: 165).map(\.rawValue), [30, 40, 48, 60, 90, 120, 144, 165])
        XCTAssertEqual(FrameRateOption.supported(maxDisplayFPS: 240).map(\.rawValue), [30, 40, 48, 60, 90, 120, 144, 165, 240])
        XCTAssertEqual(FrameRateOption.supported(maxDisplayFPS: 180).map(\.rawValue), [30, 40, 48, 60, 90, 120, 144, 165, 180])

        XCTAssertEqual(StreamSettings.defaultBitrateKbps(width: 1920, height: 1080, fps: 40), 12_000)
        XCTAssertEqual(StreamSettings.defaultBitrateKbps(width: 2560, height: 1440, fps: 90), 50_000)
        XCTAssertEqual(StreamSettings.defaultBitrateKbps(width: 2560, height: 1440, fps: 165), 70_000)
        XCTAssertEqual(StreamSettings.defaultBitrateKbps(width: 2560, height: 1440, fps: 240), 80_000)

        let params = NativeStartParameters(
            address: "10.0.0.52",
            appVersion: "7.1.431.-1",
            gfeVersion: nil,
            rtspSessionURL: nil,
            serverCodecModeSupport: Int32(SCM_H264),
            width: 2560,
            height: 1440,
            fps: 144,
            bitrateKbps: 60_000,
            audioConfiguration: AudioChannelConfiguration.stereo.moonlightAudioConfiguration,
            supportedVideoFormats: Int32(VIDEO_FORMAT_H264),
            colorSpace: Int32(COLORSPACE_REC_709),
            colorRange: Int32(COLOR_RANGE_LIMITED),
            encryptionFlags: 0,
            riKey: Data(repeating: 0x11, count: 16),
            riKeyId: 1
        )
        let config = LimelightConnectionDriver.makeStreamConfiguration(from: params)
        XCTAssertEqual(config.fps, 144)
        XCTAssertEqual(config.clientRefreshRateX100, 14_400)
    }
}
