import XCTest
import AudioToolbox
import AVFoundation
import ScrcpyClient
@testable import MirrorEngine

final class AudioRendererTests: XCTestCase {
  /// Regression test for #23: AudioConverter's input callback must NOT return
  /// `(0, noErr)` after supplying a single packet, otherwise macOS's Opus
  /// converter latches into EOF after packet 0 and outputs 0 frames for every
  /// subsequent packet.
  func test_opusDecodesMultipleConsecutivePackets() throws {
    let (cookie, packets) = try encodeSineWaveOpusPackets(count: 6)
    XCTAssertEqual(packets.count, 6)

    let renderer = try AudioRenderer(codec: .opus)
    // Config packet (OpusHead) produces no PCM yet.
    XCTAssertNil(try renderer.decode(packet: cookie, isConfig: true))

    for (idx, packet) in packets.enumerated() {
      let pcm = try renderer.decode(packet: packet, isConfig: false)
      let buffer = try XCTUnwrap(pcm, "Opus packet \(idx) decoded to nil (converter stuck in EOF?)")
      XCTAssertGreaterThan(buffer.frameLength, 0, "Opus packet \(idx) emitted 0 frames")

      // Verify non-silent audio on packets after the initial pre-skip ramp.
      if idx >= 1 {
        let ch0 = try XCTUnwrap(buffer.floatChannelData?[0])
        var peak: Float = 0
        for i in 0..<Int(buffer.frameLength) {
          peak = max(peak, abs(ch0[i]))
        }
        XCTAssertGreaterThan(peak, 0.1, "Opus packet \(idx) decoded to silence")
      }
    }
  }

  private func encodeSineWaveOpusPackets(count: Int) throws -> (cookie: Data, packets: [Data]) {
    let noMoreData: OSStatus = 0x6E6F6461
    var inAsbd = AudioStreamBasicDescription(
      mSampleRate: 48000,
      mFormatID: kAudioFormatLinearPCM,
      mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
      mBytesPerPacket: 8,
      mFramesPerPacket: 1,
      mBytesPerFrame: 8,
      mChannelsPerFrame: 2,
      mBitsPerChannel: 32,
      mReserved: 0
    )
    var outAsbd = AudioStreamBasicDescription(
      mSampleRate: 48000,
      mFormatID: kAudioFormatOpus,
      mFormatFlags: 0,
      mBytesPerPacket: 0,
      mFramesPerPacket: 960,
      mBytesPerFrame: 0,
      mChannelsPerFrame: 2,
      mBitsPerChannel: 0,
      mReserved: 0
    )
    var enc: AudioConverterRef?
    let st = AudioConverterNew(&inAsbd, &outAsbd, &enc)
    XCTAssertEqual(st, noErr)
    let encoder = try XCTUnwrap(enc)
    defer { AudioConverterDispose(encoder) }

    var packets: [Data] = []
    let framesPerPacket = 960
    for p in 0..<count {
      var pcm = [Float32](repeating: 0, count: framesPerPacket * 2)
      for i in 0..<framesPerPacket {
        let t = Double(p * framesPerPacket + i) / 48000.0
        let sample = Float32(sin(2.0 * .pi * 440.0 * t) * 0.5)
        pcm[i * 2] = sample
        pcm[i * 2 + 1] = sample
      }
      var outBuf = [UInt8](repeating: 0, count: 4000)
      var outPackets: UInt32 = 1
      var outDesc = AudioStreamPacketDescription()

      let status: OSStatus = pcm.withUnsafeMutableBytes { pcmRaw in
        outBuf.withUnsafeMutableBytes { outRaw in
          var outABL = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(
              mNumberChannels: 2,
              mDataByteSize: UInt32(outRaw.count),
              mData: outRaw.baseAddress
            )
          )
          var ctx = (pcmRaw.baseAddress!, UInt32(pcmRaw.count), false, noMoreData)
          return withUnsafeMutablePointer(to: &ctx) { ctxPtr in
            AudioConverterFillComplexBuffer(
              encoder,
              { _, ioNumPackets, ioData, _, userData in
                let ptr = userData!.assumingMemoryBound(
                  to: (UnsafeMutableRawPointer, UInt32, Bool, OSStatus).self
                )
                if ptr.pointee.2 {
                  ioNumPackets.pointee = 0
                  return ptr.pointee.3
                }
                let abl = UnsafeMutableAudioBufferListPointer(ioData)
                abl[0].mNumberChannels = 2
                abl[0].mDataByteSize = ptr.pointee.1
                abl[0].mData = ptr.pointee.0
                ioNumPackets.pointee = 960
                ptr.pointee.2 = true
                return noErr
              },
              ctxPtr,
              &outPackets,
              &outABL,
              &outDesc
            )
          }
        }
      }
      XCTAssertTrue(status == noErr || status == noMoreData, "Encode failed with \(status)")
      XCTAssertEqual(outPackets, 1)
      packets.append(Data(outBuf[0..<Int(outDesc.mDataByteSize)]))
    }

    // Standard 19-byte OpusHead magic cookie as sent by scrcpy-server.
    var cookie = Data("OpusHead".utf8)
    cookie.append(contentsOf: [
      1, 2,                   // version=1, channels=2
      0x38, 0x01,             // pre-skip = 312 (LE)
      0x80, 0xBB, 0x00, 0x00, // sample rate = 48000 (LE)
      0x00, 0x00,             // output gain = 0
      0,                      // channel mapping family = 0
    ])
    return (cookie, packets)
  }
}
