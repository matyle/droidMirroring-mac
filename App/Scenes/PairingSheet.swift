import SwiftUI
import AppKit
import CoreImage.CIFilterBuiltins
import DeviceDiscovery
import SharedModels

struct PairingSheet:View {
  @ObservedObject var link:WirelessLink = .shared
  @Environment(\.dismiss) private var dismiss
  enum Mode:String,CaseIterable {
    case nearby="附近设备", pair="配对码", qr="二维码", manual="手动连接"
  }
  @State var mode:Mode = .nearby
  @State private var selection:String?
  @State var input=""
  @State private var code=""
  @State private var firstTime=false
  @State private var scanned=false
  @State private var qrName="DroidMirroring-"+UUID().uuidString.prefix(8)
  @State private var password=String(format:"%06d",Int.random(in:0..<1_000_000))
  @FocusState private var field:Field?
  enum Field {case address,code}

  private var selected:WirelessEndpoint? {
    if link.candidates.count==1 {return link.candidates.first}
    return link.candidates.first{$0.id==selection}
  }
  private var address:WirelessEndpoint? {WirelessEndpoint.parse(input)}
  private var pairing:Bool {mode == .pair || (mode == .manual && firstTime)}
  private var correction:WirelessEndpoint? {
    guard let address else {return nil}
    let samePort=(firstTime ? link.candidates:link.connections).filter{$0.port==address.port}
    guard samePort.count==1,samePort[0].host != address.host else {return nil}
    return samePort.first
  }
  private var manualHint:String? {
    guard let address else {return input.isEmpty ? nil:"请使用「IP:端口」格式，端口范围为 1 至 65535。"}
    if firstTime && link.connections.contains(where:{$0.address == address.address}) {
      return "这是已发现的连接端口。配对请用手机配对码弹窗里的临时端口。"
    }
    if !firstTime && link.candidates.contains(where:{$0.address == address.address}) {
      return "这是配对端口，请切到「首次配对」并填写配对码。"
    }
    return nil
  }
  private var defaultNotice:WirelessLink.Notice {
    if let d=link.online.first,mode == .nearby {
      return .init(.success,"无线调试已连接",d.displayTitle+" · "+link.address(d))
    }
    if let issue=link.discoveryError,link.endpoints.isEmpty,mode != .manual {return .init(.warning,"请检查本地网络权限",issue)}
    if mode == .manual {
      if let hint=manualHint {return .init(.warning,"请检查地址",hint)}
      if let correction {
        return .init(.warning,"地址可能来自 VPN","同一端口发现了 Wi-Fi 地址 "+correction.address+"，请核对后使用。")
      }
    }
    if mode == .qr {return .init(.info,"等待扫码","扫码后会自动配对，并查找这台手机的连接端口。")}
    if mode == .pair && selected==nil {
      return .init(.info,link.candidates.isEmpty ? "等待手机显示配对码":"请选择手机","未发现设备时可选择「手动连接」→「首次配对」。")
    }
    if pairing {return .init(.info,"请输入 6 位配对码","保持手机配对码弹窗开启，配对完成后会自动连接。")}
    if mode == .manual {return .init(.info,"已配对的手机无需配对码","请使用无线调试主页的连接端口，避免使用 VPN 虚拟地址。")}
    if link.devices.contains(where:{$0.state == .unauthorized}) {return .init(.warning,"等待手机授权","请解锁手机并确认调试授权。")}
    if link.devices.contains(where:{$0.state == .offline}) {return .init(.warning,"ADB 显示设备离线","请刷新并检查手机的 Wi-Fi 地址。使用 VPN 时请核对实际局域网地址。")}
    if !link.connections.isEmpty {return .init(.info,"发现 \(link.connections.count) 台设备","已配对的手机可以直接连接。首次连接请选择配对码或二维码。")}
    return .init(.info,link.searching ? "正在查找附近设备…":"暂未发现手机","请检查同一 Wi-Fi、无线调试和本地网络权限，或使用手动连接。")
  }

  private var header:some View {
    VStack(spacing:0) {
      HStack(spacing:14) {
        ZStack {
          RoundedRectangle(cornerRadius:12,style:.continuous)
            .fill(
              LinearGradient(
                colors: [Color(red: 0.09, green: 0.14, blue: 0.25), Color(red: 0.16, green: 0.22, blue: 0.39)],
                startPoint: .topLeading, endPoint: .bottomTrailing
              )
            )
          Image(systemName: "wifi")
            .font(.system(size:19,weight:.semibold))
            .foregroundStyle(
              LinearGradient(
                colors: [Color(red: 0.32, green: 0.90, blue: 0.56), Color(red: 0.16, green: 0.84, blue: 0.96)],
                startPoint: .topLeading, endPoint: .bottomTrailing
              )
            )
        }
        .frame(width:44,height:44)
        .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).strokeBorder(.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)

        VStack(alignment:.leading,spacing:3) {
          Text("无线连接 Android 手机").font(.title3.bold())
          Text("设置 → 开发者选项 → 无线调试").font(.callout).foregroundStyle(.secondary)
        }
        Spacer()
        Button {
          link.refresh()
          scanned = false
        } label:{Label("刷新",systemImage:"arrow.clockwise")}
          .disabled(link.busy).help("重新查找附近的无线设备")
      }.padding(.bottom,16)
      Picker("连接方式",selection:$mode) {
        ForEach(Mode.allCases,id:\.self) {Text($0.rawValue).tag($0)}
      }.pickerStyle(.segmented).labelsHidden().disabled(link.busy)
    }.padding(.horizontal,24).padding(.top,20).padding(.bottom,14)
    .frame(maxWidth:.infinity)
  }

  var body:some View {
    VStack(spacing:0) {
      header
      ScrollView {
        VStack(alignment:.leading,spacing:15) {
          switch mode {
          case .nearby:nearby
          case .manual:manual
          case .pair:pairingView
          case .qr:qr
          }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,24).padding(.vertical,10)
      }.disabled(link.busy)
      Divider()
      footer
    }
    .background(Color(nsColor:.windowBackgroundColor))
    .frame(minWidth:570,idealWidth:620,minHeight:462,idealHeight:490)
    .onChange(of:mode) { _,value in
      code="";selection=nil;scanned=false
      if link.pairedHost==nil || value != .manual {link.clearNotice()}
      if value == .qr {checkQR()}
    }
    .onChange(of:link.candidates) {_,_ in checkQR()}
    .onChange(of:link.pairedHost) {_,host in
      guard let host else {return}
      mode = .manual;firstTime=false;code="";input=host+":"
      field = .address
    }
    .onChange(of:link.busy) {_,busy in if !busy {code=""}}
    .onAppear {
      if let host=link.pairedHost,link.online.isEmpty {mode = .manual;firstTime=false;input=host+":"}
    }
    .onDisappear {code="";regenerate()}
  }

  private var nearby:some View {
    VStack(alignment:.leading,spacing:12) {
      Toggle("自动重连已配对的手机",isOn:$link.automatic).toggleStyle(.switch)
        .controlSize(.small).frame(maxWidth:.infinity,alignment:.leading)
      if link.connections.isEmpty && link.online.isEmpty {
        VStack(spacing:9) {
          Image(systemName:"iphone.radiowaves.left.and.right").font(.system(size:32)).foregroundStyle(.secondary)
          Text(link.searching ? "正在查找手机…":"没有发现无线设备").font(.headline)
          Text("让手机和 Mac 连接同一 Wi-Fi，并打开无线调试。").foregroundStyle(.secondary)
          HStack {
            Button("首次配对"){mode = .pair}.buttonStyle(.borderedProminent)
            Button("输入 IP 和端口"){mode = .manual}
          }.padding(.top,5)
        }.frame(maxWidth:.infinity,minHeight:136)
      } else {
        ForEach(link.online) { d in
          row(d.displayTitle,link.address(d)) {
            Label("已连接",systemImage:"checkmark.circle.fill").foregroundStyle(.green)
          }
        }
        ForEach(link.connections.filter{link.device($0)==nil}) { ep in
          row(link.isKnown(ep) ? "已配对的手机":ep.displayName,ep.address) {
            Button("连接"){link.connect(ep)}.buttonStyle(.borderedProminent)
          }
        }
        Text("手机重新开启无线调试后端口可能改变，应用会自动查找最新地址。")
          .font(.callout).foregroundStyle(.secondary)
      }

      // Clean introduction card for KodaPad Full / Store Companion Suite
      HStack(alignment: .center, spacing: 12) {
        Image(systemName: "waveform.and.mic")
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(Color.accentColor)
          .frame(width: 34, height: 34)
          .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        VStack(alignment: .leading, spacing: 2) {
          Text("不想开启开发者选项？需要离线语音输入、无线触控板与指纹解锁 Mac？")
            .font(.caption.weight(.semibold))
          Text("KodaPad 完整版支持免调试扫码直连、本地 Whisper 语音、120Hz 触控板、蓝牙指纹解锁与相册 ⌘C 直拷。")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 8)
        Button("了解 KodaPad") {
          if let url = URL(string: "https://kodapad.app") {
            NSWorkspace.shared.open(url)
          }
        }
        .controlSize(.small)
      }
      .padding(12)
      .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }
  }

  private func row<C:View>(_ name:String,_ subtitle:String,@ViewBuilder control:()->C)->some View {
    HStack(spacing:12) {
      Image(systemName:"iphone").font(.title2).foregroundStyle(Color.accentColor)
        .frame(width:36,height:36).background(Color.accentColor.opacity(0.10),in:RoundedRectangle(cornerRadius:9,style:.continuous))
      VStack(alignment:.leading,spacing:4) {
        Text(name).font(.headline).lineLimit(1).truncationMode(.middle)
        Text(subtitle).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
      }
      Spacer()
      control()
    }
    .padding(14)
    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
  }
  @ViewBuilder private var pairingView:some View {
    Text("在手机上点「使用配对码配对设备」，并保持弹窗开启。").font(.headline)
    if link.candidates.isEmpty {
      HStack {
        Text("等待配对设备出现…").foregroundStyle(.secondary)
        Spacer()
        Button("手动输入配对地址"){mode = .manual;firstTime=true;input=""}
      }.padding(14).background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
    } else {
      ForEach(link.candidates) {ep in
        row(ep.displayName,ep.address) {
          Button(selected==ep ? "已选中":"选择") {selection=ep.id;code="";field = .code}
            .disabled(selected==ep)
        }
      }
    }
    codeField
    actionButton(selected)
  }
  @ViewBuilder private var manual:some View {
    Picker("用途",selection:$firstTime) {
      Text("已配对，直接连接").tag(false)
      Text("首次配对").tag(true)
    }.pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden()
    .onChange(of:firstTime){_,_ in code="";if link.pairedHost==nil {link.clearNotice()}}
    VStack(alignment:.leading,spacing:7) {
      Text(firstTime ? "配对码弹窗里的 IP 和端口":"无线调试主页的 IP 和端口").font(.headline)
      TextField("例如 192.168.1.20:37531",text:$input)
        .textFieldStyle(.roundedBorder).font(.body.monospaced()).controlSize(.large).focused($field,equals:.address)
        .onChange(of:input) {_,_ in if link.pairedHost==nil || address != nil {link.clearNotice()}}
      if let correction {
        Button("使用发现的 Wi-Fi 地址 "+correction.address) {input=correction.address;link.clearNotice()}.buttonStyle(.link)
      } else {
        Text(firstTime ? "配对端口是临时的，与无线调试主页的连接端口不同。" : "可直接粘贴整行地址。若手机开了 VPN，请使用 Wi-Fi 详情中的 IP。")
          .font(.callout).foregroundStyle(.secondary)
      }
    }
    if firstTime {codeField}
    actionButton(address)
  }
  private var codeField:some View {
    HStack {
      Text("配对码").font(.headline)
      SecureField("6 位数字",text:$code).textFieldStyle(.roundedBorder).frame(width:155)
        .focused($field,equals:.code).controlSize(.large)
        .onChange(of:code) {_,value in
          code=String(value.filter{$0.isASCII && $0.isNumber}.prefix(6))
          if !value.isEmpty {link.clearNotice()}
        }
    }
  }
  private func actionButton(_ ep:WirelessEndpoint?)->some View {
    HStack {
      Spacer()
      Button(pairing ? "配对并连接":"连接") {
        guard let ep else {return}
        field=nil
        if pairing {link.pair(ep,code:code)} else {link.connect(ep)}
      }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
        .disabled(ep==nil || (pairing && code.count != 6) || (mode == .manual && manualHint != nil))
    }
  }
  private var qr:some View {
    HStack(spacing:20) {
      qrImage.interpolation(.none).resizable().scaledToFit().frame(width:188,height:188).padding(10)
        .background(.white,in:RoundedRectangle(cornerRadius:12))
      VStack(alignment:.leading,spacing:14) {
        Text("用手机扫码配对").font(.headline)
        Text("在无线调试页面选择「使用二维码配对设备」，扫描左侧二维码。").fixedSize(horizontal:false,vertical:true)
        Button("重新生成"){regenerate();link.clearNotice()}
      }
    }
  }
  private func regenerate() {
    qrName="DroidMirroring-"+UUID().uuidString.prefix(8)
    password=String(format:"%06d",Int.random(in:0..<1_000_000))
    scanned=false
  }
  private func checkQR() {
    guard mode == .qr,!scanned,!link.busy,let ep=link.candidates.first(where:{$0.serviceName==qrName}) else {return}
    scanned=true;link.pair(ep,code:password)
  }
  private static let qrContext = CIContext()
  private var qrImage:Image {
    let filter=CIFilter.qrCodeGenerator()
    filter.message=Data("WIFI:T:ADB;S:\(qrName);P:\(password);;".utf8)
    filter.correctionLevel="M"
    guard let result=filter.outputImage,let cg=Self.qrContext.createCGImage(result,from:result.extent) else {return Image(systemName:"qrcode")}
    return Image(nsImage:NSImage(cgImage:cg,size:.zero))
  }
  private var footer:some View {
    let notice=link.message ?? defaultNotice
    return HStack(alignment:.center,spacing:12) {
      if link.busy {ProgressView().controlSize(.small).frame(width:21)}
      else {
        Image(systemName:notice.level == .success ? "checkmark.circle.fill":notice.level == .info ? "info.circle":"exclamationmark.triangle.fill")
          .font(.title3).foregroundStyle(notice.level == .success ? Color.green:notice.level == .error ? Color.red:notice.level == .warning ? Color.orange:Color.secondary)
      }
      VStack(alignment:.leading,spacing:4) {
        Text(notice.title).font(.headline)
        Text(notice.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
      }
      Spacer(minLength:6)
      if link.discoveryError != nil && link.online.isEmpty && !link.busy {
        Button("本地网络设置") {if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {NSWorkspace.shared.open(url)}}
      }
      if link.busy {Button("取消"){link.cancel()}.keyboardShortcut(.cancelAction)}
      else {Button("完成"){dismiss()}.keyboardShortcut(.cancelAction)}
    }.padding(.horizontal,22).padding(.vertical,14).frame(maxWidth:.infinity,minHeight:80,alignment:.leading)
      .background(Color(nsColor:.controlBackgroundColor))
  }
}
