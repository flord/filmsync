#!/usr/bin/env python3
"""Summarise a FILMSYNC_LOG file: frames shown against frames expected."""
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1])]
fps = float(sys.argv[2]) if len(sys.argv) > 2 else 24
rest = [r for r in rows if r["kind"] == "rest"]
ok = sum(r["shown"] == r["expected"] for r in rest)
print(f"stopped: {ok}/{len(rest)} positions show the exact frame")
for r in rest:
    if r["shown"] != r["expected"]: print("   miss", r)
play = [r for r in rows if r["kind"] == "play"]
if play:
    err = sorted(abs(r["error"]) * 1000 for r in play)
    q = lambda f: err[int(f * (len(err) - 1))]
    half = 500 / fps
    inside = sum(e <= half for e in err) / len(err)
    print(f"playing: {len(play)} samples; |error| p50 {q(.5):.1f} ms, p95 {q(.95):.1f} ms, max {err[-1]:.1f} ms")
    print(f"         {inside:.1%} within half a frame ({half:.1f} ms)")
    shown = [r for r in play if r["shown"] is not None]
    diffs = {}
    for r in shown: diffs[r["shown"] - r["expected"]] = diffs.get(r["shown"] - r["expected"], 0) + 1
    print("         shown minus expected frame:", dict(sorted(diffs.items())))
    steps = [r for r in rows if r['kind'] == 'step']
    print(f"         {len(steps)} corrections:", " ".join(f"{r['error'] * 1000:+.0f}" for r in steps), "ms")

trace = [r for r in rows if r["kind"] == "trace"]
if len(sys.argv) > 3 and trace:
    # Independent check: the simulator's own record of where the playhead really was.
    truth = [e for e in json.load(open(sys.argv[3]))]
    ends = [e["t"] for e in truth[1:]] + [float("inf")]
    steady, relocks = [], []
    for e, end in zip(truth, ends):
        if not e["playing"]: continue
        seg = [(r["t"], r["shown"] - (e["pos"] + r["t"] - e["t"]) * fps) for r in trace if e["t"] <= r["t"] < end]
        good = next((i for i in range(len(seg)) if all(-1.6 < d < 0.6 for _, d in seg[i:i + 12])), None)
        if good is None: relocks.append((e["pos"], None)); continue
        relocks.append((e["pos"], (seg[good][0] - e["t"]) * 1000))
        steady += [d + 0.5 for _, d in seg[good + 12:]]
    steady.sort()
    p = lambda f: steady[int(f * (len(steady) - 1))] * 1000 / fps
    print(f"against the true playhead, {len(steady)} shown frames: median {p(.5):+.1f} ms, p2.5 {p(.025):+.1f}, p97.5 {p(.975):+.1f}")
    print("         back in sync after:", ", ".join(f"{pos:g}s: {'never' if ms is None else f'{ms:.0f} ms'}" for pos, ms in relocks))
