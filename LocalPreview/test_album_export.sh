#!/bin/bash
# Run from the source root containing App/Scenes and App/ViewModels.
set -euo pipefail
if [ ! -d App/Scenes ] && [ -d dm/App/Scenes ]; then cd dm; fi
T=$(mktemp -d); trap 'unlink "$T/check"; rmdir "$T"' EXIT
{ echo 'import Foundation; import ImageIO; import CoreGraphics'; sed -n '/^struct AlbumItem:/,/^}/p' App/ViewModels/AlbumService.swift; sed -n '/^private enum AlbumFileWriter {/,/^}/p' App/Scenes/PhoneAlbum.swift
cat <<'SWIFT'
@main struct Tests {
  static func main() async throws {
    let manager=FileManager.default
    let destination=manager.temporaryDirectory.appendingPathComponent("dm-export-"+UUID().uuidString,isDirectory:true)
    try manager.createDirectory(at:destination,withIntermediateDirectories:false)
    defer {try? manager.removeItem(at:destination)}
    let old=Data([12,13,14]), fresh=Data([1,2,3,4,5])
    let item=AlbumItem(path:"/storage/emulated/0/DCIM/Camera/测试 分享.HEIC",size:5,modified:123456789,video:false)
    let existing=destination.appendingPathComponent(item.name)
    try old.write(to:existing)
    let a=try await AlbumFileWriter.transfer(item,to:destination) {file in try fresh.write(to:file)}
    let b=try await AlbumFileWriter.transfer(item,to:destination) {file in try fresh.write(to:file)}
    let bytes=try Data(contentsOf:existing)
    precondition(bytes==old && a.lastPathComponent=="测试 分享 (2).HEIC" && b.lastPathComponent=="测试 分享 (3).HEIC")
    let date=try manager.attributesOfItem(atPath:a.path)[.modificationDate] as! Date
    precondition(Int(date.timeIntervalSince1970)==item.modified)
    try await withThrowingTaskGroup(of:URL.self) { group in
      for _ in 0..<10 {group.addTask {try await AlbumFileWriter.transfer(item,to:destination) {file in try fresh.write(to:file)}}}
      var files=Set<URL>()
      for try await file in group {files.insert(file)}
      precondition(files.count==10)
    }
    do {
      _=try await AlbumFileWriter.transfer(item,to:destination) {file in try old.write(to:file)}
      preconditionFailure("short data should fail")
    } catch CocoaError.fileReadCorruptFile {}
    do {
      _=try await AlbumFileWriter.transfer(item,to:destination) {file in
        try old.write(to:file.appendingPathExtension("partial-1"))
        throw CocoaError(.fileWriteOutOfSpace)
      }
      preconditionFailure("a partial transfer should fail")
    } catch CocoaError.fileWriteOutOfSpace {}
    let job=Task {
      try await AlbumFileWriter.transfer(item,to:destination) {file in
        try fresh.write(to:file)
        try await Task.sleep(for:.seconds(20))
      }
    }
    try await Task.sleep(for:.milliseconds(50))
    job.cancel()
    do { _=try await job.value;preconditionFailure("cancelled job should stop") } catch is CancellationError {}
    let names=try manager.contentsOfDirectory(atPath:destination.path)
    precondition(names.count==13 && !names.contains(where:{$0.hasPrefix(".")}))
    let imageFile=destination.appendingPathComponent("img.png")
    let sink=CGImageDestinationCreateWithURL(imageFile as CFURL,"public.png" as CFString,1,nil)!
    let context=CGContext(data:nil,width:3200,height:1200,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    CGImageDestinationAddImage(sink,context.makeImage()!,nil)
    precondition(CGImageDestinationFinalize(sink))
    let image=await AlbumFileWriter.preview(imageFile)
    precondition(image?.width==1600 && image?.height==600)
    let file=destination.appendingPathComponent("Saved.png")
    try await AlbumFileWriter.save(imageFile,to:file,replace:false)
    let before=try Data(contentsOf:imageFile), after=try Data(contentsOf:file)
    precondition(before==after)
    print("3200x1200 -> 1600x600 preview. Saved file is byte-identical.")
    print("12 exported + 1 existing retained. Concurrent duplicate names safe. Date preserved. Short files, partial writes and cancellation leave no residue.")
  }
}
SWIFT
} | swiftc -swift-version 6 -parse-as-library - -o "$T/check" && "$T/check"
