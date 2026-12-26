import CoreGraphics
import Security
import StarlightCore
import XCTest
@testable import Starlight

final class TVPolicyTests: XCTestCase {
    func testMenuPressOpensAndClosesStreamMenuWhileStreaming() {
        XCTAssertEqual(
            TVStreamRemotePolicy.actionForMenuPress(isMenuPresented: false, state: .streaming),
            .openMenu
        )
        XCTAssertEqual(
            TVStreamRemotePolicy.actionForMenuPress(isMenuPresented: true, state: .streaming),
            .closeMenu
        )
        XCTAssertEqual(
            TVStreamRemotePolicy.actionForMenuPress(isMenuPresented: false, state: .connecting(stage: "Connecting")),
            .openMenu
        )
    }

    func testMenuPressDismissesWhenStreamEnded() {
        XCTAssertEqual(
            TVStreamRemotePolicy.actionForMenuPress(isMenuPresented: false, state: .ended(nil)),
            .dismissStream
        )
        XCTAssertEqual(
            TVStreamRemotePolicy.actionForMenuPress(
                isMenuPresented: true,
                state: .ended(.streamEnded(reason: "Closed"))
            ),
            .dismissStream
        )
    }

    func testRemoteClicksAreNeverForwardedToHost() {
        XCTAssertFalse(TVStreamRemotePolicy.forwardsRemoteClicksToHost)
    }

    func testControllerUserInteractionDisabledOnlyWhileStreamingWithGamepadAndMenuClosed() {
        XCTAssertFalse(
            TVStreamRemotePolicy.shouldAllowControllerUserInteraction(
                isMenuPresented: false,
                state: .streaming,
                connectedControllerCount: 1
            )
        )
        XCTAssertTrue(
            TVStreamRemotePolicy.shouldAllowControllerUserInteraction(
                isMenuPresented: true,
                state: .streaming,
                connectedControllerCount: 1
            )
        )
        XCTAssertTrue(
            TVStreamRemotePolicy.shouldAllowControllerUserInteraction(
                isMenuPresented: false,
                state: .streaming,
                connectedControllerCount: 0
            )
        )
        XCTAssertTrue(
            TVStreamRemotePolicy.shouldAllowControllerUserInteraction(
                isMenuPresented: false,
                state: .ended(nil),
                connectedControllerCount: 1
            )
        )
    }

    func testTVResolutionSubsetExcludesNonTVPresetsAndMapsNative() {
        XCTAssertEqual(TVSettingsPolicy.resolutions, [.p720, .p1080, .p1440, .p4k])
        XCTAssertEqual(
            TVSettingsPolicy.resolvedResolution(.fullNative, nativeSize: CGSize(width: 3840, height: 2160)),
            .p4k
        )
        XCTAssertEqual(
            TVSettingsPolicy.resolvedResolution(.fullNative, nativeSize: CGSize(width: 1920, height: 1080)),
            .p1080
        )
        XCTAssertEqual(
            TVSettingsPolicy.resolvedResolution(.safeArea, nativeSize: CGSize(width: 2560, height: 1440)),
            .p1440
        )
        XCTAssertEqual(
            TVSettingsPolicy.resolvedResolution(.p720, nativeSize: CGSize(width: 3840, height: 2160)),
            .p720
        )
    }

    func testTVResolutionAndFrameRateChangesResetBitrateToAutomatic() {
        var settings = StreamSettings.default
        settings.resolution = .p1080
        settings.bitrateKbps = 50_000
        settings.hasManualBitrateOverride = true

        TVSettingsPolicy.applyResolution(.p4k, to: &settings)
        XCTAssertEqual(settings.resolution, .p4k)
        XCTAssertFalse(settings.hasManualBitrateOverride)

        TVSettingsPolicy.applyBitrateChoice(.manual(80_000), to: &settings)
        XCTAssertEqual(settings.bitrateKbps, 80_000)
        XCTAssertTrue(settings.hasManualBitrateOverride)
        XCTAssertEqual(TVSettingsPolicy.bitrateChoice(for: settings), .manual(80_000))

        TVSettingsPolicy.applyFrameRate(.fps30, to: &settings)
        XCTAssertEqual(settings.fps, .fps30)
        XCTAssertFalse(settings.hasManualBitrateOverride)
        XCTAssertEqual(TVSettingsPolicy.bitrateChoice(for: settings), .automatic)
    }

    func testTVFrameRatesRespectDisplayMax() {
        let hz60 = TVSettingsPolicy.frameRates(maxDisplayFPS: 60)
        XCTAssertEqual(hz60.map(\.rawValue), [30, 40, 48, 60])
        XCTAssertEqual(TVSettingsPolicy.resolvedFrameRate(.fps120, maxDisplayFPS: 60), .fps60)

        let hz120 = TVSettingsPolicy.frameRates(maxDisplayFPS: 120)
        XCTAssertEqual(hz120.map(\.rawValue), [30, 40, 48, 60, 90, 120])
    }

    func testRunningSessionPolicyDecisionAndStatusOnTV() {
        let apps = [StreamApp(id: 101, title: "Steam Big Picture"), StreamApp(id: 103, title: "Hades II")]
        let running = Host(name: "Desk PC", address: "10.0.0.10", isPaired: true, currentGameId: 101, state: .online)
        XCTAssertEqual(RunningSessionPolicy.statusText(host: running, apps: apps), "Streaming Steam Big Picture")
        XCTAssertEqual(RunningSessionPolicy.decision(host: running, app: apps[0], apps: apps), .resume)
        XCTAssertEqual(
            RunningSessionPolicy.decision(host: running, app: apps[1], apps: apps),
            .switchApps(runningTitle: "Steam Big Picture")
        )
    }

    func testClientIdentitySyncFormsSecIdentityAndRepairsRawKeyOnTVOS() throws {
        let service = "com.patrickhere.starlight.tv.relabel.\(UUID().uuidString)"
        let store = ClientIdentityStore(service: service)
        defer { store.deleteAll() }

        let sourceKey = try XCTUnwrap(
            SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)
        )
        let keyData = try XCTUnwrap(SecKeyCopyExternalRepresentation(sourceKey, nil) as Data?)
        let rawKeyAdd: [CFString: Any] = [
            kSecClass: kSecClassKey,
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag: ClientIdentityStore.keyTag(for: service),
            kSecValueData: keyData,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
            kSecAttrSynchronizable: kCFBooleanTrue!
        ]
        XCTAssertEqual(SecItemAdd(rawKeyAdd as CFDictionary, nil), errSecSuccess)
        let certDER = try SelfSignedX509Builder.buildDER(
            privateKey: sourceKey,
            commonName: "NVIDIA GameStream Client",
            validityDays: 365 * 20
        )
        let cert = try XCTUnwrap(SecCertificateCreateWithData(nil, certDER as CFData))
        XCTAssertEqual(
            SecItemAdd(ClientIdentityStore.certificateAddAttributes(service: service, certificate: cert) as CFDictionary, nil),
            errSecSuccess
        )

        let loaded = try store.loadOrCreate()
        XCTAssertEqual(loaded.certificateDER, certDER)
        XCTAssertNotNil(loaded.identity)
    }
}
