import SwiftUI
import AppKit
import Combine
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
        MenuRowButton {sessions.showHome()} label:{Label("设备首页",systemImage:"house").font(.headline)}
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
      MenuRowButton(fullWidth: true, subtleFill: true) {
        PhoneStatus.shared.dismiss()
        NSApp.activate(ignoringOtherApps:true)
        openWindow(id:WindowID.pairing)
      } label: {
        HStack {
          Label("添加无线设备…",systemImage:"wifi.router")
          Spacer()
          Image(systemName:"chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
        }
      }
      HStack(spacing: 8) {
        MenuRowButton(fullWidth: true, subtleFill: true) {
          PhoneStatus.shared.dismiss()
          NSApp.activate(ignoringOtherApps:true)
          openSettings()
        } label: {
          Label("设置…",systemImage:"gearshape").frame(maxWidth:.infinity,alignment:.center)
        }
        MenuRowButton(fullWidth: true, subtleFill: true) {
          NSApp.terminate(nil)
        } label: {
          Label("退出应用",systemImage:"power").frame(maxWidth:.infinity,alignment:.center)
        }
        .keyboardShortcut("q",modifiers:.command)
      }
    }
    .padding(14)
    .frame(width:348)
    .background(Color(nsColor: .windowBackgroundColor))
  }
}

private struct MenuRowButton<Label: View>: View {
  var fullWidth: Bool = false
  var subtleFill: Bool = false
  let action: () -> Void
  @ViewBuilder let label: () -> Label
  @State private var hovered = false

  var body: some View {
    Button(action: action) {
      label()
        .foregroundStyle(.primary)
        .frame(maxWidth: fullWidth ? .infinity : nil, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
          hovered
            ? Color.accentColor.opacity(0.14)
            : (subtleFill ? Color(nsColor: .controlBackgroundColor) : Color.clear),
          in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 8)
            .stroke(
              hovered ? Color.accentColor.opacity(0.35) : (subtleFill ? Color.primary.opacity(0.10) : Color.clear),
              lineWidth: 1
            )
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovered = $0 }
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
            Label("停止投屏",systemImage:"stop.fill").fixedSize(horizontal:true,vertical:false)
          }.tint(.red).disabled(working)
        } else {
          Button {Task {await sessions.startMirror(for:target)}} label:{
            Label("开始投屏",systemImage:"play.fill").fixedSize(horizontal:true,vertical:false)
          }.buttonStyle(.borderedProminent).disabled(working)
        }
        Button {sessions.openFiles(for:target).openAlbum()} label:{Label("相册",systemImage:"photo.stack").fixedSize(horizontal:true,vertical:false)}
          .help("打开手机相册，选择照片或视频导出")
        Button {sessions.openFiles(for:target).openBrowser()} label:{Label("文件",systemImage:"folder").fixedSize(horizontal:true,vertical:false)}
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
    .padding(12)
    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
  }
}

@MainActor
final class PhoneStatus:NSObject {
  static let shared=PhoneStatus()
  private var item:NSStatusItem?
  private let panel=NSPopover()
  private var observing=false
  private var sessionSub: AnyCancellable?

  func configure(monitor:DeviceMonitor,window:OpenWindowAction,settings:OpenSettingsAction) {
    panel.behavior = .transient
    panel.animates=false
    let content=MenuBarContent(openWindow:window,openSettings:settings).environmentObject(monitor)
    let host=NSHostingController(rootView:content)
    host.sizingOptions=[.preferredContentSize]
    panel.contentViewController=host
    if !observing {
      NotificationCenter.default.addObserver(self,selector:#selector(updateIcon),name:UserDefaults.didChangeNotification,object:UserDefaults.standard)
      sessionSub = SessionCoordinator.shared.objectWillChange
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
          Task { @MainActor in self?.refreshGlyph() }
        }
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
    if item == nil {
      let entry=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
      item=entry
      entry.button?.toolTip="DroidMirroring · 设备首页与投屏"
      entry.button?.target=self
      entry.button?.action=#selector(togglePanel)
    }
    refreshGlyph()
  }

  private func refreshGlyph() {
    guard let button = item?.button else { return }
    let mirroring = SessionCoordinator.shared.hasActiveSession
    button.image = Self.makeStatusIcon(active: mirroring)
  }

  /// Crisp 18x18 template icon matching the DroidMirroring window + Android phone silhouette.
  private static func makeStatusIcon(active: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
      NSColor.labelColor.setStroke()
      NSColor.labelColor.setFill()

      // Back Mac window frame (clipped cleanly where the phone overlaps)
      let winRect = NSRect(x: 1.5, y: 4.0, width: 11.5, height: 10.5)
      let winPath = NSBezierPath(roundedRect: winRect, xRadius: 2.2, yRadius: 2.2)
      winPath.lineWidth = 1.35
      winPath.stroke()

      // Top window bar divider
      let bar = NSBezierPath()
      bar.move(to: NSPoint(x: 1.8, y: 11.8))
      bar.line(to: NSPoint(x: 10.0, y: 11.8))
      bar.lineWidth = 1.0
      bar.stroke()

      // Clear behind overlapping Android phone silhouette
      let phoneOuter = NSRect(x: 9.2, y: 1.5, width: 7.4, height: 13.0)
      NSGraphicsContext.current?.cgContext.saveGState()
      NSGraphicsContext.current?.cgContext.setBlendMode(.clear)
      NSBezierPath(roundedRect: phoneOuter.insetBy(dx: -0.9, dy: -0.9), xRadius: 2.4, yRadius: 2.4).fill()
      NSGraphicsContext.current?.cgContext.restoreGState()

      // Front Android phone outline
      let phonePath = NSBezierPath(roundedRect: phoneOuter, xRadius: 1.8, yRadius: 1.8)
      phonePath.lineWidth = 1.4
      phonePath.stroke()

      if active {
        // Active mirroring: filled inner phone screen + subtle projection dot inside window
        NSBezierPath(roundedRect: phoneOuter.insetBy(dx: 1.8, dy: 2.0), xRadius: 0.8, yRadius: 0.8).fill()
        NSBezierPath(ovalIn: NSRect(x: 4.4, y: 6.4, width: 2.6, height: 2.6)).fill()
      } else {
        // Idle: crisp punch-hole camera dot at top center of phone
        NSBezierPath(ovalIn: NSRect(x: 12.2, y: 12.1, width: 1.4, height: 1.4)).fill()
      }
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "DroidMirroring"
    return image
  }
  func dismiss() {if panel.isShown {panel.performClose(nil)}}
  @objc private func togglePanel() {
    guard let button=item?.button else {return}
    if panel.isShown {dismiss();return}
    NSApp.activate(ignoringOtherApps: true)
    panel.appearance = NSApp.effectiveAppearance
    panel.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
  }
}
