import Foundation
@main struct Check {
  static func main() {
    var g=RecentSwipe()
    func step(_ y:Double,_ n:Int=3,_ x:Double=20,_ threshold:Double=26)->RecentSwipe.Direction? {
      g.update(Array(repeating:CGPoint(x:x,y:y),count:n),homeDistance:threshold)
    }
    func start(_ y:Double=20){g=RecentSwipe();precondition(step(y)==nil)}
    for base in [4.0,20,48] {
      start(base)
      precondition(step(base+17)==nil && g.hint == .overview && step(0,2) == .overview)
      precondition(step(0,1)==nil && step(0,0)==nil && !g.tracking)
      start(base)
      for _ in 0..<100 {precondition(step(base+17)==nil)}
      precondition(step(76)==nil && g.hint == .home && step(74)==nil && step(0,0) == .home)
    }
    start()
    precondition(step(51)==nil && step(38)==nil && step(0,0) == .overview)
    start()
    precondition(step(33)==nil && step(22)==nil && step(0,0)==nil)
    start()
    precondition(step(35,3,70)==nil && step(0,0)==nil)
    start()
    precondition(step(13) == .down && step(10)==nil && step(0,0)==nil)
    start()
    precondition(step(42,4)==nil && step(48)==nil && step(0,0)==nil)
    start(32)
    precondition(step(54,3,20,20)==nil && step(0,0) == .home)
    start(32)
    precondition(step(54,3,20,32)==nil && step(0,0) == .overview)
    func timed(_ y:Double,_ t:Double,_ n:Int=3)->RecentSwipe.Direction? {
      g.update(Array(repeating:CGPoint(x:20,y:y),count:n),now:t)
    }
    for stop in [38.0,60.0] {
      g=RecentSwipe()
      precondition(timed(6,0)==nil && timed(stop,0.10)==nil)
      precondition(timed(stop+0.4,0.19)==nil && g.settle(at:0.21)==nil)
      precondition(g.settle(at:0.24) == .overview)
      precondition(g.settle(at:0.30)==nil && timed(79,0.32)==nil && timed(0,0.33,2)==nil && timed(0,0.35,0)==nil)
    }
    g=RecentSwipe()
    for i in 0...35 {
      let t=Double(i)*0.025
      precondition(timed(9+Double(i)*2,t)==nil && g.settle(at:t+0.02)==nil)
    }
    precondition(timed(0,0.9,2) == .home && g.settle(at:1.5)==nil)
    g=RecentSwipe()
    precondition(timed(2,0)==nil && timed(40,0.1)==nil && timed(0,0.12,0) == .overview)
    g=RecentSwipe()
    precondition(timed(2,0)==nil && timed(24,0.06)==nil && timed(5,0.10)==nil && g.settle(at:1)==nil)
    g=RecentSwipe()
    precondition(timed(2,0)==nil && timed(25,0.09)==nil && timed(32,0.14,4)==nil && g.settle(at:1)==nil)
    for h in [70.0,85,110] {
      let pos=RecentSwipe.millimetres(CGPoint(x:0.3,y:26/h),size:CGSize(width:380,height:h*72/25.4))
      precondition(abs(pos.y-26)<0.001)
    }
    for sign:Double in [-1,1] {
      var p=PadMotion(startX:300,startY:500,width:600,height:1200,scale:2,verticalTouch:true,horizontalBack:false)
      let x:Int32 = sign>0 ? 420 : 66
      let from:Int32 = sign>0 ? 300 : 372
      precondition(p.step(60*sign,2) == [.down(from,500),.move(x,500)])
      precondition(p.finish() == [.up(x,500)] && p.finish().isEmpty)
      var back=PadMotion(startX:300,startY:500,width:600,height:1200,scale:2,verticalTouch:true,horizontalBack:true)
      precondition(back.step(60*sign,2) == [.back] && back.step(60*sign,0).isEmpty && back.finish().isEmpty)
    }
    for sign:Double in [-1,1] {
      var v=PadMotion(startX:300,startY:500,width:600,height:1000,scale:2,verticalTouch:true,horizontalBack:false)
      let reversedDelta=sign * -10
      precondition(v.step(0,reversedDelta) == [.down(300,500),.move(300,Int32(500+sign*20))])
      let edge=v.step(0,sign * -300)
      precondition(edge.last == .move(300,sign>0 ? 999:0))
      precondition(v.step(0,sign * -1).isEmpty)
      precondition(v.step(0,sign * -10).count==3 && v.finish().count==1 && v.finish().isEmpty)
    }
    print("Vertical inversion and continued strokes passed")
    print("19 three-finger, 3 device sizes and 4 horizontal gesture paths passed")
  }
}
