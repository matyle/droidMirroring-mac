import Foundation

/// One directional lock per physical scroll. Coordinates are accumulated with
/// subpixel precision and rounded only on delivery to Android.
struct PadMotion {
  enum Mode { case waiting, vertical, horizontal, back, finished, wheel }
  enum Action: Equatable { case down(Int32, Int32), move(Int32, Int32), up(Int32, Int32), back, wheel }

  private(set) var mode = Mode.waiting
  var startX: Double, startY: Double
  let width: Double, height: Double
  let scale: Double
  let verticalTouch: Bool, horizontalBack: Bool
  private(set) var dx = 0.0, dy = 0.0
  private(set) var point: (Int32, Int32)?
  var assistLeft=true
  private(set) var leftStroke=false
  private(set) var edgeTravel = 0.0

  // A down/move/up that stays inside Android's touch slop is a *click*.
  // Require a real drag before sending the initial down, including after
  // reaching an edge. On a 400 dp phone the floor is roughly 10 dp.
  private var threshold: Double {
    max(4, min(width, height) * 0.025 / scale)
  }

  mutating func step(_ a: Double, _ b: Double) -> [Action] {
    guard mode != .finished, width > 1, height > 1, scale > 0,
          a.isFinite, b.isFinite else { return [] }
    var actions: [Action] = []
    if mode == .waiting {
      dx += a
      dy += b
      let major = max(abs(dx), abs(dy))
      let minor = min(abs(dx), abs(dy))
      // Wait for an ambiguous diagonal start to settle instead of immediately
      // committing it to vertical. No extra wait for a clear axis.
      let entry = verticalTouch || abs(dx) > abs(dy) ? threshold : 4
      guard major >= entry, major >= minor * 1.25 || major >= entry * 2 else { return [] }
      if abs(dx) > abs(dy) {
        mode = horizontalBack ? .back : .horizontal
      } else {
        mode = verticalTouch ? .vertical : .wheel
      }
    } else if mode == .vertical, let (_, y) = point,
              (y == 0 && b > 0) || (y == Int32(height) - 1 && b < 0) {
      // Keep the same finger down while resting at the edge. A real continued
      // stroke gets one balanced handoff, never a tap or a free-running fling.
      edgeTravel += b
      guard abs(edgeTravel) >= threshold else { return [] }
      release(into: &actions)
      startY = height * (b > 0 ? 0.78 : 0.22)
      dy = edgeTravel
      edgeTravel = 0
    } else {
      if a == 0 && b == 0 { return [] }
      if b != 0 { edgeTravel = 0 }
      dx += a
      dy += b
    }
    switch mode {
    case .back:
      if abs(dx) >= 52 && abs(dx) > abs(dy) * 1.2 {
        mode = .finished
        return [.back]
      }
      return []
    case .wheel:
      return [.wheel]
    case .vertical, .horizontal:
      if point == nil {
        if mode == .vertical {
          // Leave room for motion but stay near the hovered scroll region.
          startY = max(height * 0.12, min(height * 0.88, startY))
        } else {
          leftStroke=assistLeft && dx<0
          startX = max(width * (leftStroke ? 0.62 : 0.18), min(width * 0.82, startX))
        }
        point = (Int32(startX), Int32(startY))
        actions.append(.down(Int32(startX), Int32(startY)))
      }
      var offset = mode == .horizontal ? dx * scale : 0
      if leftStroke && offset<0 {
        // Preserve tiny movements. Give a deliberate short drag enough
        // distance to page; moving back unwinds the same curve.
        let travel = -offset/width
        let ramp = min(1,max(0,(travel-0.035)/0.105))
        let boost = 0.31*ramp*ramp*(3-2*ramp)
        offset = -width*(travel+boost)
      }
      let x = Int32(max(0, min(width - 1, (startX + offset).rounded())))
      let y = Int32(max(0, min(height - 1, (startY - (mode == .vertical ? dy * scale : 0)).rounded())))
      if let old = point, old != (x, y) {
        actions.append(.move(x, y))
        point = (x, y)
      }
      // Discard overshoot so a change of direction is visible immediately.
      // Horizontal paging stays one drag until lift, even at a screen edge.
      if mode == .vertical && (y == 0 || y == Int32(height) - 1) {
        dy = (startY - Double(y)) / scale
      }
      if mode == .horizontal && (x == 0 || x == Int32(width) - 1) {
        dx = (Double(x) - startX + (leftStroke && x==0 ? 0.31*width : 0)) / scale
      }
      return actions
    case .waiting, .finished:
      return []
    }
  }

  private mutating func release(into actions: inout [Action]) {
    guard let (x, y) = point else { return }
    point = nil
    actions.append(.up(x, y))
  }

  mutating func finish() -> [Action] {
    mode = .finished
    var actions: [Action] = []
    release(into: &actions)
    return actions
  }
}
