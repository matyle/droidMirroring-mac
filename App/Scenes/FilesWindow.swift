import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ADBKit
import SharedModels
import DeviceDiscovery

// SyncEntry isn't Identifiable in ADBKit (filesystem names aren't globally unique),
// but within one directory listing the name is unique enough for SwiftUI Table.
extension SyncEntry: @retroactive Identifiable {
  public var id: String { name }
}

struct DeviceHome: View {
  @ObservedObject private var wireless = WirelessLink.shared
  @ObservedObject private var sessions = SessionCoordinator.shared
  @ObservedObject private var keys = ShortcutMap.shared
  @EnvironmentObject private var monitor: DeviceMonitor
  @Environment(\.openWindow) private var openWindow
  @Environment(\.openSettings) private var openSettings

  var body: some View {
    Group {
      if let device = sessions.homeDevice {
        FilesView(viewModel: sessions.browser(for: device).viewModel).id(device.id)
      } else {
        ADBStandbyConsole(
          needsUnlock: sessions.needsUnlock || monitor.devices.contains(where: { $0.state == .unauthorized }),
          statusDetail: standbyStatusText,
          onOpenPairing: { openWindow(id: WindowID.pairing) },
          onOpenSettings: { openSettings() }
        )
      }
    }
    .frame(minWidth: 840, minHeight: 560)
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Menu {
          Button { openWindow(id: WindowID.pairing) } label: { Label("添加无线设备…", systemImage: "wifi") }
          Button { ShortcutRouter.shared.openShortcutSettings() } label: { Label("快捷键设置…", systemImage: "keyboard") }
          Divider()
          Button { openSettings() } label: { Label("偏好设置…", systemImage: "gearshape") }
        } label: {
          Label("更多", systemImage: "ellipsis.circle")
        }
        .help("无线连接、快捷键与设置")
      }
    }
    .background(ShortcutWindowHook { ShortcutRouter.shared.homeWindow = $0 })
    .onDisappear {
      if let device = sessions.homeDevice {
        sessions.browser(for: device).viewModel.selectedShortcut = "home"
      }
    }
    .onAppear {
      ShortcutRouter.shared.showPreferences = { [openSettings] in openSettings() }
      sessions.presentHome = { [openWindow] in
        PhoneStatus.shared.dismiss()
        openWindow(id: "device-home")
      }
      PhoneStatus.shared.configure(monitor: monitor, window: openWindow, settings: openSettings)
    }
  }

  private var standbyStatusText: String {
    if sessions.needsUnlock || monitor.devices.contains(where: { $0.state == .unauthorized }) {
      return "请解锁手机，并在手机弹窗中允许这台 Mac 进行 USB / 无线调试。"
    } else if let notice = wireless.message {
      return notice.title + " · " + notice.detail
    } else if let issue = wireless.discoveryError {
      return issue
    } else if monitor.lastError != nil {
      return "ADB 服务暂时不可用，正在尝试自动恢复。"
    } else if monitor.devices.contains(where: { $0.state == .offline }) {
      return "手机投屏通道离线，请检查无线调试与 Wi-Fi，或重新插拔数据线。"
    } else {
      return wireless.automatic
        ? "使用数据线连接手机并开启 USB 调试，或在手机「开发者选项 → 无线调试」开启开关自动重连已配对设备。"
        : "使用数据线连接手机并开启 USB 调试，或点击右上角配对同一 Wi-Fi 下的无线调试设备。"
    }
  }
}

/// Matte Sculpt × Graphite Cobalt Standby Console shown when no ADB device is connected.
private struct ADBStandbyConsole: View {
  let needsUnlock: Bool
  let statusDetail: String
  let onOpenPairing: () -> Void
  let onOpenSettings: () -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .bottom) {
          VStack(alignment: .leading, spacing: 4) {
            DLMonoLabel("DROIDMIRRORING · OPEN-SOURCE ADB WORKBENCH")
            Text("设备控制台")
              .font(.system(size: 26, weight: .heavy))
              .foregroundStyle(DLTheme.ink)
          }
          Spacer()
          Button(action: onOpenSettings) {
            Label("偏好设置", systemImage: "gearshape")
          }
          .buttonStyle(DLRaisedKeyStyle())

          Button(action: onOpenPairing) {
            Label("无线调试配对", systemImage: "wifi")
          }
          .buttonStyle(DLScarletPillStyle())
        }
        .padding(.bottom, 4)

        HStack(alignment: .top, spacing: 12) {
          DLTile {
            VStack(alignment: .leading, spacing: 16) {
              VStack(alignment: .leading, spacing: 6) {
                DLMonoLabel(needsUnlock ? "AUTHORIZATION NEEDED" : "WAITING FOR ANDROID DEVICE")
                Text(needsUnlock ? "等待手机确认调试授权" : "尚未连接 Android 手机")
                  .font(.system(size: 23, weight: .heavy))
                  .foregroundStyle(DLTheme.ink)
                Text(statusDetail)
                  .font(.system(size: 12.5, weight: .medium))
                  .foregroundStyle(DLTheme.ink2)
                  .fixedSize(horizontal: false, vertical: true)
              }

              Spacer(minLength: 4)

              HStack(spacing: 8) {
                Button(action: onOpenPairing) {
                  Label("无线连接与配对", systemImage: "wifi")
                }
                .buttonStyle(DLScarletPillStyle())
              }
            }
            .frame(minHeight: 156)
          }

          DLTile(inverted: true) {
            VStack(alignment: .leading, spacing: 11) {
              DLMonoLabel("QUICK SETUP · 两种接入方式", color: DLTheme.onInverse2)
              VStack(alignment: .leading, spacing: 8) {
                Text("1. USB 有线直连（最低延迟）")
                  .font(.system(size: 13.5, weight: .bold))
                  .foregroundStyle(DLTheme.onInverse)
                Text("在手机「开发者选项」打开 USB 调试，插上数据线并点击允许调试。")
                  .font(.system(size: 12, weight: .medium))
                  .foregroundStyle(DLTheme.onInverse2)
                Text("2. Android 11+ 无线调试")
                  .font(.system(size: 13.5, weight: .bold))
                  .foregroundStyle(DLTheme.onInverse)
                  .padding(.top, 2)
                Text("同一 Wi-Fi 下开启「无线调试」，用 6 位配对码或二维码完成首次配对。")
                  .font(.system(size: 12, weight: .medium))
                  .foregroundStyle(DLTheme.onInverse2)
              }
            }
            .frame(minHeight: 156)
          }
        }

        DLTile(padding: 16) {
          HStack(alignment: .center, spacing: 14) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .fill(DLTheme.raised)
              .frame(width: 38, height: 38)
              .overlay(
                Image(systemName: "waveform.and.mic")
                  .font(.system(size: 16, weight: .semibold))
                  .foregroundStyle(DLTheme.scarlet)
              )

            VStack(alignment: .leading, spacing: 3) {
              DLMonoLabel("KODAPAD FULL SUITE · 免开发者选项无线外设伴侣", color: DLTheme.apricot)
              Text("不想开启开发者选项？需要离线语音输入、120Hz 触控板与手机指纹解锁 Mac？")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(DLTheme.ink)
              Text("KodaPad 完整版集成免调试扫码直连、本地 GPU Whisper 语音上屏、48kHz 虚拟麦克风、无线触控板、蓝牙指纹解锁与短信验证码自动复制。")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DLTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 10)

            Button("了解 KodaPad") {
              if let url = URL(string: "https://kodapad.kinboard.top") {
                NSWorkspace.shared.open(url)
              }
            }
            .buttonStyle(DLRaisedKeyStyle(height: 32))
          }
        }
      }
      .padding(26)
      .frame(maxWidth: 880)
      .frame(maxWidth: .infinity)
    }
    .background(DLTheme.canvas)
  }
}

@MainActor
final class FilesWindowController {
  let viewModel: FilesViewModel
  init(device: Device) {
    viewModel = FilesViewModel(device: device)
    viewModel.selectedShortcut = "home"
  }
  func close() { viewModel.cancelTransfer() }

  func openBrowser() {
    guard ["album", "home"].contains(viewModel.selectedShortcut ?? "") else { return }
    let path = viewModel.currentPath
    if FilesViewModel.shortcuts.contains(where: { $0.path == path }) {
      viewModel.selectedShortcut = path
    } else {
      viewModel.selectedShortcut = nil
      Task { await viewModel.load() }
    }
  }

  func openAlbum() {
    viewModel.selectedShortcut = "album"
  }

  func uploadToDownloads(_ urls: [URL]) {
    guard !urls.isEmpty else { return }
    guard viewModel.transfer == nil else { viewModel.lastError = "当前传输尚未结束，请稍后再拖入"; return }
    let path = "/sdcard/Download"
    if viewModel.currentPath != path {
      viewModel.entries = []
      viewModel.currentPath = path
    }
    viewModel.selectedShortcut = path
    Task { [viewModel] in await viewModel.upload(localURLs: urls, to: path) }
  }
}

// MARK: SwiftUI

struct FilesView: View {
  @ObservedObject var viewModel: FilesViewModel
  @ObservedObject private var sessions = SessionCoordinator.shared
  @Environment(\.openWindow) private var openWindow
  @Environment(\.openSettings) private var openSettings
  @AppStorage("mirror.clipboardSync") private var clipboardSync = true
  @AppStorage("mirror.autoScreenOff") private var autoScreenOff = false
  @AppStorage("mirror.keepAwake") private var keepAwake = true
  @State private var selection: Set<String> = []
  @State private var sortOrder = [KeyPathComparator(\SyncEntry.name)]
  @State private var fileSearch = ""
  @State private var typeFilter = "all"
  @State private var showHidden = false
  @AppStorage("files.viewMode") private var viewMode = "list"
  @State private var tableEntries = [SyncEntry]()
  @State private var displayedRevision = -1
  @State private var filtering = false
  @State private var renameTarget: SyncEntry?
  @State private var renameText: String = ""
  @State private var pendingDeletion = [SyncEntry]()
  @State private var deletionPath = ""
  @State private var confirmDeletion = false

  var body: some View {
    NavigationSplitView(columnVisibility: .constant(.all)) {
      sidebar
        .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
    } detail: {
      Group {
        if viewModel.selectedShortcut == "home" {
          VStack(spacing: 0) {
            dashboard
            if viewModel.transfer != nil { statusBar }
          }
        } else if viewModel.selectedShortcut == "album" {
          VStack(spacing: 0) {
            PhoneAlbum(serial: viewModel.device.id)
            if viewModel.transfer != nil { statusBar }
          }
        } else {
          detail
        }
      }
      .overlay(alignment: .top) {
        installBanner
          .padding(.top, 12)
          .allowsHitTesting(false)
          .animation(.easeInOut(duration: 0.2), value: viewModel.installState)
      }
    }
    .navigationTitle("")
    .task { if !["album", "home"].contains(viewModel.selectedShortcut ?? "") { await viewModel.load() } }
    .onChange(of: viewModel.currentPath) { _, _ in selection.removeAll(); fileSearch = ""; typeFilter = "all" }
    .onDrop(of: [.fileURL], isTargeted: nil) { providers in
      viewModel.selectedShortcut != "album" && viewModel.transfer == nil && handleDrop(providers: providers)
    }
    .alert("从手机永久删除所选的 \(pendingDeletion.count) 项？", isPresented: $confirmDeletion) {
      Button("取消", role: .cancel) {}
      Button("永久删除", role: .destructive) {
        let chosen = pendingDeletion, path = deletionPath
        Task { await viewModel.delete(chosen, in: path) }
      }
    } message: {
      let first = pendingDeletion.first?.name ?? ""
      Text("“\(first)”\(pendingDeletion.count > 1 ? "等项目" : "")将被删除，文件夹内的内容也会一起删除。此操作不会移到废纸篓。")
    }
    .sheet(item: $renameTarget) { entry in
      RenameSheet(
        initial: renameText.isEmpty ? entry.name : renameText,
        isDirectory: entry.isDirectory,
        onCommit: { newName in
          Task { await viewModel.rename(entry, to: newName) }
          renameTarget = nil
          renameText = ""
        },
        onCancel: {
          renameTarget = nil
          renameText = ""
        }
      )
    }
  }

  // MARK: install banner

  @ViewBuilder
  private var installBanner: some View {
    if let state = viewModel.installState {
      HStack(spacing: 8) {
        switch state.phase {
        case .installing:
          ProgressView().controlSize(.small)
          Text("正在安装 \(state.filename)…")
        case .succeeded(let pkg):
          Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
          Text("已安装 \(pkg ?? state.filename)")
        case .failed(let message):
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
          Text("安装失败：\(message)")
            .lineLimit(2)
            .truncationMode(.middle)
        }
      }
      .font(.callout)
      .padding(.horizontal, 14)
      .padding(.vertical, 8)
      .background(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(.regularMaterial)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(borderColor(for: state.phase), lineWidth: 1)
      )
      .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
      .transition(.move(edge: .top).combined(with: .opacity))
    }
  }

  private func borderColor(for phase: FilesViewModel.InstallState.Phase) -> Color {
    switch phase {
    case .installing: return .secondary.opacity(0.3)
    case .succeeded:  return .green.opacity(0.6)
    case .failed:     return .red.opacity(0.6)
    }
  }

  // MARK: Matte Sculpt x Graphite Cobalt Console

  private var dashboard: some View {
    let device = viewModel.device
    let live = sessions.active(for: device.phoneID)
    let working = sessions.busy.contains(device.phoneID)
    let streamSample = live.flatMap { sessions.sample(for: $0.id) }

    return ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .bottom) {
          VStack(alignment: .leading, spacing: 3) {
            DLMonoLabel("DROIDMIRRORING · \(device.linkName) READY")
            Text("设备控制台")
              .font(.system(size: 25, weight: .heavy))
              .foregroundStyle(DLTheme.ink)
          }
          Spacer()

          if sessions.connected.count > 1 {
            Menu {
              ForEach(sessions.connected, id: \.id) { route in
                Button(route.displayTitle + " · " + route.linkName) {
                  sessions.homeRoute = route.id
                  sessions.browser(for: route).viewModel.selectedShortcut = "home"
                }.disabled(route.id == device.id)
              }
            } label: {
              Label("切换链路", systemImage: "arrow.left.arrow.right")
            }
            .fixedSize()
            .disabled(viewModel.transfer != nil)
          }

          Button {
            openWindow(id: WindowID.pairing)
          } label: {
            Label("无线设备", systemImage: "wifi")
          }
          .buttonStyle(DLRaisedKeyStyle())

          Button {
            Task { await sessions.startMirror(for: device) }
          } label: {
            Label(
              working ? "连接中…" : live == nil ? "开始投屏" : "查看投屏",
              systemImage: live == nil ? "play.fill" : "macwindow"
            )
          }
          .buttonStyle(DLScarletPillStyle())
          .disabled(working)
        }
        .padding(.bottom, 4)

        // Row 1: Device & Mirror Control + Storage/Album Jump Hub
        HStack(alignment: .top, spacing: 12) {
          DLTile {
            VStack(alignment: .leading, spacing: 18) {
              HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                  DLMonoLabel(
                    device.androidSDK > 0
                      ? "ANDROID API \(device.androidSDK) · \(device.linkName)"
                      : "\(device.linkName) CONNECTED"
                  )
                  Text(device.displayTitle)
                    .font(.system(size: 24, weight: .heavy))
                    .foregroundStyle(DLTheme.ink)
                    .lineLimit(1)
                  Text(
                    live != nil
                      ? (streamSample.map { String(format: "%@ 镜像运行中 · %dx%d", live?.linkName ?? "", $0.width, $0.height) } ?? "镜像窗口运行中")
                      : "高帧率硬件投屏、相册直拷与文件传输已就绪"
                  )
                  .font(.system(size: 12.5, weight: .medium))
                  .foregroundStyle(DLTheme.ink2)
                  .lineLimit(1)
                }

                Spacer(minLength: 8)

                if let s = streamSample, s.fps > 0 {
                  DLNumeralLockup(value: String(format: "%.0f", s.fps), unitTop: "FPS", unitBottom: "LIVE", size: 52)
                } else if device.androidSDK > 0 {
                  DLNumeralLockup(value: "\(device.androidSDK)", unitTop: "API", unitBottom: "SDK", size: 48)
                }
              }

              Spacer(minLength: 0)

              HStack(spacing: 8) {
                Button {
                  Task { await sessions.startMirror(for: device) }
                } label: {
                  Label(
                    working ? "连接中…" : live == nil ? "开始投屏" : "查看投屏",
                    systemImage: live == nil ? "play.fill" : "macwindow"
                  )
                }
                .buttonStyle(DLScarletPillStyle())
                .disabled(working)

                if device.supportsFreeform {
                  Button("桌面模式") {
                    Task { await sessions.openDesktop(for: device) }
                  }
                  .buttonStyle(DLRaisedKeyStyle())
                }

                Button("手机相机") {
                  Task { await sessions.openCamera(for: device) }
                }
                .buttonStyle(DLRaisedKeyStyle())
              }
            }
            .frame(minHeight: 168)
          }
          .frame(maxWidth: .infinity)

          DLTile {
            VStack(alignment: .leading, spacing: 14) {
              HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                  DLMonoLabel("STORAGE & MEDIA · /SDCARD")
                  Text("文件与相册直达")
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundStyle(DLTheme.ink)
                }
                Spacer()
                Button {
                  sessions.browser(for: device).openBrowser()
                } label: {
                  DLMonoLabel("BROWSE ›", color: DLTheme.periwinkle)
                }
                .buttonStyle(.plain)
              }

              HStack(spacing: 4) {
                ForEach(0..<8, id: \.self) { idx in
                  RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(idx < 3 ? DLTheme.scarlet : (idx < 5 ? DLTheme.periwinkle : DLTheme.mute))
                    .frame(height: 7)
                }
              }

              LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)], spacing: 7) {
                quickJumpButton(title: "手机相册 (⌘C)", action: { viewModel.selectedShortcut = "album" })
                quickJumpButton(title: "下载 Download", action: { jumpToFolder("/sdcard/Download") })
                quickJumpButton(title: "相机原片 DCIM", action: { jumpToFolder("/sdcard/DCIM") })
                quickJumpButton(title: "文档 Documents", action: { jumpToFolder("/sdcard/Documents") })
              }
            }
            .frame(minHeight: 168)
          }
          .frame(maxWidth: .infinity)
        }

        // Row 2: Dashed Drag-and-Drop APK/File Quick Transfer + Mirror Linkage Controls
        HStack(alignment: .top, spacing: 12) {
          DLTile(dashed: true) {
            VStack(alignment: .leading, spacing: 10) {
              HStack {
                DLMonoLabel("QUICK TRANSFER · 拖拽快传")
                Spacer()
                DLMonoLabel("APK / FILE", color: DLTheme.apricot)
              }

              Spacer(minLength: 0)

              VStack(alignment: .leading, spacing: 3) {
                Text("拖入文件或 APK 安装包")
                  .font(.system(size: 17, weight: .heavy))
                  .foregroundStyle(DLTheme.ink)
                Text("文件直传手机 Download 目录 · APK 自动后台安装")
                  .font(.system(size: 12, weight: .medium))
                  .foregroundStyle(DLTheme.ink2)
                  .lineLimit(1)
              }

              Spacer(minLength: 0)

              Button("选择文件或 APK…") {
                chooseFilesForQuickBeam()
              }
              .buttonStyle(DLRaisedKeyStyle(height: 28))
              .disabled(viewModel.transfer != nil)
            }
            .frame(minHeight: 132)
          }

          DLTile {
            VStack(alignment: .leading, spacing: 10) {
              HStack {
                DLMonoLabel("MIRROR LINKAGE · 投屏联动")
                Spacer()
                DLMonoLabel(live != nil ? "● MIRRORING" : "STANDBY", color: live != nil ? DLTheme.scarlet : DLTheme.ink3)
              }

              Spacer(minLength: 0)

              VStack(spacing: 9) {
                DLLeaderRow(
                  title: "投屏窗口剪贴板同步",
                  value: clipboardSync ? "已开启" : "已关闭",
                  valueColor: clipboardSync ? DLTheme.scarlet : DLTheme.ink2
                ) {
                  clipboardSync.toggle()
                }

                DLLeaderRow(
                  title: "投屏时自动熄灭手机屏幕",
                  value: autoScreenOff ? "已开启" : "已关闭",
                  valueColor: autoScreenOff ? DLTheme.apricot : DLTheme.ink2
                ) {
                  autoScreenOff.toggle()
                  SessionCoordinator.shared.setPhoneScreenPreference(autoScreenOff)
                }

                DLLeaderRow(
                  title: "投屏期间保持手机唤醒",
                  value: keepAwake ? "已开启" : "已关闭",
                  valueColor: keepAwake ? DLTheme.ink : DLTheme.ink2
                ) {
                  keepAwake.toggle()
                }
              }
            }
            .frame(minHeight: 132)
          }
        }

        // Row 3: Clean KodaPad Full Suite Ecosystem Referral Plate
        DLTile(padding: 15) {
          DLLeaderRow(
            prefix: "KODAPAD",
            title: "需要免开发者选项扫码直连、本地 Whisper 语音打字、120Hz 无线触控板与指纹解锁 Mac？",
            value: "了解完整版 ›",
            valueColor: DLTheme.periwinkle
          ) {
            if let url = URL(string: "https://kodapad.kinboard.top") {
              NSWorkspace.shared.open(url)
            }
          }
        }
      }
      .padding(24)
      .frame(maxWidth: 920)
      .frame(maxWidth: .infinity)
    }
    .background(DLTheme.canvas)
  }

  private func quickJumpButton(title: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack {
        Text(title)
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(DLTheme.ink)
          .lineLimit(1)
        Spacer(minLength: 4)
        Image(systemName: "chevron.right")
          .font(.system(size: 10, weight: .bold))
          .foregroundStyle(DLTheme.ink3)
      }
      .padding(.horizontal, 11)
      .frame(height: 34)
      .background(DLTheme.raised, in: RoundedRectangle(cornerRadius: DLTheme.chipRadius, style: .continuous))
    }
    .buttonStyle(.plain)
  }

  private func jumpToFolder(_ path: String) {
    viewModel.selectedShortcut = path
    Task { await viewModel.go(to: path) }
  }

  private func chooseFilesForQuickBeam() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = true
    guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
    let (apks, rest) = panel.urls.reduce(into: ([URL](), [URL]())) { acc, url in
      let ext = url.pathExtension.lowercased()
      if ext == "apk" || ext == "xapk" { acc.0.append(url) }
      else { acc.1.append(url) }
    }
    if !apks.isEmpty {
      Task { for apk in apks { await viewModel.installAPK(apk) } }
    }
    if !rest.isEmpty {
      sessions.browser(for: viewModel.device).uploadToDownloads(rest)
    }
  }

  // MARK: sidebar

  private var sidebar: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        VStack(alignment: .leading, spacing: 6) {
          DLMonoLabel("已连设备")
            .padding(.horizontal, 6)
          HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
              Image(systemName: "iphone.gen3")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(DLTheme.scarlet)
                .frame(width: 30, height: 30)
                .background(DLTheme.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
              Circle()
                .fill(.green)
                .frame(width: 8, height: 8)
                .offset(x: 2, y: 2)
            }
            VStack(alignment: .leading, spacing: 2) {
              Text(viewModel.device.displayTitle)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(DLTheme.ink)
                .lineLimit(1)
              Text(viewModel.device.linkName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DLTheme.ink2)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
              Task { await sessions.startMirror(for: viewModel.device) }
            } label: {
              Image(systemName: sessions.active(for: viewModel.device.phoneID) != nil ? "macwindow" : "play.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(DLTheme.scarlet)
                .frame(width: 24, height: 24)
                .background(DLTheme.raised, in: Circle())
            }
            .buttonStyle(.plain)
            .help("启动或查看投屏")
          }
          .padding(10)
          .background(DLTheme.tile, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DLTheme.hairline))
        }

        VStack(alignment: .leading, spacing: 4) {
          DLMonoLabel("工作台")
            .padding(.horizontal, 6)
          KMSidebarRow(title: "设备控制台", symbol: "square.grid.2x2", isSelected: viewModel.selectedShortcut == "home") {
            viewModel.selectedShortcut = "home"
          }
          KMSidebarRow(title: "手机相册", symbol: "photo.stack", isSelected: viewModel.selectedShortcut == "album") {
            viewModel.selectedShortcut = "album"
          }
        }

        VStack(alignment: .leading, spacing: 4) {
          DLMonoLabel("手机存储")
            .padding(.horizontal, 6)
          ForEach(FilesViewModel.shortcuts) { sc in
            KMSidebarRow(title: sc.name, symbol: sc.systemImage, isSelected: viewModel.selectedShortcut == sc.path) {
              viewModel.selectedShortcut = sc.path
            }
          }
        }
      }
      .padding(12)
    }
    .background(DLTheme.sidebar)
    .onChange(of: viewModel.selectedShortcut) { _, new in
      guard let new, !["album", "home"].contains(new) else { return }
      Task { await viewModel.go(to: new) }
    }
  }

  // MARK: detail

  private var detail: some View {
    VStack(spacing: 0) {
      topBreadcrumbBar
      Divider().opacity(0.35)
      if viewModel.currentPath == "/sdcard" && fileSearch.isEmpty {
        quickAccessStrip
        Divider().opacity(0.3)
      }
      if viewMode == "grid" {
        finderGrid
      } else {
        modernList
      }
      Divider().opacity(0.3)
      statusBar
    }
    .background(DLTheme.canvas)
    .searchable(text:$fileSearch,placement:.toolbar,prompt:"搜索当前文件夹")
    .onChange(of:fileSearch) {selection.removeAll()}
    .task(id:Listing(revision:viewModel.listRevision,order:sortOrder,query:fileSearch,showHidden:showHidden,typeFilter:typeFilter)) {
      let snapshot=viewModel.entries
      let request=Listing(revision:viewModel.listRevision,order:sortOrder,query:fileSearch,showHidden:showHidden,typeFilter:typeFilter)
      filtering=true
      if !request.query.isEmpty {
        do {try await Task.sleep(for:.milliseconds(100))} catch {return}
      }
      let job=Task.detached(priority:.userInitiated) {
        let visible = request.showHidden ? snapshot : snapshot.filter { !$0.name.hasPrefix(".") }
        let byType: [SyncEntry]
        switch request.typeFilter {
        case "dir":  byType = visible.filter(\.isDirectory)
        case "file": byType = visible.filter { !$0.isDirectory }
        default:     byType = visible
        }
        let term=request.query.trimmingCharacters(in:.whitespacesAndNewlines)
        let match=term.isEmpty ? byType:byType.filter{$0.name.localizedStandardContains(term)}
        if Task.isCancelled {return [SyncEntry]()}
        let dirs=match.filter(\.isDirectory).sorted(using:request.order)
        let files=match.filter{!$0.isDirectory}.sorted(using:request.order)
        return dirs+files
      }
      let rows=await withTaskCancellationHandler {await job.value} onCancel:{job.cancel()}
      guard !Task.isCancelled,request.revision==viewModel.listRevision else {return}
      tableEntries=rows
      displayedRevision=request.revision
      filtering=false
    }
    .toolbar {
      ToolbarItemGroup(placement: .navigation) {
        Button { Task { await viewModel.goUp() } } label: {
          Image(systemName: "chevron.up")
        }
        .disabled(viewModel.currentPath == "/" || viewModel.isLoading)
        .help("返回上一级")
      }
      ToolbarItem(placement: .primaryAction) {
        Picker("视图方式", selection: $viewMode) {
          Image(systemName: "list.bullet").tag("list")
          Image(systemName: "square.grid.2x2").tag("grid")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 68)
        .help("切换列表 / 图标视图")
      }
      ToolbarItem(placement: .primaryAction) {
        Button {
          let panel = NSOpenPanel()
          panel.canChooseFiles = true
          panel.canChooseDirectories = true
          panel.allowsMultipleSelection = true
          guard panel.runModal() == .OK else { return }
          let path=viewModel.currentPath
          Task { await viewModel.upload(localURLs:panel.urls,to:path) }
        } label: {
          Label("上传", systemImage: "arrow.up.circle")
        }
        .disabled(viewModel.isLoading || viewModel.transfer != nil)
        .help("上传文件或文件夹到手机")
      }
      ToolbarItem(placement: .primaryAction) {
        Button {
          Task {
            await viewModel.makeDirectory()
            if let created = viewModel.entries.first(where: { $0.name.hasPrefix("untitled folder") }) {
              renameTarget = created
              renameText = created.name
            }
          }
        } label: {
          Label("新建文件夹", systemImage: "folder.badge.plus")
        }
        .disabled(viewModel.isLoading || viewModel.transfer != nil)
        .help("新建文件夹")
      }
      ToolbarItem(placement: .primaryAction) {
        Menu {
          Button { Task { await viewModel.load() } } label: {
            Label("刷新目录", systemImage: "arrow.clockwise")
          }
          .disabled(viewModel.isLoading)
          Toggle(isOn: $showHidden) {
            Label("显示隐藏文件", systemImage: "eye")
          }
          .keyboardShortcut(".", modifiers: [.command, .shift])
          Divider()
          Button {
            let folder=viewModel.localDownloadRoot
            do {
              try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
              NSWorkspace.shared.open(folder)
            } catch {viewModel.lastError=error.localizedDescription}
          } label: {
            Label("打开下载目录", systemImage: "folder")
          }
        } label: {
          Label("文件选项", systemImage: "slider.horizontal.3")
        }
        .help("刷新、隐藏文件与下载目录")
      }
    }
  }

  // MARK: top breadcrumb bar

  private var topBreadcrumbBar: some View {
    let entries = displayedRevision == viewModel.listRevision ? tableEntries : []
    let folderCount = entries.filter(\.isDirectory).count
    let fileCount = entries.count - folderCount

    return HStack(spacing: 8) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 4) {
          Button { Task { await viewModel.go(to: "/") } } label: {
            HStack(spacing: 4) {
              Image(systemName: "internaldrive.fill")
                .font(.caption)
              if viewModel.pathComponents.isEmpty {
                Text("根目录")
                  .font(.callout.weight(.semibold))
              }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
          }
          .buttonStyle(.plain)
          .foregroundStyle(.secondary)
          .help("根目录")

          ForEach(Array(viewModel.pathComponents.enumerated()), id: \.offset) { index, comp in
            let isLast = index == viewModel.pathComponents.count - 1
            Image(systemName: "chevron.right")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(.quaternary)

            Button {
              let path = "/" + viewModel.pathComponents.prefix(index + 1).joined(separator: "/")
              Task { await viewModel.go(to: path) }
            } label: {
              Text(comp == "sdcard" && index == 0 ? "手机存储" : comp)
                .font(.callout.weight(isLast ? .bold : .regular))
                .foregroundStyle(isLast ? DLTheme.ink : DLTheme.ink2)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                  isLast ? DLTheme.raised : Color.clear,
                  in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
            }
            .buttonStyle(.plain)
          }
        }
      }

      Spacer(minLength: 8)

      // Compact type filter pills
      HStack(spacing: 2) {
        filterPill("全部", id: "all")
        filterPill("文件夹", id: "dir")
        filterPill("文件", id: "file")
      }
      .padding(2)
      .background(DLTheme.tile, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DLTheme.hairline))

      if !viewModel.isLoading && displayedRevision == viewModel.listRevision {
        HStack(spacing: 6) {
          if folderCount > 0 {
            Text("\(folderCount) 文件夹")
          }
          if folderCount > 0 && fileCount > 0 {
            Text("·").foregroundStyle(DLTheme.ink3)
          }
          if fileCount > 0 {
            Text("\(fileCount) 文件")
          }
          if entries.isEmpty {
            Text("空目录")
          }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(DLTheme.ink2)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(DLTheme.tile, in: Capsule())
      }
    }
    .padding(.horizontal, 16)
    .frame(height: 44)
    .background(DLTheme.sidebar)
  }

  private func filterPill(_ title: String, id: String) -> some View {
    let active = typeFilter == id
    return Button {
      withAnimation(.easeOut(duration: 0.12)) { typeFilter = id }
    } label: {
      Text(title)
        .font(.caption.weight(active ? .bold : .medium))
        .foregroundStyle(active ? .white : DLTheme.ink2)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(active ? DLTheme.scarlet : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    .buttonStyle(.plain)
  }

  private var quickAccessStrip: some View {
    let cards: [(title: String, sub: String, path: String, icon: String)] = [
      ("相机相册", "DCIM", "/sdcard/DCIM", "camera.fill"),
      ("下载文件", "Download", "/sdcard/Download", "arrow.down.circle.fill"),
      ("文档资料", "Documents", "/sdcard/Documents", "doc.text.fill"),
      ("图片截屏", "Pictures", "/sdcard/Pictures", "photo.fill"),
    ]
    return HStack(spacing: 10) {
      ForEach(cards, id: \.path) { card in
        Button {
          viewModel.selectedShortcut = card.path
          Task { await viewModel.go(to: card.path) }
        } label: {
          HStack(spacing: 9) {
            ZStack {
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(DLTheme.raised)
              Image(systemName: card.icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DLTheme.scarlet)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
              Text(card.title)
                .font(.caption.weight(.bold))
                .foregroundStyle(DLTheme.ink)
                .lineLimit(1)
              Text(card.sub)
                .font(.caption2.monospaced())
                .foregroundStyle(DLTheme.ink2)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
          .background(DLTheme.tile, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DLTheme.hairline))
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(DLTheme.canvas)
  }

  // MARK: modern list

  private struct Listing:Equatable {
    let revision:Int
    let order:[KeyPathComparator<SyncEntry>]
    let query:String
    let showHidden:Bool
    let typeFilter:String
  }

  private enum SortColumn {
    case name, size, mtime
  }

  private var activeSortColumn: SortColumn {
    guard let first = sortOrder.first else { return .name }
    if first.keyPath == \SyncEntry.size { return .size }
    if first.keyPath == \SyncEntry.mtime { return .mtime }
    return .name
  }

  private var isSortAscending: Bool {
    sortOrder.first?.order != .reverse
  }

  private func toggleSort(_ col: SortColumn) {
    let nextOrder: SortOrder = (activeSortColumn == col && isSortAscending) ? .reverse : .forward
    switch col {
    case .name:  sortOrder = [KeyPathComparator(\SyncEntry.name, order: nextOrder)]
    case .size:  sortOrder = [KeyPathComparator(\SyncEntry.size, order: nextOrder)]
    case .mtime: sortOrder = [KeyPathComparator(\SyncEntry.mtime, order: nextOrder)]
    }
  }

  private func sortHeaderButton(_ title: String, column: SortColumn, alignment: Alignment = .leading) -> some View {
    Button { toggleSort(column) } label: {
      HStack(spacing: 4) {
        if alignment == .trailing { Spacer(minLength: 0) }
        Text(title)
          .font(.caption.weight(.medium))
          .foregroundStyle(activeSortColumn == column ? Color.primary : Color.secondary)
        if activeSortColumn == column {
          Image(systemName: isSortAscending ? "chevron.up" : "chevron.down")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Color.accentColor)
        }
        if alignment == .leading { Spacer(minLength: 0) }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private var modernList: some View {
    let rows = displayedRevision == viewModel.listRevision ? tableEntries : []

    return ZStack {
      VStack(spacing: 0) {
        // Clean modern column header (fixed 32pt height, zero blank gap)
        HStack(spacing: 12) {
          sortHeaderButton("名称", column: .name, alignment: .leading)
          sortHeaderButton("大小", column: .size, alignment: .trailing)
            .frame(width: 82)
          sortHeaderButton("修改时间", column: .mtime, alignment: .trailing)
            .frame(width: 102)
          Spacer().frame(width: 62, height: 1)
        }
        .padding(.horizontal, 22)
        .frame(height: 32)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.28))

        Divider().opacity(0.25)

        ScrollView {
          LazyVStack(spacing: 3) {
            ForEach(rows) { entry in
              FileListRow(
                entry: entry,
                isSelected: selection.contains(entry.name),
                formattedSize: entry.isDirectory ? "—" : formatBytes(entry.size),
                formattedDate: Date(timeIntervalSince1970: TimeInterval(entry.mtime))
                  .formatted(.relative(presentation: .named)),
                transferBusy: viewModel.transfer != nil,
                onSelect: { isCommand in
                  if isCommand {
                    if selection.contains(entry.name) { selection.remove(entry.name) }
                    else { selection.insert(entry.name) }
                  } else {
                    selection = [entry.name]
                  }
                },
                onOpen: {
                  Task {
                    if entry.isDirectory { await viewModel.enter(entry) }
                    else if viewModel.transfer == nil { await viewModel.download([entry]) }
                  }
                },
                onCopy: {
                  Task { await viewModel.copyToClipboard([entry]) }
                },
                onDownload: {
                  Task { await viewModel.download([entry]) }
                }
              )
              .contextMenu {
                rowContextMenu(for: entry)
              }
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
        }
        .onTapGesture { selection.removeAll() }
      }
      .disabled(filtering && !fileSearch.isEmpty)

      if viewModel.isLoading || (filtering && displayedRevision != viewModel.listRevision) {
        VStack(spacing: 8) {
          ProgressView().controlSize(.regular)
          Text("正在加载…").font(.callout).foregroundStyle(.secondary)
        }
      } else if !fileSearch.isEmpty && tableEntries.isEmpty && !filtering {
        ContentUnavailableView("没有匹配的文件", systemImage: "magnifyingglass", description: Text("请更换关键词或切换文件夹。"))
      } else if viewModel.entries.isEmpty {
        ContentUnavailableView(
          "空文件夹",
          systemImage: "tray",
          description: Text("将文件或文件夹拖入此处即可上传到手机。")
        )
      }
    }
  }

  @ViewBuilder
  private func rowContextMenu(for entry: SyncEntry) -> some View {
    let targetItems: [SyncEntry] = selection.contains(entry.name) && selection.count > 1
      ? viewModel.entries.filter { selection.contains($0.name) }
      : [entry]

    if targetItems.count == 1 {
      Button("重命名…") {
        renameTarget = entry
        renameText = entry.name
      }.disabled(viewModel.transfer != nil)
      Divider()
    }
    Button("复制到剪贴板") {
      Task { await viewModel.copyToClipboard(targetItems) }
    }.disabled(viewModel.transfer != nil)
    Button("下载到 Mac") {
      Task { await viewModel.download(targetItems) }
    }.disabled(viewModel.transfer != nil)
    Divider()
    Button("删除", role: .destructive) {
      pendingDeletion = targetItems
      deletionPath = viewModel.currentPath
      confirmDeletion = !pendingDeletion.isEmpty
    }.disabled(viewModel.transfer != nil)
  }

  private var finderGrid: some View {
    let rows = displayedRevision == viewModel.listRevision ? tableEntries : []

    return ZStack {
      ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118, maximum: 136), spacing: 14)], spacing: 14) {
          ForEach(rows) { entry in
            FileGridTile(
              entry: entry,
              isSelected: selection.contains(entry.name),
              subtitle: entry.isDirectory
                ? (ModernFileStyle.badge(for: entry) ?? "文件夹")
                : formatBytes(entry.size),
              onSelect: { isCommand in
                if isCommand {
                  if selection.contains(entry.name) { selection.remove(entry.name) }
                  else { selection.insert(entry.name) }
                } else {
                  selection = [entry.name]
                }
              },
              onOpen: {
                Task {
                  if entry.isDirectory { await viewModel.enter(entry) }
                  else if viewModel.transfer == nil { await viewModel.download([entry]) }
                }
              }
            )
            .contextMenu {
              rowContextMenu(for: entry)
            }
          }
        }
        .padding(18)
      }
      .onTapGesture { selection.removeAll() }

      if viewModel.isLoading || (filtering && displayedRevision != viewModel.listRevision) {
        VStack(spacing: 8) {
          ProgressView().controlSize(.regular)
          Text("正在加载…").font(.callout).foregroundStyle(.secondary)
        }
      } else if !fileSearch.isEmpty && tableEntries.isEmpty && !filtering {
        ContentUnavailableView("没有匹配的文件", systemImage: "magnifyingglass", description: Text("请更换关键词或切换文件夹。"))
      } else if viewModel.entries.isEmpty {
        ContentUnavailableView("空文件夹", systemImage: "tray", description: Text("拖拽文件到此处即可上传。"))
      }
    }
  }

  // MARK: status / transfer panel

  @ViewBuilder
  private var statusBar: some View {
    if let xfer = viewModel.transfer {
      TransferPanel(xfer: xfer, cancel: { viewModel.cancelTransfer() })
    } else {
      idleStatusBar
    }
  }

  private var idleStatusBar: some View {
    HStack(spacing: 10) {
      Group {
        if let err = viewModel.lastError {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
          Text(err).foregroundStyle(.secondary).lineLimit(1).help(err)
        } else if let result=viewModel.transferResult {
          Image(systemName:result.hasPrefix("已取消") ? "xmark.circle" : "checkmark.circle.fill")
            .foregroundStyle(result.hasPrefix("已取消") ? Color.secondary:Color.green)
          Text(result).lineLimit(1).truncationMode(.middle).help(result)
        } else {
          Text("\(tableEntries.count) 个项目")
            .foregroundStyle(.secondary)
          if !selection.isEmpty {
            Text("·").foregroundStyle(.tertiary)
            Text("已选 \(selection.count) 项").foregroundStyle(.primary).fontWeight(.medium)
          }
        }
      }
      .font(.callout)

      Spacer()

      if !selection.isEmpty && viewModel.transfer == nil {
        HStack(spacing: 6) {
          Button {
            let chosen = viewModel.entries.filter { selection.contains($0.name) }
            Task { await viewModel.copyToClipboard(chosen) }
          } label: {
            Label("复制", systemImage: "doc.on.doc")
          }
          .keyboardShortcut("c", modifiers: .command)
          .buttonStyle(DLRaisedKeyStyle(height: 26))

          Button {
            let chosen = viewModel.entries.filter { selection.contains($0.name) }
            Task { await viewModel.download(chosen) }
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "arrow.down.circle.fill")
              Text("下载到 Mac")
            }
            .font(.system(size: 11.5, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(Capsule().fill(DLTheme.scarlet))
          }
          .buttonStyle(.plain)

          Button(role: .destructive) {
            pendingDeletion = viewModel.entries.filter { selection.contains($0.name) }
            deletionPath = viewModel.currentPath
            confirmDeletion = !pendingDeletion.isEmpty
          } label: {
            Image(systemName: "trash")
          }
          .buttonStyle(DLRaisedKeyStyle(height: 26))
          .help("删除所选项目")
        }
      } else if !viewModel.revealURLs.isEmpty {
        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting(viewModel.revealURLs) }
          .buttonStyle(DLRaisedKeyStyle(height: 26))
      }
      if viewModel.transferResult != nil || viewModel.lastError != nil {
        Button {
          viewModel.transferResult=nil
          viewModel.lastError=nil
          viewModel.revealURLs=[]
        } label:{Image(systemName:"xmark.circle.fill")}
          .buttonStyle(.plain).accessibilityLabel("关闭提示")
      }
      Text(viewModel.currentPath).lineLimit(1).truncationMode(.middle)
        .font(.caption.monospaced())
        .foregroundStyle(DLTheme.ink2)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(DLTheme.raised, in: Capsule())
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .background(DLTheme.sidebar)
  }

  // MARK: drop handling

  @MainActor private final class DroppedFiles {
    var urls=[URL]()
  }

  private func handleDrop(providers: [NSItemProvider]) -> Bool {
    let path=viewModel.currentPath
    let dropped=DroppedFiles()
    let group = DispatchGroup()
    for provider in providers where provider.canLoadObject(ofClass: URL.self) {
      group.enter()
      _ = provider.loadObject(ofClass: URL.self) { url, _ in
        DispatchQueue.main.async {
          if let url, url.isFileURL { dropped.urls.append(url) }
          group.leave()
        }
      }
    }
    group.notify(queue: .main) {
      let urls=dropped.urls
      guard !urls.isEmpty else { return }
      // APKs always go to `adb install`; non-APKs use the sync push path.
      // Mixed drops split between the two without prompting.
      let (apks, rest) = urls.reduce(into: ([URL](), [URL]())) { acc, url in
        let ext = url.pathExtension.lowercased()
        if ext == "apk" || ext == "xapk" {
          acc.0.append(url)
        } else {
          acc.1.append(url)
        }
      }
      if !apks.isEmpty {
        Task {
          for apk in apks { await viewModel.installAPK(apk) }
        }
      }
      if !rest.isEmpty {
        Task { await viewModel.upload(localURLs:rest,to:path) }
      }
    }
    return true
  }

  // MARK: format helpers

  private func formatBytes(_ bytes: UInt32) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    return formatter.string(fromByteCount: Int64(bytes))
  }
}

// MARK: progress panel

private struct TransferPanel: View {
  let xfer: FilesViewModel.TransferState
  let cancel: () -> Void

  var body:some View {
    TimelineView(.periodic(from:.now,by:0.25)) { _ in
      let sample=xfer.meter.snapshot()
      HStack(spacing:12) {
        Image(systemName:xfer.kind == .download ? "arrow.down.circle.fill":"arrow.up.circle.fill")
          .font(.title2).foregroundStyle(.tint)
        VStack(alignment:.leading,spacing:5) {
          HStack {
            Text(xfer.cancelled ? "正在取消…" :
                  sample.index==0 ? "正在准备传输…" :
                  xfer.kind == .download ? "正在下载":"正在上传")
              .font(.callout.weight(.medium))
            Text(sample.filename).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            Spacer()
            if sample.count>0 {Text("\(sample.index) / \(sample.count)").monospacedDigit()}
          }
          ProgressView(value:sample.fraction).progressViewStyle(.linear)
          HStack(spacing:10) {
            if sample.index>0 {
              Text(sample.fraction == nil ? format(sample.bytes) : "\(format(sample.bytes)) / \(format(sample.total))")
            }
            if let speed=sample.speed {Text("平均 \(format(UInt64(speed)))/秒")}
            if let eta=sample.eta {
              let seconds=Int(ceil(eta))
              Text(seconds >= 60 ? "约剩 \(seconds/60) 分 \(seconds%60) 秒" : "约剩 \(seconds) 秒")
            }
            Spacer()
            if let fraction=sample.fraction {
              Text(fraction>=1 ? "正在保存…" : "\(Int(fraction*100))%")
            }
          }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        Button("取消",action:cancel).disabled(xfer.cancelled)
      }
      .padding(.horizontal,16).padding(.vertical,10)
      .background(.background.secondary)
    }
  }

  private func format(_ bytes:UInt64)->String {
    ByteCountFormatter.string(fromByteCount:Int64(clamping:bytes),countStyle:.file)
  }
}

// MARK: modern file icon & row styling

private enum ModernFileStyle {
  struct Appearance {
    let symbol: String
    let color: Color
    let badge: String?
  }

  static func appearance(for entry: SyncEntry) -> Appearance {
    if entry.isDirectory {
      switch entry.name.lowercased() {
      case "dcim":
        return Appearance(symbol: "camera.fill", color: .pink, badge: "相机")
      case "download", "downloads":
        return Appearance(symbol: "arrow.down.circle.fill", color: .blue, badge: "下载")
      case "pictures":
        return Appearance(symbol: "photo.fill", color: .orange, badge: "图片")
      case "movies", "video", "videos":
        return Appearance(symbol: "film.fill", color: .purple, badge: "视频")
      case "music", "audiobooks", "podcasts":
        return Appearance(symbol: "music.note", color: .red, badge: "音频")
      case "documents":
        return Appearance(symbol: "doc.text.fill", color: .indigo, badge: "文档")
      case "screenshots":
        return Appearance(symbol: "camera.viewfinder", color: .cyan, badge: "截屏")
      case "android":
        return Appearance(symbol: "gearshape.2.fill", color: .secondary, badge: "系统")
      case "alarms", "notifications", "ringtones":
        return Appearance(symbol: "bell.fill", color: .yellow, badge: "提示音")
      case "fonts":
        return Appearance(symbol: "textformat", color: .teal, badge: "字体")
      case "recordings", "soundrecorder":
        return Appearance(symbol: "waveform", color: .mint, badge: "录音")
      case "amap":
        return Appearance(symbol: "map.fill", color: .blue, badge: "高德地图")
      case "baidunetdisk":
        return Appearance(symbol: "cloud.fill", color: .cyan, badge: "百度网盘")
      case "tencent", "wechat", "weixin":
        return Appearance(symbol: "message.fill", color: .green, badge: "微信")
      default:
        return Appearance(symbol: "folder.fill", color: Color(red: 0.28, green: 0.68, blue: 0.98), badge: nil)
      }
    }

    if entry.isSymlink {
      return Appearance(symbol: "link", color: .secondary, badge: "链接")
    }

    let ext = (entry.name as NSString).pathExtension.lowercased()
    switch ext {
    case "jpg", "jpeg", "png", "webp", "heic", "heif", "gif", "bmp", "svg", "raw", "dng":
      return Appearance(symbol: "photo.fill", color: .orange, badge: ext.uppercased())
    case "mp4", "mov", "mkv", "avi", "webm", "m4v", "3gp":
      return Appearance(symbol: "play.rectangle.fill", color: .purple, badge: ext.uppercased())
    case "mp3", "flac", "wav", "m4a", "aac", "ogg", "opus":
      return Appearance(symbol: "waveform", color: .pink, badge: ext.uppercased())
    case "pdf":
      return Appearance(symbol: "doc.richtext.fill", color: .red, badge: "PDF")
    case "apk", "xapk", "apks":
      return Appearance(symbol: "shippingbox.fill", color: .green, badge: "APK")
    case "zip", "rar", "7z", "tar", "gz", "bz2", "xz":
      return Appearance(symbol: "archivebox.fill", color: .yellow, badge: ext.uppercased())
    case "doc", "docx", "pages", "rtf":
      return Appearance(symbol: "doc.text.fill", color: .blue, badge: ext.uppercased())
    case "xls", "xlsx", "csv", "numbers":
      return Appearance(symbol: "tablecells.fill", color: .green, badge: ext.uppercased())
    case "ppt", "pptx", "key":
      return Appearance(symbol: "rectangle.on.rectangle.fill", color: .orange, badge: ext.uppercased())
    case "txt", "md", "markdown", "log":
      return Appearance(symbol: "doc.plaintext.fill", color: .secondary, badge: ext.uppercased())
    case "json", "xml", "yaml", "yml", "swift", "kt", "py", "js", "ts", "html", "css", "sh":
      return Appearance(symbol: "chevron.left.forwardslash.chevron.right", color: .teal, badge: ext.uppercased())
    default:
      return Appearance(symbol: "doc.fill", color: .secondary, badge: ext.isEmpty ? nil : ext.uppercased())
    }
  }

  static func badge(for entry: SyncEntry) -> String? {
    appearance(for: entry).badge
  }
}

private struct ModernFileIcon: View {
  let entry: SyncEntry
  var size: CGFloat = 30

  var body: some View {
    let style = ModernFileStyle.appearance(for: entry)
    let corner = max(7, size * 0.26)
    ZStack {
      RoundedRectangle(cornerRadius: corner, style: .continuous)
        .fill(style.color.opacity(0.14))
      RoundedRectangle(cornerRadius: corner, style: .continuous)
        .strokeBorder(style.color.opacity(0.22), lineWidth: 0.75)
      Image(systemName: style.symbol)
        .font(.system(size: size * 0.46, weight: .semibold))
        .foregroundStyle(style.color)
    }
    .frame(width: size, height: size)
  }
}

private struct FileListRow: View {
  let entry: SyncEntry
  let isSelected: Bool
  let formattedSize: String
  let formattedDate: String
  let transferBusy: Bool
  let onSelect: (Bool) -> Void
  let onOpen: () -> Void
  let onCopy: () -> Void
  let onDownload: () -> Void

  @State private var isHovered = false

  var body: some View {
    let style = ModernFileStyle.appearance(for: entry)

    HStack(spacing: 12) {
      HStack(spacing: 11) {
        ModernFileIcon(entry: entry, size: 30)

        HStack(spacing: 7) {
          Text(entry.name)
            .font(.system(size: 13, weight: isSelected ? .medium : .regular))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .truncationMode(.middle)

          if let badge = style.badge {
            Text(badge)
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(style.color.opacity(0.95))
              .padding(.horizontal, 6)
              .padding(.vertical, 2)
              .background(style.color.opacity(0.12), in: Capsule())
              .fixedSize()
          }
        }
        Spacer(minLength: 8)
      }

      Text(formattedSize)
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .frame(width: 82, alignment: .trailing)

      Text(formattedDate)
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(width: 102, alignment: .trailing)

      HStack(spacing: 5) {
        if (isHovered || isSelected) && !transferBusy {
          Button(action: onCopy) {
            Image(systemName: "doc.on.doc")
              .font(.system(size: 11, weight: .semibold))
              .frame(width: 26, height: 26)
              .background(DLTheme.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
              .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(DLTheme.hairline))
          }
          .buttonStyle(.plain)
          .foregroundStyle(DLTheme.ink)
          .help("复制到剪贴板 (⌘C)")

          Button(action: onDownload) {
            Image(systemName: "arrow.down.circle.fill")
              .font(.system(size: 13, weight: .semibold))
              .frame(width: 26, height: 26)
              .background(DLTheme.scarlet, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
          }
          .buttonStyle(.plain)
          .foregroundStyle(.white)
          .help("下载到 Mac")
        } else if entry.isDirectory {
          Spacer(minLength: 0)
          Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(DLTheme.ink3)
            .padding(.trailing, 4)
        }
      }
      .frame(width: 62, alignment: .trailing)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(
          isSelected
            ? DLTheme.scarlet.opacity(0.14)
            : isHovered
              ? DLTheme.tile
              : Color.clear
        )
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(
          isSelected ? DLTheme.scarlet.opacity(0.45) : Color.clear,
          lineWidth: 1
        )
    )
    .contentShape(Rectangle())
    .onHover { hovering in
      withAnimation(.easeOut(duration: 0.12)) {
        isHovered = hovering
      }
    }
    .onTapGesture(count: 2) {
      onOpen()
    }
    .onTapGesture(count: 1) {
      onSelect(NSEvent.modifierFlags.contains(.command))
    }
  }
}

private struct FileGridTile: View {
  let entry: SyncEntry
  let isSelected: Bool
  let subtitle: String
  let onSelect: (Bool) -> Void
  let onOpen: () -> Void

  @State private var isHovered = false

  var body: some View {
    VStack(spacing: 10) {
      ModernFileIcon(entry: entry, size: 52)
        .padding(.top, 4)

      VStack(spacing: 3) {
        Text(entry.name)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(.primary)
          .lineLimit(2)
          .multilineTextAlignment(.center)
          .truncationMode(.middle)
          .frame(minHeight: 30, alignment: .top)

        Text(subtitle)
          .font(.caption2.monospacedDigit())
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, minHeight: 124, alignment: .top)
    .background(
      RoundedRectangle(cornerRadius: 13, style: .continuous)
        .fill(
          isSelected
            ? DLTheme.scarlet.opacity(0.14)
            : isHovered
              ? DLTheme.raised
              : DLTheme.tile
        )
    )
    .overlay(
      RoundedRectangle(cornerRadius: 13, style: .continuous)
        .strokeBorder(
          isSelected
            ? DLTheme.scarlet.opacity(0.55)
            : DLTheme.hairline,
          lineWidth: isSelected ? 1.25 : 0.75
        )
    )
    .contentShape(Rectangle())
    .onHover { hovering in
      withAnimation(.easeOut(duration: 0.12)) {
        isHovered = hovering
      }
    }
    .onTapGesture(count: 2) {
      onOpen()
    }
    .onTapGesture(count: 1) {
      onSelect(NSEvent.modifierFlags.contains(.command))
    }
  }
}

// MARK: rename sheet

private struct RenameSheet: View {
  let initial: String
  let isDirectory: Bool
  let onCommit: (String) -> Void
  let onCancel: () -> Void

  @State private var name: String
  @FocusState private var focused: Bool

  init(initial: String, isDirectory: Bool, onCommit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
    self.initial = initial
    self.isDirectory = isDirectory
    self.onCommit = onCommit
    self.onCancel = onCancel
    self._name = State(initialValue: initial)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 10) {
        Image(systemName: isDirectory ? "folder.fill" : "doc.fill")
          .foregroundStyle(.tint)
          .font(.title2)
        Text(isDirectory ? "重命名文件夹" : "重命名文件")
          .font(.headline)
      }
      TextField("输入新名称", text: $name)
        .textFieldStyle(.roundedBorder)
        .focused($focused)
        .onSubmit { submit() }
      HStack {
        Spacer()
        Button("取消") { onCancel() }
          .keyboardShortcut(.cancelAction)
        Button("重命名") { submit() }
          .keyboardShortcut(.defaultAction)
          .disabled(disabledByContent)
      }
    }
    .padding(20)
    .frame(width: 360)
    .task {
      focused = true
      selectBasename()
    }
  }

  private var disabledByContent: Bool {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty || trimmed == initial || trimmed.contains("/")
  }

  private func submit() {
    guard !disabledByContent else { return }
    onCommit(name.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  /// Highlight just the filename portion (before the dot), matching Finder
  /// behavior where pressing Enter pre-selects the basename and leaves the
  /// extension untouched.
  private func selectBasename() {
    // SwiftUI doesn't expose text selection on TextField — closest we get is
    // focusing the field, which selects all by default on macOS. Keep simple.
  }
}

private struct HomeActionStyle:ButtonStyle {
  @State private var over=false
  func makeBody(configuration:Configuration)->some View {
    configuration.label
      .background(
        Color(nsColor: .controlBackgroundColor)
          .opacity(configuration.isPressed ? 0.85 : 1),
        in: RoundedRectangle(cornerRadius: 15, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 15, style: .continuous)
          .strokeBorder(
            over ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08),
            lineWidth: over ? 1.25 : 1
          )
      )
      .shadow(color: .black.opacity(over ? 0.08 : 0.03), radius: over ? 8 : 4, y: over ? 3 : 1)
      .scaleEffect(configuration.isPressed ? 0.99 : 1)
      .animation(.easeOut(duration: 0.14), value: over)
      .onHover { over = $0 }
  }
}

private struct KMSidebarRow: View {
  let title: String
  let symbol: String
  let isSelected: Bool
  let action: () -> Void

  @State private var hovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 9) {
        RoundedRectangle(cornerRadius: 1.5)
          .fill(isSelected ? DLTheme.scarlet : .clear)
          .frame(width: 3, height: 15)

        Image(systemName: symbol)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(isSelected ? DLTheme.scarlet : DLTheme.ink2)
          .frame(width: 18)

        Text(title)
          .font(.system(size: 13, weight: isSelected ? .bold : .medium))
          .foregroundStyle(isSelected ? DLTheme.ink : DLTheme.ink2)
          .lineLimit(1)

        Spacer(minLength: 0)
      }
      .padding(.leading, 4)
      .padding(.trailing, 10)
      .frame(height: 33)
      .background(
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .fill(isSelected ? DLTheme.tile : (hovered ? DLTheme.tile.opacity(0.55) : .clear))
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovered = $0 }
  }
}
