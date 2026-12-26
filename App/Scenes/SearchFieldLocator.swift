import Foundation
import Vision
import CoreVideo

/// A short-lived crop of a decoded frame, not a screenshot of the Mac. Vision
/// runs locally only when the user invokes Search. Never persist or log labels.
struct SearchHeader:Sendable {
  let width:Int
  let height:Int
  let sourceHeight:Int
  let pixels:Data

  init?(_ frame:CVPixelBuffer) {
    guard CVPixelBufferGetPlaneCount(frame)==2,
          [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            .contains(CVPixelBufferGetPixelFormatType(frame)) else {return nil}
    width=CVPixelBufferGetWidthOfPlane(frame,0)
    sourceHeight=CVPixelBufferGetHeightOfPlane(frame,0)
    // Limit recognition to the upper fifth in portrait orientation.
    guard width>=192,sourceHeight>width,width<=8192,sourceHeight<=8192 else {return nil}
    height=sourceHeight/5
    guard CVPixelBufferLockBaseAddress(frame,.readOnly)==kCVReturnSuccess else {return nil}
    defer {CVPixelBufferUnlockBaseAddress(frame,.readOnly)}
    guard let base=CVPixelBufferGetBaseAddressOfPlane(frame,0) else {return nil}
    let stride=CVPixelBufferGetBytesPerRowOfPlane(frame,0)
    guard stride>=width else {return nil}
    let w=width,h=height
    var data=Data(count:w*h)
    data.withUnsafeMutableBytes { (target:UnsafeMutableRawBufferPointer) in
      guard let dest=target.baseAddress else {return}
      for y in 0..<h {memcpy(dest+y*w,base+y*stride,w)}
    }
    pixels=data
  }

  struct Label {
    var content:String
    var confidence:Float
    // Normalized in the whole phone display, origin at top left.
    var rect:CGRect
  }
  static func target(_ labels:[Label])->CGPoint? {
    let exact:Set<String>=["search","search settings","search apps","search for apps","search in settings","tap to search",
                          "搜索","搜索设置","搜索应用","搜索应用和内容","搜索商品","搜索商品或店铺","搜索商品、店铺","搜索宝贝","搜一搜","搜索内容","查找设置","在设置中搜索","搜索联系人","搜索或输入网址"]
    var choices=[CGPoint]()
    for label in labels {
      let rect=label.rect
      guard (0.04...0.40).contains(rect.minX),rect.maxX<0.90,
            (0.04...0.165).contains(rect.midY),(0.009...0.048).contains(rect.height),
            rect.width>=0.045,rect.midX<=0.55 else {continue}
      var value=label.content.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
      // A magnifying glass is often read as "Q" or "O".
      let grouped=["q ","o ","🔍 ","🔎 "].contains(where:{value.hasPrefix($0)})
      if grouped {value=String(value.dropFirst(2))}
      if value.contains(where:{$0.asciiValue==nil}) {value=value.replacingOccurrences(of:" ",with:"")}
      guard exact.contains(value),label.confidence >= (grouped ? 0.5:0.75) else {continue}
      choices.append(CGPoint(x:rect.midX,y:rect.midY))
    }
    return choices.count==1 ? choices[0]:nil
  }

  func locate()->CGPoint? {
    guard let provider=CGDataProvider(data:pixels as CFData),
          let image=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:8,bytesPerRow:width,
                            space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGBitmapInfo(rawValue:0),
                            provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent) else {return nil}
    let request=VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection=false
    request.recognitionLanguages=["zh-Hans","en-US"]
    do { try VNImageRequestHandler(cgImage:image,options:[:]).perform([request]) }
    catch {return nil}
    let factor=CGFloat(height)/CGFloat(sourceHeight)
    let labels=(request.results ?? []).compactMap { observation -> Label? in
      guard let match=observation.topCandidates(1).first else {return nil}
      let box=observation.boundingBox
      return Label(content:match.string,confidence:match.confidence,rect:CGRect(x:box.minX,y:(1-box.maxY)*factor,width:box.width,height:box.height*factor))
    }
    return Self.target(labels)
  }

  /// A scrolling page, new dialog or stream resize must not receive a stale tap.
  func matches(_ current:SearchHeader,around point:CGPoint)->Bool {
    guard width==current.width,sourceHeight==current.sourceHeight else {return false}
    let x=Int(point.x*Double(width)), y=Int(point.y*Double(sourceHeight))
    let margin=max(width/10,20), step=max(1,width/480)
    var changed=0,all=0
    for row in stride(from:max(0,y-margin/2),to:min(height,y+margin/2),by:step) {
      for col in stride(from:max(0,x-margin),to:min(width,x+margin),by:step) {
        let i=row*width+col
        all+=1
        if abs(Int(pixels[i])-Int(current.pixels[i]))>24 {changed+=1}
      }
    }
    return all>0 && changed*100 < all
  }
}
