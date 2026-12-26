import Testing
import DeviceDiscovery
import SharedModels

private func route(_ name:String, _ type:Device.Transport, phone:String="phone", online:Bool=true) -> Device {
  var device=Device(id:name,model:"same model",transport:type,state:online ? .online:.offline)
  device.hardwareSerial=phone
  return device
}

private let usb=route("phone",.usb)
private let wifi=route("wireless",.wifi)

private func candidate(_ routes:[Device], trusted:Set<String>=["wireless"], active:Set<String>=[],
                       busy:Set<String>=[], stopped:Set<String>=[], attempted:Set<String>=[]) -> String? {
  MirrorDiscovery.candidate(routes:routes,trusted:trusted,active:active,busy:busy,stopped:stopped,attempted:attempted)?.id
}

@Test func picksCableEvenIfWirelessAppearsFirst(){
  #expect(candidate([wifi,usb]) == usb.id)
  #expect(candidate([usb,wifi]) == usb.id)
  #expect(candidate([usb,wifi],active:["phone"]) == nil)
}

@Test func authorizationAndIdentityAreRequired(){
  #expect(candidate([usb,route("wireless",.wifi,phone:"other")]) == wifi.id)
  #expect(candidate([route("phone",.usb,online:false),wifi]) == wifi.id)
  #expect(candidate([usb,route("wireless",.wifi,online:false)]) == nil)
  #expect(candidate([wifi,usb],trusted:[]) == nil)
}

@Test func honorsStopAndSwitch(){
  #expect(candidate([usb,wifi],busy:["phone"]) == nil)
  #expect(candidate([usb,wifi],stopped:["phone"]) == nil)
  #expect(candidate([usb,wifi],attempted:[usb.id]) == wifi.id)
}

@Test func singleScreenAndVirtualDisplays(){
  #expect(!MirrorDiscovery.requiresPanelCheck("0\r\n",current:0))
  #expect(MirrorDiscovery.requiresPanelCheck("1\n",current:0))
  #expect(MirrorDiscovery.requiresPanelCheck("0\n1\n",current:0))
  #expect(MirrorDiscovery.requiresPanelCheck("",current:0))
}

@Test func allowTransientCableLossAndPreserveStops() {
  #expect(MirrorDiscovery.requiresGrace(online:[wifi],activeSerials:[usb.id],stopped:[]))
  #expect(!MirrorDiscovery.requiresGrace(online:[wifi,usb],activeSerials:[usb.id],stopped:[]))
  #expect(!MirrorDiscovery.requiresGrace(online:[wifi],activeSerials:[],stopped:["phone"]))
  #expect(MirrorDiscovery.requiresGrace(online:[],activeSerials:[],stopped:["phone"]))
}

@Test func onlyAutomaticallySelectedWirelessMirrorsCanRecover() {
  func restore(_ routes:[Device],manual:Bool=false,recording:Bool=false) -> String? {
    MirrorDiscovery.recoveryCable(active:wifi,automaticallySelected:!manual,routes:routes,recording:recording)?.id
  }
  #expect(restore([wifi,usb]) == usb.id)
  #expect(restore([wifi,usb],manual:true) == nil)
  #expect(restore([wifi,usb],recording:true) == nil)
  #expect(restore([wifi,route("other",.usb,phone:"other")]) == nil)
  #expect(restore([wifi,route("phone",.usb,online:false)]) == nil)
  #expect(restore([wifi]) == nil)
}
