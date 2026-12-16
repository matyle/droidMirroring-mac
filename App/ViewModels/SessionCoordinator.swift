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
///   3. A 1.5s poll watches for fold/unfold; on change we tear the session down and
///      relaunch on the new display_id. The mirror window stays open and just
///      re-receives the new size via `onDimensionsChanged` → auto-resize.
@MainActor
final class SessionCoordinator: ObservableObject {
  static let shared = SessionCoordinator()

  /// Best-effort synchronous cleanup invoked from the AppDelegate's
  /// `applicationShouldTerminate`. Stops every live mirror / fusion / files
  /// window in parallel so scrcpy-server's `cleanup=true` hook fires before we
  /// die, releasing any virtual displays on the device.
  func shutdownEverything() async {
    await withTaskGroup(of: Void.self) { group in
      for (_, controller) in mirrorWindows {
        group.addTask { await controller.session.stop() }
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
  private var mirrorWindows: [String: MirrorWindowController] = [:]
  private var filesWindows: [String: FilesWindowController] = [:]
  private var fusionWindows: [String: FusionAppWindowController] = [:]
  private var cameraWindows: [String: CameraWindowController] = [:]
  private var freeformActivators: [String: FreeformActivator] = [:]
  private var freeformTokens: [String: ActivationToken] = [:]
  private var activePanel: [String: (id: Int, width: Int, height: Int, rotation: Int)] = [:]
  private var pollTasks: [String: Task<Void, Never>] = [:]
  private var autoMirroredSerials: Set<String> = []
  private var waitingController: WaitingMirrorWindowController?
  /// Phones that cut USB data while locked (Samsung's `block_usb_lock`), noted at session start.
  private var blocksUsbWhenLocked: Set<String> = []
  /// A mirrored phone that vanished from adb while still plugged in.
  private var lostPhone: LostPhone?
  private var lostPhoneWatch: Timer?

  private struct LostPhone {
    let serial: String
    /// The waiting window asks to unlock the phone instead of saying nothing is connected.
    let blocksUsbWhenLocked: Bool
    var nextAdbRestart: Date
    var restartBackoff: TimeInterval
  }

  private var launchFallbacks: [String: LaunchFallback] = [:]

  /// Settings a device could not start with, found by `ScrcpyFallback` during this app run.
  private struct LaunchFallback: Equatable {
    var videoCodec: String?
    var audioDisabled = false
  }

  private var trustedKey = "mirror.trustedDeviceSerials"
  private var trusted: Set<String> {
    get { Set(UserDefaults.standard.stringArray(forKey: trustedKey) ?? []) }
    set { UserDefaults.standard.set(Array(newValue), forKey: trustedKey) }
  }
  func trustDevice(_ s: String) { var x = trusted; x.insert(s); trusted = x }
  var hasActiveSession: Bool { !mirrorWindows.isEmpty || !fusionWindows.isEmpty }

  /// Called from the App on every DeviceMonitor publish. Opens Mirror for the
  /// first online device we haven't already auto-mirrored this session,
  /// provided the user hasn't disabled the auto-mirror preference.
  /// Also tears down Mirror/Files for devices that just disappeared, and
  /// toggles the "no device connected" placeholder window.
  func autoMirrorIfNeeded(devices: [Device]) {
    let online = devices.filter { $0.state == .online }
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
        log.notice("device \(serial) still on USB (block_usb_lock=\(blocks)) — will restart adb to find it again")
        lostPhone = LostPhone(serial: serial, blocksUsbWhenLocked: blocks,
                              nextAdbRestart: Date().addingTimeInterval(3), restartBackoff: 5)
      }
      mirrorWindows[serial]?.close()
      mirrorWindows.removeValue(forKey: serial)
      pollTasks[serial]?.cancel()
      pollTasks.removeValue(forKey: serial)
      activePanel.removeValue(forKey: serial)
      autoMirroredSerials.remove(serial)
    }
    for serial in Array(filesWindows.keys) where !onlineSerials.contains(serial) {
      filesWindows[serial]?.close()
      filesWindows.removeValue(forKey: serial)
    }

    syncWaitingWindow(hasOnlineDevice: !online.isEmpty)

    let autoEnabled = UserDefaults.standard.object(forKey: "mirror.autoOnConnect") as? Bool ?? true
    guard autoEnabled else { return }
    let known = trusted
    for device in online {
      if mirrorWindows[device.id] != nil { continue }
      if autoMirroredSerials.contains(device.id) { continue }
      if !known.contains(device.id) { continue }
      autoMirroredSerials.insert(device.id)
      Task { await startMirror(for: device) }
      break
    }
  }

  /// Shows the placeholder when no device is connected; hides it when a
  /// real Mirror is about to take over the foreground. Safe to call repeatedly.
  func syncWaitingWindow(hasOnlineDevice: Bool) {
    let had = waitingController != nil
    log.notice("syncWaiting hasOnlineDevice=\(hasOnlineDevice) hadWaiting=\(had) mirrorCount=\(self.mirrorWindows.count)")
    watchLostPhone()
    if hasOnlineDevice || !mirrorWindows.isEmpty {
      // CRITICAL: if any Mirror is up, the Waiting placeholder is by
      // definition stale — close it. Without this, a Combine publish that
      // briefly drops the device list would re-summon Waiting on top of
      // a live Mirror, giving the "two windows" symptom.
      if let wc = waitingController {
        wc.window?.orderOut(nil)
        wc.close()
        waitingController = nil
      }
    } else {
      if waitingController == nil {
        let wc = WaitingMirrorWindowController()
        waitingController = wc
        wc.showWindow(nil)
      } else {
        waitingController?.window?.makeKeyAndOrderFront(nil)
      }
      waitingController?.state.phoneLocked = lostPhone?.blocksUsbWhenLocked == true
    }
  }

  /// Once adb drops a USB phone it doesn't look for it again, even after the phone is
  /// unlocked, until the adb server restarts. While a lost phone stays plugged in, restart
  /// the server with a growing interval (3 s, then 5 s doubling up to 60 s); stop when the
  /// phone comes back or is unplugged.
  private func watchLostPhone() {
    lostPhoneWatch?.invalidate()
    lostPhoneWatch = nil
    guard lostPhone != nil else { return }
    lostPhoneWatch = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.checkLostPhone() }
    }
  }

  private func checkLostPhone() {
    guard var lost = lostPhone else { return }
    guard USBPresence.isAttached(serial: lost.serial) else {
      lostPhone = nil
      waitingController?.state.phoneLocked = false
      watchLostPhone()
      return
    }
    // Restarting the server cuts every adb connection, so never while another phone mirrors.
    guard Date() >= lost.nextAdbRestart, mirrorWindows.isEmpty, fusionWindows.isEmpty else { return }
    log.notice("restarting adb to find \(lost.serial) again")
    lost.nextAdbRestart = Date().addingTimeInterval(lost.restartBackoff)
    lost.restartBackoff = min(60, lost.restartBackoff * 2)
    lostPhone = lost
    killAdbServer()
  }

  /// DeviceMonitor starts the server again as soon as its device tracking fails.
  private func killAdbServer() {
    guard let binary = try? ResourceLocator.scrcpyResources().adbBinary else { return }
    Task.detached {
      let process = Process()
      process.executableURL = binary
      process.arguments = ["kill-server"]
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      try? process.run()
      process.waitUntilExit()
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

  func startMirror(for device: Device) async {
    trustDevice(device.id)
    if let existing = mirrorWindows[device.id] {
      existing.window?.makeKeyAndOrderFront(nil)
      return
    }
    let pick = try? await adb.pickActiveDisplay(serial: device.id)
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
    controller.deviceSerial = device.id
    mirrorWindows[device.id] = controller
    controller.showWindow(nil)

    let requested = launchOptions(for: device.id, displayId: displayId)
    var options = requested
    var attempts: [String] = []
    while true {
      do {
        try await launchSession(for: device, options: options, into: controller)
        rememberFallback(from: requested, to: options, for: device.id)
        startActiveDisplayPolling(for: device)
        return
      } catch {
        attempts.append("\(Self.describe(options)): \(error.localizedDescription)")
        // Tears down the failed server and its reverse forward; the next attempt
        // gets a fresh launcher with its own scid, port and forward.
        await controller.session.stop()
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

  func openFiles(for device: Device) {
    trustDevice(device.id)
    if let existing = filesWindows[device.id] {
      existing.window?.makeKeyAndOrderFront(nil)
      return
    }
    let controller = FilesWindowController(device: device)
    filesWindows[device.id] = controller
    controller.showWindow(nil)
    NotificationCenter.default.addObserver(
      forName: NSWindow.willCloseNotification,
      object: controller.window,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor [weak self] in
        self?.filesWindows.removeValue(forKey: device.id)
      }
    }
  }

  // MARK: fusion mode

  func appCatalog() -> AppCatalog {
    AppCatalog(adb: adb)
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

  func stopMirror(for device: Device) async {
    pollTasks[device.id]?.cancel(); pollTasks.removeValue(forKey: device.id); activePanel.removeValue(forKey: device.id)
    for key in fusionWindows.keys.filter({ $0.hasPrefix(device.id + "|") }) { fusionWindows[key]?.close(); fusionWindows[key] = nil }
    if let t = freeformTokens.removeValue(forKey: device.id), let a = freeformActivators[device.id] { await a.deactivate(t) }
    guard let controller = mirrorWindows[device.id] else { return }
    await controller.session.stop(); controller.close(); mirrorWindows.removeValue(forKey: device.id)
  }

  func disconnectWirelessDevice(for device: Device) async {
    guard device.transport == .wifi else { return }
    if let mc = mirrorWindows[device.id] {
      pollTasks[device.id]?.cancel(); pollTasks.removeValue(forKey: device.id); activePanel.removeValue(forKey: device.id)
      autoMirroredSerials.remove(device.id)
      await mc.session.stop(); mc.close(); mirrorWindows.removeValue(forKey: device.id)
    }
    for key in fusionWindows.keys.filter({ $0.hasPrefix(device.id + "|") }) { fusionWindows[key]?.close(); fusionWindows[key] = nil }
    if let t = freeformTokens.removeValue(forKey: device.id), let a = freeformActivators[device.id] { await a.deactivate(t) }
    filesWindows[device.id]?.close(); filesWindows.removeValue(forKey: device.id); autoMirroredSerials.remove(device.id)
    let parts = device.id.split(separator: ":").map(String.init)
    if parts.count == 2, let p = Int(parts[1]) {
      do { try await ResourceLocator.wirelessClient().disconnect(host: parts[0], port: p); log.notice("disconnected \(device.id)") }
      catch { log.error("disconnect error: \(error)") }
    } else {
      let b = Bundle.main.url(forResource: "adb", withExtension: nil) ?? URL(fileURLWithPath: "/usr/local/bin/adb")
      let pr = Process(); pr.executableURL = b; pr.arguments = ["disconnect", device.id]
      let pp = Pipe(); pr.standardOutput = pp; pr.standardError = pp
      do { try pr.run(); pr.waitUntilExit(); log.notice("disconnected \(device.id)") }
      catch { log.error("disconnect error: \(error)") }
    }
  }

  // MARK: launch / relaunch

  /// Options for a mirror launch on `serial`: the user's Settings, with any
  /// fallback that a previous launch on this device needed.
  private func launchOptions(for serial: String, displayId: Int) -> ScrcpyOptions {
    // Pull video knobs from Settings so the user can dial heat ↔ smoothness.
    // Defaults match ScrcpyOptions: 4 Mbps / 60 fps / h265 — gentle on the
    // device's hardware encoder, which is the dominant heat source.
    let defaults = UserDefaults.standard
    let codec = (defaults.string(forKey: "mirror.codec") ?? "h265")
    let bitrateMbps = (defaults.object(forKey: "mirror.bitrate") as? Int) ?? 4
    let maxFps = (defaults.object(forKey: "mirror.maxFps") as? Int) ?? 60
    let audioOutput = defaults.string(forKey: "mirror.audioOutput") ?? "mac"
    let rawSource = defaults.string(forKey: "mirror.audioSource") ?? "auto"
    let fallback = launchFallbacks[serial]
    let wantsAudio = (audioOutput == "mac" || audioOutput == "both") && !(fallback?.audioDisabled ?? false)
    let wantsDup = audioOutput == "both"
    let resolvedSource: String? = {
      if wantsDup { return "playback" }
      return rawSource == "auto" ? nil : rawSource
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
      displayId: displayId
    )
  }

  /// Keeps codec / audio fallbacks for relaunches on this device (rotation,
  /// fold, audio-output change), which would otherwise hit the same failure.
  private func rememberFallback(from requested: ScrcpyOptions, to used: ScrcpyOptions, for serial: String) {
    var fallback = launchFallbacks[serial] ?? LaunchFallback()
    if used.videoCodec != requested.videoCodec { fallback.videoCodec = used.videoCodec }
    if requested.audioEnabled && !used.audioEnabled { fallback.audioDisabled = true }
    if fallback != LaunchFallback() {
      launchFallbacks[serial] = fallback
      log.notice("mirror on \(serial) uses fallback \(Self.describe(used), privacy: .public)")
    }
  }

  private static func describe(_ options: ScrcpyOptions) -> String {
    "\(options.videoCodec), audio \(options.audioEnabled ? "on" : "off"), display \(options.displayId)"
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
    await noteUsbLockSetting(serial: device.id)
    try await controller.session.start(launcher: launcher, options: options)
    await controller.bindControl()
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

    await controller.session.stop()

    do {
      try await launchSession(for: device, options: launchOptions(for: serial, displayId: displayId), into: controller)
      startActiveDisplayPolling(for: device)
      log.notice("session restarted for \(serial)")
    } catch {
      log.error("restart failed for \(serial): \(error)")
      controller.isRestarting = false
      controller.close()
      mirrorWindows.removeValue(forKey: serial)
      activePanel.removeValue(forKey: serial)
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
      await controller.session.stop()
      do {
        try await launchSession(for: device, options: launchOptions(for: serial, displayId: displayId), into: controller)
        startActiveDisplayPolling(for: device)
        controller.showToast(String(localized: "Reconnected"))
        log.notice("auto-reconnected \(serial) on attempt \(idx + 1)")
        return
      } catch {
        controller.isRestarting = false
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
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        guard !Task.isCancelled else { return }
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
    guard let pick = ranked.first else { return }

    // Trigger a relaunch when ANY of (id, width, height, rotation) changes:
    // - id/dims: fold/unfold on foldables, external display attach
    // - rotation: portrait↔landscape within the same physical panel
    let changed = force
      || current == nil
      || current?.id != pick.id
      || current?.width != pick.width
      || current?.height != pick.height
      || current?.rotation != pick.rotation
    guard changed else { return }
    log.notice("PANEL CHANGED -> id=\(pick.id) \(pick.width)x\(pick.height) rot=\(pick.rotation)")
    activePanel[device.id] = (id: pick.id, width: pick.width, height: pick.height, rotation: pick.rotation)
    await controller.session.stop()
    do {
      try await launchSession(for: device, options: launchOptions(for: device.id, displayId: pick.id), into: controller)
      log.notice("relaunch OK id=\(pick.id) \(pick.width)x\(pick.height)")
    } catch {
      log.error("relaunch failed: \(error)")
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
