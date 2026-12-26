import VideoToolbox
import XCTest
@testable import StarlightCore

final class VideoCapabilityPolicyTests: XCTestCase {
    func testDirectSubmitAndSafeRFICapsFollowNegotiatedFormats() {
        let h264Only = VideoCapabilityPolicy.capabilities(for: Int32(VIDEO_FORMAT_H264))
        XCTAssertEqual(h264Only, Int32(CAPABILITY_DIRECT_SUBMIT))
        XCTAssertEqual(h264Only & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AVC), 0)

        let hevc = VideoCapabilityPolicy.capabilities(for: Int32(VIDEO_FORMAT_H265))
        XCTAssertNotEqual(hevc & Int32(CAPABILITY_DIRECT_SUBMIT), 0)
        XCTAssertNotEqual(hevc & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_HEVC), 0)
        XCTAssertEqual(hevc & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AVC), 0)
        XCTAssertEqual(hevc & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AV1), 0)

        let av1 = VideoCapabilityPolicy.capabilities(for: Int32(VIDEO_FORMAT_AV1_MAIN10))
        XCTAssertNotEqual(av1 & Int32(CAPABILITY_DIRECT_SUBMIT), 0)
        XCTAssertNotEqual(av1 & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AV1), 0)
        XCTAssertEqual(av1 & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AVC), 0)
        XCTAssertEqual(av1 & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_HEVC), 0)

        let all = VideoCapabilityPolicy.capabilities(
            for: Int32(VIDEO_FORMAT_H264 | VIDEO_FORMAT_H265 | VIDEO_FORMAT_AV1_MAIN8)
        )
        XCTAssertEqual(
            all,
            Int32(
                CAPABILITY_DIRECT_SUBMIT
                    | CAPABILITY_REFERENCE_FRAME_INVALIDATION_HEVC
                    | CAPABILITY_REFERENCE_FRAME_INVALIDATION_AV1
            )
        )
        XCTAssertEqual(all & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AVC), 0)
    }

    func testCapabilitiesFromSettingsAndHardwareRespectFallback() {
        var settings = StreamSettings.default
        settings.codec = .hevc
        let noHW = HardwareVideoCapabilities(
            supportsHardwareHEVC: false,
            supportsHardwareAV1: false,
            supportsHDRDisplay: false
        )
        XCTAssertEqual(
            VideoCapabilityPolicy.capabilities(settings: settings, hardware: noHW),
            Int32(CAPABILITY_DIRECT_SUBMIT)
        )

        let fullHW = HardwareVideoCapabilities(
            supportsHardwareHEVC: true,
            supportsHardwareAV1: true,
            supportsHDRDisplay: true
        )
        settings.codec = .auto
        XCTAssertEqual(
            VideoCapabilityPolicy.capabilities(settings: settings, hardware: fullHW),
            Int32(
                CAPABILITY_DIRECT_SUBMIT
                    | CAPABILITY_REFERENCE_FRAME_INVALIDATION_HEVC
                    | CAPABILITY_REFERENCE_FRAME_INVALIDATION_AV1
            )
        )
    }

    func testUsesReferenceFrameInvalidationMatchesNegotiatedCodec() {
        XCTAssertFalse(VideoCapabilityPolicy.usesReferenceFrameInvalidation(forNegotiatedVideoFormat: Int32(VIDEO_FORMAT_H264)))
        XCTAssertTrue(VideoCapabilityPolicy.usesReferenceFrameInvalidation(forNegotiatedVideoFormat: Int32(VIDEO_FORMAT_H265)))
        XCTAssertTrue(VideoCapabilityPolicy.usesReferenceFrameInvalidation(forNegotiatedVideoFormat: Int32(VIDEO_FORMAT_H265_MAIN10)))
        XCTAssertTrue(VideoCapabilityPolicy.usesReferenceFrameInvalidation(forNegotiatedVideoFormat: Int32(VIDEO_FORMAT_AV1_MAIN8)))
        XCTAssertTrue(VideoCapabilityPolicy.usesReferenceFrameInvalidation(forNegotiatedVideoFormat: Int32(VIDEO_FORMAT_AV1_MAIN10)))
    }

    func testRecoveryPolicyToleratesTransientErrorsWhenRFIEnabled() {
        var rfi = VideoDecodeRecoveryPolicy(rfiEnabled: true)
        XCTAssertEqual(rfi.recordSyncDecodeError(status: -12909), .ignore)
        XCTAssertEqual(rfi.recordSyncDecodeError(status: -12909), .ignore)
        rfi.recordDecodedFrame()
        XCTAssertEqual(rfi.recordSyncDecodeError(status: -12909), .ignore)
        XCTAssertEqual(rfi.recordSyncDecodeError(status: -12909), .ignore)
        XCTAssertEqual(rfi.recordSyncDecodeError(status: -12909), .requestIDR)

        var noRFI = VideoDecodeRecoveryPolicy(rfiEnabled: false)
        XCTAssertEqual(noRFI.recordSyncDecodeError(status: -12909), .requestIDR)
    }

    func testRecoveryPolicyRecreatesSessionOnInvalidSessionError() {
        var policy = VideoDecodeRecoveryPolicy(rfiEnabled: true)
        XCTAssertEqual(policy.recordSyncDecodeError(status: kVTInvalidSessionErr), .recreateSessionAndRequestIDR)
        XCTAssertEqual(
            policy.recordAsyncDecodeOutcome(status: kVTInvalidSessionErr, frameDropped: false, hasImage: false),
            .recreateSessionAndRequestIDR
        )
    }

    func testRecoveryPolicyIgnoresDeadlineDropsAndCountsAsyncDecodeErrors() {
        var policy = VideoDecodeRecoveryPolicy(rfiEnabled: true)
        for _ in 0..<5 {
            XCTAssertEqual(
                policy.recordAsyncDecodeOutcome(status: noErr, frameDropped: true, hasImage: false),
                .ignore
            )
        }
        XCTAssertEqual(policy.recordAsyncDecodeOutcome(status: -12909, frameDropped: false, hasImage: false), .ignore)
        XCTAssertEqual(policy.recordAsyncDecodeOutcome(status: -12909, frameDropped: false, hasImage: false), .ignore)
        XCTAssertEqual(policy.recordAsyncDecodeOutcome(status: -12909, frameDropped: false, hasImage: false), .requestIDR)
    }

    func testLogParserCountsIdrRequests() {
        XCTAssertTrue(MoonlightLogParser.isIdrRequestSent("IDR frame request sent\n"))
        XCTAssertTrue(MoonlightLogParser.isIdrRequestSent("IDR frame request sent"))
        XCTAssertFalse(MoonlightLogParser.isIdrRequestSent("Control stream started\n"))
        XCTAssertEqual(StreamStats(idrRequests: 4).idrRequests, 4)
    }
}
