#!/usr/bin/env bash
# Usage: scripts/test_fast.sh [--no-build] unit | ui [testName ...]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DESTINATION="${DOWNTIFY_SIM_DESTINATION:-platform=iOS Simulator,name=iPhone 17}"
DERIVED="${DOWNTIFY_DERIVED_DATA:-$ROOT/.build/derived}"

build=1
if [[ "${1:-}" == "--no-build" ]]; then build=0; shift; fi
suite="${1:-}"; [[ $# -gt 0 ]] && shift
only=()
case "$suite" in
  unit) only=(-only-testing:DowntifyTests) ;;
  ui)
    if [[ $# -eq 0 ]]; then only=(-only-testing:DowntifyUITests)
    else for name in "$@"; do only+=("-only-testing:DowntifyUITests/DebugHarnessUITests/$name"); done
    fi ;;
  *) echo "usage: $0 [--no-build] unit | ui [testName ...]" >&2; exit 2 ;;
esac

run() {
  xcodebuild "$1" -project "$ROOT/Downtify.xcodeproj" -scheme Downtify -destination "$DESTINATION" \
    -derivedDataPath "$DERIVED" "${@:2}"
}
if [[ $build == 1 ]]; then run build-for-testing -quiet; fi
run test-without-building "${only[@]}"
