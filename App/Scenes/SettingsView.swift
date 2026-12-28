import AppKit
import DeviceDiscovery
import SharedModels
import SwiftUI

struct SettingsView: View {
  @AppStorage("settings.page") private var page: SettingsPage = .general

  var body: some View {
    HStack(spacing: 0) {
      SettingsSidebar(page: $page)
      VStack(alignment: .leading, spacing: 14) {
        VStack(alignment: .leading, spacing: 3) {
          DLMonoLabel(page.kicker)
          Text(page.title)
            .font(.system(size: 23, weight: .heavy))
            .foregroundStyle(DLTheme.ink)
        }
        switch page {
        case .general: ScrollView { GeneralPage().padding(.trailing, 8) }
        case .shortcuts: ShortcutPreferences()
        case .mirror: ScrollView { MirrorPage().padding(.trailing, 8) }
        case .phone: ScrollView { PhonePage().padding(.trailing, 8) }
        case .appearance: ScrollView { AppearancePage().padding(.trailing, 8) }
        case .advanced: ScrollView { AdvancedPage().padding(.trailing, 8) }
        }
        Spacer(minLength: 0)
      }
      .padding(EdgeInsets(top: 40, leading: 28, bottom: 20, trailing: 28))
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(DLTheme.canvas)
    }
    .frame(width: 800)
    .frame(minHeight: 590, idealHeight: 650, maxHeight: .infinity)
    .ignoresSafeArea()
    .tint(DLTheme.scarlet)
    .background(TransparentTitleBar())
  }
}

enum SettingsPage: String, CaseIterable {
  case general, mirror, shortcuts, phone, appearance, advanced

  var title: String {
    switch self {
    case .general: "通用设置"
    case .mirror: "投屏与音画"
    case .shortcuts: "快捷键"
    case .phone: "手机联动"
    case .appearance: "边框外观"
    case .advanced: "高级与排障"
    }
  }

  var kicker: String {
    switch self {
    case .general: "SYSTEM & CONNECTION"
    case .mirror: "VIDEO STREAM · GESTURES · AUDIO"
    case .shortcuts: "KEYBOARD CHORDS"
    case .phone: "SCREEN · CLIPBOARD · NOTIFICATIONS"
    case .appearance: "MIRROR BEZEL FINISH"
    case .advanced: "ADB TOOLCHAIN & DIAGNOSTICS"
    }
  }

  var symbol: String {
    switch self {
    case .general: "slider.horizontal.3"
    case .mirror: "display"
    case .shortcuts: "keyboard"
    case .phone: "iphone"
    case .appearance: "swatchpalette"
    case .advanced: "wrench.and.screwdriver"
    }
  }
}

private struct TransparentTitleBar: NSViewRepresentable {
  func makeNSView(context: Context) -> NSView { WindowHook() }
  func updateNSView(_ nsView: NSView, context: Context) {}

  private final class WindowHook: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let window else { return }
      window.titlebarAppearsTransparent = true
      window.titleVisibility = .hidden
      window.styleMask.insert(.fullSizeContentView)
      window.isMovableByWindowBackground = true
    }
  }
}

// MARK: - Sidebar

private struct SettingsSidebar: View {
  @Binding var page: SettingsPage

  private var version: String {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.9"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 10) {
        Image(nsImage: NSApp.applicationIconImage)
          .resizable()
          .frame(width: 42, height: 42)
        VStack(alignment: .leading, spacing: 2) {
          Text("DroidMirroring")
            .font(.system(size: 14.5, weight: .heavy))
            .foregroundStyle(DLTheme.ink)
          DLMonoLabel("OPEN SOURCE · V\(version)")
        }
      }
      .padding(.horizontal, 4)
      .padding(.bottom, 10)

      ConnectedPhoneCard()
        .padding(.bottom, 12)

      ForEach(SettingsPage.allCases, id: \.self) { item in
        SidebarRow(page: item, isSelected: page == item) { page = item }
      }
      Spacer(minLength: 0)
    }
    .padding(EdgeInsets(top: 44, leading: 12, bottom: 14, trailing: 12))
    .frame(width: 224)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(DLTheme.sidebar)
    .overlay(alignment: .trailing) {
      Rectangle().fill(DLTheme.hairline).frame(width: 1)
    }
  }
}

private struct ConnectedPhoneCard: View {
  @EnvironmentObject private var monitor: DeviceMonitor

  var body: some View {
    let phone = SessionCoordinator.shared.homeDevice ?? monitor.devices.first { $0.state == .online }
    HStack(spacing: 10) {
      Circle()
        .fill(phone != nil ? DLTheme.scarlet : DLTheme.ink3)
        .frame(width: 8, height: 8)
      VStack(alignment: .leading, spacing: 2) {
        if let phone {
          Text(phone.model.isEmpty ? phone.id : phone.model.replacingOccurrences(of: "_", with: " "))
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(DLTheme.ink)
            .lineLimit(1)
          Text(phone.transport == .wifi ? "Wi-Fi 无线调试已连接" : "USB 数据线已连接")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(DLTheme.ink2)
            .lineLimit(1)
        } else {
          Text("暂未连接手机")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(DLTheme.ink2)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DLTheme.tile))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DLTheme.hairline))
  }
}

private struct SidebarRow: View {
  let page: SettingsPage
  let isSelected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        RoundedRectangle(cornerRadius: 1.5)
          .fill(isSelected ? DLTheme.scarlet : .clear)
          .frame(width: 3, height: 16)

        Image(systemName: page.symbol)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(isSelected ? DLTheme.scarlet : DLTheme.ink2)
          .frame(width: 20)

        Text(page.title)
          .font(.system(size: 13, weight: isSelected ? .bold : .medium))
          .foregroundStyle(isSelected ? DLTheme.ink : DLTheme.ink2)

        Spacer(minLength: 0)
      }
      .padding(.leading, 4)
      .padding(.trailing, 10)
      .frame(height: 36)
      .background(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(isSelected ? DLTheme.tile : .clear)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

// MARK: - Matte Sculpt Building Blocks

private struct KeycapGlyph: View {
  let symbol: String
  var active: Bool = false
  var size: CGFloat = 28

  var body: some View {
    RoundedRectangle(cornerRadius: 8, style: .continuous)
      .fill(DLTheme.raised)
      .frame(width: size, height: size)
      .overlay(
        Image(systemName: symbol)
          .font(.system(size: size * 0.46, weight: .semibold))
          .foregroundStyle(active ? DLTheme.scarlet : DLTheme.ink2)
      )
      .accessibilityHidden(true)
  }
}

private struct SectionLabel: View {
  let text: String
  init(_ text: String) { self.text = text }

  var body: some View {
    DLMonoLabel(text)
      .padding(.leading, 4)
  }
}

private struct SettingsCard<Content: View>: View {
  let title: String
  @ViewBuilder let content: Content

  init(_ title: String, @ViewBuilder content: () -> Content) {
    self.title = title
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      SectionLabel(title)
      VStack(spacing: 0) { content }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(DLTheme.tile))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(DLTheme.hairline))
    }
  }
}

private struct RowDivider: View {
  var body: some View {
    Rectangle().fill(DLTheme.hairline).frame(height: 1).padding(.leading, 14)
  }
}

private struct ToggleRow: View {
  let title: String
  var subtitle: String? = nil
  let symbol: String
  @Binding var isOn: Bool

  var body: some View {
    HStack(spacing: 12) {
      KeycapGlyph(symbol: symbol, active: isOn)
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(DLTheme.ink)
        if let subtitle {
          Text(subtitle)
            .font(.system(size: 12))
            .foregroundStyle(DLTheme.ink2)
        }
      }
      Spacer(minLength: 12)
      Toggle(isOn: $isOn) { Text(title) }
        .labelsHidden()
        .toggleStyle(.switch)
    }
    .padding(.horizontal, 14)
    .frame(minHeight: subtitle == nil ? 48 : 58)
  }
}

private struct ChoiceCard<Label: View>: View {
  let isSelected: Bool
  let action: () -> Void
  @ViewBuilder let label: Label

  var body: some View {
    Button(action: action) {
      label
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(isSelected ? DLTheme.raised : DLTheme.tile)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(isSelected ? DLTheme.scarlet : DLTheme.hairline, lineWidth: isSelected ? 1.5 : 1)
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

// MARK: - Pages

private struct GeneralPage: View {
  @AppStorage("stats.size") var size = true
  @AppStorage("stats.fps") var fps = true
  @AppStorage("stats.rate") var rate = true
  @AppStorage("mirror.restoreUSB") var restoreUSB = true
  @AppStorage("stats.pacing") var pacing = false
  @AppStorage("stats.delay") var delay = true
  @AppStorage("launchAtLogin") private var launchAtLogin = false
  @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true
  @AppStorage("mirror.autoOnConnect") private var autoMirror = false
  @ObservedObject private var wireless = WirelessLink.shared
  @State private var copiedDiagnostics = false

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      SettingsCard("启动与菜单栏 · STARTUP") {
        ToggleRow(title: "登录 Mac 时自动启动 DroidMirroring", symbol: "power", isOn: $launchAtLogin)
        RowDivider()
        ToggleRow(
          title: "在顶部菜单栏显示 DroidMirroring 图标",
          subtitle: "随时一键启动投屏、切换有线/无线链路或打开手机相册与文件管理",
          symbol: "menubar.rectangle",
          isOn: $showMenuBarIcon
        )
      }

      SettingsCard("连接策略 · AUTO LINK") {
        ToggleRow(
          title: "自动重连已配对的无线手机",
          subtitle: "没有在线投屏设备时，按手机广播的最新局域网地址自动恢复连接",
          symbol: "wifi",
          isOn: $wireless.automatic
        )
        RowDivider()
        ToggleRow(title: "连接已信任的手机后自动打开投屏窗口", symbol: "bolt.fill", isOn: $autoMirror)
        RowDivider()
        ToggleRow(
          title: "插入数据线后自动切回 USB 投屏",
          subtitle: "无线投屏期间若检测到 USB 稳定连接 3 秒即无感切回有线低延迟通道",
          symbol: "cable.connector",
          isOn: $restoreUSB
        )
      }

      SettingsCard("菜单栏投屏实时参数 · TELEMETRY") {
        ToggleRow(title: "画面分辨率", symbol: "display", isOn: $size)
        RowDivider()
        ToggleRow(title: "实际显示帧率 (FPS)", symbol: "speedometer", isOn: $fps)
        RowDivider()
        ToggleRow(
          title: "接收帧率与 P95 帧间隔",
          subtitle: "对比手机编码输出节奏与 Mac 实际渲染上屏稳定性",
          symbol: "waveform.path.ecg",
          isOn: $pacing
        )
        RowDivider()
        ToggleRow(title: "实时视频带宽 (Mbps)", symbol: "chart.bar", isOn: $rate)
        RowDivider()
        ToggleRow(title: "ADB 往返与硬件解码耗时", symbol: "timer", isOn: $delay)
      }

      SettingsCard("诊断与日志 · DIAGNOSTICS") {
        HStack(spacing: 12) {
          KeycapGlyph(symbol: "doc.text.magnifyingglass")
          VStack(alignment: .leading, spacing: 2) {
            Text("系统诊断报告")
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(DLTheme.ink)
            Text("包含设备连接状态、实时流指标与近期脱敏日志，可直接复制或导出文件")
              .font(.system(size: 12))
              .foregroundStyle(DLTheme.ink2)
          }
          Spacer(minLength: 12)
          Button {
            DiagnosticsReport.copyToClipboard()
            copiedDiagnostics = true
            Task {
              try? await Task.sleep(for: .seconds(2))
              copiedDiagnostics = false
            }
          } label: {
            Label(copiedDiagnostics ? "已复制" : "复制报告", systemImage: copiedDiagnostics ? "checkmark" : "doc.on.doc")
          }
          .buttonStyle(DLRaisedKeyStyle(height: 30))

          Button {
            DiagnosticsReport.exportWithSavePanel()
          } label: {
            Label("导出日志…", systemImage: "square.and.arrow.up")
          }
          .buttonStyle(DLRaisedKeyStyle(height: 30))
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 58)
      }

      SettingsCard("免调试伴侣与外设 · KODAPAD SUITE") {
        HStack(spacing: 12) {
          KeycapGlyph(symbol: "waveform.and.mic", active: true)
          VStack(alignment: .leading, spacing: 2) {
            Text("需要免开发者选项扫码直连、本地 Whisper 语音输入、120Hz 触控板与指纹解锁 Mac？")
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(DLTheme.ink)
            Text("KodaPad 完整版集成全套无线外设伴侣与高刷投屏，无需开启 USB 调试即可日常后台无感互联")
              .font(.system(size: 12))
              .foregroundStyle(DLTheme.ink2)
          }
          Spacer(minLength: 12)
          Button("了解 KodaPad") {
            if let url = URL(string: "https://kodapad.kinboard.top") {
              NSWorkspace.shared.open(url)
            }
          }
          .buttonStyle(DLRaisedKeyStyle(height: 30))
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 62)
      }
    }
  }
}

private struct MirrorPage: View {
  @AppStorage("mirror.codec") private var codec = "h265"
  @AppStorage("mirror.bitrate") private var bitrate = 8
  @AppStorage("mirror.maxFps") private var maxFps = 60
  @AppStorage("mirror.maxEdge") private var edge = 0
  @AppStorage("pad.haptic") private var haptic = true
  @AppStorage("pad.reverseVertical") private var reverseVertical = true
  @AppStorage("pad.touch") private var touch = true
  @AppStorage("pad.homeTravelMM") private var homeDistance = RecentSwipe.standardTravel
  @AppStorage("pad.recents") private var recentGesture = true
  @AppStorage("pad.assistLeft") private var assistLeft = true
  @AppStorage("pad.optionBack") private var back = true
  @AppStorage("mirror.audioOutput") private var audioOutput = "mac"
  @AppStorage("mirror.audioSource") private var audioSource = "auto"
  @AppStorage(DesktopMouseInput.defaultsKey) private var desktopMouseInput = DesktopMouseInput.fallback.rawValue

  private struct Preset: Identifiable {
    let title: String
    let symbol: String
    let codec: String
    let bitrate: Int
    let fps: Int
    var id: String { "\(codec)-\(bitrate)-\(fps)" }
  }

  private static let presets: [Preset] = [
    Preset(title: "省电低温", symbol: "leaf.fill", codec: "h265", bitrate: 2, fps: 30),
    Preset(title: "均衡推荐", symbol: "gauge.with.dots.needle.50percent", codec: "h265", bitrate: 4, fps: 60),
    Preset(title: "极致高刷", symbol: "bolt.horizontal.fill", codec: "h265", bitrate: 12, fps: 120),
  ]

  private func isActive(_ preset: Preset) -> Bool {
    codec == preset.codec && bitrate == preset.bitrate && maxFps == preset.fps
  }

  private var fpsChoices: [Int] { Array(Set([30, 60, 90, 120, maxFps])).sorted() }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          SectionLabel("画质预设 · STREAM PRESETS")
          if !Self.presets.contains(where: isActive) {
            Text("自定义")
              .font(.system(size: 11, weight: .bold))
              .foregroundStyle(DLTheme.scarlet)
              .padding(.horizontal, 8)
              .padding(.vertical, 2)
              .background(Capsule().fill(DLTheme.scarlet.opacity(0.14)))
          }
        }
        HStack(spacing: 10) {
          ForEach(Self.presets) { preset in
            let selected = isActive(preset)
            ChoiceCard(isSelected: selected) {
              codec = preset.codec
              bitrate = preset.bitrate
              maxFps = preset.fps
            } label: {
              VStack(alignment: .leading, spacing: 6) {
                Image(systemName: preset.symbol)
                  .font(.system(size: 16, weight: .semibold))
                  .foregroundStyle(selected ? DLTheme.scarlet : DLTheme.ink2)
                Text(preset.title)
                  .font(.system(size: 13, weight: .bold))
                  .foregroundStyle(DLTheme.ink)
                Text("\(preset.fps) FPS · \(preset.bitrate) Mbps")
                  .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                  .foregroundStyle(DLTheme.ink2)
              }
              .padding(.horizontal, 14)
              .padding(.vertical, 12)
            }
          }
        }
      }

      SettingsCard("Mac 触控板控手机手势 · TRACKPAD GESTURES") {
        ToggleRow(
          title: "三指系统导航手势",
          subtitle: "三指上滑停住打开最近任务，连续上滑回主屏幕；三指下滑打开通知/控制中心",
          symbol: "square.stack",
          isOn: $recentGesture
        )
        if recentGesture {
          RowDivider()
          HStack {
            Text("三指上滑触发行程")
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(DLTheme.ink)
            Spacer()
            Picker("三指上滑触发行程", selection: $homeDistance) {
              Text("短").tag(20.0)
              Text("标准").tag(26.0)
              Text("长").tag(32.0)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 208)
          }
          .padding(.horizontal, 14)
          .frame(minHeight: 46)

          RowDivider()
          ToggleRow(
            title: "滑到回主屏幕阈值时触感轻震",
            subtitle: "在支持 Force Touch 的 Mac 触控板上提供物理段落反馈",
            symbol: "hand.tap",
            isOn: $haptic
          )
        }
        RowDivider()
        ToggleRow(
          title: "反转双指上下滚动方向",
          subtitle: "仅调整 Mac 触控板纵向滚动，保持横向翻页与外接鼠标滚轮不变",
          symbol: "arrow.up.arrow.down",
          isOn: $reverseVertical
        )
        RowDivider()
        ToggleRow(title: "双指上下滑动模拟手指真实触摸滑动", symbol: "hand.draw", isOn: $touch)
        RowDivider()
        ToggleRow(
          title: "双指左滑翻页行程辅助",
          subtitle: "缩短向左翻页所需滑动距离，右滑保持原样",
          symbol: "arrow.left",
          isOn: $assistLeft
        )
        RowDivider()
        ToggleRow(
          title: "按住 ⌥ 双指横滑触发系统返回",
          subtitle: "不按修饰键时双指左右滑动仍用于应用内滚动或切换图片",
          symbol: "arrow.left.and.right",
          isOn: $back
        )
      }

      SettingsCard("视频编码参数 · VIDEO ENCODING") {
        HStack {
          Text("画面长边分辨率上限（下次投屏生效）")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(DLTheme.ink)
          Spacer()
          Picker("长边上限", selection: $edge) {
            ForEach([1280, 1600, 1920, 2160, 0], id: \.self) { n in
              Text(n == 0 ? "原生分辨率" : "\(n) px").tag(n)
            }
          }
          .labelsHidden()
          .frame(width: 136)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)

        RowDivider()

        HStack {
          Text("视频编码格式")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(DLTheme.ink)
          Spacer()
          Picker("视频编码格式", selection: $codec) {
            Text(verbatim: "H.265").tag("h265")
            Text(verbatim: "H.264").tag("h264")
            Text(verbatim: "AV1").tag("av1")
          }
          .pickerStyle(.segmented)
          .labelsHidden()
          .frame(width: 210)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)

        RowDivider()

        HStack(spacing: 12) {
          Text("视频码率上限")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(DLTheme.ink)
          Spacer()
          Slider(value: Binding(get: { Double(bitrate) }, set: { bitrate = Int($0.rounded()) }), in: 1...50) {
            Text("码率")
          }
          .labelsHidden()
          .frame(width: 170)
          Text("\(bitrate) Mbps")
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .foregroundStyle(DLTheme.ink2)
            .frame(width: 62, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)

        RowDivider()

        HStack {
          Text("最高帧率上限")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(DLTheme.ink)
          Spacer()
          Picker("最高帧率上限", selection: $maxFps) {
            ForEach(fpsChoices, id: \.self) { Text("\($0) FPS").tag($0) }
          }
          .labelsHidden()
          .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
      }

      VStack(alignment: .leading, spacing: 8) {
        SectionLabel("投屏声音播放位置 · AUDIO OUTPUT")
        HStack(spacing: 10) {
          audioChoice("mac", title: "Mac 播放", symbol: "speaker.wave.2.fill")
          audioChoice("both", title: "双端同时", symbol: "hifispeaker.2.fill")
          audioChoice("phone", title: "仅手机", symbol: "iphone")
          audioChoice("none", title: "静音", symbol: "speaker.slash.fill")
        }
      }

      SettingsCard("音频采集与桌面模式 · AUDIO & DESKTOP") {
        HStack {
          Text("手机音频采集通道")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(DLTheme.ink)
          Spacer()
          Picker("手机音频采集通道", selection: $audioSource) {
            Text("自动选择").tag("auto")
            Text("系统混音输出").tag("output")
            Text("应用媒体播放").tag("playback")
            Text("手机麦克风").tag("mic")
          }
          .labelsHidden()
          .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)

        RowDivider()

        HStack {
          Text("桌面模式鼠标输入方式")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(DLTheme.ink)
          Spacer()
          Picker("桌面模式鼠标输入方式", selection: $desktopMouseInput) {
            Text("触控映射（兼容所有机型）").tag(DesktopMouseInput.touch.rawValue)
            Text("原生 UHID 鼠标（Android 15+）").tag(DesktopMouseInput.uhid.rawValue)
          }
          .labelsHidden()
          .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
      }
    }
  }

  private func audioChoice(_ value: String, title: String, symbol: String) -> some View {
    let selected = audioOutput == value
    return ChoiceCard(isSelected: selected) {
      audioOutput = value
    } label: {
      HStack(spacing: 8) {
        Image(systemName: symbol)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(selected ? DLTheme.scarlet : DLTheme.ink2)
          .frame(width: 18)
        Text(title)
          .font(.system(size: 12.5, weight: selected ? .bold : .medium))
          .foregroundStyle(DLTheme.ink)
          .lineLimit(1)
      }
      .padding(.horizontal, 12)
      .frame(height: 44)
    }
  }
}

private struct PhonePage: View {
  @AppStorage("mirror.autoScreenOff") private var autoScreenOff = false
  @AppStorage("mirror.keepAwake") private var keepAwake = true
  @AppStorage("mirror.clipboardSync") private var clipboardSync = true
  @AppStorage(NotificationBridge.defaultsKey) private var notificationSync = false

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      SettingsCard("手机屏幕控制 · PHONE DISPLAY") {
        ToggleRow(
          title: "开始投屏时自动关闭手机物理屏幕",
          subtitle: "手机保持后台运行并省电防窥；关闭此开关或断开投屏会立即恢复亮屏",
          symbol: "moon.fill",
          isOn: $autoScreenOff
        )
        .onChange(of: autoScreenOff) { _, off in SessionCoordinator.shared.setPhoneScreenPreference(off) }

        RowDivider()

        ToggleRow(
          title: "投屏期间保持手机唤醒",
          subtitle: "防止投屏操作中途手机自动超时锁屏，结束投屏后自动恢复",
          symbol: "sun.max.fill",
          isOn: $keepAwake
        )
      }

      SettingsCard("投屏窗口内剪贴板 · MIRROR CLIPBOARD") {
        ToggleRow(
          title: "在投屏窗口内双向同步剪贴板",
          subtitle: "投屏窗口聚焦时支持在 Mac 与手机之间直接 ⌘C / ⌘V 复制粘贴文本",
          symbol: "doc.on.clipboard.fill",
          isOn: $clipboardSync
        )
      }

      SettingsCard("投屏应用通知跳转 · MIRROR NOTIFICATIONS") {
        ToggleRow(
          title: "转发手机应用通知并支持点击打开投屏应用",
          subtitle: "点击 macOS 通知横幅时自动在投屏窗口拉起对应手机应用",
          symbol: "bell.badge.fill",
          isOn: $notificationSync
        )
        .onChange(of: notificationSync) { _, enabled in
          if enabled {
            Task { _ = await NotificationBridge.requestAuthorization() }
          }
        }
      }
    }
  }
}

private struct AppearancePage: View {
  @AppStorage(BezelColor.defaultsKey) private var bezelHex = ""

  private struct Preset: Identifiable {
    let name: String
    let hex: String
    var id: String { hex }
  }

  private static let presets: [Preset] = [
    Preset(name: "深空黑", hex: "#000000"),
    Preset(name: "石墨灰", hex: "#3A3A3C"),
    Preset(name: "皓月银", hex: "#D1D1D6"),
    Preset(name: "陶瓷白", hex: "#F5F5F7"),
    Preset(name: "钛金沙", hex: "#E3C9A8"),
    Preset(name: "深海蓝", hex: "#3E5F86"),
    Preset(name: "松岭绿", hex: "#566F5C"),
    Preset(name: "樱花粉", hex: "#E9B8C4"),
  ]

  private var color: NSColor { BezelColor.color(hex: bezelHex) ?? .black }
  private var selectedHex: String { bezelHex.isEmpty ? "#000000" : bezelHex }
  private var isCustom: Bool { !Self.presets.contains { $0.hex == selectedHex } }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      BezelPreview(bezel: Color(nsColor: color))
      VStack(alignment: .leading, spacing: 8) {
        SectionLabel("投屏手机边框配色 · BEZEL FINISH")
        HStack(spacing: 0) {
          ForEach(Self.presets) { preset in
            NamedSwatch(name: preset.name, isSelected: selectedHex == preset.hex) {
              Circle().fill(Color(nsColor: BezelColor.color(hex: preset.hex) ?? .black))
            } action: {
              bezelHex = preset.hex
            }
            Spacer(minLength: 0)
          }
          NamedSwatch(name: "自定义", isSelected: isCustom) {
            Circle().fill(AngularGradient(
              colors: [.red, .orange, .yellow, .green, .blue, .purple, .red], center: .center))
          } action: {
            BezelColorPanel.shared.show(current: color)
          }
          .help("选择自定义边框颜色")
        }
        .padding(EdgeInsets(top: 14, leading: 14, bottom: 12, trailing: 14))
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(DLTheme.tile))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(DLTheme.hairline))
      }
    }
  }
}

private struct BezelPreview: View {
  let bezel: Color

  private let columns = Array(repeating: GridItem(.flexible(), spacing: 7), count: 4)

  var body: some View {
    RoundedRectangle(cornerRadius: 16, style: .continuous)
      .fill(DLTheme.tile)
      .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(DLTheme.hairline))
      .frame(height: 238)
      .overlay {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
          .fill(bezel)
          .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.14)))
          .overlay {
            screen
              .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
              .padding(6)
          }
          .frame(width: 112, height: 212)
          .shadow(color: .black.opacity(0.32), radius: 15, y: 7)
      }
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      .accessibilityHidden(true)
  }

  private var screen: some View {
    VStack {
      LazyVGrid(columns: columns, spacing: 7) {
        ForEach(0..<12, id: \.self) { idx in
          RoundedRectangle(cornerRadius: 5)
            .fill(idx == 0 ? DLTheme.scarlet : (idx % 3 == 0 ? DLTheme.periwinkle : Color.white.opacity(0.18)))
            .aspectRatio(1, contentMode: .fit)
        }
      }
      Spacer(minLength: 0)
      LazyVGrid(columns: columns, spacing: 7) {
        ForEach(0..<4, id: \.self) { idx in
          RoundedRectangle(cornerRadius: 5)
            .fill(idx == 1 ? DLTheme.scarlet : Color.white.opacity(0.24))
            .aspectRatio(1, contentMode: .fit)
        }
      }
      .padding(6)
      .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.08)))
    }
    .padding(EdgeInsets(top: 18, leading: 10, bottom: 10, trailing: 10))
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color(red: 0.08, green: 0.09, blue: 0.12))
  }
}

private struct NamedSwatch<Fill: View>: View {
  let name: String
  let isSelected: Bool
  @ViewBuilder let fill: Fill
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: 6) {
        fill
          .overlay(Circle().strokeBorder(.black.opacity(0.16), lineWidth: 1))
          .frame(width: 22, height: 22)
          .padding(3)
          .overlay(Circle().strokeBorder(isSelected ? DLTheme.scarlet : .clear, lineWidth: 2))
        Text(name)
          .font(.system(size: 11, weight: isSelected ? .bold : .medium))
          .foregroundStyle(isSelected ? DLTheme.ink : DLTheme.ink2)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
      .frame(width: 52)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(name))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

@MainActor private final class BezelColorPanel: NSObject {
  static let shared = BezelColorPanel()

  func show(current: NSColor) {
    let panel = NSColorPanel.shared
    panel.showsAlpha = false
    panel.color = current
    panel.setTarget(self)
    panel.setAction(#selector(colorChanged(_:)))
    panel.orderFront(nil)
  }

  @objc private func colorChanged(_ panel: NSColorPanel) {
    guard let hex = BezelColor.hex(panel.color) else { return }
    UserDefaults.standard.set(hex, forKey: BezelColor.defaultsKey)
  }
}

private struct AdvancedPage: View {
  @AppStorage("adb.path") private var adbPath = ""
  @State private var cleaning = false
  @State private var cleanResult: CleanResult?

  private enum CleanResult {
    case done
    case failed(String)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      SettingsCard("ADB 工具链 · TOOLCHAIN") {
        HStack(spacing: 12) {
          KeycapGlyph(symbol: "terminal.fill")
          Text("自定义 adb 路径")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(DLTheme.ink)
            .fixedSize()
          TextField("adb 路径", text: $adbPath, prompt: Text("默认使用 DroidMirroring 内置 adb"))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12, design: .monospaced))
          Button("选择…", action: chooseAdb)
            .buttonStyle(DLRaisedKeyStyle(height: 28))
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 54)
      }

      SettingsCard("故障排查 · TROUBLESHOOTING") {
        HStack(spacing: 12) {
          KeycapGlyph(symbol: "trash.fill", active: true)
          VStack(alignment: .leading, spacing: 2) {
            Text("清理手机端旧版投屏服务缓存")
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(DLTheme.ink)
            Text("当投屏提示协议版本不匹配或连接卡住时，可一键清理残留的 scrcpy-server 文件")
              .font(.system(size: 12))
              .foregroundStyle(DLTheme.ink2)
          }
          Spacer()
          Button(cleaning ? "清理中…" : "立即清理", action: cleanUp)
            .buttonStyle(DLRaisedKeyStyle(height: 30))
            .disabled(cleaning)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 58)

        if let cleanResult {
          RowDivider()
          Group {
            switch cleanResult {
            case .done:
              Label("已清理所有已连接手机上的残留投屏缓存。", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            case .failed(let message):
              Label("清理失败：\(message)", systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
            }
          }
          .font(.system(size: 12, weight: .medium))
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 14)
          .frame(minHeight: 40)
        }
      }
    }
  }

  private func chooseAdb() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.prompt = "选择"
    if panel.runModal() == .OK, let url = panel.url {
      adbPath = url.path
    }
  }

  private func cleanUp() {
    cleanResult = nil
    cleaning = true
    Task {
      do {
        try await SessionCoordinator.shared.cleanupScrcpyServers()
        cleanResult = .done
      } catch {
        cleanResult = .failed(error.localizedDescription)
      }
      cleaning = false
    }
  }
}
