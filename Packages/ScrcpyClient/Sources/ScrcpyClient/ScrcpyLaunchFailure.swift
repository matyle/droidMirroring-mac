import Foundation

/// Which part of scrcpy-server failed to start, judged from its own error output.
public enum ScrcpyLaunchFailure: Sendable, Equatable {
  /// The video encoder could not be created or configured for the requested codec.
  /// `listedCodecs` are the codecs the device reported encoders for (empty if it printed none).
  case videoEncoder(listedCodecs: [String])
  /// Audio capture or the audio encoder failed in a way that stopped the server.
  case audio
  /// The requested display does not exist or could not be captured.
  case display
  case unknown

  /// Message fragments come from scrcpy 3.1's server sources, unchanged in 3.3.4:
  /// video/SurfaceEncoder.java, audio/AudioEncoder.java, audio/*Capture.java, video/ScreenCapture.java
  /// (https://github.com/Genymobile/scrcpy/tree/v3.1/server/src/main/java/com/genymobile/scrcpy).
  /// The first error record that matches decides.
  public static func classify(_ log: ScrcpyServerLog) -> ScrcpyLaunchFailure {
    for record in log.errorRecords {
      let firstLine = record.message.prefix { $0 != "\n" }.lowercased()
      if videoEncoderMarkers.contains(where: firstLine.contains) {
        return .videoEncoder(listedCodecs: log.listedVideoCodecs)
      }
      if audioMarkers.contains(where: firstLine.contains) {
        return .audio
      }
      if displayMarkers.contains(where: firstLine.contains) {
        return .display
      }
    }
    return .unknown
  }

  private static let videoEncoderMarkers = [
    "video encoder",            // "Could not create default video encoder for h265", "Video encoder '…' not found"
    "capture/encoding error",
    "video encoding error",
  ]
  private static let audioMarkers = [
    "audio encoder",
    "audio encoding error",
    "audio capture",
    "capture audio",
  ]
  private static let displayMarkers = [
    "display",                  // "Display 2 not found", "Could not create display using …"
  ]
}

/// scrcpy-server did not get as far as streaming. Carries the server's own
/// error lines so the message shown to the user explains the cause.
public struct ScrcpyLaunchError: LocalizedError, Sendable {
  public let failure: ScrcpyLaunchFailure
  /// What the client observed, e.g. the video socket closing early.
  public let reason: String
  /// scrcpy-server error records, verbatim and in order.
  public let serverErrors: [String]

  public init(failure: ScrcpyLaunchFailure, reason: String, serverErrors: [String]) {
    self.failure = failure
    self.reason = reason
    self.serverErrors = serverErrors
  }

  /// Each server record is cut to `maxLinesPerRecord` lines: stack traces and
  /// encoder lists would otherwise fill the alert. The full text is in the log.
  public var errorDescription: String? {
    guard !serverErrors.isEmpty else {
      return "\(reason) (scrcpy-server printed no error)"
    }
    let shown = serverErrors.map { record -> String in
      let lines = record.split(separator: "\n", omittingEmptySubsequences: false)
      guard lines.count > Self.maxLinesPerRecord else { return record }
      return lines.prefix(Self.maxLinesPerRecord).joined(separator: "\n") + "\n    …"
    }
    return "\(reason)\nscrcpy-server said:\n" + shown.joined(separator: "\n")
  }

  static let maxLinesPerRecord = 8
}

public enum ScrcpyFallback {
  /// Options for the next launch attempt after `failure`, or nil when nothing is left to try.
  ///
  /// Each step only ever moves one way (codec → h264, audio → playback → off, display → 0),
  /// so repeated calls end after at most four fallbacks.
  public static func nextOptions(after failure: ScrcpyLaunchFailure, current: ScrcpyOptions) -> ScrcpyOptions? {
    switch failure {
    case .videoEncoder(let listed):
      return switchToH264(current, listedCodecs: listed)
    case .audio:
      return usePlaybackSource(current) ?? disableAudio(current)
    case .display:
      return useDefaultDisplay(current)
    case .unknown:
      // H.264 first: it is the encoder virtually every device has, while scrcpy
      // handles a missing audio source by itself without stopping.
      return switchToH264(current, listedCodecs: [])
        ?? disableAudio(current)
        ?? useDefaultDisplay(current)
    }
  }

  private static func switchToH264(_ options: ScrcpyOptions, listedCodecs: [String]) -> ScrcpyOptions? {
    guard options.videoCodec != "h264" else { return nil }
    guard listedCodecs.isEmpty || listedCodecs.contains("h264") else { return nil }
    var next = options
    next.videoCodec = "h264"
    next.videoEncoder = nil   // a named encoder only serves the codec it was chosen for
    return next
  }

  /// Only replaces scrcpy's default source; a source the user picked is not overridden.
  private static func usePlaybackSource(_ options: ScrcpyOptions) -> ScrcpyOptions? {
    guard options.audioEnabled, options.audioSource == nil else { return nil }
    var next = options
    next.audioSource = "playback"
    return next
  }

  private static func disableAudio(_ options: ScrcpyOptions) -> ScrcpyOptions? {
    guard options.audioEnabled else { return nil }
    var next = options
    next.audioEnabled = false
    return next
  }

  private static func useDefaultDisplay(_ options: ScrcpyOptions) -> ScrcpyOptions? {
    guard options.displayId != 0, options.newDisplay == nil else { return nil }
    var next = options
    next.displayId = 0
    return next
  }
}
