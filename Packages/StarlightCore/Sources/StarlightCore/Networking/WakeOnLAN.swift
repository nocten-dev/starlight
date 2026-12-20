import Darwin
import Foundation

public enum WakeOnLAN {
    public static let targetPorts: [UInt16] = [9, 47009, 47998, 47999, 48000, 48001, 48002, 48010]

    public static func parseMACAddress(_ mac: String) -> [UInt8]? {
        let cleaned = mac.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = cleaned.split(whereSeparator: { $0 == ":" || $0 == "-" })
        guard parts.count == 6 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(6)
        for part in parts {
            guard part.count == 2, let value = UInt8(part, radix: 16) else {
                return nil
            }
            bytes.append(value)
        }
        return bytes
    }

    public static func magicPacket(macAddress: String) -> Data? {
        guard let macBytes = parseMACAddress(macAddress) else { return nil }
        var packet = Data(capacity: 102)
        packet.append(contentsOf: repeatElement(UInt8(0xFF), count: 6))
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
        }
        return packet
    }

    /// Without the multicast entitlement, iOS blocks limited broadcasts (`255.255.255.255`)
    /// and may also reject subnet broadcasts with `EPERM`/`EACCES`. Always try unicast to
    /// the host's IP first, then best-effort directed subnet broadcasts from active IPv4
    /// interfaces (which work on routers/environments that allow directed broadcast).
    public static func targetAddresses(
        for hostAddress: String,
        subnetBroadcasts: [String] = localSubnetBroadcastAddresses()
    ) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        let trimmedHost = hostAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHost.isEmpty {
            result.append(trimmedHost)
            seen.insert(trimmedHost)
        }
        for broadcast in subnetBroadcasts {
            let trimmed = broadcast.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && seen.insert(trimmed).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    public static func localSubnetBroadcastAddresses() -> [String] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else {
            return []
        }
        defer { freeifaddrs(first) }

        var broadcasts: [String] = []
        var seen: Set<String> = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let entry = current.pointee
            let flags = Int32(entry.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            let supportsBroadcast = (flags & IFF_BROADCAST) != 0

            if isUp, !isLoopback, supportsBroadcast,
               let addr = entry.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var broadcastInAddr: in_addr?
                if let dst = entry.ifa_dstaddr, dst.pointee.sa_family == UInt8(AF_INET) {
                    broadcastInAddr = dst.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                } else if let mask = entry.ifa_netmask, mask.pointee.sa_family == UInt8(AF_INET) {
                    let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                    let netmask = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                    broadcastInAddr = in_addr(s_addr: (ip & netmask) | ~netmask)
                }

                if var inAddr = broadcastInAddr {
                    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, &inAddr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil {
                        let ipString = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                        if ipString != "255.255.255.255" && seen.insert(ipString).inserted {
                            broadcasts.append(ipString)
                        }
                    }
                }
            }
            cursor = entry.ifa_next
        }
        return broadcasts
    }

    public static func wake(host: Host) async -> Bool {
        guard let mac = host.macAddress, let payload = magicPacket(macAddress: mac) else {
            return false
        }
        let targets = targetAddresses(for: host.address)
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var sentAny = false
                for target in targets {
                    for port in targetPorts {
                        if sendUDP(payload: payload, host: target, port: port) {
                            sentAny = true
                        }
                    }
                }
                continuation.resume(returning: sentAny)
            }
        }
    }

    private static func sendUDP(payload: Data, host: String, port: UInt16) -> Bool {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_protocol = IPPROTO_UDP

        var resultPtr: UnsafeMutablePointer<addrinfo>?
        let portString = String(port)
        guard getaddrinfo(host, portString, &hints, &resultPtr) == 0, let first = resultPtr else {
            return false
        }
        defer { freeaddrinfo(first) }

        var sent = false
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let current = cursor {
            let info = current.pointee
            let sock = socket(info.ai_family, info.ai_socktype, info.ai_protocol)
            if sock >= 0 {
                var broadcast: Int32 = 1
                setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size))
                let written = payload.withUnsafeBytes { rawBuf -> Int in
                    guard let base = rawBuf.baseAddress else { return -1 }
                    return sendto(sock, base, payload.count, 0, info.ai_addr, info.ai_addrlen)
                }
                if written == payload.count {
                    sent = true
                }
                close(sock)
            }
            cursor = info.ai_next
        }
        return sent
    }
}
