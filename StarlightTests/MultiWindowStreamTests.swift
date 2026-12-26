import UIKit
import XCTest
@testable import Starlight

@MainActor
final class MultiWindowStreamTests: XCTestCase {
    private let steam = StreamApp(id: 101, title: "Steam Big Picture")
    private let desktop = StreamApp(id: 102, title: "Desktop")
    private let windowA = UUID()
    private let windowB = UUID()

    private func makeModel() throws -> (AppModel, Host, Host) {
        let suite = "com.patrickhere.starlight.multiwindow.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }

        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.multiwindow.\(UUID().uuidString)")
        addTeardownBlock { identityStore.deleteAll() }

        let cert = try ClientIdentityStore.generateEphemeral(uniqueId: "SERVER0000000066")
        let hostA = Host(
            name: "Desk PC",
            address: "192.0.2.71",
            uniqueId: "HOSTUNIQUE000011",
            serverCertPEM: cert.certificatePEM,
            appVersion: "7.1.431.-1",
            isPaired: true,
            currentGameId: 0,
            state: .online
        )
        let hostB = Host(
            name: "Living Room",
            address: "192.0.2.72",
            uniqueId: "HOSTUNIQUE000012",
            serverCertPEM: cert.certificatePEM,
            appVersion: "7.1.431.-1",
            isPaired: true,
            currentGameId: 0,
            state: .online
        )
        let store = SettingsStore(defaults: defaults)
        store.saveHosts([hostA, hostB])
        let model = AppModel(settingsStore: store, identityStore: identityStore)
        model.appsByHostID[hostA.id] = [steam]
        model.appsByHostID[hostB.id] = [desktop]
        model.registerWindow(windowA)
        model.registerWindow(windowB)
        return (model, hostA, hostB)
    }

    func testMultipleScenesFlagMatchesDeviceIdiom() {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        XCTAssertEqual(UIApplication.shared.supportsMultipleScenes, isPad)
    }

    func testSecondWindowLaunchAsksToEndFirstWindowStream() throws {
        let (model, hostA, hostB) = try makeModel()

        model.launchOrResume(host: hostA, app: steam, fromWindowID: windowA)
        XCTAssertEqual(model.activeStream?.ownerWindowID, windowA)
        XCTAssertEqual(model.streamDisplayTarget, .window(windowA))
        XCTAssertNil(model.pendingStreamReplacement)

        model.launchOrResume(host: hostB, app: desktop, fromWindowID: windowB)
        XCTAssertEqual(model.activeStream?.host.id, hostA.id)
        XCTAssertEqual(model.activeStream?.ownerWindowID, windowA)
        let replacement = try XCTUnwrap(model.pendingStreamReplacement)
        XCTAssertEqual(replacement.current.windowID, windowA)
        XCTAssertEqual(replacement.current.appTitle, "Steam Big Picture")
        XCTAssertEqual(replacement.targetHost.id, hostB.id)
        XCTAssertEqual(replacement.targetApp, desktop)
        XCTAssertEqual(replacement.requestingWindowID, windowB)
        XCTAssertTrue(model.isModalTarget(windowID: windowB))
        XCTAssertFalse(model.isModalTarget(windowID: windowA))
    }

    func testConfirmingReplacementEndsFirstStreamAndStartsSecondInRequestingWindow() async throws {
        let (model, hostA, hostB) = try makeModel()

        model.launchOrResume(host: hostA, app: steam, fromWindowID: windowA)
        let firstContext = try XCTUnwrap(model.activeStream)
        let firstSession = model.ensureSession(for: firstContext)
        firstSession.enterDemoStreaming(width: 1920, height: 1080)

        model.launchOrResume(host: hostB, app: desktop, fromWindowID: windowB)
        await model.confirmPendingStreamReplacement()

        XCTAssertNil(model.pendingStreamReplacement)
        XCTAssertEqual(firstSession.state, .ended(nil))
        XCTAssertEqual(model.activeStream?.host.id, hostB.id)
        XCTAssertEqual(model.activeStream?.app, desktop)
        XCTAssertEqual(model.activeStream?.ownerWindowID, windowB)
        XCTAssertEqual(model.streamDisplayTarget, .window(windowB))
    }

    func testClosingOwningWindowEndsStreamWhileClosingOtherWindowKeepsIt() throws {
        let (model, hostA, _) = try makeModel()

        model.launchOrResume(host: hostA, app: steam, fromWindowID: windowA)
        let context = try XCTUnwrap(model.activeStream)
        let session = model.ensureSession(for: context)
        session.enterDemoStreaming(width: 1920, height: 1080)

        model.unregisterWindow(windowB)
        XCTAssertNotNil(model.activeStream)
        XCTAssertEqual(session.state, .streaming)

        model.unregisterWindow(windowA)
        XCTAssertNil(model.activeStream)
    }
}
