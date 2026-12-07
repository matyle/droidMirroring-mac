import XCTest
import CoreMedia
@testable import MirrorEngine

/// Compares the single-copy Annex-B -> CMBlockBuffer conversion with the pipeline it
/// replaced (`LegacyAnnexB`). Numbers are only meaningful in a release build:
/// `swift test -c release -Xswiftc -enable-testing --filter AnnexBConversionBenchmark`
final class AnnexBConversionBenchmark: XCTestCase {
  private static let frame = Data(SyntheticFrame.hevcKeyframe(idrBytes: 2 * 1024 * 1024).annexB)
  private let iterations = 20

  func test_legacyAndCurrentProduceIdenticalBytes() throws {
    let current = try XCTUnwrap(try NALU.avccBlockBuffer(annexB: Self.frame))
    let legacy = try LegacyAnnexB.blockBuffer(annexB: Self.frame)
    XCTAssertEqual(bytes(of: current), bytes(of: legacy))
  }

  func test_measure_legacy_2MBKeyframe() {
    measure {
      for _ in 0..<iterations { _ = try? LegacyAnnexB.blockBuffer(annexB: Self.frame) }
    }
  }

  func test_measure_current_2MBKeyframe() {
    measure {
      for _ in 0..<iterations { _ = try? NALU.avccBlockBuffer(annexB: Self.frame) }
    }
  }
}

/// Verbatim copy of the pre-change conversion: split into per-NAL `Data`, concatenate
/// with length prefixes, then copy into a freshly allocated block.
private enum LegacyAnnexB {
  static func blockBuffer(annexB data: Data) throws -> CMBlockBuffer {
    let avcc = avccPayload(from: split(annexB: data))
    var blockBuffer: CMBlockBuffer?
    let bytes = UnsafeMutableRawPointer.allocate(byteCount: avcc.count, alignment: 1)
    avcc.copyBytes(to: bytes.assumingMemoryBound(to: UInt8.self), count: avcc.count)
    let status = CMBlockBufferCreateWithMemoryBlock(
      allocator: kCFAllocatorDefault, memoryBlock: bytes, blockLength: avcc.count,
      blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
      dataLength: avcc.count, flags: 0, blockBufferOut: &blockBuffer
    )
    guard status == noErr, let bb = blockBuffer else {
      bytes.deallocate()
      throw NSError(domain: "LegacyAnnexB", code: Int(status))
    }
    return bb
  }

  static func split(annexB data: Data) -> [Data] {
    var nalus: [Data] = []
    let bytes = [UInt8](data)
    var i = 0
    var naluStart = -1
    while i < bytes.count {
      let scLen = startCodeLength(at: i, bytes: bytes)
      if scLen > 0 {
        if naluStart >= 0 { nalus.append(Data(bytes[naluStart..<i])) }
        i += scLen
        naluStart = i
      } else {
        i += 1
      }
    }
    if naluStart >= 0, naluStart < bytes.count {
      nalus.append(Data(bytes[naluStart..<bytes.count]))
    }
    return nalus
  }

  static func avccPayload(from nalus: [Data]) -> Data {
    var out = Data()
    out.reserveCapacity(nalus.reduce(0) { $0 + 4 + $1.count })
    for nal in nalus {
      var len = UInt32(nal.count).bigEndian
      withUnsafeBytes(of: &len) { out.append(contentsOf: $0) }
      out.append(nal)
    }
    return out
  }

  static func startCodeLength(at i: Int, bytes: [UInt8]) -> Int {
    if i + 3 < bytes.count, bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 0, bytes[i + 3] == 1 {
      return 4
    }
    if i + 2 < bytes.count, bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 {
      return 3
    }
    return 0
  }
}
