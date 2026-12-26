import Foundation
import CoreVideo

@main
struct SearchFieldTest {
  static func frame(width:Int,height:Int,value:UInt8)->CVPixelBuffer {
    var ref:CVPixelBuffer?
    let attrs=[kCVPixelBufferIOSurfacePropertiesKey:[:] as CFDictionary] as CFDictionary
    precondition(CVPixelBufferCreate(nil,width,height,kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,attrs,&ref)==kCVReturnSuccess)
    let frame=ref!
    CVPixelBufferLockBaseAddress(frame,[])
    defer {CVPixelBufferUnlockBaseAddress(frame,[])}
    memset(CVPixelBufferGetBaseAddressOfPlane(frame,0),Int32(value),CVPixelBufferGetBytesPerRowOfPlane(frame,0)*height)
    return frame
  }
  static func main() {
    typealias Label=SearchHeader.Label
    let box=CGRect(x:0.12,y:0.08,width:0.32,height:0.022)
    let search=Label(content:"搜索",confidence:0.9,rect:box)
    for value in ["搜索","搜索设置","Search Settings","Search apps","搜索应用","搜 一 搜"] {
      precondition(SearchHeader.target([Label(content:value,confidence:1,rect:box)]) != nil)
    }
    for value in ["搜索结果","查找订单","Search results","buy","支付","搜索 1","search nearby","", "Tap here"] {
      precondition(SearchHeader.target([Label(content:value,confidence:1,rect:box)])==nil)
    }
    let chosen=SearchHeader.target([search])!
    precondition(SearchHeader.target([Label(content:"Q Search Settings",confidence:0.5,rect:box)])==chosen)
    precondition(SearchHeader.target([Label(content:"Search",confidence:0.25,rect:box)])==nil)
    precondition(SearchHeader.target([Label(content:"搜索",confidence:1,rect:box.offsetBy(dx:0.64,dy:0))])==nil)
    precondition(SearchHeader.target([Label(content:"搜索",confidence:1,rect:box.offsetBy(dx:0,dy:0.35))])==nil)
    precondition(SearchHeader.target([search,search])==nil)
    precondition(SearchHeader(frame(width:1280,height:720,value:36))==nil)
    for (w,h) in [(236,512),(720,1560),(1440,3168)] {
      let starting=SearchHeader(frame(width:w,height:h,value:32))!
      precondition(starting.height==h/5)
      let same=SearchHeader(frame(width:w,height:h,value:34))!
      let changed=SearchHeader(frame(width:w,height:h,value:222))!
      precondition(starting.matches(same,around:chosen))
      precondition(!starting.matches(changed,around:chosen))
      precondition(starting.locate()==nil)
    }
    print("Search: rejected ambiguous and misplaced labels, changed frames, low confidence and landscape. Three crop sizes passed.")
  }
}
