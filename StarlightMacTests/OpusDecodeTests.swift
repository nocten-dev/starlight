import AudioToolbox
import AVFoundation
import StarlightCore
import XCTest

final class OpusDecodeTests: XCTestCase {
    private static let packetFrames = 240

    func testEveryPacketInAStreamDecodesToSound() throws {
        let packets = try encodeTone(packetCount: 200)
        let format = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false
        ))
        var input = Self.opusDescription
        var created: AudioConverterRef?
        XCTAssertEqual(AudioConverterNew(&input, format.streamDescription, &created), noErr)
        let converter = try XCTUnwrap(created)
        defer { AudioConverterDispose(converter) }

        for (index, packet) in packets.enumerated() {
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Self.packetFrames)))
            XCTAssertTrue(AVAudioEngineOpusBackend.decodePacket(
                converter: converter, packet: packet, frameCount: AVAudioFrameCount(Self.packetFrames),
                channelCount: 2, into: buffer
            ), "packet \(index)")
            guard index > 10 else { continue }
            XCTAssertEqual(Int(buffer.frameLength), Self.packetFrames)
            let samples = UnsafeBufferPointer(start: buffer.floatChannelData?[0], count: Int(buffer.frameLength))
            XCTAssertGreaterThan(samples.map(abs).max() ?? 0, 0.3, "packet \(index) is silent")
        }
    }

    private static let opusDescription = AudioStreamBasicDescription(
        mSampleRate: 48_000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
        mFramesPerPacket: UInt32(packetFrames), mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0
    )

    private final class Tone {
        var frame = 0
        let scratch = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
        deinit { scratch.deallocate() }
    }

    private func encodeTone(packetCount: Int) throws -> [Data] {
        var pcm = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8,
            mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0
        )
        var opus = Self.opusDescription
        var created: AudioConverterRef?
        XCTAssertEqual(AudioConverterNew(&pcm, &opus, &created), noErr)
        let encoder = try XCTUnwrap(created)
        defer { AudioConverterDispose(encoder) }

        let supply: AudioConverterComplexInputDataProc = { _, count, data, _, context in
            let tone = Unmanaged<Tone>.fromOpaque(context!).takeUnretainedValue()
            let frames = min(Int(count.pointee), 2048)
            for index in 0..<frames {
                let value = Float(sin(Double(tone.frame + index) * 2 * .pi * 440 / 48_000)) * 0.5
                tone.scratch[index * 2] = value
                tone.scratch[index * 2 + 1] = value
            }
            tone.frame += frames
            count.pointee = UInt32(frames)
            data.pointee.mBuffers = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(frames * 8), mData: tone.scratch)
            return noErr
        }

        let tone = Tone()
        return try (0..<packetCount).map { _ in
            var bytes = [UInt8](repeating: 0, count: 4000)
            let size = bytes.withUnsafeMutableBytes { raw -> Int in
                var produced: UInt32 = 1
                var description = AudioStreamPacketDescription()
                var list = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(raw.count), mData: raw.baseAddress)
                )
                let status = AudioConverterFillComplexBuffer(
                    encoder, supply, Unmanaged.passUnretained(tone).toOpaque(), &produced, &list, &description
                )
                return status == noErr && produced == 1 ? Int(list.mBuffers.mDataByteSize) : 0
            }
            return try XCTUnwrap(size > 0 ? Data(bytes.prefix(size)) : nil)
        }
    }
}
