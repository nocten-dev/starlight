import Foundation

struct Host: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var hasCustomName: Bool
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
        hasCustomName: Bool = false,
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
        self.hasCustomName = hasCustomName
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

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        hasCustomName = try c.decodeIfPresent(Bool.self, forKey: .hasCustomName) ?? false
        address = try c.decode(String.self, forKey: .address)
        httpPort = try c.decode(Int.self, forKey: .httpPort)
        httpsPort = try c.decode(Int.self, forKey: .httpsPort)
        uniqueId = try c.decodeIfPresent(String.self, forKey: .uniqueId)
        macAddress = try c.decodeIfPresent(String.self, forKey: .macAddress)
        serverCertPEM = try c.decodeIfPresent(String.self, forKey: .serverCertPEM)
        appVersion = try c.decodeIfPresent(String.self, forKey: .appVersion)
        gfeVersion = try c.decodeIfPresent(String.self, forKey: .gfeVersion)
        serverCodecModeSupport = try c.decodeIfPresent(Int.self, forKey: .serverCodecModeSupport) ?? Int(SCM_H264)
        isPaired = try c.decode(Bool.self, forKey: .isPaired)
        currentGameId = try c.decode(Int.self, forKey: .currentGameId)
        state = try c.decode(HostReachability.self, forKey: .state)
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
