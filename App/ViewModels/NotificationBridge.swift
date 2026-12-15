import Foundation
import UserNotifications
import ADBKit
import os

private let log = Logger(subsystem: "com.droidmirroring.app", category: "notifications")

/// Polls active Android notifications over ADB and forwards new arrivals to
/// macOS Notification Center. Clicking a forwarded notification brings the
/// mirrored phone window to the front and launches the originating Android app.
@MainActor
final class NotificationBridge {
  static let defaultsKey = "mirror.notificationSync"

  private let adb = ADBClient()
  private let serial: String
  private let deviceName: String
  private var pollTask: Task<Void, Never>?
  private var seenKeys: Set<String> = []
  private var seeded = false

  init(serial: String, deviceName: String) {
    self.serial = serial
    self.deviceName = deviceName
  }

  func start() {
    guard pollTask == nil else { return }
    let enabled = UserDefaults.standard.object(forKey: Self.defaultsKey) as? Bool ?? false
    guard enabled else { return }

    pollTask = Task { [weak self] in
      guard let self else { return }
      let granted = await self.requestAuthorizationIfNeeded()
      guard granted else { return }

      while !Task.isCancelled {
        await self.pollOnce()
        try? await Task.sleep(nanoseconds: 3_000_000_000)
      }
    }
  }

  func stop() {
    pollTask?.cancel()
    pollTask = nil
  }

  private func requestAuthorizationIfNeeded() async -> Bool {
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

  private func pollOnce() async {
    let enabled = UserDefaults.standard.object(forKey: Self.defaultsKey) as? Bool ?? false
    guard enabled else { return }

    do {
      let dump = try await adb.shell("dumpsys notification --noredact", serial: serial)
      let current = NotificationParser.parseDeliverable(dump)
      let currentKeys = Set(current.map(\.key))

      if !seeded {
        // Baseline existing notifications so connecting doesn't replay old alerts.
        seenKeys = currentKeys
        seeded = true
        return
      }

      for notif in current where !seenKeys.contains(notif.key) {
        await deliverToMac(notif)
      }
      // Keep seenKeys bounded to currently active keys so re-posted keys still fire.
      seenKeys = currentKeys
    } catch {
      // Transient ADB hiccups are ignored; next poll will recover.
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
    let id = "dm-\(serial)-\(notif.key.hashValue)"
    let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
    do {
      try await UNUserNotificationCenter.current().add(req)
    } catch {
      log.warning("failed to post macOS notification: \(error.localizedDescription, privacy: .public)")
    }
  }
}
