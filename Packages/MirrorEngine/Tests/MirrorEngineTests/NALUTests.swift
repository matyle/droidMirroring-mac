import XCTest
import CoreMedia
@testable import MirrorEngine

final class NALUTests: XCTestCase {
  // MARK: Annex-B -> AVCC (the decoder's product path)

  func test_avcc_singleNAL_fourByteStartCode() throws {
    XCTAssertEqual(try avcc([0, 0, 0, 1, 0xAA, 0xBB, 0xCC]), [0, 0, 0, 3, 0xAA, 0xBB, 0xCC])
  }

  func test_avcc_singleNAL_threeByteStartCode() throws {
    XCTAssertEqual(try avcc([0, 0, 1, 0xAA, 0xBB]), [0, 0, 0, 2, 0xAA, 0xBB])
  }

  func test_avcc_multipleNALs_mixedStartCodes() throws {
    let input: [UInt8] = [0, 0, 0, 1, 0x40, 0x01, 0, 0, 1, 0x42, 0x02, 0x03, 0, 0, 0, 1, 0x44]
    XCTAssertEqual(try avcc(input), [
      0, 0, 0, 2, 0x40, 0x01,
      0, 0, 0, 3, 0x42, 0x02, 0x03,
      0, 0, 0, 1, 0x44,
    ])
  }

  func test_avcc_emulationPreventionBytesStayInPayload() throws {
    // 00 00 03 01 inside the body is an escaped 00 00 01, not a start code.
    let body: [UInt8] = [0x26, 0x00, 0x00, 0x03, 0x01, 0x00, 0x00, 0x03, 0x00, 0x7F]
    XCTAssertEqual(try avcc([0, 0, 0, 1] + body), [0, 0, 0, UInt8(body.count)] + body)
  }

  func test_avcc_trailingZerosAreTrimmed() throws {
    // trailing_zero_8bits after the first NAL and at the end of the packet.
    let input: [UInt8] = [0, 0, 1, 0xAA, 0x10, 0, 0, 0, 0, 1, 0xBB, 0, 0]
    XCTAssertEqual(try avcc(input), [0, 0, 0, 2, 0xAA, 0x10, 0, 0, 0, 1, 0xBB])
  }

  func test_avcc_bytesBeforeFirstStartCodeAreIgnored() throws {
    XCTAssertEqual(try avcc([0x99, 0x98, 0, 0, 1, 0xAA]), [0, 0, 0, 1, 0xAA])
  }

  func test_avcc_emptyAndStartCodeOnlyInputsProduceNoBuffer() throws {
    XCTAssertNil(try NALU.avccBlockBuffer(annexB: Data()))
    XCTAssertNil(try NALU.avccBlockBuffer(annexB: Data([0, 0])))
    XCTAssertNil(try NALU.avccBlockBuffer(annexB: Data([0, 0, 0, 1])))
    XCTAssertNil(try NALU.avccBlockBuffer(annexB: Data([0, 0, 1, 0, 0, 1, 0])))
    XCTAssertNil(try NALU.avccBlockBuffer(annexB: Data([0xAA, 0xBB, 0xCC])))
  }

  func test_avcc_respectsDataSliceOffset() throws {
    let backing = Data([0xFF, 0xFF, 0, 0, 1, 0xAA, 0xBB, 0xFF])
    let slice = backing[2..<7]
    let block = try XCTUnwrap(try NALU.avccBlockBuffer(annexB: slice))
    XCTAssertEqual(bytes(of: block), [0, 0, 0, 2, 0xAA, 0xBB])
  }

  func test_avcc_largeKeyframeMatchesIndependentReference() throws {
    let frame = SyntheticFrame.hevcKeyframe(idrBytes: 256 * 1024)
    XCTAssertEqual(try avcc(frame.annexB), frame.expectedAVCC)
  }

  // MARK: parameter sets

  func test_parameterSets_hevcExtractsVpsSpsPps() {
    let vps: [UInt8] = [0x40, 0x01, 0x0C]
    let sps: [UInt8] = [0x42, 0x01, 0x01, 0x00, 0x00, 0x03, 0x00, 0x90]
    let pps: [UInt8] = [0x44, 0x01, 0xC1]
    let idr: [UInt8] = [0x26, 0x01, 0xAF]
    let sc4: [UInt8] = [0, 0, 0, 1]
    let sc3: [UInt8] = [0, 0, 1]
    var packet: [UInt8] = []
    packet.append(contentsOf: sc4 + vps)
    packet.append(contentsOf: sc4 + sps)
    packet.append(contentsOf: sc3 + pps)
    packet.append(contentsOf: sc3 + idr)
    let sets = NALU.parameterSets(annexB: Data(packet), codec: .h265)
    XCTAssertEqual(sets, NALU.ParameterSets(vps: Data(vps), sps: Data(sps), pps: Data(pps)))
  }

  func test_parameterSets_h264ExtractsSpsPpsOnly() {
    let sps: [UInt8] = [0x67, 0x64, 0x00, 0x1F]
    let pps: [UInt8] = [0x68, 0xEE, 0x3C, 0x80]
    let sei: [UInt8] = [0x06, 0x05]
    let sc4: [UInt8] = [0, 0, 0, 1]
    let sc3: [UInt8] = [0, 0, 1]
    var packet: [UInt8] = []
    packet.append(contentsOf: sc4 + sps)
    packet.append(contentsOf: sc4 + pps)
    packet.append(contentsOf: sc3 + sei)
    let sets = NALU.parameterSets(annexB: Data(packet), codec: .h264)
    XCTAssertEqual(sets, NALU.ParameterSets(vps: nil, sps: Data(sps), pps: Data(pps)))
  }

  func test_parameterSets_missingSetsAreNil() {
    let packet: [UInt8] = [0, 0, 0, 1, 0x42, 0x01]
    XCTAssertEqual(
      NALU.parameterSets(annexB: Data(packet), codec: .h265),
      NALU.ParameterSets(vps: nil, sps: Data([0x42, 0x01]), pps: nil)
    )
  }

  // MARK: NAL type helpers

  func test_hevcType() {
    XCTAssertEqual(NALU.hevcType(of: Data([0x40, 0x01])), 32)
    XCTAssertEqual(NALU.hevcType(of: Data([0x42, 0x01])), 33)
    XCTAssertEqual(NALU.hevcType(of: Data()), 0)
  }

  func test_avcType() {
    XCTAssertEqual(NALU.avcType(of: Data([0x67])), 7)
    XCTAssertEqual(NALU.avcType(of: Data([0x68])), 8)
  }

  // MARK: helpers

  private func avcc(_ input: [UInt8]) throws -> [UInt8] {
    let block = try XCTUnwrap(try NALU.avccBlockBuffer(annexB: Data(input)))
    return bytes(of: block)
  }
}

func bytes(of block: CMBlockBuffer) -> [UInt8] {
  let length = CMBlockBufferGetDataLength(block)
  var out = [UInt8](repeating: 0, count: length)
  let status = out.withUnsafeMutableBytes {
    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
  }
  precondition(status == kCMBlockBufferNoErr)
  return out
}

/// A synthetic HEVC keyframe (VPS, SPS, PPS, one IDR slice) built NAL by NAL, so the
/// expected AVCC bytes come from construction rather than from the converter under test.
struct SyntheticFrame {
  let annexB: [UInt8]
  let expectedAVCC: [UInt8]

  static func hevcKeyframe(idrBytes: Int) -> SyntheticFrame {
    var rng = SplitMix64(seed: 0x5EED)
    let nals: [[UInt8]] = [
      [0x40, 0x01, 0x0C, 0x01, 0xFF, 0xFF],
      [0x42, 0x01, 0x01, 0x01, 0x60, 0x00, 0x00, 0x03, 0x00, 0x90],
      [0x44, 0x01, 0xC1, 0x72, 0xB4],
      [0x26, 0x01] + escaped((0..<idrBytes).map { _ in UInt8(truncatingIfNeeded: rng.next()) }),
    ]
    var annexB: [UInt8] = []
    var avcc: [UInt8] = []
    for (i, nal) in nals.enumerated() {
      annexB += (i % 2 == 0 ? [0, 0, 0, 1] : [0, 0, 1]) + nal
      let n = UInt32(nal.count)
      avcc += [UInt8(n >> 24), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)] + nal
    }
    return SyntheticFrame(annexB: annexB, expectedAVCC: avcc)
  }

  /// Applies emulation prevention (inserts 03 after 00 00 when the next byte is <= 03)
  /// and ends the payload with a non-zero byte, as a real encoder's output would.
  private static func escaped(_ raw: [UInt8]) -> [UInt8] {
    var out: [UInt8] = []
    out.reserveCapacity(raw.count + raw.count / 64)
    var zeros = 0
    for b in raw {
      if zeros >= 2, b <= 3 {
        out.append(3)
        zeros = 0
      }
      out.append(b)
      zeros = b == 0 ? zeros + 1 : 0
    }
    out.append(0x80)
    return out
  }
}

struct SplitMix64 {
  private var state: UInt64
  init(seed: UInt64) { state = seed }
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}
