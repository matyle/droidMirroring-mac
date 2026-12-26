import AppKit
import Carbon.HIToolbox

/// An exact, physical key combination. Key codes keep working with Pinyin selected.
/// Ignore the keypad and function flags sent along with arrow keys.
struct PhoneChord: Hashable, Codable, Sendable {
  let code: UInt16
  private let bits: UInt
  static let mask: NSEvent.ModifierFlags = [.command,.shift,.control,.option]
  var flags:NSEvent.ModifierFlags { .init(rawValue:bits) }
  init(_ key:Int, _ flags:NSEvent.ModifierFlags = .command) {
    code=UInt16(key)
    bits=flags.intersection(Self.mask).rawValue
  }
  init(event:NSEvent) { self.init(Int(event.keyCode),event.modifierFlags) }

  static let names:[Int:String] = [
    kVK_ANSI_A:"A",kVK_ANSI_B:"B",kVK_ANSI_C:"C",kVK_ANSI_D:"D",kVK_ANSI_E:"E",
    kVK_ANSI_F:"F",kVK_ANSI_G:"G",kVK_ANSI_H:"H",kVK_ANSI_I:"I",kVK_ANSI_J:"J",
    kVK_ANSI_K:"K",kVK_ANSI_L:"L",kVK_ANSI_M:"M",kVK_ANSI_N:"N",kVK_ANSI_O:"O",
    kVK_ANSI_P:"P",kVK_ANSI_Q:"Q",kVK_ANSI_R:"R",kVK_ANSI_S:"S",kVK_ANSI_T:"T",
    kVK_ANSI_U:"U",kVK_ANSI_V:"V",kVK_ANSI_W:"W",kVK_ANSI_X:"X",kVK_ANSI_Y:"Y",kVK_ANSI_Z:"Z",
    kVK_ANSI_1:"1",kVK_ANSI_2:"2",kVK_ANSI_3:"3",kVK_ANSI_4:"4",kVK_ANSI_5:"5",
    kVK_ANSI_6:"6",kVK_ANSI_7:"7",kVK_ANSI_8:"8",kVK_ANSI_9:"9",kVK_ANSI_0:"0",
    kVK_ANSI_LeftBracket:"[",kVK_ANSI_RightBracket:"]",kVK_ANSI_Backslash:"\\",kVK_ANSI_Semicolon:";",
    kVK_ANSI_Quote:"'",kVK_ANSI_Comma:",",kVK_ANSI_Period:".",kVK_ANSI_Slash:"/",kVK_ANSI_Minus:"-",kVK_ANSI_Equal:"=",
    kVK_UpArrow:"↑",kVK_DownArrow:"↓",kVK_LeftArrow:"←",kVK_RightArrow:"→",kVK_Delete:"⌫",kVK_Return:"↩",
    kVK_PageUp:"Page Up",kVK_PageDown:"Page Down",kVK_Home:"Home",kVK_End:"End",
    kVK_F1:"F1",kVK_F2:"F2",kVK_F3:"F3",kVK_F4:"F4",kVK_F5:"F5",kVK_F6:"F6",
    kVK_F7:"F7",kVK_F8:"F8",kVK_F9:"F9",kVK_F10:"F10",kVK_F11:"F11",kVK_F12:"F12"
  ]
  var symbol:String { Self.names[Int(code)] ?? "?" }
  var label:String {
    (flags.contains(.control) ? "⌃":"") + (flags.contains(.option) ? "⌥":"")
      + (flags.contains(.shift) ? "⇧":"") + (flags.contains(.command) ? "⌘":"") + symbol
  }
  var automation:String {
    var parts=[String]()
    if flags.contains(.control) {parts.append("ctrl")}
    if flags.contains(.option) {parts.append("alt")}
    if flags.contains(.shift) {parts.append("shift")}
    if flags.contains(.command) {parts.append("cmd")}
    parts.append(["↑":"up","↓":"down","←":"left","→":"right","⌫":"backspace","↩":"return",
                  "Page Down":"pagedown","Page Up":"pageup"][symbol] ?? symbol.lowercased())
    return parts.joined(separator:"+")
  }
  var problem:String? {
    if !flags.isSubset(of:Self.mask) || flags.intersection([.control,.option,.command]).isEmpty {
      return "请同时按住 ⌘、⌥ 或 ⌃，避免与日常打字冲突。"
    }
    let k=Int(code)
    if [kVK_Tab,kVK_Space,kVK_ANSI_Grave,kVK_Escape].contains(k) ||
        (flags.contains(.command) && [kVK_ANSI_Q,kVK_ANSI_W,kVK_ANSI_H,kVK_ANSI_M,kVK_ANSI_Comma].contains(k)) ||
        (flags == [.command,.shift] && [kVK_ANSI_3,kVK_ANSI_4,kVK_ANSI_5,kVK_ANSI_6,kVK_ANSI_Slash].contains(k)) ||
        (flags == [.control,.command] && [kVK_ANSI_F,kVK_ANSI_D].contains(k)) ||
        (flags == .control && [kVK_UpArrow,kVK_DownArrow,kVK_LeftArrow,kVK_RightArrow].contains(k)) {
      return "这个组合留给 Mac 系统和窗口操作，请换一组键。"
    }
    if (flags == .command || flags == .control) && [kVK_ANSI_C,kVK_ANSI_A,kVK_ANSI_V,kVK_ANSI_X,kVK_ANSI_Z].contains(k)
        || flags == [.command,.shift] && k == kVK_ANSI_Z {
      return "这个组合用于文字编辑，请换一组键。"
    }
    if Self.names[k]==nil {return "请使用字母、数字、标点、方向键或功能键。"}
    return nil
  }
}

enum ShortcutSection:String,CaseIterable {
  case navigation="手机导航", search="搜索与浏览", system="系统与声音", image="投屏工具", workspace="设备与文件"
}
enum PhoneAction:String,CaseIterable,Identifiable {
  case back, home, recents, findApp, quickSettings, down
  case search, paste, scrollDown, scrollUp, swipeLeft, swipeRight
  case notifications, collapse, louder, quieter, wake, sleepPanel
  case screenshot, record, pin, rotate, stats, refresh, more
  case mirror, dashboard, album, files, shortcuts

  struct Info {
    let section:ShortcutSection
    let title:String
    let hint:String
    let keys:[PhoneChord]
    init(_ section:ShortcutSection,_ title:String,_ hint:String,_ keys:PhoneChord...) {
      self.section=section; self.title=title; self.hint=hint; self.keys=keys
    }
  }

  var id:String {rawValue}
  var info:Info {
    let shift:NSEvent.ModifierFlags=[.command,.shift]
    let alt:NSEvent.ModifierFlags=[.command,.option]
    switch self {
    case .back: return Info(.navigation,"返回上一步","Android 返回键。可关闭软键盘或回到上一页。",.init(kVK_ANSI_LeftBracket))
    case .home: return Info(.navigation,"退出当前应用，回桌面","当前应用留在后台，可从最近任务切回。",.init(kVK_ANSI_1),.init(kVK_UpArrow,shift))
    case .recents: return Info(.navigation,"最近任务","打开应用切换界面，选择之前浏览的应用。",.init(kVK_ANSI_2),.init(kVK_UpArrow))
    case .findApp: return Info(.navigation,"搜索手机应用","按名称、拼音或包名查找。↑↓ 选择，回车打开，Esc 取消。",.init(kVK_ANSI_3))
    case .quickSettings: return Info(.navigation,"控制中心","直接展开手机快捷设置。",.init(kVK_ANSI_4))
    case .down: return Info(.navigation,"退出最近任务 / 下拉","最近任务中回桌面，桌面上打开控制中心。",.init(kVK_DownArrow))
    case .search: return Info(.search,"应用内搜索","在本机识别顶部搜索框。未识别到时发送 Android 搜索键。",.init(kVK_ANSI_F))
    case .paste: return Info(.search,"粘贴 Mac 文本","把 Mac 剪贴板文字粘到手机输入框，会更新手机剪贴板。",.init(kVK_ANSI_V,shift))
    case .scrollDown: return Info(.search,"向下浏览","在画面中间上滑约半屏，查看后面的内容。",.init(kVK_ANSI_J))
    case .scrollUp: return Info(.search,"向上浏览","在画面中间下滑约半屏，回看前面的内容。",.init(kVK_ANSI_K))
    case .swipeLeft: return Info(.search,"向左滑动","从右向左滑过屏幕中线，适合切换全屏图片。",.init(kVK_RightArrow,alt))
    case .swipeRight: return Info(.search,"向右滑动","从左向右滑过屏幕中线，适合返回上一张图片。",.init(kVK_LeftArrow,alt))
    case .notifications: return Info(.system,"通知栏","展开手机通知面板。",.init(kVK_ANSI_N))
    case .collapse: return Info(.system,"收起系统面板","关闭通知栏或控制中心，保留当前页面。",.init(kVK_ANSI_N,shift))
    case .louder: return Info(.system,"提高音量","手机音量增加一格。",.init(kVK_UpArrow,alt))
    case .quieter: return Info(.system,"降低音量","手机音量减少一格。",.init(kVK_DownArrow,alt))
    case .wake: return Info(.system,"点亮手机屏幕","唤醒手机或恢复实体屏幕显示，仍需正常解锁。",.init(kVK_ANSI_L,shift))
    case .sleepPanel: return Info(.system,"关闭手机实体屏幕","保持投屏。为防误触，默认不绑定。")
    case .screenshot: return Info(.image,"保存投屏截图","保存 PNG 到 Mac 的「图片/DroidMirroring」目录。",.init(kVK_ANSI_S,shift))
    case .record: return Info(.image,"开始 / 停止录屏","保存到 Mac 的「影片/DroidMirroring」目录。默认不绑定。")
    case .pin: return Info(.image,"投屏窗口置顶","切换投屏窗口是否始终在其他窗口上方。",.init(kVK_ANSI_P,alt))
    case .rotate: return Info(.image,"旋转手机画面","切换横竖屏，受手机和当前应用限制。",.init(kVK_ANSI_R,shift))
    case .stats: return Info(.image,"实时参数","显示或隐藏帧率、带宽和连接信息浮窗。",.init(kVK_ANSI_I,shift))
    case .refresh: return Info(.image,"刷新投屏","重新检测手机显示屏，必要时重建视频流。",.init(kVK_ANSI_R))
    case .more: return Info(.image,"更多操作","打开投屏顶部的操作面板。",.init(kVK_ANSI_Period))
    case .mirror: return Info(.workspace,"开始 / 查看投屏","打开所选手机的投屏。已有投屏时切到该窗口。",.init(kVK_ANSI_D))
    case .dashboard: return Info(.workspace,"设备首页","显示设备连接状态和功能入口。",.init(kVK_ANSI_0))
    case .album: return Info(.workspace,"手机相册","浏览相册预览。点开或导出时传输原件。",.init(kVK_ANSI_P,shift))
    case .files: return Info(.workspace,"文件传输","浏览手机存储，上传或下载文件。",.init(kVK_ANSI_F,shift))
    case .shortcuts: return Info(.workspace,"快捷键与索引","打开可搜索的快捷键设置，编辑、恢复或导出键位。",.init(kVK_ANSI_Slash))
    }
  }
  var mirrorOnly:Bool {info.section != .workspace}
  var scope:String {mirrorOnly ? "投屏窗口":"主窗口或投屏"}
  var mayRepeat:Bool {self == .louder || self == .quieter}
  var needsDevice:Bool {self != .shortcuts && self != .dashboard}
}

/// One source of truth for routing, recorder validation, tooltips and export.
/// An empty array is an intentional unbinding. Custom keys win over newly added defaults.
@MainActor
final class ShortcutMap:ObservableObject {
  static let shared=ShortcutMap()
  static let preference="phone.shortcuts.v1"
  private let defaults:UserDefaults
  @Published private(set) var bindings=[PhoneAction:[PhoneChord]]()
  private var lookup=[PhoneChord:PhoneAction]()

  init(defaults:UserDefaults = .standard) {
    self.defaults=defaults
    let stored=defaults.data(forKey:Self.preference).flatMap {try? JSONDecoder().decode([String:[PhoneChord]].self,from:$0)} ?? [:]
    var map=[PhoneAction:[PhoneChord]](), claimed=Set<PhoneChord>()
    for isCustom in [true,false] {
      for action in PhoneAction.allCases where (stored[action.id] != nil)==isCustom {
        let candidates=stored[action.id] ?? action.info.keys
        map[action]=Array(candidates.prefix(2).filter { $0.problem==nil && claimed.insert($0).inserted })
      }
    }
    replace(map,save:false)
  }
  private func replace(_ map:[PhoneAction:[PhoneChord]],save:Bool=true) {
    var index=[PhoneChord:PhoneAction]()
    for (a,keys) in map { for k in keys {index[k]=a} }
    lookup=index
    bindings=map
    if save {
      let custom=map.filter {$0.value != $0.key.info.keys}
      if custom.isEmpty {defaults.removeObject(forKey:Self.preference)}
      else if let data=try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues:custom.map {($0.key.id,$0.value)})) {
        defaults.set(data,forKey:Self.preference)
      }
      NotificationCenter.default.post(name:Self.changed,object:self)
    }
  }
  static let changed=Notification.Name("DroidMirroring.ShortcutMap.changed")
  func keys(_ action:PhoneAction)->[PhoneChord] { bindings[action] ?? [] }
  func action(for key:PhoneChord)->PhoneAction? {lookup[key]}
  func title(_ action:PhoneAction)->String {keys(action).map(\.label).joined(separator:" / ")}
  func label(_ action:PhoneAction,_ title:String?=nil)->String {
    let keys=self.title(action)
    return (title ?? action.info.title)+(keys.isEmpty ? "" : "    "+keys)
  }
  func conflict(_ keys:[PhoneChord],for action:PhoneAction)->String? {
    if keys.count>2 || Set(keys).count != keys.count {return "同一操作最多可设置两组不同的按键。"}
    for key in keys {
      if let warning=key.problem {return warning}
      if let other=lookup[key], other != action {return "\(key.label) 已用于「\(other.info.title)」。请换一组键或先移除原绑定。"}
    }
    return nil
  }
  @discardableResult
  func set(_ keys:[PhoneChord],for action:PhoneAction)->String? {
    if let warning=conflict(keys,for:action) {return warning}
    var next=bindings
    next[action]=keys
    replace(next)
    return nil
  }
  func resetAll() {replace(Dictionary(uniqueKeysWithValues:PhoneAction.allCases.map {($0,$0.info.keys)}))}
  var isDefault:Bool {PhoneAction.allCases.allSatisfy {keys($0)==$0.info.keys}}
  func matches(_ action:PhoneAction,query:String)->Bool {
    let info=action.info
    let text=[info.title,info.section.rawValue,info.hint,action.rawValue,action.scope,title(action),
              keys(action).map(\.automation).joined(separator:" ")].joined(separator:" ")
    return query.split(whereSeparator:\.isWhitespace).allSatisfy {text.localizedCaseInsensitiveContains(String($0))}
  }
  func markdown()->String {
    let enabled=defaults.object(forKey:"phone.searchHeader") as? Bool ?? true
    var lines=["# DroidMirroring 快捷键索引","","只在 DroidMirroring 前台生效。主窗口包括设备首页、相册和文件传输。手机操作需要聚焦投屏窗口。设置、对话框和 Mac 文本输入期间暂停动作。","",
               "⌘ Command　⌥ Option　⌃ Control　⇧ Shift。有两组按键时任选其一。",""]
    for section in ShortcutSection.allCases {
      lines += ["## "+section.rawValue,"","| 动作 | 快捷键 | 按键写法 | 生效位置 | 说明 |","| --- | --- | --- | --- | --- |"]
      for a in PhoneAction.allCases where a.info.section==section {
        let label=keys(a).isEmpty ? "未设置" : title(a)
        let text=keys(a).map(\.automation).joined(separator:" / ")
        let note=a == .search && !enabled ? "仅发送 Android 搜索键。应用不响应时点页面搜索框。" : a.info.hint
        lines.append("| \(a.info.title) | \(label) | \(text) | \(a.scope) | \(note) |")
      }
      lines.append("")
    }
    lines += ["## 输入与窗口","","| 操作 | 默认按键 | 说明 |","| --- | --- | --- |",
      "| 选择搜索结果 | ↑ / ↓、回车、Esc | 只在应用搜索窗口选择、打开或取消。 |",
      "| 文本编辑 | ⌘A、⌘C、⌘X、⌘V、⌘Z | 依次为全选、复制、剪切、粘贴和撤销。投屏内按 Android 文本编辑规则处理。 |",
      "| 打开设置 | ⌘, | 在「快捷键」页面点击键位录入新组合，也可导出当前表格。 |",
      "| 关闭当前窗口 | ⌘W | 在投屏窗口停止投屏，手机当前应用继续运行。 |",
      "| 退出 Mac 应用 | ⌘Q | 退出整个 DroidMirroring，会结束投屏。 |","",
      "输入与窗口部分遵循系统和文本框的原有行为，独立于上面的自定义动作。","",
      "## 快捷键使用提示","",
      "1. 在前台打开 DroidMirroring，核对目标设备，再用「开始 / 查看投屏」。等到投屏画面就绪。",
      "2. 用「搜索手机应用」查找名称或包名。确认高亮的名称和包名，再按回车。拼音输入法可能需要先确认候选词。",
      "3. 用「应用内搜索」定位搜索框。默认在 Mac 本机检查竖屏画面顶部五分之一，只尝试点按明确的搜索提示。若页面无响应，点应用自己的搜索框。可从该动作的更多选项关闭识别。",
      "4. 确认已聚焦输入框后再输入关键词。每步观察页面变化，避免重复提交。回桌面会保留当前应用。",
      "5. 导出当前键位后，优先使用表格中第一组按键。已移除的动作显示为未设置。","",
      "动作参考　[Apple iPhone 镜像](https://support.apple.com/zh-cn/120421) · [scrcpy](https://github.com/Genymobile/scrcpy/blob/v5.1/doc/shortcuts.md) · [Android KeyEvent](https://developer.android.com/reference/android/view/KeyEvent) · [Mac 快捷键](https://support.apple.com/zh-cn/102650)",""]
    return lines.joined(separator:"\n")
  }
}

enum ShortcutStroke {
  static func points(_ action:PhoneAction,size:CGSize)->[CGPoint] {
    let vector:CGPoint
    switch action {
    case .scrollDown:vector=CGPoint(x:0,y:-0.46)
    case .scrollUp:vector=CGPoint(x:0,y:0.46)
    case .swipeLeft:vector=CGPoint(x:-0.58,y:0)
    case .swipeRight:vector=CGPoint(x:0.58,y:0)
    default:return []
    }
    return (0...18).map { sample in
      let t=Double(sample)/18
      let offset=1-(1-t)*(1-t)-0.5
      return CGPoint(x:(0.5+offset*vector.x)*size.width,y:(0.5+offset*vector.y)*size.height)
    }
  }
}
