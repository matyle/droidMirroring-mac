import XCTest
@testable import CompanionKit

final class CompanionKitTests: XCTestCase {
  func testPairingQRRoundTrip() throws {
    let qr = CompanionPairingQR(
      host: "192.168.1.42",
      port: 54321,
      token: "0123456789abcdef0123456789abcdef",
      fingerprint: "abcdef0123456789abcdef0123456789",
      macName: "My MacBook Pro"
    )
    let parsed = try XCTUnwrap(CompanionPairingQR.parse(qr.uri))
    XCTAssertEqual(parsed, qr)
  }

  func testPairingQRRejectsInvalid() {
    XCTAssertNil(CompanionPairingQR.parse("https://example.com"))
    XCTAssertNil(CompanionPairingQR.parse("dm://pair?host=192.168.1.1&port=99999&tok=short&fp=short"))
  }

  func testMessageCodableRoundTrip() throws {
    let msg = CompanionMessage.hello(
      deviceID: "dev-123",
      name: "Galaxy Z Fold7",
      androidSDK: 35,
      capabilities: CompanionCapabilities(notifications: true, notificationReply: true)
    )
    let encoded = try JSONEncoder().encode(msg)
    let decoded = try JSONDecoder().decode(CompanionMessage.self, from: encoded)
    XCTAssertEqual(decoded, msg)
  }

  func testTrustStorePersistence() {
    let suite = UserDefaults(suiteName: "CompanionKitTests.\(UUID().uuidString)")!
    let store = CompanionTrustStore(defaults: suite)
    let fp1 = store.localFingerprint()
    let fp2 = store.localFingerprint()
    XCTAssertEqual(fp1, fp2)
    XCTAssertEqual(fp1.count, 64)

    let peer = TrustedCompanionPeer(
      deviceID: "phone-1",
      name: "Pixel 9",
      fingerprint: "deadbeef",
      sharedSecretHex: "cafebabe"
    )
    store.save(peer)
    XCTAssertEqual(store.peer(for: "phone-1")?.name, "Pixel 9")
    store.remove(deviceID: "phone-1")
    XCTAssertNil(store.peer(for: "phone-1"))
  }
}
