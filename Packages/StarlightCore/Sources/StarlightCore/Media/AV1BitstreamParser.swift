import CoreMedia
import Foundation

public struct AV1SequenceHeaderInfo: Equatable, Sendable {
    public let seqProfile: UInt8
    public let seqLevelIdx0: UInt8
    public let seqTier0: UInt8
    public let highBitdepth: Bool
    public let twelveBit: Bool
    public let monochrome: Bool
    public let chromaSubsamplingX: UInt8
    public let chromaSubsamplingY: UInt8
    public let chromaSamplePosition: UInt8
    public let bitDepth: Int
    public let colorPrimaries: UInt8
    public let transferCharacteristics: UInt8
    public let matrixCoefficients: UInt8
    public let colorRangeFull: Bool
    public let sequenceHeaderOBU: Data

    /// Builds an ISO BMFF av1C Codec Configuration Box (4-byte header + raw Sequence Header OBU).
    public func makeAV1CBox() -> Data {
        var box = Data(capacity: 4 + sequenceHeaderOBU.count)
        // Byte 0: marker (1) = 1, version (7) = 1
        box.append(0x81)
        // Byte 1: seq_profile (3) | seq_level_idx_0 (5)
        box.append(((seqProfile & 0x07) << 5) | (seqLevelIdx0 & 0x1F))
        // Byte 2: seq_tier_0 (1) | high_bitdepth (1) | twelve_bit (1) | monochrome (1)
        //       | chroma_subsampling_x (1) | chroma_subsampling_y (1) | chroma_sample_position (2)
        var byte2: UInt8 = 0
        byte2 |= (seqTier0 & 0x01) << 7
        byte2 |= (highBitdepth ? 1 : 0) << 6
        byte2 |= (twelveBit ? 1 : 0) << 5
        byte2 |= (monochrome ? 1 : 0) << 4
        byte2 |= (chromaSubsamplingX & 0x01) << 3
        byte2 |= (chromaSubsamplingY & 0x01) << 2
        byte2 |= (chromaSamplePosition & 0x03)
        box.append(byte2)
        // Byte 3: reserved (3) | initial_presentation_delay_present (1) | reserved (4)
        box.append(0x00)
        box.append(sequenceHeaderOBU)
        return box
    }
}

public enum AV1BitstreamParser {
    private static let obuTypeSequenceHeader: UInt8 = 1

    /// Scans an AV1 frame for an OBU_SEQUENCE_HEADER and parses its profile, bit depth, and color metadata.
    public static func parseSequenceHeader(from frameData: Data) -> AV1SequenceHeaderInfo? {
        let bytes = Array(frameData)
        var offset = 0

        while offset < bytes.count {
            let obuStart = offset
            let header = bytes[offset]
            offset += 1

            let obuForbidden = (header >> 7) & 0x01
            guard obuForbidden == 0 else { return nil }

            let obuType = (header >> 3) & 0x0F
            let hasExtension = ((header >> 2) & 0x01) != 0
            let hasSizeField = ((header >> 1) & 0x01) != 0

            if hasExtension {
                guard offset < bytes.count else { return nil }
                offset += 1
            }

            let payloadSize: Int
            if hasSizeField {
                guard let (size, consumed) = readLEB128(bytes, offset: offset) else { return nil }
                payloadSize = Int(size)
                offset += consumed
            } else {
                payloadSize = bytes.count - offset
            }

            guard offset + payloadSize <= bytes.count else { return nil }
            let payloadStart = offset
            let obuEnd = offset + payloadSize
            offset = obuEnd

            if obuType == obuTypeSequenceHeader {
                let payload = Array(bytes[payloadStart..<obuEnd])
                let rawOBU = Data(bytes[obuStart..<obuEnd])
                return parseSequenceHeaderPayload(payload, rawOBU: rawOBU)
            }
        }
        return nil
    }

    private static func readLEB128(_ bytes: [UInt8], offset: Int) -> (UInt64, Int)? {
        var value: UInt64 = 0
        for i in 0..<8 {
            guard offset + i < bytes.count else { return nil }
            let b = bytes[offset + i]
            value |= UInt64(b & 0x7F) << (i * 7)
            if (b & 0x80) == 0 {
                return (value, i + 1)
            }
        }
        return nil
    }

    private static func parseSequenceHeaderPayload(_ payload: [UInt8], rawOBU: Data) -> AV1SequenceHeaderInfo? {
        var reader = BitReader(bytes: payload)
        guard let seqProfile = reader.readUInt8(bits: 3),
              let _ = reader.readBool(), // still_picture
              let reducedStillPicture = reader.readBool() else {
            return nil
        }

        var seqLevelIdx0: UInt8 = 0
        var seqTier0: UInt8 = 0

        if reducedStillPicture {
            guard let level = reader.readUInt8(bits: 5) else { return nil }
            seqLevelIdx0 = level
        } else {
            guard let timingInfoPresent = reader.readBool() else { return nil }
            var decoderModelPresent = false
            var bufferDelayLengthMinus1: Int = 0
            if timingInfoPresent {
                guard reader.skip(bits: 64), // num_units_in_display_tick + time_scale
                      let equalPictureInterval = reader.readBool() else { return nil }
                if equalPictureInterval {
                    guard reader.skipUVLC() else { return nil }
                }
                guard let dmPresent = reader.readBool() else { return nil }
                decoderModelPresent = dmPresent
                if decoderModelPresent {
                    guard let bdl = reader.readBits(5) else { return nil }
                    bufferDelayLengthMinus1 = Int(bdl)
                    guard reader.skip(bits: 32 + 5 + 5) else { return nil }
                }
            }
            guard let initialDisplayDelayPresent = reader.readBool(),
                  let opCntMinus1 = reader.readBits(5) else { return nil }
            for i in 0...Int(opCntMinus1) {
                guard reader.skip(bits: 12), // operating_point_idc
                      let level = reader.readUInt8(bits: 5) else { return nil }
                var tier: UInt8 = 0
                if level > 7 {
                    guard let t = reader.readUInt8(bits: 1) else { return nil }
                    tier = t
                }
                if i == 0 {
                    seqLevelIdx0 = level
                    seqTier0 = tier
                }
                if decoderModelPresent {
                    guard let presentForOp = reader.readBool() else { return nil }
                    if presentForOp {
                        let n = bufferDelayLengthMinus1 + 1
                        guard reader.skip(bits: n + n + 1) else { return nil }
                    }
                }
                if initialDisplayDelayPresent {
                    guard let iddForOp = reader.readBool() else { return nil }
                    if iddForOp {
                        guard reader.skip(bits: 4) else { return nil }
                    }
                }
            }
        }

        guard let frameWidthBitsMinus1 = reader.readBits(4),
              let frameHeightBitsMinus1 = reader.readBits(4),
              reader.skip(bits: Int(frameWidthBitsMinus1) + 1),
              reader.skip(bits: Int(frameHeightBitsMinus1) + 1) else { return nil }

        if !reducedStillPicture {
            guard let frameIdPresent = reader.readBool() else { return nil }
            if frameIdPresent {
                guard reader.skip(bits: 4 + 3) else { return nil }
            }
        }

        // use_128x128_superblock, enable_filter_intra, enable_intra_edge_filter
        guard reader.skip(bits: 3) else { return nil }

        if !reducedStillPicture {
            // interintra, masked_compound, warped_motion, dual_filter, enable_order_hint
            guard reader.skip(bits: 4),
                  let enableOrderHint = reader.readBool() else { return nil }
            if enableOrderHint {
                guard reader.skip(bits: 2) else { return nil } // jnt_comp, ref_frame_mvs
            }
            guard let chooseScreenContent = reader.readBool() else { return nil }
            var forceScreenContent: UInt64 = 2
            if !chooseScreenContent {
                guard let fsc = reader.readBits(1) else { return nil }
                forceScreenContent = fsc
            }
            if forceScreenContent > 0 {
                guard let chooseIntegerMV = reader.readBool() else { return nil }
                if !chooseIntegerMV {
                    guard reader.skip(bits: 1) else { return nil }
                }
            }
            if enableOrderHint {
                guard reader.skip(bits: 3) else { return nil } // order_hint_bits_minus_1
            }
        }

        // enable_superres, enable_cdef, enable_restoration
        guard reader.skip(bits: 3) else { return nil }

        // color_config()
        guard let highBitdepth = reader.readBool() else { return nil }
        var twelveBit = false
        let bitDepth: Int
        if seqProfile == 2 && highBitdepth {
            guard let tb = reader.readBool() else { return nil }
            twelveBit = tb
            bitDepth = tb ? 12 : 10
        } else {
            bitDepth = highBitdepth ? 10 : 8
        }

        var monochrome = false
        if seqProfile != 1 {
            guard let mono = reader.readBool() else { return nil }
            monochrome = mono
        }

        guard let colorDescPresent = reader.readBool() else { return nil }
        var colorPrimaries: UInt8 = 2
        var transferCharacteristics: UInt8 = 2
        var matrixCoefficients: UInt8 = 2
        if colorDescPresent {
            guard let cp = reader.readUInt8(bits: 8),
                  let tc = reader.readUInt8(bits: 8),
                  let mc = reader.readUInt8(bits: 8) else { return nil }
            colorPrimaries = cp
            transferCharacteristics = tc
            matrixCoefficients = mc
        }

        var colorRangeFull = false
        var subsamplingX: UInt8 = 1
        var subsamplingY: UInt8 = 1
        var chromaSamplePosition: UInt8 = 0

        if monochrome {
            guard let cr = reader.readBool() else { return nil }
            colorRangeFull = cr
            subsamplingX = 1
            subsamplingY = 1
        } else if colorPrimaries == 1 && transferCharacteristics == 13 && matrixCoefficients == 0 {
            colorRangeFull = true
            subsamplingX = 0
            subsamplingY = 0
        } else {
            guard let cr = reader.readBool() else { return nil }
            colorRangeFull = cr
            if seqProfile == 0 {
                subsamplingX = 1
                subsamplingY = 1
            } else if seqProfile == 1 {
                subsamplingX = 0
                subsamplingY = 0
            } else if bitDepth == 12 {
                guard let sx = reader.readUInt8(bits: 1) else { return nil }
                subsamplingX = sx
                if sx != 0 {
                    guard let sy = reader.readUInt8(bits: 1) else { return nil }
                    subsamplingY = sy
                } else {
                    subsamplingY = 0
                }
            } else {
                subsamplingX = 1
                subsamplingY = 0
            }
            if subsamplingX == 1 && subsamplingY == 1 {
                guard let csp = reader.readUInt8(bits: 2) else { return nil }
                chromaSamplePosition = csp
            }
        }

        return AV1SequenceHeaderInfo(
            seqProfile: seqProfile,
            seqLevelIdx0: seqLevelIdx0,
            seqTier0: seqTier0,
            highBitdepth: highBitdepth,
            twelveBit: twelveBit,
            monochrome: monochrome,
            chromaSubsamplingX: subsamplingX,
            chromaSubsamplingY: subsamplingY,
            chromaSamplePosition: chromaSamplePosition,
            bitDepth: bitDepth,
            colorPrimaries: colorPrimaries,
            transferCharacteristics: transferCharacteristics,
            matrixCoefficients: matrixCoefficients,
            colorRangeFull: colorRangeFull,
            sequenceHeaderOBU: rawOBU
        )
    }
}

private struct BitReader {
    let bytes: [UInt8]
    var bitOffset: Int = 0

    mutating func readBool() -> Bool? {
        guard let v = readBits(1) else { return nil }
        return v != 0
    }

    mutating func readUInt8(bits: Int) -> UInt8? {
        guard let v = readBits(bits) else { return nil }
        return UInt8(truncatingIfNeeded: v)
    }

    mutating func readBits(_ count: Int) -> UInt64? {
        guard count >= 0, count <= 64, bitOffset + count <= bytes.count * 8 else {
            return nil
        }
        var value: UInt64 = 0
        for _ in 0..<count {
            let byteIndex = bitOffset >> 3
            let shift = 7 - (bitOffset & 7)
            let bit = (bytes[byteIndex] >> shift) & 1
            value = (value << 1) | UInt64(bit)
            bitOffset += 1
        }
        return value
    }

    mutating func skip(bits: Int) -> Bool {
        guard bits >= 0, bitOffset + bits <= bytes.count * 8 else { return false }
        bitOffset += bits
        return true
    }

    mutating func skipUVLC() -> Bool {
        var leadingZeros = 0
        while true {
            guard let done = readBool() else { return false }
            if done { break }
            leadingZeros += 1
            if leadingZeros >= 32 { return true }
        }
        return skip(bits: leadingZeros)
    }
}
