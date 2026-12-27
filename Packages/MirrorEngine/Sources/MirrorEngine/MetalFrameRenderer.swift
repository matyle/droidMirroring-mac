import Foundation
import Metal
import MetalKit
import CoreVideo
import CoreMedia
import QuartzCore
import SharedModels

/// A single-slot mailbox. The consumer asks for a size first and takes the
/// newest compatible frame *after* acquiring the drawable. A resize during
/// that wait leaves the new frame queued for a correctly sized drawable.
/// Access under frameLock.
struct DisplayMailbox<Frame> {
  private var pending: (frame: Frame, size: CGSize)?
  private var draining = false

  /// True starts exactly one display worker, even if producers race its exit.
  mutating func offer(_ frame: Frame, size: CGSize) -> Bool {
    pending = (frame, size)
    if draining { return false }
    draining = true
    return true
  }

  mutating func nextSize() -> CGSize? {
    if pending == nil { draining = false }
    return pending?.size
  }

  mutating func take(for size: CGSize) -> Frame? {
    guard pending?.size == size else { return nil }
    defer { pending = nil }
    return pending?.frame
  }
}

/// CoreVideo can recycle the underlying IOSurface when the plane wrappers
/// are released. Retain the source and both wrappers until GPU completion.
private struct TextureLease: @unchecked Sendable {
  let source: CVPixelBuffer
  let y: CVMetalTexture
  let cbcr: CVMetalTexture
}

public final class MetalFrameRenderer: @unchecked Sendable {
  public let layer: CAMetalLayer
  private let frameLock = NSLock()
  private var _onDimensionsChanged: (@Sendable (CGSize) -> Void)?
  private var _onFrame: (@Sendable (CVPixelBuffer, CMTime) -> Void)?
  private var _meter: StreamMeter?
  public var onDimensionsChanged: (@Sendable (CGSize) -> Void)? {
    get { frameLock.withLock { _onDimensionsChanged } }
    set { frameLock.withLock { _onDimensionsChanged = newValue } }
  }
  public var onFrame: (@Sendable (CVPixelBuffer, CMTime) -> Void)? {
    get { frameLock.withLock { _onFrame } }
    set { frameLock.withLock { _onFrame = newValue } }
  }
  public var meter: StreamMeter? {
    get { frameLock.withLock { _meter } }
    set { frameLock.withLock { _meter = newValue } }
  }
  private var lastBuffer: CVPixelBuffer?
  private var dimensions: CGSize = .zero
  public var lastDimensions: CGSize { frameLock.withLock { dimensions } }
  public var lastPixelBuffer: CVPixelBuffer? { frameLock.withLock { lastBuffer } }
  private let displayQueue = DispatchQueue(label: "mirror.display", qos: .userInteractive)
  private var mailbox = DisplayMailbox<CVPixelBuffer>()
  private let device: MTLDevice
  private let commandQueue: MTLCommandQueue
  private var textureCache: CVMetalTextureCache?
  private let pipeline: MTLRenderPipelineState
  private let sampler: MTLSamplerState

  public init() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { throw DroidMirroringError.decoder("no Metal device") }
    self.device = device
    guard let queue = device.makeCommandQueue() else { throw DroidMirroringError.decoder("no Metal command queue") }
    self.commandQueue = queue

    let layer = CAMetalLayer()
    layer.device = device
    layer.pixelFormat = .bgra8Unorm
    layer.framebufferOnly = true
    layer.isOpaque = true
    self.layer = layer

    CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)

    let lib = try device.makeLibrary(source: Self.shaderSource, options: nil)
    let desc = MTLRenderPipelineDescriptor()
    desc.vertexFunction = lib.makeFunction(name: "vs_fullscreen")
    desc.fragmentFunction = lib.makeFunction(name: "fs_nv12_bt709")
    desc.colorAttachments[0].pixelFormat = .bgra8Unorm
    pipeline = try device.makeRenderPipelineState(descriptor: desc)

    let samplerDesc = MTLSamplerDescriptor()
    samplerDesc.minFilter = .linear
    samplerDesc.magFilter = .linear
    guard let s = device.makeSamplerState(descriptor: samplerDesc) else { throw DroidMirroringError.decoder("no Metal sampler") }
    sampler = s
  }

  private func record(_ pixelBuffer:CVPixelBuffer) {
    frameLock.withLock { lastBuffer = pixelBuffer }
    if let cb = onFrame {
      let pts = CMTimeMakeWithSeconds(CACurrentMediaTime(), preferredTimescale: 1_000_000_000)
      cb(pixelBuffer, pts)
    }
  }

  private func size(of buffer: CVPixelBuffer) -> CGSize {
    CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
  }

  // The decoder and recorder see every frame. Only pending display work
  // is replaced while Metal waits for a drawable.
  public func renderLatest(pixelBuffer: CVPixelBuffer) {
    record(pixelBuffer)
    let size = size(of: pixelBuffer)
    guard frameLock.withLock({ mailbox.offer(pixelBuffer, size: size) }) else { return }
    displayQueue.async { [weak self] in
      while let self, let target = self.frameLock.withLock({ self.mailbox.nextSize() }) {
        autoreleasepool {
          let drawable = self.acquireDrawable(size: target)
          // Consume even on timeout to avoid spinning on a hidden window.
          let pixelBuffer = self.frameLock.withLock { self.mailbox.take(for: target) }
          if let pixelBuffer, let drawable {
            self.draw(pixelBuffer: pixelBuffer, drawable: drawable)
          }
        }
      }
    }
  }

  public func render(pixelBuffer: CVPixelBuffer) {
    record(pixelBuffer)
    guard let drawable = acquireDrawable(size: size(of: pixelBuffer)) else { return }
    draw(pixelBuffer: pixelBuffer, drawable: drawable)
  }

  private func acquireDrawable(size: CGSize) -> CAMetalDrawable? {
    if layer.drawableSize != size { layer.drawableSize = size }
    let changed = frameLock.withLock {
      guard dimensions != size else { return false }
      dimensions = size
      return true
    }
    if changed, let cb = onDimensionsChanged { DispatchQueue.main.async { cb(size) } }
    let start = CACurrentMediaTime()
    let drawable = layer.nextDrawable()
    meter?.drawableWait(ms: (CACurrentMediaTime() - start) * 1000)
    return drawable
  }

  private func draw(pixelBuffer: CVPixelBuffer, drawable: CAMetalDrawable) {
    guard
      let cache = textureCache,
      let yPlane = makeTexture(cache: cache, pixelBuffer: pixelBuffer, plane: 0, format: .r8Unorm),
      let cbcrPlane = makeTexture(cache: cache, pixelBuffer: pixelBuffer, plane: 1, format: .rg8Unorm),
      let yTex = CVMetalTextureGetTexture(yPlane),
      let cbcrTex = CVMetalTextureGetTexture(cbcrPlane),
      let cmd = commandQueue.makeCommandBuffer()
    else { return }
    let lease = TextureLease(source: pixelBuffer, y: yPlane, cbcr: cbcrPlane)
    frameLock.withLock { lastBuffer = pixelBuffer }

    let rpd = MTLRenderPassDescriptor()
    rpd.colorAttachments[0].texture = drawable.texture
    rpd.colorAttachments[0].loadAction = .clear
    rpd.colorAttachments[0].storeAction = .store
    rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

    guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }
    enc.setRenderPipelineState(pipeline)
    enc.setFragmentTexture(yTex, index: 0)
    enc.setFragmentTexture(cbcrTex, index: 1)
    enc.setFragmentSamplerState(sampler, index: 0)
    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    enc.endEncoding()
    let meter = self.meter
    cmd.addCompletedHandler { [lease, meter] buffer in
      withExtendedLifetime(lease) {
        if buffer.status == .completed { meter?.renderedFrame() }
      }
    }
    if let meter {
      drawable.addPresentedHandler { shown in
        if shown.presentedTime > 0 { meter.presented(at: shown.presentedTime) }
      }
    }
    cmd.present(drawable)
    cmd.commit()
  }

  private func makeTexture(cache: CVMetalTextureCache, pixelBuffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat) -> CVMetalTexture? {
    let w = CVPixelBufferGetWidthOfPlane(pixelBuffer, plane)
    let h = CVPixelBufferGetHeightOfPlane(pixelBuffer, plane)
    var ref: CVMetalTexture?
    guard CVMetalTextureCacheCreateTextureFromImage(nil, cache, pixelBuffer, nil, format, w, h, plane, &ref) == kCVReturnSuccess, let ref else { return nil }
    return ref
  }

  private static let shaderSource = """
  #include <metal_stdlib>
  using namespace metal;

  struct VOut { float4 pos [[position]]; float2 uv; };

  vertex VOut vs_fullscreen(uint vid [[vertex_id]]) {
    float2 pts[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    float2 uvs[3] = { float2(0, 1),   float2(2, 1),  float2(0, -1) };
    VOut o;
    o.pos = float4(pts[vid], 0, 1);
    o.uv = uvs[vid];
    return o;
  }

  fragment float4 fs_nv12_bt709(VOut in [[stage_in]],
                                texture2d<float> yTex   [[texture(0)]],
                                texture2d<float> cbcrTex[[texture(1)]],
                                sampler samp [[sampler(0)]]) {
    float y  = yTex.sample(samp, in.uv).r;
    float2 c = cbcrTex.sample(samp, in.uv).rg - float2(0.5, 0.5);
    float r = y + 1.5748 * c.y;
    float g = y - 0.1873 * c.x - 0.4681 * c.y;
    float b = y + 1.8556 * c.x;
    return float4(r, g, b, 1.0);
  }
  """
}
