import Foundation
import UserNotifications
import ADBKit
import os

private let log = Logger(subsystem: "com.droidmirroring.app", category: "notifications")

/// Polls active Android notifications over ADB and forwards new or updated
/// arrivals to macOS Notification Center. Observes `UserDefaults` so toggling
/// the setting takes effect immediately without reopening the mirror window.
@MainActor
final class NotificationBridge {
  static let defaultsKey = "mirror.notificationSync"

  private let adb = ADBClient()
  private let serial: String
  private let deviceName: String
  private var pollTask: Task<Void, Never>?
  private var defaultsObserver: NSObjectProtocol?
  private var seenFingerprints: Set<String> = []
  private var seeded = false
  private var stopped = false

  init(serial: String, deviceName: String) {
    self.serial = serial
    self.deviceName = deviceName
  }

  func start() {
    stopped = false
    if defaultsObserver == nil {
      defaultsObserver = NotificationCenter.default.addObserver(
        forName: UserDefaults.didChangeNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        Task { @MainActor [weak self] in self?.reconcileEnabledState() }
      }
    }
    reconcileEnabledState()
  }

  func stop() {
    stopped = true
    if let obs = defaultsObserver {
      NotificationCenter.default.removeObserver(obs)
      defaultsObserver = nil
    }
    stopPolling()
  }

  private var isEnabled: Bool {
    UserDefaults.standard.object(forKey: Self.defaultsKey) as? Bool ?? false
  }

  private func reconcileEnabledState() {
    guard !stopped else { return }
    if isEnabled {
      startPollingIfNeeded()
    } else {
      stopPolling()
    }
  }

  private func startPollingIfNeeded() {
    guard pollTask == nil else { return }
    seeded = false
    seenFingerprints.removeAll()
    log.notice("starting notification sync for \(self.serial, privacy: .public)")

    pollTask = Task { [weak self] in
      guard let self else { return }
      let granted = await self.requestAuthorizationIfNeeded()
      guard granted else {
        log.warning("macOS notification permission denied; sync paused for \(self.serial, privacy: .public)")
        self.pollTask = nil
        return
      }

      while !Task.isCancelled {
        await self.pollOnce()
        try? await Task.sleep(nanoseconds: 2_500_000_000)
      }
    }
  }

  private func stopPolling() {
    pollTask?.cancel()
    pollTask = nil
    seeded = false
    seenFingerprints.removeAll()
  }

  /// Requests macOS Notification Center authorization if not yet determined.
  static func requestAuthorization() async -> Bool {
    let center = UNUserNotificationCenter.current()
    let settings = await center.notificationSettings()
    switch settings.authorizationStatus {
    case .authorized, .provisional:
      return true
    case .notDetermined:
      do {
        return try await center.requestAuthorization(options: [.alert, .sound, .badge])
      } catch {
        log.warning("notification auth failed: \(error.localizedDescription, privacy: .public)")
        return false
      }
    default:
      return false
    }
  }

  private func requestAuthorizationIfNeeded() async -> Bool {
    await Self.requestAuthorization()
  }

  private func pollOnce() async {
    guard isEnabled else { return }

    do {
      let dump = try await adb.shell("dumpsys notification --noredact", serial: serial)
      let current = NotificationParser.parseDeliverable(dump)
      let currentFingerprints = Set(current.map(\.contentFingerprint))

      if !seeded {
        // Baseline existing notifications so enabling sync doesn't replay old alerts.
        seenFingerprints = currentFingerprints
        seeded = true
        log.notice("notification sync seeded with \(current.count) active notifications on \(self.serial, privacy: .public)")
        return
      }

      for notif in current where !seenFingerprints.contains(notif.contentFingerprint) {
        await deliverToMac(notif)
      }
      seenFingerprints = currentFingerprints
    } catch {
      log.warning("notification poll failed on \(self.serial, privacy: .public): \(error.localizedDescription, privacy: .public)")
    }
  }

  private func deliverToMac(_ notif: AndroidNotification) async {
    let content = UNMutableNotificationContent()
    content.title = notif.title.isEmpty ? deviceName : notif.title
    content.subtitle = deviceName
    content.body = notif.text
    content.sound = .default
    content.userInfo = [
      "serial": serial,
      "packageName": notif.packageName,
    ]
    // Use a unique identifier per content update so updated chat notifications
    // (same Android key, new message body) trigger a fresh banner on macOS.
    let id = "dm-\(serial)-\(UUID().uuidString)"
    let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
    do {
      try await UNUserNotificationCenter.current().add(req)
    } catch {
      log.warning("failed to post macOS notification: \(error.localizedDescription, privacy: .public)")
    }
  }
}
