# FilmSync

Plays a film in sync with Bitwig Studio's playhead, through tempo ramps and jumps, so you can score
to picture. It has two parts: a Bitwig controller extension that reports the playhead in real
seconds, and a Mac app that shows the film.

## Set up

1. `./build.sh all`, then `./build.sh install` copies the extension to Bitwig's Extensions folder.
2. In Bitwig: **Settings > Controllers > Add controller > FilmSync**. Once only.
3. Open `build/FilmSync.app` (you can move it to Applications). The dot at the bottom right turns
   green when it is connected to Bitwig.
4. Drop an MP4 or MOV on the window. The first time, macOS may ask to allow access to its folder.

The film, its start point, timecode and frame rate are saved **in the Bitwig project**, so save the
project afterwards. Opening the project later opens its film.

## Use

| | |
|---|---|
| Space | play or stop Bitwig |
| Left / Right | step one frame (with Shift, one second) |
| Drag the bar | move the film and Bitwig together; resumes if it was playing |
| M | add a Bitwig cue marker on this frame, named with its timecode |
| Cmd-, | film start, timecode, frame rate, video delay, film volume |
| Cmd-T, or the pin button | keep the window on top, even over full-screen Bitwig |
| Cmd-Ctrl-F | full screen |
| Cmd-E | export the film's audio for Bitwig |

**Picture ahead of the sound?** Raise *Video delay* until a clap or cut feels right. It depends on
your audio interface and buffer size, and is saved on this Mac, not in the project.

**Dialogue in Bitwig:** export the audio, drag it onto a track where the film starts, and set the
clip's stretch mode to **Raw** so tempo changes do not stretch it. Then set FilmSync's film volume
to 0 to avoid hearing it twice.

## Good to know

- Bitwig ties cue markers to beats. If you change the tempo before a marker, it moves against the
  picture.
- After a jump or loop the picture needs up to about 0.2 s to catch up.
- While pinned, FilmSync shows on every desktop, and clicking it leaves Bitwig as the active app. Its
  shortcuts still work after a click, but to see its menus, click its Dock icon.
- With several projects open, only the one with an active audio engine can play.
- If scrubbing feels slow with a heavily compressed film, convert it to ProRes Proxy.

## Develop

`build.sh` needs Apple's command line tools (full Xcode is not needed), a JDK 17 or later, and
Bitwig's extension API. The last two are not in the repository. From this folder, on Apple silicon:

```bash
mkdir -p .tools/api .tools/jdk
curl -fL -o .tools/api/extension-api-18.jar https://maven.bitwig.com/com/bitwig/extension-api/18/extension-api-18.jar
curl -fL "https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13.1%2B2/OpenJDK21U-jdk_aarch64_mac_hotspot_21.0.13.1_2.tar.gz" | tar xz -C .tools/jdk --strip-components 1
```

Or use copies you already have: `JDK=/path/to/jdk/Contents/Home API=/path/to/extension-api-18.jar ./build.sh all`.
The tests also need `ffmpeg` and `python3`; the test films are made on first use.

The protocol, and the Bitwig API quirks it works around, are in [PROTOCOL.md](PROTOCOL.md).

| | |
|---|---|
| `./build.sh test` | unit tests |
| `tools/simulate.sh` | the app against a simulated Bitwig at three frame rates |
| `tools/make_fixture.py build/FilmSyncTempoTest.dawproject` | makes the tempo test project; open it in Bitwig for the next three |
| `tools/probe.py` | are Bitwig's seconds right through tempo changes? |
| `tools/check_commands.py` | seek, markers, project settings |
| `tools/measure.sh` | the app against real Bitwig, reading the frame number off the screen |

## License

[0BSD](LICENSE): use, change and share it freely, no credit needed. It comes with no warranty.

FilmSync is an independent project, not affiliated with or endorsed by Bitwig GmbH.
