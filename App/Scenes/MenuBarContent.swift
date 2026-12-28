import SwiftUI
import AppKit
import Combine
import DeviceDiscovery
import SharedModels

struct MenuBarContent: View {
  @EnvironmentObject var monitor: DeviceMonitor
  @ObservedObject private var sessions = SessionCoordinator.shared
  let openWindow: OpenWindowAction
  let openSettings: OpenSettingsAction

  var body: some View {
    let groups = Dictionary(grouping: sessions.connected, by: \.phoneID)
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center) {
        HStack(spacing: 6) {
          Circle()
            .fill(!groups.isEmpty ? DLTheme.scarlet : DLTheme.ink3)
            .frame(width: 8, height: 8)
          Text("DroidMirroring")
            .font(.system(size: 14, weight: .heavy))
            .foregroundStyle(DLTheme.ink)
        }
        Spacer()
        DLMonoLabel("\(groups.count) LINKED", color: groups.isEmpty ? DLTheme.ink3 : DLTheme.apricot)
      }
      .padding(.horizontal, 2)

      if groups.isEmpty {
        DLTile(padding: 14) {
          VStack(alignment: .leading, spacing: 8) {
            DLMonoLabel("WAITING FOR PHONE")
            Text("使用数据线连接手机并允许 USB 调试，或开启无线调试在同一 Wi-Fi 下配对。")
              .font(.system(size: 12.5, weight: .medium))
              .foregroundStyle(DLTheme.ink2)
          }
        }
      }

      ForEach(groups.keys.sorted(), id: \.self) { key in
        if let routes = groups[key], let first = routes.first {
          PhoneCard(first: first, routes: routes)
        }
      }

      if monitor.devices.contains(where: { $0.transport == .usb && $0.state == .unauthorized }) {
        Label("请解锁手机并允许 USB 调试", systemImage: "lock")
          .font(.caption.weight(.semibold))
          .foregroundStyle(DLTheme.apricot)
      }

      HStack(spacing: 6) {
        Button {
          sessions.showHome()
        } label: {
          Text("设备控制台").frame(maxWidth: .infinity)
        }
        .buttonStyle(DLRaisedKeyStyle(height: 32))

        Button {
          PhoneStatus.shared.dismiss()
          NSApp.activate(ignoringOtherApps: true)
          openWindow(id: WindowID.pairing)
        } label: {
          Image(systemName: "wifi")
        }
        .buttonStyle(DLRaisedKeyStyle(height: 32))
        .help("添加无线设备")

        Button {
          PhoneStatus.shared.dismiss()
          NSApp.activate(ignoringOtherApps: true)
          openSettings()
        } label: {
          Image(systemName: "gearshape")
        }
        .buttonStyle(DLRaisedKeyStyle(height: 32))
        .help("设置")

        Button {
          NSApp.terminate(nil)
        } label: {
          Image(systemName: "power")
        }
        .buttonStyle(DLRaisedKeyStyle(height: 32))
        .keyboardShortcut("q", modifiers: .command)
        .help("退出 DroidMirroring")
      }
    }
    .padding(13)
    .frame(width: 352)
    .background(DLTheme.canvas)
  }
}

private struct PhoneCard: View {
  let first: Device
  let routes: [Device]
  @ObservedObject private var sessions = SessionCoordinator.shared
  @ObservedObject private var pinned = PinnedStats.shared
  @State private var expanded = false
  @State private var choice: String?

  var body: some View {
    let live = sessions.active(for: first.phoneID)
    let target = live ?? routes.first(where: { $0.id == choice }) ?? first
    let working = sessions.busy.contains(first.phoneID)

    DLTile(padding: 13) {
      VStack(alignment: .leading, spacing: 11) {
        HStack(alignment: .top, spacing: 8) {
          VStack(alignment: .leading, spacing: 3) {
            DLMonoLabel(
              working
                ? "CONNECTING…"
                : (live.map { "● \($0.linkName) MIRRORING" } ?? "\(target.linkName) READY"),
              color: live != nil ? DLTheme.scarlet : DLTheme.ink2
            )
            Text(target.displayTitle)
              .font(.system(size: 15, weight: .heavy))
              .foregroundStyle(DLTheme.ink)
              .lineLimit(1)
          }
          Spacer(minLength: 6)
          if let live {
            let fixed = pinned.phone == live.phoneID
            Button {
              pinned.toggle(live)
            } label: {
              HStack(spacing: 4) {
                Image(systemName: fixed ? "pin.fill" : "pin")
                Text(fixed ? "已置顶" : "置顶参数")
              }
            }
            .buttonStyle(DLRaisedKeyStyle(height: 26))
            .help("在屏幕右上角置顶实时帧率与延迟浮窗")
          }
        }

        if routes.count > 1 {
          HStack(spacing: 6) {
            ForEach(routes, id: \.id) { route in
              let selected = target.id == route.id
              Button {
                choice = route.id
                if live != nil && !selected {
                  Task { await sessions.startMirror(for: route) }
                }
              } label: {
                HStack(spacing: 5) {
                  Circle()
                    .fill(selected ? DLTheme.scarlet : DLTheme.ink3)
                    .frame(width: 6, height: 6)
                  Image(systemName: route.transport == .usb ? "cable.connector" : "wifi")
                    .font(.system(size: 11, weight: .semibold))
                  Text(selected ? route.linkName : "切到 \(route.linkName)")
                    .font(.system(size: 11.5, weight: .bold))
                }
                .foregroundStyle(DLTheme.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(
                  RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? DLTheme.raised : DLTheme.canvas.opacity(0.6))
                )
                .overlay(
                  RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? DLTheme.scarlet.opacity(0.65) : DLTheme.hairline, lineWidth: 1)
                )
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .disabled(working || selected)
            }
          }
        }

        if let live {
          StreamInfo(serial: live.id)
            .id(live.id)
            .padding(.vertical, 2)
        }

        HStack(spacing: 6) {
          if let live {
            Button {
              Task { await sessions.stopMirror(for: live) }
            } label: {
              HStack(spacing: 4) {
                Image(systemName: "stop.fill")
                  .foregroundStyle(DLTheme.scarlet)
                Text("停止")
              }
            }
            .buttonStyle(DLRaisedKeyStyle(height: 30))
            .disabled(working)
          } else {
            Button {
              Task { await sessions.startMirror(for: target) }
            } label: {
              HStack(spacing: 5) {
                Image(systemName: "play.fill")
                Text("投屏")
              }
              .font(.system(size: 12, weight: .bold))
              .foregroundStyle(.white)
              .padding(.horizontal, 13)
              .frame(height: 30)
              .background(Capsule().fill(DLTheme.scarlet))
            }
            .buttonStyle(.plain)
            .disabled(working)
          }

          Button {
            sessions.openFiles(for: target).openAlbum()
          } label: {
            Text("相册")
          }
          .buttonStyle(DLRaisedKeyStyle(height: 30))

          Button {
            sessions.openFiles(for: target).openBrowser()
          } label: {
            Text("文件")
          }
          .buttonStyle(DLRaisedKeyStyle(height: 30))

          Spacer(minLength: 0)

          Button {
            expanded.toggle()
          } label: {
            Image(systemName: expanded ? "chevron.up" : "ellipsis")
          }
          .buttonStyle(DLRaisedKeyStyle(height: 30))
          .accessibilityLabel("更多操作")
        }

        if expanded {
          Rectangle().fill(DLTheme.hairline).frame(height: 1)
          HStack(spacing: 6) {
            Button("手机相机") {
              Task { await sessions.openCamera(for: target) }
            }
            .buttonStyle(DLRaisedKeyStyle(height: 28))

            if target.supportsFreeform {
              Button("桌面模式") {
                Task { await sessions.openDesktop(for: target) }
              }
              .buttonStyle(DLRaisedKeyStyle(height: 28))
            }

            Spacer(minLength: 0)

            if let wifi = routes.first(where: { $0.transport == .wifi }) {
              Button("断开无线") {
                Task { await sessions.disconnectWirelessDevice(for: wifi) }
              }
              .buttonStyle(DLRaisedKeyStyle(height: 28))
              .disabled(working)
            }
          }
        }
      }
    }
  }
}

@MainActor
final class PhoneStatus: NSObject {
  static let shared = PhoneStatus()
  private var item: NSStatusItem?
  private let panel = NSPopover()
  private var observing = false
  private var sessionSub: AnyCancellable?

  func configure(monitor: DeviceMonitor, window: OpenWindowAction, settings: OpenSettingsAction) {
    panel.behavior = .transient
    panel.animates = false
    let content = MenuBarContent(openWindow: window, openSettings: settings).environmentObject(monitor)
    let host = NSHostingController(rootView: content)
    host.sizingOptions = [.preferredContentSize]
    panel.contentViewController = host
    if !observing {
      NotificationCenter.default.addObserver(self, selector: #selector(updateIcon), name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
      sessionSub = SessionCoordinator.shared.objectWillChange
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
          Task { @MainActor in self?.refreshGlyph() }
        }
      observing = true
    }
    updateIcon()
  }

  @objc private func updateIcon() {
    let enabled = UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? true
    if !enabled {
      if let item { dismiss(); self.item = nil; NSStatusBar.system.removeStatusItem(item) }
      return
    }
    if item == nil {
      let entry = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
      item = entry
      entry.button?.toolTip = "DroidMirroring · 设备控制台与投屏"
      entry.button?.target = self
      entry.button?.action = #selector(togglePanel)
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

      let winRect = NSRect(x: 1.5, y: 4.0, width: 11.5, height: 10.5)
      let winPath = NSBezierPath(roundedRect: winRect, xRadius: 2.2, yRadius: 2.2)
      winPath.lineWidth = 1.35
      winPath.stroke()

      let bar = NSBezierPath()
      bar.move(to: NSPoint(x: 1.8, y: 11.8))
      bar.line(to: NSPoint(x: 10.0, y: 11.8))
      bar.lineWidth = 1.0
      bar.stroke()

      let phoneOuter = NSRect(x: 9.2, y: 1.5, width: 7.4, height: 13.0)
      NSGraphicsContext.current?.cgContext.saveGState()
      NSGraphicsContext.current?.cgContext.setBlendMode(.clear)
      NSBezierPath(roundedRect: phoneOuter.insetBy(dx: -0.9, dy: -0.9), xRadius: 2.4, yRadius: 2.4).fill()
      NSGraphicsContext.current?.cgContext.restoreGState()

      let phonePath = NSBezierPath(roundedRect: phoneOuter, xRadius: 1.8, yRadius: 1.8)
      phonePath.lineWidth = 1.4
      phonePath.stroke()

      if active {
        NSBezierPath(roundedRect: phoneOuter.insetBy(dx: 1.8, dy: 2.0), xRadius: 0.8, yRadius: 0.8).fill()
        NSBezierPath(ovalIn: NSRect(x: 4.4, y: 6.4, width: 2.6, height: 2.6)).fill()
      } else {
        NSBezierPath(ovalIn: NSRect(x: 12.2, y: 12.1, width: 1.4, height: 1.4)).fill()
      }
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "DroidMirroring"
    return image
  }

  func dismiss() { if panel.isShown { panel.performClose(nil) } }

  @objc private func togglePanel() {
    guard let button = item?.button else { return }
    if panel.isShown { dismiss(); return }
    NSApp.activate(ignoringOtherApps: true)
    panel.appearance = NSApp.effectiveAppearance
    panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
  }
}
