import Foundation

/// No query history. Build the searchable fields off the UI thread once per device session.
struct PhoneApp:Identifiable,Equatable,Sendable {
  let id:String
  let title:String
  private let words:String
  private let latin:String
  private let initials:String
  init(id:String,title:String) {
    self.id=id
    self.title=title
    words=Self.normalized(title)
    let transliteration=title.applyingTransform(.toLatin,reverse:false) ?? title
    latin=Self.normalized(transliteration)
    initials=Self.normalized(String(transliteration.split(whereSeparator:\.isWhitespace).compactMap(\.first)))
  }
  static func normalized(_ input:String)->String {
    input.folding(options:[.diacriticInsensitive,.caseInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US_POSIX"))
      .lowercased().filter{!$0.isWhitespace}
  }
  static func isPackage(_ value:String)->Bool {
    let parts=value.split(separator:".",omittingEmptySubsequences:false)
    return parts.count>1 && value.utf8.count<=255 && parts.allSatisfy { part in
      guard let first=part.first,first.isASCII,first.isLetter else {return false}
      return part.allSatisfy {$0.isASCII && ($0.isLetter || $0.isNumber || $0=="_")}
    }
  }
  private func rank(_ query:String)->Int? {
    if words==query || id.lowercased()==query {return 0}
    if words.hasPrefix(query) || latin==query {return 1}
    if latin.hasPrefix(query) || words.contains(query) {return 2}
    if latin.contains(query) || initials==query {return 3}
    if id.lowercased().contains(query) || (query.count>1 && initials.hasPrefix(query)) {return 4}
    return nil
  }
  static func filter(_ apps:[Self],query:String)->[Self] {
    let q=normalized(query)
    if q.isEmpty {return apps}
    var buckets=Array(repeating:[Self](),count:5)
    for app in apps { if let rank=app.rank(q) {buckets[rank].append(app)} }
    return buckets.flatMap{$0}
  }
}

enum AppSearchIndex {
  // scrcpy 5.1 LogUtils.buildAppListMessage pads to 30 UTF-16 code units.
  // Long labels put the package on a second indented line.
  static func parse(_ raw:String)->[PhoneApp] {
    var apps=[PhoneApp]()
    var seen=Set<String>(), pending:String?
    func add(_ title:String,_ id:String) {
      guard PhoneApp.isPackage(id), seen.insert(id).inserted else {return}
      let name=title.trimmingCharacters(in:.whitespacesAndNewlines)
      apps.append(PhoneApp(id:id,title:name.isEmpty ? id:String(name.prefix(160))))
    }
    for row in raw.split(whereSeparator:\.isNewline) {
      let line=row.trimmingCharacters(in:.whitespaces)
      if line.hasPrefix("* ") || line.hasPrefix("- ") {
        pending=nil
        let body=String(line.dropFirst(2))
        if let space=body.lastIndex(of:" "),body[..<space].utf16.count<=30,
           PhoneApp.isPackage(String(body[body.index(after:space)...])) {
          add(String(body[..<space]),String(body[body.index(after:space)...]))
        } else {pending=body}
      } else if let name=pending {
        if row.first?.isWhitespace == true {add(name,line)}
        pending=nil
      }
    }
    return apps.sorted {$0.title.localizedStandardCompare($1.title) == .orderedAscending}
  }

  static func fromComponents(_ raw:String)->[PhoneApp] {
    var seen=Set<String>()
    return raw.split(whereSeparator:\.isNewline).compactMap { row -> PhoneApp? in
      let parts=row.trimmingCharacters(in:.whitespaces).split(separator:"/",omittingEmptySubsequences:false)
      guard parts.count==2,!parts[1].isEmpty else {return nil}
      let id=String(parts[0])
      guard PhoneApp.isPackage(id),seen.insert(id).inserted else {return nil}
      return PhoneApp(id:id,title:id.split(separator:".").last.map(String.init) ?? id)
    }.sorted {$0.id<$1.id}
  }
}
