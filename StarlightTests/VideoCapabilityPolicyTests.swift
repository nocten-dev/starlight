import VideoToolbox
import XCTest
@testable import Starlight

final class VideoCapabilityPolicyTests: XCTestCase {
    private let fullHardware = HardwareVideoCapabilities(
        supportsHardwareHEVC: true,
        supportsHardwareAV1: true,
        supportsHDRDisplay: true
    )

    private let hevcOnlyHardware = HardwareVideoCapabilities(
        supportsHardwareHEVC: true,
        supportsHardwareAV1: false,
        supportsHDRDisplay: false
    )

    private let h264OnlyHardware = HardwareVideoCapabilities(
        supportsHardwareHEVC: false,
        supportsHardwareAV1: false,
        supportsHDRDisplay: false
    )

    func testH264OnlySetsDirectSubmitAndNeverSetsAVCRFI() {
        var settings = StreamSettings.default
        settings.codec = .h264

        let caps = VideoCapabilityPolicy.capabilities(settings: settings, hardware: fullHardware)
        XCTAssertEqual(caps, Int32(CAPABILITY_DIRECT_SUBMIT))
        XCTAssertEqual(caps & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AVC), 0)
        XCTAssertEqual(caps & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_HEVC), 0)
        XCTAssertEqual(caps & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AV1), 0)
    }

    func testHEVCPreferenceSetsDirectSubmitAndHEVCRFIOnly() {
        var settings = StreamSettings.default
        settings.codec = .hevc

        let caps = VideoCapabilityPolicy.capabilities(settings: settings, hardware: fullHardware)
        XCTAssertNotEqual(caps & Int32(CAPABILITY_DIRECT_SUBMIT), 0)
        XCTAssertNotEqual(caps & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_HEVC), 0)
        XCTAssertEqual(caps & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AV1), 0)
        XCTAssertEqual(caps & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AVC), 0)
    }

    func testAutoAndAV1SetUnionOfSafeRFICapsForAvailableHardware() {
        for codec in [VideoCodecPreference.auto, .av1] {
            var settings = StreamSettings.default
            settings.codec = codec

            let fullCaps = VideoCapabilityPolicy.capabilities(settings: settings, hardware: fullHardware)
            XCTAssertNotEqual(fullCaps & Int32(CAPABILITY_DIRECT_SUBMIT), 0)
            XCTAssertNotEqual(fullCaps & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_HEVC), 0)
            XCTAssertNotEqual(fullCaps & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AV1), 0)
            XCTAssertEqual(fullCaps & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AVC), 0)

            let hevcCaps = VideoCapabilityPolicy.capabilities(settings: settings, hardware: hevcOnlyHardware)
            XCTAssertNotEqual(hevcCaps & Int32(CAPABILITY_DIRECT_SUBMIT), 0)
            XCTAssertNotEqual(hevcCaps & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_HEVC), 0)
            XCTAssertEqual(hevcCaps & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AV1), 0)
            XCTAssertEqual(hevcCaps & Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AVC), 0)

            let fallbackCaps = VideoCapabilityPolicy.capabilities(settings: settings, hardware: h264OnlyHardware)
            XCTAssertEqual(fallbackCaps, Int32(CAPABILITY_DIRECT_SUBMIT))
        }
    }

    func testNegotiatedFormatRFIHelperMatchesHEVCAndAV1Only() {
        XCTAssertFalse(VideoCapabilityPolicy.usesReferenceFrameInvalidation(forNegotiatedVideoFormat: Int32(VIDEO_FORMAT_H264)))
        XCTAssertTrue(VideoCapabilityPolicy.usesReferenceFrameInvalidation(forNegotiatedVideoFormat: Int32(VIDEO_FORMAT_H265)))
        XCTAssertTrue(VideoCapabilityPolicy.usesReferenceFrameInvalidation(forNegotiatedVideoFormat: Int32(VIDEO_FORMAT_H265_MAIN10)))
        XCTAssertTrue(VideoCapabilityPolicy.usesReferenceFrameInvalidation(forNegotiatedVideoFormat: Int32(VIDEO_FORMAT_AV1_MAIN8)))
        XCTAssertTrue(VideoCapabilityPolicy.usesReferenceFrameInvalidation(forNegotiatedVideoFormat: Int32(VIDEO_FORMAT_AV1_MAIN10)))
    }

    func testRFIRecoveryIgnoresTransientLossErrorAndResetsOnRecoveryFrame() {
        var policy = VideoDecodeRecoveryPolicy(rfiEnabled: true)

        XCTAssertEqual(policy.recordSyncDecodeError(status: kVTVideoDecoderBadDataErr), .ignore)
        XCTAssertEqual(policy.consecutiveErrors, 1)

        // The host's RFI recovery P-frame decodes cleanly and clears the streak.
        policy.recordDecodedFrame()
        XCTAssertEqual(policy.consecutiveErrors, 0)

        XCTAssertEqual(
            policy.recordAsyncDecodeOutcome(status: kVTVideoDecoderBadDataErr, frameDropped: false, hasImage: false),
            .ignore
        )
        XCTAssertEqual(
            policy.recordAsyncDecodeOutcome(status: kVTVideoDecoderBadDataErr, frameDropped: false, hasImage: false),
            .ignore
        )
        // A single deadline frame drop without error does not escalate to IDR.
        XCTAssertEqual(
            policy.recordAsyncDecodeOutcome(status: noErr, frameDropped: true, hasImage: false),
            .ignore
        )
        // A third consecutive decode error escalates to IDR and resets the counter.
        XCTAssertEqual(
            policy.recordAsyncDecodeOutcome(status: kVTVideoDecoderBadDataErr, frameDropped: false, hasImage: false),
            .requestIDR
        )
        XCTAssertEqual(policy.consecutiveErrors, 0)
    }

    func testInvalidSessionImmediatelyRecreatesSessionAndRequestsIDR() {
        var rfiPolicy = VideoDecodeRecoveryPolicy(rfiEnabled: true)
        XCTAssertEqual(rfiPolicy.recordSyncDecodeError(status: kVTInvalidSessionErr), .recreateSessionAndRequestIDR)
        XCTAssertEqual(
            rfiPolicy.recordAsyncDecodeOutcome(status: kVTInvalidSessionErr, frameDropped: false, hasImage: false),
            .recreateSessionAndRequestIDR
        )

        var nonRFIPolicy = VideoDecodeRecoveryPolicy(rfiEnabled: false)
        XCTAssertEqual(nonRFIPolicy.recordSyncDecodeError(status: kVTVideoDecoderBadDataErr), .requestIDR)

        rfiPolicy.recordIDRConfigured()
        XCTAssertEqual(rfiPolicy.consecutiveErrors, 0)
    }
}
