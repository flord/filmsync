#!/usr/bin/env python3
"""Does Bitwig report true seconds through tempo changes? Run with the fixture project open."""
import json, statistics as st, sys, time
from bridge import Bridge
from make_fixture import beats_to_seconds

b = Bridge()
state = b.wait("state")
print("project:", state["project"], "| engine:", state["engine"])
if "FilmSyncTempoTest" not in (state["project"] or ""):
    sys.exit("Open FilmSyncTempoTest.dawproject first; refusing to move the playhead elsewhere.")
if b.wait("pos")["playing"]:
    b.send("stop"); time.sleep(0.4)

for i in range(20):
    b.send("ping", t0=time.monotonic_ns()); time.sleep(0.01)
time.sleep(0.2)
rt = [(p["rx"] - p["t0"], p["t"] - (p["t0"] + p["rx"]) / 2) for p in b.of("pong")]
trip, off = min(rt)
print(f"clock: best round trip {trip/1e6:.2f} ms, clock difference {off/1e6:.3f} ms")

print("\nSTOPPED  beats -> seconds (ms error against the exact tempo integral)")
worst = {"sec": 0, "startSec": 0}
for beat in [0, 1, 2.5, 4, 7.3, 8, 12, 16, 20.25, 24, 28, 31, 32, 33, 36, 40, 47, 48, 49, 52, 60, 77.7, 90, 96]:
    b.send("seekBeats", beats=beat, jump=False); time.sleep(0.25)
    p, want = b.last("pos"), beats_to_seconds(beat)
    err = {k: (p[k] - want) * 1000 for k in worst}
    for k in worst: worst[k] = max(worst[k], abs(err[k]))
    if beat in (0, 16, 24, 32, 40, 48, 60, 96):
        print(f"  beat {beat:5}: want {want:8.4f}  sec {p['sec']:8.4f} ({err['sec']:+.2f})  "
              f"startSec {p['startSec']:8.4f} ({err['startSec']:+.2f})")
print("  worst:", {k: round(v, 3) for k, v in worst.items()}, "ms")

print("\nREVERSE  seconds -> beats")
bad = 0
for sec in [0.5, 5, 13.2, 21.9, 25, 31, 50]:
    b.send("seek", sec=sec, jump=False); time.sleep(0.25)
    p = b.last("pos"); back = beats_to_seconds(p["startBeats"])
    bad = max(bad, abs(back - sec) * 1000)
print(f"  worst {bad:.3f} ms")

print("\nPLAYING  beat 16 through the end of the ramp and the 120 -> 90 jump")
b.send("seekBeats", beats=16, jump=False); time.sleep(0.3)
n = b.mark(); b.send("play"); time.sleep(21); b.send("stop"); time.sleep(0.5)
pos = [p for p in b.of("pos", n) if p["playing"]]
json.dump(pos, open(sys.argv[1] if len(sys.argv) > 1 else "/dev/null", "w"))
pos = [p for p in pos if p["t"] > pos[0]["t"] + 5e8]
t = [p["t"] / 1e9 for p in pos]; s = [p["sec"] for p in pos]
mt, ms = st.mean(t), st.mean(s)
slope = sum((a - mt) * (c - ms) for a, c in zip(t, s)) / sum((a - mt) ** 2 for a in t)
res = sorted(c - a - (ms - mt) for a, c in zip(t, s))
gaps = sorted(y - x for x, y in zip(t, t[1:]))
q = lambda v, f: v[int(f * (len(v) - 1))]
print(f"  {len(pos)} reports, {s[0]:.2f}s to {s[-1]:.2f}s, tempo seen {min(p['tempo'] for p in pos):.1f}-{max(p['tempo'] for p in pos):.1f}")
print(f"  seconds per real second: {slope:.6f}")
print(f"  jitter ms: p1 {q(res,.01)*1e3:+.1f}  p5 {q(res,.05)*1e3:+.1f}  p50 {q(res,.5)*1e3:+.1f}  p95 {q(res,.95)*1e3:+.1f}  p99 {q(res,.99)*1e3:+.1f}")
print(f"  gap between reports ms: p50 {q(gaps,.5)*1e3:.1f}  p95 {q(gaps,.95)*1e3:.1f}  max {gaps[-1]*1e3:.1f}")
print(f"  beats vs seconds agreement: worst {max(abs(beats_to_seconds(p['beats'])-p['sec']) for p in pos)*1e3:.2f} ms")
