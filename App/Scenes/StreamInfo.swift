// STAT / is one request on an already established ADB sync transport.
import SwiftUI
import ADBKit
import MirrorEngine

// Share the probe across the pinned window and the menu. The two views
// may be visible at the same time on a single transport.
private actor TransportMetrics {
  static let shared = TransportMetrics()
  private var cache=[String:(Double,Task<Double?,Never>)]()
  func latency(_ serial:String) async -> Double? {
    let now=ProcessInfo.processInfo.systemUptime
    if let (stamp,job)=cache[serial], now-stamp<2.5 {return await job.value}
    cache=cache.filter {now-$0.value.0 < 3}
    let job=Task {await ADBRoundTrip.measure(serial)}
    cache[serial]=(now,job)
    return await job.value
  }
}
enum ADBRoundTrip {
  static func measure(_ serial:String) async -> Double? {
    do {
      let conn=try await ADBClient().openSyncTransport(serial:serial)
      let timeout=Task {try await Task.sleep(for:.seconds(2));await conn.close()}
      defer {timeout.cancel();Task {await conn.close()}}
      let start=ProcessInfo.processInfo.systemUptime
      try await conn.write(Data([83,84,65,84,1,0,0,0,47]))
      let response=try await conn.readExact(16)
      let ms=(ProcessInfo.processInfo.systemUptime-start)*1000
      guard response.starts(with:Data("STAT".utf8)) else {return nil}
      return ms
    } catch {return nil}
  }
}

struct StreamInfo: View {
  let serial:String
  @AppStorage("stats.size") var size=true
  @AppStorage("stats.fps") var fps=true
  @AppStorage("stats.rate") var rate=true
  @AppStorage("stats.delay") var delay=true
  @AppStorage("stats.pacing") var pacing=false
  @State private var sample:StreamMeter.Sample?
  @State private var latency:Double?
  private func metric(_ key:String,_ value:String)->some View {
    DLLeaderRow(title: key, value: value, valueColor: DLTheme.ink)
  }
  var body:some View {
    if size || fps || rate || delay || pacing {
      VStack(spacing:6) {
        if let s=sample {
          if size {metric("分辨率",s.width==0 ? "等待画面":"\(s.width) × \(s.height)")}
          if fps {metric(s.renderFallback ? "渲染帧率":"显示帧率",String(format:"%.1f FPS",s.fps))}
          if pacing {
            metric("接收帧率",String(format:"%.1f FPS",s.videoInputFPS))
            metric("帧间隔 P95",s.fps<10 ? "—" : (s.presentIntervalP95MS.map{String(format:"%.1f ms",$0)} ?? "—"))
              .help("近两秒内，95% 的显示帧间隔不超过该值。画面静止也会影响间隔，低于 10 FPS 时隐藏。")
          }
          if rate {metric("视频带宽",String(format:"%.2f Mbps",s.mbps))}
          if delay {metric("解码耗时",s.decodeMS.map{String(format:"%.1f ms",$0)} ?? "—")}
        } else {Text("未在投屏").font(.caption).foregroundStyle(DLTheme.ink2).frame(maxWidth:.infinity,alignment:.leading)}
        if delay { metric("ADB 往返",latency.map{String(format:"%.1f ms",$0)} ?? "—") }
      }
      .help("最近两秒的实收视频码率和显示帧率。系统未提供上屏时间时显示 GPU 渲染完成帧率。静止画面可能为零。ADB 往返不包含屏幕采集和显示时间。")
      .task(id:serial) {
        while !Task.isCancelled {
          sample=SessionCoordinator.shared.sample(for:serial)
          do {try await Task.sleep(for:.seconds(1))} catch {break}
        }
      }
      .task(id:delay) {
        guard delay else {return}
        while !Task.isCancelled {
          latency=await TransportMetrics.shared.latency(serial)
          do {try await Task.sleep(for:.seconds(5))} catch {break}
        }
      }
    }
  }
}

import AppKit
import SharedModels

@MainActor
final class PinnedStats: ObservableObject {
  static let shared = PinnedStats()
  @Published private(set) var phone = UserDefaults.standard.string(forKey:"stats.pinnedPhone")
  private var panel:NSPanel?
  private var serial:String?

  func toggle(_ device:Device) {
    hide()
    phone = phone == device.phoneID ? nil : device.phoneID
    UserDefaults.standard.set(phone,forKey:"stats.pinnedPhone")
    showIfPinned(device)
  }

  func hide(for id:String? = nil) {
    guard id == nil || id == serial else {return}
    panel?.orderOut(nil)
    panel?.contentView=nil
    panel=nil
    serial=nil
  }

  func showIfPinned(_ device:Device) {
    guard device.phoneID == phone, serial != device.id else {return}
    hide()
    let view=NSHostingView(rootView:StatsCard(device:device))
    let size=view.fittingSize
    let screen=(NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
    let frame=NSRect(x:screen.maxX-size.width-18,y:screen.maxY-size.height-18,width:size.width,height:size.height)
    let w=NSPanel(contentRect:frame,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
    w.isReleasedWhenClosed=false
    w.level = .floating
    w.hidesOnDeactivate=false
    w.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
    w.isMovableByWindowBackground=true
    w.backgroundColor = .clear
    w.isOpaque=false
    w.hasShadow=true
    w.title="投屏实时参数"
    w.contentView=view
    w.setFrameAutosaveName("DroidPinnedStats")
    w.setContentSize(size)
    if !NSScreen.screens.contains(where:{$0.visibleFrame.contains(NSPoint(x:w.frame.midX,y:w.frame.midY))}) {
      w.setFrame(frame,display:false)
    }
    panel=w
    serial=device.id
    w.orderFrontRegardless()
  }
}

private struct StatsCard:View {
  let device:Device
  var body:some View {
    VStack(spacing:9) {
      HStack(spacing:6) {
        Circle().fill(DLTheme.scarlet).frame(width:7,height:7)
        Text("\(device.linkName) · 实时参数")
          .font(.system(size: 12, weight: .heavy))
          .foregroundStyle(DLTheme.ink)
        Spacer()
        Button {PinnedStats.shared.toggle(device)} label:{
          Image(systemName:"pin.fill")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(DLTheme.scarlet)
            .frame(width:24,height:22)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
          .accessibilityLabel("取消置顶").help("取消置顶")
      }
      Rectangle().fill(DLTheme.hairline).frame(height:1)
      StreamInfo(serial:device.id)
    }
    .padding(12)
    .frame(width:228)
    .background(DLTheme.tile, in: RoundedRectangle(cornerRadius:16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius:16, style: .continuous).strokeBorder(DLTheme.hairline))
  }
}
