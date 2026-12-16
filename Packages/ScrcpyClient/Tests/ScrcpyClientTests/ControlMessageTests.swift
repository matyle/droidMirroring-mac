import XCTest
@testable import ScrcpyClient

final class ControlMessageTests: XCTestCase {
  func test_serialize_prefixesTypeByte() {
    let msg = ControlMessage(type: .backOrScreenOn, payload: Data())
    XCTAssertEqual(msg.serialize().first, ControlMessageType.backOrScreenOn.rawValue)
  }

  // Expected values copied from scrcpy-server 3.1 ControlMessage.java.
  func test_typeIds_matchServer31() {
    XCTAssertEqual(ControlMessageType.uhidCreate.rawValue, 12)
    XCTAssertEqual(ControlMessageType.uhidInput.rawValue, 13)
    XCTAssertEqual(ControlMessageType.uhidDestroy.rawValue, 14)
    XCTAssertEqual(ControlMessageType.openHardKeyboardSettings.rawValue, 15)
    XCTAssertEqual(ControlMessageType.startApp.rawValue, 16)
    XCTAssertEqual(ControlMessageType.resetVideo.rawValue, 17)
  }

  func test_uhidDestroy_isTypeThenBigEndianId() {
    XCTAssertEqual(ControlMessage.uhidDestroy(id: 0x0102).serialize(), Data([14, 0x01, 0x02]))
  }

  func test_uhidCreate_layout() {
    let bytes = ControlMessage.uhidCreate(id: 2, descriptor: Data([0xAA, 0xBB])).serialize()
    // type, id, vendor, product, name_len=0, desc_len, desc
    XCTAssertEqual(bytes, Data([12, 0, 2, 0, 0, 0, 0, 0, 0, 2, 0xAA, 0xBB]))
  }

  func test_uhidInput_layout() {
    let bytes = ControlMessage.uhidInput(id: 2, data: Data([1, 2, 3])).serialize()
    XCTAssertEqual(bytes, Data([13, 0, 2, 0, 3, 1, 2, 3]))
  }

  func test_touch_actionButtonAndButtonsWireLayout() {
    // Wire layout: [type:1][action:1][pointerId:8][x:4][y:4][w:2][h:2][pressure:2][actionButton:4][buttons:4] = 32 bytes
    let hover = ControlMessage.touch(action: .hoverMove, x: 100, y: 200, screenWidth: 1080, screenHeight: 2400, pressure: 0).serialize()
    XCTAssertEqual(hover.count, 32)
    XCTAssertEqual(hover[0], ControlMessageType.injectTouchEvent.rawValue)
    XCTAssertEqual(hover[1], TouchAction.hoverMove.rawValue)
    // actionButton (bytes 24..27) and buttons (bytes 28..31) must both be 0 on hoverMove
    XCTAssertEqual(hover[24..<28], Data([0, 0, 0, 0]))
    XCTAssertEqual(hover[28..<32], Data([0, 0, 0, 0]))

    let up = ControlMessage.touch(action: .up, x: 100, y: 200, screenWidth: 1080, screenHeight: 2400, pressure: 0, actionButton: .primary, buttons: []).serialize()
    // On ACTION_UP: actionButton = primary (1), buttons = 0 (released)
    XCTAssertEqual(up[24..<28], Data([0, 0, 0, 1]))
    XCTAssertEqual(up[28..<32], Data([0, 0, 0, 0]))
  }

  func test_panelAndStartAppMessages() {
    XCTAssertEqual(ControlMessage.expandNotificationPanel().serialize(), Data([5]))
    XCTAssertEqual(ControlMessage.collapsePanels().serialize(), Data([7]))
    XCTAssertEqual(ControlMessage.startApp("com.example").serialize(), Data([16, 11]) + Data("com.example".utf8))
  }

  func test_scrcpy51CameraAndFlexDisplayMessages() {
    XCTAssertEqual(ControlMessage.cameraSetTorch(true).serialize(), Data([18, 1]))
    XCTAssertEqual(ControlMessage.cameraSetTorch(false).serialize(), Data([18, 0]))
    XCTAssertEqual(ControlMessage.cameraZoomIn().serialize(), Data([19]))
    XCTAssertEqual(ControlMessage.cameraZoomOut().serialize(), Data([20]))
    // resizeDisplay(1920, 1080) -> [21, 0x07, 0x80, 0x04, 0x38]
    XCTAssertEqual(ControlMessage.resizeDisplay(width: 1920, height: 1080).serialize(), Data([21, 0x07, 0x80, 0x04, 0x38]))
    XCTAssertEqual(ControlMessage.scanFile("/a").serialize(), Data([22, 0, 0, 0, 2]) + Data("/a".utf8))
  }
}
