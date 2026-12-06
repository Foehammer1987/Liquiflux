#!/usr/bin/env python3
"""Rewrites app/pubspec.yaml for the LG TV (webOS) build. Used by tools/build-webos.sh.

LG's flutter-webos is pinned to Flutter 3.38.10 (Dart 3.10.9), older than the Flutter the
other builds use, and several of the app's packages now ask for a newer Dart. So for this
build only:

  * every pub.dev version is left to pub ("any"), which picks the newest release that
    still runs on LG's Dart (the app's code is the same either way, except qr: see
    qr_view_qr3.dart);
  * Samsung's and the Apple TV's plugins that the code doesn't import are dropped (video_player_avplay stays:
    services/avplay_player.dart imports it, and it compiles to nothing that runs on an LG TV);
  * LG's own plugins for storage and folders are added, pinned by the same commit as
    video_player_drm.

Once LG's SDK moves to a Flutter the app's own pubspec resolves on, run the build with
WEBOS_KEEP_PUBSPEC_VERSIONS=1 and delete the version loosening here.

    webos_pubspec.py <pubspec.yaml> [--keep-versions]     (rewrites the file in place)
"""
import re
import sys

DROP = ("wakelock_plus_tizen", "flutter_secure_storage_tizen", "path_provider_tizen", "url_launcher_tizen",
        "path_provider_tvos", "flutter_secure_storage_tvos", "url_launcher_tvos")
LG_PLUGINS = {"flutter_secure_storage_webos": "packages/flutter_secure_storage", "path_provider_webos": "packages/path_provider"}


def rewrite(text: str, keep_versions: bool) -> str:
    ref = re.search(r"video_player_drm:\n    git:\n(?:      .*\n)*?      ref: (\S+)", text)
    if not ref:
        raise SystemExit("webos_pubspec: video_player_drm's git ref isn't in the pubspec")
    out = []
    for line in text.splitlines():
        name = re.match(r"  ([a-z_0-9]+):", line)
        if name and name.group(1) in DROP:
            continue
        if not keep_versions:
            # "  name: ^1.2.3" or "  name: 1.2.3" (a hosted package), not sdk/path/git entries.
            line = re.sub(r'^(  [a-z_0-9]+): ["\']?[\^>=<]*\d[^#]*$', r"\1: any", line)
        out.append(line)
    text = "\n".join(out) + "\n"
    extra = "".join(
        f"  {name}:\n    git:\n      url: https://github.com/lg-flutter-webos/plugins.git\n      path: {path}\n      ref: {ref.group(1)}\n"
        for name, path in LG_PLUGINS.items()
    )
    marker = "dependency_overrides:"
    if text.count(marker) != 1:
        raise SystemExit("webos_pubspec: expected one dependency_overrides section")
    head, tail = text.split(marker)
    # The dependencies section ends where the comments above dependency_overrides begin.
    lines = head.rstrip("\n").split("\n")
    cut = len(lines)
    while cut > 0 and lines[cut - 1].startswith("#"):
        cut -= 1
    head = "\n".join(lines[:cut]) + "\n" + extra + "\n".join(lines[cut:]) + "\n"
    text = head + marker + tail
    # The Dart SDK line is "  sdk: ^3.8.0" under environment: it must keep its bound.
    return re.sub(r"(environment:\n  sdk): any", r"\1: ^3.8.0", text)


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) != 1:
        raise SystemExit(__doc__)
    with open(args[0], encoding="utf-8") as f:
        src = f.read()
    with open(args[0], "w", encoding="utf-8") as f:
        f.write(rewrite(src, "--keep-versions" in sys.argv))
