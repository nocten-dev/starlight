import CoreGraphics
import Foundation

enum ResolutionPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case native
    case p720
    case p1080
    case p1440

    var id: String { rawValue }

    var title: String {
        switch self {
        case .native: return "Native"
        case .p720: return "720p"
        case .p1080: return "1080p"
        case .p1440: return "1440p"
        }
    }

    func dimensions(nativeSize: CGSize) -> (width: Int, height: Int) {
        switch self {
        case .native:
            let longSide = max(Int(nativeSize.width.rounded()), Int(nativeSize.height.rounded()))
            let shortSide = min(Int(nativeSize.width.rounded()), Int(nativeSize.height.rounded()))
            // Video encoders require even dimensions.
            let evenWidth = max(640, longSide & ~1)
            let evenHeight = max(360, shortSide & ~1)
            return (evenWidth, evenHeight)
        case .p720:
            return (1280, 720)
        case .p1080:
            return (1920, 1080)
        case .p1440:
            return (2560, 1440)
        }
    }
}

enum FrameRateOption: Int, Codable, CaseIterable, Identifiable, Sendable {
    case fps30 = 30
    case fps60 = 60
    case fps120 = 120

    var id: Int { rawValue }

    var title: String {
        "\(rawValue) fps"
    }
}

enum VideoCodecPreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case h264
    case hevc

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .h264: return "H.264"
        case .hevc: return "HEVC"
        }
    }

    var moonlightVideoFormatMask: Int32 {
        switch self {
        case .auto:
            return Int32(VIDEO_FORMAT_H264 | VIDEO_FORMAT_H265)
        case .h264:
            return Int32(VIDEO_FORMAT_H264)
        case .hevc:
            return Int32(VIDEO_FORMAT_H265)
        }
    }
}

struct StreamSettings: Codable, Equatable, Sendable {
    var resolution: ResolutionPreset
    var fps: FrameRateOption
    var bitrateMbps: Int
    var codec: VideoCodecPreference
    var showStatsOverlay: Bool

    static let minBitrateMbps = 5
    static let maxBitrateMbps = 150

    static let `default` = StreamSettings(
        resolution: .native,
        fps: .fps60,
        bitrateMbps: 25,
        codec: .auto,
        showStatsOverlay: false
    )

    var bitrateKbps: Int {
        bitrateMbps * 1000
    }

    mutating func clamp() {
        bitrateMbps = min(max(bitrateMbps, Self.minBitrateMbps), Self.maxBitrateMbps)
    }
}

final class SettingsStore: @unchecked Sendable {
    static let settingsKey = "starlight.streamSettings.v1"
    static let hostsKey = "starlight.hosts.v1"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func loadSettings() -> StreamSettings {
        guard let data = defaults.data(forKey: Self.settingsKey),
              var decoded = try? JSONDecoder().decode(StreamSettings.self, from: data) else {
            return .default
        }
        decoded.clamp()
        return decoded
    }

    func saveSettings(_ settings: StreamSettings) {
        var clamped = settings
        clamped.clamp()
        if let data = try? JSONEncoder().encode(clamped) {
            defaults.set(data, forKey: Self.settingsKey)
        }
    }

    func loadHosts() -> [Host] {
        guard let data = defaults.data(forKey: Self.hostsKey),
              let decoded = try? JSONDecoder().decode([Host].self, from: data) else {
            return []
        }
        return decoded
    }

    func saveHosts(_ hosts: [Host]) {
        if let data = try? JSONEncoder().encode(hosts) {
            defaults.set(data, forKey: Self.hostsKey)
        }
    }
}
