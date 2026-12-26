import Foundation
import VideoToolbox

enum VideoCapabilityPolicy {
    /// VideoToolbox handles HEVC and AV1 multi-ref RFI reliably, matching moonlight-ios
    /// and moonlight-qt; H.264 stays on maxNumReferenceFrames=1 without AVC RFI.
    static func capabilities(for supportedVideoFormats: Int32) -> Int32 {
        var caps = Int32(CAPABILITY_DIRECT_SUBMIT)
        if (supportedVideoFormats & Int32(VIDEO_FORMAT_MASK_H265)) != 0 {
            caps |= Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_HEVC)
        }
        if (supportedVideoFormats & Int32(VIDEO_FORMAT_MASK_AV1)) != 0 {
            caps |= Int32(CAPABILITY_REFERENCE_FRAME_INVALIDATION_AV1)
        }
        return caps
    }

    static func capabilities(
        settings: StreamSettings,
        hardware: HardwareVideoCapabilities
    ) -> Int32 {
        let negotiated = VideoCodecNegotiator.negotiate(settings: settings, capabilities: hardware)
        return capabilities(for: negotiated.supportedVideoFormats)
    }

    static func usesReferenceFrameInvalidation(forNegotiatedVideoFormat videoFormat: Int32) -> Bool {
        (videoFormat & Int32(VIDEO_FORMAT_MASK_H265)) != 0
            || (videoFormat & Int32(VIDEO_FORMAT_MASK_AV1)) != 0
    }
}

struct VideoDecodeRecoveryPolicy: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case ignore
        case requestIDR
        case recreateSessionAndRequestIDR
    }

    static let rfiConsecutiveErrorThreshold = 3

    let rfiEnabled: Bool
    private(set) var consecutiveErrors = 0

    init(rfiEnabled: Bool) {
        self.rfiEnabled = rfiEnabled
    }

    mutating func recordDecodedFrame() {
        consecutiveErrors = 0
    }

    mutating func recordIDRConfigured() {
        consecutiveErrors = 0
    }

    mutating func recordSyncDecodeError(status: OSStatus) -> Action {
        if status == kVTInvalidSessionErr {
            consecutiveErrors = 0
            return .recreateSessionAndRequestIDR
        }
        guard rfiEnabled else {
            consecutiveErrors = 0
            return .requestIDR
        }
        consecutiveErrors += 1
        if consecutiveErrors >= Self.rfiConsecutiveErrorThreshold {
            consecutiveErrors = 0
            return .requestIDR
        }
        return .ignore
    }

    mutating func recordAsyncDecodeOutcome(
        status: OSStatus,
        frameDropped: Bool,
        hasImage: Bool
    ) -> Action {
        if status == noErr && !frameDropped && hasImage {
            consecutiveErrors = 0
            return .ignore
        }
        if status == kVTInvalidSessionErr {
            consecutiveErrors = 0
            return .recreateSessionAndRequestIDR
        }
        guard status != noErr else {
            // Deadline drops without a decoder error do not mean the DPB lost a reference frame.
            return .ignore
        }
        consecutiveErrors += 1
        if consecutiveErrors >= Self.rfiConsecutiveErrorThreshold {
            consecutiveErrors = 0
            return .requestIDR
        }
        return .ignore
    }
}
