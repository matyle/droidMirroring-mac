import Foundation
import AppKit
import ADBKit
import SharedModels

// ADB callbacks arrive once per block. Keep them off the main actor and sample
// only the progress view, without invalidating a potentially huge file table.
// All mutable state is protected by the instance lock across callback threads.
final class FileTransferMeter: @unchecked Sendable {
  struct Snapshot {
    var total: UInt64 = 0
    var bytes: UInt64 = 0
    var count = 0
    var index = 0
    var filename = ""
    var started: TimeInterval?
    var lastUpdate: TimeInterval = 0
    var speed: Double? {
      guard let started, lastUpdate-started > 0.45, bytes > 0,
            ProcessInfo.processInfo.systemUptime-lastUpdate < 2 else {return nil}
      return Double(bytes)/(lastUpdate-started)
    }
    var fraction: Double? {
      guard total>0, bytes<=total else {return nil}
      return Double(bytes)/Double(total)
    }
    var eta: TimeInterval? {
      guard let speed, total>bytes else {return nil}
      return Double(total-bytes)/speed
    }
  }
  private let lock=NSLock()
  private var value=Snapshot()
  func snapshot() -> Snapshot { lock.withLock {value} }
  func prepare(count:Int,total:UInt64) {
    lock.withLock {value.count=count; value.total=total}
  }
  func begin(_ filename:String) -> SyncProgress {
    let base=lock.withLock {
      if value.started==nil {value.started=ProcessInfo.processInfo.systemUptime}
      value.filename=filename
      value.index += 1
      return value.bytes
    }
    return { [weak self] bytes,_ in
      guard let self else {return}
      self.lock.withLock {
        self.value.bytes=base+bytes
        self.value.lastUpdate=ProcessInfo.processInfo.systemUptime
      }
    }
  }
}

enum TransferPaths {
  static func validate(_ relative:String) throws {
    guard !relative.contains("\0"), relative.split(separator:"/",omittingEmptySubsequences:false)
      .allSatisfy({!$0.isEmpty && $0 != "." && $0 != ".."}) else {
      throw DroidMirroringError.fileTransfer("文件名无效")
    }
  }

  static func split(_ name:String, folder:Bool) -> (String,String) {
    let ext = folder ? "" : (name as NSString).pathExtension
    return ext.isEmpty ? (name,"") : (String(name.dropLast(ext.count+1)), "."+ext)
  }

  static func availableName(_ name:String,folder:Bool,number:Int) -> String {
    let (stem,ext)=split(name,folder:folder)
    return number == 1 ? name : "\(stem) (\(number))\(ext)"
  }

  // Stage next to the destination. RENAME_EXCL closes the race between a
  // Finder copy into the same folder and a completed download.
  static func publishLocal(_ source:URL, in directory:URL, name:String,folder:Bool) throws -> URL {
    try validate(name)
    for i in 1...10000 {
      let url=directory.appendingPathComponent(availableName(name,folder:folder,number:i))
      if renamex_np(source.path,url.path,UInt32(RENAME_EXCL)) == 0 {return url}
      let code=errno
      if code != EEXIST {throw POSIXError(POSIXErrorCode(rawValue:code) ?? .EIO)}
    }
    throw DroidMirroringError.fileTransfer("同名文件过多")
  }

  static func quote(_ path:String) -> String {
    "'" + path.replacingOccurrences(of:"'",with:"'\\''") + "'"
  }
  static func publishCommand(source:String,parent:String,name:String,folder:Bool) -> String {
    let (stem,ext)=split(name,folder:folder)
    return """
      src=\(quote(source)); base=\(quote(parent+"/"+stem)); ext=\(quote(ext)); i=1
      while [ "$i" -le 10000 ]; do
        dst="$base$ext"
        if [ "$i" -gt 1 ]; then dst="$base ($i)$ext"; fi
        if [ ! -e "$dst" ] && [ ! -L "$dst" ]; then
          mv -n "$src" "$dst" || exit 1
          if [ ! -e "$src" ]; then printf 'OK%s' "$i"; exit 0; fi
        fi
        i=$((i+1))
      done
      """
  }
}

/// One device's files browser state. Holds the current directory listing,
/// breadcrumb path, transfer queue + progress, and the worker that talks ADB sync.
@MainActor
final class FilesViewModel: ObservableObject {
  @Published var currentPath: String
  private(set) var listRevision=0
  @Published var entries: [SyncEntry] = [] { didSet {listRevision &+= 1} }
  @Published var isLoading = false
  @Published var lastError: String?
  @Published var transfer: TransferState?
  @Published var selectedShortcut: String? = "/sdcard"
  @Published var transferResult:String?
  @Published var revealURLs=[URL]()
  @Published var installState: InstallState?

  // MARK: install state

  struct InstallState: Equatable {
    var filename: String
    var phase: Phase
    enum Phase: Equatable {
      case installing
      case succeeded(packageName: String?)
      case failed(message: String)
    }
  }

  // MARK: transfer state

  struct TransferState {
    enum Kind: Equatable {case download, upload}
    let kind:Kind
    let meter:FileTransferMeter
    var cancelled=false
  }

  let device: Device
  private let adb = ADBClient()
  private let cache: SyncCache?
  private var transferWorker:Task<Void,Never>?
  private var transferConnection:ADBConnection?
  private var loadID=UUID()

  init(device: Device, initialPath: String = "/sdcard") {
    self.device = device
    self.currentPath = initialPath
    self.cache = try? SyncCache(url: SyncCache.defaultURL(forSerial: device.id))
  }

  /// Quick-jump shortcuts shown in the sidebar. Mirrors common Android paths.
  static let shortcuts: [Shortcut] = [
    Shortcut(name: "手机存储", path: "/sdcard", systemImage: "internaldrive"),
    Shortcut(name: "图片",         path: "/sdcard/Pictures", systemImage: "photo.on.rectangle"),
    Shortcut(name: "相机目录",             path: "/sdcard/DCIM", systemImage: "camera"),
    Shortcut(name: "下载",        path: "/sdcard/Download", systemImage: "arrow.down.circle"),
    Shortcut(name: "视频",           path: "/sdcard/Movies", systemImage: "film"),
    Shortcut(name: "音乐",            path: "/sdcard/Music", systemImage: "music.note"),
    Shortcut(name: "文档",        path: "/sdcard/Documents", systemImage: "doc"),
  ]

  struct Shortcut: Identifiable, Hashable {
    let name: String
    let path: String
    let systemImage: String
    var id: String { path }
  }

  // MARK: paths

  var pathComponents: [String] {
    currentPath.split(separator: "/").map(String.init)
  }

  var localDownloadRoot: URL {
    let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    let safeID=device.id
      .replacingOccurrences(of:"/",with:"_")
      .replacingOccurrences(of:":",with:"_")
    let directory=["",".",".."].contains(safeID) ? "Phone" : safeID
    return downloads.appendingPathComponent("DroidMirroring").appendingPathComponent(directory)
  }

  private func joinRemote(_ base: String, _ child: String) -> String {
    base.hasSuffix("/") ? "\(base)\(child)" : "\(base)/\(child)"
  }

  // MARK: navigation

  func load(preservingError:Bool=false) async {
    let token=UUID()
    loadID=token
    let path = currentPath
    if !preservingError {lastError=nil}

    // 1. Serve cache instantly (if any).
    if let cache, let snapshot = await cache.snapshot(forDirectory: path) {
      guard token==loadID, path==currentPath else {return}
      entries = snapshot.entries
      isLoading = false
    } else {
      guard token==loadID, path==currentPath else {return}
      isLoading = true
    }

    // 2. Always revalidate in the background — Android-side filesystem can change
    // outside our control, and the SQLite cache should converge with reality.
    do {
      let conn = try await adb.openSyncTransport(serial: device.id)
      defer {Task {await conn.close()}}
      let session = SyncSession(connection: conn)
      let raw = try await session.list(path)
      try? await session.quit()

      // Only commit if the user hasn't navigated away while the request was
      // in flight — otherwise we'd race-overwrite the new directory's listing.
      guard token==loadID, currentPath == path else { return }
      if entries != raw { entries = raw }
      await cache?.replace(directory: path, with: raw)
    } catch {
      guard token==loadID, currentPath == path else {return}
      if lastError==nil {lastError=error.localizedDescription}
    }
    if token==loadID {isLoading = false}
  }

  /// Drop the cached listing for a path. Called after mutations (upload, delete,
  /// rename) so the next `load()` always goes back to the device.
  private func invalidate(_ path: String) async {
    await cache?.invalidate(directory: path)
  }

  func enter(_ entry: SyncEntry) async {
    guard entry.isDirectory else { return }
    entries=[]
    currentPath = joinRemote(currentPath, entry.name)
    await load()
  }

  func goUp() async {
    guard currentPath != "/" else { return }
    let parent = (currentPath as NSString).deletingLastPathComponent
    entries=[]
    currentPath = parent.isEmpty ? "/" : parent
    await load()
  }

  func go(to absolutePath: String) async {
    if currentPath != absolutePath { entries=[] }
    currentPath = absolutePath.isEmpty ? "/" : absolutePath
    await load()
  }

  // MARK: file transfers

  private struct Item: Sendable {
    let relative:String
    let size:UInt64?
    let local:URL?
  }
  private struct Group: Sendable {
    let name:String
    let folder:Bool
    let items:[Item]
  }

  func download(_ entries:[SyncEntry]) async {
    guard !entries.isEmpty else {return}
    await runTransfer(.download, path:currentPath, selection:entries, sources:[])
  }

  func copyToClipboard(_ entries:[SyncEntry]) async {
    let files = entries.filter { !$0.isDirectory }
    guard !files.isEmpty else {
      lastError = "暂仅支持复制文件到剪贴板"
      return
    }
    guard transfer == nil else {
      lastError = "当前传输尚未结束，未添加新任务"
      return
    }
    let meter = FileTransferMeter()
    transfer = TransferState(kind: .download, meter: meter)
    lastError = nil
    transferResult = nil
    defer { transfer = nil; transferConnection = nil }
    do {
      let dir = try ClipboardFileBridge.makeBatchDirectory()
      let conn = try await adb.openSyncTransport(serial: device.id)
      transferConnection = conn
      defer { Task { await conn.close() } }
      let session = SyncSession(connection: conn)
      let totalBytes = files.reduce(UInt64(0)) { $0 &+ UInt64($1.size) }
      meter.prepare(count: files.count, total: totalBytes)
      var urls: [URL] = []
      for entry in files {
        try Task.checkCancellation()
        let remote = joinRemote(currentPath, entry.name)
        let dest = dir.appendingPathComponent(entry.name)
        try await session.recv(remote, into: dest, total: UInt64(entry.size), progress: meter.begin(entry.name))
        urls.append(dest)
      }
      try? await session.quit()
      ClipboardFileBridge.copyURLsToPasteboard(urls)
      transferResult = "已复制 \(urls.count) 个文件到剪贴板，可直接 ⌘V 粘贴"
      revealURLs = urls
    } catch is CancellationError {
      transferResult = "已取消复制"
    } catch {
      lastError = "复制失败：\(error.localizedDescription)"
    }
  }

  func upload(localURLs:[URL], to path:String?=nil) async {
    guard !localURLs.isEmpty else {return}
    await runTransfer(.upload,path:path ?? currentPath,selection:[],sources:localURLs)
  }

  private func runTransfer(_ kind:TransferState.Kind,path:String,selection:[SyncEntry],sources:[URL]) async {
    guard transfer==nil else {lastError="当前传输尚未结束，未添加新任务"; return}
    let meter=FileTransferMeter()
    transfer=TransferState(kind:kind,meter:meter)
    lastError=nil
    transferResult=nil
    revealURLs=[]
    let worker=Task { [self] in
      var completed=[String]()
      do {
        let conn=try await adb.openSyncTransport(serial:device.id)
        transferConnection=conn
        defer {transferConnection=nil; Task {await conn.close()}}
        try Task.checkCancellation()
        let session=SyncSession(connection:conn)
        let groups:[Group]
        if kind == .download {
          groups=try await downloadPlan(selection,path:path,session:session)
        } else {
          groups=try await Self.uploadPlan(sources)
          if path == "/sdcard/Download" {
            try await makeRemote(path,allowExisting:true)
          }
        }
        let files=groups.flatMap(\.items).compactMap(\.size)
        meter.prepare(count:files.count,total:files.reduce(0,+))
        for group in groups {
          try Task.checkCancellation()
          if kind == .download {
            let url=try await receive(group,path:path,session:session,meter:meter)
            completed.append(url.lastPathComponent)
            revealURLs.append(url)
          } else {
            let name=try await send(group,path:path,session:session,meter:meter)
            completed.append(name)
          }
        }
        try? await session.quit()
        let name=completed.count==1 ? completed[0] : "\(completed.count) 项"
        transferResult = kind == .download ? "已下载 \(name)" : "已上传 \(name)"
      } catch {
        let partial=completed.isEmpty ? "" : "，已完成 \(completed.count) 项"
        if Task.isCancelled || error is CancellationError {
          transferResult="已取消\(partial)"
        } else {
          lastError="传输失败\(partial) · \(error.localizedDescription)"
        }
      }
    }
    transferWorker=worker
    await worker.value
    transferWorker=nil
    transfer=nil
    if kind == .upload {
      await invalidate(path)
      if currentPath==path {await load(preservingError:true)}
    }
  }

  private func downloadPlan(_ selection:[SyncEntry],path:String,session:SyncSession) async throws -> [Group] {
    var groups=[Group]()
    for entry in selection {
      try Task.checkCancellation()
      try TransferPaths.validate(entry.name)
      let remote=joinRemote(path,entry.name)
      let fresh=try await session.stat(remote)
      guard fresh.isFile || fresh.isDirectory else {
        throw DroidMirroringError.fileTransfer("无法读取 \(entry.name)")
      }
      var items=[Item(relative:entry.name,size:fresh.isFile ? UInt64(fresh.size):nil,local:nil)]
      if fresh.isDirectory {
        for (rel,e) in try await session.listRecursive(remote) where e.isFile || e.isDirectory {
          try Task.checkCancellation()
          try TransferPaths.validate(rel)
          items.append(Item(relative:entry.name+"/"+rel,size:e.isFile ? UInt64(e.size):nil,local:nil))
        }
      }
      groups.append(Group(name:entry.name,folder:fresh.isDirectory,items:items))
    }
    return groups
  }

  private func receive(_ group:Group,path:String,session:SyncSession,meter:FileTransferMeter) async throws -> URL {
    let fm=FileManager.default
    let root=localDownloadRoot
    try fm.createDirectory(at:root,withIntermediateDirectories:true)
    let stage=root.appendingPathComponent(".dm-"+UUID().uuidString)
    try fm.createDirectory(at:stage,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    defer {try? fm.removeItem(at:stage)}
    for item in group.items {
      try Task.checkCancellation()
      let local=stage.appendingPathComponent(item.relative)
      guard let size=item.size else {
        try fm.createDirectory(at:local,withIntermediateDirectories:false)
        continue
      }
      guard !fm.fileExists(atPath:local.path) else {
        throw DroidMirroringError.fileTransfer("文件名在 Mac 上冲突：\(item.relative)")
      }
      try await session.recv(joinRemote(path,item.relative),into:local,total:size,progress:meter.begin(item.relative))
      // Legacy sync LIST/STAT reports the low 32 bits only.
      let actual=try fm.attributesOfItem(atPath:local.path)[.size] as? UInt64
      guard let actual, UInt32(truncatingIfNeeded:actual)==UInt32(size) else {
        throw DroidMirroringError.fileTransfer("文件大小已变化，请重试")
      }
    }
    try Task.checkCancellation()
    return try TransferPaths.publishLocal(stage.appendingPathComponent(group.name),in:root,name:group.name,folder:group.folder)
  }

  nonisolated private static func uploadPlan(_ sources:[URL]) async throws -> [Group] {
    try sources.map { try walkLocal($0) }
  }

  nonisolated private static func walkLocal(_ root:URL) throws -> Group {
    try Task.checkCancellation()
    let name=root.lastPathComponent
    try TransferPaths.validate(name)
    let keys:Set<URLResourceKey>=[.isDirectoryKey,.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]
    var items=[Item]()
    func append(_ url:URL,relative:String) throws {
      try Task.checkCancellation()
      try TransferPaths.validate(relative)
      let info=try url.resourceValues(forKeys:keys)
      guard info.isSymbolicLink != true, info.isDirectory == true || info.isRegularFile == true else {
        throw DroidMirroringError.fileTransfer("不支持的文件类型：\(relative)")
      }
      items.append(Item(relative:relative,size:info.isDirectory == true ? nil:UInt64(info.fileSize ?? 0),local:url))
    }
    try append(root,relative:name)
    let folder=items.first?.size==nil
    if folder {
      var failure:Error?
      guard let walker=FileManager.default.enumerator(at:root,includingPropertiesForKeys:Array(keys),errorHandler:{ _,error in
        failure=error; return false
      }) else {throw DroidMirroringError.fileTransfer("无法读取 \(name)")}
      for case let child as URL in walker {
        // The enumerator may canonicalize /var into /private/var. Its depth
        // is relative to the selected folder regardless of leading symlinks.
        let depth=walker.level
        guard depth>0 else {throw DroidMirroringError.fileTransfer("无法判断文件层级")}
        let components=child.pathComponents.suffix(depth)
        try append(child,relative:name+"/"+components.joined(separator:"/"))
      }
      if let failure {throw failure}
    }
    return Group(name:name,folder:folder,items:items)
  }

  private func makeRemote(_ path:String,allowExisting:Bool=false) async throws {
    try Task.checkCancellation()
    let response=try await adb.shell("mkdir \(allowExisting ? "-p " : "")\(TransferPaths.quote(path)) && echo OK",serial:device.id)
    guard response.trimmingCharacters(in:.whitespacesAndNewlines)=="OK" else {
      throw DroidMirroringError.fileTransfer("无法在手机上创建文件夹")
    }
  }

  private func send(_ group:Group,path:String,session:SyncSession,meter:FileTransferMeter) async throws -> String {
    let stage=joinRemote(path,".dm-"+UUID().uuidString)
    try await makeRemote(stage)
    do {
      for item in group.items {
        try Task.checkCancellation()
        let target=joinRemote(stage,item.relative)
        if let local=item.local, item.size != nil {
          try await session.send(local,to:target,progress:meter.begin(item.relative))
        } else {
          try await makeRemote(target)
        }
      }
      try Task.checkCancellation()
      let cmd=TransferPaths.publishCommand(source:joinRemote(stage,group.name),parent:path,name:group.name,folder:group.folder)
      let reply=try await adb.shell(cmd,serial:device.id).trimmingCharacters(in:.whitespacesAndNewlines)
      guard reply.hasPrefix("OK"),let i=Int(reply.dropFirst(2)) else {
        throw DroidMirroringError.fileTransfer("无法在手机上保存 \(group.name)")
      }
      let finalName=TransferPaths.availableName(group.name,folder:group.folder,number:i)
      var cleanup="rmdir \(TransferPaths.quote(stage))"
      if !group.folder {
        let uri=URL(fileURLWithPath:joinRemote(path,finalName),isDirectory:false).absoluteString
        cleanup += "; am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d \(TransferPaths.quote(uri)) >/dev/null 2>&1"
      }
      _ = try? await adb.shell(cleanup,serial:device.id)
      return finalName
    } catch {
      // This UUID directory was created exclusively above. Never touch a
      // user-visible destination or an existing directory on cancellation.
      let adb = self.adb, serial = self.device.id
      Task.detached { _ = try? await adb.shell("rm -rf \(TransferPaths.quote(stage))", serial: serial) }
      throw error
    }
  }

  // MARK: mkdir

  /// Create a new directory under `currentPath`. Picks a unique name if the
  /// caller didn't supply one (mirrors Finder's "untitled folder N").
  func makeDirectory(named requestedName: String? = nil) async {
    let name = (requestedName ?? uniqueFolderName()).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return }
    guard !name.contains("/"), !name.contains("\0"), name != ".", name != ".." else {
      lastError = "Name can't contain '/'."
      return
    }
    let remote = joinRemote(currentPath, name)
    let escaped = remote.replacingOccurrences(of: "'", with: "'\\''")
    do {
      let output = try await adb.shell("mkdir '\(escaped)' && echo __DM_OK__ || echo __DM_FAIL__", serial: device.id)
      guard output.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("__DM_OK__") else {
        lastError = "mkdir failed: \(output.trimmingCharacters(in: .whitespacesAndNewlines))"
        return
      }
    } catch {
      lastError = "mkdir failed: \(error)"
      return
    }
    await invalidate(currentPath)
    await load()
  }

  /// "untitled folder", "untitled folder 2", … — picks the first name not in
  /// the current listing.
  private func uniqueFolderName() -> String {
    let existing = Set(entries.map(\.name))
    let base = "untitled folder"
    if !existing.contains(base) { return base }
    for i in 2...9_999 {
      let candidate = "\(base) \(i)"
      if !existing.contains(candidate) { return candidate }
    }
    return base
  }

  // MARK: rename

  func rename(_ entry: SyncEntry, to newName: String) async {
    let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    guard trimmed != entry.name else { return }
    guard !trimmed.contains("/"), trimmed != ".", trimmed != ".." else {
      lastError = "Name can't contain '/'."
      return
    }
    let source = joinRemote(currentPath, entry.name)
    let destination = joinRemote(currentPath, trimmed)
    let src = source.replacingOccurrences(of: "'", with: "'\\''")
    let dst = destination.replacingOccurrences(of: "'", with: "'\\''")
    do {
      let output = try await adb.shell("test ! -e '\(dst)' && test ! -L '\(dst)' && mv -n '\(src)' '\(dst)' && test ! -e '\(src)' && echo __DM_OK__ || echo __DM_FAIL__", serial: device.id)
      guard output.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("__DM_OK__") else {
        lastError = "无法改名，请检查名称是否已被占用。"
        return
      }
    } catch {
      lastError = "Rename failed: \(error)"
      return
    }
    await invalidate(currentPath)
    await load()
  }

  // MARK: delete

  func delete(_ entries: [SyncEntry], in path:String) async {
    guard currentPath == path, transfer == nil else {return}
    var failed=0
    for entry in entries {
      guard !entry.name.contains("/"), !["",".",".."].contains(entry.name) else {failed+=1;continue}
      let remote=TransferPaths.quote(joinRemote(path,entry.name))
      let command=entry.isDirectory ? "rm -r " : "rm "
      let result=try? await adb.shell(command+remote+" && echo OK",serial:device.id)
      if result?.trimmingCharacters(in:.whitespacesAndNewlines) != "OK" {failed+=1}
    }
    await invalidate(path)
    if currentPath==path {
      await load()
      if failed>0 {lastError="有 \(failed) 项未能删除，请检查手机连接和文件权限。"}
    }
  }

  // MARK: cancel

  func cancelTransfer() {
    guard transfer != nil else {return}
    transfer?.cancelled=true
    transferWorker?.cancel()
    if let conn=transferConnection {Task {await conn.close()}}
  }

  // MARK: install (APK / XAPK)

  /// Installs an APK (or XAPK split bundle) onto the connected device via
  /// `adb install`. UI state transitions through `installState`; the toast
  /// auto-dismisses ~3s after a terminal state.
  func installAPK(_ localURL: URL) async {
    let filename = localURL.lastPathComponent
    installState = InstallState(filename: filename, phase: .installing)

    let adbBinary = Bundle.main.url(forResource: "adb", withExtension: nil)
      ?? URL(fileURLWithPath: "/usr/local/bin/adb")
    let installer = ADBInstaller(adbBinary: adbBinary)

    do {
      let pkg = try await installer.install(localURL: localURL, serial: device.id, replace: true)
      installState = InstallState(filename: filename, phase: .succeeded(packageName: pkg))
    } catch let err as ADBInstaller.InstallError {
      installState = InstallState(filename: filename, phase: .failed(message: humanInstallError(err)))
    } catch {
      installState = InstallState(filename: filename, phase: .failed(message: "\(error)"))
    }

    // Snapshot identity so a follow-up install doesn't accidentally clear a fresher toast.
    let snapshot = installState
    Task { [weak self] in
      try? await Task.sleep(nanoseconds: 3_000_000_000)
      guard let self else { return }
      if self.installState == snapshot {
        self.installState = nil
      }
    }
  }

  private func humanInstallError(_ err: ADBInstaller.InstallError) -> String {
    switch err {
    case .adbMissing:                 return "Bundled adb binary missing"
    case .unsupportedFileType(let s): return "Unsupported file type: .\(s)"
    case .alreadyInstalled:           return "App already installed"
    case .versionDowngrade:           return "Newer version already on device"
    case .incompatible(let code):     return "Install rejected: \(code)"
    case .adbStderr(let s):           return s.isEmpty ? "adb error" : s
    }
  }
}
