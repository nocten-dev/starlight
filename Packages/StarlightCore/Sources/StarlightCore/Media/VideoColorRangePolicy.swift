import CoreMedia
import CoreVideo
import Foundation

public enum VideoColorProfile: Equatable, Sendable {
    case sdrRec709
    case hdrRec2020PQ

    public var colorPrimaries: CFString {
        switch self {
        case .sdrRec709: return kCVImageBufferColorPrimaries_ITU_R_709_2
        case .hdrRec2020PQ: return kCVImageBufferColorPrimaries_ITU_R_2020
        }
    }

    public var transferFunction: CFString {
        switch self {
        case .sdrRec709: return kCVImageBufferTransferFunction_ITU_R_709_2
        case .hdrRec2020PQ: return kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ
        }
    }

    public var yCbCrMatrix: CFString {
        switch self {
        case .sdrRec709: return kCVImageBufferYCbCrMatrix_ITU_R_709_2
        case .hdrRec2020PQ: return kCVImageBufferYCbCrMatrix_ITU_R_2020
        }
    }
}

public enum VideoColorRangePolicy {
    /// Prefer the range signalled in the bitstream (VUI / AV1 color_config) so a host
    /// that ignores COLOR_RANGE_FULL does not render washed-out limited video as full.
    public static func effectiveFullRange(bitstreamFullRange: Bool?, requestedFullRange: Bool) -> Bool {
        bitstreamFullRange ?? requestedFullRange
    }

    public static func bitstreamFullRange(from formatDescription: CMVideoFormatDescription) -> Bool? {
        guard let raw = CMFormatDescriptionGetExtension(
            formatDescription,
            extensionKey: kCMFormatDescriptionExtension_FullRangeVideo
        ) else {
            return nil
        }
        if CFGetTypeID(raw) == CFBooleanGetTypeID() {
            return CFBooleanGetValue((raw as! CFBoolean))
        }
        if let number = raw as? NSNumber {
            return number.boolValue
        }
        return nil
    }

    public static func pixelFormat(is10Bit: Bool, isFullRange: Bool) -> OSType {
        switch (is10Bit, isFullRange) {
        case (true, true):
            return kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
        case (true, false):
            return kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        case (false, true):
            return kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        case (false, false):
            return kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }
    }

    /// Hosts can report an HDR session while encoding 8-bit Rec.709 (Moonshine with
    /// `hdr = true` answering an SDR request), and tagging that as PQ renders it black.
    public static func effectiveHDR(hostSignalsHDR: Bool, clientRequestedHDR: Bool, videoFormat: Int32) -> Bool {
        hostSignalsHDR && clientRequestedHDR && (videoFormat & Int32(VIDEO_FORMAT_MASK_10BIT)) != 0
    }

    public static func colorProfile(isHDR: Bool) -> VideoColorProfile {
        isHDR ? .hdrRec2020PQ : .sdrRec709
    }
}
