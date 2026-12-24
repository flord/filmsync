#!/usr/bin/env python3
"""Drives real Bitwig (fixture project open) while the app follows, and saves where Bitwig was.
Usage: measure_bitwig.py film.mp4 truth.json [loop]"""
import json, os, random, statistics as st, sys, time
from bridge import Bridge
b = Bridge(); state = b.wait("state"); b.wait("pos"); time.sleep(0.2)
if "FilmSyncTempoTest" not in (state["project"] or ""): sys.exit("Open the fixture project first.")
if b.last("pos")["playing"]: b.send("stop"); time.sleep(0.4)
b.send("film", video=os.path.abspath(sys.argv[1]), start="0", tcStart="01:00:00:00", fps=""); time.sleep(2.5)
n = b.mark(); random.seed(3)
if len(sys.argv) > 3:                                       # the loop is on: 0 to beat 8
    b.send("seek", sec=3); time.sleep(0.5); b.send("play"); time.sleep(20)
else:
    for i in range(24): b.send("seek", sec=random.uniform(0.2, 60)); time.sleep(0.45)
    b.send("seek", sec=13); time.sleep(0.5); b.send("play"); time.sleep(20)   # ramp, then 120 -> 90
    for sec in (40.0, 6.0, 29.0): b.send("seek", sec=sec, play=True); time.sleep(2.5)
b.send("stop"); time.sleep(0.8)

json.dump(b.of("pos", n), open(sys.argv[2] + ".raw", "w"))
segs, cur = [], []
for p in b.of("pos", n):
    o = p["sec"] - p["t"] / 1e9
    if not p["playing"]:
        if cur: segs.append(cur); cur = []
        continue
    if cur and abs(o - cur[-1][1]) > 0.05: segs.append(cur); cur = []
    cur.append((p["t"] / 1e9, o))
if cur: segs.append(cur)
segs = [s for s in segs if len(s) > 8]
json.dump([{"t": s[0][0], "pos": s[0][0] + st.median(o for _, o in s), "playing": True} for s in segs], open(sys.argv[2], "w"))
print(len(segs), "stretches of playback")
