import Foundation
import Network
import os
import ADBKit
import SharedModels

private let log = Logger(subsystem: "com.droidmirroring.app", category: "scrcpy")

/// scrcpy-server protocol version this client targets.
/// Must match the bundled `scrcpy-server-v<X>.jar` in App/Resources/.
public enum ScrcpyServerVersion {
  public static let current = "5.1"
}

public struct ScrcpyOptions: Sendable {
  public var videoBitRate: Int        // bps
  public var maxFps: Int
  public var videoCodec: String       // "h264" | "h265" | "av1"
  public var videoEncoder: String?    // MediaCodec name, e.g. "c2.android.avc.encoder"; nil = device default
  /// "display" (default, omitted) or "camera" (phone camera streaming).
  public var videoSource: String?
  public var cameraFacing: String?    // "front" | "back" | "external"
  public var cameraSize: String?      // e.g. "1920x1080"
  public var cameraFps: Int?
  public var audioCodec: String       // "aac" | "opus" | "raw"
  public var audioEnabled: Bool
  /// Optional scrcpy `audio_source`: "output" | "playback" | "mic". nil = scrcpy default ("output").
  public var audioSource: String?
  /// Duplicate audio on both device and Mac (requires Android 13+ with `audio_source=playback`).
  public var audioDup: Bool
  public var controlEnabled: Bool
  public var maxSize: Int             // 0 = native
  public var displayId: Int           // 0 = default; foldables: pick the active panel
  public var newDisplay: String?      // "1920x1080/180" for Fusion freeform
  /// scrcpy 4.0+: allows resizing the virtual display dynamically via `TYPE_RESIZE_DISPLAY`.
  public var flexDisplay: Bool
  /// Device `screen_off_timeout` (ms) for the session's lifetime; the server's
  /// cleanup process restores the previous value when the session ends. nil = untouched.
  public var screenOffTimeoutMs: Int?
  /// Where the on-screen keyboard and IME candidates of `displayId` / `newDisplay` appear:
  /// "local" (on that display), "fallback" (the phone's main screen), "hide". nil = untouched.
  public var displayImePolicy: String?

  public init(
    videoBitRate: Int = 4_000_000,
    maxFps: Int = 60,
    videoCodec: String = "h265",
    videoEncoder: String? = nil,
    videoSource: String? = nil,
    cameraFacing: String? = nil,
    cameraSize: String? = nil,
    cameraFps: Int? = nil,
    audioCodec: String = "opus",
    audioEnabled: Bool = true,
    audioSource: String? = nil,
    audioDup: Bool = false,
    controlEnabled: Bool = true,
    maxSize: Int = 0,
    displayId: Int = 0,
    newDisplay: String? = nil,
    flexDisplay: Bool = false,
    screenOffTimeoutMs: Int? = nil,
    displayImePolicy: String? = nil
  ) {
    self.videoBitRate = videoBitRate
    self.maxFps = maxFps
    self.videoCodec = videoCodec
    self.videoEncoder = videoEncoder
    self.videoSource = videoSource
    self.cameraFacing = cameraFacing
    self.cameraSize = cameraSize
    self.cameraFps = cameraFps
    self.audioCodec = audioCodec
    self.audioEnabled = audioEnabled
    self.audioSource = audioSource
    self.audioDup = audioDup
    self.controlEnabled = controlEnabled
    self.maxSize = maxSize
    self.displayId = displayId
    self.newDisplay = newDisplay
    self.flexDisplay = flexDisplay
    self.screenOffTimeoutMs = screenOffTimeoutMs
    self.displayImePolicy = displayImePolicy
  }

  func serverArgs(scid: String) -> [String] {
    let isCamera = videoSource == "camera"
    var args: [String] = [
      "scid=\(scid)",
      "log_level=info",
      "video_codec=\(videoCodec)",
      "video_bit_rate=\(videoBitRate)",
      "audio=\(audioEnabled ? "true" : "false")",
      "audio_codec=\(audioCodec)",
      "control=\(controlEnabled ? "true" : "false")",
      "tunnel_forward=false",
      "cleanup=true",
      "raw_stream=false",
    ]
    if isCamera {
      args.append("video_source=camera")
      if let cameraFacing, !cameraFacing.isEmpty { args.append("camera_facing=\(cameraFacing)") }
      if let cameraSize, !cameraSize.isEmpty { args.append("camera_size=\(cameraSize)") }
      if let cameraFps, cameraFps > 0 { args.append("camera_fps=\(cameraFps)") }
    } else {
      args.append("max_fps=\(maxFps)")
      args.append("display_id=\(displayId)")
      if maxSize > 0 { args.append("max_size=\(maxSize)") }
      if let nd = newDisplay { args.append("new_display=\(nd)") }
      if flexDisplay { args.append("flex_display=true") }
      if let ms = screenOffTimeoutMs { args.append("screen_off_timeout=\(ms)") }
      if let policy = displayImePolicy { args.append("display_ime_policy=\(policy)") }
    }
    if let videoEncoder { args.append("video_encoder=\(videoEncoder)") }
    if audioEnabled {
      if let audioSource, !audioSource.isEmpty { args.append("audio_source=\(audioSource)") }
      if audioDup { args.append("audio_dup=true") }
    }
    return args
  }
}

public actor ScrcpyServerLauncher {
  public struct Sockets: Sendable {
    public let video: NWConnection
    public let audio: NWConnection?
    public let control: NWConnection?
    public let deviceName: String
    public let videoWidth: UInt32
    public let videoHeight: UInt32

    public init(
      video: NWConnection,
      audio: NWConnection?,
      control: NWConnection?,
      deviceName: String,
      videoWidth: UInt32,
      videoHeight: UInt32
    ) {
      self.video = video
      self.audio = audio
      self.control = control
      self.deviceName = deviceName
      self.videoWidth = videoWidth
      self.videoHeight = videoHeight
    }
  }

  public struct Resources: Sendable {
    public let serverJar: URL          // path to scrcpy-server-vX.jar
    public let adbBinary: URL?         // bundled `adb` used for `push` fallback

    public init(serverJar: URL, adbBinary: URL?) {
      self.serverJar = serverJar
      self.adbBinary = adbBinary
    }
  }

  private let adb: ADBClient
  private let serial: String
  private let resources: Resources
  private let sessionId: String
  private var acceptor: SocketAcceptor?
  private var shellConnection: ADBConnection?
  private var serverOutput: ServerOutput?
  private var localAbstractName: String { "scrcpy_\(sessionId)" }
  private var remoteJarPath: String { "/data/local/tmp/scrcpy-server-\(sessionId).jar" }

  public init(adb: ADBClient, serial: String, resources: Resources) {
    self.adb = adb
    self.serial = serial
    self.resources = resources
    // scid is parsed by scrcpy-server with Java `Integer.parseInt(s, 16)`,
    // so the high bit must stay clear (max value 0x7fffffff).
    self.sessionId = String(format: "%08x", UInt32.random(in: 0..<0x7FFF_FFFF))
  }

  /// Throws `ScrcpyLaunchError` when scrcpy-server starts but stops before
  /// streaming; other errors come from pushing the jar or setting up `adb reverse`.
  public func launch(_ options: ScrcpyOptions) async throws -> Sockets {
    // 1. push the server jar to /data/local/tmp/
    try await pushServerJar()

    // 2. listen locally for the reverse-forwarded sockets
    let socketCount = 1 + (options.audioEnabled ? 1 : 0) + (options.controlEnabled ? 1 : 0)
    let acceptor = try SocketAcceptor(expected: socketCount)
    let localPort = try await acceptor.start()
    self.acceptor = acceptor

    // 3. ask the device to forward `localabstract:<name>` → `tcp:<localPort>`
    try await adb.reverse(remoteUnixSocket: localAbstractName, localPort: Int(localPort), serial: serial)

    // 4. spawn `app_process` on the device. The shell connection stays open for
    //    the server's lifetime; its output is the server's log.
    let conn = ADBConnection(host: "127.0.0.1", port: 5037)
    try await conn.open()
    try await conn.sendCommand("host:transport:\(serial)")
    let cmd = buildAppProcessCommand(options: options)
    try await conn.sendCommand("shell:\(cmd)")
    self.shellConnection = conn
    let output = ServerOutput()
    self.serverOutput = output
    drainShellOutput(conn, into: output, acceptor: acceptor)

    // 5. accept sockets in order: video → audio → control
    do {
      let videoConn = try await acceptor.next()
      let videoMeta = try await readVideoMetadata(videoConn)

      var audioConn: NWConnection?
      if options.audioEnabled {
        do {
          audioConn = try await acceptor.next()
        } catch {
          throw await launchError(reason: "audio socket did not connect: \(error.localizedDescription)", fallback: .audio)
        }
      }

      var controlConn: NWConnection?
      if options.controlEnabled {
        controlConn = try await acceptor.next()
      }

      return Sockets(
        video: videoConn,
        audio: audioConn,
        control: controlConn,
        deviceName: videoMeta.deviceName,
        videoWidth: videoMeta.width,
        videoHeight: videoMeta.height
      )
    } catch let error as ScrcpyLaunchError {
      throw error
    } catch {
      throw await launchError(reason: error.localizedDescription, fallback: .unknown)
    }
  }

  /// Builds the error for a server that stopped during startup. Waits briefly
  /// for the shell stream to end: the server closes its sockets before its
  /// last log lines reach us.
  private func launchError(reason: String, fallback: ScrcpyLaunchFailure) async -> ScrcpyLaunchError {
    guard let output = serverOutput else {
      return ScrcpyLaunchError(failure: fallback, reason: reason, serverErrors: [])
    }
    await output.waitForEnd(timeout: 2)
    let serverLog = ScrcpyServerLog.parse(await output.text)
    var failure = ScrcpyLaunchFailure.classify(serverLog)
    if failure == .unknown { failure = fallback }
    let serverErrors = serverLog.errorRecords.map(\.message)
    log.error("scrcpy-server launch failed (\(String(describing: failure), privacy: .public)): \(reason, privacy: .public)")
    return ScrcpyLaunchError(failure: failure, reason: reason, serverErrors: serverErrors)
  }

  public func stop() async {
    if let shell = shellConnection { await shell.close() }
    shellConnection = nil
    await acceptor?.stop()
    acceptor = nil
    try? await adb.removeReverse(remoteUnixSocket: localAbstractName, serial: serial)
    // NOTE: previous versions ran `adb shell ime reset` here to fix a Samsung
    // Android 16 quirk where IME focus stays pinned to the dead mirror
    // surface. But `ime reset` on Samsung is destructive — it resets the full
    // enabled-IMEs list, sometimes disabling third-party keyboards the user
    // installed. We removed it. If users hit the "no keyboard after mirror"
    // bug, the cheap workaround is tapping any text field once on the device.
  }

  // MARK: push

  /// scrcpy-server.jar push. M2: shell out to the bundled `adb` binary.
  /// M3 will replace this with a native SyncSession.send().
  private func pushServerJar() async throws {
    guard let adbBinary = resources.adbBinary else {
      throw DroidMirroringError.scrcpyProtocol("bundled adb binary missing; run scripts/fetch-adb.sh")
    }
    let process = Process()
    process.executableURL = adbBinary
    process.arguments = ["-s", serial, "push", resources.serverJar.path, remoteJarPath]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      throw DroidMirroringError.scrcpyProtocol("adb push failed: \(String(data: data, encoding: .utf8) ?? "")")
    }
  }

  // MARK: app_process

  private func buildAppProcessCommand(options: ScrcpyOptions) -> String {
    let args = options.serverArgs(scid: sessionId).joined(separator: " ")
    return "CLASSPATH=\(remoteJarPath) app_process / com.genymobile.scrcpy.Server \(ScrcpyServerVersion.current) \(args)"
  }

  private func drainShellOutput(_ conn: ADBConnection, into output: ServerOutput, acceptor: SocketAcceptor) {
    Task.detached {
      while !Task.isCancelled {
        let chunk = (try? await conn.readAvailable(maxLength: 4096)) ?? Data()
        if chunk.isEmpty { break }
        for line in await output.append(chunk) {
          log.notice("scrcpy-server: \(line, privacy: .public)")
        }
      }
      for line in await output.finish() {
        log.notice("scrcpy-server: \(line, privacy: .public)")
      }
      await acceptor.abort(DroidMirroringError.scrcpyProtocol("scrcpy-server exited"))
    }
  }

  // MARK: video metadata

  /// scrcpy 4.x / 5.x video socket starts with:
  ///   64 bytes: device name (null-padded UTF-8)
  ///   4 bytes:  codec id (FourCC, big-endian, e.g. "h264"; 0/1 = disabled)
  ///   12 bytes: initial session meta packet:
  ///     bytes 0-3 : flags (bit 31 = PACKET_FLAG_SESSION, bit 0 = isClientResize)
  ///     bytes 4-7 : width (big-endian u32)
  ///     bytes 8-11: height (big-endian u32)
  private struct VideoMetadata {
    let deviceName: String
    let codecId: UInt32
    let width: UInt32
    let height: UInt32
  }

  private func readVideoMetadata(_ conn: NWConnection) async throws -> VideoMetadata {
    let nameBytes = try await readExact(conn, count: 64)
    let name = String(data: nameBytes, encoding: .utf8)?
      .trimmingCharacters(in: CharacterSet(charactersIn: "\0")) ?? ""
    let codecId = try await readUInt32(conn)
    // Codec id 0 / 1 means the server disabled the stream instead of sending a header:
    // https://github.com/Genymobile/scrcpy/blob/v5.1/server/src/main/java/com/genymobile/scrcpy/device/Streamer.java
    if codecId == 0 || codecId == 1 {
      throw DroidMirroringError.scrcpyProtocol("scrcpy-server disabled the video stream (code \(codecId))")
    }
    let sessionFlags = try await readUInt32(conn)
    guard (sessionFlags & 0x8000_0000) != 0 else {
      throw DroidMirroringError.scrcpyProtocol("expected initial video session meta packet (got flags=0x\(String(sessionFlags, radix: 16)))")
    }
    let width = try await readUInt32(conn)
    let height = try await readUInt32(conn)
    return VideoMetadata(deviceName: name, codecId: codecId, width: width, height: height)
  }

  private func readUInt32(_ conn: NWConnection) async throws -> UInt32 {
    try await readExact(conn, count: 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.bigEndian
  }

  private func readExact(_ conn: NWConnection, count: Int) async throws -> Data {
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
      conn.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
        if let error { cont.resume(throwing: error); return }
        guard let data, data.count == count else {
          cont.resume(throwing: DroidMirroringError.scrcpyProtocol("video socket closed before the video header arrived"))
          return
        }
        cont.resume(returning: data)
      }
    }
  }
}

/// Accumulates scrcpy-server's shell output and splits it into lines. Bytes are
/// kept until a newline arrives so a UTF-8 sequence split across reads stays intact.
/// Only the first `maxKeptLines` lines are kept for `text`: startup failures are
/// explained there, and the server keeps running (and may log) for hours.
private actor ServerOutput {
  private static let maxKeptLines = 500
  private var partial = Data()
  private var lines: [String] = []
  private var ended = false

  var text: String { lines.joined(separator: "\n") }

  /// Returns the lines completed by `chunk`.
  func append(_ chunk: Data) -> [String] {
    partial.append(chunk)
    var completed: [String] = []
    while let newline = partial.firstIndex(of: UInt8(ascii: "\n")) {
      completed.append(decode(partial[partial.startIndex..<newline]))
      partial.removeSubrange(partial.startIndex...newline)
    }
    lines.append(contentsOf: completed.prefix(max(0, Self.maxKeptLines - lines.count)))
    return completed
  }

  /// Marks the stream ended; returns the trailing line without a newline, if any.
  func finish() -> [String] {
    ended = true
    guard !partial.isEmpty else { return [] }
    let last = decode(partial)
    partial.removeAll()
    lines.append(last)
    return [last]
  }

  func waitForEnd(timeout: TimeInterval) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !ended, Date() < deadline {
      try? await Task.sleep(nanoseconds: 50_000_000)
    }
  }

  private func decode(_ bytes: Data) -> String {
    String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
  }
}
