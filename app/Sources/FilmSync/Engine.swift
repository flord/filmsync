import AVFoundation
import AppKit
import SyncCore

func hostNow() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

private func cm(_ seconds: Double) -> CMTime {
  CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
}

/// Follows Bitwig: owns the player, the clock model and the film settings.
@MainActor final class Engine: ObservableObject {
  let player = AVPlayer()

  @Published private(set) var connected = false
  @Published private(set) var playing = false
  @Published private(set) var project = ""
  @Published private(set) var filmURL: URL?
  @Published private(set) var problem: String?
  /// Name of a film that is being opened. macOS may hold this up to ask about folder access.
  @Published private(set) var opening: String?
  @Published var notice: String?
  @Published private(set) var duration = 0.0
  @Published private(set) var rate = FrameRate(24)
  @Published private(set) var fileRate = FrameRate(24)
  @Published private(set) var filmSize = CGSize(width: 16, height: 9)
  @Published private(set) var settings = BridgeMessage.Film(
    video: "", start: "0", tcStart: "00:00:00:00", fps: "")
  /// False before the film starts and after it ends, when the picture is black.
  @Published private(set) var onScreen = true
  /// Changes whenever the resting position does, so views redraw while stopped.
  @Published private(set) var restingPosition = 0.0

  @Published var delayMs = UserDefaults.standard.double(forKey: "delayMs") {
    didSet { UserDefaults.standard.set(delayMs, forKey: "delayMs"); resync() }
  }
  @Published var volume = UserDefaults.standard.object(forKey: "volume") as? Double ?? 1 {
    didSet { UserDefaults.standard.set(volume, forKey: "volume"); player.volume = Float(volume) }
  }

  private let bridge = BridgeClient(
    port: ProcessInfo.processInfo.environment["FILMSYNC_PORT"].flatMap(UInt16.init) ?? 47800)
  private var clock = ClockModel()
  private var clockOffset = ClockOffset()
  private var last: BridgeMessage.Position?
  private(set) var state: BridgeMessage.State?
  private var loadID = 0

  private var seeking = false
  private var startGeneration = 0
  private var settleUntil = 0.0
  private var drift = DriftMonitor()
  private var seekCost = 0.12

  private var scrubbing = false
  /// Set after a scrub until Bitwig arrives there. Reports from the old place are ignored.
  private var arriving: (at: Double, deadline: Double)?
  private var lastScrubSent = 0.0
  private var log: SyncLog?

  var filmStart: Double { Double(settings.start.replacingOccurrences(of: ",", with: ".")) ?? 0 }
  var startFrame: Int { Timecode.parse(settings.tcStart, rate: rate) ?? 0 }

  func start() {
    player.automaticallyWaitsToMinimizeStalling = false
    player.actionAtItemEnd = .pause
    player.volume = Float(volume)
    player.preventsDisplaySleepDuringVideoPlayback = true
    log = SyncLog.fromEnvironment()
    log?.trace(self)
    bridge.onConnected = { [weak self] up in
      guard let self else { return }
      self.connected = up
      if up {
        for i in 0..<8 {
          DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.05) {
            MainActor.assumeIsolated { self.ping() }
          }
        }
      } else {
        self.arriving = nil
        self.halt()
      }
    }
    bridge.onMessage = { [weak self] in self?.handle($0) }
    bridge.start()
    let tick = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    RunLoop.main.add(tick, forMode: .common)
  }

  // MARK: Position

  /// Bitwig's position in project seconds, now or at a given host time.
  func projectPosition(at time: Double = hostNow()) -> Double { clock.position(at: time) }

  func filmTime(at time: Double = hostNow()) -> Double {
    projectPosition(at: time) - filmStart - (clock.playing ? delayMs / 1000 : 0)
  }

  /// The film time to show on the bar, the timecode and the markers.
  var displayedFilm: Double { playing ? filmTime() : restingPosition - filmStart }

  var beats: Double {
    // Beats only label the overlay, so the latest report is close enough.
    guard let last else { return 0 }
    guard last.playing else { return restingFromStart ? last.startBeats : last.beats }
    let age = max(0, hostNow() + clockOffset.remoteMinusLocal - Double(last.t) / 1e9)
    return last.beats + min(age, 0.1) * (last.tempo ?? 0) / 60
  }

  private func ping() { bridge.send("ping", ["t0": hostNow()]) }

  private func handle(_ message: BridgeMessage) {
    switch message {
    case .position(let p): report(p)
    case .state(let s):
      state = s
      project = s.project ?? ""
      objectWillChange.send()
    case .film(let f): apply(f)
    case .pong(let p):
      clockOffset.pong(sent: p.t0, remote: Double(p.t) / 1e9, received: hostNow())
    case .error(let text): notice = "Bitwig: \(text)"
    case .marked(let name): notice = "Marker \(name) added in Bitwig"
    case .hello, .other: break
    }
  }

  private var restingFromStart = false

  private func report(_ p: BridgeMessage.Position) {
    if !p.playing, let last {
      // While stopped, follow whichever of the playhead and the play-start marker moved.
      if p.startSec != last.startSec { restingFromStart = true }
      if p.sec != last.sec { restingFromStart = false }
    }
    last = p
    if scrubbing { return }
    let time = Double(p.t) / 1e9 - clockOffset.remoteMinusLocal
    let position = !p.playing && restingFromStart ? p.startSec : p.sec
    if let target = arriving {
      let ahead = position - target.at
      let arrived = p.playing ? (-0.01...1).contains(ahead) : abs(ahead) < 0.001
      guard arrived || hostNow() > target.deadline else { return }
      arriving = nil
    }
    let event = clock.ingest(time: time, position: position, playing: p.playing)
    if playing != p.playing { playing = p.playing }
    switch event {
    case .none: break
    case .started, .jumped: play()
    case .settled: settle()
    case .stopped: halt()
    case .moved: rest()
    }
  }

  // MARK: Following while playing

  private func play() {
    startGeneration += 1
    drift.reset()
    guard player.currentItem != nil else { return }
    let generation = startGeneration
    let current = player.currentTime().seconds
    let soon = hostNow() + 0.02
    let wanted = filmTime(at: soon)
    guard inFilm(wanted) else { player.pause(); show(false); return }
    show(true)

    // Already showing this spot, as when starting from a stop: no seek needed.
    if !seeking, abs(wanted - current) < 0.15 {
      launch(at: soon)
      return
    }
    // Aim ahead by what a seek costs, so the picture lands on a moving target.
    let began = hostNow()
    let landing = began + min(0.5, seekCost * 1.25)
    seeking = true
    settleUntil = landing + 1
    player.seek(to: cm(filmTime(at: landing)), toleranceBefore: .zero, toleranceAfter: .zero) {
      [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.seeking = false
        guard generation == self.startGeneration, self.clock.playing else {
          if !self.clock.playing { self.rest() }
          return
        }
        let cost = hostNow() - began
        self.seekCost = max(0.03, min(0.4, self.seekCost * 0.6 + cost * 0.4))
        self.launch(at: max(landing, hostNow() + 0.01))
      }
    }
  }

  /// The clock is trustworthy now. Fix the small error the first reports caused, without waiting.
  private func settle() {
    guard !seeking, onScreen, player.rate != 0 else { return }
    let error = player.currentTime().seconds - filmTime()
    if abs(error) > rate.frameDuration / 3 { log?.corrected(by: error); launch(at: hostNow() + 0.01) }
  }

  private func launch(at host: Double) {
    player.setRate(1, time: cm(filmTime(at: host)), atHostTime: cm(host))
    settleUntil = host + 0.12
  }

  private func tick() {
    if Int(hostNow() * 20) % 40 == 0 { ping() }
    if let target = arriving, hostNow() > target.deadline, let last {
      // Bitwig went somewhere else, for example because it was clicked meanwhile. Follow it.
      arriving = nil
      report(last)
    }
    guard clock.playing, player.currentItem != nil, !scrubbing else { return }
    let now = hostNow()
    let target = filmTime(at: now)
    guard inFilm(target) else {
      if onScreen { player.pause(); show(false) }
      return
    }
    if !onScreen || (player.rate == 0 && !seeking && now > settleUntil) { play(); return }
    guard !seeking, now > settleUntil else { return }
    let error = player.currentTime().seconds - filmTime()
    log?.record(error: error, target: target, engine: self)
    switch drift.check(error: error, frame: rate.frameDuration) {
    case .none: break
    case .step: log?.corrected(by: error); launch(at: hostNow() + 0.01)
    case .reseek: play()
    }
  }

  // MARK: Resting while stopped

  private func halt() {
    startGeneration += 1
    drift.reset()
    player.pause()
    playing = false
    rest()
  }

  /// Shows the exact frame for the resting position, always chasing the newest one.
  private func rest() {
    guard !clock.playing || scrubbing else { return }
    let position = scrubbing ? scrubPosition : clock.stoppedPosition
    if restingPosition != position { restingPosition = position }
    guard player.currentItem != nil else { return }
    let film = position - filmStart
    show(inFilm(film))
    guard onScreen, !seeking else { return }
    let frame = rate.frame(at: film)
    seeking = true
    // Aim for the middle of the frame, so rounding can never pick its neighbour.
    player.seek(to: cm(rate.seconds(ofFrame: frame) + rate.frameDuration / 2),
      toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.seeking = false
        if self.clock.playing && !self.scrubbing { self.play(); return }
        let now = self.scrubbing ? self.scrubPosition : self.clock.stoppedPosition
        if self.rate.frame(at: now - self.filmStart) != frame { self.rest() } else {
          self.log?.rested(expected: frame, engine: self)
        }
      }
    }
  }

  private func resync() { if clock.playing { play() } else { rest() } }

  private func inFilm(_ t: Double) -> Bool { t >= -0.001 && t < max(duration, 0.001) }
  private func show(_ visible: Bool) { if onScreen != visible { onScreen = visible } }

  // MARK: Moving Bitwig from here

  private var scrubPosition = 0.0
  private var resumeAfterScrub = false

  /// `film` is in film seconds. The picture moves at once; Bitwig follows. Scrubbing during playback
  /// pauses Bitwig and carries on from the new place afterwards, unless `resume` is false.
  func scrub(toFilm film: Double, finished: Bool, resume: Bool = true) {
    let frame = rate.frame(at: max(0, min(film, duration - rate.frameDuration)))
    scrubPosition = max(0, filmStart + rate.seconds(ofFrame: max(0, frame)))
    let now = hostNow()
    if !scrubbing {
      scrubbing = true
      // Clicking again before Bitwig has resumed must not lose that it was playing.
      resumeAfterScrub = resume && (playing || (arriving != nil && resumeAfterScrub))
      arriving = nil
      player.pause()
      startGeneration += 1
      // The seek pauses Bitwig, so count as paused at once: the bar, timecode and picture then all
      // follow the mouse instead of the clock.
      if playing { playing = false }
    }
    _ = clock.ingest(time: now, position: scrubPosition, playing: false)
    if finished || now - lastScrubSent > 0.04 {
      lastScrubSent = now
      bridge.send("seek", ["sec": scrubPosition, "play": finished && resumeAfterScrub])
    }
    rest()
    if finished {
      scrubbing = false
      arriving = (scrubPosition, now + 0.8)
    }
  }

  func step(frames: Int) {
    let film = displayedFilm
    scrub(toFilm: rate.seconds(ofFrame: rate.frame(at: film) + frames), finished: true, resume: false)
  }

  func togglePlay() {
    if !playing, state?.engine == false {
      notice = "Bitwig's audio engine is off for this project. Turn it on to play."
      return
    }
    bridge.send(playing ? "stop" : "play")
  }

  func dropMarker() {
    guard connected else { notice = "Not connected to Bitwig"; return }
    // The start of the frame on screen now, not wherever Bitwig is when the message arrives.
    let film = displayedFilm
    let frame = rate.frame(at: film)
    let timecode = Timecode.string(frame: startFrame + frame, rate: rate)
    let position = filmURL == nil ? (playing ? projectPosition() : restingPosition)
      : filmStart + rate.seconds(ofFrame: frame)
    bridge.send("marker", ["sec": max(0, position), "name": timecode])
  }

  // MARK: Film

  /// Opens a film and saves it with the Bitwig project.
  func open(_ url: URL) {
    settings.video = url.path
    bridge.send("film", ["video": url.path])
    load(url)
  }

  func update(start: String? = nil, tcStart: String? = nil, fps: String? = nil) {
    if let start { settings.start = start }
    if let tcStart { settings.tcStart = tcStart }
    if let fps { settings.fps = fps }
    chooseRate()
    bridge.send("film", ["start": settings.start, "tcStart": settings.tcStart, "fps": settings.fps])
    resync()
  }

  func startFilmAtPlayhead() {
    update(start: String(format: "%.6f", playing ? projectPosition() : restingPosition))
  }

  private func apply(_ film: BridgeMessage.Film) {
    guard film != settings || filmURL == nil else { return }
    let changedFile = film.video != settings.video || filmURL == nil
    settings = film
    chooseRate()
    if film.video.isEmpty {
      loadID += 1
      player.replaceCurrentItem(with: nil)
      (filmURL, problem, opening, duration) = (nil, nil, nil, 0)
    } else if changedFile {
      load(URL(fileURLWithPath: film.video))
    } else {
      resync()
    }
  }

  private func chooseRate() { rate = FrameRate.named(settings.fps) ?? fileRate }

  private func load(_ url: URL) {
    loadID += 1
    let id = loadID
    (problem, opening) = (nil, nil)
    guard FileManager.default.fileExists(atPath: url.path) else {
      player.replaceCurrentItem(with: nil)
      filmURL = nil
      problem = "Can't find \(url.lastPathComponent).\nOpen it again to update this project."
      return
    }
    opening = url.lastPathComponent
    Task {
      let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
      do {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
          throw NSError(domain: "FilmSync", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "it has no video track"])
        }
        let (fps, size, transform, range) = try await track.load(
          .nominalFrameRate, .naturalSize, .preferredTransform, .timeRange)
        guard id == loadID else { return }
        fileRate = FrameRate.detect(Double(fps))
        chooseRate()
        duration = range.end.seconds
        let oriented = size.applying(transform)
        filmSize = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .varispeed
        seeking = false
        player.replaceCurrentItem(with: item)
        (filmURL, opening) = (url, nil)
        resync()
      } catch {
        guard id == loadID else { return }
        player.replaceCurrentItem(with: nil)
        (filmURL, opening) = (nil, nil)
        problem = "Can't play \(url.lastPathComponent): \(error.localizedDescription)"
      }
    }
  }
}
