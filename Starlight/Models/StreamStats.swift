import Foundation

struct StreamStats: Equatable, Sendable {
    var width: Int = 0
    var height: Int = 0
    var codecName: String = ""
    var receivedFPS: Double = 0
    var renderedFPS: Double = 0
    var decodeLatencyMs: Double = 0
    var hostLatencyMs: Double = 0
    var networkRTTMs: Int = 0
    var networkRTTVarianceMs: Int = 0
    var bitrateKbps: Int = 0
    var audioLossPercent: Double = 0
    var audioRecoveredPackets: Int = 0
    var audioOutOfSequencePackets: Int = 0
    var droppedFrames: Int = 0
    var totalFrames: Int = 0
    var idrRequests: Int = 0
    var isHDRActive: Bool = false
    var audioActive: Bool = true
    var isSlowConnection: Bool = false

    var droppedPercent: Double {
        guard totalFrames > 0 else { return 0 }
        return (Double(droppedFrames) / Double(totalFrames)) * 100.0
    }
}

/// The counters moonlight-common-c keeps for the RTP streams, copied out in one go.
/// The byte counts wrap at 32 bits, so every difference is taken with wrapping math.
/// The video queue only fills in packets, FEC packets, invalid FEC packets and bytes, so no
/// video loss or out-of-sequence figure exists to read; the audio queue fills in all of them.
struct RTPCounters: Equatable, Sendable {
    var videoBytes: UInt32 = 0
    var audioPackets: UInt32 = 0
    var audioFecRecovered: UInt32 = 0
    var audioFecFailed: UInt32 = 0
    var audioOutOfSequence: UInt32 = 0
}

/// What changed between two samples of `RTPCounters`.
struct RTPWindow: Equatable, Sendable {
    /// Audio goes out in blocks of this many data packets (`RTPA_DATA_SHARDS`).
    static let audioBlockPackets: UInt32 = 4

    var bitrateKbps: Int = 0
    var audioLossPercent: Double = 0
    var audioRecoveredPackets: Int = 0
    var audioOutOfSequencePackets: Int = 0

    init() {}

    init(from previous: RTPCounters, to current: RTPCounters, seconds: Double) {
        guard seconds > 0 else { return }
        let bytes = Double(current.videoBytes &- previous.videoBytes)
        bitrateKbps = Int((bytes * 8 / 1000 / seconds).rounded())

        let audioPackets = current.audioPackets &- previous.audioPackets
        let failedBlocks = current.audioFecFailed &- previous.audioFecFailed
        let deliveredBlocks = audioPackets / Self.audioBlockPackets
        let totalBlocks = Double(failedBlocks) + Double(deliveredBlocks)
        audioLossPercent = totalBlocks > 0 ? Double(failedBlocks) / totalBlocks * 100 : 0
        audioRecoveredPackets = Int(current.audioFecRecovered &- previous.audioFecRecovered)
        audioOutOfSequencePackets = Int(current.audioOutOfSequence &- previous.audioOutOfSequence)
    }
}

/// Averages the host's per-frame processing time over one stats window. The host reports it
/// in tenths of a millisecond and sends zero when it has nothing to say (a repeated frame).
struct HostLatencyWindow: Equatable, Sendable {
    private(set) var tenthsSum: UInt64 = 0
    private(set) var frames = 0

    mutating func add(tenthsOfMs: UInt16) {
        guard tenthsOfMs > 0 else { return }
        tenthsSum += UInt64(tenthsOfMs)
        frames += 1
    }

    var averageMs: Double? {
        guard frames > 0 else { return nil }
        return Double(tenthsSum) / Double(frames) / 10.0
    }

    mutating func reset() {
        self = HostLatencyWindow()
    }
}

extension StreamStats {
    static func formatBitrate(kbps: Int) -> String {
        guard kbps > 0 else { return "— Mbps" }
        if kbps >= 10_000 { return String(format: "%.0f Mbps", Double(kbps) / 1000) }
        return String(format: "%.1f Mbps", Double(kbps) / 1000)
    }

    /// Lines for the overlay. The first is the picture, the second the network, the third the audio.
    var overlayLines: [String] {
        let res = width > 0 ? "\(width)×\(height)" : "—"
        let codec = codecName.isEmpty ? "Video" : codecName
        let fps = renderedFPS > 0 ? String(format: "%.0f fps", renderedFPS) : "— fps"
        let decode = decodeLatencyMs > 0 ? String(format: "%.1f ms", decodeLatencyMs) : "— ms"
        let dropped = droppedFrames > 0 ? String(format: " · %d dropped (%.1f%%)", droppedFrames, droppedPercent) : ""
        let picture = "\(res) · \(codec) · \(fps) · decode \(decode)\(dropped)"

        let host = hostLatencyMs > 0 ? String(format: "%.1f ms", hostLatencyMs) : "—"
        let rtt: String
        if networkRTTMs > 0 {
            rtt = "\(networkRTTMs) ± \(networkRTTVarianceMs) ms"
        } else {
            rtt = "—"
        }
        let network = "\(Self.formatBitrate(kbps: bitrateKbps)) · host \(host) · RTT \(rtt) · \(idrRequests) IDR"

        let audio = String(
            format: "audio loss %.1f%% · %d recovered · %d out of order",
            audioLossPercent, audioRecoveredPackets, audioOutOfSequencePackets
        )
        return [picture, network, audio]
    }
}

enum MoonlightLogParser {
    static func isIdrRequestSent(_ message: String) -> Bool {
        message.trimmingCharacters(in: .whitespacesAndNewlines) == "IDR frame request sent"
    }
}
