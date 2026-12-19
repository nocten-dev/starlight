import Foundation

struct Host: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var address: String
    var httpPort: Int
    var httpsPort: Int
    var uniqueId: String?
    var macAddress: String?
    var serverCertPEM: String?
    var appVersion: String?
    var gfeVersion: String?
    var serverCodecModeSupport: Int
    var isPaired: Bool
    var currentGameId: Int
    var state: HostReachability

    enum HostReachability: String, Codable, Hashable, Sendable {
        case unknown
        case online
        case offline
    }

    init(
        id: UUID = UUID(),
        name: String,
        address: String,
        httpPort: Int = 47989,
        httpsPort: Int = 47984,
        uniqueId: String? = nil,
        macAddress: String? = nil,
        serverCertPEM: String? = nil,
        appVersion: String? = nil,
        gfeVersion: String? = nil,
        serverCodecModeSupport: Int = Int(SCM_H264),
        isPaired: Bool = false,
        currentGameId: Int = 0,
        state: HostReachability = .unknown
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.httpPort = httpPort
        self.httpsPort = httpsPort
        self.uniqueId = uniqueId
        self.macAddress = macAddress
        self.serverCertPEM = serverCertPEM
        self.appVersion = appVersion
        self.gfeVersion = gfeVersion
        self.serverCodecModeSupport = serverCodecModeSupport
        self.isPaired = isPaired
        self.currentGameId = currentGameId
        self.state = state
    }

    var displayAddress: String {
        if httpPort == 47989 {
            return address
        }
        return "\(address):\(httpPort)"
    }
}

struct DiscoveredHost: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let address: String
    let port: Int
}
