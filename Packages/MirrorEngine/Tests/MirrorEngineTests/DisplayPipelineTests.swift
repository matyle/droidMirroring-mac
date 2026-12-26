import CoreVideo
import Metal
import QuartzCore
import XCTest
@testable import MirrorEngine

final class DisplayPipelineTests: XCTestCase {
  private let portrait = CGSize(width: 726, height: 1600)

  func testResizeDuringDrawableWaitDoesNotStretchOrLoseLastFrame() {
    var box = DisplayMailbox<Int>()
    let landscape = CGSize(width: portrait.height, height: portrait.width)
    XCTAssertTrue(box.offer(1, size: portrait))
    XCTAssertEqual(box.nextSize(), portrait)
    XCTAssertFalse(box.offer(2, size: landscape))
    XCTAssertNil(box.take(for: portrait))
    XCTAssertEqual(box.nextSize(), landscape)
    XCTAssertEqual(box.take(for: landscape), 2)
    XCTAssertNil(box.nextSize())
    XCTAssertTrue(box.offer(3, size: landscape))
  }

  func test120HzSyntheticDrawableStalls() throws {
    // A deterministic arrival every 8.33 ms. Every tenth acquisition
    // stalls for 3 refreshes. This tests queue age only, not display latency.
    var box = DisplayMailbox<Int>()
    var oldAge = [Double](), newAge = [Double]()
    var tick = 0
    for acquisition in 0..<120 {
      XCTAssertTrue(box.offer(tick, size: portrait))
      let target = try XCTUnwrap(box.nextSize())
      let beforeWait = tick
      if acquisition.isMultiple(of: 10) {
        for _ in 0..<3 {
          tick += 1
          XCTAssertFalse(box.offer(tick, size: portrait))
        }
      }
      let selected = try XCTUnwrap(box.take(for: target))
      oldAge.append(Double(tick - beforeWait) * 1000 / 120)
      newAge.append(Double(tick - selected) * 1000 / 120)
      XCTAssertNil(box.nextSize())
      tick += 1
    }
    XCTAssertEqual(oldAge.sorted()[113], 25)
    XCTAssertEqual(newAge.sorted()[113], 0)
  }

  func testSnapshotSeparatesConfigFramesDuplicatePTSAndGPUFallback() throws {
    let meter = StreamMeter()
    meter.packet(bytes: 4, pts: nil)
    meter.packet(bytes: 8, pts: 100)
    meter.packet(bytes: 16, pts: 101)
    meter.frame(pts: 100, width: 726, height: 1600)
    meter.frame(pts: 100, width: 726, height: 1600)
    meter.renderedFrame()
    let snapshot = meter.snapshot()
    XCTAssertTrue(snapshot.renderFallback)
    XCTAssertEqual(snapshot.videoInputFPS, 2 * snapshot.fps)
    XCTAssertEqual(snapshot.decodedFPS, snapshot.videoInputFPS)
    XCTAssertNotNil(snapshot.decodeMS)
    XCTAssertNil(snapshot.presentIntervalP95MS)
    XCTAssertNil(snapshot.drawableWaitP95MS)
    for ms in 1...20 { meter.drawableWait(ms: Double(ms)) }
    let t = CACurrentMediaTime()
    // Simulate deferred callbacks arriving out of order.
    meter.presented(at: t)
    meter.presented(at: t + 2.0 / 120)
    meter.presented(at: t + 1.0 / 120)
    let actual = meter.snapshot()
    XCTAssertFalse(actual.renderFallback)
    XCTAssertEqual(try XCTUnwrap(actual.presentIntervalP95MS), 1000.0 / 120, accuracy: 0.001)
    XCTAssertEqual(actual.drawableWaitP95MS, 19)
    meter.reset()
    meter.presented(at: t - 1)
    let reset = meter.snapshot()
    XCTAssertTrue(reset.renderFallback)
    XCTAssertEqual(reset.decodedFPS, 0)
    XCTAssertNil(reset.drawableWaitP95MS)
  }

  /// On-demand smoke test. No window, phone or stored media required.
  /// MIRROR_METAL_BENCH=1 swift test --filter DisplayPipelineTests
  func testOffscreenMetalBurst() throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["MIRROR_METAL_BENCH"] == "1")
    try XCTSkipUnless(MTLCreateSystemDefaultDevice() != nil)
    let renderer = try MetalFrameRenderer()
    let meter = StreamMeter()
    renderer.meter = meter
    let count = Count()
    renderer.onFrame = { _,_ in count.add() }
    let attributes = [
      kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
      kCVPixelBufferMetalCompatibilityKey: true,
    ] as CFDictionary
    var pool: [CVPixelBuffer] = []
    for _ in 0..<6 {
      var pixelBuffer: CVPixelBuffer?
      let status = CVPixelBufferCreate(nil, 726, 1600,
        kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, attributes, &pixelBuffer)
      XCTAssertEqual(status, kCVReturnSuccess)
      pool.append(try XCTUnwrap(pixelBuffer))
    }
    let start = CACurrentMediaTime()
    for i in 0..<120 {
      let until = start + Double(i) / 120 - CACurrentMediaTime()
      if until > 0 { Thread.sleep(forTimeInterval: until) }
      renderer.renderLatest(pixelBuffer: pool[i % pool.count])
    }
    Thread.sleep(forTimeInterval: 0.06)
    let s = meter.snapshot()
    print("Offscreen Metal: \(s.fps) FPS, GPU fallback=\(s.renderFallback), wait p95 \(String(describing:s.drawableWaitP95MS)) ms")
    XCTAssertEqual(count.value, 120)
    XCTAssertGreaterThan(s.fps, 0)
    XCTAssertTrue(renderer.lastPixelBuffer === pool.last)
  }
}

// All mutable state is protected by the instance lock across callback threads.
private final class Count: @unchecked Sendable {
  private let lock = NSLock()
  private var total = 0
  var value: Int { lock.withLock { total } }
  func add() { lock.withLock { total += 1 } }
}
