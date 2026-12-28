import XCTest
@testable import FusionEngine

private let serial = "SER001"

/// In-memory `settings global`. Can hold the first command with a given prefix
/// until released, to pin down interleavings.
private actor FakeDevice {
  private(set) var settings: [String: String]
  private var heldPrefix: String?
  private var gate: CheckedContinuation<Void, Never>?
  private var heldWaiter: CheckedContinuation<Void, Never>?

  init(settings: [String: String] = [:]) { self.settings = settings }

  func hold(prefix: String) { heldPrefix = prefix }

  func waitUntilHeld() async {
    if gate != nil { return }
    await withCheckedContinuation { heldWaiter = $0 }
  }

  func release() {
    gate?.resume()
    gate = nil
  }

  func run(_ command: String) async -> String {
    if let prefix = heldPrefix, command.hasPrefix(prefix) {
      heldPrefix = nil
      await withCheckedContinuation {
        gate = $0
        heldWaiter?.resume()
        heldWaiter = nil
      }
    }
    if command.hasPrefix("getprop") { return "35\n" }
    let parts = command.split(separator: " ").map(String.init)
    switch parts[1] {
    case "get": return (settings[parts[3]] ?? "null") + "\n"
    case "put": settings[parts[3]] = parts[4]
    case "delete": settings[parts[3]] = nil
    default: XCTFail("unexpected command: \(command)")
    }
    return ""
  }
}

final class FreeformActivatorTests: XCTestCase {
  private let enabled = ["enable_freeform_support": "1", "force_resizable_activities": "1"]
  private let original = ["force_resizable_activities": "0"]
  private var suiteName = ""
  private var store: FreeformSnapshotStore!

  override func setUp() {
    suiteName = "com.droidmirroring.tests.activator.\(UUID().uuidString)"
    store = FreeformSnapshotStore(defaults: UserDefaults(suiteName: suiteName)!)
  }

  override func tearDown() {
    UserDefaults.standard.removePersistentDomain(forName: suiteName)
  }

  private func makeActivator(_ device: FakeDevice) -> FreeformActivator {
    FreeformActivator(store: store) { command, _ in await device.run(command) }
  }

  private func saveLeftoverSnapshot() {
    store.save(ActivationToken(
      serial: serial,
      restoreSnapshot: ["enable_freeform_support": "null", "force_resizable_activities": "0"]
    ))
  }

  func testPendingRestoreIsSkippedWhileActivating() async throws {
    let device = FakeDevice(settings: original)
    let activator = makeActivator(device)
    await device.hold(prefix: "settings put")
    async let activation = activator.activate(serial: serial)
    await device.waitUntilHeld()

    let restored = await activator.restorePendingIfNeeded(serial: serial)
    await device.release()
    let token = try await activation

    XCTAssertFalse(restored)
    let during = await device.settings
    XCTAssertEqual(during, enabled)
    XCTAssertEqual(store.snapshot(for: serial), token)

    let deactivated = await activator.deactivate(token)
    XCTAssertTrue(deactivated)
    let after = await device.settings
    XCTAssertEqual(after, original)
    XCTAssertNil(store.snapshot(for: serial))
  }

  func testActivationWaitsForRunningRestore() async throws {
    saveLeftoverSnapshot()
    let device = FakeDevice(settings: enabled)
    let activator = makeActivator(device)
    await device.hold(prefix: "settings delete")
    async let restore = activator.restorePendingIfNeeded(serial: serial)
    await device.waitUntilHeld()

    async let activation = activator.activate(serial: serial)
    // Gives an activation that does not wait time to finish its writes.
    try await Task.sleep(for: .milliseconds(100))
    await device.release()
    let restored = await restore
    let token = try await activation

    XCTAssertTrue(restored)
    let during = await device.settings
    XCTAssertEqual(during, enabled)
    XCTAssertEqual(store.snapshot(for: serial), token)
    XCTAssertEqual(token.restoreSnapshot,
                   ["enable_freeform_support": "null", "force_resizable_activities": "0"])
  }

  func testLeftoverSnapshotIsRestoredWhenIdle() async {
    saveLeftoverSnapshot()
    let device = FakeDevice(settings: enabled)
    let restored = await makeActivator(device).restorePendingIfNeeded(serial: serial)
    XCTAssertTrue(restored)
    let after = await device.settings
    XCTAssertEqual(after, original)
    XCTAssertNil(store.snapshot(for: serial))
  }
}
