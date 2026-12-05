#!/usr/bin/env bash
# Golden screenshots (app/test/golden): whole screens at phone, tablet, TV and desktop sizes,
# compared with the stored pictures.
#
#   tools/goldens.sh            compare; a changed screen fails and leaves before / after /
#                               difference pictures in app/test/golden/failures/
#   tools/goldens.sh --update   redraw the stored pictures (after a change meant to be seen)
#
# Run on Linux with the pinned Flutter (the CI image, or a cloud session): that is where the
# stored pictures come from. Elsewhere the tests skip themselves unless LIQUIFLUX_GOLDENS=1.
set -euo pipefail
cd "$(dirname "$0")/../app"

# A fixed version in Settings, so a release's version bump doesn't change any picture.
# --no-pub: the three sets run at once, so packages are fetched once below, not by each.
args=(--no-pub --dart-define=LIQUIFLUX_SHOWN_VERSION=1.0.0)
[ "${1:-}" = --update ] && args+=(--update-goldens)

# A skipped golden test is green, so a file where every test skipped (goldensHere false) fails.
golden_test() {
  local out code
  out=$(mktemp)
  "$@" 2>&1 | tee "$out"
  code=${PIPESTATUS[0]}
  if grep -q 'All tests skipped' "$out"; then
    echo "No golden test ran in ${*: -1} (they skip without LIQUIFLUX_SHOWN_VERSION, or off Linux without LIQUIFLUX_GOLDENS=1)."
    code=1
  fi
  rm -f "$out"
  return "$code"
}

rm -rf test/golden/failures
flutter pub get
# The three sets run side by side (each is one test process); each log is printed whole when
# its set ends, so they don't interleave. Each set starts once the one before is running its
# tests, so no two `flutter test` start-ups write build/unit_test_assets at the same time.
logs=$(mktemp -d)
trap 'rm -rf "$logs"' EXIT
started() { # log pid: wait (up to 5 minutes) for its first test result, or for it to end
  for _ in $(seq 150); do
    kill -0 "$2" 2>/dev/null || return 0
    grep -qE '^(##\[group\]|[0-9]+:[0-9]+ \+)|✅|❌' "$1" 2>/dev/null && return 0
    sleep 2
  done
}
(export CONSOLE_TOUCH=1; unset CONSOLE_TV; golden_test flutter test "${args[@]}" test/golden/touch_golden_test.dart) >"$logs/touch" 2>&1 &
touch_pid=$!
started "$logs/touch" "$touch_pid"
(export CONSOLE_TV=1; unset CONSOLE_TOUCH; golden_test flutter test "${args[@]}" test/golden/tv_golden_test.dart) >"$logs/tv" 2>&1 &
tv_pid=$!
started "$logs/tv" "$tv_pid"
(unset CONSOLE_TV CONSOLE_TOUCH; golden_test flutter test "${args[@]}" test/golden/desktop_golden_test.dart) >"$logs/desktop" 2>&1 &
desktop_pid=$!

status=0
for set in tv desktop touch; do
  pid_var="${set}_pid"
  code=0
  wait "${!pid_var}" || code=$?
  echo "===== $set goldens (exit $code) ====="
  cat "$logs/$set"
  [ "$code" = 0 ] || status=1
done

if [ "$status" != 0 ]; then
  echo
  echo "Some screens changed. Look at app/test/golden/failures/ (in CI: the golden-failures artifact)."
  echo "If the change is meant, run tools/goldens.sh --update on Linux and commit the pictures."
fi
exit "$status"
