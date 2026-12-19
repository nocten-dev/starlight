import Network
import XCTest
@testable import Starlight

final class LocalMockHostTests: XCTestCase {
    private final class MockSunshineTransport: HostTransport, @unchecked Sendable {
        let serverIdentity: ClientIdentityMaterial
        let expectedPin: String
        private let lock = NSLock()

        private var aesKey = Data()
        private var clientCertDER = Data()
        private var clientCertSignature = Data()
        private var serverChallenge = Data()
        private var serverSecret = Data()
        private var paired = false
        var httpsPort = 47984
        private(set) var unpairCallCount = 0
        private(set) var launchedPaths: [String] = []
        private(set) var lastLaunchQuery: [String: String] = [:]

        init(serverIdentity: ClientIdentityMaterial, expectedPin: String) {
            self.serverIdentity = serverIdentity
            self.expectedPin = expectedPin
        }

        func send(_ request: HostHTTPRequest) async throws -> Data {
            let comps = URLComponents(url: request.url, resolvingAgainstBaseURL: false)
            let path = comps?.path ?? ""
            var query: [String: String] = [:]
            for item in comps?.queryItems ?? [] {
                query[item.name] = item.value ?? ""
            }

            switch path {
            case "/serverinfo":
                let pairFlag = isPaired() ? "1" : "0"
                return xml("""
                <root status_code="200">
                  <hostname>MockPC</hostname>
                  <appversion>7.1.431.-1</appversion>
                  <GfeVersion>3.23.0.74</GfeVersion>
                  <uniqueid>MOCKHOST00001234</uniqueid>
                  <HttpsPort>\(httpsPort)</HttpsPort>
                  <PairStatus>\(pairFlag)</PairStatus>
                  <currentgame>0</currentgame>
                  <state>SUNSHINE_SERVER_FREE</state>
                  <ServerCodecModeSupport>259</ServerCodecModeSupport>
                </root>
                """)

            case "/pair":
                return try handlePair(query: query, scheme: request.url.scheme ?? "http")

            case "/unpair":
                lock.withLock {
                    unpairCallCount += 1
                    paired = false
                }
                return xml("<root status_code=\"200\"/>")

            case "/applist":
                guard isPaired() else {
                    return xml("<root status_code=\"401\" status_message=\"Not paired\"/>")
                }
                return xml("""
                <root status_code="200">
                  <App><ID>10</ID><AppTitle>Desktop</AppTitle><IsHdrSupported>1</IsHdrSupported></App>
                  <App><ID>20</ID><AppTitle>Steam</AppTitle><IsHdrSupported>0</IsHdrSupported></App>
                </root>
                """)

            case "/launch", "/resume":
                lock.withLock {
                    launchedPaths.append(path)
                    lastLaunchQuery = query
                }
                let tag = path == "/resume" ? "<resume>1</resume>" : "<gamesession>1</gamesession>"
                return xml("""
                <root status_code="200">
                  \(tag)
                  <sessionUrl0>rtsp://127.0.0.1:48010</sessionUrl0>
                </root>
                """)

            case "/cancel":
                return xml("<root status_code=\"200\"><cancel>1</cancel></root>")

            default:
                return xml("<root status_code=\"404\" status_message=\"Not found\"/>")
            }
        }

        private func isPaired() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return paired
        }

        private func handlePair(query: [String: String], scheme: String) throws -> Data {
            if query["phrase"] == "getservercert" {
                guard let saltHex = query["salt"],
                      let salt = PairingCrypto.hexDecode(saltHex),
                      let certHex = query["clientcert"],
                      let certPEMData = PairingCrypto.hexDecode(certHex),
                      let certPEM = String(data: certPEMData, encoding: .utf8) else {
                    return xml("<root status_code=\"200\"><paired>0</paired></root>")
                }
                let der = try PairingCrypto.pemToDER(certPEM)
                let sig = try PairingCrypto.extractX509Signature(fromDER: der)
                let derivedKey = PairingCrypto.deriveAESKey(salt: salt, pin: expectedPin)

                lock.lock()
                aesKey = derivedKey
                clientCertDER = der
                clientCertSignature = sig
                lock.unlock()

                let serverCertHex = PairingCrypto.hexEncode(Data(serverIdentity.certificatePEM.utf8))
                return xml("<root status_code=\"200\"><paired>1</paired><plaincert>\(serverCertHex)</plaincert></root>")
            }

            if let challengeHex = query["clientchallenge"],
               let encChallenge = PairingCrypto.hexDecode(challengeHex) {
                lock.lock()
                let key = aesKey
                lock.unlock()

                let clientChallenge = try PairingCrypto.aesECBDecrypt(key: key, ciphertext: encChallenge)
                let newServerSecret = try PairingCrypto.generateRandomBytes(count: 16)
                let newServerChallenge = try PairingCrypto.generateRandomBytes(count: 16)

                lock.lock()
                serverSecret = newServerSecret
                serverChallenge = newServerChallenge
                lock.unlock()

                let hash = PairingCrypto.computeChallengeHash(
                    challenge: clientChallenge,
                    certSignature: serverIdentity.certificateSignature,
                    secret: newServerSecret
                )
                var plain = Data(capacity: 48)
                plain.append(hash)
                plain.append(newServerChallenge)
                let encResp = try PairingCrypto.aesECBEncrypt(key: key, plaintext: plain)
                let respHex = PairingCrypto.hexEncode(encResp)
                return xml("<root status_code=\"200\"><paired>1</paired><challengeresponse>\(respHex)</challengeresponse></root>")
            }

            if let respHex = query["serverchallengeresp"],
               let encClientHash = PairingCrypto.hexDecode(respHex) {
                lock.lock()
                let key = aesKey
                let secret = serverSecret
                lock.unlock()

                // Decrypt client hash (validates AES key match in real server)
                _ = try PairingCrypto.aesECBDecrypt(key: key, ciphertext: encClientHash)
                let serverSig = try PairingCrypto.signSecret(secret, with: serverIdentity.privateKey)
                var payload = Data(capacity: secret.count + serverSig.count)
                payload.append(secret)
                payload.append(serverSig)
                let payloadHex = PairingCrypto.hexEncode(payload)
                return xml("<root status_code=\"200\"><paired>1</paired><pairingsecret>\(payloadHex)</pairingsecret></root>")
            }

            if let clientSecretHex = query["clientpairingsecret"],
               let raw = PairingCrypto.hexDecode(clientSecretHex),
               raw.count > 16 {
                let cSecret = Data(raw.prefix(16))
                let cSig = Data(raw.dropFirst(16))
                lock.lock()
                let cCertDER = clientCertDER
                lock.unlock()

                let ok = try PairingCrypto.verifySignature(cSig, over: cSecret, usingCertificateDER: cCertDER)
                return xml("<root status_code=\"200\"><paired>\(ok ? 1 : 0)</paired></root>")
            }

            if query["phrase"] == "pairchallenge" && scheme == "https" {
                lock.lock()
                paired = true
                lock.unlock()
                return xml("<root status_code=\"200\"><paired>1</paired></root>")
            }

            return xml("<root status_code=\"200\"><paired>0</paired></root>")
        }

        private func xml(_ body: String) -> Data {
            Data(body.utf8)
        }
    }

    func testFullFiveStagePairingHandshakeAndAppOperations() async throws {
        let serverIdentity = try ClientIdentityStore.generateEphemeral(uniqueId: "SERVER0000000001")
        let transport = MockSunshineTransport(serverIdentity: serverIdentity, expectedPin: "4829")
        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.mocktest.\(UUID().uuidString)")
        defer { identityStore.deleteAll() }

        let client = HostHTTPClient(transport: transport, identityStore: identityStore)
        let pairing = PairingService(client: client, identityStore: identityStore)
        let host = Host(name: "MockPC", address: "127.0.0.1")

        let outcome = try await pairing.pair(host: host, pin: "4829")
        XCTAssertEqual(outcome.serverInfo.hostname, "MockPC")
        XCTAssertEqual(outcome.serverCertPEM, serverIdentity.certificatePEM)
        XCTAssertEqual(transport.unpairCallCount, 0)

        var pairedHost = host
        pairedHost.isPaired = true
        pairedHost.serverCertPEM = outcome.serverCertPEM

        let apps = try await client.fetchAppList(host: pairedHost)
        XCTAssertEqual(apps.map(\.title), ["Desktop", "Steam"])

        let launch = try await client.launchOrResumeApp(
            host: pairedHost,
            appId: 10,
            settings: .default,
            nativeSize: CGSize(width: 1920, height: 1080),
            hdrRequested: false,
            riKeyHex: "0123456789ABCDEF0123456789ABCDEF",
            riKeyId: 42,
            isResume: false
        )
        XCTAssertTrue(launch.gameSessionActive)
        XCTAssertEqual(launch.sessionURL, "rtsp://127.0.0.1:48010")
        XCTAssertNil(transport.lastLaunchQuery["hdrMode"])

        _ = try await client.launchOrResumeApp(
            host: pairedHost,
            appId: 10,
            settings: .default,
            nativeSize: CGSize(width: 1920, height: 1080),
            hdrRequested: true,
            riKeyHex: "0123456789ABCDEF0123456789ABCDEF",
            riKeyId: 43,
            isResume: true
        )
        XCTAssertEqual(transport.lastLaunchQuery["hdrMode"], "1")
        XCTAssertEqual(transport.lastLaunchQuery["clientHdrCapMetaDataId"], "NV_STATIC_METADATA_TYPE_1")

        let cancelled = try await client.cancelApp(host: pairedHost)
        XCTAssertTrue(cancelled)
    }

    func testWrongPinFailsAndTriggersUnpair() async throws {
        let serverIdentity = try ClientIdentityStore.generateEphemeral(uniqueId: "SERVER0000000002")
        let transport = MockSunshineTransport(serverIdentity: serverIdentity, expectedPin: "9999")
        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.mocktest.\(UUID().uuidString)")
        defer { identityStore.deleteAll() }

        let client = HostHTTPClient(transport: transport, identityStore: identityStore)
        let pairing = PairingService(client: client, identityStore: identityStore)
        let host = Host(name: "MockPC", address: "127.0.0.1")

        do {
            _ = try await pairing.pair(host: host, pin: "1111")
            XCTFail("Expected pairingPinMismatch error")
        } catch let error as StreamError {
            XCTAssertEqual(error, .pairingPinMismatch)
            XCTAssertEqual(transport.unpairCallCount, 1)
        }
    }

    func testHTTPSRefusesMissingOrCorruptPinnedCertificate() async throws {
        let serverIdentity = try ClientIdentityStore.generateEphemeral(uniqueId: "SERVER0000000003")
        let transport = MockSunshineTransport(serverIdentity: serverIdentity, expectedPin: "1234")
        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.pintest.\(UUID().uuidString)")
        defer { identityStore.deleteAll() }

        let client = HostHTTPClient(transport: transport, identityStore: identityStore)
        let hostWithoutCert = Host(name: "NoCert", address: "127.0.0.1", isPaired: true)
        do {
            _ = try await client.fetchAppList(host: hostWithoutCert)
            XCTFail("Expected HTTPS to refuse request without pinned cert")
        } catch let error as StreamError {
            XCTAssertEqual(error, .notPaired(hostName: "NoCert"))
        }

        let hostWithCorruptCert = Host(
            name: "BadCert",
            address: "127.0.0.1",
            serverCertPEM: "-----BEGIN CERTIFICATE-----\n!!!not-base64!!!\n-----END CERTIFICATE-----\n",
            isPaired: true
        )
        do {
            _ = try await client.fetchAppList(host: hostWithCorruptCert)
            XCTFail("Expected HTTPS to refuse request with corrupt PEM")
        } catch let error as StreamError {
            XCTAssertEqual(error, .notPaired(hostName: "BadCert"))
        }
    }

    @MainActor
    func testUnauthenticatedHTTPPairStatusDoesNotMarkHostPaired() async throws {
        final class SpoofedHTTPTransport: HostTransport {
            func send(_ request: HostHTTPRequest) async throws -> Data {
                Data("""
                <root status_code="200">
                  <hostname>SpoofedPC</hostname>
                  <appversion>7.1.431.-1</appversion>
                  <uniqueid>SPOOF00000000001</uniqueid>
                  <PairStatus>1</PairStatus>
                </root>
                """.utf8)
            }
        }

        let suite = "com.patrickhere.starlight.spooftest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.spooftest.\(UUID().uuidString)")
        defer { identityStore.deleteAll() }

        let model = AppModel(
            settingsStore: SettingsStore(defaults: defaults),
            identityStore: identityStore,
            transport: SpoofedHTTPTransport()
        )
        let added = try await model.addHost(address: "127.0.0.1", httpPort: 47989, customName: nil)
        XCTAssertFalse(added.isPaired)
        XCTAssertNil(added.serverCertPEM)
    }

    func testRealLoopbackHTTPServerInfo() async throws {
        let xmlResponse = """
        <root status_code="200"><hostname>LoopbackPC</hostname><appversion>7.1.431.-1</appversion><uniqueid>LOOPBACK00000001</uniqueid><PairStatus>0</PairStatus></root>
        """
        let server = try LocalLoopbackHTTPServer(responseBody: Data(xmlResponse.utf8))
        let port = try await server.start()
        defer { server.stop() }

        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.loopback.\(UUID().uuidString)")
        defer { identityStore.deleteAll() }

        let client = HostHTTPClient(identityStore: identityStore)
        let host = Host(name: "Loopback", address: "127.0.0.1", httpPort: port)
        let info = try await client.fetchServerInfo(host: host, useHTTPS: false)
        XCTAssertEqual(info.hostname, "LoopbackPC")
        XCTAssertEqual(info.uniqueId, "LOOPBACK00000001")
    }

    func testControllerMaskMatchesConnectedControllersAndSettings() {
        var settings = StreamSettings.default
        settings.multiController = true
        settings.onScreenControls = .off
        XCTAssertEqual(HostHTTPClient.controllerMask(connectedPhysicalCount: 0, settings: settings), 0)
        XCTAssertEqual(HostHTTPClient.controllerMask(connectedPhysicalCount: 2, settings: settings), 0b11)

        settings.onScreenControls = .auto
        XCTAssertEqual(HostHTTPClient.controllerMask(connectedPhysicalCount: 0, settings: settings), 0b1)
        XCTAssertEqual(HostHTTPClient.controllerMask(connectedPhysicalCount: 2, settings: settings), 0b11)

        settings.onScreenControls = .full
        XCTAssertEqual(HostHTTPClient.controllerMask(connectedPhysicalCount: 2, settings: settings), 0b111)

        settings.multiController = false
        XCTAssertEqual(HostHTTPClient.controllerMask(connectedPhysicalCount: 3, settings: settings), 0b1)
    }

    func testConcurrentPairAttemptsSendOnlyOneGetServerCertRequest() async throws {
        final class SlowStage1Transport: HostTransport, @unchecked Sendable {
            private let lock = NSLock()
            private var _getServerCertCount = 0
            private let gate = DispatchSemaphore(value: 0)
            private let stage1Entered = DispatchSemaphore(value: 0)

            var getServerCertCount: Int { lock.withLock { _getServerCertCount } }

            func releaseStage1() { gate.signal() }
            func waitForStage1Entry() { _ = stage1Entered.wait(timeout: .now() + 2) }

            func send(_ request: HostHTTPRequest) async throws -> Data {
                let comps = URLComponents(url: request.url, resolvingAgainstBaseURL: false)
                let query = Dictionary(uniqueKeysWithValues: (comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
                if request.url.path == "/serverinfo" {
                    return Data("""
                    <root status_code="200">
                      <hostname>SlowHost</hostname>
                      <appversion>7.1.431.-1</appversion>
                      <uniqueid>SLOWHOST00000001</uniqueid>
                      <HttpsPort>47984</HttpsPort>
                      <PairStatus>0</PairStatus>
                    </root>
                    """.utf8)
                }
                if request.url.path == "/pair", query["phrase"] == "getservercert" {
                    lock.withLock { _getServerCertCount += 1 }
                    stage1Entered.signal()
                    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                        DispatchQueue.global().async {
                            _ = self.gate.wait(timeout: .now() + 2)
                            cont.resume()
                        }
                    }
                    return Data("<root status_code=\"200\"><paired>0</paired></root>".utf8)
                }
                return Data("<root status_code=\"200\"></root>".utf8)
            }
        }

        let transport = SlowStage1Transport()
        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.singlepair.\(UUID().uuidString)")
        defer { identityStore.deleteAll() }
        let client = HostHTTPClient(transport: transport, identityStore: identityStore)
        let pairing = PairingService(client: client, identityStore: identityStore)
        let host = Host(name: "SlowHost", address: "127.0.0.1")

        let first = Task {
            try? await pairing.pair(host: host, pin: "4242")
        }
        transport.waitForStage1Entry()

        do {
            _ = try await pairing.pair(host: host, pin: "9999")
            XCTFail("Expected concurrent pair attempt to fail with pairingAlreadyInProgress")
        } catch let error as StreamError {
            XCTAssertEqual(error, .pairingAlreadyInProgress)
        }

        transport.releaseStage1()
        _ = await first.value
        XCTAssertEqual(transport.getServerCertCount, 1)
    }

    func testSingleShotHTTPTransportNeverRetriesWhenServerDropsConnection() async throws {
        let server = try LocalLoopbackTCPServer { connection in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, _, _ in
                // Close with 0 bytes sent; URLSession retries GET here, single-shot NWConnection must not.
                connection.cancel()
            }
        }
        let port = try await server.start()
        defer { server.stop() }

        let url = URL(string: "http://127.0.0.1:\(port)/pair?phrase=getservercert")!
        let transport = NWHostTransport()
        let req = HostHTTPRequest(
            url: url,
            timeout: 0,
            pinnedServerCertDER: nil,
            clientIdentity: nil
        )

        do {
            _ = try await transport.send(req)
            XCTFail("Expected single-shot transport to fail when server drops connection")
        } catch {
            // Expected failure.
        }

        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(server.acceptedConnections, 1)
    }

    func testSingleShotHTTPTransportWaitsForDelayedChunkedResponse() async throws {
        let xml = "<root status_code=\"200\"><paired>1</paired></root>"
        let hexLen = String(xml.utf8.count, radix: 16)
        let rawResponse = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n\(hexLen)\r\n\(xml)\r\n0\r\n\r\n"

        let server = try LocalLoopbackTCPServer { connection in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, _, _ in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) {
                    connection.send(content: Data(rawResponse.utf8), completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                }
            }
        }
        let port = try await server.start()
        defer { server.stop() }

        let url = URL(string: "http://127.0.0.1:\(port)/pair?phrase=getservercert")!
        let transport = NWHostTransport()
        let data = try await transport.send(
            HostHTTPRequest(
                url: url,
                timeout: 0,
                pinnedServerCertDER: nil,
                clientIdentity: nil
            )
        )
        let parsed = try HostXMLParser.parsePairingResponse(data)
        XCTAssertEqual(parsed.paired, 1)
        XCTAssertEqual(server.acceptedConnections, 1)
    }

    private final class RequestLog: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        var all: [String] { lock.withLock { items } }
        func add(_ data: Data?) {
            guard let data else { return }
            lock.withLock { items.append(String(decoding: data, as: UTF8.self)) }
        }
    }

    private func serve(raw response: String, log: RequestLog, delay: TimeInterval = 0) throws -> LocalLoopbackTCPServer {
        try LocalLoopbackTCPServer { connection in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                log.add(data)
                DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                    connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                }
            }
        }
    }

    private func http(_ status: String, body: String, extra: String = "") -> String {
        Self.rawHTTP(status, body: body, extra: extra)
    }

    private static func rawHTTP(_ status: String, body: String, extra: String = "") -> String {
        "HTTP/1.1 \(status)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\(extra)\r\n\(body)"
    }

    private func loopbackClient() -> HostHTTPClient {
        let store = ClientIdentityStore(service: "com.patrickhere.starlight.nwpath.\(UUID().uuidString)")
        return HostHTTPClient(transport: NWHostTransport(), identityStore: store)
    }

    func testServerInfoGoesOutAsARawNetworkRequestAndParses() async throws {
        let log = RequestLog()
        let body = """
        <root status_code="200"><hostname>Gaming Rig</hostname><appversion>7.1.431.-1</appversion>\
        <uniqueid>RIG0000000000001</uniqueid><HttpsPort>47984</HttpsPort><PairStatus>0</PairStatus></root>
        """
        let server = try serve(raw: http("200 OK", body: body), log: log)
        let port = try await server.start()
        defer { server.stop() }

        let host = Host(name: "Gaming Rig", address: "127.0.0.1", httpPort: port)
        let info = try await loopbackClient().fetchServerInfo(host: host, useHTTPS: false)

        XCTAssertEqual(info.hostname, "Gaming Rig")
        let request = try XCTUnwrap(log.all.first)
        XCTAssertTrue(request.hasPrefix("GET /serverinfo?uniqueid="), request)
        XCTAssertTrue(request.contains("Host: 127.0.0.1:\(port)\r\n"))
        XCTAssertTrue(request.contains("User-Agent: Starlight\r\n"))
    }

    func testPairingStageOneGoesThroughTheNetworkClientAndWaitsForTheHost() async throws {
        let log = RequestLog()
        let xml = "<root status_code=\"200\"><paired>1</paired><plaincert>AB12</plaincert></root>"
        let chunked = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n\(String(xml.utf8.count, radix: 16))\r\n\(xml)\r\n0\r\n\r\n"
        let server = try serve(raw: chunked, log: log, delay: 0.5)
        let port = try await server.start()
        defer { server.stop() }

        let host = Host(name: "Gaming Rig", address: "127.0.0.1", httpPort: port)
        let data = try await loopbackClient().sendRaw(
            host: host,
            useHTTPS: false,
            path: "/pair",
            queryItems: [URLQueryItem(name: "phrase", value: "getservercert")],
            timeout: HostHTTPRequest.waitIndefinitely,
            pinnedCertDER: nil,
            clientIdentity: nil
        )

        XCTAssertEqual(try HostXMLParser.parsePairingResponse(data).paired, 1)
        XCTAssertTrue(try XCTUnwrap(log.all.first).hasPrefix("GET /pair?phrase=getservercert HTTP/1.1"))
    }

    func testContentLengthBodyArrivingInTwoPiecesIsReassembled() async throws {
        let body = "<root status_code=\"200\"><paired>1</paired></root>"
        let head = "HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
        let server = try LocalLoopbackTCPServer { connection in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, _ in
                connection.send(content: Data((head + body.prefix(10)).utf8), completion: .contentProcessed { _ in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
                        connection.send(content: Data(body.dropFirst(10).utf8), completion: .contentProcessed { _ in
                            connection.cancel()
                        })
                    }
                })
            }
        }
        let port = try await server.start()
        defer { server.stop() }

        let data = try await loopbackClient().sendRaw(
            host: Host(name: "Gaming Rig", address: "127.0.0.1", httpPort: port),
            useHTTPS: false,
            path: "/pair",
            queryItems: [],
            timeout: 5,
            pinnedCertDER: nil,
            clientIdentity: nil
        )
        XCTAssertEqual(String(decoding: data, as: UTF8.self), body)
    }

    func testUnauthorizedAnswersMapToNotPairedWithTheHostsName() async throws {
        for status in ["401 Unauthorized", "403 Forbidden"] {
            let server = try serve(raw: http(status, body: ""), log: RequestLog())
            let port = try await server.start()
            defer { server.stop() }

            let host = Host(name: "Gaming Rig", address: "127.0.0.1", httpPort: port)
            do {
                _ = try await loopbackClient().fetchServerInfo(host: host, useHTTPS: false)
                XCTFail("expected an error for \(status)")
            } catch let error as StreamError {
                XCTAssertEqual(error, .notPaired(hostName: "Gaming Rig"), status)
            }
        }
    }

    func testOtherNon2xxAnswersMapToServerError() async throws {
        let server = try serve(raw: http("500 Internal Server Error", body: "boom"), log: RequestLog())
        let port = try await server.start()
        defer { server.stop() }

        do {
            _ = try await loopbackClient().fetchServerInfo(host: Host(name: "Gaming Rig", address: "127.0.0.1", httpPort: port), useHTTPS: false)
            XCTFail("expected a server error")
        } catch let error as StreamError {
            guard case .serverError(let code, _) = error else { return XCTFail("got \(error)") }
            XCTAssertEqual(code, 500)
        }
    }

    func testSilentHostTimesOutAsOfflineUsingTheRequestTimeout() async throws {
        let server = try LocalLoopbackTCPServer { connection in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, _ in }
        }
        let port = try await server.start()
        defer { server.stop() }

        let started = Date()
        do {
            _ = try await loopbackClient().sendRaw(
                host: Host(name: "Gaming Rig", address: "127.0.0.1", httpPort: port),
                useHTTPS: false,
                path: "/serverinfo",
                queryItems: [],
                timeout: 1,
                pinnedCertDER: nil,
                clientIdentity: nil
            )
            XCTFail("expected a timeout")
        } catch let error as StreamError {
            XCTAssertEqual(error, .hostOffline(hostName: "Gaming Rig"))
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 4)
    }

    private func tlsMaterial() throws -> ClientIdentityMaterial {
        let store = ClientIdentityStore(service: "com.patrickhere.starlight.tlstest.\(UUID().uuidString)")
        addTeardownBlock { store.deleteAll() }
        let material = try store.loadOrCreate()
        XCTAssertNotNil(material.identity, "keychain identity is needed for the tls listener")
        return material
    }

    private func httpsRequest(port: Int, pinned: Data?, identity: SecIdentity? = nil, path: String = "/serverinfo") -> HostHTTPRequest {
        HostHTTPRequest(
            url: URL(string: "https://127.0.0.1:\(port)\(path)")!,
            timeout: 5,
            pinnedServerCertDER: pinned,
            clientIdentity: identity,
            hostName: "Gaming Rig"
        )
    }

    func testHTTPSAcceptsTheCertificateThatWasPinned() async throws {
        let cert = try tlsMaterial()
        let body = "<root status_code=\"200\"><hostname>Gaming Rig</hostname></root>"
        let server = try LocalLoopbackTLSServer(identity: try XCTUnwrap(cert.identity), requireClientCertificate: false) { _ in
            Data(Self.rawHTTP("200 OK", body: body).utf8)
        }
        let port = try await server.start()
        defer { server.stop() }

        let data = try await NWHostTransport().send(httpsRequest(port: port, pinned: cert.certificateDER))
        XCTAssertEqual(String(decoding: data, as: UTF8.self), body)
    }

    func testHTTPSWithADifferentPinnedCertificateMeansNotPaired() async throws {
        let cert = try tlsMaterial()
        let other = try ClientIdentityStore.generateEphemeral()
        let server = try LocalLoopbackTLSServer(identity: try XCTUnwrap(cert.identity), requireClientCertificate: false) { _ in
            Data(Self.rawHTTP("200 OK", body: "<root/>").utf8)
        }
        let port = try await server.start()
        defer { server.stop() }

        do {
            _ = try await NWHostTransport().send(httpsRequest(port: port, pinned: other.certificateDER))
            XCTFail("a certificate that does not match the pin must be refused")
        } catch let error as StreamError {
            XCTAssertEqual(error, .notPaired(hostName: "Gaming Rig"))
        }
    }

    func testHTTPSWithoutAPinnedCertificateIsRefused() async throws {
        let cert = try tlsMaterial()
        let server = try LocalLoopbackTLSServer(identity: try XCTUnwrap(cert.identity), requireClientCertificate: false) { _ in
            Data(Self.rawHTTP("200 OK", body: "<root/>").utf8)
        }
        let port = try await server.start()
        defer { server.stop() }

        for pinned in [nil, Data()] {
            do {
                _ = try await NWHostTransport().send(httpsRequest(port: port, pinned: pinned))
                XCTFail("no pin must never mean trust")
            } catch let error as StreamError {
                XCTAssertEqual(error, .notPaired(hostName: "Gaming Rig"))
            }
        }
    }

    func testHTTPSPresentsTheClientIdentity() async throws {
        let serverCert = try tlsMaterial()
        let clientCert = try tlsMaterial()
        let server = try LocalLoopbackTLSServer(identity: try XCTUnwrap(serverCert.identity), requireClientCertificate: true) { _ in
            Data(Self.rawHTTP("200 OK", body: "<root/>").utf8)
        }
        let port = try await server.start()
        defer { server.stop() }

        _ = try await NWHostTransport().send(
            httpsRequest(port: port, pinned: serverCert.certificateDER, identity: clientCert.identity)
        )
        XCTAssertEqual(server.clientCertificates, [clientCert.certificateDER])
    }

    func testHTTPSHostThatWantsAClientCertificateRefusesAClientWithoutOne() async throws {
        let serverCert = try tlsMaterial()
        let server = try LocalLoopbackTLSServer(identity: try XCTUnwrap(serverCert.identity), requireClientCertificate: true) { _ in
            Data(Self.rawHTTP("200 OK", body: "<root/>").utf8)
        }
        let port = try await server.start()
        defer { server.stop() }

        do {
            _ = try await NWHostTransport().send(httpsRequest(port: port, pinned: serverCert.certificateDER, identity: nil))
            XCTFail("the host should have refused a client without a certificate")
        } catch let error as StreamError {
            XCTAssertEqual(error, .notPaired(hostName: "Gaming Rig"))
        }
    }

    func testHTTPSToAClosedPortMeansHostOffline() async throws {
        let cert = try tlsMaterial()
        let probe = try LocalLoopbackTCPServer { _ in }
        let port = try await probe.start()
        probe.stop()
        try? await Task.sleep(for: .milliseconds(100))

        do {
            _ = try await NWHostTransport().send(httpsRequest(port: port, pinned: cert.certificateDER))
            XCTFail("nothing is listening")
        } catch let error as StreamError {
            XCTAssertEqual(error, .hostOffline(hostName: "Gaming Rig"))
        }
    }

    func testFullPairingAgainstTheMockOverRealSocketsEndsWithTheHTTPSStage() async throws {
        let serverCert = try tlsMaterial()
        let mock = MockSunshineTransport(serverIdentity: serverCert, expectedPin: "4829")

        @Sendable func route(_ target: String, scheme: String, port: Int) async -> Data {
            guard let url = URL(string: "\(scheme)://127.0.0.1:\(port)\(target)") else {
                return Data(Self.rawHTTP("400 Bad Request", body: "").utf8)
            }
            do {
                let body = try await mock.send(HostHTTPRequest(url: url, timeout: 5, pinnedServerCertDER: nil, clientIdentity: nil))
                return Data(Self.rawHTTP("200 OK", body: String(decoding: body, as: UTF8.self)).utf8)
            } catch {
                return Data(Self.rawHTTP("500 Internal Server Error", body: "").utf8)
            }
        }

        let tls = try LocalLoopbackTLSServer(identity: try XCTUnwrap(serverCert.identity), requireClientCertificate: true) { target in
            await route(target, scheme: "https", port: mock.httpsPort)
        }
        let httpsPort = try await tls.start()
        mock.httpsPort = httpsPort
        defer { tls.stop() }

        let plain = try LocalLoopbackTCPServer { connection in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
                let line = String(decoding: data ?? Data(), as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
                let target = line.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                Task {
                    let response = await route(target, scheme: "http", port: 0)
                    connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }
        let httpPort = try await plain.start()
        defer { plain.stop() }

        let clientStore = ClientIdentityStore(service: "com.patrickhere.starlight.tlspair.\(UUID().uuidString)")
        defer { clientStore.deleteAll() }
        let clientMaterial = try clientStore.loadOrCreate()
        let client = HostHTTPClient(transport: NWHostTransport(), identityStore: clientStore)
        let pairing = PairingService(client: client, identityStore: clientStore)
        let host = Host(name: "MockPC", address: "127.0.0.1", httpPort: httpPort)

        let outcome = try await pairing.pair(host: host, pin: "4829")
        XCTAssertEqual(outcome.serverCertPEM, serverCert.certificatePEM)
        XCTAssertEqual(outcome.serverInfo.httpsPort, httpsPort)
        XCTAssertEqual(mock.unpairCallCount, 0)
        XCTAssertEqual(tls.clientCertificates, [clientMaterial.certificateDER])

        var paired = host
        paired.isPaired = true
        paired.httpsPort = httpsPort
        paired.serverCertPEM = outcome.serverCertPEM
        let apps = try await client.fetchAppList(host: paired)
        XCTAssertEqual(apps.map(\.title), ["Desktop", "Steam"])
    }
}

private final class LocalLoopbackTLSServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.patrickhere.starlight.test.tlsloopback")
    private let respond: @Sendable (String) async -> Data
    private var listener: NWListener?
    private let lock = NSLock()
    private var _clientCertificates: [Data] = []

    var clientCertificates: [Data] { lock.withLock { _clientCertificates } }

    init(
        identity: SecIdentity,
        requireClientCertificate: Bool,
        respond: @escaping @Sendable (String) async -> Data
    ) throws {
        self.respond = respond
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        if let secIdentity = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(options, secIdentity)
        }
        if requireClientCertificate {
            sec_protocol_options_set_peer_authentication_required(options, true)
            sec_protocol_options_set_verify_block(options, { [weak self] _, secTrust, complete in
                let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
                if let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first {
                    self?.lock.withLock { self?._clientCertificates.append(SecCertificateCopyData(leaf) as Data) }
                }
                complete(true)
            }, queue)
        }
        self.listener = try NWListener(using: NWParameters(tls: tls, tcp: NWProtocolTCP.Options()), on: .any)
    }

    func start() async throws -> Int {
        guard let listener else { throw StreamError.invalidResponse("no listener") }
        let queue = self.queue
        let respond = self.respond
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, error in
                guard error == nil, let data else {
                    connection.cancel()
                    return
                }
                let line = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
                let target = line.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                Task {
                    let response = await respond(target)
                    connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }

        return try await withCheckedThrowingContinuation { continuation in
            final class Gate: @unchecked Sendable { var done = false }
            let gate = Gate()
            listener.stateUpdateHandler = { state in
                guard !gate.done else { return }
                switch state {
                case .ready:
                    gate.done = true
                    if let port = listener.port?.rawValue {
                        continuation.resume(returning: Int(port))
                    } else {
                        continuation.resume(throwing: StreamError.invalidResponse("no port"))
                    }
                case .failed(let err):
                    gate.done = true
                    continuation.resume(throwing: err)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }
}

private final class LocalLoopbackTCPServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.patrickhere.starlight.test.tcploopback")
    private let onConnection: @Sendable (NWConnection) -> Void
    private var listener: NWListener?
    private let lock = NSLock()
    private var _acceptedConnections = 0

    var acceptedConnections: Int { lock.withLock { _acceptedConnections } }

    init(onConnection: @escaping @Sendable (NWConnection) -> Void) throws {
        self.onConnection = onConnection
        let params = NWParameters.tcp
        self.listener = try NWListener(using: params, on: .any)
    }

    func start() async throws -> Int {
        guard let listener else { throw StreamError.invalidResponse("no listener") }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.lock.withLock { self._acceptedConnections += 1 }
            connection.start(queue: self.queue)
            self.onConnection(connection)
        }

        return try await withCheckedThrowingContinuation { continuation in
            final class Gate: @unchecked Sendable { var done = false }
            let gate = Gate()
            listener.stateUpdateHandler = { state in
                guard !gate.done else { return }
                switch state {
                case .ready:
                    gate.done = true
                    if let port = listener.port?.rawValue {
                        continuation.resume(returning: Int(port))
                    } else {
                        continuation.resume(throwing: StreamError.invalidResponse("no port"))
                    }
                case .failed(let err):
                    gate.done = true
                    continuation.resume(throwing: err)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }
}

private final class LocalLoopbackHTTPServer: @unchecked Sendable {
    private let responseBody: Data
    private let queue = DispatchQueue(label: "com.patrickhere.starlight.loopbackserver")
    private var listener: NWListener?

    init(responseBody: Data) throws {
        self.responseBody = responseBody
    }

    func start() async throws -> Int {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: params)
        self.listener = listener

        let body = self.responseBody
        let queue = self.queue
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, _, _ in
                let header = "HTTP/1.1 200 OK\r\nContent-Type: application/xml\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                var payload = Data(header.utf8)
                payload.append(body)
                connection.send(content: payload, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }

        return try await withCheckedThrowingContinuation { continuation in
            final class Gate: @unchecked Sendable {
                var done = false
            }
            let gate = Gate()
            listener.stateUpdateHandler = { state in
                guard !gate.done else { return }
                switch state {
                case .ready:
                    gate.done = true
                    if let port = listener.port?.rawValue {
                        continuation.resume(returning: Int(port))
                    } else {
                        continuation.resume(throwing: StreamError.invalidResponse("no loopback port"))
                    }
                case .failed(let err):
                    gate.done = true
                    continuation.resume(throwing: err)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }
}
