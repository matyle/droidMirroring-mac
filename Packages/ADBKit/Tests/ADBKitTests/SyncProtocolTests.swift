import XCTest
@testable import ADBKit

final class SyncProtocolTests: XCTestCase {
  func test_syncCommand_rawValues() {
    XCTAssertEqual(SyncCommand.stat.rawValue, "STAT")
    XCTAssertEqual(SyncCommand.recv.rawValue, "RECV")
  }

  func test_syncEntry_modeBits() {
    let dir = SyncEntry(mode: 0o040755, size: 0, mtime: 0, name: "foo")
    let file = SyncEntry(mode: 0o100644, size: 1024, mtime: 0, name: "bar.txt")
    XCTAssertTrue(dir.isDirectory)
    XCTAssertFalse(dir.isFile)
    XCTAssertTrue(file.isFile)
    XCTAssertFalse(file.isDirectory)
  }
}

extension SyncProtocolTests {
  func testFragmentedDirectoryListing() throws {
    var frames=Data()
    for name in [".","..","照片","notes.txt","日本語 🎞️"] {
      let nameBytes=Data(name.utf8)
      frames.append(Data("DENT".utf8))
      for field:UInt32 in [0o100644,345,875,UInt32(nameBytes.count)] {frames.appendLE(UInt32:field)}
      frames.append(nameBytes)
    }
    frames.append(Data("DONE".utf8))
    frames.append(Data(repeating:0,count:16))
    for size in 1...frames.count {
      var reader=SyncDirectoryReader()
      for offset in stride(from:0,to:frames.count,by:size) {
        let end=min(offset+size,frames.count)
        let done=try reader.feed(frames[offset..<end])
        XCTAssertEqual(done,end==frames.count)
      }
      XCTAssertEqual(reader.entries.map(\.name),["照片","notes.txt","日本語 🎞️"])
      XCTAssertTrue(reader.entries.allSatisfy{$0.isFile && $0.size==345 && $0.mtime==875})
    }
  }

  func testShortDirectoryAndFail() throws {
    var reader=SyncDirectoryReader()
    XCTAssertFalse(try reader.feed(Data("FAIL".utf8)))
    XCTAssertThrowsError(try reader.feed(Data([3,0,0,0,65,66,67])))
    var short=SyncDirectoryReader()
    XCTAssertFalse(try short.feed(Data("DONE".utf8)))
    XCTAssertThrowsError(try short.feed(Data()))
  }
}
