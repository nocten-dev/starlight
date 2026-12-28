import XCTest
@testable import Starlight

/// Plain http always answers PairStatus 0, like Sunshine and Moonshine do without a client cert.
private final class FlakyHTTPSTransport: HostTransport, @unchecked Sendable {
    enum HTTPSAnswer {
        case fail(Error)
        case serverInfo(statusCode: Int, pairStatus: Int)
    }

    private let lock = NSLock()
    private var answer: HTTPSAnswer

    init(https answer: HTTPSAnswer) {
        self.answer = answer
    }

    func send(_ request: HostHTTPRequest) async throws -> Data {
        if request.url.path == "/applist" {
            return Data("<root status_code=\"200\"><App><AppTitle>Steam Big Picture</AppTitle><ID>101</ID></App></root>".utf8)
        }
        guard request.url.scheme == "https" else {
            return Self.serverInfo(statusCode: 200, pairStatus: 0)
        }
        switch lock.withLock({ answer }) {
        case .fail(let error):
            throw error
        case .serverInfo(let statusCode, let pairStatus):
            return Self.serverInfo(statusCode: statusCode, pairStatus: pairStatus)
        }
    }

    private static func serverInfo(statusCode: Int, pairStatus: Int) -> Data {
        Data("""
        <root status_code="\(statusCode)">
          <hostname>gaming rig</hostname>
          <appversion>7.1.431.-1</appversion>
          <uniqueid>HOSTUNIQUE000002</uniqueid>
          <HttpsPort>47984</HttpsPort>
          <PairStatus>\(pairStatus)</PairStatus>
          <currentgame>0</currentgame>
        </root>
        """.utf8)
    }
}

@MainActor
final class PairingStatusRefreshTests: XCTestCase {
    private func refreshedHost(https answer: FlakyHTTPSTransport.HTTPSAnswer) async throws -> Host {
        let suite = "com.patrickhere.starlight.pairstatus.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.pairstatus.\(UUID().uuidString)")
        addTeardownBlock { identityStore.deleteAll() }

        let serverCert = try ClientIdentityStore.generateEphemeral(uniqueId: "SERVER0000000077")
        let host = Host(
            name: "gaming rig",
            address: "192.0.2.80",
            uniqueId: "HOSTUNIQUE000002",
            serverCertPEM: serverCert.certificatePEM,
            appVersion: "7.1.431.-1",
            isPaired: true,
            state: .online
        )
        let store = SettingsStore(defaults: defaults)
        store.saveHosts([host])
        let model = AppModel(settingsStore: store, identityStore: identityStore, transport: FlakyHTTPSTransport(https: answer))
        await model.refreshHost(host.id)
        return try XCTUnwrap(model.hosts.first)
    }

    func testAnHTTPSTimeoutKeepsThePairing() async throws {
        let host = try await refreshedHost(https: .fail(StreamError.hostOffline(hostName: "gaming rig")))
        XCTAssertTrue(host.isPaired)
        XCTAssertEqual(host.state, .online)
    }

    func testAnHTTPSConnectionErrorKeepsThePairing() async throws {
        let host = try await refreshedHost(https: .fail(URLError(.secureConnectionFailed)))
        XCTAssertTrue(host.isPaired)
        XCTAssertEqual(host.state, .online)
    }

    func testAHostThatRejectsTheClientCertDropsThePairing() async throws {
        let host = try await refreshedHost(https: .fail(StreamError.notPaired(hostName: "gaming rig")))
        XCTAssertFalse(host.isPaired)
        XCTAssertEqual(host.state, .online)
    }

    func testA401InTheServerInfoBodyDropsThePairing() async throws {
        let host = try await refreshedHost(https: .serverInfo(statusCode: 401, pairStatus: 0))
        XCTAssertFalse(host.isPaired)
    }

    func testAnAuthenticatedPairStatusOfZeroDropsThePairing() async throws {
        let host = try await refreshedHost(https: .serverInfo(statusCode: 200, pairStatus: 0))
        XCTAssertFalse(host.isPaired)
    }

    func testAnAuthenticatedPairStatusOfOneKeepsIt() async throws {
        let host = try await refreshedHost(https: .serverInfo(statusCode: 200, pairStatus: 1))
        XCTAssertTrue(host.isPaired)
    }
}

final class ClientKeyReadTests: XCTestCase {
    func testOnlyAMissingKeyCountsAsMissing() {
        XCTAssertNoThrow(try ClientIdentityStore.throwIfUnreadable(errSecSuccess))
        XCTAssertNoThrow(try ClientIdentityStore.throwIfUnreadable(errSecItemNotFound))
        XCTAssertThrowsError(try ClientIdentityStore.throwIfUnreadable(errSecInteractionNotAllowed))
        XCTAssertThrowsError(try ClientIdentityStore.throwIfUnreadable(errSecNotAvailable))
    }
}
