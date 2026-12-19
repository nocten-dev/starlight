import Foundation

struct StreamStats: Equatable, Sendable {
    var width: Int = 0
    var height: Int = 0
    var codecName: String = ""
    var receivedFPS: Double = 0
    var renderedFPS: Double = 0
    var decodeLatencyMs: Double = 0
    var networkRTTMs: Int = 0
    var packetLossPercent: Double = 0
    var audioActive: Bool = true
}
