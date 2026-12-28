import XCTest
@testable import ScrcpyClient

/// Fixtures marked "captured" are verbatim scrcpy-server v3.1 output from an
/// Android emulator; the others are assembled from the message strings in the
/// v3.1 server sources for failures an emulator cannot produce.
final class ScrcpyLaunchFailureTests: XCTestCase {

  // captured: video_codec=h265 video_encoder=nope
  private let unknownEncoderOutput = """
    [server] INFO: Device: [Google] google sdk_gphone16k_arm64 (Android 17)
    [server] ERROR: Video encoder 'nope' for h265 not found
    List of video encoders:
        --video-codec=h264 --video-encoder=c2.android.avc.encoder         (sw)
        --video-codec=h264 --video-encoder=OMX.google.h264.encoder        (sw) (alias for c2.android.avc.encoder)
        --video-codec=h265 --video-encoder=c2.android.hevc.encoder        (sw)
        --video-codec=av1 --video-encoder=c2.android.av1.encoder          (sw)

    """

  // captured: video_codec=h265 video_encoder=c2.android.avc.encoder
  private let mismatchedEncoderOutput = """
    [server] INFO: Device: [Google] google sdk_gphone16k_arm64 (Android 17)
    [server] ERROR: Video encoder type for "c2.android.avc.encoder" (video/avc) does not match codec type (video/hevc)

    """

  // captured: display_id=42
  private let missingDisplayOutput = """
    [server] INFO: Device: [Google] google sdk_gphone16k_arm64 (Android 17)
    [server] ERROR: Display 42 not found
    List of displays:
        --display-id=0    (1080x2340)

    """

  // captured: video_codec=bogus
  private let badArgumentOutput = """
    [server] ERROR: Video codec bogus not supported
    java.lang.IllegalArgumentException: Video codec bogus not supported
    \tat com.genymobile.scrcpy.Options.parse(Options.java:327)
    \tat com.genymobile.scrcpy.Server.internalMain(Server.java:218)

    """

  // SurfaceEncoder.createMediaCodec on a device with no HEVC encoder at all.
  private let noHevcEncoderOutput = """
    [server] INFO: Device: [ZTE] ZTE F50 (Android 13)
    [server] ERROR: Could not create default video encoder for h265
    List of video encoders:
        --video-codec=h264 --video-encoder=c2.unisoc.avc.encoder          (hw) [vendor]

    """

  // AudioEncoder.createMediaCodec when the device has no OPUS encoder.
  private let noOpusEncoderOutput = """
    [server] INFO: Device: [ZTE] ZTE F50 (Android 13)
    [server] ERROR: Could not create default audio encoder for opus
    List of audio encoders:
        --audio-codec=aac --audio-encoder=c2.android.aac.encoder          (sw)
    [server] ERROR: Audio encoding error
    java.io.IOException: No encoder for audio/opus

    """

  // MARK: parse

  func test_parse_joinsContinuationLinesIntoRecord() {
    let log = ScrcpyServerLog.parse(unknownEncoderOutput)
    XCTAssertEqual(log.records.map(\.level), [.info, .error])
    let error = log.records[1].message
    XCTAssertTrue(error.hasPrefix("Video encoder 'nope' for h265 not found\nList of video encoders:"))
    XCTAssertEqual(error.split(separator: "\n").count, 6)
  }

  func test_parse_unprefixedOutputBeforeServerStartIsKeptAsError() {
    let log = ScrcpyServerLog.parse("Aborted \n")
    XCTAssertEqual(log.records, [.init(level: .other, message: "Aborted ")])
    XCTAssertEqual(log.errorRecords.count, 1)
  }

  func test_parse_stripsCarriageReturns() {
    let log = ScrcpyServerLog.parse("[server] WARN: a\r\n[server] ERROR: b\r\n")
    XCTAssertEqual(log.records, [.init(level: .warn, message: "a"), .init(level: .error, message: "b")])
  }

  func test_errorRecords_excludeInfoAndWarn() {
    let log = ScrcpyServerLog.parse("[server] INFO: x\n[server] WARN: y\n[server] ERROR: z\n")
    XCTAssertEqual(log.errorRecords.map(\.message), ["z"])
  }

  func test_listedVideoCodecs_readsEncoderListInOrderWithoutDuplicates() {
    XCTAssertEqual(ScrcpyServerLog.parse(unknownEncoderOutput).listedVideoCodecs, ["h264", "h265", "av1"])
    XCTAssertEqual(ScrcpyServerLog.parse(mismatchedEncoderOutput).listedVideoCodecs, [])
  }

  // MARK: classify

  func test_classify_videoEncoderFailures() {
    XCTAssertEqual(classify(unknownEncoderOutput), .videoEncoder(listedCodecs: ["h264", "h265", "av1"]))
    XCTAssertEqual(classify(mismatchedEncoderOutput), .videoEncoder(listedCodecs: []))
    XCTAssertEqual(classify(noHevcEncoderOutput), .videoEncoder(listedCodecs: ["h264"]))
    XCTAssertEqual(classify("[server] ERROR: Capture/encoding error: java.lang.IllegalStateException: x\n"),
                   .videoEncoder(listedCodecs: []))
  }

  func test_classify_audioFailure() {
    XCTAssertEqual(classify(noOpusEncoderOutput), .audio)
    XCTAssertEqual(classify("[server] ERROR: Could not capture audio playback\n"), .audio)
  }

  func test_classify_displayFailure() {
    XCTAssertEqual(classify(missingDisplayOutput), .display)
  }

  func test_classify_unrecognisedOrSilentServerIsUnknown() {
    XCTAssertEqual(classify(badArgumentOutput), .unknown)
    XCTAssertEqual(classify(""), .unknown)
    XCTAssertEqual(classify("[server] INFO: Device: [ZTE] ZTE F50 (Android 13)\n"), .unknown)
  }

  func test_classify_firstMatchingErrorWins() {
    let output = "[server] ERROR: Video encoding error\n[server] ERROR: Audio encoding error\n"
    XCTAssertEqual(classify(output), .videoEncoder(listedCodecs: []))
  }

  // MARK: fallback

  func test_fallback_videoEncoderSwitchesToH264AndDropsNamedEncoder() {
    let current = ScrcpyOptions(videoCodec: "h265", videoEncoder: "c2.foo.hevc.encoder", audioEnabled: true)
    let next = ScrcpyFallback.nextOptions(after: .videoEncoder(listedCodecs: ["h264"]), current: current)
    XCTAssertEqual(next?.videoCodec, "h264")
    XCTAssertNil(next?.videoEncoder)
    XCTAssertEqual(next?.audioEnabled, true)
  }

  func test_fallback_videoEncoderGivesUpWhenH264IsNotListedOrAlreadyUsed() {
    XCTAssertNil(ScrcpyFallback.nextOptions(after: .videoEncoder(listedCodecs: ["h265"]),
                                            current: ScrcpyOptions(videoCodec: "h265")))
    XCTAssertNil(ScrcpyFallback.nextOptions(after: .videoEncoder(listedCodecs: []),
                                            current: ScrcpyOptions(videoCodec: "h264")))
  }

  func test_fallback_audioTriesPlaybackSourceBeforeDisablingAudio() {
    let playback = ScrcpyFallback.nextOptions(after: .audio, current: ScrcpyOptions(videoCodec: "h265", audioEnabled: true))
    XCTAssertEqual(playback?.audioSource, "playback")
    XCTAssertEqual(playback?.audioEnabled, true)
    XCTAssertEqual(playback?.videoCodec, "h265")
    XCTAssertEqual(playback.flatMap { ScrcpyFallback.nextOptions(after: .audio, current: $0) }?.audioEnabled, false)
  }

  func test_fallback_audioDisablesAudioOnlyWhenSourceWasChosen() {
    let current = ScrcpyOptions(videoCodec: "h265", audioEnabled: true, audioSource: "mic")
    let next = ScrcpyFallback.nextOptions(after: .audio, current: current)
    XCTAssertEqual(next?.audioEnabled, false)
    XCTAssertEqual(next?.videoCodec, "h265")
    XCTAssertNil(ScrcpyFallback.nextOptions(after: .audio, current: ScrcpyOptions(audioEnabled: false)))
  }

  func test_fallback_displayMovesToDefaultDisplayButNotForNewDisplay() {
    XCTAssertEqual(ScrcpyFallback.nextOptions(after: .display, current: ScrcpyOptions(displayId: 2))?.displayId, 0)
    XCTAssertNil(ScrcpyFallback.nextOptions(after: .display, current: ScrcpyOptions(displayId: 0)))
    XCTAssertNil(ScrcpyFallback.nextOptions(after: .display,
                                            current: ScrcpyOptions(displayId: 2, newDisplay: "1920x1080/160")))
  }

  func test_fallback_unknownTriesH264ThenAudioOffThenDefaultDisplay() {
    var options = ScrcpyOptions(videoCodec: "h265", audioEnabled: true, displayId: 3)
    var steps: [String] = []
    while let next = ScrcpyFallback.nextOptions(after: .unknown, current: options) {
      steps.append("\(next.videoCodec)/\(next.audioEnabled)/\(next.displayId)")
      options = next
    }
    XCTAssertEqual(steps, ["h264/true/3", "h264/false/3", "h264/false/0"])
  }

  func test_fallback_terminatesForAnySequenceOfFailures() {
    let failures: [ScrcpyLaunchFailure] = [
      .videoEncoder(listedCodecs: []), .videoEncoder(listedCodecs: ["h264", "h265"]), .audio, .display, .unknown,
    ]
    for first in failures {
      for repeated in failures {
        var options = ScrcpyOptions(videoCodec: "h265", audioEnabled: true, displayId: 1)
        var count = 0
        var failure = first
        while let next = ScrcpyFallback.nextOptions(after: failure, current: options) {
          options = next
          failure = repeated
          count += 1
          XCTAssertLessThanOrEqual(count, 4, "\(first) then \(repeated) did not terminate")
          if count > 4 { break }
        }
      }
    }
  }

  // MARK: error message

  func test_launchError_includesServerErrorsAndTruncatesLongRecords() {
    let log = ScrcpyServerLog.parse(badArgumentOutput + String(repeating: "\tat x.y(Z.java:1)\n", count: 20))
    let error = ScrcpyLaunchError(failure: .unknown, reason: "video socket closed",
                                  serverErrors: log.errorRecords.map(\.message))
    let text = error.errorDescription ?? ""
    XCTAssertTrue(text.hasPrefix("video socket closed\nscrcpy-server said:\nVideo codec bogus not supported"))
    XCTAssertTrue(text.hasSuffix("…"))
    XCTAssertEqual(text.split(separator: "\n").count, 2 + ScrcpyLaunchError.maxLinesPerRecord + 1)
  }

  func test_launchError_saysWhenServerPrintedNothing() {
    let error = ScrcpyLaunchError(failure: .unknown, reason: "video socket closed", serverErrors: [])
    XCTAssertEqual(error.errorDescription, "video socket closed (scrcpy-server printed no error)")
  }

  private func classify(_ output: String) -> ScrcpyLaunchFailure {
    ScrcpyLaunchFailure.classify(ScrcpyServerLog.parse(output))
  }
}
