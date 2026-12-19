import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

struct VideoMetricsSnapshot: Sendable {
    let width: Int
    let height: Int
    let codecName: String
    let receivedFPS: Double
    let renderedFPS: Double
    let decodeLatencyMs: Double
}

final class VideoDecoder: @unchecked Sendable {
    private let lock = NSLock()
    private var renderer: AVSampleBufferVideoRenderer?

    private var videoFormat: Int32 = 0
    private var width: Int = 0
    private var height: Int = 0
    private var formatDescription: CMVideoFormatDescription?
    private var decompressionSession: VTDecompressionSession?
    private var parameterSets: [Int32: Data] = [:]
    private var needsIDR = true

    private var receivedFrameCount = 0
    private var renderedFrameCount = 0
    private var lastMetricsWindowTime = CFAbsoluteTimeGetCurrent()
    private var lastReceivedFPS: Double = 0
    private var lastRenderedFPS: Double = 0
    private var smoothedDecodeMs: Double = 0

    var onMetrics: ((VideoMetricsSnapshot) -> Void)?

    @MainActor
    func attach(displayLayer: AVSampleBufferDisplayLayer?) {
        let videoRenderer = displayLayer?.sampleBufferRenderer
        lock.lock()
        self.renderer = videoRenderer
        lock.unlock()
    }

    func setup(videoFormat: Int32, width: Int32, height: Int32) -> Int32 {
        lock.lock()
        defer { lock.unlock() }

        teardownLocked()
        self.videoFormat = videoFormat
        self.width = Int(width)
        self.height = Int(height)
        self.needsIDR = true
        self.receivedFrameCount = 0
        self.renderedFrameCount = 0
        self.lastMetricsWindowTime = CFAbsoluteTimeGetCurrent()
        self.lastReceivedFPS = 0
        self.lastRenderedFPS = 0
        self.smoothedDecodeMs = 0
        return 0
    }

    func cleanup() {
        lock.lock()
        teardownLocked()
        lock.unlock()
    }

    func submitDecodeUnit(_ decodeUnit: UnsafeMutablePointer<DECODE_UNIT>) -> Int32 {
        lock.lock()
        defer { lock.unlock() }

        let du = decodeUnit.pointee
        receivedFrameCount += 1
        updateMetricsWindowLocked()

        var pictureNALUs: [Data] = []
        var sawParameterSet = false

        var current = du.bufferList
        while let entryPtr = current {
            let entry = entryPtr.pointee
            if entry.length > 0, let rawData = entry.data {
                let data = Data(bytes: rawData, count: Int(entry.length))
                let nalus = Self.splitAnnexBNALUs(data)
                switch entry.bufferType {
                case BUFFER_TYPE_VPS, BUFFER_TYPE_SPS, BUFFER_TYPE_PPS:
                    if let nalu = nalus.first, !nalu.isEmpty {
                        parameterSets[entry.bufferType] = nalu
                        sawParameterSet = true
                    }
                default:
                    pictureNALUs.append(contentsOf: nalus)
                }
            }
            current = entry.next
        }

        if du.frameType == FRAME_TYPE_IDR && sawParameterSet {
            if !configureDecoderLocked() {
                needsIDR = true
                return DR_NEED_IDR
            }
            needsIDR = false
        }

        if needsIDR || decompressionSession == nil || formatDescription == nil {
            return DR_NEED_IDR
        }

        guard !pictureNALUs.isEmpty,
              let formatDesc = formatDescription,
              let session = decompressionSession else {
            return DR_OK
        }

        let avccPayload = Self.packLengthPrefixedNALUs(pictureNALUs)
        guard let sampleBuffer = Self.makeEncodedSampleBuffer(
            payload: avccPayload,
            formatDescription: formatDesc,
            rtpTimestamp: du.rtpTimestamp
        ) else {
            return DR_OK
        }

        let submitTime = CFAbsoluteTimeGetCurrent()
        let frameBox = DecodeFrameContext(decoder: self, submitTime: submitTime)
        let refCon = Unmanaged.passRetained(frameBox).toOpaque()

        var infoFlags = VTDecodeInfoFlags()
        let status = VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sampleBuffer,
            flags: [._EnableAsynchronousDecompression],
            frameRefcon: refCon,
            infoFlagsOut: &infoFlags
        )

        if status != noErr {
            Unmanaged<DecodeFrameContext>.fromOpaque(refCon).release()
            needsIDR = true
            return DR_NEED_IDR
        }

        return DR_OK
    }

    private func configureDecoderLocked() -> Bool {
        let isHEVC = (videoFormat & VIDEO_FORMAT_MASK_H265) != 0
        var newFormatDesc: CMVideoFormatDescription?

        if isHEVC {
            guard let vps = parameterSets[BUFFER_TYPE_VPS],
                  let sps = parameterSets[BUFFER_TYPE_SPS],
                  let pps = parameterSets[BUFFER_TYPE_PPS] else {
                return false
            }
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
                            extensions: nil,
                            formatDescriptionOut: &newFormatDesc
                        )
                    }
                }
            }
            guard status == noErr else { return false }
        } else {
            guard let sps = parameterSets[BUFFER_TYPE_SPS],
                  let pps = parameterSets[BUFFER_TYPE_PPS] else {
                return false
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
            guard status == noErr else { return false }
        }

        guard let formatDesc = newFormatDesc else { return false }
        formatDescription = formatDesc

        if let existing = decompressionSession,
           VTDecompressionSessionCanAcceptFormatDescription(existing, formatDescription: formatDesc) {
            return true
        }

        if let existing = decompressionSession {
            VTDecompressionSessionInvalidate(existing)
            decompressionSession = nil
        }

        let is10Bit = (videoFormat & VIDEO_FORMAT_MASK_10BIT) != 0
        let pixelFormat: OSType = is10Bit
            ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

        let decoderSpec: [CFString: Any] = [
            kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: true
        ]
        let destinationAttrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: pixelFormat,
            kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey: true
        ]

        var callbackRecord = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: videoToolboxOutputCallback,
            decompressionOutputRefCon: nil
        )

        var newSession: VTDecompressionSession?
        let createStatus = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDesc,
            decoderSpecification: decoderSpec as CFDictionary,
            imageBufferAttributes: destinationAttrs as CFDictionary,
            outputCallback: &callbackRecord,
            decompressionSessionOut: &newSession
        )

        guard createStatus == noErr, let session = newSession else {
            return false
        }

        VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        decompressionSession = session
        return true
    }

    fileprivate func handleDecodedFrame(
        imageBuffer: CVImageBuffer,
        presentationTimeStamp: CMTime,
        submitTime: CFAbsoluteTime
    ) {
        let decodeMs = max(0, (CFAbsoluteTimeGetCurrent() - submitTime) * 1000.0)

        var formatDesc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: imageBuffer,
            formatDescriptionOut: &formatDesc
        ) == noErr, let formatDesc else {
            return
        }

        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: presentationTimeStamp,
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: imageBuffer,
            formatDescription: formatDesc,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sampleBuffer else {
            return
        }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true) as? [NSMutableDictionary],
           let first = attachments.first {
            first[kCMSampleAttachmentKey_DisplayImmediately] = true
        }

        lock.lock()
        let activeRenderer = renderer
        renderedFrameCount += 1
        smoothedDecodeMs = smoothedDecodeMs == 0 ? decodeMs : (smoothedDecodeMs * 0.8 + decodeMs * 0.2)
        lock.unlock()

        guard let activeRenderer else { return }
        if activeRenderer.status == .failed {
            activeRenderer.flush()
            lock.lock()
            needsIDR = true
            lock.unlock()
        }
        if activeRenderer.isReadyForMoreMediaData {
            activeRenderer.enqueue(sampleBuffer)
        }
    }

    private func updateMetricsWindowLocked() {
        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = now - lastMetricsWindowTime
        guard elapsed >= 1.0 else { return }

        lastReceivedFPS = Double(receivedFrameCount) / elapsed
        lastRenderedFPS = Double(renderedFrameCount) / elapsed
        receivedFrameCount = 0
        renderedFrameCount = 0
        lastMetricsWindowTime = now

        let codecName: String
        if (videoFormat & VIDEO_FORMAT_MASK_H265) != 0 {
            codecName = (videoFormat & VIDEO_FORMAT_MASK_10BIT) != 0 ? "HEVC 10-bit" : "HEVC"
        } else {
            codecName = "H.264"
        }

        let snapshot = VideoMetricsSnapshot(
            width: width,
            height: height,
            codecName: codecName,
            receivedFPS: lastReceivedFPS,
            renderedFPS: lastRenderedFPS,
            decodeLatencyMs: smoothedDecodeMs
        )
        let callback = onMetrics
        if let callback {
            DispatchQueue.main.async {
                callback(snapshot)
            }
        }
    }

    private func teardownLocked() {
        if let session = decompressionSession {
            VTDecompressionSessionInvalidate(session)
            decompressionSession = nil
        }
        formatDescription = nil
        parameterSets.removeAll()
        needsIDR = true
        if let activeRenderer = renderer {
            activeRenderer.flush(removingDisplayedImage: true)
        }
    }

    static func splitAnnexBNALUs(_ data: Data) -> [Data] {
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

private final class DecodeFrameContext {
    weak var decoder: VideoDecoder?
    let submitTime: CFAbsoluteTime

    init(decoder: VideoDecoder, submitTime: CFAbsoluteTime) {
        self.decoder = decoder
        self.submitTime = submitTime
    }
}

private func videoToolboxOutputCallback(
    decompressionOutputRefCon: UnsafeMutableRawPointer?,
    sourceFrameRefCon: UnsafeMutableRawPointer?,
    status: OSStatus,
    infoFlags: VTDecodeInfoFlags,
    imageBuffer: CVImageBuffer?,
    presentationTimeStamp: CMTime,
    presentationDuration: CMTime
) {
    guard let sourceFrameRefCon else { return }
    let ctx = Unmanaged<DecodeFrameContext>.fromOpaque(sourceFrameRefCon).takeRetainedValue()
    guard status == noErr,
          !infoFlags.contains(.frameDropped),
          let imageBuffer,
          let decoder = ctx.decoder else {
        return
    }
    decoder.handleDecodedFrame(
        imageBuffer: imageBuffer,
        presentationTimeStamp: presentationTimeStamp,
        submitTime: ctx.submitTime
    )
}
