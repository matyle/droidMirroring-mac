import AppKit
import Foundation
import OSLog
import SharedModels
import UniformTypeIdentifiers

/// Collects a sanitized diagnostics report (app version, connected devices,
/// stream metrics, and recent OSLog entries) for one-click copy or export.
@MainActor
enum DiagnosticsReport {
  static func generate() -> String {
    let info = Bundle.main.infoDictionary ?? [:]
    let version = info["CFBundleShortVersionString"] as? String ?? "dev"
    let build = info["CFBundleVersion"] as? String ?? "0"
    let os = ProcessInfo.processInfo.operatingSystemVersionString
    #if arch(arm64)
    let arch = "arm64"
    #else
    let arch = "x86_64"
    #endif

    var lines: [String] = [
      "=== DroidMirroring Diagnostics ===",
      "Generated: \(ISO8601DateFormatter().string(from: Date()))",
      "App: \(version) (\(build))",
      "macOS: \(os) (\(arch))",
      "",
      "--- Connected Devices ---",
    ]

    let sessions = SessionCoordinator.shared
    if sessions.connected.isEmpty {
      lines.append("(none)")
    } else {
      for dev in sessions.connected {
        let active = sessions.active(for: dev.phoneID)?.id == dev.id ? " [mirroring]" : ""
        lines.append("• \(dev.displayTitle) | \(dev.linkName) | SDK \(dev.androidSDK) | id=\(redactSerial(dev.id))\(active)")
        if let s = sessions.sample(for: dev.id) {
          let dec = s.decodeMS.map { String(format: "%.1fms", $0) } ?? "—"
          let wait = s.drawableWaitP95MS.map { String(format: "%.1fms", $0) } ?? "—"
          lines.append(String(
            format: "  Stream: %dx%d | display %.1f FPS (in %.1f) | %.2f Mbps | decode %@ | waitP95 %@",
            s.width, s.height, s.fps, s.videoInputFPS, s.mbps, dec, wait
          ))
        }
      }
    }

    lines.append("")
    lines.append("--- Recent Logs (last 15 min) ---")
    lines.append(contentsOf: recentLogs(limit: 120))
    return lines.joined(separator: "\n")
  }

  static func copyToClipboard() {
    let text = generate()
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
  }

  static func exportWithSavePanel() {
    let text = generate()
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.plainText]
    let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .medium)
      .replacingOccurrences(of: "/", with: "-")
      .replacingOccurrences(of: ":", with: "-")
      .replacingOccurrences(of: " ", with: "_")
    panel.nameFieldStringValue = "DroidMirroring-Diagnostics-\(stamp).txt"
    if panel.runModal() == .OK, let url = panel.url {
      try? text.write(to: url, atomically: true, encoding: .utf8)
    }
  }

  private static func redactSerial(_ serial: String) -> String {
    // Mask local IPv4 middle octets if wireless IP:port
    let parts = serial.split(separator: ":")
    if parts.count == 2 {
      let octets = parts[0].split(separator: ".")
      if octets.count == 4 {
        return "\(octets[0]).\(octets[1]).x.\(octets[3]):\(parts[1])"
      }
    }
    return serial
  }

  private static func recentLogs(limit: Int) -> [String] {
    do {
      let store = try OSLogStore(scope: .currentProcessIdentifier)
      let start = store.position(date: Date().addingTimeInterval(-15 * 60))
      let entries = try store.getEntries(at: start)
      let df = DateFormatter()
      df.dateFormat = "HH:mm:ss.SSS"
      var result: [String] = []
      for entry in entries {
        guard let log = entry as? OSLogEntryLog else { continue }
        let msg = log.composedMessage
        if log.subsystem.contains("droidmirroring") || log.category == "mirror" || msg.contains("[") {
          result.append("[\(df.string(from: log.date))] [\(log.category)] \(msg)")
        }
      }
      if result.isEmpty { return ["(no recent process logs)"] }
      return Array(result.suffix(limit))
    } catch {
      return ["(unable to read OSLogStore: \(error.localizedDescription))"]
    }
  }
}

/// Shared helper to put downloaded phone files/images onto macOS pasteboard
/// so users can Cmd+V directly into Finder, WeChat, Slack, Mail, etc.
@MainActor
enum ClipboardFileBridge {
  static var cacheRoot: URL {
    let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("com.droidmirroring.app/ClipboardCopy", isDirectory: true)
  }

  static func makeBatchDirectory() throws -> URL {
    let root = cacheRoot
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    // Prune older clipboard copy batches (> 30 min) to keep cache tidy
    if let existing = try? FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles
    ) {
      let cutoff = Date().addingTimeInterval(-1800)
      for dir in existing {
        let created = (try? dir.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
        if created < cutoff { try? FileManager.default.removeItem(at: dir) }
      }
    }
    let batch = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
    return batch
  }

  static func copyURLsToPasteboard(_ urls: [URL]) {
    guard !urls.isEmpty else { return }
    let pb = NSPasteboard.general
    pb.clearContents()
    var objects: [NSPasteboardWriting] = urls.map { $0 as NSURL }
    // If copying a single image, also write NSImage so apps expecting raw image data accept Cmd+V.
    if urls.count == 1, let img = NSImage(contentsOf: urls[0]) {
      objects.append(img)
    }
    pb.writeObjects(objects)
  }
}
