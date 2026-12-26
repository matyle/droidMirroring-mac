import Foundation

// Convert NSTouch coordinates (72 points per inch) to physical millimetres.
struct RecentSwipe {
  enum Direction: Equatable { case home, overview, down }
  enum Hint: Equatable { case none, overview, home }
  private var origin: CGPoint?
  private var committed = false
  private(set) var tracking = false
  private(set) var hint: Hint = .none

  private var steadyPoint:CGPoint?
  private(set) var deadline:TimeInterval?
  static let pause:TimeInterval=0.13
  private mutating func disarm() {
    deadline=nil
    steadyPoint=nil
  }
  mutating func settle(at time:TimeInterval) -> Direction? {
    guard tracking, !committed, let deadline, time >= deadline else {return nil}
    committed=true
    disarm()
    hint = .none
    return .overview
  }

  static let standardTravel = 26.0
  static func millimetres(_ point:CGPoint, size:CGSize) -> CGPoint {
    let width = size.width > 0 ? size.width * 25.4 / 72 : 130
    let height = size.height > 0 ? size.height * 25.4 / 72 : 80
    return CGPoint(x:point.x * width, y:point.y * height)
  }

  mutating func update(_ points:[CGPoint], homeDistance:CGFloat = standardTravel, height:CGFloat = 80, now:TimeInterval = ProcessInfo.processInfo.systemUptime) -> Direction? {
    if points.count < 3 {
      // Decide once on first lift. Remaining fingers cannot start a scroll.
      let result:Direction? = committed ? nil : (hint == .home ? .home : hint == .overview ? .overview : nil)
      disarm()
      committed = tracking
      hint = .none
      if points.isEmpty { self=Self() }
      return result
    }
    tracking=true
    guard points.count==3, !committed else {
      committed=true; disarm(); hint = .none; return nil
    }
    let center=CGPoint(x:points.reduce(0){$0+$1.x}/3,y:points.reduce(0){$0+$1.y}/3)
    guard let start=origin else {origin=center;return nil}
    let dy=center.y-start.y
    let lateral = abs(center.x-start.x)
    // Once a destination is shown, ignore small changes as the fingers lift.
    let minimum:CGFloat = hint == .none ? 6 : 4
    guard abs(dy) >= minimum && abs(dy) >= lateral * 1.15 else {
      disarm(); hint = .none; return nil
    }
    if dy < 0 {
      guard dy <= -6 else { disarm(); hint = .none; return nil }
      committed=true; disarm(); hint = .none; return .down
    }
    // From a low start, releasing in the middle still means Overview.
    // From a high start, the upper edge must remain reachable.
    let base = min(36,max(16,homeDistance))
    let threshold = min(max(10,0.88*height-start.y),max(base,0.64*height-start.y))
    let boundary = hint == .home ? threshold - 3 : threshold
    let atEdge = points.contains { $0.y >= height*0.975 } && dy >= 10
    hint = dy >= boundary || atEdge ? .home : .overview
    if atEdge {
      disarm()
    } else if let anchor=steadyPoint, hypot(center.x-anchor.x,center.y-anchor.y)<0.85 {
      return settle(at:now)
    } else {
      steadyPoint=center
      deadline=now+Self.pause
    }
    return nil
  }
}

enum PhoneSurface {
  case home, recentTasks, other, unknown
  static func current(_ report:String, requestedRecents:Bool) -> Self {
    let lines=report.split(whereSeparator:\.isNewline)
    if lines.contains("OVERVIEW_ACTIVE") { return .recentTasks }
    if lines.contains("HOME_ACTIVE") { return .home }
    if lines.contains("LAUNCHER") { return requestedRecents ? .recentTasks : .home }
    return lines.contains("OTHER") ? .other : .unknown
  }
}
