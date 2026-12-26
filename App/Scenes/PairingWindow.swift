import SwiftUI
import Combine
import ADBKit
import DeviceDiscovery
import SharedModels

struct PairingWindow:View {
  var body:some View {PairingSheet()}
}

@MainActor
final class WirelessLink:ObservableObject {
  static let shared=WirelessLink(client:ResourceLocator.wirelessClient())
  enum Level {case info,working,success,warning,error}
  struct Notice {
    let level:Level
    let title:String
    let detail:String
    init(_ level:Level,_ title:String,_ detail:String) {
      self.level=level; self.title=title; self.detail=detail
    }
  }
  @Published private(set) var endpoints=[WirelessEndpoint]()
  @Published private(set) var devices=[Device]()
  @Published private(set) var message:Notice?
  @Published private(set) var busy=false
  @Published private(set) var discoveryError:String?
  @Published private(set) var searching=true
  @Published private(set) var pairedHost:String?
  @Published var automatic:Bool {
    didSet {
      defaults.set(automatic,forKey:"wireless.autoReconnect")
      if !automatic && background {cancel(pause:false)}
      schedule()
    }
  }
  private let client:ADBWirelessClient
  private let defaults:UserDefaults
  private let browser=WirelessBrowser()
  private var allRoutes=[Device]()
  private var subscriptions=Set<AnyCancellable>()
  private var action:Task<Void,Never>?
  private var retry:Task<Void,Never>?
  private var scan:Task<Void,Never>?
  private var fallback:Task<Void,Never>?
  private var activeTarget:WirelessEndpoint?
  private var token=UUID()
  private var suspended=Set<String>()
  private var attempts=[String:Int]()
  private var background=false
  private var running=false
  private var known:Set<String> {
    Set(defaults.stringArray(forKey:"mirror.trustedDeviceSerials") ?? [])
      .union(defaults.stringArray(forKey:"wireless.services") ?? [])
  }

  init(client:ADBWirelessClient,defaults:UserDefaults = .standard) {
    self.client=client; self.defaults=defaults
    automatic=defaults.object(forKey:"wireless.autoReconnect") as? Bool ?? true
  }
  var connections:[WirelessEndpoint] {endpoints.filter{$0.kind == .tlsConnect}}
  var candidates:[WirelessEndpoint] {endpoints.filter{$0.kind == .tlsPairing}}
  var online:[Device] {devices.filter{$0.transport == .wifi && $0.state == .online}}
  var knownConnections:[WirelessEndpoint] {connections.filter{$0.known(known)}}
  func isKnown(_ ep:WirelessEndpoint)->Bool {ep.known(known)}
  func device(_ ep:WirelessEndpoint)->Device? {
    guard let raw=allRoutes.first(where:{$0.state == .online && ep.matches($0)}) else {return nil}
    return online.first(where:{$0.phoneID==raw.phoneID})
  }
  func address(_ device:Device)->String {
    connections.first(where:{$0.matches(device)})?.address ?? device.id
  }

  func start(discover:Bool=true) {
    guard !running else {return}
    running=true
    guard discover else {schedule();return}
    browser.$endpoints.removeDuplicates().sink { [weak self] values in
      self?.updateEndpoints(values)
    }.store(in:&subscriptions)
    browser.$lastError.sink { [weak self] value in self?.discoveryError=value }.store(in:&subscriptions)
    NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didWakeNotification,object:nil)
      .receive(on:RunLoop.main).sink { [weak self] _ in self?.refresh() }.store(in:&subscriptions)
    refresh()
  }
  func stop() {
    running=false;cancel(pause:false);retry?.cancel();scan?.cancel();fallback?.cancel();subscriptions.removeAll();browser.stop()
  }
  func refresh() {
    guard !busy else {return}
    message=nil;pairedHost=nil;attempts.removeAll();searching=true
    browser.stop();browser.start()
    updateEndpoints([])
    fallback?.cancel()
    fallback=Task { [weak self,client] in
      var delay=3
      while !Task.isCancelled {
        do {try await Task.sleep(for:.seconds(delay))}catch{return}
        guard let self,self.running else {return}
        delay=self.discoveryError==nil ? 15:5
        guard self.browser.endpoints.isEmpty else {continue}
        let text=(try? await client.mdnsServices()) ?? ""
        guard !Task.isCancelled,self.browser.endpoints.isEmpty else {continue}
        self.updateEndpoints(WirelessEndpoint.advertisements(text))
      }
    }
    scan?.cancel()
    scan=Task { [weak self] in
      do {try await Task.sleep(for:.seconds(5))}catch{return}
      self?.searching=false
    }
  }
  func updateEndpoints(_ values:[WirelessEndpoint]) {
    guard values != endpoints else {return}
    endpoints=values
    attempts=attempts.filter { key,_ in values.contains{$0.address==key} }
    rememberLiveServices()
    schedule()
  }
  func update(_ list:[Device]) {
    let wasOnline = !online.isEmpty
    allRoutes=list
    // ADB may advertise the same transport under both IP:port and its mDNS
    // service. Keep the selected route stable. Never merge by model or IP.
    var chosen=[String:Device]()
    for dev in list where dev.state == .online && dev.transport == .wifi {
      if chosen[dev.phoneID] == nil || online.contains(where:{$0.id==dev.id}) {
        chosen[dev.phoneID]=dev
      }
    }
    devices=list.filter { $0.transport != .wifi || $0.state != .online || chosen[$0.phoneID]?.id == $0.id }
    rememberLiveServices()
    if !busy {
      if !online.isEmpty && (!wasOnline || message?.level == .error) {message=nil;pairedHost=nil;attempts.removeAll()}
      if online.isEmpty && message?.level == .success {message=nil}
    }
    schedule()
  }

  private func remember(_ serial:String) {
    var set=Set(defaults.stringArray(forKey:"wireless.services") ?? [])
    if set.insert(serial).inserted {defaults.set(Array(set),forKey:"wireless.services")}
  }
  private func rememberLiveServices() {
    // Record service identities only for a phone that ADB actually authenticated.
    for dev in allRoutes where dev.state == .online && dev.transport == .wifi {
      if dev.id.contains("._adb-tls-connect._tcp") {remember(dev.id)}
      else if let ep=connections.first(where:{$0.matches(dev)}),dev.phoneID != dev.id,
              ep.serviceName.hasPrefix("adb-"+dev.phoneID+"-") {remember(ep.adbSerial)}
    }
  }

  func aliases(for dev:Device)->[Device] {
    allRoutes.filter{$0.transport == .wifi && $0.state == .online && $0.phoneID == dev.phoneID && $0.id != dev.id}
  }
  func pause(_ dev:Device) {
    for alias in aliases(for:dev) {suspended.insert(alias.id)}
    suspended.insert(dev.id)
    if let ep=connections.first(where:{$0.matches(dev)}) {suspended.insert(ep.adbSerial)}
    retry?.cancel()
    if background {cancel()}
    message=Notice(.info,"已暂停自动重连","手动选择手机即可重新连接。")
  }
  private var next:WirelessEndpoint? {
    guard running,automatic,!busy,devices.allSatisfy({$0.state != .online}) else {return nil}
    return knownConnections.filter { ep in !suspended.contains(ep.adbSerial) && !suspended.contains(ep.address) &&
      !devices.contains(where:{dev in dev.state == .unauthorized && ep.matches(dev)}) }
      .min {attempts[$0.address,default:0] < attempts[$1.address,default:0]}
  }
  private func schedule() {
    retry?.cancel()
    guard let ep=next else {return}
    let delays=[1,5,15,45]
    let delay=delays[min(attempts[ep.address] ?? 0,delays.count-1)]
    retry=Task { [weak self] in
      do {try await Task.sleep(for:.seconds(delay))}catch{return}
      guard let self,self.next==ep else {return}
      self.attempts[ep.address,default:0]+=1
      self.connect(ep,auto:true)
    }
  }
  func cancel(pause:Bool=true) {
    if pause,let ep=activeTarget {suspended.insert(ep.adbSerial);suspended.insert(ep.address)}
    activeTarget=nil
    token=UUID();action?.cancel();action=nil;busy=false;background=false
    message=Notice(.info,"已停止尝试","可重新选择设备连接。")
  }
  func clearNotice() {if !busy {message=nil;pairedHost=nil}}
  func pair(_ ep:WirelessEndpoint,code:String) {perform(ep,code:code,auto:false)}
  func connect(_ ep:WirelessEndpoint,auto:Bool=false) {
    let target=connections.first(where:{$0.address==ep.address}) ?? ep
    perform(target,code:nil,auto:auto)
  }
  private func perform(_ ep:WirelessEndpoint,code:String?,auto:Bool) {
    guard !busy else {return}
    retry?.cancel()
    if !auto { suspended.remove(ep.adbSerial);suspended.remove(ep.address) }
    busy=true; background=auto; pairedHost=nil;activeTarget=ep
    token=UUID()
    let id=token
    message=Notice(.working,code == nil ? (auto ? "正在自动重连…":"正在连接…"):"正在配对…",ep.address)
    action=Task { [weak self] in
      guard let self,self.token==id else {return}
      defer {self.finish(id)}
      var paired=false
      do {
        var target=ep
        if let code {
          let guid=try await self.client.pair(host:ep.host,port:ep.port,code:code)
          try Task.checkCancellation()
          paired=true
          if let guid {self.remember(guid+"._adb-tls-connect._tcp")}
          self.message=Notice(.working,"配对成功，正在查找连接端口…","请保持手机的无线调试开启。")
          var found:WirelessEndpoint?
          for _ in 0..<40 {
            if let guid,let d=self.online.first(where:{$0.id==guid+"._adb-tls-connect._tcp"}) {
              self.confirm(d);return
            }
            found=WirelessEndpoint.connection(afterPairing:ep.host,guid:guid,in:self.connections)
            if found != nil {break}
            if guid==nil,let d=self.online.first(where:{$0.id.hasPrefix(ep.host+":")}) {self.confirm(d);return}
            try await Task.sleep(for:.milliseconds(200))
          }
          guard let found else {
            self.message=Notice(.warning,"已配对，尚未连接","未发现连接端口。请填无线调试主页的端口，无需再次输入配对码。")
            self.pairedHost=ep.host
            return
          }
          target=found
          self.activeTarget=found
          self.message=Notice(.working,"已配对，正在连接…",target.address)
        }
        if let d=self.device(target) {self.confirm(d);return}
        try await self.client.connect(host:target.host,port:target.port)
        try Task.checkCancellation()
        self.message=Notice(.working,"正在确认手机是否在线…",target.address)
        for _ in 0..<25 {
          let live=self.connections.first(where:{$0.address==target.address}) ?? target
          if let d=self.device(live) {self.confirm(d);return}
          if self.devices.contains(where:{live.matches($0) && $0.state == .unauthorized}) {
            throw ADBWirelessClient.WirelessError.connectUnverified
          }
          try await Task.sleep(for:.milliseconds(200))
        }
        throw ADBWirelessClient.WirelessError.timedOut
      } catch {
        guard self.token==id,!Task.isCancelled else {return}
        if let target=self.activeTarget,let d=self.device(target),code==nil || paired {self.confirm(d);return}
        if paired {self.pairedHost=ep.host}
        self.message=Notice(.error,paired ? "配对成功，连接失败" : (code != nil ? "配对失败":(auto ? "自动重连未成功":"连接失败")),Self.reason(error,pairing:code != nil && !paired))
      }
    }
  }
  private func confirm(_ dev:Device) {
    suspended.remove(dev.id)
    attempts.removeAll()
    SessionCoordinator.shared.trustDevice(dev.id)
    message=Notice(.success,"已连接 "+dev.displayTitle,address(dev))
  }
  private func finish(_ id:UUID) {
    guard token==id else {return}
    busy=false;background=false;action=nil;activeTarget=nil;schedule()
  }
  static func reason(_ error:Error,pairing:Bool)->String {
    let port=pairing ? "配对码弹窗里的端口":"无线调试主页的连接端口"
    guard let e=error as? ADBWirelessClient.WirelessError else {return error.localizedDescription}
    switch e {
    case .timedOut:return "等待超时。请确认两端在同一 Wi-Fi，并核对"+port+"。"
    case .refused:return "手机拒绝连接。请检查无线调试是否开启，并重新查看"+port+"。"
    case .unreachable:return "无法到达手机。请检查 Mac 的本地网络权限、Wi-Fi 和 VPN，使用手机 Wi-Fi 地址。"
    case .connectUnverified:return "未获手机授权。请解锁手机并确认授权，或重新配对。"
    case .pairingInvalidCode:return "配对码不正确或已过期。请重新打开配对码弹窗。"
    case .pairingSwitchFailed:return "请打开「使用配对码配对设备」，核对弹窗中的临时端口和新配对码。"
    case .addressInvalid:return "请使用 IPv4 地址和 1 至 65535 之间的端口。"
    case .adbMissing:return "找不到随应用安装的 adb，请重新安装应用。"
    case .adb(let text):return text.isEmpty ? "ADB 没有返回连接结果，请重试。":text
    }
  }
}
