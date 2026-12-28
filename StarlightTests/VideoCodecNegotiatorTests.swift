import XCTest
@testable import Starlight

final class VideoCodecNegotiatorTests: XCTestCase {
    private let fullHardwareHDR = HardwareVideoCapabilities(
        supportsHardwareHEVC: true,
        supportsHardwareAV1: true,
        supportsHDRDisplay: true
    )

    private let hevcOnlySDR = HardwareVideoCapabilities(
        supportsHardwareHEVC: true,
        supportsHardwareAV1: false,
        supportsHDRDisplay: false
    )

    func testAutoCodecWithHDROnRequestsHEVCAndAV1Main10() {
        var settings = StreamSettings.default
        settings.codec = .auto
        settings.enableHDR = true

        let req = VideoCodecNegotiator.negotiate(settings: settings, capabilities: fullHardwareHDR)
        XCTAssertTrue(req.hdrRequested)
        XCTAssertEqual(req.colorSpace, Int32(COLORSPACE_REC_2020))
        XCTAssertNotEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_H264), 0)
        XCTAssertNotEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_H265), 0)
        XCTAssertNotEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_H265_MAIN10), 0)
        XCTAssertNotEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_AV1_MAIN8), 0)
        XCTAssertNotEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_AV1_MAIN10), 0)
    }

    func testAutoCodecWithHDROffDoesNotRequest10BitFormats() {
        var settings = StreamSettings.default
        settings.codec = .auto
        settings.enableHDR = false

        let req = VideoCodecNegotiator.negotiate(settings: settings, capabilities: fullHardwareHDR)
        XCTAssertFalse(req.hdrRequested)
        XCTAssertEqual(req.colorSpace, Int32(COLORSPACE_REC_709))
        XCTAssertNotEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_H264), 0)
        XCTAssertNotEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_H265), 0)
        XCTAssertNotEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_AV1_MAIN8), 0)
        XCTAssertEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_H265_MAIN10), 0)
        XCTAssertEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_AV1_MAIN10), 0)
    }

    func testH264SettingForcesH264AndCleanSDRFallbackEvenWithHDROn() {
        var settings = StreamSettings.default
        settings.codec = .h264
        settings.enableHDR = true

        let req = VideoCodecNegotiator.negotiate(settings: settings, capabilities: fullHardwareHDR)
        XCTAssertFalse(req.hdrRequested)
        XCTAssertEqual(req.colorSpace, Int32(COLORSPACE_REC_709))
        XCTAssertEqual(req.supportedVideoFormats, Int32(VIDEO_FORMAT_H264))
    }

    func testHEVCWithHDRRequestsHEVCAndMain10WithoutAV1() {
        var settings = StreamSettings.default
        settings.codec = .hevc
        settings.enableHDR = true

        let req = VideoCodecNegotiator.negotiate(settings: settings, capabilities: fullHardwareHDR)
        XCTAssertTrue(req.hdrRequested)
        XCTAssertEqual(req.colorSpace, Int32(COLORSPACE_REC_2020))
        XCTAssertEqual(
            req.supportedVideoFormats,
            Int32(VIDEO_FORMAT_H265 | VIDEO_FORMAT_H265_MAIN10)
        )
    }

    func testHDRFallsBackToSDRCleanlyWhenDisplayDoesNotSupportEDR() {
        var settings = StreamSettings.default
        settings.codec = .auto
        settings.enableHDR = true

        let req = VideoCodecNegotiator.negotiate(settings: settings, capabilities: hevcOnlySDR)
        XCTAssertFalse(req.hdrRequested)
        XCTAssertEqual(req.colorSpace, Int32(COLORSPACE_REC_709))
        XCTAssertEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_H265_MAIN10), 0)
        XCTAssertEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_AV1_MAIN10), 0)
        XCTAssertEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_AV1_MAIN8), 0)
        XCTAssertNotEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_H265), 0)
    }

    func testAV1PreferenceIncludesAV1Main10WithHEVCAndH264Fallbacks() {
        var settings = StreamSettings.default
        settings.codec = .av1
        settings.enableHDR = true

        let req = VideoCodecNegotiator.negotiate(settings: settings, capabilities: fullHardwareHDR)
        XCTAssertTrue(req.hdrRequested)
        XCTAssertNotEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_AV1_MAIN10), 0)
        XCTAssertNotEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_H265_MAIN10), 0)
        XCTAssertNotEqual(req.supportedVideoFormats & Int32(VIDEO_FORMAT_H264), 0)
    }

    func testFullColorRangeNegotiatesLimitedByDefaultAndFullWhenEnabledForSDRAndHDR() {
        var sdrDefault = StreamSettings.default
        sdrDefault.enableHDR = false
        let sdrLimited = VideoCodecNegotiator.negotiate(settings: sdrDefault, capabilities: fullHardwareHDR)
        XCTAssertEqual(sdrLimited.colorRange, Int32(COLOR_RANGE_LIMITED))
        XCTAssertEqual(sdrLimited.colorSpace, Int32(COLORSPACE_REC_709))

        sdrDefault.fullColorRange = true
        let sdrFull = VideoCodecNegotiator.negotiate(settings: sdrDefault, capabilities: fullHardwareHDR)
        XCTAssertEqual(sdrFull.colorRange, Int32(COLOR_RANGE_FULL))
        XCTAssertEqual(sdrFull.colorSpace, Int32(COLORSPACE_REC_709))

        var hdrSettings = StreamSettings.default
        hdrSettings.enableHDR = true
        hdrSettings.fullColorRange = false
        let hdrLimited = VideoCodecNegotiator.negotiate(settings: hdrSettings, capabilities: fullHardwareHDR)
        XCTAssertEqual(hdrLimited.colorRange, Int32(COLOR_RANGE_LIMITED))
        XCTAssertEqual(hdrLimited.colorSpace, Int32(COLORSPACE_REC_2020))

        hdrSettings.fullColorRange = true
        let hdrFull = VideoCodecNegotiator.negotiate(settings: hdrSettings, capabilities: fullHardwareHDR)
        XCTAssertEqual(hdrFull.colorRange, Int32(COLOR_RANGE_FULL))
        XCTAssertEqual(hdrFull.colorSpace, Int32(COLORSPACE_REC_2020))
    }

    func testHDRMetadataPackingMatchesSMPTE2086GBROrder() throws {
        var meta = SS_HDR_METADATA()
        starlight_make_hdr_metadata(
            34000, 16000, // R
            13250, 34500, // G
            7500, 3000,   // B
            15635, 16450, // White point
            1000, 50,     // max 1000 nits, min 0.005 nits
            1000, 400,    // maxCLL, maxFALL
            &meta
        )

        let mdcv = try XCTUnwrap(HDRMetadataPacker.masteringDisplayColorVolume(from: meta))
        XCTAssertEqual(mdcv.count, 24)
        // First 2 bytes must be G.x (13250 = 0x33C2) in big-endian
        XCTAssertEqual(mdcv[0], 0x33)
        XCTAssertEqual(mdcv[1], 0xC2)
        // Bytes 16..19 = max luminance 10_000_000 = 0x00989680
        XCTAssertEqual(Array(mdcv[16..<20]), [0x00, 0x98, 0x96, 0x80])
        // Bytes 20..23 = min luminance 50 = 0x00000032
        XCTAssertEqual(Array(mdcv[20..<24]), [0x00, 0x00, 0x00, 0x32])

        let cll = try XCTUnwrap(HDRMetadataPacker.contentLightLevelInfo(from: meta))
        XCTAssertEqual(Array(cll), [0x03, 0xE8, 0x01, 0x90])
    }

    func testAV1SequenceHeaderParserAndAV1CBox() throws {
        // Minimal valid reduced_still_picture AV1 Sequence Header OBU (profile 0, level 8, 10-bit BT.2020 PQ):
        // OBU header: type=1 (seq header), has_size=1 -> 0x0A
        // Payload bits:
        // seq_profile(3)=000, still_picture(1)=1, reduced_still_picture(1)=1, seq_level_idx_0(5)=01000 (8)
        // frame_width_bits_minus_1(4)=0011 (4 bits), frame_height_bits_minus_1(4)=0011 (4 bits)
        // max_frame_width_minus_1(4)=1111, max_frame_height_minus_1(4)=1111
        // use_128x128_sb(1)=0, filter_intra(1)=0, intra_edge_filter(1)=0
        // enable_superres(1)=0, cdef(1)=1, restoration(1)=0
        // high_bitdepth(1)=1, mono_chrome(1)=0, color_description_present(1)=1
        // color_primaries(8)=9 (BT.2020), transfer_characteristics(8)=16 (PQ), matrix_coefficients(8)=9 (BT.2020)
        // color_range(1)=0 (limited), chroma_sample_position(2)=00, trailing pad
        let payloadBits =
            "000" + "1" + "1" + "01000" +
            "0011" + "0011" +
            "1111" + "1111" +
            "000" +
            "010" +
            "1" + "0" + "1" +
            "00001001" + "00010000" + "00001001" +
            "0" + "00" + "1000" // trailing bit + padding to byte boundary

        var payloadBytes: [UInt8] = []
        var idx = payloadBits.startIndex
        while idx < payloadBits.endIndex {
            let next = payloadBits.index(idx, offsetBy: 8, limitedBy: payloadBits.endIndex) ?? payloadBits.endIndex
            var chunk = String(payloadBits[idx..<next])
            while chunk.count < 8 { chunk.append("0") }
            payloadBytes.append(UInt8(chunk, radix: 2)!)
            idx = next
        }

        var obu = Data([0x0A, UInt8(payloadBytes.count)])
        obu.append(contentsOf: payloadBytes)

        let info = try XCTUnwrap(AV1BitstreamParser.parseSequenceHeader(from: obu))
        XCTAssertEqual(info.seqProfile, 0)
        XCTAssertEqual(info.seqLevelIdx0, 8)
        XCTAssertTrue(info.highBitdepth)
        XCTAssertEqual(info.bitDepth, 10)
        XCTAssertEqual(info.colorPrimaries, 9)
        XCTAssertEqual(info.transferCharacteristics, 16)
        XCTAssertEqual(info.matrixCoefficients, 9)

        let av1c = info.makeAV1CBox()
        XCTAssertEqual(av1c.count, 4 + obu.count)
        XCTAssertEqual(av1c[0], 0x81)
        XCTAssertEqual(av1c[1], 0x08) // profile 0, level 8
        XCTAssertEqual(av1c[2] & 0x40, 0x40) // high_bitdepth set
    }

    func testWakeOnLANMagicPacketAndOpusHeadCookies() throws {
        let packet = try XCTUnwrap(WakeOnLAN.magicPacket(macAddress: "AA:BB:CC:DD:EE:FF"))
        XCTAssertEqual(packet.count, 102)
        XCTAssertEqual(Array(packet.prefix(6)), [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
        XCTAssertEqual(Array(packet[6..<12]), [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
        XCTAssertNil(WakeOnLAN.magicPacket(macAddress: "not-a-mac"))

        let stereoCookie = AudioStreamParameters(channelCount: 2).makeOpusHeadCookie()
        XCTAssertEqual(stereoCookie.count, 19)
        XCTAssertEqual(String(data: stereoCookie.prefix(8), encoding: .utf8), "OpusHead")
        XCTAssertEqual(stereoCookie[18], 0) // mapping family 0

        let surround51 = AudioStreamParameters(
            channelCount: 6,
            streams: 4,
            coupledStreams: 2,
            channelMapping: [0, 4, 1, 2, 3, 5]
        ).makeOpusHeadCookie()
        XCTAssertEqual(surround51.count, 27)
        XCTAssertEqual(surround51[18], 1) // mapping family 1
        XCTAssertEqual(surround51[19], 4) // streams
        XCTAssertEqual(surround51[20], 2) // coupledStreams

        XCTAssertEqual(NetworkTestResult.interpret(resultFlags: 0).outcome, .allPortsOpen)
        XCTAssertEqual(
            NetworkTestResult.interpret(resultFlags: UInt32(bitPattern: Int32(bitPattern: ML_TEST_RESULT_INCONCLUSIVE))).outcome,
            .inconclusive
        )
        let blocked = NetworkTestResult.interpret(resultFlags: UInt32(ML_PORT_FLAG_UDP_47998))
        if case let .portsBlocked(list) = blocked.outcome {
            XCTAssertTrue(list.contains("47998"))
        } else {
            XCTFail("Expected portsBlocked outcome")
        }
    }
}
