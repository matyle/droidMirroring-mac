import Combine
import Foundation
import Network

/// Discovers Zero-ADB Android Companion apps broadcasting `_droidmirror._tcp.` on local Wi-Fi.
@MainActor
public final class CompanionBrowser: NSObject, ObservableObject, @preconcurrency NetServiceDelegate {
  @Published public private(set) var endpoints: [CompanionEndpoint] = []

  private final class Resources: @unchecked Sendable {
    private let lock = NSLock()
    var browser: NWBrowser?
    var pending: [String: NetService] = [:]
    func withLock<T>(_ body: (Resources) -> T) -> T { lock.withLock { body(self) } }
    func teardown() {
      lock.withLock {
        browser?.cancel()
        browser = nil
        for s in pending.values { s.delegate = nil; s.stop() }
        pending.removeAll()
      }
    }
  }

  private let resources = Resources()
  private var knownNames = Set<String>()

  deinit {
    resources.teardown()
  }

  public func start() {
    guard resources.withLock({ $0.browser == nil }) else { return }
    let browser = NWBrowser(
      for: .bonjour(type: CompanionProtocol.serviceType, domain: "local."),
      using: NWParameters()
    )
    browser.browseResultsChangedHandler = { [weak self] results, _ in
      Task { @MainActor in
        guard let self else { return }
        var current = Set<String>()
        for r in results {
          guard case .service(let name, _, _, _) = r.endpoint else { continue }
          current.insert(name)
        }
        for gone in self.knownNames.subtracting(current) {
          self.resources.withLock {
            if let old = $0.pending.removeValue(forKey: gone) { old.delegate = nil; old.stop() }
          }
          self.endpoints.removeAll { $0.deviceID == gone || $0.name == gone }
        }
        for added in current.subtracting(self.knownNames) {
          self.resolve(serviceName: added)
        }
        self.knownNames = current
      }
    }
    browser.start(queue: .main)
    resources.withLock { $0.browser = browser }
  }

  public func stop() {
    resources.teardown()
    knownNames.removeAll()
    endpoints = []
  }

  private func resolve(serviceName: String) {
    let service = NetService(domain: "local.", type: CompanionProtocol.serviceType + ".", name: serviceName)
    resources.withLock {
      if let old = $0.pending[serviceName] { old.delegate = nil; old.stop() }
      $0.pending[serviceName] = service
    }
    service.delegate = self
    service.resolve(withTimeout: 4)
  }

  public func netServiceDidResolveAddress(_ sender: NetService) {
    let name = sender.name
    resources.withLock { $0.pending[name] = nil }
    defer { sender.delegate = nil; sender.stop() }

    guard let host = Self.extractIPv4(from: sender.addresses ?? []), sender.port > 0 else { return }
    let txt = NetService.dictionary(fromTXTRecord: sender.txtRecordData() ?? Data())
    let deviceID = txt["id"].flatMap { String(data: $0, encoding: .utf8) } ?? name
    let display = txt["name"].flatMap { String(data: $0, encoding: .utf8) } ?? name
    let fp = txt["fp"].flatMap { String(data: $0, encoding: .utf8) } ?? ""
    let ver = txt["ver"].flatMap { String(data: $0, encoding: .utf8) }.flatMap(Int.init) ?? 1

    let ep = CompanionEndpoint(
      deviceID: deviceID, name: display, host: host, port: sender.port,
      fingerprintPrefix: fp, protocolVersion: ver
    )
    endpoints = (endpoints.filter { $0.deviceID != ep.deviceID } + [ep]).sorted { $0.name < $1.name }
  }

  public func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
    resources.withLock { $0.pending[sender.name] = nil }
    sender.delegate = nil
    sender.stop()
  }

  private static func extractIPv4(from addresses: [Data]) -> String? {
    for data in addresses {
      guard data.count >= MemoryLayout<sockaddr_in>.size else { continue }
      let addr = data.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
      guard Int32(addr.sin_family) == AF_INET else { continue }
      var ip = addr.sin_addr
      var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
      guard inet_ntop(AF_INET, &ip, &buf, socklen_t(buf.count)) != nil else { continue }
      return String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
    return nil
  }
}
