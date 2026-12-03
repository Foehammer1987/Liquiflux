# Regression passes

What to run before a release, besides the unit tests. CI runs the first group on every pull
request (see [CI.md](CI.md)); the rest need real devices and are run by hand.

## In CI

- **Golden screenshots** (`tools/goldens.sh`): whole screens at phone, tablet, TV and desktop
  sizes compared with `app/test/golden/goldens/`.
- **House rules** (`dart tools/house_rules.dart`): no LAN address or one-PC path, links only
  through `openExternal`.
- **Kotlin unit tests** (`./gradlew :app:testDebugUnitTest`): Android Player's code, the Dolby
  Vision RPU parser and its colour maths.
- **Passthrough rules** (`app/test/passthrough_fallback_test.dart`): when Windows/mpv decides
  Passthrough got no output and falls back to decoded sound, and when it waits (paused,
  buffering, seeking).

## On devices

Every playback pass below is run in **two modes: Direct Play and a Plex transcode** (Foehammer's
rule). Remote viewers on a slow connection get the transcode, and it takes another path through
every player: HLS from the server, the picture converted, the sound and subtitles as the server
decides. The probe forces either mode, so Settings stay as they are (builds from 1.1.54, #140):

- `quality=0`: Direct Play (Original).
- `quality=KBPS`: a transcode at one of Settings' steps, such as `quality=4000` (720p 4 Mbps) or
  `quality=2000`. The log says which way it went: `probe stream: direct` or `probe stream: transcode`.
- `from=T`: start T seconds in, as Resume does (a transcode then starts there).
- `at=T`: after 20 s of playing, seek to T seconds in.

| Pass | Direct Play | Transcoded |
|---|---|---|
| Codec matrix (H.264, HEVC, HDR10, Dolby Vision 5/7/8, AV1 where the device has it) | `quality=0` | `quality=4000`, and `quality=2000` for 4K titles |
| Passthrough (AC3, E-AC3, DTS, DTS-HD, TrueHD; on and off) | `passthrough-check.ps1 -Delivery both` | same run |
| Seek and resume (from 20 minutes in, then a seek out of what's buffered, then a skip ahead) | `from=1200,at=1500` | `quality=2000,from=1200,at=1500`, and `at=1215` |
| Subtitles (SRT, PGS, styled ASS) | `quality=0` with the track picked | `quality=4000`: text is burned in by the server |

What a transcoded run must show: the picture plays and keeps playing (no stall at the open or
after a seek), the clock matches the picture after a resume and a seek (the 1.1.3 bug was a
resumed transcode counting from the title's start), the colours are right (an HDR title converted
to SDR must not look washed out or dark), sound is in sync, and the subtitle shows. The server's
side (transcode speed, hardware use, what it converted) is read from Tautulli's `get_activity`.

### Passthrough (`tools/passthrough-check.ps1`)

Plays one title per bitstream format (AC3, E-AC3, DTS, DTS-HD, TrueHD) with Passthrough on and
off, each Direct Play and transcoded (`-Delivery both`, the default; `-Quality 4000`), through the
probe, so Settings stay as they are. Prints a pass/fail table and writes a log
(and each run's AudioFlinger dump or probe log) to a folder in `%TEMP%`, or `-Out`.

```powershell
# Android TV box or phone over adb (Android Player; -Player mpv for mpv)
powershell -File tools/passthrough-check.ps1 -Platform android -Serial <adb serial> -Titles 'ac3=<key>,eac3=<key>,dts=<key>,dtshd=<key>,truehd=<key>'
# Windows, the Release build (or -Exe <path>)
powershell -File tools/passthrough-check.ps1 -Platform windows -Titles 'ac3=<key>,eac3=<key>,dts=<key>,dtshd=<key>,truehd=<key>'
```

`<key>` is the title's Plex rating key (the number in its web app URL), on the server the app is
signed in to.

It needs a build with the `passthrough`/`nopassthrough` probe switches: Android Player's from
#109, mpv's and Windows' from #132, and `quality`, `from` and `at` from #140. Merge those before this pass means anything; this tool itself
only reads what the app does. The app reads the switches each time the probe starts it, warm or
cold, so the runs need no restart in between.

- **Android, off, "player error":** Android Player had no decoder for the format and handed the
  title to mpv. Up to 1.1.51 that is expected on the Shield, which has none of its own for AC3,
  E-AC3, TrueHD or DTS (issue #137). From 1.1.53 (#138) Android Player decodes them with FFmpeg,
  so off must pass with no player error: logcat shows `audio decoder ffmpeg…-<format>`. A player
  error there now is a regression (or a libmpv whose FFmpeg doesn't match: logcat `ffmpeg_jni`).

- **Android, on:** a DIRECT audio output opens with that format (or IEC61937) and keeps going,
  stops while paused, and carries on after resume and after a seek forward. A format the TV or
  receiver doesn't take shows as PCM and fails: the log lists what the HDMI sink says it takes.
- **Android, off:** a PCM output plays in real time, and no output (any of them) is a bitstream,
  before or after the pause and the seek.
- **Windows, on:** the bitstream output opens, or (a virtual device, or Windows refusing
  exclusive mode) the app falls back to decoded sound after about 6 seconds; either way the
  picture moves and stays in sync. Run once from the start and once from 10 minutes in
  (`from=600`, as Resume).
- **Windows, off:** plays, in sync.
- **Transcoded:** the same rules. With Passthrough on, the transcode must still bring AC3, E-AC3
  or DTS out as a bitstream. If the server converts the sound (to stereo AAC, say), the output is
  PCM and the run fails; Tautulli's `audio_decision` for the session says what the server did.
  TrueHD and DTS-HD MA can't ride an HLS transcode, so the server always converts them: for those
  two, any sound in real time passes (the result says "server converts").
- **Any run, "not delivered as …":** the probe asked for Direct Play or a transcode and the last
  `probe stream: direct|transcode` line in the log (written when the player opens a title, by
  every build since 1.0.14) shows the other: Direct Play off in Settings, a fallback mid-run, or
  a build older than 1.1.54 that ignores `quality`.

The exit code is 1 if anything failed.
