import CoreGraphics
import Foundation
import GameController
import Security

struct HostHTTPRequest: @unchecked Sendable {
    let url: URL
    let timeout: TimeInterval
    let pinnedServerCertDER: Data?
    let clientIdentity: SecIdentity?
}

protocol HostTransport: Sendable {
    func send(_ request: HostHTTPRequest) async throws -> Data
}

final class URLSessionHostTransport: HostTransport, @unchecked Sendable {
    func send(_ request: HostHTTPRequest) async throws -> Data {
        let delegate = HostTLSDelegate(
            pinnedServerCertDER: request.pinnedServerCertDER,
            clientIdentity: request.clientIdentity
        )
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = request.timeout
        config.timeoutIntervalForResource = max(request.timeout, 15)
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 1
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = "GET"
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        urlRequest.timeoutInterval = request.timeout
        urlRequest.setValue("close", forHTTPHeaderField: "Connection")

        let (data, response) = try await session.data(for: urlRequest)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw StreamError.notPaired(hostName: request.url.host ?? "Host")
            }
            throw StreamError.serverError(
                code: http.statusCode,
                message: "Host returned HTTP \(http.statusCode)."
            )
        }
        return data
    }
}

private final class HostTLSDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let pinnedServerCertDER: Data?
    private let clientIdentity: SecIdentity?

    init(pinnedServerCertDER: Data?, clientIdentity: SecIdentity?) {
        self.pinnedServerCertDER = pinnedServerCertDER
        self.clientIdentity = clientIdentity
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let method = challenge.protectionSpace.authenticationMethod

        if method == NSURLAuthenticationMethodClientCertificate {
            if let identity = clientIdentity {
                completionHandler(.useCredential, URLCredential(identity: identity, certificates: nil, persistence: .none))
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
            return
        }

        if method == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            guard let pinnedDER = pinnedServerCertDER,
                  !pinnedDER.isEmpty,
                  let certs = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                  let leaf = certs.first else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            let leafDER = SecCertificateCopyData(leaf) as Data
            if leafDER == pinnedDER {
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
            return
        }

        completionHandler(.performDefaultHandling, nil)
    }
}

final class HostHTTPClient: Sendable {
    private let transport: any HostTransport
    private let identityStore: ClientIdentityStore

    init(
        transport: any HostTransport = URLSessionHostTransport(),
        identityStore: ClientIdentityStore = ClientIdentityStore()
    ) {
        self.transport = transport
        self.identityStore = identityStore
    }

    func fetchServerInfo(host: Host, useHTTPS: Bool = false) async throws -> ServerInfo {
        let identity = try identityStore.loadOrCreate()
        let url = try buildURL(
            host: host,
            useHTTPS: useHTTPS,
            path: "/serverinfo",
            queryItems: [
                URLQueryItem(name: "uniqueid", value: identity.uniqueId),
                URLQueryItem(name: "uuid", value: UUID().uuidString.replacingOccurrences(of: "-", with: ""))
            ]
        )
        let data = try await execute(
            url: url,
            host: host,
            useHTTPS: useHTTPS,
            timeout: 5,
            identity: identity
        )
        return try HostXMLParser.parseServerInfo(data)
    }

    func fetchAppList(host: Host) async throws -> [StreamApp] {
        let identity = try identityStore.loadOrCreate()
        let url = try buildURL(
            host: host,
            useHTTPS: true,
            path: "/applist",
            queryItems: [
                URLQueryItem(name: "uniqueid", value: identity.uniqueId),
                URLQueryItem(name: "uuid", value: UUID().uuidString.replacingOccurrences(of: "-", with: ""))
            ]
        )
        let data = try await execute(
            url: url,
            host: host,
            useHTTPS: true,
            timeout: 8,
            identity: identity
        )
        return try HostXMLParser.parseAppList(data)
    }

    func fetchAppAsset(host: Host, appId: Int) async throws -> Data {
        let identity = try identityStore.loadOrCreate()
        let url = try buildURL(
            host: host,
            useHTTPS: true,
            path: "/appasset",
            queryItems: [
                URLQueryItem(name: "uniqueid", value: identity.uniqueId),
                URLQueryItem(name: "uuid", value: UUID().uuidString.replacingOccurrences(of: "-", with: "")),
                URLQueryItem(name: "appid", value: String(appId)),
                URLQueryItem(name: "AssetType", value: "2"),
                URLQueryItem(name: "AssetIdx", value: "0")
            ]
        )
        return try await execute(
            url: url,
            host: host,
            useHTTPS: true,
            timeout: 10,
            identity: identity
        )
    }

    static func controllerMask(connectedPhysicalCount: Int, settings: StreamSettings) -> Int {
        let physicalSlots: Int
        if connectedPhysicalCount <= 0 {
            physicalSlots = 0
        } else if settings.multiController {
            physicalSlots = min(connectedPhysicalCount, 16)
        } else {
            physicalSlots = 1
        }

        var mask = physicalSlots > 0 ? ((1 << physicalSlots) - 1) : 0
        switch settings.onScreenControls {
        case .off:
            break
        case .auto:
            if mask == 0 {
                mask = 1
            }
        case .simple, .full:
            if physicalSlots < 16 {
                let oscSlot = settings.multiController ? physicalSlots : 0
                mask |= (1 << oscSlot)
            }
        }
        return mask
    }

    func launchOrResumeApp(
        host: Host,
        appId: Int,
        settings: StreamSettings,
        nativeSize: CGSize,
        safeAreaSize: CGSize? = nil,
        hdrRequested: Bool = false,
        connectedControllerCount: Int? = nil,
        riKeyHex: String,
        riKeyId: UInt32,
        isResume: Bool
    ) async throws -> LaunchSessionResult {
        let identity = try identityStore.loadOrCreate()
        let dims = settings.resolution.dimensions(
            nativeSize: nativeSize,
            safeAreaSize: safeAreaSize,
            customWidth: settings.customWidth,
            customHeight: settings.customHeight
        )
        let mode = "\(dims.width)x\(dims.height)x\(settings.fps.rawValue)"

        var items: [URLQueryItem] = [
            URLQueryItem(name: "uniqueid", value: identity.uniqueId),
            URLQueryItem(name: "uuid", value: UUID().uuidString.replacingOccurrences(of: "-", with: "")),
            URLQueryItem(name: "appid", value: String(appId)),
            URLQueryItem(name: "mode", value: mode),
            URLQueryItem(name: "additionalStates", value: "1"),
            URLQueryItem(name: "sops", value: settings.optimizeGameSettings ? "1" : "0"),
            URLQueryItem(name: "rikey", value: riKeyHex),
            URLQueryItem(name: "rikeyid", value: String(riKeyId))
        ]

        if hdrRequested {
            items.append(contentsOf: [
                URLQueryItem(name: "hdrMode", value: "1"),
                URLQueryItem(name: "clientHdrCapVersion", value: "0"),
                URLQueryItem(name: "clientHdrCapSupportedFlagsInUint32", value: "0"),
                URLQueryItem(name: "clientHdrCapMetaDataId", value: "NV_STATIC_METADATA_TYPE_1"),
                URLQueryItem(name: "clientHdrCapDisplayData", value: "0x0x0x0x0x0x0x0x0x0x0")
            ])
        }

        let physicalCount = connectedControllerCount
            ?? GCController.controllers().filter { $0.extendedGamepad != nil }.count
        let gcMask = Self.controllerMask(connectedPhysicalCount: physicalCount, settings: settings)
        let gcPersist = settings.multiController ? "0" : "1"

        items.append(contentsOf: [
            URLQueryItem(name: "localAudioPlayMode", value: settings.playAudioOnPC ? "1" : "0"),
            URLQueryItem(name: "surroundAudioInfo", value: String(settings.audioChannels.surroundAudioInfoParameter)),
            URLQueryItem(name: "remoteControllersBitmap", value: String(gcMask)),
            URLQueryItem(name: "gcmap", value: String(gcMask)),
            URLQueryItem(name: "gcpersist", value: gcPersist)
        ])

        if let extraParams = LiGetLaunchUrlQueryParameters() {
            let extra = String(cString: extraParams)
            for pair in extra.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                if kv.count == 2 {
                    items.append(URLQueryItem(name: String(kv[0]), value: String(kv[1])))
                }
            }
        }

        let path = isResume ? "/resume" : "/launch"
        let url = try buildURL(host: host, useHTTPS: true, path: path, queryItems: items)
        let data = try await execute(
            url: url,
            host: host,
            useHTTPS: true,
            timeout: 30,
            identity: identity
        )
        return try HostXMLParser.parseLaunchResult(data)
    }

    func cancelApp(host: Host) async throws -> Bool {
        let identity = try identityStore.loadOrCreate()
        let url = try buildURL(
            host: host,
            useHTTPS: true,
            path: "/cancel",
            queryItems: [
                URLQueryItem(name: "uniqueid", value: identity.uniqueId),
                URLQueryItem(name: "uuid", value: UUID().uuidString.replacingOccurrences(of: "-", with: ""))
            ]
        )
        let data = try await execute(
            url: url,
            host: host,
            useHTTPS: true,
            timeout: 10,
            identity: identity
        )
        return try HostXMLParser.parseCancelResult(data)
    }

    func unpair(host: Host) async {
        guard let identity = try? identityStore.loadOrCreate() else { return }
        guard let url = try? buildURL(
            host: host,
            useHTTPS: false,
            path: "/unpair",
            queryItems: [
                URLQueryItem(name: "uniqueid", value: identity.uniqueId),
                URLQueryItem(name: "uuid", value: UUID().uuidString.replacingOccurrences(of: "-", with: ""))
            ]
        ) else { return }

        let req = HostHTTPRequest(
            url: url,
            timeout: 5,
            pinnedServerCertDER: nil,
            clientIdentity: nil
        )
        _ = try? await transport.send(req)
    }

    func sendRaw(
        host: Host,
        useHTTPS: Bool,
        path: String,
        queryItems: [URLQueryItem],
        timeout: TimeInterval,
        pinnedCertDER: Data?,
        clientIdentity: SecIdentity?
    ) async throws -> Data {
        if useHTTPS {
            guard let pinnedCertDER, !pinnedCertDER.isEmpty else {
                throw StreamError.notPaired(hostName: host.name)
            }
        }
        let url = try buildURL(host: host, useHTTPS: useHTTPS, path: path, queryItems: queryItems)
        let req = HostHTTPRequest(
            url: url,
            timeout: timeout,
            pinnedServerCertDER: pinnedCertDER,
            clientIdentity: clientIdentity
        )
        do {
            return try await transport.send(req)
        } catch is CancellationError {
            throw StreamError.cancelled
        } catch let error as StreamError {
            throw error
        } catch let urlError as URLError {
            throw StreamError.from(urlError: urlError, hostName: host.name)
        } catch {
            throw StreamError.hostOffline(hostName: host.name)
        }
    }

    private func execute(
        url: URL,
        host: Host,
        useHTTPS: Bool,
        timeout: TimeInterval,
        identity: ClientIdentityMaterial
    ) async throws -> Data {
        let pinnedDER: Data?
        if useHTTPS {
            guard let pem = host.serverCertPEM, !pem.isEmpty else {
                throw StreamError.notPaired(hostName: host.name)
            }
            do {
                pinnedDER = try PairingCrypto.pemToDER(pem)
            } catch {
                throw StreamError.notPaired(hostName: host.name)
            }
        } else {
            pinnedDER = nil
        }

        let req = HostHTTPRequest(
            url: url,
            timeout: timeout,
            pinnedServerCertDER: pinnedDER,
            clientIdentity: useHTTPS ? identity.identity : nil
        )
        do {
            return try await transport.send(req)
        } catch is CancellationError {
            throw StreamError.cancelled
        } catch let error as StreamError {
            throw error
        } catch let urlError as URLError {
            throw StreamError.from(urlError: urlError, hostName: host.name)
        } catch {
            throw StreamError.hostOffline(hostName: host.name)
        }
    }

    private func buildURL(
        host: Host,
        useHTTPS: Bool,
        path: String,
        queryItems: [URLQueryItem]
    ) throws -> URL {
        var components = URLComponents()
        components.scheme = useHTTPS ? "https" : "http"
        components.host = host.address
        components.port = useHTTPS ? host.httpsPort : host.httpPort
        components.path = path
        components.queryItems = queryItems

        guard let url = components.url else {
            throw StreamError.invalidAddress(host.address)
        }
        return url
    }
}
