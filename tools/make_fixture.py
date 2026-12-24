#!/usr/bin/env python3
"""Write a .dawproject whose tempo ramps, holds and jumps, for testing sync."""
import sys, zipfile
from math import log

# (beat, bpm, interpolation to the next point)
TEMPO = [(0, 60, "linear"), (32, 120, "linear"), (48, 120, "hold"), (48, 90, "hold")]


def beats_to_seconds(beat):
    """Exact integral of the tempo map above, with ramps linear in beats."""
    total = 0.0
    points = TEMPO + [(float("inf"), TEMPO[-1][1], "hold")]
    for (b0, v0, mode), (b1, v1, _) in zip(points, points[1:]):
        if beat <= b0:
            break
        end = min(beat, b1)
        if mode == "linear" and v1 != v0:
            slope = (v1 - v0) / (b1 - b0)
            total += 60 / slope * log((v0 + slope * (end - b0)) / v0)
        else:
            total += (end - b0) * 60 / v0
    return total


def project_xml():
    points = "".join(
        f'<RealPoint time="{b}" value="{v}" interpolation="{i}"/>' for b, v, i in TEMPO)
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<Project version="1.0">
  <Application name="FilmSync test" version="1.0"/>
  <Transport>
    <Tempo max="666" min="20" unit="bpm" value="60" id="tempo" name="Tempo"/>
    <TimeSignature denominator="4" numerator="4" id="sig"/>
  </Transport>
  <Structure>
    <Track contentType="audio" loaded="true" id="t1" name="Dialogue">
      <Channel audioChannels="2" destination="mch" role="regular" solo="false" id="c1"/>
    </Track>
    <Track contentType="audio notes" loaded="true" id="mt" name="Master">
      <Channel audioChannels="2" role="master" solo="false" id="mch"/>
    </Track>
  </Structure>
  <Arrangement id="arr">
    <Lanes timeUnit="beats" id="lanes"><Lanes track="t1" id="l1"><Clips id="clips1"/></Lanes></Lanes>
    <TempoAutomation unit="bpm" timeUnit="beats" id="ta"><Target parameter="tempo"/>{points}</TempoAutomation>
  </Arrangement>
  <Scenes/>
</Project>
"""


if __name__ == "__main__":
    path = sys.argv[1]
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("project.xml", project_xml())
        z.writestr("metadata.xml", '<?xml version="1.0" encoding="UTF-8"?>\n<MetaData/>\n')
    print(path, "beat 32 =", round(beats_to_seconds(32), 4), "s, beat 48 =",
          round(beats_to_seconds(48), 4), "s, beat 96 =", round(beats_to_seconds(96), 4), "s")
