import AppKit
import Carbon.HIToolbox
import ScrcpyClient

final class MirrorEventView: NSView, NSTextInputClient {
  var controlSink: ((ControlMessage) -> Void)?
  var deviceDimensions: CGSize = .zero
  var uhidKeyboard: UHIDKeyboardManager?
  /// Called when the user drops local files or APKs onto the mirrored screen.
  var onDropFiles: (([URL]) -> Void)?
  /// Called when a file drag enters/leaves the view so the window can show a drop hint.
  var onDragHoverChanged: ((Bool) -> Void)?
  /// Asked before a click or key press is forwarded; `true` means it woke a sleeping
  /// phone instead and the rest of that click / key must be dropped.
  var wakeIfAsleep: (() -> Bool)?
  private var leftClickWokeDevice = false
  private var rightClickWokeDevice = false
  /// When set, mouse input drives this relative HID mouse instead of touch injection. The Mac
  /// pointer must be captured first (click in the view); left ⌘ or left ⌥ pressed alone releases it.
  var uhidMouse: UHIDMouseManager? { didSet { if uhidMouse == nil { setMouseCaptured(false) } } }
  var onMouseCaptureChanged: ((Bool) -> Void)?
  private(set) var isMouseCaptured = false
  /// Capture key held down with nothing else pressed since; its release toggles capture.
  private var pendingCaptureKey: UInt16?
  /// A press arrived while not captured; its release captures the pointer.
  private var captureOnRelease = false

  private var markedText: NSMutableAttributedString?
  private var isComposingIME = false
  func selectedRange() -> NSRange { markedText.map { NSRange(location: $0.length, length: 0) } ?? NSRange() }
  func markedRange() -> NSRange { markedText?.length ?? 0 > 0 ? NSRange(location: 0, length: markedText!.length) : NSRange() }
  func hasMarkedText() -> Bool { markedText?.length ?? 0 > 0 }
  func attributedSubstring(forProposedRange r: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
  func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
  /// Where the Mac candidate list opens: under the last click, which is usually the text field.
  func firstRect(forCharacterRange r: NSRange, actualRange: NSRangePointer?) -> NSRect {
    let p = lastClickPoint ?? NSPoint(x: bounds.midX, y: bounds.midY)
    return window?.convertToScreen(convert(NSRect(x: p.x, y: p.y - 10, width: 1, height: 20), to: nil)) ?? .zero
  }
  func characterIndex(for p: NSPoint) -> Int { 0 }
  func insertText(_ string: Any, replacementRange: NSRange) {
    var t: String?; if let a = string as? NSAttributedString { t = a.string } else if let s = string as? String { t = s }
    guard let t, !t.isEmpty else { return }
    markedText = nil; isComposingIME = false
    sendCommittedText(t)
  }

  /// Text committed by a Mac input method: typed key by key when the virtual keyboard can,
  /// otherwise (Chinese, emoji…) put on the phone's clipboard and pasted.
  private func sendCommittedText(_ t: String) {
    if let keyboard = uhidKeyboard {
      if keyboard.type(t) { return }
      controlSink?(.setClipboard(text: t, paste: false))
      keyboard.paste()
    } else {
      controlSink?(.setClipboard(text: t, paste: true))
    }
  }
  func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) { if let a = string as? NSAttributedString { markedText = NSMutableAttributedString(attributedString: a) } else if let s = string as? String { markedText = NSMutableAttributedString(string: s) }; isComposingIME = true }
  func unmarkText() { markedText = nil; isComposingIME = false }

  private var trackingArea: NSTrackingArea?; private var currentButtons: MotionButton = []
  init(layer hostedLayer: CALayer) {
    super.init(frame: .zero)
    wantsLayer = true
    layer = hostedLayer
    registerForDraggedTypes([.fileURL])
  }
  required init?(coder: NSCoder) { fatalError() }
  override var acceptsFirstResponder: Bool { true }; override func becomeFirstResponder() -> Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }
  override func updateTrackingAreas() { super.updateTrackingAreas(); if let e = trackingArea { removeTrackingArea(e) }; let a = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self, userInfo: nil); addTrackingArea(a); trackingArea = a }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    window?.makeFirstResponder(self)
    if let monitor = shortcutMonitor { NSEvent.removeMonitor(monitor); shortcutMonitor = nil }
    guard window != nil else { return }
    // A local monitor sees ⌘ combinations before the Mac menus can claim them.
    shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, self.sendsShortcutToPhone(event), let keyboard = self.uhidKeyboard,
            keyboard.handleKeyDown(with: event) else { return event }
      // A ⌘ combination isn't "⌘ pressed alone", so ⌘'s release must not end mouse capture.
      self.pendingCaptureKey = nil
      return nil
    }
  }

  deinit {
    if let shortcutMonitor { NSEvent.removeMonitor(shortcutMonitor) }
  }

  private var shortcutMonitor: Any?
  /// ⌘Q, ⌘W, ⌘H, ⌘M, ⌘, (Settings), ⌘. (the ⋯ panel), ⌘R (refresh the display), ⌘` (next window).
  private static let macShortcutKeys: Set<Int> = [
    kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_H, kVK_ANSI_M, kVK_ANSI_Comma, kVK_ANSI_Period, kVK_ANSI_R, kVK_ANSI_Grave,
  ]

  /// ⌘ combinations go to the phone (as Ctrl, see UHIDKeyboardManager) while this view has
  /// focus, except the ones that run the Mac window.
  private func sendsShortcutToPhone(_ e: NSEvent) -> Bool {
    e.modifierFlags.contains(.command) && e.window === window && window?.firstResponder === self
      && !Self.macShortcutKeys.contains(Int(e.keyCode))
  }

  // A drag ends exactly where the mouse is released; Android derives any fling from the
  // real moves that preceded it.
  override func mouseDown(with e: NSEvent) { lastClickPoint = convert(e.locationInWindow, from: nil); if routeToUHID(buttonDown: e) { return }; if wakeIfAsleep?() == true { leftClickWokeDevice = true; return }; currentButtons.insert(.primary); sendTouch(.down, event: e) }
  override func mouseDragged(with e: NSEvent) { if routeToUHID(motion: e) { return }; if leftClickWokeDevice { return }; sendTouch(.move, event: e) }
  override func mouseUp(with e: NSEvent) {
    if routeToUHID(buttonUp: e) { return }
    if leftClickWokeDevice { leftClickWokeDevice = false; return }
    // Clear `.primary` BEFORE sending ACTION_UP: scrcpy/Android expects `buttons`
    // to reflect post-release state (0) while `actionButton` names the released button.
    currentButtons.remove(.primary)
    sendTouch(.up, event: e)
  }
  override func mouseMoved(with e: NSEvent) { if routeToUHID(motion: e) { return }; sendTouch(.hoverMove, event: e) }
  override func rightMouseDown(with e: NSEvent) { if routeToUHID(buttonDown: e) { return }; if wakeIfAsleep?() == true { rightClickWokeDevice = true; return }; controlSink?(.backOrScreenOn(action: .down)) }
  override func rightMouseUp(with e: NSEvent) { if routeToUHID(buttonUp: e) { return }; if rightClickWokeDevice { rightClickWokeDevice = false; return }; controlSink?(.backOrScreenOn(action: .up)) }
  override func rightMouseDragged(with e: NSEvent) { if routeToUHID(motion: e) { return }; super.rightMouseDragged(with: e) }
  override func otherMouseDown(with e: NSEvent) { if routeToUHID(buttonDown: e) { return }; super.otherMouseDown(with: e) }
  override func otherMouseUp(with e: NSEvent) { if routeToUHID(buttonUp: e) { return }; super.otherMouseUp(with: e) }
  override func otherMouseDragged(with e: NSEvent) { if routeToUHID(motion: e) { return }; super.otherMouseDragged(with: e) }

  // MARK: Trackpad pinch-to-zoom (two-finger multi-touch via scrcpy PointersState)

  private var pinchActive = false
  private var pinchCenter: (x: Double, y: Double) = (0, 0)
  private var pinchHalfSpan: Double = 0
  private static let pinchPointer1: UInt64 = 20
  private static let pinchPointer2: UInt64 = 21

  override func magnify(with event: NSEvent) {
    guard uhidMouse == nil, deviceDimensions.width > 0, deviceDimensions.height > 0 else {
      super.magnify(with: event)
      return
    }
    let w = Double(deviceDimensions.width)
    let h = Double(deviceDimensions.height)
    let maxHalfSpan = min(w, h) * 0.45

    func sendPinchFinger(_ action: TouchAction, pointerId: UInt64, dx: Double, dy: Double) {
      let fx = max(0, min(Int32(w) - 1, Int32((pinchCenter.x + dx).rounded())))
      let fy = max(0, min(Int32(h) - 1, Int32((pinchCenter.y + dy).rounded())))
      controlSink?(.touch(
        action: action,
        x: fx,
        y: fy,
        screenWidth: UInt16(deviceDimensions.width),
        screenHeight: UInt16(deviceDimensions.height),
        pressure: action == .up ? 0 : 1,
        pointerId: pointerId,
        actionButton: [],
        buttons: []
      ))
    }

    switch event.phase {
    case .began:
      guard let pt = devicePoint(for: event) else { return }
      pinchActive = true
      pinchCenter = (Double(pt.0), Double(pt.1))
      pinchHalfSpan = max(40.0, min(w, h) * 0.16)
      let dx = pinchHalfSpan * 0.707
      let dy = pinchHalfSpan * 0.707
      sendPinchFinger(.down, pointerId: Self.pinchPointer1, dx: -dx, dy: -dy)
      sendPinchFinger(.down, pointerId: Self.pinchPointer2, dx: dx, dy: dy)
    case .changed:
      guard pinchActive else { return }
      pinchHalfSpan = max(16.0, min(maxHalfSpan, pinchHalfSpan * (1.0 + Double(event.magnification))))
      let dx = pinchHalfSpan * 0.707
      let dy = pinchHalfSpan * 0.707
      sendPinchFinger(.move, pointerId: Self.pinchPointer1, dx: -dx, dy: -dy)
      sendPinchFinger(.move, pointerId: Self.pinchPointer2, dx: dx, dy: dy)
    case .ended, .cancelled:
      guard pinchActive else { return }
      let dx = pinchHalfSpan * 0.707
      let dy = pinchHalfSpan * 0.707
      sendPinchFinger(.up, pointerId: Self.pinchPointer2, dx: dx, dy: dy)
      sendPinchFinger(.up, pointerId: Self.pinchPointer1, dx: -dx, dy: -dy)
      pinchActive = false
    default:
      break
    }
  }

  // MARK: Drag & Drop files / APKs onto mirrored screen

  private func draggedFileURLs(from sender: NSDraggingInfo) -> [URL] {
    let urls = sender.draggingPasteboard.readObjects(
      forClasses: [NSURL.self],
      options: [.urlReadingFileURLsOnly: true]
    ) as? [URL] ?? []
    return urls.filter { url in
      var isDir: ObjCBool = false
      return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
    }
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard onDropFiles != nil, !draggedFileURLs(from: sender).isEmpty else { return [] }
    onDragHoverChanged?(true)
    return .copy
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard onDropFiles != nil, !draggedFileURLs(from: sender).isEmpty else { return [] }
    return .copy
  }

  override func draggingExited(_ sender: NSDraggingInfo?) {
    onDragHoverChanged?(false)
  }

  override func draggingEnded(_ sender: NSDraggingInfo) {
    onDragHoverChanged?(false)
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    onDragHoverChanged?(false)
    let urls = draggedFileURLs(from: sender)
    guard let handler = onDropFiles, !urls.isEmpty else { return false }
    handler(urls)
    return true
  }

  // MARK: UHID mouse + pointer capture (modeled on upstream scrcpy mouse_capture.c)

  /// Releases the captured pointer, e.g. when the window stops being key.
  func releaseMouseCapture() { setMouseCaptured(false) }

  /// Returns true when the event belongs to the UHID path (forwarded or consumed).
  /// While not captured, a press is swallowed and its release captures the pointer.
  private func routeToUHID(buttonDown e: NSEvent) -> Bool {
    guard let mouse = uhidMouse else { return false }
    pendingCaptureKey = nil
    if !isMouseCaptured { captureOnRelease = true; return true }
    if let b = UHIDMouseManager.button(forButtonNumber: e.buttonNumber) { mouse.press(b) }
    return true
  }

  private func routeToUHID(buttonUp e: NSEvent) -> Bool {
    guard let mouse = uhidMouse else { return false }
    if !isMouseCaptured {
      if captureOnRelease { setMouseCaptured(true) }
      return true
    }
    if let b = UHIDMouseManager.button(forButtonNumber: e.buttonNumber) { mouse.release(b) }
    return true
  }

  private func routeToUHID(motion e: NSEvent) -> Bool {
    guard let mouse = uhidMouse else { return false }
    if isMouseCaptured { mouse.move(dx: e.deltaX, dy: e.deltaY) }
    return true
  }

  private func routeToUHID(scroll e: NSEvent) -> Bool {
    guard let mouse = uhidMouse else { return false }
    if isMouseCaptured { mouse.scroll(with: e) }
    return true
  }

  /// Left ⌘ / left ⌥, as upstream's default shortcut mods (left Alt, left Super).
  /// Returns true when the event was a capture key and must not reach the device.
  private func handleCaptureKey(_ e: NSEvent) -> Bool {
    guard uhidMouse != nil, isMouseCaptured else { return false }
    let deviceMask: UInt
    switch Int(e.keyCode) {
    case kVK_Command: deviceMask = 0x08  // NX_DEVICELCMDKEYMASK
    case kVK_Option: deviceMask = 0x20   // NX_DEVICELALTKEYMASK
    default: pendingCaptureKey = nil; return false
    }
    let isDown = e.modifierFlags.rawValue & deviceMask != 0
    if isDown {
      pendingCaptureKey = pendingCaptureKey == nil ? e.keyCode : nil
    } else {
      let pending = pendingCaptureKey
      pendingCaptureKey = nil
      if pending == e.keyCode { setMouseCaptured(false) }
    }
    return true
  }

  private func setMouseCaptured(_ on: Bool) {
    pendingCaptureKey = nil
    captureOnRelease = false
    guard on != isMouseCaptured else { return }
    isMouseCaptured = on
    if on {
      NSCursor.hide()
      CGAssociateMouseAndMouseCursorPosition(0)
    } else {
      uhidMouse?.releaseAllButtons()
      CGAssociateMouseAndMouseCursorPosition(1)
      NSCursor.unhide()
    }
    onMouseCaptureChanged?(on)
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if newWindow == nil { setMouseCaptured(false) }
    super.viewWillMove(toWindow: newWindow)
  }

  override func performKeyEquivalent(with e: NSEvent) -> Bool {
    pendingCaptureKey = nil
    return super.performKeyEquivalent(with: e)
  }

  private var scrollOrigin: (Int32, Int32)?
  private var hScrollPrimed = false
  private var hScrollPrimeX: Int32 = 0
  private var hScrollPrimeY: Int32 = 0
  private var hScrollPrimeTotal: Int32 = 0
  private var hScrollActive = false
  private var hScrollStartX: Int32 = 0
  private var hScrollLastX: Int32 = 0
  private var hScrollAnchorY: Int32 = 0
  private var hScrollTotal: Int32 = 0
  private var hScrollLatchedDirection: Int32 = 0
  private var hScrollEndWorkItem: DispatchWorkItem?
  private var hScrollReleaseWorkItems: [DispatchWorkItem] = []
  override func scrollWheel(with event: NSEvent) {
    if routeToUHID(scroll: event) { return }
    guard let (x, y) = devicePoint(for: event) else { return }
    let hasH = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
    if hasH {
      let width = Int32(deviceDimensions.width)
      let scaled = Int32(event.scrollingDeltaX * Double(deviceDimensions.width) / max(1, bounds.width) * 4.0)
      let deltaSign: Int32 = scaled > 0 ? 1 : (scaled < 0 ? -1 : 0)
      let activationThreshold = max(6, Int32(Double(width) * 0.008))
      if !hScrollActive {
        if !event.momentumPhase.isEmpty { resetHorizontalScrollState(); return }
        if !hScrollPrimed {
          hScrollPrimed = true
          hScrollPrimeX = x
          hScrollPrimeY = y
          hScrollPrimeTotal = 0
          hScrollLatchedDirection = 0
        }
        hScrollPrimeTotal += scaled
        let latchDistance = max(6, Int32(Double(width) * 0.01))
        if hScrollLatchedDirection == 0 && abs(hScrollPrimeTotal) >= latchDistance { hScrollLatchedDirection = hScrollPrimeTotal > 0 ? 1 : -1 }
        if event.phase == .ended || event.phase == .cancelled {
          resetHorizontalScrollState()
          return
        }
        if abs(hScrollPrimeTotal) < activationThreshold {
          scheduleHorizontalScrollEnd()
          return
        }
        let primeTotal = hScrollPrimeTotal
        beginHorizontalScroll(atX: hScrollPrimeX, y: hScrollPrimeY)
        hScrollLatchedDirection = primeTotal > 0 ? 1 : -1
        hScrollLastX = max(0, min(width - 1, hScrollStartX + primeTotal))
        hScrollTotal = hScrollLastX - hScrollStartX
        sendTouchAt(.move, x: hScrollLastX, y: hScrollAnchorY)
        scheduleHorizontalScrollEnd()
        return
      }
      cancelHorizontalReleaseWorkItems()
      hScrollEndWorkItem?.cancel()
      if !event.momentumPhase.isEmpty { scheduleHorizontalScrollEnd(); return }
      let latchDistance = max(6, Int32(Double(width) * 0.01))
      if hScrollLatchedDirection == 0 && abs(scaled) >= latchDistance { hScrollLatchedDirection = deltaSign }
      if hScrollLatchedDirection != 0 && deltaSign != 0 && deltaSign != hScrollLatchedDirection { scheduleHorizontalScrollEnd(); return }
      hScrollLastX = max(0, min(width - 1, hScrollLastX + scaled))
      hScrollTotal = hScrollLastX - hScrollStartX
      if hScrollLatchedDirection == 0 && abs(hScrollTotal) >= latchDistance { hScrollLatchedDirection = hScrollTotal > 0 ? 1 : -1 }
      sendTouchAt(.move, x: hScrollLastX, y: hScrollAnchorY)
      if event.phase == .ended || event.phase == .cancelled { finishHorizontalScroll() }
      else { scheduleHorizontalScrollEnd() }
      return
    }
    if event.phase == .began || (scrollOrigin == nil && event.momentumPhase == .began) { scrollOrigin = (x, y) }
    // 1.0 of vscroll is one Android scroll notch (about 64 dp). A wheel click is one notch;
    // a trackpad point is ~0.022 notch, which moves the mirrored content about as far as the
    // fingers move at the window sizes this app opens. Option halves the speed.
    var notches = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.022 : event.scrollingDeltaY
    if event.modifierFlags.contains(.option) { notches *= 0.5 }
    let o = scrollOrigin ?? (x, y)
    // scrcpy-server multiplies the ±1.0 on the wire by 16, so a message carries up to 16
    // notches; larger steps go out as several.
    while abs(notches) > 0.0001 {
      let step = max(-16, min(16, notches))
      controlSink?(.scroll(x: o.0, y: o.1, screenWidth: UInt16(deviceDimensions.width), screenHeight: UInt16(deviceDimensions.height), hscroll: 0, vscroll: step / 16, buttons: currentButtons))
      notches -= step
    }
    if event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended { scrollOrigin = nil }
  }

  private func beginHorizontalScroll(atX x: Int32, y: Int32) {
    cancelHorizontalReleaseWorkItems()
    hScrollEndWorkItem?.cancel()
    hScrollPrimed = false
    hScrollPrimeX = 0
    hScrollPrimeY = 0
    hScrollPrimeTotal = 0
    hScrollActive = true
    hScrollStartX = x
    hScrollLastX = x
    hScrollAnchorY = y
    hScrollTotal = 0
    hScrollLatchedDirection = 0
    sendTouchAt(.down, x: x, y: y)
  }

  private func scheduleHorizontalScrollEnd() {
    hScrollEndWorkItem?.cancel()
    let workItem = DispatchWorkItem { [weak self] in
      guard let self else { return }
      if self.hScrollActive { self.finishHorizontalScroll() }
      else { self.resetHorizontalScrollState() }
    }
    hScrollEndWorkItem = workItem
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.025, execute: workItem)
  }

  private func cancelHorizontalReleaseWorkItems() {
    hScrollReleaseWorkItems.forEach { $0.cancel() }
    hScrollReleaseWorkItems.removeAll()
  }

  private func resetHorizontalScrollState() {
    hScrollPrimed = false
    hScrollPrimeX = 0
    hScrollPrimeY = 0
    hScrollPrimeTotal = 0
    hScrollActive = false
    hScrollStartX = 0
    hScrollLastX = 0
    hScrollAnchorY = 0
    hScrollTotal = 0
    hScrollLatchedDirection = 0
  }

  private func finishHorizontalScroll() {
    guard hScrollActive else { return }
    hScrollEndWorkItem?.cancel(); hScrollEndWorkItem = nil
    cancelHorizontalReleaseWorkItems()
    let width = Int32(deviceDimensions.width)
    if width > 0 {
      let commitThreshold = Int32(Double(width) * 0.18)
      var finalX = hScrollLastX
      if abs(hScrollTotal) >= commitThreshold {
        let settleDistance = Int32(Double(width) * 0.24)
        let direction: Int32 = hScrollLatchedDirection != 0 ? hScrollLatchedDirection : (hScrollTotal > 0 ? 1 : -1)
        let targetX = max(0, min(width - 1, hScrollLastX + direction * settleDistance))
        let steps = 6
        if targetX != hScrollLastX {
          let startX = hScrollLastX
          for i in 1...steps {
            let workItem = DispatchWorkItem { [weak self] in
              guard let self else { return }
              let t = Double(i) / Double(steps)
              let eased = 1 - pow(1 - t, 3)
              let fx = startX + Int32(Double(targetX - startX) * eased)
              let clampedX = max(0, min(width - 1, fx))
              self.sendTouchAt(.move, x: clampedX, y: self.hScrollAnchorY)
              if i == steps {
                self.sendTouchAt(.up, x: clampedX, y: self.hScrollAnchorY)
                self.cancelHorizontalReleaseWorkItems()
                self.resetHorizontalScrollState()
              }
            }
            hScrollReleaseWorkItems.append(workItem)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.008 * Double(i), execute: workItem)
          }
          return
        }
      }
      sendTouchAt(.up, x: finalX, y: hScrollAnchorY)
    }
    resetHorizontalScrollState()
  }

  private func sendTouch(_ action: TouchAction, event: NSEvent) { guard let (x, y) = devicePoint(for: event) else { return }; sendTouchAt(action, x: x, y: y) }
  private func sendTouchAt(_ action: TouchAction, x: Int32, y: Int32) {
    let actionBtn: MotionButton = (action == .down || action == .up) ? .primary : []
    let btns: MotionButton = (action == .hoverMove) ? [] : currentButtons
    controlSink?(.touch(
      action: action,
      x: x,
      y: y,
      screenWidth: UInt16(deviceDimensions.width),
      screenHeight: UInt16(deviceDimensions.height),
      pressure: action == .up || action == .hoverMove ? 0 : 1,
      actionButton: actionBtn,
      buttons: btns
    ))
  }
  private func devicePoint(for event: NSEvent) -> (Int32, Int32)? {
    guard deviceDimensions.width > 0, deviceDimensions.height > 0 else { return nil }
    let p = convert(event.locationInWindow, from: nil); let vw = bounds.width; let vh = bounds.height; guard vw > 0, vh > 0 else { return nil }
    return (max(0, min(Int32(deviceDimensions.width) - 1, Int32((p.x / vw) * deviceDimensions.width))), max(0, min(Int32(deviceDimensions.height) - 1, Int32(((vh - p.y) / vh) * deviceDimensions.height))))
  }

  /// A Mac input method (Pinyin, Kana, Hangul…) is selected rather than a plain layout like ABC.
  private var isInputMethodActive: Bool {
    guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
          let p = TISGetInputSourceProperty(src, kTISPropertyInputSourceType) else { return false }
    return (Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String) != (kTISTypeKeyboardLayout as String)
  }

  /// With a Mac input method selected, it composes the text (with its own candidate list) for
  /// printable keys, and every key while a composition is open; Ctrl/Option combinations and
  /// other keys outside a composition still go straight to the phone.
  private func routesToMacInputMethod(_ e: NSEvent) -> Bool {
    guard isInputMethodActive, !e.modifierFlags.contains(.control), !e.modifierFlags.contains(.option) else { return false }
    if hasMarkedText() { return true }
    guard let c = e.charactersIgnoringModifiers?.unicodeScalars.first else { return false }
    return c.value >= 0x20 && c.value != 0x7F && !(0xF700...0xF8FF).contains(c.value)
  }

  private var keysInMacInputMethod: Set<UInt16> = []
  private var lastClickPoint: NSPoint?

  override func keyDown(with e: NSEvent) {
    pendingCaptureKey = nil
    if wakeIfAsleep?() == true { return }
    if routesToMacInputMethod(e) {
      keysInMacInputMethod.insert(e.keyCode)
      interpretKeyEvents([e])
      return
    }
    if uhidKeyboard?.handleKeyDown(with: e) == true { return }
    if let kc = MirrorKeyMap.androidKeycode(for: e) {
      if let m = markedText, m.length > 0 { let t = m.string; markedText = nil; isComposingIME = false; if let u = uhidKeyboard { for ch in t { if let hk = HIDKeyboard.hidKeycode(ascii: ch) { u.sendKey(hk) } } } else { controlSink?(.setClipboard(text: t, paste: true)) } }
      else { controlSink?(.keycode(kc, action: .down, metaState: MirrorKeyMap.metaState(for: e))) }; return
    }
    let hm = isComposingIME; inputContext?.handleEvent(e)
    if !isComposingIME, !hm, let ch = e.characters, !ch.isEmpty, !ch.allSatisfy({ $0.isASCII }) { controlSink?(.setClipboard(text: ch, paste: true)) }
  }
  override func keyUp(with e: NSEvent) { if keysInMacInputMethod.remove(e.keyCode) != nil { return }; if uhidKeyboard?.handleKeyUp(with: e) == true { return }; if let kc = MirrorKeyMap.androidKeycode(for: e) { controlSink?(.keycode(kc, action: .up, metaState: MirrorKeyMap.metaState(for: e))) } }
  override func flagsChanged(with e: NSEvent) { if handleCaptureKey(e) { return }; uhidKeyboard?.handleFlagsChanged(with: e) }
  override func doCommand(by sel: Selector) {
    func commit() { guard let m = markedText, m.length > 0 else { return }; let t = m.string; markedText = nil; isComposingIME = false; if t.allSatisfy({ $0.isASCII }) { if let u = uhidKeyboard { for ch in t { if let hk = HIDKeyboard.hidKeycode(ascii: ch) { u.sendKey(hk) } } } else { controlSink?(.setClipboard(text: t, paste: true)) } } else { controlSink?(.setClipboard(text: t, paste: true)) } }
    if sel == #selector(insertTab(_:)) { commit(); if let u = uhidKeyboard { u.sendKey(0x2B) } else { controlSink?(.setClipboard(text: "\t", paste: true)) } }
    else if sel == #selector(insertNewline(_:)) { commit(); if let u = uhidKeyboard { u.sendKey(0x28) } else { controlSink?(.setClipboard(text: "\n", paste: true)) } }
    else if sel == #selector(deleteBackward(_:)) { if let l = markedText?.length, l > 0 { markedText?.deleteCharacters(in: NSRange(location: l-1, length: 1)); if markedText?.length == 0 { markedText = nil; isComposingIME = false } } else { if let u = uhidKeyboard { u.sendKey(0x2A) } } }
    else if sel == #selector(cancelOperation(_:)) { unmarkText() }
    else if sel == #selector(insertText(_:replacementRange:)) || sel == Selector("paste:") {}
    else { super.doCommand(by: sel) }
  }
}
