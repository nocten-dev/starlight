import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

public struct VideoMetricsSnapshot: Sendable {
    public let width: Int
    public let height: Int
    public let codecName: String
    public let receivedFPS: Double
    public let renderedFPS: Double
    public let decodeLatencyMs: Double
    public let hostLatencyMs: Double
    public let droppedFrames: Int
    public let totalFrames: Int
    public let isHDRActive: Bool
    public let isSlowConnection: Bool
}

public enum HDRMetadataPacker {
    /// Packs SS_HDR_METADATA into big-endian SMPTE ST 2086 MasteringDisplayColorVolume (24 bytes, GBR order).
    public static func masteringDisplayColorVolume(from meta: SS_HDR_METADATA) -> Data? {
        var m = meta
        var mdcv = [UInt8](repeating: 0, count: 24)
        var cll = [UInt8](repeating: 0, count: 4)
        var hasMdcv = false
        var hasCll = false
        starlight_pack_hdr_metadata(&m, &mdcv, &hasMdcv, &cll, &hasCll)
        return hasMdcv ? Data(mdcv) : nil
    }

    /// Packs SS_HDR_METADATA into big-endian ContentLightLevelInfo (4 bytes).
    public static func contentLightLevelInfo(from meta: SS_HDR_METADATA) -> Data? {
        var m = meta
        var mdcv = [UInt8](repeating: 0, count: 24)
        var cll = [UInt8](repeating: 0, count: 4)
        var hasMdcv = false
        var hasCll = false
        starlight_pack_hdr_metadata(&m, &mdcv, &hasMdcv, &cll, &hasCll)
        return hasCll ? Data(cll) : nil
    }
}

public final class VideoDecoder: @unchecked Sendable {
    private let lock = NSLock()
    private var synchronizer: AVSampleBufferRenderSynchronizer?
    private var videoReceiver: AVSampleBufferVideoRenderer.Receiver?
    private weak var attachedLayer: AVSampleBufferDisplayLayer?

    private var videoFormat: Int32 = 0
    private var width: Int = 0
    private var height: Int = 0
    private var framePacing: FramePacingMode = .lowestLatency
    private var formatDescription: CMVideoFormatDescription?
    private var decompressionSession: VTDecompressionSession?
    private var sessionIs10Bit = false
    private var sessionIsFullRange = false
    private var requestedFullRange = false
    private var parameterSets: [Int32: Data] = [:]
    private var needsIDR = true
    private var isRenderingPaused = false
    private var recoveryPolicy = VideoDecodeRecoveryPolicy(rfiEnabled: false)
    private var timebaseAligned = false

    private var hdrEnabled = false
    private var hdrRequested = false
    private var masteringDisplayColorVolume: Data?
    private var contentLightLevelInfo: Data?

    private var receivedFrameCount = 0
    private var renderedFrameCount = 0
    private var droppedFrameCount = 0
    private var totalFrameCount = 0
    private var windowDroppedCount = 0
    private var lastMetricsWindowTime = CFAbsoluteTimeGetCurrent()
    private var lastReceivedFPS: Double = 0
    private var lastRenderedFPS: Double = 0
    private var smoothedDecodeMs: Double = 0
    private var hostLatencyWindow = HostLatencyWindow()
    private var lastHostLatencyMs: Double = 0

    private var _onMetrics: (@Sendable (VideoMetricsSnapshot) -> Void)?

    public var onMetrics: (@Sendable (VideoMetricsSnapshot) -> Void)? {
        get { lock.withLock { _onMetrics } }
        set { lock.withLock { _onMetrics = newValue } }
    }

    public init() {}

    @MainActor
    public func attach(displayLayer: AVSampleBufferDisplayLayer?) {
        lock.lock()
        if attachedLayer === displayLayer {
            let currentHDR = hdrEnabled
            lock.unlock()
            displayLayer?.preferredDynamicRange = currentHDR ? .high : .standard
            return
        }
        attachedLayer = displayLayer
        let currentHDR = hdrEnabled
        if let displayLayer {
            let sync = AVSampleBufferRenderSynchronizer()
            let receiver = sync.sampleBufferReceiver(adding: displayLayer.sampleBufferRenderer)
            sync.rate = 1.0
            self.synchronizer = sync
            self.videoReceiver = receiver
            self.timebaseAligned = false
            displayLayer.preferredDynamicRange = currentHDR ? .high : .standard
        } else {
            self.videoReceiver = nil
            self.synchronizer = nil
            self.timebaseAligned = false
        }
        lock.unlock()
    }

    public func setFramePacing(_ mode: FramePacingMode) {
        lock.lock()
        if framePacing != mode {
            framePacing = mode
            timebaseAligned = false
        }
        lock.unlock()
    }

    public func setColorRange(fullRange: Bool) {
        lock.withLock {
            requestedFullRange = fullRange
        }
    }

    public func setRenderingPaused(_ paused: Bool) {
        let shouldRequestIDR: Bool = lock.withLock {
            guard isRenderingPaused != paused else { return false }
            isRenderingPaused = paused
            needsIDR = true
            timebaseAligned = false
            return !paused
        }
        if shouldRequestIDR {
            LiRequestIdrFrame()
        }
    }

    public func setHDRRequested(_ requested: Bool) {
        lock.withLock {
            hdrRequested = requested
        }
    }

    public func setHDRMode(enabled hostEnabled: Bool) {
        var meta = SS_HDR_METADATA()
        let hasHostMetadata = hostEnabled && LiGetHdrMetadata(&meta)

        lock.lock()
        let enabled = VideoColorRangePolicy.effectiveHDR(
            hostSignalsHDR: hostEnabled,
            clientRequestedHDR: hdrRequested,
            videoFormat: videoFormat
        )
        let hasMetadata = enabled && hasHostMetadata
        let newMDCV = hasMetadata ? HDRMetadataPacker.masteringDisplayColorVolume(from: meta) : nil
        let newCLL = hasMetadata ? HDRMetadataPacker.contentLightLevelInfo(from: meta) : nil
        let changed = (hdrEnabled != enabled) ||
            (masteringDisplayColorVolume != newMDCV) ||
            (contentLightLevelInfo != newCLL)
        hdrEnabled = enabled
        masteringDisplayColorVolume = newMDCV
        contentLightLevelInfo = newCLL
        if changed {
            needsIDR = true
            formatDescription = nil
        }
        let layer = attachedLayer
        lock.unlock()

        if let layer {
            DispatchQueue.main.async {
                layer.preferredDynamicRange = enabled ? .high : .standard
            }
        }
        if changed {
            LiRequestIdrFrame()
        }
    }

    public func setup(videoFormat: Int32, width: Int32, height: Int32) -> Int32 {
        let oldSession: VTDecompressionSession? = lock.withLock {
            let previous = teardownLocked()
            self.videoFormat = videoFormat
            self.width = Int(width)
            self.height = Int(height)
            self.needsIDR = true
            self.recoveryPolicy = VideoDecodeRecoveryPolicy(
                rfiEnabled: VideoCapabilityPolicy.usesReferenceFrameInvalidation(
                    forNegotiatedVideoFormat: videoFormat
                )
            )
            self.receivedFrameCount = 0
            self.renderedFrameCount = 0
            self.droppedFrameCount = 0
            self.totalFrameCount = 0
            self.windowDroppedCount = 0
            self.lastMetricsWindowTime = CFAbsoluteTimeGetCurrent()
            self.lastReceivedFPS = 0
            self.lastRenderedFPS = 0
            self.smoothedDecodeMs = 0
            self.hostLatencyWindow.reset()
            self.lastHostLatencyMs = 0
            return previous
        }
        Self.invalidateSessionUnlocked(oldSession)
        setHDRMode(enabled: LiGetCurrentHostDisplayHdrMode())
        return 0
    }

    public func cleanup() {
        let oldSession = lock.withLock {
            teardownLocked()
        }
        Self.invalidateSessionUnlocked(oldSession)
    }

    public func submitDecodeUnit(_ decodeUnit: UnsafeMutablePointer<DECODE_UNIT>) -> Int32 {
        let (paused, format) = lock.withLock { (isRenderingPaused, videoFormat) }
        if paused {
            return DR_OK
        }
        let du = decodeUnit.pointee
        let isAV1 = (format & VIDEO_FORMAT_MASK_AV1) != 0

        let prepared: (payload: Data, formatDesc: CMVideoFormatDescription, session: VTDecompressionSession, rtpTimestamp: UInt32)?
        let oldSessionToInvalidate: VTDecompressionSession?

        if isAV1 {
            var frameData = Data(capacity: max(0, Int(du.fullLength)))
            var current = du.bufferList
            while let entryPtr = current {
                let entry = entryPtr.pointee
                if entry.length > 0, let rawData = entry.data {
                    frameData.append(Data(bytes: rawData, count: Int(entry.length)))
                }
                current = entry.next
            }
            guard !frameData.isEmpty else { return DR_OK }

            let result = lock.withLock { () -> (Int32?, (Data, CMVideoFormatDescription, VTDecompressionSession, UInt32)?, VTDecompressionSession?) in
                receivedFrameCount += 1
                totalFrameCount += 1
                hostLatencyWindow.add(tenthsOfMs: du.frameHostProcessingLatency)
                updateMetricsWindowLocked()

                var staleSession: VTDecompressionSession?
                if du.frameType == FRAME_TYPE_IDR {
                    let (ok, previous) = configureAV1DecoderLocked(idrFrameData: frameData)
                    staleSession = previous
                    if !ok {
                        needsIDR = true
                        return (DR_NEED_IDR, nil, staleSession)
                    }
                    needsIDR = false
                    recoveryPolicy.recordIDRConfigured()
                }

                if needsIDR || decompressionSession == nil || formatDescription == nil {
                    droppedFrameCount += 1
                    windowDroppedCount += 1
                    return (DR_NEED_IDR, nil, staleSession)
                }

                guard let formatDesc = formatDescription, let session = decompressionSession else {
                    return (DR_OK, nil, staleSession)
                }
                return (nil, (frameData, formatDesc, session, du.rtpTimestamp), staleSession)
            }

            Self.invalidateSessionUnlocked(result.2)
            if let earlyReturn = result.0 { return earlyReturn }
            prepared = result.1
            oldSessionToInvalidate = nil
        } else {
            // Picture data arrives one buffer per packet, so a NALU can span many buffers.
            var pictureData = Data(capacity: max(0, Int(du.fullLength)))
            var newParamSets: [Int32: Data] = [:]

            var current = du.bufferList
            while let entryPtr = current {
                let entry = entryPtr.pointee
                if entry.length > 0, let rawData = entry.data {
                    let data = Data(bytes: rawData, count: Int(entry.length))
                    switch entry.bufferType {
                    case BUFFER_TYPE_VPS, BUFFER_TYPE_SPS, BUFFER_TYPE_PPS:
                        if let nalu = Self.splitAnnexBNALUs(data).first, !nalu.isEmpty {
                            newParamSets[entry.bufferType] = nalu
                        }
                    default:
                        pictureData.append(data)
                    }
                }
                current = entry.next
            }
            let pictureNALUs = Self.splitAnnexBNALUs(pictureData)

            let result = lock.withLock { () -> (Int32?, (Data, CMVideoFormatDescription, VTDecompressionSession, UInt32)?, VTDecompressionSession?) in
                receivedFrameCount += 1
                totalFrameCount += 1
                hostLatencyWindow.add(tenthsOfMs: du.frameHostProcessingLatency)
                updateMetricsWindowLocked()

                for (k, v) in newParamSets {
                    parameterSets[k] = v
                }

                var staleSession: VTDecompressionSession?
                if du.frameType == FRAME_TYPE_IDR {
                    if !newParamSets.isEmpty {
                        let (ok, previous) = configureH264OrHEVCDecoderLocked()
                        staleSession = previous
                        if !ok {
                            needsIDR = true
                            return (DR_NEED_IDR, nil, staleSession)
                        }
                        needsIDR = false
                        recoveryPolicy.recordIDRConfigured()
                    } else if decompressionSession != nil && formatDescription != nil {
                        needsIDR = false
                        recoveryPolicy.recordIDRConfigured()
                    }
                }

                if needsIDR || decompressionSession == nil || formatDescription == nil {
                    droppedFrameCount += 1
                    windowDroppedCount += 1
                    return (DR_NEED_IDR, nil, staleSession)
                }

                guard !pictureNALUs.isEmpty,
                      let formatDesc = formatDescription,
                      let session = decompressionSession else {
                    return (DR_OK, nil, staleSession)
                }
                let avccPayload = Self.packLengthPrefixedNALUs(pictureNALUs)
                return (nil, (avccPayload, formatDesc, session, du.rtpTimestamp), staleSession)
            }

            oldSessionToInvalidate = result.2
            Self.invalidateSessionUnlocked(oldSessionToInvalidate)
            if let earlyReturn = result.0 { return earlyReturn }
            prepared = result.1
        }

        guard let prepared else { return DR_OK }
        return decodeEncodedPayloadUnlocked(
            payload: prepared.payload,
            formatDescription: prepared.formatDesc,
            session: prepared.session,
            rtpTimestamp: prepared.rtpTimestamp
        )
    }

    private func decodeEncodedPayloadUnlocked(
        payload: Data,
        formatDescription: CMVideoFormatDescription,
        session: VTDecompressionSession,
        rtpTimestamp: UInt32
    ) -> Int32 {
        guard let sampleBuffer = Self.makeEncodedSampleBuffer(
            payload: payload,
            formatDescription: formatDescription,
            rtpTimestamp: rtpTimestamp
        ) else {
            return DR_OK
        }

        let submitTime = CFAbsoluteTimeGetCurrent()
        var infoFlags = VTDecodeInfoFlags()
        let status = VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sampleBuffer,
            flags: [._EnableAsynchronousDecompression],
            infoFlagsOut: &infoFlags
        ) { [weak self] decodeStatus, decodeInfoFlags, imageBuffer, presentationTimeStamp, _ in
            guard let self else { return }
            let frameDropped = decodeInfoFlags.contains(.frameDropped)
            guard decodeStatus == noErr,
                  !frameDropped,
                  let imageBuffer else {
                self.handleAsyncDecodeFailure(
                    status: decodeStatus,
                    frameDropped: frameDropped,
                    hasImage: imageBuffer != nil
                )
                return
            }
            self.handleDecodedFrame(
                imageBuffer: imageBuffer,
                presentationTimeStamp: presentationTimeStamp,
                submitTime: submitTime
            )
        }

        if status != noErr {
            let (action, deadSession): (VideoDecodeRecoveryPolicy.Action, VTDecompressionSession?) = lock.withLock {
                droppedFrameCount += 1
                windowDroppedCount += 1
                let decision = recoveryPolicy.recordSyncDecodeError(status: status)
                switch decision {
                case .ignore:
                    return (decision, nil)
                case .requestIDR:
                    needsIDR = true
                    return (decision, nil)
                case .recreateSessionAndRequestIDR:
                    let previous = decompressionSession
                    decompressionSession = nil
                    sessionIs10Bit = false
                    sessionIsFullRange = false
                    needsIDR = true
                    return (decision, previous)
                }
            }
            Self.invalidateSessionUnlocked(deadSession)
            return action == .ignore ? DR_OK : DR_NEED_IDR
        }

        return DR_OK
    }

    private func configureAV1DecoderLocked(idrFrameData: Data) -> (Bool, VTDecompressionSession?) {
        guard let seqHeader = AV1BitstreamParser.parseSequenceHeader(from: idrFrameData) else {
            return (false, nil)
        }

        var extensions: [CFString: Any] = [
            kCMFormatDescriptionExtension_FormatName: "av01",
            kCMFormatDescriptionExtension_Depth: Int(seqHeader.bitDepth) * 3,
            kCMFormatDescriptionExtension_FullRangeVideo: seqHeader.colorRangeFull,
            kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: [
                "av1C": seqHeader.makeAV1CBox()
            ],
            "BitsPerComponent" as CFString: seqHeader.bitDepth
        ]

        if hdrEnabled || seqHeader.transferCharacteristics == 16 {
            extensions[kCMFormatDescriptionExtension_ColorPrimaries] = kCMFormatDescriptionColorPrimaries_ITU_R_2020
            extensions[kCMFormatDescriptionExtension_TransferFunction] = kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ
            extensions[kCMFormatDescriptionExtension_YCbCrMatrix] = kCMFormatDescriptionYCbCrMatrix_ITU_R_2020
        } else {
            extensions[kCMFormatDescriptionExtension_ColorPrimaries] = kCMFormatDescriptionColorPrimaries_ITU_R_709_2
            extensions[kCMFormatDescriptionExtension_TransferFunction] = kCMFormatDescriptionTransferFunction_ITU_R_709_2
            extensions[kCMFormatDescriptionExtension_YCbCrMatrix] = kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2
        }

        if let mdcv = masteringDisplayColorVolume {
            extensions[kCMFormatDescriptionExtension_MasteringDisplayColorVolume] = mdcv
        }
        if let cll = contentLightLevelInfo {
            extensions[kCMFormatDescriptionExtension_ContentLightLevelInfo] = cll
        }

        var newFormatDesc: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: kCMVideoCodecType_AV1,
            width: Int32(max(width, 16)),
            height: Int32(max(height, 16)),
            extensions: extensions as CFDictionary,
            formatDescriptionOut: &newFormatDesc
        )
        guard status == noErr, let formatDesc = newFormatDesc else {
            return (false, nil)
        }

        return installFormatDescriptionAndSessionLocked(formatDesc)
    }

    private func configureH264OrHEVCDecoderLocked() -> (Bool, VTDecompressionSession?) {
        let isHEVC = (videoFormat & VIDEO_FORMAT_MASK_H265) != 0
        var newFormatDesc: CMVideoFormatDescription?

        if isHEVC {
            guard let vps = parameterSets[BUFFER_TYPE_VPS],
                  let sps = parameterSets[BUFFER_TYPE_SPS],
                  let pps = parameterSets[BUFFER_TYPE_PPS] else {
                return (false, nil)
            }

            var extensions: [CFString: Any] = [:]
            if hdrEnabled {
                extensions[kCMFormatDescriptionExtension_ColorPrimaries] = kCMFormatDescriptionColorPrimaries_ITU_R_2020
                extensions[kCMFormatDescriptionExtension_TransferFunction] = kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ
                extensions[kCMFormatDescriptionExtension_YCbCrMatrix] = kCMFormatDescriptionYCbCrMatrix_ITU_R_2020
            }
            if let mdcv = masteringDisplayColorVolume {
                extensions[kCMFormatDescriptionExtension_MasteringDisplayColorVolume] = mdcv
            }
            if let cll = contentLightLevelInfo {
                extensions[kCMFormatDescriptionExtension_ContentLightLevelInfo] = cll
            }

            let createHEVCFormatDesc: ([CFString: Any]) -> (OSStatus, CMVideoFormatDescription?) = { ext in
                var created: CMVideoFormatDescription?
                let status: OSStatus = vps.withUnsafeBytes { (vpsBuf: UnsafeRawBufferPointer) -> OSStatus in
                    sps.withUnsafeBytes { (spsBuf: UnsafeRawBufferPointer) -> OSStatus in
                        pps.withUnsafeBytes { (ppsBuf: UnsafeRawBufferPointer) -> OSStatus in
                            guard let vpsPtr = vpsBuf.bindMemory(to: UInt8.self).baseAddress,
                                  let spsPtr = spsBuf.bindMemory(to: UInt8.self).baseAddress,
                                  let ppsPtr = ppsBuf.bindMemory(to: UInt8.self).baseAddress else {
                                return kCMFormatDescriptionError_InvalidParameter
                            }
                            let ptrs: [UnsafePointer<UInt8>] = [vpsPtr, spsPtr, ppsPtr]
                            let sizes: [Int] = [vps.count, sps.count, pps.count]
                            return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                                allocator: kCFAllocatorDefault,
                                parameterSetCount: 3,
                                parameterSetPointers: ptrs,
                                parameterSetSizes: sizes,
                                nalUnitHeaderLength: 4,
                                extensions: ext.isEmpty ? nil : (ext as CFDictionary),
                                formatDescriptionOut: &created
                            )
                        }
                    }
                }
                return (status, created)
            }

            let (status, initialDesc) = createHEVCFormatDesc(extensions)
            guard status == noErr, var createdDesc = initialDesc else { return (false, nil) }
            // Tag full range when the SPS omitted VUI range so VideoToolbox does not rescale.
            if requestedFullRange && VideoColorRangePolicy.bitstreamFullRange(from: createdDesc) == nil {
                var fullExt = extensions
                fullExt[kCMFormatDescriptionExtension_FullRangeVideo] = true
                let (fullStatus, taggedDesc) = createHEVCFormatDesc(fullExt)
                if fullStatus == noErr, let taggedDesc {
                    createdDesc = taggedDesc
                }
            }
            newFormatDesc = createdDesc
        } else {
            guard let sps = parameterSets[BUFFER_TYPE_SPS],
                  let pps = parameterSets[BUFFER_TYPE_PPS] else {
                return (false, nil)
            }
            let status: OSStatus = sps.withUnsafeBytes { (spsBuf: UnsafeRawBufferPointer) -> OSStatus in
                pps.withUnsafeBytes { (ppsBuf: UnsafeRawBufferPointer) -> OSStatus in
                    guard let spsPtr = spsBuf.bindMemory(to: UInt8.self).baseAddress,
                          let ppsPtr = ppsBuf.bindMemory(to: UInt8.self).baseAddress else {
                        return kCMFormatDescriptionError_InvalidParameter
                    }
                    let ptrs: [UnsafePointer<UInt8>] = [spsPtr, ppsPtr]
                    let sizes: [Int] = [sps.count, pps.count]
                    return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                        allocator: kCFAllocatorDefault,
                        parameterSetCount: 2,
                        parameterSetPointers: ptrs,
                        parameterSetSizes: sizes,
                        nalUnitHeaderLength: 4,
                        formatDescriptionOut: &newFormatDesc
                    )
                }
            }
            guard status == noErr else { return (false, nil) }
        }

        guard let formatDesc = newFormatDesc else { return (false, nil) }
        return installFormatDescriptionAndSessionLocked(formatDesc)
    }

    private func installFormatDescriptionAndSessionLocked(_ formatDesc: CMVideoFormatDescription) -> (Bool, VTDecompressionSession?) {
        formatDescription = formatDesc

        let is10Bit = (videoFormat & VIDEO_FORMAT_MASK_10BIT) != 0
        let isFullRange = VideoColorRangePolicy.effectiveFullRange(
            bitstreamFullRange: VideoColorRangePolicy.bitstreamFullRange(from: formatDesc),
            requestedFullRange: requestedFullRange
        )
        if let existing = decompressionSession,
           sessionIs10Bit == is10Bit,
           sessionIsFullRange == isFullRange,
           VTDecompressionSessionCanAcceptFormatDescription(existing, formatDescription: formatDesc) {
            return (true, nil)
        }

        let oldSession = decompressionSession
        decompressionSession = nil
        sessionIs10Bit = false
        sessionIsFullRange = false

        let pixelFormat = VideoColorRangePolicy.pixelFormat(is10Bit: is10Bit, isFullRange: isFullRange)

        let decoderSpec: [CFString: Any] = [
            kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: true
        ]
        let destinationAttrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: pixelFormat,
            kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey: true
        ]

        var newSession: VTDecompressionSession?
        let createStatus = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDesc,
            decoderSpecification: decoderSpec as CFDictionary,
            imageBufferAttributes: destinationAttrs as CFDictionary,
            outputCallback: nil,
            decompressionSessionOut: &newSession
        )

        guard createStatus == noErr, let session = newSession else {
            return (false, oldSession)
        }

        VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        decompressionSession = session
        sessionIs10Bit = is10Bit
        sessionIsFullRange = isFullRange
        return (true, oldSession)
    }

    private static func invalidateSessionUnlocked(_ session: VTDecompressionSession?) {
        guard let session else { return }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        VTDecompressionSessionInvalidate(session)
    }

    fileprivate func handleDecodedFrame(
        imageBuffer: CVImageBuffer,
        presentationTimeStamp: CMTime,
        submitTime: CFAbsoluteTime
    ) {
        let decodeMs = max(0, (CFAbsoluteTimeGetCurrent() - submitTime) * 1000.0)

        lock.lock()
        let isHDR = hdrEnabled
        let mdcv = masteringDisplayColorVolume
        let cll = contentLightLevelInfo
        let pacing = framePacing
        let activeReceiver = videoReceiver
        let activeSync = synchronizer
        let shouldAlignTimebase = (pacing == .smoothest && !timebaseAligned)
        if shouldAlignTimebase {
            timebaseAligned = true
        }
        renderedFrameCount += 1
        recoveryPolicy.recordDecodedFrame()
        smoothedDecodeMs = smoothedDecodeMs == 0 ? decodeMs : (smoothedDecodeMs * 0.8 + decodeMs * 0.2)
        lock.unlock()

        let colorProfile = VideoColorRangePolicy.colorProfile(isHDR: isHDR)
        CVBufferSetAttachment(
            imageBuffer,
            kCVImageBufferColorPrimariesKey,
            colorProfile.colorPrimaries,
            .shouldPropagate
        )
        CVBufferSetAttachment(
            imageBuffer,
            kCVImageBufferTransferFunctionKey,
            colorProfile.transferFunction,
            .shouldPropagate
        )
        CVBufferSetAttachment(
            imageBuffer,
            kCVImageBufferYCbCrMatrixKey,
            colorProfile.yCbCrMatrix,
            .shouldPropagate
        )
        if isHDR {
            if let mdcv {
                CVBufferSetAttachment(
                    imageBuffer,
                    kCVImageBufferMasteringDisplayColorVolumeKey,
                    mdcv as CFData,
                    .shouldPropagate
                )
            }
            if let cll {
                CVBufferSetAttachment(
                    imageBuffer,
                    kCVImageBufferContentLightLevelInfoKey,
                    cll as CFData,
                    .shouldPropagate
                )
            }
        }

        if shouldAlignTimebase, let activeSync, presentationTimeStamp.isValid {
            let lead = CMTime(value: 1_500, timescale: 90_000)
            activeSync.setRate(1.0, time: CMTimeSubtract(presentationTimeStamp, lead))
        }

        guard let activeReceiver,
              let readyBuffer = Self.makeDecodedReadySampleBuffer(
                imageBuffer: imageBuffer,
                presentationTimeStamp: presentationTimeStamp,
                displayImmediately: pacing == .lowestLatency
              ) else {
            return
        }

        let result = activeReceiver.enqueueImmediately(readyBuffer)
        switch result {
        case .enqueued, .enqueuedWithDecodeFailures:
            break
        case .cancelledDueToFlush, .cancelledDueToFlushRequiredToResume, .cancelledDueToError:
            activeReceiver.flush()
            lock.lock()
            droppedFrameCount += 1
            windowDroppedCount += 1
            needsIDR = true
            timebaseAligned = false
            lock.unlock()
        @unknown default:
            break
        }
    }

    private static func makeDecodedReadySampleBuffer(
        imageBuffer: CVImageBuffer,
        presentationTimeStamp: CMTime,
        displayImmediately: Bool
    ) -> CMReadySampleBuffer<CMSampleBuffer.DynamicContent>? {
        var formatDesc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: imageBuffer,
            formatDescriptionOut: &formatDesc
        ) == noErr, let formatDesc else {
            return nil
        }

        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: presentationTimeStamp,
            decodeTimeStamp: .invalid
        )

        var rawSampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: imageBuffer,
            formatDescription: formatDesc,
            sampleTiming: &timing,
            sampleBufferOut: &rawSampleBuffer
        ) == noErr, let sampleBuffer = rawSampleBuffer else {
            return nil
        }

        if displayImmediately {
            setDisplayImmediatelyAttachment(on: sampleBuffer)
        }
        nonisolated(unsafe) let transferBuffer = sampleBuffer
        return CMReadySampleBuffer<CMSampleBuffer.DynamicContent>(unsafeBuffer: transferBuffer)
    }

    private static func setDisplayImmediatelyAttachment(on sampleBuffer: CMSampleBuffer) {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true) as? [NSMutableDictionary],
              let first = attachments.first else {
            return
        }
        first[kCMSampleAttachmentKey_DisplayImmediately] = true
    }

    fileprivate func handleAsyncDecodeFailure(
        status: OSStatus,
        frameDropped: Bool,
        hasImage: Bool
    ) {
        let (action, deadSession): (VideoDecodeRecoveryPolicy.Action, VTDecompressionSession?) = lock.withLock {
            droppedFrameCount += 1
            windowDroppedCount += 1
            let decision = recoveryPolicy.recordAsyncDecodeOutcome(
                status: status,
                frameDropped: frameDropped,
                hasImage: hasImage
            )
            switch decision {
            case .ignore:
                return (decision, nil)
            case .requestIDR:
                needsIDR = true
                return (decision, nil)
            case .recreateSessionAndRequestIDR:
                let previous = decompressionSession
                decompressionSession = nil
                sessionIs10Bit = false
                needsIDR = true
                return (decision, previous)
            }
        }
        Self.invalidateSessionUnlocked(deadSession)
        if action != .ignore {
            LiRequestIdrFrame()
        }
    }

    private func updateMetricsWindowLocked() {
        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = now - lastMetricsWindowTime
        guard elapsed >= 1.0 else { return }

        lastReceivedFPS = Double(receivedFrameCount) / elapsed
        lastRenderedFPS = Double(renderedFrameCount) / elapsed
        if let average = hostLatencyWindow.averageMs { lastHostLatencyMs = average }
        hostLatencyWindow.reset()
        let slowConnection = receivedFrameCount > 10 &&
            (Double(windowDroppedCount) / Double(receivedFrameCount) > 0.08 ||
             (lastReceivedFPS > 0 && lastRenderedFPS < lastReceivedFPS * 0.8))

        receivedFrameCount = 0
        renderedFrameCount = 0
        windowDroppedCount = 0
        lastMetricsWindowTime = now

        let codecName = Self.codecDisplayName(videoFormat: videoFormat, hdrActive: hdrEnabled)
        let snapshot = VideoMetricsSnapshot(
            width: width,
            height: height,
            codecName: codecName,
            receivedFPS: lastReceivedFPS,
            renderedFPS: lastRenderedFPS,
            decodeLatencyMs: smoothedDecodeMs,
            hostLatencyMs: lastHostLatencyMs,
            droppedFrames: droppedFrameCount,
            totalFrames: totalFrameCount,
            isHDRActive: hdrEnabled,
            isSlowConnection: slowConnection
        )
        let callback = _onMetrics
        if let callback {
            DispatchQueue.main.async {
                callback(snapshot)
            }
        }
    }

    private static func codecDisplayName(videoFormat: Int32, hdrActive: Bool) -> String {
        if (videoFormat & VIDEO_FORMAT_MASK_AV1) != 0 {
            if (videoFormat & VIDEO_FORMAT_MASK_10BIT) != 0 {
                return hdrActive ? "AV1 10-bit HDR" : "AV1 10-bit SDR"
            }
            return "AV1"
        }
        if (videoFormat & VIDEO_FORMAT_MASK_H265) != 0 {
            if (videoFormat & VIDEO_FORMAT_MASK_10BIT) != 0 {
                return hdrActive ? "HEVC 10-bit HDR" : "HEVC 10-bit SDR"
            }
            return "HEVC"
        }
        return "H.264"
    }

    private func teardownLocked() -> VTDecompressionSession? {
        let oldSession = decompressionSession
        decompressionSession = nil
        sessionIs10Bit = false
        sessionIsFullRange = false
        formatDescription = nil
        parameterSets.removeAll()
        needsIDR = true
        recoveryPolicy = VideoDecodeRecoveryPolicy(rfiEnabled: false)
        timebaseAligned = false
        hdrEnabled = false
        masteringDisplayColorVolume = nil
        contentLightLevelInfo = nil
        if let activeReceiver = videoReceiver {
            activeReceiver.flush()
        }
        if let layer = attachedLayer {
            DispatchQueue.main.async {
                layer.preferredDynamicRange = .standard
            }
        }
        return oldSession
    }

    public static func splitAnnexBNALUs(_ data: Data) -> [Data] {
        let bytes = Array(data)
        let count = bytes.count
        var nalus: [Data] = []
        var i = 0
        var naluStart: Int?

        while i < count {
            var startCodeLen = 0
            if i + 3 < count && bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 0 && bytes[i + 3] == 1 {
                startCodeLen = 4
            } else if i + 2 < count && bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 1 {
                startCodeLen = 3
            }

            if startCodeLen > 0 {
                if let start = naluStart, i > start {
                    nalus.append(Data(bytes[start..<i]))
                }
                i += startCodeLen
                naluStart = i
            } else {
                i += 1
            }
        }

        if let start = naluStart, count > start {
            nalus.append(Data(bytes[start..<count]))
        } else if naluStart == nil && count > 0 {
            nalus.append(data)
        }

        return nalus
    }

    private static func packLengthPrefixedNALUs(_ nalus: [Data]) -> Data {
        let totalBytes = nalus.reduce(0) { $0 + 4 + $1.count }
        var out = Data(capacity: totalBytes)
        for nalu in nalus {
            var bigEndianLength = UInt32(nalu.count).bigEndian
            withUnsafeBytes(of: &bigEndianLength) { out.append(contentsOf: $0) }
            out.append(nalu)
        }
        return out
    }

    private static func makeEncodedSampleBuffer(
        payload: Data,
        formatDescription: CMVideoFormatDescription,
        rtpTimestamp: UInt32
    ) -> CMSampleBuffer? {
        var blockBuffer: CMBlockBuffer?
        let createStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: payload.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: payload.count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard createStatus == kCMBlockBufferNoErr, let blockBuffer else { return nil }

        let copyStatus = payload.withUnsafeBytes { rawBuf -> OSStatus in
            guard let base = rawBuf.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: payload.count
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else { return nil }

        var sampleSize = payload.count
        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMTime(value: CMTimeValue(rtpTimestamp), timescale: 90_000),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr else { return nil }
        return sampleBuffer
    }
}
