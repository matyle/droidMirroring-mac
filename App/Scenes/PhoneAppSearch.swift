import AppKit
import SwiftUI
import ADBKit
import ScrcpyClient

/// The bundled scrcpy server knows Android's launchable labels, including system apps.
/// Never send search text to a shell, and never retain a device's app list on disk.
actor PhoneAppReader {
  let serial:String
  init(serial:String) {self.serial=serial}
  struct Catalog:Sendable {
    let apps:[PhoneApp]
    let packageOnly:Bool
  }
  private func labelledApps() async throws -> [PhoneApp] {
    let adb=ADBClient()
    let jar=try ResourceLocator.scrcpyResources().serverJar
    let temp="/data/local/tmp/dm-apps-"+UUID().uuidString+".jar"
    let link=try await adb.openSyncTransport(serial:serial)
    do {
      try await withTaskCancellationHandler {
        let sync=SyncSession(connection:link)
        try Task.checkCancellation()
        try await sync.send(jar,to:temp,mode:0o400)
        try? await sync.quit()
      } onCancel: {Task {await link.close()}}
      await link.close()
      try Task.checkCancellation()
      let command="trap 'rm -f \(temp)' EXIT; CLASSPATH=\(temp) timeout 15 app_process / com.genymobile.scrcpy.Server \(ScrcpyServerVersion.current) list_apps=true cleanup=false log_level=error"
      let result=try await adb.shell(command,serial:serial)
      try Task.checkCancellation()
      return AppSearchIndex.parse(result)
    } catch {
      await link.close()
      let serial = self.serial
      Task.detached { _ = try? await adb.shell("rm -f \(temp)", serial: serial) }
      throw error
    }
  }
  func read() async throws -> Catalog {
    try Task.checkCancellation()
    if let apps=try? await labelledApps(),!apps.isEmpty {return Catalog(apps:apps,packageOnly:false)}
    try Task.checkCancellation()
    let command="timeout 8 cmd package query-activities --brief --components -a android.intent.action.MAIN -c android.intent.category.LAUNCHER"
    let fallback=try await ADBClient().shell(command,serial:serial)
    return Catalog(apps:AppSearchIndex.fromComponents(fallback),packageOnly:true)
  }
}

@MainActor
final class PhoneAppDirectory:ObservableObject {
  @Published private(set) var apps=[PhoneApp]()
  @Published private(set) var status="正在读取手机应用…"
  @Published private(set) var loading=false
  private var worker:Task<Void,Never>?
  private var owner:String?
  func load(serial:String,force:Bool=false) {
    if owner != serial {invalidate()}
    guard !loading, force || apps.isEmpty else {return}
    owner=serial
    loading=true
    status="正在读取手机应用…"
    worker=Task { [weak self] in
      let result=try? await PhoneAppReader(serial:serial).read()
      guard !Task.isCancelled,let self,owner==serial else {return}
      loading=false
      if let result,!result.apps.isEmpty {
        apps=result.apps
        status=result.packageOnly ? "仅能读取包名，请按包名搜索" : "\(apps.count) 个应用"
      } else {
        status=apps.isEmpty ? "无法读取应用，请检查连接后重试" : "刷新失败，正在显示上次结果"
      }
      worker=nil
    }
  }
  func invalidate() {
    worker?.cancel()
    worker=nil
    apps=[]
    owner=nil
    loading=false
  }
}

@MainActor
final class PhoneAppPicker {
  private var panel:NSPanel?
  private let directory=PhoneAppDirectory()
  func show(parent:NSWindow,serial:String,launch:@escaping (String)->Void) {
    guard panel==nil,parent.attachedSheet==nil else {return}
    let sheet=NSPanel(contentRect:NSRect(x:0,y:0,width:446,height:434),styleMask:[.titled,.fullSizeContentView],backing:.buffered,defer:false)
    sheet.title="搜索手机应用"
    sheet.titleVisibility = .hidden
    sheet.titlebarAppearsTransparent=true
    sheet.isReleasedWhenClosed=false
    panel=sheet
    let view=AppSearchView(directory:directory,serial:serial) { [weak self,weak parent,weak sheet] app in
      guard let self, let parent,let sheet,self.panel===sheet,sheet.sheetParent===parent else {return}
      self.panel=nil
      parent.endSheet(sheet)
      if let app,PhoneApp.isPackage(app.id) {launch(app.id)}
    }
    sheet.contentView=NSHostingView(rootView:view)
    parent.beginSheet(sheet) { [weak self,weak sheet] _ in
      if self?.panel===sheet {self?.panel=nil}
    }
    directory.load(serial:serial)
  }
  func close() {
    directory.invalidate()
    if let panel {panel.sheetParent?.endSheet(panel)}
    panel=nil
  }
}

private struct AppSearchView:View {
  @ObservedObject var directory:PhoneAppDirectory
  let serial:String
  let finish:(PhoneApp?)->Void
  @State private var query=""
  @State private var selected:String?
  private var results:[PhoneApp] {PhoneApp.filter(directory.apps,query:query)}

  var body:some View {
    let matches=results
    let highlight=selected ?? (PhoneApp.normalized(query).isEmpty ? nil : matches.first?.id)
    VStack(spacing:0) {
      HStack(spacing:10) {
        Image(systemName:"magnifyingglass").font(.title3).foregroundStyle(.secondary)
        AppQueryField(query:$query,move:step,submit:run,cancel:{finish(nil)})
          .frame(height:30)
        Button {directory.load(serial:serial,force:true)} label:{Image(systemName:"arrow.clockwise")}
          .help("刷新手机应用").accessibilityLabel("刷新手机应用").buttonStyle(.plain).disabled(directory.loading)
      }.padding(.horizontal,18).padding(.vertical,13)
      Divider()
      if matches.isEmpty {
        VStack(spacing:12) {
          if directory.loading {ProgressView().controlSize(.small)}
          else {Image(systemName:"app.dashed").font(.largeTitle).foregroundStyle(.tertiary)}
          Text(directory.apps.isEmpty ? directory.status:"没有匹配的应用").foregroundStyle(.secondary)
          if !directory.loading && directory.apps.isEmpty {
            Button("重新读取"){directory.load(serial:serial,force:true)}
          }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
      } else {
        ScrollViewReader { reader in
          ScrollView {
            LazyVStack(spacing:2) {
              ForEach(matches) { app in
                let active=app.id==highlight
                Button {finish(app)} label:{
                  HStack(spacing:11) {
                    Image(systemName:"app.fill").font(.title2).foregroundStyle(active ? Color.white.opacity(0.8):Color.accentColor)
                    VStack(alignment:.leading,spacing:2) {
                      Text(app.title).font(.system(size:14,weight:.medium))
                      Text(app.id).font(.caption).foregroundStyle(active ? Color.white.opacity(0.85):Color.secondary)
                    }.lineLimit(1)
                    Spacer()
                    if active {Image(systemName:"return").foregroundStyle(.white)}
                  }.padding(.horizontal,12).frame(height:49)
                    .foregroundStyle(active ? Color.white:Color.primary)
                    .background(active ? Color.accentColor:Color.clear,in:RoundedRectangle(cornerRadius:10))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).id(app.id).disabled(directory.loading)
                  .accessibilityLabel("打开 "+app.title).accessibilityValue(app.id)
                  .accessibilityAddTraits(active ? .isSelected:[])
              }
            }.padding(8)
          }
          .onChange(of:highlight) {_,id in if let id {reader.scrollTo(id)}}
          .onChange(of:query) {_,newQuery in selected=nil; if let id=PhoneApp.filter(directory.apps,query:newQuery).first?.id {reader.scrollTo(id,anchor:.top)}}
        }
      }
      Divider()
      HStack {
        Text(directory.status).lineLimit(1).foregroundStyle(.secondary)
        Spacer()
        Text("↑↓ 选择   ↩ 打开").foregroundStyle(.secondary)
        Button("取消"){finish(nil)}.keyboardShortcut(.cancelAction)
      }.font(.caption).padding(.horizontal,14).padding(.vertical,10)
    }.frame(width:446,height:434)
  }
  private func step(_ direction:Int) {
    let list=results
    guard !list.isEmpty else {return}
    let index=list.firstIndex(where:{$0.id==selected}) ?? (PhoneApp.normalized(query).isEmpty ? -1:0)
    selected=list[min(max(index+direction,0),list.count-1)].id
  }
  private func run() {
    guard !directory.loading else {return}
    if let selected,let app=results.first(where:{$0.id==selected}) {finish(app)}
    else if !PhoneApp.normalized(query).isEmpty,let app=results.first {finish(app)}
    else {selected=results.first?.id}
  }
}

/// AppKit handles IME composition before the delegate sees Return and arrows.
private struct AppQueryField:NSViewRepresentable {
  @Binding var query:String
  let move:(Int)->Void
  let submit:()->Void
  let cancel:()->Void
  func makeCoordinator()->Delegate {Delegate(self)}
  func makeNSView(context:Context)->NSTextField {
    let field=NSTextField()
    field.font = .systemFont(ofSize:17)
    field.isBordered=false;field.drawsBackground=false;field.focusRingType = .none
    field.placeholderString="输入应用名、拼音或包名"
    field.setAccessibilityLabel("搜索手机应用")
    field.usesSingleLineMode=true
    field.delegate=context.coordinator
    field.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
    DispatchQueue.main.async { [weak field] in if let field {field.window?.makeFirstResponder(field)} }
    return field
  }
  func updateNSView(_ view:NSTextField,context:Context) {context.coordinator.owner=self}
  final class Delegate:NSObject,NSTextFieldDelegate {
    var owner:AppQueryField
    init(_ owner:AppQueryField) {self.owner=owner}
    func controlTextDidChange(_ obj:Notification) {
      if let field=obj.object as? NSTextField {owner.query=field.stringValue}
    }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy command:Selector)->Bool {
      guard !textView.hasMarkedText() else {return false}
      switch command {
      case #selector(NSResponder.moveDown(_:)):owner.move(1)
      case #selector(NSResponder.moveUp(_:)):owner.move(-1)
      case #selector(NSResponder.insertNewline(_:)):owner.submit()
      case #selector(NSResponder.cancelOperation(_:)):owner.cancel()
      default:return false
      }
      return true
    }
  }
}
