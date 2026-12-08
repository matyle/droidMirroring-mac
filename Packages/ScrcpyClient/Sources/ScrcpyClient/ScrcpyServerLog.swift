import Foundation

/// scrcpy-server's console output as relayed by `adb shell` (stdout and stderr merged).
///
/// The server prints each record as `[server] LEVEL: message`; a message may span
/// the following unprefixed lines (encoder / display lists, stack traces).
/// Format: https://github.com/Genymobile/scrcpy/blob/v3.3.4/server/src/main/java/com/genymobile/scrcpy/util/Ln.java
public struct ScrcpyServerLog: Sendable, Equatable {
  public enum Level: String, Sendable, Equatable {
    case verbose = "VERBOSE"
    case debug = "DEBUG"
    case info = "INFO"
    case warn = "WARN"
    case error = "ERROR"
    /// Text not printed by scrcpy's logger, e.g. a shell or `app_process` error
    /// emitted before the server started.
    case other
  }

  public struct Record: Sendable, Equatable {
    public let level: Level
    /// First line plus any continuation lines, joined with "\n".
    public let message: String

    public init(level: Level, message: String) {
      self.level = level
      self.message = message
    }
  }

  public let records: [Record]

  public init(records: [Record]) {
    self.records = records
  }

  public static func parse(_ text: String) -> ScrcpyServerLog {
    var records: [Record] = []
    var current: (level: Level, lines: [String])?

    func flush() {
      if let c = current {
        records.append(Record(level: c.level, message: c.lines.joined(separator: "\n")))
      }
      current = nil
    }

    // `isNewline` also matches "\r\n", which Swift treats as a single Character.
    for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let line = String(rawLine)
      if let (level, message) = parsePrefixed(line) {
        flush()
        current = (level, [message])
      } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
        continue
      } else if current != nil {
        current!.lines.append(line)
      } else {
        records.append(Record(level: .other, message: line))
      }
    }
    flush()
    return ScrcpyServerLog(records: records)
  }

  /// Records that explain why the server stopped: scrcpy ERROR records, plus
  /// unprefixed output (a crash before scrcpy's logger was up).
  public var errorRecords: [Record] {
    records.filter { $0.level == .error || $0.level == .other }
  }

  /// Video codec names the device has encoders for, read from the encoder list
  /// scrcpy prints after a video encoder failure (`--video-codec=h264 --video-encoder=...`).
  /// Empty when no list was printed.
  public var listedVideoCodecs: [String] {
    var codecs: [String] = []
    for record in records {
      for line in record.message.split(separator: "\n") {
        guard let range = line.range(of: "--video-codec=") else { continue }
        let name = line[range.upperBound...].prefix { !$0.isWhitespace }
        if !name.isEmpty, !codecs.contains(String(name)) { codecs.append(String(name)) }
      }
    }
    return codecs
  }

  private static let prefix = "[server] "

  private static func parsePrefixed(_ line: String) -> (Level, String)? {
    guard line.hasPrefix(prefix) else { return nil }
    let rest = line.dropFirst(prefix.count)
    guard let colon = rest.firstIndex(of: ":"),
          let level = Level(rawValue: String(rest[..<colon])), level != .other
    else { return nil }
    let message = rest[rest.index(after: colon)...].drop { $0 == " " }
    return (level, String(message))
  }
}
