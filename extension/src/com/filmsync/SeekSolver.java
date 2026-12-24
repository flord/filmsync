package com.filmsync;

import java.util.Map;
import java.util.TreeMap;

/**
 * Finds the beat at a given time in seconds.
 *
 * <p>Bitwig converts beats to seconds exactly, but its setter for the position in seconds has no
 * effect (seen in 6.1.10). So we ask for a beat, read back its time, and close in on the target.
 * Positions seen earlier only improve the first guess, so an edited tempo map cannot mislead the
 * result: every later step uses what Bitwig reported during this seek.
 */
final class SeekSolver {
  static final double TOLERANCE = 0.0002;
  static final int MAX_STEPS = 24;
  private static final int MAX_KNOWN = 4096;

  private final TreeMap<Double, Double> known = new TreeMap<>(); // seconds -> beats
  private double target, beats;
  private double loB, loS, hiB, hiS; // tightest bracket found in this seek
  private double lastB, lastS, lastError;
  private boolean hasLo, hasHi, hasLast, active;
  private int steps;

  boolean active() { return active; }
  double target() { return target; }
  /** The beat being tried, or the answer once finished. */
  double beats() { return beats; }

  void forget() { known.clear(); }

  /** Records a position Bitwig reported, to improve later first guesses. */
  void learn(double b, double s) {
    if (known.size() >= MAX_KNOWN) known.clear();
    known.put(s, b);
  }

  /** Starts a seek and returns the first beat to try. */
  double begin(double seconds, double tempo) {
    target = Math.max(0, seconds);
    active = true;
    hasLo = hasHi = hasLast = false;
    steps = 0;
    lastError = Double.POSITIVE_INFINITY;
    beats = guess(tempo);
    return beats;
  }

  /** Takes Bitwig's time for {@link #beats}. Returns true when finished, else try beats() again. */
  boolean result(double s, double tempo) {
    if (!active) return true;
    learn(beats, s);
    double error = target - s;
    if (Math.abs(error) <= TOLERANCE || ++steps >= MAX_STEPS || (beats == 0 && error < 0)) {
      active = false;
      return true;
    }
    if (error > 0) { loB = beats; loS = s; hasLo = true; } else { hiB = beats; hiS = s; hasHi = true; }

    double perSecond = Math.max(20, tempo) / 60;
    if (hasLast && s != lastS) {
      double slope = (beats - lastB) / (s - lastS);
      if (slope > 0.1 && slope < 20) perSecond = slope;
    }
    lastB = beats;
    lastS = s;
    hasLast = true;

    double next = beats + error * perSecond;
    boolean slow = Math.abs(error) > lastError / 2;
    lastError = Math.abs(error);
    if (hasLo && hasHi && (next <= loB || next >= hiB || slow)) {
      // The tempo jumps somewhere inside the bracket. Halving it always gets there.
      next = (loB + hiB) / 2;
    }
    beats = Math.max(0, next);
    return false;
  }

  void cancel() { active = false; }

  private double guess(double tempo) {
    Map.Entry<Double, Double> below = known.floorEntry(target), above = known.ceilingEntry(target);
    if (below != null && above != null) {
      double ds = above.getKey() - below.getKey();
      if (ds < 1e-9) return below.getValue();
      double f = (target - below.getKey()) / ds;
      return Math.max(0, below.getValue() + f * (above.getValue() - below.getValue()));
    }
    double perSecond = Math.max(20, tempo) / 60;
    if (below != null) return below.getValue() + (target - below.getKey()) * perSecond;
    if (above != null) return Math.max(0, above.getValue() - (above.getKey() - target) * perSecond);
    return target * perSecond;
  }
}
