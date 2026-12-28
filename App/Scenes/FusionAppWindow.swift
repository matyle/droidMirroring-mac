import AppKit
import ADBKit
import SwiftUI
import CoreVideo
import CoreMedia
import FusionEngine
import MirrorEngine
import ScrcpyClient
import SharedModels

/// How a desktop-mode window forwards the Mac mouse. Read when the window attaches to its session.
enum DesktopMouseInput: String {
  case touch
  case uhid

  static let defaultsKey = "desktop.mouseInput"
  /// Touch by default: scrcpy-server ties a UHID device to its virtual display only on
  /// Android 15+, so on older phones the HID pointer lands on the phone's main screen.
  static let fallback = DesktopMouseInput.touch

  static var current: DesktopMouseInput {
    UserDefaults.standard.string(forKey: defaultsKey).flatMap(DesktopMouseInput.init) ?? fallback
  }
}

/// One macOS window per Android freeform app. Borderless-ish look (transparent
/// titlebar, hidden title text); the toolbar exposes only window-scoped actions
/// (Pin, Screenshot, Record) — Back/Home/Recents belong to the device, not to
/// a single app's projected window.
@MainActor
final class FusionAppWindowController: NSWindowController, NSToolbarDelegate, NSWindowDelegate {
  let renderer: MetalFrameRenderer
  let eventView: MirrorEventView
  let recorder = ScreenRecorder()
  let appLabel: String

  private(set) var fusion: FusionSession?
  var deviceSerial: String?
  private let adb = ADBClient()
  private var hasSetInitialFrame = false
  private var currentDeviceSize: CGSize = .zero
  private var isPinned = false
  private var isRecording = false
  private let statusModel = FusionStatusModel()
  /// Runs once from `windowWillClose`, for both user and programmatic closes.
  var onClose: (() -> Void)?
  /// Single ordered path to the control socket; HID button reports must not overtake each other.
  private var controlQueue: AsyncStream<ControlMessage>.Continuation?
  private var controlPump: Task<Void, Never>?
  private var flexResizeWorkItem: DispatchWorkItem?
  private var didClose = false
  private var appLauncherPopover: NSPopover?
  private var cachedApps: [InstalledApp] = []

  init(appLabel: String) throws {
    let renderer = try MetalFrameRenderer()
    self.renderer = renderer
    let eventView = MirrorEventView(layer: renderer.layer)
    self.eventView = eventView
    self.appLabel = appLabel

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1600, height: 900),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.title = appLabel
    // Keep the normal opaque titlebar/toolbar — transparent titlebar leaves the
    // toolbar buttons floating over the Android desktop content; on a white
    // background (e.g. Samsung home) the SF Symbols become invisible.
    window.toolbarStyle = .unified

    // Composite the Metal mirror + a status footer in one vertical stack so the
    // window has a visible bottom edge against white Android wallpapers and
    // surfaces device/connection info at a glance.
    let host = FusionWindowContent(
      mirror: eventView,
      status: statusModel
    )
    window.contentView = NSHostingView(rootView: host)

    window.center()
    super.init(window: window)
    window.delegate = self

    let toolbar = NSToolbar(identifier: "com.droidmirroring.app.fusion.toolbar")
    toolbar.delegate = self
    toolbar.displayMode = .iconOnly
    toolbar.allowsUserCustomization = false
    window.toolbar = toolbar

    renderer.onDimensionsChanged = { [weak self] size in
      Task { @MainActor in self?.applyDimensions(size) }
    }
    renderer.onFrame = { [weak self] buffer, pts in
      self?.recorder.append(pixelBuffer: buffer, pts: pts)
    }

    eventView.onDragHoverChanged = { [weak self] hovering in
      self?.statusModel.isDropHovered = hovering
    }
    eventView.onDropFiles = { [weak self] urls in
      self?.handleDroppedFiles(urls)
    }
  }

  private func handleDroppedFiles(_ urls: [URL]) {
    guard let serial = deviceSerial else { return }
    Task {
      for url in urls {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        if ext == "apk" || ext == "xapk" {
          statusModel.transferStatus = String(localized: "Installing \(name)…")
          do {
            guard let adbBin = try ResourceLocator.scrcpyResources().adbBinary else {
              throw DroidMirroringError.adbProtocol("adb binary missing")
            }
            let installer = ADBInstaller(adbBinary: adbBin)
            let pkg = try await installer.install(localURL: url, serial: serial)
            statusModel.transferStatus = String(localized: "Installed \(pkg ?? name)")
          } catch {
            statusModel.transferStatus = String(localized: "Install failed: \(name)")
          }
        } else {
          statusModel.transferStatus = String(localized: "Sending \(name)…")
          do {
            let conn = try await adb.openSyncTransport(serial: serial)
            let sync = SyncSession(connection: conn)
            let remote = "/sdcard/Download/\(name)"
            try await sync.send(url, to: remote)
            try? await sync.quit()
            let escaped = remote.replacingOccurrences(of: "'", with: "'\\''")
            _ = try? await adb.shell("am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d 'file://\(escaped)'", serial: serial)
            statusModel.transferStatus = String(localized: "Sent \(name) → Downloads")
          } catch {
            statusModel.transferStatus = String(localized: "Send failed: \(name)")
          }
        }
      }
      try? await Task.sleep(nanoseconds: 2_500_000_000)
      statusModel.transferStatus = nil
    }
  }

  required init?(coder: NSCoder) { fatalError() }

  func windowWillClose(_ notification: Notification) {
    didClose = true
    appLauncherPopover?.close()
    appLauncherPopover = nil
    onClose?()
    onClose = nil
    eventView.uhidMouse?.destroy()
    eventView.uhidMouse = nil
    eventView.uhidKeyboard?.destroy()
    eventView.uhidKeyboard = nil
    controlQueue?.finish()
    controlQueue = nil
    let pump = controlPump
    let recorder = self.recorder
    let session = self.fusion?.mirrorSession
    Task {
      if recorder.isRecording {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
          recorder.stop { _ in cont.resume() }
        }
      }
      await pump?.value
      await session?.stop()
    }
  }

  func windowDidResignKey(_ notification: Notification) {
    eventView.releaseMouseCapture()
  }

  func windowDidResize(_ notification: Notification) {
    guard hasSetInitialFrame, window?.inLiveResize == false else { return }
    scheduleFlexResize()
  }

  func windowDidEndLiveResize(_ notification: Notification) {
    guard hasSetInitialFrame else { return }
    scheduleFlexResize(delay: 0.05)
  }

  private func scheduleFlexResize(delay: TimeInterval = 0.25) {
    flexResizeWorkItem?.cancel()
    let item = DispatchWorkItem { [weak self] in
      self?.requestFlexDisplayResize()
    }
    flexResizeWorkItem = item
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
  }

  private func requestFlexDisplayResize() {
    guard let window, let queue = controlQueue else { return }
    let scale = window.backingScaleFactor
    let rawW = Int((eventView.bounds.width * scale).rounded())
    let rawH = Int((eventView.bounds.height * scale).rounded())
    let targetW = max(320, min(4096, (rawW / 8) * 8))
    let targetH = max(240, min(4096, (rawH / 8) * 8))
    guard abs(targetW - Int(currentDeviceSize.width)) >= 16
       || abs(targetH - Int(currentDeviceSize.height)) >= 16 else { return }
    queue.yield(.resizeDisplay(width: UInt16(targetW), height: UInt16(targetH)))
  }

  func attach(_ session: FusionSession) async {
    self.fusion = session
    guard let writer = await session.mirrorSession.control else { return }
    let initialSize = CGSize(
      width: Int(await session.mirrorSession.dimensions.width),
      height: Int(await session.mirrorSession.dimensions.height)
    )
    let deviceName = await session.mirrorSession.deviceName
    let displayId = session.virtualDisplayId
    let attached = await MainActor.run { () -> Bool in
      // The user can close the window while the launch is still running.
      guard !self.didClose else { return false }
      let (stream, queue) = AsyncStream<ControlMessage>.makeStream()
      self.controlQueue = queue
      self.controlPump = Task {
        for await msg in stream { try? await writer.send(msg) }
      }
      self.eventView.controlSink = { msg in queue.yield(msg) }
      if DesktopMouseInput.current == .uhid {
        let mouse = UHIDMouseManager { msg in queue.yield(msg) }
        mouse.create()
        self.eventView.uhidMouse = mouse
        self.eventView.onMouseCaptureChanged = { [weak self] captured in
          self?.statusModel.mouseHint = Self.mouseHint(captured: captured)
        }
        self.statusModel.mouseHint = Self.mouseHint(captured: false)
      }
      self.statusModel.deviceName = deviceName
      self.statusModel.displayId = displayId
      self.statusModel.resolution = "\(Int(initialSize.width))×\(Int(initialSize.height))"
      self.applyDimensions(initialSize)
      self.window?.toolbar?.validateVisibleItems()
      return true
    }
    if !attached {
      await session.mirrorSession.stop()
      return
    }

    // A virtual hardware keyboard, as in phone mode: remote-desktop clients such as UU
    // Remote read real key presses and ignore text pasted in through the clipboard.
    // Created after the control channel settles, matching the phone mirror window.
    try? await Task.sleep(nanoseconds: 300_000_000)
    await MainActor.run {
      guard !self.didClose, let queue = self.controlQueue else { return }
      let keyboard = UHIDKeyboardManager { queue.yield($0) }
      self.eventView.uhidKeyboard = keyboard
      keyboard.create()
    }
  }

  private static func mouseHint(captured: Bool) -> String {
    captured ? String(localized: "Mouse captured · press left ⌘ or ⌥ to release")
             : String(localized: "Click inside to control with the mouse")
  }

  // MARK: NSToolbarDelegate

  private enum ToolbarID {
    static let apps       = NSToolbarItem.Identifier("droidmirroring.fusion.apps")
    static let screenshot = NSToolbarItem.Identifier("droidmirroring.fusion.screenshot")
    static let record     = NSToolbarItem.Identifier("droidmirroring.fusion.record")
    static let pin        = NSToolbarItem.Identifier("droidmirroring.fusion.pin")
    static let more       = NSToolbarItem.Identifier("droidmirroring.fusion.more")
  }

  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    [.flexibleSpace, ToolbarID.apps, ToolbarID.screenshot, ToolbarID.record, ToolbarID.pin, ToolbarID.more, .flexibleSpace]
  }

  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    toolbarDefaultItemIdentifiers(toolbar) + [.space]
  }

  func toolbar(_ toolbar: NSToolbar,
               itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
               willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
    switch itemIdentifier {
    case ToolbarID.apps:       return makeItem(itemIdentifier, label: String(localized: "Apps"), symbol: "square.grid.2x2", action: #selector(toggleAppLauncher))
    case ToolbarID.screenshot: return makeItem(itemIdentifier, label: "Screenshot", symbol: "camera", action: #selector(takeScreenshot))
    case ToolbarID.record:     return makeItem(itemIdentifier, label: "Record", symbol: "record.circle", action: #selector(toggleRecord))
    case ToolbarID.pin:        return makeItem(itemIdentifier, label: "Pin", symbol: "pin", action: #selector(togglePin))
    case ToolbarID.more:       return makeMoreItem(itemIdentifier)
    default: return nil
    }
  }

  private func makeItem(_ id: NSToolbarItem.Identifier, label: String, symbol: String, action: Selector) -> NSToolbarItem {
    let item = NSToolbarItem(itemIdentifier: id)
    item.label = label
    item.paletteLabel = label
    item.toolTip = label
    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
    item.target = self
    item.action = action
    item.isBordered = true
    return item
  }

  private func makeMoreItem(_ id: NSToolbarItem.Identifier) -> NSMenuToolbarItem {
    let label = String(localized: "More")
    let item = NSMenuToolbarItem(itemIdentifier: id)
    item.label = label
    item.paletteLabel = label
    item.toolTip = label
    item.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: label)
    item.showsIndicator = false
    let menu = NSMenu()
    menu.delegate = self
    item.menu = menu
    return item
  }

  // MARK: toolbar actions

  @objc private func openAppSettings() {
    NSApp.activate(ignoringOtherApps: true)
    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
  }

  @objc private func exitDesktopMode() {
    window?.performClose(nil)
  }

  @objc private func toggleAppLauncher() {
    if let popover = appLauncherPopover, popover.isShown {
      popover.performClose(nil)
      return
    }
    guard let serial = deviceSerial, let displayId = fusion?.virtualDisplayId else { return }

    let popover = NSPopover()
    popover.behavior = .transient
    popover.contentSize = NSSize(width: 340, height: 420)
    let launcherView = DesktopAppLauncherView(
      serial: serial,
      initialApps: cachedApps,
      onAppsLoaded: { [weak self] apps in
        self?.cachedApps = apps
      },
      onLaunch: { [weak self] app in
        popover.performClose(nil)
        self?.launchAppInDesktop(app, serial: serial, displayId: displayId)
      }
    )
    popover.contentViewController = NSHostingController(rootView: launcherView)
    self.appLauncherPopover = popover

    let anchorRect = NSRect(
      x: eventView.bounds.midX,
      y: max(0, eventView.bounds.maxY - 6),
      width: 1,
      height: 1
    )
    popover.show(relativeTo: anchorRect, of: eventView, preferredEdge: .minY)
  }

  private func launchAppInDesktop(_ app: InstalledApp, serial: String, displayId: Int) {
    Task {
      statusModel.transferStatus = String(localized: "Launching \(app.label)…")
      do {
        try await SessionCoordinator.shared.launchAppOnVirtualDisplay(
          serial: serial,
          packageName: app.packageName,
          displayId: displayId
        )
        statusModel.transferStatus = String(localized: "Launched \(app.label)")
      } catch {
        statusModel.transferStatus = String(localized: "Launch failed: \(app.label)")
      }
      try? await Task.sleep(nanoseconds: 2_000_000_000)
      statusModel.transferStatus = nil
    }
  }

  @objc private func takeScreenshot() {
    guard let buffer = renderer.lastPixelBuffer else { return }
    let dir = pictureRoot()
    let stamp = ISO8601DateFormatter().string(from: Date())
      .replacingOccurrences(of: ":", with: "-")
    let url = dir.appendingPathComponent("Screenshot-\(stamp).png")
    do {
      try Screenshotter.savePNG(pixelBuffer: buffer, to: url)
      NSWorkspace.shared.activateFileViewerSelecting([url])
    } catch {
      showAlert(error)
    }
  }

  @objc private func toggleRecord() {
    if recorder.isRecording {
      recorder.stop { [weak self] url in
        Task { @MainActor in
          self?.isRecording = false
          self?.window?.toolbar?.validateVisibleItems()
          if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
      }
    } else {
      guard currentDeviceSize.width > 0 else { return }
      let dir = movieRoot()
      let stamp = ISO8601DateFormatter().string(from: Date())
        .replacingOccurrences(of: ":", with: "-")
      let url = dir.appendingPathComponent("Recording-\(stamp).mp4")
      do {
        try recorder.start(outputURL: url, size: currentDeviceSize)
        isRecording = true
        window?.toolbar?.validateVisibleItems()
      } catch {
        showAlert(error)
      }
    }
  }

  @objc private func togglePin() {
    isPinned.toggle()
    window?.level = isPinned ? .floating : .normal
    window?.toolbar?.validateVisibleItems()
  }

  // MARK: window adapt

  private func applyDimensions(_ size: CGSize) {
    guard size.width > 0, size.height > 0 else { return }
    currentDeviceSize = size
    eventView.deviceDimensions = size
    statusModel.resolution = "\(Int(size.width))×\(Int(size.height))"
    guard let window = self.window else { return }
    // The footer is ~26pt tall, so the *content* aspect = mirror aspect, plus a
    // fixed bottom strip. We don't lock contentAspectRatio here because that
    // would force the whole stack to mirror-only aspect; let the user resize
    // freely and the footer stays at its natural height.

    if !hasSetInitialFrame {
      hasSetInitialFrame = true
      setInitialFrame(deviceSize: size, window: window)
    }
  }

  private func setInitialFrame(deviceSize: CGSize, window: NSWindow) {
    let screenVisible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
    // Content = mirror + status footer; the mirror part must keep the device's aspect.
    let footerHeight = max(0, (window.contentView?.bounds.height ?? 0) - eventView.bounds.height)
    func windowFrame(mirror size: CGSize) -> NSRect {
      window.frameRect(forContentRect: NSRect(origin: .zero, size: CGSize(width: size.width, height: size.height + footerHeight)))
    }
    // One device pixel per screen pixel when it fits: any scaling softens UI text.
    let pixelExact = CGSize(width: deviceSize.width / window.backingScaleFactor,
                            height: deviceSize.height / window.backingScaleFactor)
    var frame = windowFrame(mirror: pixelExact)
    if frame.width > screenVisible.width || frame.height > screenVisible.height {
      // Scale device's long edge to ~85% of the screen's long edge — gives a
      // generous, almost-fullscreen window without bumping into the menu bar.
      let isLandscape = deviceSize.width >= deviceSize.height
      let screenLong = max(screenVisible.width, screenVisible.height)
      let targetLong = screenLong * 0.85
      let deviceLong = isLandscape ? deviceSize.width : deviceSize.height
      let scale = targetLong / deviceLong
      frame = windowFrame(mirror: CGSize(width: deviceSize.width * scale, height: deviceSize.height * scale))
    }
    var positioned = frame
    positioned.origin = CGPoint(
      x: screenVisible.midX - frame.width / 2,
      y: screenVisible.midY - frame.height / 2
    )
    window.setFrame(positioned, display: true)
  }

  // MARK: helpers

  private func pictureRoot() -> URL {
    let base = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
    let dir = base.appendingPathComponent("DroidMirroring").appendingPathComponent(appLabel)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func movieRoot() -> URL {
    let base = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies")
    let dir = base.appendingPathComponent("DroidMirroring").appendingPathComponent(appLabel)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func showAlert(_ error: Error) {
    let alert = NSAlert(error: error)
    if let window { alert.beginSheetModal(for: window) }
    else { alert.runModal() }
  }
}

// MARK: SwiftUI content + status model

@MainActor
final class FusionStatusModel: ObservableObject {
  @Published var deviceName: String = ""
  @Published var displayId: Int = -1
  @Published var resolution: String = ""
  /// Set only in UHID mouse mode.
  @Published var mouseHint: String?
  @Published var isDropHovered: Bool = false
  @Published var transferStatus: String?
}

/// Vertical stack: Metal mirror view on top, a thin status footer at the bottom.
/// The footer pins the visible bottom edge of the window so it doesn't get lost
/// against a light-themed Android desktop.
private struct FusionWindowContent: View {
  let mirror: NSView
  @ObservedObject var status: FusionStatusModel

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        MirrorViewHost(view: mirror)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        if status.isDropHovered {
          RoundedRectangle(cornerRadius: 8)
            .strokeBorder(Color.accentColor, lineWidth: 3)
            .background(Color.accentColor.opacity(0.10))
            .allowsHitTesting(false)
        }
      }
      Divider()
      HStack(spacing: 8) {
        Image(systemName: "display").foregroundStyle(.tint)
        Text(status.deviceName.isEmpty ? "Android" : status.deviceName)
          .font(.caption.weight(.medium))
        Text("·").foregroundStyle(.tertiary)
        Text(status.resolution).font(.caption.monospacedDigit())
          .foregroundStyle(.secondary)
        if status.displayId >= 0 {
          Text("·").foregroundStyle(.tertiary)
          Text("display #\(status.displayId)").font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        Spacer()
        if let transfer = status.transferStatus {
          Label(transfer, systemImage: "arrow.up.doc")
            .font(.caption)
            .foregroundStyle(.tint)
        } else if let hint = status.mouseHint {
          Label(hint, systemImage: "computermouse")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .background(.background.secondary)
    }
  }
}

private struct MirrorViewHost: NSViewRepresentable {
  let view: NSView
  func makeNSView(context: Context) -> NSView { view }
  func updateNSView(_ nsView: NSView, context: Context) {}
}

extension FusionAppWindowController: NSMenuDelegate {
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    let launchItem = menuItem(String(localized: "Launch App…"), #selector(toggleAppLauncher))
    launchItem.isEnabled = fusion != nil
    menu.addItem(launchItem)
    menu.addItem(.separator())
    menu.addItem(menuItem(String(localized: "Screenshot"), #selector(takeScreenshot)))
    menu.addItem(menuItem(isRecording ? String(localized: "Stop Recording")
                                      : String(localized: "Start Recording"), #selector(toggleRecord)))
    menu.addItem(menuItem(isPinned ? String(localized: "Unpin Window")
                                   : String(localized: "Pin Window"), #selector(togglePin)))
    menu.addItem(.separator())
    menu.addItem(menuItem(String(localized: "Settings…"), #selector(openAppSettings)))
    menu.addItem(.separator())
    menu.addItem(menuItem(String(localized: "Exit Desktop Mode"), #selector(exitDesktopMode)))
  }

  private func menuItem(_ title: String, _ action: Selector) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    return item
  }
}

extension FusionAppWindowController: NSToolbarItemValidation {
  func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
    if item.itemIdentifier.rawValue == "droidmirroring.fusion.apps" {
      return fusion != nil
    }
    if item.itemIdentifier.rawValue == "droidmirroring.fusion.record" {
      item.image = NSImage(
        systemSymbolName: isRecording ? "stop.circle.fill" : "record.circle",
        accessibilityDescription: isRecording ? "Stop Recording" : "Record"
      )
    }
    if item.itemIdentifier.rawValue == "droidmirroring.fusion.pin" {
      item.image = NSImage(
        systemSymbolName: isPinned ? "pin.fill" : "pin",
        accessibilityDescription: isPinned ? "Unpin Window" : "Pin Window"
      )
    }
    return true
  }
}

/// Built-in app launcher popover for Desktop Mode so ROMs without a native
/// secondary-display launcher (e.g. ColorOS / realme UI) can launch any app
/// directly onto the virtual display.
private struct DesktopAppLauncherView: View {
  let serial: String
  let onAppsLoaded: ([InstalledApp]) -> Void
  let onLaunch: (InstalledApp) -> Void

  @State private var apps: [InstalledApp]
  @State private var loading: Bool
  @State private var error: String?
  @State private var search = ""

  init(
    serial: String,
    initialApps: [InstalledApp],
    onAppsLoaded: @escaping ([InstalledApp]) -> Void,
    onLaunch: @escaping (InstalledApp) -> Void
  ) {
    self.serial = serial
    self.onAppsLoaded = onAppsLoaded
    self.onLaunch = onLaunch
    _apps = State(initialValue: initialApps)
    _loading = State(initialValue: initialApps.isEmpty)
  }

  private var filtered: [InstalledApp] {
    guard !search.isEmpty else { return apps }
    let needle = search.lowercased()
    return apps.filter {
      $0.label.lowercased().contains(needle) || $0.packageName.lowercased().contains(needle)
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Text(String(localized: "Apps"))
          .font(.headline)
        Spacer()
        Button {
          Task { await reload() }
        } label: {
          Image(systemName: "arrow.clockwise")
        }
        .buttonStyle(.borderless)
        .disabled(loading)
        .help(String(localized: "Refresh app list"))
      }
      .padding(.horizontal, 12)
      .padding(.top, 10)
      .padding(.bottom, 8)

      TextField(String(localized: "Search apps…"), text: $search)
        .textFieldStyle(.roundedBorder)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)

      Divider()

      if loading {
        Spacer()
        ProgressView(String(localized: "Loading apps…"))
          .controlSize(.small)
        Spacer()
      } else if let error {
        Spacer()
        VStack(spacing: 6) {
          Image(systemName: "exclamationmark.triangle")
            .foregroundStyle(.secondary)
          Text(String(localized: "Could not load apps"))
            .font(.subheadline.weight(.medium))
          Text(error)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
          Button(String(localized: "Retry")) {
            Task { await reload() }
          }
          .padding(.top, 4)
        }
        Spacer()
      } else if filtered.isEmpty {
        Spacer()
        Text(String(localized: "No matching apps"))
          .font(.caption)
          .foregroundStyle(.secondary)
        Spacer()
      } else {
        List(filtered) { app in
          Button {
            onLaunch(app)
          } label: {
            HStack(spacing: 8) {
              Image(systemName: "app.fill")
                .foregroundStyle(.secondary)
              VStack(alignment: .leading, spacing: 1) {
                Text(app.label)
                  .font(.body)
                  .lineLimit(1)
                Text(app.packageName)
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
              Spacer()
              Image(systemName: "arrow.up.right.square")
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
        .listStyle(.inset)
      }
    }
    .frame(width: 340, height: 420)
    .task {
      if apps.isEmpty {
        await reload()
      }
    }
  }

  private func reload() async {
    loading = true
    error = nil
    do {
      let catalog = SessionCoordinator.shared.appCatalog()
      let loaded = try await catalog.listLaunchable(serial: serial)
      apps = loaded
      onAppsLoaded(loaded)
    } catch {
      self.error = error.localizedDescription
    }
    loading = false
  }
}
