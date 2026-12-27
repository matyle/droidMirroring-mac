import Foundation
import SharedModels

/// adb sync wire protocol.
///
/// Once the parent connection has sent `sync:` and read OKAY, every subsequent
/// message is framed as:
///   [4-byte ASCII id][4-byte LE u32 length][length bytes payload]
///
/// IMPORTANT: sync sub-protocol uses **little-endian** integers, *not* the ASCII
/// hex framing that the host service uses. Get this wrong and you'll spend an
/// afternoon staring at a hex dump.
///
/// Reference: https://android.googlesource.com/platform/system/core/+/master/adb/SYNC.TXT
public enum SyncCommand: String, Sendable {
  case stat = "STAT"   // stat one path
  case list = "LIST"   // list directory entries
  case send = "SEND"   // upload file
  case recv = "RECV"   // download file
  case data = "DATA"   // chunk of file contents (used within send/recv)
  case done = "DONE"   // end of stream marker (also: last-chunk for SEND with mtime)
  case okay = "OKAY"   // SEND finished ok
  case fail = "FAIL"   // error, followed by message
  case dent = "DENT"   // one LIST entry
  case quit = "QUIT"   // end sync session
}

public struct SyncEntry: Sendable, Equatable {
  public let mode: UInt32
  public let size: UInt32
  public let mtime: UInt32
  public let name: String

  public var isDirectory: Bool { (mode & 0o170000) == 0o040000 }
  public var isFile: Bool { (mode & 0o170000) == 0o100000 }
  public var isSymlink: Bool { (mode & 0o170000) == 0o120000 }

  public init(mode: UInt32, size: UInt32, mtime: UInt32, name: String) {
    self.mode = mode
    self.size = size
    self.mtime = mtime
    self.name = name
  }
}

/// Reports bytes transferred / total during sync recv/send.
/// `total` is nil when we don't know up-front (rare — STAT before recv gives it).
public typealias SyncProgress = @Sendable (_ bytes: UInt64, _ total: UInt64?) -> Void

/// Share a short interactive budget between input and bulk sync on the same
/// ADB transport. Never delay control messages, sync metadata or small files.
// All mutable state is protected by the instance lock across callback threads.
public final class SyncTraffic: @unchecked Sendable {
  public static let shared = SyncTraffic()
  private let lock = NSLock()
  private var activeUntil = [String:Double]()
  private init() {}

  public func noteInput(serial:String) {
    let now=ProcessInfo.processInfo.systemUptime
    lock.withLock {
      if activeUntil.count > 16 {activeUntil=activeUntil.filter { $0.value>now }}
      activeUntil[serial]=now+0.55
    }
  }
  func active(_ serial:String, at now:Double) -> Bool {
    lock.withLock { (activeUntil[serial] ?? 0)>now }
  }
}

private struct SyncPacer {
  let serial:String?
  let download:Bool
  var mark:UInt64=0
  var last=ProcessInfo.processInfo.systemUptime
  mutating func pace(_ count:UInt64) async throws {
    guard let serial, count-mark>=128*1024 else {return}
    let now=ProcessInfo.processInfo.systemUptime
    if SyncTraffic.shared.active(serial,at:now) {
      let wireless=serial.contains(":") || serial.contains("._adb")
      // ADB downloads can burst at the device end before the host can
      // apply backpressure. Leave more headroom in that direction.
      let budget:Double = wireless ? 4 : (download ? 8 : 20)
      let target=Double(count-mark)/budget/1048576
      let wait=min(0.04,target-(now-last))
      if wait>0 {try await Task.sleep(for:.seconds(wait))}
    }
    mark=count
    last=ProcessInfo.processInfo.systemUptime
  }
}

/// ADB LIST replies are a stream of records, often hundreds per packet.
/// Consume all complete entries before scheduling the next network read.
struct SyncDirectoryReader {
  private var pending=Data()
  private(set) var entries=[SyncEntry]()
  mutating func feed(_ bytes:Data) throws -> Bool {
    guard !bytes.isEmpty else {throw DroidMirroringError.fileTransfer("incomplete directory listing")}
    pending.append(bytes)
    var cursor=0
    defer {if cursor>0 {pending.removeFirst(cursor)}}
    while pending.count-cursor>=8 {
      let offset=pending.startIndex+cursor
      func field(_ n:Int) -> UInt32 {
        pending.withUnsafeBytes{$0.loadUnaligned(fromByteOffset:cursor+n,as:UInt32.self)}.littleEndian
      }
      let id=field(0)
      if id==0x4c494146 { // FAIL
        let count=Int(field(4))
        guard count<=1048576 else {throw DroidMirroringError.adbProtocol("invalid LIST failure")}
        if pending.count-cursor<8+count {return false}
        let reason=String(decoding:pending[(offset+8)..<(offset+8+count)],as:UTF8.self)
        throw DroidMirroringError.adbProtocol("sync FAIL: "+reason)
      }
      guard id==0x454e4f44 || id==0x544e4544 else {throw DroidMirroringError.adbProtocol("unexpected LIST response")} // DONE or DENT
      guard pending.count-cursor>=20 else {return false}
      if id==0x454e4f44 {return true} // DONE
      let size=Int(field(16))
      guard size>0 && size<=65536 else {throw DroidMirroringError.adbProtocol("invalid LIST name")}
      guard pending.count-cursor>=20+size else {return false}
      let raw=pending[(offset+20)..<(offset+20+size)]
      if let name=String(data:raw,encoding:.utf8), name != ".", name != "..",
         !name.contains("/"), !name.contains("\0") {
        entries.append(SyncEntry(mode:field(4),size:field(8),mtime:field(12),name:name))
      }
      cursor+=20+size
    }
    return false
  }
}

/// High-level sync session bound to one device. Open with
/// `ADBClient.openSyncTransport(serial:)` → wrap in `SyncSession(connection:)`.
public actor SyncSession {
  private let conn: ADBConnection
  private var closed = false

  /// Max chunk size adb supports in a single DATA frame. Larger payloads must be
  /// split. The wire protocol caps this at 64 KiB on older devices; modern adb
  /// uses 1 MiB. Going with 64 KiB is the safe lowest common denominator.
  public static let maxChunk = 64 * 1024

  public init(connection: ADBConnection) {
    self.conn = connection
  }

  // MARK: LIST

  /// Enumerate one directory. Returns all `DENT` entries until the trailing `DONE`.
  /// Empty array == empty directory (server still sends DONE).
  public func list(_ remotePath: String) async throws -> [SyncEntry] {
    try await sendFrame(.list, payload: Data(remotePath.utf8))
    var reader=SyncDirectoryReader()
    while true {
      try Task.checkCancellation()
      let chunk=try await conn.readAvailable()
      if try reader.feed(chunk) {return reader.entries}
    }
  }

  /// Recursive variant — depth-first walk from `remotePath`. Yields every file +
  /// directory under it as `(relativePath, entry)` tuples, where `relativePath`
  /// is relative to the original path (e.g. `"sub/foo.jpg"`).
  ///
  /// Directories are yielded BEFORE their children so callers can `mkdir` first.
  public func listRecursive(_ remotePath: String) async throws -> [(String, SyncEntry)] {
    var results: [(String, SyncEntry)] = []
    try await walk(absolute: remotePath, relative: "", into: &results)
    return results
  }

  private func walk(absolute: String, relative: String, into results: inout [(String, SyncEntry)]) async throws {
    let entries = try await list(absolute)
    for entry in entries {
      let childRel = relative.isEmpty ? entry.name : "\(relative)/\(entry.name)"
      let childAbs = absolute.hasSuffix("/") ? "\(absolute)\(entry.name)" : "\(absolute)/\(entry.name)"
      results.append((childRel, entry))
      if entry.isDirectory {
        try await walk(absolute: childAbs, relative: childRel, into: &results)
      }
    }
  }

  // MARK: STAT

  public func stat(_ remotePath: String) async throws -> SyncEntry {
    try await sendFrame(.stat, payload: Data(remotePath.utf8))
    let id = try await readID()
    guard id == .stat else {
      throw DroidMirroringError.adbProtocol("STAT: unexpected id \(id.rawValue)")
    }
    let mode = try await readLEUInt32()
    let size = try await readLEUInt32()
    let mtime = try await readLEUInt32()
    let name = (remotePath as NSString).lastPathComponent
    return SyncEntry(mode: mode, size: size, mtime: mtime, name: name)
  }

  // MARK: RECV (pull)

  /// Download `remotePath` into `local` (atomic write via temp file then rename).
  /// Throws on protocol error or partial transfer.
  ///
  /// `total` is the expected size (from STAT) — pass it for percentage display.
  /// `progress` fires after every DATA chunk; the closure must be fast (no UI work).
  public func recv(
    _ remotePath: String,
    into local: URL,
    total: UInt64? = nil,
    progress: SyncProgress? = nil
  ) async throws {
    try Task.checkCancellation()
    let tmp = local.deletingLastPathComponent().appendingPathComponent(".droid-\(UUID().uuidString).partial")
    guard FileManager.default.createFile(atPath:tmp.path,contents:nil,attributes:[.posixPermissions:0o600]) else {throw DroidMirroringError.fileTransfer("cannot create partial file")}
    guard let handle = try? FileHandle(forWritingTo: tmp) else {
      try? FileManager.default.removeItem(at: tmp)
      throw DroidMirroringError.fileTransfer("cannot open \(tmp.path) for writing")
    }
    defer { try? handle.close(); try? FileManager.default.removeItem(at: tmp) }

    try await sendFrame(.recv, payload: Data(remotePath.utf8))
    var streamComplete = false
    defer {
      if !streamComplete {
        closed = true
        Task { await conn.close() }
      }
    }

    var pacer=SyncPacer(serial:progress == nil ? nil : conn.deviceSerial,download:true)
    var transferred: UInt64 = 0
    while true {
      try Task.checkCancellation()
      let id = try await readID()
      switch id {
      case .data:
        let len = try await readLEUInt32()
        guard len > 0 else { continue }
        let chunk = try await conn.readExact(Int(len))
        try handle.write(contentsOf: chunk)
        transferred += UInt64(chunk.count)
        progress?(transferred, total)
        try await pacer.pace(transferred)
      case .done:
        _ = try await conn.readExact(4)   // DONE has 4 zero bytes (no size field)
        streamComplete = true
        try handle.close()
        try Task.checkCancellation()
        // Legacy LIST and STAT report only 32 bits for files above 4 GiB.
        if let total, total != transferred && !(transferred > UInt32.max && transferred & 0xffff_ffff == total) {
          throw DroidMirroringError.fileTransfer("file size changed during transfer")
        }
        if rename(tmp.path,local.path) != 0 {
          throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO)
        }
        return
      case .fail:
        streamComplete = true
        try? handle.close()
        try? FileManager.default.removeItem(at: tmp)
        throw try await readFail()
      default:
        try? handle.close()
        try? FileManager.default.removeItem(at: tmp)
        throw DroidMirroringError.adbProtocol("RECV: unexpected id \(id.rawValue)")
      }
    }
  }

  // MARK: SEND (push)

  /// Upload `local` to `remotePath` with given POSIX `mode` (default 0644).
  /// Streams the file in <=64 KiB chunks then closes with DONE + mtime.
  public func send(
    _ local: URL,
    to remotePath: String,
    mode: UInt32 = 0o644,
    progress: SyncProgress? = nil
  ) async throws {
    // SEND header payload: "<path>,<mode-as-decimal>"
    let header = "\(remotePath),\(mode)"
    try Task.checkCancellation()

    let resolved = local.resolvingSymlinksInPath()
    guard let handle = try? FileHandle(forReadingFrom: resolved) else {
      throw DroidMirroringError.fileTransfer("cannot open \(local.path) for reading")
    }
    defer { try? handle.close() }

    try await sendFrame(.send, payload: Data(header.utf8))
    var streamComplete = false
    defer {
      if !streamComplete {
        closed = true
        Task { await conn.close() }
      }
    }
    let total = (try? FileManager.default.attributesOfItem(atPath: resolved.path)[.size] as? UInt64)
    var pacer=SyncPacer(serial:progress == nil ? nil : conn.deviceSerial,download:false)
    var transferred: UInt64 = 0
    while true {
      try Task.checkCancellation()
      let chunk = try handle.read(upToCount: Self.maxChunk) ?? Data()
      if chunk.isEmpty { break }
      try await sendFrame(.data, payload: chunk)
      transferred += UInt64(chunk.count)
      progress?(transferred, total)
      try await pacer.pace(transferred)
    }
    try Task.checkCancellation()
    if let total, transferred != total { throw DroidMirroringError.fileTransfer("source file changed during upload") }

    // DONE,<mtime>. mtime is encoded in the message's length field.
    let attrs = (try? FileManager.default.attributesOfItem(atPath: resolved.path)) ?? [:]
    let mtime = UInt32(clamping:Int64((attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? Date().timeIntervalSince1970))
    var header2 = Data(SyncCommand.done.rawValue.utf8)
    header2.appendLE(UInt32: mtime)
    try await conn.write(header2)

    let reply = try await readID()
    switch reply {
    case .okay:
      _ = try await conn.readExact(4)
      streamComplete = true
    case .fail:
      streamComplete = true
      throw try await readFail()
    default:
      throw DroidMirroringError.adbProtocol("SEND: unexpected reply \(reply.rawValue)")
    }
  }

  // MARK: QUIT

  public func quit() async throws {
    guard !closed else { return }
    try? await sendFrame(.quit, payload: Data())
    closed = true
    await conn.close()
  }

  // MARK: helpers — every sync frame is `id (4 ASCII) + LE u32 length + bytes`

  private func sendFrame(_ id: SyncCommand, payload: Data) async throws {
    var frame = Data(id.rawValue.utf8)
    frame.appendLE(UInt32: UInt32(payload.count))
    frame.append(payload)
    try await conn.write(frame)
  }

  private func readID() async throws -> SyncCommand {
    let raw = try await conn.readExact(4)
    guard let s = String(data: raw, encoding: .ascii),
          let cmd = SyncCommand(rawValue: s) else {
      throw DroidMirroringError.adbProtocol("sync: bad id bytes \(raw as NSData)")
    }
    return cmd
  }

  private func readLEUInt32() async throws -> UInt32 {
    let bytes = try await conn.readExact(4)
    return bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian
  }

  private func readUTF8(length: Int) async throws -> String {
    let bytes = try await conn.readExact(length)
    return String(data: bytes, encoding: .utf8) ?? ""
  }

  /// Read FAIL message body (already consumed the 4-byte FAIL id).
  private func readFail() async throws -> Error {
    let len = try await readLEUInt32()
    let msg = try await readUTF8(length: Int(len))
    return DroidMirroringError.adbProtocol("sync FAIL: \(msg)")
  }
}

// MARK: data helpers

internal extension Data {
  mutating func appendLE(UInt32 v: UInt32) {
    var le = v.littleEndian
    Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
  }
}
