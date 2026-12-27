import AppKit
import DeviceDiscovery
import SharedModels
import SwiftUI

// Option labels are written to stand alone; static explanations live in `.help()`
// tooltips rather than on the page. Two lines stay visible on purpose: the
// keep-awake auto-lock warning (a risk to weigh before turning it on) and the
// cleanup result (it changes with each run).

struct SettingsView: View {
  @AppStorage("settings.page") private var page: SettingsPage = .general

  var body: some View {
    HStack(spacing: 0) {
      SettingsSidebar(page: $page)
      VStack(alignment: .leading, spacing: 13) {
        Text(page.title)
          .font(.system(size: 22, weight: .bold))
        switch page {
        case .general: ScrollView { GeneralPage().padding(.trailing,8) }
        case .shortcuts: ShortcutPreferences()
        case .mirror: ScrollView { MirrorPage().padding(.trailing, 8) }
        case .phone: PhonePage()
        case .appearance: AppearancePage()
        case .advanced: AdvancedPage()
        }
        Spacer(minLength: 0)
      }
      .padding(EdgeInsets(top: 43, leading: 28, bottom: 20, trailing: 28))
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(Palette.content)
    }
    // Fills the window: it gains the title bar's height once that bar turns transparent.
    .frame(width: 780)
    .frame(minHeight: 590, idealHeight: 650, maxHeight: .infinity)
    .ignoresSafeArea()
    .tint(Palette.accent)
    .background(TransparentTitleBar())
  }
}

enum SettingsPage: String, CaseIterable {
  case general, mirror, shortcuts, phone, appearance, advanced

  var title: LocalizedStringKey {
    switch self {
    case .general: "General"
    case .mirror: "Mirror"
    case .shortcuts: "快捷键"
    case .phone: "Phone"
    case .appearance: "Appearance"
    case .advanced: "Advanced"
    }
  }

  var symbol: String {
    switch self {
    case .general: "slider.horizontal.3"
    case .mirror: "display"
    case .shortcuts: "keyboard"
    case .phone: "iphone"
    case .appearance: "paintpalette.fill"
    case .advanced: "wrench.and.screwdriver.fill"
    }
  }

  var tint: Color {
    switch self {
    case .general: Palette.gray
    case .mirror: Palette.indigo
    case .shortcuts: Palette.blue
    case .phone: Palette.green
    case .appearance: Palette.pink
    case .advanced: Palette.slate
    }
  }
}

// MARK: - Design tokens

/// Colors of the Settings design: an indigo accent on violet-tinted neutrals.
private enum Palette {
  static let accent = dynamic(0x5B4CF0, 0x7D71FF)
  static let accentText = dynamic(0x4335D6, 0xBDB6FF)
  static let sidebar = dynamic(0xF3F2F7, 0x1E1D24)
  static let content = dynamic(0xFBFBFD, 0x17161C)
  static let card = dynamic(0xFFFFFF, 0x24232B)
  static let line = dynamic(0xE6E4EC, 0x34333D)
  static let secondaryText = dynamic(0x6B6878, 0xA3A0B0)
  static let desk = dynamic(0xDCD9EC, 0x2A2833)
  static let bezelEdge = dynamic(0x000000, 0xFFFFFF).opacity(0.14)
  static let success = dynamic(0x1E8E4A, 0x4ADE80)
  static let failure = dynamic(0xC62828, 0xFF6B6B)

  // Icon tiles; white glyphs sit on them in both appearances.
  static let gray = rgb(0x8E8C99)
  static let slate = rgb(0x6B6878)
  static let indigo = rgb(0x5B4CF0)
  static let green = rgb(0x2FAE5A)
  static let pink = rgb(0xD9468F)
  static let blue = rgb(0x3B82F6)
  static let orange = rgb(0xF08A24)
  static let teal = rgb(0x1FA2B8)
  static let red = rgb(0xE5533D)
  static let online = rgb(0x34C759)

  static func rgb(_ value: UInt32) -> Color { Color(nsColor: nsColor(value)) }

  private static func nsColor(_ value: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1)
  }

  private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? nsColor(dark) : nsColor(light)
    })
  }
}

/// Hides the Settings window's title bar so the sidebar runs to the top edge,
/// behind the traffic lights.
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
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 10) {
        Image(nsImage: NSApp.applicationIconImage)
          .resizable()
          .frame(width: 44, height: 44)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: "DroidMirroring")
            .font(.system(size: 14, weight: .semibold))
          Text("Version \(version)")
            .font(.system(size: 12))
            .foregroundStyle(Palette.secondaryText)
        }
      }
      .padding(.horizontal, 2)
      .padding(.bottom, 12)

      ConnectedPhoneCard()
        .padding(.bottom, 14)

      ForEach(SettingsPage.allCases, id: \.self) { item in
        SidebarRow(page: item, isSelected: page == item) { page = item }
      }
      Spacer(minLength: 0)
    }
    // The top inset clears the window's traffic lights.
    .padding(EdgeInsets(top: 44, leading: 12, bottom: 14, trailing: 12))
    .frame(width: 220)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(Palette.sidebar)
    .overlay(alignment: .trailing) {
      Rectangle().fill(Palette.line).frame(width: 1)
    }
  }
}

private struct ConnectedPhoneCard: View {
  @EnvironmentObject private var monitor: DeviceMonitor

  var body: some View {
    let phone = SessionCoordinator.shared.homeDevice ?? monitor.devices.first { $0.state == .online }
    HStack(spacing: 10) {
      Circle()
        .fill(phone == nil ? Palette.secondaryText.opacity(0.5) : Palette.online)
        .frame(width: 8, height: 8)
        .overlay(Circle().stroke(Palette.online.opacity(phone == nil ? 0 : 0.25), lineWidth: 3))
      VStack(alignment: .leading, spacing: 1) {
        if let phone {
          Text(verbatim: phone.model.isEmpty ? phone.id : phone.model.replacingOccurrences(of: "_", with: " "))
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
          Text(phone.transport == .wifi ? "Connected over Wi-Fi" : "Connected over USB")
            .font(.system(size: 12))
            .foregroundStyle(Palette.secondaryText)
        } else {
          Text("No phone connected")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.secondaryText)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(RoundedRectangle(cornerRadius: 10).fill(Palette.card))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))
  }
}

private struct SidebarRow: View {
  let page: SettingsPage
  let isSelected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        IconTile(symbol: page.symbol, color: page.tint, size: 24)
        Text(page.title)
          .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 8)
      .frame(height: 36)
      .foregroundStyle(isSelected ? Palette.accentText : Color.primary)
      .background(RoundedRectangle(cornerRadius: 8).fill(isSelected ? Palette.accent.opacity(0.14) : .clear))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

// MARK: - Shared building blocks

private struct IconTile: View {
  let symbol: String
  let color: Color
  var size: CGFloat = 26

  var body: some View {
    RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
      .fill(color)
      .frame(width: size, height: size)
      .overlay(
        Image(systemName: symbol)
          .font(.system(size: size * 0.52, weight: .semibold))
          .foregroundStyle(.white)
      )
      .accessibilityHidden(true)
  }
}

private struct SectionLabel: View {
  let text: LocalizedStringKey
  init(_ text: LocalizedStringKey) { self.text = text }

  var body: some View {
    Text(text)
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(Palette.secondaryText)
      .padding(.leading, 4)
  }
}

/// A titled group of rows on a rounded card; put `RowDivider()` between rows.
private struct SettingsCard<Content: View>: View {
  let title: LocalizedStringKey
  @ViewBuilder let content: Content

  init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
    self.title = title
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      SectionLabel(title)
      VStack(spacing: 0) { content }
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))
    }
  }
}

private struct RowDivider: View {
  var body: some View {
    Rectangle().fill(Palette.line).frame(height: 1).padding(.leading, 14)
  }
}

private struct ToggleRow: View {
  let title: LocalizedStringKey
  var subtitle: LocalizedStringKey? = nil
  let symbol: String
  let tint: Color
  @Binding var isOn: Bool

  var body: some View {
    HStack(spacing: 12) {
      IconTile(symbol: symbol, color: tint)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 13))
        if let subtitle {
          Text(subtitle)
            .font(.system(size: 12))
            .foregroundStyle(Palette.secondaryText)
        }
      }
      Spacer(minLength: 12)
      Toggle(isOn: $isOn) { Text(title) }
        .labelsHidden()
        .toggleStyle(.switch)
    }
    .padding(.horizontal, 14)
    .frame(minHeight: subtitle == nil ? 48 : 56)
  }
}

/// Selectable card used for the quality presets and the audio choice.
private struct ChoiceCard<Label: View>: View {
  let isSelected: Bool
  let action: () -> Void
  @ViewBuilder let label: Label

  var body: some View {
    Button(action: action) {
      label
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.card))
        .overlay(
          RoundedRectangle(cornerRadius: 10)
            .strokeBorder(isSelected ? Palette.accent : Palette.line, lineWidth: 1.5)
        )
        .background(
          RoundedRectangle(cornerRadius: 12)
            .stroke(Palette.accent.opacity(isSelected ? 0.16 : 0), lineWidth: 6)
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

// MARK: - Pages

private struct GeneralPage: View {
  @AppStorage("stats.size") var size=true
  @AppStorage("stats.fps") var fps=true
  @AppStorage("stats.rate") var rate=true
  @AppStorage("mirror.restoreUSB") var restoreUSB=true
  @AppStorage("stats.pacing") var pacing=false
  @AppStorage("stats.delay") var delay=true
  @AppStorage("launchAtLogin") private var launchAtLogin = false
  @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true
  @AppStorage("mirror.autoOnConnect") private var autoMirror = false
  @ObservedObject private var wireless=WirelessLink.shared
  @State private var copiedDiagnostics = false

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      SettingsCard("Startup") {
        ToggleRow(title: "Launch at login", symbol: "power", tint: Palette.gray, isOn: $launchAtLogin)
        RowDivider()
        ToggleRow(title: "在菜单栏显示手机图标", subtitle:"也可从屏幕顶部的「手机」菜单打开相册、文件和实时参数", symbol: "menubar.rectangle", tint: Palette.blue, isOn: $showMenuBarIcon)
      }
      SettingsCard("连接") {
        ToggleRow(title:"自动重连已配对的手机",subtitle:"没有在线设备时，按手机广播的最新 Wi-Fi 地址重试。ADB 自身也可能恢复已配对连接。",symbol:"wifi",tint:Palette.blue,isOn:$wireless.automatic)
        RowDivider()
        ToggleRow(title: "连接已信任的手机后自动投屏", symbol: "bolt.fill", tint: Palette.green, isOn: $autoMirror)
        RowDivider()
        ToggleRow(title:"自动恢复 USB 投屏",subtitle:"自动连接 Wi-Fi 后，数据线稳定 3 秒就切回 USB。手动选择 Wi-Fi 和录屏期间不切换。",symbol:"cable.connector",tint:Palette.blue,isOn:$restoreUSB)
      }
      SettingsCard("菜单栏连接信息") {
        ToggleRow(title:"分辨率",symbol:"display",tint:Palette.blue,isOn:$size)
        RowDivider()
        ToggleRow(title:"实际帧率",symbol:"speedometer",tint:Palette.green,isOn:$fps)
        RowDivider()
        ToggleRow(title:"接收帧率和帧间隔",subtitle:"对比手机发来的画面和 Mac 实际显示的节奏",symbol:"waveform.path.ecg",tint:Palette.green,isOn:$pacing)
        RowDivider()
        ToggleRow(title:"视频带宽",symbol:"chart.bar",tint:Palette.blue,isOn:$rate)
        RowDivider()
        ToggleRow(title:"ADB 往返与解码延迟",symbol:"timer",tint:Palette.green,isOn:$delay)
      }
      SettingsCard("诊断与日志") {
        HStack(spacing: 12) {
          IconTile(symbol: "doc.text.magnifyingglass", color: Palette.gray)
          VStack(alignment: .leading, spacing: 2) {
            Text("诊断报告").font(.system(size: 13))
            Text("包含设备连接状态、实时流指标与近期脱敏日志，可直接复制或导出")
              .font(.system(size: 12))
              .foregroundStyle(Palette.secondaryText)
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
          .buttonStyle(.bordered)
          .controlSize(.small)
          Button {
            DiagnosticsReport.exportWithSavePanel()
          } label: {
            Label("导出日志…", systemImage: "square.and.arrow.up")
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 56)
      }

    }
  }
}

private struct MirrorPage: View {
  @AppStorage("mirror.codec") private var codec = "h265"
  @AppStorage("mirror.bitrate") private var bitrate = 8
  @AppStorage("mirror.maxFps") private var maxFps = 60
  @AppStorage("mirror.maxEdge") private var edge=0
  @AppStorage("pad.haptic") private var haptic=true
  @AppStorage("pad.reverseVertical") private var reverseVertical=true
  @AppStorage("pad.touch") private var touch=true
  @AppStorage("pad.homeTravelMM") private var homeDistance=RecentSwipe.standardTravel
  @AppStorage("pad.recents") private var recentGesture=true
  @AppStorage("pad.assistLeft") private var assistLeft=true
  @AppStorage("pad.optionBack") private var back=true
  @AppStorage("mirror.audioOutput") private var audioOutput = "mac"  // "mac" | "both" | "phone" | "none"
  @AppStorage("mirror.audioSource") private var audioSource = "auto" // "auto" | "output" | "playback" | "mic"
  @AppStorage(DesktopMouseInput.defaultsKey) private var desktopMouseInput = DesktopMouseInput.fallback.rawValue

  private struct Preset: Identifiable {
    let title: LocalizedStringKey
    let symbol: String
    let codec: String
    let bitrate: Int  // Mbps
    let fps: Int
    var id: String { "\(codec)-\(bitrate)-\(fps)" }
  }

  /// Balanced is the app's default (4 Mbps / 60 fps).
  private static let presets: [Preset] = [
    Preset(title: "Battery saver", symbol: "leaf.fill", codec: "h265", bitrate: 2, fps: 30),
    Preset(title: "Balanced", symbol: "gauge.with.dots.needle.50percent", codec: "h265", bitrate: 4, fps: 60),
    Preset(title: "Best quality", symbol: "sparkles", codec: "h265", bitrate: 12, fps: 120),
  ]

  private func isActive(_ preset: Preset) -> Bool {
    codec == preset.codec && bitrate == preset.bitrate && maxFps == preset.fps
  }

  /// The ⋯ panel's presets, plus whatever value an older build stored.
  private var fpsChoices: [Int] { Array(Set([30, 60, 90, 120, maxFps])).sorted() }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          SectionLabel("Quality")
          if !Self.presets.contains(where: isActive) {
            Text("Custom")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(Palette.accentText)
              .padding(.horizontal, 8)
              .padding(.vertical, 2)
              .background(Capsule().fill(Palette.accent.opacity(0.14)))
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
                  .font(.system(size: 17, weight: .medium))
                  .foregroundStyle(selected ? Palette.accent : Palette.secondaryText)
                Text(preset.title).font(.system(size: 13, weight: .semibold))
                Text("\(preset.fps) fps · \(preset.bitrate) Mbps")
                  .font(.system(size: 12))
                  .monospacedDigit()
                  .foregroundStyle(Palette.secondaryText)
              }
              .padding(.horizontal, 14)
              .padding(.vertical, 12)
            }
          }
        }
      }

      SettingsCard("触控板") {
        ToggleRow(title:"三指手势",subtitle:"上滑停住直接看最近任务，连续滑出抬手回桌面。下滑退出最近任务或在桌面打开控制中心。",symbol:"square.stack",tint:Palette.green,isOn:$recentGesture)
        if recentGesture {
          RowDivider()
          HStack {
            Text("上滑行程偏好")
            Spacer()
            Picker("上滑行程偏好",selection:$homeDistance) {
              Text("短").tag(20.0)
              Text("标准").tag(26.0)
              Text("长").tag(32.0)
            }.labelsHidden().pickerStyle(.segmented).frame(width:208)
          }.padding(.horizontal,14).frame(minHeight:46)
          RowDivider()
          ToggleRow(title:"滑到回桌面时轻触反馈",subtitle:"支持力度触控的触控板会轻震一下",symbol:"hand.tap",tint:Palette.green,isOn:$haptic)
        }
        RowDivider()
        ToggleRow(title:"反转双指上下滚动",subtitle:"只改变触控板纵向滚动，保留横滑和鼠标滚轮方向",symbol:"arrow.up.arrow.down",tint:Palette.blue,isOn:$reverseVertical)
        RowDivider()
        ToggleRow(title:"双指上下滑动模拟触摸",symbol:"hand.draw",tint:Palette.blue,isOn:$touch)
        RowDivider()
        ToggleRow(title:"双指左滑翻页辅助",subtitle:"缩短左滑翻页的行程，右滑保持原样",symbol:"arrow.left",tint:Palette.blue,isOn:$assistLeft)
        RowDivider()
        ToggleRow(title:"按住 ⌥ 双指横滑返回",subtitle:"直接双指左右滑动可滚动、翻页或切换图片",symbol:"arrow.left.and.right",tint:Palette.green,isOn:$back)
      }
      SettingsCard("Video") {
        HStack {
          Text("长边上限 · 下次投屏生效")
          Spacer()
          Picker("长边上限",selection:$edge) {
            ForEach([1280,1600,1920,2160,0],id:\.self){ n in
              Text(n==0 ? "原生":"\(n) px").tag(n)
            }
          }.labelsHidden().frame(width:128)
        }.padding(.horizontal,14).frame(minHeight:46)
        RowDivider()
        HStack {
          Text("Codec").font(.system(size: 13))
          Spacer()
          Picker("Codec", selection: $codec) {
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
          Text("Bitrate").font(.system(size: 13))
          Spacer()
          Slider(value: Binding(get: { Double(bitrate) }, set: { bitrate = Int($0.rounded()) }), in: 1...50) {
            Text("Bitrate")
          }
          .labelsHidden()
          .frame(width: 170)
          Text("\(bitrate) Mbps")
            .font(.system(size: 12))
            .monospacedDigit()
            .foregroundStyle(Palette.secondaryText)
            .frame(width: 58, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .help("Lower bitrate and frame rate keep the phone cooler.")
        RowDivider()
        HStack {
          Text("Frame rate").font(.system(size: 13))
          Spacer()
          Picker("Frame rate", selection: $maxFps) {
            ForEach(fpsChoices, id: \.self) { Text("\($0) fps").tag($0) }
          }
          .labelsHidden()
          .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .help("Lower bitrate and frame rate keep the phone cooler.")
      }

      VStack(alignment: .leading, spacing: 8) {
        SectionLabel("Sound plays on")
        HStack(spacing: 10) {
          audioChoice("mac", title: "Mac", symbol: "speaker.wave.2.fill")
          audioChoice("both", title: "Both", symbol: "hifispeaker.2.fill")
          audioChoice("phone", title: "Phone", symbol: "iphone")
          audioChoice("none", title: "Mute", symbol: "speaker.slash.fill")
        }
      }

      SettingsCard("Audio capture") {
        HStack {
          Text("Audio source").font(.system(size: 13))
          Spacer()
          Picker("Audio source", selection: $audioSource) {
            Text("Auto").tag("auto")
            Text("Output").tag("output")
            Text("Playback").tag("playback")
            Text("Microphone").tag("mic")
          }
          .labelsHidden()
          .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .help("Use Playback for dual audio (Both) or devices without standard speaker HAL.")
      }

      SettingsCard("Desktop mode") {
        HStack {
          Text("Mouse input").font(.system(size: 13))
          Spacer()
          Picker("Mouse input", selection: $desktopMouseInput) {
            Text("Touch").tag(DesktopMouseInput.touch.rawValue)
            Text("Mouse (UHID, experimental)").tag(DesktopMouseInput.uhid.rawValue)
          }
          .labelsHidden()
          .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
      }
    }
  }

  private func audioChoice(_ value: String, title: LocalizedStringKey, symbol: String) -> some View {
    let selected = audioOutput == value
    return ChoiceCard(isSelected: selected) {
      audioOutput = value
    } label: {
      HStack(spacing: 10) {
        Image(systemName: symbol)
          .font(.system(size: 14, weight: .medium))
          .foregroundStyle(selected ? Palette.accent : Palette.secondaryText)
          .frame(width: 18)
        Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular))
      }
      .padding(.horizontal, 14)
      .frame(height: 46)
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
      SettingsCard("Phone screen") {
        ToggleRow(title: "开始投屏时息屏", subtitle:"仅在连接时执行一次。关闭开关会立即亮屏。", symbol: "moon.fill",
                  tint: Palette.indigo, isOn: $autoScreenOff)
          .onChange(of:autoScreenOff) {_,off in SessionCoordinator.shared.setPhoneScreenPreference(off)}
        RowDivider()
        ToggleRow(title: "Keep phone awake while mirroring",
                  subtitle: "The phone won't auto-lock until mirroring ends.",
                  symbol: "sun.max.fill", tint: Palette.orange, isOn: $keepAwake)
      }
      SettingsCard("Clipboard") {
        ToggleRow(title: "Sync clipboard with phone", symbol: "doc.on.clipboard.fill",
                  tint: Palette.teal, isOn: $clipboardSync)
      }
      SettingsCard("Notifications") {
        ToggleRow(title: "Forward phone notifications to Mac",
                  subtitle: "Click a macOS notification to open that app in the mirror window.",
                  symbol: "bell.badge.fill", tint: Palette.accent, isOn: $notificationSync)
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
    let name: LocalizedStringKey
    let hex: String
    var id: String { hex }
  }

  private static let presets: [Preset] = [
    Preset(name: "Black", hex: "#000000"),
    Preset(name: "Graphite", hex: "#3A3A3C"),
    Preset(name: "Silver", hex: "#D1D1D6"),
    Preset(name: "White", hex: "#F5F5F7"),
    Preset(name: "Gold", hex: "#E3C9A8"),
    Preset(name: "Blue", hex: "#3E5F86"),
    Preset(name: "Green", hex: "#566F5C"),
    Preset(name: "Pink", hex: "#E9B8C4"),
  ]

  private var color: NSColor { BezelColor.color(hex: bezelHex) ?? .black }
  /// Empty storage means the default, which is the Black preset.
  private var selectedHex: String { bezelHex.isEmpty ? "#000000" : bezelHex }
  private var isCustom: Bool { !Self.presets.contains { $0.hex == selectedHex } }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      BezelPreview(bezel: Color(nsColor: color))
      VStack(alignment: .leading, spacing: 8) {
        SectionLabel("Bezel color")
        HStack(spacing: 0) {
          ForEach(Self.presets) { preset in
            NamedSwatch(name: preset.name, isSelected: selectedHex == preset.hex) {
              Circle().fill(Color(nsColor: BezelColor.color(hex: preset.hex) ?? .black))
            } action: {
              bezelHex = preset.hex
            }
            Spacer(minLength: 0)
          }
          NamedSwatch(name: "Custom", isSelected: isCustom) {
            Circle().fill(AngularGradient(
              colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
          } action: {
            BezelColorPanel.shared.show(current: color)
          }
          .help("Custom color")
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 10, trailing: 14))
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))
      }
    }
  }
}

/// Miniature of the mirror window's phone frame on a desktop backdrop.
private struct BezelPreview: View {
  let bezel: Color

  private static let tones: [UInt32] = [
    0x8C7CFF, 0xFF8A65, 0x4FC3F7, 0x81C784, 0xFFD54F, 0xF06292,
    0x9575CD, 0x4DB6AC, 0xE57373, 0x64B5F6, 0xAED581, 0xBA68C8,
  ]
  private static let dock: [UInt32] = [0x4FC3F7, 0x81C784, 0xFF8A65, 0x8C7CFF]
  private let columns = Array(repeating: GridItem(.flexible(), spacing: 7), count: 4)

  var body: some View {
    RoundedRectangle(cornerRadius: 12)
      .fill(Palette.desk)
      .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line))
      .frame(height: 236)
      .overlay {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
          .fill(bezel)
          .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.bezelEdge))
          .overlay {
            screen
              .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
              .padding(6)
          }
          .frame(width: 112, height: 212)
          .shadow(color: .black.opacity(0.28), radius: 15, y: 7)
      }
      .clipShape(RoundedRectangle(cornerRadius: 12))
      .accessibilityHidden(true)
  }

  private var screen: some View {
    VStack {
      LazyVGrid(columns: columns, spacing: 7) {
        ForEach(Self.tones, id: \.self) { tone in
          RoundedRectangle(cornerRadius: 5).fill(Palette.rgb(tone)).aspectRatio(1, contentMode: .fit)
        }
      }
      Spacer(minLength: 0)
      LazyVGrid(columns: columns, spacing: 7) {
        ForEach(Self.dock, id: \.self) { tone in
          RoundedRectangle(cornerRadius: 5).fill(Palette.rgb(tone)).aspectRatio(1, contentMode: .fit)
        }
      }
      .padding(6)
      .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.12)))
    }
    .padding(EdgeInsets(top: 18, leading: 10, bottom: 10, trailing: 10))
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(LinearGradient(colors: [Palette.rgb(0x2B2650), Palette.rgb(0x141220)],
                               startPoint: .top, endPoint: .bottom))
  }
}

private struct NamedSwatch<Fill: View>: View {
  let name: LocalizedStringKey
  let isSelected: Bool
  @ViewBuilder let fill: Fill
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: 6) {
        fill
          .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 1))
          .frame(width: 22, height: 22)
          .padding(3)
          .overlay(Circle().strokeBorder(isSelected ? Palette.accent : .clear, lineWidth: 2))
        Text(name)
          .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
          .foregroundStyle(isSelected ? Color.primary : Palette.secondaryText)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
      .frame(width: 50)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(name))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

/// Feeds the shared macOS color panel's picks into the bezel setting.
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
      SettingsCard("adb") {
        HStack(spacing: 12) {
          IconTile(symbol: "terminal.fill", color: Palette.slate)
          Text("adb location").font(.system(size: 13)).fixedSize()
          TextField("adb location", text: $adbPath, prompt: Text("Bundled with the app"))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12, design: .monospaced))
          Button("Choose…", action: chooseAdb)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
      }
      SettingsCard("Troubleshooting") {
        HStack(spacing: 12) {
          IconTile(symbol: "trash.fill", color: Palette.red)
          Text("Remove old scrcpy-server files").font(.system(size: 13))
          Spacer()
          Button(cleaning ? "Cleaning…" : "Clean Up", action: cleanUp)
            .disabled(cleaning)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .help("Use when mirroring fails with a protocol error.")
        if let cleanResult {
          RowDivider()
          Group {
            switch cleanResult {
            case .done:
              Label("Cleaned up on all connected phones.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Palette.success)
            case .failed(let message):
              Label("Failed: \(message)", systemImage: "xmark.octagon.fill")
                .foregroundStyle(Palette.failure)
            }
          }
          .font(.system(size: 12))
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
    panel.prompt = String(localized: "Choose")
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
