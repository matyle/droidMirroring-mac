import Foundation

/// Relative HID mouse for scrcpy's UHID channel: 5 buttons, X/Y, vertical wheel, horizontal wheel.
///
/// Descriptor and report layout follow upstream scrcpy `app/src/hid/hid_mouse.c`: the v3.1 descriptor
/// plus the Consumer "AC Pan" field added on master. The descriptor is parsed by the device kernel,
/// not by scrcpy-server, so the extra field does not depend on the server version.
public enum HIDMouse {
  /// scrcpy's `SC_HID_ID_MOUSE`.
  public static let deviceId: UInt16 = 2

  public static let descriptor = Data([
    0x05, 0x01,        // Usage Page (Generic Desktop)
    0x09, 0x02,        // Usage (Mouse)
    0xA1, 0x01,        // Collection (Application)
    0x09, 0x01,        //   Usage (Pointer)
    0xA1, 0x00,        //   Collection (Physical)
    0x05, 0x09,        //     Usage Page (Buttons)
    0x19, 0x01,        //     Usage Minimum (1)
    0x29, 0x05,        //     Usage Maximum (5)
    0x15, 0x00,        //     Logical Minimum (0)
    0x25, 0x01,        //     Logical Maximum (1)
    0x95, 0x05,        //     Report Count (5)
    0x75, 0x01,        //     Report Size (1)
    0x81, 0x02,        //     Input (Data, Variable, Absolute): 5 button bits
    0x95, 0x01,        //     Report Count (1)
    0x75, 0x03,        //     Report Size (3)
    0x81, 0x01,        //     Input (Constant): 3 bits padding
    0x05, 0x01,        //     Usage Page (Generic Desktop)
    0x09, 0x30,        //     Usage (X)
    0x09, 0x31,        //     Usage (Y)
    0x09, 0x38,        //     Usage (Wheel)
    0x15, 0x81,        //     Logical Minimum (-127)
    0x25, 0x7F,        //     Logical Maximum (127)
    0x75, 0x08,        //     Report Size (8)
    0x95, 0x03,        //     Report Count (3)
    0x81, 0x06,        //     Input (Data, Variable, Relative): X, Y, Wheel
    0x05, 0x0C,        //     Usage Page (Consumer)
    0x0A, 0x38, 0x02,  //     Usage (AC Pan)
    0x15, 0x81,        //     Logical Minimum (-127)
    0x25, 0x7F,        //     Logical Maximum (127)
    0x75, 0x08,        //     Report Size (8)
    0x95, 0x01,        //     Report Count (1)
    0x81, 0x06,        //     Input (Data, Variable, Relative): AC Pan
    0xC0,              //   End Collection
    0xC0,              // End Collection
  ])

  /// Bytes: buttons, x, y, wheel, pan.
  public static let reportSize = 5
  /// Largest magnitude one report field carries (descriptor logical range is -127...127).
  public static let maxStep = 127

  public struct Buttons: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let left = Buttons(rawValue: 1 << 0)
    public static let right = Buttons(rawValue: 1 << 1)
    public static let middle = Buttons(rawValue: 1 << 2)
    public static let back = Buttons(rawValue: 1 << 3)
    public static let forward = Buttons(rawValue: 1 << 4)
  }

  /// One input report. Out-of-range values are clamped to -127...127; use `motionReports` to keep large moves.
  /// - Parameters:
  ///   - dx: rightward motion, device units.
  ///   - dy: downward motion, device units.
  ///   - wheel: positive scrolls up (away from the user).
  ///   - pan: positive scrolls right.
  public static func report(buttons: Buttons, dx: Int = 0, dy: Int = 0, wheel: Int = 0, pan: Int = 0) -> Data {
    Data([buttons.rawValue, clampedByte(dx), clampedByte(dy), clampedByte(wheel), clampedByte(pan)])
  }

  /// Reports that together move by exactly (dx, dy), each field within -127...127.
  /// The move is spread evenly over the reports so the pointer follows a straight line.
  /// Returns `[]` for a zero move.
  public static func motionReports(buttons: Buttons, dx: Int, dy: Int) -> [Data] {
    let count = max(stepsNeeded(dx), stepsNeeded(dy))
    guard count > 0 else { return [] }
    return (1...count).map { i in
      let stepX = dx * i / count - dx * (i - 1) / count
      let stepY = dy * i / count - dy * (i - 1) / count
      return report(buttons: buttons, dx: stepX, dy: stepY)
    }
  }

  private static func stepsNeeded(_ v: Int) -> Int { (abs(v) + maxStep - 1) / maxStep }

  private static func clampedByte(_ v: Int) -> UInt8 {
    UInt8(bitPattern: Int8(max(-maxStep, min(maxStep, v))))
  }
}

/// Turns fractional deltas into whole report units, carrying the remainder to the next event
/// so slow trackpad motion and small precise-scroll deltas are not lost.
public struct HIDMouseResidual: Sendable {
  private var x = 0.0, y = 0.0, wheel = 0.0, pan = 0.0

  public init() {}

  /// Whole units of motion to send now, truncated toward zero.
  public mutating func consumeMotion(dx: Double, dy: Double) -> (dx: Int, dy: Int) {
    (Self.consume(&x, adding: dx), Self.consume(&y, adding: dy))
  }

  /// Whole wheel detents to send now, each limited to one report's range like upstream
  /// `consume_scroll_integer` (the excess beyond ±127 is dropped, not carried).
  public mutating func consumeScroll(wheel dWheel: Double, pan dPan: Double) -> (wheel: Int, pan: Int) {
    wheel = max(-Double(HIDMouse.maxStep), min(Double(HIDMouse.maxStep), wheel + dWheel))
    pan = max(-Double(HIDMouse.maxStep), min(Double(HIDMouse.maxStep), pan + dPan))
    return (Self.consume(&wheel, adding: 0), Self.consume(&pan, adding: 0))
  }

  public mutating func reset() { self = HIDMouseResidual() }

  private static func consume(_ acc: inout Double, adding d: Double) -> Int {
    acc += d
    let whole = acc.rounded(.towardZero)
    acc -= whole
    return Int(whole)
  }
}
