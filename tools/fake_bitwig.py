#!/usr/bin/env python3
"""Stands in for the Bitwig extension, to test the app alone: jittery reports, jumps, a loop."""
import json, os, random, socket, sys, threading, time

PORT, FILM = int(sys.argv[1]), os.path.abspath(sys.argv[2])
random.seed(7)
now = lambda: time.monotonic_ns()


class Fake:
    def __init__(self, conn):
        self.conn, self.lock = conn, threading.Lock()
        self.playing, self.pos, self.anchor, self.cmds = False, 0.0, 0, []
        self.truth = []

    def send(self, **m):
        with self.lock:
            self.conn.sendall((json.dumps(m) + "\n").encode())

    def position(self):
        return self.pos + ((now() - self.anchor) / 1e9 if self.playing else 0)

    def report(self):
        s = self.position()
        time.sleep(random.uniform(0, 0.008))  # delivered a little late, as Bitwig's are
        early = max(0.0, 0.046 - (now() - self.anchor) / 1e9) if self.playing else 0  # and ahead at first
        self.send(type="pos", t=now(), sec=s + early, beats=s * 2, startSec=0.0, startBeats=0.0,
                  playing=self.playing, tempo=120.0)

    def set(self, pos=None, playing=None):
        self.pos = self.position() if pos is None else pos
        self.anchor = now()
        if playing is not None:
            self.playing = playing
        self.truth.append({"t": self.anchor / 1e9, "pos": self.pos, "playing": self.playing})
        self.report()

    def run(self, seconds):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            self.report(); time.sleep(0.016)

    def read(self):
        for line in self.conn.makefile("r"):
            m = json.loads(line)
            if m["cmd"] == "ping":
                self.send(type="pong", t0=m["t0"], t=now())
            else:
                self.cmds.append(m)


srv = socket.socket(); srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("127.0.0.1", PORT)); srv.listen(1); srv.settimeout(20)
conn, _ = srv.accept(); conn.settimeout(None)
conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
f = Fake(conn); threading.Thread(target=f.read, daemon=True).start()
f.send(type="hello", version="fake")
f.send(type="state", project="Fake", engine=True, loop=False, loopStartBeats=0, loopBeats=0, tsNum=4, tsDen=4)
f.send(type="film", video=FILM, start="0", tcStart="01:00:00:00", fps="")
f.set(0.0); time.sleep(2.5)
for i in range(24):                       # stopped: exact frames
    f.set(random.uniform(0, 60)); time.sleep(0.35)
f.set(3.0); time.sleep(0.4)
f.set(playing=True); f.run(12)            # steady playback
for target in (30.0, 5.0, 41.7): f.set(target); f.run(3)   # jumps
for _ in range(4): f.set(20.0); f.run(2)  # loop
f.set(playing=False); time.sleep(0.6)
json.dump(f.truth, open(sys.argv[3], "w"))
print("done; commands received:", f.cmds)
