# FilmSync protocol

The Bitwig extension listens on `127.0.0.1:47800` (TCP). Each message is one flat JSON object on
one line, UTF-8. Several players can connect at once. Any language can implement a player.

## The one idea that matters

`sec` is Bitwig's position in real seconds, so a film always plays at normal speed whatever the
tempo does. While playing, `sec - t` is constant: estimate that offset from many messages (FilmSync
uses the median of the last 48) instead of chasing single reports, which arrive a few ms late.

`t` is the host's monotonic clock in nanoseconds (`System.nanoTime()`; on a Mac, the same clock as
`mach_absolute_time`). Use `ping` to measure the difference if your clock is another one.

## Extension to player

| type | fields | when |
|---|---|---|
| `hello` | `version`, `bitwig` | on connect |
| `pos` | `t`, `sec`, `beats` (quarter notes), `startSec`, `startBeats` (play-start marker), `playing`, `tempo` | on every change |
| `state` | `project`, `engine`, `loop`, `loopStartBeats`, `loopBeats`, `tsNum`, `tsDen` | on change |
| `film` | `video` (path), `start` (project seconds), `tcStart`, `fps` (blank = from file); all strings | on change, and on project switch |
| `pong` | `t0` (echoed), `t` | reply to `ping` |
| `marker` ... `markersEnd` | `index`, `beats`, `name` | reply to `markers` |
| `seeked` | `sec`, `beats` | a `seek` has landed |
| `marked` | `beats`, `name` | a `marker` is in place |
| `error` | `message` | a command failed |

## Player to extension

| cmd | fields | effect |
|---|---|---|
| `ping` | `t0` | replies `pong` |
| `seek` | `sec`, `play` | stops if playing, moves the playhead, then plays if `play` is true |
| `seekBeats` | `beats` | moves the start marker, in quarter notes (and the playhead when stopped) |
| `play`, `stop` | | transport; ignored if already in that state |
| `marker` | `sec`, `name` | adds a named cue marker at a time the playhead is at or just passed |
| `markers` | | lists cue markers |
| `film` | any of `video`, `start`, `tcStart`, `fps` | saves them in the Bitwig project |

## Bitwig API behaviour behind this (seen in 6.1.10)

- `playPositionInSeconds` follows tempo automation exactly, including ramps and jumps.
- Setting `playStartPositionInSeconds` changes the reported value but does not move the marker.
  `SeekSolver` finds the beat instead, by trying one and reading back its time.
- `setPosition` does nothing during playback; `jumpToPlayStartPosition` takes about 0.9 s then, and
  starts playback when stopped. `play()` toggles. `stop()` while stopped rewinds.
- `addCueMarkerAtPlaybackPosition` snaps to the bar during playback, so the marker is moved after.
