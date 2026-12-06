# webOS (LG TV) runner

The LG TV side of Liquiflux, for LG's [flutter-webos](https://github.com/lg-flutter-webos/flutter-webos).
See WEBOS.md at the top of the repository, and build with `tools/build-webos.sh`.

- `meta/appinfo.json`: the app's webOS manifest. `"transparent": true` lets the TV's video
  plane show through behind the app (LG's player needs it). `securitykey.operation` is for
  LG's secure storage plugin, which keeps the Plex sign-in. The version is set by the build
  script from `app/pubspec.yaml`.
- `meta/flutter-conf.json`: LG's defaults (Skia; the app's folders).
- `runner/` and `CMakeLists.txt`: LG's template, unchanged.
