package com.filmsync;

import com.bitwig.extension.controller.ControllerExtension;
import com.bitwig.extension.controller.api.Application;
import com.bitwig.extension.controller.api.ControllerHost;
import com.bitwig.extension.controller.api.CueMarker;
import com.bitwig.extension.controller.api.CueMarkerBank;
import com.bitwig.extension.controller.api.DocumentState;
import com.bitwig.extension.controller.api.SettableStringValue;
import com.bitwig.extension.controller.api.TimeSignatureValue;
import com.bitwig.extension.controller.api.Transport;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/**
 * Publishes Bitwig's playhead in seconds, stamped with the host clock, and applies commands from
 * the player. All Bitwig API access happens on the controller thread.
 */
public class FilmSyncExtension extends ControllerExtension {
  static final int PORT = 47800;
  private static final int MAX_MARKERS = 128;
  private static final int RECENT = 400; // about 10 s of playback

  private Transport transport;
  private Application application;
  private CueMarkerBank markers;
  private SettableStringValue videoPath, filmStart, timecodeStart, frameRate;
  private BridgeServer server;
  private final SeekSolver solver = new SeekSolver();
  private final ArrayDeque<double[]> recent = new ArrayDeque<>(); // {seconds, beats}
  private Double queuedSeek;
  private boolean playWhenStopped, playAfterSeek;
  private int seekToken;

  private boolean positionPending, statePending, filmPending;
  private long positionNanos;

  protected FilmSyncExtension(FilmSyncExtensionDefinition definition, ControllerHost host) {
    super(definition, host);
  }

  @Override
  public void init() {
    ControllerHost host = getHost();
    transport = host.createTransport();
    application = host.createApplication();

    transport.playPositionInSeconds().addValueObserver(v -> positionChanged());
    transport.playPosition().addValueObserver(v -> positionChanged());
    transport.playStartPositionInSeconds().addValueObserver(v -> positionChanged());
    transport.playStartPosition().addValueObserver(v -> positionChanged());
    transport.isPlaying().addValueObserver(playing -> {
      positionChanged();
      if (!playing && playWhenStopped) {
        playWhenStopped = false;
        transport.play();
      }
    });
    transport.tempo().value().addRawValueObserver(v -> positionChanged());

    transport.isArrangerLoopEnabled().addValueObserver(v -> stateChanged());
    transport.arrangerLoopStart().addValueObserver(v -> stateChanged());
    transport.arrangerLoopDuration().addValueObserver(v -> stateChanged());
    transport.timeSignature().numerator().addValueObserver(v -> stateChanged());
    transport.timeSignature().denominator().addValueObserver(v -> stateChanged());
    application.projectName().addValueObserver(v -> {
      solver.forget();
      stateChanged();
    });
    application.hasActiveEngine().addValueObserver(v -> stateChanged());

    markers = host.createArranger().createCueMarkerBank(MAX_MARKERS);
    for (int i = 0; i < MAX_MARKERS; i++) {
      CueMarker m = markers.getItemAt(i);
      m.exists().markInterested();
      m.position().markInterested();
      m.name().markInterested();
    }

    // Saved inside the Bitwig project, so each project remembers its own film.
    DocumentState doc = host.getDocumentState();
    videoPath = doc.getStringSetting("Video file", "Film", 1024, "");
    filmStart = doc.getStringSetting("Film starts at (project seconds)", "Film", 32, "0");
    timecodeStart = doc.getStringSetting("Timecode at film start", "Film", 16, "00:00:00:00");
    frameRate = doc.getStringSetting("Frame rate (blank = from file)", "Film", 16, "");
    for (SettableStringValue v :
        new SettableStringValue[] {videoPath, filmStart, timecodeStart, frameRate}) {
      v.addValueObserver(s -> filmChanged());
    }

    server = new BridgeServer(PORT,
        client -> host.scheduleTask(() -> greet(client), 0),
        (client, line) -> {
          long received = System.nanoTime();
          host.scheduleTask(() -> handle(client, line, received), 0);
        },
        host::println);
    server.start();
  }

  @Override
  public void exit() {
    if (server != null) server.close();
  }

  @Override
  public void flush() {}

  // Several values change in one update. Keep the first timestamp and send them together.
  private void positionChanged() {
    if (positionPending) return;
    positionPending = true;
    positionNanos = System.nanoTime();
    getHost().scheduleTask(() -> {
      positionPending = false;
      learnPosition();
      if (solver.active()) seekStep();
      if (server != null) server.broadcast(positionMessage(positionNanos));
    }, 0);
  }

  private void stateChanged() {
    if (statePending) return;
    statePending = true;
    getHost().scheduleTask(() -> {
      statePending = false;
      if (server != null) server.broadcast(stateMessage());
    }, 0);
  }

  private void filmChanged() {
    if (filmPending) return;
    filmPending = true;
    getHost().scheduleTask(() -> {
      filmPending = false;
      if (server != null) server.broadcast(filmMessage());
    }, 0);
  }

  private void greet(BridgeServer.Client client) {
    client.send(Json.write("type", "hello", "version", FilmSyncExtensionDefinition.VERSION,
        "bitwig", getHost().getHostVersion()));
    client.send(stateMessage());
    client.send(filmMessage());
    client.send(positionMessage(System.nanoTime()));
  }

  private String positionMessage(long nanos) {
    return Json.write("type", "pos", "t", nanos,
        "sec", transport.playPositionInSeconds().get(),
        "beats", transport.playPosition().get(),
        "startSec", transport.playStartPositionInSeconds().get(),
        "startBeats", transport.playStartPosition().get(),
        "playing", transport.isPlaying().get(),
        "tempo", transport.tempo().value().getRaw());
  }

  private String stateMessage() {
    TimeSignatureValue ts = transport.timeSignature();
    return Json.write("type", "state",
        "project", application.projectName().get(),
        "engine", application.hasActiveEngine().get(),
        "loop", transport.isArrangerLoopEnabled().get(),
        "loopStartBeats", transport.arrangerLoopStart().get(),
        "loopBeats", transport.arrangerLoopDuration().get(),
        "tsNum", ts.numerator().get(), "tsDen", ts.denominator().get());
  }

  private String filmMessage() {
    return Json.write("type", "film", "video", videoPath.get(), "start", filmStart.get(),
        "tcStart", timecodeStart.get(), "fps", frameRate.get());
  }

  private void handle(BridgeServer.Client client, String line, long received) {
    try {
      Map<String, Object> m = Json.parse(line);
      String cmd = String.valueOf(m.get("cmd"));
      switch (cmd) {
        case "ping":
          client.send(Json.write("type", "pong", "t0", m.get("t0"), "t", received));
          break;
        case "seek":
          // Bitwig needs almost a second to move a playing playhead, so stop, move, and resume.
          if (transport.isPlaying().get()) transport.stop();
          playAfterSeek = Boolean.TRUE.equals(m.get("play"));
          seek(number(m, "sec"));
          break;
        case "seekBeats": transport.playStartPosition().set(Math.max(0, number(m, "beats"))); break;
        // Bitwig's play() toggles, and stop() while stopped rewinds to the start.
        case "play": if (!transport.isPlaying().get()) transport.play(); break;
        case "stop": if (transport.isPlaying().get()) transport.stop(); break;
        case "marker":
          addMarker(m.get("sec") instanceof Double d ? d : transport.playPositionInSeconds().get(),
              m.get("name") instanceof String n ? n : "");
          break;
        case "markers": listMarkers(client); break;
        case "film":
          setIfPresent(m, "video", videoPath);
          setIfPresent(m, "start", filmStart);
          setIfPresent(m, "tcStart", timecodeStart);
          setIfPresent(m, "fps", frameRate);
          break;
        default: client.send(Json.write("type", "error", "message", "unknown command " + cmd));
      }
    } catch (RuntimeException e) {
      client.send(Json.write("type", "error", "message", String.valueOf(e.getMessage())));
    }
  }

  private void learnPosition() {
    double beats = transport.playPosition().get(), seconds = transport.playPositionInSeconds().get();
    solver.learn(beats, seconds);
    double[] last = recent.peekLast();
    if (last != null && (seconds < last[0] || seconds > last[0] + 0.5)) recent.clear();
    if (last == null || seconds != last[0]) recent.addLast(new double[] {seconds, beats});
    if (recent.size() > RECENT) recent.removeFirst();
  }

  private void seek(double seconds) {
    if (solver.active()) { queuedSeek = seconds; return; } // only the newest target matters
    trySeek(solver.begin(seconds, tempoNow()));
  }

  private void trySeek(double beats) {
    int token = ++seekToken;
    if (transport.playStartPosition().get() == beats) { seekStep(); return; }
    transport.playStartPosition().set(beats);
    // Nothing is reported if the marker did not move, so do not wait for ever.
    getHost().scheduleTask(() -> {
      if (token == seekToken && solver.active()) finishSeek();
    }, 250);
  }

  private void seekStep() {
    // An earlier or unrelated report: keep waiting for the beat we asked for.
    if (Math.abs(transport.playStartPosition().get() - solver.beats()) > 1e-6) return;
    if (solver.result(transport.playStartPositionInSeconds().get(), tempoNow())) finishSeek();
    else trySeek(solver.beats());
  }

  private void finishSeek() {
    solver.cancel();
    seekToken++;
    server.broadcast(Json.write("type", "seeked", "sec", solver.target(), "beats", solver.beats()));
    if (queuedSeek != null) {
      double next = queuedSeek;
      queuedSeek = null;
      seek(next);
    } else if (playAfterSeek) {
      playAfterSeek = false;
      // play() toggles, so it must wait until the stop has taken effect.
      if (transport.isPlaying().get()) playWhenStopped = true;
      else transport.play();
    }
  }

  /** The beat at a time the playhead passed in the last few seconds, or where it is now. */
  private double recentBeats(double seconds) {
    double[] before = null;
    for (double[] p : recent) {
      if (p[0] >= seconds) {
        if (before == null) return Math.abs(p[0] - seconds) < 0.05 ? p[1] : transport.playPosition().get();
        return before[1] + (seconds - before[0]) / (p[0] - before[0]) * (p[1] - before[1]);
      }
      before = p;
    }
    if (before == null || seconds - before[0] > 0.5) return transport.playPosition().get();
    return before[1] + (seconds - before[0]) * tempoNow() / 60;
  }

  /** While playing, Bitwig snaps a new marker to the bar, so it is moved to the exact beat. */
  private void addMarker(double seconds, String name) {
    List<Double> before = markerBeats();
    double beats = recentBeats(seconds);
    transport.addCueMarkerAtPlaybackPosition();
    placeMarker(before, beats, name, 0);
  }

  private void placeMarker(List<Double> before, double beats, String name, int attempt) {
    getHost().scheduleTask(() -> {
      List<Double> old = new ArrayList<>(before);
      for (int i = 0; i < MAX_MARKERS; i++) {
        CueMarker m = markers.getItemAt(i);
        if (!m.exists().get() || old.remove((Double) m.position().get())) continue;
        m.position().set(beats);
        if (!name.isEmpty()) m.name().set(name);
        server.broadcast(Json.write("type", "marked", "beats", beats, "name", name));
        return;
      }
      if (attempt < 20) placeMarker(before, beats, name, attempt + 1);
      else server.broadcast(Json.write("type", "error", "message", "The marker could not be placed"));
    }, 25);
  }

  private List<Double> markerBeats() {
    List<Double> out = new ArrayList<>();
    for (int i = 0; i < MAX_MARKERS; i++) {
      CueMarker m = markers.getItemAt(i);
      if (m.exists().get()) out.add(m.position().get());
    }
    return out;
  }

  private double tempoNow() { return transport.tempo().value().getRaw(); }

  private void listMarkers(BridgeServer.Client client) {
    for (int i = 0; i < MAX_MARKERS; i++) {
      CueMarker m = markers.getItemAt(i);
      if (!m.exists().get()) continue;
      client.send(Json.write("type", "marker", "index", i, "beats", m.position().get(),
          "name", m.name().get()));
    }
    client.send(Json.write("type", "markersEnd"));
  }

  private static double number(Map<String, Object> m, String key) {
    Object v = m.get(key);
    if (v instanceof Double d && !d.isNaN() && !d.isInfinite()) return d;
    throw new IllegalArgumentException(key + " must be a number");
  }

  private static void setIfPresent(Map<String, Object> m, String key, SettableStringValue target) {
    if (m.get(key) instanceof String s) target.set(s);
  }
}
