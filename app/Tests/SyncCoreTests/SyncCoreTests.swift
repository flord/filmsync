import Foundation
import Testing
@testable import SyncCore

/// Repeatable pseudo-random numbers, so a failure can be reproduced.
struct LCG: RandomNumberGenerator {
  var s: UInt64
  mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s }
}

/// Reports every ~20 ms, each delivered up to `jitter` seconds late.
func run(_ m: inout ClockModel, from t0: Double, seconds: Double, offset: Double, jitter: Double,
         _ g: inout LCG, _ each: (Double, ClockModel.Event, ClockModel) -> Void = { _, _, _ in }) {
  var t = t0
  while t < t0 + seconds {
    let late = Double.random(in: 0...jitter, using: &g)
    let e = m.ingest(time: t + late, position: t + offset, playing: true)
    each(t + late, e, m)
    t += 0.02
  }
}

@Suite struct ClockModelTests {
  @Test func jitterAveragesOut() {
    var m = ClockModel(); var g = LCG(s: 1)
    var errors: [Double] = []
    run(&m, from: 100, seconds: 30, offset: -97, jitter: 0.012, &g) { t, _, now in
      if t > 100.5 { errors.append(now.position(at: t) - (t - 97)) }
    }
    // Mean lateness (6 ms) is a constant the latency setting removes; the spread must be small.
    let mean = errors.reduce(0, +) / Double(errors.count)
    #expect(abs(mean + 0.006) < 0.002)
    #expect(errors.allSatisfy { abs($0 - mean) < 0.004 })
  }

  @Test func oneLateMessageIsNotAJump() {
    var m = ClockModel(); var g = LCG(s: 2)
    run(&m, from: 0, seconds: 1, offset: 5, jitter: 0.005, &g)
    let before = m.offset!
    #expect(m.ingest(time: 1.3, position: 1.0 + 5, playing: true) == .none)
    #expect(m.offset == before)
    run(&m, from: 1.32, seconds: 1, offset: 5, jitter: 0.005, &g) { _, e, _ in #expect(e == .none) }
  }

  @Test(arguments: [-8.0, -0.1, 0.1, 12.0]) func jumpsAndLoopsRelock(by delta: Double) {
    var m = ClockModel(); var g = LCG(s: 3)
    run(&m, from: 0, seconds: 2, offset: 10, jitter: 0.008, &g)
    var relocked: Double?
    run(&m, from: 2, seconds: 1, offset: 10 + delta, jitter: 0.008, &g) { t, e, _ in
      if e == .jumped { relocked = relocked ?? t }
    }
    #expect(relocked != nil && relocked! < 2.05)
    #expect(abs(m.position(at: 3) - (13 + delta)) < 0.01)
  }

  @Test func startStopAndMove() {
    var m = ClockModel()
    #expect(m.ingest(time: 1, position: 4, playing: false) == .moved)
    #expect(m.ingest(time: 2, position: 4, playing: false) == .none)
    #expect(m.position(at: 99) == 4)
    #expect(m.ingest(time: 3, position: 4, playing: true) == .started)
    #expect(m.position(at: 3.5) == 4.5)
    #expect(m.ingest(time: 5, position: 6, playing: false) == .stopped)
    #expect(m.position(at: 99) == 6)
  }

  @Test func clockOffsetPrefersFastestRoundTrip() {
    var c = ClockOffset()
    #expect(c.remoteMinusLocal == 0)
    c.pong(sent: 0, remote: 1000.09, received: 0.1)
    c.pong(sent: 1, remote: 1001.001, received: 1.002)
    #expect(abs(c.remoteMinusLocal - 1000) < 0.001)
    var same = ClockOffset()
    same.pong(sent: 5, remote: 5.0011, received: 5.002)
    #expect(same.remoteMinusLocal == 0)
  }

  @Test func earlyReportsAfterAStartAreForgotten() {
    var m = ClockModel(); var g = LCG(s: 4)
    #expect(m.ingest(time: 0, position: 6.041, playing: true) == .started)
    #expect(m.ingest(time: 0.024, position: 6.041, playing: true) == .none)
    var settled = 0
    run(&m, from: 0.05, seconds: 0.2, offset: 6, jitter: 0.004, &g) { _, e, _ in
      if e == .settled { settled += 1 }
    }
    #expect(settled == 1)
    #expect(abs(m.position(at: 0.25) - 6.25) < 0.005)
  }

  @Test func driftNeedsRepeatedEvidence() {
    let f = 1.0 / 24
    var d = DriftMonitor()
    for e in [0.03, 0.03, 0.001, 0.03, 0.03] { #expect(d.check(error: e, frame: f) == .none) }
    #expect(d.check(error: 0.03, frame: f) == .step)
    #expect(d.check(error: -0.4, frame: f) == .none)
    #expect(d.check(error: -0.4, frame: f) == .none)
    #expect(d.check(error: -0.4, frame: f) == .reseek)
    for _ in 0..<50 { #expect(d.check(error: 0.012, frame: f) == .none) }
  }
}

@Suite struct TimecodeTests {
  @Test func dropFrameKnownValues() {
    let r = FrameRate(30000, 1001, dropFrame: true)
    #expect(Timecode.string(frame: 1799, rate: r) == "00:00:59;29")
    #expect(Timecode.string(frame: 1800, rate: r) == "00:01:00;02")
    #expect(Timecode.string(frame: 17981, rate: r) == "00:09:59;29")
    #expect(Timecode.string(frame: 17982, rate: r) == "00:10:00;00")
    #expect(Timecode.string(frame: 107892, rate: r) == "01:00:00;00")
    #expect(Timecode.parse("00:01:00;00", rate: r) == nil)
    let r60 = FrameRate(60000, 1001, dropFrame: true)
    #expect(Timecode.string(frame: 3600, rate: r60) == "00:01:00;04")
  }

  @Test(arguments: FrameRate.known.map(\.name)) func roundTripsAtEveryRate(_ name: String) {
    let r = FrameRate.named(name)!
    // Every frame of the first 11 minutes, then a stride through 3 hours.
    let dense = Array(0..<(r.nominal * 660))
    let sparse = Array(stride(from: 0, to: r.nominal * 10800, by: 997))
    var bad = 0
    for f in dense + sparse {
      if Timecode.parse(Timecode.string(frame: f, rate: r), rate: r) != f { bad += 1 }
      if r.frame(at: r.seconds(ofFrame: f)) != f { bad += 1 }
      if r.frame(at: r.seconds(ofFrame: f) + r.frameDuration * 0.99) != f { bad += 1 }
    }
    #expect(bad == 0)
  }

  @Test func detectAndReject() {
    #expect(FrameRate.detect(23.98).numerator == 24000)
    #expect(FrameRate.detect(25.0) == FrameRate(25))
    #expect(FrameRate.detect(29.97).denominator == 1001)
    for bad in ["", "1:2:3", "00:60:00:00", "00:00:00:24", "aa:00:00:00", "00::00:00"] {
      #expect(Timecode.parse(bad, rate: FrameRate(24)) == nil)
    }
    #expect(Timecode.string(frame: -24, rate: FrameRate(24)) == "-00:00:01:00")
  }

  @Test func musicalPosition() {
    #expect(barsAndBeats(0, numerator: 4, denominator: 4) == "1.1.1")
    #expect(barsAndBeats(5.5, numerator: 4, denominator: 4) == "2.2.3")
    #expect(barsAndBeats(3, numerator: 6, denominator: 8) == "2.1.1")
  }
}

@Suite struct MessageTests {
  @Test func decodesAndSplits() throws {
    var b = LineBuffer()
    #expect(b.append(Data(#"{"type":"pos","t":5,"sec":1.5,"beats":2,"st"#.utf8)).isEmpty)
    let lines = b.append(Data((#"artSec":0,"startBeats":0,"playing":true,"tempo":60}"# + "\n\n{\"type\":\"hello\"}\n").utf8))
    #expect(lines.count == 2)
    guard case .position(let p) = try BridgeMessage.decode(lines[0]) else { Issue.record("type"); return }
    #expect(p.sec == 1.5 && p.playing && p.t == 5)
    #expect(try BridgeMessage.decode(lines[1]) == .hello)
    #expect(throws: (any Error).self) { try BridgeMessage.decode(Data("nope".utf8)) }
  }
}
