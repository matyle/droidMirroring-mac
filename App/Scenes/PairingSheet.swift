import SwiftUI
import AppKit
import CoreImage.CIFilterBuiltins
import DeviceDiscovery
import SharedModels

struct PairingSheet: View {
  @ObservedObject var link: WirelessLink = .shared
  @Environment(\.dismiss) private var dismiss

  enum Mode: String, CaseIterable {
    case nearby = "附近设备"
    case pair = "配对码"
    case qr = "无线调试码"
    case manual = "手动 IP"
  }

  @State var mode: Mode = .nearby
  @State private var selection: String?
  @State var input = ""
  @State private var code = ""
  @State private var firstTime = false
  @State private var scanned = false
  @State private var qrName = "DroidMirroring-" + UUID().uuidString.prefix(8)
  @State private var password = String(format: "%06d", Int.random(in: 0..<1_000_000))
  @FocusState private var field: Field?
  enum Field { case address, code }

  private var selected: WirelessEndpoint? {
    if link.candidates.count == 1 { return link.candidates.first }
    return link.candidates.first { $0.id == selection }
  }
  private var address: WirelessEndpoint? { WirelessEndpoint.parse(input) }
  private var pairing: Bool { mode == .pair || (mode == .manual && firstTime) }
  private var correction: WirelessEndpoint? {
    guard let address else { return nil }
    let samePort = (firstTime ? link.candidates : link.connections).filter { $0.port == address.port }
    guard samePort.count == 1, samePort[0].host != address.host else { return nil }
    return samePort.first
  }
  private var manualHint: String? {
    guard let address else { return input.isEmpty ? nil : "请使用「IP:端口」格式，端口范围为 1 至 65535。" }
    if firstTime && link.connections.contains(where: { $0.address == address.address }) {
      return "这是已发现的连接端口。首次配对请填写手机配对码弹窗里的临时端口。"
    }
    if !firstTime && link.candidates.contains(where: { $0.address == address.address }) {
      return "这是临时配对端口，请切到「首次配对」并填写 6 位配对码。"
    }
    return nil
  }

  private var defaultNotice: WirelessLink.Notice {
    if let d = link.online.first, mode == .nearby {
      return .init(.success, "无线投屏调试已连接", d.displayTitle + " · " + link.address(d))
    }
    if let issue = link.discoveryError, link.endpoints.isEmpty, mode != .manual {
      return .init(.warning, "请检查本地网络权限", issue)
    }
    if mode == .manual {
      if let hint = manualHint { return .init(.warning, "请检查地址格式", hint) }
      if let correction {
        return .init(.warning, "地址可能来自代理或虚拟网卡", "同一端口发现了局域网 Wi-Fi 地址 " + correction.address + "，建议核对后使用。")
      }
    }
    if mode == .qr { return .init(.info, "等待无线调试扫码", "在手机「开发者选项 → 无线调试」扫码后会自动配对并连接。") }
    if mode == .pair && selected == nil {
      return .init(.info, link.candidates.isEmpty ? "等待手机打开配对码弹窗" : "请选择要配对的手机", "未自动发现设备时可切换到「手动 IP」→「首次输入配对码」。")
    }
    if pairing { return .init(.info, "请输入 6 位无线调试配对码", "保持手机配对码弹窗开启，验证后自动建立投屏连接。") }
    if mode == .manual { return .init(.info, "已配对过的手机无需配对码", "请填写手机「无线调试」主页显示的 IP 与端口。") }
    if link.devices.contains(where: { $0.state == .unauthorized }) { return .init(.warning, "等待手机确认授权", "请解锁手机并在弹窗中允许调试授权。") }
    if link.devices.contains(where: { $0.state == .offline }) { return .init(.warning, "投屏通道离线", "请刷新并检查手机 Wi-Fi 地址。") }
    if !link.connections.isEmpty { return .init(.info, "发现 \(link.connections.count) 台无线投屏设备", "已配对的手机可直接点击连接；首次连接请用配对码或无线调试码。") }
    return .init(.info, link.searching ? "正在查找局域网投屏设备…" : "暂未发现开启无线调试的手机", "请确认手机与 Mac 处于同一 Wi-Fi，并已在开发者选项中开启无线调试。")
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .bottom) {
        VStack(alignment: .leading, spacing: 3) {
          DLMonoLabel("ADB WIRELESS MIRRORING · 手机设置 → 开发者选项 → 无线调试")
          Text("无线连接 Android 手机")
            .font(.system(size: 22, weight: .heavy))
            .foregroundStyle(DLTheme.ink)
        }
        Spacer()
        Button {
          link.refresh()
          scanned = false
        } label: {
          Label("刷新", systemImage: "arrow.clockwise")
        }
        .buttonStyle(DLRaisedKeyStyle(height: 30))
        .disabled(link.busy)
        .help("重新扫描局域网内的无线调试设备")
      }

      HStack(spacing: 6) {
        ForEach(Mode.allCases, id: \.self) { item in
          let active = mode == item
          Button {
            mode = item
          } label: {
            Text(item.rawValue)
              .font(.system(size: 12, weight: active ? .bold : .semibold))
              .foregroundStyle(active ? .white : DLTheme.ink2)
              .padding(.horizontal, 14)
              .frame(height: 30)
              .background(
                Capsule(style: .continuous)
                  .fill(active ? DLTheme.scarlet : DLTheme.raised)
              )
          }
          .buttonStyle(.plain)
        }
        Spacer()
      }
      .disabled(link.busy)
    }
    .padding(.horizontal, 22)
    .padding(.top, 18)
    .padding(.bottom, 12)
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      Rectangle().fill(DLTheme.hairline).frame(height: 1)

      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          switch mode {
          case .nearby: nearby
          case .manual: manual
          case .pair: pairingView
          case .qr: qr
          }

          kodapadIntroTile
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
      }
      .disabled(link.busy)

      Rectangle().fill(DLTheme.hairline).frame(height: 1)
      footer
    }
    .background(DLTheme.canvas)
    .tint(DLTheme.scarlet)
    .frame(minWidth: 600, idealWidth: 640, minHeight: 525, idealHeight: 550)
    .onChange(of: mode) { _, value in
      code = ""; selection = nil; scanned = false
      if link.pairedHost == nil || value != .manual { link.clearNotice() }
      if value == .qr { checkQR() }
    }
    .onChange(of: link.candidates) { _, _ in checkQR() }
    .onChange(of: link.pairedHost) { _, host in
      guard let host else { return }
      mode = .manual; firstTime = false; code = ""; input = host + ":"
      field = .address
    }
    .onChange(of: link.busy) { _, busy in if !busy { code = "" } }
    .onAppear {
      if let host = link.pairedHost, link.online.isEmpty {
        mode = .manual; firstTime = false; input = host + ":"
      }
    }
    .onDisappear { code = ""; regenerate() }
  }

  private var kodapadIntroTile: some View {
    DLTile(padding: 13) {
      HStack(alignment: .center, spacing: 12) {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .fill(DLTheme.raised)
          .frame(width: 34, height: 34)
          .overlay(
            Image(systemName: "waveform.and.mic")
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(DLTheme.scarlet)
          )

        VStack(alignment: .leading, spacing: 2) {
          Text("不想开启开发者选项？需要离线语音打字、无线触控板与指纹解锁 Mac？")
            .font(.system(size: 12.5, weight: .bold))
            .foregroundStyle(DLTheme.ink)
          Text("KodaPad 完整版支持免调试扫码即连、本地 GPU Whisper 语音、120Hz 触控板、蓝牙指纹解锁与验证码剪贴板。")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(DLTheme.ink2)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 8)
        Button("了解 KodaPad") {
          if let url = URL(string: "https://kodapad.kinboard.top") {
            NSWorkspace.shared.open(url)
          }
        }
        .buttonStyle(DLRaisedKeyStyle(height: 30))
      }
    }
  }

  private var nearby: some View {
    VStack(alignment: .leading, spacing: 12) {
      DLTile(padding: 14) {
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text("自动重连已配对的无线投屏手机")
              .font(.system(size: 13, weight: .bold))
              .foregroundStyle(DLTheme.ink)
            Text("手机重新打开无线调试后端口会变化，DroidMirroring 将自动追踪最新局域网地址")
              .font(.system(size: 11.5))
              .foregroundStyle(DLTheme.ink2)
          }
          Spacer()
          Toggle("", isOn: $link.automatic)
            .labelsHidden()
            .toggleStyle(.switch)
        }
      }

      if link.connections.isEmpty && link.online.isEmpty {
        DLTile(padding: 20) {
          VStack(spacing: 10) {
            Image(systemName: "iphone.radiowaves.left.and.right")
              .font(.system(size: 28, weight: .semibold))
              .foregroundStyle(DLTheme.ink2)
            Text(link.searching ? "正在扫描无线调试广播…" : "暂未发现开启无线调试的手机")
              .font(.system(size: 15, weight: .heavy))
              .foregroundStyle(DLTheme.ink)
            Text("请在手机「设置 → 开发者选项 → 无线调试」中开启开关，并确认与 Mac 处于同一 Wi-Fi。")
              .font(.system(size: 12.5))
              .foregroundStyle(DLTheme.ink2)
              .multilineTextAlignment(.center)
            HStack(spacing: 8) {
              Button("使用 6 位配对码") { mode = .pair }
                .buttonStyle(DLScarletPillStyle())
              Button("手动输入 IP:端口") { mode = .manual }
                .buttonStyle(DLRaisedKeyStyle(height: 36))
            }
            .padding(.top, 4)
          }
          .frame(maxWidth: .infinity)
        }
      } else {
        ForEach(link.online) { d in
          deviceRow(d.displayTitle, link.address(d)) {
            Label("已连接", systemImage: "checkmark.circle.fill")
              .font(.system(size: 12, weight: .bold))
              .foregroundStyle(.green)
          }
        }
        ForEach(link.connections.filter { link.device($0) == nil }) { ep in
          deviceRow(link.isKnown(ep) ? "已配对手机" : ep.displayName, ep.address) {
            Button("连接") { link.connect(ep) }
              .buttonStyle(DLScarletPillStyle())
          }
        }
      }
    }
  }

  private func deviceRow<C: View>(_ name: String, _ subtitle: String, @ViewBuilder control: @escaping () -> C) -> some View {
    DLTile(padding: 14) {
      HStack(spacing: 12) {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .fill(DLTheme.raised)
          .frame(width: 36, height: 36)
          .overlay(
            Image(systemName: "iphone")
              .font(.system(size: 16, weight: .semibold))
              .foregroundStyle(DLTheme.scarlet)
          )
        VStack(alignment: .leading, spacing: 3) {
          Text(name)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(DLTheme.ink)
            .lineLimit(1)
          Text(verbatim: subtitle)
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(DLTheme.ink2)
            .textSelection(.enabled)
        }
        Spacer()
        control()
      }
    }
  }

  @ViewBuilder private var pairingView: some View {
    DLTile(padding: 16) {
      VStack(alignment: .leading, spacing: 14) {
        Text("在手机「无线调试」页面点击「使用配对码配对设备」，并保持手机弹窗不要关闭。")
          .font(.system(size: 13.5, weight: .bold))
          .foregroundStyle(DLTheme.ink)

        if link.candidates.isEmpty {
          HStack {
            Text("正在等待手机广播配对端口…")
              .font(.system(size: 12.5))
              .foregroundStyle(DLTheme.ink2)
            Spacer()
            Button("手动输入配对 IP:端口") {
              mode = .manual; firstTime = true; input = ""
            }
            .buttonStyle(DLRaisedKeyStyle(height: 30))
          }
          .padding(12)
          .background(DLTheme.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
          ForEach(link.candidates) { ep in
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Text(ep.displayName).font(.system(size: 13, weight: .bold)).foregroundStyle(DLTheme.ink)
                Text(verbatim: ep.address).font(.system(size: 12, design: .monospaced)).foregroundStyle(DLTheme.ink2)
              }
              Spacer()
              Button(selected == ep ? "已选中" : "选择") {
                selection = ep.id; code = ""; field = .code
              }
              .buttonStyle(DLRaisedKeyStyle(height: 28))
              .disabled(selected == ep)
            }
            .padding(11)
            .background(DLTheme.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          }
        }

        HStack(spacing: 12) {
          codeField
          Spacer()
          actionButton(selected)
        }
      }
    }
  }

  @ViewBuilder private var manual: some View {
    DLTile(padding: 16) {
      VStack(alignment: .leading, spacing: 14) {
        HStack(spacing: 8) {
          Button {
            firstTime = false
          } label: {
            Text("已配对手机直接连")
              .font(.system(size: 12, weight: .bold))
              .foregroundStyle(!firstTime ? DLTheme.ink : DLTheme.ink2)
              .padding(.horizontal, 12)
              .frame(height: 30)
              .background(RoundedRectangle(cornerRadius: 8).fill(!firstTime ? DLTheme.raised : .clear))
          }
          .buttonStyle(.plain)

          Button {
            firstTime = true
          } label: {
            Text("首次输入配对码")
              .font(.system(size: 12, weight: .bold))
              .foregroundStyle(firstTime ? DLTheme.ink : DLTheme.ink2)
              .padding(.horizontal, 12)
              .frame(height: 30)
              .background(RoundedRectangle(cornerRadius: 8).fill(firstTime ? DLTheme.raised : .clear))
          }
          .buttonStyle(.plain)
        }
        .onChange(of: firstTime) { _, _ in code = ""; if link.pairedHost == nil { link.clearNotice() } }

        VStack(alignment: .leading, spacing: 6) {
          Text(firstTime ? "手机配对码弹窗里的临时 IP 与端口" : "手机无线调试主页显示的 IP 与端口")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(DLTheme.ink)
          TextField("例如 192.168.31.88:37531", text: $input)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 13, design: .monospaced))
            .controlSize(.large)
            .focused($field, equals: .address)
            .onChange(of: input) { _, _ in if link.pairedHost == nil || address != nil { link.clearNotice() } }

          if let correction {
            Button("改用局域网发现的 Wi-Fi 地址 " + correction.address) {
              input = correction.address; link.clearNotice()
            }
            .buttonStyle(.link)
          } else {
            Text(firstTime ? "配对弹窗的端口是临时的，配对成功后会自动查找主连接端口。" : "若手机开启了 VPN，请填写 Wi-Fi 详情页中的真实局域网 IP。")
              .font(.system(size: 12))
              .foregroundStyle(DLTheme.ink2)
          }
        }

        HStack(spacing: 12) {
          if firstTime { codeField }
          Spacer()
          actionButton(address)
        }
      }
    }
  }

  private var codeField: some View {
    HStack(spacing: 10) {
      Text("6 位配对码")
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(DLTheme.ink)
      SecureField("000000", text: $code)
        .textFieldStyle(.roundedBorder)
        .frame(width: 136)
        .focused($field, equals: .code)
        .controlSize(.large)
        .onChange(of: code) { _, value in
          code = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
          if !value.isEmpty { link.clearNotice() }
        }
    }
  }

  private func actionButton(_ ep: WirelessEndpoint?) -> some View {
    Button(pairing ? "配对并连接" : "立即连接") {
      guard let ep else { return }
      field = nil
      if pairing { link.pair(ep, code: code) } else { link.connect(ep) }
    }
    .buttonStyle(DLScarletPillStyle())
    .keyboardShortcut(.defaultAction)
    .disabled(ep == nil || (pairing && code.count != 6) || (mode == .manual && manualHint != nil))
  }

  private var qr: some View {
    DLTile(padding: 16) {
      HStack(spacing: 18) {
        qrImage
          .interpolation(.none)
          .resizable()
          .scaledToFit()
          .frame(width: 152, height: 152)
          .padding(10)
          .background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

        VStack(alignment: .leading, spacing: 10) {
          DLMonoLabel("ANDROID DEVELOPER · ADB WI-FI QR")
          Text("无线调试扫码配对")
            .font(.system(size: 16, weight: .heavy))
            .foregroundStyle(DLTheme.ink)
          Text("进入手机「设置 → 开发者选项 → 无线调试 → 使用二维码配对设备」扫描左侧二维码，扫码后将自动完成 TLS 配对并建立连接。")
            .font(.system(size: 12.5))
            .foregroundStyle(DLTheme.ink2)
            .fixedSize(horizontal: false, vertical: true)
          Button("重新生成二维码") {
            regenerate(); link.clearNotice()
          }
          .buttonStyle(DLRaisedKeyStyle(height: 32))
        }
      }
    }
  }

  private func regenerate() {
    qrName = "DroidMirroring-" + UUID().uuidString.prefix(8)
    password = String(format: "%06d", Int.random(in: 0..<1_000_000))
    scanned = false
  }

  private func checkQR() {
    guard mode == .qr, !scanned, !link.busy, let ep = link.candidates.first(where: { $0.serviceName == qrName }) else { return }
    scanned = true; link.pair(ep, code: password)
  }

  private static let qrContext = CIContext()

  private var qrImage: Image {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data("WIFI:T:ADB;S:\(qrName);P:\(password);;".utf8)
    filter.correctionLevel = "M"
    guard let result = filter.outputImage, let cg = Self.qrContext.createCGImage(result, from: result.extent) else {
      return Image(systemName: "qrcode")
    }
    return Image(nsImage: NSImage(cgImage: cg, size: .zero))
  }

  private var footer: some View {
    let notice = link.message ?? defaultNotice
    return HStack(alignment: .center, spacing: 12) {
      if link.busy {
        ProgressView().controlSize(.small).frame(width: 20)
      } else {
        Circle()
          .fill(
            notice.level == .success
              ? Color.green
              : (notice.level == .error ? Color.red : (notice.level == .warning ? DLTheme.apricot : DLTheme.ink3))
          )
          .frame(width: 8, height: 8)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(notice.title)
          .font(.system(size: 13, weight: .bold))
          .foregroundStyle(DLTheme.ink)
        Text(notice.detail)
          .font(.system(size: 11.5))
          .foregroundStyle(DLTheme.ink2)
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
      }
      Spacer(minLength: 8)
      if link.discoveryError != nil && link.online.isEmpty && !link.busy {
        Button("本地网络权限") {
          if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
            NSWorkspace.shared.open(url)
          }
        }
        .buttonStyle(DLRaisedKeyStyle(height: 30))
      }
      if link.busy {
        Button("取消") { link.cancel() }
          .buttonStyle(DLRaisedKeyStyle(height: 30))
          .keyboardShortcut(.cancelAction)
      } else {
        Button("完成") { dismiss() }
          .buttonStyle(DLRaisedKeyStyle(height: 30))
          .keyboardShortcut(.cancelAction)
      }
    }
    .padding(.horizontal, 22)
    .padding(.vertical, 13)
    .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
    .background(DLTheme.sidebar)
  }
}
