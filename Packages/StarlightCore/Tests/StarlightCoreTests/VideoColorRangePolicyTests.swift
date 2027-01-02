import CoreMedia
import CoreVideo
import XCTest
@testable import StarlightCore

final class VideoColorRangePolicyTests: XCTestCase {
    func testFullColorRangeSettingDefaultsOffAndDecodesLegacyPayload() throws {
        XCTAssertFalse(StreamSettings.default.fullColorRange)

        var updated = StreamSettings.default
        updated.fullColorRange = true
        let encoded = try JSONEncoder().encode(updated)
        let roundTripped = try JSONDecoder().decode(StreamSettings.self, from: encoded)
        XCTAssertTrue(roundTripped.fullColorRange)

        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        raw.removeValue(forKey: "fullColorRange")
        let legacyData = try JSONSerialization.data(withJSONObject: raw)
        let legacyDecoded = try JSONDecoder().decode(StreamSettings.self, from: legacyData)
        XCTAssertFalse(legacyDecoded.fullColorRange)
    }

    func testNegotiatorPassesFullColorRangeIndependentlyOfHDR() {
        let caps = HardwareVideoCapabilities(
            supportsHardwareHEVC: true,
            supportsHardwareAV1: true,
            supportsHDRDisplay: true
        )

        var sdrFull = StreamSettings.default
        sdrFull.enableHDR = false
        sdrFull.fullColorRange = true
        let sdrReq = VideoCodecNegotiator.negotiate(settings: sdrFull, capabilities: caps)
        XCTAssertEqual(sdrReq.colorSpace, Int32(COLORSPACE_REC_709))
        XCTAssertEqual(sdrReq.colorRange, Int32(COLOR_RANGE_FULL))

        var hdrFull = StreamSettings.default
        hdrFull.enableHDR = true
        hdrFull.fullColorRange = true
        let hdrReq = VideoCodecNegotiator.negotiate(settings: hdrFull, capabilities: caps)
        XCTAssertEqual(hdrReq.colorSpace, Int32(COLORSPACE_REC_2020))
        XCTAssertEqual(hdrReq.colorRange, Int32(COLOR_RANGE_FULL))

        var hdrLimited = StreamSettings.default
        hdrLimited.enableHDR = true
        hdrLimited.fullColorRange = false
        let hdrLimitedReq = VideoCodecNegotiator.negotiate(settings: hdrLimited, capabilities: caps)
        XCTAssertEqual(hdrLimitedReq.colorRange, Int32(COLOR_RANGE_LIMITED))
    }

    func testEffectiveFullRangePrefersBitstreamMetadataOverRequested() {
        XCTAssertTrue(VideoColorRangePolicy.effectiveFullRange(bitstreamFullRange: true, requestedFullRange: false))
        XCTAssertFalse(VideoColorRangePolicy.effectiveFullRange(bitstreamFullRange: false, requestedFullRange: true))
        XCTAssertTrue(VideoColorRangePolicy.effectiveFullRange(bitstreamFullRange: nil, requestedFullRange: true))
        XCTAssertFalse(VideoColorRangePolicy.effectiveFullRange(bitstreamFullRange: nil, requestedFullRange: false))
    }

    func testPixelFormatCoversAllFourBitDepthAndRangeCombinations() {
        XCTAssertEqual(
            VideoColorRangePolicy.pixelFormat(is10Bit: false, isFullRange: false),
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        )
        XCTAssertEqual(
            VideoColorRangePolicy.pixelFormat(is10Bit: false, isFullRange: true),
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        )
        XCTAssertEqual(
            VideoColorRangePolicy.pixelFormat(is10Bit: true, isFullRange: false),
            kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        )
        XCTAssertEqual(
            VideoColorRangePolicy.pixelFormat(is10Bit: true, isFullRange: true),
            kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
        )
    }

    func testColorProfileAndFormatDescriptionFullRangeRoundTrip() throws {
        XCTAssertEqual(VideoColorRangePolicy.colorProfile(isHDR: false), .sdrRec709)
        XCTAssertEqual(VideoColorRangePolicy.colorProfile(isHDR: true), .hdrRec2020PQ)

        var fullDesc: CMVideoFormatDescription?
        XCTAssertEqual(
            CMVideoFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                codecType: kCMVideoCodecType_HEVC,
                width: 1920,
                height: 1080,
                extensions: [kCMFormatDescriptionExtension_FullRangeVideo: true] as CFDictionary,
                formatDescriptionOut: &fullDesc
            ),
            noErr
        )
        XCTAssertEqual(VideoColorRangePolicy.bitstreamFullRange(from: try XCTUnwrap(fullDesc)), true)

        var limitedDesc: CMVideoFormatDescription?
        XCTAssertEqual(
            CMVideoFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                codecType: kCMVideoCodecType_HEVC,
                width: 1920,
                height: 1080,
                extensions: [kCMFormatDescriptionExtension_FullRangeVideo: false] as CFDictionary,
                formatDescriptionOut: &limitedDesc
            ),
            noErr
        )
        XCTAssertEqual(VideoColorRangePolicy.bitstreamFullRange(from: try XCTUnwrap(limitedDesc)), false)

        var unspecifiedDesc: CMVideoFormatDescription?
        XCTAssertEqual(
            CMVideoFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                codecType: kCMVideoCodecType_HEVC,
                width: 1920,
                height: 1080,
                extensions: nil,
                formatDescriptionOut: &unspecifiedDesc
            ),
            noErr
        )
        XCTAssertNil(VideoColorRangePolicy.bitstreamFullRange(from: try XCTUnwrap(unspecifiedDesc)))
    }

    func testHostHDRSignalIgnoredForSDRRequestOrEightBitStream() {
        let main10 = Int32(VIDEO_FORMAT_H265_MAIN10)
        let main8 = Int32(VIDEO_FORMAT_H265)
        XCTAssertTrue(VideoColorRangePolicy.effectiveHDR(hostSignalsHDR: true, clientRequestedHDR: true, videoFormat: main10))
        XCTAssertFalse(VideoColorRangePolicy.effectiveHDR(hostSignalsHDR: true, clientRequestedHDR: false, videoFormat: main10))
        XCTAssertFalse(VideoColorRangePolicy.effectiveHDR(hostSignalsHDR: true, clientRequestedHDR: true, videoFormat: main8))
        XCTAssertFalse(VideoColorRangePolicy.effectiveHDR(hostSignalsHDR: true, clientRequestedHDR: false, videoFormat: Int32(VIDEO_FORMAT_H264)))
        XCTAssertFalse(VideoColorRangePolicy.effectiveHDR(hostSignalsHDR: false, clientRequestedHDR: true, videoFormat: main10))
        XCTAssertTrue(VideoColorRangePolicy.effectiveHDR(hostSignalsHDR: true, clientRequestedHDR: true, videoFormat: Int32(VIDEO_FORMAT_AV1_MAIN10)))
    }
}
