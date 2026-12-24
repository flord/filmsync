"""Small client for the FilmSync extension, shared by the test tools."""
import json, socket, threading, time


class Bridge:
    def __init__(self, port=47800):
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=5)
        self.sock.settimeout(None)
        self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.messages, self.lock = [], threading.Condition()
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.sock.makefile("r", encoding="utf-8"):
            m = json.loads(line)
            m["rx"] = time.monotonic_ns()
            with self.lock:
                self.messages.append(m)
                self.lock.notify_all()

    def send(self, cmd, **kw):
        self.sock.sendall((json.dumps({"cmd": cmd, **kw}) + "\n").encode())

    def of(self, kind, since=0):
        with self.lock:
            return [m for m in self.messages[since:] if m["type"] == kind]

    def mark(self):
        with self.lock:
            return len(self.messages)

    def last(self, kind):
        found = self.of(kind)
        return found[-1] if found else None

    def wait(self, kind, since=0, timeout=3.0):
        end = time.monotonic() + timeout
        with self.lock:
            while True:
                for m in self.messages[since:]:
                    if m["type"] == kind:
                        return m
                left = end - time.monotonic()
                if left <= 0:
                    return None
                self.lock.wait(left)
