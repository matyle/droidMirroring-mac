import Foundation

/// Wire protocol models shared between macOS `CompanionKit` and the
/// Android Zero-ADB Companion App (`_droidmirror._tcp.local.`).
public enum CompanionProtocol {
  public static let serviceType = "_droidmirror._tcp"
  public static let protocolVersion = 1
}

/// Capabilities reported by the Android Companion App during handshake.
public struct CompanionCapabilities: Codable, Equatable, Sendable {
  public var clipboard: Bool
  public var album: Bool
  public var files: Bool
  public var notifications: Bool
  public var notificationReply: Bool
  public var directMirror: Bool
  public var accessibilityInput: Bool

  public init(
    clipboard: Bool = true,
    album: Bool = true,
    files: Bool = true,
    notifications: Bool = false,
    notificationReply: Bool = false,
    directMirror: Bool = false,
    accessibilityInput: Bool = false
  ) {
    self.clipboard = clipboard
    self.album = album
    self.files = files
    self.notifications = notifications
    self.notificationReply = notificationReply
    self.directMirror = directMirror
    self.accessibilityInput = accessibilityInput
  }
}

/// Discovered companion endpoint on the local Wi-Fi network.
public struct CompanionEndpoint: Identifiable, Hashable, Sendable, Codable {
  public let deviceID: String
  public let name: String
  public let host: String
  public let port: Int
  public let fingerprintPrefix: String
  public let protocolVersion: Int

  public var id: String { deviceID }
  public var baseURL: URL? { URL(string: "http://\(host):\(port)") }

  public init(
    deviceID: String,
    name: String,
    host: String,
    port: Int,
    fingerprintPrefix: String = "",
    protocolVersion: Int = CompanionProtocol.protocolVersion
  ) {
    self.deviceID = deviceID
    self.name = name
    self.host = host
    self.port = port
    self.fingerprintPrefix = fingerprintPrefix
    self.protocolVersion = protocolVersion
  }
}

/// Ephemeral QR payload shown by Mac for one-time pairing over same Wi-Fi.
/// Format: `dm://pair?v=1&host=<ip>&port=<port>&tok=<hex>&fp=<sha256>&name=<macName>`
public struct CompanionPairingQR: Equatable, Sendable {
  public let version: Int
  public let host: String
  public let port: Int
  public let token: String
  public let fingerprint: String
  public let macName: String

  public init(
    version: Int = CompanionProtocol.protocolVersion,
    host: String,
    port: Int,
    token: String,
    fingerprint: String,
    macName: String
  ) {
    self.version = version
    self.host = host
    self.port = port
    self.token = token
    self.fingerprint = fingerprint
    self.macName = macName
  }

  public var uri: String {
    var comps = URLComponents()
    comps.scheme = "dm"
    comps.host = "pair"
    comps.queryItems = [
      URLQueryItem(name: "v", value: String(version)),
      URLQueryItem(name: "host", value: host),
      URLQueryItem(name: "port", value: String(port)),
      URLQueryItem(name: "tok", value: token),
      URLQueryItem(name: "fp", value: fingerprint),
      URLQueryItem(name: "name", value: macName),
    ]
    return comps.string ?? ""
  }

  public static func parse(_ raw: String) -> CompanionPairingQR? {
    guard let comps = URLComponents(string: raw),
          comps.scheme == "dm",
          comps.host == "pair",
          let items = comps.queryItems else { return nil }
    var map = [String: String]()
    for item in items {
      if let value = item.value { map[item.name] = value }
    }
    guard let host = map["host"], !host.isEmpty,
          let portStr = map["port"], let port = Int(portStr), (1...65535).contains(port),
          let tok = map["tok"], tok.count >= 16,
          let fp = map["fp"], fp.count >= 16 else { return nil }
    let ver = map["v"].flatMap(Int.init) ?? 1
    let name = map["name"] ?? "Mac"
    return CompanionPairingQR(version: ver, host: host, port: port, token: tok, fingerprint: fp, macName: name)
  }
}

/// Control-plane envelope exchanged over persistent WebSocket / TCP channel.
public enum CompanionMessage: Codable, Equatable, Sendable {
  case hello(deviceID: String, name: String, androidSDK: Int, capabilities: CompanionCapabilities)
  case clipboardText(text: String, sequence: UInt64)
  case clipboardImage(mimeType: String, downloadPath: String, byteCount: Int)
  case notification(id: String, appName: String, title: String, body: String, canReply: Bool)
  case notificationReply(id: String, text: String)
  case handoffURL(url: String)
  case videoAdjust(bitrateBps: Int, maxSize: Int, maxFps: Int)
  case ping(timestampMs: Int64)
  case pong(timestampMs: Int64)
}

/// Album item returned by `GET /v1/album`.
public struct CompanionAlbumItem: Codable, Identifiable, Equatable, Sendable {
  public let mediaID: String
  public let name: String
  public let relativePath: String
  public let size: UInt64
  public let modified: Int
  public let isVideo: Bool
  public var id: String { mediaID }

  public init(mediaID: String, name: String, relativePath: String, size: UInt64, modified: Int, isVideo: Bool) {
    self.mediaID = mediaID
    self.name = name
    self.relativePath = relativePath
    self.size = size
    self.modified = modified
    self.isVideo = isVideo
  }
}
