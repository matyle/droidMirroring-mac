import Foundation
import AppKit
import ScrcpyClient
import os

private let log = Logger(subsystem: "com.droidmirroring.app", category: "uhid")

/// Owns one UHID mouse on the device and turns AppKit mouse events into HID reports.
/// `sink` must deliver messages in order: a reordered press/release leaves a button stuck.
@MainActor
final class UHIDMouseManager {
  private let sink: (ControlMessage) -> Void
  private var buttons: HIDMouse.Buttons = []
  private var residual = HIDMouseResidual()
  private var created = false

  init(sink: @escaping (ControlMessage) -> Void) { self.sink = sink }

  func create() {
    guard !created else { return }
    created = true
    log.notice("UHID mouse create")
    sink(.uhidCreate(id: HIDMouse.deviceId, descriptor: HIDMouse.descriptor))
  }

  func destroy() {
    guard created else { return }
    releaseAllButtons()
    created = false
    log.notice("UHID mouse destroy")
    sink(.uhidDestroy(id: HIDMouse.deviceId))
  }

  /// `dx` / `dy` are `NSEvent.deltaX` / `deltaY`: points, y growing downward, same as HID.
  func move(dx: CGFloat, dy: CGFloat) {
    guard created else { return }
    let step = residual.consumeMotion(dx: Double(dx), dy: Double(dy))
    for r in HIDMouse.motionReports(buttons: buttons, dx: step.dx, dy: step.dy) { send(r) }
  }

  func press(_ b: HIDMouse.Buttons) { setButtons(buttons.union(b)) }
  func release(_ b: HIDMouse.Buttons) { setButtons(buttons.subtracting(b)) }
  func releaseAllButtons() { setButtons([]) }

  /// Same mapping as SDL2's `Cocoa_HandleMouseWheel`, which upstream scrcpy uses: line-based `deltaX/Y`,
  /// x negated, and a discrete wheel click rounded away from zero to a full detent.
  func scroll(with e: NSEvent) {
    guard created else { return }
    var wheel = Double(e.deltaY), pan = -Double(e.deltaX)
    if !e.hasPreciseScrollingDeltas {
      wheel = wheel.rounded(.awayFromZero)
      pan = pan.rounded(.awayFromZero)
    }
    let step = residual.consumeScroll(wheel: wheel, pan: pan)
    guard step.wheel != 0 || step.pan != 0 else { return }
    send(HIDMouse.report(buttons: buttons, wheel: step.wheel, pan: step.pan))
  }

  /// HID button for an AppKit `NSEvent.buttonNumber` (0 left, 1 right, 2 middle, 3 back, 4 forward).
  static func button(forButtonNumber n: Int) -> HIDMouse.Buttons? {
    switch n {
    case 0: return .left
    case 1: return .right
    case 2: return .middle
    case 3: return .back
    case 4: return .forward
    default: return nil
    }
  }

  private func setButtons(_ new: HIDMouse.Buttons) {
    guard created, new != buttons else { return }
    buttons = new
    send(HIDMouse.report(buttons: buttons))
  }

  private func send(_ report: Data) { sink(.uhidInput(id: HIDMouse.deviceId, data: report)) }
}
