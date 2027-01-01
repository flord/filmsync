import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate,
  NSMenuItemValidation {
  private let engine = Engine()
  private var window: FilmPanel!
  private var settingsWindow: NSPanel?
  private var exporting = false
  private var pendingFilm: URL?

  func applicationDidFinishLaunching(_ note: Notification) {
    buildMenu()
    window = FilmPanel(contentRect: NSRect(x: 0, y: 0, width: 960, height: 578))
    window.title = "FilmSync"
    window.delegate = self
    window.contentView = NSHostingView(rootView: ContentView(engine: engine,
      openFilm: { [weak self] in self?.openFilm(nil) },
      openSettings: { [weak self] in self?.showSettings(nil) },
      togglePin: { [weak self] in self?.toggleFloating(nil) }))
    window.contentMinSize = NSSize(width: 420, height: 280)
    window.center()
    window.setFrameAutosaveName("Film")
    applyFloating()
    window.makeKeyAndOrderFront(nil)
    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      MainActor.assumeIsolated { self?.handleKey(event) ?? false } ? nil : event
    }
    engine.start()
    if let pendingFilm { engine.open(pendingFilm) }
    NSApp.activate()
  }

  // macOS does not count panels as windows here, so closing the film window quits by itself.
  func windowWillClose(_ note: Notification) { NSApp.terminate(nil) }
  func windowDidExitFullScreen(_ note: Notification) { window.applyPin() }
  func windowDidFailToEnterFullScreen(_ window: NSWindow) { self.window.applyPin() }

  func application(_ app: NSApplication, open urls: [URL]) {
    guard let url = urls.first else { return }
    if window == nil { pendingFilm = url } else { engine.open(url) }
  }

  /// Plain-key shortcuts for the film window. Text fields keep their keys.
  private func handleKey(_ e: NSEvent) -> Bool {
    guard e.window === window, !(window.firstResponder is NSText),
      e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
    let shift = e.modifierFlags.contains(.shift)
    switch e.specialKey {
    case .leftArrow?: engine.step(frames: shift ? -engine.rate.nominal : -1); return true
    case .rightArrow?: engine.step(frames: shift ? engine.rate.nominal : 1); return true
    default: break
    }
    switch e.charactersIgnoringModifiers?.lowercased() {
    case " ": if !e.isARepeat { engine.togglePlay() }; return true
    case "m": if !e.isARepeat { engine.dropMarker() }; return true
    default: return false
    }
  }

  // MARK: Commands

  @objc func openFilm(_ sender: Any?) {
    NSApp.activate()  // clicking a pinned window does not, and the file panel needs the keyboard
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie]
    panel.beginSheetModal(for: window) { [weak self] r in
      if r == .OK, let url = panel.url { self?.engine.open(url) }
    }
  }

  @objc func exportAudio(_ sender: Any?) {
    guard let film = engine.filmURL else { return }
    NSApp.activate()
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.wav]
    panel.directoryURL = film.deletingLastPathComponent()
    panel.nameFieldStringValue = film.deletingPathExtension().lastPathComponent + " audio.wav"
    panel.beginSheetModal(for: window) { [weak self] r in
      guard r == .OK, let url = panel.url, let self else { return }
      self.exporting = true
      self.engine.notice = "Exporting audio…"
      Task {
        do {
          try await AudioExport.run(from: film, to: url)
          self.engine.notice = nil
          self.exported(url)
        } catch {
          self.engine.notice = "Export failed: \(error.localizedDescription)"
        }
        self.exporting = false
      }
    }
  }

  private func exported(_ url: URL) {
    let alert = NSAlert()
    alert.messageText = "Audio exported"
    alert.informativeText = "Drag it onto a Bitwig track at the point where the film starts. "
      + "Then set the clip's stretch mode to Raw, so tempo changes don't stretch the dialogue."
    alert.addButton(withTitle: "Show in Finder")
    alert.addButton(withTitle: "OK")
    alert.beginSheetModal(for: window) {
      if $0 == .alertFirstButtonReturn { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
  }

  @objc func showSettings(_ sender: Any?) {
    if settingsWindow == nil {
      let w = NSPanel(contentViewController: NSHostingController(
        rootView: SettingsView(engine: engine)))
      w.styleMask = [.titled, .closable, .utilityWindow]
      w.title = "Film Settings"
      w.isReleasedWhenClosed = false
      settingsWindow = w
    }
    applyFloating()
    if settingsWindow?.isVisible != true { settingsWindow?.center() }
    settingsWindow?.makeKeyAndOrderFront(nil)
  }

  @objc func toggleFloating(_ sender: Any?) {
    let d = UserDefaults.standard
    d.set(!d.bool(forKey: "floating"), forKey: "floating")
    applyFloating()
  }
  private func applyFloating() {
    let on = UserDefaults.standard.bool(forKey: "floating")
    window.pinned = on
    settingsWindow?.hidesOnDeactivate = !on
    settingsWindow?.keepOnTop(on, otherwise: [])
  }

  @objc func toggleTimecode(_ sender: Any?) { flip("showTimecode") }
  @objc func toggleBars(_ sender: Any?) { flip("showBars") }
  private func flip(_ key: String) { UserDefaults.standard.set(!isOn(key), forKey: key) }
  private func isOn(_ key: String) -> Bool {
    UserDefaults.standard.object(forKey: key) as? Bool ?? true
  }

  @objc func actualSize(_ sender: Any?) { resize(1) }
  @objc func halfSize(_ sender: Any?) { resize(0.5) }
  private func resize(_ scale: CGFloat) {
    let pixels = window.backingScaleFactor
    let film = engine.filmSize
    window.setContentSize(NSSize(width: film.width / pixels * scale,
      height: film.height / pixels * scale + 38))
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
    case #selector(exportAudio): return engine.filmURL != nil && !exporting
    case #selector(actualSize), #selector(halfSize): return engine.filmURL != nil
    case #selector(toggleFloating):
      item.state = UserDefaults.standard.bool(forKey: "floating") ? .on : .off
    case #selector(toggleTimecode): item.state = isOn("showTimecode") ? .on : .off
    case #selector(toggleBars): item.state = isOn("showBars") ? .on : .off
    default: break
    }
    return true
  }

  private func buildMenu() {
    let main = NSMenu()
    func menu(_ title: String, _ items: [NSMenuItem]) {
      let holder = NSMenuItem()
      holder.submenu = NSMenu(title: title)
      items.forEach { holder.submenu!.addItem($0) }
      main.addItem(holder)
    }
    func item(_ title: String, _ action: Selector?, _ key: String = "",
              _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
      let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
      i.keyEquivalentModifierMask = mods
      return i
    }
    menu("FilmSync", [
      item("About FilmSync", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
      .separator(), item("Film Settings…", #selector(showSettings), ","),
      .separator(), item("Hide FilmSync", #selector(NSApplication.hide(_:)), "h"),
      item("Quit FilmSync", #selector(NSApplication.terminate(_:)), "q"),
    ])
    menu("File", [
      item("Open Film…", #selector(openFilm), "o"),
      item("Export Audio for Bitwig…", #selector(exportAudio), "e"),
      .separator(), item("Close", #selector(NSWindow.performClose(_:)), "w"),
    ])
    menu("Edit", [
      item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
      item("Paste", #selector(NSText.paste(_:)), "v"),
      item("Select All", #selector(NSText.selectAll(_:)), "a"),
    ])
    menu("View", [
      item("Timecode", #selector(toggleTimecode), "1"),
      item("Bars and Beats", #selector(toggleBars), "2"),
      .separator(), item("Half Size", #selector(halfSize), "9"),
      item("Actual Size", #selector(actualSize), "0"),
      .separator(), item("Keep on Top", #selector(toggleFloating), "t"),
      item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
    ])
    NSApp.mainMenu = main
  }
}

// FilmSync --export-audio film.mp4 out.wav
let arguments = CommandLine.arguments
if arguments.count == 4, arguments[1] == "--export-audio" {
  do {
    try await AudioExport.run(from: URL(fileURLWithPath: arguments[2]),
      to: URL(fileURLWithPath: arguments[3]))
    exit(0)
  } catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
  }
}

MainActor.assumeIsolated {
  let delegate = AppDelegate()
  let app = NSApplication.shared
  app.delegate = delegate
  app.setActivationPolicy(.regular)
  withExtendedLifetime(delegate) { app.run() }
}
