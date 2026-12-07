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
}
