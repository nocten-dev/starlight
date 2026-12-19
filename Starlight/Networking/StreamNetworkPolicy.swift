import Foundation
import Network

struct StreamNetworkProfile: Equatable, Sendable {
    let streamingRemotely: Int32
    let packetSize: Int32

    static let lan = StreamNetworkProfile(streamingRemotely: Int32(STREAM_CFG_AUTO), packetSize: 1392)
    static let tunnel = StreamNetworkProfile(streamingRemotely: Int32(STREAM_CFG_REMOTE), packetSize: 1024)
}

enum StreamNetworkPolicy {
    static let tunnelInterfacePrefixes = ["utun", "ipsec", "ppp", "tap", "tun"]

    static func profile(onVPN: Bool) -> StreamNetworkProfile {
        onVPN ? .tunnel : .lan
    }

    static func profile(mode: StreamNetworkMode, detectVPN: @Sendable () async -> Bool) async -> StreamNetworkProfile {
        switch mode {
        case .localNetwork: return .lan
        case .remote: return .tunnel
        case .automatic: return profile(onVPN: await detectVPN())
        }
    }

    static func isVPN(interfaceNames: [String], usesOtherInterfaceType: Bool) -> Bool {
        guard usesOtherInterfaceType else { return false }
        return interfaceNames.contains { name in
            tunnelInterfacePrefixes.contains { name.lowercased().hasPrefix($0) }
        }
    }
}

enum StreamPathProbe {
    static func isVPNActive(timeout: TimeInterval = 0.75) async -> Bool {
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
