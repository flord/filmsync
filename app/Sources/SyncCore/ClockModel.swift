import Foundation

/// Turns jittery, timestamped playhead reports into a smooth estimate of Bitwig's position.
///
/// Playback always advances one second per second, whatever the tempo does, so while playing the
/// only unknown is the offset `position - hostTime`. Reports are noisy samples of that offset.
public struct ClockModel {
  public enum Event: Equatable { case none, started, settled, stopped, jumped, moved }

  /// A report this far from the prediction may be a seek or loop rather than a late message.
  public static let jumpThreshold = 0.060
  static let agreement = 0.030
  static let window = 48

  public private(set) var playing = false
  /// Where the playhead rests while stopped.
  public private(set) var stoppedPosition = 0.0
  public private(set) var offset: Double?
  private var samples: [Double] = []
  private var suspect: Double?
  private var warmup = 0
  /// Bitwig says it is playing slightly before the playhead moves, so its first reports after a
  /// start or jump run up to 50 ms ahead. They are used only until better ones arrive.
  static let warmupReports = 3

  public init() {}

  /// `time` is the host clock in seconds at which `position` was reported.
  public mutating func ingest(time: Double, position: Double, playing nowPlaying: Bool) -> Event {
    guard nowPlaying else {
      let wasPlaying = playing
      let moved = position != stoppedPosition
      playing = false
      offset = nil
      samples.removeAll(keepingCapacity: true)
      suspect = nil
      stoppedPosition = position
      return wasPlaying ? .stopped : (moved ? .moved : .none)
    }

    let sample = position - time
    guard playing, let current = offset else {
      playing = true
      restart(with: [sample])
      return .started
    }

    if abs(sample - current) > Self.jumpThreshold {
      // One late message looks like a jump. Two that agree with each other are one.
      if let s = suspect, abs(sample - s) < Self.agreement {
        restart(with: [s, sample])
        return .jumped
      }
      suspect = sample
      return .none
    }

    suspect = nil
    if warmup > 0 {
      warmup -= 1
      samples = [sample]
      offset = sample
      return warmup == 0 ? .settled : .none
    }
    samples.append(sample)
    if samples.count > Self.window { samples.removeFirst() }
    offset = Self.median(samples)
    return .none
  }

  public func position(at time: Double) -> Double {
    guard playing, let offset else { return stoppedPosition }
    return time + offset
  }

  private mutating func restart(with initial: [Double]) {
    samples = initial
    offset = Self.median(initial)
    suspect = nil
    warmup = Self.warmupReports
  }

  static func median(_ values: [Double]) -> Double {
    let s = values.sorted()
    let n = s.count
    return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
  }
}

/// Estimates the difference between the sender's clock and ours from ping round trips.
/// On one Mac both read the same clock; this keeps the protocol usable where they do not.
public struct ClockOffset {
  private var best: (roundTrip: Double, offset: Double)?
  public init() {}

  public mutating func pong(sent: Double, remote: Double, received: Double) {
    let trip = received - sent
    guard trip >= 0 else { return }
    if best == nil || trip < best!.roundTrip { best = (trip, remote - (sent + received) / 2) }
  }

  /// Offsets below the measurement's own uncertainty are treated as the same clock.
  public var remoteMinusLocal: Double {
    guard let best, abs(best.offset) > max(0.005, best.roundTrip) else { return 0 }
    return best.offset
  }
}

/// Decides when the running player must be put back in step with Bitwig.
///
/// Corrections are single steps. Changing the playback rate instead looks smoother on paper, but
/// every rate change stalls AVPlayer by tens of milliseconds, which then needs correcting again.
public struct DriftMonitor {
  public enum Action: Equatable { case none, step, reseek }
  /// Consecutive bad readings needed, so one noisy reading never causes a skipped frame.
  static let patience = 3
  private var strikes = 0
  public init() {}

  public mutating func check(error: Double, frame: Double) -> Action {
    guard abs(error) > max(0.008, frame / 3) else { strikes = 0; return .none }
    strikes += 1
    guard strikes >= Self.patience else { return .none }
    strikes = 0
    return abs(error) < 0.15 ? .step : .reseek
  }

  public mutating func reset() { strikes = 0 }
}
