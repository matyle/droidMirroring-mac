import Foundation
import SwiftUI
import ADBKit
import SharedModels
import DeviceDiscovery

enum ResourceLocator {
  static func wirelessClient()->ADBWirelessClient {fatalError("test must never use production ADB")}
}
@MainActor final class SessionCoordinator {
  static let shared=SessionCoordinator()
  var trusted=[String]()
  func trustDevice(_ id:String) {trusted.append(id)}
}

@main struct WirelessRegression {
  @MainActor static func wait(line:Int = #line,_ condition:()->Bool) async throws {
    for _ in 0..<850 {
      if condition() {return}
      try await Task.sleep(for:.milliseconds(20))
    }
    throw NSError(domain:"Wireless test condition not reached",code:line)
  }
  @MainActor static func main() async throws {
    setvbuf(stdout,nil,_IONBF,0)
    typealias EP=WirelessEndpoint
    let host="192.168.1.43"
    let live=EP(kind:.tlsConnect,serviceName:"adb-sample-ab12",host:host,port:35657)
    let other=EP(kind:.tlsConnect,serviceName:"adb-second-cd34",host:"192.168.1.45",port:38672)
    let pair=EP(kind:.tlsPairing,serviceName:"session",host:host,port:41001)
    let endpoints=[other,pair,live]
    precondition(EP.parse("  \(host):35657\n")?.address==live.address)
    for invalid in ["", "127.0.0.1:1","::1:700", "bad:1111","10.0.1.256:10","10.1.1.2:0","10.1.1.2:65536","10.1.1.2:35x","10.1.1.2:15:99"] {
      precondition(EP.parse(invalid)==nil)
    }
    precondition(EP.advertisements("List of discovered mdns services\n\(live.serviceName)\t_adb-tls-connect._tcp.\t\(live.address)\n\(pair.serviceName) _adb-tls-pairing._tcp \(pair.address)\n\(live.serviceName) _adb-tls-connect._tcp \(live.address)\nfake _other._tcp 10.1.1.1:1234")==[live,pair])
    precondition(!live.known([live.address]) && live.known([live.adbSerial]))
    precondition(EP.connection(afterPairing:host,guid:nil,in:endpoints)==live)
    precondition(EP.connection(afterPairing:host,guid:other.serviceName,in:endpoints)==nil)
    precondition(EP.connection(afterPairing:host,guid:nil,in:[pair,other])==nil)
    let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false)
    let bin=directory.appendingPathComponent("mock")
    let trace=directory.appendingPathComponent("calls")
    let suite="dm.test."+UUID().uuidString
    let db=UserDefaults(suiteName:suite)!
    defer {try? FileManager.default.removeItem(at:directory); db.removePersistentDomain(forName:suite)}
    try """
    #!/bin/bash
    echo "$*" >> "${0%/*}/calls"
    case "$1" in
    pair)
      read -r code
      if [[ "$code" != 012345 || "$#" != 2 ]]; then echo 'Wrong password'; exit 1; fi
      echo "Successfully paired to $2 [guid=adb-sample-ab12]" ;;
    connect)
      case "$2" in
      *:35555) echo 'failed to connect: No route to host'; exit 0 ;;
      *:35556) exec /bin/sleep 12 ;;
      *) echo "connected to $2" ;;
      esac ;;
    esac
    """.write(to:bin,atomically:true,encoding:.utf8)
    try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:bin.path)
    let client=ADBWirelessClient(adbBinary:bin)
    let link=WirelessLink(client:client,defaults:db)
    link.updateEndpoints(endpoints)
    link.start(discover:false)
    let tracker=link.$message.sink { print("Wireless test:",$0?.title ?? "idle") }; defer { tracker.cancel() }
    try await Task.sleep(for:.milliseconds(1100))
    precondition(!link.busy && !FileManager.default.fileExists(atPath:trace.path))
    link.pair(pair,code:"111111")
    try await wait{!link.busy}
    precondition(link.message?.level == .error && link.message!.detail.contains("配对码"))
    link.pair(pair,code:"012345")
    try await wait {link.message?.title.contains("确认手机")==true}
    precondition(link.busy && link.message?.level != .success)
    let device=Device(id:live.adbSerial,model:"OPPO",transport:.wifi,state:.online)
    let wrong=Device(id:other.address,transport:.wifi,state:.online)
    link.update([wrong])
    try await Task.sleep(for:.milliseconds(240))
    precondition(link.busy && SessionCoordinator.shared.trusted.isEmpty)
    link.update([device])
    try await wait{!link.busy}
    precondition(SessionCoordinator.shared.trusted==[device.id] && link.message?.level == .success)
    let calls=try String(contentsOf:trace,encoding:.utf8)
    precondition(!calls.contains("012345") && !calls.contains("111111") && calls.contains("connect "+live.address) && !calls.contains("connect "+other.address))
    let moved=EP(kind:.tlsConnect,serviceName:live.serviceName,host:"192.168.1.50",port:36999)
    link.updateEndpoints([other,moved])
    link.update([])
    try await wait{link.message?.title.contains("确认手机")==true}
    let newCalls=try String(contentsOf:trace,encoding:.utf8)
    precondition(newCalls.contains("connect "+moved.address))
    let online=Device(id:moved.address,transport:.wifi,state:.online)
    link.update([online])
    try await wait{!link.busy}
    var viaIP=online,viaService=device
    viaIP.hardwareSerial="sample"
    viaService.hardwareSerial="sample"
    let usb=Device(id:"sample",transport:.usb,state:.online)
    link.update([viaService,usb,viaIP])
    precondition(link.online.count==1 && link.online.first?.id==viaIP.id && link.devices.count==2)
    precondition(link.aliases(for:viaIP).map(\.id)==[viaService.id])
    link.pause(viaIP)
    link.update([])
    try await Task.sleep(for:.milliseconds(1150))
    let pausedCalls=try String(contentsOf:trace,encoding:.utf8)
    precondition(newCalls==pausedCalls)
    link.automatic=false
    link.connect(EP.parse(host+":35555")!)
    try await wait{!link.busy}
    precondition(link.message?.level == .error && link.message!.detail.contains("无法到达"))
    link.connect(EP.parse(host+":35556")!)
    try await Task.sleep(for:.milliseconds(180))
    link.cancel()
    try await Task.sleep(for:.milliseconds(150))
    precondition(!link.busy && link.message?.level == .info)
    link.stop()
    print("Wireless passed: TLS discovery, changed IP/port, no unknown targets, pairing secret, wrong code, online verification, deduplicated Wi-Fi while retaining USB, explicit disconnect, no route and cancellation.")
  }
}
