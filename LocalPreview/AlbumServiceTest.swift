import Foundation

@main enum AlbumServiceTest {
  static func main() {
    let path = "/storage/emulated/0/DCIM/Camera/一二, _data=截 图.jpg"
    let row = "Row: 0 media_type=1, _size=123456, date_modified=1730030020, _data=" + path
    let lines = [row,row,
      "Row: 1 media_type=3, _size=9988776655, date_modified=1750030020, _data=/sdcard/DCIM/second.mp4",
      "Row: 2 media_type=1, _size=10, date_modified=1790030020, _data=/sdcard/.hidden/test.jpg",
      "Row: 3 media_type=3, _size=0, date_modified=1790030020, _data=/sdcard/DCIM/empty.mp4",
      "No result found.", "unexpected", row]
    let raw = lines.joined(separator:"\r\n")
    let bytes = Data(raw.utf8)
    for size in [1,2,3,19,37,9000] {
      var index = AlbumIndex()
      for start in stride(from:0,to:bytes.count,by:size) {
        index.append(bytes[start..<min(bytes.count,start+size)])
      }
      let items = index.finish()
      precondition(items.count == 2 && items[0].video && items[0].size == 9988776655)
      precondition(items[1].path == path && items[1].size == 123456)
    }
    var pending = AlbumLines()
    let chunks = ["garbage\r\nDM:3:AA","EC/w==\r","\nDM:4:-\nDM:8:eA=="]
    var frames = [(Int,Data)]()
    for chunk in chunks { frames += pending.feed(Data(chunk.utf8)).compactMap(AlbumLines.preview) }
    frames += pending.feed(Data(),eof:true).compactMap(AlbumLines.preview)
    precondition(frames.count == 2 && frames[0].0 == 3 && frames[0].1 == Data([0,1,2,255]))
    let header = Data([68,77,74,49,0,0,0,2,0,0,4,8])
    precondition((try? AlbumLines.jpegSize(header,expected:2)) == 1032)
    precondition((try? AlbumLines.jpegSize(header,expected:1)) == nil)
    precondition((try? AlbumLines.jpegSize(header.dropLast(),expected:2)) == nil)
    let bad = Data([68,77,74,49,0,0,0,2,255,255,255,255])
    precondition((try? AlbumLines.jpegSize(bad,expected:2)) == nil)
    let progress = AlbumProgress()
    let reports = (1...1000).filter { progress.shouldReport(UInt64($0),1000,now:Double($0)*0.001) }
    precondition(reports.count <= 14 && reports.first == 1 && reports.last == 1000)
    var data = Data()
    for i in 0..<50000 {
      data.append(contentsOf:"Row: \(i) media_type=1, _size=123456, date_modified=\(1700000000-i), _data=/storage/emulated/0/DCIM/Camera/IMG_\(i).jpg\n".utf8)
    }
    var index = AlbumIndex()
    let t = ProcessInfo.processInfo.systemUptime
    index.append(data.prefix(65536))
    precondition(index.items.count >= 24 && index.items.first?.name == "IMG_0.jpg")
    let first = ProcessInfo.processInfo.systemUptime
    for start in stride(from:65536,to:data.count,by:65536) {
      index.append(data[start..<min(start+65536,data.count)])
    }
    let all = index.finish()
    precondition(all.count == 50000 && all.last?.name == "IMG_49999.jpg")
    print("50k synthetic rows, first 64KiB: \((first-t)*1000)ms, full: \((ProcessInfo.processInfo.systemUptime-t)*1000)ms; progress 1000→\(reports.count)")
  }
}
