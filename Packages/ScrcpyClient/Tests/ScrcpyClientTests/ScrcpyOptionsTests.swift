import XCTest
@testable import ScrcpyClient

final class ScrcpyOptionsTests: XCTestCase {
  func test_serverArgs_default() {
    let args = ScrcpyOptions().serverArgs(scid: "abc12345")
    XCTAssertTrue(args.contains("scid=abc12345"))
    XCTAssertTrue(args.contains("video_codec=h265"))
    XCTAssertTrue(args.contains("audio=true"))
    XCTAssertTrue(args.contains("control=true"))
    XCTAssertFalse(args.contains(where: { $0.hasPrefix("max_size=") }))
    XCTAssertFalse(args.contains(where: { $0.hasPrefix("new_display=") }))
    XCTAssertFalse(args.contains(where: { $0.hasPrefix("screen_off_timeout=") }))
  }

  func test_serverArgs_screenOffTimeout() {
    let args = ScrcpyOptions(screenOffTimeoutMs: 2_073_600_000).serverArgs(scid: "abc12345")
    XCTAssertTrue(args.contains("screen_off_timeout=2073600000"))
  }

  func test_serverArgs_displayImePolicy() {
    XCTAssertFalse(ScrcpyOptions().serverArgs(scid: "abc12345").contains(where: { $0.hasPrefix("display_ime_policy=") }))
    let args = ScrcpyOptions(newDisplay: "1920x1080/240", displayImePolicy: "local").serverArgs(scid: "abc12345")
    XCTAssertTrue(args.contains("display_ime_policy=local"))
  }

  func test_serverArgs_fusionFreeform() {
    let opts = ScrcpyOptions(audioEnabled: false, maxSize: 1080, newDisplay: "1920x1080/180")
    let args = opts.serverArgs(scid: "deadbeef")
    XCTAssertTrue(args.contains("audio=false"))
    XCTAssertTrue(args.contains("max_size=1080"))
    XCTAssertTrue(args.contains("new_display=1920x1080/180"))
  }

  func test_serverArgs_videoEncoderOnlyWhenSet() {
    XCTAssertFalse(ScrcpyOptions().serverArgs(scid: "1").contains(where: { $0.hasPrefix("video_encoder=") }))
    let args = ScrcpyOptions(videoEncoder: "c2.android.avc.encoder").serverArgs(scid: "1")
    XCTAssertTrue(args.contains("video_encoder=c2.android.avc.encoder"))
  }
}
