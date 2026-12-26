#!/bin/bash
# Exercise the real album detail view with a local, silent test movie.
# The mocked service replaces only the phone transport. No phone connection.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d)
trap 'for f in "$T"/*; do if [ -f "$f" ]; then unlink "$f"; fi; done; rmdir "$T"' EXIT
ffmpeg -nostdin -loglevel error -f lavfi -i testsrc2=size=480x270:rate=24 -t 2 -an -c:v libx264 -pix_fmt yuv420p "$T/demo.mp4"
printf 'unsupported video data' >"$T/invalid.mp4"
{
sed -n '/^import /{ /ADBKit/!p; }' App/Scenes/PhoneAlbum.swift
sed -n '/^struct AlbumItem:/,/^}/p' App/ViewModels/AlbumService.swift
cat <<'SWIFT'
typealias SyncProgress = @Sendable (UInt64,UInt64?)->Void
@MainActor enum Probe {
  static var failed=false
  static var ready:URL?
  static var writing:URL?
}
actor AlbumService {
  func original(_ item:AlbumItem, into url:URL, progress:@escaping SyncProgress) async throws {
    await MainActor.run {Probe.writing=url}
    if item.modified == -1 {
      try Data([1,2]).write(to:url)
      try await Task.sleep(for:.seconds(8))
    }
    try FileManager.default.copyItem(at:URL(fileURLWithPath:item.path),to:url)
    progress(item.size,item.size)
  }
}
SWIFT
# Read-only probes for the two private SwiftUI states.
sed -n '/^private struct AlbumMovieView:/,/^private struct BatchExportView:/p' App/Scenes/PhoneAlbum.swift |
  sed -e '/^private struct BatchExportView:/d' -e 's/^        url=file$/        url=file; Probe.ready=file/' -e 's/^    previewFailed=true$/    previewFailed=true; Probe.failed=true/'
cat <<'SWIFT'
@MainActor private final class Host: ObservableObject {
  @Published var item:AlbumItem?
  let service=AlbumService()
}
private struct Fixture:View {
  @ObservedObject var host:Host
  var body:some View {
    ZStack {
      Color.black
      if let item=host.item {
        AlbumOriginal(item:item,service:host.service,thumb:nil)
      }
    }.frame(width:680,height:540)
  }
}
@main struct Test {
  @MainActor static func playerView(_ v:NSView)->AVPlayerView? {
    if let p=v as? AVPlayerView {return p}
    for child in v.subviews {if let p=playerView(child) {return p}}
    return nil
  }
  @MainActor static func until(_ message:String, _ ready:()->Bool) async throws {
    for _ in 0..<250 {
      if ready() {return}
      try await Task.sleep(for:.milliseconds(20))
    }
    throw NSError(domain:"AlbumVideo: "+message,code:1)
  }
  @MainActor static func main() async throws {
    _=NSApplication.shared
    let dir=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
    let host=Host()
    let frame=NSRect(x:-4000,y:-3000,width:680,height:540)
    let w=NSWindow(contentRect:frame,styleMask:[.borderless],backing:.buffered,defer:false)
    let content=NSHostingView(rootView:Fixture(host:host))
    w.contentView=content
    w.ignoresMouseEvents=true
    w.alphaValue=0.001
    w.orderBack(nil)
    defer { w.orderOut(nil) }
    let fm=FileManager.default
    for index in 0..<7 {
      let bad=index==2
      let cancel=index==4
      let src=dir.appendingPathComponent(bad ? "invalid.mp4":"demo.mp4")
      let data=try Data(contentsOf:src)
      let item=AlbumItem(path:src.path,size:UInt64(data.count),modified:cancel ? -1:0,video:true)
      Probe.failed=false; Probe.ready=nil; Probe.writing=nil
      host.item=item
      try await until("transfer start") {Probe.writing != nil}
      let temp=Probe.writing!
      if !cancel {
        try await until("save available") {Probe.ready==temp}
        if bad {
          try await until("unplayable fallback") {Probe.failed}
          precondition(playerView(content)==nil)
        } else {
          try await until("native view and playable item") {playerView(content)?.player?.currentItem?.status == .readyToPlay}
          let p=playerView(content)!.player!
          p.isMuted=true
          p.play()
          try await until("playback clock") {p.currentTime().seconds>0.07}
          precondition(!Probe.failed)
        }
        let out=dir.appendingPathComponent("saved\(index).mp4")
        try await AlbumFileWriter.save(temp,to:out,replace:false)
        let saved=try Data(contentsOf:out)
        precondition(saved==data)
      }
      host.item=nil
      try await until("close and clean up") {!fm.fileExists(atPath:temp.deletingLastPathComponent().path) && playerView(content)==nil}
      if cancel {precondition(Probe.ready==nil)}
      try await Task.sleep(for:.milliseconds(45))
    }
    print("Album video passed: 5 native playbacks, unplayable fallback, 6 byte-identical saves, cancelled partial, teardown and reopen.")
  }
}
SWIFT
} > "$T/check.swift"
swiftc -O -target "$(uname -m)"-apple-macosx15.0 -Xlinker -dead_strip_dylibs -swift-version 6 -parse-as-library "$T/check.swift" -o "$T/check"
otool -L "$T/check" | grep '/AVKit.framework/'
"$T/check" "$T"
