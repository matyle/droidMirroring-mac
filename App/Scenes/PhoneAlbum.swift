import SwiftUI
import ImageIO
import AVKit
import AVFoundation
import Combine
import ADBKit

@MainActor
private final class Gallery: ObservableObject {
  let service: AlbumService
  private var library = [AlbumItem]()
  @Published var items = [AlbumItem]()
  @Published var albums = [String]()
  @Published var folder = ""
  @Published var kind = 0
  @Published var page = 0
  @Published var loading = true
  @Published var error: String?
  @Published var images = [String:NSImage]()
  @Published var attempted = Set<String>()
  @Published var generation = UUID()
  private let cache = NSCache<NSString,NSImage>()
  let limit = 72
  var pages:Int { max(1,(items.count + limit - 1)/limit) }
  var slice: [AlbumItem] { Array(items.dropFirst(page*limit).prefix(limit)) }
  init(serial:String) {
    service = AlbumService(serial)
    cache.countLimit=120
    cache.totalCostLimit=40*1024*1024
  }
  @Published var indexing = false
  var query = ""
  private var indexID = UUID()

  func reload() async {
    let token = UUID()
    indexID = token
    loading = true
    indexing = true
    error = nil
    generation = UUID()
    cache.removeAllObjects()
    defer {
      if indexID == token { loading = false; indexing = false }
    }
    do {
      let list = try await service.index(firstPage: { [weak self] first in
        guard let self, self.indexID == token, !Task.isCancelled, !first.isEmpty,
              self.folder.isEmpty, self.query.isEmpty, self.kind == 0 else { return }
        self.library = first
        self.items = first
        self.move(0)
        self.loading = false
      })
      try Task.checkCancellation()
      guard indexID == token else { return }
      library = list
      albums = Array(Set(list.map(\.album))).sorted { a,b in
        func rank(_ p:String) -> Int { p.hasSuffix("/Camera") ? 0 : p.hasSuffix("/Screenshots") ? 1 : 2 }
        return rank(a)==rank(b) ? a.localizedStandardCompare(b) == .orderedAscending : rank(a)<rank(b)
      }
      if !albums.contains(folder) { folder="" }
      filter(preservePage: !loading)
    } catch {
      if !Task.isCancelled && indexID == token { self.error="无法读取完整目录，请检查手机连接后重试。" }
    }
  }
  func filter(preservePage: Bool = false) {
    let prior = slice.map(\.id)
    let search = query.trimmingCharacters(in:.whitespacesAndNewlines)
    if folder.isEmpty && kind == 0 && search.isEmpty {
      items = library
    } else {
      items = library.filter {
        (folder.isEmpty || folder == $0.album) && (kind == 0 || $0.video == (kind == 2))
          && (search.isEmpty || $0.name.localizedStandardContains(search))
      }
    }
    if !preservePage || page >= pages || prior != slice.map(\.id) { move(0) }
  }
  func move(_ p:Int) {
    page=max(0,min(p,pages-1))
    generation=UUID()
    images=[:]
    attempted=[]
    error=nil
  }
  private func accept(_ key:String, _ bytes:Data, generation id:UUID) {
    guard generation == id, !attempted.contains(key), let image = NSImage(data:bytes) else { return }
    cache.setObject(image,forKey:key as NSString,cost:360000)
    images[key]=image
    attempted.insert(key)
  }
  func load(_ id:UUID, visible:Set<String>) async {
    guard !loading, generation==id else { return }
    guard let jar=Bundle.main.url(forResource:"AlbumThumb",withExtension:"jar") else {
      error = "缩略图组件不可用，仍可打开或保存原件。"
      return
    }
    let candidates=slice.filter { visible.contains($0.id) && !attempted.contains($0.id) }
    var queue=[AlbumItem]()
    for item in candidates {
      if let image=cache.object(forKey:item.path as NSString) {
        images[item.id]=image
        attempted.insert(item.id)
      } else { queue.append(item) }
    }
    guard !queue.isEmpty && !Task.isCancelled else { return }
    do {
      let result=try await service.previews(queue,jar:jar,onPreview:{ [weak self] key, bytes in
        if !Task.isCancelled { self?.accept(key,bytes,generation:id) }
      })
      guard generation==id, !Task.isCancelled else { return }
      for item in queue where !attempted.contains(item.id) {
        if let bytes=result[item.id] { accept(item.id,bytes,generation:id) }
        attempted.insert(item.id)
      }
    } catch {
      if !Task.isCancelled && generation==id {self.error="预览传输中断，请刷新重试。"}
    }
  }
}

private struct AlbumBatch:Identifiable {
  let id = UUID()
  let items:[AlbumItem]
  let folder:URL
}

struct PhoneAlbum:View {
  @StateObject private var model:Gallery
  @State private var selected:AlbumItem?
  @State private var visible=Set<String>()
  @State private var refresh=UUID()
  @State private var targetPage=""
  @State private var search=""
  @State private var selecting=false
  @State private var marked=[String:AlbumItem]()
  @State private var anchor:String?
  @State private var batch:AlbumBatch?
  @State private var choosingFolder=false
  @State private var copyingToClipboard=false
  @State private var copyFeedback:String?

  init(serial:String) { _model=StateObject(wrappedValue:Gallery(serial:serial)) }

  private func label(_ path:String)->String {
    if path.hasSuffix("/DCIM/Camera") {return "相机 · DCIM/Camera"}
    if path.hasSuffix("/Screenshots") {return "截图 · "+((path as NSString).deletingLastPathComponent as NSString).lastPathComponent}
    return path.replacingOccurrences(of:"/storage/emulated/0/",with:"")
  }
  private var paused:Bool { selected != nil || model.loading || batch != nil || choosingFolder }
  private var pageMarked:Bool { !model.slice.isEmpty && model.slice.allSatisfy { marked[$0.id] != nil } }

  private func choose(_ item:AlbumItem) {
    let modifiers = NSApp.currentEvent?.modifierFlags ?? []
    guard selecting || modifiers.contains(.command) else { selected=item; return }
    selecting=true
    let page=model.slice
    if modifiers.contains(.shift), let anchor,
       let from=page.firstIndex(where:{$0.id==anchor}), let to=page.firstIndex(where:{$0.id==item.id}) {
      for media in page[min(from,to)...max(from,to)] { marked[media.id]=media }
    } else {
      marked[item.id] = marked[item.id] == nil ? item : nil
      anchor=item.id
    }
  }
  private func exportSelection() {
    exportItems(marked.values.sorted { a,b in a.modified == b.modified ? a.id < b.id : a.modified > b.modified })
  }
  private func copySelectionToClipboard() {
    let items = marked.values.sorted { a,b in a.modified == b.modified ? a.id < b.id : a.modified > b.modified }
    copyItemsToClipboard(items)
  }
  private func copyItemsToClipboard(_ items: [AlbumItem]) {
    guard !items.isEmpty, !copyingToClipboard else { return }
    copyingToClipboard = true
    copyFeedback = "正在拉取 \(items.count) 项到剪贴板…"
    let service = model.service
    Task {
      defer { copyingToClipboard = false }
      do {
        let dir = try ClipboardFileBridge.makeBatchDirectory()
        var urls: [URL] = []
        var usedNames = Set<String>()
        for item in items {
          var filename = item.name
          if !usedNames.insert(filename).inserted {
            let ext = (filename as NSString).pathExtension
            let base = (filename as NSString).deletingPathExtension
            var idx = 2
            repeat {
              filename = ext.isEmpty ? "\(base) \(idx)" : "\(base) \(idx).\(ext)"
              idx += 1
            } while !usedNames.insert(filename).inserted
          }
          let dest = dir.appendingPathComponent(filename)
          try await service.original(item, into: dest) { _, _ in }
          urls.append(dest)
        }
        ClipboardFileBridge.copyURLsToPasteboard(urls)
        copyFeedback = "已复制 \(urls.count) 项到剪贴板，可直接 ⌘V 粘贴"
        try? await Task.sleep(for: .seconds(3))
        if copyFeedback?.hasPrefix("已复制") == true { copyFeedback = nil }
      } catch {
        copyFeedback = "复制失败：\(error.localizedDescription)"
      }
    }
  }
  private func exportItems(_ items:[AlbumItem]) {
    guard !items.isEmpty, !choosingFolder, batch == nil, selected == nil else { return }
    choosingFolder=true
    let panel=NSOpenPanel()
    panel.title="导出到 Mac"
    panel.message="导出所选的 \(items.count) 个原件。同名文件将自动编号，已有文件会保留。"
    panel.canChooseDirectories=true
    panel.canChooseFiles=false
    panel.canCreateDirectories=true
    panel.allowsMultipleSelection=false
    panel.prompt="导出到这里"
    defer { choosingFolder=false }
    guard panel.runModal() == .OK, let folder=panel.url else { return }
    batch=AlbumBatch(items:items,folder:folder)
  }

  private var controls:some View {
    VStack(spacing: 12) {
      HStack(alignment: .bottom, spacing: 12) {
        VStack(alignment: .leading, spacing: 3) {
          DLMonoLabel("ADB MEDIA ALBUM · ORIGINAL STREAM")
          Text("手机相册")
            .font(.system(size: 23, weight: .heavy))
            .foregroundStyle(DLTheme.ink)
        }

        Spacer()

        if let copyFeedback {
          Text(copyFeedback)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(DLTheme.periwinkle)
            .lineLimit(1)
        }

        Picker("相册目录", selection: $model.folder) {
          Text("全部相册").tag("")
          ForEach(model.albums, id: \.self) { path in Text(label(path)).tag(path) }
        }
        .labelsHidden()
        .frame(maxWidth: 210)
        .disabled(model.indexing)

        HStack(spacing: 2) {
          albumKindPill("全部", tag: 0)
          albumKindPill("照片", tag: 1)
          albumKindPill("视频", tag: 2)
        }
        .padding(2)
        .background(DLTheme.tile, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(DLTheme.hairline))

        Button {
          refresh = UUID()
        } label: {
          Image(systemName: "arrow.clockwise")
        }
        .buttonStyle(DLRaisedKeyStyle(height: 32))
        .disabled(model.indexing || !marked.isEmpty)
        .help(marked.isEmpty ? "刷新相册" : "请先结束多选")
      }

      HStack(spacing: 10) {
        HStack(spacing: 6) {
          Image(systemName: "magnifyingglass")
            .foregroundStyle(DLTheme.ink2)
            .font(.system(size: 12, weight: .semibold))
          TextField("搜索文件名…", text: $search)
            .textFieldStyle(.plain)
          if !search.isEmpty {
            Button { search = "" } label: {
              Image(systemName: "xmark.circle.fill").foregroundStyle(DLTheme.ink2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("清除搜索")
          }
        }
        .padding(.horizontal, 11)
        .frame(height: 32)
        .background(DLTheme.tile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DLTheme.hairline))
        .frame(minWidth: 160, maxWidth: 280)

        Spacer(minLength: 0)

        if selecting {
          Button(pageMarked ? "取消本页" : "全选本页") {
            let remove = pageMarked
            for item in model.slice { marked[item.id] = remove ? nil : item }
            anchor = nil
          }
          .buttonStyle(DLRaisedKeyStyle(height: 30))
          .disabled(model.items.isEmpty)
        }

        Button {
          selecting.toggle()
          marked.removeAll()
          anchor = nil
        } label: {
          Label(selecting ? "退出多选" : "批量多选", systemImage: selecting ? "xmark" : "checkmark.circle")
        }
        .buttonStyle(DLRaisedKeyStyle(height: 30))
        .disabled(model.loading)
        .help(selecting ? "结束多选并清空勾选" : "也可悬停单张照片直接复制 (⌘C) 或导出")
      }
    }
    .padding(.horizontal, 22)
    .padding(.top, 18)
    .padding(.bottom, 12)
  }

  private func albumKindPill(_ title: String, tag: Int) -> some View {
    let active = model.kind == tag
    return Button {
      model.kind = tag
    } label: {
      Text(title)
        .font(.system(size: 12, weight: active ? .bold : .semibold))
        .foregroundStyle(active ? .white : DLTheme.ink2)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(active ? DLTheme.scarlet : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
    .buttonStyle(.plain)
  }

  private var selectionBar:some View {
    HStack(spacing: 10) {
      let count = marked.count
      let bytes = marked.values.reduce(UInt64(0)) { $0 &+ $1.size }
      Text("已勾选 \(count) 项")
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(DLTheme.ink)
      if count > 0 {
        Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file))
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(DLTheme.ink2)
        Button("清空") { marked.removeAll(); anchor = nil }
          .buttonStyle(.link)
      } else {
        Text("可跨页勾选，按住 ⇧ 连续选择")
          .font(.system(size: 12))
          .foregroundStyle(DLTheme.ink2)
      }
      Spacer()
      Button(action: copySelectionToClipboard) {
        Label("复制原片 (⌘C)", systemImage: "doc.on.doc")
      }
      .buttonStyle(DLRaisedKeyStyle(height: 30))
      .disabled(marked.isEmpty || copyingToClipboard)

      Button(action: exportSelection) {
        Label("导出到 Mac…", systemImage: "arrow.down.circle.fill")
      }
      .buttonStyle(DLScarletPillStyle())
      .disabled(marked.isEmpty || choosingFolder)
    }
    .padding(.horizontal, 22)
    .padding(.vertical, 10)
    .background(DLTheme.sidebar)
  }

  private func tile(_ item:AlbumItem) -> some View {
    let checked = marked[item.id] != nil
    let id = model.generation
    return ADBAlbumThumbTile(
      item: item,
      image: model.images[item.id],
      attempted: model.attempted.contains(item.id) || model.error != nil,
      selecting: selecting,
      checked: checked,
      onTap: { choose(item) },
      onCopy: { copyItemsToClipboard([item]) },
      onExport: { exportItems([item]) }
    )
    .onScrollVisibilityChange(threshold: 0.01) { shown in
      guard model.generation == id else { return }
      if shown { visible.insert(item.id) } else { visible.remove(item.id) }
    }
  }

  @ViewBuilder private var grid:some View {
    if model.loading {
      ProgressView("正在读取手机相册…")
        .foregroundStyle(DLTheme.ink2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if model.items.isEmpty {
      ContentUnavailableView(
        search.isEmpty ? "没有找到照片或视频" : "没有匹配的文件",
        systemImage: "photo.stack",
        description: Text(model.error ?? "请调整相册目录、类型筛选或搜索词。")
      )
    } else {
      ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 148, maximum: 192), spacing: 12)], spacing: 12) {
          ForEach(model.slice) { item in tile(item) }
        }
        .padding(22)
      }
      .id(model.generation)
    }
  }

  private var footer:some View {
    HStack(spacing: 10) {
      Text("共 \(model.items.count) 项")
        .font(.system(size: 12, weight: .bold, design: .monospaced))
        .foregroundStyle(DLTheme.ink)
      if let error = model.error {
        Text(error).font(.caption).foregroundStyle(DLTheme.apricot).lineLimit(1)
      } else if !model.loading && !model.items.isEmpty {
        let n = visible.intersection(model.attempted).count
        if n < visible.count {
          ProgressView(value: Double(n), total: Double(max(1, visible.count))).frame(width: 68)
          Text("缩略图 \(n)/\(visible.count)").font(.caption.monospacedDigit()).foregroundStyle(DLTheme.ink2)
        } else {
          Text(model.indexing ? "正在扫描其余相册目录…" : "悬停可一键复制原片 (⌘C) 或导出")
            .font(.system(size: 12))
            .foregroundStyle(DLTheme.ink2)
        }
      }
      Spacer()
      if model.pages > 1 {
        HStack(spacing: 6) {
          Button { model.move(model.page - 1) } label: { Image(systemName: "chevron.left") }
            .buttonStyle(DLRaisedKeyStyle(height: 26))
            .disabled(model.page == 0)

          Text("\(model.page + 1) / \(model.pages)")
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .foregroundStyle(DLTheme.ink2)
            .padding(.horizontal, 4)

          Button { model.move(model.page + 1) } label: { Image(systemName: "chevron.right") }
            .buttonStyle(DLRaisedKeyStyle(height: 26))
            .disabled(model.page + 1 >= model.pages)
        }
      }
    }
    .padding(.horizontal, 22)
    .padding(.vertical, 10)
    .background(DLTheme.sidebar)
  }

  @State private var dismissedWhileSaving = false
  var body:some View {
    VStack(spacing:0) {
      controls
      Rectangle().fill(DLTheme.hairline).frame(height: 1)
      if selecting {
        selectionBar
        Rectangle().fill(DLTheme.hairline).frame(height: 1)
      }
      grid
      Rectangle().fill(DLTheme.hairline).frame(height: 1)
      footer
    }
    .background(DLTheme.canvas)
    .task(id:refresh) {await model.reload()}
    .onChange(of:model.generation) { visible.removeAll();anchor=nil }
    .onChange(of:model.folder) {model.filter()}
    .onChange(of:model.kind) {model.filter()}
    .task(id:search) {
      guard search != model.query else {return}
      if !search.isEmpty {do {try await Task.sleep(for:.milliseconds(180))} catch {return}}
      model.query=search
      model.filter()
    }
    .task(id:Request(ids:visible,gen:model.generation,paused:paused)) {
      guard !paused && !visible.isEmpty else {return}
      do {try await Task.sleep(for:.milliseconds(95))} catch {return}
      await model.load(model.generation, visible:visible)
    }
    .sheet(item:$selected) { item in
      AlbumOriginal(item:item,service:model.service,thumb:model.images[item.id])
    }
    .sheet(item:$batch) { job in
      BatchExportView(job:job, service:model.service) { completed in
        for key in completed { marked.removeValue(forKey:key) }
        if marked.isEmpty { selecting=false }
        anchor=nil
      }
    }
  }
  private struct Request:Equatable {let ids:Set<String>;let gen:UUID;let paused:Bool}
}

// Refer to AVPlayerView directly. With dead stripping the SwiftUI VideoPlayer
// overlay alone can leave AVKit unloaded and abort in getSuperclassMetadata.
private struct AlbumMovieView:NSViewRepresentable {
  let player:AVPlayer

  func makeNSView(context:Context)->AVPlayerView {
    let view=AVPlayerView()
    view.controlsStyle = .inline
    view.videoGravity = .resizeAspect
    view.player=player
    return view
  }

  func updateNSView(_ view:AVPlayerView,context:Context) {
    if view.player !== player { view.player=player }
  }

  static func dismantleNSView(_ view:AVPlayerView,coordinator:()) {
    view.player?.pause()
    view.player=nil
  }
}

private struct AlbumOriginal:View {
  let item:AlbumItem
  let service:AlbumService
  let thumb:NSImage?
  @Environment(\.dismiss) var dismiss
  @State private var bytes:UInt64=0
  @State private var image:NSImage?
  @State private var player:AVPlayer?
  @State private var previewFailed=false
  @State private var url:URL?
  @State private var failure:String?
  @State private var attempt=UUID()
  @State private var saving=false
  @State private var savedURL:URL?
  @State private var temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
  @State private var dismissedWhileSaving = false
  var body:some View {
    VStack(spacing:14){
      HStack {
        Text(item.name).lineLimit(1).truncationMode(.middle).font(.headline)
        Spacer()
        if failure != nil && url == nil {
          Button("重试") {failure=nil;bytes=0;attempt=UUID()}
        }
        Button("另存为…") {
          guard let url else {return}
          let panel=NSSavePanel()
          panel.nameFieldStringValue=item.name
          if panel.runModal() == .OK, let dest=panel.url {
            let replace=FileManager.default.fileExists(atPath:dest.path)
            saving=true
            failure=nil
            savedURL=nil
            Task {
              defer {
                saving=false
                if dismissedWhileSaving { try? FileManager.default.removeItem(at:temp) }
              }
              do {
                try await AlbumFileWriter.save(url,to:dest,replace:replace)
                savedURL=dest
              } catch { failure="保存失败，"+error.localizedDescription }
            }
          }
        }.disabled(url==nil || saving)
        Button(url==nil && failure==nil ? "取消传输":"关闭"){dismiss()}.keyboardShortcut(.cancelAction).disabled(saving)
      }
      ZStack {
        Color.black.opacity(0.93)
        if let player,let current=player.currentItem {
          AlbumMovieView(player:player)
            .onReceive(current.publisher(for:\.status).receive(on:DispatchQueue.main)) { status in
              if status == .failed && self.player === player { failPreview() }
            }
            .onReceive(NotificationCenter.default.publisher(for:AVPlayerItem.failedToPlayToEndTimeNotification,object:current).receive(on:DispatchQueue.main)) { _ in
              if self.player === player { failPreview() }
            }
        }
        else if previewFailed {
          Label("此视频无法在 Mac 上预览，仍可另存原件。",systemImage:"film")
            .foregroundStyle(.white)
        }
        else if let img=image ?? thumb { Image(nsImage:img).resizable().scaledToFit() }
      }.clipShape(RoundedRectangle(cornerRadius:10))
      if saving {ProgressView("正在保存原件…").controlSize(.small)}
      else if let savedURL {
        Button("在访达中显示") {NSWorkspace.shared.activateFileViewerSelecting([savedURL])}
      }
      else if let failure {Text(failure).foregroundStyle(.orange).lineLimit(2)}
      else if url == nil {
        ProgressView(value:min(Double(bytes),Double(item.size)),total:Double(max(1,item.size)))
        Text("正在传输原件  \(ByteCountFormatter.string(fromByteCount:Int64(clamping:bytes),countStyle:.file)) / \(item.formattedSize)").monospacedDigit()
      } else {Text("原件已加载 · "+item.formattedSize).foregroundStyle(.secondary)}
    }.padding(18).frame(width:680,height:540)
    .interactiveDismissDisabled(saving)
    .task(id:attempt) {
      let token=attempt
      let file=temp.appendingPathComponent("original").appendingPathExtension((item.name as NSString).pathExtension)
      do {
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try await service.original(item,into:file) { amount,_ in
          Task { @MainActor in
            if token==attempt {bytes=max(bytes,amount)}
          }
        }
        try Task.checkCancellation()
        // Saving is available even while AVFoundation is checking the codec.
        url=file
        if item.video {
          let asset=AVURLAsset(url:file)
          let playable=try? await asset.load(.isPlayable)
          guard !Task.isCancelled else {return}
          if playable == true {
            player=AVPlayer(playerItem:AVPlayerItem(asset:asset))
          } else {failPreview()}
        } else {
          let preview=await AlbumFileWriter.preview(file)
          guard !Task.isCancelled else {return}
          if let preview { image=NSImage(cgImage:preview,size:.zero) }
          else { failure="此格式无法预览，可另存原件。" }
        }
      } catch {
        try? FileManager.default.removeItem(at:temp)
        if !Task.isCancelled {failure="原件加载失败，请检查手机连接，或确认文件仍在手机上。"}
      }
    }
    .onDisappear {
      releasePlayer()
      if saving { dismissedWhileSaving = true }
      else { try? FileManager.default.removeItem(at:temp) }
    }
  }
  private func releasePlayer() {
    player?.pause()
    player?.replaceCurrentItem(with:nil)
    player=nil
  }
  private func failPreview() {
    releasePlayer()
    previewFailed=true
  }
}

// Download in a private directory on the target volume. Publishing the result
// with exclusive rename keeps an existing file safe even under a naming race.
private enum AlbumFileWriter {
  // Decode only enough pixels for the Retina preview. The original file is
  // preserved byte-for-byte for Save As. Both operations run off MainActor.
  static func preview(_ url:URL) async -> CGImage? {
    guard !Task.isCancelled,
          let source=CGImageSourceCreateWithURL(url as CFURL,nil) else {return nil}
    let options:[CFString:Any]=[
      kCGImageSourceCreateThumbnailFromImageAlways:true,
      kCGImageSourceCreateThumbnailWithTransform:true,
      kCGImageSourceShouldCacheImmediately:true,
      kCGImageSourceThumbnailMaxPixelSize:1600
    ]
    return CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
  }

  static func save(_ original:URL,to dest:URL,replace:Bool) async throws {
    let manager=FileManager.default
    let dir=try manager.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:dest,create:true)
    defer { try? manager.removeItem(at:dir) }
    let local=dir.appendingPathComponent("download")
    try manager.copyItem(at:original,to:local)
    try Task.checkCancellation()
    if replace {
      _ = try manager.replaceItemAt(dest,withItemAt:local)
    } else {
      try manager.moveItem(at:local,to:dest)
    }
  }

  static func transfer(_ item:AlbumItem, to folder:URL,
                       receive:@Sendable (URL) async throws -> Void) async throws -> URL {
    try Task.checkCancellation()
    let manager=FileManager.default
    let staging=folder.appendingPathComponent(".DroidMirroring-"+UUID().uuidString,isDirectory:true)
    try manager.createDirectory(at:staging,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    defer { try? manager.removeItem(at:staging) }
    let local=staging.appendingPathComponent("download")
    try await receive(local)
    try Task.checkCancellation()
    let attrs=try manager.attributesOfItem(atPath:local.path)
    guard (attrs[.size] as? NSNumber)?.uint64Value == item.size else {
      throw CocoaError(.fileReadCorruptFile)
    }
    if item.modified > 0 {
      try? manager.setAttributes([.modificationDate:Date(timeIntervalSince1970:Double(item.modified))],ofItemAtPath:local.path)
    }
    let name=item.name
    guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.utf8.contains(0) else {
      throw CocoaError(.fileWriteInvalidFileName)
    }
    let stem=(name as NSString).deletingPathExtension
    let ext=(name as NSString).pathExtension
    for number in 1...10000 {
      try Task.checkCancellation()
      let suffix=ext.isEmpty ? "" : "."+ext
      let proposed=number == 1 ? name : stem+" (\(number))"+suffix
      let destination=folder.appendingPathComponent(proposed)
      let result=local.withUnsafeFileSystemRepresentation { source in
        destination.withUnsafeFileSystemRepresentation { target -> Int32 in
          guard let source, let target else { return EINVAL }
          return renamex_np(source,target,UInt32(RENAME_EXCL)) == 0 ? 0 : errno
        }
      }
      if result == 0 { return destination }
      if result != EEXIST { throw NSError(domain:NSPOSIXErrorDomain,code:Int(result)) }
    }
    throw CocoaError(.fileWriteFileExists)
  }
}

private struct BatchExportView:View {
  let job:AlbumBatch
  let service:AlbumService
  let onFinished: (Set<String>) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var work:Task<Void,Never>?
  @State private var saved=[URL]()
  @State private var currentBytes:UInt64=0
  @State private var completeBytes:UInt64=0
  @State private var cancelled=false
  @State private var finished=false
  @State private var error:String?

  private var title:String {
    if cancelled { return finished ? "已取消导出":"正在取消…" }
    if error != nil { return "导出中断" }
    return finished ? "导出完成":"正在导出到 Mac"
  }
  private func bytes(_ size:UInt64) -> String {
    ByteCountFormatter.string(fromByteCount:Int64(clamping:size),countStyle:.file)
  }
  private func run() async {
    var completed=Set<String>()
    for (index,item) in job.items.enumerated() {
      currentBytes=0
      do {
        let dest=try await AlbumFileWriter.transfer(item,to:job.folder) { [service] file in
          try await service.original(item,into:file) { amount,_ in
            Task { @MainActor in
              if !finished && saved.count==index { currentBytes=max(currentBytes,min(item.size,amount)) }
            }
          }
        }
        completed.insert(item.id)
        saved.append(dest)
        completeBytes += item.size
        currentBytes=0
      } catch {
        if Task.isCancelled { cancelled=true }
        else {
          self.error="未能导出“\(item.name)”。\(error.localizedDescription)"
        }
        break
      }
    }
    onFinished(completed)
    finished=true
    work=nil
  }

  @State private var dismissedWhileSaving = false
  var body:some View {
    VStack(alignment:.leading,spacing:14) {
      HStack {
        Label(title,systemImage:finished && error==nil && !cancelled ? "checkmark.circle.fill":"square.and.arrow.down")
          .font(.headline)
        Spacer()
        Text("\(saved.count) / \(job.items.count) 项").monospacedDigit().foregroundStyle(.secondary)
      }
      Text(job.folder.path(percentEncoded:false)).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
      if !finished, saved.count < job.items.count {
        let item=job.items[saved.count]
        Text(item.name).lineLimit(1).truncationMode(.middle)
        let total=job.items.reduce(UInt64(0)) { $0 &+ $1.size }
        ProgressView(value:Double(completeBytes+currentBytes),total:Double(max(1,total)))
        HStack {
          Text("\(bytes(completeBytes+currentBytes)) / \(bytes(total))").monospacedDigit()
          Spacer()
          Text("逐个传输原件").foregroundStyle(.secondary)
        }.font(.callout)
      } else {
        if let error { Text(error).foregroundStyle(.orange).lineLimit(4) }
        if saved.count < job.items.count {
          Text(job.items.count == 1 ? "未保存此文件，可重新导出。" : "已完成的文件会保留。其余 \(job.items.count-saved.count) 项仍已勾选，可重新导出。")
        } else {
          Text("已保存 \(bytes(completeBytes))。同名文件已自动编号。")
        }
      }
      Divider()
      HStack {
        if !saved.isEmpty {
          Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting(saved) }
        }
        Spacer()
        if finished {
          Button("完成") {dismiss()}.keyboardShortcut(.defaultAction)
        } else {
          Button("取消导出") {
            cancelled=true
            work?.cancel()
          }.keyboardShortcut(.cancelAction).disabled(cancelled)
        }
      }
    }.padding(20).frame(width:430)
      .interactiveDismissDisabled(!finished)
      .onAppear { if work==nil && !finished { work=Task { await run() } } }
      .onDisappear {work?.cancel()}
  }
}

private struct ADBAlbumThumbTile: View {
  let item: AlbumItem
  let image: NSImage?
  let attempted: Bool
  let selecting: Bool
  let checked: Bool
  let onTap: () -> Void
  let onCopy: () -> Void
  let onExport: () -> Void

  @State private var hovered = false

  var body: some View {
    ZStack(alignment: .bottomLeading) {
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(DLTheme.tile)
        .aspectRatio(1, contentMode: .fit)
        .overlay {
          if let image {
            Image(nsImage: image)
              .resizable()
              .scaledToFill()
          } else if attempted {
            VStack(spacing: 4) {
              Image(systemName: item.video ? "film" : "photo")
                .font(.system(size: 20))
              Text("点击查看原片")
                .font(.caption2)
            }
            .foregroundStyle(DLTheme.ink2)
          } else {
            ProgressView()
              .controlSize(.small)
          }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(checked ? DLTheme.scarlet : DLTheme.hairline, lineWidth: checked ? 2.5 : 1)
        )

      LinearGradient(
        colors: [.clear, .black.opacity(0.68)],
        startPoint: .center,
        endPoint: .bottom
      )
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .allowsHitTesting(false)

      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 5) {
          if item.video {
            Image(systemName: "play.fill")
              .font(.system(size: 9, weight: .bold))
              .foregroundStyle(.white)
              .padding(4)
              .background(DLTheme.scarlet, in: Circle())
          }
          Text(item.name)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
        }
        Text(item.formattedSize)
          .font(.system(size: 10, design: .monospaced))
          .foregroundStyle(.white.opacity(0.75))
      }
      .padding(9)
      .allowsHitTesting(false)

      if selecting {
        VStack {
          HStack {
            Spacer()
            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
              .font(.system(size: 19, weight: .semibold))
              .foregroundStyle(checked ? DLTheme.scarlet : .white)
              .background(checked ? Color.white : Color.black.opacity(0.35), in: Circle())
          }
          Spacer()
        }
        .padding(8)
        .allowsHitTesting(false)
      } else if hovered {
        VStack {
          HStack(spacing: 6) {
            Spacer()
            Button(action: onCopy) {
              Image(systemName: "doc.on.doc.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(.black.opacity(0.68), in: Circle())
            }
            .buttonStyle(.plain)
            .help("复制原片到剪贴板 (⌘C)")

            Button(action: onExport) {
              Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(DLTheme.scarlet, in: Circle())
            }
            .buttonStyle(.plain)
            .help("导出原片到 Mac")
          }
          Spacer()
        }
        .padding(8)
      }
    }
    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .onHover { hovered = $0 }
    .onTapGesture { onTap() }
    .contextMenu {
      if !selecting {
        Button("复制原片到剪贴板 (⌘C)") { onCopy() }
        Button("导出原片到 Mac…") { onExport() }
      }
    }
  }
}
