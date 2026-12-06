A first build for LG TVs (webOS 26 Re:New and later), built with LG's flutter-webos. Nothing changes on the other platforms.

- **LG's player:** LG's own hardware player stands in for mpv (`app/lib/services/webos_player.dart`, LG's `video_player_drm` plugin), behind the same player API as Samsung's.
- **Through Plex:** what an LG TV can't play goes through Plex: TrueHD, picture-based subtitles, codecs with no decoder, and Dolby Vision with no HDR10 picture underneath in an MKV. Plex is told the TV is Android (it refuses to convert for webOS and Linux), and the dashboard calls it LGLiquiflux.
- **Left out on LG TVs:** mpv's settings, the Aspect choice (the TV's Aspect Ratio setting does it), trailers, web links and the updater.
- **Screen:** the TV layout fills a 1920-wide LG screen.
- **Remote:** the remote's Back goes back a page, as on other TVs: the app asks webOS for the Back key at launch (otherwise LG's exit popup takes it). Back from the top of Home asks before leaving.
- **Speed:** drawn with Flutter's Impeller renderer rather than LG's default, Skia (on an LG C2, 24.5 ms a frame scrolling Home against 64.2), and the blurred art behind the window is blurred once rather than every frame. Frosted Glass looks the same.
- **Player:** a stream the TV doesn't answer within 30 seconds is tried through Plex; a converted title resumes by seeking.
- **Builds:** `tools/build-webos.sh` builds the IPK, and the `webos` workflow builds it in CI once the repository variable `WEBOS_NDK_LICENSE` is `accepted`. Test builds (`WEBOS_DIAG=1`) show the player's last lines on screen; `WEBOS_IMPELLER=0` builds with Skia.
