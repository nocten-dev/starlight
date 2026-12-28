import Foundation

public enum ExternalAddressSource: String, Codable, Hashable, Sendable {
    case automatic
    case manual
}

public struct ResolvedExternalAddress: Equatable, Sendable {
    public let endpoint: HostAddress
    public let source: ExternalAddressSource

    public init(endpoint: HostAddress, source: ExternalAddressSource) {
        self.endpoint = endpoint
        self.source = source
    }

    public var displayAddress: String {
        endpoint.port == 47989 ? endpoint.address : "\(endpoint.address):\(endpoint.port)"
    }

    public var sourceLabel: String {
        switch source {
        case .manual:
            return "manual"
        case .automatic:
            return "found automatically"
        }
    }

    public var detailLine: String {
        "External: \(displayAddress) (\(sourceLabel))"
    }
}

public struct Host: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var hasCustomName: Bool
    public var address: String
    public var httpPort: Int
    public var httpsPort: Int
    public var uniqueId: String?
    public var macAddress: String?
    public var serverCertPEM: String?
    public var appVersion: String?
    public var gfeVersion: String?
    public var serverCodecModeSupport: Int
    public var isPaired: Bool
    public var pairedWithClientUniqueId: String?
    public var pairedWithClientCert: String?
    public var currentGameId: Int
    public var state: HostReachability
    public var alternateAddresses: [HostAddress]
    public var externalAddress: HostAddress?
    public var lastStunLookupAt: Date?

    public enum HostReachability: String, Codable, Hashable, Sendable {
        case unknown
        case online
        case offline
    }

    public init(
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
        pairedWithClientUniqueId: String? = nil,
        pairedWithClientCert: String? = nil,
        currentGameId: Int = 0,
        state: HostReachability = .unknown,
        alternateAddresses: [HostAddress] = [],
        externalAddress: HostAddress? = nil,
        lastStunLookupAt: Date? = nil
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
        self.pairedWithClientUniqueId = pairedWithClientUniqueId
        self.pairedWithClientCert = pairedWithClientCert
        self.currentGameId = currentGameId
        self.state = state
        self.alternateAddresses = alternateAddresses
        self.externalAddress = externalAddress
        self.lastStunLookupAt = lastStunLookupAt
    }

    public init(from decoder: Decoder) throws {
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
        pairedWithClientUniqueId = try c.decodeIfPresent(String.self, forKey: .pairedWithClientUniqueId)
        pairedWithClientCert = try c.decodeIfPresent(String.self, forKey: .pairedWithClientCert)
        currentGameId = try c.decode(Int.self, forKey: .currentGameId)
        state = try c.decode(HostReachability.self, forKey: .state)
        alternateAddresses = try c.decodeIfPresent([HostAddress].self, forKey: .alternateAddresses) ?? []
        externalAddress = try c.decodeIfPresent(HostAddress.self, forKey: .externalAddress)
        lastStunLookupAt = try c.decodeIfPresent(Date.self, forKey: .lastStunLookupAt)
    }

    public var displayAddress: String {
        if httpPort == 47989 {
            return address
        }
        return "\(address):\(httpPort)"
    }
}

public struct DiscoveredHost: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let address: String
    public let port: Int

    public init(id: String, name: String, address: String, port: Int) {
        self.id = id
        self.name = name
        self.address = address
        self.port = port
    }
}

public struct HostAddress: Codable, Hashable, Sendable {
    public var address: String
    public var port: Int

    public init(address: String, port: Int) {
        self.address = address
        self.port = port
    }

    public var key: String {
        "\(address.lowercased()):\(port)"
    }

    public var isLocal: Bool {
        let value = address.lowercased()
        if value.hasSuffix(".local") || value.hasSuffix(".lan") || value.hasSuffix(".home.arpa") {
            return true
        }
        if value.contains(":") {
            return value == "::1" || value.hasPrefix("fe80:") || value.hasPrefix("fc") || value.hasPrefix("fd")
        }
        let parts = value.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4, !value.contains(where: { $0.isLetter }) {
            switch (parts[0], parts[1]) {
            case (10, _), (127, _), (192, 168), (169, 254): return true
            case (172, 16...31): return true
            default: return false
            }
        }
        return !value.contains(".")
    }
}

public extension Host {
    var primaryEndpoint: HostAddress {
        HostAddress(address: address, port: httpPort)
    }

    var manualExternalAddress: HostAddress? {
        ([primaryEndpoint] + alternateAddresses).first { !$0.isLocal }
    }

    var resolvedExternalAddress: ResolvedExternalAddress? {
        if let manual = manualExternalAddress {
            return ResolvedExternalAddress(endpoint: manual, source: .manual)
        }
        if let automatic = externalAddress {
            return ResolvedExternalAddress(endpoint: automatic, source: .automatic)
        }
        return nil
    }

    var endpoints: [HostAddress] {
        var seen = Set<String>()
        var manualUnique: [HostAddress] = []
        for endpoint in [primaryEndpoint] + alternateAddresses where seen.insert(endpoint.key).inserted {
            manualUnique.append(endpoint)
        }
        var ordered = manualUnique.filter(\.isLocal) + manualUnique.filter { !$0.isLocal }
        if let externalAddress, seen.insert(externalAddress.key).inserted {
            ordered.append(externalAddress)
        }
        return ordered
    }

    func using(_ endpoint: HostAddress) -> Host {
        var copy = self
        copy.address = endpoint.address
        copy.httpPort = endpoint.port
        copy.alternateAddresses = []
        copy.externalAddress = nil
        return copy
    }

    mutating func addAlternate(_ endpoint: HostAddress) {
        let existingManual = [primaryEndpoint] + alternateAddresses
        guard !existingManual.contains(where: { $0.key == endpoint.key }) else { return }
        alternateAddresses.append(endpoint)
    }

    func hasEndpoint(address candidate: String, port: Int) -> Bool {
        endpoints.contains { $0.key == HostAddress(address: candidate, port: port).key }
    }
}
