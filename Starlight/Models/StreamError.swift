import Foundation

struct StreamBlockedPorts: Equatable, Sendable {
    let flags: UInt32
    let ports: [String]

    var isEmpty: Bool { ports.isEmpty }

    var formattedList: String {
        ports.joined(separator: ", ")
    }

    init(flags: UInt32) {
        self.flags = flags
        self.ports = Self.stringify(flags)
    }

    static func forStage(_ stage: Int32) -> StreamBlockedPorts {
        StreamBlockedPorts(flags: LiGetPortFlagsFromStage(stage))
    }

    static func forTerminationCode(_ errorCode: Int32) -> StreamBlockedPorts {
        StreamBlockedPorts(flags: LiGetPortFlagsFromTerminationErrorCode(errorCode))
    }

    static func stringify(_ portFlags: UInt32) -> [String] {
        guard portFlags != 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: 256)
        LiStringifyPortFlags(portFlags, ", ", &buffer, Int32(buffer.count))
        let utf8Bytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        let raw = String(decoding: utf8Bytes, as: UTF8.self)
        guard !raw.isEmpty else { return [] }
        return raw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

enum StreamError: LocalizedError, Equatable, Sendable {
    case hostOffline(hostName: String)
    case notPaired(hostName: String)
    case portsBlocked(detail: String?, portFlags: UInt32 = 0)
    case streamEnded(reason: String?)
    case pairingFailed(reason: String)
    case pairingPinMismatch
    case pairingAlreadyInProgress
    case invalidAddress(String)
    case invalidResponse(String)
    case serverError(code: Int, message: String)
    case cancelled

    var blockedPorts: StreamBlockedPorts {
        switch self {
        case .portsBlocked(_, let portFlags):
            return StreamBlockedPorts(flags: portFlags)
        default:
            return StreamBlockedPorts(flags: 0)
        }
    }

    var title: String {
        switch self {
        case .hostOffline:
            return "Host Offline"
        case .notPaired:
            return "Host Not Paired"
        case .portsBlocked:
            return "Network Ports Blocked"
        case .streamEnded:
            return "Stream Ended"
        case .pairingFailed, .pairingPinMismatch, .pairingAlreadyInProgress:
            return "Pairing Failed"
        case .invalidAddress:
            return "Invalid Address"
        case .invalidResponse, .serverError:
            return "Connection Error"
        case .cancelled:
            return "Cancelled"
        }
    }

    var summaryMessage: String {
        switch self {
        case .hostOffline(let hostName):
            return "\(hostName) could not be reached. Check that the PC is awake, Sunshine or Moonshine is running, and both devices are on the same network."
        case .notPaired(let hostName):
            return "\(hostName) is not paired with this device. Pair the host first before launching a stream."
        case .portsBlocked(let detail, let portFlags):
            let hasSpecificPorts = !StreamBlockedPorts(flags: portFlags).isEmpty
            if let detail, !detail.isEmpty {
                return hasSpecificPorts
                    ? detail
                    : "Required streaming ports appear to be blocked by a firewall or router (\(detail))."
            }
            return hasSpecificPorts
                ? "The stream could not reach the PC."
                : "Required streaming ports appear to be blocked by a firewall or router."
        case .streamEnded(let reason):
            if let reason, !reason.isEmpty {
                return "The stream ended: \(reason)"
            }
            return "The host ended the stream."
        case .pairingFailed(let reason):
            return reason
        case .pairingPinMismatch:
            return "The PIN entered on the host did not match. Try pairing again."
        case .pairingAlreadyInProgress:
            return "Another device is already pairing with this host. Finish or cancel that pairing first."
        case .invalidAddress(let address):
            return "\"\(address)\" is not a valid IP address or hostname."
        case .invalidResponse(let detail):
            return "The host returned an unexpected response (\(detail))."
        case .serverError(_, let message):
            return message
        case .cancelled:
            return "The operation was cancelled."
        }
    }

    func portFirewallHint(isRemoteOrTunnel: Bool = false) -> String? {
        let blocked = blockedPorts
        guard !blocked.isEmpty else { return nil }
        let isSingle = blocked.ports.count == 1
        var lines = [
            "A firewall or router on the PC or this network may be blocking \(isSingle ? "it" : "them")."
        ]
        if isRemoteOrTunnel {
            lines.append("Make sure \(isSingle ? "this port is" : "these ports are") forwarded or reachable through the tunnel.")
        }
        return lines.joined(separator: "\n")
    }

    func portHint(isRemoteOrTunnel: Bool = false) -> String? {
        let blocked = blockedPorts
        guard !blocked.isEmpty, let guidance = portFirewallHint(isRemoteOrTunnel: isRemoteOrTunnel) else {
            return nil
        }
        return "Likely blocked: \(blocked.formattedList).\n\(guidance)"
    }

    func message(isRemoteOrTunnel: Bool = false) -> String {
        if let hint = portHint(isRemoteOrTunnel: isRemoteOrTunnel) {
            return "\(summaryMessage)\n\n\(hint)"
        }
        return summaryMessage
    }

    var errorDescription: String? {
        message(isRemoteOrTunnel: false)
    }

    static func from(moonlightStage: Int32, errorCode: Int32, hostName: String) -> StreamError {
        if moonlightStage == STAGE_NAME_RESOLUTION {
            return .hostOffline(hostName: hostName)
        }
        let stageName = String(cString: LiGetStageName(moonlightStage))
        let blocked = StreamBlockedPorts.forStage(moonlightStage)
        if !blocked.isEmpty {
            let detail: String
            if errorCode == ETIMEDOUT || errorCode == ECONNREFUSED || errorCode == EHOSTUNREACH {
                detail = "Connection failed during \(stageName)."
            } else {
                detail = "Connection failed during \(stageName) (error \(errorCode))."
            }
            return .portsBlocked(detail: detail, portFlags: blocked.flags)
        }
        return .streamEnded(reason: "\(stageName) failed (error \(errorCode)).")
    }

    static func from(terminationCode: Int32) -> StreamError {
        if terminationCode == ML_ERROR_GRACEFUL_TERMINATION {
            return .streamEnded(reason: "The host closed the session.")
        }
        let blocked = StreamBlockedPorts.forTerminationCode(terminationCode)
        if !blocked.isEmpty {
            if terminationCode == ML_ERROR_NO_VIDEO_TRAFFIC {
                return .portsBlocked(detail: "No video packets reached this device.", portFlags: blocked.flags)
            }
            return .portsBlocked(detail: "Disconnected (code \(terminationCode)).", portFlags: blocked.flags)
        }
        if terminationCode == ML_ERROR_NO_VIDEO_FRAME {
            return .streamEnded(reason: "No complete video frames arrived. Lower your bitrate or try a stronger connection.")
        }
        if terminationCode == ML_ERROR_PROTECTED_CONTENT {
            return .streamEnded(reason: "The host paused streaming due to protected content.")
        }
        if terminationCode == ML_ERROR_UNEXPECTED_EARLY_TERMINATION {
            return .streamEnded(reason: "The connection was interrupted unexpectedly.")
        }
        if terminationCode == ML_ERROR_FRAME_CONVERSION {
            return .streamEnded(reason: "The host could not convert the video frame. Try a different resolution or turn off HDR.")
        }
        return .streamEnded(reason: "Disconnected (code \(terminationCode)).")
    }
}
