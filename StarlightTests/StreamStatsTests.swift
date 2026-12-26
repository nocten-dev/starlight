import XCTest
@testable import Starlight

final class StreamStatsTests: XCTestCase {
    func testBitrateFromAMegabitOfBytesInOneSecond() {
        let window = RTPWindow(
            from: RTPCounters(videoBytes: 1_000),
            to: RTPCounters(videoBytes: 1_000 + 125_000),
            seconds: 1
        )
        XCTAssertEqual(window.bitrateKbps, 1_000)
    }

    func testBitrateUsesTheRealElapsedTime() {
        let window = RTPWindow(
            from: RTPCounters(videoBytes: 0),
            to: RTPCounters(videoBytes: 1_250_000),
            seconds: 0.5
        )
        XCTAssertEqual(window.bitrateKbps, 20_000)
    }

    func testByteCounterWrapsAtThirtyTwoBits() {
        let window = RTPWindow(
            from: RTPCounters(videoBytes: UInt32.max - 9_999),
            to: RTPCounters(videoBytes: 115_000),
            seconds: 1
        )
        XCTAssertEqual(window.bitrateKbps, 1_000)
    }

    func testAZeroLengthWindowReportsNothing() {
        let window = RTPWindow(from: RTPCounters(), to: RTPCounters(videoBytes: 5_000), seconds: 0)
        XCTAssertEqual(window, RTPWindow())
    }

    func testAudioLossIsFailedBlocksOverAllBlocks() {
        let window = RTPWindow(
            from: RTPCounters(audioPackets: 100, audioFecFailed: 2),
            to: RTPCounters(audioPackets: 100 + 4 * 9, audioFecFailed: 3),
            seconds: 1
        )
        XCTAssertEqual(window.audioLossPercent, 10, accuracy: 0.001)
    }

    func testNoAudioTrafficIsNotLoss() {
        let window = RTPWindow(from: RTPCounters(audioPackets: 40), to: RTPCounters(audioPackets: 40), seconds: 1)
        XCTAssertEqual(window.audioLossPercent, 0)
    }

    func testAudioRecoveredAndOutOfSequenceAreCountedPerWindow() {
        let window = RTPWindow(
            from: RTPCounters(audioFecRecovered: 7, audioOutOfSequence: 3),
            to: RTPCounters(audioFecRecovered: 10, audioOutOfSequence: 4),
            seconds: 1
        )
        XCTAssertEqual(window.audioRecoveredPackets, 3)
        XCTAssertEqual(window.audioOutOfSequencePackets, 1)
    }

    func testHostLatencyAveragesTenthsOfAMillisecondAndSkipsZeros() {
        var window = HostLatencyWindow()
        XCTAssertNil(window.averageMs)
        window.add(tenthsOfMs: 0)
        XCTAssertNil(window.averageMs)
        window.add(tenthsOfMs: 30)
        window.add(tenthsOfMs: 0)
        window.add(tenthsOfMs: 50)
        XCTAssertEqual(try XCTUnwrap(window.averageMs), 4.0, accuracy: 0.0001)
        window.reset()
        XCTAssertNil(window.averageMs)
    }

    func testBitrateText() {
        XCTAssertEqual(StreamStats.formatBitrate(kbps: 0), "— Mbps")
        XCTAssertEqual(StreamStats.formatBitrate(kbps: 8_460), "8.5 Mbps")
        XCTAssertEqual(StreamStats.formatBitrate(kbps: 80_000), "80 Mbps")
    }

    func testOverlayLinesBeforeAnyStatsArrive() {
        XCTAssertEqual(StreamStats().overlayLines, [
            "— · Video · — fps · decode — ms",
            "— Mbps · host — · RTT — · 0 IDR",
            "audio loss 0.0% · 0 recovered · 0 out of order"
        ])
    }

    func testOverlayLinesWithEveryFigure() {
        var stats = StreamStats()
        stats.width = 2560
        stats.height = 1440
        stats.codecName = "HEVC"
        stats.renderedFPS = 119.6
        stats.decodeLatencyMs = 2.34
        stats.droppedFrames = 5
        stats.totalFrames = 1000
        stats.idrRequests = 4
        stats.hostLatencyMs = 3.25
        stats.networkRTTMs = 8
        stats.networkRTTVarianceMs = 2
        stats.bitrateKbps = 45_200
        stats.audioLossPercent = 1.25
        stats.audioRecoveredPackets = 3
        stats.audioOutOfSequencePackets = 1
        XCTAssertEqual(stats.overlayLines, [
            "2560×1440 · HEVC · 120 fps · decode 2.3 ms · 5 dropped (0.5%)",
            "45 Mbps · host 3.2 ms · RTT 8 ± 2 ms · 4 IDR",
            "audio loss 1.2% · 3 recovered · 1 out of order"
        ])
    }

    func testMoonlightLogParserMatchesOnlyIdrRequestSent() {
        XCTAssertTrue(MoonlightLogParser.isIdrRequestSent("IDR frame request sent\n"))
        XCTAssertTrue(MoonlightLogParser.isIdrRequestSent("IDR frame request sent"))
        XCTAssertFalse(MoonlightLogParser.isIdrRequestSent("Request IDR Frame: Transaction failed: 5\n"))
        XCTAssertFalse(MoonlightLogParser.isIdrRequestSent("Invalidate reference frame request sent (1 to 3)\n"))
        XCTAssertFalse(MoonlightLogParser.isIdrRequestSent("Requesting IDR frame on behalf of DR\n"))
    }
}
