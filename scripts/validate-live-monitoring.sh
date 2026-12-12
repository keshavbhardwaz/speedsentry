#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/speedsentry-live.XXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT
mkdir -p "$ROOT/.build/live-module-cache"
export CLANG_MODULE_CACHE_PATH="$ROOT/.build/live-clang-cache"
xcrun swiftc -parse-as-library -swift-version 5 \
  -module-cache-path "$ROOT/.build/live-module-cache" \
  "$ROOT"/Sources/SpeedSentryCore/*.swift \
  "$ROOT/Tests/SpeedSentryCoreTests/LiveMonitoringScenarios.swift" \
  "$ROOT/scripts/LiveMonitoringCheck.swift" -o "$SCRATCH/live-check"
"$SCRATCH/live-check"
