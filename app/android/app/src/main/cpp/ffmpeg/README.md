# FFmpeg audio decoding for Android Player

Lets Android Player (ExoPlane.kt) decode AC3, E-AC3, TrueHD and DTS itself when Passthrough is
off and the device has no decoder for them (the Shield, issue #137).

- `ffmpeg_jni.cc` and `java/androidx/media3/decoder/ffmpeg/*.java`: Media3 1.11.1's
  `libraries/decoder_ffmpeg` (Apache 2.0), unchanged but for one block in `ffmpeg_jni.cc` and a dropped `@MonotonicNonNull` (Checker Framework, not a dependency here) in `FfmpegLibrary.java`.
- That block: instead of linking its own FFmpeg, it looks up the FFmpeg functions in `libmpv.so`
  (our FFmpeg 8.1.4 build, see `packages/media_kit_libs_android_video/LIQUIFLUX.md`) when the
  library loads. A libmpv without them makes the library fail to load, and Android Player goes
  on as before (no FFmpeg decoder).
- `include/`: FFmpeg 8.1.4's headers for libavcodec, libavutil and libswresample (LGPL 2.1,
  `include/COPYING.LGPLv2.1`), only the ones the JNI needs, plus `libavutil/avconfig.h`
  (written by FFmpeg's configure; little-endian, fast unaligned). They must match libmpv's FFmpeg:
  update them with it. `liquifluxLoadFfmpeg` checks it: avcodec's major and minor and avutil's and
  swresample's major must equal the headers', or the library refuses to load (logcat `ffmpeg_jni`).
- Building needs the Android NDK and CMake (the Android SDK's `cmake` package), on CI and on any
  PC that builds the APK (`tools/build-android.ps1`); Gradle installs both on first build if the
  SDK licences are accepted.
- Don't add Media3's own `media3-decoder-ffmpeg` artifact: its classes have the same names.
