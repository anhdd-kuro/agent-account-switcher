#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEST_BUILD_DIR="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/codex-account-switcher-tests.XXXXXX")"
trap '/bin/rm -rf "$TEST_BUILD_DIR"' EXIT

PURE_SOURCES=()
for name in AppInfrastructure RefreshPolicy LimitResetWatcher CodexAuthSupport CodexModels CodexUsageCache CodexResetBalanceCache CodexUsageText UsageDateFormatters CodexClient CodexCommands CodexAuthListTable DesktopApplication AppPreferences ConfigFolders OpenCodeModels OpenCodeUsage AntigravityModels AntigravityUsage; do
  PURE_SOURCES+=("$ROOT_DIR/Sources/$name.swift")
done
for source in "$ROOT_DIR"/Sources/Analytics*.swift; do
  [[ "$(basename "$source")" == AnalyticsPanel* ]] || PURE_SOURCES+=("$source")
done
PURE_SOURCES+=("$ROOT_DIR/Sources/CursorModels.swift" "$ROOT_DIR/Sources/CursorUsage.swift")
for source in "$ROOT_DIR"/Sources/Claude*.swift; do
  PURE_SOURCES+=("$source")
done

# Suites are independent, so compile and run them side by side.
run_suite() {
  local test_binary="$TEST_BUILD_DIR/$1Tests"
  /usr/bin/xcrun swiftc "${PURE_SOURCES[@]}" "$ROOT_DIR/Tests/$1Tests.swift" \
    -target arm64-apple-macosx14.0 -o "$test_binary" && "$test_binary"
}

suites=(Infrastructure Analytics Provider Codex)
pids=()
for suite in "${suites[@]}"; do
  run_suite "$suite" >"$TEST_BUILD_DIR/$suite.log" 2>&1 &
  pids+=("$!")
done
failed=0
for index in "${!suites[@]}"; do
  wait "${pids[$index]}" || { failed=1; echo "${suites[$index]} tests failed." >&2; }
  cat "$TEST_BUILD_DIR/${suites[$index]}.log"
done
exit "$failed"
