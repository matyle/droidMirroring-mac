// All timestamps are monotonic and local to the Mac.
import Foundation
import QuartzCore

// All mutable state is protected by the instance lock across callback threads.
public final class StreamMeter: @unchecked Sendable {
  public struct Sample: Sendable {
    public let renderFallback: Bool
    public let width: Int, height: Int, fps: Double, mbps: Double, decodeMS: Double?
    public let videoInputFPS: Double, decodedFPS: Double
    /// Includes any idle gaps. Only populated when two actual presentation times are available.
    public let presentIntervalP95MS: Double?
    /// Time waiting for CAMetalLayer.nextDrawable(), not network or decode latency.
    public let drawableWaitP95MS: Double?
  }

  private let lock = NSLock()
  private var started = CACurrentMediaTime()
  private var incoming = [(time: Double, bytes: Int, picture: Bool)]()
  private var decoded = [(time: Double, ms: Double?)]()
  private var waits = [(time: Double, ms: Double)]()
  private var shown = [Double](), rendered = [Double]()
  private var pending = [Int64: Double]()
  private var width = 0, height = 0

  public init() {}

  func reset() {
    lock.withLock {
      incoming = []; shown = []; rendered = []; decoded = []; pending = [:]; waits = []
      started = CACurrentMediaTime()
      width = 0; height = 0
    }
  }

  func packet(bytes: Int, pts: Int64?) {
    lock.withLock {
      let time = CACurrentMediaTime()
      incoming.append((time, bytes, pts != nil))
      if let pts {
        if pending.count > 256 {
          let staleCutoff = time - 2
          pending = pending.filter { $0.value > staleCutoff }
          if pending.count > 256 { pending.removeAll() }
        }
        pending[pts] = time
      }
      if incoming.count > 1024 { incoming.removeFirst(512) }
    }
  }

  func frame(pts: Int64, width: Int, height: Int) {
    lock.withLock {
      self.width = width
      self.height = height
      let time = CACurrentMediaTime()
      let ms = pending.removeValue(forKey: pts).map { (time - $0) * 1000 }
      // Duplicate or unavailable PTS still represents an actual decoder output.
      decoded.append((time, ms))
      if decoded.count > 1024 { decoded.removeFirst(512) }
    }
  }

  func drawableWait(ms: Double) {
    lock.withLock {
      waits.append((CACurrentMediaTime(), ms))
      if waits.count > 1024 { waits.removeFirst(512) }
    }
  }

  public func renderedFrame() {
    lock.withLock {
      rendered.append(CACurrentMediaTime())
      if rendered.count > 1024 { rendered.removeFirst(512) }
    }
  }

  public func presented(at time: Double = CACurrentMediaTime()) {
    lock.withLock {
      guard time >= started else { return }
      shown.append(time)
      if shown.count > 1024 { shown.removeFirst(512) }
    }
  }

  private static func p95(_ values: [Double]) -> Double? {
    guard !values.isEmpty else { return nil }
    return values.sorted()[(95 * values.count - 1) / 100]
  }

  public func snapshot() -> Sample {
    // Release the lock before filtering and sorting so polling does not stall video callbacks.
    let (start, width, height, input, output, presented, rendered, waits) = lock.withLock {
      (started, self.width, self.height, incoming, decoded, shown, self.rendered, self.waits)
    }
    let time = CACurrentMediaTime()
    let cutoff = time - 2
    let duration = max(0.25, min(2, time - start))
    let packets = input.filter { $0.time > cutoff }
    let frames = output.filter { $0.time > cutoff }
    let bytes = packets.reduce(0) { $0 + $1.bytes }
    let decode = frames.compactMap(\.ms)
    let times = presented.filter { $0 > cutoff }.sorted()
    let intervals = zip(times, times.dropFirst()).map { ($1 - $0) * 1000 }
    let fallback = presented.isEmpty
    let count = fallback ? rendered.filter { $0 > cutoff }.count : times.count
    return Sample(
      renderFallback: fallback, width: width, height: height,
      fps: Double(count) / duration, mbps: Double(bytes) * 8e-6 / duration,
      decodeMS: decode.isEmpty ? nil : decode.reduce(0, +) / Double(decode.count),
      videoInputFPS: Double(packets.filter(\.picture).count) / duration,
      decodedFPS: Double(frames.count) / duration,
      presentIntervalP95MS: Self.p95(intervals),
      drawableWaitP95MS: Self.p95(waits.filter { $0.time > cutoff }.map(\.ms)))
  }
}
