import Foundation
import Network

public struct StreamNetworkProfile: Equatable, Sendable {
    public let streamingRemotely: Int32
    public let packetSize: Int32

    public static let lan = StreamNetworkProfile(streamingRemotely: Int32(STREAM_CFG_AUTO), packetSize: 1392)
    public static let tunnel = StreamNetworkProfile(streamingRemotely: Int32(STREAM_CFG_REMOTE), packetSize: 1024)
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
                continuation.resume(returning: StreamNetworkPolicy.isVPN(
                    interfaceNames: path.availableInterfaces.map(\.name),
                    usesOtherInterfaceType: path.usesInterfaceType(.other)
                ))
            }
            queue.asyncAfter(deadline: .now() + timeout) {
                guard once.claim() else { return }
                monitor.cancel()
                continuation.resume(returning: false)
            }
            monitor.start(queue: queue)
        }
    }
}
