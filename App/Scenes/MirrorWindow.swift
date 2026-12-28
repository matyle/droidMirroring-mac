import AppKit
import ADBKit
import CoreVideo
import CoreMedia
import MirrorEngine
import ScrcpyClient
import SharedModels
import SwiftUI
import os

private let log = Logger(subsystem: "com.droidmirroring.app", category: "mirror-window")

/// Free-standing mirror window. One per device.
@MainActor
final class MirrorWindowController: NSWindowController {
  let renderer: MetalFrameRenderer
  let session: MirrorSession
  let eventView: MirrorEventView
  let recorder = ScreenRecorder()
  private var overlayBar: MirrorOverlayBar?

  private var currentDeviceSize: CGSize = .zero
  private var hasSetInitialFrame = false
  private var isPinned = false
  private var isRecording = false
  private var isClipboardSyncing = true     // default ON, AndroMeld-style
  private var isScreenOff = false
  private var panelRequest:Task<Void,Never>?
  private var didBindPanel = false
  /// "mac" | "phone" | "none" — persisted in UserDefaults
  private var audioOutput: String {
    get { UserDefaults.standard.string(forKey: "mirror.audioOutput") ?? "mac" }
    set { UserDefaults.standard.set(newValue, forKey: "mirror.audioOutput") }
  }
  private var clipboardBridge: ClipboardBridge?
  private var notificationBridge: NotificationBridge?
  private let deviceDisplayName: String

  // Screen-state poller — keeps `isScreenOff` in sync with the phone's real
  // display state so the UI doesn't drift after the user manually unlocks.
  private let adb = ADBClient()
  private var screenStatePoller: Timer?

  /// Phone is asleep (not just its panel powered off): touches and keys are dropped
  /// until it wakes, and the mirror shows black.
  private var isDeviceAsleep = false
  private var lastWakeRequest = Date.distantPast
  /// Device media volume saved before we muted it — restored when switching
  /// back to "phone" mode so we don't leave the phone permanently silent.
  private var savedDeviceVolume: Int?

  var onWindowClose:(()->Void)?
  private var shutdown:Task<Void,Never>?
  private var closeObserver:NSObjectProtocol?
  private let appPicker=PhoneAppPicker()
  private var findField:Task<Void,Never>?
  private var uhidKeyboard: UHIDKeyboardManager?
  private var dropHighlightView: NSView?
  private var toastPill: NSVisualEffectView?
  private var toastLabel: NSTextField?
  private var toastHideWorkItem: DispatchWorkItem?
  /// One ordered path to the control socket: a Task per message could deliver a key-up
  /// before its key-down, or a paste shortcut before the clipboard text it pastes.
  private var controlQueue: AsyncStream<ControlMessage>.Continuation?
  private static let bezelInset: CGFloat = 8
  private static let bezelCornerRadius: CGFloat = 34
  private static let innerCornerRadius: CGFloat = 26
  /// Empty strip above the phone bezel — gives traffic lights and the overlay
  /// HUD their own real estate so they don't crowd the Android status bar.
  private static let chromeStrip: CGFloat = 32

  /// Set by SessionCoordinator after the controller is created.
  var phoneID: String?
  var deviceSerial: String? { didSet {overlayBar?.setSerial(deviceSerial)} }
  /// True while the session is being torn down and relaunched (audio mode
  /// change). Prevents `bindControl()` from re-applying audio / auto-screen-off
  /// on the fresh session so the window keeps its current state.
  var isRestarting = false

  init(deviceName: String) throws {
    let renderer = try MetalFrameRenderer()
    self.renderer = renderer
    self.eventView = MirrorEventView(layer: renderer.layer)
    self.session = MirrorSession { pixelBuffer, pts in
      renderer.renderLatest(pixelBuffer: pixelBuffer)
    }
    renderer.meter = session.meter
    self.deviceDisplayName = deviceName.isEmpty ? "Mirror" : deviceName

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 360, height: 720),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    // iPhone-Mirroring look: clear background, transparent titlebar with no
    // title text, soft drop shadow follows the rounded phone-bezel content.
    window.title = ""
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.titlebarSeparatorStyle = .none
    window.isMovableByWindowBackground = true
    window.backgroundColor = .clear
    window.isOpaque = false
    window.hasShadow = true
    window.toolbarStyle = .unified
    window.contentAspectRatio = NSSize(width: 9, height: 16)

    // Wrap the Metal eventView in a rounded black phone-shell view.
    // Putting the inner-rounded mask on a *parent* NSView (instead of the
    // Metal layer itself) gives a clean clip — CAMetalLayer's own
    // cornerRadius/masksToBounds is flaky during resize animations.
    let screenClip = NSView()
    screenClip.wantsLayer = true
    screenClip.layer?.cornerRadius = Self.innerCornerRadius
    screenClip.layer?.cornerCurve = .continuous
    screenClip.layer?.masksToBounds = true
    screenClip.layer?.backgroundColor = NSColor.black.cgColor
    screenClip.addSubview(eventView)
    eventView.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      eventView.leadingAnchor.constraint(equalTo: screenClip.leadingAnchor),
      eventView.trailingAnchor.constraint(equalTo: screenClip.trailingAnchor),
      eventView.topAnchor.constraint(equalTo: screenClip.topAnchor),
      eventView.bottomAnchor.constraint(equalTo: screenClip.bottomAnchor),
    ])
    let bezel = PhoneBezelView(
      content: screenClip,
      inset: Self.bezelInset,
      cornerRadius: Self.bezelCornerRadius
    )

    // Container that hosts both the phone bezel and the chrome strip above it.
    // Window background stays clear, so only the bezel (and overlay) cast a
    // shadow — the chrome strip is invisible until the HUD bar fades in.
    let container = NSView()
    container.wantsLayer = true
    container.layer?.backgroundColor = NSColor.clear.cgColor
    container.addSubview(bezel)
    bezel.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      bezel.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      bezel.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      bezel.bottomAnchor.constraint(equalTo: container.bottomAnchor),
      bezel.topAnchor.constraint(equalTo: container.topAnchor, constant: Self.chromeStrip),
    ])

    window.contentView = container
    window.center()
    super.init(window: window)

    window.contentMinSize=CGSize(width:320,height:240)
    closeObserver=NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:window,queue:.main) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.saveWindowFrame()
        self?.onWindowClose?()
        self?.beginShutdown()
      }
    }

    // Custom HUD-style overlay bar in the chrome strip above the bezel.
    // Floats next to (not over) the device content.
    let overlay = MirrorOverlayBar(
      onMore: { [weak self] anchor in self?.showMoreMenu(anchor: anchor) }
    )
    self.overlayBar = overlay
    container.addSubview(overlay)
    overlay.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      overlay.trailingAnchor.constraint(equalTo: container.trailingAnchor,constant:-5),
      overlay.topAnchor.constraint(equalTo: container.topAnchor, constant: 2),
    ])

    renderer.onDimensionsChanged = { [weak self] size in
      Task { @MainActor in self?.applyDimensions(size) }
    }
    renderer.onFrame = { [weak self] buffer, pts in
      // Off the main thread — append synchronously into the recorder.
      self?.recorder.append(pixelBuffer: buffer, pts: pts)
    }

    // Translucent drop-zone highlight border over the phone screen.
    let dropOverlay = NSView()
    dropOverlay.wantsLayer = true
    dropOverlay.layer?.borderWidth = 3
    dropOverlay.layer?.borderColor = NSColor.controlAccentColor.cgColor
    dropOverlay.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
    dropOverlay.layer?.cornerRadius = Self.innerCornerRadius
    dropOverlay.isHidden = true
    screenClip.addSubview(dropOverlay)
    dropOverlay.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      dropOverlay.leadingAnchor.constraint(equalTo: screenClip.leadingAnchor),
      dropOverlay.trailingAnchor.constraint(equalTo: screenClip.trailingAnchor),
      dropOverlay.topAnchor.constraint(equalTo: screenClip.topAnchor),
      dropOverlay.bottomAnchor.constraint(equalTo: screenClip.bottomAnchor),
    ])
    self.dropHighlightView = dropOverlay

    // Floating status toast pill (used for drag-and-drop progress & reconnects).
    let pill = NSVisualEffectView()
    pill.material = .hudWindow
    pill.blendingMode = .withinWindow
    pill.state = .active
    pill.wantsLayer = true
    pill.layer?.cornerRadius = 14
    pill.layer?.masksToBounds = true
    pill.alphaValue = 0
    pill.isHidden = true
    let label = NSTextField(labelWithString: "")
    label.font = .systemFont(ofSize: 12, weight: .medium)
    label.textColor = .labelColor
    label.lineBreakMode = .byTruncatingMiddle
    label.alignment = .center
    pill.addSubview(label)
    label.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 12),
      label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -12),
      label.topAnchor.constraint(equalTo: pill.topAnchor, constant: 6),
      label.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -6),
    ])
    screenClip.addSubview(pill)
    pill.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      pill.centerXAnchor.constraint(equalTo: screenClip.centerXAnchor),
      pill.bottomAnchor.constraint(equalTo: screenClip.bottomAnchor, constant: -16),
      pill.widthAnchor.constraint(lessThanOrEqualTo: screenClip.widthAnchor, constant: -28),
    ])
    self.toastPill = pill
    self.toastLabel = label

    let hintView = SwipeFeedback()
    screenClip.addSubview(hintView)
    hintView.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      hintView.centerXAnchor.constraint(equalTo:screenClip.centerXAnchor),
      hintView.bottomAnchor.constraint(equalTo:screenClip.bottomAnchor,constant:-22),
      hintView.widthAnchor.constraint(equalToConstant:186),
      hintView.heightAnchor.constraint(equalToConstant:36)
    ])
    eventView.onSwipeHint = { [weak hintView] hint in hintView?.show(hint) }
    eventView.onThreeFinger = { [weak self] in self?.navigate($0) }
    eventView.onDirectInput = { [weak self] in self?.resetNavigation() }
    eventView.onInterruptSearch={ [weak self] in self?.findField?.cancel() }
    eventView.onDragHoverChanged = { [weak self] hovering in
      self?.dropHighlightView?.isHidden = !hovering
      if hovering {
        self?.showToast(String(localized: "Drop to send to Downloads or install APK"), autoHide: false)
      } else {
        self?.hideToast()
      }
    }
    eventView.onDropFiles = { [weak self] urls in
      self?.handleDroppedFiles(urls)
    }
    session.onUnexpectedDisconnect = { [weak self] reason in
      Task { @MainActor [weak self] in
        guard let self, let serial = self.deviceSerial else { return }
        await SessionCoordinator.shared.reconnectMirror(for: serial, reason: reason)
      }
    }

    session.onAudioDisabled = { [weak self] options, error in
      Task { @MainActor [weak self] in
        guard let self else { return }
        await SessionCoordinator.shared.audioDisabled(in: self, options: options, error: error)
      }
    }

    // The application-local ShortcutRouter handles all key equivalents.
    window.title="投屏 · "+deviceDisplayName
    window.setAccessibilityLabel("手机投屏 "+deviceDisplayName)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func close() {
    saveWindowFrame()
    beginShutdown()
    super.close()
  }

  func endSession() async {
    beginShutdown()
    await shutdown?.value
  }

  private func beginShutdown() {
    guard shutdown==nil else {return}
    if let closeObserver {NotificationCenter.default.removeObserver(closeObserver); self.closeObserver=nil}
    findField?.cancel()
    appPicker.close()
    eventView.cancelKeyboardScroll()
    morePopover?.performClose(nil)
    session.onUnexpectedDisconnect=nil
    session.onAudioDisabled=nil
    resetNavigation()
    uhidKeyboard?.destroy(); uhidKeyboard = nil
    controlQueue?.finish(); controlQueue = nil
    screenStatePoller?.invalidate()
    screenStatePoller = nil
    clipboardBridge?.stop()
    clipboardBridge = nil
    notificationBridge?.stop()
    notificationBridge = nil
    shutdown = Task {
      if recorder.isRecording {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
          recorder.stop { _ in cont.resume() }
        }
      }
      await restorePanelBeforeStop()
      // Restore device media volume if we muted it for "mac" audio mode.
      if let serial = deviceSerial, let vol = savedDeviceVolume {
        try? await adb.shell("media volume --stream 3 --set \(vol)", serial: serial)
        savedDeviceVolume = nil
      }
      await session.stop()
    }
  }

  // MARK: bind

  func bindControl() async {
    guard let writer = await session.control else { return }
    let reader = await session.deviceMessageReader
    let initialSize = CGSize(
      width: Int(await session.dimensions.width),
      height: Int(await session.dimensions.height)
    )

    // Apply user preferences from Settings → Mirror.
    let defaults = UserDefaults.standard
    let clipboardOn = defaults.object(forKey: "mirror.clipboardSync") as? Bool ?? true
    let (messages, queue) = AsyncStream.makeStream(of: ControlMessage.self)
    Task.detached(priority:.userInitiated) { for await msg in messages { try? await writer.send(msg) } }

    await MainActor.run {
      self.isClipboardSyncing = clipboardOn
      self.controlQueue?.finish()
      self.controlQueue = queue
      let serial = self.deviceSerial
      self.eventView.controlSink = { message in
        if let serial, message.type == .injectScrollEvent ||
           (message.type == .injectTouchEvent && message.payload.first != TouchAction.hoverMove.rawValue) {
          SyncTraffic.shared.noteInput(serial:serial)
        }
        queue.yield(message)
      }
      self.eventView.wakeIfAsleep = { [weak self] in self?.wakeIfAsleep() ?? false }
      if let reader {
        let bridge = ClipboardBridge(writer: writer, reader: reader)
        bridge.enabled = clipboardOn
        bridge.start()
        self.clipboardBridge = bridge
      }
      self.applyDimensions(initialSize)
      self.window?.toolbar?.validateVisibleItems()
    }

    // Apply the opt-in once per window, never on rotate, reconnect or polling.
    let initialBinding = !didBindPanel
    didBindPanel = true
    isScreenOff = false
    if initialBinding && defaults.bool(forKey:"mirror.autoScreenOff") {
      requestPanel(on:false)
    }

    // Start polling the device's real screen state so the UI stays in sync
    // even when the user unlocks the phone manually.
    startScreenStatePoller()

    // Apply the audio-output mode chosen in Settings.  When "mac" is active we
    // save the phone's current media volume and mute it so audio only plays
    // from the Mac (no double-sound).  Restored on disconnect / mode change.
    // Skipped on session restart — the mode was already applied before restart.
    if !isRestarting {
      await MainActor.run { self.applyAudioOutput(self.audioOutput) }
    }
    isRestarting = false

    if let serial = deviceSerial {
      await MainActor.run {
        self.notificationBridge?.stop()
        let nb = NotificationBridge(serial: serial, deviceName: self.deviceDisplayName)
        self.notificationBridge = nb
        nb.start()
      }
    }

    // UHID keyboard — create after control channel is fully settled
    try? await Task.sleep(nanoseconds: 300_000_000)
    await MainActor.run {
      guard !Task.isCancelled, self.shutdown == nil, self.controlQueue != nil else { return }
      let km = UHIDKeyboardManager { queue.yield($0) }
      self.uhidKeyboard = km
      self.eventView.uhidKeyboard = km
      km.create()
    }
  }

  // MARK: actions (wired from MirrorOverlayBar / window menu / keyboard)


  func performPhoneAction(_ action:PhoneAction) {
    guard let window,window.isKeyWindow,shutdown==nil,let serial=deviceSerial else {return}
    findField?.cancel()
    switch action {
    case .more:
      if let button=overlayBar?.moreButton {showMoreMenu(anchor:button)}
      return
    case .pin: togglePin();showToast(isPinned ? "投屏已置顶":"已取消置顶");return
    case .stats:
      if let device=SessionCoordinator.shared.connected.first(where:{$0.id==serial}) {PinnedStats.shared.toggle(device)}
      return
    case .refresh:
      if let device=SessionCoordinator.shared.connected.first(where:{$0.id==serial}) {
        Task {await SessionCoordinator.shared.refreshActiveDisplay(for:device)}
      }
      return
    case .wake:requestPanel(on:true);return
    case .sleepPanel:requestPanel(on:false);return
    case .record:
      let starting = !recorder.isRecording
      toggleRecord()
      if starting && recorder.isRecording {showToast("正在录屏")}
      return
    case .screenshot:takeScreenshot(reveal:false);return
    case .mirror,.dashboard,.album,.files,.shortcuts:return
    default:break
    }
    guard phoneReady else {showToast("投屏连接尚未就绪");return}
    SyncTraffic.shared.noteInput(serial:serial)
    if action != .findApp && wakeIfAsleep() {return}
    switch action {
    case .back:sendBack()
    case .home:navigate(.home)
    case .recents:navigate(.overview)
    case .down:navigate(.down)
    case .findApp:
      resetNavigation()
      appPicker.show(parent:window,serial:serial) { [weak self] package in
        guard let self,self.deviceSerial==serial,self.phoneReady,NSApp.isActive else {return}
        self.resetNavigation()
        self.controlQueue?.yield(.startApp(package))
      }
    case .quickSettings:openControlCenter()
    case .search:requestAppSearch()
    case .paste:
      let pb = NSPasteboard.general
      if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
        showToast("正在发送 \(urls.count) 个文件到手机…")
        handleDroppedFiles(urls)
        return
      }
      if let text = pb.string(forType: .string), !text.isEmpty {
        guard text.utf8.count <= 65536 else { showToast("文字过长，请分段粘贴"); return }
        controlQueue?.yield(.setClipboard(text: text, paste: true))
        return
      }
      if let image = NSImage(pasteboard: pb),
         let tiff = image.tiffRepresentation,
         let rep = NSBitmapImageRep(data: tiff),
         let png = rep.representation(using: .png, properties: [:]) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DroidMirroringPaste", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("Screenshot-\(Int(Date().timeIntervalSince1970)).png")
        do {
          try png.write(to: file, options: .atomic)
          showToast("正在发送剪贴板图片到手机…")
          handleDroppedFiles([file])
          return
        } catch {}
      }
      showToast("Mac 剪贴板中没有可粘贴的文字、图片或文件")
    case .scrollUp,.scrollDown,.swipeLeft,.swipeRight:eventView.browse(action)
    case .notifications:expandNotifications()
    case .collapse:resetNavigation();controlQueue?.yield(.collapsePanels())
    case .louder:volumeUp()
    case .quieter:volumeDown()
    case .rotate:rotateDevice()
    default:break
    }
  }

  private var phoneReady:Bool {
    return session.state == .streaming && controlQueue != nil && !isRestarting && shutdown==nil
  }

  private func requestAppSearch() {
    resetNavigation()
    guard UserDefaults.standard.object(forKey:"phone.searchHeader") as? Bool ?? true,
          let buffer=renderer.lastPixelBuffer,let header=SearchHeader(buffer) else {tapAndroidKey(84);return}
    let start=ProcessInfo.processInfo.systemUptime
    let serial=deviceSerial
    findField=Task { [weak self] in
      guard !Task.isCancelled else {return}
      let target=await Task.detached(priority:.userInitiated) {header.locate()}.value
      guard let self,!Task.isCancelled,phoneReady,serial==deviceSerial,
            NSApp.isActive,window?.isKeyWindow==true,window?.firstResponder===eventView,
            window?.attachedSheet==nil,ProcessInfo.processInfo.systemUptime-start<1.5,
            let frame=renderer.lastPixelBuffer,let current=SearchHeader(frame) else {return}
      if let target {
        guard header.matches(current,around:target) else {showToast("页面已变化，请重新搜索");return}
        eventView.focusSearchField(at:target)
      } else {
        tapAndroidKey(84)
        showToast("已发送搜索键，无响应时请点搜索框")
      }
    }
  }

  private func tapAndroidKey(_ code:Int32) {
    controlQueue?.yield(.keycode(code,action:.down))
    controlQueue?.yield(.keycode(code,action:.up))
  }

  private func takeScreenshot(reveal:Bool=true) {
    guard let buffer = renderer.lastPixelBuffer else {showToast("画面尚未就绪");return}
    let dir = pictureRoot()
    let stamp = ISO8601DateFormatter().string(from: Date())
      .replacingOccurrences(of: ":", with: "-")
    let url = dir.appendingPathComponent("Screenshot-\(stamp)-\(UUID().uuidString.prefix(5)).png")
    do {
      try Screenshotter.savePNG(pixelBuffer: buffer, to: url)
      if reveal {NSWorkspace.shared.activateFileViewerSelecting([url])} else {showToast("截图已保存到 Mac 图片目录")}
    } catch {
      showAlert(error)
    }
  }

  @objc private func toggleRecord() {
    if recorder.isRecording {
      recorder.stop { [weak self] url in
        Task { @MainActor in
          self?.isRecording = false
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
          } catch {
        showAlert(error)
      }
    }
  }

  @objc private func togglePin() {
    isPinned.toggle()
    window?.level = isPinned ? .floating : .normal
  }

  // scrcpy 5.1 uses a boolean. Android Wakefulness can remain Awake while
  // SurfaceFlinger has the built-in panel turned off for mirroring.
  private func panelOn(_ serial:String) async -> Bool? {
    let command = "dumpsys SurfaceFlinger --displays | awk '/^Display [0-9]+/{p=1} /^Virtual Display/{p=0} p && /powerMode=/{print; exit}'"
    guard let text = try? await adb.shell(command,serial:serial) else { return nil }
    if text.contains("powerMode=On") {return true}
    if text.contains("powerMode=Off") {return false}
    return nil
  }

  func restorePanelBeforeStop() async {
    panelRequest?.cancel()
    panelRequest=nil
    if isScreenOff, let writer=session.control {
      try? await writer.send(.setScreenPowerMode(1))
      isScreenOff=false
    }
  }

  func requestPanel(on:Bool) {
    guard let serial=deviceSerial,let writer=session.control else {
      showToast("投屏未连接"); return
    }
    panelRequest?.cancel()
    if on {
      lastWakeRequest=Date()
      isDeviceAsleep=false
    } else {isScreenOff=true}
    panelRequest=Task { [weak self] in
      guard let self, !Task.isCancelled else {return}
      do {
        try await writer.send(.setScreenPowerMode(on ? 1 : 0))
        try Task.checkCancellation()
        if on {
          try await writer.send(.keycode(224,action:.down))
          try await writer.send(.keycode(224,action:.up))
          try await Task.sleep(for:.milliseconds(180))
          try await writer.send(.setScreenPowerMode(1))
        }
        try await Task.sleep(for:.milliseconds(350))
        let actual=await panelOn(serial)
        try Task.checkCancellation()
        guard session.control === writer else {return}
        isScreenOff = !(actual ?? on)
        if on && actual == false {
          showToast("正在重新连接以恢复亮屏")
          isRestarting=true
          panelRequest=nil
          await SessionCoordinator.shared.restartMirror(for:serial)
          return
        }
        if let actual {showToast(actual ? "手机屏幕已亮起":"手机屏幕已关闭")}
        else {showToast(on ? "已请求亮屏":"已请求息屏")}
      } catch {
        if !Task.isCancelled {showToast("屏幕控制失败，请重新连接")}
      }
    }
  }

  @objc private func sendBack() {
    resetNavigation()
    controlQueue?.yield(.backOrScreenOn(action:.down))
    controlQueue?.yield(.backOrScreenOn(action:.up))
  }

  @objc private func sendHome() {
    resetNavigation()
    controlQueue?.yield(.keycode(3,action:.down))
    controlQueue?.yield(.keycode(3,action:.up))
  }

  private var requestedRecents = false
  private var overviewSentAt:TimeInterval = -.infinity
  private var navigation: Task<Void,Never>?
  private func resetNavigation() {
    findField?.cancel()
    findField=nil
    navigation?.cancel()
    navigation=nil
    requestedRecents=false
  }
  private func openControlCenter() {
    guard !wakeIfAsleep() else {return}
    resetNavigation()
    controlQueue?.yield(.expandSettingsPanel())
  }

  private func navigate(_ direction:RecentSwipe.Direction) {
    guard let serial=deviceSerial, !wakeIfAsleep() else {return}
    SyncTraffic.shared.noteInput(serial:serial)
    if direction == .home {
      controlQueue?.yield(.collapsePanels())
      sendHome()
      return
    }
    navigation?.cancel()
    // Opening recents must never wait for dumpsys. Ignore repeated releases
    // while Android is animating, and handle the inverse gesture immediately.
    let justOpened = requestedRecents && ProcessInfo.processInfo.systemUptime - overviewSentAt < 3
    if direction == .overview && !requestedRecents { sendRecents(); return }
    if justOpened {
      if direction == .down { sendHome() }
      return
    }
    navigation=Task { [weak self] in
      guard let self else {return}
      // Only the launcher state and a classification leave the phone.
      let probe = """
      focus=$(dumpsys window displays | awk '/mCurrentFocus=Window/{print;found=1;exit} /mFocusedApp=ActivityRecord/{app=$0} END{if (!found) print app}' 2>/dev/null)
      case "$focus" in
        *RecentsActivity*|*recents.Recents*) echo OVERVIEW_ACTIVE; exit ;;
        "") echo UNKNOWN; exit ;;
      esac
      home=$(cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME | tail -1)
      case "$focus" in
        *"${home%/*}/"*|*com.android.launcher/*|*com.oppo.launcher/*|*com.android.launcher3/*|*com.miui.home/*|*com.sec.android.app.launcher/*|*com.google.android.apps.nexuslauncher/*)
          echo LAUNCHER
          case "$home" in
            */*) timeout 1 dumpsys activity "$home" 2>/dev/null | awk '/Current state: Overview/{print "OVERVIEW_ACTIVE";exit} /Current state: Normal/{print "HOME_ACTIVE";exit}' ;;
          esac ;;
        *) echo OTHER ;;
      esac
      """
      let report=(try? await adb.shell(probe,serial:serial)) ?? ""
      guard !Task.isCancelled, window?.isVisible == true else {return}
      let screen=PhoneSurface.current(report,requestedRecents:requestedRecents)
      switch direction {
      case .home: break
      case .overview:
        if screen != .recentTasks {sendRecents()}
      case .down:
        if screen == .recentTasks || (screen == .unknown && requestedRecents) {sendHome()}
        else if screen == .home {openControlCenter()}
        else if screen == .unknown {showToast("未识别到桌面，可从更多打开控制中心")}
        else {requestedRecents=false}
      }
    }
  }

  @objc private func sendRecents() {
    guard !wakeIfAsleep() else {return}
    navigation?.cancel()
    requestedRecents=true
    overviewSentAt=ProcessInfo.processInfo.systemUptime
    controlQueue?.yield(.keycode(187,action:.down))
    controlQueue?.yield(.keycode(187,action:.up))
  }

  @objc private func expandNotifications() {
    resetNavigation()
    controlQueue?.yield(.expandNotificationPanel())
  }

  @objc private func volumeUp() {tapAndroidKey(24)}
  @objc private func volumeDown() {tapAndroidKey(25)}

  // MARK: Toast HUD & Drag-and-Drop

  func showToast(_ text: String, autoHide: Bool = true) {
    toastHideWorkItem?.cancel()
    toastHideWorkItem = nil
    guard let pill = toastPill, let label = toastLabel else { return }
    label.stringValue = text
    pill.isHidden = false
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.16
      pill.animator().alphaValue = 1
    }
    if autoHide {
      let item = DispatchWorkItem { [weak self] in self?.hideToast() }
      toastHideWorkItem = item
      DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: item)
    }
  }

  func hideToast() {
    toastHideWorkItem?.cancel()
    toastHideWorkItem = nil
    guard let pill = toastPill else { return }
    NSAnimationContext.runAnimationGroup({ ctx in
      ctx.duration = 0.18
      pill.animator().alphaValue = 0
    }, completionHandler: {
      Task { @MainActor in
        if pill.alphaValue == 0 { pill.isHidden = true }
      }
    })
  }

  private func handleDroppedFiles(_ urls: [URL]) {
    guard let serial = deviceSerial else { return }
    let installs = urls.filter { ["apk","xapk"].contains($0.pathExtension.lowercased()) }
    let uploads = urls.filter { !installs.contains($0) }
    if !uploads.isEmpty, let device=SessionCoordinator.shared.connected.first(where:{$0.id==serial}) {
      SessionCoordinator.shared.openFiles(for:device).uploadToDownloads(uploads)
    }
    Task {
      for url in installs {
          let name = url.lastPathComponent
          showToast(String(localized: "Installing \(name)…"), autoHide: false)
          do {
            guard let adbBin = try ResourceLocator.scrcpyResources().adbBinary else {
              throw DroidMirroringError.adbProtocol("adb binary missing")
            }
            let installer = ADBInstaller(adbBinary: adbBin)
            let pkg = try await installer.install(localURL: url, serial: serial)
            showToast(String(localized: "Installed \(pkg ?? name)"))
          } catch {
            log.error("APK install failed for \(name): \(error.localizedDescription, privacy: .public)")
            showToast(String(localized: "Install failed: \(name)"))
          }

      }
    }
  }

  @objc private func rotateDevice() {controlQueue?.yield(.rotateDevice())}

  @objc private func toggleClipboardSync() {
    isClipboardSyncing.toggle()
    clipboardBridge?.enabled = isClipboardSyncing
  }

  /// Cycle audio output: mac → both → phone → none → mac
  /// Changing audio mode requires restarting the scrcpy server so the new
  /// `audioEnabled` / `audioDup` flags take effect on the device side.
  @objc private func cycleAudioOutput() {
    let next: String
    switch audioOutput {
    case "mac":   next = "both"
    case "both":  next = "phone"
    case "phone": next = "none"
    default:      next = "mac"
    }
    audioOutput = next
    // Restart the session so scrcpy-server starts / stops the audio stream.
    guard let serial = deviceSerial else { return }
    isRestarting = true
    Task { await SessionCoordinator.shared.restartMirror(for: serial) }
  }

  /// Apply an audio-output mode to both the Mac-side renderer and the device.
  /// - `"mac"`:   Mac plays audio; scrcpy's `REMOTE_SUBMIX` already silences the
  ///              phone speaker, so media volume must stay non-zero (setting
  ///              stream 3 to 0 mutes the captured submix on Pixel / AOSP).
  /// - `"both"`:  Both Mac and phone play audio (`audio_dup=true` on Android 13+)
  /// - `"phone"`: Device plays audio, Mac renderer paused
  /// - `"none"`:  Everything silent
  private func applyAudioOutput(_ mode: String) {
    // 1. Mac-side renderer
    switch mode {
    case "mac", "both": session.resumeAudio()
    default:            session.pauseAudio()
    }

    // 2. Device-side volume — only touch ADB when the session is live.
    guard let serial = deviceSerial else { return }
    Task {
      switch mode {
      case "mac", "both":
        // Do NOT set media volume to 0: scrcpy's default audio capture
        // (REMOTE_SUBMIX) already redirects audio away from the phone speaker,
        // and muting stream 3 causes Android's mixer to feed silence into the
        // capture stream. If we previously muted for "none" mode, restore it.
        if let level = savedDeviceVolume {
          await setDeviceVolume(serial: serial, level: level)
          savedDeviceVolume = nil
        }

      case "phone":
        // Restore the original device volume if we muted it earlier.
        if let level = savedDeviceVolume {
          await setDeviceVolume(serial: serial, level: level)
          savedDeviceVolume = nil
        }

      case "none":
        if savedDeviceVolume == nil {
          savedDeviceVolume = await fetchDeviceVolume(serial: serial)
        }
        await setDeviceVolume(serial: serial, level: 0)

      default: break
      }
    }
  }

  // MARK: ADB volume helpers

  private func fetchDeviceVolume(serial: String) async -> Int? {
    do {
      let out = try await adb.shell("media volume --stream 3 --get", serial: serial)
      // "Volume is 7" or similar
      if let r = out.range(of: #"(\d+)"#, options: .regularExpression) {
        return Int(out[r].filter(\.isNumber))
      }
    } catch {}
    return nil
  }

  private func setDeviceVolume(serial: String, level: Int) async {
    do {
      _ = try await adb.shell("media volume --stream 3 --set \(level)", serial: serial)
    } catch {}
  }

  /// Change the max-FPS preset. Persists to UserDefaults and restarts the
  /// scrcpy session so the new frame rate takes effect on the device.
  private func changeFps(_ fps: Int) {
    UserDefaults.standard.set(fps, forKey: "mirror.maxFps")
    guard let serial = deviceSerial else { return }
    isRestarting = true
    Task { await SessionCoordinator.shared.restartMirror(for: serial) }
  }

  // MARK: screen-state poller

  // Read-only. System sleep and manually blanking the panel are independent.
  private func startScreenStatePoller() {
    screenStatePoller?.invalidate()
    let isWifi = (deviceSerial?.contains(":") == true) || (deviceSerial?.contains("._adb") == true)
    let interval: TimeInterval = isWifi ? 10 : 3
    screenStatePoller=Timer.scheduledTimer(withTimeInterval:interval,repeats:true) { [weak self] _ in
      Task { @MainActor in
        guard let self, let serial=self.deviceSerial else {return}
        // On Wi-Fi, skip heavy `dumpsys power` shells while video frames are actively flowing.
        if isWifi && !self.isDeviceAsleep && self.session.meter.snapshot().videoInputFPS >= 1 {
          return
        }
        let start=Date()
        if let asleep=await self.queryDeviceAsleep(serial:serial),start>self.lastWakeRequest {
          self.isDeviceAsleep=asleep
        }
      }
    }
  }

  /// `true` when the phone is asleep or dozing; a panel powered off by the mirror
  /// still counts as awake. `nil` when the state couldn't be read.
  private func queryDeviceAsleep(serial: String) async -> Bool? {
    do {
      let out = try await adb.shell("dumpsys power | grep mWakefulness=", serial: serial)
      // mWakefulness: Awake | Asleep | Doze | DozeSuspend
      if let range = out.range(of: "mWakefulness=") {
        let value = out[range.upperBound...].prefix { $0.isLetter }
        return value != "Awake"
      }
    } catch {}
    return nil
  }

  /// Wakes the phone if it is asleep. Returns `true` when it did, in which case the
  /// click / key that triggered it must not be forwarded: it would land on the
  /// lock screen or an app mid-wake.
  private func wakeIfAsleep() -> Bool {
    guard isDeviceAsleep else { return false }
    requestPanel(on:true)
    return true
  }

  @objc private func openFiles() {
    guard let serial = deviceSerial else { return }
    let device = Device(id: serial, model: session.deviceName, transport: (serial.contains("._adb") || serial.contains(":")) ? .wifi : .usb, state: .online)
    SessionCoordinator.shared.openFiles(for: SessionCoordinator.shared.connected.first(where:{$0.id==serial}) ?? device).openBrowser()
  }

  @objc private func openDesktop() {
    guard let serial = deviceSerial else { return }
    let device = Device(id: serial, model: session.deviceName, androidSDK: 34, state: .online)
    Task { await SessionCoordinator.shared.openDesktop(for: device) }
  }

  // MARK: more menu — every action that didn't make it onto the HUD bar

  private weak var morePopover: NSPopover?

  private func showMoreMenu(anchor: NSView) {
    if let existing = morePopover, existing.isShown {
      existing.performClose(nil)
      return
    }
    let popover = NSPopover()
    popover.behavior = .transient

    let dismiss: () -> Void = { [weak popover] in popover?.performClose(nil) }
    let panel = MoreActionsPanel(
      state: MoreActionsPanel.State(
        isRecording: isRecording,
        isClipboardSyncing: isClipboardSyncing,
        isScreenOff: isScreenOff,
        isPinned: isPinned,
        audioOutput: audioOutput,
        currentFps: (UserDefaults.standard.object(forKey: "mirror.maxFps") as? Int) ?? 30
      ),
      onBack:       { [weak self] in dismiss(); self?.sendBack() },
      onHome:       { [weak self] in dismiss(); self?.sendHome() },
      onRecents:    { [weak self] in dismiss(); self?.sendRecents() },
      onControlCenter: { [weak self] in dismiss(); self?.openControlCenter() },
      onNotifications: { [weak self] in dismiss(); self?.expandNotifications() },
      onVolUp:      { [weak self] in self?.volumeUp() },
      onVolDown:    { [weak self] in self?.volumeDown() },
      onFiles:      { [weak self] in dismiss(); self?.openFiles() },
      onAlbum: { [weak self] in
        dismiss()
        guard let serial=self?.deviceSerial,let device=SessionCoordinator.shared.connected.first(where:{$0.id==serial}) else {return}
        SessionCoordinator.shared.openFiles(for:device).openAlbum()
      },
      onDesktop:    { [weak self] in dismiss(); self?.openDesktop() },
      onScreenshot: { [weak self] in dismiss(); self?.takeScreenshot() },
      onRecord:     { [weak self] in dismiss(); self?.toggleRecord() },
      onRotate:     { [weak self] in dismiss(); self?.rotateDevice() },
      onClipboard:  { [weak self] in dismiss(); self?.toggleClipboardSync() },
      onScreenOff:  { [weak self] in dismiss(); self?.requestPanel(on:false) },
      onWake:       { [weak self] in dismiss(); self?.requestPanel(on:true) },
      onPin:        { [weak self] in dismiss(); self?.togglePin() },
      onCycleAudio: { [weak self] in dismiss(); self?.cycleAudioOutput() },
      onFpsChange:  { [weak self] fps in dismiss(); self?.changeFps(fps) },
      onStop: { [weak self] in dismiss(); self?.window?.performClose(nil) },
      onSettings:   { dismiss() },
      onFindApp: { [weak self] in
        dismiss()
        DispatchQueue.main.async {self?.performPhoneAction(.findApp)}
      },
      onShortcuts: { dismiss();ShortcutRouter.shared.openShortcutSettings() }
    )
    let hosting = NSHostingController(rootView: panel)
    popover.contentViewController = hosting
    popover.contentSize = hosting.view.fittingSize
    morePopover = popover

    popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
  }

  // MARK: window adapt

  private func applyDimensions(_ size: CGSize) {
    guard size.width > 0, size.height > 0 else { return }
    let changed = currentDeviceSize != size
    currentDeviceSize = size
    eventView.deviceDimensions = size

    guard let window = self.window else { return }
    // contentAspectRatio is set on the *window content rect*, which is the
    // device area + 2*bezelInset on each side + chromeStrip at the top.
    let aspect = aspectRatio(for: size)
    window.contentAspectRatio = aspect

    if !hasSetInitialFrame {
      hasSetInitialFrame = true
      let key = "mirror.largeDefault." + (phoneID ?? deviceSerial ?? "")
      let migrated = UserDefaults.standard.bool(forKey:key)
      UserDefaults.standard.set(true,forKey:key)
      if let saved = savedWindowFrame(), migrated || saved.height >= (window.screen?.visibleFrame.height ?? 900)*0.83 {
        // The saved frame can come from another panel or rotation (a Fold's near-square
        // inner screen vs its tall cover screen), so only its place and size carry over.
        window.setFrame(frame(keepingAreaOf: saved, aspect: aspect, in: window), display: true)
        window.invalidateShadow()
      } else {
        setInitialFrame(deviceSize: size, window: window)
      }
      return
    }
    guard changed else { return }

    // `animate: true` makes NSWindow interpolate the frame, but during that
    // animation the rounded-bezel mask and the titlebar layer fall briefly
    // out of sync — you see a black square flash. Instant resize avoids it.
    window.setFrame(frame(keepingAreaOf: window.frame, aspect: aspect, in: window), display: true, animate: false)
    window.invalidateShadow()
  }

  /// A frame whose content has `aspect` and the same area as `frame`'s content, centred
  /// on `frame`, shrunk if needed to fit the visible area of the screen it's on.
  private func frame(keepingAreaOf frame: NSRect, aspect: NSSize, in window: NSWindow) -> NSRect {
    let content = window.contentRect(forFrameRect: frame).size
    let scale = sqrt(max(1, content.width * content.height) / (aspect.width * aspect.height))
    var newContent = CGSize(width: aspect.width * scale, height: aspect.height * scale)
    let screen = NSScreen.screens.first { $0.visibleFrame.intersects(frame) } ?? window.screen ?? NSScreen.main
    if let visible = screen?.visibleFrame {
      let fullFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: newContent))
      let shrink = min(1, visible.width / fullFrame.width, visible.height / fullFrame.height)
      newContent = CGSize(width: newContent.width * shrink, height: newContent.height * shrink)
    }
    var result = window.frameRect(forContentRect: NSRect(origin: .zero, size: newContent))
    result.origin = CGPoint(x: frame.midX - result.width / 2, y: frame.midY - result.height / 2)
    return result
  }

  private func setInitialFrame(deviceSize: CGSize, window: NSWindow) {
    let screenVisible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
    let target = (deviceSize.height >= deviceSize.width ? screenVisible.height : min(screenVisible.width,screenVisible.height*1.6)) * 0.86
    let inset = Self.bezelInset
    let chrome = Self.chromeStrip
    let scale: CGFloat = (deviceSize.height >= deviceSize.width)
      ? (target - chrome - 2 * inset) / deviceSize.height
      : (target - 2 * inset) / deviceSize.width
    let contentSize = CGSize(
      width:  deviceSize.width  * scale + 2 * inset,
      height: deviceSize.height * scale + chrome + 2 * inset
    )
    let frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: contentSize))
    var positioned = frame
    positioned.origin = CGPoint(
      x: screenVisible.midX - frame.width / 2,
      y: screenVisible.midY - frame.height / 2
    )
    window.setFrame(positioned, display: true)
  }

  private func saveWindowFrame() {
    guard hasSetInitialFrame, let s = phoneID ?? deviceSerial, let f = window?.frame else { return }
    UserDefaults.standard.set(["x": f.origin.x, "y": f.origin.y, "width": f.size.width, "height": f.size.height], forKey: "mirror.windowFrame.\(s)")
  }

  /// The frame saved when this phone's mirror window last closed, if it's still on a screen.
  private func savedWindowFrame() -> NSRect? {
    guard let s = phoneID ?? deviceSerial,
          let d = UserDefaults.standard.dictionary(forKey: "mirror.windowFrame.\(s)") as? [String: CGFloat],
          let x = d["x"], let y = d["y"], let w = d["width"], let h = d["height"] else { return nil }
    let f = NSRect(x: x, y: y, width: w, height: h)
    return NSScreen.screens.contains(where: { $0.visibleFrame.intersects(f) }) ? f : nil
  }

  private func aspectRatio(for deviceSize: CGSize) -> NSSize {
    NSSize(
      width:  deviceSize.width  + 2 * Self.bezelInset,
      height: deviceSize.height + Self.chromeStrip + 2 * Self.bezelInset
    )
  }

  // MARK: helpers

  private func pictureRoot() -> URL {
    let base = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
    let dir = base.appendingPathComponent("DroidMirroring").appendingPathComponent(deviceDisplayName)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func movieRoot() -> URL {
    let base = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies")
    let dir = base.appendingPathComponent("DroidMirroring").appendingPathComponent(deviceDisplayName)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func showAlert(_ error: Error) {
    let alert = NSAlert(error: error)
    if let window { alert.beginSheetModal(for: window) }
    else { alert.runModal() }
  }
}

// MARK: MoreActionsPanel — SwiftUI grid shown by the ⋯ button

struct MoreActionsPanel: View {
  struct State {
    var isRecording: Bool
    var isClipboardSyncing: Bool
    var isScreenOff: Bool
    var isPinned: Bool
    var audioOutput: String  // "mac" | "phone" | "none"
    var currentFps: Int
  }

  let state: State
  let onBack: () -> Void
  let onHome: () -> Void
  let onRecents: () -> Void
  let onControlCenter: () -> Void
  let onNotifications: () -> Void
  let onVolUp: () -> Void
  let onVolDown: () -> Void
  let onFiles: () -> Void
  let onAlbum: () -> Void
  let onDesktop: () -> Void
  let onScreenshot: () -> Void
  let onRecord: () -> Void
  let onRotate: () -> Void
  let onClipboard: () -> Void
  let onScreenOff: () -> Void
  let onWake: () -> Void
  let onPin: () -> Void
  let onCycleAudio: () -> Void
  let onFpsChange: (Int) -> Void
  /// Closes the panel; the Settings window itself opens through SwiftUI's action.
  let onStop: () -> Void
  let onSettings: () -> Void
  let onFindApp: () -> Void
  let onShortcuts: () -> Void
  @ObservedObject var keys=ShortcutMap.shared

  @Environment(\.openSettings) private var openSettings

  var audioLabel: String {
    switch state.audioOutput {
    case "mac":   return "Mac 播放"
    case "both":  return "双端同时"
    case "phone": return "仅手机"
    default:      return "静音"
    }
  }

  var audioSymbol: String {
    switch state.audioOutput {
    case "mac":   return "speaker.wave.3.fill"
    case "both":  return "hifispeaker.2.fill"
    case "phone": return "iphone.gen2"
    default:      return "speaker.slash.fill"
    }
  }

  var body: some View {
    VStack(spacing:12) {
      HStack {
        Button(action:onFindApp) {
          Label(keys.label(.findApp),systemImage:"magnifyingglass")
            .font(.system(size: 12, weight: .bold))
        }
        .buttonStyle(DLRaisedKeyStyle(height: 28))
        Spacer()
        Button(action:onShortcuts) {
          Label(keys.label(.shortcuts,"快捷键"),systemImage:"keyboard")
            .font(.system(size: 12, weight: .semibold))
        }
        .buttonStyle(DLRaisedKeyStyle(height: 28))
      }
      Rectangle().fill(DLTheme.hairline).frame(height:1)
      LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:4),spacing:10) {
        Tile(symbol:"chevron.backward",label:"返回",action:onBack)
        Tile(symbol:"house",label:"回桌面",action:onHome).help(keys.label(.home,"三指大幅上滑松手回桌面"))
        Tile(symbol:"square.stack",label:"最近任务",action:onRecents).help(keys.label(.recents,"三指上滑停稳查看最近任务，三指下滑退出"))
        Tile(symbol:"switch.2",label:"控制中心",action:onControlCenter)

        Tile(symbol:"photo.stack",label:"相册",active:true,action:onAlbum)
        Tile(symbol:"folder",label:"文件",active:true,action:onFiles)
        Tile(symbol:"camera",label:"截图",action:onScreenshot)
        Tile(symbol:state.isRecording ? "stop.circle.fill":"record.circle",
             label:state.isRecording ? "停止录制":"录屏",active:state.isRecording,action:onRecord)

        Tile(symbol:"sun.max.fill",label:"亮屏",active:!state.isScreenOff,action:onWake)
        Tile(symbol:"moon.fill",label:"息屏",active:state.isScreenOff,action:onScreenOff)
        Tile(symbol:"rotate.right",label:"旋转",action:onRotate)
        Tile(symbol:state.isPinned ? "pin.fill":"pin",label:state.isPinned ? "取消置顶":"窗口置顶",active:state.isPinned,action:onPin)

        Tile(symbol:"display",label:"桌面模式",action:onDesktop)
        Tile(symbol:state.isClipboardSyncing ? "doc.on.clipboard.fill":"doc.on.clipboard",
             label:"剪贴板",active:state.isClipboardSyncing,action:onClipboard)
        Tile(symbol:"bell.badge",label:"通知",action:onNotifications)
        Tile(symbol:"gearshape",label:"设置") {
          onSettings()
          NSApp.activate()
          openSettings()
        }
      }
      Rectangle().fill(DLTheme.hairline).frame(height:1)
      HStack(spacing:8) {
        Button(action:onCycleAudio) {
          Label(audioLabel,systemImage:audioSymbol)
            .font(.system(size: 12, weight: .bold))
        }
        .buttonStyle(DLRaisedKeyStyle(height: 28))
        .help("切换音频输出位置")
        Spacer()
        Button(action:onVolDown) { Image(systemName:"speaker.minus") }
          .buttonStyle(DLRaisedKeyStyle(height: 28))
          .accessibilityLabel("降低音量")
        Button(action:onVolUp) { Image(systemName:"speaker.plus") }
          .buttonStyle(DLRaisedKeyStyle(height: 28))
          .accessibilityLabel("提高音量")
      }
      HStack {
        Text("最高帧率")
          .font(.system(size: 12.5, weight: .bold))
          .foregroundStyle(DLTheme.ink)
        Spacer()
        Picker("帧率上限",selection:Binding(get:{state.currentFps},set:{if $0 != state.currentFps {onFpsChange($0)}})) {
          ForEach([30,60,90,120],id:\.self) {fps in Text("\(fps)").tag(fps)}
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .frame(width: 196)
        .help("选择每秒最大帧数")
      }
      Button(action:onStop) {
        Label("停止投屏",systemImage:"stop.fill")
          .font(.system(size: 12.5, weight: .bold))
          .foregroundStyle(.white)
          .frame(maxWidth:.infinity,minHeight:32)
          .background(DLTheme.scarlet, in: RoundedRectangle(cornerRadius:10, style: .continuous))
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
    .padding(14)
    .frame(width: 344)
    .background(DLTheme.canvas)
  }
}

private struct Tile: View {
  let symbol: String
  let label: String
  var active: Bool = false
  let action: () -> Void

  @State private var hovering = false

  var body: some View {
    Button(action: action) {
      VStack(spacing: 5) {
        Image(systemName:symbol)
          .font(.system(size:16,weight:.semibold))
          .foregroundStyle(active ? DLTheme.scarlet : DLTheme.ink)
          .frame(width: 48, height: 38)
          .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .fill(hovering ? DLTheme.raised : DLTheme.tile)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .strokeBorder(active ? DLTheme.scarlet.opacity(0.45) : DLTheme.hairline, lineWidth: 1)
          )
        Text(label)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(DLTheme.ink2)
      }
      .frame(maxWidth: .infinity)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovering = $0 }
  }
}

// Fixed controls above the video; none depend on hover or mouse timing.
final class MirrorOverlayBar:NSView {
  var serial:String?
  private let onMore:(NSView)->Void
  private let route=NSButton()
  private let album=NSButton()
  private let stats=NSButton()
  private let stop=NSButton()
  private(set) var moreButton:NSButton?
  private var device:Device? { SessionCoordinator.shared.connected.first{$0.id==serial} }

  init(onMore:@escaping (NSView)->Void) {
    self.onMore=onMore
    super.init(frame:.zero)
    wantsLayer=true
    layer?.backgroundColor=NSColor(white:0.09,alpha:0.95).cgColor
    layer?.cornerRadius=14
    let more=NSButton()
    moreButton=more
    let stack=NSStackView(views:[route,album,stats,more,stop])
    stack.spacing=2
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.translatesAutoresizingMaskIntoConstraints=false
    addSubview(stack)
    for button in [route,album,stats,more,stop] {
      button.target=self
      button.isBordered=false
      button.bezelStyle = .smallSquare
      button.contentTintColor = .white
      button.font = .systemFont(ofSize:12,weight:.medium)
      button.heightAnchor.constraint(equalToConstant:26).isActive=true
      button.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
    }
    album.image=NSImage(systemSymbolName:"photo",accessibilityDescription:nil)
    album.imagePosition = .imageLeading
    album.attributedTitle=NSAttributedString(string:" 相册",attributes:[.foregroundColor:NSColor.white,.font:NSFont.systemFont(ofSize:11,weight:.medium)])
    album.setAccessibilityLabel("打开手机相册")
    album.action = #selector(openAlbum)
    stats.image=NSImage(systemSymbolName:"chart.bar.fill",accessibilityDescription:nil)
    stats.title=""
    stats.setAccessibilityLabel("切换实时参数")
    stats.action = #selector(toggleStats)
    more.image=NSImage(systemSymbolName:"ellipsis",accessibilityDescription:"更多")
    more.title=""
    more.setAccessibilityLabel("更多")
    updateKeyHints()
    NotificationCenter.default.addObserver(self,selector:#selector(updateKeyHints),name:ShortcutMap.changed,object:nil)
    more.action = #selector(showActions)
    route.action = #selector(chooseRoute)
    route.toolTip="点击切换 USB 或 Wi-Fi"
    stop.attributedTitle=NSAttributedString(string:"◼ 停止投屏",attributes:[.foregroundColor:NSColor.systemRed,.font:NSFont.systemFont(ofSize:12,weight:.semibold)])
    stop.setAccessibilityLabel("停止投屏")
    stop.toolTip="停止投屏，保留设备连接  ⌘W"
    stop.action = #selector(stopMirror)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo:leadingAnchor,constant:6),
      stack.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-6),
      stack.centerYAnchor.constraint(equalTo:centerYAnchor),
      route.widthAnchor.constraint(equalToConstant:61),
      album.widthAnchor.constraint(equalToConstant:49),
      stats.widthAnchor.constraint(equalToConstant:25),
      more.widthAnchor.constraint(equalToConstant:26),
      stop.widthAnchor.constraint(equalToConstant:67),
      heightAnchor.constraint(equalToConstant:28)
    ])
  }
  required init?(coder:NSCoder){fatalError()}
  @objc private func updateKeyHints() {
    let map=ShortcutMap.shared
    album.toolTip=map.label(.album,"打开手机相册")
    stats.toolTip=map.label(.stats,"显示或隐藏实时参数")
    moreButton?.toolTip=map.label(.more)
  }
  func setSerial(_ id:String?) {
    serial=id
    let isUSB=device?.transport == .usb
    let text=isUSB ? "USB" : "Wi-Fi"
    route.image=NSImage(systemSymbolName:isUSB ? "cable.connector":"wifi",accessibilityDescription:nil)
    route.imagePosition = .imageLeading
    route.attributedTitle=NSAttributedString(string:" \(text) ▾",attributes:[.foregroundColor:NSColor.white,.font:NSFont.systemFont(ofSize:11,weight:.medium)])
    route.setAccessibilityLabel("当前连接 "+text)
  }
  @objc private func openAlbum() {
    if let device {SessionCoordinator.shared.openFiles(for:device).openAlbum()}
  }
  @objc private func toggleStats() {
    if let device {PinnedStats.shared.toggle(device)}
  }
  @objc private func chooseRoute() {
    guard let d=device else {return}
    let menu=NSMenu()
    let choices=SessionCoordinator.shared.connected.filter{$0.phoneID==d.phoneID}
    for choice in choices {
      let current=choice.id==serial
      let item=NSMenuItem(title:current ? choice.linkName+" · 当前连接":"切换到 "+choice.linkName,action:current ? nil:#selector(selectRoute(_:)),keyEquivalent:"")
      item.state=current ? .on:.off
      item.target=self
      item.representedObject=choice.id
      menu.addItem(item)
    }
    if choices.count==1 {
      menu.addItem(withTitle:d.transport == .usb ? "开启无线调试以使用 Wi-Fi":"插入数据线并允许 USB 调试",action:nil,keyEquivalent:"")
    }
    menu.popUp(positioning:nil,at:NSPoint(x:0,y:route.bounds.height),in:route)
  }
  @objc private func selectRoute(_ sender:NSMenuItem) {
    guard let id=sender.representedObject as? String,let d=SessionCoordinator.shared.connected.first(where:{$0.id==id}) else {return}
    Task {await SessionCoordinator.shared.startMirror(for:d)}
  }
  @objc private func stopMirror(){window?.performClose(nil)}
  @objc private func showActions(){if let moreButton {onMore(moreButton)}}
}

// MARK: PhoneBezelView — black rounded shell hosting the Metal mirror view

/// The phone bezel color chosen in Settings → Mirror.
enum BezelColor {
  /// UserDefaults key; the value is `#RRGGBB` in sRGB, empty or missing = default black.
  static let defaultsKey = "mirror.bezelColor"

  static var current: NSColor {
    color(hex: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .black
  }

  /// `nil` for anything that isn't `#RRGGBB`.
  static func color(hex: String) -> NSColor? {
    guard hex.count == 7, hex.hasPrefix("#"), let rgb = UInt32(hex.dropFirst(), radix: 16) else { return nil }
    return NSColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
                   green: CGFloat((rgb >> 8) & 0xFF) / 255,
                   blue: CGFloat(rgb & 0xFF) / 255,
                   alpha: 1)
  }

  /// `nil` when the color can't be expressed in sRGB (e.g. a pattern color).
  static func hex(_ color: NSColor) -> String? {
    guard let c = color.usingColorSpace(.sRGB) else { return nil }
    func byte(_ v: CGFloat) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
    return String(format: "#%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
  }
}

final class PhoneBezelView: NSView {
  private var defaultsObserver: NSObjectProtocol?

  init(content: NSView, inset: CGFloat, cornerRadius: CGFloat) {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.backgroundColor = BezelColor.current.cgColor
    defaultsObserver = NotificationCenter.default.addObserver(
      forName: UserDefaults.didChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.layer?.backgroundColor = BezelColor.current.cgColor
    }
    layer?.cornerRadius = cornerRadius
    layer?.cornerCurve = .continuous
    layer?.masksToBounds = true

    addSubview(content)
    content.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
      content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
      content.topAnchor.constraint(equalTo: topAnchor, constant: inset),
      content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
    ])
  }

  required init?(coder: NSCoder) { fatalError() }

  deinit {
    if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
  }
}

/// Feedback follows the pending release action without intercepting input
/// or covering the centre of the app. No delayed toast or dwell timer.
@MainActor
private final class SwipeFeedback: NSView {
  private let highlight = CALayer()
  private var previous = RecentSwipe.Hint.none
  private let recent = NSTextField(labelWithString:"最近任务")
  private let home = NSTextField(labelWithString:"回桌面")

  init() {
    super.init(frame:NSRect(x:0,y:0,width:186,height:36))
    wantsLayer = true
    layer?.cornerRadius = 18
    layer?.backgroundColor = NSColor(white:0.08,alpha:0.93).cgColor
    layer?.borderWidth = 0.5
    layer?.borderColor = NSColor(white:1,alpha:0.25).cgColor
    highlight.backgroundColor = NSColor.white.cgColor
    highlight.cornerRadius = 14
    highlight.frame = CGRect(x:4,y:4,width:89,height:28)
    layer?.addSublayer(highlight)
    for (index,field) in [recent,home].enumerated() {
      field.font = .systemFont(ofSize:12,weight:.semibold)
      field.alignment = .center
      field.frame = NSRect(x:4+index*89,y:10,width:89,height:16)
      addSubview(field)
    }
    isHidden = true
    setAccessibilityElement(false)
  }
  required init?(coder:NSCoder) {fatalError()}
  override func hitTest(_ point:NSPoint)->NSView? { nil }

  func show(_ hint:RecentSwipe.Hint) {
    defer { previous=hint }
    guard hint != .none else {isHidden=true;return}
    let full = hint == .home
    let animate = previous != .none && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let oldPosition = highlight.presentation()?.position ?? highlight.position
    highlight.removeAllAnimations()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    highlight.frame.origin.x = full ? 93 : 4
    CATransaction.commit()
    if animate {
      let move=CABasicAnimation(keyPath:"position")
      move.fromValue=oldPosition
      move.toValue=highlight.position
      move.timingFunction=CAMediaTimingFunction(name:.easeOut)
      move.duration=0.09
      highlight.add(move,forKey:"shift")
    }
    recent.textColor=full ? .white : .black
    home.textColor=full ? .black : .white
    isHidden=false
    if full && previous != .home && (UserDefaults.standard.object(forKey:"pad.haptic") as? Bool ?? true) {
      NSHapticFeedbackManager.defaultPerformer.perform(.alignment,performanceTime:.now)
    }
  }
}
