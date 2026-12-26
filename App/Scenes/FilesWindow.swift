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

struct DeviceHome:View {
  @ObservedObject private var wireless=WirelessLink.shared
  @ObservedObject private var sessions=SessionCoordinator.shared
  @ObservedObject private var keys=ShortcutMap.shared
  @EnvironmentObject private var monitor:DeviceMonitor
  @Environment(\.openWindow) private var openWindow
  @Environment(\.openSettings) private var openSettings
  var body:some View {
    Group {
      if let device=sessions.homeDevice {
        FilesView(viewModel:sessions.browser(for:device).viewModel).id(device.id)
      } else {
        ContentUnavailableView {
          Label("未连接手机",systemImage:"cable.connector")
        } description:{
          if sessions.needsUnlock || monitor.devices.contains(where:{$0.state == .unauthorized}) {
            Text("请解锁手机，并允许这台 Mac 进行调试。")
          } else if let notice=wireless.message {
            Text(notice.title+" · "+notice.detail)
          } else if let issue=wireless.discoveryError {
            Text(issue)
          } else if monitor.lastError != nil {
            Text("ADB 服务暂时不可用，正在尝试恢复。")
          } else if monitor.devices.contains(where:{$0.state == .offline}) {
            Text("手机已离线。请检查无线调试和 Wi-Fi，或重新插入数据线。")
          } else {
            Text(wireless.automatic ? "打开手机的无线调试并连接同一 Wi-Fi，已配对的手机会自动重连。也可以使用 USB 数据线。" : "用数据线连接手机并开启 USB 调试，或手动连接无线设备。")
          }
        } actions:{
          Button("无线连接…"){openWindow(id:WindowID.pairing)}.buttonStyle(.borderedProminent)
        }
      }
    }
    .frame(minWidth:790,minHeight:510)
    .toolbar {
      ToolbarItemGroup(placement:.primaryAction) {
        Button {sessions.showHome()} label:{Label("设备首页",systemImage:"house")}.help(keys.label(.dashboard))
        Button {openWindow(id:WindowID.pairing)} label:{Label("添加无线设备",systemImage:"wifi")}.help("添加无线设备")
        Button {ShortcutRouter.shared.openShortcutSettings()} label:{Label("快捷键",systemImage:"keyboard")}.help(keys.label(.shortcuts))
        Button {openSettings()} label:{Label("设置",systemImage:"gearshape")}.help("设置")
      }
    }
    .background(ShortcutWindowHook {ShortcutRouter.shared.homeWindow=$0})
    .onDisappear { if let device=sessions.homeDevice {sessions.browser(for:device).viewModel.selectedShortcut="home"} }
    .onAppear {
      ShortcutRouter.shared.showPreferences = { [openSettings] in openSettings() }
      sessions.presentHome = { [openWindow] in
        PhoneStatus.shared.dismiss()
        openWindow(id:"device-home")
      }
      PhoneStatus.shared.configure(monitor:monitor,window:openWindow,settings:openSettings)
    }
  }
}

@MainActor
final class FilesWindowController {
  let viewModel:FilesViewModel
  init(device:Device) {
    viewModel=FilesViewModel(device:device)
    viewModel.selectedShortcut="home"
  }
  func close() {viewModel.cancelTransfer()}

  func openBrowser() {
    guard ["album","home"].contains(viewModel.selectedShortcut ?? "") else {return}
    let path=viewModel.currentPath
    if FilesViewModel.shortcuts.contains(where:{$0.path == path}) {
      viewModel.selectedShortcut=path
    } else {
      viewModel.selectedShortcut=nil
      Task {await viewModel.load()}
    }
  }

  func openAlbum() {
    viewModel.selectedShortcut="album"
  }

  func uploadToDownloads(_ urls:[URL]) {
    guard !urls.isEmpty else {return}
    guard viewModel.transfer == nil else {viewModel.lastError="当前传输尚未结束，请稍后再拖入";return}
    let path="/sdcard/Download"
    if viewModel.currentPath != path {
      viewModel.entries=[]
      viewModel.currentPath=path
    }
    viewModel.selectedShortcut=path
    Task { [viewModel] in await viewModel.upload(localURLs:urls,to:path) }
  }
}

// MARK: SwiftUI

struct FilesView: View {
  @ObservedObject var viewModel: FilesViewModel
  @ObservedObject private var sessions=SessionCoordinator.shared
  @State private var selection: Set<String> = []
  @State private var sortOrder = [KeyPathComparator(\SyncEntry.name)]
  @State private var fileSearch=""
  @State private var tableEntries=[SyncEntry]()
  @State private var displayedRevision = -1
  @State private var filtering = false
  @State private var renameTarget: SyncEntry?
  @State private var renameText: String = ""
  @State private var pendingDeletion=[SyncEntry]()
  @State private var deletionPath=""
  @State private var confirmDeletion=false

  var body: some View {
    NavigationSplitView(columnVisibility: .constant(.all)) {
      sidebar
        .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
    } detail: {
      Group {
        if viewModel.selectedShortcut == "home" {
          VStack(spacing:0) {
            dashboard
            if viewModel.transfer != nil {statusBar}
          }
        } else if viewModel.selectedShortcut == "album" {
          VStack(spacing:0) {
            PhoneAlbum(serial:viewModel.device.id)
            if viewModel.transfer != nil {statusBar}
          }
        }
        else { detail }
      }
        .overlay(alignment: .top) {
          installBanner
            .padding(.top, 12)
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.2), value: viewModel.installState)
        }
    }
    .navigationTitle("")
    .task { if !["album","home"].contains(viewModel.selectedShortcut ?? "") { await viewModel.load() } }
    .onChange(of:viewModel.currentPath) { _,_ in selection.removeAll();fileSearch="" }

    .onDrop(of: [.fileURL], isTargeted: nil) { providers in
      !["album","home"].contains(viewModel.selectedShortcut ?? "") && viewModel.transfer == nil && handleDrop(providers: providers)
    }
    .alert("从手机永久删除所选的 \(pendingDeletion.count) 项？",isPresented:$confirmDeletion) {
      Button("取消",role:.cancel) {}
      Button("永久删除",role:.destructive) {
        let chosen=pendingDeletion, path=deletionPath
        Task { await viewModel.delete(chosen,in:path) }
      }
    } message: {
      let first=pendingDeletion.first?.name ?? ""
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
          Text(String(localized: "Installing \(state.filename)…"))
        case .succeeded(let pkg):
          Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
          Text(String(localized: "Installed \(pkg ?? state.filename)"))
        case .failed(let message):
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
          Text(String(localized: "Install failed: \(message)"))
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
    case .installing:  return .secondary.opacity(0.3)
    case .succeeded:   return .green.opacity(0.6)
    case .failed:      return .red.opacity(0.6)
    }
  }

  private var dashboard:some View {
    let device=viewModel.device
    let live=sessions.active(for:device.phoneID)
    let working=sessions.busy.contains(device.phoneID)
    return VStack(alignment:.leading,spacing:22) {
      HStack(spacing:16) {
        Image(systemName:"iphone.gen3").font(.system(size:44)).foregroundStyle(.blue)
        VStack(alignment:.leading,spacing:6) {
          Text(device.displayTitle).font(.title.bold()).lineLimit(1)
          HStack(spacing:7) {
            Circle().fill(.green).frame(width:8,height:8)
            Text(device.linkName+" 已连接")
            if let live {Text("·  "+live.linkName+" 投屏中").foregroundStyle(.secondary)}
          }
        }
        Spacer()
        if sessions.connected.count>1 {
          Menu("切换连接") {
            ForEach(sessions.connected,id:\.id) { route in
              Button(route.displayTitle+" · "+route.linkName) {
                sessions.homeRoute=route.id
                sessions.browser(for:route).viewModel.selectedShortcut="home"
              }.disabled(route.id==device.id)
            }
          }.fixedSize().disabled(viewModel.transfer != nil)
        }
      }
      Divider()
      VStack(spacing:12) {
        action(working ? "正在连接…" : live == nil ? "开始投屏" : live?.id==device.id ? "查看投屏":"切换投屏到 "+device.linkName,
               "在 Mac 上查看和操作手机","rectangle.on.rectangle",.blue) {
          Task {await sessions.startMirror(for:device)}
        }.disabled(working)
        action("文件传输","浏览手机存储，上传或下载文件","folder.fill",.orange) {
          sessions.browser(for:device).openBrowser()
        }
        action("手机相册","浏览照片和视频，按需导出原件","photo.stack.fill",.teal) {
          viewModel.selectedShortcut="album"
        }
      }
    }.padding(.horizontal,32).frame(maxWidth:700,maxHeight:.infinity)
  }

  private func action(_ title:String,_ hint:String,_ icon:String,_ color:Color,perform:@escaping ()->Void)->some View {
    Button(action:perform) {
      HStack(spacing:16) {
        Image(systemName:icon).font(.system(size:21,weight:.medium)).foregroundStyle(color)
          .frame(width:46,height:46).background(color.opacity(0.13),in:RoundedRectangle(cornerRadius:12))
        VStack(alignment:.leading,spacing:4) {
          Text(title).font(.title3.weight(.semibold))
          Text(hint).foregroundStyle(.secondary)
        }
        Spacer()
        Image(systemName:"chevron.right").foregroundStyle(.tertiary)
      }.padding(15).contentShape(Rectangle())
    }.buttonStyle(HomeActionStyle()).accessibilityLabel(title)
  }

  // MARK: sidebar

  private var sidebar: some View {
    List(selection: Binding(get:{viewModel.selectedShortcut},set:{if let id=$0 {viewModel.selectedShortcut=id}})) {
      Section("Device") {
        HStack(spacing: 8) {
          Image(systemName: "iphone.gen3")
            .font(.title3)
            .foregroundStyle(.tint)
          VStack(alignment: .leading, spacing: 1) {
            Text(viewModel.device.displayTitle)
              .font(.callout.weight(.medium))
              .lineLimit(1)
            Text(viewModel.device.id.contains("._adb") || viewModel.device.id.contains(":") ? "Wi-Fi" : viewModel.device.transport.rawValue.uppercased())
              .font(.caption2.monospaced())
              .foregroundStyle(.secondary)
          }
        }
        .padding(.vertical, 4)
      }
      Section("导航") {
        Label("设备首页",systemImage:"house").tag("home")
        Label("手机相册", systemImage:"photo.stack").tag("album")
      }
      Section("文件传输") {
        ForEach(FilesViewModel.shortcuts) { sc in
          Label(sc.name, systemImage: sc.systemImage)
            .tag(sc.path)
        }
      }
    }
    .listStyle(.sidebar)
    .onChange(of: viewModel.selectedShortcut) { _, new in
      guard let new, new != "album", new != "home" else { return }
      Task { await viewModel.go(to: new) }
    }
  }

  // MARK: detail

  private var detail: some View {
    VStack(spacing: 0) {
      pathBar
      Divider().opacity(0.3)
      table
      Divider().opacity(0.3)
      statusBar
    }
    .background(.background)
    .searchable(text:$fileSearch,placement:.toolbar,prompt:"搜索当前文件夹")
    .onChange(of:fileSearch) {selection.removeAll()}
    .task(id:Listing(revision:viewModel.listRevision,order:sortOrder,query:fileSearch)) {
      let snapshot=viewModel.entries
      let request=Listing(revision:viewModel.listRevision,order:sortOrder,query:fileSearch)
      filtering=true
      if !request.query.isEmpty {
        do {try await Task.sleep(for:.milliseconds(100))} catch {return}
      }
      let job=Task.detached(priority:.userInitiated) {
        let term=request.query.trimmingCharacters(in:.whitespacesAndNewlines)
        let match=term.isEmpty ? snapshot:snapshot.filter{$0.name.localizedStandardContains(term)}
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
        .help("Up one directory")
      }
      ToolbarItem(placement: .primaryAction) {
        Button { Task { await viewModel.load() } } label: {
          Image(systemName: "arrow.clockwise")
        }
        .disabled(viewModel.isLoading)
        .help("Reload")
      }
      ToolbarItem(placement: .primaryAction) {
        Button {
          Task {
            await viewModel.makeDirectory()
            // Find the just-created folder, jump into rename mode on it.
            if let created = viewModel.entries.first(where: { $0.name.hasPrefix("untitled folder") }) {
              renameTarget = created
              renameText = created.name
            }
          }
        } label: {
          Label("New Folder", systemImage: "folder.badge.plus")
        }
        .disabled(viewModel.isLoading)
        .disabled(viewModel.transfer != nil)
        .help("New Folder")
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
          Label("上传到手机", systemImage: "arrow.up.circle")
        }
        .disabled(viewModel.isLoading || viewModel.transfer != nil)
      }
      ToolbarItem(placement: .primaryAction) {
        Button {
          let chosen = viewModel.entries.filter { selection.contains($0.name) }
          Task { await viewModel.download(chosen) }
        } label: {
          Label("下载到 Mac", systemImage: "arrow.down.circle")
        }
        .disabled(selection.isEmpty || viewModel.transfer != nil)
        .help("下载到 Mac，同名文件保留两份")
      }
      ToolbarItem(placement:.primaryAction) {
        Button {
          let folder=viewModel.localDownloadRoot
          do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            NSWorkspace.shared.open(folder)
          } catch {viewModel.lastError=error.localizedDescription}
        } label: {Label("打开下载目录",systemImage:"folder")}
        .help("在访达中打开下载目录")
      }
    }
  }

  // MARK: path bar

  private var pathBar: some View {
    HStack(spacing: 4) {
      Button { Task { await viewModel.go(to: "/") } } label: {
        Image(systemName: "macwindow")
          .font(.callout)
      }
      .buttonStyle(.plain)
      .foregroundStyle(.secondary)
      .help("Root")

      ForEach(Array(viewModel.pathComponents.enumerated()), id: \.offset) { index, comp in
        Image(systemName: "chevron.right")
          .font(.caption2.weight(.semibold))
          .foregroundStyle(.tertiary)
        Button(comp) {
          let path = "/" + viewModel.pathComponents.prefix(index + 1).joined(separator: "/")
          Task { await viewModel.go(to: path) }
        }
        .buttonStyle(.plain)
        .fontWeight(index == viewModel.pathComponents.count - 1 ? .semibold : .regular)
        .foregroundStyle(
          index == viewModel.pathComponents.count - 1 ? Color.primary : Color.secondary
        )
      }
      Spacer()
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .font(.callout)
  }

  // MARK: table

  private struct Listing:Equatable {
    let revision:Int
    let order:[KeyPathComparator<SyncEntry>]
    let query:String
  }

  private var table: some View {
    ZStack {
      Table(displayedRevision==viewModel.listRevision ? tableEntries : [], selection: $selection, sortOrder: $sortOrder) {
        TableColumn("Name", value: \.name) { entry in
          HStack(spacing: 10) {
            FileIcon(entry: entry).frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
              Text(entry.name)
                .lineLimit(1)
                .truncationMode(.middle)
              if !entry.isDirectory {
                Text(formatBytes(entry.size))
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(.secondary)
              }
            }
          }
          .padding(.vertical, 4)
        }

        TableColumn("Size", value: \.size) { entry in
          Text(entry.isDirectory ? "—" : formatBytes(entry.size))
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .width(min: 80, ideal: 100)

        TableColumn("Modified", value: \.mtime) { entry in
          Text(Date(timeIntervalSince1970: TimeInterval(entry.mtime))
                .formatted(.relative(presentation: .named)))
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .width(min: 120, ideal: 160)
      }
      .disabled(filtering && !fileSearch.isEmpty)
      .contextMenu(forSelectionType: String.self) { items in
        if items.count == 1, let name = items.first,
           let entry = viewModel.entries.first(where: { $0.name == name }) {
          Button("Rename…") {
            renameTarget = entry
            renameText = entry.name
          }.disabled(viewModel.transfer != nil)
          Divider()
        }
        Button("Download") {
          let chosen = viewModel.entries.filter { items.contains($0.name) }
          Task { await viewModel.download(chosen) }
        }.disabled(viewModel.transfer != nil)
        Divider()
        Button("Delete", role: .destructive) {
          pendingDeletion=viewModel.entries.filter { items.contains($0.name) }
          deletionPath=viewModel.currentPath
          confirmDeletion = !pendingDeletion.isEmpty
        }.disabled(viewModel.transfer != nil)
      } primaryAction: { items in
        guard let name = items.first,
              let entry = viewModel.entries.first(where: { $0.name == name }) else { return }
        Task {
          if entry.isDirectory { await viewModel.enter(entry) }
          else if viewModel.transfer==nil { await viewModel.download([entry]) }
        }
      }

      if viewModel.isLoading || (filtering && displayedRevision != viewModel.listRevision) {
        VStack(spacing: 8) {
          ProgressView().controlSize(.regular)
          Text("Loading…").font(.callout).foregroundStyle(.secondary)
        }
      } else if !fileSearch.isEmpty && tableEntries.isEmpty && !filtering {
        ContentUnavailableView("没有匹配的文件",systemImage:"magnifyingglass",description:Text("请更换关键词或切换文件夹。"))
      } else if viewModel.entries.isEmpty {
        ContentUnavailableView(
          "Empty Folder",
          systemImage: "tray",
          description: Text("Drag files here to upload, or pick a different folder.")
        )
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
          if viewModel.entries.count == 1 {
            Text("1 item")
              .foregroundStyle(.secondary)
          } else {
            Text(LocalizedStringKey("\(viewModel.entries.count) items"))
              .foregroundStyle(.secondary)
          }
          if !selection.isEmpty {
            Text("·").foregroundStyle(.tertiary)
            Text(LocalizedStringKey("\(selection.count) selected")).foregroundStyle(.secondary)
          }
        }
      }
      .font(.callout)

      Spacer()

      if !viewModel.revealURLs.isEmpty {
        Button("在访达中显示") {NSWorkspace.shared.activateFileViewerSelecting(viewModel.revealURLs)}
          .controlSize(.small)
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
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.background.secondary, in: Capsule())
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .background(.background)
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

// MARK: per-row icon

/// Uses NSWorkspace.icon to fetch the same icon Finder shows for a file type,
/// rather than a flat SF Symbol. Folders fall back to the system folder icon.
private struct FileIcon: View {
  let entry: SyncEntry

  var body: some View {
    if entry.isDirectory {
      Image(nsImage: NSWorkspace.shared.icon(for: .folder))
        .resizable()
        .frame(width: 28, height: 28)
    } else if entry.isSymlink {
      Image(nsImage: NSWorkspace.shared.icon(for: .symbolicLink))
        .resizable()
        .frame(width: 28, height: 28)
    } else {
      let ext = (entry.name as NSString).pathExtension
      let type = UTType(filenameExtension: ext) ?? .data
      Image(nsImage: NSWorkspace.shared.icon(for: type))
        .resizable()
        .frame(width: 28, height: 28)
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
        Text(isDirectory ? "Rename Folder" : "Rename File")
          .font(.headline)
      }
      TextField("New name", text: $name)
        .textFieldStyle(.roundedBorder)
        .focused($focused)
        .onSubmit { submit() }
      HStack {
        Spacer()
        Button("Cancel") { onCancel() }
          .keyboardShortcut(.cancelAction)
        Button("Rename") { submit() }
          .keyboardShortcut(.defaultAction)
          .disabled(disabledByContent)
      }
    }
    .padding(20)
    .frame(width: 360)
    .task {
      // Pre-select the basename, leave extension out — same as Finder rename.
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
      .background(Color.primary.opacity(configuration.isPressed ? 0.12 : over ? 0.085 : 0.04),in:RoundedRectangle(cornerRadius:16))
      .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(Color.primary.opacity(0.08)))
      .onHover {over=$0}
  }
}
