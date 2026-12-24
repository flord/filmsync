#!/usr/bin/env python3
"""Exercises every command against real Bitwig with the fixture project open."""
import random, statistics as st, sys, time
from bridge import Bridge
from make_fixture import beats_to_seconds

b = Bridge(); state = b.wait("state"); b.wait("pos"); time.sleep(0.2)
if "FilmSyncTempoTest" not in (state["project"] or ""): sys.exit("Open the fixture project first.")
if b.last("pos")["playing"]: b.send("stop"); time.sleep(0.4)
ok = lambda c: "ok  " if c else "FAIL"

errs, took = [], []
for sec in [0, 0.5, 5, 13.2, 17.77, 21.9, 22.2, 25, 30.1, 30.2, 31, 50, 61.234, 3.003, 40]:
    n = b.mark(); t = time.monotonic(); b.send("seek", sec=sec)
    s = b.wait("seeked", n, 2); took.append((time.monotonic() - t) * 1000); time.sleep(0.12)
    p = b.last("pos")
    errs.append(max(abs(p["sec"] - sec), abs(beats_to_seconds(p["beats"]) - sec)) * 1000)
print(ok(max(errs) < 0.3), f"seek stopped: worst {max(errs):.3f} ms, takes median {st.median(took):.0f} ms, max {max(took):.0f} ms")

n = b.mark()
for i in range(60): b.send("seek", sec=5 + i * 0.4); time.sleep(0.016)
time.sleep(0.8); p = b.last("pos")
print(ok(abs(p["sec"] - 28.6) < 0.0003), f"fast scrub: ends at {p['sec']:.4f} (want 28.6000), {len(b.of('seeked', n))} updates in 1 s")

b.send("seek", sec=10); time.sleep(0.4); b.send("play"); time.sleep(0.8)
for sec in (25.0, 12.0):
    n = b.mark(); t = time.monotonic_ns(); b.send("seek", sec=sec, play=True); time.sleep(1.2)
    after = [p for p in b.of("pos", n) if p["playing"] and 0 <= p["sec"] - sec < 1.0]
    print(ok(bool(after) and b.last("pos")["playing"]), f"seek to {sec} while playing, then resume:",
          f"playing again after {(after[0]['t'] - t) / 1e6:.0f} ms from {after[0]['sec']:.3f}" if after else f"now {b.last('pos')}")
b.send("play"); time.sleep(0.3)
print(ok(b.last("pos")["playing"]), "play while playing keeps playing")
b.send("stop"); time.sleep(0.4); b.send("stop"); time.sleep(0.3)
print(ok(not b.last("pos")["playing"] and b.last("pos")["sec"] > 5), f"second stop does not rewind (at {b.last('pos')['sec']:.3f})")

def markers():
    n = b.mark(); b.send("markers"); b.wait("markersEnd", n); return b.of("marker", n)
def added(before):
    old, new = list(before), []
    for m in markers():
        if m["beats"] in old: old.remove(m["beats"])
        else: new.append(m)
    # A new marker exactly on an old one: the name tells them apart well enough.
    return new or ([m for m in markers() if m["beats"] in before][-1:] if len(markers()) > len(before) else [])
before = [m["beats"] for m in markers()]
spot = round(random.uniform(2, 60), 4)
b.send("seek", sec=spot); time.sleep(0.4); b.send("marker", sec=spot, name="stopped"); time.sleep(0.5)
new = added(before)
print(ok(len(new) == 1 and abs(beats_to_seconds(new[0]["beats"]) - spot) < 0.001), f"marker while stopped at {spot} s:",
      [(m["name"], round(beats_to_seconds(m["beats"]), 4)) for m in new])
before = [m["beats"] for m in markers()]
b.send("seek", sec=random.uniform(16, 28)); time.sleep(0.4); b.send("play"); time.sleep(1)
for name, back in (("now", 0.0), ("a little earlier", 0.12)):
    before = [m["beats"] for m in markers()]
    want = b.last("pos")["sec"] - back; b.send("marker", sec=want, name="01:00:25:12"); time.sleep(0.8)
    new = added(before)
    print(ok(len(new) == 1 and abs(beats_to_seconds(new[0]["beats"]) - want) < 0.001 and new[0]["name"] == "01:00:25:12"),
          f"marker while playing, {name}: want {want:.4f}, got", [(m["name"], round(beats_to_seconds(m["beats"]), 4)) for m in new])
b.send("stop"); time.sleep(0.4)

film = {"video": '/tmp/Été "cut" 2.mov', "start": "1.5", "tcStart": "01:00:00:00", "fps": "25"}
n = b.mark(); b.send("film", **film); time.sleep(0.5); got = b.last("film")
print(ok(all(got[k] == v for k, v in film.items())), "film settings saved and reported back")
b.send("film", video="", start="0", tcStart="00:00:00:00", fps=""); time.sleep(0.3)
n = b.mark(); b.send("nonsense"); b.send("seek"); time.sleep(0.3)
print(ok(len(b.of("error", n)) == 2), "bad commands answered with errors:", [e["message"] for e in b.of("error", n)])
