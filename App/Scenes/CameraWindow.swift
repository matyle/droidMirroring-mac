import AppKit
import ADBKit
import CoreMedia
import CoreVideo
import MirrorEngine
import ScrcpyClient
import SharedModels
import SwiftUI

/// Live Android camera preview window powered by scrcpy 5.1 (`video_source=camera`).
/// Supports switching Back/Front lenses, toggling hardware flashlight (torch),
/// optical/digital zoom in/out, snapshots, recording, and always-on-top pinning.
@MainActor
final class CameraWindowController: NSWindowController, NSToolbarDelegate, NSWindowDelegate {
  let renderer: MetalFrameRenderer
  let session: MirrorSession
  let recorder = ScreenRecorder()
  let device: Device
  var onClose: (() -> Void)?

  private let adb = ADBClient()
  private var facing: String = "back"
  private var isTorchOn = false
  private var isRecording = false
  private var isPinned = false
  private var currentSize: CGSize = .zero
  private var hasSetInitialFrame = false
  private let previewView: NSView

  init(device: Device) throws {
    let renderer = try MetalFrameRenderer()
    self.renderer = renderer
    self.session = MirrorSession { buffer, _ in
      renderer.render(pixelBuffer: buffer)
    }
    self.device = device

    let view = NSView(frame: NSRect(x: 0, y: 0, width: 960, height: 540))
    view.wantsLayer = true
    view.layer = renderer.layer
    self.previewView = view

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    let name = device.model.isEmpty ? device.id : device.model
    window.title = String(localized: "Camera — \(name)")
    window.toolbarStyle = .unified
    window.contentView = view
    window.center()

    super.init(window: window)
    window.delegate = self

    let toolbar = NSToolbar(identifier: "com.droidmirroring.app.camera.toolbar")
    toolbar.delegate = self
    toolbar.displayMode = .iconOnly
    toolbar.allowsUserCustomization = false
    window.toolbar = toolbar

    renderer.onDimensionsChanged = { [weak self] size in
      Task { @MainActor in self?.applyDimensions(size) }
    }
    renderer.onFrame = { [weak self] buffer, pts in
      self?.recorder.append(pixelBuffer: buffer, pts: pts)
    }
  }

  required init?(coder: NSCoder) { fatalError() }

  func startStream() async throws {
    let resources = try ResourceLocator.scrcpyResources()
    let launcher = ScrcpyServerLauncher(adb: adb, serial: device.id, resources: resources)
    let options = ScrcpyOptions(
      videoBitRate: 8_000_000,
      videoCodec: "h264",
      videoSource: "camera",
      cameraFacing: facing,
      cameraSize: "1920x1080",
      cameraFps: 30,
      audioEnabled: false,
      controlEnabled: true
    )
    try await session.start(launcher: launcher, options: options)
  }

  func windowWillClose(_ notification: Notification) {
    onClose?()
    onClose = nil
    let recorder = self.recorder
    let session = self.session
    Task {
      if recorder.isRecording {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
          recorder.stop { _ in cont.resume() }
        }
      }
      await session.stop()
    }
  }

  private func applyDimensions(_ size: CGSize) {
    guard size.width > 0, size.height > 0 else { return }
    currentSize = size
    guard let window else { return }
    window.contentAspectRatio = size
    if !hasSetInitialFrame {
      hasSetInitialFrame = true
      let maxW: CGFloat = 960
      let scale = min(1.0, maxW / size.width)
      let target = NSSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
      window.setContentSize(target)
      window.center()
    }
  }

  // MARK: Toolbar

  private enum ToolbarID {
    static let flip       = NSToolbarItem.Identifier("droidmirroring.camera.flip")
    static let torch      = NSToolbarItem.Identifier("droidmirroring.camera.torch")
    static let zoomOut    = NSToolbarItem.Identifier("droidmirroring.camera.zoomOut")
    static let zoomIn     = NSToolbarItem.Identifier("droidmirroring.camera.zoomIn")
    static let screenshot = NSToolbarItem.Identifier("droidmirroring.camera.screenshot")
    static let record     = NSToolbarItem.Identifier("droidmirroring.camera.record")
    static let pin        = NSToolbarItem.Identifier("droidmirroring.camera.pin")
  }

  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    [
      .flexibleSpace,
      ToolbarID.flip,
      ToolbarID.torch,
      ToolbarID.zoomOut,
      ToolbarID.zoomIn,
      .space,
      ToolbarID.screenshot,
      ToolbarID.record,
      ToolbarID.pin,
      .flexibleSpace,
    ]
  }

  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    toolbarDefaultItemIdentifiers(toolbar)
  }

  func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
    switch id {
    case ToolbarID.flip:       return makeItem(id, label: String(localized: "Switch Camera"), symbol: "arrow.triangle.2.circlepath.camera", action: #selector(flipCamera))
    case ToolbarID.torch:      return makeItem(id, label: String(localized: "Flashlight"), symbol: "flashlight.off.fill", action: #selector(toggleTorch))
    case ToolbarID.zoomOut:    return makeItem(id, label: String(localized: "Zoom Out"), symbol: "minus.magnifyingglass", action: #selector(zoomOut))
    case ToolbarID.zoomIn:     return makeItem(id, label: String(localized: "Zoom In"), symbol: "plus.magnifyingglass", action: #selector(zoomIn))
    case ToolbarID.screenshot: return makeItem(id, label: String(localized: "Capture"), symbol: "camera", action: #selector(takeSnapshot))
    case ToolbarID.record:     return makeItem(id, label: String(localized: "Record"), symbol: "record.circle", action: #selector(toggleRecord))
    case ToolbarID.pin:        return makeItem(id, label: String(localized: "Pin"), symbol: "pin", action: #selector(togglePin))
    default: return nil
    }
  }

  private func makeItem(_ id: NSToolbarItem.Identifier, label: String, symbol: String, action: Selector) -> NSToolbarItem {
    let item = NSToolbarItem(itemIdentifier: id)
    item.label = label
    item.paletteLabel = label
    item.toolTip = label
    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
    item.target = self
    item.action = action
    item.isBordered = true
    return item
  }

  // MARK: Actions

  @objc private func flipCamera() {
    facing = (facing == "back") ? "front" : "back"
    isTorchOn = false
    window?.toolbar?.validateVisibleItems()
    Task {
      await session.stop()
      do {
        try await startStream()
      } catch {
        NSAlert(error: error).runModal()
      }
    }
  }

  @objc private func toggleTorch() {
    isTorchOn.toggle()
    window?.toolbar?.validateVisibleItems()
    let on = isTorchOn
    Task {
      if let writer = await session.control {
        try? await writer.send(.cameraSetTorch(on))
      }
    }
  }

  @objc private func zoomIn() {
    Task {
      if let writer = await session.control {
        try? await writer.send(.cameraZoomIn())
      }
    }
  }

  @objc private func zoomOut() {
    Task {
      if let writer = await session.control {
        try? await writer.send(.cameraZoomOut())
      }
    }
  }

  @objc private func takeSnapshot() {
    guard let buffer = renderer.lastPixelBuffer else { return }
    let base = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    let dir = base.appendingPathComponent("DroidMirroring", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
    let url = dir.appendingPathComponent("Camera-\(stamp).png")
    do {
      try Screenshotter.savePNG(pixelBuffer: buffer, to: url)
      NSWorkspace.shared.activateFileViewerSelecting([url])
    } catch {
      NSAlert(error: error).runModal()
    }
  }

  @objc private func toggleRecord() {
    if recorder.isRecording {
      recorder.stop { [weak self] url in
        Task { @MainActor in
          self?.isRecording = false
          self?.window?.toolbar?.validateVisibleItems()
          if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
      }
    } else {
      guard currentSize.width > 0 else { return }
      let base = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
      let dir = base.appendingPathComponent("DroidMirroring", isDirectory: true)
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
      let url = dir.appendingPathComponent("Camera-\(stamp).mp4")
      do {
        try recorder.start(outputURL: url, size: currentSize)
        isRecording = true
        window?.toolbar?.validateVisibleItems()
      } catch {
        NSAlert(error: error).runModal()
      }
    }
  }

  @objc private func togglePin() {
    isPinned.toggle()
    window?.level = isPinned ? .floating : .normal
    window?.toolbar?.validateVisibleItems()
  }
}

extension CameraWindowController: NSToolbarItemValidation {
  func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
    switch item.itemIdentifier.rawValue {
    case "droidmirroring.camera.torch":
      item.image = NSImage(
        systemSymbolName: isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill",
        accessibilityDescription: String(localized: "Flashlight")
      )
      return facing == "back"
    case "droidmirroring.camera.record":
      item.image = NSImage(
        systemSymbolName: isRecording ? "stop.circle.fill" : "record.circle",
        accessibilityDescription: String(localized: "Record")
      )
    case "droidmirroring.camera.pin":
      item.image = NSImage(
        systemSymbolName: isPinned ? "pin.fill" : "pin",
        accessibilityDescription: String(localized: "Pin")
      )
    default:
      break
    }
    return true
  }
}
