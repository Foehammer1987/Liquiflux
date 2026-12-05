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
args=(--dart-define=LIQUIFLUX_SHOWN_VERSION=1.0.0)
[ "${1:-}" = --update ] && args+=(--update-goldens)

rm -rf test/golden/failures
status=0
CONSOLE_TOUCH=1 flutter test "${args[@]}" test/golden/touch_golden_test.dart || status=1
CONSOLE_TV=1 flutter test "${args[@]}" test/golden/tv_golden_test.dart || status=1
env -u CONSOLE_TV -u CONSOLE_TOUCH flutter test "${args[@]}" test/golden/desktop_golden_test.dart || status=1

if [ "$status" != 0 ]; then
  echo
  echo "Some screens changed. Look at app/test/golden/failures/ (in CI: the golden-failures artifact)."
  echo "If the change is meant, run tools/goldens.sh --update on Linux and commit the pictures."
fi
exit "$status"
