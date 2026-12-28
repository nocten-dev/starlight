import CoreMedia
import CoreVideo
import XCTest
@testable import Starlight

final class VideoColorRangePolicyTests: XCTestCase {
    func testEffectiveFullRangePrefersBitstreamAndFallsBackToRequested() {
        XCTAssertTrue(VideoColorRangePolicy.effectiveFullRange(bitstreamFullRange: true, requestedFullRange: false))
        XCTAssertTrue(VideoColorRangePolicy.effectiveFullRange(bitstreamFullRange: true, requestedFullRange: true))
        XCTAssertFalse(VideoColorRangePolicy.effectiveFullRange(bitstreamFullRange: false, requestedFullRange: true))
        XCTAssertFalse(VideoColorRangePolicy.effectiveFullRange(bitstreamFullRange: false, requestedFullRange: false))
        XCTAssertTrue(VideoColorRangePolicy.effectiveFullRange(bitstreamFullRange: nil, requestedFullRange: true))
        XCTAssertFalse(VideoColorRangePolicy.effectiveFullRange(bitstreamFullRange: nil, requestedFullRange: false))
    }

    func testPixelFormatCoversEightAndTenBitInLimitedAndFullRange() {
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

    func testColorProfileAttachmentsMatchSDRAndHDR() {
        let sdr = VideoColorRangePolicy.colorProfile(isHDR: false)
        XCTAssertEqual(sdr, .sdrRec709)
        XCTAssertEqual(sdr.colorPrimaries as String, kCVImageBufferColorPrimaries_ITU_R_709_2 as String)
        XCTAssertEqual(sdr.transferFunction as String, kCVImageBufferTransferFunction_ITU_R_709_2 as String)
        XCTAssertEqual(sdr.yCbCrMatrix as String, kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String)

        let hdr = VideoColorRangePolicy.colorProfile(isHDR: true)
        XCTAssertEqual(hdr, .hdrRec2020PQ)
        XCTAssertEqual(hdr.colorPrimaries as String, kCVImageBufferColorPrimaries_ITU_R_2020 as String)
        XCTAssertEqual(hdr.transferFunction as String, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)
        XCTAssertEqual(hdr.yCbCrMatrix as String, kCVImageBufferYCbCrMatrix_ITU_R_2020 as String)
    }

    func testBitstreamFullRangeReadsCompressedFormatDescriptionExtension() throws {
        let cases: [(Bool?, String)] = [
            (true, "explicit full range"),
            (false, "explicit limited range"),
            (nil, "unspecified range")
        ]

        for (expected, label) in cases {
            var extensions: [CFString: Any] = [:]
            if let expected {
                extensions[kCMFormatDescriptionExtension_FullRangeVideo] = expected
            }
            var desc: CMVideoFormatDescription?
            let status = CMVideoFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                codecType: kCMVideoCodecType_HEVC,
                width: 1920,
                height: 1080,
                extensions: extensions.isEmpty ? nil : (extensions as CFDictionary),
                formatDescriptionOut: &desc
            )
            XCTAssertEqual(status, noErr, label)
            let formatDesc = try XCTUnwrap(desc)
            XCTAssertEqual(VideoColorRangePolicy.bitstreamFullRange(from: formatDesc), expected, label)
        }
    }

    func testImageBufferFormatDescriptionPreservesFullAndVideoRangeSubType() throws {
        let cases: [(is10Bit: Bool, isFullRange: Bool)] = [
            (false, false),
            (false, true),
            (true, false),
            (true, true)
        ]

        for item in cases {
            let format = VideoColorRangePolicy.pixelFormat(
                is10Bit: item.is10Bit,
                isFullRange: item.isFullRange
            )
            var pixelBuffer: CVPixelBuffer?
            let createStatus = CVPixelBufferCreate(
                kCFAllocatorDefault,
                64,
                64,
                format,
                nil,
                &pixelBuffer
            )
            XCTAssertEqual(createStatus, kCVReturnSuccess)
            let buffer = try XCTUnwrap(pixelBuffer)

            var desc: CMVideoFormatDescription?
            let descStatus = CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: buffer,
                formatDescriptionOut: &desc
            )
            XCTAssertEqual(descStatus, noErr)
            let formatDesc = try XCTUnwrap(desc)

            XCTAssertEqual(
                CMFormatDescriptionGetMediaSubType(formatDesc),
                format,
                "is10Bit=\(item.is10Bit) isFullRange=\(item.isFullRange)"
            )
        }
    }
}
