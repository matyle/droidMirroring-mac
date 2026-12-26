import Foundation
import AppKit
import Carbon.HIToolbox

@main
struct ShortcutTest {
  @MainActor
  static func main() throws {
    let suite="test.droid.shortcuts."+UUID().uuidString
    let defaults=UserDefaults(suiteName:suite)!
    defer {defaults.removePersistentDomain(forName:suite)}
    let map=ShortcutMap(defaults:defaults)
    let actions=PhoneAction.allCases
    precondition(map.isDefault && actions.count==30)
    var used=Set<PhoneChord>()
    for a in actions {
      precondition(!a.info.hint.isEmpty && !a.info.title.isEmpty)
      precondition(map.keys(a)==a.info.keys)
      for key in map.keys(a) {
        precondition(used.insert(key).inserted && key.problem==nil && map.action(for:key)==a)
        precondition(!key.automation.isEmpty && map.matches(a,query:key.automation))
      }
      precondition(map.matches(a,query:a.info.title))
      precondition(map.markdown().contains(a.info.title))
    }
    precondition(map.keys(.record).isEmpty && map.keys(.sleepPanel).isEmpty)
    precondition(map.action(for:PhoneChord(kVK_ANSI_1)) == .home)
    precondition(map.action(for:PhoneChord(kVK_UpArrow,[.shift,.command,.function,.numericPad])) == .home)
    precondition(map.action(for:PhoneChord(kVK_UpArrow)) == .recents)
    precondition(map.action(for:PhoneChord(kVK_ANSI_3)) == .findApp)
    precondition(map.action(for:PhoneChord(kVK_ANSI_F)) == .search)
    precondition(map.action(for:PhoneChord(kVK_ANSI_F,[.command,.shift])) == .files)
    precondition(map.action(for:PhoneChord(kVK_ANSI_3,[.control,.command])) == nil)
    let old=map.keys(.back), b=PhoneChord(kVK_ANSI_B), t=PhoneChord(kVK_ANSI_T,[.control,.shift])
    for reserved in [PhoneChord(kVK_ANSI_W),PhoneChord(kVK_ANSI_Q),PhoneChord(kVK_Space),
                     PhoneChord(kVK_ANSI_Q,[.command,.control]),PhoneChord(kVK_ANSI_A),PhoneChord(kVK_ANSI_V),
                     PhoneChord(kVK_ANSI_Z,.control),PhoneChord(kVK_ANSI_3,[.command,.shift]),
                     PhoneChord(kVK_ANSI_S,.shift),PhoneChord(kVK_ANSI_A,[]),PhoneChord(kVK_UpArrow,.control)] {
      precondition(map.set([reserved],for:.back) != nil && map.keys(.back)==old)
    }
    precondition(map.set([b,t],for:.back)==nil)
    precondition(map.set([b,b],for:.back) != nil && map.set([b,t,old[0]],for:.back) != nil)
    precondition(map.set([b],for:.home)?.contains("返回上一步")==true)
    precondition(map.keys(.home).count==2 && map.keys(.back)==[b,t])
    precondition(map.markdown().contains("cmd+b / ctrl+shift+t"))
    precondition(map.action(for:old[0])==nil && map.action(for:t) == .back)
    precondition(map.set([],for:.recents)==nil)
    precondition(map.set([PhoneChord(kVK_ANSI_2)],for:.pin)==nil)
    let restored=ShortcutMap(defaults:defaults)
    precondition(restored.keys(.recents).isEmpty && restored.keys(.back)==[b,t])
    precondition(restored.set(PhoneAction.recents.info.keys,for:.recents) != nil)
    precondition(restored.action(for:PhoneChord(kVK_ANSI_2)) == .pin)
    precondition(restored.set(PhoneAction.pin.info.keys,for:.pin)==nil)
    precondition(restored.set(PhoneAction.recents.info.keys,for:.recents)==nil)
    restored.resetAll()
    precondition(restored.isDefault && defaults.data(forKey:ShortcutMap.preference)==nil)
    defaults.set(Data("invalid".utf8),forKey:ShortcutMap.preference)
    precondition(ShortcutMap(defaults:defaults).isDefault)
    print("Shortcuts: \(actions.count) actions, \(used.count) distinct default bindings, scopes, conflicts, clear, restore, persistence, export passed")
    try testApps()
    for a in [PhoneAction.scrollDown,.scrollUp,.swipeLeft,.swipeRight] {
      for size in [CGSize(width:720,height:1600),CGSize(width:3168,height:1440),CGSize(width:1240,height:2780)] {
        let path=ShortcutStroke.points(a,size:size)
        precondition(path.count==19)
        for point in path {precondition(point.x>0 && point.x<size.width && point.y>0 && point.y<size.height)}
        let first=path.first!,last=path.last!
        switch a {
        case .scrollUp:precondition(first.x==last.x && last.y-first.y>0.45*size.height)
        case .scrollDown:precondition(first.x==last.x && first.y-last.y>0.45*size.height)
        case .swipeLeft:precondition(first.y==last.y && first.x-last.x>0.57*size.width)
        case .swipeRight:precondition(first.y==last.y && last.x-first.x>0.57*size.width)
        default:fatalError()
        }
      }
    }
    print("Keyboard swipes: four directions across three display sizes passed")
    if CommandLine.arguments.count==2 {
      let file=URL(fileURLWithPath:CommandLine.arguments[1])
      try restored.markdown().write(to:file,atomically:true,encoding:.utf8)
    }
  }

  static func testApps() throws {
    func row(_ name:String,_ package:String,_ system:Bool=false)->String {
      let n=30-name.utf16.count
      let gap=n>0 ? String(repeating:" ",count:n) : "\r\n   "+String(repeating:" ",count:30)
      return (system ? " * ":" - ")+name+gap+" "+package
    }
    let long="An unusually long name for a library app"
    let lines=["List of apps:",row("计算器","com.example.calc",true),row("音乐","dev.example.music"),
               row("淘气猫","com.sample.cat"),row("App With Spaces","com.sample.space"),row("Café","app.book.cafe"),
               row(long,"com.sample.library"),row("计算器","com.example.calc"),row("unsafe","+com.sample.app"),
               row("fake","?test"),"Log: arbitrary output"," * skip foo;bar",row("📷 相机","org.acme.camera")]
    let apps=AppSearchIndex.parse(lines.joined(separator:"\r\n"))
    precondition(apps.count==7)
    for (q,id) in [("计算","com.example.calc"),("jì suàn qì","com.example.calc"),("jsq","com.example.calc"),
                   ("TAOQI","com.sample.cat"),("tqm","com.sample.cat"),("app with","com.sample.space"),
                   ("com.sample.library","com.sample.library"),("CAFE","app.book.cafe"),("相机","org.acme.camera")] {
      precondition(PhoneApp.filter(apps,query:q).first?.id==id,"search failed for \(q)")
    }
    precondition(PhoneApp.filter(apps,query:"   ").count==apps.count)
    precondition(PhoneApp.filter(apps,query:"missing app").isEmpty)
    let packages=AppSearchIndex.fromComponents("3 activities found:\r\ncom.sample.cat/.Main\ncom.sample.cat/.Other\n.invalid/.Bad\ncom.example.calc/Activity\n-no")
    precondition(packages.count==2 && packages.first?.id=="com.example.calc")
    for bad in ["","noDot",".org","com..other","com.invalid/Name","?com.fake","com.a b","+foo.xyz","org.app\nfoo","com.9fake",String(repeating:"a",count:255)+".pkg"] {
      precondition(!PhoneApp.isPackage(bad))
    }
    print("App picker: labels, pinyin, initials, long names, package fallback and invalid targets passed")
  }
}
