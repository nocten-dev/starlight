import Foundation

public struct PairingOutcome: Equatable, Sendable {
    public let serverInfo: ServerInfo
    public let serverCertPEM: String

    public init(serverInfo: ServerInfo, serverCertPEM: String) {
        self.serverInfo = serverInfo
        self.serverCertPEM = serverCertPEM
    }
}

public final class PairingService: @unchecked Sendable {
    private static let defaultDeviceName = "roth"
    private static let placeholderUniqueId = "0123456789ABCDEF"

    private let client: HostHTTPClient
    private let identityStore: ClientIdentityStore
    private let flightLock = NSLock()
    private var activeHostKeys: Set<String> = []

    public init(
        client: HostHTTPClient = HostHTTPClient(),
        identityStore: ClientIdentityStore = ClientIdentityStore()
    ) {
        self.client = client
        self.identityStore = identityStore
    }

    public func pair(host: Host, pin: String) async throws -> PairingOutcome {
        let hostKey = "\(host.address.lowercased()):\(host.httpPort)"
        let acquired = flightLock.withLock { () -> Bool in
            activeHostKeys.insert(hostKey).inserted
        }
        guard acquired else {
            throw StreamError.pairingAlreadyInProgress
        }
        defer {
            flightLock.withLock {
                _ = activeHostKeys.remove(hostKey)
            }
        }

        let identity = try identityStore.loadOrCreate()
        let resolved = try await client.fetchServerInfoResolved(host: host, useHTTPS: false)
        let serverInfo = resolved.info

        let majorVersion = Int(serverInfo.appVersion.split(separator: ".").first ?? "0") ?? 0
        guard majorVersion >= 7 else {
            throw StreamError.pairingFailed(reason: "Host protocol version \(serverInfo.appVersion) is too old.")
        }

        var workingHost = host.using(resolved.endpoint)
        workingHost.httpsPort = serverInfo.httpsPort
        workingHost.name = serverInfo.hostname
        workingHost.appVersion = serverInfo.appVersion

        let uniqueId: String
        if let state = serverInfo.state, state.contains("MJOLNIR") {
            uniqueId = Self.placeholderUniqueId
        } else {
            uniqueId = identity.uniqueId
        }

        // Stage 1: getservercert (host waits for user to enter PIN).
        let salt = try PairingCrypto.generateRandomBytes(count: 16)
        let aesKey = PairingCrypto.deriveAESKey(salt: salt, pin: pin)
        let saltHex = PairingCrypto.hexEncode(salt)
        let clientCertHex = PairingCrypto.hexEncode(Data(identity.certificatePEM.utf8))

        var unpairNeeded = false
        do {
            unpairNeeded = true
            let stage1Data = try await client.sendRaw(
                host: workingHost,
                useHTTPS: false,
                path: "/pair",
                queryItems: basePairQuery(uniqueId: uniqueId) + [
                    URLQueryItem(name: "phrase", value: "getservercert"),
                    URLQueryItem(name: "salt", value: saltHex),
                    URLQueryItem(name: "clientcert", value: clientCertHex)
                ],
                timeout: HostHTTPRequest.waitIndefinitely,
                pinnedCertDER: nil,
                clientIdentity: nil
            )

            let stage1 = try HostXMLParser.parsePairingResponse(stage1Data)
            guard stage1.paired == 1 else {
                unpairNeeded = false
                throw StreamError.pairingFailed(reason: "Host rejected pairing.")
            }
            guard let plainCertHex = stage1.plainCertHex, !plainCertHex.isEmpty else {
                throw StreamError.pairingAlreadyInProgress
            }
            guard let serverCertPEMData = PairingCrypto.hexDecode(plainCertHex),
                  let serverCertPEM = String(data: serverCertPEMData, encoding: .utf8) else {
                throw StreamError.invalidResponse("invalid host certificate")
            }

            let serverCertDER = try PairingCrypto.pemToDER(serverCertPEM)
            let serverCertSignature = try PairingCrypto.extractX509Signature(fromDER: serverCertDER)

            // Stage 2: clientchallenge
            let randomChallenge = try PairingCrypto.generateRandomBytes(count: 16)
            let encryptedChallenge = try PairingCrypto.aesECBEncrypt(key: aesKey, plaintext: randomChallenge)

            let stage2Data = try await client.sendRaw(
                host: workingHost,
                useHTTPS: false,
                path: "/pair",
                queryItems: basePairQuery(uniqueId: uniqueId) + [
                    URLQueryItem(name: "clientchallenge", value: PairingCrypto.hexEncode(encryptedChallenge))
                ],
                timeout: 10,
                pinnedCertDER: nil,
                clientIdentity: nil
            )

            let stage2 = try HostXMLParser.parsePairingResponse(stage2Data)
            guard stage2.paired == 1,
                  let respHex = stage2.challengeResponseHex,
                  let encResp = PairingCrypto.hexDecode(respHex),
                  encResp.count >= 48,
                  encResp.count % 16 == 0 else {
                throw StreamError.invalidResponse("invalid challenge response")
            }

            let plainResp = try PairingCrypto.aesECBDecrypt(key: aesKey, ciphertext: encResp)
            let serverResponseHash = Data(plainResp.prefix(32))
            let serverChallenge = Data(plainResp.dropFirst(32).prefix(16))

            // Stage 3: serverchallengeresp
            let clientSecret = try PairingCrypto.generateRandomBytes(count: 16)
            let clientChallengeHash = PairingCrypto.computeChallengeHash(
                challenge: serverChallenge,
                certSignature: identity.certificateSignature,
                secret: clientSecret
            )
            let encryptedClientHash = try PairingCrypto.aesECBEncrypt(key: aesKey, plaintext: clientChallengeHash)

            let stage3Data = try await client.sendRaw(
                host: workingHost,
                useHTTPS: false,
                path: "/pair",
                queryItems: basePairQuery(uniqueId: uniqueId) + [
                    URLQueryItem(name: "serverchallengeresp", value: PairingCrypto.hexEncode(encryptedClientHash))
                ],
                timeout: 10,
                pinnedCertDER: nil,
                clientIdentity: nil
            )

            let stage3 = try HostXMLParser.parsePairingResponse(stage3Data)
            guard stage3.paired == 1,
                  let secretHex = stage3.pairingSecretHex,
                  let pairingSecret = PairingCrypto.hexDecode(secretHex),
                  pairingSecret.count > 16 else {
                throw StreamError.invalidResponse("invalid server pairing secret")
            }

            let serverSecret = Data(pairingSecret.prefix(16))
            let serverSignature = Data(pairingSecret.dropFirst(16))

            let sigValid = try PairingCrypto.verifySignature(
                serverSignature,
                over: serverSecret,
                usingCertificateDER: serverCertDER
            )
            guard sigValid else {
                throw StreamError.pairingFailed(reason: "Host certificate signature verification failed.")
            }

            let expectedServerHash = PairingCrypto.computeChallengeHash(
                challenge: randomChallenge,
                certSignature: serverCertSignature,
                secret: serverSecret
            )
            guard PairingCrypto.constantTimeEqual(expectedServerHash, serverResponseHash) else {
                throw StreamError.pairingPinMismatch
            }

            // Stage 4: clientpairingsecret
            let clientSignature = try PairingCrypto.signSecret(clientSecret, with: identity.privateKey)
            var clientPairingSecret = Data(capacity: clientSecret.count + clientSignature.count)
            clientPairingSecret.append(clientSecret)
            clientPairingSecret.append(clientSignature)

            let stage4Data = try await client.sendRaw(
                host: workingHost,
                useHTTPS: false,
                path: "/pair",
                queryItems: basePairQuery(uniqueId: uniqueId) + [
                    URLQueryItem(name: "clientpairingsecret", value: PairingCrypto.hexEncode(clientPairingSecret))
                ],
                timeout: 10,
                pinnedCertDER: nil,
                clientIdentity: nil
            )

            let stage4 = try HostXMLParser.parsePairingResponse(stage4Data)
            guard stage4.paired == 1 else {
                throw StreamError.pairingFailed(reason: "Host did not accept client pairing secret.")
            }

            // Stage 5: pairchallenge over HTTPS using client identity and pinned server cert.
            let stage5Data = try await client.sendRaw(
                host: workingHost,
                useHTTPS: true,
                path: "/pair",
                queryItems: basePairQuery(uniqueId: uniqueId) + [
                    URLQueryItem(name: "phrase", value: "pairchallenge")
                ],
                timeout: 10,
                pinnedCertDER: serverCertDER,
                clientIdentity: identity.identity
            )

            let stage5 = try HostXMLParser.parsePairingResponse(stage5Data)
            guard stage5.paired == 1 else {
                throw StreamError.pairingFailed(reason: "HTTPS pairing verification failed.")
            }

            unpairNeeded = false
            return PairingOutcome(serverInfo: serverInfo, serverCertPEM: serverCertPEM)
        } catch {
            if unpairNeeded {
                if Task.isCancelled || error is CancellationError {
                    let hostToUnpair = workingHost
                    let clientRef = client
                    Task.detached {
                        await clientRef.unpair(host: hostToUnpair)
                    }
                } else {
                    await client.unpair(host: workingHost)
                }
            }
            if error is CancellationError {
                throw StreamError.cancelled
            }
            throw Self.pairingError(from: error, hostName: host.name)
        }
    }

    public static func pairingError(from error: Error, hostName: String) -> Error {
        guard let streamError = error as? StreamError, case .notPaired = streamError else { return error }
        return StreamError.pairingFailed(reason: "\(hostName) rejected the pairing request over a secure connection. Start pairing again.")
    }

    private func basePairQuery(uniqueId: String) -> [URLQueryItem] {
        [
            URLQueryItem(name: "uniqueid", value: uniqueId),
            URLQueryItem(name: "uuid", value: UUID().uuidString.replacingOccurrences(of: "-", with: "")),
            URLQueryItem(name: "devicename", value: Self.defaultDeviceName),
            URLQueryItem(name: "updateState", value: "1")
        ]
    }
}
