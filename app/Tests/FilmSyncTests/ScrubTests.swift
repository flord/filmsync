import Foundation
import Network
import SyncCore
import Testing
@testable import FilmSync

/// Behaves like the extension in real Bitwig: a stop takes a moment, a seek closes in on its target
/// over several reports, and the first reports after a start run ahead.
@MainActor final class StandInBitwig {
  static let port: UInt16 = 47855
  private let listener: NWListener
  private var connection: NWConnection?
  private var buffer = LineBuffer()
  private var playing = false, position = 0.0, anchor = 0.0
  private var target: Double?, queued: Double?, playAfter = false
  private(set) var commands: [String] = []

  init(film: String) throws {
    listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: Self.port)!)
    listener.newConnectionHandler = { [weak self] c in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.connection = c
        c.start(queue: .main)
        self.send(["type": "film", "video": film, "start": "2", "tcStart": "00:00:00:00", "fps": ""])
        self.report()
        self.receive(c)
      }
    }
    listener.start(queue: .main)
    tick()
  }

  func close() { connection?.cancel(); listener.cancel() }

  var now: Double { playing ? position + hostNow() - anchor : position }

  func play() { anchor = hostNow(); playing = true; report() }
  func stop() { position = now; playing = false; report() }

  private func tick() {
    after(0.024) { [self] in if playing { report() }; tick() }
  }

  private func after(_ s: Double, _ work: @escaping @MainActor () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated(work) }
  }

  private func report() {
    let early = playing ? max(0, 0.04 - (hostNow() - anchor)) : 0
    send(["type": "pos", "t": Int(hostNow() * 1e9), "sec": now + early, "beats": now, "startSec": position,
      "startBeats": position, "playing": playing, "tempo": 60.0])
  }

  private func send(_ m: [String: Any]) {
    var d = try! JSONSerialization.data(withJSONObject: m)
    d.append(0x0A)
    connection?.send(content: d, completion: .contentProcessed { _ in })
  }

  private func receive(_ c: NWConnection) {
    c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
      MainActor.assumeIsolated {
        guard let self, !done, error == nil else { return }
        for line in self.buffer.append(data ?? Data()) {
          self.handle(try! JSONSerialization.jsonObject(with: line) as! [String: Any])
        }
        self.receive(c)
      }
    }
  }

  private func handle(_ m: [String: Any]) {
    let cmd = m["cmd"] as! String
    if cmd != "ping" { commands.append(cmd) }
    switch cmd {
    case "seek":
      if playing { after(0.03) { if self.playing { self.stop() } } }
      playAfter = m["play"] as? Bool ?? false
      let sec = m["sec"] as! Double
      if target != nil { queued = sec } else { solve(sec) }
    case "play": if !playing { play() }
    case "stop": if playing { stop() }
    default: break
    }
  }

  private func solve(_ sec: Double) {
    target = sec
    for (i, miss) in [0.3, -0.02, 0].enumerated() {
      after(0.035 * Double(i + 1)) { [self] in
        if playing { stop() }
        position = max(0, sec + miss)
        report()
        guard miss == 0 else { return }
        target = nil
        if let next = queued { queued = nil; solve(next) }
        else if playAfter { playAfter = false; after(0.03) { self.play() } }
      }
    }
  }
}

@MainActor @Suite(.serialized) struct ScrubTests {
  static let clip = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../../build/clip-24.mp4").standardizedFileURL

  /// An engine playing the test film from film second 5.
  private func playingEngine() async throws -> (Engine, StandInBitwig) {
    try #require(FileManager.default.fileExists(atPath: Self.clip.path), "run tools/make_clip.sh")
    setenv("FILMSYNC_PORT", String(StandInBitwig.port), 1)
    let bitwig = try StandInBitwig(film: Self.clip.path)
    let engine = Engine()
    engine.volume = 0
    engine.start()
    try await until(8) { engine.filmURL != nil }
    engine.scrub(toFilm: 5, finished: true)
    try await until(2) { abs(engine.displayedFilm - 5) < 0.001 }
    try await Task.sleep(for: .seconds(0.8))
    engine.togglePlay()
    try await until(2) { engine.playing && engine.displayedFilm > 5.5 }
    return (engine, bitwig)
  }

  private func until(_ seconds: Double, _ done: () -> Bool) async throws {
    let end = hostNow() + seconds
    while !done() {
      try #require(hostNow() < end, "timed out")
      try await Task.sleep(for: .milliseconds(5))
    }
  }

  /// Every value shown over a period.
  private func watch(_ engine: Engine, _ seconds: Double) async throws -> [Double] {
    var seen: [Double] = []
    let end = hostNow() + seconds
    while hostNow() < end {
      seen.append(engine.displayedFilm)
      try await Task.sleep(for: .milliseconds(8))
    }
    return seen
  }

  @Test func barFollowsTheMouseWhilePlaying() async throws {
    let (engine, bitwig) = try await playingEngine()
    defer { bitwig.close() }
    var worst = 0.0
    for step in 0...20 {
      let mouse = 20 + Double(step) * 0.5
      engine.scrub(toFilm: mouse, finished: false)
      for shown in try await watch(engine, 0.04) { worst = max(worst, abs(shown - mouse)) }
    }
    for shown in try await watch(engine, 0.6) { worst = max(worst, abs(shown - 30)) }  // held still
    #expect(worst < 0.05, "the bar strayed \(worst) s from the mouse")

    engine.scrub(toFilm: 30, finished: true)
    let after = try await watch(engine, 1.2)
    #expect(after.allSatisfy { $0 > 29.95 && $0 < 31.3 }, "went to \(after.min()!)...\(after.max()!)")
    #expect(engine.playing && after.last! > 30.5, "playback should carry on after letting go")
  }

  @Test func clickingTheBarWhilePlayingNeverFlashesBack() async throws {
    let (engine, bitwig) = try await playingEngine()
    defer { bitwig.close() }
    for spot in [40.0, 12.0] {
      engine.scrub(toFilm: spot, finished: false)
      engine.scrub(toFilm: spot, finished: true)
      let after = try await watch(engine, 1)
      #expect(after.allSatisfy { $0 > spot - 0.05 && $0 < spot + 1.1 }, "\(spot): went to \(after.min()!)...\(after.max()!)")
      #expect(engine.playing && after.last! > spot + 0.3)
    }
  }

  @Test func steppingWhilePlayingPauses() async throws {
    let (engine, bitwig) = try await playingEngine()
    defer { bitwig.close() }
    engine.step(frames: 1)
    let spot = engine.displayedFilm
    let after = try await watch(engine, 1)
    #expect(after.allSatisfy { abs($0 - spot) < 0.001 }, "went to \(after.min()!)...\(after.max()!)")
    #expect(!engine.playing, "the button should offer Play again")
    engine.togglePlay()
    try await until(1.5) { engine.playing && engine.displayedFilm > spot + 0.3 }
    #expect(bitwig.commands.last == "play")
  }

  @Test func stoppingRightAfterAScrubIsNoticed() async throws {
    let (engine, bitwig) = try await playingEngine()
    defer { bitwig.close() }
    engine.scrub(toFilm: 25, finished: true)
    try await until(2) { engine.playing && engine.displayedFilm > 25.05 }
    bitwig.stop()
    let where_ = bitwig.now - 2
    try await until(1) { !engine.playing && abs(engine.displayedFilm - where_) < 0.001 }
  }

  @Test func aSecondQuickClickStillResumes() async throws {
    let (engine, bitwig) = try await playingEngine()
    defer { bitwig.close() }
    for spot in [40.0, 12.0] {
      engine.scrub(toFilm: spot, finished: false)
      engine.scrub(toFilm: spot, finished: true)
      try await Task.sleep(for: .milliseconds(60))
    }
    try await until(1.5) { engine.playing && engine.displayedFilm > 12.3 }
    #expect(engine.displayedFilm < 14)
  }
}
