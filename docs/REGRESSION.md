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

### Passthrough (`tools/passthrough-check.ps1`)

Plays one title per bitstream format (AC3, E-AC3, DTS, DTS-HD, TrueHD) with Passthrough on and
off, through the probe, so Settings stay as they are. Prints a pass/fail table and writes a log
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
#109, mpv's and Windows' from #132. Merge those before this pass means anything; this tool itself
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
  picture moves and stays in sync. Run once from the start and once from 10 minutes in.
- **Windows, off:** plays, in sync.

The exit code is 1 if anything failed.
