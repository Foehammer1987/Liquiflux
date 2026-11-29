# media_kit_libs_macos_video (Liquiflux copy)

Copy of `media_kit_libs_macos_video` 1.1.4 from pub.dev. The only change is in `macos/Makefile`:
it downloads the **full** flavor of the same libmpv-darwin-build **v0.6.0** xcframeworks
(`libmpv-xcframeworks_v0.6.0_macos-universal-video-full.tar.gz`, sha256 `20c5add312f4cdb2a9cbf589fcf4495973575db3d90a140747c331690156364e`)
instead of the default one. Same sources and versions; the full flavor turns on all FFmpeg decoders,
parsers and demuxers, so Dolby TrueHD and MLP play in the app. It is still LGPL (no `--enable-gpl`).
There is no spdif muxer in it, so audio passthrough stays unavailable on macOS.

Used through `dependency_overrides` in `app/pubspec.yaml`. To go back to upstream, remove the override.
