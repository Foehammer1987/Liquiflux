#!/bin/bash
# App Store Connect / TestFlight build of one Apple target: a Release archive, exported for
# App Store Connect, and (only when asked) uploaded.
#
#   tools/ci/testflight.sh ios|tvos|macos [--upload]
#
# Run from anywhere in the checkout, on a Mac with Xcode, Flutter (~/dev/flutter) and, for
# tvOS, flutter-tvos (~/dev/flutter-tvos); see README.md "Apple TV". Output goes to
# app/build/testflight/<target>/: Runner.xcarchive and export/ (the .ipa, or the .pkg on macOS).
#
# Signing is automatic with team Y2596C9X2C (tools/ci/ExportOptions-AppStore.plist). The export
# needs an "Apple Distribution" certificate (macOS also "Mac Installer Distribution") and App
# Store provisioning profiles on this Mac. This script never creates them unless
# ALLOW_PROVISIONING_UPDATES=1 is set, which lets xcodebuild create or download certificates
# and profiles for the team (an Apple account change). With ASC_KEY_ID and ASC_ISSUER_ID set it
# does that with the App Store Connect API key instead of the Xcode account.
#
# The Apple TV engine: Apple's ITMS-91065 check needs Flutter.framework signed with an
# "Apple Distribution" identity before it is embedded. flutter-tvos does that itself during
# `flutter-tvos build tvos --release` when such an identity is in the login keychain (cloud
# managed certificates don't count, the private key has to be here); without one it warns and
# embeds the engine unsigned, which internal TestFlight accepts and external testing rejects.
# This script refuses the tvOS build in that case unless TVOS_ALLOW_UNSIGNED_ENGINE=1.
#
# Environment:
#   BUILD_NUMBER                 CFBundleVersion to use instead of pubspec.yaml's +N. App Store
#                                Connect wants it unique and increasing per platform for one
#                                version; every target takes the same pubspec number by default.
#   BUILD_NAME                   CFBundleShortVersionString instead of pubspec.yaml's x.y.z.
#   ALLOW_PROVISIONING_UPDATES=1 let xcodebuild create/download certificates and profiles.
#   ASC_KEY_ID, ASC_ISSUER_ID    App Store Connect API key, for --upload (and for provisioning
#                                updates). The key itself stays in
#                                ~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8 (or
#                                ASC_KEY_PATH); the script only passes its path, never reads it.
#   TVOS_ALLOW_UNSIGNED_ENGINE=1 build tvOS without an Apple Distribution identity (see above).
#
# Those settings can also live in ~/.appstoreconnect/testflight.env (TESTFLIGHT_ENV overrides
# the path), outside the repository: plain VAR=value lines, read before the environment's own
# values are applied, so a variable set on the command line wins. Only IDs go there, never a key.
#
# Nothing is uploaded without --upload.
set -euo pipefail

env_file=${TESTFLIGHT_ENV:-$HOME/.appstoreconnect/testflight.env}
if [ -f "$env_file" ]; then
  while IFS='=' read -r name value; do
    case $name in
      ASC_KEY_ID|ASC_ISSUER_ID|ASC_KEY_PATH|BUILD_NUMBER|BUILD_NAME) ;;
      *) continue ;;
    esac
    [ -n "${!name:-}" ] || export "$name=$value"
  done < "$env_file"
fi

usage() { echo "usage: tools/ci/testflight.sh ios|tvos|macos [--upload]" >&2; exit 2; }
target=${1:-}
[ $# -ge 1 ] || usage
shift
upload=0
for arg in "$@"; do
  case $arg in
    --upload) upload=1 ;;
    *) usage ;;
  esac
done

case $target in
  ios) destination='generic/platform=iOS'; altool_platform=ios ;;
  tvos) destination='generic/platform=tvOS'; altool_platform=appletvos ;;
  macos) destination='generic/platform=macOS'; altool_platform=macos ;;
  *) usage ;;
esac

# Tools: the same places the Mac runner uses (docs/CI.md), when they aren't on PATH already.
command -v flutter >/dev/null || PATH="$PATH:$HOME/dev/flutter/bin"
[ "$target" != tvos ] || command -v flutter-tvos >/dev/null || PATH="$PATH:$HOME/dev/flutter-tvos/bin"
export PATH LANG=${LANG:-en_US.UTF-8} LC_ALL=${LC_ALL:-en_US.UTF-8} # CocoaPods wants UTF-8

root=$(git rev-parse --show-toplevel)
app="$root/app"
options="$root/tools/ci/ExportOptions-AppStore.plist"
out="$app/build/testflight/$target"
archive="$out/Runner.xcarchive"
export_dir="$out/export"

version_args=()
[ -z "${BUILD_NUMBER:-}" ] || version_args+=(--build-number "$BUILD_NUMBER")
[ -z "${BUILD_NAME:-}" ] || version_args+=(--build-name "$BUILD_NAME")

key_path=
if [ -n "${ASC_KEY_ID:-}" ]; then
  key_path=${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8}
fi

xcode_auth=()
if [ "${ALLOW_PROVISIONING_UPDATES:-0}" = 1 ]; then
  xcode_auth+=(-allowProvisioningUpdates)
  if [ -n "$key_path" ]; then
    [ -n "${ASC_ISSUER_ID:-}" ] || { echo "ASC_ISSUER_ID is needed with ASC_KEY_ID" >&2; exit 2; }
    [ -f "$key_path" ] || { echo "no API key file at $key_path" >&2; exit 2; }
    xcode_auth+=(-authenticationKeyPath "$key_path" -authenticationKeyID "$ASC_KEY_ID"
      -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  fi
fi

if [ "$upload" = 1 ]; then
  # Check before spending a build on it.
  [ -n "${ASC_KEY_ID:-}" ] && [ -n "${ASC_ISSUER_ID:-}" ] ||
    { echo "--upload needs ASC_KEY_ID and ASC_ISSUER_ID" >&2; exit 2; }
  [ -f "$key_path" ] || { echo "no API key file at $key_path" >&2; exit 2; }
fi

has_distribution_identity() {
  security find-identity -v -p codesigning | grep -q '"Apple Distribution:'
}

echo "== $target: $(grep -m1 '^version:' "$app/pubspec.yaml")${BUILD_NUMBER:+ (build number $BUILD_NUMBER)}"
rm -rf "$out"
mkdir -p "$out"
cd "$app"
flutter pub get

# 1. Flutter side: generate the Xcode configuration (version, build number, Dart defines) and,
#    for tvOS, compile and stage the engine and App.framework that the Xcode project embeds.
case $target in
  ios) flutter build ios --release --config-only ${version_args[@]+"${version_args[@]}"} ;;
  macos) flutter build macos --release --config-only ${version_args[@]+"${version_args[@]}"} ;;
  tvos)
    if ! has_distribution_identity && [ "${TVOS_ALLOW_UNSIGNED_ENGINE:-0}" != 1 ]; then
      echo "No \"Apple Distribution\" identity in the login keychain, so the Apple TV engine" >&2
      echo "would ship unsigned and App Store Connect rejects it for external testing" >&2
      echo "(ITMS-91065). Add one (Xcode > Settings > Accounts > Manage Certificates > +)," >&2
      echo "or set TVOS_ALLOW_UNSIGNED_ENGINE=1 for an internal-only build." >&2
      exit 1
    fi
    flutter-tvos build tvos --release ${version_args[@]+"${version_args[@]}"}
    ;;
esac

# 2. Archive. Development signing is enough here; the export re-signs for distribution.
xcodebuild archive \
  -workspace "$target/Runner.xcworkspace" \
  -scheme Runner \
  -configuration Release \
  -destination "$destination" \
  -archivePath "$archive" \
  ${xcode_auth[@]+"${xcode_auth[@]}"}

# 3. Export for App Store Connect (destination=export: files on disk, nothing sent).
xcodebuild -exportArchive \
  -archivePath "$archive" \
  -exportOptionsPlist "$options" \
  -exportPath "$export_dir" \
  ${xcode_auth[@]+"${xcode_auth[@]}"}

package=$(find "$export_dir" -maxdepth 1 \( -name '*.ipa' -o -name '*.pkg' \) | head -n1)
[ -n "$package" ] || { echo "export produced no .ipa or .pkg in $export_dir" >&2; exit 1; }
echo "== exported $package"

# 4. Upload, only when asked. altool finds the key by ASC_KEY_ID in
#    ~/.appstoreconnect/private_keys; with ASC_KEY_PATH elsewhere, point API_PRIVATE_KEYS_DIR at it.
if [ "$upload" = 1 ]; then
  export API_PRIVATE_KEYS_DIR=${API_PRIVATE_KEYS_DIR:-$(dirname "$key_path")}
  xcrun altool --validate-app -f "$package" -t "$altool_platform" \
    --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
  xcrun altool --upload-app -f "$package" -t "$altool_platform" \
    --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
  echo "== uploaded $package; it shows in TestFlight once App Store Connect has processed it"
else
  echo "== not uploaded (pass --upload with ASC_KEY_ID and ASC_ISSUER_ID set)"
fi
