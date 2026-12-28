import CoreGraphics
import Foundation

public enum ResolutionPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case p360
    case p720
    case p1080
    case p1440
    case p4k
    case safeArea
    case fullNative
    case custom

    public var id: String { rawValue }

    public var title: String {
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

    // picker order for the quality setting. safe area only survives for decoding settings saved before the shape split
    public static let qualities: [ResolutionPreset] = [.fullNative, .p4k, .p1440, .p1080, .p720, .p360, .custom]

    public var fixedHeight: Int? {
        switch self {
        case .p360: return 360
        case .p720: return 720
        case .p1080: return 1080
        case .p1440: return 1440
        case .p4k: return 2160
        case .safeArea, .fullNative, .custom: return nil
        }
    }

    public func dimensions(
        shape: VideoShape? = nil,
        nativeSize: CGSize,
        safeAreaSize: CGSize? = nil,
        customWidth: Int = 1920,
        customHeight: Int = 1080
    ) -> (width: Int, height: Int) {
        switch self {
        case .custom:
            return Self.alignedDimensions(width: customWidth, height: customHeight)
        case .safeArea:
            return Self.alignedLandscapeDimensions(for: safeAreaSize ?? nativeSize)
        case .fullNative, .p360, .p720, .p1080, .p1440, .p4k:
            let base = (shape ?? VideoShape.legacy(self)).pictureSize(nativeSize: nativeSize, safeAreaSize: safeAreaSize)
            guard let height = fixedHeight else { return Self.alignedLandscapeDimensions(for: base) }
            let long = max(base.width, base.height)
            let short = max(1, min(base.width, base.height))
            let width = Int((CGFloat(height) * long / short).rounded())
            return Self.alignedDimensions(width: width, height: height)
        }
    }

    public static let encoderBlock = 8

    public static func alignedDimensions(width: Int, height: Int) -> (width: Int, height: Int) {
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

public enum VideoShape: String, Codable, CaseIterable, Identifiable, Sendable {
    case fit
    case whole
    case widescreen

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fit: return "Fit the Screen"
        case .whole: return "Whole Screen"
        case .widescreen: return "16:9"
        }
    }

    public var clearsCorners: Bool { self != .whole }

    public static func legacy(_ preset: ResolutionPreset) -> VideoShape {
        switch preset {
        case .safeArea: return .fit
        case .fullNative, .custom: return .whole
        case .p360, .p720, .p1080, .p1440, .p4k: return .widescreen
        }
    }

    public static let hostHint = "The host has to switch its display to this size for the picture to fill the screen. On Sunshine, set the display device resolution option to automatic or use a virtual display. If the host keeps its own size, the black bars end up inside the video."

    public func pictureSize(nativeSize: CGSize, safeAreaSize: CGSize?) -> CGSize {
        switch self {
        case .whole:
            return nativeSize
        case .fit:
            return safeAreaSize ?? nativeSize
        case .widescreen:
            let area = safeAreaSize ?? nativeSize
            let long = max(area.width, area.height)
            let short = min(area.width, area.height)
            let width = min(long, short * 16 / 9)
            return CGSize(width: width, height: width * 9 / 16)
        }
    }
}

public struct FrameRateOption: RawRepresentable, Codable, Hashable, Comparable, Identifiable, Sendable {
    public static let minFPS = 10
    public static let maxFPS = 500

    public static let fps30 = FrameRateOption(30)
    public static let fps40 = FrameRateOption(40)
    public static let fps48 = FrameRateOption(48)
    public static let fps60 = FrameRateOption(60)
    public static let fps90 = FrameRateOption(90)
    public static let fps120 = FrameRateOption(120)
    public static let fps144 = FrameRateOption(144)
    public static let fps165 = FrameRateOption(165)
    public static let fps240 = FrameRateOption(240)

    public static let commonPresets: [FrameRateOption] = [
        .fps30, .fps40, .fps48, .fps60, .fps90, .fps120, .fps144, .fps165, .fps240
    ]

    public let rawValue: Int

    public var id: Int { rawValue }

    public var title: String {
        "\(rawValue) fps"
    }

    public init(_ fps: Int) {
        self.rawValue = Self.clamped(fps)
    }

    public init(rawValue: Int) {
        self.rawValue = Self.clamped(rawValue)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let decoded = try container.decode(Int.self)
        self.rawValue = Self.clamped(decoded)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static func clamped(_ fps: Int) -> Int {
        min(max(fps, minFPS), maxFPS)
    }

    public static func < (lhs: FrameRateOption, rhs: FrameRateOption) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public static func supported(maxDisplayFPS: Int) -> [FrameRateOption] {
        let cap = clamped(max(60, maxDisplayFPS))
        var presets = commonPresets.filter { $0.rawValue <= cap }
        if maxDisplayFPS > 60 && !presets.contains(where: { $0.rawValue == cap }) {
            presets.append(FrameRateOption(cap))
            presets.sort()
        }
        return presets.isEmpty ? [.fps30, .fps60] : presets
    }
}

public enum VideoCodecPreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case h264
    case hevc
    case av1

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: return "Auto"
        case .h264: return "H.264"
        case .hevc: return "HEVC"
        case .av1: return "AV1"
        }
    }
}

public enum FramePacingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case lowestLatency
    case smoothest

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .lowestLatency: return "Lowest Latency"
        case .smoothest: return "Smoothest Video"
        }
    }
}

public enum VideoScalingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case fill
    case fit
    case stretch

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fill: return "Fill"
        case .fit: return "Fit"
        case .stretch: return "Stretch"
        }
    }
}

public enum StreamNetworkMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case localNetwork
    case remote

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .localNetwork: return "Local Network"
        case .remote: return "VPN or Remote"
        }
    }
}

public enum TouchInputMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case trackpad
    case direct
    case touch

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .trackpad: return "Trackpad"
        case .direct: return "Touchscreen"
        case .touch: return "Native Touch"
        }
    }

    public var nextMode: TouchInputMode {
        switch self {
        case .trackpad: return .direct
        case .direct: return .touch
        case .touch: return .trackpad
        }
    }
}

public enum OnScreenControlsLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case auto
    case simple
    case full

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: return "Off"
        case .auto: return "Auto"
        case .simple: return "Simple"
        case .full: return "Full"
        }
    }
}

public enum StreamRailMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case autoHide
    case always
    case off

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .autoHide: return "Auto-hide"
        case .always: return "Always"
        case .off: return "Off"
        }
    }
}

public enum BackgroundGracePeriod: Int, Codable, CaseIterable, Identifiable, Sendable {
    case off = 0
    case seconds30 = 30
    case seconds60 = 60
    case seconds120 = 120
    case seconds300 = 300

    public var id: Int { rawValue }

    public var duration: TimeInterval {
        TimeInterval(rawValue)
    }

    public var title: String {
        switch self {
        case .off: return "Off"
        case .seconds30: return "30 seconds"
        case .seconds60: return "60 seconds"
        case .seconds120: return "2 minutes"
        case .seconds300: return "5 minutes"
        }
    }
}

public enum AudioChannelConfiguration: String, Codable, CaseIterable, Identifiable, Sendable {
    case stereo
    case surround51
    case surround71

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .stereo: return "Stereo"
        case .surround51: return "5.1 Surround"
        case .surround71: return "7.1 Surround"
        }
    }

    public var channelCount: Int {
        switch self {
        case .stereo: return 2
        case .surround51: return 6
        case .surround71: return 8
        }
    }

    public var channelMask: Int32 {
        switch self {
        case .stereo: return 0x3
        case .surround51: return 0x3F
        case .surround71: return 0x63F
        }
    }

    public var moonlightAudioConfiguration: Int32 {
        (channelMask << 16) | (Int32(channelCount) << 8) | 0xCA
    }

    public var surroundAudioInfoParameter: Int32 {
        (channelMask << 16) | Int32(channelCount)
    }
}

public struct VideoProfile: Codable, Equatable, Sendable {
    public var resolution: ResolutionPreset
    public var shape: VideoShape
    public var customWidth: Int
    public var customHeight: Int
    public var fps: FrameRateOption
    public var bitrateKbps: Int
    public var hasManualBitrateOverride: Bool

    public init(
        resolution: ResolutionPreset,
        shape: VideoShape? = nil,
        customWidth: Int,
        customHeight: Int,
        fps: FrameRateOption,
        bitrateKbps: Int,
        hasManualBitrateOverride: Bool
    ) {
        self.shape = shape ?? VideoShape.legacy(resolution)
        self.resolution = resolution == .safeArea ? .fullNative : resolution
        self.customWidth = customWidth
        self.customHeight = customHeight
        self.fps = fps
        self.bitrateKbps = bitrateKbps
        self.hasManualBitrateOverride = hasManualBitrateOverride
    }

    private enum CodingKeys: String, CodingKey {
        case resolution, shape, customWidth, customHeight, fps, bitrateKbps, hasManualBitrateOverride
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            resolution: try c.decode(ResolutionPreset.self, forKey: .resolution),
            shape: try c.decodeIfPresent(VideoShape.self, forKey: .shape),
            customWidth: try c.decode(Int.self, forKey: .customWidth),
            customHeight: try c.decode(Int.self, forKey: .customHeight),
            fps: try c.decode(FrameRateOption.self, forKey: .fps),
            bitrateKbps: try c.decode(Int.self, forKey: .bitrateKbps),
            hasManualBitrateOverride: try c.decode(Bool.self, forKey: .hasManualBitrateOverride)
        )
    }

    public func dimensions(nativeSize: CGSize, safeAreaSize: CGSize?) -> (width: Int, height: Int) {
        resolution.dimensions(shape: shape, nativeSize: nativeSize, safeAreaSize: safeAreaSize, customWidth: customWidth, customHeight: customHeight)
    }

    public func resolvedBitrateKbps(width: Int, height: Int) -> Int {
        let kbps = hasManualBitrateOverride
            ? bitrateKbps
            : StreamSettings.defaultBitrateKbps(width: width, height: height, fps: fps.rawValue)
        return min(max(kbps, StreamSettings.minBitrateKbps), StreamSettings.maxBitrateKbps)
    }

    public mutating func applyBitrateSlider(stepIndex: Int, shownKbps: Int) {
        let index = max(0, min(StreamSettings.bitrateStepsKbps.count - 1, stepIndex))
        guard index != StreamSettings.bitrateStepIndex(for: shownKbps) else { return }
        bitrateKbps = StreamSettings.bitrateStepsKbps[index]
        hasManualBitrateOverride = true
    }

    public mutating func resetBitrateToAutomatic() {
        hasManualBitrateOverride = false
        bitrateKbps = StreamSettings.default.bitrateKbps
    }

    public mutating func clamp() {
        fps = FrameRateOption(fps.rawValue)
        bitrateKbps = min(max(bitrateKbps, StreamSettings.minBitrateKbps), StreamSettings.maxBitrateKbps)
        let aligned = ResolutionPreset.alignedDimensions(width: customWidth, height: customHeight)
        customWidth = aligned.width
        customHeight = aligned.height
    }
}

public struct StreamSettings: Codable, Equatable, Sendable {
    public var resolution: ResolutionPreset
    public var shape: VideoShape
    public var customWidth: Int
    public var customHeight: Int
    public var fps: FrameRateOption
    public var bitrateKbps: Int
    public var hasManualBitrateOverride: Bool
    public var innerVideo: VideoProfile
    public var codec: VideoCodecPreference
    public var enableHDR: Bool
    public var fullColorRange: Bool
    public var framePacing: FramePacingMode
    public var videoScaling: VideoScalingMode
    public var touchMode: TouchInputMode
    public var onScreenControls: OnScreenControlsLevel
    public var railMode: StreamRailMode
    public var multiController: Bool
    public var swapABXYButtons: Bool
    public var controllerBrowsing: Bool
    public var optimizeGameSettings: Bool
    public var playAudioOnPC: Bool
    public var audioChannels: AudioChannelConfiguration
    public var showStatsOverlay: Bool
    public var networkMode: StreamNetworkMode
    public var openStreamInNewWindow: Bool
    public var controlLayoutConfig: OnScreenControlsConfiguration
    public var iCloudSyncEnabled: Bool
    public var enablePictureInPicture: Bool
    public var backgroundGracePeriod: BackgroundGracePeriod
    public var duoPosePresets: DuoPosePresets

    public static let bitrateStepsKbps: [Int] = [
        500, 1_000, 1_500, 2_000, 2_500, 3_000, 4_000, 5_000,
        6_000, 7_000, 8_000, 9_000, 10_000, 12_000, 15_000, 18_000,
        20_000, 30_000, 40_000, 50_000, 60_000, 70_000, 80_000,
        100_000, 120_000, 150_000
    ]

    public static let minBitrateKbps = 500
    public static let maxBitrateKbps = 150_000

    public static var defaultVideoScaling: VideoScalingMode {
        #if os(macOS) || os(tvOS)
        .fit
        #else
        .fill
        #endif
    }

    public static let `default` = StreamSettings(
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
        videoScaling: defaultVideoScaling,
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
        openStreamInNewWindow: false,
        controlLayoutConfig: .default,
        iCloudSyncEnabled: true,
        enablePictureInPicture: true,
        backgroundGracePeriod: .seconds60,
        duoPosePresets: .empty
    )

    public init(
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
        openStreamInNewWindow: Bool = false,
        innerVideo: VideoProfile? = nil,
        controlLayoutConfig: OnScreenControlsConfiguration = .default,
        iCloudSyncEnabled: Bool = true,
        enablePictureInPicture: Bool = true,
        backgroundGracePeriod: BackgroundGracePeriod = .seconds60,
        duoPosePresets: DuoPosePresets = .empty,
        shape: VideoShape? = nil
    ) {
        self.shape = shape ?? VideoShape.legacy(resolution)
        self.resolution = resolution == .safeArea ? .fullNative : resolution
        self.customWidth = customWidth
        self.customHeight = customHeight
        self.fps = fps
        self.bitrateKbps = bitrateKbps
        self.hasManualBitrateOverride = hasManualBitrateOverride
        self.innerVideo = innerVideo ?? VideoProfile(
            resolution: resolution,
            shape: shape,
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
        self.openStreamInNewWindow = openStreamInNewWindow
        self.controlLayoutConfig = controlLayoutConfig
        self.iCloudSyncEnabled = iCloudSyncEnabled
        self.enablePictureInPicture = enablePictureInPicture
        self.backgroundGracePeriod = backgroundGracePeriod
        self.duoPosePresets = duoPosePresets
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let savedResolution = try c.decode(ResolutionPreset.self, forKey: .resolution)
        shape = try c.decodeIfPresent(VideoShape.self, forKey: .shape) ?? VideoShape.legacy(savedResolution)
        resolution = savedResolution == .safeArea ? .fullNative : savedResolution
        customWidth = try c.decode(Int.self, forKey: .customWidth)
        customHeight = try c.decode(Int.self, forKey: .customHeight)
        fps = try c.decode(FrameRateOption.self, forKey: .fps)
        bitrateKbps = try c.decode(Int.self, forKey: .bitrateKbps)
        hasManualBitrateOverride = try c.decodeIfPresent(Bool.self, forKey: .hasManualBitrateOverride) ?? false
        innerVideo = try c.decodeIfPresent(VideoProfile.self, forKey: .innerVideo) ?? VideoProfile(
            resolution: resolution,
            shape: shape,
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
        openStreamInNewWindow = try c.decodeIfPresent(Bool.self, forKey: .openStreamInNewWindow) ?? false
        controlLayoutConfig = try c.decodeIfPresent(OnScreenControlsConfiguration.self, forKey: .controlLayoutConfig) ?? .default
        iCloudSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .iCloudSyncEnabled) ?? true
        enablePictureInPicture = try c.decodeIfPresent(Bool.self, forKey: .enablePictureInPicture) ?? true
        backgroundGracePeriod = try c.decodeIfPresent(BackgroundGracePeriod.self, forKey: .backgroundGracePeriod) ?? .seconds60
        duoPosePresets = try c.decodeIfPresent(DuoPosePresets.self, forKey: .duoPosePresets) ?? .empty
    }

    public var bitrateMbps: Double {
        Double(bitrateKbps) / 1000.0
    }

    public var formattedBitrate: String {
        Self.formatBitrate(kbps: bitrateKbps)
    }

    public static func formatBitrate(kbps: Int) -> String {
        if kbps < 1000 || kbps % 1000 != 0 {
            return String(format: "%.1f Mbps", Double(kbps) / 1000.0)
        }
        return "\(kbps / 1000) Mbps"
    }

    public var video: VideoProfile {
        get {
            VideoProfile(
                resolution: resolution,
                shape: shape,
                customWidth: customWidth,
                customHeight: customHeight,
                fps: fps,
                bitrateKbps: bitrateKbps,
                hasManualBitrateOverride: hasManualBitrateOverride
            )
        }
        set {
            resolution = newValue.resolution
            shape = newValue.shape
            customWidth = newValue.customWidth
            customHeight = newValue.customHeight
            fps = newValue.fps
            bitrateKbps = newValue.bitrateKbps
            hasManualBitrateOverride = newValue.hasManualBitrateOverride
        }
    }

    public func dimensions(nativeSize: CGSize, safeAreaSize: CGSize?) -> (width: Int, height: Int) {
        video.dimensions(nativeSize: nativeSize, safeAreaSize: safeAreaSize)
    }

    public func applying(_ screen: StreamScreen) -> StreamSettings {
        var copy = self
        if screen == .inner { copy.video = innerVideo }
        return copy
    }

    public func resolvedBitrateKbps(width: Int, height: Int) -> Int {
        video.resolvedBitrateKbps(width: width, height: height)
    }

    public mutating func applyBitrateSlider(stepIndex: Int, shownKbps: Int) {
        video.applyBitrateSlider(stepIndex: stepIndex, shownKbps: shownKbps)
    }

    public mutating func resetBitrateToAutomatic() {
        video.resetBitrateToAutomatic()
    }

    public static func defaultBitrateKbps(width: Int, height: Int, fps: Int) -> Int {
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

    public static func bitrateMultiplier(forFPS fps: Int) -> Double {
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

    public static func nearestBitrateStep(for kbps: Int) -> Int {
        bitrateStepsKbps.min(by: { abs($0 - kbps) < abs($1 - kbps) }) ?? 20_000
    }

    public static func bitrateStepIndex(for kbps: Int) -> Int {
        for (index, step) in bitrateStepsKbps.enumerated() where kbps <= step {
            return index
        }
        return bitrateStepsKbps.count - 1
    }

    public mutating func clamp() {
        var primary = video
        primary.clamp()
        video = primary
        innerVideo.clamp()
        controlLayoutConfig.clamp()
    }
}

public final class SettingsStore: @unchecked Sendable {
    public static let settingsKey = "starlight.streamSettings.v2"
    public static let hostsKey = "starlight.hosts.v1"
    public static let hiddenAppsKey = "starlight.hiddenApps.v1"
    public static let cachedAppsKey = "starlight.cachedApps.v1"
    public static let scenesKey = "starlight.measuredScenes.v2"
    public static let localSyncStateKey = "starlight.sync.localState.v1"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func loadSettings() -> StreamSettings {
        guard let data = defaults.data(forKey: Self.settingsKey),
              var decoded = try? JSONDecoder().decode(StreamSettings.self, from: data) else {
            return .default
        }
        decoded.clamp()
        return decoded
    }

    public func saveSettings(_ settings: StreamSettings) {
        var clamped = settings
        clamped.clamp()
        if let data = try? JSONEncoder().encode(clamped) {
            defaults.set(data, forKey: Self.settingsKey)
        }
    }

    public func loadScenes() -> [StreamScreen: StreamSceneMetrics] {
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

    public func saveScenes(_ scenes: [StreamScreen: StreamSceneMetrics]) {
        var raw: [String: StreamSceneMetrics] = [:]
        for (screen, metrics) in scenes {
            raw[screen.rawValue] = metrics
        }
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: Self.scenesKey)
        }
    }

    public func loadHosts() -> [Host] {
        guard let data = defaults.data(forKey: Self.hostsKey),
              let decoded = try? JSONDecoder().decode([Host].self, from: data) else {
            return []
        }
        return decoded
    }

    public func saveHosts(_ hosts: [Host]) {
        if let data = try? JSONEncoder().encode(hosts) {
            defaults.set(data, forKey: Self.hostsKey)
        }
    }

    public func loadHiddenApps() -> [UUID: Set<Int>] {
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

    public func saveHiddenApps(_ hidden: [UUID: Set<Int>]) {
        var raw: [String: [Int]] = [:]
        for (uuid, ids) in hidden where !ids.isEmpty {
            raw[uuid.uuidString] = Array(ids).sorted()
        }
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: Self.hiddenAppsKey)
        }
    }

    public func loadCachedApps() -> [UUID: [StreamApp]] {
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

    public func saveCachedApps(_ appsByHostID: [UUID: [StreamApp]]) {
        var raw: [String: [StreamApp]] = [:]
        for (uuid, apps) in appsByHostID where !apps.isEmpty {
            raw[uuid.uuidString] = apps
        }
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: Self.cachedAppsKey)
        }
    }

    public func loadLocalSyncState() -> LocalCloudSyncState {
        guard let data = defaults.data(forKey: Self.localSyncStateKey),
              let decoded = try? JSONDecoder().decode(LocalCloudSyncState.self, from: data) else {
            return LocalCloudSyncState()
        }
        return decoded
    }

    public func saveLocalSyncState(_ state: LocalCloudSyncState) {
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: Self.localSyncStateKey)
        }
    }
}
