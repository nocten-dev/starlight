import XCTest
@testable import Starlight

final class HostEndpointFallbackTests: XCTestCase {
    private final class ScriptedTransport: HostTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [URL] = []
        let reachable: Set<String>
        let failure: Error

        init(reachable: Set<String>, failure: Error = StreamError.hostOffline(hostName: "Gaming Rig")) {
            self.reachable = reachable
            self.failure = failure
        }

        var urls: [URL] { lock.withLock { seen } }
        var hosts: [String] { urls.compactMap(\.host) }

        func send(_ request: HostHTTPRequest) async throws -> Data {
            lock.withLock { seen.append(request.url) }
            guard let host = request.url.host, reachable.contains(host) else { throw failure }
            if request.url.path == "/pair" {
                return Data("<root status_code=\"200\"><paired>0</paired></root>".utf8)
            }
            return Data("""
            <root status_code="200"><hostname>Gaming Rig</hostname><appversion>7.1.431.-1</appversion>\
            <uniqueid>RIG0000000000001</uniqueid><HttpsPort>47984</HttpsPort><PairStatus>0</PairStatus></root>
            """.utf8)
        }
    }

    private func client(_ transport: ScriptedTransport) -> HostHTTPClient {
        HostHTTPClient(transport: transport, identityStore: ClientIdentityStore(service: "com.patrickhere.starlight.fallback.\(UUID().uuidString)"))
    }

    private func rig() -> Host {
        Host(name: "Gaming Rig", address: "10.0.0.10", alternateAddresses: [HostAddress(address: "wg.example.dev", port: 47989)])
    }

    func testTheLANAddressIsTriedFirstAndWinsWhenItAnswers() async throws {
        let transport = ScriptedTransport(reachable: ["10.0.0.10", "wg.example.dev"])
        let resolved = try await client(transport).fetchServerInfoResolved(host: rig())
        XCTAssertEqual(resolved.endpoint.address, "10.0.0.10")
        XCTAssertEqual(transport.hosts, ["10.0.0.10"])
    }

    func testAwayFromHomeTheExternalAddressAnswersAfterTheLANOneFails() async throws {
        let transport = ScriptedTransport(reachable: ["wg.example.dev"])
        let resolved = try await client(transport).fetchServerInfoResolved(host: rig())
        XCTAssertEqual(resolved.endpoint, HostAddress(address: "wg.example.dev", port: 47989))
        XCTAssertEqual(resolved.info.hostname, "Gaming Rig")
        XCTAssertEqual(transport.hosts, ["10.0.0.10", "wg.example.dev"])
    }

    func testEverythingUnreachableSurfacesTheLastError() async {
        let transport = ScriptedTransport(reachable: [])
        do {
            _ = try await client(transport).fetchServerInfo(host: rig())
            XCTFail("expected an error")
        } catch let error as StreamError {
            XCTAssertEqual(error, .hostOffline(hostName: "Gaming Rig"))
        } catch {
            XCTFail("\(error)")
        }
        XCTAssertEqual(transport.hosts, ["10.0.0.10", "wg.example.dev"])
    }

    func testAnswerThatIsNotAConnectionProblemStopsTheFallback() async {
        let transport = ScriptedTransport(reachable: [], failure: StreamError.notPaired(hostName: "Gaming Rig"))
        do {
            _ = try await client(transport).fetchServerInfo(host: rig())
            XCTFail("expected an error")
        } catch let error as StreamError {
            XCTAssertEqual(error, .notPaired(hostName: "Gaming Rig"))
        } catch {
            XCTFail("\(error)")
        }
        XCTAssertEqual(transport.hosts, ["10.0.0.10"])
    }

    func testWhichAddressAnsweredIsRememberedForLaterCalls() async throws {
        let transport = ScriptedTransport(reachable: ["wg.example.dev"])
        let http = client(transport)
        let host = rig()
        _ = try await http.fetchServerInfo(host: host)
        XCTAssertEqual(http.rememberedEndpoint(for: host)?.address, "wg.example.dev")
    }

    func testSingleAddressHostsBehaveExactlyAsBefore() async throws {
        let transport = ScriptedTransport(reachable: ["10.0.0.10"])
        let single = Host(name: "Gaming Rig", address: "10.0.0.10")
        _ = try await client(transport).fetchServerInfo(host: single)
        XCTAssertEqual(transport.hosts, ["10.0.0.10"])
    }

    func testPairingTalksToWhicheverAddressAnsweredServerInfo() async {
        let transport = ScriptedTransport(reachable: ["wg.example.dev"])
        let http = client(transport)
        let store = ClientIdentityStore(service: "com.patrickhere.starlight.fallbackpair.\(UUID().uuidString)")
        defer { store.deleteAll() }
        let pairing = PairingService(client: http, identityStore: store)

        _ = try? await pairing.pair(host: rig(), pin: "1234")

        let pairHosts = transport.urls.filter { $0.path == "/pair" }.compactMap(\.host)
        XCTAssertFalse(pairHosts.isEmpty)
        XCTAssertEqual(Set(pairHosts), ["wg.example.dev"])
    }
}
