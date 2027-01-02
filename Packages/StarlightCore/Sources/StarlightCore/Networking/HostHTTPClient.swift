import CoreGraphics
import Foundation
import GameController
import Network
import Security

public struct HostHTTPRequest: @unchecked Sendable {
    public let url: URL
    public let timeout: TimeInterval
    public let pinnedServerCertDER: Data?
    public let clientIdentity: SecIdentity?
    public let hostName: String?

    public static let waitIndefinitely: TimeInterval = 0

    public init(
        url: URL,
        timeout: TimeInterval,
        pinnedServerCertDER: Data?,
        clientIdentity: SecIdentity?,
        hostName: String? = nil
    ) {
        self.url = url
        self.timeout = timeout
        self.pinnedServerCertDER = pinnedServerCertDER
        self.clientIdentity = clientIdentity
        self.hostName = hostName
    }
}

public protocol HostTransport: Sendable {
    func send(_ request: HostHTTPRequest) async throws -> Data
}

public final class NWHostTransport: HostTransport, Sendable {
    public init() {}

    public func send(_ request: HostHTTPRequest) async throws -> Data {
        try await SingleShotNWHTTPClient.send(request)
    }
}

enum HostTLSFailurePolicy {
    // only a certificate the pin or the host refused means the pairing is gone;
    // aborted or reset handshakes are network trouble
    static func isCertificateRejection(_ status: OSStatus) -> Bool {
        [
            errSSLXCertChainInvalid, errSSLBadCert, errSSLUnknownRootCert, errSSLNoRootCert,
            errSSLCertExpired, errSSLCertNotYetValid, errSSLPeerBadCert, errSSLPeerUnsupportedCert,
            errSSLPeerCertRevoked, errSSLPeerCertExpired, errSSLPeerCertUnknown, errSSLPeerUnknownCA,
            errSSLPeerAccessDenied, errSSLHostNameMismatch
        ].contains(status)
    }
}

private enum SingleShotNWHTTPClient {
    private static let maxConnectTimeoutSeconds: Double = 15

    static func send(_ request: HostHTTPRequest) async throws -> Data {
        guard let hostString = request.url.host, !hostString.isEmpty else {
            throw StreamError.invalidAddress(request.url.absoluteString)
        }
        let overTLS = request.url.scheme?.lowercased() == "https"
        let portValue = UInt16(request.url.port ?? (overTLS ? 443 : 80))
        guard let nwPort = NWEndpoint.Port(rawValue: portValue) else {
            throw StreamError.invalidAddress(request.url.absoluteString)
        }

        let components = URLComponents(url: request.url, resolvingAgainstBaseURL: false)
        let path = request.url.path.isEmpty ? "/" : request.url.path
        let target: String
        if let query = components?.percentEncodedQuery, !query.isEmpty {
            target = "\(path)?\(query)"
        } else {
            target = path
        }
        let hostHeader = hostString.contains(":") ? "[\(hostString)]:\(portValue)" : "\(hostString):\(portValue)"
        let rawRequest = "GET \(target) HTTP/1.1\r\nHost: \(hostHeader)\r\nUser-Agent: Starlight\r\nConnection: close\r\n\r\n"
        let requestData = Data(rawRequest.utf8)
        let displayName = request.hostName ?? hostString
        let connectTimeoutSeconds = request.timeout > 0
            ? min(request.timeout, maxConnectTimeoutSeconds)
            : maxConnectTimeoutSeconds

        let queue = DispatchQueue(label: "com.patrickhere.starlight.singleshot.http")
        let parameters = overTLS
            ? tlsParameters(pinnedServerCertDER: request.pinnedServerCertDER, clientIdentity: request.clientIdentity)
            : NWParameters.tcp
        let connection = NWConnection(host: NWEndpoint.Host(hostString), port: nwPort, using: parameters)

        final class State: @unchecked Sendable {
            private let lock = NSLock()
            private var finished = false
            private var buffer = Data()
            private var headerEndIndex: Int?
            private var statusCode: Int = 0
            private var contentLength: Int?
            private var isChunked = false
            private var connectTimer: DispatchWorkItem?
            private var readTimer: DispatchWorkItem?
            private var continuation: CheckedContinuation<Data, Error>?

            let hostName: String
            let connection: NWConnection
            let overTLS: Bool

            init(hostName: String, connection: NWConnection, overTLS: Bool) {
                self.hostName = hostName
                self.connection = connection
                self.overTLS = overTLS
            }

            func mapped(_ error: NWError) -> StreamError {
                if overTLS, case .tls(let status) = error,
                   HostTLSFailurePolicy.isCertificateRejection(status) {
                    return .notPaired(hostName: hostName)
                }
                return .hostOffline(hostName: hostName)
            }

            func install(
                continuation: CheckedContinuation<Data, Error>,
                connectTimer: DispatchWorkItem
            ) {
                lock.withLock {
                    self.continuation = continuation
                    self.connectTimer = connectTimer
                }
            }

            func clearConnectTimerAndInstallReadTimer(_ timer: DispatchWorkItem?) {
                lock.withLock {
                    connectTimer?.cancel()
                    connectTimer = nil
                    readTimer = timer
                }
            }

            func cancelFromCaller() {
                finish(with: .failure(CancellationError()))
            }

            func finish(with result: Result<Data, Error>) {
                let cont: CheckedContinuation<Data, Error>? = lock.withLock {
                    guard !finished else { return nil }
                    finished = true
                    connectTimer?.cancel()
                    connectTimer = nil
                    readTimer?.cancel()
                    readTimer = nil
                    let current = continuation
                    continuation = nil
                    return current
                }
                guard let cont else { return }
                connection.stateUpdateHandler = nil
                connection.cancel()
                cont.resume(with: result)
            }

            func appendReceived(_ chunk: Data?, isComplete: Bool) -> Bool {
                enum Action {
                    case keepReading
                    case complete(Result<(Int, Data), Error>)
                }

                let action: Action = lock.withLock {
                    if finished {
                        return .complete(.failure(CancellationError()))
                    }
                    if let chunk, !chunk.isEmpty {
                        buffer.append(chunk)
                    }
                    if buffer.count > SingleShotNWHTTPClient.maxResponseBytes {
                        return .complete(.failure(StreamError.invalidResponse("http response too large")))
                    }

                    if headerEndIndex == nil, let sepRange = buffer.range(of: Data("\r\n\r\n".utf8)) {
                        let headerData = buffer[..<sepRange.lowerBound]
                        guard let parsed = SingleShotNWHTTPClient.parseHeaders(headerData) else {
                            return .complete(.failure(StreamError.invalidResponse("malformed http response")))
                        }
                        headerEndIndex = sepRange.upperBound
                        statusCode = parsed.statusCode
                        contentLength = parsed.contentLength
                        isChunked = parsed.isChunked
                    }

                    if let bodyStart = headerEndIndex {
                        let bodySlice = Data(buffer[bodyStart...])
                        if isChunked {
                            if isComplete || bodySlice.suffix(5).elementsEqual(Data("0\r\n\r\n".utf8)),
                               let decoded = SingleShotNWHTTPClient.decodeChunked(bodySlice) {
                                return .complete(.success((statusCode, decoded)))
                            }
                        } else if let expected = contentLength, bodySlice.count >= expected {
                            return .complete(.success((statusCode, Data(bodySlice.prefix(expected)))))
                        }

                        if isComplete {
                            if isChunked {
                                return .complete(.failure(StreamError.invalidResponse("incomplete chunked response")))
                            }
                            return .complete(.success((statusCode, bodySlice)))
                        }
                    } else if isComplete {
                        return .complete(.failure(StreamError.hostOffline(hostName: hostName)))
                    }

                    return .keepReading
                }

                switch action {
                case .keepReading:
                    return false
                case .complete(.failure(let error)):
                    finish(with: .failure(error))
                    return true
                case .complete(.success(let (code, body))):
                    finishWithStatusCheck(statusCode: code, body: body)
                    return true
                }
            }

            private func finishWithStatusCheck(statusCode: Int, body: Data) {
                if !(200...299).contains(statusCode) {
                    if statusCode == 401 || statusCode == 403 {
                        finish(with: .failure(StreamError.notPaired(hostName: hostName)))
                    } else {
                        finish(with: .failure(StreamError.serverError(
                            code: statusCode,
                            message: "Host returned HTTP \(statusCode)."
                        )))
                    }
                } else {
                    finish(with: .success(body))
                }
            }

            func startReading() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
                    guard let self else { return }
                    if let error {
                        self.finish(with: .failure(self.mapped(error)))
                        return
                    }
                    let done = self.appendReceived(data, isComplete: isComplete)
                    if !done {
                        self.startReading()
                    }
                }
            }
        }

        let state = State(hostName: displayName, connection: connection, overTLS: overTLS)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let connectTimer = DispatchWorkItem {
                    state.finish(with: .failure(StreamError.hostOffline(hostName: displayName)))
                }
                state.install(continuation: continuation, connectTimer: connectTimer)
                queue.asyncAfter(deadline: .now() + connectTimeoutSeconds, execute: connectTimer)

                connection.stateUpdateHandler = { nwState in
                    switch nwState {
                    case .ready:
                        var readTimer: DispatchWorkItem?
                        if request.timeout > 0 {
                            let item = DispatchWorkItem {
                                state.finish(with: .failure(StreamError.hostOffline(hostName: displayName)))
                            }
                            queue.asyncAfter(deadline: .now() + request.timeout, execute: item)
                            readTimer = item
                        }
                        state.clearConnectTimerAndInstallReadTimer(readTimer)
                        connection.send(content: requestData, completion: .contentProcessed { sendErr in
                            if sendErr != nil {
                                state.finish(with: .failure(StreamError.hostOffline(hostName: displayName)))
                                return
                            }
                            state.startReading()
                        })
                    case .failed(let error):
                        state.finish(with: .failure(state.mapped(error)))
                    case .waiting(let error):
                        if overTLS, case .tls = error {
                            state.finish(with: .failure(state.mapped(error)))
                        } else if case .posix(let code) = error, code == .ECONNREFUSED {
                            state.finish(with: .failure(StreamError.hostOffline(hostName: displayName)))
                        }
                    case .cancelled:
                        state.finish(with: .failure(CancellationError()))
                    default:
                        break
                    }
                }

                connection.start(queue: queue)
            }
        } onCancel: {
            state.cancelFromCaller()
        }
    }

    static let maxResponseBytes = 32 * 1024 * 1024

    private static func tlsParameters(pinnedServerCertDER: Data?, clientIdentity: SecIdentity?) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions

        if let clientIdentity, let identity = sec_identity_create(clientIdentity) {
            sec_protocol_options_set_local_identity(options, identity)
        }

        let pinned = pinnedServerCertDER
        sec_protocol_options_set_verify_block(options, { _, secTrust, complete in
            guard let pinned, !pinned.isEmpty else {
                complete(false)
                return
            }
            let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                  let leaf = chain.first else {
                complete(false)
                return
            }
            complete((SecCertificateCopyData(leaf) as Data) == pinned)
        }, DispatchQueue(label: "com.patrickhere.starlight.singleshot.verify"))

        return NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
    }

    private struct ParsedHeaders {
        let statusCode: Int
        let contentLength: Int?
        let isChunked: Bool
    }

    private static func parseHeaders(_ data: Data) -> ParsedHeaders? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }
        let lines = text.components(separatedBy: "\r\n")
        guard let statusLine = lines.first else { return nil }
        let parts = statusLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2, let code = Int(parts[1]) else { return nil }

        var contentLength: Int?
        var isChunked = false
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if name == "content-length", let len = Int(value), len >= 0 {
                contentLength = len
            } else if name == "transfer-encoding", value.lowercased().contains("chunked") {
                isChunked = true
            }
        }
        return ParsedHeaders(statusCode: code, contentLength: contentLength, isChunked: isChunked)
    }

    private static func decodeChunked(_ data: Data) -> Data? {
        let crlf = Data("\r\n".utf8)
        var cursor = data.startIndex
        var out = Data()

        while cursor < data.endIndex {
            guard let lineEnd = data.range(of: crlf, in: cursor..<data.endIndex) else {
                return nil
            }
            let sizeText = String(decoding: data[cursor..<lineEnd.lowerBound], as: UTF8.self)
                .split(separator: ";", maxSplits: 1).first?
                .trimmingCharacters(in: .whitespaces) ?? ""
            guard let chunkSize = Int(sizeText, radix: 16) else {
                return nil
            }
            cursor = lineEnd.upperBound
            if chunkSize == 0 {
                guard data.range(of: crlf, in: cursor..<data.endIndex) != nil || cursor == data.endIndex else {
                    return nil
                }
                return out
            }
            guard data.distance(from: cursor, to: data.endIndex) >= chunkSize + 2 else {
                return nil
            }
            let chunkEnd = data.index(cursor, offsetBy: chunkSize)
            out.append(data[cursor..<chunkEnd])
            cursor = data.index(chunkEnd, offsetBy: 2)
        }
        return nil
    }
}

public struct ResolvedServerInfo: Equatable, Sendable {
    public let info: ServerInfo
    public let endpoint: HostAddress
}

private final class EndpointMemory: @unchecked Sendable {
    private let lock = NSLock()
    private var answered: [UUID: HostAddress] = [:]

    func endpoint(for hostID: UUID) -> HostAddress? {
        lock.withLock { answered[hostID] }
    }

    func remember(_ endpoint: HostAddress, for hostID: UUID) {
        lock.withLock { answered[hostID] = endpoint }
    }
}

public final class HostHTTPClient: Sendable {
    private let transport: any HostTransport
    private let identityStore: ClientIdentityStore
    private let memory = EndpointMemory()

    public init(
        transport: any HostTransport = NWHostTransport(),
        identityStore: ClientIdentityStore = ClientIdentityStore()
    ) {
        self.transport = transport
        self.identityStore = identityStore
    }

    public static func shouldTryNextEndpoint(after error: Error) -> Bool {
        guard let streamError = error as? StreamError else { return false }
        switch streamError {
        case .hostOffline, .invalidAddress: return true
        default: return false
        }
    }

    public func rememberedEndpoint(for host: Host) -> HostAddress? {
        memory.endpoint(for: host.id)
    }

    private func withEndpoints<T: Sendable>(
        _ host: Host,
        preferRemembered: Bool,
        _ body: @Sendable (Host) async throws -> T
    ) async throws -> (value: T, endpoint: HostAddress) {
        var order = host.endpoints
        if preferRemembered,
           let remembered = memory.endpoint(for: host.id),
           let index = order.firstIndex(where: { $0.key == remembered.key }),
           index > 0 {
            order.remove(at: index)
            order.insert(remembered, at: 0)
        }

        var lastError: Error = StreamError.invalidAddress(host.address)
        for (position, endpoint) in order.enumerated() {
            do {
                let value = try await body(host.using(endpoint))
                memory.remember(endpoint, for: host.id)
                return (value, endpoint)
            } catch {
                lastError = error
                guard Self.shouldTryNextEndpoint(after: error), position < order.count - 1 else { throw error }
            }
        }
        throw lastError
    }

    public func fetchServerInfo(host: Host, useHTTPS: Bool = false) async throws -> ServerInfo {
        try await fetchServerInfoResolved(host: host, useHTTPS: useHTTPS).info
    }

    public func fetchServerInfoResolved(host: Host, useHTTPS: Bool = false) async throws -> ResolvedServerInfo {
        let result = try await withEndpoints(host, preferRemembered: false) { candidate in
            try await self.fetchServerInfoOnce(host: candidate, useHTTPS: useHTTPS)
        }
        return ResolvedServerInfo(info: result.value, endpoint: result.endpoint)
    }

    private func fetchServerInfoOnce(host: Host, useHTTPS: Bool) async throws -> ServerInfo {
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

    public func fetchAppList(host: Host) async throws -> [StreamApp] {
        try await withEndpoints(host, preferRemembered: true) { try await self.fetchAppListOnce(host: $0) }.value
    }

    private func fetchAppListOnce(host: Host) async throws -> [StreamApp] {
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

    public func fetchAppAsset(host: Host, appId: Int) async throws -> Data {
        try await withEndpoints(host, preferRemembered: true) { try await self.fetchAppAssetOnce(host: $0, appId: appId) }.value
    }

    private func fetchAppAssetOnce(host: Host, appId: Int) async throws -> Data {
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

    public static func controllerMask(connectedPhysicalCount: Int, settings: StreamSettings) -> Int {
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

    public func launchOrResumeApp(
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
        try await withEndpoints(host, preferRemembered: true) { candidate in
            try await self.launchOrResumeAppOnce(
                host: candidate,
                appId: appId,
                settings: settings,
                nativeSize: nativeSize,
                safeAreaSize: safeAreaSize,
                hdrRequested: hdrRequested,
                connectedControllerCount: connectedControllerCount,
                riKeyHex: riKeyHex,
                riKeyId: riKeyId,
                isResume: isResume
            )
        }.value
    }

    private func launchOrResumeAppOnce(
        host: Host,
        appId: Int,
        settings: StreamSettings,
        nativeSize: CGSize,
        safeAreaSize: CGSize?,
        hdrRequested: Bool,
        connectedControllerCount: Int?,
        riKeyHex: String,
        riKeyId: UInt32,
        isResume: Bool
    ) async throws -> LaunchSessionResult {
        let identity = try identityStore.loadOrCreate()
        let dims = settings.dimensions(nativeSize: nativeSize, safeAreaSize: safeAreaSize)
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

    public func cancelApp(host: Host) async throws -> Bool {
        try await withEndpoints(host, preferRemembered: true) { try await self.cancelAppOnce(host: $0) }.value
    }

    private func cancelAppOnce(host: Host) async throws -> Bool {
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

    public func unpair(host: Host) async {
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
            clientIdentity: nil,
            hostName: host.name
        )
        _ = try? await transport.send(req)
    }

    public func sendRaw(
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
            clientIdentity: clientIdentity,
            hostName: host.name
        )
        do {
            return try await transport.send(req)
        } catch is CancellationError {
            throw StreamError.cancelled
        } catch let error as StreamError {
            throw error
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
            clientIdentity: useHTTPS ? identity.identity : nil,
            hostName: host.name
        )
        do {
            return try await transport.send(req)
        } catch is CancellationError {
            throw StreamError.cancelled
        } catch let error as StreamError {
            throw error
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
