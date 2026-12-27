import CoreGraphics
import Foundation

enum ResolutionPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case p360
    case p720
    case p1080
    case p1440
    case p4k
    case safeArea
    case fullNative
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .p360: return "360p"
        case .p720: return "720p"
        case .p1080: return "1080p"
        case .p1440: return "1440p"
        case .p4k: return "4K"
        case .safeArea: return "Safe Area"
        case .fullNative: return "Native"
        case .custom: return "Custom"
        }
    }

    func dimensions(
        nativeSize: CGSize,
        safeAreaSize: CGSize? = nil,
        customWidth: Int = 1920,
        customHeight: Int = 1080
    ) -> (width: Int, height: Int) {
        switch self {
        case .p360:
            return (640, 360)
        case .p720:
            return (1280, 720)
        case .p1080:
            return (1920, 1080)
        case .p1440:
            return (2560, 1440)
        case .p4k:
            return (3840, 2160)
        case .safeArea:
            return Self.alignedLandscapeDimensions(for: safeAreaSize ?? nativeSize)
        case .fullNative:
            return Self.alignedLandscapeDimensions(for: nativeSize)
        case .custom:
            return Self.alignedDimensions(width: customWidth, height: customHeight)
        }
    }

    static let encoderBlock = 8

    static func alignedDimensions(width: Int, height: Int) -> (width: Int, height: Int) {
        let alignedWidth = max(640, min(7680, width)) & ~(encoderBlock - 1)
        let alignedHeight = max(360, min(4320, height)) & ~(encoderBlock - 1)
        return (alignedWidth, alignedHeight)
    }

    private static func alignedLandscapeDimensions(for size: CGSize) -> (width: Int, height: Int) {
        let longSide = max(Int(size.width.rounded()), Int(size.height.rounded()))
        let shortSide = min(Int(size.width.rounded()), Int(size.height.rounded()))
        return alignedDimensions(width: longSide, height: shortSide)
    }
}

struct FrameRateOption: RawRepresentable, Codable, Hashable, Comparable, Identifiable, Sendable {
    static let minFPS = 10
    static let maxFPS = 500

    static let fps30 = FrameRateOption(30)
    static let fps40 = FrameRateOption(40)
    static let fps48 = FrameRateOption(48)
    static let fps60 = FrameRateOption(60)
    static let fps90 = FrameRateOption(90)
    static let fps120 = FrameRateOption(120)
    static let fps144 = FrameRateOption(144)
    static let fps165 = FrameRateOption(165)
    static let fps240 = FrameRateOption(240)

    static let commonPresets: [FrameRateOption] = [
        .fps30, .fps40, .fps48, .fps60, .fps90, .fps120, .fps144, .fps165, .fps240
    ]

    let rawValue: Int

    var id: Int { rawValue }

    var title: String {
        "\(rawValue) fps"
    }

    init(_ fps: Int) {
        self.rawValue = Self.clamped(fps)
    }

    init(rawValue: Int) {
        self.rawValue = Self.clamped(rawValue)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let decoded = try container.decode(Int.self)
        self.rawValue = Self.clamped(decoded)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    static func clamped(_ fps: Int) -> Int {
        min(max(fps, minFPS), maxFPS)
    }

    static func < (lhs: FrameRateOption, rhs: FrameRateOption) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    static func supported(maxDisplayFPS: Int) -> [FrameRateOption] {
        let cap = clamped(max(60, maxDisplayFPS))
        var presets = commonPresets.filter { $0.rawValue <= cap }
        if maxDisplayFPS > 60 && !presets.contains(where: { $0.rawValue == cap }) {
            presets.append(FrameRateOption(cap))
            presets.sort()
        }
        return presets.isEmpty ? [.fps30, .fps60] : presets
    }
}

enum VideoCodecPreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case h264
    case hevc
    case av1

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .h264: return "H.264"
        case .hevc: return "HEVC"
        case .av1: return "AV1"
        }
    }
}

enum FramePacingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case lowestLatency
    case smoothest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lowestLatency: return "Lowest Latency"
        case .smoothest: return "Smoothest Video"
        }
    }
}

enum VideoScalingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case fill
    case fit
    case stretch

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fill: return "Fill"
        case .fit: return "Fit"
        case .stretch: return "Stretch"
        }
    }
}

enum StreamNetworkMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case localNetwork
    case remote

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .localNetwork: return "Local Network"
        case .remote: return "VPN or Remote"
        }
    }
}

enum TouchInputMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case trackpad
    case direct
    case touch

    var id: String { rawValue }

    var title: String {
        switch self {
        case .trackpad: return "Trackpad"
        case .direct: return "Touchscreen"
        case .touch: return "Native Touch"
        }
    }

    var nextMode: TouchInputMode {
        switch self {
        case .trackpad: return .direct
        case .direct: return .touch
        case .touch: return .trackpad
        }
    }
}

enum OnScreenControlsLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case auto
    case simple
    case full

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .auto: return "Auto"
        case .simple: return "Simple"
        case .full: return "Full"
        }
    }
}

enum StreamRailMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case autoHide
    case always
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .autoHide: return "Auto-hide"
        case .always: return "Always"
        case .off: return "Off"
        }
    }
}

enum BackgroundGracePeriod: Int, Codable, CaseIterable, Identifiable, Sendable {
    case off = 0
    case seconds30 = 30
    case seconds60 = 60
    case seconds120 = 120
    case seconds300 = 300

    var id: Int { rawValue }

    var duration: TimeInterval {
        TimeInterval(rawValue)
    }

    var title: String {
        switch self {
        case .off: return "Off"
        case .seconds30: return "30 seconds"
        case .seconds60: return "60 seconds"
        case .seconds120: return "2 minutes"
        case .seconds300: return "5 minutes"
        }
    }
}

enum AudioChannelConfiguration: String, Codable, CaseIterable, Identifiable, Sendable {
    case stereo
    case surround51
    case surround71

    var id: String { rawValue }

    var title: String {
        switch self {
        case .stereo: return "Stereo"
        case .surround51: return "5.1 Surround"
        case .surround71: return "7.1 Surround"
        }
    }

    var channelCount: Int {
        switch self {
        case .stereo: return 2
        case .surround51: return 6
        case .surround71: return 8
        }
    }

    var channelMask: Int32 {
        switch self {
        case .stereo: return 0x3
        case .surround51: return 0x3F
        case .surround71: return 0x63F
        }
    }

    var moonlightAudioConfiguration: Int32 {
        (channelMask << 16) | (Int32(channelCount) << 8) | 0xCA
    }

    var surroundAudioInfoParameter: Int32 {
        (channelMask << 16) | Int32(channelCount)
    }
}

struct VideoProfile: Codable, Equatable, Sendable {
    var resolution: ResolutionPreset
    var customWidth: Int
    var customHeight: Int
    var fps: FrameRateOption
    var bitrateKbps: Int
    var hasManualBitrateOverride: Bool

    func resolvedBitrateKbps(width: Int, height: Int) -> Int {
        let kbps = hasManualBitrateOverride
            ? bitrateKbps
            : StreamSettings.defaultBitrateKbps(width: width, height: height, fps: fps.rawValue)
        return min(max(kbps, StreamSettings.minBitrateKbps), StreamSettings.maxBitrateKbps)
    }

    mutating func applyBitrateSlider(stepIndex: Int, shownKbps: Int) {
        let index = max(0, min(StreamSettings.bitrateStepsKbps.count - 1, stepIndex))
        guard index != StreamSettings.bitrateStepIndex(for: shownKbps) else { return }
        bitrateKbps = StreamSettings.bitrateStepsKbps[index]
        hasManualBitrateOverride = true
    }

    mutating func resetBitrateToAutomatic() {
        hasManualBitrateOverride = false
        bitrateKbps = StreamSettings.default.bitrateKbps
    }

    mutating func clamp() {
        fps = FrameRateOption(fps.rawValue)
        bitrateKbps = min(max(bitrateKbps, StreamSettings.minBitrateKbps), StreamSettings.maxBitrateKbps)
        let aligned = ResolutionPreset.alignedDimensions(width: customWidth, height: customHeight)
        customWidth = aligned.width
        customHeight = aligned.height
    }
}

struct StreamSettings: Codable, Equatable, Sendable {
    var resolution: ResolutionPreset
    var customWidth: Int
    var customHeight: Int
    var fps: FrameRateOption
    var bitrateKbps: Int
    var hasManualBitrateOverride: Bool
    var innerVideo: VideoProfile
    var codec: VideoCodecPreference
    var enableHDR: Bool
    var fullColorRange: Bool
    var framePacing: FramePacingMode
    var videoScaling: VideoScalingMode
    var touchMode: TouchInputMode
    var onScreenControls: OnScreenControlsLevel
    var railMode: StreamRailMode
    var multiController: Bool
    var swapABXYButtons: Bool
    var controllerBrowsing: Bool
    var optimizeGameSettings: Bool
    var playAudioOnPC: Bool
    var audioChannels: AudioChannelConfiguration
    var showStatsOverlay: Bool
    var networkMode: StreamNetworkMode
    var controlLayoutConfig: OnScreenControlsConfiguration
    var iCloudSyncEnabled: Bool
    var enablePictureInPicture: Bool
    var backgroundGracePeriod: BackgroundGracePeriod
    var duoPosePresets: DuoPosePresets

    static let bitrateStepsKbps: [Int] = [
        500, 1_000, 1_500, 2_000, 2_500, 3_000, 4_000, 5_000,
        6_000, 7_000, 8_000, 9_000, 10_000, 12_000, 15_000, 18_000,
        20_000, 30_000, 40_000, 50_000, 60_000, 70_000, 80_000,
        100_000, 120_000, 150_000
    ]

    static let minBitrateKbps = 500
    static let maxBitrateKbps = 150_000

    static let `default` = StreamSettings(
        resolution: .fullNative,
        customWidth: 1920,
        customHeight: 1080,
        fps: .fps60,
        bitrateKbps: 20_000,
        hasManualBitrateOverride: false,
        codec: .auto,
        enableHDR: false,
        fullColorRange: false,
        framePacing: .lowestLatency,
        videoScaling: .fill,
        touchMode: .trackpad,
        onScreenControls: .auto,
        railMode: .autoHide,
        multiController: true,
        swapABXYButtons: false,
        controllerBrowsing: true,
        optimizeGameSettings: true,
        playAudioOnPC: false,
        audioChannels: .stereo,
        showStatsOverlay: false,
        networkMode: .automatic,
        controlLayoutConfig: .default,
        iCloudSyncEnabled: true,
        enablePictureInPicture: true,
        backgroundGracePeriod: .seconds60,
        duoPosePresets: .empty
    )

    init(
        resolution: ResolutionPreset,
        customWidth: Int,
        customHeight: Int,
        fps: FrameRateOption,
        bitrateKbps: Int,
        hasManualBitrateOverride: Bool = false,
        codec: VideoCodecPreference,
        enableHDR: Bool,
        fullColorRange: Bool = false,
        framePacing: FramePacingMode,
        videoScaling: VideoScalingMode,
        touchMode: TouchInputMode,
        onScreenControls: OnScreenControlsLevel,
        railMode: StreamRailMode = .autoHide,
        multiController: Bool,
        swapABXYButtons: Bool,
        controllerBrowsing: Bool = true,
        optimizeGameSettings: Bool,
        playAudioOnPC: Bool,
        audioChannels: AudioChannelConfiguration,
        showStatsOverlay: Bool,
        networkMode: StreamNetworkMode = .automatic,
        innerVideo: VideoProfile? = nil,
        controlLayoutConfig: OnScreenControlsConfiguration = .default,
        iCloudSyncEnabled: Bool = true,
        enablePictureInPicture: Bool = true,
        backgroundGracePeriod: BackgroundGracePeriod = .seconds60,
        duoPosePresets: DuoPosePresets = .empty
    ) {
        self.resolution = resolution
        self.customWidth = customWidth
        self.customHeight = customHeight
        self.fps = fps
        self.bitrateKbps = bitrateKbps
        self.hasManualBitrateOverride = hasManualBitrateOverride
        self.innerVideo = innerVideo ?? VideoProfile(
            resolution: resolution,
            customWidth: customWidth,
            customHeight: customHeight,
            fps: fps,
            bitrateKbps: bitrateKbps,
            hasManualBitrateOverride: hasManualBitrateOverride
        )
        self.codec = codec
        self.enableHDR = enableHDR
        self.fullColorRange = fullColorRange
        self.framePacing = framePacing
        self.videoScaling = videoScaling
        self.touchMode = touchMode
        self.onScreenControls = onScreenControls
        self.railMode = railMode
        self.multiController = multiController
        self.swapABXYButtons = swapABXYButtons
        self.controllerBrowsing = controllerBrowsing
        self.optimizeGameSettings = optimizeGameSettings
        self.playAudioOnPC = playAudioOnPC
        self.audioChannels = audioChannels
        self.showStatsOverlay = showStatsOverlay
        self.networkMode = networkMode
        self.controlLayoutConfig = controlLayoutConfig
        self.iCloudSyncEnabled = iCloudSyncEnabled
        self.enablePictureInPicture = enablePictureInPicture
        self.backgroundGracePeriod = backgroundGracePeriod
        self.duoPosePresets = duoPosePresets
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        resolution = try c.decode(ResolutionPreset.self, forKey: .resolution)
        customWidth = try c.decode(Int.self, forKey: .customWidth)
        customHeight = try c.decode(Int.self, forKey: .customHeight)
        fps = try c.decode(FrameRateOption.self, forKey: .fps)
        bitrateKbps = try c.decode(Int.self, forKey: .bitrateKbps)
        hasManualBitrateOverride = try c.decodeIfPresent(Bool.self, forKey: .hasManualBitrateOverride) ?? false
        innerVideo = try c.decodeIfPresent(VideoProfile.self, forKey: .innerVideo) ?? VideoProfile(
            resolution: resolution,
            customWidth: customWidth,
            customHeight: customHeight,
            fps: fps,
            bitrateKbps: bitrateKbps,
            hasManualBitrateOverride: hasManualBitrateOverride
        )
        codec = try c.decode(VideoCodecPreference.self, forKey: .codec)
        enableHDR = try c.decode(Bool.self, forKey: .enableHDR)
        fullColorRange = try c.decodeIfPresent(Bool.self, forKey: .fullColorRange) ?? false
        framePacing = try c.decode(FramePacingMode.self, forKey: .framePacing)
        videoScaling = try c.decode(VideoScalingMode.self, forKey: .videoScaling)
        touchMode = try c.decode(TouchInputMode.self, forKey: .touchMode)
        onScreenControls = try c.decode(OnScreenControlsLevel.self, forKey: .onScreenControls)
        railMode = try c.decodeIfPresent(StreamRailMode.self, forKey: .railMode) ?? .autoHide
        multiController = try c.decode(Bool.self, forKey: .multiController)
        swapABXYButtons = try c.decode(Bool.self, forKey: .swapABXYButtons)
        controllerBrowsing = try c.decodeIfPresent(Bool.self, forKey: .controllerBrowsing) ?? true
        optimizeGameSettings = try c.decode(Bool.self, forKey: .optimizeGameSettings)
        playAudioOnPC = try c.decode(Bool.self, forKey: .playAudioOnPC)
        audioChannels = try c.decode(AudioChannelConfiguration.self, forKey: .audioChannels)
        showStatsOverlay = try c.decode(Bool.self, forKey: .showStatsOverlay)
        networkMode = try c.decodeIfPresent(StreamNetworkMode.self, forKey: .networkMode) ?? .automatic
        controlLayoutConfig = try c.decodeIfPresent(OnScreenControlsConfiguration.self, forKey: .controlLayoutConfig) ?? .default
        iCloudSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .iCloudSyncEnabled) ?? true
        enablePictureInPicture = try c.decodeIfPresent(Bool.self, forKey: .enablePictureInPicture) ?? true
        backgroundGracePeriod = try c.decodeIfPresent(BackgroundGracePeriod.self, forKey: .backgroundGracePeriod) ?? .seconds60
        duoPosePresets = try c.decodeIfPresent(DuoPosePresets.self, forKey: .duoPosePresets) ?? .empty
    }

    var bitrateMbps: Double {
        Double(bitrateKbps) / 1000.0
    }

    var formattedBitrate: String {
        Self.formatBitrate(kbps: bitrateKbps)
    }

    static func formatBitrate(kbps: Int) -> String {
        if kbps < 1000 || kbps % 1000 != 0 {
            return String(format: "%.1f Mbps", Double(kbps) / 1000.0)
        }
        return "\(kbps / 1000) Mbps"
    }

    var video: VideoProfile {
        get {
            VideoProfile(
                resolution: resolution,
                customWidth: customWidth,
                customHeight: customHeight,
                fps: fps,
                bitrateKbps: bitrateKbps,
                hasManualBitrateOverride: hasManualBitrateOverride
            )
        }
        set {
            resolution = newValue.resolution
            customWidth = newValue.customWidth
            customHeight = newValue.customHeight
            fps = newValue.fps
            bitrateKbps = newValue.bitrateKbps
            hasManualBitrateOverride = newValue.hasManualBitrateOverride
        }
    }

    func applying(_ screen: StreamScreen) -> StreamSettings {
        var copy = self
        if screen == .inner { copy.video = innerVideo }
        return copy
    }

    func resolvedBitrateKbps(width: Int, height: Int) -> Int {
        video.resolvedBitrateKbps(width: width, height: height)
    }

    mutating func applyBitrateSlider(stepIndex: Int, shownKbps: Int) {
        video.applyBitrateSlider(stepIndex: stepIndex, shownKbps: shownKbps)
    }

    mutating func resetBitrateToAutomatic() {
        video.resetBitrateToAutomatic()
    }

    static func defaultBitrateKbps(width: Int, height: Int, fps: Int) -> Int {
        let pixels = Double(max(1, width * height))
        let anchors: [(pixels: Double, kbpsAt60: Double)] = [
            (640 * 360, 2_000),
            (1280 * 720, 10_000),
            (1920 * 1080, 20_000),
            (2560 * 1440, 40_000),
            (3840 * 2160, 80_000)
        ]

        let baseAt60: Double
        if pixels <= anchors[0].pixels {
            baseAt60 = anchors[0].kbpsAt60
        } else if pixels >= anchors[anchors.count - 1].pixels {
            baseAt60 = anchors[anchors.count - 1].kbpsAt60
        } else {
            var interpolated = anchors[anchors.count - 1].kbpsAt60
            for idx in 0..<(anchors.count - 1) {
                let lo = anchors[idx]
                let hi = anchors[idx + 1]
                if pixels <= hi.pixels {
                    let t = (pixels - lo.pixels) / (hi.pixels - lo.pixels)
                    interpolated = lo.kbpsAt60 + t * (hi.kbpsAt60 - lo.kbpsAt60)
                    break
                }
            }
            baseAt60 = interpolated
        }

        let multiplier = bitrateMultiplier(forFPS: fps)
        let scaled = min(maxBitrateKbps, max(1_000, Int((baseAt60 * multiplier).rounded())))
        return nearestBitrateStep(for: scaled)
    }

    static func bitrateMultiplier(forFPS fps: Int) -> Double {
        let clamped = Double(FrameRateOption.clamped(fps))
        let anchors: [(fps: Double, mult: Double)] = [
            (10, 0.25),
            (30, 0.5),
            (60, 1.0),
            (120, 1.5),
            (240, 2.0),
            (500, 2.5)
        ]
        if clamped <= anchors[0].fps { return anchors[0].mult }
        if clamped >= anchors[anchors.count - 1].fps { return anchors[anchors.count - 1].mult }
        for idx in 0..<(anchors.count - 1) {
            let lo = anchors[idx]
            let hi = anchors[idx + 1]
            if clamped <= hi.fps {
                let t = (clamped - lo.fps) / (hi.fps - lo.fps)
                return lo.mult + t * (hi.mult - lo.mult)
            }
        }
        return anchors[anchors.count - 1].mult
    }

    static func nearestBitrateStep(for kbps: Int) -> Int {
        bitrateStepsKbps.min(by: { abs($0 - kbps) < abs($1 - kbps) }) ?? 20_000
    }

    static func bitrateStepIndex(for kbps: Int) -> Int {
        for (index, step) in bitrateStepsKbps.enumerated() where kbps <= step {
            return index
        }
        return bitrateStepsKbps.count - 1
    }

    mutating func clamp() {
        var primary = video
        primary.clamp()
        video = primary
        innerVideo.clamp()
        controlLayoutConfig.clamp()
    }
}

final class SettingsStore: @unchecked Sendable {
    static let settingsKey = "starlight.streamSettings.v2"
    static let hostsKey = "starlight.hosts.v1"
    static let hiddenAppsKey = "starlight.hiddenApps.v1"
    static let cachedAppsKey = "starlight.cachedApps.v1"
    static let scenesKey = "starlight.measuredScenes.v2"
    static let localSyncStateKey = "starlight.sync.localState.v1"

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

    func loadScenes() -> [StreamScreen: StreamSceneMetrics] {
        guard let data = defaults.data(forKey: Self.scenesKey),
              let raw = try? JSONDecoder().decode([String: StreamSceneMetrics].self, from: data) else {
            return [:]
        }
        var scenes: [StreamScreen: StreamSceneMetrics] = [:]
        for (key, metrics) in raw {
            if let screen = StreamScreen(rawValue: key), screen.accepts(metrics) {
                scenes[screen] = metrics
            }
        }
        return scenes
    }

    func saveScenes(_ scenes: [StreamScreen: StreamSceneMetrics]) {
        var raw: [String: StreamSceneMetrics] = [:]
        for (screen, metrics) in scenes {
            raw[screen.rawValue] = metrics
        }
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: Self.scenesKey)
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

    func loadHiddenApps() -> [UUID: Set<Int>] {
        guard let data = defaults.data(forKey: Self.hiddenAppsKey),
              let raw = try? JSONDecoder().decode([String: [Int]].self, from: data) else {
            return [:]
        }
        var mapped: [UUID: Set<Int>] = [:]
        for (key, ids) in raw {
            if let uuid = UUID(uuidString: key) {
                mapped[uuid] = Set(ids)
            }
        }
        return mapped
    }

    func saveHiddenApps(_ hidden: [UUID: Set<Int>]) {
        var raw: [String: [Int]] = [:]
        for (uuid, ids) in hidden where !ids.isEmpty {
            raw[uuid.uuidString] = Array(ids).sorted()
        }
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: Self.hiddenAppsKey)
        }
    }

    func loadCachedApps() -> [UUID: [StreamApp]] {
        guard let data = defaults.data(forKey: Self.cachedAppsKey),
              let raw = try? JSONDecoder().decode([String: [StreamApp]].self, from: data) else {
            return [:]
        }
        var mapped: [UUID: [StreamApp]] = [:]
        for (key, apps) in raw {
            if let uuid = UUID(uuidString: key) {
                mapped[uuid] = apps
            }
        }
        return mapped
    }

    func saveCachedApps(_ appsByHostID: [UUID: [StreamApp]]) {
        var raw: [String: [StreamApp]] = [:]
        for (uuid, apps) in appsByHostID where !apps.isEmpty {
            raw[uuid.uuidString] = apps
        }
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: Self.cachedAppsKey)
        }
    }

    func loadLocalSyncState() -> LocalCloudSyncState {
        guard let data = defaults.data(forKey: Self.localSyncStateKey),
              let decoded = try? JSONDecoder().decode(LocalCloudSyncState.self, from: data) else {
            return LocalCloudSyncState()
        }
        return decoded
    }

    func saveLocalSyncState(_ state: LocalCloudSyncState) {
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: Self.localSyncStateKey)
        }
    }
}
