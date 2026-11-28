#!/usr/bin/env bash
# A cleanup list, not a gate: unused files, unused code, parameters that never get null, and
# the largest / most tangled functions, from dart_code_linter (the free fork of the old
# open-source DCM). Always exits 0; CI prints it and keeps it as the code-report artifact.
#
#   tools/code_report.sh [output file]
#
# The thresholds are set high on purpose, so the list stays short enough to read: it names
# the worst offenders, not every long build method.
set -uo pipefail
cd "$(dirname "$0")/.."
out="${1:-code-report.txt}"
case "$out" in /*) ;; *) out="$PWD/$out" ;; esac
version=4.4.5

export PATH="$PATH:$HOME/.pub-cache/bin"
if ! dart pub global activate dart_code_linter "$version" >/dev/null 2>&1; then
  echo "code report: could not install dart_code_linter $version (no network?). Skipped." | tee "$out"
  exit 0
fi

# The tool draws a progress spinner even into a pipe: keep only the findings.
clean() { tr '\r' '\n' | sed 's/\x1b\[[0-9;]*[A-Za-z]//g' | grep -v -e 'Processing' -e 'Checking' -e 'Analyzing' -e 'Analysis is completed' -e '^[[:space:]]*$' || true; }

: > "$out"
for dir in app packages/console_core packages/console_ui; do
  {
    echo "=================================================================="
    echo "$dir"
    echo "=================================================================="
    cd "$dir" || exit 0
    echo "--- Unused files"
    dart pub global run dart_code_linter:metrics check-unused-files lib 2>&1 | clean
    echo "--- Unused code (in lib; something used only by tests shows up here too)"
    dart pub global run dart_code_linter:metrics check-unused-code lib 2>&1 | clean
    echo "--- Parameters declared nullable that never get null"
    dart pub global run dart_code_linter:metrics check-unnecessary-nullable lib 2>&1 | clean
    echo "--- Largest and most tangled"
    dart pub global run dart_code_linter:metrics analyze lib \
      --cyclomatic-complexity=40 --maximum-nesting-level=8 --number-of-parameters=10 \
      --source-lines-of-code=200 --lines-of-code=1000 --number-of-methods=60 \
      --halstead-volume=100000 --maintainability-index=0 --weight-of-class=0 2>&1 | clean
    cd - >/dev/null || exit 0
    echo
  } >> "$out"
done
cat "$out"
exit 0
