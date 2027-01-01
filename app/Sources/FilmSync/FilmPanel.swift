import AppKit

extension NSPanel {
  /// Keeps the panel above other apps. Tested on macOS 27: over a full-screen app, only a
  /// non-activating panel that joins all spaces stays visible. An ordinary window never does,
  /// whatever its level. Clicking such a panel gives it the keyboard but leaves Bitwig active.
  func keepOnTop(_ on: Bool, otherwise behavior: NSWindow.CollectionBehavior) {
    if on { styleMask.insert(.nonactivatingPanel) } else { styleMask.remove(.nonactivatingPanel) }
    level = on ? .floating : .normal
    collectionBehavior = on ? [.canJoinAllSpaces, .fullScreenAuxiliary] : behavior
  }
}

/// The film window: a panel that behaves like an ordinary window until it is pinned.
final class FilmPanel: NSPanel {
  var pinned = false { didSet { applyPin() } }

  init(contentRect: NSRect) {
    super.init(contentRect: contentRect,
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    applyPin()
  }

  /// Also called when full screen ends, since the style must not change during it.
  func applyPin() {
    if !styleMask.contains(.fullScreen) { keepOnTop(pinned, otherwise: [.fullScreenPrimary]) }
  }

  override var canBecomeMain: Bool { true }

  /// Escape would close a panel. Here it only leaves full screen.
  override func cancelOperation(_ sender: Any?) {
    if styleMask.contains(.fullScreen) { toggleFullScreen(sender) }
  }

  /// A pinned panel cannot fill the screen itself, so it is unpinned until it comes back.
  override func toggleFullScreen(_ sender: Any?) {
    if !styleMask.contains(.fullScreen) {
      keepOnTop(false, otherwise: [.fullScreenPrimary])
      NSApp.activate()
    }
    super.toggleFullScreen(sender)
  }
}
