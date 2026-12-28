import Foundation
import CoreMedia
import CoreVideo
import os
import ScrcpyClient
import SharedModels

private let log = Logger(subsystem: "com.droidmirroring.app", category: "mirror")

/// One mirror session = one scrcpy server + one VideoStream + one VTDecoder + one renderer host.
/// Owns the receive loop; the caller binds a `FrameSink` to draw frames into a window.
public final class MirrorSession: @unchecked Sendable {
  public enum State: Sendable, Equatable {
    case idle
    case starting
    case streaming
    case stopping
    case stopped
    case failed(String)
  }

  public typealias FrameSink = @Sendable (CVPixelBuffer, CMTime) -> Void

  /// Readable from any thread; the receive task writes it concurrently with the caller.
  public private(set) var state: State {
    get { lock.withLock { _state } }
    set { lock.withLock { _state = newValue } }
  }
  public private(set) var deviceName: String = ""
  public private(set) var dimensions: (width: UInt32, height: UInt32) = (0, 0)
  public private(set) var control: ControlSocketWriter?
  public private(set) var deviceMessageReader: DeviceMessageReader?
  public private(set) var audioEnabled: Bool = false
  /// Invoked when the video stream terminates unexpectedly while `.streaming`.
  public var onUnexpectedDisconnect: (@Sendable (String) -> Void)?
  /// Invoked when the phone's audio could not be started, with the options the session was
  /// launched with. This can happen after `start` has returned.
  public var onAudioDisabled: (@Sendable (ScrcpyOptions, AudioDisabledError) -> Void)?
  /// Invoked when scrcpy-server emits a mid-stream session meta packet (e.g.
  /// phone rotation or Flex Virtual Display resize).
  public var onSessionResize: (@Sendable (_ width: UInt32, _ height: UInt32, _ isClientResize: Bool) -> Void)?

  /// Pause audio playback on the Mac side.  scrcpy still streams audio packets;
  /// they are silently dropped until `resumeAudio()` is called.
  public func pauseAudio() {
    lock.withLock { audioRenderer?.pause() }
  }

  /// Resume audio playback on the Mac side after `pauseAudio()`.
  public func resumeAudio() {
    lock.withLock { audioRenderer?.resume() }
  }

  public let meter = StreamMeter()
  private let frameSink: FrameSink
  private var launcher: ScrcpyServerLauncher?
  private var stream: VideoStream?
  private var decoder: VTDecoder?
  private var receiveTask: Task<Void, Never>?
  private var audioStream: AudioStream?
  private var audioTask: Task<Void, Never>?

  /// Guards `_state` and `audioRenderer`. Calls into the renderer are made while holding it,
  /// so the audio task installing a renderer, pause/resume, and `stop()` are serialised.
  private let lock = NSLock()
  private var _state: State = .idle
  private var audioRenderer: AudioRenderer?

  public init(frameSink: @escaping FrameSink) {
    self.frameSink = frameSink
  }

  public func start(launcher: ScrcpyServerLauncher, options: ScrcpyOptions) async throws {
    meter.reset()
    state = .starting
    self.launcher = launcher           // store BEFORE launch so stop() can clean up on failure
    let sockets = try await launcher.launch(options)
    self.deviceName = sockets.deviceName
    self.dimensions = (sockets.videoWidth, sockets.videoHeight)
    if let controlConn = sockets.control {
      // The control socket is duplex: writer pushes ControlMessages, reader
      // consumes DeviceMessages (clipboard, ack, uhid). NWConnection supports
      // concurrent send/receive on the same instance, so we hand it to both.
      self.control = ControlSocketWriter(connection: controlConn)
      self.deviceMessageReader = DeviceMessageReader(connection: controlConn)
    }

    let codec: VTDecoder.Codec = options.videoCodec == "h264" ? .h264 : .h265
    let meter = self.meter
    let sink = frameSink
    let decoder = VTDecoder(codec: codec) { pixelBuffer, pts in
      meter.frame(pts:pts.value,width:CVPixelBufferGetWidth(pixelBuffer),height:CVPixelBufferGetHeight(pixelBuffer))
      sink(pixelBuffer, pts)
    }
    self.decoder = decoder

    let stream = VideoStream(connection: sockets.video)
    self.stream = stream

    state = .streaming
    receiveTask = Task.detached { [weak self] in
      await self?.runReceiveLoop(stream: stream, decoder: decoder)
    }

    if let audioConn = sockets.audio {
      let aStream = AudioStream(connection: audioConn)
      self.audioStream = aStream
      audioTask = Task.detached { [weak self] in
        await self?.runAudioLoop(stream: aStream, options: options)
      }
      audioEnabled = true
    }
  }

  /// Tears the session down. Returns only after the receive and audio loops have exited,
  /// so the decoder and audio renderer are never released while a loop is still feeding them.
  public func stop() async {
    state = .stopping
    let receiveTask = self.receiveTask
    let audioTask = self.audioTask
    self.receiveTask = nil
    self.audioTask = nil
    receiveTask?.cancel()
    audioTask?.cancel()
    // Cancelling an NWConnection completes its pending receive, which unblocks both loops.
    await stream?.close()
    await audioStream?.close()
    await receiveTask?.value
    await audioTask?.value
    stream = nil
    audioStream = nil
    lock.withLock {
      audioRenderer?.stop()
      audioRenderer = nil
    }
    audioEnabled = false
    await control?.close()
    await deviceMessageReader?.close()
    control = nil
    deviceMessageReader = nil
    decoder?.reset()
    decoder = nil
    if let launcher { await launcher.stop() }
    launcher = nil
    state = .stopped
  }

  private func runAudioLoop(stream: AudioStream, options: ScrcpyOptions) async {
    let codec: AudioCodec
    do {
      codec = try await stream.readCodecHeader()
    } catch {
      log.error("audio codec header failed: \(error.localizedDescription, privacy: .public)")
      if let disabled = error as? AudioDisabledError { onAudioDisabled?(options, disabled) }
      return
    }
    let renderer: AudioRenderer
    do {
      renderer = try AudioRenderer(codec: codec)
    } catch {
      log.error("AudioRenderer init failed: \(error.localizedDescription, privacy: .public)")
      return
    }
    let installed = lock.withLock {
      guard _state != .stopping, _state != .stopped else { return false }
      audioRenderer = renderer
      renderer.start()
      return true
    }
    guard installed else { return }
    while !Task.isCancelled {
      do {
        let frame = try await stream.nextFrame()
        let pts = CMTime(value: CMTimeValue(frame.pts), timescale: 1_000_000)
        try renderer.feed(packet: frame.payload, isConfig: frame.isConfig, pts: pts)
      } catch is CancellationError {
        return
      } catch {
        // Errors caused by stop() closing the socket are expected teardowns, not failures.
        let expected = Task.isCancelled || lock.withLock { _state == .stopping || _state == .stopped }
        if !expected {
          log.error("audio loop error: \(error.localizedDescription, privacy: .public)")
        }
        return
      }
    }
  }

  private func runReceiveLoop(stream: VideoStream, decoder: VTDecoder) async {
    while !Task.isCancelled {
      do {
        let frame = try await stream.nextFrame()
        if let newSize = frame.sessionSize {
          self.dimensions = newSize
          decoder.reset()
          onSessionResize?(newSize.width, newSize.height, frame.isClientResize)
          continue
        }
        let pts = CMTime(value: CMTimeValue(frame.pts), timescale: 1_000_000)
        meter.packet(bytes:frame.payload.count,pts:frame.isConfig ? nil : pts.value)
        try decoder.feed(packet: frame.payload, pts: pts, isConfig: frame.isConfig)
      } catch is CancellationError {
        return
      } catch {
        // Errors caused by stop() closing the socket are not failures.
        let notifyReason: String? = lock.withLock {
          if _state == .streaming {
            let reason = error.localizedDescription
            _state = .failed(reason)
            return reason
          }
          return nil
        }
        if let reason = notifyReason {
          onUnexpectedDisconnect?(reason)
        }
        return
      }
    }
  }
}
