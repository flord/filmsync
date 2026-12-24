import Foundation

public struct FrameRate: Equatable {
  public let numerator: Int
  public let denominator: Int
  public let dropFrame: Bool

  public init(_ numerator: Int, _ denominator: Int = 1, dropFrame: Bool = false) {
    self.numerator = numerator
    self.denominator = denominator
    self.dropFrame = dropFrame
  }

  public var fps: Double { Double(numerator) / Double(denominator) }
  public var frameDuration: Double { Double(denominator) / Double(numerator) }
  /// Frames counted per timecode second, for example 24 for 23.976.
  public var nominal: Int { Int(fps.rounded()) }

  public static let known: [(name: String, rate: FrameRate)] = [
    ("23.976", FrameRate(24000, 1001)), ("24", FrameRate(24)), ("25", FrameRate(25)),
    ("29.97 DF", FrameRate(30000, 1001, dropFrame: true)),
    ("29.97 NDF", FrameRate(30000, 1001)), ("30", FrameRate(30)),
    ("47.952", FrameRate(48000, 1001)), ("48", FrameRate(48)), ("50", FrameRate(50)),
    ("59.94 DF", FrameRate(60000, 1001, dropFrame: true)),
    ("59.94 NDF", FrameRate(60000, 1001)), ("60", FrameRate(60)),
  ]

  public static func named(_ name: String) -> FrameRate? {
    known.first { $0.name == name }?.rate
  }

  /// Closest standard rate to the one measured from a file.
  public static func detect(_ fps: Double) -> FrameRate {
    known.map(\.rate).min { abs($0.fps - fps) < abs($1.fps - fps) }!
  }

  /// Index of the frame on screen at `seconds`. The small margin absorbs rounding, so a position
  /// meant to be exactly on a frame boundary never shows the frame before it.
  public func frame(at seconds: Double) -> Int {
    Int((seconds * fps + 0.001).rounded(.down))
  }

  public func seconds(ofFrame frame: Int) -> Double {
    Double(frame) * Double(denominator) / Double(numerator)
  }
}

public enum Timecode {
  public static func string(frame: Int, rate: FrameRate) -> String {
    let nominal = rate.nominal
    var f = abs(frame)
    if rate.dropFrame {
      let drop = nominal / 15
      let perMinute = nominal * 60 - drop
      let perTen = perMinute * 10 + drop
      let (tens, rest) = f.quotientAndRemainder(dividingBy: perTen)
      f += drop * 9 * tens
      if rest >= nominal * 60 { f += drop * ((rest - drop) / perMinute) }
    }
    let s = f / nominal
    let sign = frame < 0 ? "-" : ""
    let sep = rate.dropFrame ? ";" : ":"
    return sign + String(format: "%02d:%02d:%02d%@%02d",
      s / 3600, s / 60 % 60, s % 60, sep, f % nominal)
  }

  /// Accepts HH:MM:SS:FF with `:` or `;`. Returns nil for anything that is not a real timecode.
  public static func parse(_ text: String, rate: FrameRate) -> Int? {
    let parts = text.trimmingCharacters(in: .whitespaces)
      .split(whereSeparator: { ":;.".contains($0) }, omittingEmpty: false).map { Int($0) }
    guard parts.count == 4, !parts.contains(nil) else { return nil }
    let (h, m, s, f) = (parts[0]!, parts[1]!, parts[2]!, parts[3]!)
    let nominal = rate.nominal
    guard h >= 0, (0..<60).contains(m), (0..<60).contains(s), (0..<nominal).contains(f) else {
      return nil
    }
    var frames = ((h * 60 + m) * 60 + s) * nominal + f
    if rate.dropFrame {
      let drop = nominal / 15
      if s == 0, f < drop, m % 10 != 0 { return nil }
      let minutes = h * 60 + m
      frames -= drop * (minutes - minutes / 10)
    }
    return frames
  }
}

private extension Collection {
  func split(whereSeparator f: (Element) -> Bool, omittingEmpty: Bool) -> [SubSequence] {
    split(maxSplits: .max, omittingEmptySubsequences: omittingEmpty, whereSeparator: f)
  }
}

/// Bars and beats as Bitwig shows them. Assumes one time signature for the whole project.
public func barsAndBeats(_ quarters: Double, numerator: Int, denominator: Int) -> String {
  let beats = quarters * Double(max(1, denominator)) / 4 + 1e-6
  let whole = Int(beats.rounded(.down))
  let n = max(1, numerator)
  let sixteenth = Int((beats - Double(whole)) * 4)
  return "\(whole / n + 1).\(whole % n + 1).\(sixteenth + 1)"
}
