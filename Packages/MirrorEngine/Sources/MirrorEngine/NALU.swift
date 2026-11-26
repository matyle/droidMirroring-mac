import Foundation
import CoreMedia
import SharedModels

/// Annex-B byte-stream NAL unit utilities.
///
/// Annex-B separates NAL units with start codes `00 00 01` or `00 00 00 01`.
/// VideoToolbox wants AVCC instead: each NAL prefixed with its 4-byte big-endian length.
public enum NALU {
  /// Byte ranges of the NAL unit bodies in an Annex-B buffer, start codes excluded.
  ///
  /// Bytes before the first start code are ignored. Trailing `00` bytes are trimmed from
  /// each NAL: a NAL unit never ends in `00` (H.264 §7.4.1, H.265 §7.4.2), so they are
  /// `trailing_zero_8bits` or the leading zero of a 4-byte start code. Empty NALs are dropped.
  /// `00 00 03` emulation-prevention sequences are not start codes and stay in the body.
  public static func nalRanges(annexB bytes: UnsafeRawBufferPointer) -> [Range<Int>] {
    var ranges: [Range<Int>] = []
    let n = bytes.count
    guard n >= 3, let base = bytes.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
      return ranges
    }

    func appendNAL(_ start: Int, _ rawEnd: Int) {
      var end = rawEnd
      while end > start, base[end - 1] == 0 { end -= 1 }
      if end > start { ranges.append(start..<end) }
    }

    var naluStart = -1
    var i = 0
    while i + 2 < n {
      let third = base[i + 2]
      // A `00 00 01` starting at i, i+1 or i+2 needs base[i+2] to be 0 or 1.
      if third > 1 {
        i += 3
        continue
      }
      if third == 1, base[i] == 0, base[i + 1] == 0 {
        if naluStart >= 0 { appendNAL(naluStart, i) }
        i += 3
        naluStart = i
        continue
      }
      i += 1
    }
    if naluStart >= 0 { appendNAL(naluStart, n) }
    return ranges
  }

  /// Size of the AVCC encoding of `ranges`: a 4-byte length prefix plus the body per NAL.
  public static func avccLength(of ranges: [Range<Int>]) -> Int {
    ranges.reduce(0) { $0 + 4 + $1.count }
  }

  /// Writes the AVCC encoding of `ranges` (taken from `source`) into `dest`.
  /// `dest` must hold at least `avccLength(of: ranges)` bytes.
  public static func writeAVCC(
    from source: UnsafeRawBufferPointer,
    ranges: [Range<Int>],
    into dest: UnsafeMutableRawPointer
  ) {
    guard let src = source.baseAddress else { return }
    var offset = 0
    for r in ranges {
      dest.storeBytes(of: UInt32(r.count).bigEndian, toByteOffset: offset, as: UInt32.self)
      (dest + offset + 4).copyMemory(from: src + r.lowerBound, byteCount: r.count)
      offset += 4 + r.count
    }
  }

  /// Converts an Annex-B packet into a CMBlockBuffer holding its AVCC encoding,
  /// copying the payload exactly once. Returns nil when the packet contains no NAL units.
  public static func avccBlockBuffer(annexB packet: Data) throws -> CMBlockBuffer? {
    try packet.withUnsafeBytes { src -> CMBlockBuffer? in
      let ranges = nalRanges(annexB: src)
      let length = avccLength(of: ranges)
      guard length > 0 else { return nil }

      var block: CMBlockBuffer?
      var status = CMBlockBufferCreateWithMemoryBlock(
        allocator: kCFAllocatorDefault,
        memoryBlock: nil,
        blockLength: length,
        blockAllocator: kCFAllocatorDefault,
        customBlockSource: nil,
        offsetToData: 0,
        dataLength: length,
        flags: kCMBlockBufferAssureMemoryNowFlag,
        blockBufferOut: &block
      )
      guard status == kCMBlockBufferNoErr, let block else {
        throw DroidMirroringError.decoder("CMBlockBufferCreate status=\(status)")
      }
      var dataPointer: UnsafeMutablePointer<CChar>?
      status = CMBlockBufferGetDataPointer(
        block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: nil, dataPointerOut: &dataPointer
      )
      guard status == kCMBlockBufferNoErr, let dataPointer else {
        throw DroidMirroringError.decoder("CMBlockBufferGetDataPointer status=\(status)")
      }
      writeAVCC(from: src, ranges: ranges, into: UnsafeMutableRawPointer(dataPointer))
      return block
    }
  }

  /// Parameter-set NALs found in one config packet; nil for any set the packet did not carry.
  public struct ParameterSets: Equatable, Sendable {
    public var vps: Data?
    public var sps: Data?
    public var pps: Data?

    public init(vps: Data? = nil, sps: Data? = nil, pps: Data? = nil) {
      self.vps = vps
      self.sps = sps
      self.pps = pps
    }
  }

  /// Extracts VPS/SPS/PPS (HEVC) or SPS/PPS (H.264) NAL bodies from an Annex-B packet.
  /// When a type appears more than once, the last occurrence wins. `vps` is always nil for H.264.
  public static func parameterSets(annexB packet: Data, codec: VTDecoder.Codec) -> ParameterSets {
    packet.withUnsafeBytes { src in
      var sets = ParameterSets()
      guard let base = src.baseAddress else { return sets }
      for r in nalRanges(annexB: src) {
        let nal = Data(bytes: base + r.lowerBound, count: r.count)
        switch codec {
        case .h265:
          switch hevcType(of: nal) {
          case HEVCType.vpsNut.rawValue: sets.vps = nal
          case HEVCType.spsNut.rawValue: sets.sps = nal
          case HEVCType.ppsNut.rawValue: sets.pps = nal
          default: break
          }
        case .h264:
          switch avcType(of: nal) {
          case AVCType.sps.rawValue: sets.sps = nal
          case AVCType.pps.rawValue: sets.pps = nal
          default: break
          }
        }
      }
      return sets
    }
  }

  // MARK: HEVC NAL types (RFC 7798 §1.1.4)
  public enum HEVCType: UInt8 {
    case vpsNut = 32
    case spsNut = 33
    case ppsNut = 34
  }

  /// Extract the HEVC NAL unit type from the first byte: bits 1..6.
  public static func hevcType(of nal: Data) -> UInt8 {
    guard let first = nal.first else { return 0 }
    return (first >> 1) & 0x3F
  }

  // MARK: H.264 NAL types
  public enum AVCType: UInt8 {
    case sps = 7
    case pps = 8
  }

  public static func avcType(of nal: Data) -> UInt8 {
    guard let first = nal.first else { return 0 }
    return first & 0x1F
  }
}
