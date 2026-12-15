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
  /// When true, the phone display stays lit and auto-screen-off is suppressed.
  private var isStayOn = false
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
  private var autoScreenOffEnabled = false   // whether the user wants auto-off
  /// Phone is asleep (not just its panel powered off): touches and keys are dropped
  /// until it wakes, and the mirror shows black.
  private var isDeviceAsleep = false
  private var lastWakeRequest = Date.distantPast
  /// Device media volume saved before we muted it — restored when switching
  /// back to "phone" mode so we don't leave the phone permanently silent.
  private var savedDeviceVolume: Int?

  // iPhone-Mirroring-style chrome auto-hide.
  private var chromeRevealed = false
  private var chromeHideTimer: Timer?
  private var mouseMonitor: Any?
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
  var deviceSerial: String?
  /// True while the session is being torn down and relaunched (audio mode
  /// change). Prevents `bindControl()` from re-applying audio / auto-screen-off
  /// on the fresh session so the window keeps its current state.
  var isRestarting = false

  init(deviceName: String) throws {
    let renderer = try MetalFrameRenderer()
    self.renderer = renderer
    self.eventView = MirrorEventView(layer: renderer.layer)
    self.session = MirrorSession { pixelBuffer, pts in
      renderer.render(pixelBuffer: pixelBuffer)
    }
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

    NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in self?.saveWindowFrame() }

    // Custom HUD-style overlay bar in the chrome strip above the bezel.
    // Floats next to (not over) the device content.
    let overlay = MirrorOverlayBar(
      onMore: { [weak self] anchor in self?.showMoreMenu(anchor: anchor) }
    )
    self.overlayBar = overlay
    container.addSubview(overlay)
    overlay.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      overlay.centerXAnchor.constraint(equalTo: container.centerXAnchor),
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

    // Hide all chrome by default; cursor near the top edge fades it back in.
    DispatchQueue.main.async { [weak self] in
      self?.setChrome(revealed: false, animated: false)
      window.invalidateShadow()
    }
    let mask: NSEvent.EventTypeMask = [
      .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown,
      .leftMouseDragged, .scrollWheel, .keyDown,
    ]
    mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
      if let self, event.window === self.window {
        // ⌘. — toggle the More panel (keyboard shortcut).
        if event.type == .keyDown,
           event.keyCode == 47,   // "." key
           event.modifierFlags.contains(.command) {
          Task { @MainActor in
            if let moreBtn = self.overlayBar?.moreButton {
              self.showMoreMenu(anchor: moreBtn)
            }
          }
          return nil  // consume the event
        }
        Task { @MainActor in self.handleMouseMoved(event) }
      }
      return event
    }
  }

  required init?(coder: NSCoder) { fatalError() }

  override func close() {
    uhidKeyboard?.destroy(); uhidKeyboard = nil
    controlQueue?.finish(); controlQueue = nil
    screenStatePoller?.invalidate()
    screenStatePoller = nil
    if let monitor = mouseMonitor {
      NSEvent.removeMonitor(monitor)
      mouseMonitor = nil
    }
    chromeHideTimer?.invalidate()
    chromeHideTimer = nil
    clipboardBridge?.stop()
    clipboardBridge = nil
    notificationBridge?.stop()
    notificationBridge = nil
    Task {
      if recorder.isRecording {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
          recorder.stop { _ in cont.resume() }
        }
      }
      // Restore screen power before tearing down so we don't leave the device
      // dark after disconnect. Use setScreenPowerMode(NORMAL) for a clean wake.
      if isScreenOff, let writer = await session.control {
        try? await writer.send(.setScreenPowerMode(2))  // NORMAL — restore full power
      }
      // Restore device media volume if we muted it for "mac" audio mode.
      if let serial = deviceSerial, let vol = savedDeviceVolume {
        try? await adb.shell("media volume --stream 3 --set \(vol)", serial: serial)
        savedDeviceVolume = nil
      }
      await session.stop()
    }
    super.close()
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
    // Default ON — saves the phone from rendering its own panel + the mirror
    // simultaneously, which is the dominant heat source.
    let autoScreenOff = defaults.object(forKey: "mirror.autoScreenOff") as? Bool ?? true

    let (messages, queue) = AsyncStream.makeStream(of: ControlMessage.self)
    Task { for await msg in messages { try? await writer.send(msg) } }

    await MainActor.run {
      self.isClipboardSyncing = clipboardOn
      self.autoScreenOffEnabled = autoScreenOff
      self.controlQueue?.finish()
      self.controlQueue = queue
      self.eventView.controlSink = { queue.yield($0) }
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

    // Privacy preference — black out the device screen right after the first
    // frame so we don't surprise the user by displaying their lock screen.
    // Use setScreenPowerMode(0) to keep the virtual display rendering so the
    // Mac mirror stays alive while the phone panel is dark.
    // Skipped on session restart — the window already has its real screen state.
    if !isRestarting, autoScreenOff {
      try? await writer.send(.setScreenPowerMode(0))  // OFF — panel dark, display still rendering
      await MainActor.run {
        self.isScreenOff = true
        self.window?.toolbar?.validateVisibleItems()
      }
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

    // Wake screen on reconnect if already off — prevents deep sleep from re-applying screen-off
    if !isRestarting, autoScreenOff {
      let alreadyOff = await queryDeviceAsleep(serial: deviceSerial ?? "") ?? isScreenOff
      if alreadyOff { try? await writer.send(.setScreenPowerMode(2)); await MainActor.run { self.isScreenOff = false } }
      else { try? await writer.send(.setScreenPowerMode(0)); await MainActor.run { self.isScreenOff = true } }
    }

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
    let km = UHIDKeyboardManager { queue.yield($0) }
    await MainActor.run { self.uhidKeyboard = km; self.eventView.uhidKeyboard = km; km.create() }
  }

  // MARK: actions (wired from MirrorOverlayBar / window menu / keyboard)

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

  @objc private func wakeDevice() {
    if wakeIfAsleep() { return }
    // Use setScreenPowerMode(NORMAL) to properly wake the device screen
    isScreenOff = false
    window?.toolbar?.validateVisibleItems()
    Task {
      if let writer = await session.control {
        try? await writer.send(.setScreenPowerMode(2))  // NORMAL — wake screen
      }
    }
  }

  @objc private func sendBack() {
    Task {
      if let writer = await session.control {
        try? await writer.send(.backOrScreenOn(action: .down))
        try? await writer.send(.backOrScreenOn(action: .up))
      }
    }
  }

  @objc private func sendHome() {
    sendKey(action: .down, code: 3)   // KEYCODE_HOME
    sendKey(action: .up, code: 3)
  }

  @objc private func sendRecents() {
    sendKey(action: .down, code: 187) // KEYCODE_APP_SWITCH
    sendKey(action: .up, code: 187)
  }

  @objc private func expandNotifications() {
    Task {
      if let writer = await session.control {
        try? await writer.send(.expandNotificationPanel())
      }
    }
  }

  @objc private func volumeUp() {
    sendKey(action: .down, code: 24)  // KEYCODE_VOLUME_UP
    sendKey(action: .up, code: 24)
  }

  @objc private func volumeDown() {
    sendKey(action: .down, code: 25)  // KEYCODE_VOLUME_DOWN
    sendKey(action: .up, code: 25)
  }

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
    Task {
      for url in urls {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        if ext == "apk" || ext == "xapk" {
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
        } else {
          showToast(String(localized: "Sending \(name)…"), autoHide: false)
          do {
            let conn = try await adb.openSyncTransport(serial: serial)
            let sync = SyncSession(connection: conn)
            let remote = "/sdcard/Download/\(name)"
            try await sync.send(url, to: remote)
            try? await sync.quit()
            let escaped = remote.replacingOccurrences(of: "'", with: "'\\''")
            _ = try? await adb.shell("am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d 'file://\(escaped)'", serial: serial)
            showToast(String(localized: "Sent \(name) → Downloads"))
          } catch {
            log.error("File push failed for \(name): \(error.localizedDescription, privacy: .public)")
            showToast(String(localized: "Send failed: \(name)"))
          }
        }
      }
    }
  }

  @objc private func rotateDevice() {
    Task {
      if let writer = await session.control {
        try? await writer.send(.rotateDevice())
      }
    }
  }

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

  @objc private func toggleScreenOff() {
    if wakeIfAsleep() { return }
    // Flip to the *desired* state — the poller will reconcile if the device
    // doesn't match (e.g. user already unlocked manually).
    let turnOff = !isScreenOff
    isScreenOff = turnOff
    window?.toolbar?.validateVisibleItems()
    Task {
      if let writer = await session.control {
        // setScreenPowerMode: 0=OFF (panel dark, display still renders for mirror)
        //                     2=NORMAL (full wake)
        try? await writer.send(.setScreenPowerMode(turnOff ? 0 : 2))
      }
    }
  }

  /// Toggle "Stay On" — keeps the phone display lit and suppresses auto-off.
  /// Turning it off restores the auto-screen-off preference from Settings.
  @objc private func toggleStayOn() {
    isStayOn.toggle()
    if isStayOn {
      autoScreenOffEnabled = false
      isScreenOff = false
      Task {
        if let writer = await session.control {
          try? await writer.send(.setScreenPowerMode(2))  // NORMAL — wake screen
        }
      }
    } else {
      // Restore the user's auto-screen-off preference.
      let autoOff = UserDefaults.standard.object(forKey: "mirror.autoScreenOff") as? Bool ?? true
      autoScreenOffEnabled = autoOff
      if autoOff {
        isScreenOff = true
        Task {
          if let writer = await session.control {
            try? await writer.send(.setScreenPowerMode(0))  // OFF
          }
        }
      }
    }
    window?.toolbar?.validateVisibleItems()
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

  /// Poll the phone's real screen state via ADB so `isScreenOff` (and therefore
  /// the Sleep/Wake button label) always reflects reality — even when the user
  /// unlocks the device manually.
  private func startScreenStatePoller() {
    screenStatePoller?.invalidate()
    screenStatePoller = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
      guard let self, let serial = self.deviceSerial else { return }
      Task.detached { [weak self] in
        guard let self else { return }
        let queriedAt = Date()
        guard let actuallyOff = await self.queryDeviceAsleep(serial: serial) else { return }
        let wantsAutoOff = await self.autoScreenOffEnabled
        await MainActor.run {
          // A reading taken before the last wake request predates that wake.
          if (queriedAt > self.lastWakeRequest || !actuallyOff), self.isDeviceAsleep != actuallyOff {
            log.notice("phone \(actuallyOff ? "asleep" : "awake", privacy: .public)")
            self.isDeviceAsleep = actuallyOff
          }
          let changed = self.isScreenOff != actuallyOff
          if changed {
            self.isScreenOff = actuallyOff
            self.window?.toolbar?.validateVisibleItems()
          }
          // If autoScreenOff is on and the user just unlocked the phone,
          // re-apply screen-off so the phone doesn't stay lit.
          if wantsAutoOff, !actuallyOff {
            Task {
              if let writer = await self.session.control {
                try? await writer.send(.setScreenPowerMode(0))
              }
            }
          }
        }
      }
    }
  }

  /// `true` when the phone is asleep or dozing; a panel powered off by the mirror
  /// still counts as awake. `nil` when the state couldn't be read.
  private func queryDeviceAsleep(serial: String) async -> Bool? {
    do {
      let out = try await adb.shell("dumpsys power", serial: serial)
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
    isDeviceAsleep = false
    lastWakeRequest = Date()
    Task {
      guard let writer = await session.control else {
        log.error("wake skipped: no control channel")
        return
      }
      log.notice("waking phone from mirror input")
      // KEYCODE_WAKEUP rather than POWER: it can't put an already-awake phone to sleep.
      // If the mirror had the panel off, scrcpy-server turns it back off after the wake.
      try? await writer.send(.keycode(224, action: .down))
      try? await writer.send(.keycode(224, action: .up))
    }
    return true
  }

  @objc private func openFiles() {
    guard let serial = deviceSerial else { return }
    let device = Device(id: serial, model: session.deviceName, state: .online)
    SessionCoordinator.shared.openFiles(for: device)
  }

  @objc private func openDesktop() {
    guard let serial = deviceSerial else { return }
    let device = Device(id: serial, model: session.deviceName, androidSDK: 34, state: .online)
    Task { await SessionCoordinator.shared.openDesktop(for: device) }
  }

  private func sendKey(action: KeyEventAction, code: Int32) {
    Task {
      if let writer = await session.control {
        try? await writer.send(.keycode(code, action: action))
      }
    }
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
    popover.delegate = self

    let dismiss: () -> Void = { [weak popover] in popover?.performClose(nil) }
    let panel = MoreActionsPanel(
      state: MoreActionsPanel.State(
        isRecording: isRecording,
        isClipboardSyncing: isClipboardSyncing,
        isScreenOff: isScreenOff,
        isPinned: isPinned,
        audioOutput: audioOutput,
        isStayOn: isStayOn,
        currentFps: (UserDefaults.standard.object(forKey: "mirror.maxFps") as? Int) ?? 60
      ),
      onBack:       { [weak self] in dismiss(); self?.sendBack() },
      onHome:       { [weak self] in dismiss(); self?.sendHome() },
      onRecents:    { [weak self] in dismiss(); self?.sendRecents() },
      onNotifications: { [weak self] in dismiss(); self?.expandNotifications() },
      onVolUp:      { [weak self] in self?.volumeUp() },
      onVolDown:    { [weak self] in self?.volumeDown() },
      onFiles:      { [weak self] in dismiss(); self?.openFiles() },
      onDesktop:    { [weak self] in dismiss(); self?.openDesktop() },
      onScreenshot: { [weak self] in dismiss(); self?.takeScreenshot() },
      onRecord:     { [weak self] in dismiss(); self?.toggleRecord() },
      onRotate:     { [weak self] in dismiss(); self?.rotateDevice() },
      onClipboard:  { [weak self] in dismiss(); self?.toggleClipboardSync() },
      onScreenOff:  { [weak self] in dismiss(); self?.toggleScreenOff() },
      onWake:       { [weak self] in dismiss(); self?.wakeDevice() },
      onPin:        { [weak self] in dismiss(); self?.togglePin() },
      onCycleAudio: { [weak self] in dismiss(); self?.cycleAudioOutput() },
      onStayOn:     { [weak self] in dismiss(); self?.toggleStayOn() },
      onFpsChange:  { [weak self] fps in dismiss(); self?.changeFps(fps) },
      onSettings:   { dismiss() }
    )
    let hosting = NSHostingController(rootView: panel)
    popover.contentViewController = hosting
    popover.contentSize = hosting.view.fittingSize
    morePopover = popover

    // Keep chrome alive while popover is up (popoverDidClose re-arms hide).
    setChrome(revealed: true)
    chromeHideTimer?.invalidate()
    chromeHideTimer = nil
    popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
  }

  // MARK: chrome reveal — iPhone-Mirroring style

  private func handleMouseMoved(_ event: NSEvent) {
    guard let window = self.window else { return }
    let loc = event.locationInWindow
    let h = window.frame.height
    // Top ~80pt reveals chrome immediately; anywhere else inside the window
    // just keeps the existing hide timer running.
    if loc.y > h - 80 {
      setChrome(revealed: true)
    }
    scheduleHideChrome()
  }

  private func setChrome(revealed: Bool, animated: Bool = true) {
    chromeHideTimer?.invalidate()
    chromeHideTimer = nil
    if chromeRevealed == revealed { return }
    chromeRevealed = revealed
    guard let window else { return }
    let alpha: CGFloat = revealed ? 1.0 : 0.0
    let buttons: [NSButton?] = [
      window.standardWindowButton(.closeButton),
      window.standardWindowButton(.miniaturizeButton),
      window.standardWindowButton(.zoomButton),
    ]
    if animated {
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 0.18
        buttons.forEach { $0?.animator().alphaValue = alpha }
        overlayBar?.animator().alphaValue = alpha
      }
    } else {
      buttons.forEach { $0?.alphaValue = alpha }
      overlayBar?.alphaValue = alpha
    }
  }

  private func scheduleHideChrome() {
    // Don't fight the More popover — let popoverDidClose restart the timer.
    if let popover = morePopover, popover.isShown { return }
    chromeHideTimer?.invalidate()
    // Stays visible 2s after the last cursor activity. Any mouseMoved /
    // mouseDown / scroll resets this timer (see mouseMonitor in init), so as
    // long as the user is interacting, chrome stays put.
    chromeHideTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { [weak self] _ in
      Task { @MainActor in self?.setChrome(revealed: false) }
    }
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
      if let saved = savedWindowFrame() {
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
    let target = min(screenVisible.width, screenVisible.height) * 0.6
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
    guard let s = deviceSerial, let f = window?.frame else { return }
    UserDefaults.standard.set(["x": f.origin.x, "y": f.origin.y, "width": f.size.width, "height": f.size.height], forKey: "mirror.windowFrame.\(s)")
  }

  /// The frame saved when this phone's mirror window last closed, if it's still on a screen.
  private func savedWindowFrame() -> NSRect? {
    guard let s = deviceSerial,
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

// MARK: NSPopoverDelegate — re-arm chrome hide once More popover closes

extension MirrorWindowController: NSPopoverDelegate {
  func popoverDidClose(_ notification: Notification) {
    scheduleHideChrome()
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
    var isStayOn: Bool
    var currentFps: Int
  }

  let state: State
  let onBack: () -> Void
  let onHome: () -> Void
  let onRecents: () -> Void
  let onNotifications: () -> Void
  let onVolUp: () -> Void
  let onVolDown: () -> Void
  let onFiles: () -> Void
  let onDesktop: () -> Void
  let onScreenshot: () -> Void
  let onRecord: () -> Void
  let onRotate: () -> Void
  let onClipboard: () -> Void
  let onScreenOff: () -> Void
  let onWake: () -> Void
  let onPin: () -> Void
  let onCycleAudio: () -> Void
  let onStayOn: () -> Void
  let onFpsChange: (Int) -> Void
  /// Closes the panel; the Settings window itself opens through SwiftUI's action.
  let onSettings: () -> Void

  @Environment(\.openSettings) private var openSettings

  var audioLabel: String {
    switch state.audioOutput {
    case "mac":   return String(localized: "Mac")
    case "both":  return String(localized: "Both")
    case "phone": return String(localized: "Phone")
    default:      return String(localized: "Mute")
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
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
      Tile(symbol: "chevron.backward", label: String(localized: "Back"),    action: onBack)
      Tile(symbol: "circle",           label: String(localized: "Home"),    action: onHome)
      Tile(symbol: "square.stack",     label: String(localized: "Recents"), action: onRecents)
      Tile(symbol: "folder",           label: String(localized: "Files"),   action: onFiles)

      Tile(symbol: "display",          label: String(localized: "Desktop"), action: onDesktop)
      Tile(symbol: "camera",           label: String(localized: "Capture"), action: onScreenshot)
      Tile(symbol: state.isRecording ? "stop.circle.fill" : "record.circle",
           label: state.isRecording ? String(localized: "Stop") : String(localized: "Record"),
           tint: state.isRecording ? .red : nil,
           action: onRecord)
      Tile(symbol: "rotate.right",     label: String(localized: "Rotate"),  action: onRotate)

      Tile(symbol: state.isClipboardSyncing ? "doc.on.clipboard.fill" : "doc.on.clipboard",
           label: String(localized: "Clipboard"),
           tint: state.isClipboardSyncing ? .accentColor : nil,
           action: onClipboard)
      Tile(symbol: state.isScreenOff ? "moon.fill" : "moon",
           label: state.isScreenOff ? String(localized: "Wake") : String(localized: "Sleep"),
           tint: state.isScreenOff ? .yellow : nil,
           action: onScreenOff)
      Tile(symbol: audioSymbol, label: audioLabel, action: onCycleAudio)
      Tile(symbol: state.isPinned ? "pin.fill" : "pin",
           label: String(localized: "Pin"),
           tint: state.isPinned ? .accentColor : nil,
           action: onPin)

      Tile(symbol: state.isStayOn ? "sun.max.fill" : "sun.max",
           label: state.isStayOn ? String(localized: "Stay On") : String(localized: "Auto Off"),
           tint: state.isStayOn ? .orange : nil,
           action: onStayOn)
      ForEach([30, 60, 90, 120], id: \.self) { fps in
        Tile(symbol: "",
             label: "FPS",
             tint: state.currentFps == fps ? .accentColor : nil,
             action: { onFpsChange(fps) },
             text: "\(fps)")
      }

      Tile(symbol: "bell.badge",       label: String(localized: "Alerts"),  action: onNotifications)
      Tile(symbol: "speaker.plus",     label: String(localized: "Vol +"),   action: onVolUp)
      Tile(symbol: "speaker.minus",    label: String(localized: "Vol −"),   action: onVolDown)
      Tile(symbol: "power", label: String(localized: "Power"), action: onWake)
      Tile(symbol: "gearshape", label: String(localized: "Settings")) {
        onSettings()
        NSApp.activate()
        openSettings()
      }
    }
    .padding(12)
    .frame(width: 340)
  }
}

private struct Tile: View {
  let symbol: String
  let label: String
  var tint: Color? = nil
  let action: () -> Void
  /// When non-nil, render `text` instead of an SF Symbol image (e.g. FPS numbers).
  var text: String? = nil

  @State private var hovering = false

  var body: some View {
    Button(action: action) {
      VStack(spacing: 4) {
        Group {
          if let text {
            Text(text)
              .font(.system(size: 16, weight: .semibold, design: .rounded))
          } else {
            Image(systemName: symbol)
              .font(.system(size: 18, weight: .medium))
          }
        }
        .foregroundStyle(tint ?? .primary)
        .frame(width: 44, height: 44)
        .background(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(hovering ? Color.primary.opacity(0.18) : Color.primary.opacity(0.08))
        )
        Text(label)
          .font(.system(size: 10))
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovering = $0 }
  }
}

// MARK: MirrorOverlayBar — single ⋯ button that reveals the More popover on hover

/// A tiny dark pill with a "⋯" glyph that floats on the chrome strip above
/// the phone bezel.  Hovering reveals the More-actions popover (which now
/// also contains Files and Desktop).  Click also toggles the popover.
final class MirrorOverlayBar: NSView {
  /// Called when the user triggers the ⋯ button (hover or click).
  private let onMore: (NSView) -> Void

  /// Expose the button so the controller can anchor the popover for the ⌘. shortcut.
  private(set) var moreButton: NSButton?

  private var hoverTimer: Timer?
  private var hoverTracking: NSTrackingArea?

  // MARK: init

  init(onMore: @escaping (NSView) -> Void) {
    self.onMore = onMore
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerCurve = .continuous

    // --- dark pill background ---
    let barBg = NSView()
    barBg.wantsLayer = true
    barBg.layer?.backgroundColor = NSColor(white: 0.0, alpha: 0.85).cgColor
    barBg.layer?.cornerRadius = 14
    barBg.layer?.cornerCurve = .continuous
    addSubview(barBg)
    barBg.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      barBg.leadingAnchor.constraint(equalTo: leadingAnchor),
      barBg.trailingAnchor.constraint(equalTo: trailingAnchor),
      barBg.topAnchor.constraint(equalTo: topAnchor),
      barBg.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])

    // --- ⋯ button ---
    let symCfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
    let img = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: String(localized: "More"))?
      .withSymbolConfiguration(symCfg) ?? NSImage()
    let btn = NSButton(image: img, target: self, action: #selector(buttonTapped))
    btn.isBordered = false
    btn.bezelStyle = .smallSquare
    btn.contentTintColor = .white
    btn.toolTip = String(localized: "More")
    btn.imageScaling = .scaleProportionallyDown
    btn.setContentHuggingPriority(.required, for: .horizontal)
    self.moreButton = btn
    addSubview(btn)
    btn.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      btn.centerXAnchor.constraint(equalTo: centerXAnchor),
      btn.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])

    // Fixed pill size.
    widthAnchor.constraint(equalToConstant: 44).isActive = true
    heightAnchor.constraint(equalToConstant: 28).isActive = true
  }

  required init?(coder: NSCoder) { fatalError() }

  // MARK: hover tracking

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let t = hoverTracking { removeTrackingArea(t) }
    let t = NSTrackingArea(
      rect: .zero,
      options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(t)
    hoverTracking = t
  }

  override func mouseEntered(with event: NSEvent) {
    hoverTimer?.invalidate()
    hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
      guard let self, let btn = self.moreButton else { return }
      Task { @MainActor in self.onMore(btn) }
    }
  }

  override func mouseExited(with event: NSEvent) {
    hoverTimer?.invalidate()
    hoverTimer = nil
  }

  @objc private func buttonTapped() {
    guard let btn = moreButton else { return }
    onMore(btn)
  }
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
