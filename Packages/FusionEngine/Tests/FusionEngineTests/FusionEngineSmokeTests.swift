import XCTest
import ADBKit
import ScrcpyClient
import SharedModels
@testable import FusionEngine

/// Smoke build-only: verifies the new public surface compiles and the simple
/// value types initialize. No device interaction.
final class FusionEngineSmokeTests: XCTestCase {
  func testInstalledAppValueType() {
    let app = InstalledApp(packageName: "com.android.chrome", label: "Chrome", iconPNG: nil)
    XCTAssertEqual(app.id, "com.android.chrome")
    XCTAssertEqual(app.label, "Chrome")
  }

  func testActivationTokenValueType() throws {
    let token = ActivationToken(
      serial: "ABC123",
      restoreSnapshot: ["enable_freeform_support": "0"]
    )
    XCTAssertEqual(token.serial, "ABC123")
    XCTAssertEqual(token.restoreSnapshot["enable_freeform_support"], "0")

    let data = try JSONEncoder().encode(token)
    let decoded = try JSONDecoder().decode(ActivationToken.self, from: data)
    XCTAssertEqual(decoded, token)
  }

  func testManagedKeysOmitTaskbar() {
    XCTAssertFalse(FreeformActivator.managedKeys.contains("enable_taskbar"))
    XCTAssertTrue(FreeformActivator.managedKeys.contains("enable_freeform_support"))
    XCTAssertTrue(FreeformActivator.managedKeys.contains("force_resizable_activities"))
  }

  func testSnapshotStorePersistsAndClears() {
    let suiteName = "com.droidmirroring.tests.freeform.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let store = FreeformSnapshotStore(defaults: defaults, storageKey: "test.snapshots")
    let token = ActivationToken(
      serial: "SER001",
      restoreSnapshot: [
        "enable_freeform_support": "null",
        "force_resizable_activities": "0",
      ]
    )
    XCTAssertNil(store.snapshot(for: "SER001"))
    store.save(token)
    XCTAssertEqual(store.snapshot(for: "SER001"), token)
    store.remove(serial: "SER001")
    XCTAssertNil(store.snapshot(for: "SER001"))
  }

  func testParseQueryActivities() {
    let raw = """
    priority=0 preferredOrder=0 match=0x108000 specificIndex=-1 isDefault=true
      com.android.chrome/com.google.android.apps.chrome.Main
    priority=0 preferredOrder=0 match=0x108000 specificIndex=-1 isDefault=true
      com.android.settings/.Settings
    priority=0 preferredOrder=0 match=0x108000 specificIndex=-1 isDefault=true
      com.android.chrome/.OtherEntry
    """
    let apps = AppCatalog.parseQueryActivities(raw)
    XCTAssertEqual(apps.map(\.packageName), ["com.android.chrome", "com.android.settings"])
    XCTAssertEqual(apps.map(\.label), ["Chrome", "Settings"])
  }

  func testActorsConstruct() {
    let adb = ADBClient()
    _ = FreeformActivator(adb: adb)
    _ = AppCatalog(adb: adb)
    _ = FusionLauncher(
      adb: adb,
      scrcpyResources: ScrcpyServerLauncher.Resources(
        serverJar: URL(fileURLWithPath: "/tmp/no.jar"),
        adbBinary: nil
      )
    )
  }
}
