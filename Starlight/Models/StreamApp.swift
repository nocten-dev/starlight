import Foundation

struct StreamApp: Identifiable, Codable, Hashable, Sendable {
    let id: Int
    let title: String
    let isHDRSupported: Bool

    init(id: Int, title: String, isHDRSupported: Bool = false) {
        self.id = id
        self.title = title
        self.isHDRSupported = isHDRSupported
    }
}

struct ServerInfo: Equatable, Sendable {
    let hostname: String
    let appVersion: String
    let gfeVersion: String?
    let uniqueId: String
    let macAddress: String?
    let pairStatus: Bool
    let currentGameId: Int
    let httpsPort: Int
    let externalPort: Int?
    var externalAddress: String? = nil
    let state: String?
    let serverCodecModeSupport: Int
    let maxLumaPixelsHEVC: Int
}

struct LaunchSessionResult: Equatable, Sendable {
    let sessionURL: String?
    let gameSessionActive: Bool
}
