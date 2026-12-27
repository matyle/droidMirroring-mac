// No persistent media cache.
import Foundation
import ADBKit

struct AlbumItem: Identifiable, Sendable {
  let path: String
  let size: UInt64
  let modified: Int
  let video: Bool
  var id: String { path }
  let name: String
  let album: String
  // Resolve once while indexing, away from MainActor. Filtering and search
  // otherwise repeat an NSString path conversion for every item per edit.
  init(path: String, size: UInt64, modified: Int, video: Bool) {
    self.path = path
    self.size = size
    self.modified = modified
    self.video = video
    if let slash = path.lastIndex(of: "/") {
      name = String(path[path.index(after: slash)...])
      album = String(path[..<slash])
    } else {
      name = path
      album = ""
    }
  }
  var formattedSize: String { ByteCountFormatter.string(fromByteCount: Int64(clamping: size), countStyle: .file) }
}

actor AlbumService {
  let adb = ADBClient()
  private var binaryPreviews = true
  let serial: String
  init(_ serial: String) { self.serial = serial }
  static func parse(_ raw: String) -> [AlbumItem] {
    var index = AlbumIndex()
    index.append(Data(raw.utf8))
    return index.finish()
  }

  // A dedicated transport lets cancellation interrupt a blocked read. Keep
  // the rest of the ADB client and unrelated mirror/control streams alive.
  private func stream<T: Sendable>(_ command: String, raw: Bool = false,
                                    read: (ADBConnection) async throws -> T) async throws -> T {
    try Task.checkCancellation()
    let connection = ADBConnection()
    try await connection.open()
    return try await withTaskCancellationHandler {
      defer { Task { await connection.close() } }
      try Task.checkCancellation()
      try await connection.sendCommand("host:transport:\(serial)")
      try await connection.sendCommand((raw ? "exec:" : "shell:") + command)
      return try await read(connection)
    } onCancel: { Task { await connection.close() } }
  }

  func index(firstPage: (@MainActor @Sendable ([AlbumItem]) -> Void)? = nil) async throws -> [AlbumItem] {
    let query = "content query --uri content://media/external/file --projection media_type:_size:date_modified:_data --where 'media_type=1 OR media_type=3'"
    // Some OEM builds do not implement --sort. Only trust a sorted query
    // for early delivery, and retry without the flag if it returns no rows.
    for sort in [" --sort 'date_modified DESC'", ""] {
      let items = try await stream(query + sort) { connection in
        var index = AlbumIndex()
        var delivered = false
        while true {
          try Task.checkCancellation()
          let chunk = try await connection.readAvailable()
          if chunk.isEmpty { break }
          index.append(chunk)
          if !delivered, !sort.isEmpty, let firstPage, index.items.count >= 24 {
            try Task.checkCancellation()
            delivered = true
            await firstPage(Array(index.items.prefix(24)))
          }
        }
        try Task.checkCancellation()
        return index.finish()
      }
      if !items.isEmpty { return items }
    }
    // Some OEMs restrict shell access to MediaStore. List common folders only.
    var fallback = [AlbumItem]()
    for folder in ["DCIM/Camera","Pictures/Camera","Pictures/Screenshots","DCIM/Screenshots","DCIM","Movies"] {
      try Task.checkCancellation()
      let path = "/sdcard/" + folder
      let link = try await adb.openSyncTransport(serial:serial)
      let sync = SyncSession(connection:link)
      let entries = (try? await sync.list(path)) ?? []
      try? await sync.quit()
      for entry in entries where entry.isFile && !entry.name.hasPrefix(".") {
        let ext = (entry.name as NSString).pathExtension.lowercased()
        let video = ["mp4","mkv","mov","3gp","webm"].contains(ext)
        if video || ["jpg","jpeg","png","heif","heic","webp","gif","avif","dng"].contains(ext) {
          fallback.append(.init(path:path+"/"+entry.name,size:UInt64(entry.size),modified:Int(entry.mtime),video:video))
        }
      }
    }
    return fallback.sorted { $0.modified > $1.modified }
  }
  func previews(_ items:[AlbumItem], jar:URL,
                onPreview: (@MainActor @Sendable (String, Data) -> Void)? = nil) async throws -> [String:Data] {
    var result = [String:Data]()
    var start = 0
    while start < items.count {
      try Task.checkCancellation()
      // Keep within the ADB service string limit even for deep UTF-8 paths.
      var args = ""
      var end = start
      while end < items.count && end - start < 24 {
        let item = items[end]
        let arg = (item.video ? " v" : " i") + Data(item.path.utf8).base64EncodedString()
        if !args.isEmpty && args.utf8.count + arg.utf8.count > 30000 { break }
        guard arg.utf8.count <= 30000 else { throw CocoaError(.fileReadInvalidFileName) }
        args += arg
        end += 1
      }
      let batch = Array(items[start..<end])
      let frames: [String:Data]
      let raw = binaryPreviews
      do {
        frames = try await runPreview(batch, jar: jar, args: args, raw:raw, onPreview: onPreview)
      } catch {
        // Unsupported raw service or a vendor diagnostic before the first
        // binary header. Re-upload because the helper deletes itself on exit.
        try Task.checkCancellation()
        guard raw else { throw error }
        frames = try await runPreview(batch, jar: jar, args: args, raw:false, onPreview: onPreview)
        if !frames.isEmpty { binaryPreviews = false }
      }
      result.merge(frames) { _, latest in latest }
      start = end
    }
    return result
  }

  private func runPreview(_ items:[AlbumItem], jar:URL, args:String, raw:Bool,
                          onPreview: (@MainActor @Sendable (String, Data) -> Void)?) async throws -> [String:Data] {
    let temp = "/data/local/tmp/dmthumb-" + UUID().uuidString + ".jar"
    let link = try await adb.openSyncTransport(serial:serial)
    let sync = SyncSession(connection:link)
    do {
      try await sync.send(jar,to:temp,mode:0o400)
      try? await sync.quit()
      try Task.checkCancellation()
      let mode = raw ? " --binary" : ""
      let command = "trap 'rm -f \(temp)' EXIT; CLASSPATH=\(temp) app_process /system/bin AlbumThumb\(mode)\(args)"
      return try await stream(command, raw:raw) { connection in
        if raw {
          var result = [String:Data]()
          for (i,item) in items.enumerated() {
            try Task.checkCancellation()
            let header = try await connection.readExact(12)
            let count = try AlbumLines.jpegSize(header, expected:i)
            guard count > 0 else { continue }
            let data = try await connection.readExact(count)
            try Task.checkCancellation()
            result[item.id] = data
            await onPreview?(item.id,data)
          }
          // Let the shell run its cleanup trap before closing the transport.
          while !(try await connection.readAvailable()).isEmpty { try Task.checkCancellation() }
          return result
        }
        var lines = AlbumLines()
        var result = [String:Data]()
        while true {
          try Task.checkCancellation()
          let chunk = try await connection.readAvailable()
          let frames = lines.feed(chunk, eof:chunk.isEmpty).compactMap { row -> (String,Data)? in
            guard let (i, data) = AlbumLines.preview(row), items.indices.contains(i) else { return nil }
            return (items[i].id, data)
          }
          for (id, data) in frames {
            try Task.checkCancellation()
            result[id] = data
            await onPreview?(id, data)
          }
          if chunk.isEmpty { break }
        }
        return result
      }
    } catch {
      await link.close()
      let adb = self.adb, serial = self.serial
      Task.detached { _ = try? await adb.shell("rm -f \(temp)", serial: serial) }
      throw error
    }
  }
  func original(_ item:AlbumItem, into url:URL, progress:@escaping SyncProgress) async throws {
    try Task.checkCancellation()
    let link = try await adb.openSyncTransport(serial:serial)
    let sync = SyncSession(connection:link)
    let updates = AlbumProgress()
    try await withTaskCancellationHandler {
      do {
        try Task.checkCancellation()
        try await sync.recv(item.path, into:url, total:item.size) { amount, total in
          if updates.shouldReport(amount, total) { progress(amount, total) }
        }
        try Task.checkCancellation()
        try? await sync.quit()
      } catch { await link.close(); throw error }
    } onCancel: { Task { await link.close() } }
  }
}

// Only a trailing partial line survives each network read. Decode UTF-8 and
// base64 after the newline so a packet split cannot mangle a name or image.
struct AlbumLines {
  private var tail = Data()
  mutating func feed(_ chunk: Data, eof: Bool = false) -> [Data] {
    tail.append(chunk)
    var rows = [Data]()
    var offset = tail.startIndex
    while let end = tail[offset...].firstIndex(of: 10) {
      let line = tail[offset..<end]
      rows.append(line.last == 13 ? line.dropLast() : line)
      offset = end + 1
    }
    if eof && offset < tail.endIndex { rows.append(tail[offset...]); offset = tail.endIndex }
    if offset > tail.startIndex { tail = Data(tail[offset...]) }
    return rows
  }

  static func jpegSize(_ header:Data, expected:Int) throws -> Int {
    guard header.count == 12, header.starts(with:"DMJ1".utf8),
          Int(header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:4, as:UInt32.self).bigEndian }) == expected
    else { throw CocoaError(.fileReadCorruptFile) }
    let size = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:8, as:UInt32.self).bigEndian }
    guard size <= 1024*1024 else { throw CocoaError(.fileReadTooLarge) }
    return Int(size)
  }

  static func preview(_ line: Data) -> (Int,Data)? {
    guard line.starts(with: "DM:".utf8) else { return nil }
    let fields = line.dropFirst(3)
    guard let colon = fields.firstIndex(of: 58), let index = Int(String(decoding:fields[..<colon],as:UTF8.self)),
          let data = Data(base64Encoded:fields[(colon+1)...]), !data.isEmpty else { return nil }
    return (index,data)
  }
}

struct AlbumIndex {
  private var lines = AlbumLines()
  private var seen = Set<String>()
  private(set) var items = [AlbumItem]()

  mutating func append(_ chunk: Data, eof: Bool = false) {
    for row in lines.feed(chunk, eof:eof) {
      guard row.starts(with:"Row: ".utf8), let space = row.dropFirst(5).firstIndex(of:32) else { continue }
      var fields = row[(space+1)...]
      guard fields.starts(with:"media_type=".utf8) else { continue }
      fields = fields.dropFirst(11)
      guard let type = fields.first, type == 49 || type == 51,
            fields.dropFirst().starts(with:", _size=".utf8) else { continue }
      fields = fields.dropFirst(9)
      guard let sizeEnd = fields.firstIndex(of:44),
            let size = UInt64(String(decoding:fields[..<sizeEnd],as:UTF8.self)), size > 0,
            fields[sizeEnd...].starts(with:", date_modified=".utf8) else { continue }
      fields = fields[(sizeEnd+16)...]
      guard let dateEnd = fields.firstIndex(of:44),
            let modified = Int(String(decoding:fields[..<dateEnd],as:UTF8.self)),
            fields[dateEnd...].starts(with:", _data=".utf8) else { continue }
      let pathBytes = fields[(dateEnd+8)...]
      guard pathBytes.starts(with:"/storage/".utf8) || pathBytes.starts(with:"/sdcard/".utf8),
            !pathBytes.contains(0), let path = String(data:pathBytes,encoding:.utf8),
            !path.contains("/."), seen.insert(path).inserted else { continue }
      items.append(AlbumItem(path:path,size:size,modified:modified,video:type == 51))
    }
  }

  mutating func finish() -> [AlbumItem] {
    append(Data(), eof:true)
    items.sort { $0.modified == $1.modified ? $0.path < $1.path : $0.modified > $1.modified }
    return items
  }
}

// Sync transfers can report hundreds of chunks per second over USB. Limit
// UI publications to 12.5 Hz while keeping the first and final byte counts.
// All mutable state is protected by the instance lock across callback threads.
final class AlbumProgress: @unchecked Sendable {
  private let lock = NSLock()
  private var next = 0.0
  func shouldReport(_ amount:UInt64, _ total:UInt64?, now:Double = ProcessInfo.processInfo.systemUptime) -> Bool {
    lock.withLock {
      guard now >= next || amount == total else { return false }
      next = now + 0.08
      return true
    }
  }
}
