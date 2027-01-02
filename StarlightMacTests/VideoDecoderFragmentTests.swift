import AVFoundation
import CoreMedia
import StarlightCore
import VideoToolbox
import XCTest
@testable import Starlight

/// Feeds the decoder the way moonlight-common-c does: parameter sets as their own buffers,
/// picture data as one buffer per network packet.
final class VideoDecoderFragmentTests: XCTestCase {
    private static let width: Int32 = 1280
    private static let height: Int32 = 720
    private static let packetSize = 1008

    private struct EncodedFrame {
        var parameterSets: [Data]
        var annexB: Data
    }

    func testHEVCFramesSpanningManyPacketsDecode() throws {
        try assertEveryFrameRenders(codec: kCMVideoCodecType_HEVC, format: Int32(VIDEO_FORMAT_H265))
    }

    func testH264FramesSpanningManyPacketsDecode() throws {
        try assertEveryFrameRenders(codec: kCMVideoCodecType_H264, format: Int32(VIDEO_FORMAT_H264))
    }

    func testStartCodeSplitAcrossPacketsStillSeparatesNALUs() {
        let first = Data([0, 0, 0, 1, 0x02, 0x01, 0xAA, 0, 0])
        let second = Data([1, 0x02, 0x01, 0xBB])
        XCTAssertEqual(
            VideoDecoder.splitAnnexBNALUs(first + second),
            [Data([0x02, 0x01, 0xAA]), Data([0x02, 0x01, 0xBB])]
        )
    }

    private func assertEveryFrameRenders(codec: CMVideoCodecType, format: Int32) throws {
        let frames = try encode(codec: codec, count: 30)
        XCTAssertTrue(
            frames.dropFirst().allSatisfy { $0.annexB.count > Self.packetSize * 3 },
            "frames must span several packets for this test to mean anything"
        )

        let decoder = VideoDecoder()
        let reported = expectation(description: "metrics")
        reported.assertForOverFulfill = false
        nonisolated(unsafe) var snapshot: VideoMetricsSnapshot?
        decoder.onMetrics = { value in
            if snapshot == nil { snapshot = value }
            reported.fulfill()
        }
        XCTAssertEqual(decoder.setup(videoFormat: format, width: Self.width, height: Self.height), 0)

        for (index, frame) in frames.enumerated() {
            XCTAssertEqual(submit(frame, index: index, to: decoder), Int32(DR_OK), "frame \(index)")
            Thread.sleep(forTimeInterval: 0.01)
        }
        // The metrics window closes on the first frame submitted after a second.
        Thread.sleep(forTimeInterval: 1.1)
        _ = submit(frames[0], index: frames.count, to: decoder)
        wait(for: [reported], timeout: 5)
        decoder.cleanup()

        let result = try XCTUnwrap(snapshot)
        XCTAssertEqual(result.droppedFrames, 0)
        // Received counts the closing frame, which has not been decoded yet.
        XCTAssertEqual(
            result.renderedFPS / result.receivedFPS,
            Double(frames.count) / Double(frames.count + 1),
            accuracy: 0.001
        )
    }

    private func submit(_ frame: EncodedFrame, index: Int, to decoder: VideoDecoder) -> Int32 {
        var pieces: [(Data, Int32)] = []
        let types: [Int32] = frame.parameterSets.count == 3
            ? [Int32(BUFFER_TYPE_VPS), Int32(BUFFER_TYPE_SPS), Int32(BUFFER_TYPE_PPS)]
            : [Int32(BUFFER_TYPE_SPS), Int32(BUFFER_TYPE_PPS)]
        for (set, type) in zip(frame.parameterSets, types) {
            pieces.append((Data([0, 0, 0, 1]) + set, type))
        }
        for start in stride(from: 0, to: frame.annexB.count, by: Self.packetSize) {
            let end = min(start + Self.packetSize, frame.annexB.count)
            pieces.append((Data(frame.annexB[start..<end]), Int32(BUFFER_TYPE_PICDATA)))
        }

        let entries = UnsafeMutablePointer<LENTRY>.allocate(capacity: pieces.count)
        var storage: [UnsafeMutablePointer<CChar>] = []
        defer {
            storage.forEach { $0.deallocate() }
            entries.deallocate()
        }
        for (offset, piece) in pieces.enumerated() {
            let bytes = UnsafeMutablePointer<CChar>.allocate(capacity: piece.0.count)
            piece.0.withUnsafeBytes { UnsafeMutableRawPointer(bytes).copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            storage.append(bytes)
            var entry = LENTRY()
            entry.data = bytes
            entry.length = Int32(piece.0.count)
            entry.bufferType = piece.1
            entry.next = offset + 1 < pieces.count ? entries + offset + 1 : nil
            (entries + offset).initialize(to: entry)
        }

        var unit = DECODE_UNIT()
        unit.frameNumber = Int32(index + 1)
        unit.frameType = Int32(frame.parameterSets.isEmpty ? FRAME_TYPE_PFRAME : FRAME_TYPE_IDR)
        unit.rtpTimestamp = UInt32(index * 1500)
        unit.fullLength = Int32(pieces.reduce(0) { $0 + $1.0.count })
        unit.bufferList = entries
        return decoder.submitDecodeUnit(&unit)
    }

    private func encode(codec: CMVideoCodecType, count: Int) throws -> [EncodedFrame] {
        var created: VTCompressionSession?
        XCTAssertEqual(VTCompressionSessionCreate(
            allocator: nil, width: Self.width, height: Self.height, codecType: codec,
            encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &created
        ), noErr)
        let session = try XCTUnwrap(created)
        defer { VTCompressionSessionInvalidate(session) }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: 40_000_000 as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: 1000 as CFNumber)

        nonisolated(unsafe) var output: [CMSampleBuffer] = []
        for index in 0..<count {
            let image = try noiseImage(seed: UInt64(index + 1))
            XCTAssertEqual(VTCompressionSessionEncodeFrame(
                session, imageBuffer: image,
                presentationTimeStamp: CMTime(value: CMTimeValue(index), timescale: 60),
                duration: .invalid, frameProperties: nil, infoFlagsOut: nil
            ) { status, _, sample in
                if status == noErr, let sample { output.append(sample) }
            }, noErr)
            // One at a time, so output order needs no lock.
            XCTAssertEqual(VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid), noErr)
        }
        XCTAssertEqual(output.count, count)
        return try output.map { try annexBFrame(from: $0, codec: codec) }
    }

    private func noiseImage(seed: UInt64) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, Int(Self.width), Int(Self.height), kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &created
        )
        let buffer = try XCTUnwrap(created)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        var state = seed &* 0x9E37_79B9_7F4A_7C15
        for plane in 0..<2 {
            let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!
            let words = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane) / 8
            let pixels = base.assumingMemoryBound(to: UInt64.self)
            for word in 0..<words {
                state ^= state << 13
                state ^= state >> 7
                state ^= state << 17
                pixels[word] = (state & 0x3F3F_3F3F_3F3F_3F3F) | 0x4040_4040_4040_4040
            }
        }
        return buffer
    }

    private func annexBFrame(from sample: CMSampleBuffer, codec: CMVideoCodecType) throws -> EncodedFrame {
        let block = try XCTUnwrap(CMSampleBufferGetDataBuffer(sample))
        var avcc = Data(count: CMBlockBufferGetDataLength(block))
        let length = avcc.count
        XCTAssertEqual(avcc.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
        }, noErr)

        var annexB = Data()
        var offset = 0
        while offset + 4 <= avcc.count {
            let size = avcc[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
            annexB.append(contentsOf: [0, 0, 0, 1])
            annexB.append(avcc[offset + 4..<offset + 4 + size])
            offset += 4 + size
        }

        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let isKeyFrame = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
        guard isKeyFrame else { return EncodedFrame(parameterSets: [], annexB: annexB) }

        let description = try XCTUnwrap(CMSampleBufferGetFormatDescription(sample))
        let isHEVC = codec == kCMVideoCodecType_HEVC
        let sets = (0..<(isHEVC ? 3 : 2)).compactMap { index -> Data? in
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            let status = isHEVC
                ? CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                    description, parameterSetIndex: index, parameterSetPointerOut: &pointer,
                    parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
                : CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    description, parameterSetIndex: index, parameterSetPointerOut: &pointer,
                    parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            guard status == noErr, let pointer else { return nil }
            return Data(bytes: pointer, count: size)
        }
        return EncodedFrame(parameterSets: sets, annexB: annexB)
    }
}
