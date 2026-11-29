# Native library licenses

Kept in app/assets/licenses and shown on Settings > Advanced > Open-Source Licenses (app/lib/services/native_licenses.dart),
next to the Dart packages Flutter lists itself. Each file is the upstream project's own
license or copyright file, unchanged:

| File | From |
| --- | --- |
| mpv.txt | mpv-player/mpv `Copyright` |
| ffmpeg.txt | FFmpeg `LICENSE.md` |
| LGPL-2.1.txt, LGPL-3.0.txt, GPL-3.0.txt | gnu.org (LGPL 3 is read with GPL 3) |
| mbedtls.txt | Mbed-TLS/mbedtls `LICENSE` (Apache-2.0 or GPL-2.0-or-later) |
| dav1d.txt | videolan/dav1d `COPYING` |
| libass.txt | libass/libass `COPYING` |
| harfbuzz.txt | harfbuzz/harfbuzz `COPYING` |
| FTL.txt | FreeType `docs/FTL.TXT` |
| libpng.txt | pnggroup/libpng `LICENSE` |
| libxml2.txt | GNOME/libxml2 `Copyright` |
| MPL-1.1.txt | mozilla.org (uchardet is MPL 1.1 / GPL / LGPL; MPL 1.1 is used) |

The Mac and iPhone builds bundle media_kit's libmpv "video-full" frameworks
(libmpv-darwin-build v0.6.0; "video-default" up to 1.1.26): mpv built with -Dgpl=false, FFmpeg
configured with --enable-version3 (for mbedTLS), so FFmpeg is LGPL 3 there.

## LGPL: source and replacing the libraries

The decision (November 2026) is to keep these LGPL 3 builds. What the LGPL asks of us:

- **Source.** The exact sources are those of
  [libmpv-darwin-build v0.6.0](https://github.com/media-kit/libmpv-darwin-build/releases/tag/v0.6.0)
  (`libmpv-xcframeworks_v0.6.0_{macos,ios}-universal-video-full.tar.gz`), which lists
  each library's version and download; mpv at https://github.com/mpv-player/mpv and
  FFmpeg at https://ffmpeg.org. The in-app licenses page names each project's home.
- **Replacing them.** The libraries ship as separate dynamic frameworks in
  `Liquiflux.app/Contents/Frameworks` (Mpv, Avcodec, Avformat, Avutil, ...), not linked
  statically. To rebuild with modified copies: build libmpv-darwin-build with your
  changes, point `MPV_XCFRAMEWORKS_VERSION`/the download in
  media_kit_libs_{macos,ios}_video's Makefile (or drop your xcframeworks in its
  `.cache/xcframeworks`) and run `flutter build macos` / `flutter build ios` in `app/`.

## Windows and Android

Since 1.1.27 these use our own libmpv builds, forks of media_kit's recipes:
libmpv-win32-video-cmake (media_kit's 2024-10-21 recipe, sources held at that date) and
libmpv-android-video-build (v1.1.7). Both add FFmpeg's TrueHD and MLP decoders, the MLP
parser and demuxer and the spdif muxer; the Android one also changes mpv's AudioTrack output
for 192 kHz / 8-channel IEC 61937 passthrough. mpv is built without its GPL parts (LGPL 2.1
or later); FFmpeg is configured with --enable-version3 (mbedTLS on Android, OpenSSL on
Windows), so it is LGPL 3, as on the Mac. The Open-Source Licenses page says so and names
the source:

- **Source**, with our changes and the build scripts:
  https://github.com/foehammer1987/libmpv-android-video-build and
  https://github.com/foehammer1987/libmpv-win32-video-cmake. Each fork's LIQUIFLUX.md lists
  what changed and its pinned upstream sources. These GitHub copies are published when the
  app is promoted (see docs/CI.md); until then the forks live on the Forgejo server only.
- **Replacing them.** On Windows libmpv-2.dll sits next to Liquiflux.exe; on Android libmpv.so
  is a separate library in the APK's `lib/<abi>/`. To build with your own: build the fork with
  your changes, publish the files somewhere, set `LIQUIFLUX_LIBMPV_WINDOWS_URL` (Windows) or
  the `liquifluxLibmpvUrl` gradle property (Android) to that folder, change the SHA-256s in
  `packages/media_kit_libs_windows_video/windows/CMakeLists.txt` or
  `packages/media_kit_libs_android_video/android/build.gradle`, and build the app.

## Apple TV

The Apple TV build plays through AetherEngine (LGPL-3.0 with an App Store exception,
statically linked, pinned to one tag in `packages/liquiflux_aether/tvos/Package.swift`) and
FFmpegBuild's dynamic frameworks (FFmpeg under LGPL-2.1-or-later, dav1d, zimg, libzvbi),
with libdovi (MIT). Their texts are in `app/assets/licenses/` (`aetherengine.txt`,
`LGPL-2.1.txt`, `dav1d.txt`, `zimg.txt`, `libzvbi-ure.txt`, `libdovi.txt`) and the app lists
them on its Open-Source Licenses page (`appleTvLicenses` in
`app/lib/services/native_licenses.dart`). The FFmpeg frameworks stay dynamic, as the LGPL
asks. AetherEngine's optional TrueHD and DTS:X height components are not built in; turning
them on adds LibTrueHD (Apache-2.0) and, per AetherEngine's own documentation, possible
third-party patent licensing.
