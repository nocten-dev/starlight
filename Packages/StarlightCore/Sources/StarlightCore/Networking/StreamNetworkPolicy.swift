import Darwin
import Foundation
import Network

public struct StreamNetworkProfile: Equatable, Sendable {
    public let streamingRemotely: Int32
    public let packetSize: Int32

    public static let lan = StreamNetworkProfile(streamingRemotely: Int32(STREAM_CFG_AUTO), packetSize: 1392)
    public static let tunnel = StreamNetworkProfile(streamingRemotely: Int32(STREAM_CFG_REMOTE), packetSize: 1024)
}

public struct StreamPathSnapshot: Equatable, Sendable {
    public let isVPN: Bool
    public let isCellular: Bool
    public let isWiFiOrWired: Bool
    public let networkKey: String

    public init(isVPN: Bool, isCellular: Bool, isWiFiOrWired: Bool, networkKey: String) {
        self.isVPN = isVPN
        self.isCellular = isCellular
        self.isWiFiOrWired = isWiFiOrWired
        self.networkKey = networkKey
    }

    public static let unknown = StreamPathSnapshot(isVPN: false, isCellular: false, isWiFiOrWired: false, networkKey: "")
}

public enum StreamNetworkPolicy {
    public static let tunnelInterfacePrefixes = ["utun", "ipsec", "ppp", "tap", "tun"]

    public static func profile(onVPN: Bool) -> StreamNetworkProfile {
        onVPN ? .tunnel : .lan
    }

    public static func profile(mode: StreamNetworkMode, detectVPN: @Sendable () async -> Bool) async -> StreamNetworkProfile {
        switch mode {
        case .localNetwork: return .lan
        case .remote: return .tunnel
        case .automatic: return profile(onVPN: await detectVPN())
        }
    }

    public static func isVPN(interfaceNames: [String], usesOtherInterfaceType: Bool) -> Bool {
        guard usesOtherInterfaceType else { return false }
        return interfaceNames.contains { name in
            tunnelInterfacePrefixes.contains { name.lowercased().hasPrefix($0) }
        }
    }
}

public enum StreamPathProbe {
    public static func isVPNActive(timeout: TimeInterval = 0.75) async -> Bool {
        await currentPath(timeout: timeout).isVPN
    }

    public static func currentPath(timeout: TimeInterval = 0.75) async -> StreamPathSnapshot {
        let monitor = NWPathMonitor()
        let queue = DispatchQueue(label: "com.patrickhere.starlight.pathprobe")

        final class Once: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func claim() -> Bool { lock.withLock { defer { done = true }; return !done } }
        }
        let once = Once()

        return await withCheckedContinuation { continuation in
            monitor.pathUpdateHandler = { path in
                guard once.claim() else { return }
                monitor.cancel()
                let names = path.availableInterfaces.map(\.name).sorted()
                let snapshot = StreamPathSnapshot(
                    isVPN: StreamNetworkPolicy.isVPN(
                        interfaceNames: names,
                        usesOtherInterfaceType: path.usesInterfaceType(.other)
                    ),
                    isCellular: path.usesInterfaceType(.cellular),
                    isWiFiOrWired: path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet),
                    networkKey: names.joined(separator: ",")
                )
                continuation.resume(returning: snapshot)
            }
            queue.asyncAfter(deadline: .now() + timeout) {
                guard once.claim() else { return }
                monitor.cancel()
                continuation.resume(returning: .unknown)
            }
            monitor.start(queue: queue)
        }
    }
}

public struct StunServerEndpoint: Equatable, Sendable {
    public let host: String
    public let port: UInt16

    public init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    public static let `default` = StunServerEndpoint(host: "stun.moonlight-stream.org", port: 3478)
}

public enum StunExternalAddressPolicy {
    public static let minimumRefreshInterval: TimeInterval = 24 * 60 * 60

    public static func shouldRun(
        host: Host,
        reachedEndpoint: HostAddress,
        networkMode: StreamNetworkMode,
        path: StreamPathSnapshot,
        now: Date = Date(),
        networkChanged: Bool = false
    ) -> Bool {
        guard reachedEndpoint.isLocal else { return false }
        guard networkMode != .remote else { return false }
        guard !path.isVPN else { return false }
        guard !path.isCellular && path.isWiFiOrWired else { return false }
        guard host.manualExternalAddress == nil else { return false }

        if !networkChanged, let lastLookup = host.lastStunLookupAt,
           now.timeIntervalSince(lastLookup) < minimumRefreshInterval {
            return false
        }
        return true
    }

    public static func ipv4String(fromNetworkOrder raw: UInt32) -> String? {
        var addr = in_addr(s_addr: raw)
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &addr, &buffer, socklen_t(buffer.count)) != nil else {
            return nil
        }
        let utf8Bytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        return String(decoding: utf8Bytes, as: UTF8.self)
    }

    public static func filterPublicIPv4(_ address: String) -> String? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let components = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count == 4 else { return nil }
        var octets: [Int] = []
        octets.reserveCapacity(4)
        for part in components {
            guard !part.isEmpty, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber),
                  let value = Int(part), (0...255).contains(value) else {
                return nil
            }
            octets.append(value)
        }
        let (a, b, c, d) = (octets[0], octets[1], octets[2], octets[3])
        switch (a, b) {
        case (0, _): return nil
        case (10, _): return nil
        case (100, 64...127): return nil
        case (127, _): return nil
        case (169, 254): return nil
        case (172, 16...31): return nil
        case (192, 168): return nil
        case (224...255, _): return nil
        default:
            return "\(a).\(b).\(c).\(d)"
        }
    }

    @discardableResult
    public static func applyResult(
        _ candidateIP: String?,
        port: Int,
        to host: inout Host,
        now: Date = Date()
    ) -> Bool {
        host.lastStunLookupAt = now
        guard host.manualExternalAddress == nil else { return false }
        guard let candidateIP, let publicIP = filterPublicIPv4(candidateIP) else { return false }
        host.externalAddress = HostAddress(address: publicIP, port: port)
        return true
    }
}

public protocol StunExternalAddressLookup: Sendable {
    func findExternalIPv4(server: StunServerEndpoint, timeout: TimeInterval) async -> String?
}

public struct LimelightStunClient: StunExternalAddressLookup {
    public init() {}

    public func findExternalIPv4(
        server: StunServerEndpoint = .default,
        timeout: TimeInterval = 4.0
    ) async -> String? {
        await withCheckedContinuation { continuation in
            final class Once: @unchecked Sendable {
                private let lock = NSLock()
                private var done = false
                func claim() -> Bool { lock.withLock { defer { done = true }; return !done } }
            }
            let once = Once()

            DispatchQueue.global(qos: .utility).async {
                var wanAddr: UInt32 = 0
                let err = server.host.withCString { hostPtr in
                    LiFindExternalAddressIP4(hostPtr, server.port, &wanAddr)
                }
                let result = (err == 0) ? StunExternalAddressPolicy.ipv4String(fromNetworkOrder: wanAddr) : nil
                if once.claim() {
                    continuation.resume(returning: result)
                }
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                if once.claim() {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
