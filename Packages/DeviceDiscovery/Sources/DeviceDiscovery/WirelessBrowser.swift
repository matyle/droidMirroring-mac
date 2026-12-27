import Foundation
import Network
import Combine
import SharedModels

public struct WirelessEndpoint: Identifiable, Hashable, Sendable {
  public enum Kind: String, Sendable { case adb, tlsConnect, tlsPairing }
  public var id:String { "\(kind.rawValue):\(serviceName)" }
  public let kind:Kind
  public let serviceName:String
  public let host:String
  public let port:Int
  public init(kind:Kind, serviceName:String, host:String, port:Int) {
    self.kind=kind; self.serviceName=serviceName; self.host=host; self.port=port
  }
  public var address:String { "\(host):\(port)" }
  public var displayName:String { serviceName }
  public var adbSerial:String {
    switch kind {
    case .adb: return serviceName + "._adb._tcp"
    case .tlsConnect: return serviceName + "._adb-tls-connect._tcp"
    case .tlsPairing: return serviceName + "._adb-tls-pairing._tcp"
    }
  }
  public func matches(_ device:Device)->Bool {
    guard device.transport == .wifi, kind != .tlsPairing else {return false}
    return device.id == address || (!serviceName.isEmpty && (device.id == adbSerial || device.id == adbSerial+"."))
  }

  // Never reconnect using a cached IP. DHCP may have assigned it to another phone.
  public func known(_ services:Set<String>)->Bool {
    kind == .tlsConnect && !serviceName.isEmpty &&
      (services.contains(adbSerial) || services.contains(adbSerial+"."))
  }

  // A pairing port is ephemeral. Connect only to the same phone's TLS service.
  public static func connection(afterPairing host:String,guid:String?,in endpoints:[Self])->Self? {
    let candidates=endpoints.filter { $0.kind == .tlsConnect && $0.host == host }
    if let guid,!guid.isEmpty {return candidates.first { $0.serviceName == guid }}
    return candidates.count == 1 ? candidates[0] : nil
  }

  public static func parse(_ input:String)->Self? {
    let fields=input.split(separator:":",omittingEmptySubsequences:false)
    guard fields.count==2 else {return nil}
    let host=fields[0].trimmingCharacters(in:.whitespacesAndNewlines)
    let number=fields[1].trimmingCharacters(in:.whitespacesAndNewlines)
    guard let address=IPv4Address(host), !address.isLoopback, !address.isMulticast,
          address.rawValue.first != 0, address.rawValue.first != 255,
          number.allSatisfy({$0.isASCII && $0.isNumber}), let port=Int(number),(1...65535).contains(port) else {return nil}
    return Self(kind:.tlsConnect,serviceName:"",host:host,port:port)
  }

  public static func advertisements(_ text:String)->[Self] {
    var seen=Set<String>()
    return text.split(whereSeparator:\.isNewline).compactMap { row in
      let parts=row.split(whereSeparator:\.isWhitespace).map(String.init)
      guard parts.count==3,let value=parse(parts[2]) else {return nil}
      let kind:Kind
      switch parts[1].trimmingCharacters(in:CharacterSet(charactersIn:".")) {
      case "_adb._tcp":kind = .adb
      case "_adb-tls-connect._tcp":kind = .tlsConnect
      case "_adb-tls-pairing._tcp":kind = .tlsPairing
      default:return nil
      }
      let ep=Self(kind:kind,serviceName:parts[0],host:value.host,port:value.port)
      return seen.insert(ep.id).inserted ? ep:nil
    }
  }
}

// NWBrowser tracks additions and removals. Resolve using Foundation on the main
// run loop so success, timeout and stop cannot dispose a DNS-SD handle twice.
@MainActor
public final class WirelessBrowser:NSObject,ObservableObject,@preconcurrency NetServiceDelegate {
  @Published public private(set) var endpoints:[WirelessEndpoint]=[]
  @Published public private(set) var lastError:String?
  private final class Resources: @unchecked Sendable {
    private let lock = NSLock()
    var browsers = [NWBrowser]()
    var pending = [String: NetService]()
    var retries = [String: Task<Void, Never>]()
    func withLock<T>(_ body: (Resources) -> T) -> T {
      lock.withLock { body(self) }
    }
    func teardown() {
      lock.withLock {
        for b in browsers { b.cancel() }
        browsers.removeAll()
        for task in retries.values { task.cancel() }
        retries.removeAll()
        for service in pending.values { service.delegate = nil; service.stop() }
        pending.removeAll()
      }
    }
  }

  private let resources = Resources()
  private var generation = UUID()
  private var kinds = [String: WirelessEndpoint.Kind]()
  private var denied = Set<String>()

  deinit {
    resources.teardown()
  }

  public func start() {
    guard resources.withLock({ $0.browsers.isEmpty }) else { return }
    spin("_adb._tcp", kind: .adb)
    spin("_adb-tls-connect._tcp", kind: .tlsConnect)
    spin("_adb-tls-pairing._tcp", kind: .tlsPairing)
  }
  public func stop() {
    generation = UUID()
    resources.teardown()
    kinds.removeAll(); denied.removeAll()
    endpoints = []; lastError = nil
  }
  public var pairingCandidates:[WirelessEndpoint] {endpoints.filter{$0.kind == .tlsPairing}}
  public var connectableDevices:[WirelessEndpoint] {endpoints.filter{$0.kind == .tlsConnect || $0.kind == .adb}}

  private static func isPermissionDenied(_ error: NWError) -> Bool {
    if case .dns(let code) = error, code == -65570 { return true }
    return false
  }

  private func spin(_ type:String,kind:WirelessEndpoint.Kind) {
    let token=generation
    let browser=NWBrowser(for:.bonjour(type:type,domain:"local."),using:NWParameters())
    browser.stateUpdateHandler={ [weak self] state in
      Task { @MainActor in
        guard let self,token==self.generation else {return}
        switch state {
        case .failed(let error):
          if Self.isPermissionDenied(error) { self.denied.insert(type) }
        case .waiting(let error):
          if Self.isPermissionDenied(error) { self.denied.insert(type) }
        case .ready:
          self.denied.remove(type)
        default:return
        }
        self.lastError = self.denied.isEmpty ? nil : "Local Network permission is required to discover wireless devices. Check System Settings → Privacy & Security → Local Network."
      }
    }
    browser.browseResultsChangedHandler={ [weak self] results,_ in
      Task { @MainActor in
        guard let self,token==self.generation else {return}
        var names=Set<String>()
        for r in results {
          guard case .service(let name,_,_,_)=r.endpoint else {continue}
          names.insert(name)
        }
        for key in Array(self.kinds.keys) where self.kinds[key]==kind {
          let name=String(key.dropFirst(kind.rawValue.count+1))
          guard !names.contains(name) else {continue}
          self.remove(key)
        }
        for name in names {
          let key=kind.rawValue+":"+name
          guard self.kinds[key]==nil else {continue}
          self.kinds[key]=kind
          self.resolve(name,type,kind)
        }
      }
    }
    browser.start(queue:.main)
    resources.withLock { $0.browsers.append(browser) }
  }

  private func remove(_ key:String) {
    resources.withLock {
      $0.retries.removeValue(forKey: key)?.cancel()
      if let old = $0.pending.removeValue(forKey: key) { old.delegate = nil; old.stop() }
    }
    kinds[key]=nil
    endpoints.removeAll{$0.id==key}
  }

  private func resolve(_ name:String,_ type:String,_ kind:WirelessEndpoint.Kind) {
    let key=kind.rawValue+":"+name
    let service=NetService(domain:"local.",type:type.hasSuffix(".") ? type:type+".",name:name)
    resources.withLock {
      if let old = $0.pending[key] { old.delegate = nil; old.stop() }
      $0.pending[key] = service
    }
    service.delegate=self
    service.resolve(withTimeout:4)
  }

  public func netServiceDidResolveAddress(_ sender:NetService) {finish(sender,success:true)}
  public func netService(_ sender:NetService,didNotResolve errorDict:[String:NSNumber]) {finish(sender,success:false)}

  private func finish(_ service:NetService,success:Bool) {
    let foundKey = resources.withLock { res -> String? in
      guard let key = res.pending.first(where: { $0.value === service })?.key else { return nil }
      res.pending[key] = nil
      return key
    }
    guard let key = foundKey, let kind = kinds[key] else {
      service.delegate = nil; service.stop()
      return
    }
    let name=service.name,type=service.type,port=service.port
    let ipv4=(service.addresses ?? []).compactMap { data->String? in
      guard data.count>=MemoryLayout<sockaddr_in>.size else {return nil}
      let addr=data.withUnsafeBytes{$0.loadUnaligned(as:sockaddr_in.self)}
      guard Int32(addr.sin_family)==AF_INET else {return nil}
      var ip=addr.sin_addr,buffer=[CChar](repeating:0,count:Int(INET_ADDRSTRLEN))
      guard inet_ntop(AF_INET,&ip,&buffer,socklen_t(buffer.count)) != nil else {return nil}
      return String(decoding:buffer.prefix{$0 != 0}.map{UInt8(bitPattern:$0)},as:UTF8.self)
    }
    service.delegate=nil;service.stop()
    let host=ipv4.first(where:{ WirelessEndpoint.parse("\($0):\(port)") != nil })
    if success,let host {
      let new=WirelessEndpoint(kind:kind,serviceName:name,host:host,port:port)
      if !endpoints.contains(new) {
        endpoints=(endpoints.filter{$0.id != key}+[new]).sorted{$0.id<$1.id}
      }
    }
    // Keep any previously resolved endpoint on a transient re-resolve timeout;
    // NWBrowser.browseResultsChangedHandler removes it if the service disappears.
    // A service can change its SRV port or IP without a remove/add callback.
    let retryTask = Task { [weak self] in
      do {try await Task.sleep(for:.seconds(success && host != nil ? 25:5))}catch{return}
      guard let self,self.kinds[key]==kind else {return}
      self.resolve(name,type,kind)
    }
    resources.withLock {
      $0.retries[key]?.cancel()
      $0.retries[key] = retryTask
    }
  }
}
