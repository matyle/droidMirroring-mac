import SwiftUI
import AppKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

private struct KeyEdit:Identifiable {
  let action:PhoneAction
  let slot:Int
  var id:String {action.id+String(slot)}
}

struct ShortcutPreferences:View {
  @ObservedObject private var map=ShortcutMap.shared
  @State private var query=""
  @AppStorage("phone.searchHeader") private var recognizeField=true
  @State private var customOnly=false
  @State private var edit:KeyEdit?
  @State private var warning:String?
  @State private var confirmReset=false

  var body:some View {
    VStack(alignment:.leading,spacing:13) {
      Text("手机操作仅在投屏窗口生效。点击键位即可重新录制，点右侧 ··· 可添加备用键或恢复默认。")
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(DLTheme.ink2)
        .fixedSize(horizontal:false,vertical:true)
      HStack(spacing:10) {
        HStack {
          Image(systemName:"magnifyingglass").foregroundStyle(DLTheme.ink2)
          TextField("搜索动作或按键",text:$query).textFieldStyle(.plain)
          if !query.isEmpty {
            Button {query=""} label:{Image(systemName:"xmark.circle.fill").foregroundStyle(DLTheme.ink2)}
              .buttonStyle(.plain).accessibilityLabel("清空快捷键搜索")
          }
        }.padding(.horizontal,10).frame(height:32)
          .background(DLTheme.tile,in:RoundedRectangle(cornerRadius:10, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius:10, style: .continuous).strokeBorder(DLTheme.hairline))
        Toggle("仅看已修改",isOn:$customOnly).toggleStyle(.button).controlSize(.regular)
        Button("导出索引…"){exportIndex()}
          .buttonStyle(DLRaisedKeyStyle(height: 30))
          .help("将当前快捷键和按键写法导出为 Markdown 表格")
      }
      let actions=PhoneAction.allCases.filter {map.matches($0,query:query) && (!customOnly || map.keys($0) != $0.info.keys)}
      if actions.isEmpty {
        ContentUnavailableView(customOnly && query.isEmpty ? "还没有修改过快捷键":"没有找到相关动作",systemImage:"keyboard")
      } else {
        ScrollView {
          VStack(alignment:.leading,spacing:18) {
            ForEach(ShortcutSection.allCases,id:\.self) { section in
              let items=actions.filter{$0.info.section==section}
              if !items.isEmpty {
                VStack(alignment:.leading,spacing:7) {
                  HStack {
                    DLMonoLabel(section.rawValue)
                    Spacer()
                    Text(items[0].scope).font(.caption).foregroundStyle(DLTheme.ink2)
                  }
                  VStack(spacing:0) {
                    ForEach(items) {action in
                      if action != items.first {Rectangle().fill(DLTheme.hairline).frame(height:1).padding(.leading,14)}
                      row(action)
                    }
                  }
                  .background(DLTheme.tile,in:RoundedRectangle(cornerRadius:16, style: .continuous))
                  .overlay(RoundedRectangle(cornerRadius:16, style: .continuous).strokeBorder(DLTheme.hairline))
                }
              }
            }
            Text("⌘W 关闭当前窗口，⌘Q 退出 Mac 应用。复制、粘贴等文字编辑键保留原有功能。")
              .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
          }.padding(.trailing,9).padding(.bottom,4)
        }.id(query+String(customOnly))
      }
      Divider()
      HStack {
        Text("\(actions.count) 项操作").foregroundStyle(.secondary)
        Spacer()
        Text("⌘ Command   ⌥ Option   ⌃ Control   ⇧ Shift").font(.caption).foregroundStyle(.secondary)
        Spacer()
        Button("全部恢复默认…"){confirmReset=true}.disabled(map.isDefault)
      }
    }
    .sheet(item:$edit) { target in
      KeyRecorder(edit:target)
    }
    .alert("恢复所有默认快捷键？",isPresented:$confirmReset) {
      Button("取消",role:.cancel){}
      Button("全部恢复",role:.destructive){map.resetAll()}
    } message: { Text("自定义按键和已移除的按键都会恢复到初始设置。") }
    .alert("无法完成操作",isPresented:Binding(get:{warning != nil},set:{if !$0 {warning=nil}})) {
      Button("好",role:.cancel){}
    } message: {Text(warning ?? "")}
  }
  private func row(_ action:PhoneAction)->some View {
    let keys=map.keys(action)
    return HStack(spacing:8) {
      VStack(alignment:.leading,spacing:4) {
        HStack(spacing:5) {
          Text(action.info.title).fontWeight(.medium)
          if keys != action.info.keys {
            Circle().fill(DLTheme.scarlet).frame(width:6,height:6).help("已修改").accessibilityLabel("已修改")
          }
        }
        Text(action == .search && !recognizeField ? "仅发送 Android 搜索键。应用不响应时请点页面的搜索框。" : action.info.hint).font(.caption).foregroundStyle(.secondary)
          .fixedSize(horizontal:false,vertical:true)
      }
      Spacer(minLength:0)
      if keys.isEmpty {
        Button("设置按键"){edit=KeyEdit(action:action,slot:0)}
          .accessibilityLabel("设置"+action.info.title)
      } else {
        ForEach(keys.indices,id:\.self) {slot in
          keyButton(action,keys[slot],slot)
        }
      }
      Menu {
        if action == .search {
          Toggle("在本机识别顶部搜索框",isOn:$recognizeField)
          Divider()
        }
        if keys.count<2 {Button(keys.isEmpty ? "设置按键":"添加备用键"){edit=KeyEdit(action:action,slot:keys.count)}}
        ForEach(keys,id:\.self) {key in
          Button("移除 "+key.label) {warning=map.set(keys.filter{$0 != key},for:action)}
        }
        Divider()
        Button("恢复此项默认值"){warning=map.set(action.info.keys,for:action)}.disabled(keys==action.info.keys)
      } label:{Image(systemName:"ellipsis.circle").frame(width:20,height:22).contentShape(Rectangle())}
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(action.info.title+"的更多选项")
    }.padding(.horizontal,12).padding(.vertical,11)
  }
  private func keyButton(_ action:PhoneAction,_ key:PhoneChord,_ slot:Int)->some View {
    let title="修改"+action.info.title+(slot==0 ? "":"备用键")
    return Button {edit=KeyEdit(action:action,slot:slot)} label:{
      Text(key.label).font(.system(size:12.5,weight:.bold,design:.monospaced))
        .frame(minWidth:38,minHeight:22)
    }
    .buttonStyle(DLRaisedKeyStyle(height: 26))
    .help(title+"  "+key.automation)
    .accessibilityLabel(Text(title)).accessibilityValue(Text(key.label))
  }
  private func exportIndex() {
    let panel=NSSavePanel()
    panel.nameFieldStringValue="DroidMirroring-快捷键.md"
    panel.allowedContentTypes=[UTType(filenameExtension:"md") ?? .plainText]
    guard let window=NSApp.keyWindow else {return}
    panel.beginSheetModal(for:window){ response in
      guard response == .OK,let url=panel.url else {return}
      do {try map.markdown().write(to:url,atomically:true,encoding:.utf8)}
      catch {warning=error.localizedDescription}
    }
  }
}

private struct KeyRecorder:View {
  let edit:KeyEdit
  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var map=ShortcutMap.shared
  @State private var candidate:PhoneChord?
  @State private var warning:String?
  private var original:PhoneChord? {
    let keys=map.keys(edit.action)
    return keys.indices.contains(edit.slot) ? keys[edit.slot]:nil
  }
  var body:some View {
    VStack(spacing:15) {
      Text(edit.action.info.title).font(.title3.bold())
      Text("按住 ⌘、⌥ 或 ⌃，再按下一个键").foregroundStyle(.secondary)
      Text(candidate?.label ?? "等待按键…").font(.system(size:24,weight:.semibold,design:.rounded))
        .foregroundStyle(candidate==nil ? Color.secondary:Color.primary)
        .frame(maxWidth:.infinity,minHeight:72)
        .background(.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:14))
        .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(warning==nil ? Color.accentColor:Color.orange,lineWidth:1.5))
      Text(warning ?? "Esc 取消，回车保存。"+(original.map{" 当前为 "+$0.label} ?? ""))
        .foregroundStyle(warning==nil ? Color.secondary:Color.orange).font(.callout)
        .frame(minHeight:36).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
      HStack {
        if let original {
          Button("移除按键"){map.set(map.keys(edit.action).filter{$0 != original},for:edit.action);dismiss()}
        }
        Spacer()
        Button("取消"){dismiss()}
        Button("保存"){save()}.buttonStyle(.borderedProminent).disabled(candidate==nil || warning != nil)
      }
    }.padding(22).frame(width:400)
      .background(ShortcutWindowHook {window in
        let router=ShortcutRouter.shared
        router.recorderWindow=window
        router.record=record
      })
      .onDisappear {
        let router=ShortcutRouter.shared
        router.recorderWindow=nil
        router.record=nil
      }
      .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)) {_ in dismiss()}
  }
  private func replacing(_ key:PhoneChord)->[PhoneChord] {
    var list=map.keys(edit.action)
    if edit.slot<list.count {list[edit.slot]=key} else {list.append(key)}
    return list
  }
  private func record(_ event:NSEvent) {
    let key=PhoneChord(event:event)
    if key.flags.isEmpty {
      if Int(key.code)==kVK_Escape {dismiss();return}
      if [kVK_Return,kVK_ANSI_KeypadEnter].contains(Int(key.code)) {save();return}
    }
    candidate=key
    warning=map.conflict(replacing(key),for:edit.action)
  }
  private func save() {
    guard let candidate,warning==nil else {return}
    if let conflict=map.set(replacing(candidate),for:edit.action) {warning=conflict}
    else {dismiss()}
  }
}
