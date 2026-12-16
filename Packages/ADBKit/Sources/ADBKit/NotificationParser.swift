import Foundation

/// One active Android notification parsed from `adb shell dumpsys notification --noredact`.
public struct AndroidNotification: Sendable, Equatable {
  public let key: String
  public let packageName: String
  public let title: String
  public let text: String
  public let isOngoing: Bool
  public let isGroupSummary: Bool

  /// Stable fingerprint that changes when an app updates an existing notification
  /// in-place (e.g. WeChat / WhatsApp reusing the same `key` for new messages).
  public var contentFingerprint: String {
    "\(key)\u{0}\(title)\u{0}\(text)"
  }

  public init(
    key: String,
    packageName: String,
    title: String,
    text: String,
    isOngoing: Bool = false,
    isGroupSummary: Bool = false
  ) {
    self.key = key
    self.packageName = packageName
    self.title = title
    self.text = text
    self.isOngoing = isOngoing
    self.isGroupSummary = isGroupSummary
  }
}

/// Parses `adb shell dumpsys notification --noredact` output into structured
/// `AndroidNotification` records.
///
/// Only non-ongoing, non-group-summary notifications with a non-empty title or
/// body are returned by `parseDeliverable(_:)`, matching what a user expects to
/// see forwarded to macOS Notification Center.
public enum NotificationParser {
  // System packages whose transient status notifications are noisy on desktop.
  private static let ignoredPackages: Set<String> = [
    "android",
    "com.android.systemui",
    "com.android.providers.downloads",
    "com.android.shell",
  ]

  /// Parse active `NotificationRecord` blocks from a raw `dumpsys notification` dump.
  /// Stops before historical / snoozed sections if `Notification List:` is present.
  public static func parse(_ dump: String) -> [AndroidNotification] {
    var results: [AndroidNotification] = []
    var inRecord = false
    var sawActiveListHeader = false
    var currentKey = ""
    var currentPkg = ""
    var title = ""
    var text = ""
    var flags: UInt32 = 0

    func flush() {
      guard inRecord, !currentKey.isEmpty, !currentPkg.isEmpty else { return }
      // FLAG_ONGOING_EVENT = 0x2, FLAG_FOREGROUND_SERVICE = 0x40, FLAG_GROUP_SUMMARY = 0x200
      let isOngoing = (flags & 0x42) != 0
      let isGroupSummary = (flags & 0x200) != 0
      results.append(AndroidNotification(
        key: currentKey,
        packageName: currentPkg,
        title: title,
        text: text,
        isOngoing: isOngoing,
        isGroupSummary: isGroupSummary
      ))
    }

    for rawLine in dump.split(separator: "\n", omittingEmptySubsequences: false) {
      let line = rawLine.trimmingCharacters(in: .whitespaces)

      if line == "Notification List:" || line.hasPrefix("Notification List:") {
        sawActiveListHeader = true
        continue
      }
      if sawActiveListHeader && (
        line.hasPrefix("Snoozed notifications:")
        || line.hasPrefix("Notification History:")
        || line.hasPrefix("mArchive:")
        || line.hasPrefix("Zen Mode:")
      ) {
        flush()
        inRecord = false
        break
      }

      if line.hasPrefix("NotificationRecord(") {
        flush()
        inRecord = true
        currentKey = extractToken(after: "key=", in: line) ?? ""
        currentPkg = extractToken(after: "pkg=", in: line) ?? ""
        title = ""
        text = ""
        flags = extractFlags(in: line) ?? 0
        continue
      }

      guard inRecord else { continue }

      if let f = extractFlags(in: line), flags == 0 {
        flags = f
      } else if line.hasPrefix("android.title=") {
        if let val = extractExtraValue(from: line, prefix: "android.title=") {
          title = val
        }
      } else if line.hasPrefix("android.text=") {
        if let val = extractExtraValue(from: line, prefix: "android.text=") {
          text = val
        }
      } else if line.hasPrefix("android.bigText="), text.isEmpty {
        if let val = extractExtraValue(from: line, prefix: "android.bigText=") {
          text = val
        }
      }
    }
    flush()
    return results
  }

  private static func extractFlags(in line: String) -> UInt32? {
    if let hexStr = extractToken(after: "flags=0x", in: line), let v = UInt32(hexStr, radix: 16) {
      return v
    }
    if line.hasPrefix("flags="), let decStr = extractToken(after: "flags=", in: line), let v = UInt32(decStr) {
      return v
    }
    return nil
  }

  /// Filter parsed notifications down to user-facing alerts suitable for macOS.
  public static func parseDeliverable(_ dump: String) -> [AndroidNotification] {
    parse(dump).filter { n in
      !n.isOngoing
        && !n.isGroupSummary
        && !ignoredPackages.contains(n.packageName)
        && (!n.title.isEmpty || !n.text.isEmpty)
    }
  }

  private static func extractToken(after marker: String, in line: String) -> String? {
    guard let range = line.range(of: marker) else { return nil }
    let rest = line[range.upperBound...]
    let end = rest.firstIndex(where: { $0 == " " || $0 == ")" || $0 == ":" }) ?? rest.endIndex
    let token = String(rest[..<end])
    return token.isEmpty ? nil : token
  }

  /// Extracts the value from dumpsys extra lines like:
  ///   `android.title=String (Alice)`
  ///   `android.text=SpannableString (Hey, are you free?)`
  ///   `android.text=null`
  private static func extractExtraValue(from line: String, prefix: String) -> String? {
    let rest = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
    if rest == "null" || rest.isEmpty { return nil }
    // Standard Android dumpsys format: `TypeName (value)`
    if let open = rest.firstIndex(of: "("), rest.hasSuffix(")") {
      let inner = rest[rest.index(after: open)..<rest.index(before: rest.endIndex)]
      let trimmed = inner.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    }
    return rest
  }
}
