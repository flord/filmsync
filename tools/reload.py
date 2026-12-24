import re, time
from bridge import Bridge
want = re.search(r'VERSION = "([^"]+)"', open("extension/src/com/filmsync/FilmSyncExtensionDefinition.java").read())[1]
for i in range(40):
    try:
        got = Bridge().wait("hello", timeout=1)["version"]
        if got == want: print("Bitwig runs version", got); break
    except (OSError, TypeError): pass
    time.sleep(.5)
else: raise SystemExit("Bitwig did not load version " + want)
