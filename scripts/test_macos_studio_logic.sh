#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_BIN="$(mktemp -t studio_logic_tests.XXXXXX)"
trap 'rm -f "$TMP_BIN"' EXIT

DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export DEVELOPER_DIR

xcrun swiftc \
  -O \
  -o "$TMP_BIN" \
  "$ROOT_DIR/macos/CineInsightMac/Models/CoreModels.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Models/FeatureModels.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Models/VideoEditModels.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioTimelineModel.swift" \
  "$ROOT_DIR/macos/Tests/StudioLogicTests/main.swift"

"$TMP_BIN"
