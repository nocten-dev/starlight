import Foundation

public struct StreamApp: Identifiable, Codable, Hashable, Sendable {
    public let id: Int
    public let title: String
    public let isHDRSupported: Bool

    public init(id: Int, title: String, isHDRSupported: Bool = false) {
        self.id = id
        self.title = title
        self.isHDRSupported = isHDRSupported
    }
}

public struct ServerInfo: Equatable, Sendable {
    public let hostname: String
    public let appVersion: String
    public let gfeVersion: String?
    public let uniqueId: String
    public let macAddress: String?
    public let pairStatus: Bool
    public let currentGameId: Int
    public let httpsPort: Int
    public let externalPort: Int?
    public var externalAddress: String? = nil
    public let state: String?
    public let serverCodecModeSupport: Int
    public let maxLumaPixelsHEVC: Int

    public init(
        hostname: String,
        appVersion: String,
        gfeVersion: String?,
        uniqueId: String,
        macAddress: String?,
        pairStatus: Bool,
        currentGameId: Int,
        httpsPort: Int,
        externalPort: Int?,
        externalAddress: String? = nil,
        state: String?,
        serverCodecModeSupport: Int,
        maxLumaPixelsHEVC: Int
    ) {
        self.hostname = hostname
        self.appVersion = appVersion
        self.gfeVersion = gfeVersion
        self.uniqueId = uniqueId
        self.macAddress = macAddress
        self.pairStatus = pairStatus
        self.currentGameId = currentGameId
        self.httpsPort = httpsPort
        self.externalPort = externalPort
        self.externalAddress = externalAddress
        self.state = state
        self.serverCodecModeSupport = serverCodecModeSupport
        self.maxLumaPixelsHEVC = maxLumaPixelsHEVC
    }
}

public struct LaunchSessionResult: Equatable, Sendable {
    public let sessionURL: String?
    public let gameSessionActive: Bool

    public init(sessionURL: String?, gameSessionActive: Bool) {
        self.sessionURL = sessionURL
        self.gameSessionActive = gameSessionActive
    }
}
