import SwiftUI
import AppKit
import DeviceDiscovery
import SharedModels

struct MenuBarContent:View {
  @EnvironmentObject var monitor:DeviceMonitor
  @ObservedObject private var sessions=SessionCoordinator.shared
  let openWindow:OpenWindowAction
  let openSettings:OpenSettingsAction

  var body:some View {
    let groups=Dictionary(grouping:sessions.connected,by:\.phoneID)
    VStack(alignment:.leading,spacing:11) {
      HStack {
        Button {sessions.showHome()} label:{Label("设备首页",systemImage:"house")}.buttonStyle(.plain).font(.headline)
        Spacer()
        Text("\(groups.count) 台设备").foregroundStyle(.secondary).font(.caption)
      }
      if groups.isEmpty {
        Text("连接 USB 数据线并允许调试，或添加无线设备。").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
      }
      ForEach(groups.keys.sorted(),id:\.self) { key in
        if let routes=groups[key],let first=routes.first {
          PhoneCard(first:first,routes:routes)
        }
      }
      if monitor.devices.contains(where:{$0.transport == .usb && $0.state == .unauthorized}) {
        Label("请解锁手机并允许 USB 调试",systemImage:"lock").foregroundStyle(.orange)
      }
      Divider()
      Button { PhoneStatus.shared.dismiss(); NSApp.activate(ignoringOtherApps:true); openWindow(id:WindowID.pairing) } label: {
        Label("添加无线设备…",systemImage:"wifi.router")
      }.buttonStyle(.plain)
      HStack {
        Button {PhoneStatus.shared.dismiss();NSApp.activate();openSettings()} label:{ Label("设置…",systemImage:"gearshape") }
        Spacer()
        Button {NSApp.terminate(nil)} label:{Label("退出应用",systemImage:"power")}
          .keyboardShortcut("q",modifiers:.command)
      }.buttonStyle(.plain)
    }.padding(14).frame(width:326)
  }
}

private struct PhoneCard:View {
  let first:Device
  let routes:[Device]
  @ObservedObject private var sessions=SessionCoordinator.shared
  @ObservedObject private var pinned=PinnedStats.shared
  @State private var expanded=false
  @State private var choice:String?
  var body:some View {
    let live=sessions.active(for:first.phoneID)
    let target=live ?? routes.first(where:{$0.id==choice}) ?? first
    let working=sessions.busy.contains(first.phoneID)
    VStack(alignment:.leading,spacing:11) {
      HStack(spacing:7) {
        Circle().fill(live == nil ? Color.secondary : Color.green).frame(width:7,height:7)
        Text(target.displayTitle).font(.headline).lineLimit(1)
        Spacer()
        Text(working ? "连接处理中…" : live.map{ $0.linkName+" 投屏中" } ?? "已连接").font(.caption).foregroundStyle(.secondary)
      }
      HStack(spacing:6) {
        ForEach(routes,id:\.id) { route in
          let selected=target.id==route.id
          Button {
            choice=route.id
            if live != nil && !selected { Task {await sessions.startMirror(for:route)} }
          } label:{
            HStack(spacing:5) {
              Image(systemName:route.transport == .usb ? "cable.connector":"wifi")
              Text(selected ? route.linkName : "切换到 "+route.linkName)
              if selected {Image(systemName:"checkmark").font(.caption.bold())}
            }
            .frame(maxWidth:.infinity,minHeight:30)
            .foregroundStyle(selected ? Color.accentColor : Color.primary)
            .background(selected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:7))
            .contentShape(Rectangle())
          }.buttonStyle(.plain).disabled(working || selected)
           .accessibilityLabel(selected ? "当前连接 "+route.linkName : "切换到 "+route.linkName)
        }
      }
      if let live {
        let fixed = pinned.phone == live.phoneID
        HStack {
          Text("实时参数").font(.subheadline.weight(.medium))
          Spacer()
          Button {pinned.toggle(live)} label:{
            Label(fixed ? "取消置顶":"置顶",systemImage:fixed ? "pin.fill":"pin")
              .font(.caption.weight(.medium)).padding(.horizontal,7).frame(height:24)
              .background(Color.accentColor.opacity(0.10),in:Capsule())
          }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
            .accessibilityLabel(fixed ? "取消参数置顶":"置顶实时参数")
            .help("在最前面显示可拖动的实时参数浮窗")
        }
        StreamInfo(serial:live.id).id(live.id)
      }
      HStack(spacing:6) {
        if let live {
          Button {Task {await sessions.stopMirror(for:live)}} label:{
            Label("停止投屏",systemImage:"stop.fill")
          }.tint(.red).disabled(working)
        } else {
          Button {Task {await sessions.startMirror(for:target)}} label:{
            Label("开始投屏",systemImage:"play.fill")
          }.buttonStyle(.borderedProminent).disabled(working)
        }
        Button {sessions.openFiles(for:target).openAlbum()} label:{Label("相册",systemImage:"photo.stack")}
          .help("打开手机相册，选择照片或视频导出")
        Button {sessions.openFiles(for:target).openBrowser()} label:{Label("文件",systemImage:"folder")}
        Spacer()
        Button {expanded.toggle()} label:{
          HStack(spacing:4){Text("更多");Image(systemName:expanded ? "chevron.up":"chevron.down").font(.caption)}.frame(minWidth:44,minHeight:28).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("更多操作")
      }
      .controlSize(.small)
      if expanded {
        Divider()
        HStack {
          Button("相机"){Task {await sessions.openCamera(for:target)}}
          if target.supportsFreeform {Button("桌面"){Task{await sessions.openDesktop(for:target)}}}
          Spacer()
          if let wifi=routes.first(where:{$0.transport == .wifi}) {
            Button("断开 Wi-Fi"){Task{await sessions.disconnectWirelessDevice(for:wifi)}}.disabled(working)
          }
        }
      }
    }
    .padding(12).background(.background.secondary,in:RoundedRectangle(cornerRadius:12))
  }
}

@MainActor
final class PhoneStatus:NSObject {
  static let shared=PhoneStatus()
  private var item:NSStatusItem?
  private let panel=NSPopover()
  private var observing=false

  func configure(monitor:DeviceMonitor,window:OpenWindowAction,settings:OpenSettingsAction) {
    panel.behavior = .transient
    panel.animates=false
    let content=MenuBarContent(openWindow:window,openSettings:settings).environmentObject(monitor)
    let host=NSHostingController(rootView:content)
    host.sizingOptions=[.preferredContentSize]
    panel.contentViewController=host
    if !observing {
      NotificationCenter.default.addObserver(self,selector:#selector(updateIcon),name:UserDefaults.didChangeNotification,object:UserDefaults.standard)
      observing=true
    }
    updateIcon()
  }

  @objc private func updateIcon() {
    let enabled=UserDefaults.standard.object(forKey:"showMenuBarIcon") as? Bool ?? true
    if !enabled {
      if let item {dismiss(); self.item=nil; NSStatusBar.system.removeStatusItem(item)}
      return
    }
    guard item==nil else {return}
    let entry=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
    item=entry
    entry.button?.image=NSImage(systemSymbolName:"iphone",accessibilityDescription:"DroidMirroring")
    entry.button?.toolTip="DroidMirroring · 设备首页与投屏"
    entry.button?.target=self
    entry.button?.action=#selector(togglePanel)
  }
  func dismiss() {if panel.isShown {panel.performClose(nil)}}
  @objc private func togglePanel() {
    guard let button=item?.button else {return}
    if panel.isShown {dismiss();return}
    panel.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
  }
}
