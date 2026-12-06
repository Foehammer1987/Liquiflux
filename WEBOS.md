# Liquiflux on LG TVs (webOS)

Liquiflux runs on LG smart TVs with **webOS 26 Re:New** and later, built with LG's
[flutter-webos](https://github.com/lg-flutter-webos/flutter-webos). That is 2025 TVs once they
have the webOS 26 update, 2026 TVs once they have Re:New, and 2022 to 2024 TVs in LG's Re:New
programme as the update reaches them (LG says late 2026 into 2027). Older LG TVs can't run
Flutter apps: LG builds the Flutter engine into the TV's firmware, and only this update has it.
The LG build is the same app as on Windows, Android TV and Samsung TVs: the same Home, title
pages, Seerr requests, Channels, X-Ray, Watch Together, Trakt and AniList. What's different is
below.

Status: first built in 1.0.17, now carried onto 1.1.5. The app's tests pass on LG's Flutter, but it has **not been
built into an IPK or run on an LG TV yet**. See [Testing](#testing) for what needs a real TV.

## What's different on an LG TV

- **LG's player.** There is no mpv on webOS, and an app can't reach the TV's hardware decoders
  any other way. Videos play through LG's own media pipeline (LG's
  [`video_player_drm`](https://github.com/lg-flutter-webos/plugins/tree/main/packages/video_player_drm)
  plugin), drawn on the TV's video plane behind the app. `app/lib/services/webos_player.dart`
  puts it behind media_kit's player API, as `avplay_player.dart` does for Samsung's, so the
  player page, Skip Intro, Up Next, the sleep timer, Watch Together, X-Ray and Plex progress
  reports work as they do elsewhere.
- **What Plex converts.** From LG's AV format list for webOS TV 26, an LG TV plays H.264, HEVC,
  VP9 and AV1 with Dolby Digital, Dolby Digital Plus, AAC and (on most models) DTS, in MKV, MP4
  and TS files. Liquiflux hands Plex the rest:
  - **TrueHD** sound isn't on LG's list. Plex converts the sound and sends the picture as it is.
  - **DTS** is tried on the TV first ("some models may not support" it). A TV that refuses the
    file gets it again through Plex, as with any file that fails to open.
  - **Dolby Vision** is read from MP4 and TS files only. In an MKV the TV plays the HDR10
    picture underneath; a file with nothing underneath (profile 5) would show pink and green,
    so Plex repackages it (the picture is copied, not converted).
  - **Picture-based subtitles** (PGS, VobSub) are burned in by Plex, as on the Android TV video
    plane.
- **Subtitles.** A subtitle track inside the file is drawn by the TV, in the TV's style. A
  subtitle file next to the video (SRT, and the ones Plex finds online) is drawn by the app, in
  the style set in Settings.
- **Volume and picture size are the TV's.** LG's player has neither. The Aspect choice in the
  player and the Video panel in Settings are left out; use the TV's Aspect Ratio setting.
- **Speed.** LG documents "Playback speed other than 1.0: Not supported". If the TV turns a speed
  down, a short message says so and the speed stays as it was.
- **Settings that are mpv's** are hidden, as on Samsung TVs: Passthrough, Speakers, Night Mode,
  Volume Boost, Hardware Decoding, Deinterlace, High Quality Scaling, Debanding, mpv Options,
  Audio and Subtitle Delay, and Restyle Styled Subtitles.
- **No trailers on Home**, no web links, no updater (LG's store updates the app; the build is a
  store build, `LIQUIFLUX_STORE=lg`), and no TV Networks page, as in the Samsung build.
- **Back** goes back a page. On Home it first goes to the top of Home, and from there it asks
  "Exit Liquiflux?" (No is focused).
- **Network lost.** Playback stops (the place is saved), the player closes and a "No network
  connection" popup shows until the connection is back.
- **Memory.** LG TVs are treated as low-memory TVs: smaller image caches, smaller artwork, and
  the pages behind the player let go of their pictures while a video plays.
- **Sign-ins** are kept by LG's secure storage plugin (an encrypted database in the app's own
  folder, keyed by the TV), which is why `appinfo.json` asks for `securitykey.operation`.

## Build

LG's SDK builds on Ubuntu only (22.04, 24.04 or 26.04; WSL2 or LG's
[DevContainer](https://github.com/lg-flutter-webos/devcontainer) on Windows). The IPK is built by
CI (`.forgejo/workflows/webos.yml`, `.github/workflows/webos.yml`) on every pull request that
touches the app and on main, and uploaded as the run's artifact
`Liquiflux-<version>-webos.ipk`. An IPK isn't signed by its developer, so there are no secrets.

**The job is skipped until you accept LG's licence.** LG's webOS NDK (the cross-compiler) shows
LG's *Software Development Kit License Agreement* when it installs, and the CI script answers
yes for you. Read it first: it is printed by the installer
(`sh webos-ndk-flutter-starfish-x86_64-ca9v1-11.2.0.sh`, from
[lg-flutter-webos/ndk](https://github.com/lg-flutter-webos/ndk/releases)), before it asks. Then
add a repository variable `WEBOS_NDK_LICENSE` with the value `accepted` (Forgejo: Settings >
Actions > Variables).

To build by hand on Ubuntu, follow LG's
[getting started](https://github.com/lg-flutter-webos/flutter-webos/blob/main/doc/getting-started.md)
(flutter-webos on PATH, the NDK with `WEBOS_FLUTTER_NDK_ENV` set, Node 16 with the webOS CLI),
then run `tools/build-webos.sh`. The package lands in `dist/`.

### Why the build rewrites the pubspec

LG's SDK is pinned to Flutter 3.38.10 (Dart 3.10.9). The other builds use a newer Flutter, and
several of the app's packages now need a newer Dart. So `tools/build-webos.sh`, while it runs:

- swaps in a pubspec that lets pub pick the newest version of each package that still runs on
  LG's Dart, drops Samsung's plugins and adds LG's (`tools/webos/webos_pubspec.py`);
- swaps in the QR code widget's copy for the older `qr` package (`tools/webos/qr_view_qr3.dart`),
  the only code that differs;
- sets the version in `appinfo.json` and ships an empty collection pack (no TV Networks).

Everything is put back when the script ends. The whole test suite passes both ways.

### When LG updates Flutter

LG has said a Flutter upgrade is planned for December 2026. Then: bump `FLUTTER_WEBOS_COMMIT`
(and the NDK, if LG ships a new one) in both `webos.yml` files, run the build with
`WEBOS_KEEP_PUBSPEC_VERSIONS=1`, and if it resolves, delete the version loosening in
`webos_pubspec.py`, `qr_view_qr3.dart`, and the `TickerMode.of` note in
`packages/console_ui/lib/src/art_image.dart`.

## Install on an LG TV (Developer Mode)

1. On the TV: install **Developer Mode** from LG's app store, sign in with an
   [LG developer account](https://webostv.developer.lge.com/), turn Dev Mode Status and Key
   Server on, and restart when asked.
2. On the PC (with the webOS CLI): `ares-setup-device` to add the TV (its IP, port 9922, user
   `prisoner`), then `ares-novacom --device <name> --getkey` and type the passphrase the TV shows.
3. `ares-install --device <name> Liquiflux-<version>-webos.ipk`, then
   `ares-launch --device <name> com.foehammer.liquiflux`.

Developer Mode runs on a timer: press EXTEND in the Developer Mode app while the TV is online.
If it runs out, the TV turns Developer Mode off and removes sideloaded apps.

## Testing

Nothing here has run on an LG TV. The first session with one should check, in this order:

1. The IPK installs and the app starts (the launch animation, Home, the remote's arrows and OK).
2. **Back.** Which key the embedder sends for the remote's Back (the app takes Go Back, Escape
   and Browser Back), and that "Exit Liquiflux?" > Yes really closes the app.
3. Plex sign-in, and that it is still signed in after the TV restarts (secure storage).
4. Direct Play of a 1080p H.264 MKV, then a 4K HEVC HDR10 MKV: does LG's plugin take a Plex
   MKV address, is HDR switched on, is it smooth.
5. Audio tracks (switching, DTS, and TrueHD going through Plex) and subtitles (inside the
   file, a sidecar SRT, PGS burned in).
6. Seeking, pause and resume, Skip Intro, Up Next, and a transcode at a lower quality.
7. The Magic Remote's pointer: LG's checklist wants every control to work with it as well as
   with the arrows.
8. Memory after an hour of browsing and playing.

## LG's store

LG Seller Lounge takes the IPK with screenshots, a "UX scenario" document and LG's App Self
Checklist filled in with real test results, so a store submission comes after the TV testing
above. Individuals can register as sellers. See `research/webos-port.md` in the project files.
