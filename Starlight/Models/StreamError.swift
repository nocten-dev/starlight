import Foundation

enum StreamError: LocalizedError, Equatable, Sendable {
    case hostOffline(hostName: String)
    case notPaired(hostName: String)
    case portsBlocked(detail: String?)
    case streamEnded(reason: String?)
    case pairingFailed(reason: String)
    case pairingPinMismatch
    case pairingAlreadyInProgress
    case invalidAddress(String)
    case invalidResponse(String)
    case serverError(code: Int, message: String)
    case connectionFailed(hostName: String, detail: String)
    case cancelled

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
        case .invalidResponse, .serverError, .connectionFailed:
            return "Connection Error"
        case .cancelled:
            return "Cancelled"
        }
    }

    var errorDescription: String? {
        switch self {
        case .hostOffline(let hostName):
            return "\(hostName) could not be reached. Check that the PC is awake, Sunshine or Moonshine is running, and both devices are on the same network."
        case .notPaired(let hostName):
            return "\(hostName) is not paired with this device. Pair the host first before launching a stream."
        case .portsBlocked(let detail):
            if let detail, !detail.isEmpty {
                return "Required streaming ports appear to be blocked by a firewall or router (\(detail)). Check TCP 47984, 47989, 48010 and UDP 47998–48010."
            }
            return "Required streaming ports appear to be blocked by a firewall or router. Check TCP 47984, 47989, 48010 and UDP 47998–48010."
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
        case .connectionFailed(let hostName, let detail):
            return "Couldn't connect to \(hostName): \(detail)"
        case .cancelled:
            return "The operation was cancelled."
        }
    }

    static func from(urlError: URLError, hostName: String, overHTTPS: Bool) -> StreamError {
        switch urlError.code {
        case .cancelled:
            return .cancelled
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet, .dnsLookupFailed:
            return .hostOffline(hostName: hostName)
        case .clientCertificateRejected, .clientCertificateRequired:
            return overHTTPS
                ? .notPaired(hostName: hostName)
                : .connectionFailed(hostName: hostName, detail: describe(urlError))
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
            return overHTTPS
                ? .notPaired(hostName: hostName)
                : .connectionFailed(hostName: hostName, detail: describe(urlError))
        default:
            return .connectionFailed(hostName: hostName, detail: describe(urlError))
        }
    }

    static func fromPairing(urlError: URLError, hostName: String, overHTTPS: Bool) -> StreamError {
        let mapped = from(urlError: urlError, hostName: hostName, overHTTPS: overHTTPS)
        guard case .notPaired = mapped else { return mapped }
        return .pairingFailed(reason: "Couldn't reach \(hostName) over a secure connection: \(describe(urlError))")
    }

    private static func describe(_ urlError: URLError) -> String {
        "\(urlError.localizedDescription) (\(urlError.code.rawValue))"
    }

    static func from(moonlightStage: Int32, errorCode: Int32, hostName: String) -> StreamError {
        let stageName = String(cString: LiGetStageName(moonlightStage))
        switch moonlightStage {
        case STAGE_NAME_RESOLUTION:
            return .hostOffline(hostName: hostName)
        case STAGE_RTSP_HANDSHAKE,
             STAGE_CONTROL_STREAM_START,
             STAGE_VIDEO_STREAM_START,
             STAGE_INPUT_STREAM_START:
            if errorCode == ETIMEDOUT || errorCode == ECONNREFUSED || errorCode == EHOSTUNREACH {
                return .portsBlocked(detail: stageName)
            }
            return .portsBlocked(detail: "\(stageName), error \(errorCode)")
        default:
            return .streamEnded(reason: "\(stageName) failed (error \(errorCode))")
        }
    }

    static func from(terminationCode: Int32) -> StreamError {
        if terminationCode == ML_ERROR_GRACEFUL_TERMINATION {
            return .streamEnded(reason: "The host closed the session.")
        }
        if terminationCode == ML_ERROR_NO_VIDEO_TRAFFIC {
            return .portsBlocked(detail: "no video packets received on UDP 47998")
        }
        if terminationCode == ML_ERROR_NO_VIDEO_FRAME {
            return .portsBlocked(detail: "no complete video frames received")
        }
        if terminationCode == ML_ERROR_PROTECTED_CONTENT {
            return .streamEnded(reason: "The host paused streaming due to protected content.")
        }
        if terminationCode == ML_ERROR_UNEXPECTED_EARLY_TERMINATION {
            return .streamEnded(reason: "The connection was interrupted unexpectedly.")
        }
        return .streamEnded(reason: "Disconnected (code \(terminationCode)).")
    }
}
