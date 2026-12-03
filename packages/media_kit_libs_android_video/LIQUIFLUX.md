# media_kit_libs_android_video (Liquiflux copy)

Copy of `media_kit_libs_android_video` 1.3.8 from pub.dev. The only change is in `android/build.gradle`:
the four libmpv jars come from our own build instead of media_kit's v1.1.7 release.

- Source: Forgejo `forgeadmin/libmpv-android-video-build`, branch `liquiflux`, tag `v1.1.7-liquiflux5`
  (fork of media-kit/libmpv-android-video-build at v1.1.7, same pinned sources; see its LIQUIFLUX.md).
- Added to FFmpeg: the `truehd` and `mlp` decoders, the `mlp` parser and demuxer, and the `spdif` muxer
  (audio passthrough). Still LGPL.
- mpv: passthrough of 192 kHz / 8-channel IEC 61937 (TrueHD, DTS-HD MA, E-AC-3) through AudioTrack (liquiflux2; see the fork's LIQUIFLUX.md).
- mpv built with libplacebo v6.338.2 (OpenGL ES only), so `vo=gpu-next` works (liquiflux3).
- FFmpeg 8.1.4 and mpv 0.41.0 (liquiflux4): FFmpeg's newer 64-bit ARM code decodes 10-bit HEVC fast enough for 4K Dolby Vision
  profile 5 in software on phones. AAudio output is off (the NDK in use lacks AAUDIO_FORMAT_IEC61937); the app uses AudioTrack.
- FFmpeg's MediaCodec decoder reads Dolby Vision RPUs from the HEVC packets and attaches them to the output frames
  (liquiflux5, `patches/ffmpeg/liquiflux_mediacodec_dovi.patch`), and maps MediaCodec's P010 output, so
  `hwdec=mediacodec-copy` + gpu-next reshapes profile 5 with hardware decoding. A decoder whose ByteBuffer
  output is a colour format the patch doesn't map fails to open; mpv reports it and the app's error path takes over.
- ABIs: arm64-v8a, armeabi-v7a (the 2019 Shield), x86, x86_64. Each jar is checked with SHA-256 (from the release's SHA256SUMS);
  upstream checks MD5.
- Download address, first match wins: the `liquifluxLibmpvUrl` gradle property, `LIQUIFLUX_LIBMPV_ANDROID_URL`,
  the Forgejo release (`$FORGEJO_URL`, or `$GITHUB_SERVER_URL` inside Forgejo Actions), else
  `https://github.com/foehammer1987/libmpv-android-video-build/releases/download/v1.1.7-liquiflux5`.
  That last one doesn't exist yet: when the app is promoted to GitHub, push the fork there (LGPL wants
  the modified source public anyway) and publish the same four jars on that release.

Used through `dependency_overrides` in `app/pubspec.yaml`.
- The fork and its releases are public, so the download sends no credentials.
