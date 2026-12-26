import AppKit
import SwiftUI
import Carbon.HIToolbox
import SharedModels

/// Install one local monitor, before menu equivalents and UHID forwarding. No event tap,
/// global monitor, polling or accessibility permission is needed for the shortcuts.
@MainActor
final class ShortcutRouter:ObservableObject {
  static let shared=ShortcutRouter()
  private var monitor:Any?
  private var consumed=Set<UInt16>()
  weak var homeWindow:NSWindow?
  weak var recorderWindow:NSWindow?
  var record:((NSEvent)->Void)?
  var showPreferences:(()->Void)?
  @Published private(set) var mirrorInFront=false
  private var activeMirror:MirrorWindowController? {
    NSApp.keyWindow?.windowController as? MirrorWindowController
  }
  func install() {
    guard monitor==nil else {return}
    monitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.keyUp]) { [weak self] event in
      let handled=MainActor.assumeIsolated {self?.handle(event)==true}
      return handled ? nil:event
    }
    for event in [NSWindow.didBecomeKeyNotification,NSWindow.didResignKeyNotification,
                  NSApplication.didResignActiveNotification,NSApplication.didBecomeActiveNotification] {
      NotificationCenter.default.addObserver(self,selector:#selector(changeWindow),name:event,object:nil)
    }
  }
  @objc private func changeWindow(_ notification:Notification) {
    if notification.name == NSApplication.didResignActiveNotification {consumed.removeAll()}
    DispatchQueue.main.async { [weak self] in
      guard let self else {return}
      let live=NSApp.isActive && self.activeMirror != nil && NSApp.keyWindow?.attachedSheet==nil
      if live != self.mirrorInFront {self.mirrorInFront=live}
    }
  }

  private func handle(_ e:NSEvent)->Bool {
    if e.type == .keyUp {return consumed.remove(e.keyCode) != nil}
    if !e.isARepeat {consumed.remove(e.keyCode)}
    guard NSApp.isActive,let win=NSApp.keyWindow,win.isKeyWindow,
          e.window == nil || e.window === win else {return false}
    if let record,win===recorderWindow {
      if !e.isARepeat {record(e)}
      consumed.insert(e.keyCode)
      return true
    }
    guard win.attachedSheet==nil,win.sheetParent==nil,NSApp.modalWindow==nil else {return false}
    let mirror=activeMirror
    let view=win.firstResponder as? MirrorEventView
    if let view,view.hasMarkedText() {return false}
    if win.firstResponder is NSTextView || win.firstResponder is NSTextField {return false}
    let chord=PhoneChord(event:e)
    if let mirror,chord==PhoneChord(kVK_ANSI_W) {
      if !e.isARepeat {mirror.window?.performClose(nil)}
      consumed.insert(e.keyCode)
      return true
    }
    if let action=ShortcutMap.shared.action(for:chord),
       (mirror != nil && view===mirror?.eventView || (win===homeWindow && !action.mirrorOnly)) {
      consumed.insert(e.keyCode)
      if !e.isARepeat || action.mayRepeat {view?.prepareForShortcut();perform(action)}
      return true
    }
    // Other Command combinations still act like Android Ctrl+C, Ctrl+V, etc.
    // Don't let an auto-repeat escape to a new window after a shortcut changed focus.
    if e.isARepeat && consumed.contains(e.keyCode) {return true}
    return view?.forwardCommand(e)==true
  }

  func openShortcutSettings() {
    UserDefaults.standard.set(SettingsPage.shortcuts.rawValue,forKey:"settings.page")
    showPreferences?()
  }

  func perform(_ action:PhoneAction) {
    guard NSApp.isActive,let win=NSApp.keyWindow,
          win.attachedSheet==nil,win.sheetParent==nil,NSApp.modalWindow==nil else {return}
    if action == .shortcuts {openShortcutSettings();return}
    let mirror=activeMirror
    if action.mirrorOnly {
      mirror?.performPhoneAction(action)
      return
    }
    let sessions=SessionCoordinator.shared
    if action == .dashboard {sessions.showHome();return}
    // A command on one mirror must never act on another phone, even during USB recovery.
    let device:Device?
    if let mirror {
      device=sessions.connected.first(where:{$0.id==mirror.deviceSerial})
    } else {device=sessions.homeDevice}
    guard let device else {
      if let mirror {mirror.showToast("设备未连接")}
      else {sessions.showHome()}
      return
    }
    switch action {
    case .album:sessions.openFiles(for:device).openAlbum()
    case .files:sessions.openFiles(for:device).openBrowser()
    case .mirror:
      if let mirror {win.makeFirstResponder(mirror.eventView)}
      else {sessions.focusOrStart(device)}
    default:break
    }
  }
}

struct ShortcutWindowHook:NSViewRepresentable {
  var onWindow:(NSWindow)->Void
  func makeNSView(context:Context)->Hook {
    let hook=Hook()
    hook.attach=onWindow
    return hook
  }
  func updateNSView(_ view:Hook,context:Context){view.attach=onWindow}
  final class Hook:NSView {
    var attach:((NSWindow)->Void)?
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let window {attach?(window)}
    }
  }
}

/// Menu items use labels from the live binding map. Native key equivalents here would
/// also fire in settings and sheets, so only the local monitor dispatches keystrokes.
struct PhoneCommands:View {
  @ObservedObject private var sessions=SessionCoordinator.shared
  @ObservedObject private var map=ShortcutMap.shared
  @ObservedObject private var router=ShortcutRouter.shared
  var body:some View {
    let device=sessions.homeDevice
    Text(device.map{$0.displayTitle+" · "+$0.linkName+" 已连接"} ?? "未连接手机")
    ForEach([PhoneAction.dashboard,.mirror,.album,.files]) {action in
      Button(map.label(action)){router.perform(action)}.disabled(action.needsDevice && device==nil)
    }
    Divider()
    ForEach([PhoneAction.back,.home,.recents,.findApp,.stats]) {action in
      Button(map.label(action)){router.perform(action)}.disabled(!router.mirrorInFront)
    }
    ForEach([ShortcutSection.search,.system,.image],id:\.self) {section in
      Menu(section.rawValue) {
        ForEach(PhoneAction.allCases.filter{$0.info.section==section && $0 != .stats}) {action in
          Button(map.label(action)){router.perform(action)}
        }
        if section == .system {
          Button(map.label(.quickSettings)){router.perform(.quickSettings)}
          Button(map.label(.down)){router.perform(.down)}
        }
      }.disabled(!router.mirrorInFront)
    }
    Divider()
    Button(map.label(.shortcuts)){router.openShortcutSettings()}
  }
}
