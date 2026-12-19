import Foundation

struct StreamStats: Equatable, Sendable {
    var width: Int = 0
    var height: Int = 0
    var codecName: String = ""
    var receivedFPS: Double = 0
    var renderedFPS: Double = 0
    var decodeLatencyMs: Double = 0
    var networkRTTMs: Int = 0
    var droppedFrames: Int = 0
    var totalFrames: Int = 0
    var isHDRActive: Bool = false
    var audioActive: Bool = true
    var isSlowConnection: Bool = false

    var droppedPercent: Double {
        guard totalFrames > 0 else { return 0 }
        return (Double(droppedFrames) / Double(totalFrames)) * 100.0
    }
}
