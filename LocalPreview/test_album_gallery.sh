#!/bin/bash
# Run from the source root containing App/Scenes and App/ViewModels.
set -euo pipefail
if [ ! -d App/Scenes ] && [ -d dm/App/Scenes ]; then cd dm; fi
T=$(mktemp -d); trap 'unlink "$T/check"; rmdir "$T"' EXIT
{ echo 'import Foundation'; sed -n '/^struct AlbumItem:/,/^}/p' App/ViewModels/AlbumService.swift
cat <<'SWIFT'
typealias SyncProgress = @Sendable (_ bytes: UInt64, _ total: UInt64?) -> Void
actor AlbumService {
  init(_ name:String) {}
  var requests=[[AlbumItem]]()
  func index(firstPage: (@MainActor @Sendable ([AlbumItem]) -> Void)? = nil) async throws -> [AlbumItem] {
    var items=[AlbumItem]()
    for i in 0..<66 {
      let folder=i<30 ? "Camera":"Downloads"
      let item=AlbumItem(path:"/storage/emulated/0/"+folder+"/IMG_"+String(i)+".HEIC",size:5,modified:123456789-i,video:i%2==0)
      items.append(item)
    }
    await firstPage?(Array(items.prefix(24)))
    try await Task.sleep(for:.milliseconds(300))
    return items
  }
  func previews(_ items:[AlbumItem], jar:URL, onPreview:(@MainActor @Sendable(String, Data)->Void)?=nil) async throws -> [String:Data] {
    requests.append(items)
    print("Visible request",items.count)
    let data=Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=")!
    for item in items {await onPreview?(item.id,data)}
    return [:]
  }
  func original(_ item:AlbumItem, into url:URL, progress:@escaping SyncProgress) async throws { fatalError("unexpected original") }
}
SWIFT
sed -e '/^import ADBKit/d' -e 's/Bundle.main.url(forResource:"AlbumThumb",withExtension:"jar")/Optional(URL(fileURLWithPath:"unused"))/' App/Scenes/PhoneAlbum.swift
cat <<'SWIFT'
@main struct Tests {
  @MainActor static func main() async throws {
    _ = NSApplication.shared
    let view=NSHostingView(rootView:PhoneAlbum(serial:"fake"))
    let frame=NSRect(x:-4000,y:-3000,width:760,height:640)
    let w=NSWindow(contentRect:frame,styleMask:[.borderless],backing:.buffered,defer:false)
    w.contentView=view
    w.setFrame(frame,display:false)
    w.ignoresMouseEvents=true
    w.alphaValue=0.001
    w.orderBack(nil)
    try await Task.sleep(for:.milliseconds(1250))
    print("layout",view.frame.size)
    w.orderOut(nil)
    let g=Gallery(serial:"fake")
    let task=Task {await g.reload()}
    try await Task.sleep(for:.milliseconds(80))
    precondition(g.indexing && !g.loading && g.items.count==24)
    let visible=Set(g.items.prefix(6).map(\.id))
    await g.load(g.generation,visible:visible)
    precondition(g.images.count==6 && g.attempted.count==6)
    let id=g.generation
    await task.value
    precondition(g.items.count==66 && g.pages==3 && g.generation==id && g.attempted.count==6 && !g.indexing)
    g.move(1)
    precondition(g.images.isEmpty)
    g.move(0)
    await g.load(g.generation,visible:visible)
    let count=await g.service.requests.count
    precondition(count==1 && g.images.count==6)
    g.query="img_1"
    g.filter()
    precondition(g.items.count==11)
    g.kind=2
    g.filter()
    precondition(g.items.count==5)
    g.folder="/storage/emulated/0/Downloads"
    g.filter()
    precondition(g.items.count==0)
    print("First 24 items streamed. Only six visible previews requested. Images survived final merge, paging hit cache and filters passed.")
  }
}
SWIFT
} | swiftc -target "$(uname -m)"-apple-macosx15.0 -swift-version 6 -parse-as-library - -o "$T/check" && "$T/check"
