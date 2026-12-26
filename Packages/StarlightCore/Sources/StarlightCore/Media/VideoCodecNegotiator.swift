import CoreMedia
import Foundation
import VideoToolbox

public struct HardwareVideoCapabilities: Equatable, Sendable {
    public let supportsHardwareHEVC: Bool
    public let supportsHardwareAV1: Bool
    public let supportsHDRDisplay: Bool

    public init(supportsHardwareHEVC: Bool, supportsHardwareAV1: Bool, supportsHDRDisplay: Bool) {
        self.supportsHardwareHEVC = supportsHardwareHEVC
        self.supportsHardwareAV1 = supportsHardwareAV1
        self.supportsHDRDisplay = supportsHDRDisplay
    }

    public static func current(displaySupportsHDR: Bool) -> HardwareVideoCapabilities {
        HardwareVideoCapabilities(
            supportsHardwareHEVC: VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC),
            supportsHardwareAV1: VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1),
            supportsHDRDisplay: displaySupportsHDR
        )
    }
}

public struct NegotiatedVideoRequest: Equatable, Sendable {
    public let supportedVideoFormats: Int32
    public let hdrRequested: Bool
    public let colorSpace: Int32
    public let colorRange: Int32

    public init(supportedVideoFormats: Int32, hdrRequested: Bool, colorSpace: Int32, colorRange: Int32) {
        self.supportedVideoFormats = supportedVideoFormats
        self.hdrRequested = hdrRequested
        self.colorSpace = colorSpace
        self.colorRange = colorRange
    }
}

public enum VideoCodecNegotiator {
    public static func negotiate(
        settings: StreamSettings,
        capabilities: HardwareVideoCapabilities
    ) -> NegotiatedVideoRequest {
        let wantHDR = settings.enableHDR && capabilities.supportsHDRDisplay
        var formats: Int32 = 0

        switch settings.codec {
        case .h264:
            formats = Int32(VIDEO_FORMAT_H264)

        case .hevc:
            if capabilities.supportsHardwareHEVC {
                formats |= Int32(VIDEO_FORMAT_H265)
                if wantHDR {
                    formats |= Int32(VIDEO_FORMAT_H265_MAIN10)
                }
            } else {
                // Clean SDR H.264 fallback when hardware HEVC is unavailable.
                formats |= Int32(VIDEO_FORMAT_H264)
            }

        case .av1:
            if capabilities.supportsHardwareAV1 {
                formats |= Int32(VIDEO_FORMAT_AV1_MAIN8)
                if wantHDR {
                    formats |= Int32(VIDEO_FORMAT_AV1_MAIN10)
                }
            }
            if capabilities.supportsHardwareHEVC {
                formats |= Int32(VIDEO_FORMAT_H265)
                if wantHDR {
                    formats |= Int32(VIDEO_FORMAT_H265_MAIN10)
                }
            }
            formats |= Int32(VIDEO_FORMAT_H264)

        case .auto:
            formats |= Int32(VIDEO_FORMAT_H264)
            if capabilities.supportsHardwareHEVC {
                formats |= Int32(VIDEO_FORMAT_H265)
                if wantHDR {
                    formats |= Int32(VIDEO_FORMAT_H265_MAIN10)
                }
            }
            if capabilities.supportsHardwareAV1 {
                formats |= Int32(VIDEO_FORMAT_AV1_MAIN8)
                if wantHDR {
                    formats |= Int32(VIDEO_FORMAT_AV1_MAIN10)
                }
            }
        }

        let effectiveHDR = wantHDR &&
            ((formats & Int32(VIDEO_FORMAT_H265_MAIN10)) != 0 ||
             (formats & Int32(VIDEO_FORMAT_AV1_MAIN10)) != 0)

        return NegotiatedVideoRequest(
            supportedVideoFormats: formats,
            hdrRequested: effectiveHDR,
            colorSpace: effectiveHDR ? Int32(COLORSPACE_REC_2020) : Int32(COLORSPACE_REC_709),
            colorRange: settings.fullColorRange ? Int32(COLOR_RANGE_FULL) : Int32(COLOR_RANGE_LIMITED)
        )
    }
}
