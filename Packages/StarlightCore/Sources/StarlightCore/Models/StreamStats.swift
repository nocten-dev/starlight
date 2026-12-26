import Foundation

public struct StreamStats: Equatable, Sendable {
    public var width: Int = 0
    public var height: Int = 0
    public var codecName: String = ""
    public var receivedFPS: Double = 0
    public var renderedFPS: Double = 0
    public var decodeLatencyMs: Double = 0
    public var networkRTTMs: Int = 0
    public var droppedFrames: Int = 0
    public var totalFrames: Int = 0
    public var idrRequests: Int = 0
    public var isHDRActive: Bool = false
    public var audioActive: Bool = true
    public var isSlowConnection: Bool = false

    public init(
        width: Int = 0,
        height: Int = 0,
        codecName: String = "",
        receivedFPS: Double = 0,
        renderedFPS: Double = 0,
        decodeLatencyMs: Double = 0,
        networkRTTMs: Int = 0,
        droppedFrames: Int = 0,
        totalFrames: Int = 0,
        idrRequests: Int = 0,
        isHDRActive: Bool = false,
        audioActive: Bool = true,
        isSlowConnection: Bool = false
    ) {
        self.width = width
        self.height = height
        self.codecName = codecName
        self.receivedFPS = receivedFPS
        self.renderedFPS = renderedFPS
        self.decodeLatencyMs = decodeLatencyMs
        self.networkRTTMs = networkRTTMs
        self.droppedFrames = droppedFrames
        self.totalFrames = totalFrames
        self.idrRequests = idrRequests
        self.isHDRActive = isHDRActive
        self.audioActive = audioActive
        self.isSlowConnection = isSlowConnection
    }

    public var droppedPercent: Double {
        guard totalFrames > 0 else { return 0 }
        return (Double(droppedFrames) / Double(totalFrames)) * 100.0
    }
}

public enum MoonlightLogParser {
    public static func isIdrRequestSent(_ message: String) -> Bool {
        message.trimmingCharacters(in: .whitespacesAndNewlines) == "IDR frame request sent"
    }
}
