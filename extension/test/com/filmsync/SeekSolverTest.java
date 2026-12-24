package com.filmsync;

import java.util.Random;

/** Random tempo maps with ramps and jumps; every seek must land, also after the map is edited. */
public class SeekSolverTest {
  static double[] at, from, to; // segment start beat, bpm at its start, bpm at its end

  static void randomMap(Random r) {
    int n = 1 + r.nextInt(12);
    at = new double[n]; from = new double[n]; to = new double[n];
    double b = 0;
    for (int i = 0; i < n; i++) {
      at[i] = b;
      b += 1 + r.nextInt(60);
      from[i] = 30 + r.nextInt(220);
      to[i] = r.nextBoolean() || i == n - 1 ? from[i] : 30 + r.nextInt(220);
    }
  }

  static double seconds(double beat) {
    double t = 0;
    for (int i = 0; i < at.length && at[i] < beat; i++) {
      double end = i + 1 < at.length ? at[i + 1] : Double.POSITIVE_INFINITY, stop = Math.min(beat, end);
      if (from[i] == to[i]) t += (stop - at[i]) * 60 / from[i];
      else {
        double k = (to[i] - from[i]) / (end - at[i]);
        t += 60 / k * Math.log((from[i] + k * (stop - at[i])) / from[i]);
      }
    }
    return t;
  }

  public static void main(String[] args) {
    Random r = new Random(5);
    SeekSolver s = new SeekSolver();
    long seeks = 0, steps = 0; int worst = 0; double worstMs = 0;
    for (int map = 0; map < 2000; map++) {
      randomMap(r); // the solver is deliberately not told that the map changed
      for (int k = 0; k < 40; k++) {
        double want = k == 0 ? 0 : r.nextDouble() * 400;
        double b = s.begin(want, 120);
        int n = 1;
        while (!s.result(seconds(b), 120)) { b = s.beats(); n++; }
        worstMs = Math.max(worstMs, Math.abs(seconds(s.beats()) - want) * 1000);
        seeks++; steps += n; worst = Math.max(worst, n);
      }
    }
    System.out.printf("SeekSolverTest: %d seeks, %.2f steps on average, at most %d, worst error %.3f ms%n",
        seeks, (double) steps / seeks, worst, worstMs);
    if (worstMs > 0.21) throw new AssertionError("missed a target");
  }
}
