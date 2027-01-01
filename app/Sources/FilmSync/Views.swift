import AVFoundation
import SwiftUI
import SyncCore
import UniformTypeIdentifiers

final class PlayerView: NSView {
  let playerLayer = AVPlayerLayer()
  init(player: AVPlayer) {
    super.init(frame: .zero)
    wantsLayer = true
    layer = CALayer()
    layer?.backgroundColor = .black
    playerLayer.player = player
    playerLayer.videoGravity = .resizeAspect
    playerLayer.actions = ["bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
    layer?.addSublayer(playerLayer)
    SyncLog.layer = playerLayer
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  override func layout() { super.layout(); playerLayer.frame = bounds }
}

struct PlayerSurface: NSViewRepresentable {
  let player: AVPlayer
  let visible: Bool
  func makeNSView(context: Context) -> PlayerView { PlayerView(player: player) }
  func updateNSView(_ view: PlayerView, context: Context) { view.playerLayer.isHidden = !visible }
}

// Plain observable objects instead of @State: in current SDKs @State is a macro whose plugin ships
// only with full Xcode, and this app builds with the command line tools.
@MainActor final class DropTarget: ObservableObject { @Published var active = false }
@MainActor final class SettingsDraft: ObservableObject {
  @Published var start = ""
  @Published var timecode = ""
}

struct ContentView: View {
  @ObservedObject var engine: Engine
  @AppStorage("showTimecode") private var showTimecode = true
  @AppStorage("showBars") private var showBars = true
  @StateObject private var drop = DropTarget()
  let openFilm: () -> Void
  let openSettings: () -> Void
  let togglePin: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      ZStack(alignment: .topLeading) {
        PlayerSurface(player: engine.player, visible: engine.onScreen && engine.filmURL != nil)
        if engine.filmURL == nil { emptyState }
        if engine.filmURL != nil && (showTimecode || showBars) {
          TimelineView(.animation(minimumInterval: 1 / 60, paused: !engine.playing)) { _ in
            overlay
          }.padding(14)
        }
        if let notice = engine.notice {
          Text(notice)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.black.opacity(0.7), in: Capsule()).foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(14)
            .task(id: notice) {
              try? await Task.sleep(for: .seconds(4))
              if engine.notice == notice { engine.notice = nil }
            }
        }
        if drop.active { Rectangle().strokeBorder(Color.accentColor, lineWidth: 4) }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .onDrop(of: [.fileURL], isTargeted: $drop.active) { providers in
        _ = providers.first?.loadObject(ofClass: URL.self) { url, _ in
          if let url { Task { @MainActor in engine.open(url) } }
        }
        return true
      }
      ControlStrip(engine: engine, openSettings: openSettings, togglePin: togglePin)
    }
    .background(.black)
    .preferredColorScheme(.dark)
  }

  private var emptyState: some View {
    VStack(spacing: 14) {
      Image(systemName: "film").font(.system(size: 44, weight: .light)).foregroundStyle(.secondary)
      Text(engine.opening.map { "Opening \($0)…" } ?? engine.problem ?? "Drop a film here")
        .font(.title3).multilineTextAlignment(.center)
      if engine.opening == nil {
        Button("Open Film…", action: openFilm)
      } else {
        Text("If macOS asks whether FilmSync may open files in this folder, click Allow.")
          .font(.callout).foregroundStyle(.secondary)
      }
      if !engine.connected {
        Text("Waiting for Bitwig. In Bitwig: Settings → Controllers → Add controller → FilmSync.")
          .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
      }
    }
    .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var overlay: some View {
    let film = engine.displayedFilm
    let frame = engine.startFrame + engine.rate.frame(at: film)
    return VStack(alignment: .leading, spacing: 2) {
      if showTimecode {
        Text(Timecode.string(frame: frame, rate: engine.rate))
          .font(.system(size: 26, weight: .medium, design: .monospaced))
      }
      if showBars {
        Text(barsAndBeats(engine.beats, numerator: engine.state?.tsNum ?? 4,
          denominator: engine.state?.tsDen ?? 4))
          .font(.system(size: 15, design: .monospaced)).foregroundStyle(.white.opacity(0.75))
      }
    }
    .foregroundStyle(.white).padding(.horizontal, 11).padding(.vertical, 7)
    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 7))
    .accessibilityElement(children: .combine)
  }
}

struct ControlStrip: View {
  @ObservedObject var engine: Engine
  @AppStorage("floating") private var pinned = false
  let openSettings: () -> Void
  let togglePin: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      Button { engine.togglePlay() } label: {
        Image(systemName: engine.playing ? "stop.fill" : "play.fill").frame(width: 18)
      }
      .help("Play or stop Bitwig (Space)").accessibilityLabel(engine.playing ? "Stop" : "Play")
      .disabled(!engine.connected)
      ScrubBar(engine: engine).disabled(engine.filmURL == nil)
      Button { engine.dropMarker() } label: { Image(systemName: "mappin.and.ellipse") }
        .help("Add a Bitwig cue marker here (M)").accessibilityLabel("Add marker")
        .disabled(!engine.connected)
      Button(action: togglePin) {
        Image(systemName: pinned ? "pin.fill" : "pin").frame(width: 14)
          .foregroundStyle(pinned ? Color.accentColor : Color.secondary)
      }
      .help(pinned ? "Stop keeping FilmSync on top (⌘T)" : "Keep FilmSync on top (⌘T)")
      .accessibilityLabel("Keep on top").accessibilityValue(pinned ? "On" : "Off")
      Button(action: openSettings) { Image(systemName: "slider.horizontal.3") }
        .help("Film settings (⌘,)").accessibilityLabel("Film settings")
      Circle().fill(engine.connected ? Color.green : Color.orange).frame(width: 8, height: 8)
        .help(engine.connected ? "Following \(engine.project)" : "Waiting for Bitwig")
        .accessibilityLabel(engine.connected ? "Connected to Bitwig" : "Waiting for Bitwig")
    }
    .buttonStyle(.borderless).padding(.horizontal, 14).frame(height: 38)
    .background(Color(white: 0.11))
  }
}

struct ScrubBar: View {
  @ObservedObject var engine: Engine
  @Environment(\.isEnabled) private var enabled

  var body: some View {
    GeometryReader { geo in
      TimelineView(.animation(minimumInterval: 1 / 30, paused: !engine.playing)) { _ in
        let film = engine.displayedFilm
        let x = engine.duration > 0 ? max(0, min(1, film / engine.duration)) * geo.size.width : 0
        ZStack(alignment: .leading) {
          Capsule().fill(Color(white: 0.28)).frame(height: 4)
          Capsule().fill(Color.accentColor).frame(width: x, height: 4)
          Circle().fill(.white).frame(width: 12, height: 12).offset(x: x - 6)
            .opacity(enabled ? 1 : 0)
        }
        .frame(maxHeight: .infinity)
      }
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0)
        .onChanged { seek($0.location.x, geo.size.width, false) }
        .onEnded { seek($0.location.x, geo.size.width, true) })
    }
    .accessibilityElement().accessibilityLabel("Film position")
    .accessibilityAdjustableAction { engine.step(frames: $0 == .increment ? 24 : -24) }
  }

  private func seek(_ x: CGFloat, _ width: CGFloat, _ finished: Bool) {
    guard engine.duration > 0, width > 0 else { return }
    engine.scrub(toFilm: max(0, min(1, x / width)) * engine.duration, finished: finished)
  }
}

struct SettingsView: View {
  @ObservedObject var engine: Engine
  @StateObject private var draft = SettingsDraft()

  var body: some View {
    Form {
      Section("This Bitwig project") {
        HStack {
          TextField("Film starts at (project seconds)", text: $draft.start).onSubmit(commitStart)
          Button("Use playhead") { engine.startFilmAtPlayhead() }.disabled(!engine.connected)
        }
        TextField("Timecode at film start", text: $draft.timecode).onSubmit(commitTimecode)
        if Timecode.parse(draft.timecode, rate: engine.rate) == nil {
          Text("Use HH:MM:SS:FF, for example 01:00:00:00.").font(.caption).foregroundStyle(.orange)
        }
        Picker("Frame rate", selection: Binding(
          get: { FrameRate.named(engine.settings.fps) == nil ? "" : engine.settings.fps },
          set: { engine.update(fps: $0) })) {
          Text("From file").tag("")
          ForEach(FrameRate.known, id: \.name) { Text($0.name).tag($0.name) }
        }
      }
      Section("This Mac") {
        LabeledContent("Video delay") {
          HStack {
            Slider(value: $engine.delayMs, in: -200...400)
            TextField("", value: $engine.delayMs, format: .number.precision(.fractionLength(0)))
              .frame(width: 52).multilineTextAlignment(.trailing).labelsHidden()
            Text("ms").foregroundStyle(.secondary)
          }
        }
        Text("Raise this if the picture is ahead of the sound.").font(.caption)
          .foregroundStyle(.secondary)
        LabeledContent("Film volume") { Slider(value: $engine.volume, in: 0...1) }
      }
    }
    .formStyle(.grouped).frame(width: 470).fixedSize(horizontal: false, vertical: true)
    .onAppear(perform: reload)
    .onChange(of: engine.settings) { reload() }
  }

  private func reload() { (draft.start, draft.timecode) = (engine.settings.start, engine.settings.tcStart) }
  private func commitStart() {
    if Double(draft.start.replacingOccurrences(of: ",", with: ".")) != nil { engine.update(start: draft.start) }
    else { reload() }
  }
  private func commitTimecode() {
    if Timecode.parse(draft.timecode, rate: engine.rate) != nil { engine.update(tcStart: draft.timecode) }
  }
}
