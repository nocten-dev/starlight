import Foundation

public struct StreamStats: Equatable, Sendable {
    public var width: Int = 0
    public var height: Int = 0
    public var codecName: String = ""
    public var receivedFPS: Double = 0
    public var renderedFPS: Double = 0
    public var decodeLatencyMs: Double = 0
    public var hostLatencyMs: Double = 0
    public var networkRTTMs: Int = 0
    public var networkRTTVarianceMs: Int = 0
    public var bitrateKbps: Int = 0
    public var audioLossPercent: Double = 0
    public var audioRecoveredPackets: Int = 0
    public var audioOutOfSequencePackets: Int = 0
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
        hostLatencyMs: Double = 0,
        networkRTTMs: Int = 0,
        networkRTTVarianceMs: Int = 0,
        bitrateKbps: Int = 0,
        audioLossPercent: Double = 0,
        audioRecoveredPackets: Int = 0,
        audioOutOfSequencePackets: Int = 0,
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
        self.hostLatencyMs = hostLatencyMs
        self.networkRTTMs = networkRTTMs
        self.networkRTTVarianceMs = networkRTTVarianceMs
        self.bitrateKbps = bitrateKbps
        self.audioLossPercent = audioLossPercent
        self.audioRecoveredPackets = audioRecoveredPackets
        self.audioOutOfSequencePackets = audioOutOfSequencePackets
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

/// The counters moonlight-common-c keeps for the RTP streams, copied out in one go.
/// The byte counts wrap at 32 bits, so every difference is taken with wrapping math.
/// The video queue only fills in packets, FEC packets, invalid FEC packets and bytes, so no
/// video loss or out-of-sequence figure exists to read; the audio queue fills in all of them.
public struct RTPCounters: Equatable, Sendable {
    public var videoBytes: UInt32 = 0
    public var audioPackets: UInt32 = 0
    public var audioFecRecovered: UInt32 = 0
    public var audioFecFailed: UInt32 = 0
    public var audioOutOfSequence: UInt32 = 0

    public init(
        videoBytes: UInt32 = 0,
        audioPackets: UInt32 = 0,
        audioFecRecovered: UInt32 = 0,
        audioFecFailed: UInt32 = 0,
        audioOutOfSequence: UInt32 = 0
    ) {
        self.videoBytes = videoBytes
        self.audioPackets = audioPackets
        self.audioFecRecovered = audioFecRecovered
        self.audioFecFailed = audioFecFailed
        self.audioOutOfSequence = audioOutOfSequence
    }

}

/// What changed between two samples of `RTPCounters`.
public struct RTPWindow: Equatable, Sendable {
    /// Audio goes out in blocks of this many data packets (`RTPA_DATA_SHARDS`).
    public static let audioBlockPackets: UInt32 = 4

    public var bitrateKbps: Int = 0
    public var audioLossPercent: Double = 0
    public var audioRecoveredPackets: Int = 0
    public var audioOutOfSequencePackets: Int = 0

    public init() {}

    public init(from previous: RTPCounters, to current: RTPCounters, seconds: Double) {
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
public struct HostLatencyWindow: Equatable, Sendable {
    public private(set) var tenthsSum: UInt64 = 0
    public private(set) var frames = 0

    public init() {}

    public mutating func add(tenthsOfMs: UInt16) {
        guard tenthsOfMs > 0 else { return }
        tenthsSum += UInt64(tenthsOfMs)
        frames += 1
    }

    public var averageMs: Double? {
        guard frames > 0 else { return nil }
        return Double(tenthsSum) / Double(frames) / 10.0
    }

    public mutating func reset() {
        self = HostLatencyWindow()
    }
}

extension StreamStats {
    public static func formatBitrate(kbps: Int) -> String {
        guard kbps > 0 else { return "— Mbps" }
        if kbps >= 10_000 { return String(format: "%.0f Mbps", Double(kbps) / 1000) }
        return String(format: "%.1f Mbps", Double(kbps) / 1000)
    }

    /// Lines for the overlay. The first is the picture, the second the network, the third the audio.
    public var overlayLines: [String] {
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

public enum MoonlightLogParser {
    public static func isIdrRequestSent(_ message: String) -> Bool {
        message.trimmingCharacters(in: .whitespacesAndNewlines) == "IDR frame request sent"
    }
}
