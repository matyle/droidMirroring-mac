import Foundation
import Network

/// Pairing request posted by the Android Companion App to `POST /pair`.
public struct CompanionPairRequest: Codable, Sendable {
  public let token: String
  public let deviceID: String
  public let name: String
  public let host: String
  public let port: Int
  public let authToken: String

  public init(token: String, deviceID: String, name: String, host: String, port: Int, authToken: String) {
    self.token = token
    self.deviceID = deviceID
    self.name = name
    self.host = host
    self.port = port
    self.authToken = authToken
  }
}

/// Lightweight local HTTP pairing & clipboard-receive server hosted by macOS
/// while the "免调试伴侣" pairing panel (or Companion session) is active.
@MainActor
public final class CompanionPairingServer: ObservableObject {
  @Published public private(set) var listeningPort: Int = 0
  @Published public private(set) var lastPaired: TrustedCompanionPeer?
  @Published public private(set) var lastError: String?

  public var onClipboardReceived: (@MainActor @Sendable (String) -> Void)?

  private var listener: NWListener?
  private var expectedToken: String = ""
  private let trustStore: CompanionTrustStore
  private let queue = DispatchQueue(label: "com.droidmirroring.companion.server")

  public init(trustStore: CompanionTrustStore = CompanionTrustStore()) {
    self.trustStore = trustStore
  }

  public func start(token: String) {
    expectedToken = token
    if listener != nil { return }
    do {
      let params = NWParameters.tcp
      if let tcp = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
        tcp.noDelay = true
      }
      let l = try NWListener(using: params)
      l.stateUpdateHandler = { [weak self] state in
        Task { @MainActor in
          guard let self else { return }
          switch state {
          case .ready:
            self.listeningPort = Int(l.port?.rawValue ?? 0)
            self.lastError = nil
          case .failed(let err):
            self.lastError = err.localizedDescription
          default:
            break
          }
        }
      }
      l.newConnectionHandler = { [weak self] conn in
        self?.handleConnection(conn)
      }
      l.start(queue: queue)
      listener = l
    } catch {
      lastError = error.localizedDescription
    }
  }

  public func updateToken(_ token: String) {
    expectedToken = token
  }

  public func stop() {
    listener?.cancel()
    listener = nil
    listeningPort = 0
  }

  private nonisolated func handleConnection(_ conn: NWConnection) {
    conn.start(queue: queue)
    conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, error in
      guard let self, let data, !data.isEmpty, error == nil else {
        conn.cancel()
        return
      }
      Task { @MainActor in
        let (code, body) = self.processHTTP(data)
        let response = "HTTP/1.1 \(code) OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        conn.send(content: Data(response.utf8), completion: .contentProcessed { _ in
          conn.cancel()
        })
      }
    }
  }

  private func processHTTP(_ raw: Data) -> (Int, String) {
    guard let text = String(data: raw, encoding: .utf8),
          let sep = text.range(of: "\r\n\r\n") else {
      return (400, #"{"ok":false,"error":"malformed_request"}"#)
    }
    let head = String(text[..<sep.lowerBound])
    let body = String(text[sep.upperBound...])
    let firstLine = head.split(separator: "\r\n").first.map(String.init) ?? ""
    let parts = firstLine.split(separator: " ")
    guard parts.count >= 2 else { return (400, #"{"ok":false}"#) }
    let method = String(parts[0])
    let path = String(parts[1])

    if method == "POST", path == "/pair" {
      guard let req = try? JSONDecoder().decode(CompanionPairRequest.self, from: Data(body.utf8)) else {
        return (400, #"{"ok":false,"error":"invalid_json"}"#)
      }
      guard !expectedToken.isEmpty, req.token == expectedToken else {
        return (403, #"{"ok":false,"error":"invalid_token"}"#)
      }
      let peer = TrustedCompanionPeer(
        deviceID: req.deviceID,
        name: req.name,
        fingerprint: "",
        sharedSecretHex: req.authToken
      )
      trustStore.save(peer)
      lastPaired = peer
      return (200, #"{"ok":true,"macName":"\#(Host.current().localizedName ?? "Mac")"}"#)
    }

    if method == "POST", path == "/clipboard" {
      if let obj = try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)),
         let clip = obj["text"], !clip.isEmpty {
        onClipboardReceived?(clip)
        return (200, #"{"ok":true}"#)
      }
      return (400, #"{"ok":false}"#)
    }

    return (404, #"{"ok":false,"error":"not_found"}"#)
  }
}
