#!/usr/bin/env bash
# Release prep, the only place the version changes (see docs/CI.md):
#
#   tools/release-version.sh 1.2.0
#
# Sets `version:` in app/pubspec.yaml to 1.2.0 with the build number plus one, and appVersion in
# app/lib/app_info.dart and app/tizen/tizen-manifest.xml (the Windows build reads pubspec), then moves the notes in
# changelog.d/ into a new "## 1.2.0" section at the top of CHANGELOG.md and removes them.
# Commit the result as "Version 1.2.0+<build>", then tag v1.2.0-rc1 to test and v1.2.0 to release.
set -euo pipefail
cd "$(dirname "$0")/.."

v="${1:-}"
[[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: tools/release-version.sh X.Y.Z" >&2; exit 2; }
grep -q "^## $v[[:space:]]*$" CHANGELOG.md && { echo "CHANGELOG.md already has a $v section." >&2; exit 1; }

build=$(sed -n 's/^version:[[:space:]]*[^+]*+\([0-9][0-9]*\).*/\1/p' app/pubspec.yaml)
[ -n "$build" ] || { echo "No build number in app/pubspec.yaml's version." >&2; exit 1; }
build=$((build + 1))

# Only the version itself is replaced, so a CRLF checkout keeps its line endings.
sed -i "s/^version:[[:space:]]*[^[:space:]]*/version: $v+$build/" app/pubspec.yaml
sed -i "s/^const appVersion = '[^']*';/const appVersion = '$v';/" app/lib/app_info.dart
sed -i "s/^\(<manifest package=\"[^\"]*\" version=\"\)[^\"]*\"/\1$v\"/" app/tizen/tizen-manifest.xml
grep -q "^version: $v+$build" app/pubspec.yaml && grep -q "^const appVersion = '$v';" app/lib/app_info.dart &&
  grep -q "^<manifest package=\"[^\"]*\" version=\"$v\"" app/tizen/tizen-manifest.xml ||
  { echo "Couldn't set the version in app/pubspec.yaml, app/lib/app_info.dart or app/tizen/tizen-manifest.xml." >&2; exit 1; }

notes=()
for f in changelog.d/*.md; do
  [ "$(basename "$f")" = README.md ] || notes+=("$f")
done

section=$(mktemp)
{
  echo "## $v"
  echo
  for f in "${notes[@]}"; do
    cat "$f"
    echo
  done
  echo "- Version $v+$build."
  echo
} > "$section"
# After the "# Changelog" title and its blank line.
{ head -n 2 CHANGELOG.md; cat "$section"; tail -n +3 CHANGELOG.md; } > CHANGELOG.md.new
mv CHANGELOG.md.new CHANGELOG.md
rm -f "$section" "${notes[@]}"

echo "Version $v+$build, with ${#notes[@]} changelog note(s). Review, then commit as \"Version $v+$build\"."
