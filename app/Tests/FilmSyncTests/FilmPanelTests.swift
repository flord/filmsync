import AppKit
import Testing
@testable import FilmSync

/// The settings that keep the film above a full-screen app, and what a panel would otherwise break.
@MainActor struct FilmPanelTests {
  private func panel() -> FilmPanel {
    _ = NSApplication.shared
    return FilmPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300))
  }

  @Test func startsAsAnOrdinaryWindow() {
    let p = panel()
    #expect(p.level == .normal && p.collectionBehavior == [.fullScreenPrimary])
    #expect(!p.styleMask.contains(.nonactivatingPanel))
    #expect(!p.hidesOnDeactivate, "it must stay visible while Bitwig is active")
    #expect(p.canBecomeKey && p.canBecomeMain)
  }

  @Test func pinningIsReversible() {
    let p = panel()
    let frame = p.frame
    for _ in 0..<2 {
      p.pinned = true
      #expect(p.level == .floating && p.styleMask.contains(.nonactivatingPanel))
      #expect(p.collectionBehavior == [.canJoinAllSpaces, .fullScreenAuxiliary])
      #expect(p.canBecomeKey && !p.hidesOnDeactivate)
      p.pinned = false
      #expect(p.level == .normal && !p.styleMask.contains(.nonactivatingPanel))
      #expect(p.collectionBehavior == [.fullScreenPrimary])
      #expect(p.frame == frame)
    }
  }

  @Test func escapeDoesNotCloseTheFilm() {
    let p = panel()
    p.orderBack(nil)
    p.cancelOperation(nil)
    #expect(p.isVisible)
    p.orderOut(nil)
  }
}
