# media_kit_libs_windows_video 1.0.11, Liquiflux copy

Upstream: https://pub.dev/packages/media_kit_libs_windows_video 1.0.11 (MIT, see LICENSE). Used
through `dependency_overrides` in app/pubspec.yaml. Only `windows/CMakeLists.txt` differs, and only
in where libmpv comes from:

- Upstream downloads media_kit's libmpv-win32-video-build of 2023-09-24. Its FFmpeg has no Dolby
  TrueHD or MLP decoder and no spdif muxer, so TrueHD played silently, and with Passthrough on,
  Dolby and DTS titles didn't play (mpv's passthrough decoder fails without the muxer; issues #75
  and #79).
- This copy downloads `LIBMPV` from the `LIBMPV_TAG` release of our fork
  forgeadmin/libmpv-win32-video-cmake (branch `liquiflux`): media_kit's 2024-10-21 recipe with
  sources pinned to that date and five FFmpeg flags added (`--enable-decoder=truehd,mlp`,
  `--enable-parser=mlp`, `--enable-demuxer=mlp`, `--enable-muxer=spdif`). Still LGPL, no GPL or
  nonfree parts. See LIQUIFLUX.md in that repository.
- From `20241021-liquiflux2` (1.1.47) mpv itself is newer: master of 2026-11-29 (6a98198) with libplacebo
  7.387.0, built without Vulkan. Its render API, which media_kit draws through, uses the gpu-next renderer,
  so Dolby Vision profile 5 gets its colours. The rest of the libraries are still held at 2024-10-21.
- The release is looked up on `LIQUIFLUX_LIBMPV_WINDOWS_URL` if set, else on the Forgejo server
  the build runs on (`FORGEJO_URL`, or `GITHUB_SERVER_URL` inside Forgejo Actions), else on the
  GitHub copy of the fork. That copy doesn't exist until the app is promoted to GitHub: push the
  fork there then and publish the same archive on that release (LGPL wants the modified source
  public anyway).
- The archive is checked with SHA-256 (`LIBMPV_SHA256`, from the release's SHA256SUMS); upstream
  checks MD5. ANGLE, upstream's own file, is still checked with MD5.
- It extracts into `libmpv-<tag>` instead of `libmpv`, so a build folder that still holds
  upstream's extraction picks up the new DLL.
- The fork and its releases are public, so the download sends no credentials.

ANGLE and the plugin code are upstream's, unchanged.

To update: build a new release of the fork, then change `LIBMPV_TAG`, `LIBMPV` and `LIBMPV_SHA256`,
and re-read app/lib/ui/player/decoders.dart.
