import Foundation
#if EVENT_TEST
import AppKit
import ScrcpyClient
#endif

@main struct ScrollTests {
  static func pad(touch: Bool = true, back: Bool = false) -> PadMotion {
    PadMotion(startX:300,startY:500,width:600,height:1000,scale:2,verticalTouch:touch,horizontalBack:back)
  }

  @MainActor static func main() {
    for sign:Double in [-1,1] {
      var gentle=pad()
      for _ in 0..<7 { precondition(gentle.step(0,sign).isEmpty) }
      precondition(gentle.finish().isEmpty)
      var v=pad()
      precondition(v.step(0,-10*sign) == [.down(300,500),.move(300,Int32(500+20*sign))])
      let edgeY:Int32=sign>0 ? 999:0
      precondition(v.step(0,-300*sign) == [.move(300,edgeY)])
      precondition(v.step(0,-1*sign).isEmpty)
      precondition(v.step(0,2*sign) == [.move(300,edgeY - Int32(sign*4))])
      precondition(v.step(0,-10*sign) == [.move(300,edgeY)])
      precondition(v.step(0,-5*sign).isEmpty)
      let handoff=v.step(0,-5*sign)
      let y:Int32=sign>0 ? 220:780
      precondition(handoff == [.up(300,edgeY),.down(300,y),.move(300,y+Int32(sign*20))])
      precondition(v.finish() == [.up(300,y+Int32(sign*20))] && v.finish().isEmpty)
      var h=pad()
      precondition(h.step(sign*8,7).isEmpty)
      let origin:Int32=sign<0 ? 372 : 300
      precondition(h.step(sign*3,1) == [.down(origin,500),.move(origin+Int32(22*sign),500)])
      let edgeX:Int32=sign>0 ? 599:0
      precondition(h.step(sign*400,1) == [.move(edgeX,500)])
      precondition(h.step(-sign*2,0) == [.move(edgeX - Int32(sign*4),500)])
      precondition(h.finish() == [.up(edgeX - Int32(sign*4),500)])
      var b=pad(back:true)
      precondition(b.step(sign*42,4).isEmpty && b.step(sign*11,0) == [.back])
      precondition(b.step(sign*80,0).isEmpty && b.finish().isEmpty)
    }
    var short=pad()
    short.startX=30
    precondition(short.step(-42,0) == [.down(372,500),.move(102,500)])
    precondition(short.step(42,0) == [.move(372,500)])
    var plain=pad()
    plain.assistLeft=false
    precondition(plain.step(-42,0) == [.down(300,500),.move(216,500)])
    var wheel=pad(touch:false)
    precondition(wheel.step(0,2).isEmpty && wheel.step(0,3) == [.wheel])
    precondition(wheel.dy == 5 && wheel.finish().isEmpty)
    // Synthetic replay across multiple window scales and both orientations.
    var inputs=0, presses=0, releases=0
    for (w,h) in [(726.0,1600.0),(1600,726),(1440,3168),(3168,1440)] {
      for scale in [1.0,1.5,2,2.4,3,4] {
        for trace in 0..<120 {
          var p=PadMotion(startX:w*Double(trace%11)/11,startY:h*Double(trace%7)/7,
                          width:w,height:h,scale:scale,verticalTouch:true,horizontalBack:false)
          var pressed=false
          var moved=false
          func verify(_ a:[PadMotion.Action]) {
            for action in a {
              let xy:(Int32,Int32)
              switch action {
              case .down(let x,let y):
                precondition(!pressed); pressed=true; presses+=1; moved=false; xy=(x,y)
              case .move(let x,let y):
                precondition(pressed); moved=true; xy=(x,y)
              case .up(let x,let y):
                precondition(pressed && moved); pressed=false; releases+=1; xy=(x,y)
              default: fatalError()
              }
              precondition(xy.0>=0 && xy.1>=0 && Double(xy.0)<w && Double(xy.1)<h)
            }
          }
          for index in 0..<120 {
            let t=Double(index)
            let x=trace%3==0 ? cos(t/14)*20 : sin(t)*2
            let y=trace%3==0 ? sin(t)*3 : (trace%3==1 ? cos(t/9)*32 : 27.05)
            verify(p.step(x,y)); inputs+=1
          }
          verify(p.finish())
          precondition(!pressed && p.finish().isEmpty)
        }
      }
    }
    precondition(presses == releases)
    print("Replayed",inputs,"scroll samples,",presses,"balanced touches, no unpaired or motionless taps")
    #if EVENT_TEST
    eventTest()
    #endif
  }

  #if EVENT_TEST
  @MainActor static func eventTest() {
    _ = NSApplication.shared
    let view=MirrorEventView(layer:CALayer())
    let window=NSWindow(contentRect:NSRect(x:0,y:0,width:300,height:500),styleMask:.borderless,backing:.buffered,defer:true)
    window.contentView=view
    view.deviceDimensions=CGSize(width:600,height:1000)
    var events:[ControlMessage]=[]
    view.controlSink={ events.append($0) }
    func scroll(_ x:Int32,_ y:Int32,_ phase:Int64,_ momentum:Int64=0,option:Bool=false) {
      let cg=CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:2,wheel1:y,wheel2:x,wheel3:0)!
      cg.location=CGPoint(x:150,y:250)
      cg.flags=option ? [.maskAlternate]:[]
      cg.setIntegerValueField(.scrollWheelEventScrollPhase,value:phase)
      cg.setIntegerValueField(.scrollWheelEventMomentumPhase,value:momentum)
      let e=NSEvent(cgEvent:cg)!
      view.scrollWheel(with:e)
    }
    scroll(0,2,1)
    scroll(0,10,2)
    scroll(0,8,2)
    scroll(0,0,4)
    scroll(0,10,0,1)
    scroll(0,8,0,2)
    scroll(0,0,0,3)
    precondition(events.map{$0.payload[0]} == [0,2,2,1])
    func coordinate(_ message:ControlMessage,_ offset:Int) -> Int {
      message.payload[offset..<offset+4].reduce(0){ $0 * 256 + Int($1) }
    }
    precondition(coordinate(events[3],13)-coordinate(events[0],13) == 40)
    events.removeAll()
    scroll(12,0,1)
    scroll(3,0,2)
    scroll(0,0,4)
    precondition(events.map{$0.payload[0]} == [0,2,2,1])
    precondition(coordinate(events[3],9)-coordinate(events[0],9) == 30)
    events.removeAll()
    scroll(40,0,1,option:true)
    scroll(25,0,2,option:true)
    scroll(70,0,2,option:true)
    scroll(0,0,4,option:true)
    precondition(events.map{$0.type} == [.backOrScreenOn,.backOrScreenOn])
    events.removeAll()
    scroll(0,1,1)
    scroll(0,1,2)
    scroll(0,0,4)
    precondition(events.isEmpty)
    scroll(0,10,1)
    view.deviceDimensions=CGSize(width:1000,height:600)
    precondition(events.map{$0.payload[0]} == [0,2,1])
    print("Synthetic AppKit events passed for inverted vertical, horizontal, momentum, Option back, jitter and orientation change")
  }
    #endif
}
