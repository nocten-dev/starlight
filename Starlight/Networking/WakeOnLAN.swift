import Darwin
import Foundation

enum WakeOnLAN {
    static let targetPorts: [UInt16] = [9, 47009, 47998, 47999, 48000, 48002, 48010]

    static func parseMACAddress(_ mac: String) -> [UInt8]? {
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

    static func magicPacket(macAddress: String) -> Data? {
        guard let macBytes = parseMACAddress(macAddress) else { return nil }
        var packet = Data(capacity: 102)
        packet.append(contentsOf: repeatElement(UInt8(0xFF), count: 6))
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
        }
        return packet
    }

    static func wake(host: Host) async -> Bool {
        guard let mac = host.macAddress, let payload = magicPacket(macAddress: mac) else {
            return false
        }
        let targets = [host.address, "255.255.255.255"]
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
