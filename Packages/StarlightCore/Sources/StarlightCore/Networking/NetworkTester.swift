import Foundation

public struct NetworkTestResult: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        case allPortsOpen
        case portsBlocked(portList: String)
        case inconclusive
    }

    public let outcome: Outcome

    public var title: String {
        switch outcome {
        case .allPortsOpen:
            return "Network Ready"
        case .portsBlocked:
            return "Ports Blocked"
        case .inconclusive:
            return "Test Inconclusive"
        }
    }

    public var summary: String {
        switch outcome {
        case .allPortsOpen:
            return "All GameStream and Sunshine ports are reachable on this network."
        case .portsBlocked(let portList):
            return "Your network appears to block required streaming ports: \(portList). Check your router or firewall settings."
        case .inconclusive:
            return "Could not reach the connectivity test server. Check your internet connection and try again."
        }
    }

    public static func interpret(resultFlags: UInt32) -> NetworkTestResult {
        if resultFlags == 0 {
            return NetworkTestResult(outcome: .allPortsOpen)
        }
        if resultFlags == UInt32(bitPattern: Int32(bitPattern: ML_TEST_RESULT_INCONCLUSIVE)) {
            return NetworkTestResult(outcome: .inconclusive)
        }
        var buffer = [CChar](repeating: 0, count: 256)
        LiStringifyPortFlags(resultFlags, ", ", &buffer, Int32(buffer.count))
        let utf8Bytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        let list = String(decoding: utf8Bytes, as: UTF8.self)
        return NetworkTestResult(outcome: .portsBlocked(portList: list.isEmpty ? "TCP/UDP streaming ports" : list))
    }
}

public enum NetworkTester {
    public static let testServerHost = "ios.conntest.moonlight-stream.org"
    public static let referencePort: UInt16 = 443
    public static let helpURL = URL(string: "https://github.com/moonlight-stream/moonlight-docs/wiki/Troubleshooting")!

    public static func run() async -> NetworkTestResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let flags = testServerHost.withCString { hostPtr in
                    LiTestClientConnectivity(hostPtr, referencePort, ML_PORT_FLAG_ALL)
                }
                continuation.resume(returning: NetworkTestResult.interpret(resultFlags: flags))
            }
        }
    }
}
