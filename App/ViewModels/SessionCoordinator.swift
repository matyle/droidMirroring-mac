import Foundation
import AppKit
import ADBKit
import DeviceDiscovery
import ScrcpyClient
import MirrorEngine
import FusionEngine
import SharedModels
import os

private let log = Logger(subsystem: "com.droidmirroring.app", category: "coordinator")

/// Top-level glue between UI and engines. Owned by `DroidMirroringApp`.
///
/// Per-device state machine:
///   1. User picks a device → `startMirror`
///   2. We pick the largest active physical display (folded outer / unfolded inner)
///      and launch a scrcpy session pinned to its display_id
///   3. A compact display-ID probe watches for fold/unfold; on change we tear the session down and
///      relaunch on the new display_id. The mirror window stays open and just
///      re-receives the new size via `onDimensionsChanged` → auto-resize.
@MainActor
final class SessionCoordinator: ObservableObject {
  static let shared = SessionCoordinator()

  /// Best-effort synchronous cleanup invoked from the AppDelegate's
  /// `applicationShouldTerminate`. Stops every live mirror / fusion / files
  /// window in parallel so scrcpy-server's `cleanup=true` hook fires before we
  /// die, releasing any virtual displays on the device.
  func setPhoneScreenPreference(_ turnOff:Bool) {
    for controller in mirrorWindows.values {controller.requestPanel(on:!turnOff)}
  }

  func shutdownEverything() async {
    shuttingDown = true
    for task in cableChecks.values {task.cancel()}
    cableChecks.removeAll()
    routeLoss?.cancel()
    autoStart?.cancel()
    lostPhoneWatch?.invalidate()
    for poll in pollTasks.values { poll.cancel() }
    pollTasks.removeAll()
    await withTaskGroup(of: Void.self) { group in
      for (_, controller) in mirrorWindows {
        group.addTask { await controller.endSession() }
      }
      for (_, controller) in fusionWindows {
        group.addTask {
          if let f = await controller.fusion { await f.mirrorSession.stop() }
        }
      }
      for (serial, token) in freeformTokens {
        if let activator = freeformActivators[serial] {
          group.addTask { await activator.deactivate(token) }
        }
      }
    }
    mirrorWindows.removeAll()
    fusionWindows.removeAll()
    freeformTokens.removeAll()
    freeformActivators.removeAll()
  }

  private let adb = ADBClient()
  func sample(for serial:String) -> StreamMeter.Sample? {
    guard let session=mirrorWindows[serial]?.session, session.state == .streaming else {return nil}
    return session.meter.snapshot()
  }
  @Published private(set) var connected: [Device] = []
  @Published private(set) var busy = Set<String>()
  private var stopped = Set<String>()
  @Published private var mirrorWindows: [String: MirrorWindowController] = [:]
  private var filesWindows: [String: FilesWindowController] = [:]
  private var fusionWindows: [String: FusionAppWindowController] = [:]
  private var cameraWindows: [String: CameraWindowController] = [:]
  private var freeformActivators: [String: FreeformActivator] = [:]
  private var freeformTokens: [String: ActivationToken] = [:]
  private var restoringFreeformSerials: Set<String> = []
  private var activePanel: [String: (id: Int, width: Int, height: Int, rotation: Int)] = [:]
  private var pollTasks: [String: Task<Void, Never>] = [:]
  private var autoMirroredSerials: Set<String> = []
  private var automaticWireless=Set<String>()
  private var cableChecks=[String:Task<Void,Never>]()
  private var routeLoss: Task<Void,Never>?
  private var autoStart: Task<Void,Never>?
  private var shuttingDown = false
  @Published private(set) var needsUnlock=false
  /// Phones that cut USB data while locked (Samsung's `block_usb_lock`), noted at session start.
  private var blocksUsbWhenLocked: Set<String> = []
  /// A mirrored phone that vanished from adb while still plugged in.
  private var lostPhone: LostPhone?
  private var lostPhoneWatch: Timer?

  private struct LostPhone {
    let serial: String
    /// The waiting window asks to unlock the phone instead of saying nothing is connected.
    let blocksUsbWhenLocked: Bool
  }

  private var launchFallbacks: [String: LaunchFallback] = [:]

  /// Settings a device could not start with, found by `ScrcpyFallback` during this app run.
  private struct LaunchFallback: Equatable {
    var videoCodec: String?
    var audio: AudioFallback?
  }

  private struct AudioFallback: Equatable {
    /// The user's audio settings that failed; the fallback applies only while they are unchanged.
    let settings: AudioSettings
    let enabled: Bool
    let source: String?
  }

  private struct AudioSettings: Equatable {
    let output: String
    let source: String

    static var current: AudioSettings {
      let defaults = UserDefaults.standard
      return AudioSettings(
        output: defaults.string(forKey: "mirror.audioOutput") ?? "mac",
        source: defaults.string(forKey: "mirror.audioSource") ?? "auto"
      )
    }
  }

  private var trustedKey = "mirror.trustedDeviceSerials"
  private var trusted: Set<String> {
    get { Set(UserDefaults.standard.stringArray(forKey: trustedKey) ?? []) }
    set { UserDefaults.standard.set(Array(newValue), forKey: trustedKey) }
  }
  func trustDevice(_ s: String) { var x = trusted; x.insert(s); trusted = x }
  var hasActiveSession: Bool { !busy.isEmpty || !mirrorWindows.isEmpty || !fusionWindows.isEmpty || !cameraWindows.isEmpty }

  /// Called from the App on every DeviceMonitor publish. Opens Mirror for the
  /// first online device we haven't already auto-mirrored this session,
  /// provided the user hasn't disabled the auto-mirror preference.
  /// Also tears down Mirror/Files for devices that just disappeared, and
  /// toggles the "no device connected" placeholder window.
  func autoMirrorIfNeeded(devices: [Device]) {
    guard !shuttingDown else { return }
    routeLoss?.cancel()
    autoStart?.cancel()
    for task in cableChecks.values {task.cancel()}
    cableChecks.removeAll()
    let online = devices.filter { $0.state == .online }
    // USB may briefly disappear and re-enumerate on the same serial. The
    // existing controller already retries its stream; let it keep the window,
    // gestures, pinned metrics and chosen transport during that interval.
    if MirrorDiscovery.requiresGrace(online:online, activeSerials:Set(mirrorWindows.keys), stopped:stopped) {
      routeLoss = Task { [weak self] in
        do { try await Task.sleep(for:.milliseconds(1600)) } catch { return }
        guard !Task.isCancelled else { return }
        self?.applyRoutes(online)
      }
    } else {
      applyRoutes(online)
    }
  }

  private func applyRoutes(_ online:[Device]) {
    guard !shuttingDown else { return }
    connected = online.sorted { $0.transport == .usb && $1.transport != .usb }
    stopped.formIntersection(Set(online.map(\.phoneID)))
    let onlineSerials = Set(online.map(\.id))
    if let lost = lostPhone, onlineSerials.contains(lost.serial) {
      lostPhone = nil
    }

    // Reap zombies — when USB is unplugged the device drops out of the publish
    // list, but our Mirror controller still holds a frozen frame. Close it so
    // the Waiting placeholder can take over.
    for serial in Array(mirrorWindows.keys) where !onlineSerials.contains(serial) {
      log.notice("device \(serial) gone — closing Mirror")
      if USBPresence.isAttached(serial: serial) {
        let blocks = blocksUsbWhenLocked.contains(serial)
        lostPhone = LostPhone(serial: serial, blocksUsbWhenLocked: blocks)
      }
      guard let controller=mirrorWindows[serial] else { continue }
      let phone=controller.phoneID ?? serial
      controller.onWindowClose=nil
      detach(serial)
      controller.close()
      autoMirroredSerials.remove(serial)
      // The alternate link may already have been used earlier this session.
      for route in online where route.phoneID == phone {autoMirroredSerials.remove(route.id)}
      if busy.insert(phone).inserted {
        Task { [weak self] in
          await controller.endSession()
          self?.busy.remove(phone)
          self?.scheduleAutomaticMirror()
        }
      }
    }
    for serial in Array(filesWindows.keys) where !onlineSerials.contains(serial) {
      filesWindows[serial]?.close()
      filesWindows.removeValue(forKey: serial)
    }
    for key in Array(fusionWindows.keys) {
      let serial = String(key.split(separator: "|", maxSplits: 1).first ?? "")
      if !onlineSerials.contains(serial) {
        fusionWindows[key]?.close()
        fusionWindows.removeValue(forKey: key)
      }
    }
    restorePendingFreeformSettings(for: online)

    needsUnlock=lostPhone?.blocksUsbWhenLocked == true
    if let homeRoute, !onlineSerials.contains(homeRoute) {self.homeRoute=nil}
    watchLostPhone()
    for phone in automaticWireless { scheduleCableCheck(phone) }
    scheduleAutomaticMirror()
  }

  private func automaticCandidate() -> Device? {
    let enabled=UserDefaults.standard.object(forKey: "mirror.autoOnConnect") as? Bool ?? false
    guard !shuttingDown, enabled else { return nil }
    let activePhones=Set(mirrorWindows.values.compactMap { $0.phoneID })
    return MirrorDiscovery.candidate(routes:connected, trusted:trusted, active:activePhones,
      busy:busy, stopped:stopped, attempted:autoMirroredSerials)
  }

  private func scheduleAutomaticMirror() {
    guard let choice=automaticCandidate() else {return}
    autoStart?.cancel()
    autoStart=Task { [weak self] in
      // Allow a cable that is still authorizing to win over an earlier mDNS
      // announcement. Never preempt an established or manually selected link.
      if choice.transport == .wifi {
        do { try await Task.sleep(for:.milliseconds(450)) } catch {return}
      }
      guard !Task.isCancelled, let self, let device=self.automaticCandidate() else {return}
      self.autoStart=nil
      await self.startMirror(for:device,automatic:true)
    }
  }

  // Watch the physical port for the lock hint only. Killing the shared ADB
  // server on a missing route would disrupt Wi-Fi, file transfers and IDEs.
  private func watchLostPhone() {
    lostPhoneWatch?.invalidate()
    lostPhoneWatch = nil
    guard lostPhone?.blocksUsbWhenLocked == true else { return }
    lostPhoneWatch = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.checkLostPhone() }
    }
  }

  private func checkLostPhone() {
    guard let lost = lostPhone else { return }
    guard USBPresence.isAttached(serial: lost.serial) else {
      lostPhone = nil
      needsUnlock=false
      watchLostPhone()
      return
    }
  }

  /// Records whether the phone cuts USB data while locked (Samsung's `block_usb_lock`).
  private func noteUsbLockSetting(serial: String) async {
    let value = try? await adb.shell("settings get secure block_usb_lock", serial: serial)
    if value?.trimmingCharacters(in: .whitespacesAndNewlines) == "1" {
      blocksUsbWhenLocked.insert(serial)
    } else {
      blocksUsbWhenLocked.remove(serial)
    }
  }

  func active(for phone:String) -> Device? {
    connected.first { $0.phoneID == phone && mirrorWindows[$0.id] != nil }
  }

  private func scheduleCableCheck(_ phone:String) {
    guard !shuttingDown, automaticWireless.contains(phone), cableChecks[phone]==nil,
          let current=active(for:phone),
          MirrorDiscovery.recoveryCable(active:current,automaticallySelected:true,routes:connected,recording:false) != nil else {return}
    cableChecks[phone] = Task { [weak self] in
      do {try await Task.sleep(for:.seconds(3))} catch {return}
      guard let self, !Task.isCancelled else {return}
      self.cableChecks[phone]=nil
      guard !self.shuttingDown, !self.stopped.contains(phone),
            (UserDefaults.standard.object(forKey:"mirror.restoreUSB") as? Bool ?? true),
            let live=self.active(for:phone), live.id == current.id,
            let controller=self.mirrorWindows[live.id] else {return}
      if controller.recorder.isRecording || controller.isRestarting || self.busy.contains(phone) {
        self.scheduleCableCheck(phone)
        return
      }
      guard let cable=MirrorDiscovery.recoveryCable(active:live,
        automaticallySelected:self.automaticWireless.contains(phone),routes:self.connected,
        recording:controller.recorder.isRecording) else {return}
      await self.startMirror(for:cable,automatic:true)
      self.mirrorWindows[cable.id]?.showToast("已切换到 USB")
    }
  }

  private func detach(_ serial:String) {
    if let phone=mirrorWindows[serial]?.phoneID {
      cableChecks.removeValue(forKey:phone)?.cancel()
      automaticWireless.remove(phone)
    }
    PinnedStats.shared.hide(for:serial)
    pollTasks.removeValue(forKey:serial)?.cancel()
    activePanel.removeValue(forKey:serial)
    mirrorWindows.removeValue(forKey:serial)
  }

  // End only the mirror. Files, desktop apps and the ADB connection are independent.
  private func retire(_ device:Device) async {
    guard let controller=mirrorWindows[device.id] else {return}
    controller.onWindowClose=nil
    detach(device.id)
    controller.close()
    await controller.endSession()
  }

  func stopMirror(for device:Device) async {
    guard busy.insert(device.phoneID).inserted else {return}
    defer {busy.remove(device.phoneID)}
    stopped.insert(device.phoneID)
    await retire(device)
  }


  /// A keyboard focus change never switches transports or interrupts recording.
  func focusOrStart(_ device:Device) {
    if let active=active(for:device.phoneID),let controller=mirrorWindows[active.id] {
      if controller.window?.isMiniaturized==true {controller.window?.deminiaturize(nil)}
      controller.window?.makeKeyAndOrderFront(nil)
    } else {
      Task { [weak self] in
        guard let self,NSApp.isActive,connected.contains(where:{$0.id==device.id}) else {return}
        await startMirror(for:device)
      }
    }
  }

  func startMirror(for selected:Device,automatic:Bool=false) async {
    guard !shuttingDown else { return }
    let device=connected.first(where:{$0.id==selected.id}) ?? selected
    let phone=device.phoneID
    guard busy.insert(phone).inserted else {return}
    defer {busy.remove(phone)}
    stopped.remove(phone)
    if !automatic {
      automaticWireless.remove(phone)
      cableChecks.removeValue(forKey:phone)?.cancel()
    }
    let old=active(for:phone)
    if let old, old.id != device.id {
      guard let list=try? await adb.listDevices(), list.contains(where:{$0.id==device.id && $0.state == .online}) else {
        mirrorWindows[old.id]?.showToast("连接不可用，已保留原投屏")
        return
      }
      await retire(old)
    }
    autoMirroredSerials.insert(device.id)
    await launchMirror(device)
    if automatic && device.transport == .wifi, let controller=mirrorWindows[device.id] {
      automaticWireless.insert(phone)
      controller.showToast("当前使用 Wi-Fi")
      scheduleCableCheck(phone)
    }
    if let old, old.id != device.id, mirrorWindows[device.id]==nil,
       !stopped.contains(phone),connected.contains(where:{$0.id==old.id}) {
      await launchMirror(old)
    }
  }

  private func launchMirror(_ device:Device) async {
    trustDevice(device.id)
    if let existing = mirrorWindows[device.id] {
      existing.window?.makeKeyAndOrderFront(nil)
      return
    }
    let pick = try? await adb.pickActiveDisplay(serial: device.id)
    guard !shuttingDown, !stopped.contains(device.phoneID) else {return}
    let displayId = pick?.id ?? 0
    activePanel[device.id] = (
      id: displayId,
      width: pick?.width ?? 0,
      height: pick?.height ?? 0,
      rotation: pick?.rotation ?? 0
    )
    let controller: MirrorWindowController
    do {
      controller = try MirrorWindowController(deviceName: device.model.isEmpty ? device.id : device.model)
    } catch {
      NSAlert(error: error).runModal()
      return
    }
    controller.phoneID = device.phoneID
    controller.deviceSerial = device.id
    controller.onWindowClose = { [weak self, weak controller] in
      guard let self, let controller, self.mirrorWindows[device.id] === controller else {return}
      self.stopped.insert(device.phoneID)
      self.detach(device.id)
      if self.busy.insert(device.phoneID).inserted {
        Task { await controller.endSession(); self.busy.remove(device.phoneID) }
      }
    }
    mirrorWindows[device.id] = controller
    controller.showWindow(nil)

    let requested = launchOptions(for: device.id, displayId: displayId)
    var options = requested
    var attempts: [String] = []
    while true {
      do {
        try await launchSession(for: device, options: options, into: controller)
        guard mirrorWindows[device.id] === controller else {await controller.session.stop(); return}
        PinnedStats.shared.showIfPinned(device)
        rememberFallback(from: requested, to: options, for: device.id)
        if requested.audioEnabled && !options.audioEnabled { controller.showToast(Self.audioUnavailableText) }
        startActiveDisplayPolling(for: device)
        return
      } catch {
        guard mirrorWindows[device.id] === controller else { await controller.session.stop(); return }
        attempts.append("\(Self.describe(options)): \(error.localizedDescription)")
        // Tears down the failed server and its reverse forward; the next attempt
        // gets a fresh launcher with its own scid, port and forward.
        await controller.restorePanelBeforeStop(); await controller.session.stop()
        guard let launchError = error as? ScrcpyLaunchError,
              let next = ScrcpyFallback.nextOptions(after: launchError.failure, current: options)
        else { break }
        log.warning("mirror launch failed for \(device.id) (\(String(describing: launchError.failure), privacy: .public)), retrying with \(Self.describe(next), privacy: .public)")
        options = next
      }
    }

    log.error("mirror launch gave up for \(device.id): \(attempts.joined(separator: " | "), privacy: .public)")
    let alert = NSAlert()
    alert.messageText = "Failed to start Mirror"
    alert.informativeText = """
      Device: \(device.model.isEmpty ? device.id : device.model)
      SDK: \(device.androidSDK)
      Transport: \(device.transport.rawValue)

      Attempts:
      \(attempts.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n\n"))
      """
    alert.addButton(withTitle: "OK")
    alert.runModal()
    mirrorWindows[device.id]?.close()
    mirrorWindows[device.id] = nil
  }

  func openCamera(for device: Device) async {
    trustDevice(device.id)
    if let existing = cameraWindows[device.id] {
      existing.window?.makeKeyAndOrderFront(nil)
      return
    }
    let controller: CameraWindowController
    do {
      controller = try CameraWindowController(device: device)
    } catch {
      NSAlert(error: error).runModal()
      return
    }
    controller.onClose = { [weak self] in
      self?.cameraWindows.removeValue(forKey: device.id)
    }
    cameraWindows[device.id] = controller
    controller.showWindow(nil)
    do {
      try await controller.startStream()
    } catch {
      NSAlert(error: error).runModal()
      controller.close()
      cameraWindows.removeValue(forKey: device.id)
    }
  }

  @Published var homeRoute:String?
  var presentHome:(()->Void)?
  var homeDevice:Device? {connected.first(where:{$0.id==homeRoute}) ?? connected.first}
  func showHome() {
    if let device=homeDevice {
      browser(for:device).viewModel.selectedShortcut="home"
    }
    NSApp.activate(ignoringOtherApps:true)
    if let win = ShortcutRouter.shared.homeWindow, win.isVisible {
      win.makeKeyAndOrderFront(nil)
    } else {
      presentHome?()
    }
  }

  func browser(for device:Device)->FilesWindowController {
    if let existing=filesWindows[device.id] {return existing}
    let controller=FilesWindowController(device:device)
    filesWindows[device.id]=controller
    return controller
  }

  @discardableResult
  func openFiles(for device: Device) -> FilesWindowController {
    trustDevice(device.id)
    homeRoute=device.id
    NSApp.activate(ignoringOtherApps:true)
    if let win = ShortcutRouter.shared.homeWindow, win.isVisible {
      win.makeKeyAndOrderFront(nil)
    } else {
      presentHome?()
    }
    return browser(for:device)
  }

  // MARK: fusion mode

  func appCatalog() -> AppCatalog {
    AppCatalog(adb: adb)
  }

  /// Restore any leftover freeform global settings persisted from an earlier
  /// unclean disconnect (e.g. USB cable pulled while Desktop Mode was open).
  private func restorePendingFreeformSettings(for online: [Device]) {
    for device in online {
      let serial = device.id
      guard !fusionWindows.keys.contains(where: { $0.hasPrefix(serial + "|") }),
            !restoringFreeformSerials.contains(serial),
            FreeformSnapshotStore.shared.snapshot(for: serial) != nil else { continue }
      restoringFreeformSerials.insert(serial)
      let activator = freeformActivators[serial] ?? FreeformActivator(adb: adb)
      freeformActivators[serial] = activator
      Task { [weak self] in
        let restored = await activator.restorePendingIfNeeded(serial: serial)
        await MainActor.run {
          self?.restoringFreeformSerials.remove(serial)
          if restored {
            log.notice("Restored pending freeform settings for \(serial)")
          }
        }
      }
    }
  }

  /// Launch an installed Android app onto an existing virtual display (e.g.
  /// the Desktop Mode window's built-in app launcher).
  func launchAppOnVirtualDisplay(serial: String, packageName: String, displayId: Int) async throws {
    let resources = try ResourceLocator.scrcpyResources()
    let launcher = FusionLauncher(adb: adb, scrcpyResources: resources)
    try await launcher.launchApp(serial: serial, packageName: packageName, displayId: displayId)
  }

  /// Open a single Android desktop on a virtual display, no specific app forced.
  /// Used by the "Desktop Mode" button — the device shows whatever its launcher
  /// (Samsung DeX / Pixel / AOSP) puts on a secondary display.
  /// Desktop mode is mostly UI text, which smears at the phone mirror's bitrate.
  static let desktopVideoBitRate = 16_000_000

  /// Desktop display for a window on `screen`: 16:9, about 85% of the screen's width,
  /// in the screen's real pixels so the window can show it pixel for pixel, at a
  /// density that draws Android's UI at 3/4 of macOS size (1 dp = 0.75 pt).
  private static func desktopDisplay(on screen: NSScreen?) -> (size: CGSize, dpi: Int) {
    let scale = screen?.backingScaleFactor ?? 2
    let visible = screen?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
    // 120pt of height is left for the window's title bar, toolbar and status footer.
    let widthPoints = min(visible.width * 0.85, (visible.height - 120) * 16 / 9)
    // Multiples of 16 keep hardware encoders happy.
    let width = Int(widthPoints * scale) / 16 * 16
    let height = width * 9 / 16 / 16 * 16
    return (CGSize(width: width, height: height), Int((120 * scale).rounded()))
  }

  func openDesktop(for device: Device) async {
    trustDevice(device.id)
    let pseudoApp = InstalledApp(packageName: "desktop", label: "Desktop", iconPNG: nil)
    let key = fusionKey(serial: device.id, packageName: pseudoApp.packageName)
    if let existing = fusionWindows[key] {
      existing.window?.makeKeyAndOrderFront(nil)
      return
    }
    do {
      let activator = freeformActivators[device.id] ?? FreeformActivator(adb: adb)
      freeformActivators[device.id] = activator
      if freeformTokens[device.id] == nil {
        freeformTokens[device.id] = try await activator.activate(serial: device.id)
      }

      let controller = try FusionAppWindowController(appLabel: "Desktop — \(device.model.isEmpty ? device.id : device.model)")
      controller.deviceSerial = device.id
      controller.onClose = { [weak self] in
        Task { @MainActor in
          await self?.fusionWindowDidClose(deviceSerial: device.id, packageName: pseudoApp.packageName)
        }
      }
      fusionWindows[key] = controller
      controller.showWindow(nil)

      let renderer = controller.renderer
      let resources = try ResourceLocator.scrcpyResources()
      let launcher = FusionLauncher(adb: adb, scrcpyResources: resources)
      let display = Self.desktopDisplay(on: controller.window?.screen ?? NSScreen.main)
      let session = try await launcher.openDesktop(
        serial: device.id,
        size: display.size,
        dpi: display.dpi,
        // H.265 whatever the Mirror codec setting: at desktop sizes the Mac decodes H.264 at
        // ~100 ms a frame and falls behind (H.265: ~5 ms). Only a phone that already needed the
        // H.264 fallback gets H.264, since it can't encode H.265 at all.
        videoCodec: launchFallbacks[device.id]?.videoCodec ?? "h265",
        videoBitRate: Self.desktopVideoBitRate,
        frameSink: { pixelBuffer, _ in
          renderer.render(pixelBuffer: pixelBuffer)
        }
      )
      await controller.attach(session)
    } catch {
      NSAlert(error: error).runModal()
      fusionWindows[key]?.close()
      fusionWindows[key] = nil
    }
  }

  /// Launch one Android app into its own borderless window. Activates the
  /// device-wide freeform settings on first launch per-session; the snapshot
  /// is restored when the last Fusion window for that device closes.
  func launchFusionApp(for device: Device, app: InstalledApp, size: CGSize = CGSize(width: 2560, height: 1440), dpi: Int = 160) async {
    trustDevice(device.id)
    let key = fusionKey(serial: device.id, packageName: app.packageName)
    if let existing = fusionWindows[key] {
      existing.window?.makeKeyAndOrderFront(nil)
      return
    }
    do {
      let activator = freeformActivators[device.id] ?? FreeformActivator(adb: adb)
      freeformActivators[device.id] = activator
      if freeformTokens[device.id] == nil {
        freeformTokens[device.id] = try await activator.activate(serial: device.id)
      }

      let controller = try FusionAppWindowController(appLabel: app.label)
      controller.deviceSerial = device.id
      controller.onClose = { [weak self] in
        Task { @MainActor in
          await self?.fusionWindowDidClose(deviceSerial: device.id, packageName: app.packageName)
        }
      }
      fusionWindows[key] = controller
      controller.showWindow(nil)

      let renderer = controller.renderer
      let resources = try ResourceLocator.scrcpyResources()
      let launcher = FusionLauncher(adb: adb, scrcpyResources: resources)
      let session = try await launcher.launch(
        packageName: app.packageName,
        serial: device.id,
        size: size,
        dpi: dpi,
        frameSink: { pixelBuffer, _ in
          renderer.render(pixelBuffer: pixelBuffer)
        }
      )
      await controller.attach(session)
    } catch {
      NSAlert(error: error).runModal()
      fusionWindows[key]?.close()
      fusionWindows[key] = nil
    }
  }

  private func fusionWindowDidClose(deviceSerial: String, packageName: String) async {
    let key = fusionKey(serial: deviceSerial, packageName: packageName)
    fusionWindows.removeValue(forKey: key)
    // When the last Fusion window for this device closes, restore the global settings.
    let stillOpen = fusionWindows.keys.contains { $0.hasPrefix(deviceSerial + "|") }
    if !stillOpen,
       let token = freeformTokens.removeValue(forKey: deviceSerial),
       let activator = freeformActivators[deviceSerial] {
      await activator.deactivate(token)
    }
  }

  private func fusionKey(serial: String, packageName: String) -> String {
    "\(serial)|\(packageName)"
  }

  func disconnectWirelessDevice(for device: Device) async {
    guard device.transport == .wifi else { return }
    WirelessLink.shared.pause(device)
    if mirrorWindows[device.id] != nil {await stopMirror(for:device)}
    for key in fusionWindows.keys.filter({ $0.hasPrefix(device.id + "|") }) { fusionWindows[key]?.close(); fusionWindows[key] = nil }
    if let t = freeformTokens.removeValue(forKey: device.id), let a = freeformActivators[device.id] { await a.deactivate(t) }
    filesWindows[device.id]?.close(); filesWindows.removeValue(forKey: device.id); autoMirroredSerials.remove(device.id)
    let client=ResourceLocator.wirelessClient()
    for route in WirelessLink.shared.aliases(for:device)+[device] {
      do {
        if let endpoint=WirelessEndpoint.parse(route.id) {
          try await client.disconnect(host:endpoint.host,port:endpoint.port)
        } else {
          try await client.disconnectService(route.id)
        }
      } catch {log.error("disconnect error: \(error)")}
    }
  }

  // MARK: launch / relaunch

  /// Options for a mirror launch on `serial`: the user's Settings, with any
  /// fallback that a previous launch on this device needed.
  private func launchOptions(for serial: String, displayId: Int) -> ScrcpyOptions {
    // Pull video knobs from Settings so the user can dial heat ↔ smoothness.
    // Defaults match ScrcpyOptions: 4 Mbps / 30 fps / h265 — gentle on the
    // device's hardware encoder, which is the dominant heat source.
    let defaults = UserDefaults.standard
    let isWifi = serial.contains(":") || serial.contains("._adb")
      || connected.first(where: { $0.id == serial })?.transport == .wifi
    let configuredCodec = defaults.string(forKey: "mirror.codec")
    let codec = configuredCodec ?? (serial.hasPrefix("emulator-") ? "h264" : "h265")
    let defaultBitrate = isWifi ? 3 : 8
    let defaultMaxEdge = isWifi ? 1280 : 0
    let bitrateMbps = (defaults.object(forKey: "mirror.bitrate") as? Int) ?? defaultBitrate
    let maxFps = (defaults.object(forKey: "mirror.maxFps") as? Int) ?? 60
    let audio = AudioSettings.current
    let fallback = launchFallbacks[serial]
    let audioFallback = fallback?.audio.flatMap { $0.settings == audio ? $0 : nil }
    let wantsAudio = (audio.output == "mac" || audio.output == "both") && (audioFallback?.enabled ?? true)
    let wantsDup = audio.output == "both"
    let resolvedSource: String? = {
      if wantsDup { return "playback" }
      return audio.source == "auto" ? audioFallback?.source : audio.source
    }()

    return ScrcpyOptions(
      videoBitRate: bitrateMbps * 1_000_000,
      maxFps: maxFps,
      videoCodec: fallback?.videoCodec ?? codec,
      audioCodec: "opus",
      audioEnabled: wantsAudio,
      audioSource: resolvedSource,
      audioDup: wantsDup,
      controlEnabled: true,
      maxSize: (defaults.object(forKey:"mirror.maxEdge") as? Int) ?? defaultMaxEdge,
      displayId: displayId
    )
  }

  /// Keeps codec / audio fallbacks for relaunches on this device (rotation,
  /// fold, audio-output change), which would otherwise hit the same failure.
  private func rememberFallback(from requested: ScrcpyOptions, to used: ScrcpyOptions, for serial: String) {
    var fallback = launchFallbacks[serial] ?? LaunchFallback()
    if used.videoCodec != requested.videoCodec { fallback.videoCodec = used.videoCodec }
    if requested.audioEnabled, !used.audioEnabled || used.audioSource != requested.audioSource {
      fallback.audio = AudioFallback(settings: .current, enabled: used.audioEnabled, source: used.audioSource)
    }
    if fallback != LaunchFallback() {
      launchFallbacks[serial] = fallback
      log.notice("mirror on \(serial) uses fallback \(Self.describe(used), privacy: .public)")
    }
  }

  private static var audioUnavailableText: String {
    String(localized: "Phone audio can't be captured — mirroring video only")
  }

  /// Handles phone audio failing while the picture may already be up: relaunches with the next
  /// audio fallback, or tells the user there is no sound when none is left.
  func audioDisabled(in controller: MirrorWindowController, options: ScrcpyOptions, error: AudioDisabledError) async {
    guard let serial = controller.deviceSerial, mirrorWindows[serial] === controller,
          let next = ScrcpyFallback.nextOptions(after: .audio, current: options) else { return }
    rememberFallback(from: options, to: next, for: serial)
    // The video stream drops too; `reconnectMirror` relaunches with the remembered fallback.
    if error.serverStops { return }
    guard next.audioEnabled, !controller.recorder.isRecording else {
      controller.showToast(Self.audioUnavailableText)
      return
    }
    let phone = controller.phoneID ?? serial
    while busy.contains(phone) || controller.isRestarting || reconnectingSerials.contains(serial) {
      try? await Task.sleep(nanoseconds: 200_000_000)
      guard mirrorWindows[serial] === controller else { return }
    }
    controller.isRestarting = true
    await restartMirror(for: serial)
  }

  private static func describe(_ options: ScrcpyOptions) -> String {
    "\(options.videoCodec), audio \(options.audioEnabled ? options.audioSource ?? "on" : "off"), display \(options.displayId)"
  }

  private func launchSession(
    for device: Device,
    options: ScrcpyOptions,
    into controller: MirrorWindowController
  ) async throws {
    let resources = try ResourceLocator.scrcpyResources()
    let launcher = ScrcpyServerLauncher(adb: adb, serial: device.id, resources: resources)
    var options = options
    let keepAwake = UserDefaults.standard.object(forKey: "mirror.keepAwake") as? Bool ?? true
    if keepAwake, await prepareKeepAwake(serial: device.id) {
      options.screenOffTimeoutMs = Self.keepAwakeScreenOffTimeoutMs
    }
    if connected.contains(where:{$0.id == device.id && $0.transport == .usb}) {
      await noteUsbLockSetting(serial: device.id)
    }
    guard !shuttingDown, mirrorWindows[device.id] === controller else {throw CancellationError()}
    try await controller.session.start(launcher: launcher, options: options)
    guard !shuttingDown, mirrorWindows[device.id] === controller else {
      await controller.session.stop()
      throw CancellationError()
    }
    await controller.bindControl()
    guard !shuttingDown, mirrorWindows[device.id] === controller else {throw CancellationError()}
    await hideOnScreenKeyboardWhileMirroring(serial: device.id)
  }

  // MARK: on-screen keyboard

  /// The mirror's virtual keyboard counts as a physical keyboard, which hides the on-screen
  /// one only while `show_ime_with_hard_keyboard` is 0. Holds it at 0; a watcher on the phone
  /// restores the phone's value 10 s after the last scrcpy-server exits, even if the Mac is gone.
  private func hideOnScreenKeyboardWhileMirroring(serial: String) async {
    do {
      _ = try await adb.shell(Self.holdOnScreenKeyboardHiddenScript, serial: serial)
    } catch {
      log.error("on-screen keyboard left as is on \(serial): \(error)")
    }
  }

  /// While the saved-value file exists it holds the value to restore (it survives a reboot).
  /// `[.]` keeps pgrep from matching its own command line; the closing wait lets the watcher
  /// `setsid` before adbd kills the script's process group.
  private static let holdOnScreenKeyboardHiddenScript = """
    f=/data/local/tmp/droidmirroring-show-ime-with-hard-keyboard
    w=$f.watcher
    if [ ! -e $f ]; then
      v=$(settings get secure show_ime_with_hard_keyboard)
      if [ "$v" = 0 ] || [ "$v" = null ]; then exit 0; fi
      echo "$v" > $f
    fi
    settings put secure show_ime_with_hard_keyboard 0
    if [ -s $w ] && kill -0 "$(cat $w)" 2>/dev/null; then exit 0; fi
    rm -f $w
    setsid nohup sh -c '
      echo $$ > '$w'
      idle=0
      while [ $idle -lt 5 ]; do
        sleep 2
        if pgrep -f "genymobile[.]scrcpy[.]Server" > /dev/null; then idle=0; else idle=$((idle + 1)); fi
      done
      settings put secure show_ime_with_hard_keyboard "$(cat '$f')"
      rm -f '$f' '$w'
    ' < /dev/null > /dev/null 2>&1 &
    i=0
    while [ ! -s $w ] && [ $i -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
    """

  // MARK: keep awake

  /// `screen_off_timeout` (ms) held on the phone while mirroring: 24 days. No settings
  /// screen offers this value, so finding it on a phone at launch means an earlier
  /// session's restore never ran (e.g. the phone rebooted mid-mirror).
  static let keepAwakeScreenOffTimeoutMs = 2_073_600_000
  /// Kept on the phone itself so any later launch can undo a leftover, even after a
  /// wireless serial (ip:port) changes.
  private static let savedScreenOffTimeoutPath = "/data/local/tmp/droidmirroring-screen-off-timeout"

  /// Saves the phone's own screen-off timeout, or first restores the saved one if an
  /// earlier session left `keepAwakeScreenOffTimeoutMs` behind. Returns `false` when
  /// there is no real value for scrcpy-server to restore at the end, in which case
  /// the setting must be left alone.
  private func prepareKeepAwake(serial: String) async -> Bool {
    func readInt(_ command: String) async throws -> Int? {
      Int(try await adb.shell(command, serial: serial).trimmingCharacters(in: .whitespacesAndNewlines))
    }
    let path = Self.savedScreenOffTimeoutPath
    let readTimeout = "settings get system screen_off_timeout"
    do {
      var reading = try await readInt(readTimeout)
      // On a relaunch the previous session's cleanup restores the phone's value a moment
      // after the stop; wait for it so its late write can't overwrite the new session's.
      var polls = 0
      while reading == Self.keepAwakeScreenOffTimeoutMs, polls < 10 {
        try await Task.sleep(nanoseconds: 200_000_000)
        reading = try await readInt(readTimeout)
        polls += 1
      }
      guard let current = reading else {
        log.error("keep-awake off for \(serial): screen_off_timeout is not a number")
        return false
      }
      if current != Self.keepAwakeScreenOffTimeoutMs {
        _ = try await adb.shell("echo \(current) > \(path)", serial: serial)
        return true
      }
      guard let saved = try await readInt("cat \(path)") else {
        log.error("keep-awake off for \(serial): leftover screen_off_timeout and no saved value to restore")
        return false
      }
      _ = try await adb.shell("settings put system screen_off_timeout \(saved)", serial: serial)
      log.notice("restored leftover screen_off_timeout on \(serial) to \(saved) ms")
      return true
    } catch {
      log.error("keep-awake off for \(serial): \(error)")
      return false
    }
  }

  /// Tear down and re-launch the scrcpy session for `serial` without closing
  /// the mirror window.  Used when a runtime setting (audio output mode)
  /// changes and requires a new server-side configuration.  The controller's
  /// `isRestarting` flag is set by the caller so `bindControl()` can skip
  /// one-shot initialisation (auto-screen-off, audio mute, clipboard reset).
  func restartMirror(for serial: String) async {
    guard let controller = mirrorWindows[serial] else { return }
    pollTasks[serial]?.cancel()
    pollTasks[serial] = nil
    let displayId = activePanel[serial]?.id ?? 0

    let device = Device(
      id: serial,
      model: await controller.session.deviceName,
      state: .online
    )

    await controller.restorePanelBeforeStop(); await controller.session.stop()

    do {
      try await launchSession(for: device, options: launchOptions(for: serial, displayId: displayId), into: controller)
      startActiveDisplayPolling(for: device)
      log.notice("session restarted for \(serial)")
    } catch {
      log.error("restart failed for \(serial): \(error)")
      controller.isRestarting = false
      guard mirrorWindows[serial] === controller else {return}
      detach(serial)
      controller.close()
    }
  }

  /// Automatically retry mirroring after an unexpected stream drop (Wi-Fi hiccup
  /// or brief USB glitch) without closing the user's window.
  private var reconnectingSerials: Set<String> = []

  func reconnectMirror(for serial: String, reason: String) async {
    guard !reconnectingSerials.contains(serial) else { return }
    guard let controller = mirrorWindows[serial], !controller.isRestarting else { return }
    reconnectingSerials.insert(serial)
    defer { reconnectingSerials.remove(serial) }

    log.warning("unexpected disconnect for \(serial): \(reason, privacy: .public); attempting auto-reconnect")
    pollTasks[serial]?.cancel()
    pollTasks[serial] = nil

    let delays: [UInt64] = [1_000_000_000, 2_000_000_000, 4_000_000_000]
    for (idx, delay) in delays.enumerated() {
      guard mirrorWindows[serial] === controller else { return }
      controller.showToast(String(localized: "Connection lost — reconnecting (\(idx + 1)/\(delays.count))…"), autoHide: false)
      try? await Task.sleep(nanoseconds: delay)
      guard mirrorWindows[serial] === controller else { return }

      // Wait until the device is actually visible to adb before relaunching.
      let online = (try? await adb.listDevices())?.contains(where: { $0.id == serial && $0.state == .online }) ?? false
      guard online else { continue }

      let displayId = activePanel[serial]?.id ?? 0
      let device = Device(id: serial, model: await controller.session.deviceName, state: .online)
      controller.isRestarting = true
      await controller.restorePanelBeforeStop(); await controller.session.stop()
      let options = launchOptions(for: serial, displayId: displayId)
      do {
        try await launchSession(for: device, options: options, into: controller)
        // A drop during the launch is not reported again while this loop runs.
        guard controller.session.state == .streaming else { continue }
        startActiveDisplayPolling(for: device)
        let lostAudio = launchFallbacks[serial]?.audio.map { $0.settings == .current && !$0.enabled } ?? false
        controller.showToast(lostAudio ? Self.audioUnavailableText : String(localized: "Reconnected"))
        log.notice("auto-reconnected \(serial) on attempt \(idx + 1)")
        return
      } catch {
        controller.isRestarting = false
        // `.unknown` is usually the link dropping again, not a setting the phone rejects.
        if let launchError = error as? ScrcpyLaunchError, launchError.failure != .unknown,
           let next = ScrcpyFallback.nextOptions(after: launchError.failure, current: options) {
          rememberFallback(from: options, to: next, for: serial)
        }
        log.warning("reconnect attempt \(idx + 1) failed for \(serial): \(error.localizedDescription, privacy: .public)")
      }
    }

    if mirrorWindows[serial] === controller {
      controller.showToast(String(localized: "Disconnected — reconnect your phone to resume"), autoHide: false)
    }
  }

  // MARK: fold/unfold polling

  private func startActiveDisplayPolling(for device: Device) {
    pollTasks[device.id]?.cancel()
    log.notice("starting display poll for \(device.id)")
    pollTasks[device.id] = Task { [weak self] in
      guard let self else { return }
      var tick = 0
      var interval = 6
      while !Task.isCancelled {
        do {try await Task.sleep(for:.seconds(interval))} catch {return}
        guard let controller=self.mirrorWindows[device.id], !controller.isRestarting,
              controller.session.state == .streaming else { continue }
        // Scrcpy transmits rotation/resize inline. Avoid the expensive full
        // window dump every second on ordinary single-display handsets.
        guard let ids=try? await self.adb.shell(MirrorDiscovery.displayIDQuery, serial:device.id),
              !Task.isCancelled, self.mirrorWindows[device.id] === controller else {continue}
        let multiple=ids.split(whereSeparator: \.isWhitespace).count > 1
        interval = multiple ? 2 : 6
        guard MirrorDiscovery.requiresPanelCheck(ids,current:self.activePanel[device.id]?.id) else {continue}
        tick += 1
        await self.checkActiveDisplay(for: device, tick: tick)
      }
      log.notice("poll task ended for \(device.id)")
    }
  }

  /// Manually trigger a re-pick — wired to Cmd+R from the mirror window. Also
  /// useful as a fallback if our poller fails to catch a fold/rotation event.
  func refreshActiveDisplay(for device: Device) async {
    log.notice("manual refresh for \(device.id)")
    await checkActiveDisplay(for: device, tick: -1, force: true)
  }

  private func checkActiveDisplay(for device: Device, tick: Int, force: Bool = false) async {
    guard let controller = mirrorWindows[device.id] else {
      log.notice("tick \(tick): no controller — stopping poll")
      return
    }
    let displays: [DisplayInfo]
    do {
      displays = try await adb.physicalDisplays(serial: device.id)
    } catch {
      log.error("tick \(tick): physicalDisplays error: \(error)")
      return
    }
    let ranked = displays.sorted { a, b in
      if a.state.rank != b.state.rank { return a.state.rank > b.state.rank }
      return a.area > b.area
    }
    let current = activePanel[device.id]
    guard !Task.isCancelled, mirrorWindows[device.id] === controller, let pick = ranked.first else { return }

    guard !controller.isRestarting, !reconnectingSerials.contains(device.id),
          force || current?.id != pick.id else {return}
    controller.isRestarting = true
    log.notice("PANEL CHANGED -> id=\(pick.id) \(pick.width)x\(pick.height) rot=\(pick.rotation)")
    activePanel[device.id] = (id: pick.id, width: pick.width, height: pick.height, rotation: pick.rotation)
    await controller.restorePanelBeforeStop(); await controller.session.stop()
    do {
      try await launchSession(for: device, options: launchOptions(for: device.id, displayId: pick.id), into: controller)
      log.notice("relaunch OK id=\(pick.id) \(pick.width)x\(pick.height)")
    } catch {
      controller.isRestarting = false
      guard mirrorWindows[device.id] === controller, !Task.isCancelled else {return}
      log.error("relaunch failed: \(error)")
      // A retry cancels its old poller. Run it in its own task so backoff
      // sleeps are not cancelled by the poller shutting down.
      Task { [weak self, weak controller] in
        guard let self, let controller, self.mirrorWindows[device.id] === controller else {return}
        await self.reconnectMirror(for:device.id,reason:"display switch failed")
      }
    }
  }

  // MARK: troubleshooting

  /// Force-remove leftover scrcpy-server jars from all connected devices.
  func cleanupScrcpyServers() async throws {
    let devices = try await adb.listDevices()
    let online = devices.filter { $0.state == .online }
    guard !online.isEmpty else {
      throw DroidMirroringError.deviceNotFound("No online devices found")
    }
    for device in online {
      try await adb.shell("rm -f /data/local/tmp/scrcpy-server*.jar", serial: device.id)
      log.notice("cleaned scrcpy-server on \(device.id)")
    }
  }
}

enum ResourceLocator {
  static func scrcpyResources() throws -> ScrcpyServerLauncher.Resources {
    let bundle = Bundle.main
    guard let jar = bundle.url(forResource: "scrcpy-server", withExtension: "jar")
            ?? bundle.url(forResource: "scrcpy-server-v\(ScrcpyServerVersion.current)", withExtension: "jar")
    else {
      throw DroidMirroringError.scrcpyProtocol("scrcpy-server.jar not bundled — run scripts/fetch-scrcpy-server.sh")
    }
    let adb = bundle.url(forResource: "adb", withExtension: nil) ?? URL(fileURLWithPath: "/usr/local/bin/adb")
    return .init(serverJar: jar, adbBinary: adb)
  }

  static func wirelessClient() -> ADBWirelessClient {
    let adb = Bundle.main.url(forResource: "adb", withExtension: nil) ?? URL(fileURLWithPath: "/usr/local/bin/adb")
    return ADBWirelessClient(adbBinary: adb)
  }
}
