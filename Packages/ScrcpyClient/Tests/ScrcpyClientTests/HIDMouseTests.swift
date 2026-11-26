import XCTest
@testable import ScrcpyClient

final class HIDMouseTests: XCTestCase {
  // Upstream scrcpy master app/src/hid/hid_mouse.c SC_HID_MOUSE_REPORT_DESC, transcribed as hex.
  private let upstreamDescriptorHex =
    "05010902a1010901a100050919012905150025019505750181029501750381010501" +
    "0930093109381581257f750895038106050c0a38021581257f750895018106c0c0"

  func test_descriptor_matchesUpstream() {
    XCTAssertEqual(HIDMouse.descriptor.map { String(format: "%02x", $0) }.joined(), upstreamDescriptorHex)
  }

  /// Walks the short items and sums Report Size × Report Count over Input items,
  /// so the report length is derived from the descriptor rather than restated.
  func test_reportSize_matchesDescriptorInputBits() {
    let d = [UInt8](HIDMouse.descriptor)
    var i = 0, reportSize = 0, reportCount = 0, inputBits = 0
    while i < d.count {
      let prefix = d[i]
      let size = [0, 1, 2, 4][Int(prefix & 0x03)]
      let value = d[(i + 1)..<(i + 1 + size)].reversed().reduce(0) { $0 << 8 | Int($1) }
      switch prefix & 0xFC {
      case 0x74: reportSize = value
      case 0x94: reportCount = value
      case 0x80: inputBits += reportSize * reportCount
      default: break
      }
      i += 1 + size
    }
    XCTAssertEqual(inputBits, HIDMouse.reportSize * 8)
  }

  func test_report_layout() {
    // Upstream doc example: left button, x = 5, y = -4.
    XCTAssertEqual(HIDMouse.report(buttons: .left, dx: 5, dy: -4), Data([0x01, 0x05, 0xFC, 0x00, 0x00]))
    XCTAssertEqual(HIDMouse.report(buttons: [.right, .forward], wheel: -1, pan: 2), Data([0x12, 0, 0, 0xFF, 0x02]))
  }

  func test_buttonBits_followHIDButtonOrder() {
    let all: [(HIDMouse.Buttons, UInt8)] = [(.left, 0x01), (.right, 0x02), (.middle, 0x04), (.back, 0x08), (.forward, 0x10)]
    for (button, bit) in all { XCTAssertEqual(HIDMouse.report(buttons: button)[0], bit) }
  }

  func test_report_clampsToSignedByteRange() {
    let r = HIDMouse.report(buttons: [], dx: 500, dy: -500, wheel: 128, pan: -128)
    XCTAssertEqual(r, Data([0, 0x7F, 0x81, 0x7F, 0x81]))
  }

  func test_motionReports_zeroMoveSendsNothing() {
    XCTAssertEqual(HIDMouse.motionReports(buttons: .left, dx: 0, dy: 0), [])
  }

  func test_motionReports_smallMoveIsOneReport() {
    XCTAssertEqual(HIDMouse.motionReports(buttons: .left, dx: 127, dy: -3), [Data([1, 0x7F, 0xFD, 0, 0])])
  }

  func test_motionReports_largeMoveSplitsWithoutLoss() {
    for (dx, dy) in [(128, 0), (-300, 40), (1000, -999), (0, -255), (381, 381)] {
      let reports = HIDMouse.motionReports(buttons: .middle, dx: dx, dy: dy)
      let sx = reports.reduce(0) { $0 + Int(Int8(bitPattern: $1[1])) }
      let sy = reports.reduce(0) { $0 + Int(Int8(bitPattern: $1[2])) }
      XCTAssertEqual(sx, dx, "dx \(dx)")
      XCTAssertEqual(sy, dy, "dy \(dy)")
      XCTAssertEqual(reports.count, (max(abs(dx), abs(dy)) + 126) / 127, "count for \(dx),\(dy)")
      for r in reports {
        XCTAssertEqual(r[0], HIDMouse.Buttons.middle.rawValue)
        XCTAssertNotEqual(r[1], 0x80)
        XCTAssertNotEqual(r[2], 0x80)
        XCTAssertEqual(r[3], 0)
        XCTAssertEqual(r[4], 0)
      }
    }
  }

  func test_residual_carriesFractionalMotion() {
    var r = HIDMouseResidual()
    XCTAssertTrue(r.consumeMotion(dx: 0.4, dy: -0.4) == (0, 0))
    XCTAssertTrue(r.consumeMotion(dx: 0.4, dy: -0.4) == (0, 0))
    XCTAssertTrue(r.consumeMotion(dx: 0.4, dy: -0.4) == (1, -1))
    XCTAssertTrue(r.consumeMotion(dx: 2.5, dy: 0) == (2, 0))
    XCTAssertTrue(r.consumeMotion(dx: 0.4, dy: 0) == (1, 0))
  }

  func test_residual_scrollClampsAndCarries() {
    var r = HIDMouseResidual()
    XCTAssertTrue(r.consumeScroll(wheel: 0.6, pan: -0.6) == (0, 0))
    XCTAssertTrue(r.consumeScroll(wheel: 0.6, pan: -0.6) == (1, -1))
    XCTAssertTrue(r.consumeScroll(wheel: 500, pan: 0) == (127, 0))
    XCTAssertTrue(r.consumeScroll(wheel: 0, pan: 0) == (0, 0))
  }
}
