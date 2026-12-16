import Foundation
import Network
import SharedModels

/// One frame as delivered by scrcpy-server over the video socket.
///
/// Header layout (12 bytes, big-endian, scrcpy 4.x / 5.x):
///   bit 63     : SESSION (no payload; bytes 4-7 = width, bytes 8-11 = height)
///   bit 62     : CONFIG
///   bit 61     : KEY_FRAME
///   bits 60-0  : PTS in microseconds
///   bytes 8-11 : payload size (u32) for non-session packets
public struct VideoFrame: Sendable {
  public static let sessionFlag: UInt64  = 1 << 63
  public static let configFlag: UInt64   = 1 << 62
  public static let keyFrameFlag: UInt64 = 1 << 61
  public static let ptsMask: UInt64      = 0x1FFF_FFFF_FFFF_FFFF

  public let pts: UInt64          // microseconds; 0 for config/session packets
  public let isConfig: Bool
  public let isKeyframe: Bool
  public let payload: Data        // Annex-B NAL units (empty for session packets)
  /// Non-nil when this 12-byte header is a mid-stream session meta packet
  /// (e.g. phone rotation or Flex Virtual Display resize).
  public let sessionSize: (width: UInt32, height: UInt32)?
  public let isClientResize: Bool

  public init(
    pts: UInt64,
    isConfig: Bool,
    isKeyframe: Bool,
    payload: Data,
    sessionSize: (width: UInt32, height: UInt32)? = nil,
    isClientResize: Bool = false
  ) {
    self.pts = pts
    self.isConfig = isConfig
    self.isKeyframe = isKeyframe
    self.payload = payload
    self.sessionSize = sessionSize
    self.isClientResize = isClientResize
  }
}

/// Reads the scrcpy 3.x video framing protocol off an `NWConnection`.
/// Each call to `nextFrame()` reads one 12-byte header followed by `size` bytes of payload.
public actor VideoStream {
  private let conn: NWConnection

  public init(connection: NWConnection) {
    self.conn = connection
  }

  public func nextFrame() async throws -> VideoFrame {
    let header = try await readExact(12)
    let pts64 = header.subdata(in: 0..<8).withUnsafeBytes { $0.load(as: UInt64.self) }.bigEndian

    // Session meta packet (12 bytes total, no payload):
    //   bytes 0-3 : flags (bit 31 = 1, bit 0 = isClientResize)
    //   bytes 4-7 : new width (u32 BE)
    //   bytes 8-11: new height (u32 BE)
    if (pts64 & VideoFrame.sessionFlag) != 0 {
      let flags = UInt32(pts64 >> 32)
      let width = UInt32(pts64 & 0xFFFF_FFFF)
      let height = header.subdata(in: 8..<12).withUnsafeBytes { $0.load(as: UInt32.self) }.bigEndian
      return VideoFrame(
        pts: 0,
        isConfig: false,
        isKeyframe: false,
        payload: Data(),
        sessionSize: (width: width, height: height),
        isClientResize: (flags & 1) != 0
      )
    }

    let size = header.subdata(in: 8..<12).withUnsafeBytes { $0.load(as: UInt32.self) }.bigEndian
    let isConfig = (pts64 & VideoFrame.configFlag) != 0
    let isKey = (pts64 & VideoFrame.keyFrameFlag) != 0
    let pts = pts64 & VideoFrame.ptsMask

    let payload = try await readExact(Int(size))
    return VideoFrame(pts: pts, isConfig: isConfig, isKeyframe: isKey, payload: payload)
  }

  public func close() {
    conn.cancel()
  }

  private func readExact(_ count: Int) async throws -> Data {
    var acc = Data()
    acc.reserveCapacity(count)
    while acc.count < count {
      let want = count - acc.count
      let chunk: Data = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
        conn.receive(minimumIncompleteLength: 1, maximumLength: want) { data, _, isComplete, error in
          if let error { cont.resume(throwing: error); return }
          if let data, !data.isEmpty {
            cont.resume(returning: data); return
          }
          if isComplete {
            cont.resume(throwing: DroidMirroringError.scrcpyProtocol("video socket closed"))
            return
          }
          cont.resume(returning: Data())
        }
      }
      acc.append(chunk)
    }
    return acc
  }
}
