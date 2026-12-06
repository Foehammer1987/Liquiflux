#!/usr/bin/env bash
# Builds Liquiflux for LG TVs (webOS 26 Re:New and later): one IPK (see WEBOS.md).
#
#   tools/build-webos.sh
#
# Needs LG's flutter-webos on PATH, its webOS NDK (WEBOS_FLUTTER_NDK_ENV) and the webOS CLI
# (ares-package); see WEBOS.md. Output: dist/Liquiflux-<version>-webos.ipk
#
# LG's SDK is pinned to an older Flutter than the other builds use, so while this script
# runs it swaps in a pubspec that resolves there (tools/webos/webos_pubspec.py) and the QR
# widget's copy for the older qr package (tools/webos/qr_view_qr3.dart). Everything it
# touches is put back when it ends, however it ends. Set WEBOS_KEEP_PUBSPEC_VERSIONS=1 once
# LG's Flutter is new enough for the app's own versions.
#
# WEBOS_DIAG=1 makes a test build with the on-screen diagnostic panel (the screen's numbers
# and the player's last lines: app/lib/services/webos_diag.dart), named ...-webos-diag<tag>.ipk.
# WEBOS_BUILD_TAG is what the panel shows to tell one test build from the next (CI passes the
# run's number).
# The app draws with Flutter's Impeller renderer (flutter-conf.json's engine-switches, as LG's
# getting-started guide says): on an LG C2 scrolling Home took 24.5 ms a frame to draw against
# Skia's 64.2. WEBOS_IMPELLER=0 builds with LG's default, Skia, named ...-webos-skia...ipk.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
app="$root/app"
appinfo="$app/webos/meta/appinfo.json"
conf="$app/webos/meta/flutter-conf.json"
pack="$app/assets/collections/tv-pack.json"
qr="$app/lib/ui/settings/qr_view.dart"

version="$(sed -n 's/^version: \([0-9]*\.[0-9]*\.[0-9]*\).*/\1/p' "$app/pubspec.yaml")"
[ -n "$version" ] || { echo "No version in app/pubspec.yaml" >&2; exit 1; }

saved="$(mktemp -d)"
cp "$app/pubspec.yaml" "$saved/pubspec.yaml"
[ -f "$app/pubspec.lock" ] && cp "$app/pubspec.lock" "$saved/pubspec.lock"
cp "$appinfo" "$saved/appinfo.json"
cp "$conf" "$saved/flutter-conf.json"
cp "$pack" "$saved/tv-pack.json"
cp "$qr" "$saved/qr_view.dart"
restore() {
  cp "$saved/pubspec.yaml" "$app/pubspec.yaml"
  if [ -f "$saved/pubspec.lock" ]; then cp "$saved/pubspec.lock" "$app/pubspec.lock"; else rm -f "$app/pubspec.lock"; fi
  cp "$saved/appinfo.json" "$appinfo"
  cp "$saved/flutter-conf.json" "$conf"
  cp "$saved/tv-pack.json" "$pack"
  cp "$saved/qr_view.dart" "$qr"
  rm -rf "$saved"
}
trap restore EXIT

keep=()
if [ "${WEBOS_KEEP_PUBSPEC_VERSIONS:-}" = 1 ]; then
  keep=(--keep-versions)
else
  cp "$root/tools/webos/qr_view_qr3.dart" "$qr"
  # The other builds' lock file names versions LG's Dart can't run.
  rm -f "$app/pubspec.lock"
fi
python3 "$root/tools/webos/webos_pubspec.py" "$app/pubspec.yaml" "${keep[@]}"

# The app's version is the package's version.
sed -i -E "s/(\"version\": *\")[^\"]*\"/\1$version\"/" "$appinfo"
grep -q "\"version\": *\"$version\"" "$appinfo" || { echo "Couldn't set the version in appinfo.json" >&2; exit 1; }

# A store build leaves out the TV Networks page (app_info.dart tvNetworksInBuild), so it
# ships an empty collection pack too, as the Samsung build does.
printf '%s\n' '{"format":1,"built":"2000-01-01T00:00:00Z","shows":[],"collections":[]}' > "$pack"

tag="${WEBOS_BUILD_TAG:-local}"
suffix=""
if [ "${WEBOS_IMPELLER:-1}" = 0 ]; then
  tag="$tag-skia"
  suffix="-skia"
else
  python3 - "$conf" <<'PY'
import json, sys
p = sys.argv[1]
c = json.load(open(p))
c.setdefault("engine-switches", {})["enable-impeller"] = True
json.dump(c, open(p, "w"), indent=2)
PY
fi
diag=()
if [ "${WEBOS_DIAG:-}" = 1 ]; then
  diag=(--dart-define=LIQUIFLUX_DIAG=true "--dart-define=LIQUIFLUX_BUILD_TAG=$tag")
  suffix="-diag$tag"
fi

echo "== webOS: Liquiflux $version${suffix:+ (test build $tag)}"
(
  cd "$app"
  rm -rf build/webos
  flutter-webos pub get
  # LIQUIFLUX_WEBOS: this is an LG TV (platform.dart isWebOS). LIQUIFLUX_STORE: a store build,
  # with no update check or self-updater (LG's store updates the app).
  flutter-webos build webos --release \
    --dart-define=LIQUIFLUX_WEBOS=true \
    --dart-define=LIQUIFLUX_STORE=lg \
    "${diag[@]}"
)
ipk="$(find "$app/build/webos" -name '*.ipk' | head -n 1)"
[ -n "$ipk" ] || { echo "The build made no IPK" >&2; exit 1; }
mkdir -p "$root/dist"
cp "$ipk" "$root/dist/Liquiflux-$version-webos$suffix.ipk"
echo "   -> dist/Liquiflux-$version-webos$suffix.ipk"
