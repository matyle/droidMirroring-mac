import Foundation
import ADBKit
import SharedModels

/// Persists pending freeform setting snapshots so that if the user unplugs USB
/// or the app exits before `deactivate()` can reach the device, we can restore
/// the original global settings the next time that device reconnects.
public final class FreeformSnapshotStore: @unchecked Sendable {
  private let defaults: UserDefaults
  private let storageKey: String
  private let lock = NSLock()

  public static let shared = FreeformSnapshotStore()

  public init(defaults: UserDefaults = .standard, storageKey: String = "fusion.freeform.pendingSnapshots") {
    self.defaults = defaults
    self.storageKey = storageKey
  }

  public func snapshot(for serial: String) -> ActivationToken? {
    lock.lock()
    defer { lock.unlock() }
    return loadAllLocked()[serial]
  }

  public func save(_ token: ActivationToken) {
    lock.lock()
    defer { lock.unlock() }
    var all = loadAllLocked()
    all[token.serial] = token
    saveAllLocked(all)
  }

  public func remove(serial: String) {
    lock.lock()
    defer { lock.unlock() }
    var all = loadAllLocked()
    guard all.removeValue(forKey: serial) != nil else { return }
    saveAllLocked(all)
  }

  private func loadAllLocked() -> [String: ActivationToken] {
    guard let data = defaults.data(forKey: storageKey),
          let decoded = try? JSONDecoder().decode([String: ActivationToken].self, from: data) else {
      return [:]
    }
    return decoded
  }

  private func saveAllLocked(_ all: [String: ActivationToken]) {
    if all.isEmpty {
      defaults.removeObject(forKey: storageKey)
      return
    }
    if let data = try? JSONEncoder().encode(all) {
      defaults.set(data, forKey: storageKey)
    }
  }
}

/// Toggles Android 14+ system-wide freeform settings on the device so that any
/// `am start --display <virtualId>` lands in a resizable freeform task.
///
/// We snapshot the original values before mutating (and persist the snapshot to
/// `FreeformSnapshotStore`) so `deactivate()` can put the device back exactly
/// how we found it — even after an unclean USB unplug.
public actor FreeformActivator {
  /// Settings we touch. Order matters only for readability; activation is idempotent.
  ///
  /// Note: intentionally omits `enable_taskbar`. Forcing `enable_taskbar=1` on
  /// candybar phones running ColorOS 15 / realme UI 6 / OxygenOS 15 switches
  /// the stock launcher into a tablet layout and can hide the phone's home
  /// screen icons.
  public static let managedKeys: [String] = [
    "enable_freeform_support",
    "force_resizable_activities",
  ]

  private let adb: ADBClient
  private let store: FreeformSnapshotStore

  public init(adb: ADBClient, store: FreeformSnapshotStore = .shared) {
    self.adb = adb
    self.store = store
  }

  public func activate(serial: String) async throws -> ActivationToken {
    let sdk = try await readSDK(serial: serial)
    guard sdk >= 34 else {
      throw DroidMirroringError.unimplemented("FreeformActivator requires Android 14+ (SDK 34); device reports SDK \(sdk)")
    }

    // Reuse any un-restored snapshot from an earlier unclean disconnect so we
    // never overwrite the user's true original values with our own `"1"`.
    var snapshot = store.snapshot(for: serial)?.restoreSnapshot ?? [:]
    for key in Self.managedKeys where snapshot[key] == nil {
      snapshot[key] = try await readGlobal(serial: serial, key: key)
    }

    let token = ActivationToken(serial: serial, restoreSnapshot: snapshot)
    store.save(token)

    for key in Self.managedKeys {
      try await writeGlobal(serial: serial, key: key, value: "1")
    }
    return token
  }

  /// Restores every key captured in `token.restoreSnapshot`. Returns `true`
  /// only when all ADB restore commands succeed, in which case the persisted
  /// snapshot is cleared; on failure (e.g. cable unplugged) the snapshot stays
  /// persisted for automatic restore on the next reconnect.
  @discardableResult
  public func deactivate(_ token: ActivationToken) async -> Bool {
    var allSucceeded = true
    for key in token.restoreSnapshot.keys.sorted() {
      let original = token.restoreSnapshot[key] ?? "null"
      do {
        // "null" means the setting was previously unset — `settings delete` restores that.
        if original == "null" || original.isEmpty {
          _ = try await adb.shell("settings delete global \(key)", serial: token.serial)
        } else {
          _ = try await adb.shell("settings put global \(key) \(original)", serial: token.serial)
        }
      } catch {
        allSucceeded = false
      }
    }
    if allSucceeded {
      store.remove(serial: token.serial)
    }
    return allSucceeded
  }

  /// Restores a leftover persisted snapshot (if any) when a device reconnects
  /// after an earlier unclean disconnect.
  @discardableResult
  public func restorePendingIfNeeded(serial: String) async -> Bool {
    guard let pending = store.snapshot(for: serial) else { return true }
    return await deactivate(pending)
  }

  // MARK: helpers

  private func readSDK(serial: String) async throws -> Int {
    let out = try await adb.shell("getprop ro.build.version.sdk", serial: serial)
    return Int(out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
  }

  private func readGlobal(serial: String, key: String) async throws -> String {
    let raw = try await adb.shell("settings get global \(key)", serial: serial)
    return raw.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func writeGlobal(serial: String, key: String, value: String) async throws {
    _ = try await adb.shell("settings put global \(key) \(value)", serial: serial)
  }
}

public struct ActivationToken: Sendable, Codable, Equatable {
  public let serial: String
  public let restoreSnapshot: [String: String]

  public init(serial: String, restoreSnapshot: [String: String]) {
    self.serial = serial
    self.restoreSnapshot = restoreSnapshot
  }
}
