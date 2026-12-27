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
  private var buffer = Data()
  private var cursor = 0

  public init(connection: NWConnection) {
    self.conn = connection
  }

  public func nextFrame() async throws -> VideoFrame {
    let header = try await readExact(12)
    let (pts64, size): (UInt64, UInt32) = header.withUnsafeBytes { raw in
      (
        raw.loadUnaligned(fromByteOffset: 0, as: UInt64.self).bigEndian,
        raw.loadUnaligned(fromByteOffset: 8, as: UInt32.self).bigEndian
      )
    }

    // Session meta packet (12 bytes total, no payload):
    //   bytes 0-3 : flags (bit 31 = 1, bit 0 = isClientResize)
    //   bytes 4-7 : new width (u32 BE)
    //   bytes 8-11: new height (u32 BE)
    if (pts64 & VideoFrame.sessionFlag) != 0 {
      let flags = UInt32(pts64 >> 32)
      let width = UInt32(pts64 & 0xFFFF_FFFF)
      let height = size
      return VideoFrame(
        pts: 0,
        isConfig: false,
        isKeyframe: false,
        payload: Data(),
        sessionSize: (width: width, height: height),
        isClientResize: (flags & 1) != 0
      )
    }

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
    guard count > 0 else { return Data() }
    while buffer.count - cursor < count {
      if cursor > 0 {
        if cursor == buffer.count {
          buffer.removeAll(keepingCapacity: true)
        } else if cursor >= 65536 {
          buffer.removeFirst(cursor)
        }
        if buffer.isEmpty { cursor = 0 }
        else if cursor >= 65536 { cursor = 0 }
      }
      let needed = count - (buffer.count - cursor)
      let chunk: Data = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
        conn.receive(minimumIncompleteLength: needed, maximumLength: max(needed, 65536)) { data, _, isComplete, error in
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
      buffer.append(chunk)
    }
    let start = buffer.startIndex + cursor
    let slice = Data(buffer[start..<(start + count)])
    cursor += count
    if cursor == buffer.count {
      buffer.removeAll(keepingCapacity: true)
      cursor = 0
    }
    return slice
  }
}
