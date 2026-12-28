import SwiftUI
import AppKit
import Combine
import os
import UserNotifications
import DeviceDiscovery
import ScrcpyClient
import SharedModels

@main
struct DroidMirroringApp: App {
  init() {
    setvbuf(stdout, nil, _IONBF, 0)   // log to /tmp/droidmirroring.log without buffering
    setvbuf(stderr, nil, _IONBF, 0)
  }

  @AppStorage("showMenuBarIcon") private var showMenuBarIcon=true
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

  /// App version string from Info.plist
  private var appVersion: String {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
  }

  var body: some Scene {
    WindowGroup("DroidMirroring", id:"device-home") {
      DeviceHome().environmentObject(appDelegate.monitor)
    }
    .defaultSize(width:1020,height:650)
    .commands {
      CommandGroup(replacing: .newItem) {}
      CommandMenu("手机") {
        PhoneCommands()
        Divider()
        Toggle("在菜单栏显示手机图标",isOn:$showMenuBarIcon)
      }
      // About menu
      CommandGroup(after: .appInfo) {
        Button("检查更新…") {
          NSWorkspace.shared.open(URL(string: "https://github.com/matyle/droidMirroring-mac/releases/latest")!)
        }
        Divider()
        Button("官方网站") {
          let isChineseUI = Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true
          let site = "https://droidmirroring.kinboard.top/"
          if let url = URL(string: isChineseUI ? site : site + "en/") {
            NSWorkspace.shared.open(url)
          }
        }
        Button("GitHub 仓库") {
          if let url = URL(string: "https://github.com/matyle/droidMirroring-mac") {
            NSWorkspace.shared.open(url)
          }
        }
        Button("了解 KodaPad 完整版（免调试伴侣）…") {
          if let url = URL(string: "https://kodapad.kinboard.top") {
            NSWorkspace.shared.open(url)
          }
        }
        Divider()
        Button("关于 DroidMirroring \(appVersion)") {
          NSApp.orderFrontStandardAboutPanel(options: [
            NSApplication.AboutPanelOptionKey.applicationIcon: NSApp.applicationIconImage as Any,
            NSApplication.AboutPanelOptionKey.applicationName: "DroidMirroring",
            NSApplication.AboutPanelOptionKey.applicationVersion: appVersion,
            NSApplication.AboutPanelOptionKey.version: "Swift 6 · Graphite Cobalt",
          ])
        }
      }
    }

    Settings {
      SettingsView()
        .environmentObject(appDelegate.monitor)
    }

    // Pairing UI lives in a Window so it can be summoned by id from the
    // menu bar or the Dock-icon-reopen handler. Suppressed on launch so a
    // first run doesn't pop unexpected chrome — discovered devices land in
    // Mirror first.
    Window("无线连接", id: WindowID.pairing) {
      PairingWindow()
    }
    .defaultSize(width:640,height:550)
    .windowResizability(.contentMinSize)
    .restorationBehavior(.disabled)
    .defaultLaunchBehavior(.suppressed)
  }
}

/// Window identifiers kept centralised — SwiftUI's `Window` id matching is
/// string-based and easy to drift out of sync with imperative open/close code.
enum WindowID {
  static let pairing = "droidmirroring.pairing"
}

/// Owns device discovery and Dock reopening.
/// Holds the singleton `DeviceMonitor`, wires Combine → SessionCoordinator
/// auto-mirror, and intercepts Quit + Dock-icon-reopen.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, ObservableObject {
  let monitor: DeviceMonitor = DeviceMonitor(
    adbBinary: Bundle.main.url(forResource: "adb", withExtension: nil)
  )
  private var deviceCancellable: AnyCancellable?

  func applicationDidFinishLaunching(_ notification: Notification) {
    // Keep a Dock icon — without it, users have no visible signal that the
    // app is running until they spot the menu bar item. The Dock icon also
    // gives us a proper "click to reopen" target.
    NSApp.setActivationPolicy(.regular)
    ShortcutRouter.shared.install()
    UNUserNotificationCenter.current().delegate = self

    monitor.start()
    WirelessLink.shared.start()
    Task { [monitor] in
      try? await Task.sleep(nanoseconds: 1_500_000_000)
      guard !SessionCoordinator.shared.hasActiveSession else { return }
      await monitor.sweepStaleScrcpyServers()
    }
    deviceCancellable = monitor.$devices
      .removeDuplicates()
      .sink { devices in
        Task { @MainActor in
          WirelessLink.shared.update(devices)
          SessionCoordinator.shared.autoMirrorIfNeeded(devices: WirelessLink.shared.devices)
        }
      }
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    Task { @MainActor in
      WirelessLink.shared.stop()
      await SessionCoordinator.shared.shutdownEverything()
      NSApp.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool { false }

  func applicationShouldHandleReopen(_ sender:NSApplication, hasVisibleWindows:Bool)->Bool {
    if !hasVisibleWindows {
      if SessionCoordinator.shared.presentHome != nil {
        SessionCoordinator.shared.showHome()
        return false
      }
      return true
    }
    return true
  }

  func applicationDockMenu(_ sender:NSApplication)->NSMenu? {
    let menu=NSMenu()
    let sessions=SessionCoordinator.shared
    let target=sessions.homeDevice
    let status=menu.addItem(withTitle:target.map{$0.displayTitle+" · "+$0.linkName+" 已连接"} ?? "未连接手机",action:nil,keyEquivalent:"")
    status.isEnabled=false
    menu.addItem(.separator())
    for (index,name) in ["设备首页","投屏","文件传输","手机相册"].enumerated() {
      let item=menu.addItem(withTitle:name,action:#selector(openDockItem(_:)),keyEquivalent:"")
      item.tag=index
      item.target=self
      if index>0 && target==nil {item.action=nil}
    }
    return menu
  }

  @objc private func openDockItem(_ sender:NSMenuItem) {
    let sessions=SessionCoordinator.shared
    guard let device=sessions.homeDevice else {sessions.showHome();return}
    NSApp.activate(ignoringOtherApps:true)
    switch sender.tag {
    case 1: Task {await sessions.startMirror(for:device)}
    case 2: sessions.openFiles(for:device).openBrowser()
    case 3: sessions.openFiles(for:device).openAlbum()
    default: sessions.showHome()
    }
  }

  @objc func openPairing(_ sender: Any?) {
    // Routed via the responder chain so MenuBarContent / PairingWindow can
    // bind to it via @Environment(\.openWindow).
  }

  // MARK: UNUserNotificationCenterDelegate

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    [.banner, .sound]
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse
  ) async {
    let info = response.notification.request.content.userInfo
    let serial = info["serial"] as? String
    let pkg = info["packageName"] as? String
    await MainActor.run {
      NSApp.activate(ignoringOtherApps: true)
      guard let serial else { return }
      if let win = NSApp.windows.first(where: {
        ($0.windowController as? MirrorWindowController)?.deviceSerial == serial
      }), let controller = win.windowController as? MirrorWindowController {
        win.makeKeyAndOrderFront(nil)
        if let pkg, !pkg.isEmpty {
          Task {
            if let writer = await controller.session.control {
              try? await writer.send(.startApp(pkg))
            }
          }
        }
      }
    }
  }
}
