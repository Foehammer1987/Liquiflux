# media_kit_libs_ios_video (Liquiflux copy)

Copy of `media_kit_libs_ios_video` 1.1.4 from pub.dev. The only change is in `ios/Makefile`:
it downloads the **full** flavor of the same libmpv-darwin-build **v0.6.0** xcframeworks
(`libmpv-xcframeworks_v0.6.0_ios-universal-video-full.tar.gz`, sha256 `652047297624170bfd172ef25a99e49603c032d189a1761335edcb36db55b7ee`)
instead of the default one. Same sources and versions; the full flavor turns on all FFmpeg decoders,
parsers and demuxers, so Dolby TrueHD and MLP play in the app. It is still LGPL (no `--enable-gpl`).
There is no spdif muxer in it, so audio passthrough stays unavailable on iPhone/iPad.

Used through `dependency_overrides` in `app/pubspec.yaml`. To go back to upstream, remove the override.
